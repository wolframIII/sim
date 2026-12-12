# SceneSim

A local character-chat prototype with two adults, Mina and Ren, in a café. The Scene role sets the beat; the Character role replies. This fixture uses deterministic responses, not a live model.

From the project directory, with Lua 5.4 and Python 3:

```sh
mkdir -p work
/usr/bin/lua scripts/play_fixture.lua
```

Try `/dm mina What are you drawing?`, `/dm ren Can I see the sketch?`, and `/privacy`. Use `/room` for a shared message and `/roomlog` to see the last 50 shared turns, without DMs or private memories. Use `/quit` to save. To reopen the same session, pass `--db` followed by the printed SQLite path. Session files belong under `work/` and are not source files.

Run the self-contained PR checks through GitHub Actions, or run them locally with `python3 tests/verify_playable_cli.py`, `python3 tests/verify_provider_deadline.py`, `python3 tests/verify_xmpp_fixture.py`, and `/usr/bin/lua tests/verify.lua`. The two optional SEM32 tests require an approved codec/profile module supplied only by the local test environment. [Architecture](ARCHITECTURE.md) documents the two roles, private state, and the optional SEM32 cue. No VM, DNS, HTTP or XMPP service is part of this fixture.
