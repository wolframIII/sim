# DCBM semantic building-block snapshot

This directory contains a source snapshot from [DCBM](https://github.com/wolframIII/DCBM), included in SceneSim with the project owner's explicit approval.

- Reviewed upstream revision: `83cb6b40004cb699c48584fa048990652e5c140d` (`main`, fetched 2026-12-12).
- Contents: 58 DCBM Lua modules in the dependency closure used by SceneSim's SEM32 integration fixtures, including 36 territory/codebook definitions. Unneeded lexicon dictionary and commerce-specific layers are not copied.
- Tests: `tests/verify_sem32_beat.lua` and `tests/verify_sem32_turn.lua` load this snapshot by default. They verify the draft-v0 codec/profile, one public `concept-quiet-tone` cue, and fail-closed/replay/privacy behavior. This is not a claim that the draft profile is a final interoperable standard or that other SceneSim events are mapped.
- Updates: review an explicit upstream commit, replace only the required closure, run both SEM32 fixtures and all repository offline tests, then update this provenance note. Do not load code from a developer's adjacent checkout at runtime.

The reviewed DCBM tree did not contain a top-level license notice. The project owner's explicit approval covers including this snapshot in SceneSim; this note does not assert a broader upstream license.
