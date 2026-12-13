# Closing Shift Implementation Plan

> **For agentic workers:** use subagent-driven-development with isolated file ownership and review after integration.

**Goal:** Stop new NPC arrivals at 05:50, allow safe checkout after 06:00, hold the clock at 06:20 until all existing customer work is complete, then end a normal shift or begin the next Endless night.

**Architecture:** Keep the existing ActiveShift phase so checkout, movement and microwave processing remain usable. ShiftStateService owns replicated workspace attributes `NpcSpawningClosed` and `ShiftClosing`, exposes `IsClosing()` and drives a testable `AdvanceClock(dt)` method. A pure shared `ShiftClosingPolicy` defines the cutoff, clock cap and pending customer predicate. Services independently reject new hazards/spawns at their existing entry points; dawn cleanup retains customer orders.

**Tech Stack:** Existing Luau modules and Roblox Studio tests; no new dependencies.

## Global constraints

- Confirmed by user: all new NPCs stop at 05:50; committed death presentation can still happen for pre-06:00 violations.
- At 06:00 stop hazards and clear ghost encounters; preserve all customers spawned before cutoff, including arrivals, browsing, both lanes, product requests and microwave orders.
- No timer abandonment or safety strikes during closing; all payment and delivery work must finish. Paid customers need not physically exit.
- Finish immediately after 06:00 when no work remains; at 06:20 freeze time, not interaction. Same process precedes each Endless night.
- No new phase or changes to existing ending presentation. Record actual finish clock. Reset every closing flag for new sessions, title and Endless rollover.
- Preserve unrelated workspace/source edits; compare live sources against backups before synchronization. No publishing.

## Task 1 — Clock owner and shared policy (root)

- [x] Add `src/shared/ShiftClosingPolicy.luau`: CutoffMinutes=350, DawnMinutes=360, CapMinutes=380; CanSpawn(hour, progress), IsPendingCustomer(record), FormatClock(hour, progress).
- [x] Refactor ShiftStateService clock body into AdvanceClock(dt). At 06:00 set closing attributes before cleanup calls; call EventDirectorService:ResetForNewShift(), NpcDirectorService:BeginClosing(), StoreDutyService:BeginClosing(). Check GetPendingCheckoutCount() each tick; finish or roll Endless only at zero and after pending pre-dawn bites finish.
- [x] Keep cap at hour6, progress1/3; repeated ticks can still detect completion. Reset attributes at new session/title/new night. EndingService reports GetFormattedClock rather than a hardcoded06:00.
- [x] Test 05:49/05:50 spawn boundary, dawn with/without orders, 06:20 clamp, late completion and repeated completion, Endless reset, microwave and product-request pending predicates.

## Task 2 — Customer lifecycle (assigned worker)

- [x] Modify NpcDirectorService only. Expose BeginClosing() and GetPendingCheckoutCount(). Clear non-customer encounters and preserve unpaid NormalCheckout/ProductRequest records, including arrivals/browsers and heated orders. Refuse new SpawnNpc when NpcSpawningClosed; keep already spawned walking/checkout active.
- [x] Guard delayed auto-leave/abandonment callbacks and late ghost-specific callbacks during closing; prevent cancelled/unpaid records from falsely satisfying completion. Keep existing payment/delivery completions authoritative.
- [x] Add tests under tests/studio/ClosingCustomers.spec.luau and inspect every timeout/cleanup path touched.

## Task 3 — Hazard gates and appliance safety (assigned worker)

- [x] Own StoreDutyService, RuleEngineService, StrikeService, GhostScares, ShiftHaunterEncounter, RedLightHunt, EventDirectorService, NpcCastModels and EventCast. Use workspace attributes (set by root); no dependency cycle through ShiftStateService.
- [x] Reject new ambient NPC/event spawns after cutoff, preserve pre-dawn death presentation. Reject strikes/scares/damage during closing and stop active ambient hunters/sightings. Keep committed deaths completing.
- [x] StoreDutyService:BeginClosing() clears hazard props/timers, restores power, leaves customers/held meals/microwave orders and processing intact. Gate duty decay and hazardous delayed callbacks without stopping appliance processing or checkout.
- [x] EventDirector HUD adds Closing and PendingCustomers; scheduling/TriggerEvent refuses while spawning is closed. New flags must reset cleanly next night.

## Task 4 — Clock UI and integration verification (root)

- [x] RulebookUI and CCTV clocks show actual06:00–06:20 and cap extrapolation. Add brief closing status and pending count in existing HUD using i18n if practical.
- [x] Run Studio server boundary/integration tests and client clock checks. Verify danger blocked, appliances usable, existing NPCs complete, new NPCs denied, no errors, no test artifacts. Review worker diffs, then synchronize and save once checks pass.

No Git repository exists in this workspace; original sources are backed up in studio_backup/2026-11-27_before_closing_shift instead of committing.

## Verification — 2026-11-27

- `ClosingClock.spec.luau`: 25 assertions passed in Studio Server, including exact cutoff, dawn, 06:20 hold, late completion, committed bite wait, one-shot ending, title reset and Endless rollover.
- `ClosingCustomers.spec.luau`: passed with both cashier lanes, browsing/entering customers, a ghost behind a heating customer, product requests, abandonment timers and delivery/payment completion.
- `ClosingHazards.spec.luau`: 16 assertions passed as a temporary server Script using the initialized gameplay services. A real microwave order paused during blackout, survived dawn cleanup, resumed cooking, was collected into inventory and delivered. New strikes, eliminations, breaches, outages and NPC spawns were rejected during closing.
- Unit harness: ShiftClosingPolicy 3/3, i18n 3/3, EndingService 2/2.
- Actual client HUD and CCTV verified with closing fixture: `06.20`, `REC 06:20`, and Thai closing count text fitting its badge. English count also fit. Screenshot inspected.
- Both server and client booted successfully; no runtime script errors in the final play session. Existing Studio in-memory profile fallback warning remains.
- Playtest stopped; temporary probes were absent from Edit DataModel. No publishing.
- Added the existing local PromptMeta and i18n engine updates required by RedLightHunt's prompt calls; this resolved a missing-module boot error exposed by the first playtest.
- Concurrent localization edits appeared locally in StoreDutyService and RulebookUIController after synchronization. They were preserved locally and were not pushed over the tested Studio versions. Exact tested source snapshots for those two files are in `studio_backup/2026-11-27_closing_synced/src/`; all closing logic is present in both local and Studio versions.
