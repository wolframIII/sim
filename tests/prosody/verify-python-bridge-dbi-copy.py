"""Exercise the Python SQLite bridge against a DBI-written copy and restore it."""
import sqlite3
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
source = Path(sys.argv[1])
backup = Path(sys.argv[2])
bridge = ROOT / "typed/sqlite_bridge.py"
lua_replay = ROOT / "tests/prosody/verify-python-bridge-dbi-copy.lua"


def bridge_output(path, operation):
    result = subprocess.run(
        ["python3", str(bridge), str(path), operation],
        check=True,
        capture_output=True,
        text=True,
    )
    return result.stdout


def rows(path, query):
    with sqlite3.connect(path) as connection:
        return connection.execute(query).fetchall()


initial_events = [line.split("\t") for line in bridge_output(source, "read").splitlines()]
initial_outbox = [line.split("\t") for line in bridge_output(source, "outbox").splitlines()]
initial_pending = [line.split("\t") for line in bridge_output(source, "pending").splitlines()]
initial_room = bridge_output(source, "public_room")
assert len(initial_events) == 12
assert len(initial_outbox) == 4
assert len(initial_pending) == 4
assert any(row[6] == "DBI_CLI_COPY_TURN" for row in initial_events)
assert initial_outbox[3][0:3] == ["DBI_CLI_COPY_TURN", "dm", "player"]
assert initial_outbox[3][4:7] == ["mina", "DBI_CLI_COPY_TURN:dm:player", "0"]
assert "PUBLIC_CLI_ROOM_MARKER" in initial_room
for marker in (
    "MINA_CLI_PRIVATE_MARKER",
    "REN_CLI_PRIVATE_MARKER",
    "DBI_CLI_COPY_PRIVATE_DM",
):
    assert marker not in initial_room

replay = subprocess.run(
    ["/usr/bin/lua", str(lua_replay), str(source)],
    cwd=ROOT,
    capture_output=True,
    text=True,
    timeout=15,
)
if replay.returncode != 0:
    raise RuntimeError(replay.stderr or replay.stdout or "Lua bridge replay failed")
print(replay.stdout, end="")

final_events = [line.split("\t") for line in bridge_output(source, "read").splitlines()]
final_outbox = [line.split("\t") for line in bridge_output(source, "outbox").splitlines()]
final_pending = [line.split("\t") for line in bridge_output(source, "pending").splitlines()]
final_room = bridge_output(source, "public_room")
assert len(final_events) == 15
assert any(row[6] == "PY_BRIDGE_COPY_TURN" for row in final_events)
assert len(final_outbox) == 5
assert final_outbox[4][0:3] == ["PY_BRIDGE_COPY_TURN", "dm", "player"]
assert final_outbox[4][4:7] == ["ren", "PY_BRIDGE_COPY_TURN:dm:player", "1"]
assert len(final_pending) == 4
assert len(rows(source, "SELECT delivery_id,recipient FROM fake_receipts")) == 1
assert "PUBLIC_CLI_ROOM_MARKER" in final_room
for marker in (
    "MINA_CLI_PRIVATE_MARKER",
    "REN_CLI_PRIVATE_MARKER",
    "DBI_CLI_COPY_PRIVATE_DM",
    "PY_BRIDGE_PRIVATE_DM_MARKER",
):
    assert marker not in final_room

for path in (backup, Path(f"{backup}-wal"), Path(f"{backup}-shm")):
    path.unlink(missing_ok=True)
backup.parent.mkdir(parents=True, exist_ok=True)
with sqlite3.connect(source) as source_db, sqlite3.connect(backup) as backup_db:
    source_db.backup(backup_db)

assert rows(source, "SELECT kind,turn,character,text,fact,fact_value,input_id,channel,sender FROM events ORDER BY seq") == rows(
    backup,
    "SELECT kind,turn,character,text,fact,fact_value,input_id,channel,sender FROM events ORDER BY seq",
)
assert rows(source, "SELECT input_id,channel,recipient,text,character,delivery_id,acknowledged FROM outbox ORDER BY seq") == rows(
    backup,
    "SELECT input_id,channel,recipient,text,character,delivery_id,acknowledged FROM outbox ORDER BY seq",
)
assert rows(source, "SELECT delivery_id,recipient FROM fake_receipts ORDER BY delivery_id") == rows(
    backup,
    "SELECT delivery_id,recipient FROM fake_receipts ORDER BY delivery_id",
)
assert len(bridge_output(backup, "read").splitlines()) == 15
assert len(bridge_output(backup, "outbox").splitlines()) == 5
print("PASS: Python SQLite backup restores the DBI and bridge writes")
