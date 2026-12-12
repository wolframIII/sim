local Base = require("Merchant.lua.semantic.morphology.Base")

local Word = {}
local consonants = { p = true, t = true, k = true, m = true, s = true, l = true }
local vowels = { i = true, a = true, u = true }

local function syllable(value)
    return type(value) == "string" and #value == 2
        and consonants[value:sub(1, 1)] and vowels[value:sub(2, 2)]
end

local function snap(value)
    return value == nil or vowels[value] == true
end

function Word.validate(word)
    if type(word) ~= "table" then return nil, "Word must be a table" end
    for key in pairs(word) do
        if key ~= "root1" and key ~= "root2" and key ~= "prefix"
            and key ~= "suffix" and key ~= "lead_snap" and key ~= "tail_snap" then
            return nil, "unsupported Word field: " .. tostring(key)
        end
    end
    local ok, err = Base.validate({ root1 = word.root1, root2 = word.root2 })
    if not ok then return nil, err end
    if word.prefix ~= nil and not syllable(word.prefix) then return nil, "invalid prefix" end
    if word.suffix ~= nil and not syllable(word.suffix) then return nil, "invalid suffix" end
    if not snap(word.lead_snap) or not snap(word.tail_snap) then
        return nil, "invalid snap"
    end
    return true
end

function Word.render(word)
    local ok, err = Word.validate(word)
    if not ok then return nil, err end
    local base = assert(Base.render({ root1 = word.root1, root2 = word.root2 }))
    return (word.lead_snap and word.lead_snap .. "'" or "")
        .. (word.prefix or "") .. base
        .. (word.suffix or "") .. (word.tail_snap and "'" .. word.tail_snap or "")
end

-- Returns a Word and the next byte offset. Orthographic case makes slot
-- boundaries deterministic; the dictionary decides whether each Root is legal.
function Word.parseAt(surface, start)
    if type(surface) ~= "string" then return nil, "Word surface must be a string" end
    local pos = start or 1
    local word = {}
    local lead = surface:sub(pos, pos + 1)
    if vowels[lead:sub(1, 1)] and lead:sub(2, 2) == "'" then
        word.lead_snap = lead:sub(1, 1)
        pos = pos + 2
    end
    local prefix = surface:sub(pos, pos + 1)
    if syllable(prefix) then word.prefix = prefix; pos = pos + 2 end
    local base, next_pos = Base.parseAt(surface, pos)
    if not base then return nil, next_pos end
    word.root1, word.root2 = base.root1, base.root2
    pos = next_pos
    local suffix = surface:sub(pos, pos + 1)
    if syllable(suffix) then word.suffix = suffix; pos = pos + 2 end
    local tail = surface:sub(pos, pos + 1)
    if tail:sub(1, 1) == "'" and vowels[tail:sub(2, 2)] then
        word.tail_snap = tail:sub(2, 2)
        pos = pos + 2
    end
    return word, pos
end

function Word.parse(surface)
    local word, pos = Word.parseAt(surface)
    if not word then return nil, pos end
    if pos <= #surface then return nil, "unexpected text after Word" end
    return word
end

return Word
