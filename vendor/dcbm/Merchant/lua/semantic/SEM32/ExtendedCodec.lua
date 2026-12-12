-- Opt-in draft extension carrying language occurrence bindings. R32/N32 codes
-- come only from a caller-supplied profile registry; no ID or number is
-- silently hashed, truncated, or assigned a permanent wire value.
local BinaryCodec = require("Merchant.lua.semantic.SEM32.BinaryCodec")
local Sentence = require("Merchant.lua.semantic.syntax.Sentence")
local Validator = require("Merchant.lua.semantic.Validator")

local ExtendedCodec = {}
local magic = "S32E"

local function u16(value, order)
    local a, b = math.floor(value / 256), value % 256
    if order == "le" then return string.char(b, a) end
    return string.char(a, b)
end

local function u32(value, order)
    local a = math.floor(value / 16777216) % 256
    local b = math.floor(value / 65536) % 256
    local c = math.floor(value / 256) % 256
    local d = value % 256
    if order == "le" then return string.char(d, c, b, a) end
    return string.char(a, b, c, d)
end

local function sorted_keys(map)
    local keys = {}
    for key in pairs(map or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

local function short_string(value)
    if #value > 255 then return nil, "semantic symbol exceeds draft profile" end
    return string.char(#value) .. value
end

local function reference(value, profile)
    local code = profile.reference_code and profile.reference_code[value]
    if code == nil then return nil, "R32 profile does not map " .. tostring(value) end
    return u32(code, profile.byte_order)
end

function ExtendedCodec.encode(envelope, profile)
    if type(profile) ~= "table" or type(profile.id) ~= "string"
        or not profile.reference_code or not profile.number_code then
        return nil, "an explicit R32/N32 profile is required"
    end
    if type(envelope) ~= "table" or envelope.version ~= 1 then
        return nil, "invalid meaning envelope"
    end
    for key in pairs(envelope) do
        if key ~= "version" and key ~= "sentence" and key ~= "bindings" then
            return nil, "unsupported meaning envelope field"
        end
    end
    local ok, err = Sentence.validate(envelope.sentence)
    if not ok then return nil, err end
    ok, err = Validator.validate({ version = 1, layer = "language", nodes = envelope.bindings })
    if not ok then return nil, err end
    for _, node in ipairs(envelope.bindings) do
        if node.atoms and #node.atoms > 0 then
            return nil, "draft Block codec cannot represent typed atoms"
        end
    end
    if #envelope.bindings ~= #envelope.sentence.blocks or #envelope.bindings > 65535 then
        return nil, "bindings must match Sentence Blocks"
    end
    local inner, inner_err = BinaryCodec.encode(envelope.sentence, profile)
    if not inner then return nil, inner_err end
    if #profile.id > 255 then return nil, "profile ID is too long" end
    local parts = {
        magic, string.char(#profile.id), profile.id,
        u32(#inner, profile.byte_order), u16(#envelope.bindings, profile.byte_order), inner
    }
    for _, node in ipairs(envelope.bindings) do
        local encoded, ref_err = reference(node.id, profile)
        if not encoded then return nil, ref_err end
        parts[#parts + 1] = encoded
        parts[#parts + 1] = string.char(node.source_id and 1 or 0)
        if node.source_id then
            encoded, ref_err = reference(node.source_id, profile)
            if not encoded then return nil, ref_err end
            parts[#parts + 1] = encoded
        end
        encoded, err = short_string(node.kind)
        if not encoded then return nil, err end
        parts[#parts + 1] = encoded
        local ref_keys = sorted_keys(node.refs)
        local value_keys = sorted_keys(node.values)
        if #ref_keys > 65535 or #value_keys > 65535 then
            return nil, "too many semantic fields"
        end
        parts[#parts + 1] = u16(#ref_keys, profile.byte_order)
        for _, key in ipairs(ref_keys) do
            encoded, err = short_string(key)
            if not encoded then return nil, err end
            parts[#parts + 1] = encoded
            encoded, ref_err = reference(node.refs[key], profile)
            if not encoded then return nil, ref_err end
            parts[#parts + 1] = encoded
        end
        parts[#parts + 1] = u16(#value_keys, profile.byte_order)
        for _, key in ipairs(value_keys) do
            encoded, err = short_string(key)
            if not encoded then return nil, err end
            parts[#parts + 1] = encoded
            local value = node.values[key]
            if value == false then parts[#parts + 1] = string.char(0)
            elseif value == true then parts[#parts + 1] = string.char(1)
            else
                local code = profile.number_code[value]
                if code == nil then return nil, "N32 profile does not map numeric value" end
                parts[#parts + 1] = string.char(2) .. u32(code, profile.byte_order)
            end
        end
    end
    local bytes = table.concat(parts)
    if #bytes > BinaryCodec.MAX_PACKET_BYTES then
        return nil, "draft semantic packet exceeds 64 KiB"
    end
    return bytes
end

local function reader(bytes, order)
    local cursor = 1
    local result = {}
    function result:take(count)
        if count < 0 or cursor + count - 1 > #bytes then return nil end
        local value = bytes:sub(cursor, cursor + count - 1)
        cursor = cursor + count
        return value
    end
    function result:byte()
        local value = self:take(1)
        return value and value:byte(1) or nil
    end
    function result:uint16()
        local value = self:take(2)
        if not value then return nil end
        local a, b = value:byte(1, 2)
        if order == "le" then a, b = b, a end
        return a * 256 + b
    end
    function result:uint32()
        local value = self:take(4)
        if not value then return nil end
        local a, b, c, d = value:byte(1, 4)
        if order == "le" then a, b, c, d = d, c, b, a end
        return ((a * 256 + b) * 256 + c) * 256 + d
    end
    function result:shortString()
        local count = self:byte()
        if count == nil then return nil end
        return self:take(count)
    end
    function result:done()
        return cursor == #bytes + 1
    end
    return result
end

function ExtendedCodec.decode(bytes, profile)
    if type(profile) ~= "table" or type(profile.id) ~= "string"
        or not profile.reference_value or not profile.number_value then
        return nil, "an explicit R32/N32 profile is required"
    end
    if type(bytes) ~= "string" or #bytes > BinaryCodec.MAX_PACKET_BYTES then
        return nil, "invalid or oversized meaning packet"
    end
    local input = reader(bytes, profile.byte_order)
    if input:take(4) ~= magic then return nil, "invalid meaning packet magic" end
    local id = input:shortString()
    if id ~= profile.id then return nil, "mismatched meaning packet profile" end
    local inner_length = input:uint32()
    local count = input:uint16()
    if not inner_length or not count or inner_length > #bytes then
        return nil, "invalid meaning packet header"
    end
    local inner = input:take(inner_length)
    if not inner then return nil, "truncated Sentence packet" end
    local sentence, err = BinaryCodec.decode(inner, profile)
    if not sentence then return nil, err end
    if count ~= #sentence.blocks then return nil, "binding count mismatch" end
    local nodes = {}
    for index = 1, count do
        local id_code = input:uint32()
        local present = input:byte()
        if id_code == nil or (present ~= 0 and present ~= 1) then
            return nil, "invalid occurrence binding"
        end
        local node_id = profile.reference_value[id_code]
        if node_id == nil then return nil, "unknown R32 occurrence code" end
        local source_id
        if present == 1 then
            local source_code = input:uint32()
            source_id = source_code and profile.reference_value[source_code]
            if source_id == nil then return nil, "unknown R32 source code" end
        end
        local kind = input:shortString()
        local ref_count = input:uint16()
        if not kind or not ref_count then return nil, "truncated binding" end
        local refs, values = {}, {}
        for _ = 1, ref_count do
            local key = input:shortString()
            local code = input:uint32()
            if not key or code == nil or refs[key] ~= nil
                or profile.reference_value[code] == nil then
                return nil, "invalid R32 field"
            end
            refs[key] = profile.reference_value[code]
        end
        local value_count = input:uint16()
        if not value_count then return nil, "truncated value count" end
        for _ = 1, value_count do
            local key = input:shortString()
            local tag = input:byte()
            if not key or tag == nil or values[key] ~= nil then
                return nil, "invalid N32 field"
            end
            if tag == 0 then values[key] = false
            elseif tag == 1 then values[key] = true
            elseif tag == 2 then
                local code = input:uint32()
                if code == nil or profile.number_value[code] == nil then
                    return nil, "unknown N32 value code"
                end
                values[key] = profile.number_value[code]
            else return nil, "unknown value tag" end
        end
        nodes[index] = {
            id = node_id, kind = kind, source_id = source_id,
            refs = refs, values = values
        }
    end
    if not input:done() then return nil, "trailing meaning packet bytes" end
    local ok, err = Validator.validate({ version = 1, layer = "language", nodes = nodes })
    if not ok then return nil, err end
    return { version = 1, sentence = sentence, bindings = nodes }
end

return ExtendedCodec
