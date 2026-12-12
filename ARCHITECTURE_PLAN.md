# SceneSim architecture and delivery plan

Status: architecture review update, 2026-12-12. This plan records verified SceneSim/DCBM/CC building blocks, a current read-only FX preflight and sequenced implementation and deployment tasks. Public notes omit local checkout paths, internal network identifiers, credentials and operator runbooks; exact production-segment values are in a private engineering checkpoint. The candidate private host attachment is visible, but all bounded system-libvirt inventory calls time out, so guest occupancy, pool policy and usable VM capacity remain unverified. The owner explicitly approved scoped DCBM source reuse; retain source provenance and keep project-specific rules in SceneSim.

## Decision summary

- Keep SceneSim a single-user character simulation with exactly two logical roles: Scene proposes bounded public beats; Character generates one persona's dialogue and optional proposed actions.
- Lua owns canonical state, trusted event validation, turn scheduling, moods, directional relationship state, per-character knowledge and privacy projection. Model output is untrusted. Dialogue is never state authority; invitations are not commitments.
- Keep one local model service behind a single serial queue. Start and test with deterministic providers; select and benchmark a concrete CPU model before installation or deployment.
- Keep typed Lua event tables and SQLite as the durable event/replay store. The existing Python SQLite bridge is a prototype adapter; a Lua SQLite binding is a later migration only after store-contract parity and rollback/reopen evidence.
- Treat SEM32 as a versioned Scene-to-Character interchange boundary, not the in-memory state model or prompt text. The reviewed codec/profile is draft/versioned. Reuse only mapped semantics and fail closed for unmapped simulation-specific events.
- Target a dedicated FX QEMU/KVM guest (4 vCPU, 8 GiB RAM, 40 GiB thin disk) on a private production network, with its own non-federated Prosody service, separate persona JIDs and Gajim as the first client. This is a target, not a deployed system.
- Evaluated two public CPU-only model candidates in disposable host containers. DCBM's pinned Qwen3.5-0.8B-Base artifact loaded, but is a pre-trained base model and failed the proposal contract. Qwen2.5-0.5B-Instruct Q4_K_M (GGUF revision `9217f5db79a29953eb74d5343926648285ec7e67`, SHA-256 `74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db`) loaded and passed through the real Lua/bridge/HTTP path with a one-line plain-content contract, but its character replies were unsuitable (Mina repeated her name; Ren refused a harmless sketch question) and its scene prose repeated generic chatter. It is not accepted for gameplay. Deterministic fixtures remain the playable path; the target VM has not been tested.
- The owner of both projects explicitly approved copying and publishing DCBM source in SceneSim on 2026-12-12. Reuse scoped Lua modules when their contracts fit; retain upstream revision/path provenance and compatibility tests. Do not import DCBM business rules, live accounts, chats, credentials, or infrastructure settings.

```mermaid
flowchart LR
  Input[Validated input] --> Lua[Lua engine and trusted state]
  Lua --> Scene[Scene role: public beat proposal]
  Scene -->|validated, versioned SEM32 event| Lua
  Lua -->|recipient-filtered projection| Character[Character role: dialogue and proposed action]
  Character -->|untrusted proposal| Lua
  Lua --> Store[(SQLite event log and outbox)]
  Store --> Adapter[Disposable Prosody adapter: tested]
  Lua --> Queue[One serial local inference queue]
  Queue --> Scene
  Queue --> Character
  Adapter -. planned on dedicated guest .-> VM[FX QEMU/KVM on private network]
```

## Repository building-block inventory

| Source area | Candidate building block | SceneSim decision | Evidence and limits |
|---|---|---|---|
| SceneSim fixture | Typed Lua engine, deterministic Scene/Character fixtures, SQLite event/outbox bridge, restart/replay, privacy projections, fixed subprocess deadline | Keep as the baseline and replace each fixture seam behind its current contract | Twelve offline Lua/Python suites pass, including Python SQLite outbox migration coverage. Optional disposable Prosody/nbxmpp coverage now uses Lua DBI with the shared SQLite schema, survives a real Prosody process restart with a pending DM outbox row, sends stable-ID Mina and Ren DMs plus room egress, and verifies persisted router-handoff flags. No model is accepted for gameplay and no persistent transport is deployed. |
| DCBM semantic layer | Canonical structured semantic AST, validators, semantic projection and model-safe field limits | Adapt the structural validation and allowlist patterns. Keep SceneSim state and simulation-specific event types in SceneSim. | DCBM's own architecture separates in-process tables from packed interchange and distinguishes authoritative, derived and optional values. No complete SceneSim schema mapping is established. |
| DCBM SEM32 layer | Versioned `SemanticAST`, validator, profile, logical packet, codecs, lexicon code tables and golden cases | Keep the reviewed closure under `vendor/dcbm`; map only verified public scene cues and reject unknown codes/profile mismatches. | Snapshot pin `83cb6b40004cb699c48584fa048990652e5c140d`; packed beat and Scene-to-Character turn pass. This proves one `concept-quiet-tone` cue only. Invitations, actions, relationship changes and other events remain unmapped; the profile is draft, not a frozen standard. |
| DCBM provider and model service | [`ModelProvider.lua`](https://github.com/wolframIII/DCBM/blob/f41d75334558d0b63bdffd8943c8ae6fc9c3c836/Merchant/lua/ai/ModelProvider.lua), [`LlamaCppProvider.lua`](https://github.com/wolframIII/DCBM/blob/f41d75334558d0b63bdffd8943c8ae6fc9c3c836/Merchant/lua/ai/LlamaCppProvider.lua), bounded [`HttpClient.lua`](https://github.com/wolframIII/DCBM/blob/f41d75334558d0b63bdffd8943c8ae6fc9c3c836/Merchant/lua/ai/HttpClient.lua), `ModelRegistry.lua`, and [`service-contract.yml`](https://github.com/wolframIII/DCBM/blob/f41d75334558d0b63bdffd8943c8ae6fc9c3c836/deploy/ai/service-contract.yml) | Reuse the bounded provider contract, fixed loopback adapter and pinned llama.cpp invocation profile. Keep model serialization at the external HTTP boundary; canonical Lua state remains typed. | DCBM's Qwen3.5-0.8B-Base artifact hash matched, but the base model emitted prompt echoes and failed proposal validation. A second official Qwen2.5-0.5B-Instruct GGUF candidate was pinned and hash-checked, loaded in a disposable CPU container and exercised through the actual Lua CLI, bridge and HTTP adapter. Plain one-line completion removed schema echoes, but a synthetic two-DM run showed weak roleplay (name repetition and refusal of a harmless request); generic scene prose also repeated. Neither model is accepted for gameplay or qualified inside the target VM. |
| DCBM runtime scheduling | Bounded FIFO `QueueManager` plus one-active-request supervisor/orchestration pattern | Adapt bounded FIFO admission and one active provider slot. Keep SceneSim turn ordering and role scheduling in Lua; do not reuse DCBM packet containers, command-to-worker routing or commerce lifecycle. | Read-only review of [`QueueManager.lua`](https://github.com/wolframIII/DCBM/blob/83cb6b40004cb699c48584fa048990652e5c140d/Merchant/lua/runtime/QueueManager.lua) shows it expects packet containers and adds admin/user worker routes. The generic queue idea transfers; the module contract does not. The synchronous fixture now uses a SceneSim-owned serial queue; async backpressure remains unproven. |
| DCBM Character privacy/memory | Recipient-specific context selection, bounded prompt projection, private-marker regression tests | Adapt the allowlist approach to per-persona knowledge and current DM. Preserve a separate public Scene view and prohibit private memory in room state. | SceneSim synthetic cross-persona DM/room fixtures test privacy. DCBM memory semantics and merchant-owned facts are domain-specific and are not portable as state rules. |
| DCBM Character context/planning | [`Character.Context`](https://github.com/wolframIII/DCBM/blob/f41d75334558d0b63bdffd8943c8ae6fc9c3c836/Merchant/lua/character/Context.lua), [`Character.Mind`](https://github.com/wolframIII/DCBM/blob/f41d75334558d0b63bdffd8943c8ae6fc9c3c836/Merchant/lua/character/Mind.lua), [`ResponsePlan`](https://github.com/wolframIII/DCBM/blob/f41d75334558d0b63bdffd8943c8ae6fc9c3c836/Merchant/lua/character/ResponsePlan.lua), and projection/character specs | Adapt the locked-truth plus bounded-style-context pattern, and allow only optional model additions grounded in approved references. Keep the SceneSim reply/action contract and private memories separate; do not copy Merchant purchase or semantic rules. | Current DCBM main adds Character context/mind and response-plan changes with tests that omit raw identity/free text and preserve a required Plain baseline. Merchant semantic and purchase rules do not map directly; port only invariants through synthetic SceneSim tests. |
| DCBM Prosody/XMPP | [`mod_merchant_dm.lua`](https://github.com/wolframIII/DCBM/blob/83cb6b40004cb699c48584fa048990652e5c140d/Merchant/lua/adapters/prosody/mod_merchant_dm.lua), [`mod_merchant_muc.lua`](https://github.com/wolframIII/DCBM/blob/83cb6b40004cb699c48584fa048990652e5c140d/Merchant/lua/adapters/prosody/mod_merchant_muc.lua), and [`xmpp_steward_spec.lua`](https://github.com/wolframIII/DCBM/blob/83cb6b40004cb699c48584fa048990652e5c140d/spec/xmpp_steward_spec.lua) | Adapt separate DM/MUC hooks, authenticated actor mapping and retry/test patterns. For MUC, use the server-provided occupant bare JID, never trust the room nickname as identity. Keep SceneSim route allowlists and state ownership local. | Synthetic ingress tests prove SQLite routing/dedupe/privacy. The disposable Prosody/nbxmpp smoke uses a Lua DBI store over the shared event/outbox schema, restarts Prosody with a committed unacknowledged DM, then observes the recovered stable-ID Mina DM, a Ren DM and room egress at the client. The persisted acknowledgment records handoff to Prosody's internal router; it is not an XMPP stream or human receipt acknowledgment. Gajim and production reachability remain unproven. Never use DCBM Dev chat or an existing XMPP service. |
| CC VM lifecycle | CC committed baseline at `8d996c0a3f4a937f23c50fa5bcf327f3543281c7`: staged host preflight, pinned guest image, declarative cloud-init/config, CLI-based system-libvirt lifecycle, dedicated NAT network, bootstrap, verification and recovery scaffolding | Reuse the preflight/deploy/verify/rollback workflow and least-privilege separation. Design a SceneSim-owned guest definition and access method; do not copy CC network XML, host shim, credentials, identities or service configuration. | The CC network is an architectural example, not proof for SceneSim's target segment. A direct guest attachment and a NAT network have different client and host-management paths; the operator must choose and verify one before guest creation. |

### DCBM source freshness

The vendored dependency pin remains `83cb6b40004cb699c48584fa048990652e5c140d`. A read-only GitHub comparison to DCBM main at `f41d75334558d0b63bdffd8943c8ae6fc9c3c836` found 12 commits beyond the pin. The selected vendored SEM32 codec/profile, `ModelProvider`, `LlamaCppProvider`, HTTP client, `QueueManager`, DM/MUC adapter modules and the model service contract are unchanged. The later changes include `Character.Context`, `Character.Mind`, `ResponsePlan`, `Translate`, a purchase-plan validator, and character-quality/projection tests. The context/response-plan separation is a useful design reference for locked truth and optional model additions; its Merchant purchase semantics are not portable. Keep the existing pin until a focused dependency review calls for a newer version. The DCBM owner approved this scoped source reuse; preserve attribution and the approved scope.

### Compatibility ledger

The DCBM source inventory is a planning snapshot, not a guarantee of current upstream state. Its source pin and inclusion scope are recorded in [the vendor provenance note](vendor/dcbm/README.md); the public compatibility claims below are deliberately limited.

| Boundary | Current status | Next proof required |
|---|---|---|
| Public scene beat through DCBM SEM32 profile/codec | Vendored current reviewed snapshot; golden packed beat and Scene-to-Character fixture turn pass by default | Keep the vendor pin updated through review; expand only after checking each event mapping. Extend stale/duplicate and unknown-code coverage when a new event type is introduced. |
| Scene-to-Character recipient projection | Fixture protects the addressed Character projection and excludes another persona's private marker | Add versioned envelope provenance and assert exact provider payloads on every role as the schema evolves. |
| DCBM SemanticAST/SceneSim event mapping | Partial conceptual alignment only | Create a mapping table for each event kind, trusted owner, visibility, profile representation and unsupported behavior. No mapping means fail closed. |
| DCBM provider interface/SceneSim provider | Bounded `ModelProvider.lua` contract vendored. The Lua CLI routes SceneSim's validated role projections through a fixed local length-framed bridge to the Python `/completion` adapter. Fake loopback fixtures exercise both roles/personas, failure fallback, serial ordering, privacy and SQLite reopen. | DCBM's base-model candidate failed with prompt echoes. The Qwen2.5 instruct candidate passed the real Lua-to-local-model mechanics using a SceneSim prompt and one-line text completion, but its observed replies were low quality: Mina repeated her name, Ren refused a harmless sketch request, and Scene produced repetitive generic chatter. The adapter keeps model-authored text separate from Lua's trusted role/version/turn/recipient proposal envelope; punctuation stop sequences and bounded one-line validation are covered offline. Keep deterministic fixtures as the supported path. Improve prompt/content evaluation or test another pinned CPU candidate before accepting a model; do not relax privacy or state validation. |
| DCBM queue/SceneSim scheduler | SceneSim-owned bounded FIFO in `typed/inference_queue.lua`; DCBM queue module not copied | The fixture verifies FIFO, capacity, one active lease and completion cleanup; provider-adapter fixtures verify Scene-before-Character and slot release after failure. Calls are still synchronous fixtures; real provider backpressure, timeout and concurrent ingress require local-runtime tests. |
| DCBM XMPP/SceneSim transport | SQLite-backed Lua DBI store inside disposable Prosody; stable-ID outbox dispatch; restart recovery of an unacknowledged DM; nbxmpp observes Mina DM, Ren DM and room reply | Next add recipient-side duplicate-ID behavior and an explicit XMPP stream-management acknowledgment test; then test with Gajim. Treat local commit, Prosody router handoff, stream acknowledgment and client observation as separate states. |
| CC VM lifecycle/SceneSim deployment | Process pattern reviewed against committed CC baseline; no CC runtime files copied | Use CC's staged preflight, declarative configuration, CLI lifecycle and recovery gates. Define and verify a SceneSim-specific network and host-management path; retain CC's topology and credentials in CC. |

## FX infrastructure assessment

This is a sanitized, read-only point-in-time preflight compared with the committed CC deployment workflow. The KVM device is present and the current host-wide CPU, memory and image-filesystem snapshots show potential headroom; these are not reserved resources and do not prove libvirt pool capacity. The read-only system-libvirt domain, storage-pool and virtual-network commands each exceeded a six-second timeout. Do not infer that the host has no guests or free capacity: guest occupancy, pool policy and workload headroom remain unverified for provisioning.

The current host link inventory shows the candidate private attachment again, but an interface's presence does not prove a guest NIC, client route or management path. No DNS/DHCP query, address allocation, packet probe, guest connection or client test was made. Thus the exact private network path, guest address/name, routing, firewall policy, client reachability and host-to-guest administration path remain unverified.

The CC repository contributes a useful staged process: inspect the host first, render guest configuration from a project-owned template, pin and validate the guest image, use the system-libvirt CLI, verify startup and guest identity, and retain rollback/recovery evidence. Its dedicated outbound-only NAT network and host access arrangement are CC-specific. Because SceneSim needs a Gajim client path into the private segment, the current leading candidate is direct guest attachment (libvirt macvtap); keep it provisional until the FX/network owner confirms it. Libvirt documents that macvtap does not provide direct host-to-guest communication over that same attachment, so validate an explicit management path such as a guest-agent/serial workflow or a separate host-only interface before provisioning ([libvirt macvtap guidance](https://wiki.libvirt.org/TroubleshootMacvtapHostFail.html)). Keep the chosen addresses, names, link, routes, firewall changes and operator commands in the private infrastructure change record.

Proposed guest boundary:

- Dedicated QEMU/KVM guest for SceneSim; 4 vCPU, 8 GiB RAM and a 40 GiB thin-provisioned disk, subject to fresh capacity and occupancy review.
- Independent, non-federated Prosody instance; distinct service name, accounts, persona JIDs and private room. No shared identity, database, process, port or configuration with DCBM or existing FX services.
- One CPU local inference service shared by Scene and Character through a serial queue. DCBM's current candidate service profile requests 3 CPU cores and 6 GiB; measure it inside the 4-vCPU/8-GiB target rather than assuming that profile fits alongside the guest OS, Prosody and SceneSim.
- Gajim first for manual testing. Confirm client-to-guest path and TLS/name handling before enabling user data.
- Private operator runbook for creation, rollback, secrets, certificates, backups and recovery. Public repository contains only sanitized desired-state interfaces and task gates.

No VM, DNS, DHCP, route, firewall, account, credential, package installation or existing-service change was made during this assessment.

## Dedicated FX VM and private deployment work breakdown

The requested deployment destination is a dedicated VM on the private FX production segment. Exact segment, host, link, address, DNS and firewall values belong in the private FX change record and operator runbook, not this public repository. The intended guest remains 4 vCPU, 8 GiB RAM and 40 GiB thin disk. Create it from a SceneSim-owned declarative definition using the CC project's staged preflight / provision / verify / recover pattern; do not copy CC's network XML, host shim, account setup, credentials or runtime configuration.

| Work package | Concrete tasks | Acceptance evidence / dependency |
|---|---|---|
| FX host readiness | Resolve the system-libvirt inventory timeout; inspect active guests, storage pools, host capacity, image path and access controls with read-only commands; confirm the target sizing | Timestamped inventory and capacity record. No guest creation while occupancy/capacity is unknown. |
| Private-segment path | Ask the FX/network owner to validate direct guest attachment as the leading option, confirm the Gajim client route, address/name/TLS plan and required firewall policy, and choose a separate host-management path for macvtap | Private reviewed change record plus a disposable guest test proving client reachability and host management. Do not infer guest/client reachability from a host-side neighbor. |
| VM desired state | Add a SceneSim-owned VM definition/template and idempotent create/destroy/inspect commands; pin guest image by digest; allocate 4 vCPU, 8 GiB and 40 GiB thin; set least-privilege operator account | Offline render/lint plus isolated disposable-VM test; inspect guest identity, disk allocation, boot, reboot and rollback before connecting services. |
| Independent messaging | Install/configure a dedicated non-federated Prosody inside the guest, distinct persona JIDs and room, TLS and private secrets; no shared DCBM/FX service state | Gajim DM to each persona, room round-trip, federation disabled, no access to DCBM/existing XMPP, restart and backup/restore evidence. |
| Local provider | Reuse DCBM's bounded provider contract and serving profile through SceneSim's loopback adapter; keep strict Lua proposal validation | The Qwen3.5 base candidate emitted prompt echoes and was rejected. Qwen2.5 Instruct passed through the real Lua and loopback adapter with plain one-line content but produced unsuitable character and scene prose. Synthetic provider fixtures cover strict role/version wrapping, privacy, serial order, failure fallback and replay. Next improve persona/content quality or test another pinned CPU candidate; confirm fit in the 8-GiB guest before accepting a model. |
| Release and recovery | Apply the reviewed private infrastructure change, verify firewall/DNS/TLS/client path, logging/retention, backup, restore, upgrades and rollback | Private operator evidence and successful Gajim acceptance. Public docs report only status and sanitized outcome. |

This work breakdown describes the destination and delivery sequence; it is not evidence that the VM, private-segment path, Prosody service or model is deployed. The current libvirt timeout blocks a safe provisioning run. Continue with local adapter and guest-definition preparation while gathering read-only evidence; do not work around the daemon state by restarting or reconfiguring existing FX services.

## Sequenced implementation and deployment tasks

### Gate 0 — refresh source and authority map

1. Compare DCBM main `f41d75334558d0b63bdffd8943c8ae6fc9c3c836` with the vendored pin `83cb6b40004cb699c48584fa048990652e5c140d`. Twelve later commits did not change the selected SEM32/provider/queue/XMPP modules or model-service contract. They add useful Character context/response-plan and quality-test references; review these before adapting another subsystem.
2. Keep the 59-module SEM32/provider dependency closure and its provenance in `vendor/dcbm/README.md`. The owner approved this source reuse; the SceneSim event model, privacy policy, turn scheduling and transport state remain project-owned.
3. Reuse DCBM's bounded provider contract and exact llama.cpp request profile as the adapter baseline. The fake full path runs from the CLI; the first real model loaded but its prose-role mismatch failed Lua validation. Define a versioned SceneSim prompt/output projection, test it synthetically, then repeat the real full-turn trial. Preserve privacy, prompt limits, serial order and fallback.
4. Use the committed CC baseline as a process reference only: host preflight, declarative guest inputs, pinned image, CLI-managed lifecycle, explicit verification and rollback/recovery. Do not copy CC's host/network/identity configuration.

**Exit:** selected DCBM source provenance and owner approval are current, the CC process patterns are mapped, and no credentials, chats or private infrastructure configuration enter the public repo. This gate is complete for the reviewed modules; an explicit DCBM source refresh remains a reviewed change, not automatic drift.

### Gate 1 — semantic and provider integration

1. Maintain the SceneSim-owned event envelope: schema version, event ID, scene revision, event kind, actor/provenance and visibility. Keep transport/replay identity and trusted metadata outside packed SEM32 unless the selected profile explicitly defines them.
2. Add and maintain a mapping table for each event kind. The public `concept-quiet-tone` scene cue is mapped and tested; invitations, acceptance/decline, consent outcomes, speech, relationship changes, actions and private memories remain unsupported by SEM32 until each has an explicit mapping and trust policy.
3. Keep the golden packed round-trip, profile mismatch, stale/duplicate, unknown-code, exact recipient payload and privacy regressions in the offline suite.
4. Keep deterministic provider success/timeout/error/invalid results and fallback state-neutral. When the local service is introduced, preserve role-specific payload capture, raw-diagnostic containment and one serial request slot.

**Exit:** the mapping table and code agree, every unsupported event fails closed, Scene and Character payloads are privacy-tested, and all offline suites pass.

### Gate 2 — native SQLite store and recovery parity

1. Keep the Python SQLite bridge as the playable CLI baseline. The disposable Prosody fixture now has a Lua DBI store using the shared schema.
2. The DBI test now creates a database through the playable CLI, backs it up after close, opens the copy through Lua DBI, verifies both personas/room projection/deduplication and writes another stable-ID DM; a host check confirms the source rows remain unchanged. The same test proves old-schema migration, rollback, acknowledgment replay and quiesced DBI backup/restore. The separate Prosody test proves process restart recovery. Next reopen the DBI-updated copy through the Python bridge and verify the complete store contract in both directions; test backup/restore on that copy before considering a CLI-store switch.
3. Switch the playable CLI storage only if the selected Lua binding passes the full store contract and migration/recovery procedure. Do not maintain two production stores.

**Exit:** one canonical SQLite store with reproducible restart/recovery evidence and a tested rollback path.

### Gate 3 — local model feasibility

1. The DCBM service contract at `f41d75334558d0b63bdffd8943c8ae6fc9c3c836` pins llama.cpp image digest `a48c794aabc51dc5f9663c358b946b79d4cc02de67ab4d508c2c850fd0bc20f8` and the [GGUF artifact revision `e657f288c2916c3b9ce70ecebc1ee6d9285183f8` with SHA-256 `fb89581c3863314f6e6e1810f11b0bbb30a07315e7b1229a5c7db10fb0100ca6`](https://github.com/wolframIII/DCBM/blob/f41d75334558d0b63bdffd8943c8ae6fc9c3c836/deploy/ai/service-contract.yml). The exact file hash matched. HF metadata labels the quantized repository Apache-2.0; the official Qwen base repo also publishes Apache-2.0. The official image manifest is amd64. These metadata checks establish provenance/declared license evidence, not a legal review.
2. The exact image loaded on the FX host's AVX-only CPU with the service constrained to 3 CPUs/6 GiB, one slot and 4096 context. A real request through the Lua CLI took the bounded path, but the Scene output was a prompt echo and failed the proposal validator. This candidate is rejected for current gameplay prompts.
3. The local adapter uses bounded deterministic HTTP generation (`temperature=0`, `n_predict=32`, one-line grammar, punctuation stop markers, `cache_prompt=false`) with a Qwen-compatible ChatML wrapper. Models return plain text; Lua adds the trusted role/version/turn/recipient envelope. This avoids forcing model-authored schema labels. The candidate passed the transport/format path but failed the content-quality gate.
4. The SceneSim-specific `SCENESIM-PROMPT/1` prompt and trusted Lua proposal envelope are covered by synthetic tests for malformed/empty/multiline results, role and recipient correctness, privacy, serial order, timeout/error fallback and SQLite replay. Real CLI trial through the local model showed content-quality failures despite valid plain one-line transport. Retain strict state/privacy validation and compare prompts or candidates. The target VM, guest OS, Prosody and client were not part of the model test.

**Exit:** accepted latency/resource budget and a reliable fallback; no deployment relies on cloud or DL resources.

### Gate 4 — private transport acceptance

1. Define the SceneSim ingress identity, player identity, two persona identities, one reserved private room and allowed DM/room routes in private operator configuration.
2. Keep the passed `tests/prosody` smoke as a protocol gate: a disposable Prosody container on an internal-only Podman network, loopback-bound host port, synthetic accounts, and an nbxmpp client. The fixture has no production/existing-XMPP connection and requires a pre-cached image; it is optional rather than part of GitHub Actions.
3. The disposable Prosody adapter now consumes committed SQLite outbox rows. It proves an undelivered DM survives a real Prosody stop/start, and then delivers stable-ID Mina and Ren DMs and a room reply. Add recipient duplicate-ID behavior, XMPP stream-management acknowledgment and reconnect tests; preserve private recipient routing.
4. Repeat the accepted DM/room scenarios with Gajim after the service path is durable. Keep fixture/test identities and all service-specific values in private configuration.

**Exit:** real-client acceptance on isolated test infrastructure, with local commit, socket send, server acknowledgment and client receipt reported as separate outcomes.

### Gate 5 — FX private-network VM deployment

1. Resolve the current libvirt CLI timeout and collect read-only domain, storage-pool and network inventory. Repeat the CC-style preflight and confirm the 4-vCPU/8-GiB/40-GiB allocation against active guests, storage policy and workload headroom.
2. Obtain the private network-owner decision for the guest attachment and client path. Direct macvtap onto the private segment is the leading candidate because Gajim needs to reach the guest; validate it in an isolated VM and keep a SceneSim-owned NAT/host-only network as a management or fallback path only if its routing policy supports the client requirement. The candidate host attachment is visible in the latest check, but do not treat it as proof of guest or client reachability.
3. Prepare a SceneSim-specific guest image and declarative desired state, least-privilege operator access, private secrets/certificates, firewall/DNS/address requirements, monitoring, backups and recovery. Reuse CC's process pattern, not its addresses, network XML, host shim, credentials or identity roles.
4. After Gates 0–4, model fit, libvirt inventory and network decisions are accepted, provision the isolated guest and independent non-federated Prosody; connect Gajim with synthetic accounts first.
5. Verify boot/restart, backup/restore, logs/permissions, DM/room isolation, no federation, and no access to DCBM or existing services. Record live evidence privately.

**Exit:** operator confirms VM identity, guest/client reachability, service isolation, recovery and private-network controls. Until then report the service as not deployed.

## Open decisions and owners

| Decision / evidence | Owner | Needed before |
|---|---|---|
| Refresh cadence and maintainer for the pinned DCBM semantic source snapshot and selected provider closure | SceneSim maintainer | Any vendor update |
| Final SEM32 profile status and event mapping for invitations/consent/actions | SceneSim architecture owner | Any additional packed event kinds |
| Lua SQLite binding and migration/rollback selection | SceneSim storage owner | Replacing the bridge |
| A model/prompt contract that produces valid SceneSim proposals with acceptable latency | SceneSim runtime owner | Accepting any model for gameplay or VM integration |
| Exact GGUF artifact license/provenance and model-image approval | SceneSim runtime owner | Selecting or deploying inference |
| Fit of the DCBM 6-GiB/3-CPU model profile inside the 8-GiB/4-vCPU guest | SceneSim runtime and infrastructure owners | Selecting the guest/model configuration |
| System libvirt inventory and fresh resource preflight; resolve CLI timeout | Authorized FX operator | Gate 5 guest creation |
| Private network attachment, client address/name path and host-to-guest management route | FX/network owner | Gate 5 network configuration |
| Prosody host names, TLS, identities, private backup and retention | SceneSim operator | Gate 4/5 service configuration |

## Evidence and limits

- The playable CLI and offline test fixtures validate deterministic local behavior, typed persistence/replay, synthetic privacy boundaries, fixture delivery retries and a fake process deadline.
- The vendored SEM32 beat and full-turn tests pass by default against the reviewed DCBM source snapshot. They cover one mapped cue/profile and do not prove all DCBM mappings or standard-level compatibility.
- The optional `tests/prosody` smoke passed against disposable Prosody and actual nbxmpp stanzas. SQLite committed a pending Mina DM, the Prosody process stopped and restarted, then a later Ren DM drained the pending Mina and Ren outbox rows; the client observed both stable-ID DMs and a room reply. SQLite inspection confirmed persisted router-handoff flags. This does not prove XMPP stream-management acknowledgment, recipient-side dedupe, Gajim or production reachability.
- DCBM main at `f41d75334558d0b63bdffd8943c8ae6fc9c3c836` was compared with the vendor pin. The selected SEM32/provider/queue/XMPP modules and model service contract were unchanged; newer Character context/response-plan and quality-test changes were reviewed as candidate design references.
- The FX preflight is read-only and time-specific: KVM is present and host-wide CPU/memory/image-filesystem snapshots show potential headroom, but all three system-libvirt domain/pool/network queries exceeded the bounded timeout. The candidate private host attachment is visible again; guest occupancy, pool allocation, exact guest network placement and every client route remain unverified.
- The temporary model artifact, synthetic key, model-run SQLite sessions and disposable container were removed after the retest; no model service remains running. No guest VM, DNS/DHCP/firewall change, persistent Prosody service or production deployment was made.
