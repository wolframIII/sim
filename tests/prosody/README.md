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
client checks stable stanza IDs and XEP-0359 origin IDs, deliberately receives
each DM/room reply twice, and applies recipient-side idempotence keyed by
sender plus origin ID. It confirms one unique delivery per reply and keeps
private markers out of room output. The fixture sets Prosody to request a
stream-management acknowledgment for queued stanzas; the client records
nbxmpp sending the corresponding XEP-0198 `<a/>` response after recovered
egress. It then drops the client's TCP connection without a graceful XMPP
stream close and reconnects the same nbxmpp session, requiring an XEP-0198
`<resumed/>` outcome. A final host SQLite read verifies the outbox rows and
handoff flags persisted.

The outbox flag records that Prosody accepted the stanza for routing; it does
not mean the XMPP stream or a human acknowledged receipt. The test observes the
client's SM acknowledgment response separately and exercises same-session
resumption after an abrupt TCP drop. It does not prove server-side durable
receipt of the client ack, Gajim's duplicate/resumption behavior, or
exactly-once delivery. The synthetic test consumer's duplicate filter is only
an application-level regression. The container uses its own SQLite database
and an internal-only Podman network. The smoke remains optional and is not part
of GitHub Actions, which runs without Podman or nbxmpp.

`bash tests/prosody/verify-dbi-store.sh` creates a synthetic database through
the playable CLI, takes a consistent SQLite backup, and opens the copy with Lua
DBI. It checks replay of both personas and room state, private-memory
projection, duplicate suppression, a new typed DM/outbox write and stable
delivery IDs; a host check confirms the original CLI database is unchanged.
The Python bridge then reopens the DBI-written copy through the actual Lua
store contract, verifies replay/privacy/dedupe/room filtering, tests transaction
rollback, writes and acknowledges a new DM, and creates a SQLite backup. A
separate DBI container reopens that backup and confirms replay, private state,
receipts and pending outbox rows. The test also covers legacy-schema migration,
DBI rollback and quiesced backup-copy/restore. It requires the cached Prosody
image and does not install or pull packages. These are closed-database copies
after writers stop; online backup while writers are active is untested.

## TLS fixture

The loopback runner now generates a disposable certificate for `sim.invalid`,
requires STARTTLS, and supplies its CA to the nbxmpp client through a
process-local Gio TLS database. It checks the listener with OpenSSL and
requires a wrong hostname to fail before exercising the existing restart,
private DM, room and duplicate-delivery checks. OpenSSL and GNU timeout are
additional prerequisites. No host trust store is modified.

This container fixture uses its own Prosody configuration. It does not boot
cloud-init or prove the rendered VM seed works. The seed rendering and
startup failure tests run separately with `python3 tests/verify_seed_startup.py`
and `python3 tests/verify_guest_services.py`.

The runner passes its synthetic Prosody configuration through
`deploy/render-seed.py` via `render-fixture-config.py` and uses the extracted
configuration in the container. The container starts Prosody directly.
This exercises configuration composition and the existing Lua persistence
and reply checks. It does not boot cloud-init or execute systemd startup.
