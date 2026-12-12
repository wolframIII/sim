# SceneSim

A local character-chat prototype with two adults, Mina and Ren, in a café. The Scene role sets the initial public beat; ordinary private turns reuse it while the addressed Character replies. This fixture uses deterministic responses by default, not a live model.

Persona names, adult ages, voice styles, and initial moods are authored in `config/personas.yaml`. Run `python3 scripts/generate_persona_data.py` after edits to validate the exact two-persona schema and refresh `typed/persona_data.lua`; the Lua runtime uses this small generated module and needs no YAML parser. CI checks the generated file is current. Validate it with `python3 tests/verify_persona_config.py`.

From the project directory, with Lua 5.4 and Python 3:

```sh
mkdir -p work
/usr/bin/lua scripts/play_fixture.lua
```

Try `/dm mina What are you drawing?`, `/dm ren Can I see the sketch?`, `/invite mina coffee next Saturday`, `/invite ren visit the art gallery`, `/invitations`, and `/privacy`. The deterministic fixture explicitly accepts Mina's invitation and declines Ren's; malformed or unsupported Character actions leave the invitation open. Dialogue alone never changes invitation state or relationship scores. Use `/room` for a shared message and `/roomlog` to see the last 50 shared turns, without DMs or private memories. Use `/quit` to save. To reopen the same session, pass `--db` followed by the printed SQLite path. Session files belong under `work/` and are not source files.

Run the self-contained PR checks through GitHub Actions. Locally, run `/usr/bin/lua tests/verify.lua`, `/usr/bin/lua tests/verify_inference_queue.lua`, `/usr/bin/lua tests/verify_sem32_beat.lua`, `/usr/bin/lua tests/verify_sem32_turn.lua work/sem32-turn.sqlite3`, `/usr/bin/lua tests/verify_dcbm_provider_adapter.lua work/provider-adapter.sqlite3`, `/usr/bin/lua tests/verify_xmpp_ingress.lua work/xmpp-ingress.sqlite3`, `python3 tests/verify_playable_cli.py`, `python3 tests/verify_provider_deadline.py`, `python3 tests/verify_local_http_provider.py`, `python3 tests/verify_lua_http_provider.py`, `python3 tests/verify_xmpp_fixture.py`, and `python3 tests/verify_sqlite_bridge_migration.py`. The first HTTP test checks the Python `/completion` contract against a loopback fake; the Lua HTTP integration test runs the actual CLI through the DCBM adapter, fixed local bridge, Python HTTP client, and synthetic `/completion` service, including both persona prompts, serial Scene/Character order, timeout/error fallback, and SQLite reopen. Both use fake inference responses and never start or download a model. The queue test verifies bounded FIFO admission, one active task, and slot release. The SEM32 tests load the pinned DCBM semantic snapshot in `vendor/dcbm`; they verify one public cue only, not a complete SceneSim event mapping. The provider adapter test uses DCBM's bounded Lua provider contract with an in-process fake, verifies thrown-provider fallback and serial-slot recovery, and does not start a model. The XMPP ingress test normalizes synthetic stanzas through the game engine and SQLite outbox. The migration test upgrades an older outbox schema while preserving pending stable IDs and adding the persona field. For a real-protocol smoke check, `bash tests/prosody/run-loopback.sh` starts a disposable, isolated Prosody container and connects with nbxmpp when Podman, its cached image, PyGObject, GLib and nbxmpp are already available. That smoke test uses Lua DBI and the typed SQLite schema, verifies a pending DM survives a Prosody restart and is delivered with the same stable ID, then checks a second persona DM and room reply with private-marker protection. Its persisted acknowledgment records handoff to Prosody's router, not XMPP stream or human receipt. It does not prove recipient-side deduplication, Gajim behavior or production reachability. Run `bash tests/prosody/verify-dbi-store.sh` for reciprocal CLI/Python-bridge/Lua-DBI store parity, replay/privacy/dedupe, rollback and acknowledgment, plus backup/restore on the DBI- and bridge-updated copy. It uses a cached Prosody image and does not install or pull packages. [Architecture](ARCHITECTURE.md) documents the two roles, private state, and the SEM32 seam. The [architecture plan](ARCHITECTURE_PLAN.md) records source compatibility, FX preflight evidence and sequenced gates. No VM, DNS, model service or persistent XMPP service is deployed by these fixtures.
# Invitation action checks

Run `/usr/bin/lua tests/verify_invitation.lua work/invitations.sqlite3` for malformed-action rejection, deterministic fallback, open invitation state, and unchanged relationship scores.
Run `python3 tests/verify_model_invitation.py` for accept, decline, explicit-open, untagged-open and malformed-action behavior through the local HTTP provider boundary, including privacy and SQLite replay. The model endpoint is a loopback fake; this does not evaluate a real model.

## Local model quality run

`scripts/evaluate_model_quality.py` runs six matched synthetic café cases (three messages, each sent to both personas) against an already-running endpoint at `127.0.0.1:8080`. It requires `SCENESIM_PROVIDER_TOKEN` plus operator-supplied model ID and artifact SHA-256. For example, after starting a locally available model endpoint:

```sh
python3 scripts/evaluate_model_quality.py --model-id local-candidate --model-sha256 REPLACE_WITH_64_HEX_SHA --report work/model-quality.yaml
```

The report contains mechanical fallback, exact-echo, privacy, scene novelty, persona-distinction and latency metrics, but no prompts or completions. It is exploratory and requires blind human review on `--show-local-review` before any model can qualify. This is not a model launcher and does not download weights.
