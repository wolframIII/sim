-- Foreign text is quarantined and never treated as a native Root or Word.
local Foreign = {}

function Foreign.parse(surface)
    if type(surface) ~= "string" or #surface < 3
        or surface:sub(1, 1) ~= '"' or surface:sub(-1) ~= '"' then
        return nil, "foreign text requires double quotes"
    end
    local value = surface:sub(2, -2)
    if value:find('"', 1, true) or value:find("[%c]") then
        return nil, "invalid foreign text"
    end
    return value
end

function Foreign.render(value)
    if type(value) ~= "string" or value == ""
        or value:find('"', 1, true) or value:find("[%c]") then
        return nil, "invalid foreign text"
    end
    return '"' .. value .. '"'
end

return Foreign
