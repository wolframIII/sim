local Fake={}; Fake.__index=Fake
local XMPPIngress=require('typed.xmpp_ingress')
function Fake.new(engine, routes)
  return setmetatable({engine=engine,ingress=XMPPIngress.new(engine,routes)},Fake)
end
function Fake:receive(stanza) return self.ingress:receive(stanza) end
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
