-- Shared, canonical morphology. The same I/A/U topology has different
-- interpretations in each slot; do not conflate prefix, suffix, or snap state.
local Rules = {}

local polarity = { i = "positive", a = "nominal", u = "negative" }
local direction = { i = "source", a = "neutral", u = "sink" }
local time = { i = "past", a = "present", u = "future" }
local attention = { i = "foreground", a = "topic", u = "background" }
local grounding = { i = "direct", a = "inferential", u = "indirect" }
local dimensions = {
    p = "boundary", t = "density", k = "scale",
    m = "magnitude", s = "rate", l = "vector"
}
local noun_roles = { p = "subject", t = "relation", k = "object" }
local verb_textures = { m = "single", s = "multiple", l = "continuous" }

local function parts(syllable)
    if type(syllable) ~= "string" or #syllable ~= 2 then return nil end
    local c, v = syllable:sub(1, 1), syllable:sub(2, 2)
    if not dimensions[c] or not polarity[v] then return nil end
    return c, v
end

function Rules.prefix(syllable)
    local c, v = parts(syllable)
    if not c then return nil end
    return { dimension = dimensions[c], polarity = polarity[v] }
end

function Rules.suffix(syllable)
    local c, v = parts(syllable)
    if not c then return nil end
    if noun_roles[c] then
        return { family = "noun", role = noun_roles[c], direction = direction[v] }
    end
    return { family = "verb", texture = verb_textures[c], time = time[v] }
end

function Rules.lead(vowel)
    return attention[vowel]
end

function Rules.tail(vowel)
    return grounding[vowel]
end

return Rules
