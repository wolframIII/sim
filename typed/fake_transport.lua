local Fake={}; Fake.__index=Fake
function Fake.new(engine) return setmetatable({engine=engine},Fake) end
function Fake:receive(input) return self.engine:ingress(input) end
function Fake:deliver_pending()
  local pending=self.engine.store:pending(); local sent=0
  for _,row in ipairs(pending) do
    -- The fake recipient persists stable delivery IDs and deduplicates retries.
    self.engine.store:fake_receive(row.delivery_id,row.recipient)
    self.engine.store:acknowledge(row.delivery_id)
    sent=sent+1
  end
  return sent
end
return Fake
