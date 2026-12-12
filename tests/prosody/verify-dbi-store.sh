#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
image="${SCENESIM_PROSODY_IMAGE:-docker.io/prosodyim/prosody:13.0}"
container="scenesim-dbi-store-$$"
restore_container="scenesim-dbi-restore-$$"
cli_source="$repo_root/work/dbi-cli-source-$$.sqlite3"
cli_copy="$repo_root/work/dbi-cli-copy-$$.sqlite3"
cli_after="$repo_root/work/dbi-cli-after-$$.sqlite3"
python_backup="$repo_root/work/dbi-python-backup-$$.sqlite3"

command -v podman >/dev/null || { echo "FAIL: podman is required" >&2; exit 2; }
podman image exists "$image" || {
  echo "FAIL: $image is not already cached; this test does not pull images" >&2
  exit 2
}

cleanup() {
  podman rm -f "$container" >/dev/null 2>&1 || true
  podman rm -f "$restore_container" >/dev/null 2>&1 || true
  for path in "$cli_source" "$cli_copy" "$cli_after" "$python_backup"; do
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
python3 "$repo_root/tests/prosody/verify-python-bridge-dbi-copy.py" "$cli_after" "$python_backup"

podman create --pull=never --network none --name "$restore_container" \
  --entrypoint lua "$image" /tmp/verify-dbi-reopens-python-copy.lua \
  /tmp/python-backup.sqlite3 >/dev/null
podman cp "$repo_root/typed" "$restore_container:/tmp" >/dev/null
podman cp "$repo_root/tests/prosody/verify-dbi-reopens-python-copy.lua" \
  "$restore_container:/tmp/verify-dbi-reopens-python-copy.lua" >/dev/null
podman cp "$python_backup" "$restore_container:/tmp/python-backup.sqlite3" >/dev/null
podman start --attach "$restore_container"
