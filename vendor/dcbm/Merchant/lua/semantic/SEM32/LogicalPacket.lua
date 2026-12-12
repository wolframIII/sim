-- Semantic packet before draft Cbit/framing choices are applied. W32 atoms
-- are concrete; control instructions remain symbolic and versioned.
local Sentence = require("Merchant.lua.semantic.syntax.Sentence")
local WordCodec = require("Merchant.lua.semantic.SEM32.WordCodec")
local Profile = require("Merchant.lua.semantic.SEM32.Profile")

local LogicalPacket = {}
local default_profile
local kinds = { free = true, correlation = true, pipe = true, chain = true }
local endings = { ["."] = true, ["?"] = true, ["!"] = true }

local function dense(list)
    if type(list) ~= "table" then return false end
    local count = 0
    for key in pairs(list) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then return false end
        count = count + 1
    end
    for index = 1, count do if list[index] == nil then return false end end
    return true
end

local function selected(profile)
    if profile then return profile end
    if not default_profile then default_profile = Profile.draftV0() end
    return default_profile
end

local function exact_fields(value, allowed)
    for key in pairs(value) do
        if not allowed[key] then return false end
    end
    return true
end

function LogicalPacket.encode(sentence, profile)
    local ok, err = Sentence.validate(sentence)
    if not ok then return nil, err end
    profile = selected(profile)
    local controls, atoms = {}, {}
    for _, block in ipairs(sentence.blocks) do
        for _, unit in ipairs(block.units) do
            controls[#controls + 1] = {
                kind = unit.kind,
                count = #unit.words
            }
            for _, word in ipairs(unit.words) do
                local atom, atom_err = WordCodec.encode(word, profile)
                if not atom then return nil, atom_err end
                atoms[#atoms + 1] = atom
            end
        end
        controls[#controls + 1] = { kind = "block_end" }
    end
    return {
        profile = profile.id,
        ending = sentence.ending,
        controls = controls,
        atoms = atoms
    }
end

function LogicalPacket.decode(packet, profile)
    profile = selected(profile)
    if type(packet) ~= "table" or packet.profile ~= profile.id
        or not endings[packet.ending] or not dense(packet.controls)
        or not dense(packet.atoms)
        or not exact_fields(packet, {
            profile = true, ending = true, controls = true, atoms = true
        }) then
        return nil, "invalid or mismatched semantic packet"
    end
    local blocks, block, atom_index, closed = {}, { units = {} }, 1, false
    for _, control in ipairs(packet.controls) do
        if type(control) ~= "table" then return nil, "invalid control" end
        if control.kind == "block_end" then
            if not exact_fields(control, { kind = true }) then
                return nil, "unsupported Block control field"
            end
            if #block.units == 0 then return nil, "empty Block" end
            blocks[#blocks + 1] = block
            block = { units = {} }
            closed = true
        elseif kinds[control.kind] then
            if not exact_fields(control, { kind = true, count = true }) then
                return nil, "unsupported Unit control field"
            end
            local count = control.count
            if type(count) ~= "number" or count % 1 ~= 0
                or (control.kind == "free" and count ~= 1)
                or ((control.kind == "correlation" or control.kind == "pipe") and count ~= 2)
                or (control.kind == "chain" and count < 3)
                or count > #packet.atoms - atom_index + 1 then
                return nil, "invalid control arity"
            end
            local words = {}
            for _ = 1, count do
                local word, err = WordCodec.decode(packet.atoms[atom_index], profile)
                if not word then return nil, err end
                words[#words + 1] = word
                atom_index = atom_index + 1
            end
            block.units[#block.units + 1] = { kind = control.kind, words = words }
            closed = false
        else
            return nil, "unknown control"
        end
    end
    if not closed or #block.units ~= 0 or atom_index ~= #packet.atoms + 1 then
        return nil, "incomplete or overlong semantic packet"
    end
    local sentence = { blocks = blocks, ending = packet.ending }
    local ok, err = Sentence.validate(sentence)
    if not ok then return nil, err end
    return sentence
end

return LogicalPacket
