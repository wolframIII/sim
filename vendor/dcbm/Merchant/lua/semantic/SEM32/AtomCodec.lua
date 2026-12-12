-- Local draft envelope for typed semantic atoms. The native Sentence remains
-- W32/Cbit-based; exact decimals and foreign expressions are length-prefixed
-- sidecar data until canonical N32/R32 layouts are specified.
local BinaryCodec = require("Merchant.lua.semantic.SEM32.BinaryCodec")
local ExtendedCodec = require("Merchant.lua.semantic.SEM32.ExtendedCodec")
local WordBindingCodec = require("Merchant.lua.semantic.SEM32.WordBindingCodec")
local SemanticAST = require("Merchant.lua.semantic.SemanticAST")
local Validator = require("Merchant.lua.semantic.Validator")

local AtomCodec = {}
local magic = "S32A"
local tags = { reference = 1, numeric = 2, foreign = 3 }
local types = { [1] = "reference", [2] = "numeric", [3] = "foreign" }

local function u16(n, order)
    local a, b = math.floor(n / 256), n % 256
    return order == "le" and string.char(b, a) or string.char(a, b)
end

local function u32(n, order)
    local a, b = math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256
    local c, d = math.floor(n / 256) % 256, n % 256
    return order == "le" and string.char(d, c, b, a) or string.char(a, b, c, d)
end

local function short(value)
    if #value > 255 then return nil, "atom symbol exceeds draft profile" end
    return string.char(#value) .. value
end

local function long(value, order)
    if #value > 65535 then return nil, "atom payload exceeds draft profile" end
    return u16(#value, order) .. value
end

local function reference(value, profile)
    local code = profile.reference_code[value]
    if code == nil then return nil, "R32 profile does not map " .. tostring(value) end
    return u32(code, profile.byte_order)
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
    function input:short()
        local n = self:byte()
        return n and self:take(n) or nil
    end
    function input:long()
        local n = self:uint16()
        return n and self:take(n) or nil
    end
    function input:done() return cursor == #bytes + 1 end
    return input
end

local function inner_encode(ast, profile)
    if #(ast.word_bindings or {}) > 0 then
        return WordBindingCodec.encode(SemanticAST.languageGraph(
            ast.sentence, ast.bindings, ast.word_bindings), profile)
    end
    if #ast.bindings > 0 then
        return ExtendedCodec.encode({
            version = 1, sentence = ast.sentence, bindings = ast.bindings
        }, profile)
    end
    return BinaryCodec.encode(ast.sentence, profile)
end

function AtomCodec.encode(ast, profile)
    local ok, err = Validator.validate(ast, "language")
    if not ok then return nil, err end
    if ast.version ~= 2 or not ast.atoms or #ast.atoms == 0 then
        return nil, "typed structural atoms are required"
    end
    if type(profile) ~= "table" or type(profile.id) ~= "string"
        or not profile.reference_code or profile.atom_envelope ~= "S32A-v1" then
        return nil, "an explicit draft atom/R32 profile is required"
    end
    if #profile.id > 255 or #ast.atoms > 65535 then
        return nil, "draft atom profile limit exceeded"
    end
    local inner
    inner, err = inner_encode(ast, profile)
    if not inner then return nil, err end
    local parts = { magic, string.char(#profile.id), profile.id,
        u32(#inner, profile.byte_order), u16(#ast.atoms, profile.byte_order), inner }
    for _, atom in ipairs(ast.atoms) do
        parts[#parts + 1] = string.char(tags[atom.type])
        local encoded
        encoded, err = reference(atom.id, profile)
        if not encoded then return nil, err end
        parts[#parts + 1] = encoded
        encoded, err = short(atom.role)
        if not encoded then return nil, err end
        parts[#parts + 1] = encoded
        for _, coordinate in ipairs({ atom.anchor.block or 0,
            atom.anchor.unit or 0, atom.anchor.word or 0 }) do
            if coordinate > 65535 then return nil, "atom anchor exceeds draft profile" end
            parts[#parts + 1] = u16(coordinate, profile.byte_order)
        end
        if atom.type == "reference" then
            encoded, err = reference(atom.merchant_id, profile)
            if not encoded then return nil, err end
            parts[#parts + 1] = encoded
        elseif atom.type == "numeric" then
            encoded, err = long(atom.decimal, profile.byte_order)
            if not encoded then return nil, err end
            parts[#parts + 1] = encoded
            encoded, err = short(atom.measure or "")
            if not encoded then return nil, err end
            parts[#parts + 1] = encoded
        else
            encoded, err = short(atom.format)
            if not encoded then return nil, err end
            parts[#parts + 1] = encoded
            encoded, err = long(atom.expression, profile.byte_order)
            if not encoded then return nil, err end
            parts[#parts + 1] = encoded
        end
    end
    local bytes = table.concat(parts)
    if #bytes > BinaryCodec.MAX_PACKET_BYTES then
        return nil, "draft semantic packet exceeds 64 KiB"
    end
    return bytes
end

local function inner_decode(bytes, profile)
    local kind = bytes:sub(1, 4)
    if kind == "S32W" then return WordBindingCodec.decode(bytes, profile) end
    if kind == "S32E" then
        local envelope, err = ExtendedCodec.decode(bytes, profile)
        if not envelope then return nil, err end
        return SemanticAST.languageGraph(envelope.sentence, envelope.bindings)
    end
    if kind == "S32D" then
        local sentence, err = BinaryCodec.decode(bytes, profile)
        if not sentence then return nil, err end
        return SemanticAST.languageGraph(sentence)
    end
    return nil, "unknown inner SEM32 packet"
end

function AtomCodec.decode(bytes, profile)
    if type(profile) ~= "table" or type(profile.id) ~= "string"
        or not profile.reference_value or profile.atom_envelope ~= "S32A-v1" then
        return nil, "an explicit draft atom/R32 profile is required"
    end
    if type(bytes) ~= "string" or #bytes > BinaryCodec.MAX_PACKET_BYTES then
        return nil, "invalid or oversized atom packet"
    end
    local input = reader(bytes, profile.byte_order)
    if input:take(4) ~= magic or input:short() ~= profile.id then
        return nil, "invalid or mismatched atom packet"
    end
    local length, count = input:uint32(), input:uint16()
    if not length or not count or count == 0 or length > #bytes then
        return nil, "invalid atom packet header"
    end
    local inner = input:take(length)
    if not inner then return nil, "truncated inner SEM32 packet" end
    local ast, err = inner_decode(inner, profile)
    if not ast then return nil, err end
    local atoms = {}
    for index = 1, count do
        local tag, id_code, role = input:byte(), input:uint32(), input:short()
        local block, unit, word = input:uint16(), input:uint16(), input:uint16()
        if not tags[types[tag]] or id_code == nil or not role
            or block == nil or unit == nil or word == nil
            or profile.reference_value[id_code] == nil then
            return nil, "invalid atom record"
        end
        local anchor = {}
        if block > 0 then anchor.block = block end
        if unit > 0 then anchor.unit = unit end
        if word > 0 then anchor.word = word end
        local atom = {
            id = profile.reference_value[id_code], type = types[tag],
            role = role, anchor = anchor
        }
        if atom.type == "reference" then
            local target = input:uint32()
            atom.merchant_id = target and profile.reference_value[target]
            if atom.merchant_id == nil then return nil, "unknown R32 atom target" end
        elseif atom.type == "numeric" then
            atom.decimal, atom.measure = input:long(), input:short()
            if not atom.decimal or atom.measure == nil then
                return nil, "truncated numeric atom"
            end
            if atom.measure == "" then atom.measure = nil end
        else
            atom.format, atom.expression = input:short(), input:long()
            if not atom.format or not atom.expression then
                return nil, "truncated foreign atom"
            end
        end
        atoms[index] = atom
    end
    if not input:done() then return nil, "trailing atom packet bytes" end
    ast.atoms = atoms
    local ok, validation_err = Validator.validate(ast, "language")
    if not ok then return nil, validation_err end
    return ast
end

return AtomCodec
