# SceneSim architecture contract

Decision: SceneSim is a private, single-player character simulation. Use **Lua + YAML + Jinja + Python**, with exactly two logical AI modules and a **versioned SEM32** handoff. Reuse reviewed upstream language, privacy, provider and transport building blocks where their contracts match; do not copy domain-specific business rules, private fixtures, keys or infrastructure settings. This document records intended boundaries, not claims that every component is implemented.

## Ownership

| Component | Owns | Does not own |
|---|---|---|
| Lua engine | Valid input, turn scheduling, scene time and beats, moods, directional relationship scores, per-persona memories and visibility, invitation lifecycle, event and outbox contents, and the long-term SQLite store and replay adapter | Networking, browser rendering, or trusting generated prose as a command |
| YAML authoring | Persona sheets, scene setup, dialogue vocabulary and rule parameters reviewed by a human | The event log, secrets, or executable instructions |
| Python | Process and transport glue, bounded provider execution, tooling and the optional private HTTP adapter; SQLite driver for the current prototype only | Score changes, rule judgment, visibility decisions, or direct model writes |
| SQLite | Canonical typed event rows, projections where needed, stable input IDs and delivery IDs, committed outbox and acknowledgment state | Gameplay authority |
| Jinja | Optional private test UI: character picker, transcript, scene recap and test session controls rendered from Lua-approved state | A second state store, client-side score logic, or access to hidden memories |
| Scene AI | Proposes bounded public beats, pace changes and scene hooks. Production triggering should be scene start or a meaningful turning point, not needless calls on every message | Personal decisions, another persona's private facts, memory or score writes |
| Character AI | Speaks as one persona from allowed context and may propose one explicit action, such as a response to an invitation | Other personas' private facts, committing outcomes or sending messages itself |

The two AI modules use separate prompts and contracts but share one local inference service and one serial queue. Keep deterministic fixture providers first. Put a bounded deadline on every provider call; invalid, timed-out or unavailable results use a deterministic role-level fallback. The receiver of an invitation decides separately. Personality types and anime influences are authoring cues, not diagnoses or enforced character behavior.

## Persistence implementation

Lua is the only storage owner in the target design: use a pinned Lua 5.4-compatible SQLite binding behind the existing store interface, with bound parameters and a single writer. Python calls Lua for typed commands and approved views; it does not write game state directly. Keep the currently tested Python sqlite3 bridge until a disposable local test passes on a copy: verify that the Lua binding can replay an existing typed fixture and preserve transaction rollback, deduplication, and outbox delivery IDs across restart. Do not require a second database, change the schema for the driver swap, or add Go without a concrete need. This is separate from the next SEM32 gate.

## Turn and SEM32 boundary

1. Python gives Lua a typed ingress event with stable input ID, actor, channel, target and scene revision; Lua validates it and skips duplicates.
2. Scene AI sees only public scene facts and proposes a beat. Lua parses and validates it, keeping the decision and its canonical content inside trusted state.
3. Lua encodes the accepted, role-filtered semantic payload with an explicitly pinned SEM32 profile and an application envelope containing schema version, event ID, revision, kind and visibility. Do not invent W32/R32/N32 code assignments or hash arbitrary IDs into a codebook. Keep application metadata outside the packed payload where the selected profile does not define a representation.
4. Character AI receives only the addressed persona, the permitted beat, their allowed observations and memories, and the bounded current exchange. Lua verifies any proposal against current revision, consent and allowed actions; prose cannot persist facts, adjust a score, cross channel boundaries or grant permission.
5. The Lua store commits the accepted typed events and stable-ID outbox in one SQLite transaction (the fixture currently delegates the database call to Python). Lua updates in-memory state only after commit. Replay and retry carry the same delivery ID; the recipient adapter can dedupe. Do not claim exactly-once delivery on real XMPP from the local fixture.

Treat SEM32 as the Scene-to-Character *application interchange*, not free-form model prompt text. If a provider needs model-facing text, use a separately versioned SEM-T projection at the provider boundary and validate its response before converting it back. The playable fixture still defaults to typed Lua structures. One opt-in local integration test exercises a single public quiet-tone cue in a real local Scene-to-Character turn through the pinned external draft codec. The decoded cue reaches only the addressed Character, private text stays out of the packed envelope, and retry after SQLite reopen makes no second provider call. The test does not enable these semantics by default or prove a live deployment.

## External building blocks to adopt

A compatible upstream codec was reviewed at a pinned revision for local integration. The pin and any private implementation details stay outside this public repository. These are candidate reuse boundaries, not copied components.

| Building block | Upstream interface | SceneSim adoption |
|---|---|---|
| Versioned semantic tables and façade | Validated structural AST and semantic-engine interfaces | Start with beat, invitation, acceptance/decline and speaker reference. Preserve exact actor/event provenance and keep unsupported cases outside the codec. |
| Draft SEM32 codec and golden cases | A versioned codec/profile interface supplied by the approved upstream dependency | Prefer the existing validated implementation and profile/codebooks when dependency and sharing review allow; isolate it behind the SceneSim adapter. Do not invent a competing packed format. Round-trip against the same pinned profile and reject mismatched profiles and unknown codes. |
| Semantic model output/projection | Versioned model-projection and privacy-policy interfaces | Reuse size/reference limits, optional proposal parsing and locked-data rules. Do not import upstream command vocabulary or claim every SceneSim event has an existing mapping. |
| Recipient-private prompt boundary | Allowlisted context projection and prompt interfaces | Reuse the allowlist approach, bounded context and raw-marker negative tests; persona-specific authorized memory only. Maintain separate Scene/Character projections. |
| Provider contract with deterministic fallback | Bounded provider interface, deterministic fixtures and trusted finalization | Reuse fake/null provider patterns, bounded local calls, error containment, and trusted finalization. Map upstream result fields into SceneSim types; runtime does not depend on an upstream service. |
| Trusted transport boundary | Authenticated actor, DM/room routing and adapter interfaces | Reuse authenticated actor identity, DM versus room separation and fixture patterns. Keep SceneSim accounts and Prosody instance entirely separate and private. |
| Operational test discipline | pinned upstream fixtures, private-projection and fail-closed regression patterns | Add synthetic fixtures with two original personas, one shared room, explicit consent decisions, stale IDs/revisions, raw-marker isolation, restart and retry tests. Never transfer real chats or holdout data. |

Before importing upstream source into this repository, verify dependency and license scope and agree on an approved code-sharing method. Reuse concepts, test shapes and public interfaces first. No upstream source is vendored here.

## Verified offline baseline

- Run the café demo from the repository with Lua 5.4 and Python 3. It uses deterministic Scene and Character providers, not a local model. New SQLite sessions are owner-only; older files were not migrated. The Lua demo can reopen a session without losing state.
- The opt-in SEM32 test runs one public quiet-tone cue through an externally supplied pinned codec. The Character gets the cue but no other persona's private text. Replaying a committed input after restart does not call either provider again. The default CLI does not require an external codec checkout.
- The room view reads at most 50 shared turns, with room membership of both input and outbox records checked before any text is returned. It never includes DMs or memory. An offline XMPP formatter separately tests DM/room routing, XML quoting, and stable retry IDs against reserved .invalid addresses. It is not connected to a client and does not acknowledge delivery.

## Acceptance order for the next platform

1. **Inference:** Select one exact, compatible CPU model and inference build as a separate task. Keep Scene and Character as two logical roles, initially sharing one serial inference process. Run synthetic scenarios only, measure cold start and both roles' turn latency, check malformed/late results fall back cleanly, and verify only approved fields reach the provider. Keep canonical state outside the model. The current fake child timeout is not a real-model latency result.
2. **Private transport:** Define one trusted local ingress sender and one reserved test room before introducing a client. Match DMs and room messages to separate allowlists, reject closed or unowned routes, preserve typed IDs and distinguish local queueing, socket transmission and observed delivery. A replay test may prove deduplication under controlled conditions; it cannot promise exactly-once real delivery.
3. **Deployment:** After isolated testing, plan a dedicated private VM, separate Prosody and storage, and explicit private DNS/network changes. Select deployment settings only after measuring the target host headroom. No VM, DNS, HTTP, live XMPP, or model is deployed for SceneSim. Keep unrelated production systems outside this service's runtime dependency chain.
