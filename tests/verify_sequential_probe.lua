package.path='vendor/dcbm/?.lua;vendor/dcbm/?/init.lua;'..package.path
local Codec=require('Merchant.lua.semantic.SemanticEngine')
local Profile=require('Merchant.lua.semantic.SEM32.Profile')
local bridge=require('typed.sem32_beat').new(Codec,Profile.draftV0())
local Engine=require('typed.engine')
local Store=require('typed.store')
local Provider=require('typed.fixture_provider')
local path,phase=assert(arg[1]),assert(tonumber(arg[2]))
local markers={mina='MINA_PRIVATE_COPPER',ren='REN_PRIVATE_INDIGO'}
local beats={'A quiet tone hangs over the café.', 'The quiet tone settles as the café opens.',
             'The quiet tone continues beside the window.', 'The quiet tone fades as the café closes.'}
local roundtrips,projection_checks=0,0
local adapter={
 seal=bridge.seal,
 open=function(envelope,revision,seen)
   roundtrips=roundtrips+1
   return bridge.open(envelope,revision,seen)
 end
}
local provider=Provider.new({
 Scene=function(_,r)
   assert(r.current_dm==nil)
   for _,marker in pairs(markers) do
     assert(not (r.public_beat or ''):find(marker,1,true))
   end
   return {version=1,kind='scene_beat',turn=r.turn,text=beats[r.turn],public_cue='concept-quiet-tone'}
 end,
 Character=function(_,r)
   assert(r.scene_cue.concept_id=='concept-quiet-tone' and r.scene_cue.revision==r.turn)
   local other=r.recipient=='mina' and 'ren' or 'mina'
   assert(r.known.marker==markers[r.recipient] and r.known.marker~=markers[other])
   assert(not r.current_dm:find(markers[other],1,true))
   projection_checks=projection_checks+1
   local proposal={version=1,kind='speech',turn=r.turn,character=r.recipient,text='I hear the quiet tone.'}
   -- A proposed action without an invitation must be rejected.
   if r.turn==4 then proposal.action={kind='invitation_decision',invitation_id='invented',status='accepted'} end
   return proposal
 end
})
local engine=Engine.new(Store.open(path),provider,adapter)
if phase==1 then
 assert(engine.state.turn==0)
 for id,marker in pairs(markers) do engine:remember(id,'marker',marker) end
else
 assert(engine.state.turn==2 and engine.state.beat==beats[2])
 for id,marker in pairs(markers) do assert(engine.state.knowledge[id].marker==marker) end
end
for turn=(phase==1 and 1 or 3),(phase==1 and 2 or 4) do
 local id=turn%2==1 and 'mina' or 'ren'
 local input={id='sequence-'..turn,channel='dm',sender='player',character=id,text='Private message '..turn}
 assert(engine:ingress(input,true))
 local accepted,reason=engine:ingress(input,true)
 assert(not accepted and reason=='duplicate')
 assert(engine.state.beat==beats[turn] and engine.state.turn==turn)
 assert(#provider.calls==(turn-(phase==1 and 0 or 2))*2)
 local n=#provider.calls
 assert(provider.calls[n-1].role=='Scene' and provider.calls[n].role=='Character')
end
assert(roundtrips==2 and projection_checks==2 and next(engine.state.invitations)==nil)
local distinct={}; for _,beat in ipairs(beats) do distinct[beat]=true end
local count=0; for _ in pairs(distinct) do count=count+1 end; assert(count==4)
for _,row in ipairs(engine.store:outbox()) do
 for _,marker in pairs(markers) do assert(not row.text:find(marker,1,true)) end
end
if phase==2 then
 assert(engine:ingress({id='sequence-room',channel='room',sender='player',text='Public greeting'}))
 assert(engine.state.beat==beats[4])
 local rows=engine.store:outbox()
 assert(#rows==5 and rows[5].channel=='room')
 assert(rows[4].text=='I would like to hear more about that.')
 for _,marker in pairs(markers) do assert(not rows[5].text:find(marker,1,true)) end
end
print('PASS phase '..phase)
