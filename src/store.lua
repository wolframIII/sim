local Store = {}
Store.__index = Store

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

function Store.open(path)
  local made, why, code = os.execute("mkdir -p work")
  assert(made == true or code == 0, "could not create work directory: " .. tostring(why))
  local self = setmetatable({path = path}, Store)
  local script = [[
import sqlite3, sys
p=sys.argv[1]
c=sqlite3.connect(p)
c.executescript('''
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS events(seq INTEGER PRIMARY KEY AUTOINCREMENT, event_json TEXT NOT NULL);
''')
c.commit()
]]
  local f = assert(io.open("work/sql_init.py", "w")); f:write(script); f:close()
  local ok = os.execute("python3 work/sql_init.py " .. shell_quote(path))
  assert(ok == true or ok == 0, "SQLite initialization failed")
  return self
end

function Store:append_json(json)
  local f = assert(io.open("work/sql_append.py", "w"))
  f:write([[import sqlite3,sys
c=sqlite3.connect(sys.argv[1]); c.execute('INSERT INTO events(event_json) VALUES(?)',(sys.argv[2],)); c.commit()
]])
  f:close()
  local ok = os.execute("python3 work/sql_append.py " .. shell_quote(self.path) .. " " .. shell_quote(json))
  assert(ok == true or ok == 0, "SQLite append failed")
end

function Store:load_json()
  local f = assert(io.open("work/sql_read.py", "w"))
  f:write([[import sqlite3,sys
c=sqlite3.connect(sys.argv[1]); print('\n'.join(r[0] for r in c.execute('SELECT event_json FROM events ORDER BY seq')))
]])
  f:close()
  local p = assert(io.popen("python3 work/sql_read.py " .. shell_quote(self.path)))
  local out = p:read("*a"); p:close()
  return out
end
return Store
