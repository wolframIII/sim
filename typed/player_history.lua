local History = {}

-- Return the newest private player DM/reply pairs for one character. Pairing
-- by input_id keeps room traffic and unrelated speech out of this projection.
function History.latest(store, character, limit)
  assert(type(character) == 'string' and (character == 'mina' or character == 'ren'), 'unknown character')
  limit = limit or 50
  assert(type(limit) == 'number' and limit >= 0 and limit % 1 == 0, 'invalid history limit')
  limit = math.min(limit, 50)

  local replies = {}
  for _, row in ipairs(store:outbox()) do
    if row.channel == 'dm' and row.recipient == 'player' and row.character == character then
      replies[row.input_id] = row.text
    end
  end

  local pairs = {}
  for _, event in ipairs(store:load()) do
    if event.kind == 'input' and event.channel == 'dm' and event.sender == 'player'
      and event.character == character and replies[event.input_id] ~= nil then
      pairs[#pairs + 1] = {turn=event.turn, input=event.text, reply=replies[event.input_id]}
    end
  end

  local first = math.max(1, #pairs - limit + 1)
  local latest = {}
  for i = first, #pairs do latest[#latest + 1] = pairs[i] end
  return latest
end

return History
