# Disposable Prosody smoke test

Run `bash tests/prosody/run-loopback.sh` on a host that already has Podman, the
`docker.io/prosodyim/prosody:13.0` image, and system Python modules PyGObject,
GLib and nbxmpp. The script does not install or pull anything. It creates a
temporary Podman network marked `--internal`, publishes a randomly chosen port
on `127.0.0.1` only, registers synthetic accounts in the disposable container,
and removes the container and network when it exits. The test password is a
fixture literal and must never be reused.
The synthetic account uses unencrypted test-only SASL inside the disposable
container; the host port is bound to loopback and the container network is
internal to Podman.

The test exercises the real Prosody stanza hooks and nbxmpp client against the
Lua engine and deterministic provider. It checks a DM reply, a room reply, and
that the room reply contains none of the synthetic private markers. The fixture
uses in-memory state: SQLite persistence and replay remain covered by the
offline suites. This smoke test is optional and is not part of GitHub Actions,
which runs without Podman or nbxmpp.
