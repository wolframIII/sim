# DCBM semantic building-block snapshot

This directory contains a source snapshot from [DCBM](https://github.com/wolframIII/DCBM), included in SceneSim with the project owner's explicit approval.

- Reviewed upstream revision: `83cb6b40004cb699c48584fa048990652e5c140d` (`main`, fetched 2026-12-12).
- Contents: 59 DCBM Lua modules: the 58-file semantic dependency closure used by SceneSim's SEM32 integration fixtures, including 36 territory/codebook definitions, plus the bounded `ModelProvider` contract. Unneeded lexicon dictionary and commerce-specific layers are not copied.
- Tests: the SEM32 fixtures load this snapshot by default and verify the draft-v0 codec/profile, one public `concept-quiet-tone` cue, and fail-closed/replay/privacy behavior. `tests/verify_dcbm_provider_adapter.lua` exercises the bounded provider contract through two role-specific SceneSim projections and an in-process fake. This is not a claim that the draft profile is a final interoperable standard or that a real model provider has been integrated.
- Freshness review: DCBM `main` at `7edf1f97eac3f763238fbe41bf770a054a2c3e84` was checked on 2026-12-12. The three commits after `be530c9087de5171cee7e39b1f3fb445b73c9fb3` add an exploratory Character quality runner/report and two quote-currency specs; the selected vendored semantic/provider dependency closure is unchanged. The exploratory runner is non-qualifying and emits sanitized classifications; SceneSim will adapt its evaluation process using SceneSim-authored cases, not copy DCBM corpora. SceneSim's provider-adapter regression covers thrown-provider fallback, diagnostic containment and serial-slot reuse. No DCBM runtime scheduling modules or packet containers are vendored.
- Updates: review an explicit upstream commit, replace only the required closure, run both SEM32 fixtures and all repository offline tests, then update this provenance note. Do not load code from a developer's adjacent checkout at runtime.

The reviewed DCBM tree did not contain a top-level license notice. The project owner's explicit approval covers including this snapshot in SceneSim; this note does not assert a broader upstream license.
