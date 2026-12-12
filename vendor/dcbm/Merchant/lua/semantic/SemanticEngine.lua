-- Public entry point for Merchant callers. Syntax, lexicon and wire codecs will
-- remain behind this facade as they are added in later slices.
local SemanticAST = require("Merchant.lua.semantic.SemanticAST")
local Validator = require("Merchant.lua.semantic.Validator")
local RootIndex = require("Merchant.lua.semantic.lexicon.RootIndex")
local Word = require("Merchant.lua.semantic.morphology.Word")
local Base = require("Merchant.lua.semantic.morphology.Base")
local Rules = require("Merchant.lua.semantic.morphology.Rules")
local Sentence = require("Merchant.lua.semantic.syntax.Sentence")
local WordCodec = require("Merchant.lua.semantic.SEM32.WordCodec")
local LogicalPacket = require("Merchant.lua.semantic.SEM32.LogicalPacket")
local SEMT = require("Merchant.lua.semantic.ModelProjection.SEMT")
local BinaryCodec = require("Merchant.lua.semantic.SEM32.BinaryCodec")
local Numeric = require("Merchant.lua.semantic.syntax.Numeric")
local Foreign = require("Merchant.lua.semantic.syntax.Foreign")
local SemanticPlanner = require("Merchant.lua.semantic.SemanticPlanner")
local LanguageRealizer = require("Merchant.lua.semantic.LanguageRealizer")
local ExtendedCodec = require("Merchant.lua.semantic.SEM32.ExtendedCodec")
local WordBindingCodec = require("Merchant.lua.semantic.SEM32.WordBindingCodec")
local AtomCodec = require("Merchant.lua.semantic.SEM32.AtomCodec")
local ShortScript = require("Merchant.lua.semantic.Conlang.ShortScript")

local SemanticEngine = {
    AST_VERSION = SemanticAST.VERSION,
    STRUCTURAL_AST_VERSION = SemanticAST.STRUCTURAL_VERSION
}
local root_index

function SemanticEngine.newDomain(nodes)
    return SemanticAST.domain(nodes)
end

function SemanticEngine.newLanguage(nodes)
    return SemanticAST.language(nodes)
end

function SemanticEngine.newLanguageGraph(sentence, bindings, word_bindings, atoms)
    return SemanticAST.languageGraph(sentence, bindings, word_bindings, atoms)
end

function SemanticEngine.validate(ast, expected_layer)
    return Validator.validate(ast, expected_layer)
end

function SemanticEngine.planDomain(domain, rules)
    return SemanticPlanner.plan(domain, rules)
end

function SemanticEngine.realizeLanguage(language, rules, ending)
    return LanguageRealizer.realize(language, rules, ending)
end

function SemanticEngine.realizeMeaningPacket(language, rules, ending)
    return LanguageRealizer.realizePacket(language, rules, ending)
end

function SemanticEngine.realizeLanguageGraph(language, rules, ending)
    local envelope, err = LanguageRealizer.realizePacket(language, rules, ending)
    if not envelope then return nil, err end
    return SemanticAST.languageGraph(envelope.sentence, envelope.bindings,
        nil, envelope.atoms)
end

local function roots()
    if not root_index then root_index = RootIndex.load() end
    return root_index
end

function SemanticEngine.getRoot(form)
    return roots():get(form)
end

function SemanticEngine.resolveRoot(c1, v1, c2, v2)
    return roots():resolve(c1, v1, c2, v2)
end

function SemanticEngine.allRoots()
    return roots():all()
end

function SemanticEngine.parseWord(surface)
    return Word.parse(surface)
end

function SemanticEngine.parseBase(surface)
    return Base.parse(surface)
end

function SemanticEngine.renderBase(base)
    return Base.render(base)
end

function SemanticEngine.analyzeBase(base)
    return Base.analyze(base)
end

function SemanticEngine.renderWord(word)
    return Word.render(word)
end

function SemanticEngine.parseShortWord(surface)
    return ShortScript.parseWord(surface)
end

function SemanticEngine.renderShortWord(word)
    return ShortScript.renderWord(word)
end

function SemanticEngine.analyzeWord(word)
    local ok, err = Word.validate(word)
    if not ok then return nil, err end
    return {
        base = assert(Base.analyze({ root1 = word.root1, root2 = word.root2 })),
        root1 = roots():get(word.root1),
        root2 = word.root2 and roots():get(word.root2) or nil,
        prefix = word.prefix and Rules.prefix(word.prefix) or nil,
        suffix = word.suffix and Rules.suffix(word.suffix) or nil,
        attention = word.lead_snap and Rules.lead(word.lead_snap) or nil,
        grounding = word.tail_snap and Rules.tail(word.tail_snap) or nil
    }
end

function SemanticEngine.parseConlang(surface)
    return Sentence.parse(surface)
end

function SemanticEngine.parseConlangAST(surface)
    local sentence, err = Sentence.parse(surface)
    if not sentence then return nil, err end
    return SemanticAST.languageGraph(sentence)
end

function SemanticEngine.renderConlang(sentence)
    return Sentence.render(sentence)
end

function SemanticEngine.parseShortConlang(surface)
    return ShortScript.parseSentence(surface)
end

function SemanticEngine.parseShortConlangAST(surface)
    local sentence, err = ShortScript.parseSentence(surface)
    if not sentence then return nil, err end
    return SemanticAST.languageGraph(sentence)
end

function SemanticEngine.renderShortConlang(sentence)
    return ShortScript.renderSentence(sentence)
end

function SemanticEngine.renderShortConlangAST(ast)
    local ok, err = Validator.validate(ast, "language")
    if not ok then return nil, err end
    if ast.version ~= SemanticAST.STRUCTURAL_VERSION then
        return nil, "structural language AST is required"
    end
    if #ast.bindings > 0 or #(ast.word_bindings or {}) > 0
        or #(ast.atoms or {}) > 0 then
        return nil, "written Conlang cannot preserve instance bindings"
    end
    return ShortScript.renderSentence(ast.sentence)
end

function SemanticEngine.renderConlangAST(ast)
    local ok, err = Validator.validate(ast, "language")
    if not ok then return nil, err end
    if ast.version ~= SemanticAST.STRUCTURAL_VERSION then
        return nil, "structural language AST is required"
    end
    if #ast.bindings > 0 or #(ast.word_bindings or {}) > 0
        or #(ast.atoms or {}) > 0 then
        return nil, "written Conlang cannot preserve instance bindings"
    end
    return Sentence.render(ast.sentence)
end

function SemanticEngine.conlangMeaningKey(sentence)
    if type(sentence) == "string" then
        local parsed, err = Sentence.parse(sentence)
        if not parsed then return nil, err end
        sentence = parsed
    end
    return Sentence.meaningKey(sentence)
end

function SemanticEngine.encodeWord32(word, profile)
    return WordCodec.encode(word, profile)
end

function SemanticEngine.decodeWord32(value, profile)
    return WordCodec.decode(value, profile)
end

function SemanticEngine.encodeSemanticPacket(sentence, profile)
    return LogicalPacket.encode(sentence, profile)
end

function SemanticEngine.decodeSemanticPacket(packet, profile)
    return LogicalPacket.decode(packet, profile)
end

function SemanticEngine.projectModel(ast, options)
    return SEMT.encode(ast, options)
end

function SemanticEngine.parseModelProjection(projection, options)
    return SEMT.decode(projection, options)
end

function SemanticEngine.encodeSEM32(sentence, profile)
    return BinaryCodec.encode(sentence, profile)
end

function SemanticEngine.decodeSEM32(bytes, profile)
    return BinaryCodec.decode(bytes, profile)
end

function SemanticEngine.encodeMeaningSEM32(envelope, profile)
    if type(envelope) == "table" and envelope.version == 2 then
        for key in pairs(envelope) do
            if key ~= "version" and key ~= "sentence" and key ~= "bindings"
                and key ~= "word_bindings" and key ~= "atoms" then
                return nil, "unsupported meaning envelope field"
            end
        end
        return AtomCodec.encode(SemanticAST.languageGraph(
            envelope.sentence, envelope.bindings, envelope.word_bindings,
            envelope.atoms), profile)
    end
    return ExtendedCodec.encode(envelope, profile)
end

function SemanticEngine.decodeMeaningSEM32(bytes, profile)
    if type(bytes) == "string" and bytes:sub(1, 4) == "S32A" then
        local ast, err = AtomCodec.decode(bytes, profile)
        if not ast then return nil, err end
        return { version = 2, sentence = ast.sentence,
            bindings = ast.bindings, word_bindings = ast.word_bindings,
            atoms = ast.atoms }
    end
    return ExtendedCodec.decode(bytes, profile)
end

function SemanticEngine.encodeSEM32AST(ast, profile)
    local ok, err = Validator.validate(ast, "language")
    if not ok then return nil, err end
    if ast.version ~= SemanticAST.STRUCTURAL_VERSION then
        return nil, "structural language AST is required"
    end
    if #(ast.atoms or {}) > 0 then
        return AtomCodec.encode(ast, profile)
    end
    if #(ast.word_bindings or {}) > 0 then
        return WordBindingCodec.encode(ast, profile)
    end
    if #ast.bindings > 0 then
        return ExtendedCodec.encode({
            version = 1, sentence = ast.sentence, bindings = ast.bindings
        }, profile)
    end
    return BinaryCodec.encode(ast.sentence, profile)
end

function SemanticEngine.decodeSEM32AST(bytes, profile)
    if type(bytes) ~= "string" then return nil, "SEM32 bytes are required" end
    if bytes:sub(1, 4) == "S32A" then
        return AtomCodec.decode(bytes, profile)
    end
    if bytes:sub(1, 4) == "S32W" then
        return WordBindingCodec.decode(bytes, profile)
    end
    if bytes:sub(1, 4) == "S32E" then
        local envelope, err = ExtendedCodec.decode(bytes, profile)
        if not envelope then return nil, err end
        return SemanticAST.languageGraph(envelope.sentence, envelope.bindings)
    end
    local sentence, err = BinaryCodec.decode(bytes, profile)
    if not sentence then return nil, err end
    return SemanticAST.languageGraph(sentence)
end

function SemanticEngine.parseNumber(surface)
    return Numeric.parse(surface)
end

function SemanticEngine.parseExactNumber(surface)
    return Numeric.parseExact(surface)
end

function SemanticEngine.renderNumber(value, style)
    return Numeric.render(value, style)
end

function SemanticEngine.renderExactNumber(decimal, style)
    return Numeric.renderExact(decimal, style)
end

function SemanticEngine.parseForeign(surface)
    return Foreign.parse(surface)
end

function SemanticEngine.renderForeign(value)
    return Foreign.render(value)
end

return SemanticEngine
