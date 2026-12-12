-- The codec and profile module names are supplied by the local test environment.
package.path='vendor/dcbm/?.lua;vendor/dcbm/?/init.lua;'..package.path
local engine=require(os.getenv('SCENESIM_SEM32_CODEC_MODULE') or 'Merchant.lua.semantic.SemanticEngine')
local profiles=require(os.getenv('SCENESIM_SEM32_PROFILE_MODULE') or 'Merchant.lua.semantic.SEM32.Profile')
local bridge=require('typed.sem32_beat').new(engine,profiles.draftV0())
local header={version=1,kind='scene_beat',visibility='public',event_id='sim-test-1',revision=9}
local enc=assert(bridge.seal(header,'concept-quiet-tone'))
local function hex(s) return (s:gsub('.',function(x)return ('%02x'):format(x:byte())end)) end
assert(hex(enc.payload)=='533332440e64726166742d73656d33322d76300100000002000000010105487fc000')
assert(bridge.open(enc,9,{}).concept_id=='concept-quiet-tone')
assert(select(2,bridge.open(enc,10,{}))=='stale revision')
assert(select(2,bridge.open(enc,9,{['sim-test-1']=true}))=='duplicate event')
assert(not bridge.seal(header,'SYNTHETIC_CHARACTER_PRIVATE_MARKER'))
header.private='SYNTHETIC_CHARACTER_PRIVATE_MARKER'
assert(not bridge.seal(header,'concept-quiet-tone'))
assert(not enc.payload:find(header.private,1,true) and not enc.header.private)
assert(not bridge.open({header=enc.header,profile='bad',payload=enc.payload},9,{}))
assert(not bridge.open({header=enc.header,profile=enc.profile,payload=enc.payload:sub(1,-2)},9,{}))
local other=assert(engine.encodeSEM32(assert(engine.parseConlang('PIPI.'))))
assert(not bridge.open({header=enc.header,profile=enc.profile,payload=other},9,{}))
print('verified pinned SEM32 public cue, golden, profile, length, replay and privacy guards')
