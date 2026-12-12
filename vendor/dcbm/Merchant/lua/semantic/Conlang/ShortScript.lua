-- ASCII short script substitutes vowels only. The native parser still owns
-- legality; slash, hyphen and backslash never become grammar delimiters.
local Word = require("Merchant.lua.semantic.morphology.Word")
local Sentence = require("Merchant.lua.semantic.syntax.Sentence")

local ShortScript = {}
local short = { I = "/", A = "-", U = "\\", i = "/", a = "-", u = "\\" }
local standard = { ["/"] = "I", ["-"] = "A", ["\\"] = "U" }

local function to_short(surface)
    return (surface:gsub("[IAUiau]", short))
end

local function to_standard(surface)
    if type(surface) ~= "string" then return nil, "short script must be a string" end
    local result = {}
    for index = 1, #surface do
        local char = surface:sub(index, index)
        local vowel = standard[char]
        if vowel then
            local previous = surface:sub(index - 1, index - 1)
            result[index] = previous:match("^[PTKMSL]$") and vowel or vowel:lower()
        else
            result[index] = char
        end
    end
    return table.concat(result)
end

function ShortScript.renderWord(word)
    local surface, err = Word.render(word)
    if not surface then return nil, err end
    return to_short(surface)
end

function ShortScript.parseWord(surface)
    local standard_surface, err = to_standard(surface)
    if not standard_surface then return nil, err end
    return Word.parse(standard_surface)
end

function ShortScript.renderSentence(sentence)
    local surface, err = Sentence.render(sentence)
    if not surface then return nil, err end
    return to_short(surface)
end

function ShortScript.parseSentence(surface)
    local standard_surface, err = to_standard(surface)
    if not standard_surface then return nil, err end
    return Sentence.parse(standard_surface)
end

return ShortScript
