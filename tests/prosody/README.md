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
Lua engine, deterministic provider, and Lua DBI SQLite adapter. It commits a DM
to the typed SQLite outbox, verifies that the row is still pending, stops and
restarts the Prosody process, then sends a new DM to drain the saved row. The
client checks the recovered stanza's stable ID, receives the new DM and a room
reply, and confirms that private markers do not enter room output. A final host
SQLite read verifies the outbox rows and handoff flags persisted.

The outbox flag records that Prosody accepted the stanza for routing; it does
not mean the XMPP stream or a human acknowledged receipt. This test observes the
client receive the messages separately and does not establish exactly-once
delivery. The container uses its own SQLite database and an internal-only
Podman network. The smoke remains optional and is not part of GitHub Actions,
which runs without Podman or nbxmpp.

`bash tests/prosody/verify-dbi-store.sh` checks the Lua DBI schema migration,
transaction rollback, privacy projection, close/reopen replay, a quiesced
SQLite backup-copy/restore with pending stable-ID rows, and repeat delivery
acknowledgment. It requires the cached Prosody image and does not install or
pull packages. The file-copy check is taken after a WAL checkpoint; it does not
test an online backup while writers are active.
