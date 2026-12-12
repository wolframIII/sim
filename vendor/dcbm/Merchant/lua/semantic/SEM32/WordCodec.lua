local Word = require("Merchant.lua.semantic.morphology.Word")
local Profile = require("Merchant.lua.semantic.SEM32.Profile")

local WordCodec = {}
local default_profile

local function profile_or_default(profile)
    if profile then return profile end
    if not default_profile then default_profile = Profile.draftV0() end
    return default_profile
end

function WordCodec.encode(word, profile)
    local ok, err = Word.validate(word)
    if not ok then return nil, err end
    profile = profile_or_default(profile)
    if type(profile) ~= "table" or type(profile.id) ~= "string" then
        return nil, "invalid SEM32 profile"
    end
    local r1 = profile.root_code[word.root1]
    local r2 = word.root2 and profile.root_code[word.root2] or 511
    local prefix = word.prefix and profile.syllable_code[word.prefix] or 0
    local suffix = word.suffix and profile.syllable_code[word.suffix] or 0
    local lead = word.lead_snap and profile.snap_code[word.lead_snap] or 0
    local tail = word.tail_snap and profile.snap_code[word.tail_snap] or 0
    if not r1 or not r2 or not prefix or not suffix or not lead or not tail then
        return nil, "Word is not mapped by SEM32 profile"
    end
    return (((((r1 * 512 + r2) * 32 + prefix) * 32 + suffix) * 4 + lead) * 4 + tail)
end

function WordCodec.decode(value, profile)
    if type(value) ~= "number" or value ~= value or value < 0
        or value >= 4294967296 or value % 1 ~= 0 then
        return nil, "W32 must be an unsigned 32-bit integer"
    end
    profile = profile_or_default(profile)
    if type(profile) ~= "table" or type(profile.id) ~= "string" then
        return nil, "invalid SEM32 profile"
    end
    local tail = value % 4; value = math.floor(value / 4)
    local lead = value % 4; value = math.floor(value / 4)
    local suffix = value % 32; value = math.floor(value / 32)
    local prefix = value % 32; value = math.floor(value / 32)
    local root2 = value % 512; value = math.floor(value / 512)
    local root1 = value
    local word = {
        root1 = profile.root_value[root1],
        root2 = root2 ~= 511 and profile.root_value[root2] or nil,
        prefix = prefix ~= 0 and profile.syllable_value[prefix] or nil,
        suffix = suffix ~= 0 and profile.syllable_value[suffix] or nil,
        lead_snap = lead ~= 0 and profile.snap_value[lead] or nil,
        tail_snap = tail ~= 0 and profile.snap_value[tail] or nil
    }
    local ok = Word.validate(word)
    if not ok then return nil, "W32 contains reserved or invalid fields" end
    return word
end

return WordCodec
