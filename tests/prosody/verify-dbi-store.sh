#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
image="${SCENESIM_PROSODY_IMAGE:-docker.io/prosodyim/prosody:13.0}"
container="scenesim-dbi-store-$$"

command -v podman >/dev/null || { echo "FAIL: podman is required" >&2; exit 2; }
podman image exists "$image" || {
  echo "FAIL: $image is not already cached; this test does not pull images" >&2
  exit 2
}

cleanup() { podman rm -f "$container" >/dev/null 2>&1 || true; }
trap cleanup EXIT INT TERM

podman create --pull=never --network none --name "$container" \
  --entrypoint lua "$image" /tmp/verify-dbi-store.lua /tmp/scenesim-dbi-store.sqlite3 >/dev/null
podman cp "$repo_root/typed" "$container:/tmp" >/dev/null
podman cp "$repo_root/tests/prosody/verify-dbi-store.lua" "$container:/tmp/verify-dbi-store.lua" >/dev/null
podman start --attach "$container"
