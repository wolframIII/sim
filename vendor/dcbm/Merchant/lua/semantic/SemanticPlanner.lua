-- Explicit domain-to-language seam. Merchant supplies declarative mappings;
-- this module knows no CRBO fields, DBs, transport, or model runtime.
local Validator = require("Merchant.lua.semantic.Validator")
local SemanticAST = require("Merchant.lua.semantic.SemanticAST")

local SemanticPlanner = {}

local function copy_fields(source, mapping, path)
    local result = {}
    for key, value in pairs(source or {}) do
        local target = mapping and mapping[key]
        if type(target) ~= "string" or target == "" or result[target] ~= nil then
            return nil, "unmapped or colliding " .. path .. ": " .. tostring(key)
        end
        result[target] = value
    end
    return result
end

local function copy_atoms(source, mapping)
    if mapping ~= nil and type(mapping) ~= "table" then
        return nil, "semantic atom role mappings must be a table"
    end
    local result = {}
    for index, atom in ipairs(source or {}) do
        local role = mapping and mapping[atom.role]
        if type(role) ~= "string" or role == "" then
            return nil, "unmapped semantic atom role: " .. atom.role
        end
        local cloned = {}
        for key, value in pairs(atom) do cloned[key] = value end
        cloned.role = role
        result[index] = cloned
    end
    return result
end

function SemanticPlanner.plan(domain, rules)
    local ok, err = Validator.validate(domain, "domain")
    if not ok then return nil, err end
    if type(rules) ~= "table" then return nil, "planning rules are required" end
    local nodes = {}
    for index, source in ipairs(domain.nodes) do
        local rule = rules[source.kind]
        if type(rule) ~= "table" or type(rule.kind) ~= "string" then
            return nil, "missing language rule for " .. source.kind
        end
        local refs, refs_err = copy_fields(source.refs, rule.refs, "reference")
        if not refs then return nil, refs_err end
        local values, values_err = copy_fields(source.values, rule.values, "value")
        if not values then return nil, values_err end
        local atoms, atoms_err = copy_atoms(source.atoms, rule.atoms)
        if not atoms then return nil, atoms_err end
        nodes[index] = {
            id = "language-" .. index,
            kind = rule.kind,
            source_id = source.id,
            refs = refs,
            values = values,
            atoms = atoms
        }
    end
    local result = SemanticAST.language(nodes)
    ok, err = Validator.validate(result, "language")
    if not ok then return nil, err end
    return result
end

return SemanticPlanner
