"""Compare a DBI-written restore to the untouched playable-CLI source."""
import sqlite3
import sys
from pathlib import Path


source_path, restored_path = map(Path, sys.argv[1:3])


def rows(path, query):
    with sqlite3.connect(path) as connection:
        return connection.execute(query).fetchall()


source_events = rows(
    source_path,
    "SELECT kind,turn,character,text,fact,fact_value,input_id,channel,sender "
    "FROM events ORDER BY seq",
)
source_outbox = rows(
    source_path,
    "SELECT input_id,channel,recipient,text,character,delivery_id,acknowledged "
    "FROM outbox ORDER BY seq",
)
restored_events = rows(
    restored_path,
    "SELECT kind,turn,character,text,fact,fact_value,input_id,channel,sender "
    "FROM events ORDER BY seq",
)
restored_outbox = rows(
    restored_path,
    "SELECT input_id,channel,recipient,text,character,delivery_id,acknowledged "
    "FROM outbox ORDER BY seq",
)
assert len(source_events) == 8 and len(source_outbox) == 3
assert restored_events[:len(source_events)] == source_events
assert restored_outbox[:len(source_outbox)] == source_outbox
assert len(restored_events) == 10 and len(restored_outbox) == 4
assert restored_outbox[-1][0:3] == ("DBI_CLI_COPY_TURN", "dm", "player")
assert restored_outbox[-1][4] == "mina"
assert restored_outbox[-1][5] == "DBI_CLI_COPY_TURN:dm:player"

source_input, source_reply = rows(
    source_path,
    "SELECT e.text,o.text FROM events e JOIN outbox o ON o.input_id=e.input_id "
    "WHERE e.kind='input' AND e.channel='room' AND o.channel='room' AND o.recipient='room'",
)[0]
assert source_input == "PUBLIC_CLI_ROOM_MARKER"
assert "MINA_CLI_PRIVATE_MARKER" not in source_input + source_reply
assert "REN_CLI_PRIVATE_MARKER" not in source_input + source_reply
print("PASS: DBI replay/write on the CLI database copy preserves source rows and privacy")
