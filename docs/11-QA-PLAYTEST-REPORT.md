# 11 — Studio Playtest & Automated QA Report (2026-11-24)

Verification of **Moon Mart** (`placeId: 134301890504397`) executed directly against live Roblox Studio via MCP (`start_stop_play`, `execute_luau`, `user_keyboard_input`, `screen_capture`, `SceneAnalysisService`, and `StudioDeviceSimulatorService`).

> **Scope note:** No gameplay or UI source files were modified during this QA pass. Automated Luau unit tests were installed in `ServerStorage.UnitTest` (with a disabled manual runner `ServerScriptService.UnitTestRunner`), and all temporary playtest bridges created during execution were removed afterward.

---

## 1. Automated Luau Unit Test Suite (`ServerStorage.UnitTest`)

Installed using the `rbx-unit-test` convention so the suite stays permanently available in Studio without auto-running during normal Play:

- **`ServerStorage.UnitTest.RunUnitTest`** (`ModuleScript`) — test runner & `expect` matchers (`equal`, `truthy`, `falsy`, `near`, `throws`, `deepEqual`).
- **`ServerStorage.UnitTest.Cases.i18n_Test`** (3 cases) — verifies identical `th`/`en` key sets (423 keys each in Studio), non-empty strings, matching `{param}` placeholders, `Translate` interpolation/fallback, and `SetLocale` guards.
- **`ServerStorage.UnitTest.Cases.ConfigIntegrity_Test`** (7 cases) — verifies `RulesConfig` (`RULE_01..RULE_13`), `ShopAndCodexConfig` prices/endings, `StoreDutiesConfig` (7 duties), `EventsConfig` conflict targets & symmetry, `NpcsConfig` (18 NPCs across 4 archetypes + valid `RelatedRuleIds`), `EquipmentConfig` lookups & `ServerStorage.AssetTemplates` existence, and `Constants` zone bounds nested within `PremisesBounds`.
- **`ServerStorage.UnitTest.Cases.OnlineRoomService_Test`** (5 cases) — verifies `CreateRoom`, `JoinRoom` 4-player cap (`RoomFull`), `SetDifficulty` host-only & validation, `ToggleReady` + `StartRoomShift` ready gate (`MembersNotReady`), and `LeaveRoom` host transfer & empty-room cleanup.
- **`ServerStorage.UnitTest.Cases.AssetValidator_Test`** (1 case) — runs `AssetValidator.ValidateStoreMap()` against live `Workspace` tags, zones, and `HideSpot` anchors.
- **`ServerScriptService.UnitTestRunner`** (`Script`, **`Enabled = false`**) — manual runner for humans.

**Result (Play Mode, `Server`):** **`16 run, 16 passed, 0 failed, 0.018s`** (`[SUMMARY] 16 run, 16 passed, 0 failed, 0.018s`).

### How to re-run manually
- **Option 1:** Temporarily set `ServerScriptService.UnitTestRunner.Enabled = true`, press Play, read Output (`[PASS]`/`[FAIL]`/`[SUMMARY]`), then set `Enabled = false` again.
- **Option 2:** While in Play mode (`Server` context in the Command Bar), run:
  ```lua
  require(game:GetService("ServerStorage").UnitTest.RunUnitTest)()
  ```

---

## 2. Live Playtest Invariants & C1–C4 / H1–H3 Matrix

| Check | Result | Observed Evidence |
|---|---|---|
| **Boot & Map Contract** | **PASS** | `[AssetValidator] Store map validated OK — all required tags, zones, and anchors found.`; `ShiftServer` booted 13 modules, `ShiftClient` booted 10 modules; **0 console errors**. |
| **Test A — Title Menu → ActiveShift** | **PASS** | Booted to `Phase = "TitleMenu"`, `MenuActive = true`, `TitleGuiEnabled = true`, `HrpAnchored = true`, `PromptsEnabled = false`. Invoking `MenuAction("StartShift", Normal/Solo)` transitioned to `Phase = "ActiveShift"`, `MenuActive = false`, `TitleGuiEnabled = false`, `HrpAnchored = false`, `PromptsEnabled = true`. |
| **Test B — Mute Button & `[M]` Key** | **PASS** | `MoonMartAudioMuteGui.MuteToggleButton` visible (`71×44`, `"Sound"`). Pressing `M` via `user_keyboard_input` set `IsMuted = true`, `AudioMuted = true`, `MuteBtnText = "Muted"`, and zeroed `MoonMartAmbience`, `MoonMartSfx`, `MoonMartHorror`. Toggling again restored `IsMuted = false`, `MuteBtnText = "Sound"`, volumes `0.72 / 0.92 / 0.95`. |
| **Test C — Duties & Scoring** | **PASS** | Claimed Mop (`"PickedUp"`), spawned spill, cleaned via `HandleInteractDuty("CleaningMaintenance", spillObj, "CleanSpill")` (`"DutyProcessed"`): `SpillsCleaned: 0 → 1`, `Profile.Stats.DutiesCompleted: 0 → 1`. |
| **Test D — C1 Store-Wide Cooldown** | **PASS** | Firing `ReportViolation("RULE_13", p)` + `ReportViolation("RULE_13", nil)` back-to-back in hour 1 recorded **`StoreWideBreaches = 1`** and **`Strikes = 1`** (shared `STORE_RULE_13` cooldown prevented double strike). |
| **Test E — C2 `RULE_13` Lure Exemption** | **PASS** | Player already inside `StockroomBounds` when `SetStockroomLureActive(true, 22)` started took **`0` strikes** across two `0.5s` passive ticks; stepping out and re-entering dealt **`1` strike**; waiting `6.2s` (past the 6s cooldown) while remaining inside kept **`Strikes = 1`**. |
| **Test F — H2 CCTV Echo, QuickPing & Exit** | **PASS** | `EnterLiveCctvTerminal` opened `CctvOverlay` (`Prev/Ping/Next/Exit` visible); `CycleCamera(1)` switched `camIndex: 1 → 2`; 2 `SendQuickPing` calls `0.1s` apart delivered **1** ping (`FromName = "IAmbAkna"`, `CameraIndex = 2`); `ExitCctvIfAlive` hid `CctvOverlay` cleanly (M6 stuck bar resolved). |
| **Test G — C3 Hourly Broadcast & H2 Auto-CCTV** | **PASS** | At 2 strikes (`Mistakes: 2/3`, `BloodVeinVisible = true`), `SimulateHourTick(1)` preserved both blood veins and `2/3`. Firing co-op `CutsceneCommand` (`AllEliminated = false, LivingCount = 1`) showed `GameOverCard` (`WatchCctv` visible, `Menu = "Leave shift"`), survived `SimulateHourTick(2)` (`goVis = true` at `dt = 0.00..1.30s`), then auto-closed at `dt = 1.55s` (~4.05s after card open). |
| **Test H — Death/Fail & H3 Post-Shift Guard** | **PASS** | Reaching 3 strikes set `IsAlive = false`, `Phase = "ShiftEnded"`, `HrpAnchored = true`, `HrpY = -250`, paid `35` Moon Coins, and showed `GameOverCard` (`"Incident report"`, `"Bag Strange Items"`, `"01:00"`, `"+35"`, `Restart`, `Menu`). Calling `ReportViolation`, `TriggerStoreWideBreach`, and `AddStrike` during `ShiftEnded` left `ProfileTotalStrikes = 4`, `TotalTeamStrikes = 3`, `StoreWideBreaches = 1` unchanged. |
| **Test I — Restart, Dawn Clear, Return & H1/H3** | **PASS** *(see note)* | `RestartShift` reset `Phase = "ActiveShift"`, `Mistakes: 0/3`, `GameOverVisible = false`. `FinishByDawn` paid `MoonCoins: 35 → 165` and displayed `ShiftSummaryCard` (Grade `B`, `Next Shift`, `Menu`). `ReturnToMenu` restored `TitleMenu`, `HrpAnchored = true`; `TestH3Guard` in `TitleMenu` left strikes unchanged. *Note on H1:* sole/last-participant `ReturnToMenu` was verified live; multi-client `RemoveParticipant` with remaining living teammates requires ≥2 live clients and was not tested in single-client Studio Play. |

---

## 3. Mobile Device Simulator Audit (C4 `ViewportFit` & Visual Inspection)

- **Game Settings:** `StarterGui.ScreenOrientation = Enum.ScreenOrientation.Sensor`
- **Inset Behavior:** `GuiInset = (0, 58)` on simulated notched phone. `MoonMartTitleMenu`, `MoonMartHUD`, `MoonMartCutsceneGui`, `MoonMartInteractUI`, and `MoonMartTodoPaper` use `IgnoreGuiInset = true` + `ScreenInsets = DeviceSafeInsets`. `MoonMartAudioMuteGui`, `MoonMartEquipmentBar`, and `MoonMartTouchHud` use `IgnoreGuiInset = false` + `ScreenInsets = CoreUISafeInsets` (playable area height `323 px` on iPhone 17 Pro, `280 px` on Galaxy A06).

| Device | Screen Res | Playable Viewport | `ViewportFit` Scales | Layout & Findings |
|---|---|---|---|---|
| **Desktop** | Studio Default | `1008.8 × 576` *(536 on Title)* | `1.0` | All panels clear. Found `CustomerDialogDock` staying visible behind `ShiftSummaryCard`, `Night To-Do` paper overlapping CCTV feed, and raw `"CAM 02  cctv.counter"` OSD label. |
| **iPhone 17 Pro** *(Landscape)* | `874 × 402` | `750 × 381` | TitleBook `0.795` · Rulebook `0.637` · LeftStatus `0.605` · GameOver `0.892` · Summary `0.590` | All 4 C4 screens fit **on-screen** with 0 text truncation. `TouchKeypad` (`56×56`) & `MuteToggleButton` (`71×44`) clear jump zone. Scaled buttons fall below 44 px height (`Summary` `100×27`, `GameOver` `196×41`, `Close [R]` `74×28`, TitleBook buttons `20–33 px`). |
| **Samsung Galaxy A06** *(Landscape)* | `800 × 360` | `705 × 338` | TitleBook `0.654` · Rulebook `0.561` · LeftStatus `0.532` · GameOver `0.785` · Summary `0.519` | `TitleBook`, `GameOverCard` (`173×36` buttons), and `ShiftSummaryCard` (`88×24` buttons) fit **on-screen** (`OffScreenCount = 0`). **Issues found:** (1) `TouchKeypad` top row (`Notes`, `Drop`, `Crouch`) sits at `y1 = -8` above `MoonMartTouchHud` (`280 px` playable height), overlapping the `00.15` celestial clock readout; (2) `"Away from counter"` truncates to `"Away from..."` in `LeftStatusBox`. |

*(Note: attempting to simulate `iphone_7` (`667×375`) deactivated back to `"default"` (`1008.8×536`, `TouchEnabled = false`) upon starting Play, so `samsung_galaxy_a06` (`800×360`, shortest height in the phone list) was used as the low-end stress test with `TouchEnabled = true`.)*

### UI & Visual Defects Discovered During Playtest
1. **`TouchKeypad` Top-Row Overflow on 360 px Phones (Galaxy A06):** `InputController.luau` sets `TOUCH_PAD_BOTTOM = 104` with a `184 px` keypad height (`288 px` above bottom), exceeding the `280 px` playable height of `MoonMartTouchHud` (`IgnoreGuiInset = false`) and overlapping the celestial clock readout.
2. **`RulebookModal` Scroll Content Bleed (`Rotation = -0.8`):** In `RulebookUIController.luau:992`, `RulebookModal.Rotation = -0.8` disables Roblox's `ClipsDescendants` clipping on `RulesScroll`, causing scrolled rules (`1..5`) to render floating above the top edge of the rulebook paper and overlap the `"Night Shift Manual"` header.
3. **Sub-44 px Touch Targets After `ViewportFit` Scaling:** `ShiftSummaryCard` (`88×24` / `100×27`), `GameOverCard` (`173×36` / `196×41`), `CloseRulebookBtn` (`65×25` / `74×28`), and `OpenBookSpread` buttons (`20–33 px` tall) shrink under Roblox's 44 px minimum touch target on phones.
4. **Untranslated CCTV Label Key:** CCTV OSD shows `"CAM 02  cctv.counter"` because `"cctv.counter"` has no entry in `en.luau`/`th.luau`.
5. **Unclosed Overlays Across Transitions:**
   - `InteractableUIController.CustomerDialogDock` remains visible behind `ShiftSummaryCard` if dialogue is open at `ShiftEnded`.
   - `RulebookUIController.RulebookModal` remains visible behind `GameOverCard`/`ShiftSummaryCard` if open when a shift ends.
   - `MoonMartTodoPaper` remains visible overlapping the right edge of the CCTV view.

---

## 4. Scene Health & Performance (`SceneAnalysisService`)

Measured during active solo shift on Desktop Playtest:

- **Frame Rate (Studio Playtest):** **`14.9 FPS`** (`30` frames over `2.01 s`). *(Measured in Studio while running Playtest + `execute_luau`; live Roblox Player typically runs higher without Studio overhead, though worth re-checking on target hardware.)*
- **Rendering (`TriangleComposition`):** **`6,648` triangles / `32` draw calls** total (`0` Shadows pass) — very lightweight compared to the ~800k triangles / ~600 draw calls reference range:
  - `Opaque`: `5,532` tris / `19` draws
  - `Transparent`: `508` tris / `8` draws
  - `Particles`: `508` tris / `1` draw
  - `UI`: `100` tris / `4` draws
- **Instance Composition:** **`24,656` total instances** (`3D Objects`: `18,630`, `Physics`: `2,681`, `UI`: `1,331`, `Values`: `766`, `Meshes`: `326`, `Particles`: `324`, `Scripts`: `147`, `Unclassified`: `142`).
- **Script, Audio & Animation Memory:**
  - Client Script VM: **`2,554,613` bytes (~2.55 MB)** (top: `FreecamScript` 219 KB, `TitleMenuController` 195 KB, `RulebookUIController` 117 KB)
  - Server Script VM: **`1,479,537` bytes (~1.48 MB)** (top: `StoreDutyService` 387 KB, `NpcDirectorService` 110 KB, `i18n.th` 83 KB)
  - Audio Memory: **`8,536,470` bytes (~8.54 MB)** (`SoundService.MoonMartAudio` 4.60 MB + `HumanoidRootPart` default character sounds 2.73 MB)
  - Animation Memory: **`139,675` bytes (~140 KB)**
- **Unparented Instances:** **`14`** on Client (mostly core `PlayerModule` `ClickToMoveDisplay`/`ControlModule` + 1 each in `AtmosphereAudioController` and `CctvSpectatorController`) and **`2`** on Server (`DoorService`, `PlayerModuleEventBus`) — healthy, no signs of instance leaks.

---

## 5. Environment & Repo Sync Warnings

1. **6 scripts differ between `E:\MoonMart\src\` on disk and the open Studio place (`placeId: 134301890504397`):**
   - `src/shared/UI/Theme.luau` — disk (268 lines) adds `Cream`, `StripPaper`, `TextLink`, `PaperStrip`; Studio (131 lines) does not have them yet.
   - `src/shared/Constants.luau` — disk has Rule 4 hidden dumpster timer (`DumpsterNoLookGraceSeconds` / `2s` / `4s`); Studio still has `DumpsterNoLookBackSeconds = 10`.
   - `src/shift/server/Services/RuleEngineService.luau` — disk uses the new Rule 4 grace window; Studio still uses `10s`/`14s`.
   - `src/shift/client/Controllers/RulebookUIController.luau` — disk hides the Rule 4 dumpster countdown banner; Studio still checks `DumpsterNoLookSec`.
   - `src/shared/i18n/en.luau` & `src/shared/i18n/th.luau` — `rule.04.desc` differs between disk and Studio (both have 423 keys in Studio).
2. **Pre-existing Temp QA Bridges Active in Studio:** `ServerScriptService._TempQaServerBridge` and `StarterPlayer.StarterPlayerScripts._TempQaClientBridge` remain `Enabled = true` in the Studio place and should be removed or disabled before publishing.
