-- Explicit lexical realization of language nodes. A rule may only emit native
-- Words/Units; unbound Merchant IDs or scalars fail until their own atom
-- profiles and surface rules are defined.
local Validator = require("Merchant.lua.semantic.Validator")
local Sentence = require("Merchant.lua.semantic.syntax.Sentence")

local LanguageRealizer = {}

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, child in pairs(value) do result[key] = copy(child) end
    return result
end

local function nonempty(value)
    return value and next(value) ~= nil
end

function LanguageRealizer.realize(language, rules, ending)
    local ok, err = Validator.validate(language, "language")
    if not ok then return nil, err end
    if type(rules) ~= "table" then return nil, "lexical rules are required" end
    local blocks, provenance = {}, {}
    for index, node in ipairs(language.nodes) do
        if nonempty(node.refs) or nonempty(node.values) or nonempty(node.atoms) then
            return nil, "bound atom realization is not configured for plain text"
        end
        local rule = rules[node.kind]
        if type(rule) ~= "table" or type(rule.units) ~= "table" then
            return nil, "missing lexical rule for " .. node.kind
        end
        if rule.atom_anchors ~= nil and type(rule.atom_anchors) ~= "table" then
            return nil, "atom anchor rules must be a table"
        end
        blocks[index] = { units = copy(rule.units) }
        provenance[index] = node.source_id or node.id
    end
    local sentence = { ending = ending or ".", blocks = blocks }
    ok, err = Sentence.validate(sentence)
    if not ok then return nil, err end
    return sentence, provenance
end

function LanguageRealizer.realizePacket(language, rules, ending)
    local ok, err = Validator.validate(language, "language")
    if not ok then return nil, err end
    if type(rules) ~= "table" then return nil, "lexical rules are required" end
    local blocks, bindings, atoms = {}, {}, {}
    for index, node in ipairs(language.nodes) do
        local rule = rules[node.kind]
        if type(rule) ~= "table" or type(rule.units) ~= "table" then
            return nil, "missing lexical rule for " .. node.kind
        end
        if rule.atom_anchors ~= nil and type(rule.atom_anchors) ~= "table" then
            return nil, "atom anchor rules must be a table"
        end
        blocks[index] = { units = copy(rule.units) }
        bindings[index] = copy(node)
        bindings[index].atoms = nil
        for _, atom in ipairs(node.atoms or {}) do
            local anchored = copy(atom)
            local selected = rule.atom_anchors and
                (rule.atom_anchors[atom.id] or rule.atom_anchors[atom.role]) or nil
            anchored.anchor = { block = index }
            if selected ~= nil then
                if type(selected) ~= "table" then
                    return nil, "atom anchor rule must be a table"
                end
                for key, value in pairs(selected) do
                    if key == "block" then
                        return nil, "atom anchor rule cannot change Block"
                    end
                    anchored.anchor[key] = value
                end
            end
            atoms[#atoms + 1] = anchored
        end
    end
    local sentence = { ending = ending or ".", blocks = blocks }
    ok, err = Sentence.validate(sentence)
    if not ok then return nil, err end
    if #bindings ~= #blocks or #bindings == 0 then
        return nil, "a semantic packet needs one binding per Block"
    end
    if #atoms > 0 then
        local structural = {
            version = 2, layer = "language", sentence = sentence,
            bindings = bindings, word_bindings = {}, atoms = atoms
        }
        ok, err = Validator.validate(structural, "language")
        if not ok then return nil, err end
        return { version = 2, sentence = sentence, bindings = bindings, atoms = atoms }
    end
    return { version = 1, sentence = sentence, bindings = bindings }
end

return LanguageRealizer
