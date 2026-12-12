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

Treat SEM32 as the Scene-to-Character *application interchange*, not free-form model prompt text. The provider boundary uses a separate `SCENESIM-PROMPT/1` text envelope. A model returns plain one-line content; Lua owns role, version, turn and recipient when it validates and wraps that content in a trusted typed proposal. The fixed llama.cpp adapter wraps the bounded prompt in a ChatML conversation for instruction-tuned candidates and constrains completion to a single line. Lua rejects empty or multi-line output, placeholders, copied prompt instructions and observed prompt echoes before making a trusted proposal. This is a SceneSim-specific prompt contract, not DCBM SEM-T or packed SEM32. The playable fixture still defaults to deterministic typed Lua structures. The offline integration fixtures exercise one public quiet-tone cue through the pinned DCBM draft codec/profile vendored under `vendor/dcbm`. The decoded cue reaches only the addressed Character, private text stays out of the packed envelope, and retry after SQLite reopen makes no second provider call. This proves one mapped cue only; it does not establish a final SEM32 standard, broader event compatibility, or live deployment.

## External building blocks to adopt

A narrowly scoped semantic dependency closure and DCBM's bounded `ModelProvider` contract are vendored at `vendor/dcbm` under explicit project-owner approval; their pin and included scope are recorded in the vendor provenance note. A read-only comparison against DCBM main at `604c06234ad26a32feddf0ed48637cb6eecc2a43` found the selected SEM32, provider-contract, queue, and Prosody adapter files unchanged from the current `83cb6b40004cb699c48584fa048990652e5c140d` snapshot. The newer model-serving contract is reviewed as a candidate, but it is not yet a SceneSim runtime dependency.

| Building block | Upstream interface | SceneSim adoption |
|---|---|---|
| Versioned semantic tables and façade | Validated structural AST and semantic-engine interfaces | Start with beat, invitation, acceptance/decline and speaker reference. Preserve exact actor/event provenance and keep unsupported cases outside the codec. |
| Draft SEM32 codec and golden cases | The pinned versioned codec/profile snapshot in `vendor/dcbm` | Use it behind the SceneSim adapter. Do not invent a competing packed format. Round-trip against the same pinned profile and reject mismatched profiles and unknown codes. |
| Semantic model output/projection | Versioned model-projection and privacy-policy interfaces | Reuse size/reference limits, optional proposal parsing and locked-data rules. Do not import upstream command vocabulary or claim every SceneSim event has an existing mapping. |
| Recipient-private prompt boundary | Allowlisted context projection and prompt interfaces | Reuse the allowlist approach, bounded context and raw-marker negative tests; persona-specific authorized memory only. Maintain separate Scene/Character projections. |
| Provider contract with deterministic fallback | Bounded DCBM Lua `ModelProvider` contract and model-serving contract | SceneSim adapts the provider contract to the two roles with recipient-specific allowlisted prompts, bounded calls, error containment and trusted finalization. The CLI can opt into a loopback-only Lua↔Python bridge that uses a fixed length-framed record; Python uses standard JSON only for the external llama.cpp `/completion` interface. The full path is tested against synthetic loopback HTTP services. A disposable test with DCBM's pinned image and Qwen artifact loaded successfully on the FX host but returned a prompt echo rejected by SceneSim's strict proposal validator; this model is not accepted for gameplay. |
| Serial provider scheduling | DCBM bounded FIFO admission and one-active-request pattern | SceneSim uses `typed/inference_queue.lua` to keep synchronous Scene and Character calls on one bounded FIFO path. Queue capacity, FIFO order, active-slot exclusion and release after failure are fixture-tested; async model backpressure is still unproven. |
| XMPP ingress/outbox fixture | DCBM-authenticated DM/MUC boundary and separate outbound routing pattern | Synthetic in-process tests exercise SQLite outbox, dedupe and private-room projection. An optional disposable Prosody/nbxmpp smoke test now exercises an actual Mina DM and room message through the Lua ingress and checks private-marker exclusion. It does not prove a durable outbox send, retry acknowledgment, reconnect, both persona DMs, Gajim or production reachability. |
| Trusted transport boundary | Authenticated actor, DM/room routing and adapter interfaces | Reuse authenticated actor identity, DM versus room separation and fixture patterns. Keep SceneSim accounts and Prosody instance entirely separate and private. |
| Operational test discipline | pinned upstream fixtures, private-projection and fail-closed regression patterns | Add synthetic fixtures with two original personas, one shared room, explicit consent decisions, stale IDs/revisions, raw-marker isolation, restart and retry tests. Never transfer real chats or holdout data. |

Before adding further upstream modules, verify that each module is needed, preserve its provenance, and add focused compatibility tests. Do not copy domain-specific business rules or source that the SceneSim dependency closure does not require.

## DCBM reuse strategy

DCBM is the reference implementation for accelerating SceneSim. Before implementing a subsystem from scratch, inspect its corresponding Lua modules, provider interfaces, SEM32 codec/profile, and XMPP boundary. Record the reviewed DCBM revision and the exact source interfaces in a private engineering checkpoint; the public repository records only the reusable contract and compatibility result. Treat this as a deliberate source-review and adaptation workflow, not a blanket claim of compatibility.

For each candidate building block:

1. Compare its public interface and behavior against the SceneSim contract in the table above.
2. Reuse an existing implementation when licensing/sharing approval and the interface fit allow it; otherwise write a thin adapter around the compatible interface or keep a separately tested SceneSim implementation.
3. Keep trusted Lua state transitions, character privacy projections, and SceneSim-specific events in SceneSim. Do not copy DCBM domain rules or import its live settings, accounts, credentials, transcripts or infrastructure.
4. Add a compatibility test using synthetic fixtures. For SEM32, use the same validated profile and code tables, round-trip mapped public events, reject unknown or stale data, and fail closed for unmapped simulation-specific event types. Do not describe a new event as DCBM-compatible until that test passes.
5. Pin the reviewed upstream revision in private operator/development notes. Do not expose private paths, host information or source locations in this public repository.

The first reuse targets are SEM32 tables/codec and validation, provider result/fallback boundaries, recipient-specific prompt projections, and XMPP ingress/outbox routing. Reuse must save work while preserving the explicit two-role design, one serial inference queue, and Lua ownership of trusted state.

## FX VM and private deployment target

The target runtime is a dedicated FX QEMU/KVM virtual machine for SceneSim, modeled on the isolation used by the CC project. It is a later deployment target, not part of this offline fixture. The intended guest sizing is 4 vCPU, 8 GiB RAM and a 40 GiB thin-provisioned disk, subject to a host-capacity check before creation. Keep it separate from existing FX services and from DCBM.

The guest will run its own independent, non-federated Prosody service, its own persona JIDs and the local SceneSim runtime/provider. Gajim is the first planned client. No DCBM Dev chat or existing XMPP environment is a test target. Do not share accounts, credentials, rooms, databases or service state across projects.

The intended placement is a private FX production network; the exact network, link and naming details are kept in private operator documentation. The previously noted attachment was not present in the latest read-only host link check. Guest/client reachability and the network attachment remain unverified. Confirm the approved address source, routing, DNS, firewall policy, client path and host-to-guest management path before relying on a network design. A direct guest attachment and the CC project's isolated NAT pattern have different reachability and management properties; the CC network configuration is not transferable as-is.

Deployment gate: first pass offline fixtures and local model/provider evaluation; then verify the private guest network and client path; create the isolated VM and independent Prosody only after libvirt inventory, capacity and change review; finally verify Gajim login, private DM/room routing, restart and backup/restore. This repository does not provision the VM or change FX networking, DNS, DHCP, firewall, accounts, certificates or existing services. No VM or persistent service is claimed until these checks are completed and recorded by the operator.

## Verified offline baseline

- Run the café demo from the repository with Lua 5.4 and Python 3. It uses deterministic Scene and Character providers, not a local model. New SQLite sessions are owner-only; older files were not migrated. The Lua demo can reopen a session without losing state.
- The SEM32 tests run one public quiet-tone cue through the pinned vendored codec/profile. The Character gets the cue but no other persona's private text. Replaying a committed input after restart does not call either provider again. No external checkout is required.
- The DCBM provider-adapter fixture runs Scene then Character through the bounded provider contract and checks recipient-private prompts. A second CLI integration fixture exercises Lua → DCBM adapter → loopback framed bridge → Python HTTP/JSON adapter → fake llama.cpp endpoint, including Scene-before-Character serial order, both personas, timeout/error fallback, SQLite reopen, and diagnostic containment. The offline bridge fixture uses synthetic responses; the separate pinned real-model trial is documented as rejected for the current prompt contract.
- The normalized XMPP ingress fixture routes synthetic DM and room messages through the Lua engine and SQLite outbox, rejects a spoofed sender, ignores duplicate stanza IDs after reopen, and keeps DM markers out of room output. The optional `tests/prosody` smoke uses an actual loopback socket, disposable Prosody and nbxmpp to exercise a Mina DM and room response. Its store is in-memory and its transport sender does not consume/acknowledge the SQLite outbox.
- The room view reads at most 50 shared turns, with room membership of both input and outbox records checked before any text is returned. It never includes DMs or memory. The offline XMPP formatter tests DM/room routing, XML quoting, and stable retry IDs against reserved .invalid addresses; the real-protocol smoke does not prove reconnect, duplicate delivery, Gajim or end-to-end acknowledgment.

## Acceptance order for the next platform

1. **Local inference:** Evaluate candidate models through the one-line plain-content contract, Lua-owned proposal envelope and privacy checks. Qwen3.5 base produced prompt echoes; Qwen2.5 Instruct passed transport but produced weak replies (name repetition, an unjustified refusal and repetitive scene prose). Neither is accepted for gameplay. Keep deterministic fixtures as the supported path; improve prompt quality or compare another pinned CPU candidate before measuring fit inside the target guest.
2. **Durable XMPP integration:** Connect the existing trusted ingress and SQLite outbox to a disposable Prosody instance. Test DM to Mina and Ren, room messages, duplicate/reconnect behavior, single response per input, restart/replay, outbox retry and observed acknowledgment. Preserve the difference between local commit, socket write and recipient acknowledgment; do not claim exactly-once delivery.
3. **FX VM and private-network deployment:** After offline, provider and transport gates, repeat a read-only libvirt/domain/storage/network inventory, capacity-check the dedicated 4-vCPU/8-GiB/40-GiB guest, and agree the private network plus host/client management path. Deploy a separate non-federated Prosody and SceneSim runtime only after those checks; test first with Gajim and synthetic accounts. Keep concrete topology and operator details private. No SceneSim VM or persistent service is deployed by this repository change.
