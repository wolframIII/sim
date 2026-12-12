"""Fixed typed SQLite bridge for SceneSim; stdin is a tab-delimited event stream."""
import os
import sqlite3
import sys
from pathlib import Path

class InjectedFailure(Exception):
    pass

path, operation = sys.argv[1:3]
# New session databases and SQLite sidecars must be owner-only.
os.umask(0o077)
Path(path).parent.mkdir(parents=True, exist_ok=True)
if operation == "public_room":
    # Filter before values leave SQLite; never project private input or replies.
    with sqlite3.connect(Path(path).absolute().as_uri() + "?mode=ro", uri=True) as view:
        view.execute("PRAGMA query_only=ON")
        rows = view.execute("""
            SELECT turn, input_text, reply_text FROM (
                SELECT e.turn, e.text AS input_text, o.text AS reply_text
                FROM events e JOIN outbox o ON o.input_id = e.input_id
                WHERE e.kind = 'input' AND e.channel = 'room'
                  AND e.sender = 'player' AND o.channel = 'room' AND o.recipient = 'room'
                ORDER BY e.seq DESC LIMIT 50
            ) ORDER BY turn
        """).fetchall()
        for row in rows:
            print("\t".join(str(value).translate(
                {i: 32 for i in (*range(32), 127)}) for value in row))
    raise SystemExit(0)

conn = sqlite3.connect(path)
conn.execute("PRAGMA journal_mode=WAL")
conn.executescript("""
CREATE TABLE IF NOT EXISTS events (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL CHECK(kind IN ('scene_beat','speech','knowledge','input','invitation','invitation_decision')),
    turn INTEGER NOT NULL,
    character TEXT,
    text TEXT,
    fact TEXT,
    fact_value TEXT,
    input_id TEXT UNIQUE,
    channel TEXT,
    sender TEXT
);
CREATE TABLE IF NOT EXISTS outbox (
    seq INTEGER PRIMARY KEY AUTOINCREMENT,
    input_id TEXT NOT NULL,
    channel TEXT NOT NULL CHECK(channel IN ('dm','room')),
    recipient TEXT NOT NULL,
    text TEXT NOT NULL,
    character TEXT,
    UNIQUE(input_id, channel, recipient)
);
CREATE TABLE IF NOT EXISTS fake_receipts (
    delivery_id TEXT PRIMARY KEY,
    recipient TEXT NOT NULL
);
""")
# Extend the closed event vocabulary without changing existing typed columns.
event_sql = conn.execute("SELECT sql FROM sqlite_master WHERE type='table' AND name='events'").fetchone()[0]
if "'invitation'" not in event_sql:
    with conn:
        conn.execute("ALTER TABLE events RENAME TO events_legacy")
        conn.execute("""CREATE TABLE events (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL CHECK(kind IN ('scene_beat','speech','knowledge','input','invitation','invitation_decision')),
            turn INTEGER NOT NULL, character TEXT, text TEXT, fact TEXT, fact_value TEXT,
            input_id TEXT UNIQUE, channel TEXT, sender TEXT)""")
        conn.execute("""INSERT INTO events(seq,kind,turn,character,text,fact,fact_value,input_id,channel,sender)
            SELECT seq,kind,turn,character,text,fact,fact_value,input_id,channel,sender FROM events_legacy""")
        conn.execute("DROP TABLE events_legacy")
# Upgrade databases created by earlier offline checkpoints.
outbox_columns = {row[1] for row in conn.execute("PRAGMA table_info(outbox)")}
if "delivery_id" not in outbox_columns:
    conn.execute("ALTER TABLE outbox ADD COLUMN delivery_id TEXT NOT NULL DEFAULT ''")
if "acknowledged" not in outbox_columns:
    conn.execute("ALTER TABLE outbox ADD COLUMN acknowledged INTEGER NOT NULL DEFAULT 0")
if "character" not in outbox_columns:
    conn.execute("ALTER TABLE outbox ADD COLUMN character TEXT")
conn.execute("UPDATE outbox SET delivery_id=input_id || ':' || channel || ':' || recipient WHERE delivery_id=''")
conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS outbox_delivery_id ON outbox(delivery_id)")
conn.commit()

def insert_event(fields):
    if len(fields) != 9:
        raise ValueError("invalid typed event field count")
    kind, turn, character, text, fact, fact_value, input_id, channel, sender = fields
    conn.execute(
        "INSERT INTO events(kind,turn,character,text,fact,fact_value,input_id,channel,sender) VALUES(?,?,?,?,?,?,?,?,?)",
        (kind, int(turn), character or None, text or None, fact or None, fact_value or None,
         input_id or None, channel or None, sender or None),
    )

def insert_outbox(fields):
    if len(fields) not in (4, 5):
        raise ValueError("invalid typed outbox field count")
    input_id, channel, recipient, text = fields[:4]
    character = fields[4] if len(fields) == 5 else None
    delivery_id = input_id + ":" + channel + ":" + recipient
    conn.execute("INSERT INTO outbox(input_id,channel,recipient,text,character,delivery_id) VALUES(?,?,?,?,?,?)",
                 (input_id, channel, recipient, text, character or None, delivery_id))

if operation.startswith("commit"):
    failpoint = operation.removeprefix("commit_") if operation != "commit" else ""
    try:
        with conn:
            saw_input = False
            for row in sys.stdin:
                record = row.rstrip("\n").split("\t")
                record_type, fields = record[0], record[1:]
                if record_type == "E":
                    insert_event(fields)
                    if fields[0] == "input":
                        saw_input = True
                        if failpoint == "fail_after_input":
                            raise InjectedFailure("after input event")
                elif record_type == "O":
                    if failpoint == "fail_before_outbox":
                        raise InjectedFailure("before outbox insert")
                    insert_outbox(fields)
                else:
                    raise ValueError("invalid transaction record")
            if failpoint == "fail_after_input" and not saw_input:
                raise RuntimeError("failure point requires input event")
    except InjectedFailure as exc:
        print("injected transaction failure " + str(exc), file=sys.stderr)
        raise SystemExit(75)
elif operation == "append":
    with conn:
        for row in sys.stdin:
            insert_event(row.rstrip("\n").split("\t"))
elif operation == "read":
    for row in conn.execute("SELECT kind,turn,character,text,fact,fact_value,input_id,channel,sender FROM events ORDER BY seq"):
        print("\t".join("" if value is None else str(value) for value in row))
elif operation == "outbox":
    for row in conn.execute("SELECT input_id,channel,recipient,text,character,delivery_id,acknowledged FROM outbox ORDER BY seq"):
        print("\t".join("" if value is None else str(value) for value in row))
elif operation == "pending":
    for row in conn.execute("""
        SELECT input_id,channel,recipient,text,delivery_id,acknowledged,character
        FROM outbox WHERE acknowledged=0 ORDER BY seq
    """):
        print("\t".join("" if value is None else str(value) for value in row))
elif operation == "ack":
    delivery_id = sys.stdin.readline().rstrip("\n")
    with conn:
        conn.execute("UPDATE outbox SET acknowledged=1 WHERE delivery_id=?", (delivery_id,))
elif operation == "fake_receive":
    delivery_id, recipient = sys.stdin.readline().rstrip("\n").split("\t")
    with conn:
        conn.execute("INSERT OR IGNORE INTO fake_receipts(delivery_id,recipient) VALUES(?,?)", (delivery_id, recipient))
elif operation == "receipts":
    for row in conn.execute("SELECT delivery_id,recipient FROM fake_receipts ORDER BY delivery_id"):
        print("\t".join(row))
else:
    raise SystemExit("unknown operation")
conn.close()
