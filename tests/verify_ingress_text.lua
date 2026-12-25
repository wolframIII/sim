local Engine=require('typed.engine')
local Store=require('typed.store')
local Provider=require('typed.fixture_provider')
local Ingress=require('typed.xmpp_ingress')
local path=assert(arg[1])
local existing=io.open(path,'rb')
if existing then existing:close(); error('refusing existing database') end
local provider=Provider.new()
local store=Store.open(path)
local engine=Engine.new(store,provider)
local ingress=Ingress.new(engine)
local function stanza(text,id)
 return {type='chat',from='player@sim.invalid/client',to='mina@sim.invalid',
  authenticated_bare_jid='player@sim.invalid',id=id,body=text}
end
local invalid={'bad\0text','bad\1text','bad\11text','bad\ttext','bad\rtext','bad\ntext',
 string.char(0xc0,0xaf),string.char(0xed,0xa0,0x80),string.char(0xef,0xbf,0xbe),
 string.char(0xf4,0x90,0x80,0x80),string.char(0xe2,0x82),string.rep('é',251)}
for i,text in ipairs(invalid) do
 local ok,accepted=pcall(ingress.receive,ingress,stanza(text,'bad-'..i))
 assert(ok and not accepted,'normalized ingress accepted invalid text '..i)
 local direct=pcall(engine.ingress,engine,{id='direct-'..i,channel='dm',sender='player',character='mina',text=text})
 assert(not direct,'direct ingress accepted invalid text '..i)
end
assert(engine.state.turn==0 and #provider.calls==0)
assert(#store:load()==0 and #store:outbox()==0)
local text='Bonjour, café! 你好 🌸'
assert(ingress:receive(stanza(text,'valid')))
assert(not ingress:receive(stanza(text,'valid')))
assert(ingress:receive(stanza(string.rep('é',250),'limit')))
local reopened=Engine.new(Store.open(path),Provider.new())
assert(reopened.state.turn==2 and #reopened.store:outbox()==2)
assert(not Ingress.new(reopened):receive(stanza(text,'valid')))
print('PASS: UTF-8 byte bounds, XML scalars, unchanged rejected state and replay')
