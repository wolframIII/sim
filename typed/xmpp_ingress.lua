-- Converts a trusted Prosody-style message envelope into canonical game ingress.
-- It consumes normalized stanza fields; it does not parse XML or open a socket.
local Ingress = {}
Ingress.__index = Ingress

local DEFAULT_ROUTES = {
  player = 'player@sim.invalid',
  room = 'cafe@rooms.sim.invalid',
  characters = {
    ['mina@sim.invalid'] = 'mina',
    ['ren@sim.invalid'] = 'ren',
  },
}

local function safe(value, maximum)
  return type(value) == 'string' and #value > 0 and #value <= maximum
    and not value:find('[%s%z\1-\31\127]')
end

local function bare(jid)
  if type(jid) ~= 'string' then return nil end
  return jid:match('^([^/]+)')
end

local function exact_fields(value, allowed)
  if type(value) ~= 'table' or getmetatable(value) ~= nil then return false end
  for key in pairs(value) do if not allowed[key] then return false end end
  return true
end

function Ingress.new(engine, routes)
  routes = routes or DEFAULT_ROUTES
  assert(type(engine) == 'table' and type(engine.ingress) == 'function',
    'engine must implement ingress(input)')
  assert(type(routes) == 'table' and type(routes.characters) == 'table',
    'routes must define characters')
  assert(safe(routes.player, 200) and safe(routes.room, 200), 'invalid fixture route')
  local characters = {}
  for jid, character in pairs(routes.characters) do
    assert(safe(jid, 200) and (character == 'mina' or character == 'ren'),
      'invalid character route')
    characters[jid] = character
  end
  return setmetatable({engine=engine, player=routes.player, room=routes.room,
    characters=characters}, Ingress)
end

function Ingress:receive(stanza)
  if not exact_fields(stanza, {type=true, from=true, to=true, id=true,
      body=true, authenticated_bare_jid=true}) then
    return false, 'invalid_envelope'
  end
  if not safe(stanza.from, 300) or not safe(stanza.to, 300)
      or not safe(stanza.id, 80) or not stanza.id:match('^[%w._:-]+$')
      or type(stanza.body) ~= 'string' or #stanza.body < 1 or #stanza.body > 500
      or stanza.body:find('[\t\r\n]') then
    return false, 'invalid_message'
  end

  local authenticated = stanza.authenticated_bare_jid
  if not safe(authenticated, 200) or bare(authenticated) ~= authenticated
      or authenticated ~= self.player
      or (stanza.type == 'chat' and (bare(stanza.from) ~= authenticated
        or (stanza.from:find('/', 1, true) and not stanza.from:match('^[^/]+/.+$')))) then
    return false, 'unauthorized_sender'
  end

  local channel, character
  if stanza.type == 'chat' then
    character = self.characters[stanza.to]
    if not character then return false, 'unsupported_dm_route' end
    channel = 'dm'
  elseif stanza.type == 'groupchat' then
    local prefix = self.room .. '/'
    local nick
    if stanza.from:sub(1, #prefix) == prefix then
      nick = stanza.from:sub(#prefix + 1)
      if nick == '' then nick = nil end
    end
    if stanza.to ~= self.room or not nick then
      return false, 'unsupported_room_route'
    end
    channel, character = 'room', 'mina'
  else
    return false, 'unsupported_message_type'
  end

  local accepted, reply = self.engine:ingress({
    id='xmpp-' .. channel .. '-' .. (character or 'room') .. '-' .. stanza.id,
    channel=channel,
    sender='player',
    character=character,
    text=stanza.body,
  })
  return accepted, reply
end

return Ingress
