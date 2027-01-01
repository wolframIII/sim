package.path='./?.lua;'..package.path
local store_backend=os.getenv('SCENESIM_STORE_BACKEND') or 'python-bridge'
local Store
if store_backend=='python-bridge' then
  Store=require('typed.store')
elseif store_backend=='lua-dbi' then
  Store=require('typed.sqlite_dbi_store')
else
  error('SCENESIM_STORE_BACKEND must be python-bridge or lua-dbi')
end
local Engine=require('typed.engine'); local personas=require('typed.personas')
local PlayerHistory=require('typed.player_history')
local function shell_safe_path(path)
  assert(type(path)=='string' and path:match('^[%w_./-]+$'),'database path must be a plain path')
  return path
end
local function database_path()
  if arg[1]=='--db' then return shell_safe_path(assert(arg[2],'--db requires a path')) end
  math.randomseed(os.time()+math.floor(os.clock()*100000))
  return string.format('work/cafe-run-%s-%04d.sqlite3',os.date('%Y%m%d-%H%M%S'),math.random(0,9999))
end
local function contains(value,needle)
  if type(value)=='string' then return value:find(needle,1,true)~=nil end
  if type(value)=='table' then for k,v in pairs(value) do if contains(k,needle) or contains(v,needle) then return true end end end
  return false
end
local provider, provider_label
local bridge_url=os.getenv('SCENESIM_PROVIDER_BRIDGE_URL')
if bridge_url and bridge_url~='' then
  package.path='vendor/dcbm/?.lua;vendor/dcbm/?/init.lua;'..package.path
  local ModelProvider=require('typed.local_http_provider')
  local DCBMAdapter=require('typed.dcbm_model_adapter')
  provider=DCBMAdapter.new(ModelProvider.new(bridge_url))
  provider_label='local HTTP provider through loopback bridge'
else
  provider_label='deterministic fixture provider'
end
local path=database_path(); local store=Store.open(path); local engine=Engine.new(store,provider)
-- Input IDs share a per-launch prefix. Continue the serial after the highest
-- persisted turn so a repeated clock/random prefix cannot collide on reopen.
local serial=engine.state.turn; local session=string.format('cli-%d-%04d',os.time(),math.random(0,9999))
local function help()
  print('Commands: /dm mina|ren <message> | /dmlog mina|ren | /invite mina|ren <activity> | /invitations | /room <message> | /remember mina|ren <key>=<value> | /roomlog | /state | /privacy | /help | /quit')
end
local function check_privacy()
  for _,target in ipairs({'mina','ren'}) do
    local projection=engine:projection(target,engine.state.turn+1,'synthetic privacy check',engine.state.beat)
    local other=target=='mina' and 'ren' or 'mina'
    for _,value in pairs(engine.state.knowledge[other]) do
      if contains(projection,value) then return false,target end
    end
    local scene={version=1,turn=engine.state.turn+1,scene='cafe',public_beat=engine.state.beat}
    for _,id in ipairs({'mina','ren'}) do for _,value in pairs(engine.state.knowledge[id]) do
      if contains(scene,value) then return false,'Scene' end
    end end
  end
  return true
end
local function state_summary()
  print(string.format('Turn %d | café | latest beat: %s',engine.state.turn,engine.state.beat or '(quiet café)'))
end
local mina,ren=personas.get('mina'),personas.get('ren')
print(string.format('SceneSim café fixture — %s (%d) and %s (%d)',mina.name,mina.age,ren.name,ren.age))
print('SQLite session: '..path)
print('Store: '..(store_backend=='lua-dbi' and 'Lua DBI SQLite' or 'Python SQLite bridge'))
print('Provider: '..provider_label..'. State and private memories stay in this local session DB.')
state_summary(); help()
for line in io.lines() do
  local command,rest=line:match('^/(%S+)%s*(.-)%s*$')
  if command=='quit' then print('Session saved.'); break
  elseif command=='help' then help()
  elseif command=='state' then state_summary()
  elseif command=='roomlog' then
    local ok,rows=pcall(store.public_room,store)
    if not ok then print('Room log unavailable.')
    elseif rows=='' then print('No room messages yet.')
    else
      for turn,input,reply in rows:gmatch('([^\t\n]+)\t([^\t\n]*)\t([^\t\n]*)\n') do
        print('Room turn '..turn..' | You: '..input..' | Café: '..reply)
      end
    end
  elseif command=='dmlog' then
    local id=rest:match('^(%S+)$')
    if id~='mina' and id~='ren' then print('Usage: /dmlog mina|ren')
    else
      local ok,rows=pcall(PlayerHistory.latest,store,id,50)
      if not ok then print('DM log unavailable.')
      elseif #rows==0 then print('No DM history for '..id..'.')
      else
        for _,pair in ipairs(rows) do
          print(string.format('DM turn %d | You: %s | %s: %s',pair.turn,pair.input,personas.get(id).name,pair.reply))
        end
      end
    end
  elseif command=='invitations' then
    local ids={}; for id in pairs(engine.state.invitations) do ids[#ids+1]=id end; table.sort(ids)
    if #ids==0 then print('No invitations yet.') else
      for _,id in ipairs(ids) do local invitation=engine.state.invitations[id]
        print(string.format('Invitation %s | %s | %s | %s',id,invitation.character,invitation.status,invitation.activity))
      end
    end
  elseif command=='privacy' then
    local okay,who=check_privacy()
    if okay then print('PRIVACY PASS: each Character projection and Scene request excludes other private memories')
    else print('PRIVACY FAIL: leaked private value in '..tostring(who)) end
  elseif command=='remember' then
    local id,pair=rest:match('^(%S+)%s+(.+)$'); local key,value
    if pair then key,value=pair:match('^([^=]+)=(.+)$') end
    if not personas.get(id) or not key or not value then print('Usage: /remember mina|ren <key>=<value>')
    else local ok,err=pcall(engine.remember,engine,id,key,value); print(ok and ('Stored private memory for '..id..'.') or ('Rejected: '..tostring(err))) end
  elseif command=='dm' then
    local id,message=rest:match('^(%S+)%s+(.+)$')
    if not personas.get(id) or not message then print('Usage: /dm mina|ren <message>')
    else
      local next_serial=serial+1
      local call_ok,accepted,result=pcall(engine.ingress,engine,{id=string.format('%s-%04d',session,next_serial),channel='dm',sender='player',character=id,text=message})
      if call_ok and accepted then serial=next_serial; print(personas.get(id).name..': '..result); state_summary() else print('Turn failed: '..tostring(call_ok and result or accepted)) end
    end
  elseif command=='invite' then
    local id,activity=rest:match('^(%S+)%s+(.+)$')
    if not personas.get(id) or not activity or #activity>120 then print('Usage: /invite mina|ren <activity (up to 120 characters)>')
    else
      local next_serial=serial+1
      local call_ok,accepted,result=pcall(engine.ingress,engine,{id=string.format('%s-%04d',session,next_serial),channel='dm',sender='player',character=id,text='Would you like to '..activity..'?',intent='invite',activity=activity})
      if call_ok and accepted then
        serial=next_serial
        local invitation=engine.state.invitations[session..string.format('-%04d',serial)..':invitation']
        print(personas.get(id).name..': '..result)
        print('Invitation '..(invitation and invitation.status or 'open')..' | '..activity)
      else print('Invitation failed: '..tostring(call_ok and result or accepted)) end
    end
  elseif command=='room' then
    if rest=='' then print('Usage: /room <message>') else
      local next_serial=serial+1
      local call_ok,accepted,result=pcall(engine.ingress,engine,{id=string.format('%s-%04d',session,next_serial),channel='room',sender='player',text=rest})
      if call_ok and accepted then serial=next_serial; print('café: '..result); state_summary() else print('Room input failed: '..tostring(call_ok and result or accepted)) end
    end
  else print('Unknown command. Use /help.') end
end
