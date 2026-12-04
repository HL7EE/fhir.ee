#!/usr/bin/env bash
# Phase 0 (one-time): archive the IG sites that were published by hand on the fhir.ee server.
#
# Every folder under <server>/opt/fhir/fhir.ee/root/packages/<ig>/<name>/ is packed into WORK as
# <code>-<name>.tgz (folder contents, no top-level dir). Only the latest release of each IG (the
# non-CI entry with "current": true in publications/<code>/package-list.json) is uploaded as an
# asset of the GitHub Release "legacy-archive" in HL7EE/fhir.ee; older folders stay in WORK only.
# The uploaded assets with sha256 checksums are written to publications/<code>/sites.txt, which
# the server sync later uses to restore the folders.
#
# Reads from the server only; never changes it.
#
# Usage:
#   tools/migration/archive-legacy.sh --list            show what would be packed and uploaded
#   WORK=/path/to/backup tools/migration/archive-legacy.sh   pack all, upload latest, write sites.txt
set -euo pipefail

REPO="HL7EE/fhir.ee"
TAG="legacy-archive"
HOST="${HOST:-hl7ee}"
SRC="/opt/fhir/fhir.ee/root/packages"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# server folder -> IG code (folder name in publications/)
MAP="ee-base:base mpi:mpi terminology:terminology"

list_names() { # $1 = server folder
  ssh -o BatchMode=yes "$HOST" "cd '$SRC/$1' && for d in */; do echo \"\${d%/}\"; done"
}

latest() { # $1 = IG code -> version of the current release
  python3 -I -c 'import json,sys
pl = json.load(open(sys.argv[1], encoding="utf-8"))
print(next(e["version"] for e in pl["list"] if e.get("current") and e.get("status") != "ci-build"))' \
    "$ROOT/publications/$1/package-list.json"
}

if [[ "${1:-}" == "--list" ]]; then
  for m in $MAP; do
    dir="${m%%:*}"; code="${m##*:}"
    keep="$(latest "$code")"
    for name in $(list_names "$dir"); do
      if [[ "$name" == "$keep" ]]; then where="WORK + GitHub"; else where="WORK only"; fi
      echo "$dir/$name -> $code-$name.tgz ($where)"
    done
  done
  exit 0
fi

: "${WORK:?set WORK to a scratch directory for the downloaded archives}"
mkdir -p "$WORK"

if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" --repo "$REPO" --target main --latest=false \
    --title "Legacy archive of IG sites published before the publication pipeline" \
    --notes "Latest release of each IG published by hand on fhir.ee before $(date +%Y-%m-%d). Checksums in publications/<code>/sites.txt. Do not change or delete these assets."
fi
existing="$(gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name')"

for m in $MAP; do
  dir="${m%%:*}"; code="${m##*:}"
  out="$ROOT/publications/$code/sites.txt"
  mkdir -p "$(dirname "$out")"
  keep="$(latest "$code")"
  tmp="$(mktemp)"
  for name in $(list_names "$dir"); do
    asset="$code-$name.tgz"
    file="$WORK/$asset"
    if grep -qx "$asset" <<<"$existing"; then
      if [[ ! -f "$file" ]]; then
        echo "downloading existing asset $asset"
        gh release download "$TAG" --repo "$REPO" --pattern "$asset" --dir "$WORK"
      fi
    else
      if [[ ! -f "$file" ]]; then
        echo "packing $dir/$name"
        ssh -o BatchMode=yes "$HOST" "tar -C '$SRC/$dir/$name' -czf - ." >"$file.part"
        mv "$file.part" "$file"
      fi
      if [[ "$name" == "$keep" ]]; then
        echo "uploading $asset"
        gh release upload "$TAG" "$file" --repo "$REPO"
      fi
    fi
    if [[ "$name" == "$keep" ]]; then
      sha="$(shasum -a 256 "$file" | cut -d' ' -f1)"
      echo "$name $sha https://github.com/$REPO/releases/download/$TAG/$asset" >>"$tmp"
    fi
  done
  (cd "$WORK" && shasum -a 256 "$code"-*.tgz) >"$WORK/$code.sha256"
  {
    echo "# <name> <sha256> <url> - published site folders, restored to /srv/fhir.ee/ig/$code/<name>/"
    sort "$tmp"
  } >"$out"
  rm -f "$tmp"
  echo "wrote $out"
done
