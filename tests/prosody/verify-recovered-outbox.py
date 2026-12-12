"""Verify the SQLite file exported by the disposable Prosody process."""
import sqlite3
import sys

path = sys.argv[1]
with sqlite3.connect(path) as db:
    rows = db.execute(
        "SELECT input_id,channel,recipient,text,character,delivery_id,acknowledged "
        "FROM outbox ORDER BY seq"
    ).fetchall()
    assert len(rows) == 3, rows
    dm, trigger, room = rows
    assert dm[0] == "xmpp-dm-mina-restart-seed"
    assert dm[1:3] == ("dm", "player") and dm[4] == "mina" and dm[6] == 1, dm
    assert dm[5] == "xmpp-dm-mina-restart-seed:dm:player", dm
    assert trigger[0] == "xmpp-dm-ren-restart-trigger"
    assert trigger[1:3] == ("dm", "player") and trigger[4] == "ren" and trigger[6] == 1, trigger
    assert trigger[5] == "xmpp-dm-ren-restart-trigger:dm:player", trigger
    assert room[0] == "xmpp-room-mina-restart-room"
    assert room[1:3] == ("room", "room") and room[4] is None and room[6] == 1, room
    assert "PRIVATE" not in room[3] and "DBI_" not in room[3], room
    events = db.execute(
        "SELECT kind,character,text,fact_value FROM events ORDER BY seq"
    ).fetchall()
    assert any(row[0] == "input" and row[2] == "LOOPBACK_PRIVATE_DM" for row in events)
    assert any(row[0] == "speech" and row[1] == "mina" for row in events)
print("PASS: exported SQLite outbox has stable IDs and persisted Prosody handoff acknowledgments")
