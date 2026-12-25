package.path='vendor/dcbm/?.lua;vendor/dcbm/?/init.lua;'..package.path
local codec=require('Merchant.lua.semantic.SemanticEngine')
local profile=require('Merchant.lua.semantic.SEM32.Profile')
local factory=require('typed.sem32_beat')
local bridge=factory.new(codec,profile.draftV0())
local caps=assert(bridge.capabilities('draft-sem32-v0'))
assert(caps.version==1 and caps.visibility=='public' and #caps.concepts==1)
assert(caps.concepts[1]=='concept-quiet-tone')
caps.concepts[1]='unreviewed'
assert(bridge.capabilities('draft-sem32-v0').concepts[1]=='concept-quiet-tone')
local missing,reason=bridge.capabilities('draft-sem32-v1')
assert(not missing and reason=='unsupported profile')
assert(not pcall(factory.new,codec,profile.draftV1()))
local h={version=1,kind='scene_beat',visibility='public',event_id='cue-test',revision=2}
assert(not bridge.seal(h,'unreviewed'))
local envelope=assert(bridge.seal(h,'concept-quiet-tone'))
local cue=assert(bridge.open(envelope,2,{}))
assert(cue.concept_id=='concept-quiet-tone')
assert(not bridge.open(envelope,1,{}))
assert(not bridge.open(envelope,2,{['cue-test']=true}))
envelope.profile='draft-sem32-v1'
assert(not bridge.open(envelope,2,{}))
print('PASS: reviewed cue capability, unsupported profile and cue, stale and duplicate envelopes')
