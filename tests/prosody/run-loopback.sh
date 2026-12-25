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
db_dir="$(mktemp -d "${TMPDIR:-/tmp}/scenesim-prosody-db.XXXXXX")"

cleanup() {
  local status=$?
  python3 -c 'from pathlib import Path; import sys; Path(sys.argv[1]).unlink(missing_ok=True)' "$config"
  podman rm -f "$container" >/dev/null 2>&1 || true
  podman network rm "$network" >/dev/null 2>&1 || true
  python3 -c 'from pathlib import Path; import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$db_dir"
  return "$status"
}
trap cleanup EXIT INT TERM

podman network create --internal "$network" >/dev/null
podman create --pull=never --name "$container" --network "$network" \
  --publish "127.0.0.1:${port}:5222" "$image" prosody -F >/dev/null

# Synthetic certificate exists only for this disposable test.
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=sim.invalid' \
  -addext 'subjectAltName=DNS:sim.invalid' -keyout "$db_dir/key.pem" \
  -out "$db_dir/ca.pem" >/dev/null 2>&1
chmod 0644 "$db_dir/key.pem"
podman cp "$db_dir/key.pem" "${container}:/tmp/scenesim-fixture-key.pem"
podman cp "$db_dir/ca.pem" "${container}:/tmp/scenesim-fixture-ca.pem"
export SCENESIM_FIXTURE_CA="$db_dir/ca.pem"
cat >"$config" <<'LUA'
daemonize = false
pidfile = "/tmp/prosody.pid"
data_path = "/var/lib/prosody"
plugin_paths = { "/tmp" }
interfaces = { "0.0.0.0" }
c2s_ports = { 5222 }
s2s_ports = {}
allow_unencrypted_plain_auth = false
c2s_require_encryption = true
log = { info = "/dev/stderr", error = "/dev/stderr" }
prosodyctl_service_warnings = false
scenesim_db_path = "/var/lib/prosody/scenesim.sqlite3"
scenesim_test_defer_first_dm = true
scenesim_test_duplicate_delivery = true
smacks_max_unacked_stanzas = 0
VirtualHost "sim.invalid"
  authentication = "internal_hashed"
  ssl = { key = "/tmp/scenesim-fixture-key.pem", certificate = "/tmp/scenesim-fixture-ca.pem" }
  modules_enabled = {
    "roster", "saslauth", "tls", "disco", "ping", "private",
    "vcard", "carbons", "pep", "smacks", "scenesim_fixture"
  }
Component "rooms.sim.invalid" "muc"
  name = "SceneSim Loopback Fixture"
  restrict_room_creation = "local"
  modules_enabled = { "scenesim_fixture" }
LUA
python3 "$repo_root/tests/prosody/render-fixture-config.py" "$config" > "$db_dir/rendered.cfg.lua"
podman cp "$db_dir/rendered.cfg.lua" "${container}:/etc/prosody/prosody.cfg.lua"
podman cp "$repo_root/tests/prosody/mod_scenesim_fixture.lua" "${container}:/tmp/"
podman cp "$repo_root/tests/prosody/verify-pending.lua" "${container}:/tmp/verify-pending.lua"
podman cp "$repo_root/tests/prosody/report-outbox.lua" "$container:/tmp/report-outbox.lua"
cp -a "$repo_root/typed" "$db_dir/typed"
chmod -R a+rX "$db_dir/typed"
podman cp "$db_dir/typed" "${container}:/tmp/"
podman start "$container" >/dev/null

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
# Verify the published listener with the fixture CA, then require a hostname mismatch to fail.
timeout 15s openssl s_client -starttls xmpp -connect "127.0.0.1:$port" \
  -xmpphost sim.invalid -verify_hostname sim.invalid -verify_return_error \
  -CAfile "$SCENESIM_FIXTURE_CA" </dev/null >/dev/null 2>&1 || {
  echo "FAIL: fixture STARTTLS verification failed" >&2
  exit 1
}
if timeout 15s openssl s_client -starttls xmpp -connect "127.0.0.1:$port" \
  -xmpphost sim.invalid -verify_hostname wrong.invalid -verify_return_error \
  -CAfile "$SCENESIM_FIXTURE_CA" </dev/null >/dev/null 2>&1; then
  echo "FAIL: incorrect TLS hostname was accepted" >&2
  exit 1
fi
podman exec "$container" prosodyctl register player sim.invalid "$password" >/dev/null
podman exec "$container" prosodyctl register mina sim.invalid "$password" >/dev/null
podman exec "$container" prosodyctl register ren sim.invalid "$password" >/dev/null
python3 "$repo_root/tests/prosody/client.py" "$port" seed
podman logs --tail 80 "$container" >&2
if ! podman exec "$container" lua /tmp/verify-pending.lua \
  /var/lib/prosody/scenesim.sqlite3 'xmpp-dm-mina-restart-seed:dm:player'; then
  podman logs --tail 120 "$container" >&2
  podman exec "$container" sh -c 'ls -la /var/lib/prosody /tmp /tmp/typed 2>&1; sed -n "1,80p" /etc/prosody/prosody.cfg.lua' >&2 || true
  podman exec "$container" prosodyctl about 2>&1 | tail -n 25 >&2 || true
  exit 1
fi
podman stop --time 10 "$container" >/dev/null
podman start "$container" >/dev/null
for _ in $(seq 1 50); do
  if podman exec "$container" prosodyctl status >/dev/null 2>&1; then break; fi
  sleep 0.1
done
if ! python3 "$repo_root/tests/prosody/client.py" "$port" recover; then
  podman logs --tail 120 "$container" >&2
  podman exec "$container" lua /tmp/report-outbox.lua /var/lib/prosody/scenesim.sqlite3 >&2 || true
  exit 1
fi
podman stop --time 10 "$container" >/dev/null
podman cp "$container:/var/lib/prosody/scenesim.sqlite3" "$db_dir/scenesim.sqlite3" >/dev/null
python3 "$repo_root/tests/prosody/verify-recovered-outbox.py" "$db_dir/scenesim.sqlite3"
