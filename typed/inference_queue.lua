-- Bounded FIFO for synchronous provider requests. It owns no gameplay state.
local Queue = {}
Queue.__index = Queue

local DEFAULT_MAX_PENDING = 16
Queue.DEFAULT_MAX_PENDING = DEFAULT_MAX_PENDING

local function capacity(value)
  if value == nil then return DEFAULT_MAX_PENDING end
  assert(type(value) == 'number' and value % 1 == 0 and value >= 1 and value <= 10000,
    'max_pending must be an integer from 1 to 10000')
  return value
end

function Queue.new(opts)
  opts = opts or {}
  return setmetatable({
    max_pending = capacity(opts.max_pending),
    pending = {},
    active = nil,
    next_id = 1,
  }, Queue)
end

function Queue:size()
  return #self.pending + (self.active and 1 or 0)
end

function Queue:is_empty()
  return self:size() == 0
end

function Queue:enqueue(role, request)
  if role ~= 'Scene' and role ~= 'Character' then return false, 'invalid_role' end
  if type(request) ~= 'table' or getmetatable(request) ~= nil then
    return false, 'invalid_request'
  end
  if self:size() >= self.max_pending then return false, 'queue_full' end

  local task = {id=self.next_id, role=role, request=request}
  self.next_id = self.next_id + 1
  self.pending[#self.pending + 1] = task
  return true, task.id
end

function Queue:take()
  if self.active then return nil, 'busy' end
  if #self.pending == 0 then return nil, 'empty' end
  self.active = table.remove(self.pending, 1)
  return self.active
end

function Queue:complete(task)
  if not task or self.active ~= task then return false, 'stale_task' end
  self.active = nil
  return true
end

return Queue
