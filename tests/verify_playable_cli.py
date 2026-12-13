from pathlib import Path
import subprocess
import re

ROOT=Path(__file__).resolve().parents[1]
DB=ROOT/'work'/'playable-cli-test.sqlite3'
DB.parent.mkdir(parents=True,exist_ok=True)
for suffix in ('','-wal','-shm'):
    Path(str(DB)+suffix).unlink(missing_ok=True)

def run(lines):
    return subprocess.run(['/usr/bin/lua','scripts/play_fixture.lua','--db',str(DB)],
                          cwd=ROOT,input=lines,text=True,capture_output=True,timeout=10,check=True,umask=0o022).stdout

try:
    first=run('/remember mina secret=MINA_LOCAL_PRIVATE_MARKER\n/dm mina What are you drawing?\n/dm ren Can I see the sketch?\n/privacy\n/state\n/quit\n')
    assert 'Mina (26) and Ren (28)' in first
    assert 'I like how you notice the little things.' in first
    assert "I'd enjoy that." in first
    assert 'PRIVACY PASS:' in first
    assert 'Turn 2 | café' in first
    assert DB.stat().st_mode & 0o077 == 0, 'session DB must be owner-only'
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in first

    second=run('/state\n/privacy\n/dm ren One more question\n/quit\n')
    assert any('Turn 2 | café' in line for line in second.splitlines())
    assert 'PRIVACY PASS:' in second
    assert 'It has a stubborn sort of charm.' in second
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in second

    public=run('/room Good morning, café!\n/roomlog\n/quit\n')
    assert 'Room turn 4 | You: Good morning, café! | Café:' in public
    assert 'What are you drawing?' not in public
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in public
    reopened=run('/roomlog\n/quit\n')
    assert 'Room turn 4 | You: Good morning, café! | Café:' in reopened
    assert 'One more question' not in reopened
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in reopened

    invited=run('/invite mina coffee next Saturday\n/invite ren visit the art gallery\n/invitations\n/roomlog\n/quit\n')
    assert 'Invitation accepted | coffee next Saturday' in invited
    assert 'Invitation declined | visit the art gallery' in invited
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in invited
    replay=run('/invitations\n/quit\n')
    assert 'mina | accepted | coffee next Saturday' in replay
    assert 'ren | declined | visit the art gallery' in replay
    assert 'MINA_LOCAL_PRIVATE_MARKER' not in replay
    shared=run('/roomlog\n/quit\n')
    assert 'coffee next Saturday' not in shared and 'visit the art gallery' not in shared
    launch=subprocess.run(['/usr/bin/lua','scripts/play_fixture.lua'],cwd=ROOT,
                          input='/dm mina Hello café\n/quit\n',text=True,
                          capture_output=True,timeout=10,check=True,umask=0o022).stdout
    assert 'Mina (26) and Ren (28)' in launch and 'Mina:' in launch
    match=re.search(r'SQLite session: (work/cafe-run-[^\s]+\.sqlite3)',launch)
    assert match, 'default launch did not print its disposable SQLite path'
    generated=ROOT/match.group(1)
    assert generated.stat().st_mode & 0o077 == 0, 'default session DB must be owner-only'
    for suffix in ('','-wal','-shm'):
        Path(str(generated)+suffix).unlink(missing_ok=True)
    print('PASS: actual Lua CLI, unique-session launch, two personas, privacy check, SQLite reopen/replay')
finally:
    for suffix in ('','-wal','-shm'):
        Path(str(DB)+suffix).unlink(missing_ok=True)
