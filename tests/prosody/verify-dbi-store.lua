package.path = '/tmp/?.lua;/tmp/typed/?.lua;' .. package.path

local Store = require('sqlite_dbi_store')
local Engine = require('engine')
local Provider = require('fixture_provider')
local Fake = require('fake_transport')
local DBI = require('DBI')

local path = assert(arg[1], 'provide a disposable SQLite path')
for _, suffix in ipairs({'', '-wal', '-shm'}) do os.remove(path .. suffix) end
local backup_path = path .. '.backup'
for _, suffix in ipairs({'', '-wal', '-shm'}) do os.remove(backup_path .. suffix) end

local legacy_path = path .. '.legacy'
for _, suffix in ipairs({'', '-wal', '-shm'}) do os.remove(legacy_path .. suffix) end
local legacy_db = assert(DBI.Connect('SQLite3', legacy_path))
legacy_db:autocommit(true)
assert(DBI.Do(legacy_db, [[CREATE TABLE events (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL, turn INTEGER NOT NULL,
  character TEXT, text TEXT, fact TEXT, fact_value TEXT, input_id TEXT UNIQUE,
  channel TEXT, sender TEXT)]]))
assert(DBI.Do(legacy_db, [[CREATE TABLE outbox (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, input_id TEXT NOT NULL, channel TEXT NOT NULL,
  recipient TEXT NOT NULL, text TEXT NOT NULL, delivery_id TEXT NOT NULL,
  acknowledged INTEGER NOT NULL DEFAULT 0, UNIQUE(input_id,channel,recipient))]]))
assert(DBI.Do(legacy_db, [[INSERT INTO outbox
  (input_id,channel,recipient,text,delivery_id,acknowledged)
  VALUES('old-input','dm','player','old response','old-input:dm:player',0)]]))
legacy_db:close()
local migrated = Store.open(legacy_path)
local old_rows = migrated:outbox()
assert(#old_rows == 1 and old_rows[1].character == nil
  and old_rows[1].delivery_id == 'old-input:dm:player' and not old_rows[1].acknowledged)
migrated:close()
for _, suffix in ipairs({'', '-wal', '-shm'}) do os.remove(legacy_path .. suffix) end

local store = Store.open(path)
store.fail_next_commit = 'fail_after_input'
local ok = pcall(store.commit_turn, store,
  {{kind='input',turn=1,input_id='rollback-input',channel='dm',sender='player',text='x'}},
  {{input_id='rollback-input',channel='dm',recipient='player',text='y'}})
assert(not ok, 'injected transaction failure must fail')
assert(#store:load() == 0 and #store:outbox() == 0,
  'rollback must remove both event and outbox')

local engine = Engine.new(store, Provider.new())
engine:remember('mina', 'private_note', 'DBI_MINA_PRIVATE_MARKER')
engine:remember('ren', 'private_note', 'DBI_REN_PRIVATE_MARKER')
local accepted = engine:ingress({id='dbi-dm-1',channel='dm',sender='player',
  character='mina',text='DBI_PRIVATE_DM_MARKER'})
assert(accepted)
accepted = engine:ingress({id='dbi-room-1',channel='room',sender='player',
  text='DBI_PUBLIC_ROOM_MARKER'})
assert(accepted)

local room = store:public_room()
assert(room:find('DBI_PUBLIC_ROOM_MARKER',1,true))
for _, marker in ipairs({'DBI_MINA_PRIVATE_MARKER','DBI_REN_PRIVATE_MARKER',
    'DBI_PRIVATE_DM_MARKER'}) do
  assert(not room:find(marker,1,true), 'private data entered room projection')
end

local committed = store:outbox()
assert(#committed == 2 and committed[1].delivery_id == 'dbi-dm-1:dm:player'
  and committed[1].character == 'mina')
local before_restart = store:pending()
assert(#before_restart == 2 and before_restart[1].delivery_id == committed[1].delivery_id)
store:close()

-- Take a quiesced SQLite file backup, restore it at a different path, and
-- prove that pending deliveries and event state survive the copy.
local checkpoint_db = assert(DBI.Connect('SQLite3', path))
checkpoint_db:autocommit(true)
local checkpoint = assert(checkpoint_db:prepare('PRAGMA wal_checkpoint(TRUNCATE)'))
assert(checkpoint:execute())
local checkpoint_result = checkpoint:fetch(true)
assert(checkpoint_result and tonumber(checkpoint_result.busy) == 0,
  'SQLite backup requires a completed WAL checkpoint')
checkpoint:close()
checkpoint_db:close()

local source = assert(io.open(path, 'rb'))
local bytes = assert(source:read('*a'))
source:close()
local backup = assert(io.open(backup_path, 'wb'))
assert(backup:write(bytes))
assert(backup:close())

local resumed_store = Store.open(backup_path)
assert(#resumed_store:load() == 6)
assert(#resumed_store:pending() == 2)
local resumed_engine = Engine.new(resumed_store, Provider.new())
assert(resumed_engine.state.turn == 2)
assert(resumed_engine.state.knowledge.mina.private_note == 'DBI_MINA_PRIVATE_MARKER')
local resumed_transport = Fake.new(resumed_engine)
assert(resumed_transport:deliver_pending() == 2)
assert(resumed_transport:deliver_pending() == 0)
assert(#resumed_store:pending() == 0)
for _, row in ipairs(resumed_store:outbox()) do assert(row.acknowledged) end
local receipts = resumed_store:fake_receipts()
assert(#receipts == 2 and receipts[1].delivery_id == committed[1].delivery_id)
local duplicate, reason = resumed_engine:ingress({id='dbi-dm-1',channel='dm',sender='player',
  character='mina',text='DBI_PRIVATE_DM_MARKER'})
assert(not duplicate and reason == 'duplicate')
resumed_store:close()

-- Restoring and delivering the copy must not mutate the source database.
local source_store = Store.open(path)
assert(#source_store:pending() == 2 and #source_store:fake_receipts() == 0)
source_store:close()

print('PASS: Lua DBI SQLite migration, rollback, privacy, quiesced backup/restore and stable outbox replay')
for _, candidate in ipairs({path, backup_path}) do
  for _, suffix in ipairs({'', '-wal', '-shm'}) do os.remove(candidate .. suffix) end
end
