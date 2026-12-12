local Provider={}; Provider.__index=Provider
local beats={
  'Rain softens the café windows. Mina notices Ren sketching the old espresso machine.',
  'The café is closing soon; Ren asks whether Mina would like to continue the conversation another day.',
}
local lines={
  mina={'I like how you notice the little things. What are you drawing?','That sounds nice. Would you like to meet here again next week?'},
  ren={'It has a stubborn sort of charm. May I show you the sketch?',"I'd enjoy that. Shall we pick a day together when we both know our schedules?"},
}
function Provider.new(overrides)
  return setmetatable({busy=false,calls={},payloads={},max_concurrency=0,overrides=overrides or {}},Provider)
end
function Provider:complete(role,request)
  assert(not self.busy,'provider called concurrently')
  assert(role=='Scene' or role=='Character','unknown provider role')
  self.busy=true; self.max_concurrency=math.max(self.max_concurrency,1)
  self.calls[#self.calls+1]={role=role,recipient=request.recipient,turn=request.turn}
  local function copy(t)
    if type(t)~='table' then return t end
    local r={}; for k,v in pairs(t) do r[k]=copy(v) end; return r
  end
  self.payloads[#self.payloads+1]={role=role,request=copy(request)}
  local ok,result=pcall(function()
    local override=self.overrides[role]
    if override then return override(role,request) end
    if role=='Scene' then
      local n=((request.turn-1)%#beats)+1
      return {version=1,kind='scene_beat',turn=request.turn,text=beats[n]}
    end
    assert(request.version==1 and request.persona and request.current_dm,'invalid Character projection')
    local n=((request.turn-1)%#lines[request.recipient])+1
    local proposal={version=1,kind='speech',turn=request.turn,character=request.recipient,text=lines[request.recipient][n]}
    if request.invitation then
      proposal.action={kind='invitation_decision',invitation_id=request.invitation.id,
        status=request.recipient=='mina' and 'accepted' or 'declined'}
    end
    return proposal
  end)
  self.busy=false
  if not ok then return {ok=false,code='provider_error',diagnostic=tostring(result)} end
  if type(result)=='table' and result.ok~=nil then return result end
  return {ok=true,proposal=result}
end
return Provider
