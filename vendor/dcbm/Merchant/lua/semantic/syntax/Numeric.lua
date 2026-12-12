-- The bracketed numeric namespace is separate from the 324-root atlas.
local Numeric = {}
local digits = {
    "Situ", "Pima", "Tupa", "Tisu", "Kitu",
    "Piki", "Sasi", "Sapi", "Siti", "Tipi"
}
local digit_values = {}
for i, name in ipairs(digits) do digit_values[name] = i - 1 end
local magnitudes = { Tuku = 1000, Suta = 100, Tisa = 10 }
local ordered = { { 1000, "Tuku" }, { 100, "Suta" }, { 10, "Tisa" } }

local function body_of(surface)
    if type(surface) ~= "string" or surface:sub(1, 1) ~= "["
        or surface:sub(-1) ~= "]" then return nil, "numeric fence is required" end
    local body = surface:sub(2, -2):match("^%s*(.-)%s*$")
    if body == "" or body:find("[%[%]]") then return nil, "invalid numeric body" end
    return body
end

function Numeric.parse(surface)
    local body, err = body_of(surface)
    if not body then return nil, err end
    if body:match("^%d+$") then
        local value = tonumber(body)
        if value and value <= 9007199254740991 and value % 1 == 0 then return value end
        return nil, "numeric value is out of range"
    end
    local total, previous = 0, math.huge
    for token in body:gmatch("%S+") do
        local coefficient, magnitude = token:match("^([A-Za-z]+)_([A-Za-z]+)$")
        local place, value
        if coefficient then
            place = magnitudes[magnitude]
            value = digit_values[coefficient]
            if not place or not value or value == 0 then
                return nil, "invalid numeric coefficient or magnitude"
            end
            value = value * place
        elseif magnitudes[token] then
            place, value = magnitudes[token], magnitudes[token]
        else
            place, value = 1, digit_values[token]
            if value == nil then return nil, "invalid numeric digit" end
        end
        if place >= previous then return nil, "numeric places must descend" end
        previous = place
        total = total + value
    end
    return total
end

-- Exact semantic entrypoint. Arabic digits never pass through Lua's floating
-- point number type; named numeral forms retain their existing 0..9999 range.
function Numeric.parseExact(surface)
    local body, err = body_of(surface)
    if not body then return nil, err end
    if body:match("^%d+$") then
        local canonical = body:gsub("^0+", "")
        if canonical == "" then canonical = "0" end
        if #canonical > 1024 then return nil, "exact numeric value is too long" end
        return canonical
    end
    local value
    value, err = Numeric.parse(surface)
    if not value then return nil, err end
    return string.format("%.0f", value)
end

function Numeric.renderExact(decimal, style)
    if type(decimal) ~= "string" or #decimal == 0 or #decimal > 1024
        or not decimal:match("^%d+$")
        or (#decimal > 1 and decimal:sub(1, 1) == "0") then
        return nil, "exact native numeral needs a nonnegative integer"
    end
    style = style or "arabic"
    if style == "arabic" then return "[" .. decimal .. "]" end
    if style ~= "native" then return nil, "unknown numeric style" end
    if #decimal > 4 or tonumber(decimal) > 9999 then
        return nil, "native numeric range is 0..9999"
    end
    return Numeric.render(tonumber(decimal), "native")
end

function Numeric.render(value, style)
    if type(value) ~= "number" or value ~= value or value == math.huge
        or value < 0 or value > 9007199254740991 or value % 1 ~= 0 then
        return nil, "invalid numeric value"
    end
    style = style or "arabic"
    if style == "arabic" then return "[" .. string.format("%.0f", value) .. "]" end
    if style ~= "native" then return nil, "unknown numeric style" end
    if value > 9999 then return nil, "native numeric range is 0..9999" end
    if value == 0 then return "[Situ]" end
    local parts, remaining = {}, value
    for _, entry in ipairs(ordered) do
        local magnitude, name = entry[1], entry[2]
        local coefficient = math.floor(remaining / magnitude)
        if coefficient > 0 then
            parts[#parts + 1] = digits[coefficient + 1] .. "_" .. name
            remaining = remaining % magnitude
        end
    end
    if remaining > 0 then parts[#parts + 1] = digits[remaining + 1] end
    return "[" .. table.concat(parts, " ") .. "]"
end

return Numeric
