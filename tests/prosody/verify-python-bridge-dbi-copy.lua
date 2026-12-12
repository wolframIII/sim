package.path='./?.lua;'..package.path

local Store = require('typed.store')
local Engine = require('typed.engine')

local path = assert(arg[1], 'provide the DBI-created SQLite copy')
local store = Store.open(path)
local events = store:load()
assert(#events == 10, 'Python bridge did not read all DBI-created typed events')

local engine = Engine.new(store)
assert(engine.state.turn == 4)
assert(engine.state.knowledge.mina.origin == 'MINA_CLI_PRIVATE_MARKER')
assert(engine.state.knowledge.ren.origin == 'REN_CLI_PRIVATE_MARKER')
assert(#engine.state.transcript == 3)

local mina = engine:projection('mina', 6, 'private current DM', engine.state.beat)
local ren = engine:projection('ren', 6, 'private current DM', engine.state.beat)
assert(mina.known.origin == 'MINA_CLI_PRIVATE_MARKER')
assert(ren.known.origin == 'REN_CLI_PRIVATE_MARKER')
assert(not tostring(mina.known.origin):find('REN_CLI_PRIVATE_MARKER', 1, true))
assert(not tostring(ren.known.origin):find('MINA_CLI_PRIVATE_MARKER', 1, true))

local cli_mina_id, cli_ren_id
for _, event in ipairs(events) do
  if event.kind == 'input' and event.channel == 'dm' then
    if event.character == 'mina' and not cli_mina_id then cli_mina_id = event.input_id end
    if event.character == 'ren' and not cli_ren_id then cli_ren_id = event.input_id end
  end
end
assert(cli_mina_id and cli_ren_id)
for _, id in ipairs({cli_mina_id, cli_ren_id, 'DBI_CLI_COPY_TURN'}) do
  local accepted, reason = engine:ingress({id=id, channel='dm', sender='player',
    character='mina', text='duplicate synthetic input'})
  assert(not accepted and reason == 'duplicate', 'Python bridge replay lost input dedupe')
end

local before = store:outbox()
assert(#before == 4)
assert(before[1].character == 'mina'
  and before[1].delivery_id == cli_mina_id .. ':dm:player')
assert(before[2].character == 'ren'
  and before[2].delivery_id == cli_ren_id .. ':dm:player')
assert(before[3].channel == 'room' and before[3].character == nil)
assert(before[4].character == 'mina'
  and before[4].delivery_id == 'DBI_CLI_COPY_TURN:dm:player')
assert(#store:pending() == 4)

local public_room = store:public_room()
assert(public_room:find('PUBLIC_CLI_ROOM_MARKER', 1, true))
for _, marker in ipairs({'MINA_CLI_PRIVATE_MARKER', 'REN_CLI_PRIVATE_MARKER',
    'DBI_CLI_COPY_PRIVATE_DM'}) do
  assert(not public_room:find(marker, 1, true), 'private text entered Python room projection')
end

store.fail_next_commit = 'fail_after_input'
local rollback_ok = pcall(store.commit_turn, store,
  {{kind='input',turn=5,character='ren',text='rollback probe',
    input_id='PY_BRIDGE_ROLLBACK_PROBE',channel='dm',sender='player'}},
  {{input_id='PY_BRIDGE_ROLLBACK_PROBE',channel='dm',recipient='player',
    text='must roll back',character='ren'}})
assert(not rollback_ok, 'Python bridge injected transaction failure should be returned')
assert(#store:load() == 10 and #store:outbox() == 4,
  'Python bridge rollback left a partial event or outbox row')

local accepted, reply = engine:ingress({id='PY_BRIDGE_COPY_TURN', channel='dm',
  sender='player', character='ren', text='PY_BRIDGE_PRIVATE_DM_MARKER'})
assert(accepted and type(reply) == 'string')
assert(engine.state.turn == 5 and #engine.state.transcript == 4)

local after = store:outbox()
assert(#after == 5)
assert(after[5].character == 'ren'
  and after[5].delivery_id == 'PY_BRIDGE_COPY_TURN:dm:player')
assert(#store:pending() == 5)

store:fake_receive(after[5].delivery_id, after[5].recipient)
store:acknowledge(after[5].delivery_id)
local persisted = store:outbox()
assert(persisted[5].acknowledged, 'Python bridge did not persist acknowledgment')
assert(#store:pending() == 4)
local receipts = store:fake_receipts()
assert(#receipts == 1 and receipts[1].delivery_id == after[5].delivery_id
  and receipts[1].recipient == 'player')

local final_room = store:public_room()
for _, marker in ipairs({'MINA_CLI_PRIVATE_MARKER', 'REN_CLI_PRIVATE_MARKER',
    'DBI_CLI_COPY_PRIVATE_DM', 'PY_BRIDGE_PRIVATE_DM_MARKER'}) do
  assert(not final_room:find(marker, 1, true), 'private DM entered Python room projection')
end
print('PASS: Python bridge replays, writes and acknowledges DBI-created SQLite state')
