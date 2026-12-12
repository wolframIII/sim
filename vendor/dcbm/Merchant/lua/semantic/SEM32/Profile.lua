-- Local experimental code assignment. The canonical specification locks W32
-- field widths, but numeric assignments and byte order remain DRAFT.
local RootIndex = require("Merchant.lua.semantic.lexicon.RootIndex")

local Profile = {}
local default_controls = { free = 1, correlation = 2, pipe = 3, chain = 4, block_end = 5 }
local default_endings = { ["."] = 1, ["?"] = 2, ["!"] = 3 }
local consonants = { "p", "t", "k", "m", "s", "l" }
local vowels = { "i", "a", "u" }

local function syllables()
    local result = {}
    for _, c in ipairs(consonants) do
        for _, v in ipairs(vowels) do result[#result + 1] = c .. v end
    end
    return result
end

local function roots()
    local result = {}
    for _, root in ipairs(RootIndex.load():all()) do result[#result + 1] = root.form end
    return result
end

local function index(values, expected, label, zero_based)
    assert(type(values) == "table" and #values == expected, label .. " count is invalid")
    local forward, reverse = {}, {}
    for i, value in ipairs(values) do
        assert(type(value) == "string" and value ~= "" and not forward[value],
            label .. " contains an invalid or duplicate value")
        local code = zero_based and i - 1 or i
        forward[value] = code
        reverse[code] = value
    end
    return forward, reverse
end

local function codes(values, required, label)
    local forward, reverse = {}, {}
    for _, key in ipairs(required) do
        local code = values[key]
        assert(type(code) == "number" and code % 1 == 0 and code >= 0
            and code <= 255 and not reverse[code], "invalid " .. label .. " code")
        forward[key], reverse[code] = code, key
    end
    for key in pairs(values) do assert(forward[key] ~= nil, "unknown " .. label .. " key") end
    return forward, reverse
end

local function atom_codes(values, key_type, label)
    local forward, reverse = {}, {}
    for key, code in pairs(values or {}) do
        assert(type(key) == key_type and (key_type ~= "string" or key ~= ""),
            "invalid " .. label .. " key")
        if key_type == "number" then
            assert(key == key and key ~= math.huge and key ~= -math.huge,
                "invalid " .. label .. " number")
        end
        assert(type(code) == "number" and code % 1 == 0 and code >= 0
            and code < 4294967296 and reverse[code] == nil,
            "invalid or duplicate " .. label .. " code")
        forward[key], reverse[code] = code, key
    end
    return forward, reverse
end

function Profile.new(options)
    options = options or {}
    assert(type(options.id) == "string" and options.id ~= "", "profile id is required")
    local root_order = options.root_order or roots()
    local syllable_order = options.syllable_order or syllables()
    local snap_order = options.snap_order or { "i", "a", "u" }
    local root_code, root_value = index(root_order, 324, "root", true)
    local syllable_code, syllable_value = index(syllable_order, 18, "syllable", false)
    local snap_code, snap_value = index(snap_order, 3, "snap", false)
    local atlas = RootIndex.load()
    for _, form in ipairs(root_order) do assert(atlas:get(form), "profile has unknown root") end
    for _, form in ipairs(syllable_order) do
        assert(form:match("^[ptkmsl][iau]$"), "profile has unknown syllable")
    end
    for _, value in ipairs(snap_order) do
        assert(value == "i" or value == "a" or value == "u", "profile has unknown snap")
    end
    local control_code, control_value = codes(options.control_codes or default_controls,
        { "free", "correlation", "pipe", "chain", "block_end" }, "control")
    local ending_code, ending_value = codes(options.ending_codes or default_endings,
        { ".", "?", "!" }, "ending")
    local byte_order = options.byte_order or "be"
    assert(byte_order == "be" or byte_order == "le", "invalid byte order")
    assert(options.atom_envelope == nil or options.atom_envelope == "S32A-v1",
        "invalid draft atom envelope")
    local reference_code, reference_value = atom_codes(options.reference_codes, "string", "R32")
    local number_code, number_value = atom_codes(options.number_codes, "number", "N32")
    return {
        id = options.id,
        byte_order = byte_order,
        control_code = control_code, control_value = control_value,
        ending_code = ending_code, ending_value = ending_value,
        root_code = root_code, root_value = root_value,
        syllable_code = syllable_code, syllable_value = syllable_value,
        snap_code = snap_code, snap_value = snap_value,
        reference_code = reference_code, reference_value = reference_value,
        number_code = number_code, number_value = number_value,
        atom_envelope = options.atom_envelope
    }
end

function Profile.draftV0()
    return Profile.new({ id = "draft-sem32-v0" })
end

function Profile.draftV1(options)
    local config = {}
    for key, value in pairs(options or {}) do config[key] = value end
    config.id = config.id or "draft-sem32-v1"
    return Profile.new(config)
end

function Profile.draftV2(options)
    local config = {}
    for key, value in pairs(options or {}) do config[key] = value end
    config.id = config.id or "draft-sem32-v2"
    return Profile.new(config)
end

function Profile.draftV3(options)
    local config = {}
    for key, value in pairs(options or {}) do config[key] = value end
    config.id = config.id or "draft-sem32-v3"
    config.atom_envelope = "S32A-v1"
    return Profile.new(config)
end

return Profile
