local Store = require('typed.store')
local Engine = require('typed.engine')
local Provider = require('typed.fixture_provider')
local path = arg[1] or 'work/invitation-validation.sqlite3'
os.remove(path); os.remove(path..'-wal'); os.remove(path..'-shm')
local provider = Provider.new({Character=function(_,request)
  return {version=1,kind='speech',turn=request.turn,character=request.recipient,
    text='That sounds nice.',action={kind='invitation_decision',
      invitation_id='wrong-invitation-id',status='accepted'}}
end})
local engine = Engine.new(Store.open(path),provider)
local trust,affection=engine.state.relationships.mina.ren.trust,engine.state.relationships.mina.ren.affection
local ok,reply=engine:ingress({id='invalid-action-1',channel='dm',sender='player',character='mina',
  text='Would you like to visit the gallery?',intent='invite',activity='visit the gallery'})
assert(ok and reply=='I am listening. Tell me a little more.', 'invalid action did not use safe fallback')
local invitation=engine.state.invitations['invalid-action-1:invitation']
assert(invitation and invitation.status=='pending','invalid action changed invitation state')
assert(engine.state.relationships.mina.ren.trust==trust and engine.state.relationships.mina.ren.affection==affection,
  'invitation or dialogue changed relationship scores')
local scene_payload,character_payload=provider.payloads[1].request,provider.payloads[2].request
assert(scene_payload.invitation==nil and scene_payload.current_dm==nil,
  'private invitation or DM leaked into Scene request')
assert(character_payload.invitation.id=='invalid-action-1:invitation' and
  character_payload.current_dm=='Would you like to visit the gallery?',
  'invitee did not receive its private invitation context')
print('PASS: malformed Character action falls back to dialogue and leaves invitation pending')
