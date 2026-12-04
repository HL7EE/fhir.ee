#!/usr/bin/env bash
# End-to-end test of the server side: runs fhir-ee-sync against a copy of the working tree (assets are
# downloaded from the real GitHub Releases), then serves the result with nginx and checks the routes.
# Needs docker (or podman with the docker CLI) and network access. Uses test/.run/ as scratch space.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUN="$ROOT/test/.run"
BASE="$RUN/base"
PORT="${PORT:-18080}"
NAME="fhir-ee-test-nginx"
NGINX_IMAGE="${NGINX_IMAGE:-nginx:1.18-alpine}"

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
sha() { { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1; }
trap cleanup EXIT
cleanup

rm -rf "$RUN"
mkdir -p "$BASE"

# Repository clone as the sync expects it (working tree, committed into a throwaway git repo)
rsync -a --exclude .git --exclude test/.run "$ROOT/" "$BASE/repo/"
git -C "$BASE/repo" init -q
git -C "$BASE/repo" -c core.autocrlf=false -c core.safecrlf=false add -A
git -C "$BASE/repo" -c user.name=test -c user.email=test@example.invalid commit -q -m test

# Fake frozen legacy folder (routing only)
for p in ee-base/2.0.0 mpi/1.1.0 terminology/0.2.1; do
  mkdir -p "$BASE/legacy/$p/site"
  echo "legacy $p" >"$BASE/legacy/$p/site/index.html"
  echo "tgz $p" >"$BASE/legacy/$p/site/package.tgz"
done

# The production sync image (server/sync/Dockerfile), run once per call with the same hardening as
# server/docker-compose.yml, as the owner of the test folder (like FHIRSYNC_UID on the server).
echo "== build sync image"
docker build -q -t fhir-ee-sync:test "$ROOT/server/sync" >/dev/null
run_sync() {
  docker run --rm --init --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
    --user "$(id -u):$(id -g)" \
    -v "$BASE:/srv/fhir.ee" -e ONCE=1 -e GIT_UPDATE=0 \
    -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*' \
    fhir-ee-sync:test
}
echo "== sync (first run)"; run_sync
echo "== sync (second run, expect no changes)"; run_sync

echo "== nginx"
docker run -d --name "$NAME" -p "$PORT:8080" \
  -v "$BASE:/srv/fhir.ee:ro" \
  -v "$ROOT/test/nginx-test.conf:/etc/nginx/conf.d/default.conf:ro" \
  "$NGINX_IMAGE" >/dev/null
docker exec "$NAME" nginx -t -q
for _ in $(seq 1 20); do curl -s -o /dev/null "http://localhost:$PORT/" && break; sleep 0.5; done

fail=0
check() { # path expected_status [expected_location]
  local path="$1" want="$2" loc="${3:-}" got
  got="$(curl -s -o /dev/null -w '%{http_code} %header{location}' "http://localhost:$PORT$path")"
  if [[ "$got" == "$want $loc" || ( -z "$loc" && "${got%% *}" == "$want" ) ]]; then
    printf 'ok    %-50s %s\n' "$path" "$got"
  else
    printf 'FAIL  %-50s got "%s", want "%s %s"\n' "$path" "$got" "$want" "$loc"; fail=1
  fi
}

# Website
check /                                        200
check /index.html                              200
check /no-such-page                            404
check /no-such-page.html                       404
check /sid                                     301 /sid/
check /sid/pid/est/ni                          200
check /packages/package-feed.xml               200
check /site.css                                200
check /StructureDefinition/ee-patient          301 /packages/ee-base/ballot-2023-may/StructureDefinition-ee-patient.html
check /CodeSystem/ee-ads                       404
check /ValueSet/anything                       404
# Published IGs (restored from GitHub Releases)
check /mpi                                     301 /mpi/
check /mpi/                                    200
check /mpi/index.html                          200
check /mpi/1.6.0/package.tgz                   200
check /mpi/package-list.json                   200
check /mpi/1.5.0                               301 /mpi/1.5.0/
check /mpi/1.5.0/                              200
check /mpi/1.5.0/site/package.tgz              200
check /mpi/9.9.9/                              404
check /base/                                   200
check /base/2.0.0/site/package.tgz             200
check /terminology/1.0.0/site/package.tgz      200
check /spd/                                    404
# Legacy URLs
check /packages/mpi/1.1.0/site/package.tgz     200
check /ig/mpi/1.1.0/site/package.tgz           200
check /packages/mpi/1.1.0/site                 301 /packages/mpi/1.1.0/site/
check /packages/ee-base/2.0.0/site/            200
check /ig/terminology/0.2.1/site/package.tgz   200
check /ig/mpi/package-list.json                200
check /packages/ee-base/package-list.json      200
check /ig/mpi/current                          301 /mpi/
check /ig/mpi/current/site/index.html          301 /mpi/site/index.html
check /ImplementationGuide/ee-base/            301 /base/
check /ig/mpi/build                            301 https://github.tehik.ee/ig-ee-mpi/

# Package feed lists exactly the packages that are downloadable
feed="$(curl -s "http://localhost:$PORT/packages/package-feed.xml")"
n="$(grep -c '<item>' <<<"$feed")"
echo "feed items: $n"
[[ "$n" -gt 0 ]] || { echo "FAIL  empty feed"; fail=1; }

# A site that cannot be restored (bad checksum) must not let a new feed through
echo "== sync with a broken site (expect an error and the previous feed)"
before="$(sha <<<"$feed")"
# change the repo inside a container: host-side git changes are not always visible in the podman VM in time
docker run --rm --entrypoint sh -v "$BASE:/srv/fhir.ee" \
  -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*' fhir-ee-sync:test -c '
  cd /srv/fhir.ee/repo &&
  url="$(awk "\$1 == \"1.5.0\" {print \$3}" publications/mpi/sites.txt)" &&
  echo "9.9.9 0000000000000000000000000000000000000000000000000000000000000000 $url" >>publications/mpi/sites.txt &&
  echo "<!-- changed -->" >>root/packages/package-feed.xml &&
  git -c user.name=test -c user.email=test@example.invalid commit -q -am "broken site"'
if out="$(run_sync 2>&1)"; then
  echo "FAIL  sync succeeded with a broken site"; fail=1
elif grep -q "mpi/9.9.9: checksum mismatch" <<<"$out"; then
  echo "ok    sync reported the broken site"
else
  echo "FAIL  sync failed for another reason:"; echo "$out"; fail=1
fi
after="$(curl -s "http://localhost:$PORT/packages/package-feed.xml" | sha)"
if [[ "$before" == "$after" ]]; then echo "ok    previous feed kept"; else echo "FAIL  feed changed"; fail=1; fi
check /mpi/9.9.9/                              404
check /mpi/1.5.0/site/package.tgz              200

if [[ "$fail" == 0 ]]; then echo "ALL CHECKS PASSED"; else echo "SOME CHECKS FAILED"; exit 1; fi
