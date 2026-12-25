# Guest service startup

`guest-services.sh` checks Prosody configuration, enables and restarts the service, and verifies that it is active. Run it inside the dedicated guest after installing packages, configuration and certificates. It reports the failing stage and exits on error.

The offline test `python3 tests/verify_guest_services.py` substitutes command fixtures and checks ordering and failure propagation. It does not verify a real guest, TLS, XMPP delivery or Gajim. The existing VM seed has not been changed to invoke this script. Integrating it requires a reviewed seed update and the existing authorized guest recovery procedure.

## Rendering the startup sequence

Run `python3 deploy/render-seed.py TEMPLATE` to emit a cloud-config document to stdout. Supply the existing SceneSim template with its firstboot script and expected Prosody service sequence. The renderer rejects unknown sequences and already-rendered input. Review the output privately because templates may contain sensitive configuration.

The generated firstboot invokes the startup helper after configuration and firewall setup, then checks the local XMPP STARTTLS listener with the guest CA and hostname verification. A failed check exits firstboot. The renderer does not apply the seed to any VM.

Run `python3 tests/verify_seed_startup.py` for deterministic rendering and mocked failure checks. These tests do not establish live TLS or Gajim acceptance.

## SEM32 scene capabilities

The pinned draft profile assigns codes to linguistic elements. It does not
assign public SceneSim event meanings. The SceneSim adapter currently reviews
one public concept. Query `bridge.capabilities(profile_id)` to obtain the
supported concepts, or receive an unsupported-profile error. Unknown concepts,
stale revisions and duplicate event IDs remain rejected.

A second cue requires a reviewed canonical meaning and surface mapping,
verified encoding and decoding against the pinned profile, and explicit
approval of its public visibility. A new profile revision requires its own
compatibility review. Vocabulary entries alone cannot supply those decisions.
