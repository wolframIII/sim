#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
image="${SCENESIM_PROSODY_IMAGE:-docker.io/prosodyim/prosody:13.0}"
network="scenesim-loopback-$$"
container="scenesim-prosody-$$"
password="fixture-only-pass"
config="${TMPDIR:-/tmp}/scenesim-prosody-$$.cfg.lua"

command -v podman >/dev/null || { echo "FAIL: podman is required" >&2; exit 2; }
podman image exists "$image" || {
  echo "FAIL: $image is not already cached; this test does not pull images" >&2
  exit 2
}
python3 -c 'import gi; from gi.repository import GLib; import nbxmpp' || {
  echo "FAIL: system Python needs PyGObject, GLib and nbxmpp" >&2
  exit 2
}
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"

cleanup() {
  local status=$?
  python3 -c 'from pathlib import Path; import sys; Path(sys.argv[1]).unlink(missing_ok=True)' "$config"
  podman rm -f "$container" >/dev/null 2>&1 || true
  podman network rm "$network" >/dev/null 2>&1 || true
  return "$status"
}
trap cleanup EXIT INT TERM

podman network create --internal "$network" >/dev/null
podman create --pull=never --name "$container" --network "$network" \
  --publish "127.0.0.1:${port}:5222" --entrypoint /usr/bin/sleep "$image" 3600 >/dev/null
podman start "$container" >/dev/null

cat >"$config" <<'LUA'
daemonize = false
pidfile = "/tmp/prosody.pid"
data_path = "/var/lib/prosody"
plugin_paths = { "/scenesim-modules" }
interfaces = { "0.0.0.0" }
c2s_ports = { 5222 }
s2s_ports = {}
allow_unencrypted_plain_auth = true
c2s_require_encryption = false
log = { info = "/dev/stderr", error = "/dev/stderr" }
VirtualHost "sim.invalid"
  authentication = "internal_hashed"
  allow_unencrypted_plain_auth = true
  modules_enabled = {
    "roster", "saslauth", "tls", "disco", "ping", "private",
    "vcard", "carbons", "pep", "smacks", "scenesim_fixture"
  }
Component "rooms.sim.invalid" "muc"
  name = "SceneSim Loopback Fixture"
  restrict_room_creation = "local"
  modules_enabled = { "scenesim_fixture" }
LUA
podman cp "$config" "${container}:/etc/prosody/prosody.cfg.lua"
podman exec "$container" mkdir -p /scenesim-modules /scenesim-lib/typed
podman cp "$repo_root/tests/prosody/mod_scenesim_fixture.lua" "${container}:/scenesim-modules/"
for source in engine.lua fixture_provider.lua inference_queue.lua personas.lua xmpp_ingress.lua; do
  podman cp "$repo_root/typed/$source" "${container}:/scenesim-lib/typed/"
done
podman exec "$container" chown -R prosody:prosody /scenesim-modules /scenesim-lib
podman exec -d "$container" /entrypoint.sh prosody -F >/dev/null

for _ in $(seq 1 50); do
  state="$(podman inspect --format '{{.State.Status}}' "$container")"
  if [[ "$state" != running ]]; then
    podman logs --tail 60 "$container" >&2
    echo "FAIL: disposable Prosody container stopped during startup" >&2
    exit 1
  fi
  if podman exec "$container" prosodyctl status >/dev/null 2>&1; then break; fi
  sleep 0.1
done
podman exec "$container" prosodyctl register player sim.invalid "$password" >/dev/null
podman exec "$container" prosodyctl register mina sim.invalid "$password" >/dev/null
podman exec "$container" prosodyctl register ren sim.invalid "$password" >/dev/null
python3 "$repo_root/tests/prosody/client.py" "$port"
