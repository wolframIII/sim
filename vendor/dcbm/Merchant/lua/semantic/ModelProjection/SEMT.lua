-- Compact textual projection of SemanticAST for bounded model calls.
-- Versioned independently of SemanticAST and the draft SEM32 wire profile.
local Validator = require("Merchant.lua.semantic.Validator")
local Word = require("Merchant.lua.semantic.morphology.Word")

local SEMT = { VERSION = 1, STRUCTURAL_VERSION = 2, ATOM_VERSION = 4 }
local encode_structural, decode_structural

local function escape(value)
    return (value:gsub("[^%w_%-]", function(char)
        return string.format("%%%02X", string.byte(char))
    end))
end

local function unescape(value)
    local offset = 1
    while true do
        local position = value:find("%", offset, true)
        if not position then break end
        if not value:sub(position + 1, position + 2):match("^%x%x$") then return nil end
        offset = position + 3
    end
    return (value:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

local function sorted_map(map, value_fn)
    local keys, parts = {}, {}
    for key in pairs(map or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        parts[#parts + 1] = key .. "=" .. value_fn(map[key])
    end
    return table.concat(parts, ";")
end

local function scalar(value)
    if value == true then return "t" end
    if value == false then return "f" end
    return "n" .. string.format("%.17g", value)
end

local function split(value, separator)
    local parts, start = {}, 1
    while true do
        local position = value:find(separator, start, true)
        if not position then parts[#parts + 1] = value:sub(start); break end
        parts[#parts + 1] = value:sub(start, position - 1)
        start = position + #separator
    end
    return parts
end

local function parse_map(field, value_fn)
    local result = {}
    if field == "" then return result end
    for _, part in ipairs(split(field, ";")) do
        local key, raw = part:match("^([a-z][a-z0-9_]*)=(.+)$")
        if not key or result[key] ~= nil then return nil end
        local value = value_fn(raw)
        if value == nil then return nil end
        result[key] = value
    end
    return result
end

function SEMT.encode(ast, options)
    local ok, err = Validator.validate(ast)
    if not ok then return nil, err end
    if ast.version == 2 then return encode_structural(ast, options) end
    if ast.version ~= 1 then return nil, "SEMT1 requires SemanticAST v1" end
    for _, node in ipairs(ast.nodes) do
        if node.atoms and #node.atoms > 0 then
            return nil, "SEMT1 cannot represent typed atoms"
        end
    end
    options = options or {}
    if #ast.nodes > (options.max_nodes or 32) then return nil, "SEMT node limit exceeded" end
    local lines = { "SEMT1|" .. (ast.layer == "domain" and "D" or "L") }
    for _, node in ipairs(ast.nodes) do
        lines[#lines + 1] = table.concat({
            "N", escape(node.id), node.kind,
            ast.layer == "domain" and node.authority or escape(node.source_id or ""),
            sorted_map(node.refs, escape), sorted_map(node.values, scalar)
        }, "|")
    end
    local projection = table.concat(lines, "\n")
    if #projection > (options.max_bytes or 4096) then return nil, "SEMT byte limit exceeded" end
    return projection
end

function SEMT.decode(projection, options)
    options = options or {}
    if type(projection) ~= "string" or #projection > (options.max_bytes or 4096) then
        return nil, "invalid or oversized SEMT projection"
    end
    if projection:sub(1, 6) == "SEMT2|" or projection:sub(1, 6) == "SEMT3|"
        or projection:sub(1, 6) == "SEMT4|" then
        return decode_structural(projection, options)
    end
    local lines = split(projection, "\n")
    local layer = lines[1] == "SEMT1|D" and "domain" or
        (lines[1] == "SEMT1|L" and "language" or nil)
    if not layer then return nil, "unsupported SEMT header" end
    if #lines - 1 > (options.max_nodes or 32) then
        return nil, "SEMT node limit exceeded"
    end
    local ast = { version = 1, layer = layer, nodes = {} }
    for index = 2, #lines do
        local parts = split(lines[index], "|")
        if #parts ~= 6 or parts[1] ~= "N" then return nil, "invalid SEMT node" end
        local id = unescape(parts[2])
        local refs = parse_map(parts[5], unescape)
        local values = parse_map(parts[6], function(raw)
            if raw == "t" then return true end
            if raw == "f" then return false end
            if raw:sub(1, 1) == "n" then return tonumber(raw:sub(2)) end
            return nil
        end)
        if not id or not refs or not values then return nil, "invalid SEMT fields" end
        local node = { id = id, kind = parts[3], refs = refs, values = values }
        if layer == "domain" then node.authority = parts[4]
        else
            local source_id = unescape(parts[4])
            if source_id == nil then return nil, "invalid SEMT source ID" end
            if source_id ~= "" then node.source_id = source_id end
            if node.source_id and options.allowed_sources
                and not options.allowed_sources[node.source_id] then
                return nil, "SEMT contains a disallowed source occurrence"
            end
        end
        for _, ref in pairs(refs) do
            if options.allowed_refs and not options.allowed_refs[ref] then
                return nil, "SEMT contains a disallowed reference"
            end
        end
        if options.allowed_kinds and not options.allowed_kinds[node.kind] then
            return nil, "SEMT contains a disallowed kind"
        end
        if options.optional_only and (layer ~= "domain" or node.authority ~= "optional") then
            return nil, "SEMT response may contain only optional nodes"
        end
        ast.nodes[#ast.nodes + 1] = node
    end
    local ok, err = Validator.validate(ast)
    if not ok then return nil, err end
    return ast
end

encode_structural = function(ast, options)
    options = options or {}
    if #ast.sentence.blocks > (options.max_blocks or 16) then
        return nil, "SEMT Block limit exceeded"
    end
    local has_word_bindings = #(ast.word_bindings or {}) > 0
    local has_atoms = #(ast.atoms or {}) > 0
    local lines, word_count = {
        (has_atoms and "SEMT4|" or (has_word_bindings and "SEMT3|" or "SEMT2|"))
            .. ast.sentence.ending
    }, 0
    for index, block in ipairs(ast.sentence.blocks) do
        lines[#lines + 1] = "B"
        for _, unit in ipairs(block.units) do
            local parts = { "U", unit.kind }
            for _, word in ipairs(unit.words) do
                word_count = word_count + 1
                parts[#parts + 1] = assert(Word.render(word))
            end
            lines[#lines + 1] = table.concat(parts, "|")
        end
        if #ast.bindings > 0 then
            local node_text, err = SEMT.encode({
                version = 1, layer = "language", nodes = { ast.bindings[index] }
            }, options)
            if not node_text then return nil, err end
            lines[#lines + 1] = "A|" .. split(node_text, "\n")[2]
        end
    end
    if has_word_bindings then
        if #ast.word_bindings > (options.max_word_bindings or 32) then
            return nil, "SEMT Word binding limit exceeded"
        end
        for _, binding in ipairs(ast.word_bindings) do
            lines[#lines + 1] = table.concat({
                "W", binding.block, binding.unit, binding.word,
                escape(binding.id), sorted_map(binding.refs, escape),
                sorted_map(binding.values, scalar)
            }, "|")
        end
    end
    if has_atoms then
        if #ast.atoms > (options.max_atoms or 32) then
            return nil, "SEMT atom limit exceeded"
        end
        for _, atom in ipairs(ast.atoms) do
            local anchor = atom.anchor
            local first, second
            if atom.type == "reference" then
                first, second = atom.merchant_id, ""
            elseif atom.type == "numeric" then
                first, second = atom.decimal, atom.measure or ""
            else
                first, second = atom.format, atom.expression
            end
            lines[#lines + 1] = table.concat({
                "T", atom.type, escape(atom.id), atom.role,
                anchor.block or 0, anchor.unit or 0, anchor.word or 0,
                escape(first), escape(second)
            }, "|")
        end
    end
    if word_count > (options.max_words or 32) then
        return nil, "SEMT Word limit exceeded"
    end
    local projection = table.concat(lines, "\n")
    if #projection > (options.max_bytes or 4096) then
        return nil, "SEMT byte limit exceeded"
    end
    return projection
end

decode_structural = function(projection, options)
    if options.optional_only then return nil, "SEMT2 is not an optional-node response" end
    local lines = split(projection, "\n")
    local version, ending = lines[1]:match("^SEMT([234])|([.?!])$")
    if not ending then return nil, "invalid structural SEMT header" end
    local blocks, bindings, word_bindings, atoms, block, word_count, bound =
        {}, {}, {}, {}, nil, 0, false
    local in_word_bindings, in_atoms = false, false
    for index = 2, #lines do
        local line = lines[index]
        if line == "B" then
            if in_word_bindings or in_atoms then return nil, "misplaced SEMT Block" end
            block = { units = {} }
            blocks[#blocks + 1] = block
            bound = false
            if #blocks > (options.max_blocks or 16) then
                return nil, "SEMT Block limit exceeded"
            end
        elseif line:sub(1, 2) == "U|" then
            if not block or bound or in_word_bindings or in_atoms then
                return nil, "misplaced SEMT Unit"
            end
            local parts = split(line, "|")
            if #parts < 3 then return nil, "invalid SEMT Unit" end
            local words = {}
            for part = 3, #parts do
                local surface = parts[part]
                if options.allowed_words and not options.allowed_words[surface] then
                    return nil, "SEMT contains a disallowed Word"
                end
                local word, err = Word.parse(surface)
                if not word then return nil, err end
                if options.allowed_roots and (not options.allowed_roots[word.root1]
                    or (word.root2 and not options.allowed_roots[word.root2])) then
                    return nil, "SEMT contains a disallowed Root"
                end
                words[#words + 1] = word
                word_count = word_count + 1
            end
            if word_count > (options.max_words or 32) then
                return nil, "SEMT Word limit exceeded"
            end
            block.units[#block.units + 1] = { kind = parts[2], words = words }
        elseif line:sub(1, 2) == "A|" then
            if not block or bound or in_word_bindings or in_atoms then
                return nil, "misplaced SEMT binding"
            end
            local node_ast, err = SEMT.decode("SEMT1|L\n" .. line:sub(3), options)
            if not node_ast then return nil, err end
            bindings[#bindings + 1] = node_ast.nodes[1]
            bound = true
        elseif line:sub(1, 2) == "W|" and (version == "3" or version == "4") then
            if in_atoms then return nil, "misplaced SEMT Word binding" end
            in_word_bindings = true
            local parts = split(line, "|")
            if #parts ~= 7 then return nil, "invalid SEMT Word binding" end
            local id = unescape(parts[5])
            local refs = parse_map(parts[6], unescape)
            local values = parse_map(parts[7], function(raw)
                if raw == "t" then return true end
                if raw == "f" then return false end
                if raw:sub(1, 1) == "n" then return tonumber(raw:sub(2)) end
                return nil
            end)
            if not id or not refs or not values then return nil, "invalid SEMT Word fields" end
            for _, ref in pairs(refs) do
                if options.allowed_refs and not options.allowed_refs[ref] then
                    return nil, "SEMT contains a disallowed reference"
                end
            end
            word_bindings[#word_bindings + 1] = {
                block = tonumber(parts[2]), unit = tonumber(parts[3]),
                word = tonumber(parts[4]), id = id, refs = refs, values = values
            }
            if #word_bindings > (options.max_word_bindings or 32) then
                return nil, "SEMT Word binding limit exceeded"
            end
        elseif line:sub(1, 2) == "T|" and version == "4" then
            in_atoms = true
            local parts = split(line, "|")
            if #parts ~= 9 then return nil, "invalid SEMT atom" end
            local function coordinate(raw)
                local value = tonumber(raw)
                if not value or value < 0 or value % 1 ~= 0
                    or tostring(value) ~= raw then return nil end
                return value
            end
            local block_number, unit_number, word_number =
                coordinate(parts[5]), coordinate(parts[6]), coordinate(parts[7])
            local id, first, second = unescape(parts[3]),
                unescape(parts[8]), unescape(parts[9])
            if not block_number or not unit_number or not word_number
                or not id or not first or not second then
                return nil, "invalid SEMT atom fields"
            end
            local anchor = {}
            if block_number > 0 then anchor.block = block_number end
            if unit_number > 0 then anchor.unit = unit_number end
            if word_number > 0 then anchor.word = word_number end
            local atom = { type = parts[2], id = id, role = parts[4], anchor = anchor }
            if atom.type == "reference" then
                if second ~= "" then return nil, "invalid reference atom field" end
                atom.merchant_id = first
                if options.allowed_refs and not options.allowed_refs[first] then
                    return nil, "SEMT contains a disallowed reference"
                end
            elseif atom.type == "numeric" then
                atom.decimal = first
                if second ~= "" then atom.measure = second end
            elseif atom.type == "foreign" then
                atom.format, atom.expression = first, second
                if options.allowed_foreign_formats
                    and not options.allowed_foreign_formats[first] then
                    return nil, "SEMT contains a disallowed foreign format"
                end
            else return nil, "unknown SEMT atom type" end
            if options.allowed_atom_roles and not options.allowed_atom_roles[atom.role] then
                return nil, "SEMT contains a disallowed atom role"
            end
            if options.allowed_atom_ids and not options.allowed_atom_ids[atom.id] then
                return nil, "SEMT contains a disallowed atom occurrence"
            end
            atoms[#atoms + 1] = atom
            if #atoms > (options.max_atoms or 32) then
                return nil, "SEMT atom limit exceeded"
            end
        else
            return nil, "unknown SEMT2 line"
        end
    end
    if version == "3" and #word_bindings == 0 then
        return nil, "SEMT3 requires Word bindings"
    end
    if version == "4" and #atoms == 0 then return nil, "SEMT4 requires atoms" end
    local ast = {
        version = 2, layer = "language",
        sentence = { ending = ending, blocks = blocks },
        bindings = bindings, word_bindings = word_bindings, atoms = atoms
    }
    local ok, err = Validator.validate(ast, "language")
    if not ok then return nil, err end
    return ast
end

return SEMT
