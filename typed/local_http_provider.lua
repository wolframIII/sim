-- Fixed local bridge to Python's standard-library adapter. This is a
-- length-framed single-record protocol, not a general serializer. The Python
-- side uses standard JSON only for llama.cpp's external /completion API.
local http = require('socket.http')
local ltn12 = require('ltn12')

local Provider = {}
Provider.__index = Provider

local function parse_frame(data)
  if type(data) ~= 'string' then return nil, 'invalid_response' end
  local first = data:find('\n', 1, true)
  if not first then return nil, 'invalid_response' end
  local second = data:find('\n', first + 1, true)
  if not second then return nil, 'invalid_response' end
  local status = data:sub(1, first - 1)
  local length_text = data:sub(first + 1, second - 1)
  if not length_text:match('^%d+$') then return nil, 'invalid_response' end
  local size = tonumber(length_text)
  local value = data:sub(second + 1)
  if not size or size > 4096 or #value ~= size then return nil, 'invalid_response' end
  if status == 'OK' then return value end
  if status == 'TIMEOUT' then return nil, 'deadline_exceeded' end
  if status == 'ERROR' then return nil, 'provider_error' end
  return nil, 'invalid_response'
end

function Provider.new(url, timeout_seconds)
  local port = type(url) == 'string' and url:match('^http://127%.0%.0%.1:(%d+)/generate$')
  assert(port and tonumber(port) >= 1 and tonumber(port) <= 65535,
    'provider bridge must use a valid loopback HTTP port')
  timeout_seconds = timeout_seconds or 10
  assert(type(timeout_seconds) == 'number' and timeout_seconds >= 0.1 and timeout_seconds <= 20,
    'bridge timeout must be between 0.1 and 20 seconds')
  return setmetatable({url=url, timeout_seconds=timeout_seconds}, Provider)
end

function Provider:generate(request)
  if type(request) ~= 'table' or getmetatable(request) ~= nil
      or request.capability ~= 'mind' or type(request.input) ~= 'string'
      or #request.input == 0 or #request.input > 4096 then
    return nil, 'invalid_request'
  end
  local body = 'MIND\n' .. tostring(#request.input) .. '\n' .. request.input
  local response = {}
  http.TIMEOUT = self.timeout_seconds
  local _, code = http.request({
    url=self.url, method='POST',
    headers={['content-type']='application/vnd.scenesim.prompt-v1',
      ['content-length']=tostring(#body)},
    source=ltn12.source.string(body), sink=ltn12.sink.table(response)
  })
  if tonumber(code) ~= 200 then return nil, 'provider_unavailable' end
  return parse_frame(table.concat(response))
end

return Provider
