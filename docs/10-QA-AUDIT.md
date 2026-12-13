# 10 — Static QA Audit (2026-11-23)

Static, read-only review of all of `src/` (~21k lines Luau), adapted from the `game-qa` skill's gameplay invariants (playable core loop, fail state reachable and fair, buttons work and are visible, mute exists) to a Roblox/Rojo project. Nothing was run in Studio; Selene/StyLua/Rojo are not installed on this machine. Every Critical and High item below was re-checked against the source; the rest are confirmed from code unless marked *plausible*.

## What is solid

- `StrikeUpdated` is broadcast to all clients, but all four client handlers filter on `LocalPlayer.UserId`.
- i18n: `en.luau` and `th.luau` both have 386 keys with identical key sets and placeholders; every key referenced in code exists.
- No `WaitForChild` without timeout on the client; RenderStepped binds and Lighting effects are not re-created per shift.
- Delayed callbacks across restarts are guarded (microwave/phone tokens, NPC GUID checks, `introToken`, `tutorialToken`).
- Shop purchases are server-authoritative (price from config, coin check on server). `OnlineRoomService` validates types, host-only actions and ready state.
- Mute exists (M key + button) and works through SoundGroups, so it also covers sounds created later.

---

## Critical — can wipe or soft-lock a run

> **Status (2026-11-24): C1–C4 verified in Roblox Studio playtest — see [11-QA-PLAYTEST-REPORT.md](11-QA-PLAYTEST-REPORT.md).**
> - C1: store-wide rules share one `STORE_<ruleId>` cooldown (live-tested: simultaneous `RULE_13` reports produce 1 breach / 1 strike).
> - C2: `RULE_13` exempts whoever is inside when the lure starts and strikes once per entry (live-tested across >6s inside stockroom).
> - C3: client controllers reset only on a real phase change (live-tested across simulated hourly `ShiftStateChanged` broadcasts for both 2-strike veins and the co-op death card).
> - C4: `ViewportFit` keeps Title Book, Rulebook, Death Card, and Summary Receipt on-screen on iPhone 17 Pro (`750×381`) and Galaxy A06 (`705×338`), though scaled buttons drop below 44 px and `TouchKeypad`'s top row overlaps the clock on Galaxy A06 (`338 px` viewport height); `RulebookModal`'s `-0.8°` rotation also breaks scroll clipping.

| # | Where | Defect | Scenario |
|---|---|---|---|
| C1 | `src/shift/server/Services/RuleEngineService.luau:457` | Violation cooldown key is `<UserId>_<ruleId>` even for `StoreWideBreach` rules, so each offender triggers a separate team-wide breach. | 3 players in the stockroom when the lure starts → 3 breaches on the same tick → every participant gets +3 strikes → `BadAllEliminated`. Same for RULE_01/05/10 with 2+ offenders. **Fix:** key store-wide rules as `STORE_<ruleId>`. |
| C2 | `RuleEngineService.luau:181-184` (lure set at `:391-397`) | RULE_13 strikes anyone *inside* `StockroomBounds` while the lure is active, with no grace, and repeats every 6 s. Spec only forbids *entering*. | A player fetching a crate (crates live in the stockroom) when the lure starts is struck within 0.5 s, again at 6.5 s and 12.5 s — team dead before the 22 s lure ends. **Fix:** record who is inside at lure start and exempt them (or give a few seconds to leave). |
| C3 | `src/shift/client/Controllers/CameraAndMovementController.luau:256-266`, `CutsceneController.luau:616-620`, `RulebookUIController.luau:1068-1070` | Client treats every `ShiftStateChanged` with `Phase="ActiveShift"` as a fresh shift. Server re-broadcasts it every in-game hour (`ShiftStateService.luau:141`). | **Dead player:** death card is hidden, `isAlive=true`, camera snaps to their anchored body at y=-250; the only path to `EnterCctvSpectate` was that card's button → stuck until shift end. **Living player on 2 strikes:** heartbeat/vignette/tremor are cleared, so they get no cue; an open customer dialogue loses its camera lock. **Fix:** only reset when the phase actually changes (track previous phase). |
| C4 | `CutsceneController.luau:383-392`, `:510-545` (no `UIScale` anywhere in the client) | End-of-shift summary card is a fixed 640×560 px; its Next Shift / Return to Menu buttons sit 66 px from its bottom. | On an 844×390 landscape phone the buttons render at y≈409-455, below the screen. The server never leaves `ShiftEnded` on its own, so a phone player can't continue. Rulebook modal (720×560, `RulebookUIController.luau:800-810`) and the title book (`TitleMenuController.luau:146-152`) have the same problem. **Fix:** scale-based sizes or a `UIScale` driven by viewport size. |

## High

> **Status (2026-11-24): H1–H3 verified in Roblox Studio playtest (H1 multi-client partial leave checked by code only) — see [11-QA-PLAYTEST-REPORT.md](11-QA-PLAYTEST-REPORT.md).**
> - **H1:** Return to Menu during a shift removes only the caller via `ShiftStateService:RemoveParticipant` and `leaveShiftAlone` in `init.server.luau`; single/last-participant return verified live in Studio Play (multi-client co-op partial leave with remaining teammates requires ≥2 live clients).
> - **H2:** `StrikeService` handles `CctvControl` and relays rate-limited `QuickPing` (live-tested: overlay opens/hides cleanly, camera switching updates index, 2 pings 0.1 s apart relay 1 ping, and co-op death card auto-switches after ~4 s).
> - **H3:** `StrikeService.AddStrike`/`TriggerStoreWideBreach` and `RuleEngineService.ReportViolation` ignore events outside `ActiveShift` / `shift` / participants (live-tested in both `ShiftEnded` and `TitleMenu`).

| # | Where | Defect / Scenario |
|---|---|---|
| H1 | `src/shift/server/init.server.luau:208-213`, `CutsceneController.luau:363-380` | Any participant's **Return to Menu** runs `returnToTitleMenu()` for the whole server. The button is always on the co-op death card, so the first player to die can end the run for the living. |
| H2 | `src/shared/Network/Remotes.luau:29-30`; no handler under `src/shift/server` | **Dead-player CCTV support role doesn't work:** `QuickPing` and `CctvControl` are fired by clients but nothing on the server listens. There's no auto-switch to CCTV after the jumpscare, the CCTV bar never appears for spectators on mobile, and there are no ping or prev/next touch buttons. |
| H3 | `RuleEngineService.luau:451` (`ReportViolation`), `:260` (LookAt), `:303` (Facing); `NpcDirectorService` timers; `DoorService.luau:312-321` | **Strikes are not gated by phase or participant.** Only the passive tick checks `ActiveShift`. A Blue-light event or an NPC restroom timer still running at dawn strikes players *after* `EndingService` has paid out (jumpscare on the results screen, persistent `Stats.TotalStrikes` goes up). The backdoor peephole strikes in tutorial mode (`StoreDutyService.luau:1999-2006`). **Fix:** one phase/mode/participant guard at the top of `ReportViolation` and `StrikeService:AddStrike`. |
| H4 | `StoreDutyService.luau:1663, 1692, 1716`; `RuleEngineService.luau:218` | RULE_08 / RULE_02 / RULE_03 strikes always go to `GetParticipants()[1]` (not filtered for alive); RULE_09 goes to `livingPlayers[1]`. The host takes every neglected-hazard strike, and once they're dead those three rules punish no one for the rest of the shift. |
| H5 | `RuleEngineService.luau:288-300` + `CameraAndMovementController.luau:419-426` | RULE_10.1 look timer only resets on a *non-hazard* report, and the client only reports while looking at an NPC. "1.5 s of continuous eye contact" becomes "1.5 s of glances added up over the whole Blue event" → easy store-wide breach for the cashier. |
| H6 | `DoorService.luau:316-318` → `StoreDutyService.luau:1025-1048`; peephole `:2000-2006` | Every back-door **open** outside 03:00 counts as accepting a delivery (store-wide breach), including a player coming back in from the dumpster at 04:00. One peephole press before 03:00 with no knock also breaches. With `RealSecondsPerHour = 60`, the legal 03:00 window is one real minute. |
| H7 | `src/shift/server/Services/TutorialService.luau:39-106` | The tutorial is a ~13 s timed slideshow with no player input. It marks `HasCompletedTutorial` for **every** player on the server (`:89-94`), fires the cutscene to all clients, and returns via `ShiftStateService:ReturnToTitleMenu()` instead of `returnToTitleMenu()`, skipping `resetAllShiftServices` and re-anchoring. |
| H8 | `StoreDutyService.luau:1777-1817` (crate source `:895-922`) | **Coin farming:** restocking a shelf that is already at 100% still adds `ShelvesRestocked += 1`, and crates are unlimited. About 28 rack→shelf trips hit the 140-coin duty cap and add grade score. With an exploit client, passing your own HumanoidRootPart as the target skips the walk. |

## Medium

| # | Where | Defect / Scenario |
|---|---|---|
| M1 | `NpcDirectorService.luau:481-484, 962-973`; `EventDirectorService.luau:284-327` | Core horror loop is thin: cashier checkout has no refuse/eject option, so there is no wrong answer. 10 of 18 NPC roster entries never spawn (special people, 3 of 4 normal ghosts, all special ghosts). `CctvMandatoryPhantom` and `SpecialGhostIncursion` have no handler, but still occupy event slots for 30-35 s and block conflicting events. |
| M2 | `StoreDutyService.luau:1747-1775, 1952-2008`; `NpcDirectorService.luau:645-653, 1253-1455`; `InventoryService.luau:272-295` | **Client trust.** `InteractDuty` doesn't check the target's type per action, so `ResetBreaker`/`DumpTrash` work from anywhere with your own HRP. `NpcPromptAction` has no state/ownership/choice validation: an invalid choice on a restroom NPC sets `Resolved` and blocks that lane forever. LookAt/Facing reports are voluntary, so an exploiter who never sends them is immune to RULE_04/10/12. No rate limit on `InventoryAction` (prop re-clone spam, unlimited dropped crates). |
| M3 | `NpcDirectorService.luau:592-610, 551-560` | Customer timeouts get lost: `RemoveFromLaneQueue` re-paths NPCs and replaces their arrival callback, which drops the 28/34 s timeouts. The 60 s walk-out skips customers whose dialogue was closed client-side without "Close". Stalled NPCs count toward `maxCheckout`, so fewer new customers spawn. |
| M4 | `init.server.luau:244`; `NpcDirectorService.luau:146-153` | **Non-participants** are registered alive and anchored on spawn pads (inside `CounterBounds` per docs/04). They suppress "customer waiting" alerts, can open dialogues, and replying to a name-call ghost adds to `totalTeamStrikes`, costing the team the 0-strike endings *(plausible, depends on pad placement)*. A dead participant who rejoins comes back alive with 0 strikes. |
| M5 | `init.server.luau:169`; `TitleMenuController.luau:2294-2304` | `GetMenuState` returns the raw phase, not the `TitleMenu` that non-participants should see. A late joiner's menu disappears and they get first-person lock and gameplay HUD while anchored, until the next hourly broadcast. |
| M6 | `InputController.luau:132-133` → `CctvSpectatorController.luau:260-275`; `CameraAndMovementController.luau:81-104` | **CCTV controls:** exiting with X leaves the CCTV bar (a `Modal` button) up, so mouse-look stays unlocked. While on CCTV the character still walks; A/D both switch camera and strafe. |
| M7 | `src/shared/Constants.luau:23, 45, 47, 51`; `NpcDirectorService.luau:671-672`; `EventDirectorService.luau:197-213` | **Spec drift.** Hour is 60 s (spec 135 s, so the shift is 6 min, not 13.5). RULE_09 is 120 s on Normal (spec 180). Spill timeout 60 s (spec 75). Restroom 22 s (spec 25). 1-4 player scaling isn't implemented: customer interval is fixed, and event `PlayerScaling` is normalised away by `totalWeight`. |
| M8 | `RuleEngineService.luau:171-174` | Restroom counts as occupied from the moment "Allow" is clicked, before the NPC arrives, with no grace period. A teammate already inside is struck at 0.5 s, 6.5 s and 12.5 s. |
| M9 | `AtmosphereAudioController.luau:959-981`; `CctvSpectatorController.luau:118-136` | Glasses-off sets `Transparency=1` on hidden parts; the CCTV reveal uses `LocalTransparencyModifier=0`, which can't override that, so CCTV never shows naked-eye-hidden objects. An anomaly spawned while glasses are already on stays invisible until they're toggled again. |
| M10 | `RulebookUIController.luau:1080-1085` | A strike shows no rule name (`LastRuleId` unused; `strike.warning_1/2` never referenced). Spec §4.1 asks for a red flash plus which rule was broken. |
| M11 | `StoreDutyService.luau:1886-1903, 1937-1944, 1955-1985` | The "dump at 03:00" half of RULE_04 is never enforced (skipping it is free). A trash bag that fills after 04:00 can't be emptied legally, so later anomalies time out into RULE_03 strikes. |
| M12 | `InputController.luau:191-213` | Touch HUD: 8 fixed buttons overlap Roblox's jump button, the Rulebook button is 14 px off-screen, there's no Sprint/Ping, buttons stay visible in menus/CCTV, and labels don't follow the language toggle. On PC, `Esc` (CCTV exit) is reserved by Roblox and `Tab` also opens the player list. |
| M13 | `ShiftStateService.luau:128-130` | Endless: no cash-out (Return to Menu pays nothing, so the only payout is dying). When the hour wraps 06:00→00:00, `OnHourChanged` isn't called, so per-night flags may carry into the next loop *(plausible)*. |
| M14 | `RuleEngineService.luau:120-125`; `StoreDutyService.luau:404-411`; `EventDirectorService.luau:49-74`; `NpcDirectorService.luau:660-691`; `DoorService.luau:236-237` | Background loops have no `pcall`, and `ResetForNewShift` doesn't restart them. One runtime error permanently stops rule enforcement, spills/decay, events or customer spawning on that server *(plausible; no certain trigger found)*. |
| M15 | `init.server.luau:236-241` | `TeleportData` passes through the client but is fed to `SetPayload` unvalidated (difficulty, mode, party list) *(low impact while the game ships single-place)*. |

## Low

- `RuleEngineService.luau:187-205` / `InventoryService.luau:774-801`: the glasses timer drains 1.5× while off and toggling isn't rate-limited, so rapid toggling wears them indefinitely.
- `InventoryService.luau:509-524`: holding an empty TrashBag and a FilledTrashBag then bagging produces two FilledTrashBags and resets the count to 1.
- Dead players keep carried items; a meal order held by a dead player can never be completed (`StoreDutyService.luau:389-400` only clears on leave).
- `CameraAndMovementController.luau:369, 495-499`: `activeFovTween` is never cleared after `StopDialogueZoom`, so sprint/crouch FOV stops changing after the first dialogue.
- `CutsceneController.luau:357-361, 375-380, 682-721`: Restart ignores a `false` reply; Return to Menu hides the UI before the server answers; a running jumpscare isn't cancelled by `HideOverlays`.
- `AtmosphereAudioController.luau:200-213`: mute doesn't cover default character sounds or map sounds, and isn't saved.
- i18n: hardcoded Thai on the CCTV bar and rulebook close button, English-only title stats (`TitleMenuController.luau:603-616`), saved `Profile.Settings.Locale` never applied (`init.client.luau:27`). 66 keys are defined but unused (e.g. `ui.cctv_spectator_banner`, `strike.warning_1`, `audio.muted`, `summary.grade`).
- `ShopAction` uses different verbs per place: Lobby expects `BuyItem`/`EquipItem` (`ShopCodexService.luau:31-35`), Shift expects `Buy`/`Equip`/`GetProfile` (`init.server.luau:221-229`). Clicking an equipped charm in the title-menu shop un-equips it.
- Lobby place UI is still a stub (`LobbyUIController.luau:36, 41` TODO Phase 4), and nothing teleports back to the lobby. Fine if the game ships as the single-place title-menu flow.
- `ServerPackages/ProfileStore` isn't installed, so `ProfileStoreService` runs the in-memory mock and nothing persists until `wally install`.

---

## Suggested fix order

1. **C1 + C2** — small edits in `RuleEngineService` that remove the most likely team wipe.
2. **C3** — track the previous phase on the client so hourly broadcasts don't reset state.
3. **H3** — one phase/participant guard in `ReportViolation` and `StrikeService:AddStrike`.
4. **H1, H4, H6** — fairness in co-op (who can end the run, who gets hazard strikes, back-door trap).
5. **C4 + M12** — mobile layout (`UIScale`) for the summary, rulebook, title book and touch HUD.
6. **H2** — server handlers for `QuickPing`/`CctvControl`, and auto-enter CCTV after the jumpscare.
7. **H7, H8, M1** — tutorial content, the restock farm, and the missing NPC/event content.

## Toward automated QA in Roblox

The `game-qa` skill's Playwright tests don't apply here. The equivalents would be:
- **Selene + StyLua:** `rokit install`, then `selene src` and `stylua --check src`.
- **Pure-logic unit tests:** TestEZ or Jest-Lua for `EndingService` grading, rule timers and config parity, run headless with Lune or `run-in-roblox`.
- **Studio playtests:** cover the death → CCTV flow and the hour-tick regression (C3).
