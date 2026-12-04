#!/usr/bin/env bash
# Phase 0 (one-time): archive the IG sites that were published by hand on the fhir.ee server.
#
# Every folder under <server>/opt/fhir/fhir.ee/root/packages/<ig>/<name>/ is packed as
# <code>-<name>.tgz (folder contents, no top-level dir) and uploaded as an asset of the GitHub
# Release "legacy-archive" in HL7EE/fhir.ee. The asset list with sha256 checksums is written to
# publications/<code>/sites.txt, which the server sync later uses to restore the folders.
#
# Reads from the server only; never changes it.
#
# Usage:
#   tools/migration/archive-legacy.sh --list               show what would be archived
#   WORK=/path/to/scratch tools/migration/archive-legacy.sh  download, upload, write sites.txt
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

if [[ "${1:-}" == "--list" ]]; then
  for m in $MAP; do
    dir="${m%%:*}"; code="${m##*:}"
    for name in $(list_names "$dir"); do echo "$dir/$name -> $code-$name.tgz"; done
  done
  exit 0
fi

: "${WORK:?set WORK to a scratch directory for the downloaded archives}"
mkdir -p "$WORK"

if ! gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release create "$TAG" --repo "$REPO" --target main --latest=false \
    --title "Legacy archive of IG sites published before the publication pipeline" \
    --notes "Sites published by hand on fhir.ee before $(date +%Y-%m-%d). One asset per published folder; checksums in publications/<code>/sites.txt. Do not change or delete these assets."
fi
existing="$(gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name')"

for m in $MAP; do
  dir="${m%%:*}"; code="${m##*:}"
  out="$ROOT/publications/$code/sites.txt"
  mkdir -p "$(dirname "$out")"
  tmp="$(mktemp)"
  for name in $(list_names "$dir"); do
    asset="$code-$name.tgz"
    file="$WORK/$asset"
    if ! grep -qx "$asset" <<<"$existing"; then
      echo "packing $dir/$name"
      ssh -o BatchMode=yes "$HOST" "tar -C '$SRC/$dir/$name' -czf - ." >"$file.part"
      mv "$file.part" "$file"
      gh release upload "$TAG" "$file" --repo "$REPO"
    elif [[ ! -f "$file" ]]; then
      echo "downloading existing asset $asset"
      gh release download "$TAG" --repo "$REPO" --pattern "$asset" --dir "$WORK"
    fi
    sha="$(shasum -a 256 "$file" | cut -d' ' -f1)"
    echo "$name $sha https://github.com/$REPO/releases/download/$TAG/$asset" >>"$tmp"
  done
  {
    echo "# <name> <sha256> <url> - published site folders, restored to /srv/fhir.ee/ig/$code/<name>/"
    sort "$tmp"
  } >"$out"
  rm -f "$tmp"
  echo "wrote $out"
done
