-- Disposable end-to-end fixture module. Never enable on a shared Prosody host.
package.path = package.path .. ';/scenesim-lib/?.lua'
local stanza = require('util.stanza')
local Engine = require('typed.engine')
local Provider = require('typed.fixture_provider')
local XMPPIngress = require('typed.xmpp_ingress')

local MemoryStore = {}
MemoryStore.__index = MemoryStore
function MemoryStore.new() return setmetatable({events={}, outbox={}}, MemoryStore) end
function MemoryStore:load() return self.events end
function MemoryStore:append(events)
  for _, event in ipairs(events) do self.events[#self.events + 1] = event end
end
function MemoryStore:commit_turn(events, outbox)
  for _, event in ipairs(events) do self.events[#self.events + 1] = event end
  for _, row in ipairs(outbox) do self.outbox[#self.outbox + 1] = row end
end

local store = MemoryStore.new()
local engine = Engine.new(store, Provider.new())
engine:remember('mina', 'private_note', 'MINA_LOOPBACK_PRIVATE_MARKER')
engine:remember('ren', 'private_note', 'REN_LOOPBACK_PRIVATE_MARKER')
local ingress = XMPPIngress.new(engine)

local function bare(jid)
  return type(jid) == 'string' and (jid:match('^([^/]+)') or jid) or nil
end

local function handle_dm(event)
  local message = event and event.stanza
  local attrs = message and message.attr or {}
  local sender = bare(attrs.from)
  local body = message and message:get_child_text('body')
  local accepted, reply = ingress:receive({
    type=attrs.type, from=attrs.from, to=bare(attrs.to), id=attrs.id,
    body=body, authenticated_bare_jid=sender,
  })
  if not accepted then return nil end
  module:send(stanza.message({type='chat', to=attrs.from, from=attrs.to,
    id='sim-' .. attrs.id}):body(reply))
  return true
end

local function handle_room(event)
  local message = event and event.stanza
  local attrs = message and message.attr or {}
  local room_jid = event.room and event.room.jid
  local occupant = event.occupant
  if not room_jid or not occupant or not occupant.nick or not occupant.bare_jid then
    return nil
  end
  local occupant_jid = occupant.bare_jid
  local accepted, reply = ingress:receive({
    type=attrs.type, from=room_jid .. '/' .. occupant.nick, to=room_jid, id=attrs.id,
    body=message and message:get_child_text('body'),
    authenticated_bare_jid=occupant_jid,
  })
  if not accepted or not event.room
      or type(event.room.broadcast_message) ~= 'function' then return nil end
  event.room:broadcast_message(stanza.message({type='groupchat',
    id='sim-' .. attrs.id}):body(reply))
  return true
end

module:hook('message/bare', handle_dm)
module:hook('muc-occupant-groupchat', handle_room)
