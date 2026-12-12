-- Compile the 36 editable territory inventories once. Callers receive copies,
-- so mutations cannot change the canonical index behind SemanticEngine.
local RootIndex = {}
local consonants = { "P", "T", "K", "M", "S", "L" }
local vowels = { "I", "A", "U" }
local consonant_set = { P = true, T = true, K = true, M = true, S = true, L = true }
local vowel_set = { I = true, A = true, U = true }
local default_index

local function copy(entry)
    if not entry then return nil end
    local result = {}
    for key, value in pairs(entry) do result[key] = value end
    return result
end

local function valid_root(form)
    return type(form) == "string" and #form == 4
        and consonant_set[form:sub(1, 1)] and vowel_set[form:sub(2, 2)]
        and consonant_set[form:sub(3, 3)] and vowel_set[form:sub(4, 4)]
end

function RootIndex.compile(territories)
    assert(type(territories) == "table", "territories must be a table")
    local by_root, list = {}, {}
    local territory_count = 0
    for _, c1 in ipairs(consonants) do
        for _, c2 in ipairs(consonants) do
            local key = c1 .. "_" .. c2
            local territory = territories[key]
            assert(type(territory) == "table" and territory.territory == key,
                "missing or mismatched territory " .. key)
            assert(type(territory.roots) == "table" and #territory.roots == 9,
                "territory " .. key .. " must contain nine roots")
            local source_count = 0
            for source_key in pairs(territory.roots) do
                assert(type(source_key) == "number" and source_key % 1 == 0
                    and source_key >= 1 and source_key <= 9,
                    "territory " .. key .. " roots must be a dense list")
                source_count = source_count + 1
            end
            assert(source_count == 9, "territory " .. key .. " roots must be a dense list")
            territory_count = territory_count + 1
            local seen = {}
            for _, source in ipairs(territory.roots) do
                assert(type(source) == "table" and valid_root(source.form),
                    "invalid root in " .. key)
                local form = source.form
                assert(form:sub(1, 1) == c1 and form:sub(3, 3) == c2,
                    "root in wrong territory: " .. form)
                assert(not seen[form] and not by_root[form], "duplicate root: " .. form)
                assert(type(source.meaning) == "string" and source.meaning ~= "",
                    "missing canonical meaning: " .. form)
                seen[form] = true
                local entry = {
                    form = form,
                    meaning = source.meaning,
                    territory = key,
                    modifier = form:sub(1, 2),
                    head = form:sub(3, 4),
                    center = c1 .. "A" .. c2 .. "A"
                }
                by_root[form] = entry
                list[#list + 1] = entry
            end
            for _, v1 in ipairs(vowels) do
                for _, v2 in ipairs(vowels) do
                    local form = c1 .. v1 .. c2 .. v2
                    assert(seen[form], "missing root: " .. form)
                end
            end
        end
    end
    for key in pairs(territories) do
        assert(type(key) == "string" and key:match("^[PTKMSL]_[PTKMSL]$")
            and territories[key] ~= nil, "unexpected territory")
    end
    assert(territory_count == 36 and #list == 324, "incomplete root atlas")
    table.sort(list, function(a, b) return a.form < b.form end)
    local methods = {}
    function methods:get(form)
        return copy(by_root[form])
    end
    function methods:resolve(c1, v1, c2, v2)
        if not consonant_set[c1] or not vowel_set[v1]
            or not consonant_set[c2] or not vowel_set[v2] then return nil end
        return self:get(c1 .. v1 .. c2 .. v2)
    end
    function methods:all()
        local result = {}
        for index, entry in ipairs(list) do result[index] = copy(entry) end
        return result
    end
    return setmetatable({}, {
        __index = methods,
        __newindex = function() error("compiled RootIndex is immutable", 2) end,
        __metatable = "locked"
    })
end

function RootIndex.load()
    if default_index then return default_index end
    local territories = {}
    for _, c1 in ipairs(consonants) do
        for _, c2 in ipairs(consonants) do
            local key = c1 .. "_" .. c2
            territories[key] = require("Merchant.lua.semantic.lexicon.territories." .. key)
        end
    end
    default_index = RootIndex.compile(territories)
    return default_index
end

return RootIndex
