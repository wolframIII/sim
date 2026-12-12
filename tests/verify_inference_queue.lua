local Queue = require('typed.inference_queue')

assert(not pcall(Queue.new, {max_pending=0}))
assert(not pcall(Queue.new, {max_pending=1.5}))

local queue = Queue.new({max_pending=2})
local scene_request = {version=1, turn=1}
local character_request = {version=1, turn=1, recipient='mina'}
assert(queue:enqueue('Scene', scene_request))
assert(queue:enqueue('Character', character_request))
local accepted, reason = queue:enqueue('Character', {version=1, turn=2})
assert(not accepted and reason == 'queue_full')
assert(not queue:enqueue('Unknown', {}))
assert(not queue:enqueue('Scene', setmetatable({}, {})))
assert(queue:size() == 2)

local first = assert(queue:take())
assert(first.role == 'Scene' and first.request == scene_request)
local overlapping, busy = queue:take()
assert(not overlapping and busy == 'busy')
assert(not queue:complete({id=first.id}))
assert(queue:size() == 2)
assert(queue:complete(first))

local second = assert(queue:take())
assert(second.role == 'Character' and second.request == character_request)
assert(queue:complete(second))
assert(queue:is_empty() and queue:take() == nil)

for i = 1, 50 do
  assert(queue:enqueue(i % 2 == 1 and 'Scene' or 'Character', {turn=i}))
  local task = assert(queue:take())
  assert(task.request.turn == i)
  assert(queue:complete(task))
end
assert(queue:is_empty())
print('verified bounded FIFO, single active slot, stale completion and repeated reuse')
