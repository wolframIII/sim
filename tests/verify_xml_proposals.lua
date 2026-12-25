local Engine=require('typed.engine')
local Store=require('typed.store')
local Provider=require('typed.fixture_provider')
local path=assert(arg[1])
local existing=io.open(path,'rb')
if existing then existing:close(); error('refusing existing database') end
local provider=Provider.new({
 Scene=function(_,r)
   return {version=1,kind='scene_beat',turn=r.turn,text='bad'..string.char(0)}
 end,
 Character=function(_,r)
   return {version=1,kind='speech',turn=r.turn,character=r.recipient,
     text=string.char(0xed,0xa0,0x80)}
 end
})
local store=Store.open(path)
local engine=Engine.new(store,provider)
for i,activity in ipairs({'visit\0gallery','visit\1gallery',string.char(0xff),string.rep('é',61)}) do
 local ok=pcall(engine.ingress,engine,{id='bad-'..i,channel='dm',sender='player',character='mina',
   text='Invitation',intent='invite',activity=activity})
 assert(not ok)
end
assert(engine.state.turn==0 and #provider.calls==0)
assert(#store:load()==0 and #store:outbox()==0)
assert(engine:ingress({id='valid',channel='dm',sender='player',character='mina',text='Hello'}))
assert(engine.state.beat=='The café is quiet and warm, with rain at the windows.')
local rows=store:outbox()
assert(#rows==1 and rows[1].text=='I am listening. Tell me a little more.')
local reopened=Engine.new(Store.open(path),Provider.new())
assert(reopened.state.turn==1 and reopened.state.beat==engine.state.beat)
assert(not reopened:ingress({id='valid',channel='dm',sender='player',character='mina',text='Hello'}))
print('PASS: invalid provider XML falls back, invalid invitations leave no state, replay remains stable')
