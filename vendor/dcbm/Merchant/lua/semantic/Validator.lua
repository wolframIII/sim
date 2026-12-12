local SemanticAST = require("Merchant.lua.semantic.SemanticAST")
local Sentence = require("Merchant.lua.semantic.syntax.Sentence")
local SemanticAtom = require("Merchant.lua.semantic.SemanticAtom")

local Validator = {}

local envelope_fields = { version = true, layer = true, nodes = true }
local domain_fields = { id = true, kind = true, authority = true,
    refs = true, values = true, atoms = true }
local language_fields = { id = true, kind = true, refs = true,
    values = true, source_id = true, atoms = true }
local authorities = { locked = true, derived = true, optional = true }
local structural_fields = { version = true, layer = true, sentence = true,
    bindings = true, word_bindings = true, atoms = true }
local word_binding_fields = { id = true, block = true, unit = true,
    word = true, refs = true, values = true }

local function identifier(value)
    return type(value) == "string" and value ~= "" and not value:find("%s")
end

local function symbol(value)
    return type(value) == "string" and value:match("^[a-z][a-z0-9_]*$") ~= nil
end

local function fields(value, allowed, path)
    for key in pairs(value) do
        if not allowed[key] then return nil, path .. "." .. tostring(key) .. " is unsupported" end
    end
    return true
end

local function map(value, path, check)
    if value == nil then return true end
    if type(value) ~= "table" then return nil, path .. " must be a table" end
    for key, item in pairs(value) do
        if not symbol(key) then return nil, path .. " keys must be semantic symbols" end
        if not check(item) then return nil, path .. "." .. key .. " has an invalid value" end
    end
    return true
end

local function scalar(value)
    if type(value) == "boolean" then return true end
    return type(value) == "number" and value == value
        and value ~= math.huge and value ~= -math.huge
end

local function dense_list(value, path)
    if type(value) ~= "table" then return nil, path .. " must be a list" end
    local count = 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
            return nil, path .. " must be a dense list"
        end
        count = count + 1
    end
    for index = 1, count do
        if value[index] == nil then return nil, path .. " must be a dense list" end
    end
    return true
end

function Validator.validate(ast, expected_layer)
    if type(ast) ~= "table" then return nil, "SemanticAST must be a table" end
    if ast.version == SemanticAST.STRUCTURAL_VERSION then
        local ok, err = fields(ast, structural_fields, "SemanticAST")
        if not ok then return nil, err end
        if ast.layer ~= "language" or (expected_layer and expected_layer ~= "language") then
            return nil, "structural SemanticAST requires language layer"
        end
        ok, err = Sentence.validate(ast.sentence)
        if not ok then return nil, err end
        if type(ast.bindings) ~= "table" then return nil, "bindings must be a list" end
        ok, err = Validator.validate(SemanticAST.language(ast.bindings), "language")
        if not ok then return nil, err end
        if #ast.bindings ~= 0 and #ast.bindings ~= #ast.sentence.blocks then
            return nil, "bindings must match Sentence Blocks"
        end
        local ids = {}
        for _, binding in ipairs(ast.bindings) do
            if binding.atoms and #binding.atoms > 0 then
                return nil, "Block binding atoms belong in structural atoms"
            end
            ids[binding.id] = true
        end
        if ast.word_bindings ~= nil then
            ok, err = dense_list(ast.word_bindings, "word_bindings")
            if not ok then return nil, err end
            local positions = {}
            for index, binding in ipairs(ast.word_bindings) do
                local path = "word_bindings[" .. index .. "]"
                if type(binding) ~= "table" then return nil, path .. " must be a table" end
                ok, err = fields(binding, word_binding_fields, path)
                if not ok then return nil, err end
                if not identifier(binding.id) or ids[binding.id] then
                    return nil, path .. ".id must be a unique occurrence ID"
                end
                ids[binding.id] = true
                for _, axis in ipairs({ "block", "unit", "word" }) do
                    local coordinate = binding[axis]
                    if type(coordinate) ~= "number" or coordinate < 1
                        or coordinate % 1 ~= 0 then
                        return nil, path .. "." .. axis .. " must be a positive integer"
                    end
                end
                local block = ast.sentence.blocks[binding.block]
                local unit = block and block.units[binding.unit]
                if not unit or not unit.words[binding.word] then
                    return nil, path .. " points outside the Sentence"
                end
                local position = binding.block .. ":" .. binding.unit .. ":" .. binding.word
                if positions[position] then return nil, path .. " duplicates a Word position" end
                positions[position] = true
                ok, err = map(binding.refs, path .. ".refs", identifier)
                if not ok then return nil, err end
                ok, err = map(binding.values, path .. ".values", scalar)
                if not ok then return nil, err end
            end
        end
        ok, err = SemanticAtom.validateList(ast.atoms, ast.sentence, ids, "atoms")
        if not ok then return nil, err end
        return true
    end
    local ok, err = fields(ast, envelope_fields, "SemanticAST")
    if not ok then return nil, err end
    if ast.version ~= SemanticAST.VERSION then return nil, "unsupported SemanticAST version" end
    if ast.layer ~= "domain" and ast.layer ~= "language" then
        return nil, "SemanticAST layer must be domain or language"
    end
    if expected_layer and ast.layer ~= expected_layer then return nil, "unexpected SemanticAST layer" end
    if type(ast.nodes) ~= "table" then return nil, "SemanticAST.nodes must be a list" end

    local count, seen = 0, {}
    for key in pairs(ast.nodes) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
            return nil, "SemanticAST.nodes must be a dense list"
        end
        count = count + 1
    end
    for index = 1, count do
        if ast.nodes[index] == nil then return nil, "SemanticAST.nodes must be a dense list" end
    end

    for index, node in ipairs(ast.nodes) do
        local path = "SemanticAST.nodes[" .. index .. "]"
        if type(node) ~= "table" then return nil, path .. " must be a table" end
        ok, err = fields(node, ast.layer == "domain" and domain_fields or language_fields, path)
        if not ok then return nil, err end
        if not identifier(node.id) then return nil, path .. ".id must be a nonempty occurrence ID" end
        if seen[node.id] then return nil, path .. ".id is duplicated" end
        seen[node.id] = true
        if not symbol(node.kind) then return nil, path .. ".kind must be a semantic symbol" end
        if ast.layer == "domain" and not authorities[node.authority] then
            return nil, path .. ".authority must be locked, derived, or optional"
        end
        if ast.layer == "language" and node.source_id ~= nil and not identifier(node.source_id) then
            return nil, path .. ".source_id must be a nonempty occurrence ID"
        end
        ok, err = map(node.refs, path .. ".refs", identifier)
        if not ok then return nil, err end
        ok, err = map(node.values, path .. ".values", scalar)
        if not ok then return nil, err end
        ok, err = SemanticAtom.validateList(node.atoms, nil, seen, path .. ".atoms")
        if not ok then return nil, err end
    end
    return true
end

return Validator
