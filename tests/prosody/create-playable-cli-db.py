"""Create and SQLite-backup a synthetic database through the actual CLI."""
import sqlite3
import subprocess
import sys
from pathlib import Path


root = Path(__file__).resolve().parents[2]
source = Path(sys.argv[1])
copy = Path(sys.argv[2])
for path in (source, copy):
    for suffix in ("", "-wal", "-shm"):
        Path(f"{path}{suffix}").unlink(missing_ok=True)
source.parent.mkdir(parents=True, exist_ok=True)

turns = """/remember mina origin=MINA_CLI_PRIVATE_MARKER
/remember ren origin=REN_CLI_PRIVATE_MARKER
/dm mina What are you drawing?
/dm ren Can I see the sketch?
/room PUBLIC_CLI_ROOM_MARKER
/privacy
/quit
"""
result = subprocess.run(
    ["/usr/bin/lua", "scripts/play_fixture.lua", "--db", str(source)],
    cwd=root,
    input=turns,
    text=True,
    capture_output=True,
    timeout=15,
    check=True,
    umask=0o077,
)
assert "PRIVACY PASS:" in result.stdout
assert "MINA_CLI_PRIVATE_MARKER" not in result.stdout
assert "REN_CLI_PRIVATE_MARKER" not in result.stdout

with sqlite3.connect(source) as source_db, sqlite3.connect(copy) as backup_db:
    source_db.backup(backup_db)

with sqlite3.connect(copy) as copied:
    event_count = copied.execute("SELECT count(*) FROM events").fetchone()[0]
    outbox_count = copied.execute("SELECT count(*) FROM outbox").fetchone()[0]
assert event_count == 8 and outbox_count == 3
print("PASS: playable CLI created a typed SQLite source and a consistent backup copy")
