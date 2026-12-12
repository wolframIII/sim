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
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  kind TEXT NOT NULL CHECK(kind IN ('scene_beat','speech','knowledge','input')),
  turn INTEGER NOT NULL,
  character TEXT, text TEXT, fact TEXT, fact_value TEXT, input_id TEXT UNIQUE,
  channel TEXT, sender TEXT)]]))
assert(DBI.Do(legacy_db, [[CREATE TABLE outbox (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, input_id TEXT NOT NULL, channel TEXT NOT NULL,
  recipient TEXT NOT NULL, text TEXT NOT NULL, delivery_id TEXT NOT NULL,
  acknowledged INTEGER NOT NULL DEFAULT 0, UNIQUE(input_id,channel,recipient))]]))
assert(DBI.Do(legacy_db, [[INSERT INTO outbox
  (input_id,channel,recipient,text,delivery_id,acknowledged)
  VALUES('old-input','dm','player','old response','old-input:dm:player',0)]]))
assert(DBI.Do(legacy_db, [[INSERT INTO events(kind,turn,character,text)
  VALUES('speech',1,'mina','legacy reply')]]))
legacy_db:close()
local migrated = Store.open(legacy_path)
local old_rows = migrated:outbox()
assert(#old_rows == 1 and old_rows[1].character == nil
  and old_rows[1].delivery_id == 'old-input:dm:player' and not old_rows[1].acknowledged)
assert(#migrated:load() == 1 and migrated:load()[1].text == 'legacy reply')
migrated:append({{kind='invitation',turn=1,character='mina',text='coffee',
  fact='legacy-invite-1',fact_value='pending'}})
assert(#migrated:load() == 2, 'DBI event-kind migration did not admit invitation event')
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

local cli_database = arg[2]
if cli_database then
  local cli_store = Store.open(cli_database)
  local cli_events = cli_store:load()
  assert(#cli_events == 8, 'expected typed events created by the playable CLI')
  local mina_input_id, ren_input_id
  for _, event in ipairs(cli_events) do
    if event.kind == 'input' and event.channel == 'dm' then
      if event.character == 'mina' then mina_input_id = event.input_id end
      if event.character == 'ren' then ren_input_id = event.input_id end
    end
  end
  assert(mina_input_id and ren_input_id, 'CLI DM event identities were not replayed')

  local cli_engine = Engine.new(cli_store, Provider.new())
  assert(cli_engine.state.turn == 3)
  assert(cli_engine.state.knowledge.mina.origin == 'MINA_CLI_PRIVATE_MARKER')
  assert(cli_engine.state.knowledge.ren.origin == 'REN_CLI_PRIVATE_MARKER')
  assert(#cli_engine.state.transcript == 2)
  local mina_projection = cli_engine:projection('mina', 4, 'test only', cli_engine.state.beat)
  local ren_projection = cli_engine:projection('ren', 4, 'test only', cli_engine.state.beat)
  assert(mina_projection.known.origin == 'MINA_CLI_PRIVATE_MARKER')
  assert(not tostring(mina_projection.known.origin):find('REN_CLI_PRIVATE_MARKER',1,true))
  assert(ren_projection.known.origin == 'REN_CLI_PRIVATE_MARKER')
  assert(not tostring(ren_projection.known.origin):find('MINA_CLI_PRIVATE_MARKER',1,true))

  local cli_outbox = cli_store:outbox()
  assert(#cli_outbox == 3)
  assert(cli_outbox[1].character == 'mina'
    and cli_outbox[1].delivery_id == mina_input_id .. ':dm:player')
  assert(cli_outbox[2].character == 'ren'
    and cli_outbox[2].delivery_id == ren_input_id .. ':dm:player')
  assert(cli_outbox[3].channel == 'room' and cli_outbox[3].character == nil)
  assert(#cli_store:pending() == 3)
  local room_projection = cli_store:public_room()
  assert(room_projection:find('PUBLIC_CLI_ROOM_MARKER',1,true))
  assert(not room_projection:find('MINA_CLI_PRIVATE_MARKER',1,true))
  assert(not room_projection:find('REN_CLI_PRIVATE_MARKER',1,true))

  local repeated, repeated_reason = cli_engine:ingress({id=mina_input_id,
    channel='dm',sender='player',character='mina',text='duplicate CLI input'})
  assert(not repeated and repeated_reason == 'duplicate')
  local added, added_reply = cli_engine:ingress({id='DBI_CLI_COPY_TURN',
    channel='dm',sender='player',character='mina',text='DBI_CLI_COPY_PRIVATE_DM'})
  assert(added and type(added_reply) == 'string')
  local after_outbox = cli_store:outbox()
  assert(#after_outbox == 4 and after_outbox[4].character == 'mina'
    and after_outbox[4].delivery_id == 'DBI_CLI_COPY_TURN:dm:player')
  cli_store:close()

  local checkpoint_db = assert(DBI.Connect('SQLite3', cli_database))
  checkpoint_db:autocommit(true)
  local checkpoint = assert(checkpoint_db:prepare('PRAGMA wal_checkpoint(TRUNCATE)'))
  assert(checkpoint:execute())
  local checkpoint_result = checkpoint:fetch(true)
  assert(checkpoint_result and tonumber(checkpoint_result.busy) == 0,
    'copied CLI database WAL checkpoint did not complete')
  checkpoint:close()
  checkpoint_db:close()
end

-- Restoring and delivering the copy must not mutate the source database.
local source_store = Store.open(path)
assert(#source_store:pending() == 2 and #source_store:fake_receipts() == 0)
source_store:close()

print('PASS: Lua DBI SQLite migration, rollback, privacy, quiesced backup/restore and stable outbox replay')
for _, candidate in ipairs({path, backup_path}) do
  for _, suffix in ipairs({'', '-wal', '-shm'}) do os.remove(candidate .. suffix) end
end
