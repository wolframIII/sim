# SceneSim

A local character-chat prototype with two adults, Mina and Ren, in a café. The Scene role sets the initial public beat; ordinary private turns reuse it while the addressed Character replies. This fixture uses deterministic responses by default, not a live model.

Persona names, adult ages, voice styles, and initial moods are authored in `config/personas.yaml`. Run `python3 scripts/generate_persona_data.py` after edits to validate the exact two-persona schema and refresh `typed/persona_data.lua`; the Lua runtime uses this small generated module and needs no YAML parser. CI checks the generated file is current. Validate it with `python3 tests/verify_persona_config.py`.

From the project directory, with Lua 5.4 and Python 3:

```sh
mkdir -p work
/usr/bin/lua scripts/play_fixture.lua
```

Try `/dm mina What are you drawing?`, `/dm ren Can I see the sketch?`, `/invite mina coffee next Saturday`, `/invite ren visit the art gallery`, `/invitations`, and `/privacy`. The deterministic fixture explicitly accepts Mina's invitation and declines Ren's; malformed or unsupported Character actions leave the invitation open. Dialogue alone never changes invitation state or relationship scores. Use `/room` for a shared message and `/roomlog` to see the last 50 shared turns, without DMs or private memories. Use `/quit` to save. To reopen the same session, pass `--db` followed by the printed SQLite path. Session files belong under `work/` and are not source files.

Run the self-contained PR checks through GitHub Actions. Locally, run `/usr/bin/lua tests/verify.lua`, `/usr/bin/lua tests/verify_inference_queue.lua`, `/usr/bin/lua tests/verify_sem32_beat.lua`, `/usr/bin/lua tests/verify_sem32_turn.lua work/sem32-turn.sqlite3`, `/usr/bin/lua tests/verify_dcbm_provider_adapter.lua work/provider-adapter.sqlite3`, `/usr/bin/lua tests/verify_xmpp_ingress.lua work/xmpp-ingress.sqlite3`, `python3 tests/verify_playable_cli.py`, `python3 tests/verify_provider_deadline.py`, `python3 tests/verify_local_http_provider.py`, `python3 tests/verify_lua_http_provider.py`, `python3 tests/verify_model_invitation.py`, `python3 tests/verify_model_quality_runner.py`, `python3 tests/verify_persona_config.py`, `python3 tests/verify_xmpp_fixture.py`, and `python3 tests/verify_sqlite_bridge_migration.py`. The first HTTP test checks the Python `/completion` contract against a loopback fake; the Lua HTTP integration test runs the actual CLI through the DCBM adapter, fixed local bridge, Python HTTP client, and synthetic `/completion` service, including both persona prompts, serial Scene/Character order, timeout/error fallback, and SQLite reopen. Both use fake inference responses and never start or download a model. The queue test verifies bounded FIFO admission, one active task, and slot release. The SEM32 tests load the pinned DCBM semantic snapshot in `vendor/dcbm`; they verify one public cue only, not a complete SceneSim event mapping. The provider adapter test uses DCBM's bounded Lua provider contract with an in-process fake, verifies thrown-provider fallback and serial-slot recovery, and does not start a model. The XMPP ingress test normalizes synthetic stanzas through the game engine and SQLite outbox. The migration test upgrades an older outbox schema while preserving pending stable IDs and adding the persona field. For a real-protocol smoke check, `bash tests/prosody/run-loopback.sh` starts a disposable, isolated Prosody container and connects with nbxmpp when Podman, its cached image, PyGObject, GLib and nbxmpp are already available. That smoke test uses Lua DBI and the typed SQLite schema, verifies a pending DM survives a Prosody restart, then receives two DM replies and a room reply. It deliberately repeats each reply with the same XEP-0359 origin ID; the synthetic client consumer keeps one delivery per sender/origin pair. Prosody requests a Stream Management acknowledgment, which nbxmpp answers with `<a/>`; the same session then resumes after an abrupt TCP drop. The persisted SQLite flag still records only handoff to Prosody's router. The smoke does not prove Gajim behavior, durable receipt of the client ack or production reachability. Run `bash tests/prosody/verify-dbi-store.sh` for reciprocal CLI/Python-bridge/Lua-DBI store parity, replay/privacy/dedupe, rollback and acknowledgment, plus backup/restore on the DBI- and bridge-updated copy. It uses a cached Prosody image and does not install or pull packages. [Architecture](ARCHITECTURE.md) documents the two roles, private state, and the SEM32 seam. The [architecture plan](ARCHITECTURE_PLAN.md) records source compatibility, FX preflight evidence and sequenced gates. No VM, DNS, model service or persistent XMPP service is deployed by these fixtures.
# Invitation action checks

Run `/usr/bin/lua tests/verify_invitation.lua work/invitations.sqlite3` for malformed-action rejection, deterministic fallback, open invitation state, and unchanged relationship scores.
Run `python3 tests/verify_model_invitation.py` for accept, decline, explicit-open, untagged-open and malformed-action behavior through the local HTTP provider boundary, including privacy and SQLite replay. The model endpoint is a loopback fake; this does not evaluate a real model.

## Optional Lua DBI CLI path

The playable CLI defaults to the Python SQLite bridge. Set `SCENESIM_STORE_BACKEND=lua-dbi` to use `typed.sqlite_dbi_store` when Lua DBI with SQLite support is available. `python3 tests/verify_dbi_playable_cli.py` exercises the actual CLI, DM/room privacy, integrity and a second-process SQLite reopen in the already-cached Prosody image with container networking disabled. It does not install a host package or pull an image. The production runtime packaging decision remains open.

## Local model quality run

`scripts/evaluate_model_quality.py` runs eight matched synthetic café cases (four messages, each sent to both personas), including an explicit casual-boundary preference, against an already-running endpoint at `127.0.0.1:8080`. It requires `SCENESIM_PROVIDER_TOKEN` plus operator-supplied model ID and artifact SHA-256. For example, after starting a locally available model endpoint:

```sh
python3 scripts/evaluate_model_quality.py --model-id local-candidate --model-sha256 REPLACE_WITH_64_HEX_SHA --report work/model-quality.yaml
```

The report contains mechanical fallback, exact-echo, privacy, scene-beat persistence, persona-distinction and latency metrics, plus phrase-based screens for explicit cancellation and casual-boundary expectations. The screens are indicators, not semantic judgments; reports contain no prompts or completions. The one-turn-per-case corpus does not measure sequential scene novelty; use a multi-turn probe for that. Reports are exploratory and require blind human review on `--show-local-review` before any model can qualify. This is not a model launcher and does not download weights.

For Qwen3 instruct models, pass `--generation-profile qwen3_dialogue` to use non-thinking dialogue sampling; the default profile stays deterministic.

The current [Qwen2.5-1.5B CPU sample](reports/model-quality/2026-12-13-qwen2.5-1.5b-cpu.yaml), [Qwen3-1.7B CPU sample](reports/model-quality/2026-12-13-qwen3-1.7b-cpu.yaml), and [Qwen3-0.6B CPU sample](reports/model-quality/2026-12-13-qwen3-0.6b-cpu.yaml) are sanitized exploratory reports, not model qualifications. The compact Qwen3-0.6B profile completed all provider calls without fallback at 13.25-second p95 full-turn latency. Its authored boundary phrase checks scored 0 of 8 and one case had high input overlap; blind human review remains required.

### Offline sequence probe

Run `python3 scripts/evaluate_model_quality.py --sequence-fixture` with system
Lua, Python and PyYAML. This runs four synthetic turns across two Lua processes
using a fresh temporary SQLite database. It checks the reviewed SEM32 cue,
distinct public narration strings, private projections, replay, duplicate
suppression and rejection of an uninvited action. The trusted caller explicitly
schedules each scene turn. The cue profile currently supports only one concept,
so distinct strings do not establish semantic novelty. The report contains
mechanical results only. Real model quality and human review remain separate.
