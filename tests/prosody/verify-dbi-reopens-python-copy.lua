package.path='/tmp/?.lua;/tmp/typed/?.lua;'..package.path

local Store = require('sqlite_dbi_store')
local Engine = require('engine')

local path = assert(arg[1], 'provide the Python bridge backup copy')
local store = Store.open(path)
local events = store:load()
assert(#events == 15, 'DBI did not read Python bridge event rows from backup')

local engine = Engine.new(store)
assert(engine.state.turn == 5)
assert(engine.state.knowledge.mina.origin == 'MINA_CLI_PRIVATE_MARKER')
assert(engine.state.knowledge.ren.origin == 'REN_CLI_PRIVATE_MARKER')
assert(#engine.state.transcript == 4)
assert(engine.state.seen.DBI_CLI_COPY_TURN and engine.state.seen.PY_BRIDGE_COPY_TURN)

local mina = engine:projection('mina', 6, 'test only', engine.state.beat)
local ren = engine:projection('ren', 6, 'test only', engine.state.beat)
assert(mina.known.origin == 'MINA_CLI_PRIVATE_MARKER')
assert(ren.known.origin == 'REN_CLI_PRIVATE_MARKER')

local outbox = store:outbox()
assert(#outbox == 5)
assert(outbox[4].delivery_id == 'DBI_CLI_COPY_TURN:dm:player'
  and outbox[4].character == 'mina' and not outbox[4].acknowledged)
assert(outbox[5].delivery_id == 'PY_BRIDGE_COPY_TURN:dm:player'
  and outbox[5].character == 'ren' and outbox[5].acknowledged)
assert(#store:pending() == 4)

local duplicate, reason = engine:ingress({id='PY_BRIDGE_COPY_TURN', channel='dm',
  sender='player', character='ren', text='duplicate after restore'})
assert(not duplicate and reason == 'duplicate')

local room = store:public_room()
assert(room:find('PUBLIC_CLI_ROOM_MARKER', 1, true))
for _, marker in ipairs({'MINA_CLI_PRIVATE_MARKER', 'REN_CLI_PRIVATE_MARKER',
    'DBI_CLI_COPY_PRIVATE_DM', 'PY_BRIDGE_PRIVATE_DM_MARKER'}) do
  assert(not room:find(marker, 1, true), 'private DM entered restored DBI room projection')
end

local receipts = store:fake_receipts()
assert(#receipts == 1 and receipts[1].delivery_id == 'PY_BRIDGE_COPY_TURN:dm:player')
assert(receipts[1].recipient == 'player')
store:close()
print('PASS: Lua DBI reopens the Python-updated backup with privacy and outbox state intact')
