#!/usr/bin/env bash
# fhir-ee-sync: one sync cycle of https://fhir.ee from this repository (pull model).
#
#  1. Update the repository clone in $BASE/repo.
#  2. Restore every site listed in publications/<code>/sites.txt that is missing in $BASE/sites,
#     verifying the sha256 from git. Published folders are never changed or removed.
#  3. Install publications/<code>/package-list.json and point $BASE/sites/<code>/current at the
#     current release.
#  4. When the repository changed, rebuild the website ($BASE/www) from root/. The package feed is
#     taken from the repository only when every site is in place, so the feed never announces a
#     package that cannot be downloaded yet.
#  5. When the nginx configuration changed, touch $BASE/state/nginx-reload; the root-owned
#     fhir-ee-nginx-reload.path unit then validates and reloads nginx.
#
# Runs as an unprivileged user in the fhir-ee-sync container (server/docker-compose.yml). Needs bash, git, curl, jq,
# GNU coreutils, tar and flock.
#
# Environment:
#   BASE        default /srv/fhir.ee
#   REPO_URL    default https://github.com/HL7EE/fhir.ee.git
#   BRANCH      default main
#   GIT_UPDATE  default 1; 0 uses $BASE/repo as is (local testing)
#   ASSET_URL_PREFIX  only assets below this URL are downloaded
#               (default https://github.com/HL7EE/fhir.ee/releases/download/)

# Everything is inside main() so that bash has read the whole script before the repository update
# replaces this file.
main() {
  set -euo pipefail
  umask 022

  BASE="${BASE:-/srv/fhir.ee}"
  REPO_URL="${REPO_URL:-https://github.com/HL7EE/fhir.ee.git}"
  BRANCH="${BRANCH:-main}"
  GIT_UPDATE="${GIT_UPDATE:-1}"
  ASSET_URL_PREFIX="${ASSET_URL_PREFIX:-https://github.com/HL7EE/fhir.ee/releases/download/}"

  repo="$BASE/repo"
  sites="$BASE/sites"
  state="$BASE/state"
  mkdir -p "$sites" "$state"

  exec 9>"$state/lock"
  if ! flock -n 9; then
    log "another sync is running"
    return 0
  fi

  update_repo
  commit="$(git -C "$repo" rev-parse HEAD)"

  local ok=1
  sync_sites || ok=0
  sync_package_lists
  sync_www "$ok"
  nginx_trigger

  if [[ "$ok" != 1 ]]; then
    log "finished with errors at $commit"
    return 1
  fi
  log "in sync with $commit"
}

log() { echo "fhir-ee-sync: $*" >&2; }

update_repo() {
  if [[ "$GIT_UPDATE" != 1 ]]; then
    return
  fi
  if [[ ! -d "$repo/.git" ]]; then
    git clone --quiet --depth 1 --branch "$BRANCH" "$REPO_URL" "$repo"
  else
    git -C "$repo" fetch --quiet --depth 1 origin "$BRANCH"
    git -C "$repo" reset --quiet --hard FETCH_HEAD
    git -C "$repo" clean --quiet -fdx
  fi
}

# Restore missing sites. Returns 1 if any site could not be restored.
sync_sites() {
  local failed=0 list code name sha url dest
  for list in "$repo"/publications/*/sites.txt; do
    [[ -f "$list" ]] || continue
    code="$(basename "$(dirname "$list")")"
    if [[ ! "$code" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
      log "skipping $list: invalid IG code"; failed=1; continue
    fi
    while read -r name sha url _; do
      [[ -z "$name" || "$name" == \#* ]] && continue
      dest="$sites/$code/$name"
      [[ -d "$dest" ]] && continue
      if [[ ! "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ || "$name" == current ]]; then
        log "$code: invalid site name '$name'"; failed=1; continue
      fi
      if [[ ! "$sha" =~ ^[0-9a-f]{64}$ || "$url" != "$ASSET_URL_PREFIX"* ]]; then
        log "$code/$name: invalid checksum or URL"; failed=1; continue
      fi
      restore_site "$code" "$name" "$sha" "$url" || failed=1
    done <"$list"
  done
  return "$failed"
}

restore_site() {
  local code="$1" name="$2" sha="$3" url="$4" tmp
  mkdir -p "$sites/$code"
  tmp="$(mktemp -d "$sites/$code/.restore.XXXXXX")"
  log "restoring $code/$name"
  if ! curl -fsSL --retry 3 -o "$tmp/site.tgz" "$url"; then
    log "$code/$name: download failed"; rm -rf "$tmp"; return 1
  fi
  if ! echo "$sha  $tmp/site.tgz" | sha256sum --check --quiet --strict -; then
    log "$code/$name: checksum mismatch"; rm -rf "$tmp"; return 1
  fi
  mkdir "$tmp/site"
  if ! tar -xzf "$tmp/site.tgz" -C "$tmp/site" --no-same-owner --no-same-permissions; then
    log "$code/$name: cannot extract"; rm -rf "$tmp"; return 1
  fi
  chmod -R u+rwX,go+rX,go-w "$tmp/site"
  mv "$tmp/site" "$sites/$code/$name"
  rm -rf "$tmp"
}

sync_package_lists() {
  local pl code current
  for pl in "$repo"/publications/*/package-list.json; do
    [[ -f "$pl" ]] || continue
    code="$(basename "$(dirname "$pl")")"
    [[ "$code" =~ ^[a-z0-9][a-z0-9-]*$ ]] || continue
    if ! current="$(jq -r '[.list[] | select(.current == true and .status != "ci-build")][0].version // empty' "$pl")"; then
      log "$code: invalid package-list.json"; continue
    fi
    mkdir -p "$sites/$code"
    install -m 644 "$pl" "$sites/$code/.package-list.json.tmp"
    mv -f "$sites/$code/.package-list.json.tmp" "$sites/$code/package-list.json"
    if [[ -n "$current" && -d "$sites/$code/$current" ]]; then
      if [[ "$(readlink "$sites/$code/current" 2>/dev/null)" != "$current" ]]; then
        ln -sfn "$current" "$sites/$code/.current.tmp"
        mv -Tf "$sites/$code/.current.tmp" "$sites/$code/current"
        log "$code: current -> $current"
      fi
    elif [[ -n "$current" ]]; then
      log "$code: current release $current is not restored yet"
    fi
  done
}

# Rebuild the website when the repository changed. $1 = 1 when all sites are in place.
sync_www() {
  local sites_ok="$1" built new feed=packages/package-feed.xml
  built="$(cat "$state/www.commit" 2>/dev/null || true)"
  if [[ "$built" == "$commit" && -L "$BASE/www" ]]; then
    return
  fi
  new="$BASE/www.$commit"
  rm -rf "$new"
  cp -a "$repo/root" "$new"
  rm -f "$new/$feed"
  if [[ "$sites_ok" == 1 && -f "$repo/root/$feed" ]]; then
    install -m 644 "$repo/root/$feed" "$new/$feed"
  elif [[ -f "$BASE/www/$feed" ]]; then
    log "keeping the previous package feed until all sites are restored"
    install -m 644 "$BASE/www/$feed" "$new/$feed"
  fi
  chmod -R u+rwX,go+rX,go-w "$new"
  ln -sfn "www.$commit" "$BASE/.www.tmp"
  mv -Tf "$BASE/.www.tmp" "$BASE/www"
  # remove older website builds
  find "$BASE" -maxdepth 1 -name 'www.*' ! -name "www.$commit" -exec rm -rf {} +
  if [[ "$sites_ok" == 1 ]]; then
    echo "$commit" >"$state/www.commit"
  fi
  log "website updated to $commit"
}

nginx_trigger() {
  local sum old
  sum="$(cat "$repo"/server/nginx/*.conf "$repo"/locations/*.conf 2>/dev/null | sha256sum | cut -d' ' -f1)"
  old="$(cat "$state/nginx.sha256" 2>/dev/null || true)"
  if [[ "$sum" != "$old" ]]; then
    echo "$sum" >"$state/nginx.sha256"
    date -u +%FT%TZ >"$state/nginx-reload"
    log "nginx configuration changed; reload requested"
  fi
}

main "$@"
exit $?
