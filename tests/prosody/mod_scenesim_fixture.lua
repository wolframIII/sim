-- Disposable end-to-end fixture module. Never enable on a shared Prosody host.
package.path = package.path .. ';/tmp/?.lua'
local stanza = require('util.stanza')
local Engine = require('typed.engine')
local Provider = require('typed.fixture_provider')
local Store = require('typed.sqlite_dbi_store')
local XMPPIngress = require('typed.xmpp_ingress')

local database = module:get_option_string('scenesim_db_path', '/var/lib/prosody/scenesim.sqlite3')
local store = Store.open(database)
module:log('info', 'SceneSim fixture store opened at %s for %s', database, module.host)
local engine = Engine.new(store, Provider.new())
local ingress = XMPPIngress.new(engine)

local function bare(jid)
  return type(jid) == 'string' and (jid:match('^([^/]+)') or jid) or nil
end

local function character_jid(character)
  if character == 'mina' or character == 'ren' then
    return character .. '@sim.invalid'
  end
  return nil
end

local origin_id_namespace = 'urn:xmpp:sid:0'
local duplicate_delivery = module:get_option_boolean('scenesim_test_duplicate_delivery', false)
local replay_stable_id = 'xmpp-dm-mina-restart-seed:dm:player'

local function outgoing_message(kind, to, from, id, text)
  return stanza.message({type=kind, to=to, from=from, id=id}):body(text)
    :tag('origin-id', {xmlns=origin_id_namespace, id=id}):up()
end

local function send_dm_row(row, full_jid)
  local from = character_jid(row.character)
  if row.channel ~= 'dm' or row.recipient ~= 'player' or not from then return false end
  local function send_once()
    return pcall(module.send, module,
      outgoing_message('chat', full_jid, from, row.delivery_id, row.text))
  end
  if not send_once() then return false end
  if duplicate_delivery and not send_once() then return false end
  -- This acknowledges handoff to Prosody's router, not XMPP stream or human receipt.
  store:acknowledge(row.delivery_id)
  return true
end

local function dispatch_dm(full_jid)
  for _, row in ipairs(store:pending()) do send_dm_row(row, full_jid) end
end

local defer_first_dm = module:get_option_boolean('scenesim_test_defer_first_dm', false)
local deferred_once = engine.state.turn > 0

local function handle_dm(event)
  local message = event and event.stanza
  local attrs = message and message.attr or {}
  local sender = bare(attrs.from)
  local body = message and message:get_child_text('body')
  if body == 'SCENESIM_FIXTURE_REPLAY:restart-seed'
      and sender == 'player@sim.invalid' then
    return pcall(module.send, module,
      outgoing_message('chat', attrs.from, 'mina@sim.invalid', replay_stable_id,
        'I like how you notice the little things. What are you drawing?'))
  end
  local accepted, reply = ingress:receive({
    type=attrs.type, from=attrs.from, to=bare(attrs.to), id=attrs.id,
    body=body, authenticated_bare_jid=sender,
  })
  if not accepted then return nil end
  if defer_first_dm and not deferred_once then
    deferred_once = true
    return true
  end
  dispatch_dm(attrs.from)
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
  local expected = 'xmpp-room-mina-' .. attrs.id
  for _, row in ipairs(store:pending()) do
    if row.channel == 'room' and row.input_id == expected and row.recipient == 'room' then
      event.room:broadcast_message(outgoing_message('groupchat', nil, nil,
        row.delivery_id, row.text))
      if duplicate_delivery then
        event.room:broadcast_message(outgoing_message('groupchat', nil, nil,
          row.delivery_id, row.text))
      end
      store:acknowledge(row.delivery_id)
      break
    end
  end
  return true
end

module:hook('message/bare', handle_dm)
module:hook('muc-occupant-groupchat', handle_room)
module:hook('server-stopping', function () store:close() end)
