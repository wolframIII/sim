# SceneSim

A local character-chat prototype with two adults, Mina and Ren, in a café. The Scene role sets the beat; the Character role replies. This fixture uses deterministic responses, not a live model.

From the project directory, with Lua 5.4 and Python 3:

```sh
mkdir -p work
/usr/bin/lua scripts/play_fixture.lua
```

Try `/dm mina What are you drawing?`, `/dm ren Can I see the sketch?`, and `/privacy`. Use `/room` for a shared message and `/roomlog` to see the last 50 shared turns, without DMs or private memories. Use `/quit` to save. To reopen the same session, pass `--db` followed by the printed SQLite path. Session files belong under `work/` and are not source files.

Run the self-contained PR checks through GitHub Actions. Locally, run `/usr/bin/lua tests/verify.lua`, `/usr/bin/lua tests/verify_inference_queue.lua`, `/usr/bin/lua tests/verify_sem32_beat.lua`, `/usr/bin/lua tests/verify_sem32_turn.lua work/sem32-turn.sqlite3`, `/usr/bin/lua tests/verify_dcbm_provider_adapter.lua work/provider-adapter.sqlite3`, `/usr/bin/lua tests/verify_xmpp_ingress.lua work/xmpp-ingress.sqlite3`, `python3 tests/verify_playable_cli.py`, `python3 tests/verify_provider_deadline.py`, `python3 tests/verify_local_http_provider.py`, and `python3 tests/verify_xmpp_fixture.py`. The local HTTP test starts only a loopback fake `/completion` endpoint and checks the DCBM llama.cpp request/response contract, bearer header, deadline, and diagnostic containment; it does not start llama.cpp or download a model. The queue test verifies bounded FIFO admission, one active task, and slot release. The SEM32 tests load the pinned DCBM semantic snapshot in `vendor/dcbm`; they verify one public cue only, not a complete SceneSim event mapping. The provider adapter test uses DCBM's bounded Lua provider contract with an in-process fake and does not start a model. The XMPP ingress test normalizes synthetic stanzas through the game engine and SQLite outbox. For a real-protocol smoke check, `bash tests/prosody/run-loopback.sh` starts a disposable, isolated Prosody container and connects with nbxmpp when Podman, its cached image, PyGObject, GLib and nbxmpp are already available. That smoke test covers a Mina DM and a café room reply with private-marker checks; it uses an in-memory store and does not prove SQLite recovery, Gajim behavior, reconnect/deduplication, or server delivery acknowledgment. [Architecture](ARCHITECTURE.md) documents the two roles, private state, and the SEM32 seam. The [architecture plan](ARCHITECTURE_PLAN.md) records source compatibility, FX preflight evidence and sequenced gates. No VM, DNS, model service or persistent XMPP service is deployed by these fixtures.
