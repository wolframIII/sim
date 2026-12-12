local Word = require("Merchant.lua.semantic.morphology.Word")

local Sentence = {}
local unit_types = { free = true, correlation = true, pipe = true, chain = true }
local endings = { ["."] = true, ["?"] = true, ["!"] = true }

local function exact_fields(value, allowed)
    for key in pairs(value) do
        if not allowed[key] then return false end
    end
    return true
end

local function dense(list, minimum)
    if type(list) ~= "table" then return false end
    local count = 0
    for key in pairs(list) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then return false end
        count = count + 1
    end
    if count < minimum then return false end
    for i = 1, count do if list[i] == nil then return false end end
    return true
end

local function validate_unit(unit, seen)
    if type(unit) ~= "table" or not unit_types[unit.kind] then
        return nil, "invalid Unit kind"
    end
    if not exact_fields(unit, { kind = true, words = true }) then
        return nil, "unsupported Unit field"
    end
    if not dense(unit.words, unit.kind == "chain" and 3 or
        (unit.kind == "free" and 1 or 2)) then return nil, "invalid Unit words" end
    if unit.kind == "free" and #unit.words ~= 1 then return nil, "free Unit needs one Word" end
    if (unit.kind == "correlation" or unit.kind == "pipe") and #unit.words ~= 2 then
        return nil, "Group needs two Words"
    end
    for _, word in ipairs(unit.words) do
        local ok, err = Word.validate(word)
        if not ok then return nil, err end
        if seen[word] then return nil, "Word occurrence belongs to more than one Unit" end
        seen[word] = true
    end
    return true
end

function Sentence.validate(sentence)
    if type(sentence) ~= "table" or not endings[sentence.ending] then
        return nil, "invalid Sentence ending"
    end
    if not exact_fields(sentence, { blocks = true, ending = true }) then
        return nil, "unsupported Sentence field"
    end
    if not dense(sentence.blocks, 1) then return nil, "Sentence needs Blocks" end
    local seen = {}
    for _, block in ipairs(sentence.blocks) do
        if type(block) ~= "table" or not dense(block.units, 1) then
            return nil, "Block needs Units"
        end
        if not exact_fields(block, { units = true }) then
            return nil, "unsupported Block field"
        end
        for _, unit in ipairs(block.units) do
            local ok, err = validate_unit(unit, seen)
            if not ok then return nil, err end
        end
    end
    return true
end

local function render_unit(unit)
    local words = {}
    for i, word in ipairs(unit.words) do words[i] = assert(Word.render(word)) end
    if unit.kind == "free" then return words[1] end
    if unit.kind == "correlation" then return words[1] .. "~" .. words[2] end
    if unit.kind == "pipe" then return words[1] .. "|" .. words[2] end
    local payload = {}
    for i = 3, #words do payload[#payload + 1] = words[i] end
    return words[1] .. "(" .. table.concat(payload, ",") .. ")" .. words[2]
end

function Sentence.render(sentence)
    local ok, err = Sentence.validate(sentence)
    if not ok then return nil, err end
    local blocks = {}
    for _, block in ipairs(sentence.blocks) do
        local units = {}
        for _, unit in ipairs(block.units) do units[#units + 1] = render_unit(unit) end
        blocks[#blocks + 1] = table.concat(units, " ")
    end
    return table.concat(blocks, ", ") .. sentence.ending
end

-- Canonical key for structural meaning. Length-prefix components to avoid
-- separator collisions; sorting only occurs where Laws IV/VII make order
-- non-semantic. Duplicate entries remain present in the sorted arrays.
local function frame(value)
    return #value .. ":" .. value
end

local function key_unit(unit)
    local words = {}
    for i, word in ipairs(unit.words) do words[i] = assert(Word.render(word)) end
    if unit.kind == "free" then return "F" .. frame(words[1]) end
    if unit.kind == "correlation" then
        return "C" .. frame(words[1]) .. frame(words[2])
    end
    if unit.kind == "pipe" then
        table.sort(words)
        return "P" .. frame(words[1]) .. frame(words[2])
    end
    local endpoints = { words[1], words[2] }
    table.sort(endpoints)
    local payload = {}
    for i = 3, #words do payload[#payload + 1] = words[i] end
    table.sort(payload)
    local parts = { "H", frame(endpoints[1]), frame(endpoints[2]) }
    for _, value in ipairs(payload) do parts[#parts + 1] = frame(value) end
    return table.concat(parts)
end

function Sentence.meaningKey(sentence)
    local ok, err = Sentence.validate(sentence)
    if not ok then return nil, err end
    local blocks = {}
    for _, block in ipairs(sentence.blocks) do
        local units = {}
        for _, unit in ipairs(block.units) do units[#units + 1] = key_unit(unit) end
        table.sort(units)
        local framed = {}
        for _, unit in ipairs(units) do framed[#framed + 1] = frame(unit) end
        blocks[#blocks + 1] = table.concat(framed)
    end
    table.sort(blocks)
    local framed = { sentence.ending }
    for _, block in ipairs(blocks) do framed[#framed + 1] = frame(block) end
    return table.concat(framed)
end

function Sentence.parse(surface)
    if type(surface) ~= "string" then return nil, "Sentence surface must be a string" end
    local pos, length = 1, #surface
    local function skip_space()
        while pos <= length and surface:sub(pos, pos):match("%s") do pos = pos + 1 end
    end
    local function word()
        skip_space()
        local parsed, next_pos = Word.parseAt(surface, pos)
        if not parsed then return nil, next_pos end
        pos = next_pos
        return parsed
    end
    local function unit()
        local first, err = word()
        if not first then return nil, err end
        local after_first = pos
        skip_space()
        local operator = surface:sub(pos, pos)
        if operator == "~" or operator == "|" then
            pos = pos + 1
            local second, second_err = word()
            if not second then return nil, second_err end
            return { kind = operator == "~" and "correlation" or "pipe",
                words = { first, second } }
        end
        if operator == "(" then
            pos = pos + 1
            local payload = {}
            local item, item_err = word()
            if not item then return nil, item_err end
            payload[#payload + 1] = item
            skip_space()
            while surface:sub(pos, pos) == "," do
                pos = pos + 1
                item, item_err = word()
                if not item then return nil, item_err end
                payload[#payload + 1] = item
                skip_space()
            end
            if surface:sub(pos, pos) ~= ")" then return nil, "unclosed Chain" end
            pos = pos + 1
            local second, second_err = word()
            if not second then return nil, second_err end
            local words = { first, second }
            for _, part in ipairs(payload) do words[#words + 1] = part end
            return { kind = "chain", words = words }
        end
        pos = after_first
        return { kind = "free", words = { first } }
    end

    local blocks = {}
    skip_space()
    while true do
        local block = { units = {} }
        while true do
            local parsed, err = unit()
            if not parsed then return nil, err end
            block.units[#block.units + 1] = parsed
            local before = pos
            skip_space()
            local character = surface:sub(pos, pos)
            if character == "," or endings[character] then break end
            if before == pos then return nil, "Units require whitespace" end
            if pos > length then return nil, "Sentence ending is required" end
        end
        blocks[#blocks + 1] = block
        if surface:sub(pos, pos) ~= "," then break end
        pos = pos + 1
        skip_space()
    end
    local ending = surface:sub(pos, pos)
    if not endings[ending] then return nil, "Sentence ending is required" end
    pos = pos + 1
    skip_space()
    if pos <= length then return nil, "text after Sentence ending" end
    local result = { blocks = blocks, ending = ending }
    local ok, err = Sentence.validate(result)
    if not ok then return nil, err end
    return result
end

return Sentence
