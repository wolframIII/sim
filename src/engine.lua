local Json=require('src.json')
local Engine={}
local personas={
  mina={name='Mina',age=26,style='observant, warm, and a little playful',private='Mina is considering a career change; she has not told Ren.'},
  ren={name='Ren',age=28,style='dryly funny, thoughtful, and gentle',private='Ren is saving for a trip to the coast; he has not told Mina.'}
}
local fixtures={scene={"Rain softens the café windows. Mina notices Ren sketching the old espresso machine.","The café is closing soon; Ren asks whether Mina would like to continue the conversation another day."},mina={"I like how you notice the little things. What are you drawing?","That sounds nice. Would you like to meet here again next week?"},ren={"It has a stubborn sort of charm. May I show you the sketch?","I'd enjoy that. Shall we pick a day together when we both know our schedules?"}}
local function clone(x) return Json.decode(Json.encode(x)) end
local function default_state()
  return {version=1,scene='cafe',turn=0,current='mina',moods={mina='curious',ren='relaxed'},relationships={mina={ren={trust=0,affection=0}},ren={mina={trust=0,affection=0}}},knowledge={mina={},ren={}},events={}}
end
function Engine.new(store)
  local self=setmetatable({store=store,state=default_state(),queue={},busy=false},{__index=Engine})
  local raw=store:load_json()
  for line in raw:gmatch('[^\n]+') do local ev=Json.decode(line); self:_apply(ev,false) end
  return self
end
function Engine:_apply(ev,persist)
  if ev.type=='turn' then self.state.turn=ev.turn; self.state.current=ev.character; self.state.moods[ev.character]=ev.mood
  elseif ev.type=='knowledge' then self.state.knowledge[ev.character][ev.fact]=ev.value
  elseif ev.type=='relationship' then self.state.relationships[ev.from][ev.to][ev.axis]=ev.delta+self.state.relationships[ev.from][ev.to][ev.axis]
  elseif ev.type=='scene_beat' then self.state.last_beat=ev.text end
  self.state.events[#self.state.events+1]=ev
  if persist then self.store:append_json(Json.encode(ev)) end
end
function Engine:_event(kind,fields)
  fields=fields or {}; fields.version=1; fields.type=kind
  self:_apply(fields,true)
end
function Engine:scene_beat(text)
  assert(type(text)=='string' and #text>0 and #text<=300,'invalid scene beat')
  local e={version=1,type='SceneBeat',scene='cafe',turn=self.state.turn+1,proposed_text=text}
  local encoded=Json.encode(e)
  local received=Json.decode(encoded)
  assert(received.version==1 and received.type=='SceneBeat' and received.scene=='cafe' and received.turn==self.state.turn+1)
  self:_event('scene_beat',{text=received.proposed_text})
  return encoded
end
function Engine:prompt_for(id,beat)
  assert(personas[id],'unknown character')
  local p=personas[id]
  local allowed={character=p.name,age=p.age,style=p.style,mood=self.state.moods[id],beat=beat,known=self.state.knowledge[id]}
  -- Deliberately never includes p.private or another character's knowledge.
  return Json.encode(allowed)
end
function Engine:propose_action(id,action)
  assert(personas[id],'unknown character')
  assert(type(action)=='table' and action.type=='speak' and type(action.text)=='string' and #action.text>0 and #action.text<=500,'invalid or stateful model action')
  self:_event('turn',{turn=self.state.turn+1,character=id,mood=self.state.moods[id]})
  return action.text
end
function Engine:fixture_turn(id)
  assert(not self.busy,'inference queue already processing')
  self.busy=true
  local turn=self.state.turn+1
  self.queue[#self.queue+1]={role='Scene',input=self.state.scene}
  local beat=fixtures.scene[(turn-1)%#fixtures.scene+1]
  local envelope=self:scene_beat(beat)
  self.queue[#self.queue+1]={role=id,input=self:prompt_for(id,beat)}
  local reply=fixtures[id][(turn-1)%#fixtures[id]+1]
  local result=self:propose_action(id,{type='speak',text=reply})
  self.busy=false
  return {beat=envelope,reply=result,queue_depth=#self.queue}
end
function Engine:snapshot() return clone(self.state) end
function Engine.personas() return clone(personas) end
return Engine
