local Store = require('typed.store')
local Engine = require('typed.engine')
local Provider = require('typed.fixture_provider')
local Fake = require('typed.fake_transport')
local path = assert(arg[1], 'provide a new disposable SQLite path')
local existing = io.open(path, 'rb')
if existing then existing:close(); error('refusing existing fixture database') end

local provider = Provider.new()
local store = Store.open(path)
local engine = Engine.new(store, provider)
local transport = Fake.new(engine)
engine:remember('mina', 'private_note', 'MINA_XMPP_PRIVATE_FACT')
engine:remember('ren', 'private_note', 'REN_XMPP_PRIVATE_FACT')

local mina_dm = {
  type='chat', from='player@sim.invalid/gajim', to='mina@sim.invalid',
  id='dm-mina-1', authenticated_bare_jid='player@sim.invalid',
  body='MINA_XMPP_DM_MARKER',
}
local ok, reply = transport:receive(mina_dm)
assert(ok and reply == 'I like how you notice the little things. What are you drawing?')
assert(provider.calls[1].role == 'Scene' and provider.calls[2].recipient == 'mina')
assert(provider.payloads[1].role == 'Scene')
assert(not provider.payloads[1].request.current_dm)
assert(provider.payloads[2].request.current_dm == 'MINA_XMPP_DM_MARKER')
assert(provider.payloads[2].request.known.private_note == 'MINA_XMPP_PRIVATE_FACT')
assert(not provider.payloads[2].request.known.other_persona)

local count = #provider.calls
local accepted, reason = transport:receive(mina_dm)
assert(not accepted and reason == 'duplicate' and #provider.calls == count)

local ren_dm = {
  type='chat', from='player@sim.invalid/gajim', to='ren@sim.invalid',
  id='dm-ren-1', authenticated_bare_jid='player@sim.invalid',
  body='REN_XMPP_DM_MARKER',
}
ok, reply = transport:receive(ren_dm)
assert(ok and provider.calls[#provider.calls - 1].role == 'Scene')
assert(provider.calls[#provider.calls].recipient == 'ren')
assert(provider.payloads[#provider.payloads].request.current_dm == 'REN_XMPP_DM_MARKER')
assert(provider.payloads[#provider.payloads].request.known.private_note == 'REN_XMPP_PRIVATE_FACT')

local before_reject = engine.state.turn
accepted, reason = transport:receive({
  type='chat', from='attacker@sim.invalid/device', to='mina@sim.invalid',
  id='spoof-1', authenticated_bare_jid='attacker@sim.invalid', body='spoof',
})
assert(not accepted and reason == 'unauthorized_sender' and engine.state.turn == before_reject)

local room_message = {
  type='groupchat', from='cafe@rooms.sim.invalid/player', to='cafe@rooms.sim.invalid',
  id='room-1', authenticated_bare_jid='player@sim.invalid',
  body='A public question from the room',
}
count = #provider.calls
ok, reply = transport:receive(room_message)
assert(ok and reply == 'mina is listening in the café.' and #provider.calls == count)
accepted, reason = transport:receive(room_message)
assert(not accepted and reason == 'duplicate')
accepted, reason = transport:receive({
  type='groupchat', from='cafe@rooms.sim.invalid/', to='cafe@rooms.sim.invalid',
  id='room-empty-nick', authenticated_bare_jid='player@sim.invalid', body='bad route',
})
assert(not accepted and reason == 'unsupported_room_route')

local room = store:public_room()
for _, marker in ipairs({'MINA_XMPP_PRIVATE_FACT', 'REN_XMPP_PRIVATE_FACT',
    'MINA_XMPP_DM_MARKER', 'REN_XMPP_DM_MARKER'}) do
  assert(not room:find(marker, 1, true), 'private marker entered public room: ' .. marker)
end

local outbox = store:outbox()
local dm_rows, room_row, dm_characters = 0, nil, {}
for _, row in ipairs(outbox) do
  if row.channel == 'dm' then dm_rows = dm_rows + 1; dm_characters[row.character] = true
  elseif row.channel == 'room' then room_row = row end
end
assert(dm_rows == 2 and room_row and room_row.recipient == 'room')
assert(dm_characters.mina and dm_characters.ren,
  'DM outbox must retain the sending persona across restart')
assert(not room_row.text:find('MINA_XMPP_PRIVATE_FACT', 1, true))
assert(not room_row.text:find('REN_XMPP_PRIVATE_FACT', 1, true))
assert(transport:deliver_pending() == 3)
assert(transport:deliver_pending() == 0)
for _, row in ipairs(store:outbox()) do assert(row.acknowledged) end
assert(#store:fake_receipts() == 3)

local reopened_provider = Provider.new()
local reopened = Engine.new(Store.open(path), reopened_provider)
local reopened_transport = Fake.new(reopened)
accepted, reason = reopened_transport:receive(mina_dm)
assert(not accepted and reason == 'duplicate' and #reopened_provider.calls == 0)
print('verified normalized XMPP DM/room ingress, trusted sender, dedupe, private projection and outbox replay')
os.remove(path); os.remove(path .. '-wal'); os.remove(path .. '-shm')
