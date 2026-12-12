"""Checks an earlier SQLite outbox schema upgrades without losing delivery state."""
import sqlite3
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

with tempfile.TemporaryDirectory(prefix="scenesim-store-migration-") as temp:
    db_path = Path(temp) / "legacy.sqlite3"
    with sqlite3.connect(db_path) as db:
        db.executescript("""
            CREATE TABLE events (
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                kind TEXT NOT NULL CHECK(kind IN ('scene_beat','speech','knowledge','input')),
                turn INTEGER NOT NULL, character TEXT, text TEXT, fact TEXT, fact_value TEXT,
                input_id TEXT UNIQUE, channel TEXT, sender TEXT
            );
            CREATE TABLE outbox (
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                input_id TEXT NOT NULL,
                channel TEXT NOT NULL CHECK(channel IN ('dm','room')),
                recipient TEXT NOT NULL,
                text TEXT NOT NULL,
                delivery_id TEXT NOT NULL DEFAULT '',
                acknowledged INTEGER NOT NULL DEFAULT 0,
                UNIQUE(input_id,channel,recipient)
            );
            CREATE TABLE fake_receipts (delivery_id TEXT PRIMARY KEY, recipient TEXT NOT NULL);
            INSERT INTO outbox(input_id,channel,recipient,text,delivery_id,acknowledged)
                VALUES('old-input','dm','player','old response','old-input:dm:player',0);
        """)

    read = subprocess.run(
        ["python3", str(ROOT / "typed/sqlite_bridge.py"), str(db_path), "outbox"],
        check=True, capture_output=True, text=True,
    )
    fields = read.stdout.rstrip("\n").split("\t")
    assert fields == ["old-input", "dm", "player", "old response", "",
                      "old-input:dm:player", "0"], fields

    transaction = (
        "E\tinput\t1\tren\ttrigger\t\t\tnew-input\tdm\tplayer\n"
        "E\tspeech\t1\tren\tren reply\t\t\t\t\t\n"
        "O\tnew-input\tdm\tplayer\tren reply\tren\n"
    )
    subprocess.run(
        ["python3", str(ROOT / "typed/sqlite_bridge.py"), str(db_path), "commit"],
        input=transaction, check=True, capture_output=True, text=True,
    )
    with sqlite3.connect(db_path) as db:
        columns = {row[1] for row in db.execute("PRAGMA table_info(outbox)")}
        assert "character" in columns
        rows = db.execute(
            "SELECT input_id,character,delivery_id,acknowledged FROM outbox ORDER BY seq"
        ).fetchall()
        assert rows == [
            ("old-input", None, "old-input:dm:player", 0),
            ("new-input", "ren", "new-input:dm:player", 0),
        ], rows

    invitation_event = "invitation\t2\tmina\tcoffee\tlegacy-invite\tpending\t\t\t\n"
    subprocess.run(
        ["python3", str(ROOT / "typed/sqlite_bridge.py"), str(db_path), "append"],
        input=invitation_event, check=True, capture_output=True, text=True,
    )
    with sqlite3.connect(db_path) as db:
        replayed = db.execute(
            "SELECT kind,character,text,fact,fact_value FROM events WHERE kind='invitation'"
        ).fetchall()
        assert replayed == [("invitation", "mina", "coffee", "legacy-invite", "pending")], replayed

print("PASS: Python SQLite bridge migrates legacy event/outbox schemas and preserves pending state")
