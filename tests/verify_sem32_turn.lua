package.path='vendor/dcbm/?.lua;vendor/dcbm/?/init.lua;'..package.path
local Codec = require(os.getenv('SCENESIM_SEM32_CODEC_MODULE') or 'Merchant.lua.semantic.SemanticEngine')
local Profile = require(os.getenv('SCENESIM_SEM32_PROFILE_MODULE') or 'Merchant.lua.semantic.SEM32.Profile')
local Bridge = require('typed.sem32_beat').new(Codec,Profile.draftV0())
local Engine = require('typed.engine')
local Store = require('typed.store')
local Provider = require('typed.fixture_provider')
local key='Private synthetic player marker'
local path=assert(arg[1], 'provide a new disposable SQLite path')
local existing=io.open(path,'rb')
if existing then existing:close(); error('refusing existing fixture database') end
local roundtrips=0
local adapter={
 seal=function(header,concept)
   assert(header.event_id=='scene-1' and header.revision==1)
   return Bridge.seal(header,concept)
 end,
 open=function(envelope,rev,seen)
   assert(#envelope.payload==34 and not envelope.payload:find(key,1,true))
   roundtrips=roundtrips+1
   return Bridge.open(envelope,rev,seen)
 end
}
local function scene_source(_,request)
  assert(request.current_dm==nil)
  return {version=1,kind='scene_beat',turn=request.turn,text='Fixture narration',public_cue='concept-quiet-tone'}
end
local function character_source(_,request)
  assert(request.scene_beat==nil and request.scene_cue.concept_id=='concept-quiet-tone')
  assert(request.current_dm==key and request.scene_cue.revision==1)
  return {version=1,kind='speech',turn=request.turn,character='mina',text='Fixture response'}
end
local provider=Provider.new({Scene=scene_source,Character=character_source})
local engine=Engine.new(Store.open(path),provider,adapter)
local request={id='one-turn',channel='dm',sender='player',character='mina',text=key}
assert(engine:ingress(request))
assert(roundtrips==1 and #provider.calls==2)
local provider2=Provider.new({Scene=scene_source,Character=character_source})
local reopened=Engine.new(Store.open(path),provider2,adapter)
local accept,reason=reopened:ingress(request)
assert(not accept and reason=='duplicate')
assert(roundtrips==1 and #provider2.calls==0)
assert(#reopened.store:outbox()==1 and reopened.store:outbox()[1].text=='Fixture response')
local rejected=Provider.new({
 Scene=function(_,r)
   return {version=1,kind='scene_beat',turn=r.turn,text='Normal fallback',public_cue=key}
 end,
 Character=function(_,r)
   assert(r.scene_beat=='Normal fallback' and r.scene_cue==nil)
   return {version=1,kind='speech',turn=r.turn,character='mina',text='Fallback response'}
 end
})
local check=Engine.new(Store.open(path),rejected,adapter)
local _,fallback=check:generate('mina',2,'Fixture input',nil,true)
assert(fallback.text=='Fallback response' and roundtrips==1)
print('verified one real SEM32 Scene-to-Character turn and durable duplicate suppression')
-- Remove only the new disposable DB this invocation required to not pre-exist.
os.remove(path); os.remove(path..'-wal'); os.remove(path..'-shm')
