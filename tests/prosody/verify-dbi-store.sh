#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
image="${SCENESIM_PROSODY_IMAGE:-docker.io/prosodyim/prosody:13.0}"
container="scenesim-dbi-store-$$"
cli_source="$repo_root/work/dbi-cli-source-$$.sqlite3"
cli_copy="$repo_root/work/dbi-cli-copy-$$.sqlite3"
cli_after="$repo_root/work/dbi-cli-after-$$.sqlite3"

command -v podman >/dev/null || { echo "FAIL: podman is required" >&2; exit 2; }
podman image exists "$image" || {
  echo "FAIL: $image is not already cached; this test does not pull images" >&2
  exit 2
}

cleanup() {
  podman rm -f "$container" >/dev/null 2>&1 || true
  for path in "$cli_source" "$cli_copy" "$cli_after"; do
    rm -f -- "$path" "$path-wal" "$path-shm"
  done
}
trap cleanup EXIT INT TERM

mkdir -p "$repo_root/work"
python3 "$repo_root/tests/prosody/create-playable-cli-db.py" "$cli_source" "$cli_copy"

podman create --pull=never --network none --name "$container" \
  --entrypoint lua "$image" /tmp/verify-dbi-store.lua \
  /tmp/scenesim-dbi-store.sqlite3 /tmp/cli-db.sqlite3 >/dev/null
podman cp "$repo_root/typed" "$container:/tmp" >/dev/null
podman cp "$repo_root/tests/prosody/verify-dbi-store.lua" "$container:/tmp/verify-dbi-store.lua" >/dev/null
podman cp "$cli_copy" "$container:/tmp/cli-db.sqlite3" >/dev/null
podman start --attach "$container"
podman cp "$container:/tmp/cli-db.sqlite3" "$cli_after" >/dev/null
python3 "$repo_root/tests/prosody/verify-playable-cli-db-copy.py" "$cli_source" "$cli_after"
