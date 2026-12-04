#!/usr/bin/env bash
# Container entrypoint: make sure the repository clone exists, then run the sync script from the
# clone every $INTERVAL seconds. ONCE=1 runs a single cycle and exits with its status.
set -uo pipefail

BASE="${BASE:-/srv/fhir.ee}"
REPO_URL="${REPO_URL:-https://github.com/HL7EE/fhir.ee.git}"
BRANCH="${BRANCH:-main}"
INTERVAL="${INTERVAL:-300}"
ONCE="${ONCE:-0}"
export BASE REPO_URL BRANCH

trap 'exit 0' TERM INT

while true; do
  if [[ ! -d "$BASE/repo/.git" ]]; then
    echo "fhir-ee-sync: cloning $REPO_URL ($BRANCH)" >&2
    git clone --quiet --depth 1 --branch "$BRANCH" "$REPO_URL" "$BASE/repo" || echo "fhir-ee-sync: clone failed" >&2
  fi
  status=1
  if [[ -f "$BASE/repo/server/sync/fhir-ee-sync.sh" ]]; then
    bash "$BASE/repo/server/sync/fhir-ee-sync.sh"
    status=$?
  else
    echo "fhir-ee-sync: $BASE/repo/server/sync/fhir-ee-sync.sh not found" >&2
  fi
  if [[ "$ONCE" == 1 ]]; then
    exit "$status"
  fi
  sleep "$INTERVAL" &
  wait $!
done
