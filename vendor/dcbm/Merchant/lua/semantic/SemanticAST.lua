-- Version 1 is a small, transport-neutral seam. It does not define Conlang
-- syntax or a SEM32 wire profile.
local SemanticAST = { VERSION = 1, STRUCTURAL_VERSION = 2 }

local function new(layer, nodes)
    if nodes == nil then nodes = {} end
    return {
        version = SemanticAST.VERSION,
        layer = layer,
        nodes = nodes
    }
end

function SemanticAST.domain(nodes)
    return new("domain", nodes)
end

function SemanticAST.language(nodes)
    return new("language", nodes)
end

function SemanticAST.languageGraph(sentence, bindings, word_bindings, atoms)
    return {
        version = SemanticAST.STRUCTURAL_VERSION,
        layer = "language",
        sentence = sentence,
        bindings = bindings or {},
        word_bindings = word_bindings or {},
        atoms = atoms or {}
    }
end

return SemanticAST
