-- A lexical BASE is one immutable Root or an ordered ROOT_ROOT compound.
-- Morphology belongs to the completed Word and cannot enter this structure.
local RootIndex = require("Merchant.lua.semantic.lexicon.RootIndex")

local Base = {}

function Base.validate(base)
    if type(base) ~= "table" then return nil, "Base must be a table" end
    for key in pairs(base) do
        if key ~= "root1" and key ~= "root2" then
            return nil, "unsupported Base field: " .. tostring(key)
        end
    end
    local roots = RootIndex.load()
    if not roots:get(base.root1) then return nil, "invalid Base root1" end
    if base.root2 ~= nil and not roots:get(base.root2) then
        return nil, "invalid Base root2"
    end
    return true
end

function Base.render(base)
    local ok, err = Base.validate(base)
    if not ok then return nil, err end
    return base.root1 .. (base.root2 and "_" .. base.root2 or "")
end

function Base.parseAt(surface, start)
    if type(surface) ~= "string" then return nil, "Base surface must be a string" end
    local pos = start or 1
    if type(pos) ~= "number" or pos % 1 ~= 0 or pos < 1 then
        return nil, "invalid Base position"
    end
    local roots = RootIndex.load()
    local root1 = surface:sub(pos, pos + 3)
    if not roots:get(root1) then return nil, "invalid root1 at byte " .. pos end
    pos = pos + 4
    local root2
    if surface:sub(pos, pos) == "_" then
        pos = pos + 1
        root2 = surface:sub(pos, pos + 3)
        if not roots:get(root2) then return nil, "invalid root2 at byte " .. pos end
        pos = pos + 4
    end
    return { root1 = root1, root2 = root2 }, pos
end

function Base.parse(surface)
    local base, pos = Base.parseAt(surface)
    if not base then return nil, pos end
    if pos <= #surface then return nil, "unexpected text after Base" end
    return base
end

function Base.analyze(base)
    local ok, err = Base.validate(base)
    if not ok then return nil, err end
    local roots = RootIndex.load()
    local first = roots:get(base.root1)
    local second = base.root2 and roots:get(base.root2) or nil
    if second then
        return { kind = "conjugation", modifier = first, head = second }
    end
    return {
        kind = "root", root = first,
        modifier_syllable = first.modifier,
        head_syllable = first.head
    }
end

return Base
