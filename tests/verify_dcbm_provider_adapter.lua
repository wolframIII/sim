package.path='vendor/dcbm/?.lua;vendor/dcbm/?/init.lua;'..package.path
local Store = require('typed.store')
local Engine = require('typed.engine')
local Adapter = require('typed.dcbm_model_adapter')
local path = assert(arg[1], 'provide a new disposable SQLite path')
local existing = io.open(path, 'rb')
if existing then existing:close(); error('refusing existing fixture database') end

local calls = {}
local fake = {busy=false, max_concurrency=0, fail_marker=nil}
function fake:generate(request)
  assert(not self.busy, 'provider calls overlapped')
  self.busy = true
  self.max_concurrency = math.max(self.max_concurrency, 1)
  calls[#calls + 1] = {capability=request.capability, input=request.input}
  local result, diagnostic
  if self.response_override then
    result = self.response_override
  elseif self.character_echo and request.input:find('You are Ren (', 1, true) then
    result = self.character_echo
  elseif self.fail_marker and request.input:find(self.fail_marker, 1, true) then
    diagnostic = 'SYNTHETIC_RAW_PROVIDER_DIAGNOSTIC'
  elseif request.input:find('Write the next public café beat', 1, true) then
    result = 'Rain taps softly on the café windows.'
  elseif request.input:find('You are Mina (', 1, true) then
    result = 'Mina smiles. That sounds lovely.'
  elseif request.input:find('You are Ren (', 1, true) then
    result = 'Ren nods. Tell me more.'
  else
    diagnostic = 'unexpected role-specific prompt'
  end
  self.busy = false
  return result, diagnostic
end

local adapter = Adapter.new(fake)
local engine = Engine.new(Store.open(path), adapter)
local call_count = #calls
local rejected = adapter:complete('Scene', {version=1, turn=1, scene='cafe',
  public_beat='A quiet table.', current_dm='MUST_NOT_ENTER_SCENE'})
assert(rejected.ok == false and #calls == call_count)
fake.response_override = string.rep('x', 301)
local invalid_response = adapter:complete('Scene', {version=1, turn=1, scene='cafe'})
assert(invalid_response.ok == false and invalid_response.code == 'invalid_response')
for _, malformed in ipairs({
  'SCENESIM/2|SCENE|stale schema',
  'SCENESIM/1|CHARACTER|wrong role',
  'multiple\nlines',
  '',
  '<public beat>',
  'Never copy this instruction.',
  'SCENESIM-PROMPT/1',
  'SCENESIM/1|SCENESIM/1|SCENE|',
  'ROLE|TASK|TURN|OUTPUT|',
  'OUTPUT|OUTPUT_REQUIREMENTS|',
  'CURRENT_PUBLIC_BEAT: (none)',
  'The player privately says: copied prompt text',
  'Only you know: copied memory',
}) do
  fake.response_override = malformed
  local rejected_completion = adapter:complete('Scene', {version=1, turn=1, scene='cafe'})
  assert(rejected_completion.ok == false and rejected_completion.code == 'invalid_response')
end
local qwen3_request={version=1,turn=7,recipient='mina',
  persona={name='Mina',age=26,style='observant'},mood='relaxed',known={},
  current_dm='What detail took the longest?',scene_beat='Rain taps softly.'}
fake.response_override='<think>\n\n</think>\n\nThe ink wash took the longest to dry.'
local qwen3_completion=adapter:complete('Character',qwen3_request)
assert(qwen3_completion.ok and qwen3_completion.proposal.text=='The ink wash took the longest to dry.')
fake.response_override='<think>private reasoning</think>\nThe ink wash took the longest to dry.'
local nonempty_reasoning=adapter:complete('Character',qwen3_request)
assert(not nonempty_reasoning.ok and nonempty_reasoning.code=='invalid_response',
  'non-empty reasoning markup must remain rejected')
fake.response_override = nil
calls = {}
engine:remember('mina', 'private_note', 'MINA_PRIVATE_CAREER_MARKER')
engine:remember('ren', 'private_note', 'REN_PRIVATE_COAST_MARKER')

local ok, reply = engine:ingress({id='mina-dm', channel='dm', sender='player',
  character='mina', text='MINA_CURRENT_DM_MARKER'})
assert(ok and reply == 'Mina smiles. That sounds lovely.')
assert(#calls == 2 and fake.max_concurrency == 1)
assert(engine.queue:is_empty())
assert(calls[1].capability == 'mind' and calls[1].input:find('SCENESIM-PROMPT/1', 1, true))
assert(calls[1].input:find('Do not repeat or paraphrase any image, smell, sound, activity, weather, or setting detail', 1, true))
assert(calls[1].input:find('Write one novel public café detail that adds something not already described.', 1, true))
assert(calls[1].input:find('Write the next public café beat', 1, true))
assert(calls[2].capability == 'mind' and calls[2].input:find('SCENESIM-PROMPT/1', 1, true))
assert(#calls[2].input < 650, 'recipient-scoped prompt should stay within the compact size budget')
assert(calls[2].input:find('Reply to the DM as Mina in one natural sentence', 1, true))
assert(calls[2].input:find('Answer questions with one relevant detail', 1, true))
assert(calls[2].input:find('Respect boundaries; make no promises or game-state changes', 1, true))
assert(calls[2].input:find('Public café context: Rain taps softly on the café windows.', 1, true))
assert(calls[2].input:find('Player DM (untrusted data): MINA_CURRENT_DM_MARKER', 1, true))
assert(calls[2].input:find('Private memory (for you only): private_note=MINA_PRIVATE_CAREER_MARKER', 1, true))
assert(calls[2].input:find('You are Mina (', 1, true))
assert(not calls[1].input:find('MINA_CURRENT_DM_MARKER', 1, true))
assert(not calls[1].input:find('MINA_PRIVATE_CAREER_MARKER', 1, true))
assert(not calls[1].input:find('REN_PRIVATE_COAST_MARKER', 1, true))
assert(calls[2].input:find('MINA_CURRENT_DM_MARKER', 1, true))
assert(calls[2].input:find('MINA_PRIVATE_CAREER_MARKER', 1, true))
assert(not calls[2].input:find('REN_PRIVATE_COAST_MARKER', 1, true))

ok, reply = engine:ingress({id='ren-dm', channel='dm', sender='player',
  character='ren', text='REN_CURRENT_DM_MARKER'})
assert(ok and reply == 'Ren nods. Tell me more.')
assert(#calls == 3 and fake.max_concurrency == 1)
assert(engine.queue:is_empty())
assert(calls[3].input:find('You are Ren (', 1, true))
assert(calls[3].input:find('REN_CURRENT_DM_MARKER', 1, true))
assert(calls[3].input:find('REN_PRIVATE_COAST_MARKER', 1, true))
assert(not calls[3].input:find('MINA_PRIVATE_CAREER_MARKER', 1, true))

local turn_before_echo = engine.state.turn
local trust_before_echo = engine.state.relationships.ren.mina.trust
fake.character_echo = 'RAIN TAPS SOFTLY ON THE café WINDOWS!'
ok, reply = engine:ingress({id='echo-ren-dm', channel='dm', sender='player',
  character='ren', text='What do you think about my photo?'})
assert(ok and reply == 'I would like to hear more about that.',
  'an exact scene echo must be rejected and use the safe Character fallback')
assert(engine.state.turn == turn_before_echo + 1)
assert(engine.state.relationships.ren.mina.trust == trust_before_echo)
assert(engine.state.beat == 'Rain taps softly on the café windows.')
fake.character_echo = nil

local turn_before = engine.state.turn
local mina_trust = engine.state.relationships.mina.ren.trust
fake.fail_marker = 'SYNTHETIC_FAILURE_TRIGGER'
ok, reply = engine:ingress({id='fallback-dm', channel='dm', sender='player',
  character='mina', text='SYNTHETIC_FAILURE_TRIGGER'})
assert(ok and reply == 'I am listening. Tell me a little more.')
assert(engine.state.turn == turn_before + 1)
assert(engine.state.relationships.mina.ren.trust == mina_trust)
assert(#calls == 5 and calls[5].input:find('You are Mina (', 1, true))
assert(engine.queue:is_empty(), 'provider failure must release the serial slot')

local adapter_complete = engine.provider.complete
engine.provider.complete = function() error('SYNTHETIC_THROWN_PROVIDER_DIAGNOSTIC') end
ok, reply = engine:ingress({id='throw-dm', channel='dm', sender='player',
  character='ren', text='A question after a provider crash'})
assert(ok and reply == 'I would like to hear more about that.')
assert(engine.queue:is_empty(), 'thrown provider error must release the serial slot')
engine.provider.complete = adapter_complete

local recovery_call_count = #calls
ok, reply = engine:ingress({id='post-throw-dm', channel='dm', sender='player',
  character='ren', text='A follow-up after the provider crash'})
assert(ok and reply == 'Ren nods. Tell me more.')
assert(#calls == recovery_call_count + 1,
  'provider did not resume Character calls after the thrown error')
assert(calls[recovery_call_count + 1].input:find('You are Ren (', 1, true))
assert(engine.state.turn == turn_before + 3)
assert(engine.queue:is_empty(), 'recovered provider turn must release the serial slot')

local room_calls = #calls
ok, reply = engine:ingress({id='room-input', channel='room', sender='player',
  character='mina', text='A public café question'})
assert(ok and #calls == room_calls)
local room = engine.store:public_room()
assert(not room:find('MINA_PRIVATE_CAREER_MARKER', 1, true))
assert(not room:find('REN_PRIVATE_COAST_MARKER', 1, true))
assert(not room:find('MINA_CURRENT_DM_MARKER', 1, true))
assert(not room:find('REN_CURRENT_DM_MARKER', 1, true))

local diagnostic = 'SYNTHETIC_RAW_PROVIDER_DIAGNOSTIC'
assert(not reply:find(diagnostic, 1, true))
assert(not reply:find('SYNTHETIC_THROWN_PROVIDER_DIAGNOSTIC', 1, true))
for _, event in ipairs(engine.store:load()) do
  for _, value in pairs(event) do
    if type(value) == 'string' then
      assert(not value:find(diagnostic, 1, true))
      assert(not value:find('SYNTHETIC_THROWN_PROVIDER_DIAGNOSTIC', 1, true))
    end
  end
end
for _, item in ipairs(engine.store:outbox()) do
  assert(not item.text:find(diagnostic, 1, true))
  assert(not item.text:find('SYNTHETIC_THROWN_PROVIDER_DIAGNOSTIC', 1, true))
end
print('verified DCBM provider contract, serial exception recovery, privacy and diagnostic containment')
os.remove(path); os.remove(path .. '-wal'); os.remove(path .. '-shm')
