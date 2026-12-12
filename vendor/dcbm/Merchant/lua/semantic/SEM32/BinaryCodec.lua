-- Draft, explicitly versioned binary profile. This is an implementation
-- profile, not a frozen canonical SEM32 wire assignment.
local LogicalPacket = require("Merchant.lua.semantic.SEM32.LogicalPacket")
local Profile = require("Merchant.lua.semantic.SEM32.Profile")

local BinaryCodec = { MAX_PACKET_BYTES = 65536 }
local default_profile
local magic = "S32D"

local function selected(profile)
    if profile then return profile end
    if not default_profile then default_profile = Profile.draftV0() end
    return default_profile
end

local function u32(value, order)
    local a = math.floor(value / 16777216) % 256
    local b = math.floor(value / 65536) % 256
    local c = math.floor(value / 256) % 256
    local d = value % 256
    if order == "le" then return string.char(d, c, b, a) end
    return string.char(a, b, c, d)
end

local function read_u32(bytes, position, order)
    local a, b, c, d = bytes:byte(position, position + 3)
    if not d then return nil end
    if order == "le" then a, b, c, d = d, c, b, a end
    return ((a * 256 + b) * 256 + c) * 256 + d
end

function BinaryCodec.encode(sentence, profile)
    profile = selected(profile)
    local packet, err = LogicalPacket.encode(sentence, profile)
    if not packet then return nil, err end
    if #profile.id > 255 then return nil, "SEM32 profile ID is too long" end
    local minimum = 14 + #profile.id + #packet.controls + 4 * #packet.atoms
    if minimum > BinaryCodec.MAX_PACKET_BYTES then
        return nil, "draft SEM32 packet exceeds 64 KiB"
    end
    local controls = {}
    for _, control in ipairs(packet.controls) do
        local code = profile.control_code[control.kind]
        if not code then return nil, "control is not mapped by profile" end
        controls[#controls + 1] = string.char(code)
        if control.kind == "chain" then
            if control.count > 65535 then return nil, "Chain payload exceeds draft profile" end
            local high = math.floor(control.count / 256)
            local low = control.count % 256
            controls[#controls + 1] = profile.byte_order == "le"
                and string.char(low, high) or string.char(high, low)
        end
    end
    local control_bytes = table.concat(controls)
    local atoms = {}
    for _, atom in ipairs(packet.atoms) do atoms[#atoms + 1] = u32(atom, profile.byte_order) end
    local bytes = magic .. string.char(#profile.id) .. profile.id
        .. string.char(profile.ending_code[packet.ending])
        .. u32(#control_bytes, profile.byte_order)
        .. u32(#atoms, profile.byte_order)
        .. control_bytes .. table.concat(atoms)
    if #bytes > BinaryCodec.MAX_PACKET_BYTES then
        return nil, "draft SEM32 packet exceeds 64 KiB"
    end
    return bytes
end

function BinaryCodec.decode(bytes, profile)
    profile = selected(profile)
    if type(bytes) ~= "string" or #bytes > BinaryCodec.MAX_PACKET_BYTES
        or bytes:sub(1, 4) ~= magic or #bytes < 14 then
        return nil, "invalid SEM32 draft packet"
    end
    local id_length = bytes:byte(5)
    if id_length ~= #profile.id or bytes:sub(6, 5 + id_length) ~= profile.id then
        return nil, "mismatched SEM32 profile"
    end
    local position = 6 + id_length
    local ending = profile.ending_value[bytes:byte(position)]
    local control_length = read_u32(bytes, position + 1, profile.byte_order)
    local atom_count = read_u32(bytes, position + 5, profile.byte_order)
    if not ending or not control_length or not atom_count then
        return nil, "invalid SEM32 header"
    end
    local control_start = position + 9
    local atom_start = control_start + control_length
    if atom_start + atom_count * 4 - 1 ~= #bytes then
        return nil, "SEM32 payload length mismatch"
    end
    local controls, cursor = {}, control_start
    while cursor < atom_start do
        local kind = profile.control_value[bytes:byte(cursor)]
        if not kind then return nil, "unknown SEM32 control" end
        cursor = cursor + 1
        if kind == "chain" then
            if cursor + 1 >= atom_start then return nil, "truncated Chain count" end
            local a, b = bytes:byte(cursor, cursor + 1)
            local count = profile.byte_order == "le" and b * 256 + a or a * 256 + b
            controls[#controls + 1] = { kind = kind, count = count }
            cursor = cursor + 2
        elseif kind == "block_end" then
            controls[#controls + 1] = { kind = kind }
        else
            controls[#controls + 1] = {
                kind = kind,
                count = kind == "free" and 1 or 2
            }
        end
    end
    local atoms = {}
    for index = 0, atom_count - 1 do
        atoms[#atoms + 1] = read_u32(bytes, atom_start + index * 4, profile.byte_order)
    end
    return LogicalPacket.decode({
        profile = profile.id, ending = ending,
        controls = controls, atoms = atoms
    }, profile)
end

return BinaryCodec
