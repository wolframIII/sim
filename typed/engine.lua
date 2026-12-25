local Text=require('typed.text')
local Engine = {}; Engine.__index = Engine
local personas = require('typed.personas')
local InferenceQueue = require('typed.inference_queue')
local function state()
  return {turn=0, moods={mina=personas.get('mina').mood,ren=personas.get('ren').mood}, relationships={mina={ren={trust=0,affection=0}},ren={mina={trust=0,affection=0}}}, knowledge={mina={},ren={}}, transcript={}}
end
function Engine.new(store, provider, public_beat_codec)
  local self=setmetatable({store=store,public_beat_codec=public_beat_codec,state=state(),
    queue=InferenceQueue.new()},Engine)
  self.state.seen={}; self.state.invitations={}
  self.provider=provider or require('typed.fixture_provider').new()
  self:replay(store:load())
  return self
end
function Engine:apply(e)
  if e.kind=='scene_beat' then self.state.beat=e.text
  elseif e.kind=='input' then self.state.seen[e.input_id]=true; self.state.turn=math.max(self.state.turn,e.turn)
  elseif e.kind=='speech' then
    self.state.turn=math.max(self.state.turn,e.turn)
    self.state.transcript[#self.state.transcript+1]={character=e.character,text=e.text}
  elseif e.kind=='knowledge' then self.state.knowledge[e.character][e.fact]=e.fact_value
  elseif e.kind=='invitation' then
    self.state.invitations[e.fact]={id=e.fact,character=e.character,activity=e.text,status=e.fact_value}
  elseif e.kind=='invitation_decision' then
    local invitation=self.state.invitations[e.fact]
    if invitation then invitation.status=e.fact_value end
  end
end
function Engine:replay(events) for _,e in ipairs(events) do self:apply(e) end end
function Engine:projection(id, turn, current_dm, beat, invitation)
  local p=personas.get(id); assert(p,'unknown persona')
  local known={}; for k,v in pairs(self.state.knowledge[id]) do known[k]=v end
  return {version=1,turn=turn,recipient=id,persona={name=p.name,age=p.age,style=p.style},
    mood=self.state.moods[id],known=known,current_dm=current_dm,scene_beat=beat,invitation=invitation}
end
function Engine:prompt(id)
  local p=self:projection(id,self.state.turn,nil,self.state.beat)
  local parts={p.persona.name,tostring(p.persona.age),p.persona.style,p.mood,p.scene_beat or ''}
  for k,v in pairs(p.known) do parts[#parts+1]=k..'='..v end
  return table.concat(parts,' | ')
end
function Engine:propose(id, action)
  assert(personas.get(id),'unknown persona')
  assert(type(action)=='table' and action.kind=='speech' and type(action.text)=='string' and #action.text>0 and #action.text<=500,'invalid action proposal')
  assert(Text.valid(action.text,500),'speech contains invalid XML text')
  local e={kind='speech',turn=self.state.turn+1,character=id,text=action.text}
  self.store:append({e}); self:apply(e); return e.text
end
function Engine:validate_proposal(role, proposal, turn, character, request)
  assert(type(proposal)=='table' and proposal.version==1 and proposal.turn==turn,'invalid or stale proposal envelope')
  if role=='Scene' then
    assert(proposal.kind=='scene_beat' and type(proposal.text)=='string' and #proposal.text>0 and #proposal.text<=300,'invalid scene proposal')
  elseif role=='Character' then
    assert(proposal.kind=='speech' and proposal.character==character and type(proposal.text)=='string' and #proposal.text>0 and #proposal.text<=500,'invalid character proposal')
    if proposal.action ~= nil then
      assert(request.invitation and type(proposal.action)=='table' and proposal.action.kind=='invitation_decision' and
        proposal.action.invitation_id==request.invitation.id and
        (proposal.action.status=='accepted' or proposal.action.status=='declined' or proposal.action.status=='open'),
        'invalid character action')
    end
  else error('invalid role') end
  assert(Text.valid(proposal.text,role=='Scene' and 300 or 500),'proposal contains invalid XML text')
  return proposal
end
local fallback_scene='The café is quiet and warm, with rain at the windows.'
local fallback_lines={mina='I am listening. Tell me a little more.',ren='I would like to hear more about that.'}
function Engine:provider_proposal(role, request, turn, character)
  -- The provider is synchronous. Enqueue/take/complete makes the one-active
  -- boundary explicit and keeps Scene and Character on the same FIFO path.
  if not self.queue:is_empty() then return nil end
  local accepted=self.queue:enqueue(role,request)
  if not accepted then return nil end
  local task=self.queue:take()
  if not task then return nil end
  local ok,result=pcall(self.provider.complete,self.provider,task.role,task.request)
  local completed=self.queue:complete(task)
  if not completed then return nil end
  if not ok or type(result)~='table' or result.ok~=true then return nil end
  local valid,proposal=pcall(self.validate_proposal,self,role,result.proposal,turn,character,request)
  if not valid then return nil end
  return proposal
end
function Engine:generate(character, turn, current_dm, invitation, schedule_scene)
  -- Scene runs when the café beat has not been established. Ordinary private
  -- DMs reuse it; player text and private turn count do not trigger Scene.
  if schedule_scene == nil then schedule_scene = self.state.beat == nil end
  local scene
  if schedule_scene then
    local scene_request={version=1,turn=turn,scene='cafe',public_beat=self.state.beat}
    scene=self:provider_proposal('Scene',scene_request,turn,character)
    if not scene then scene={version=1,kind='scene_beat',turn=turn,text=self.state.beat or fallback_scene} end
  else
    scene={version=1,kind='scene_beat',turn=turn,text=self.state.beat}
  end
  local request=self:projection(character,turn,current_dm,scene.text,invitation)
  -- Opt-in fixture only. Scene supplies a concept, never a trusted header or packed bytes.
  if self.public_beat_codec and scene.public_cue=='concept-quiet-tone' then
    local h={version=1,kind='scene_beat',visibility='public',event_id='scene-'..turn,revision=turn}
    local envelope=assert(self.public_beat_codec.seal(h,scene.public_cue))
    local cue=assert(self.public_beat_codec.open(envelope,turn,{}))
    request.scene_beat=nil
    request.scene_cue={concept_id=cue.concept_id,revision=cue.revision}
  end
  local speech=self:provider_proposal('Character',request,turn,character)
  if not speech then speech={version=1,kind='speech',turn=turn,character=character,text=fallback_lines[character]} end
  return scene,speech,schedule_scene
end
function Engine:play(id)
  assert(not self.busy,'inference queue already processing'); assert(personas.get(id),'unknown persona')
  self.busy=true
  local turn=self.state.turn+1
  local scene_proposal,speech,scene_scheduled=self:generate(id,turn,'cafe')
  if scene_scheduled then
    local scene={kind='scene_beat',turn=turn,text=scene_proposal.text}
    self.store:append({scene}); self:apply(scene)
  end
  local reply=self:propose(id,{kind='speech',text=speech.text})
  self.busy=false
  return scene.text,reply
end
function Engine:remember(id,key,value)
  assert(personas.get(id) and type(key)=='string' and type(value)=='string')
  assert(not (key..value):find('[\t\r\n]'),'knowledge contains forbidden delimiter')
  local e={kind='knowledge',turn=self.state.turn,character=id,fact=key,fact_value=value}
  self.store:append({e}); self:apply(e)
end
function Engine:ingress(input, schedule_scene)
  assert(schedule_scene==nil or type(schedule_scene)=='boolean','invalid trusted scene schedule')
  assert(type(input)=='table' and type(input.id)=='string' and #input.id>0 and #input.id<=100,'invalid input ID')
  assert(input.channel=='dm' or input.channel=='room','invalid channel')
  assert(input.sender=='player' and type(input.text)=='string' and #input.text>0 and #input.text<=500,'invalid input')
  assert(Text.valid(input.text,500),'input contains invalid XML text')
  if self.state.seen[input.id] then return false,'duplicate' end
  local character=input.character or 'mina'
  assert(personas.get(character),'invalid recipient')
  local turn=self.state.turn+1
  local scene_proposal,speech
  local invitation
  if input.intent=='invite' then
    assert(input.channel=='dm' and type(input.activity)=='string' and #input.activity>0 and #input.activity<=120
      and Text.valid(input.activity,120),'invalid invitation')
    invitation={id=input.id..':invitation',activity=input.activity,status='open'}
  else assert(input.intent==nil,'invalid input intent') end
  local scene_scheduled=false
  if input.channel=='dm' then scene_proposal,speech,scene_scheduled=self:generate(character,turn,input.text,invitation,schedule_scene) end
  local event={kind='input',turn=turn,character=character,text=input.text,input_id=input.id,channel=input.channel,sender=input.sender}
  local reply
  local events={event}
  if input.channel=='dm' then
    local speech_event={kind='speech',turn=turn,character=character,text=speech.text}
    if scene_scheduled then events[#events+1]={kind='scene_beat',turn=turn,text=scene_proposal.text} end
    events[#events+1]=speech_event; reply=speech.text
    if invitation then
      events[#events+1]={kind='invitation',turn=turn,character=character,text=invitation.activity,fact=invitation.id,fact_value='open'}
      if speech.action and speech.action.status~='open' then
        events[#events+1]={kind='invitation_decision',turn=turn,character=character,fact=invitation.id,fact_value=speech.action.status}
      end
    end
  else
    reply=character..' is listening in the café.'
  end
  self.store:commit_turn(events,{{input_id=input.id,channel=input.channel,
    recipient=input.channel=='dm' and 'player' or 'room',character=input.channel=='dm' and character or nil,
    text=reply}})
  for _,e in ipairs(events) do self:apply(e) end
  return true,reply
end
return Engine
