-- Typed meaning atoms are independent of native Word spelling and of draft
-- R32/N32 packing. Flat AST atoms belong to a node; structural atoms have
-- an explicit Sentence, Block, Unit, or Word anchor.
local SemanticAtom = {}

local common = { id = true, type = true, role = true, anchor = true }
local allowed = {
    reference = { merchant_id = true },
    numeric = { decimal = true, measure = true },
    foreign = { format = true, expression = true }
}

local function identifier(value)
    return type(value) == "string" and value ~= "" and not value:find("%s")
end

local function symbol(value)
    return type(value) == "string" and value:match("^[a-z][a-z0-9_]*$") ~= nil
end

local function decimal(value)
    if type(value) ~= "string" or #value == 0 or #value > 1024 then return false end
    local body = value:sub(1, 1) == "-" and value:sub(2) or value
    local whole, fraction = body:match("^(%d+)%.(%d+)$")
    if not whole then whole = body:match("^(%d+)$") end
    if not whole or (#whole > 1 and whole:sub(1, 1) == "0") then return false end
    return fraction == nil or #fraction > 0
end

local function anchor(value, sentence)
    if type(value) ~= "table" then return nil, "anchor must be a table" end
    for key in pairs(value) do
        if key ~= "block" and key ~= "unit" and key ~= "word" then
            return nil, "unsupported anchor field"
        end
    end
    for _, axis in ipairs({ "block", "unit", "word" }) do
        local coordinate = value[axis]
        if coordinate ~= nil and (type(coordinate) ~= "number" or coordinate < 1
            or coordinate % 1 ~= 0) then
            return nil, "anchor " .. axis .. " must be a positive integer"
        end
    end
    if value.unit and not value.block then return nil, "Unit anchor needs Block" end
    if value.word and not value.unit then return nil, "Word anchor needs Unit" end
    if value.block then
        local block = sentence.blocks[value.block]
        if not block then return nil, "anchor Block is outside Sentence" end
        if value.unit then
            local unit = block.units[value.unit]
            if not unit then return nil, "anchor Unit is outside Sentence" end
            if value.word and not unit.words[value.word] then
                return nil, "anchor Word is outside Sentence"
            end
        end
    end
    return true
end

function SemanticAtom.validate(atom, sentence)
    if type(atom) ~= "table" then return nil, "atom must be a table" end
    local specific = allowed[atom.type]
    if not specific then return nil, "unknown atom type" end
    for key in pairs(atom) do
        if not common[key] and not specific[key] then
            return nil, "unsupported atom field: " .. tostring(key)
        end
    end
    if not identifier(atom.id) then return nil, "atom id must be an occurrence ID" end
    if not symbol(atom.role) then return nil, "atom role must be a semantic symbol" end
    if sentence then
        local ok, err = anchor(atom.anchor, sentence)
        if not ok then return nil, err end
    elseif atom.anchor ~= nil then
        return nil, "flat AST atom cannot have a Sentence anchor"
    end
    if atom.type == "reference" then
        if not identifier(atom.merchant_id) then return nil, "invalid Merchant ID" end
    elseif atom.type == "numeric" then
        if not decimal(atom.decimal) then return nil, "invalid exact decimal" end
        if atom.measure ~= nil and not symbol(atom.measure) then
            return nil, "invalid numeric measure"
        end
    else
        if not symbol(atom.format) then return nil, "invalid foreign format" end
        if type(atom.expression) ~= "string" or atom.expression == ""
            or #atom.expression > 4096 then
            return nil, "invalid foreign expression"
        end
    end
    return true
end

function SemanticAtom.validateList(list, sentence, seen, path)
    if list == nil then return true end
    if type(list) ~= "table" then return nil, path .. " must be a list" end
    local count = 0
    for key in pairs(list) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
            return nil, path .. " must be a dense list"
        end
        count = count + 1
    end
    for index = 1, count do
        local atom = list[index]
        if atom == nil then return nil, path .. " must be a dense list" end
        local ok, err = SemanticAtom.validate(atom, sentence)
        if not ok then return nil, path .. "[" .. index .. "]: " .. err end
        if seen[atom.id] then return nil, path .. "[" .. index .. "]: duplicate occurrence ID" end
        seen[atom.id] = true
    end
    return true
end

return SemanticAtom
