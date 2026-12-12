local DBI = require('DBI')
local path = assert(arg[1], 'provide SQLite database path')
local expected = assert(arg[2], 'provide expected delivery ID')
local db = assert(DBI.Connect('SQLite3', path))
local statement = assert(db:prepare([[SELECT delivery_id,acknowledged FROM outbox
  WHERE acknowledged=0 ORDER BY seq]]))
assert(statement:execute())
local rows = {}
while true do
  local row = statement:fetch(true)
  if not row then break end
  rows[#rows + 1] = row
end
statement:close()
db:close()
assert(#rows == 1 and rows[1].delivery_id == expected, 'expected one committed pending outbox row')
print('PASS: committed XMPP egress remains pending in SQLite before restart')
