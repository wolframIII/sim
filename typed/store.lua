local Store = {}
Store.__index = Store
local function valid_path(path)
  assert(type(path) == 'string' and path:match('^[%w_./-]+$'), 'database path must be a plain relative or absolute path')
  return path
end
local function run(path, operation, input)
  local cmd = "python3 typed/sqlite_bridge.py " .. string.format('%q', path) .. " " .. operation .. " 2>&1"
  local pipe = assert(io.popen(cmd, input and 'w' or 'r'))
  if input then pipe:write(input) end
  local output = input and '' or pipe:read('*a')
  local ok,why,code=pipe:close()
  if not (ok==true or code==0) then error(output ~= '' and output or ('SQLite bridge failed: '..tostring(why)..' '..tostring(code))) end
  return output
end
local function frame(fields)
  for i=1,9 do
    local value=tostring(fields[i] or '')
    assert(not value:find('[\t\r\n]'), 'event field contains a forbidden delimiter')
    fields[i]=value
  end
  return table.concat(fields,'\t')..'\n'
end
function Store.open(path) return setmetatable({path=valid_path(path)},Store) end
function Store:append(events)
  local rows={}
  for _,e in ipairs(events) do rows[#rows+1]=frame({e.kind,e.turn,e.character,e.text,e.fact,e.fact_value,e.input_id,e.channel,e.sender}) end
  run(self.path,'append',table.concat(rows))
end
function Store:commit_turn(events, outbox)
  local records={}
  for _,e in ipairs(events) do
    local fields={e.kind,e.turn,e.character,e.text,e.fact,e.fact_value,e.input_id,e.channel,e.sender}
    local row=frame(fields):gsub('\n$','')
    records[#records+1]='E\t'..row..'\n'
  end
  for _,r in ipairs(outbox) do
    local fields={r.input_id,r.channel,r.recipient,r.text,r.character}
    for i,value in ipairs(fields) do value=tostring(value or ''); assert(not value:find('[\t\r\n]'),'outbox field contains a forbidden delimiter'); fields[i]=value end
    records[#records+1]='O\t'..table.concat(fields,'\t')..'\n'
  end
  local op='commit'
  if self.fail_next_commit then op='commit_'..self.fail_next_commit; self.fail_next_commit=nil end
  run(self.path,op,table.concat(records))
end
function Store:load()
  local out=run(self.path,'read'); local events={}
  for line in out:gmatch('[^\n]+') do
    local f={}; for v in (line..'\t'):gmatch('(.-)\t') do f[#f+1]=v end
    events[#events+1]={kind=f[1],turn=tonumber(f[2]),character=f[3]~='' and f[3] or nil,
      text=f[4]~='' and f[4] or nil,fact=f[5]~='' and f[5] or nil,fact_value=f[6]~='' and f[6] or nil,
      input_id=f[7]~='' and f[7] or nil,channel=f[8]~='' and f[8] or nil,sender=f[9]~='' and f[9] or nil}
  end
  return events
end
function Store:outbox()
  local out=run(self.path,'outbox'); local rows={}
  for line in out:gmatch('[^\n]+') do local f={}; for v in (line..'\t'):gmatch('(.-)\t') do f[#f+1]=v end; rows[#rows+1]={input_id=f[1],channel=f[2],recipient=f[3],text=f[4],character=f[5]~='' and f[5] or nil,delivery_id=f[6],acknowledged=f[7]=='1'} end
  return rows
end
function Store:public_room()
  return run(self.path, 'public_room')
end
function Store:pending()
  local out=run(self.path,'pending'); local rows={}
  for line in out:gmatch('[^\n]+') do
    local f={}; for v in (line..'\t'):gmatch('(.-)\t') do f[#f+1]=v end
    rows[#rows+1]={input_id=f[1],channel=f[2],recipient=f[3],text=f[4],delivery_id=f[5],character=f[7]~='' and f[7] or nil}
  end
  return rows
end
function Store:acknowledge(delivery_id)
  assert(type(delivery_id)=='string' and not delivery_id:find('[\t\r\n]'),'invalid delivery ID')
  run(self.path,'ack',delivery_id..'\n')
end
function Store:fake_receive(delivery_id,recipient)
  assert(type(delivery_id)=='string' and type(recipient)=='string')
  local fields={delivery_id,recipient}
  for i,v in ipairs(fields) do assert(not v:find('[\t\r\n]'),'invalid fake receipt field'); fields[i]=v end
  run(self.path,'fake_receive',table.concat(fields,'\t')..'\n')
end
function Store:fake_receipts()
  local out=run(self.path,'receipts'); local rows={}
  for line in out:gmatch('[^\n]+') do
    local f={}; for v in (line..'\t'):gmatch('(.-)\t') do f[#f+1]=v end
    rows[#rows+1]={delivery_id=f[1],recipient=f[2]}
  end
  return rows
end
return Store
