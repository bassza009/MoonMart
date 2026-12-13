# Round 2026-12-04 (b): jump scare variant C, health warning, red light = hunt only

**Request (user, Thai):** put variant C of the close-face jump scare into the map, update the codex, and add a warning about flashing lights and heart conditions. A ninth point came up during the grill: remove the normal red light and keep only the special one.

**Background:** docs/18 built the new Shift Haunter rig. The user then asked to see the face up close in the jump scare, with no hands in the way. Three variants were rendered from the player's view: `model/ghosts/special/review/pov_variant_{A,B,C}.png/.mp4`. The user picked **C**.

**Variant C:**
- No grab: the arms fling wide, out of frame.
- The face rushes in to about 0.7 stud.
- It stares: the neck cracks in held jerks while the jaw unhinges in 5 steps (0.56, 0.72, 0.88, 1.04, 1.18 s) and the tongue writhes.
- At 1.26 s it snaps forward and the camera drops through the teeth into the throat.
- The timings match the current clip, so the server and SFX don't change: 2.3 s in all, strobe until 1.26, black 1.55–1.68, jaw shut 1.86.
- The prototype script is in the session scratchpad as `povvar.py`; its `scare_c()` / `camera_locked()` are the reference.

## Locked decisions (grill, 2 rounds, all recommended answers accepted)
| # | Topic | Decision |
|---|---|---|
| 1 | Studio rollout | Upload the new mesh (39,844 tris) and its 10 textures to the user's Roblox account, import as `ShiftHaunterMesh`, apply the runtime patches (Game QA first), play-test. **Saving the place is still asked separately.** |
| 2 | Anim blend | Variant C replaces the `JumpScare` action in `shift_haunter_anim.blend`, with a `.bak` first. The other 8 actions stay untouched. C stays editable on the Rigify controls. |
| 3 | C framing | The camera stops 0.8 stud from the front teeth, not 0.7, so the eyes stay in frame at the full unhinge. |
| 4 | Where C plays | Everywhere the `JumpScare` clip plays: the strike-3 bite (after the stare and "กฎ...ก็ต้องเป็นกฎสิ") and a catch in the red-light hunt. |
| 5 | Codex | "Codex" = the in-game Rulebook → Index, Shift Haunter entry. Rewrite the end of its story (TH/EN) for the new bite: it lunges into your face, its neck cracks, its jaw unhinges step by step, then it bites. The photo becomes the new mesh on its own (IdleStanding). |
| 6 | Warning: when | Full-screen card on the loading screen (`MoonMartLoadingScreen`), on every join, before the title menu. TH/EN follows the language setting. The "เข้าใจแล้ว / I understand" button unlocks after 3 s. |
| 7 | Warning: text | TH: "คำเตือนด้านสุขภาพ — เกมนี้มีแสงกระพริบเร็ว ภาพตกใจ (jump scare) และเสียงดังกะทันหัน อาจกระตุ้นอาการชักในผู้ที่ไวต่อแสง และไม่เหมาะกับผู้ที่มีโรคหัวใจ หากเวียนศีรษะ ตาพร่า ใจสั่น หรือรู้สึกไม่สบาย ให้หยุดเล่นทันที เปิด 'ลดแสงกระพริบ' ได้ในการตั้งค่า" / EN: "Health warning — This game contains rapid flashing lights, jump scares and sudden loud sounds. It may trigger seizures in people with photosensitive epilepsy and is not recommended for people with heart conditions. If you feel dizzy, have blurred vision or palpitations, or feel unwell, stop playing immediately. You can turn on Reduce Flashing in Settings." |
| 8 | Reduce Flashing | New toggle in Settings → Graphics, off by default, plus a button on the warning card that turns it on. When on: the jump scare strobe becomes a steady dark-red tint, the rule-break light flicker dims slowly instead of flickering, and the ballast sputter stops. When off, nothing changes. |
| 9.1 | Red light | The "normal" red light (the stock-crate ritual: crates onto the red pads in 45 s) is removed. Every red light is now the "special" one, the Shift Haunter hunt. |
| 9.2 | Normal schedule | Nights 1–4: no hunt. Night 5: one guaranteed hunt (again if the team replays night 5). Night 6+: rare. "Night" = the team's fewest shifts cleared + 1 (NightPacing). |
| 9.3 | "Very rare" | One roll at shift start, 5 % (about 1 in 20 shifts). This covers Normal night 6+ and Nightmare/Endless from night 1. At most one hunt per shift. Nightmare and Endless get no night-5 guarantee. |
| 9.4 | Start time | Random between 02:00 and 04:00, so it ends before 06:00. Hunt length unchanged (Normal 45 s, Nightmare 30 s). |
| 9.5 | Rule 10 + Index | Rule 10 "Light Signals": the red line becomes "Red: it is hunting. Follow the temporary rules."; its Nightmare twist becomes "The red-light hunt can come from the first night." The Index entry keeps the Id `RedLightStockRitual` (save data and the 42-entry count stay), with a new summary/story/tip about the hunt (TH/EN). |
| 9.6 | How much to remove | Delete the ritual code (`StoreDutyService:StartRedLightRitual` and the director paths into it), the red floor pads in Studio, its Todo line and tutorial text. `RedLightHunt` and the blue light stay. Game QA reviews first (shared `src`). |

## Facts found during the grill
- **Codex:** the title notebook's Codex tab is now "สมุดกฎ / Rulebook", with Rules | Index sections (docs/17).
  - The Index is `src/shared/Config/IndexConfig.luau` with texts `index.<Id>.*` in `src/shared/i18n/{en,th}.luau`.
  - The Haunter photo is `Shared.ShiftHaunterMesh` posed with `IdleStanding` (`src/shared/UI/IndexBook.luau`).
- **Red light today:**
  - `EventsConfig.RedLightStockRitual` (MinHour 1, weights per hour, 45 s, Nightmare 30 s) is rolled by `EventDirectorService`.
  - In `TriggerEvent`, `Constants.RedLightHunt.Chance` (0.2) makes it the hunt (`RedLightHunt.Start(duration)`); otherwise `storeDutyService:StartRedLightRitual(duration)` runs.
  - Rule 10 (`rule.10.*`) text: "Blue: avoid customer faces. Red: place crates on pads quickly."
- **Modes:** Normal, Nightmare, Endless (`Constants.DifficultyMultipliers`). Night pacing: `Constants.NightPacing`, `NightPacing.luau`.
- **Flashing effects:**
  - The jump scare strobe (`CutsceneController`, step `floor(t*24) % 3`).
  - The rule-break light flicker (`AtmosphereAudioController:TriggerRuleLightFlicker`).
  - The ballast sputter (`AmbientFlicker = "BallastSputter"`).
  - The server side in `GhostScares.luau`.
- **No health warning** existed before this round.

## Build order
1. Blender:
   - Bake C into `shift_haunter_anim.blend` (`.bak` first) with decision 3's framing.
   - Re-export `out/ShiftHaunterRig.luau` and check it.
2. Game QA: send the list of shared `src` edits and wait for the go-ahead.
3. Upload the mesh + 10 textures (decision 1), then import `ShiftHaunterMesh` in Studio (back up the old one).
4. Code:
   - Rig runtime (RUNTIME_PATCHES.md).
   - C camera in `CutsceneController`.
   - Warning card and Reduce Flashing.
   - Red light = hunt only, with the schedule.
   - Rule 10, Index and i18n texts.
5. Sync to Studio, then play-test:
   - the jump scare from both strike 3 and a hunt catch;
   - the warning card in TH and EN;
   - Reduce Flashing on and off;
   - the hunt schedule on night 5;
   - the Index pages.
6. Ask before saving the place.

## As built (2026-12-05)
- **Assets** (`model/ghosts/special/exports/ghost_shift_haunter_rig_asset_ids.json`): 10 textures, plus model `ShiftHaunterRig2026b` = 129304657540164. The first upload (126594384920570) lost its `Head` bone: Roblox's importer turns a mesh named like a bone into a rigid MeshPart on a Motor6D. The head mesh is now exported as `HeadMesh`.
- **Colours:** teeth (162, 140, 115) and tongue (56, 29, 30) had been written as linear values; they are now sRGB. Eyes stay Neon (150, 8, 10).
- **Studio model:** `ReplicatedStorage.Shared.ShiftHaunterMesh` is the 2026b import:
  - 65 bones; package link removed.
  - SurfaceAppearances on Body, HeadMesh and Cloth; hair uses its cards map with AlphaMode Transparency.
  - Pre-scaled ×0.03037, so ArmL–ArmR is 3.037 studs and the model is 9.46 studs tall.
  - The old mesh and the broken first import are kept in `ServerStorage.HaunterBackup_20261205`.
- **Rig data:** new landmarks `Eyes`, `TeethUpper` and `TeethLower` (`haunter_rig_luau.py`) for the C camera.
- **Jump scare C** (`CutsceneController:PlayJumpscare`):
  - The view is levelled and only trembles; it never rides the hands.
  - The frame point is the midpoint of the eyes and the lower front teeth. It lands 0.95 stud from the teeth and creeps to 0.80.
  - From 1.20 s the frame moves to the gape, then the camera is pushed into the throat.
  - The face is posed with its Face landmark on the anchor, corrected by last frame's Face→frame-point offset.
- **Reduce Flashing:**
  - The jump-scare strobe becomes a steady `DriedBlood` tint (0.70).
  - `PlayPrankItemScare`'s `OccultFlash` becomes a fading dark-red veil.
  - Also gated (Reduce Flashing session): the rule-break flicker (it dims slowly), the ballast sputter, and the CCTV static burst.
- **Warning card** (`MoonMartLoadingScreen`):
  - Text starts from the Roblox locale and follows the game locale once the client has booted.
  - The loading screen holds at 100% until the card is accepted.
  - The Reduce Flashing button applies through `SettingsPanel` after `ClientBooted`, and re-applies once if the first profile load turns it back off.
- **Red light schedule:** `EventDirectorService:RollRedLightHunt()` runs at 00:00; `TryStartPlannedRedLightHunt()` runs on each director tick.
  - It gives up at 04:30, or once spawning has closed.
  - A blue light or outage delays it.
  - There is no ritual fallback.
- **Scream:** `RedLightHunt.startChase` plays a 1.2 s Scream when a patrol, search or curious stare turns into a chase.
- **Studio sync:**
  - Studio was behind the repo in many files that other sessions changed and never pushed. Only this round's hunks were merged onto Studio's copies (`studio_backup/2026-12-05_docs19_push`; Studio's copies before the push are in `studio_backup/2026-12-05_docs19_studio_before`).
  - Studio's `SettingsPanel`, `Types` and `ProfileStoreService` are the older ones (no persistence), so Reduce Flashing there is session-only until the repo's newer settings system is pushed.
  - Studio's `Constants.NightPacing` keeps EventChance {0.15, 0.35, 0.55, 0.75, 1.0} / EventGapScale {2.5, 2.0, 1.3, 1.1, 1.0}; the repo has {0.35, …} / {2.0, 1.6, …}. Which one is newer was not settled.
- **Play-test 2026-12-05:** all of these passed, with no new errors:
  - Boot: server 15 modules, client 17.
  - Warning card in EN and TH, and its Reduce Flashing button.
  - Jump scare C with Reduce Flashing on and off.
  - Hunt schedule on Normal: night 3 no hunt, night 5 hunt.
  - Scream, then a catch, then the jump scare and the summary.
- **Studio:** saved 2026-12-05 with the user's yes (Team Create, place version 450). Not published.

## Follow-up 2026-12-05: strike 3 shows the Haunter before the bite

The user's ask: on the 3rd strike the Shift Haunter should appear first, and only then go into the eating scene.

- **Placement** (`ShiftHaunterPlacement.FindSpot`, seated):
  - It tries right in front and close first (5–9 studs), then the wider front arc.
  - A spot needs a clear line from the player's eyes to its face and its chest, so it never sits hidden behind a counter.
  - If no such spot exists, it takes the nearest visible spot in any direction, and only then a hidden one.
- **Stare** (`HaunterApparitions.startStareLock`, for the seated Haunter aimed at the local player):
  - The camera turns onto its face over 0.5 s and holds there.
  - The player is anchored.
  - A dim red `StareLight` (2.4, range 10) lights its face.
  - The client preloads `ShiftHaunterMesh` at start, so it shows at once instead of 1–2 s late.
- **Bite:**
  - `StrikeService` passes `HaunterAnchor` (from `ShiftHaunterEncounter.GetAnchor`) in the jump scare payload.
  - `CutsceneController.PlayJumpscare` unbinds the stare lock and hides the seated model.
  - The lunge starts from the seated face, and the bite plays from there.
- **Play-test** (player behind the cashier counter):
  - The Haunter sat in the open walkway 12 studs ahead, fully visible about 0.6 s after the strike.
  - It stared for about 2 s, then lunged into the bite.
  - There were no new errors.
  - One pale frame shows before its skin is applied.
- **Studio:** pushed as hunks (`studio_backup/2026-12-05_strike3_push`; Studio's copies before the push are in `studio_backup/2026-12-05_strike3_studio_before`). Saved 2026-12-05 with the user's yes (Team Create, place version 453). Not published.
