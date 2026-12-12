# SceneSim architecture and delivery plan

Status: planning baseline, 2026-12-12. This document turns the existing playable fixture and the reviewed DCBM/CC patterns into sequenced implementation and deployment work. It is not approval to provision or change FX infrastructure. Public notes omit local checkout paths, internal addresses, credentials and operator runbooks; record infrastructure operations in private notes. Approved DCBM source copies include their own revision provenance.

## Decision summary

- Keep SceneSim a single-user character simulation with exactly two logical roles: Scene proposes bounded public beats; Character generates one persona's dialogue and optional proposed actions.
- Lua owns canonical state, trusted event validation, turn scheduling, moods, directional relationship state, per-character knowledge and privacy projection. Model output is untrusted. Dialogue is never state authority; invitations are not commitments.
- Keep one local model service behind a single serial queue. Start and test with deterministic providers; select and benchmark a concrete CPU model before installation or deployment.
- Keep typed Lua event tables and SQLite as the durable event/replay store. The existing Python SQLite bridge is a prototype adapter; a Lua SQLite binding is a later migration only after store-contract parity and rollback/reopen evidence.
- Treat SEM32 as a versioned Scene-to-Character interchange boundary, not the in-memory state model or prompt text. The reviewed codec/profile is draft/versioned. Reuse only mapped semantics and fail closed for unmapped simulation-specific events.
- Target a dedicated FX QEMU/KVM guest (4 vCPU, 8 GiB RAM, 40 GiB thin disk) in private `prd.inet`, with its own non-federated Prosody service, separate persona JIDs and Gajim as the first client. This is a target, not a deployed system.
- Benchmark DCBM's current Qwen3.5-0.8B GGUF Q4_K_M CPU baseline through llama.cpp as the first model candidate; it is not selected for deployment until exact artifact, license, runtime and SceneSim latency/resource checks pass.
- The owner of both projects explicitly approved copying and publishing DCBM source in SceneSim on 2026-12-12. Reuse scoped Lua modules when their contracts fit; retain upstream revision/path provenance and compatibility tests. Do not import DCBM business rules, live accounts, chats, credentials, or infrastructure settings.

```mermaid
flowchart LR
  Input[Validated input] --> Lua[Lua engine and trusted state]
  Lua --> Scene[Scene role: public beat proposal]
  Scene -->|validated, versioned SEM32 event| Lua
  Lua -->|recipient-filtered projection| Character[Character role: dialogue and proposed action]
  Character -->|untrusted proposal| Lua
  Lua --> Store[(SQLite event log and outbox)]
  Store --> Adapter[Future isolated Prosody adapter]
  Lua --> Queue[One serial local inference queue]
  Queue --> Scene
  Queue --> Character
  Adapter -. planned on dedicated guest .-> VM[FX QEMU/KVM in private prd.inet]
```

## Repository building-block inventory

| Source area | Candidate building block | SceneSim decision | Evidence and limits |
|---|---|---|---|
| SceneSim fixture | Typed Lua engine, deterministic Scene/Character fixtures, SQLite event/outbox bridge, restart/replay, privacy projections, fixed subprocess deadline | Keep as the baseline and replace each fixture seam behind its current contract | Six local test entry points passed before this planning pass. No production model or live transport is integrated. |
| DCBM semantic layer | Canonical structured semantic AST, validators, semantic projection and model-safe field limits | Adapt the structural validation and allowlist patterns. Keep SceneSim state and simulation-specific event types in SceneSim. | DCBM's own architecture separates in-process tables from packed interchange and distinguishes authoritative, derived and optional values. No complete SceneSim schema mapping is established. |
| DCBM SEM32 layer | Versioned profile, codecs, logical packet layer and golden round-trip tests | Vendor the reviewed semantic dependency closure behind a narrow adapter. Map only verified public scene cues; reject unknown codes/profile mismatch. | The pinned source snapshot now ships in `vendor/dcbm`; both default SceneSim fixtures pass against it. This verifies one `concept-quiet-tone` public cue only; invitations, actions, relationship changes and other event types remain unmapped. The profile remains draft/versioned, not a frozen standard. |
| DCBM model boundary | Vendored bounded Lua `ModelProvider` request/result contract; small CPU llama.cpp model candidate | Adapt the contract to Scene and Character using strict role-specific projections and trusted output validation. Benchmark DCBM's nominated small CPU model candidate only after artifact, license, latency and resource checks. Keep provider execution out of Lua state authority. | The fake-adapter fixture proves synchronous Scene-then-Character calls, recipient-scoped context, bounded response handling and diagnostic containment. No real model or local inference latency is integrated. |
| DCBM runtime scheduling | Bounded FIFO `QueueManager` plus one-active-request supervisor/orchestration pattern | Adapt bounded FIFO admission and one active provider slot. Keep SceneSim turn ordering and role scheduling in Lua; do not reuse DCBM packet containers, command-to-worker routing or commerce lifecycle. | Read-only review of [`QueueManager.lua`](https://github.com/wolframIII/DCBM/blob/83cb6b40004cb699c48584fa048990652e5c140d/Merchant/lua/runtime/QueueManager.lua) shows it expects packet containers and adds admin/user worker routes. The generic queue idea transfers; the module contract does not. The synchronous fixture now uses a SceneSim-owned serial queue; async backpressure remains unproven. |
| DCBM Character privacy/memory | Recipient-specific context selection, bounded prompt projection, private-marker regression tests | Adapt the allowlist approach to per-persona knowledge and current DM. Preserve a separate public Scene view and prohibit private memory in room state. | SceneSim synthetic cross-persona DM/room fixtures test privacy. DCBM memory semantics and merchant-owned facts are domain-specific and are not portable as state rules. |
| DCBM Prosody/XMPP | [`mod_merchant_dm.lua`](https://github.com/wolframIII/DCBM/blob/83cb6b40004cb699c48584fa048990652e5c140d/Merchant/lua/adapters/prosody/mod_merchant_dm.lua), [`mod_merchant_muc.lua`](https://github.com/wolframIII/DCBM/blob/83cb6b40004cb699c48584fa048990652e5c140d/Merchant/lua/adapters/prosody/mod_merchant_muc.lua), and [`xmpp_steward_spec.lua`](https://github.com/wolframIII/DCBM/blob/83cb6b40004cb699c48584fa048990652e5c140d/spec/xmpp_steward_spec.lua) | Adapt separate DM and MUC hook boundaries, authenticated actor handling and test patterns. For rooms, trust the server-provided occupant bare JID rather than the room nickname. Keep SceneSim JIDs, room allowlist and state ownership separate. | The normalized in-process adapter now tests synthetic DM/room routes, spoof rejection, dedupe and privacy. No Prosody plugin, socket client, server acknowledgment or reachability has been verified. Never use DCBM Dev chat or an existing XMPP environment. |
| CC repository | Staged host preflight, desired-state VM configuration, CLI-based libvirt lifecycle, macvtap precedent, guest bootstrap and explicit verification/recovery gates | Follow the staged lifecycle and adapt into SceneSim-owned configuration/runbook after design review. Do not reuse CC addresses, network segment, host shim, credentials or service configuration. | CC is a process precedent. Its configured network and guest settings are not evidence that the candidate `prd.inet` path works for SceneSim. |

### Compatibility ledger

The DCBM source inventory is a planning snapshot, not a guarantee of current upstream state. Its source pin and inclusion scope are recorded in [the vendor provenance note](vendor/dcbm/README.md); the public compatibility claims below are deliberately limited.

| Boundary | Current status | Next proof required |
|---|---|---|
| Public scene beat through DCBM SEM32 profile/codec | Vendored current reviewed snapshot; golden packed beat and Scene-to-Character fixture turn pass by default | Keep the vendor pin updated through review; expand only after checking each event mapping. Extend stale/duplicate and unknown-code coverage when a new event type is introduced. |
| Scene-to-Character recipient projection | Fixture protects the addressed Character projection and excludes another persona's private marker | Add versioned envelope provenance and assert exact provider payloads on every role as the schema evolves. |
| DCBM SemanticAST/SceneSim event mapping | Partial conceptual alignment only | Create a mapping table for each event kind, trusted owner, visibility, profile representation and unsupported behavior. No mapping means fail closed. |
| DCBM provider interface/SceneSim provider | Bounded contract vendored; in-process fake adapter tested through the Lua engine | Connect a local provider only after selecting the artifact and response protocol; preserve role-specific projection, serial order, deterministic fallback and diagnostic containment. |
| DCBM queue/SceneSim scheduler | SceneSim-owned bounded FIFO in `typed/inference_queue.lua`; DCBM queue module not copied | The fixture verifies FIFO, capacity, one active lease and completion cleanup; provider-adapter fixtures verify Scene-before-Character and slot release after failure. Calls are still synchronous fixtures; real provider backpressure, timeout and concurrent ingress require local-runtime tests. |
| DCBM XMPP/SceneSim transport | Normalized in-process fake ingress/outbox contract tested; no socket or server compatibility | Next run the same privacy/dedupe path through a loopback-only disposable Prosody instance and a real client library, only while the container/network boundary is isolated. Treat client/server acknowledgment separately from local enqueue. |
| CC VM lifecycle/SceneSim deployment | Process pattern only | Define a SceneSim-specific private inventory/config and approved network path. No CC runtime configuration is copied. |

## FX and `prd.inet` infrastructure assessment

Assessment performed read-only on the FX host and checked against the CC deployment documentation. The host preflight indicates virtualization prerequisites are available and the proposed guest is reasonable to continue evaluating. Exact package, service and resource observations remain in private operator evidence. This is not resource reservation, guest-capacity proof under load, or deployment approval. Repeat the CC-style preflight immediately before scheduling VM creation.

This planning pass did not establish current libvirt domain occupancy or resource reservations; an authorized operator must inspect those before provisioning. The candidate private VLAN interface is present, but this inspection made no DNS lookup, DHCP query, packet probe, guest connection or client test. Therefore `sim.prd.inet`, address assignment, routing, firewall policy, guest egress, host-to-guest access and Gajim reachability remain unverified.

The candidate is a private libvirt macvtap attachment to the `prd.inet` network. Confirm the approved address/name source, DHCP reservation or static-address policy, gateway/DNS behavior, client paths, firewall rules, host access requirements and macvtap limitations with the network owner. The CC precedent uses an additional host-side access arrangement for its own topology; do not assume that arrangement transfers to this segment. Store the exact topology, addresses, interface details, DNS records, firewall requests and operator commands only in the private infrastructure change record.

Proposed guest boundary:

- Dedicated QEMU/KVM guest for SceneSim; 4 vCPU, 8 GiB RAM and a 40 GiB thin-provisioned disk, subject to fresh capacity and occupancy review.
- Independent, non-federated Prosody instance; distinct service name, accounts, persona JIDs and private room. No shared identity, database, process, port or configuration with DCBM or existing FX services.
- One CPU local inference service shared by Scene and Character through a serial queue. Choose a model/build only after a synthetic performance and licensing review; the fake child timeout is not a real inference benchmark.
- Gajim first for manual testing. Confirm client-to-guest path and TLS/name handling before enabling user data.
- Private operator runbook for creation, rollback, secrets, certificates, backups and recovery. Public repository contains only sanitized desired-state interfaces and task gates.

No VM, DNS, DHCP, routing, firewall, account, credential, package installation or existing-service change was made during this assessment.

## Sequenced implementation and deployment tasks

### Gate 0 — refresh source and authority map

1. Refresh/inspect the current DCBM default branch and read relevant module contracts/tests for semantic validation, SEM32, provider/fallback, queue, privacy projection, transport and Prosody deployment. The reviewed current snapshot, owner approval, minimal semantic dependency closure and bounded provider-contract adapter are now in place.
2. Record source pin, included file set, adaptation boundary and private-data exclusions in vendor provenance and this plan. Keep queue and XMPP patterns as SceneSim-owned adapters until each has its own integration proof.
3. Keep each SceneSim change reviewable and isolated. The owner explicitly approved source copying/publication in this public repository; copy only reviewed dependencies that fit the contract and retain revision/path provenance.

**Exit:** current source revision and reuse permission are recorded; no secrets, chats or infrastructure configuration are in the public repo. The SEM32 closure and bounded provider contract meet this gate; queue, real inference and XMPP remain unintegrated.

### Gate 1 — semantic and provider integration

1. Freeze only the SceneSim event envelope that the application controls: schema version, event ID, scene revision, event kind, actor/provenance and visibility. Keep those fields outside packed SEM32 unless the selected profile explicitly defines them.
2. Build an event compatibility table. Start with one public Scene beat. Mark invitations, consent outcomes, speech, relationship changes and private memories as unsupported until each has a verified representation and trust policy.
3. Re-run real codec/profile pack/decode tests using the approved pinned dependency. Verify exact recipient delivery, unknown/mismatched profile rejection, stale/duplicate handling, and no private value enters the wrong role.
4. Adapt provider requests/results to explicit success/timeout/error/invalid statuses; keep raw diagnostics private. Exercise deterministic fallback and prove Lua state is unchanged by an error or prose-only output.

**Exit:** versioned public-beat integration passes, unsupported events fail closed, exact Scene and Character payloads are captured in synthetic tests, and all prior offline suites pass.

### Gate 2 — native SQLite store and recovery parity

1. Keep the existing Python SQLite bridge as the working baseline while evaluating a pinned Lua SQLite binding on a disposable DB copy.
2. Prove schema compatibility, typed event replay, transaction rollback, duplicate ingress, stable outbox delivery IDs, recipient isolation, process restart and backup/restore.
3. Switch storage ownership only if the binding passes the full store contract and migration/recovery procedure. Do not maintain two production stores.

**Exit:** one canonical SQLite store with reproducible restart/recovery evidence and a tested rollback path.

### Gate 3 — local model feasibility

1. Candidate located during the 2026-12-12 read-only review: [`gguf/Qwen3.5-0.8B-GGUF:Q4_K_M`](https://huggingface.co/gguf/Qwen3.5-0.8B-GGUF), listed as a 542 MB weight file with [llama.cpp usage instructions](https://huggingface.co/gguf/Qwen3.5-0.8B-GGUF?local-app=llama.cpp); that file size is not a runtime RAM estimate. The [Qwen model card](https://huggingface.co/Qwen/Qwen3.5-0.8B) declares Apache-2.0 for the base model; [llama.cpp declares MIT](https://github.com/ggml-org/llama.cpp/blob/master/LICENSE). This is not a frozen artifact selection: before download or use, pin the exact GGUF repository revision and verify the quantized artifact's provenance/license, exact runtime build/license and host/guest CPU support. The host currently has no llama.cpp executable/package or model file in the checked paths.
2. After an approved artifact is available locally, benchmark the same synthetic café session. Confirm RAM budget and runtime interface before accepting it; escalate only if measured quality/latency requires it.
3. Run the same synthetic café scenario through the single serial queue. Measure cold start, time to first complete reply, full response time, peak memory, malformed-output/fallback rate and Scene/Character distinction.
4. Capture the exact role-specific request payloads and verify that private facts never enter Scene, the wrong Character, or room output. Preserve fixture-only test coverage when inference is unavailable.

**Exit:** accepted latency/resource budget and a reliable fallback; no deployment relies on cloud or DL resources.

### Gate 4 — private transport acceptance

1. Define the SceneSim ingress identity, player identity, two persona identities, one reserved private room and allowed DM/room routes in private operator configuration.
2. Build a disposable isolated non-federated Prosody instance with synthetic accounts, separate storage and no production/existing-XMPP connection.
3. Test through Gajim: login, DM each persona, room message, duplicate/reconnect behavior, outbox retry and observed delivery acknowledgment. Prove DM facts do not appear in room state/output.

**Exit:** real-client acceptance on isolated test infrastructure, with local enqueue, socket send and server/client acknowledgment reported as distinct outcomes.

### Gate 5 — FX / `prd.inet` VM deployment

1. Repeat host preflight and obtain authorized libvirt inventory/capacity review. Confirm the 4-vCPU/8-GiB/40-GiB allocation and storage policy.
2. Agree the `prd.inet` naming/address/DHCP/DNS/routing/firewall/client path with the network owner. Explicitly decide how host-to-guest operations work with the selected macvtap mode. Do not proceed while the path is uncertain.
3. Prepare the guest image and hardened base with a SceneSim-specific, private desired-state configuration. Add least-privilege operator access and private secret/certificate handling through the approved mechanism; do not copy CC credentials or role assignments.
4. Provision the guest only after Gates 0–4 are accepted and the network/resource plan is approved. Install the separate Prosody and local inference/runtime, then connect Gajim using synthetic accounts first.
5. Verify reboot/start, restore, logs/permissions, DM and room routing, no federation, no access to DCBM/existing services, and owner-approved backup/retention. Record live evidence privately.

**Exit:** operator confirms VM identity, guest/client reachability, service isolation, recovery and private-network controls. Until then report the service as not deployed.

## Open decisions and owners

| Decision / evidence | Owner | Needed before |
|---|---|---|
| Refresh cadence and maintainer for the pinned DCBM semantic source snapshot | SceneSim maintainer | Any vendor update |
| Final SEM32 profile status and event mapping for invitations/consent/actions | SceneSim architecture owner | Any additional packed event kinds |
| Lua SQLite binding and migration/rollback selection | SceneSim storage owner | Replacing the bridge |
| Model artifact/build, license and latency budget | SceneSim runtime owner | Installing or benchmarking a real model |
| System libvirt inventory and fresh resource preflight | Authorized FX operator | Gate 5 guest creation |
| `prd.inet` address/name/DNS/DHCP and client path | Network owner | Gate 5 network configuration |
| macvtap host access and firewall decision | FX/network operator | Guest operations and acceptance |
| Prosody host names, TLS, identities, private backup and retention | SceneSim operator | Gate 4/5 service configuration |

## Evidence and limits

- The playable CLI and offline test fixtures validate deterministic local behavior, typed persistence/replay, synthetic privacy boundaries, fixture delivery retries and a fake process deadline.
- The vendored SEM32 beat and full-turn tests pass by default against the reviewed DCBM source snapshot. They cover one mapped cue/profile and do not prove all DCBM mappings or standard-level compatibility.
- No real local model, socket-based XMPP, Prosody service, Gajim session, `prd.inet` reachability, guest creation or production service has been verified here.
- The host assessment is a point-in-time read-only snapshot. Current libvirt domain occupancy and all guest/client reachability remain unverified.
