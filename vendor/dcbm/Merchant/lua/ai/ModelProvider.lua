local ModelProvider = {}

-- A provider handles semantic requests, never transport or business packets.
-- Invalid or unavailable output is ordinary fallback, not a transaction error.
function ModelProvider.generate(provider, request)
    if type(provider) ~= "table" or type(provider.generate) ~= "function" then
        return nil, "ModelProvider.generate is unavailable"
    end
    if type(request) ~= "table" or (request.capability ~= "mind"
        and request.capability ~= "translate")
        or type(request.input) ~= "string" or #request.input > 4096 then
        return nil, "invalid model request"
    end
    local ok, response, err = pcall(provider.generate, provider, {
        capability = request.capability,
        input = request.input
    })
    if not ok then return nil, "ModelProvider failed" end
    if response == nil then return nil, err or "ModelProvider unavailable" end
    if type(response) ~= "string" or #response > 4096 then
        return nil, "invalid model response"
    end
    return response
end

return ModelProvider
