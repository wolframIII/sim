-- Lua DBI adapter for Prosody runtimes that provide the SQLite3 driver.
-- It implements the same typed store contract as typed.store.lua without a
-- subprocess or custom serializer. Python/SQLite remains the portable fixture.
local DBI = require('DBI')

local Store = {}
Store.__index = Store

local function safe(value)
  return value == nil and '' or tostring(value)
end

local function validate_fields(values)
  for _, value in pairs(values) do
    value = safe(value)
    assert(not value:find('[\t\r\n]'), 'typed SQLite field contains a forbidden delimiter')
  end
end

local function execute(db, sql, ...)
  local statement, err = db:prepare(sql)
  assert(statement, err or 'SQLite prepare failed')
  local ok, execute_error = statement:execute(...)
  if not ok then
    statement:close()
    error(execute_error or 'SQLite statement failed')
  end
  return statement
end

local function all(db, sql, ...)
  local statement = execute(db, sql, ...)
  local rows = {}
  while true do
    local row = statement:fetch(true)
    if not row then break end
    rows[#rows + 1] = row
  end
  statement:close()
  return rows
end

local function transaction(self, callback)
  local db = self.db
  assert(db:autocommit(false) ~= nil, 'could not begin SQLite transaction')
  local ok, result = xpcall(callback, debug.traceback)
  if ok then
    local committed, err = db:commit()
    if not committed then
      db:rollback()
      db:autocommit(true)
      error(err or 'SQLite commit failed')
    end
  else
    db:rollback()
    db:autocommit(true)
    error(result, 0)
  end
  assert(db:autocommit(true) ~= nil, 'could not restore SQLite autocommit')
  return result
end

local function insert_event(db, event)
  local fields = {event.kind, event.turn, event.character, event.text,
    event.fact, event.fact_value, event.input_id, event.channel, event.sender}
  validate_fields(fields)
  local statement = execute(db, [[
    INSERT INTO events(kind,turn,character,text,fact,fact_value,input_id,channel,sender)
    VALUES(?,?,?,?,?,?,?,?,?)
  ]], fields[1], tonumber(fields[2]), fields[3] ~= '' and fields[3] or nil,
    fields[4] ~= '' and fields[4] or nil, fields[5] ~= '' and fields[5] or nil,
    fields[6] ~= '' and fields[6] or nil, fields[7] ~= '' and fields[7] or nil,
    fields[8] ~= '' and fields[8] or nil, fields[9] ~= '' and fields[9] or nil)
  statement:close()
end

local function insert_outbox(db, row)
  local fields = {row.input_id, row.channel, row.recipient, row.text, row.character}
  validate_fields(fields)
  local input_id, channel, recipient, text, character = fields[1], fields[2], fields[3], fields[4], fields[5]
  local delivery_id = input_id .. ':' .. channel .. ':' .. recipient
  local statement = execute(db, [[
    INSERT INTO outbox(input_id,channel,recipient,text,character,delivery_id)
    VALUES(?,?,?,?,?,?)
  ]], input_id, channel, recipient, text, character, delivery_id)
  statement:close()
end

local function initialize(db)
  assert(db:autocommit(true) ~= nil, 'could not set SQLite autocommit')
  local journal = all(db, 'PRAGMA journal_mode=WAL')
  assert(journal[1] and tostring(journal[1].journal_mode):lower() == 'wal',
    'SQLite WAL mode is required')
  local statements = {
    [[CREATE TABLE IF NOT EXISTS events (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      kind TEXT NOT NULL CHECK(kind IN ('scene_beat','speech','knowledge','input','invitation','invitation_decision')),
      turn INTEGER NOT NULL, character TEXT, text TEXT, fact TEXT, fact_value TEXT,
      input_id TEXT UNIQUE, channel TEXT, sender TEXT)]],
    [[CREATE TABLE IF NOT EXISTS outbox (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      input_id TEXT NOT NULL,
      channel TEXT NOT NULL CHECK(channel IN ('dm','room')),
      recipient TEXT NOT NULL,
      text TEXT NOT NULL,
      character TEXT,
      UNIQUE(input_id,channel,recipient))]],
    [[CREATE TABLE IF NOT EXISTS fake_receipts (
      delivery_id TEXT PRIMARY KEY, recipient TEXT NOT NULL)]],
  }
  for _, sql in ipairs(statements) do
    local statement = execute(db, sql)
    statement:close()
  end
  local event_schema = all(db, "SELECT sql FROM sqlite_master WHERE type='table' AND name='events'")
  if event_schema[1] and not tostring(event_schema[1].sql):find("'invitation'", 1, true) then
    local migration = {
      'ALTER TABLE events RENAME TO events_legacy',
      [[CREATE TABLE events (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        kind TEXT NOT NULL CHECK(kind IN ('scene_beat','speech','knowledge','input','invitation','invitation_decision')),
        turn INTEGER NOT NULL, character TEXT, text TEXT, fact TEXT, fact_value TEXT,
        input_id TEXT UNIQUE, channel TEXT, sender TEXT)]],
      [[INSERT INTO events(seq,kind,turn,character,text,fact,fact_value,input_id,channel,sender)
        SELECT seq,kind,turn,character,text,fact,fact_value,input_id,channel,sender FROM events_legacy]],
      'DROP TABLE events_legacy',
    }
    transaction({db=db}, function()
      for _, sql in ipairs(migration) do local statement=execute(db,sql); statement:close() end
    end)
  end
  local columns = all(db, 'PRAGMA table_info(outbox)')
  local has_delivery, has_ack, has_character = false, false, false
  for _, column in ipairs(columns) do
    if column.name == 'delivery_id' then has_delivery = true end
    if column.name == 'acknowledged' then has_ack = true end
    if column.name == 'character' then has_character = true end
  end
  if not has_delivery then
    local statement = execute(db, "ALTER TABLE outbox ADD COLUMN delivery_id TEXT NOT NULL DEFAULT ''")
    statement:close()
  end
  if not has_ack then
    local statement = execute(db, 'ALTER TABLE outbox ADD COLUMN acknowledged INTEGER NOT NULL DEFAULT 0')
    statement:close()
  end
  if not has_character then
    local statement = execute(db, 'ALTER TABLE outbox ADD COLUMN character TEXT')
    statement:close()
  end
  local migrated = execute(db, [[
    UPDATE outbox SET delivery_id=input_id || ':' || channel || ':' || recipient
    WHERE delivery_id=''
  ]])
  migrated:close()
  local index = execute(db, 'CREATE UNIQUE INDEX IF NOT EXISTS outbox_delivery_id ON outbox(delivery_id)')
  index:close()
end

function Store.open(path)
  assert(type(path) == 'string' and path:match('^[%w_./-]+$'), 'invalid SQLite path')
  local db, err = DBI.Connect('SQLite3', path)
  assert(db, err or 'could not open SQLite database')
  local ok, failure = pcall(initialize, db)
  if not ok then db:close(); error(failure, 0) end
  return setmetatable({path=path, db=db}, Store)
end

function Store:append(events)
  transaction(self, function()
    for _, event in ipairs(events) do insert_event(self.db, event) end
  end)
end

function Store:commit_turn(events, outbox)
  transaction(self, function()
    local saw_input = false
    for _, event in ipairs(events) do
      insert_event(self.db, event)
      if event.kind == 'input' then
        saw_input = true
        if self.fail_next_commit == 'fail_after_input' then
          self.fail_next_commit = nil
          error('injected transaction failure after input event')
        end
      end
    end
    for _, row in ipairs(outbox) do
      if self.fail_next_commit == 'fail_before_outbox' then
        self.fail_next_commit = nil
        error('injected transaction failure before outbox insert')
      end
      insert_outbox(self.db, row)
    end
    assert(self.fail_next_commit ~= 'fail_after_input' or saw_input,
      'failure point requires input event')
    self.fail_next_commit = nil
  end)
end

function Store:load()
  local rows = all(self.db, [[
    SELECT kind,turn,character,text,fact,fact_value,input_id,channel,sender
    FROM events ORDER BY seq
  ]])
  local events = {}
  for _, row in ipairs(rows) do
    events[#events + 1] = {kind=row.kind, turn=tonumber(row.turn),
      character=row.character, text=row.text, fact=row.fact, fact_value=row.fact_value,
      input_id=row.input_id, channel=row.channel, sender=row.sender}
  end
  return events
end

local function decode_outbox(rows)
  local decoded = {}
  for _, row in ipairs(rows) do
    decoded[#decoded + 1] = {input_id=row.input_id, channel=row.channel,
      recipient=row.recipient, text=row.text, delivery_id=row.delivery_id,
      acknowledged=tonumber(row.acknowledged) == 1, character=row.character}
  end
  return decoded
end

function Store:outbox()
  return decode_outbox(all(self.db, [[
    SELECT input_id,channel,recipient,text,delivery_id,acknowledged,character FROM outbox ORDER BY seq
  ]]))
end

function Store:pending()
  return decode_outbox(all(self.db, [[
    SELECT input_id,channel,recipient,text,delivery_id,acknowledged,character
    FROM outbox WHERE acknowledged=0 ORDER BY seq
  ]]))
end

function Store:public_room()
  local rows = all(self.db, [[
    SELECT turn,input_text,reply_text FROM (
      SELECT e.turn, e.text AS input_text, o.text AS reply_text
      FROM events e JOIN outbox o ON o.input_id=e.input_id
      WHERE e.kind='input' AND e.channel='room' AND e.sender='player'
        AND o.channel='room' AND o.recipient='room'
      ORDER BY e.seq DESC LIMIT 50
    ) ORDER BY turn
  ]])
  local result = {}
  for _, row in ipairs(rows) do
    local fields = {row.turn, row.input_text, row.reply_text}
    for i, value in ipairs(fields) do
      fields[i] = safe(value):gsub('[%z\1-\31\127]', ' ')
    end
    result[#result + 1] = table.concat(fields, '\t')
  end
  return table.concat(result, '\n') .. (#result > 0 and '\n' or '')
end

function Store:acknowledge(delivery_id)
  assert(type(delivery_id) == 'string' and not delivery_id:find('[\t\r\n]'),
    'invalid delivery ID')
  transaction(self, function()
    local statement = execute(self.db,
      'UPDATE outbox SET acknowledged=1 WHERE delivery_id=?', delivery_id)
    statement:close()
  end)
end

function Store:fake_receive(delivery_id, recipient)
  local fields = {delivery_id, recipient}
  assert(type(delivery_id) == 'string' and type(recipient) == 'string')
  validate_fields(fields)
  transaction(self, function()
    local statement = execute(self.db,
      'INSERT OR IGNORE INTO fake_receipts(delivery_id,recipient) VALUES(?,?)',
      delivery_id, recipient)
    statement:close()
  end)
end

function Store:fake_receipts()
  return all(self.db,
    'SELECT delivery_id,recipient FROM fake_receipts ORDER BY delivery_id')
end

function Store:close()
  if self.db then self.db:close(); self.db=nil end
end

return Store
