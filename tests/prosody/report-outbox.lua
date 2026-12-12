local db = assert(require('DBI').Connect('SQLite3', assert(arg[1])))
local statement = assert(db:prepare('SELECT input_id,delivery_id,acknowledged FROM outbox ORDER BY seq'))
assert(statement:execute())
while true do
  local row = statement:fetch(true)
  if not row then break end
  print(table.concat({row.input_id or '', row.delivery_id or '', tostring(row.acknowledged)}, '\t'))
end
statement:close()
db:close()
