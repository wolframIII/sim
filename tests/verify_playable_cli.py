from pathlib import Path
import re
import subprocess
import tempfile
import os

ROOT = Path(__file__).resolve().parents[1]


def run(db, lines):
    environment = os.environ.copy()
    # Keep every actual CLI run on the deterministic fixture provider even
    # when the caller's shell has a bridge configured.
    environment.pop('SCENESIM_PROVIDER_BRIDGE_URL', None)
    # Force the same generated session prefix on every process launch. This
    # models a repeated CLI clock and random value without changing the CLI.
    environment['LUA_INIT'] = (
        'os.time=function() return 1700000000 end; '
        'math.random=function(a,b) if b then return b end; return 9999 end'
    )
    return subprocess.run(
        ['/usr/bin/lua', 'scripts/play_fixture.lua', '--db', str(db)],
        cwd=ROOT, input=lines, text=True, capture_output=True, timeout=20,
        check=True, umask=0o022, env=environment,
    ).stdout


with tempfile.TemporaryDirectory(prefix='scenesim-playable-cli-') as temporary:
    db = Path(temporary) / 'session.sqlite3'
    first = run(db, '/remember mina secret=MINA_LOCAL_PRIVATE_MARKER\n'
                    '/dm mina What are you drawing?\n/dm ren Can I see the sketch?\n'
                    '/privacy\n/state\n/quit\n')
    assert 'Mina (26) and Ren (28)' in first
    assert 'I like how you notice the little things.' in first
    assert "I'd enjoy that." in first
    assert 'PRIVACY PASS:' in first
    assert 'Turn 2 | café' in first
    assert db.stat().st_mode & 0o077 == 0, 'session DB must be owner-only'
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in first

    second = run(db, '/state\n/privacy\n/dm ren One more question\n'
                     '/dmlog mina\n/dmlog ren\n/quit\n')
    assert 'Turn 2 | café' in second
    assert 'PRIVACY PASS:' in second
    assert 'It has a stubborn sort of charm.' in second
    assert 'Turn 3 | café' in second, 'new action must advance restored session once'
    assert 'You: What are you drawing?' in second
    assert 'You: Can I see the sketch?' in second
    assert 'You: One more question' in second
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in second

    public = run(db, '/room Good morning, café!\n/roomlog\n/quit\n')
    assert 'Room turn 4 | You: Good morning, café! | Café:' in public
    assert 'What are you drawing?' not in public
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in public
    reopened = run(db, '/roomlog\n/quit\n')
    assert 'Room turn 4 | You: Good morning, café! | Café:' in reopened
    assert 'One more question' not in reopened
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in reopened

    invited = run(db, '/invite mina coffee next Saturday\n/invite ren visit the art gallery\n'
                     '/invitations\n/roomlog\n/quit\n')
    assert 'Invitation accepted | coffee next Saturday' in invited
    assert 'Invitation declined | visit the art gallery' in invited
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in invited
    replay = run(db, '/invitations\n/quit\n')
    assert 'mina | accepted | coffee next Saturday' in replay
    assert 'ren | declined | visit the art gallery' in replay
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in replay
    shared = run(db, '/roomlog\n/quit\n')
    assert 'coffee next Saturday' not in shared and 'visit the art gallery' not in shared

    history_db = Path(temporary) / 'history.sqlite3'
    commands = []
    for i in range(55):
        commands.extend((f'/dm mina MINA_INPUT_{i:02d}\n',
                         f'/dm ren REN_INPUT_{i:02d}\n',
                         f'/room ROOM_TRAFFIC_{i:02d}\n'))
    commands.append('/quit\n')
    seeded = run(history_db, ''.join(commands))

    # Keep an explicit expected reply for every synthetic input. The history
    # must preserve the input_id relationship, not merely print the right labels.
    replies = [line for line in seeded.splitlines()
               if line.startswith('Mina: ') or line.startswith('Ren: ')]
    expected = {}
    reply_index = 0
    for i in range(55):
        expected[f'MINA_INPUT_{i:02d}'] = replies[reply_index][len('Mina: '):]
        reply_index += 1
        expected[f'REN_INPUT_{i:02d}'] = replies[reply_index][len('Ren: '):]
        reply_index += 1
    assert reply_index == len(replies) == 110

    for phase in ('before', 'after'):
        result = run(history_db, '/dmlog mina\n/dmlog ren\n/quit\n')
        rows = [line for line in result.splitlines() if line.startswith('DM turn ')]
        mina_rows = [line for line in rows if '| Mina: ' in line]
        ren_rows = [line for line in rows if '| Ren: ' in line]
        assert len(mina_rows) == 50 and len(ren_rows) == 50, (phase, len(mina_rows), len(ren_rows))
        assert all('MINA_INPUT_' in line and 'REN_INPUT_' not in line for line in mina_rows)
        assert all('REN_INPUT_' in line and 'MINA_INPUT_' not in line for line in ren_rows)
        assert 'MINA_INPUT_04' not in '\n'.join(mina_rows)
        assert 'MINA_INPUT_05' in '\n'.join(mina_rows) and 'MINA_INPUT_54' in '\n'.join(mina_rows)
        assert 'REN_INPUT_04' not in '\n'.join(ren_rows)
        assert 'REN_INPUT_05' in '\n'.join(ren_rows) and 'REN_INPUT_54' in '\n'.join(ren_rows)
        assert 'ROOM_TRAFFIC_' not in '\n'.join(rows)
        for line in mina_rows:
            match = re.search(r'You: (MINA_INPUT_\d+) \| Mina: (.*)$', line)
            assert match and match.group(2) == expected[match.group(1)], line
        for line in ren_rows:
            match = re.search(r'You: (REN_INPUT_\d+) \| Ren: (.*)$', line)
            assert match and match.group(2) == expected[match.group(1)], line
        assert 'Usage: /dmlog mina|ren' not in result
        if phase == 'before':
            reopened_history = run(history_db, '/state\n/quit\n')
            assert 'Turn 165 | café' in reopened_history

    assert 'Usage: /dmlog mina|ren' in run(history_db, '/dmlog all\n/quit\n')

    # A rejected oversized input must not consume the serial used to derive
    # input IDs. Compare the same fixed-prefix action sequence with and without
    # rejected DM/room commands, reopening SQLite between later actions.
    control_db = Path(temporary) / 'serial-control.sqlite3'
    rejected_db = Path(temporary) / 'serial-rejected.sqlite3'
    control_first = run(control_db, '/dm mina SERIAL_A\n/dm ren SERIAL_B\n/quit\n')
    control_second = run(control_db, '/room SERIAL_C\n/quit\n')
    control_third = run(control_db, '/dm mina SERIAL_D\n/quit\n')

    rejected_first = run(rejected_db, '/dm mina SERIAL_A\n' +
                         '/dm mina ' + ('x' * 501) + '\n' +
                         '/room ' + ('y' * 501) + '\n' +
                         '/dm ren SERIAL_B\n/quit\n')
    rejected_second = run(rejected_db, '/room SERIAL_C\n/quit\n')
    rejected_third = run(rejected_db, '/dm mina SERIAL_D\n/quit\n')
    assert 'Turn failed: ' in rejected_first and 'invalid input' in rejected_first
    assert 'Room input failed: ' in rejected_first and 'invalid input' in rejected_first
    for output in (control_first, control_second, control_third,
                   rejected_first, rejected_second, rejected_third):
        assert 'Turn failed: duplicate' not in output
        assert 'Room input failed: duplicate' not in output
    assert 'Turn 2 | café' in control_first and 'Turn 2 | café' in rejected_first
    assert 'Turn 3 | café' in control_second and 'Turn 3 | café' in rejected_second
    assert 'Turn 4 | café' in control_third and 'Turn 4 | café' in rejected_third
    assert 'Room turn 3 | You: SERIAL_C | Café:' in run(control_db, '/roomlog\n/quit\n')
    assert 'Room turn 3 | You: SERIAL_C | Café:' in run(rejected_db, '/roomlog\n/quit\n')
    for database in (control_db, rejected_db):
        final_log = run(database, '/dmlog mina\n/dmlog ren\n/quit\n')
        assert 'DM turn 1 | You: SERIAL_A | Mina:' in final_log
        assert 'DM turn 2 | You: SERIAL_B | Ren:' in final_log
        assert 'DM turn 4 | You: SERIAL_D | Mina:' in final_log

print('PASS: actual Lua CLI, privacy, room filtering, exact 50-pair persona histories, SQLite reopen')
