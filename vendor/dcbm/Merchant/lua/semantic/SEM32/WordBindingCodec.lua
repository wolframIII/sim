-- Draft SEM32 envelope for per-Word occurrence bindings. S32W wraps either
-- the Sentence packet or the existing Block-binding packet, then adds R32/N32
-- fields at explicit Sentence/Block/Unit/Word positions.
local BinaryCodec = require("Merchant.lua.semantic.SEM32.BinaryCodec")
local ExtendedCodec = require("Merchant.lua.semantic.SEM32.ExtendedCodec")
local SemanticAST = require("Merchant.lua.semantic.SemanticAST")
local Validator = require("Merchant.lua.semantic.Validator")

local WordBindingCodec = {}
local magic = "S32W"

local function u16(n, order)
    local a, b = math.floor(n / 256), n % 256
    return order == "le" and string.char(b, a) or string.char(a, b)
end

local function u32(n, order)
    local a, b = math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256
    local c, d = math.floor(n / 256) % 256, n % 256
    return order == "le" and string.char(d, c, b, a) or string.char(a, b, c, d)
end

local function keys(map)
    local result = {}
    for key in pairs(map or {}) do result[#result + 1] = key end
    table.sort(result)
    return result
end

local function symbol(value)
    if #value > 255 then return nil, "semantic symbol exceeds draft profile" end
    return string.char(#value) .. value
end

local function code(value, codes, label)
    local mapped = codes[value]
    if mapped == nil then return nil, label .. " profile does not map " .. tostring(value) end
    return mapped
end

local function reader(bytes, order)
    local cursor = 1
    local input = {}
    function input:take(n)
        if cursor + n - 1 > #bytes then return nil end
        local result = bytes:sub(cursor, cursor + n - 1)
        cursor = cursor + n
        return result
    end
    function input:byte()
        local result = self:take(1)
        return result and result:byte(1) or nil
    end
    function input:uint16()
        local value = self:take(2)
        if not value then return nil end
        local a, b = value:byte(1, 2)
        if order == "le" then a, b = b, a end
        return a * 256 + b
    end
    function input:uint32()
        local value = self:take(4)
        if not value then return nil end
        local a, b, c, d = value:byte(1, 4)
        if order == "le" then a, b, c, d = d, c, b, a end
        return ((a * 256 + b) * 256 + c) * 256 + d
    end
    function input:symbol()
        local n = self:byte()
        return n and self:take(n) or nil
    end
    function input:done() return cursor == #bytes + 1 end
    return input
end

function WordBindingCodec.encode(ast, profile)
    local ok, err = Validator.validate(ast, "language")
    if not ok then return nil, err end
    if ast.version ~= 2 or not ast.word_bindings or #ast.word_bindings == 0 then
        return nil, "Word bindings are required"
    end
    if type(profile) ~= "table" or type(profile.id) ~= "string"
        or not profile.reference_code or not profile.number_code then
        return nil, "an explicit R32/N32 profile is required"
    end
    if #profile.id > 255 or #ast.word_bindings > 65535 then
        return nil, "draft profile limit exceeded"
    end
    local inner
    if #ast.bindings > 0 then
        inner, err = ExtendedCodec.encode({
            version = 1, sentence = ast.sentence, bindings = ast.bindings
        }, profile)
    else
        inner, err = BinaryCodec.encode(ast.sentence, profile)
    end
    if not inner then return nil, err end
    local parts = { magic, string.char(#profile.id), profile.id,
        u32(#inner, profile.byte_order), u16(#ast.word_bindings, profile.byte_order), inner }
    for _, binding in ipairs(ast.word_bindings) do
        for _, coordinate in ipairs({ binding.block, binding.unit, binding.word }) do
            if coordinate > 65535 then return nil, "Word position exceeds draft profile" end
            parts[#parts + 1] = u16(coordinate, profile.byte_order)
        end
        local mapped
        mapped, err = code(binding.id, profile.reference_code, "R32")
        if not mapped then return nil, err end
        parts[#parts + 1] = u32(mapped, profile.byte_order)
        local refs, values = keys(binding.refs), keys(binding.values)
        if #refs > 65535 or #values > 65535 then return nil, "too many semantic fields" end
        parts[#parts + 1] = u16(#refs, profile.byte_order)
        for _, key in ipairs(refs) do
            local field
            field, err = symbol(key)
            if not field then return nil, err end
            parts[#parts + 1] = field
            mapped, err = code(binding.refs[key], profile.reference_code, "R32")
            if not mapped then return nil, err end
            parts[#parts + 1] = u32(mapped, profile.byte_order)
        end
        parts[#parts + 1] = u16(#values, profile.byte_order)
        for _, key in ipairs(values) do
            local field
            field, err = symbol(key)
            if not field then return nil, err end
            parts[#parts + 1] = field
            local value = binding.values[key]
            if value == false then parts[#parts + 1] = string.char(0)
            elseif value == true then parts[#parts + 1] = string.char(1)
            else
                mapped, err = code(value, profile.number_code, "N32")
                if not mapped then return nil, err end
                parts[#parts + 1] = string.char(2) .. u32(mapped, profile.byte_order)
            end
        end
    end
    local bytes = table.concat(parts)
    if #bytes > BinaryCodec.MAX_PACKET_BYTES then
        return nil, "draft semantic packet exceeds 64 KiB"
    end
    return bytes
end

function WordBindingCodec.decode(bytes, profile)
    if type(profile) ~= "table" or type(profile.id) ~= "string"
        or not profile.reference_value or not profile.number_value then
        return nil, "an explicit R32/N32 profile is required"
    end
    if type(bytes) ~= "string" or #bytes > BinaryCodec.MAX_PACKET_BYTES then
        return nil, "invalid or oversized Word binding packet"
    end
    local input = reader(bytes, profile.byte_order)
    if input:take(4) ~= magic or input:symbol() ~= profile.id then
        return nil, "invalid or mismatched Word binding packet"
    end
    local length, count = input:uint32(), input:uint16()
    if not length or not count or count == 0 or length > #bytes then
        return nil, "invalid Word binding header"
    end
    local inner = input:take(length)
    if not inner then return nil, "truncated inner SEM32 packet" end
    local sentence, bindings, err
    if inner:sub(1, 4) == "S32E" then
        local envelope
        envelope, err = ExtendedCodec.decode(inner, profile)
        if envelope then sentence, bindings = envelope.sentence, envelope.bindings end
    else
        sentence, err = BinaryCodec.decode(inner, profile)
        bindings = {}
    end
    if not sentence then return nil, err end
    local word_bindings = {}
    for index = 1, count do
        local block, unit, word = input:uint16(), input:uint16(), input:uint16()
        local id_code, ref_count = input:uint32(), input:uint16()
        if not block or not unit or not word or not id_code or not ref_count
            or profile.reference_value[id_code] == nil then
            return nil, "invalid Word binding"
        end
        local refs, values = {}, {}
        for _ = 1, ref_count do
            local key, ref_code = input:symbol(), input:uint32()
            if not key or ref_code == nil or refs[key] ~= nil
                or profile.reference_value[ref_code] == nil then
                return nil, "invalid R32 Word field"
            end
            refs[key] = profile.reference_value[ref_code]
        end
        local value_count = input:uint16()
        if not value_count then return nil, "truncated Word value count" end
        for _ = 1, value_count do
            local key, tag = input:symbol(), input:byte()
            if not key or tag == nil or values[key] ~= nil then
                return nil, "invalid N32 Word field"
            end
            if tag == 0 then values[key] = false
            elseif tag == 1 then values[key] = true
            elseif tag == 2 then
                local number_code = input:uint32()
                if number_code == nil or profile.number_value[number_code] == nil then
                    return nil, "unknown N32 Word code"
                end
                values[key] = profile.number_value[number_code]
            else return nil, "unknown Word value tag" end
        end
        word_bindings[index] = {
            block = block, unit = unit, word = word,
            id = profile.reference_value[id_code], refs = refs, values = values
        }
    end
    if not input:done() then return nil, "trailing Word binding bytes" end
    local ast = SemanticAST.languageGraph(sentence, bindings, word_bindings)
    local ok, validation_err = Validator.validate(ast, "language")
    if not ok then return nil, validation_err end
    return ast
end

return WordBindingCodec
