# Round 2026-12-06: red light after the Relic, door chime, Shift Haunter poses, eaten to the legs

Locked with the user through a grill-me interview on 2026-12-06. List 1 (sections A–D) took 14 questions, with every recommended answer taken except Q8. List 2 (sections E–L) took Q15–Q21, with every recommended answer taken except Q15. Build what this file says; don't re-ask these points.

User's list (translated):
- **Fix:** the red light should start about 10 s after a player picks up the Relic, and the Shift Haunter should only ever appear at the shop's front door.
- **Fix:** the front door chime sounds only when NPCs walk through. For players the door just slides open and shut with no chime. Count every entity, but ghosts keep their odd chime, and give the chime a cooldown, because NPCs walking in one after another make the chimes overlap.
- **Add:** Shift Haunter animations and poses:
  - clinging to the ceiling;
  - clinging to a shelf;
  - a jump scare when a player absent-mindedly turns to look at the trash bin (its face up close). This is built around the chance that the player looks; if they never look, it stays there about 20 s.
- **Add (the key one):** when a teammate reaches 3 strikes, the Shift Haunter eats them until only the legs are left. The legs drop to the floor in blood; a trash bag picks them up and the mop cleans the blood. The same move is used near the end of the story, when the trainer breaks a rule.

## What exists today (read before deciding)
- **Red light** (`RedLightHunt.luau`, `EventDirectorService:TryStartPlannedRedLightHunt`): planned per shift by docs/19. Normal has none on nights 1–4, is guaranteed on night 5, and has a 5% chance per shift from night 6. Nightmare and Endless have a 5% chance from night 1. It starts between 02:00 and 04:00 and gives up at 04:30. When it starts, it spawns the Relic in a random back room (Stockroom / EmployeeRoom / StaffRestroom / Corridor / RearExit) and the yantra circle on the sales floor. The Haunter spawns somewhere no player can see, as far from everyone as it can find (`pickSpawn`).
- **The 03:00 delivery Relic** (`StoreDutyService.grant0300DeliveryRelic`) is only a counter, not an object anyone holds.
- **Door sounds:**
  - `DoorService` plays the slide sound (`SfxCrateSlide`) whenever the sliding front door opens or shuts, for anyone.
  - The chime (`SfxDoorChime`) is fired only by `NpcDirectorService` when an NPC reaches the `FrontDoor` node. Its pitch depends on the NPC: normal 0.88–0.94, prank ghosts 0.90, the relic ghost and its fakes 0.72, the real monk/manager 1.05.
- **Haunter clips** (`Config/ShiftHaunterRig.luau`): IdleStanding, IdleTwitch, IdleSeated, Walk, Run, LungeBite, JumpScare, MouthScare, Scream. `shift_haunter_anim.blend` holds the user's hand edits and is never written to.
- **Sightings** (`ShiftHaunterEncounter`, `HaunterApparitions`): each player gets one every 2–4 min. It stands far off in the store or knocks on the shop window from outside. Looking straight at it plays a sting and it vanishes; otherwise it leaves after `VisibleSeconds`. There are none during the red light.
- **Rule 4** (`RuleEngineService:StartDumpsterNoLookBack`): after the 03:00 dump, a hidden window (1 s grace, then 2 s; Nightmare 0.3 s / 4 s) in which looking back at the dumpster counts as a breach.
- **Strike 3:** the victim sees the Haunter sitting, then the first-person bite (docs/19 variant C).
- **Tutorial ending** (docs/23 E): the new `GrabPull` clip bites พี่แอน's shoulder and yanks her down behind the counter. Its head rises over the counter edge, then cut to black, then the manager talk.

## A. Red light starts after the Relic
1. **The Relic comes first (Q1).** On a shift that rolled a red light, at its planned time (02:00–04:00 as now), the Relic appears in a random back room with **no red light yet**. A player picks it up, then **~10 s later** the red light starts. The yantra circle appears with the red light, and the Relic must still be put on the circle before the light ends, as now.
2. **Nobody picks it up (Q2):** after about 2 game hours (about 3 real minutes) the red light starts by itself. The Relic stays where it lay and still has to reach the circle during the red light. Night 5 keeps its guaranteed red light.
3. **How players learn it's there (Q3):** sound in the world only. When it appears there is one heavy thud from the back of the store, and the Relic gives off a faint whisper that can be heard close by. No text on screen.
4. **The 10 s fuse (Q5):** for the first ~7 s the AC hum fades. In the last ~3 s the lights flicker 2–3 times, then red. Reduce Flashing (docs/19) tones the flicker down.
5. **The Haunter comes in through the front door (Q4):** when the light turns red it stands still **outside the front glass** for about 3 s. Then the sliding door opens by itself with the Haunter's chime (B) and it walks in and starts hunting. Anyone at the counter sees it coming. It never spawns anywhere else.

## B. Front door chime
1. **When (Q6):** the chime sounds when **anyone** crosses the doorway, in or out: players, NPCs and ghosts, like a real convenience-store sensor. Standing near the door without crossing makes no chime. The door's slide sound stays as it is.
2. **Which chime (Q7):** each NPC keeps its current pitch, so prank ghosts still blend in (0.90), the relic ghost and its fakes stay low (0.72) and the real monk/manager stay bright (1.05). Players and normal customers get the normal chime. The **Shift Haunter** gets the lowest, 0.55, when it walks in for the red light.
3. **Cooldown (Q8, the user's pick):** **1.5 s for every chime, ghosts included.** A second crossing inside 1.5 s gets no chime, so a ghost walking in right behind a customer can go unheard.
4. The chime moves out of `NpcDirectorService`'s per-path callbacks into one doorway sensor, so it is never fired twice for one crossing.

## C. Shift Haunter poses
1. **Ceiling and shelf (Q9):** two new **sighting** variants join the existing pool (standing far off, window knock):
   - **Ceiling:** clinging upside down to the ceiling over an aisle or corridor, its head turned to face the player.
   - **Shelf:** crouched on top of a shelf, peering down over the edge.

   Same rules as other sightings: looking straight at it plays the sting and it vanishes; no strike; none during the red light.
2. **Trash-bin face scare = rule 4 (Q10):** after the 03:00 trash dump, the Haunter stands right behind the player at the dumpster, face close. A lure tempts the player to turn: the bin lid creaks, or a whisper calls their name.
   - Turning to look shows its face up close: a jump scare **plus the rule 4 strike**.
   - If they never look, it stays **about 20 s**, then leaves.
   - Rule 4 checks for a look-back for those whole ~20 s, not just the old 2 s window.
3. **New clips** are keyed by Claude on the Rigify rig in a **separate blend copy**, never in `shift_haunter_anim.blend` (same rule as `GrabPull`, docs/23). Each clip gets a rendered contact sheet for the user's OK, then is merged into the rig data without dropping the user's clip edits. Clips needed: ceiling cling (idle), shelf perch (idle), the close face for the trash-bin scare (can reuse `MouthScare`/`JumpScare` if they read right), and the eat (D).

## D. Eaten to the legs (strike 3 and the tutorial ending)
1. **Who sees what (Q11):**
   - **The victim** keeps docs/19's first-person sequence (seated Haunter, then the variant C bite), then goes to CCTV spectating as now. The seated beat is now the free-look version in E (no camera lock).
   - **Everyone else in the store** sees the Haunter grab the victim's character and eat it from the head down in third person. The legs drop to the floor in a pool of blood.
   - Solo play has nobody watching, so this only shows in co-op (and in the tutorial ending, below).
2. **Clean-up = rule 2 work (Q12):**
   - The legs are picked up with a **trash bag** and thrown in the **back dumpster**, like other bagged trash.
   - The blood is a spill the **mop** cleans.
   - Left too long (the same time as the other rule 2 messes), it is a rule 2 strike for the team.
3. **Gore level (Q13), Mild as locked in the character-sculpt plan:**
   - The legs are the victim's own pair from the hips down, in their pants and shoes.
   - The cut at the top is soaked dark in blood, with no bone or flesh detail.
   - The blood pool sits around them.
4. **Tutorial ending (Q14):** replaces `GrabPull` in docs/23 E.
   1. After พี่แอน hands the Relic to the fake manager, the Haunter eats her **in front of the player**, and her legs drop.
   2. Its face stares at the player: "กฎ..ก็ต้องเป็นกฎสิ".
   3. It vanishes.
   4. A task note appears: "เก็บกวาด". The player bags her legs and mops the blood, which also teaches the clean-up.
   5. Cut to black, then the manager talk.

   docs/23 E steps 5–8 change to match. This replaces docs/23 E's camera-locked "face to face" beat 5 (`GrabPull`) and beat 6 (wet sounds behind the counter).

---

# List 2 (same day, Q15–Q21)

User's list 2 (translated):
- **Fix:** stop locking the camera onto the Shift Haunter when a player breaks a rule. Instead, its sound should come from the direction where it appears.
- **Fix:** if you die in the first shift, you die straight away in the next one.
- **Fix:** the CCTV ghost should turn every other camera to static you can't watch, except the camera it is in.
- **Fix:** the mobile buttons are too easy to press.
- **Fix:** multiply the event rate by the number of players.
- **Add:** a data storage system for online play.
- **Add:** a log, ready for a future leaderboard, of the player with the most days played and the player with the most money.
- **Add (sent during the grill):** put the anomaly item models in the game; it still uses red circles.

## What exists today, list 2 (read before building)
- **Strike 3:** `StrikeService:AddStrike` calls `HaunterEncounter.BeginStare`, which seats a Haunter near the player. `HaunterApparitions.startStareLock` then:
  - anchors the player's root;
  - turns the camera onto its face over 0.5 s and holds it there;
  - lights the face red.

  "กฎ..ก็ต้องเป็นกฎสิ" plays at 0.3 s through `PlayVoiceLine` in `SoundService`, so it has no direction. Three seconds later the `CutsceneController` bite aims the view at the seat (`HaunterAnchor`) and the face rushes in. Strikes 1–2 have no Haunter: customers stare with red eyes (`TriggerViolationStare`), the lights flicker and the strike voice plays.
- **Strikes between shifts:** `StrikeService:ResetForNewShift` (called from `resetAllShiftServices`) re-registers every player as alive, so the server code doesn't show the die-next-shift bug.
- **CCTV ghost** (`LensPhantom.luau`, event `CctvMandatoryPhantom`):
  - it stands in front of one camera, face tilted up into the lens, visible only on the feeds;
  - 4 s on its feed means it bursts out of the screen plus a `CctvLensStare` strike;
  - switching away makes it hop to another camera ~4 s later (Nightmare 2 s);
  - not opening the cameras is safe.
- **Mobile:**
  - `PromptUIController` cards call `InputHoldBegin` on touch-begin, and most prompts have `HoldDuration` 0, so they fire on first touch. A camera swipe that starts on a card triggers it.
  - The `InputController` touch HUD has Sprint/Crouch (hold or toggle), Rulebook/QuickPing and the Flashlight/Glasses/PutBack/Drop bar.
- **Anomalies:**
  - `StoreDutyService:SpawnAnomaly` without a template builds `ActiveAnomalyOrb`, a 1.5-stud Neon ball: dark red (95, 25, 35), or purple and hidden for glasses-only. That is the "red circle".
  - Dropped stock uses the product's own model.
  - Six anomaly models are exported in `model/items/anomalies/exports` (fbx, glb and preview each). Only `item_trash_bag_bloody` is in Studio (`ServerStorage.AssetTemplates.Anomalies`, checked 2026-12-06).
- **Events** (`EventDirectorService:TryScheduleNextEvent`):
  - minimum gap of 44 s before 03:00 and 20 s after, × NightPacing `EventGapScale`;
  - then a 0.30 / 0.42 roll × `EventChance`;
  - `PlayerScaling` in `EventsConfig` only reweights which event is picked, not how often one fires;
  - `GetMaxConcurrentEvents` is 1, or 2 for a party of 3+ from 03:00.
- **Saving:** `shared_server/ProfileStoreService` wraps `lm-loleris/profilestore` (wally.toml server dependency, 1.0.3), which it expects at `ServerScriptService.ServerPackages.ProfileStore`. That folder isn't in the place (checked 2026-12-06), so every server, live ones included, runs the in-memory mock and nothing persists.
- **Stats:**
  - `EndingService` adds 1 to `Stats.ShiftsCleared` or `ShiftsFailed` per shift.
  - Endless nights roll over inside one shift (`ShiftStateService:AdvanceClock`) and aren't counted.
  - `MoonCoins` is the spendable balance (`AddMoonCoins` from `EndingService` and `IndexService`).

## E. Strike 3 without the camera lock (Q15, the user's pick)
1. On a 3rd strike the seated Haunter still appears (`BeginStare`), but the camera is never turned or held, and the player isn't anchored. For the ~3 s they can **look around and walk**. They are already out (`IsAlive` false), so nothing they do counts.
2. **Its sound comes from where it sits:**
   - "กฎ..ก็ต้องเป็นกฎสิ" (same DSP as now) plays as a 3D sound at its head;
   - low breathing comes from the seat;
   - so the player finds it by ear. The red face light stays.
3. At the bite the view snaps toward its seat and it lunges from there, as now (`CutsceneController` already aims at `HaunterAnchor`). If the player walked off, the rush still starts from the seat.
4. Red-light instant catches don't change (no stare).

## F. Die in one shift, die at once in the next (bug)
Not a design point. The server resets strikes correctly, so the cause is likely one of these:
- client state left over from the bite (the root anchored and parked at y −250, `CctvSpectatorController` or `CutsceneController` flags);
- a path that starts the next shift without `resetAllShiftServices`.

Build: reproduce it in Play (die in shift 1, then start shift 2, solo and co-op), find the cause and fix it.

## G. CCTV ghost static (Q16)
1. While the lens ghost is up, **every other feed is pure static with a hiss, no picture**. Only its feed is clear.
2. It still hops ~4 s after a viewer switches away (Nightmare 2 s), and the clear feed moves with it. The static feed you just switched to can turn clear with it standing there.
3. The 4 s stare, burst-out and `CctvLensStare` strike don't change. Not opening the cameras stays safe.
4. Dead spectators see the same static; it never strikes them.
5. Update the Index tip (`index.CctvMandatoryPhantom.tip`, th and en) to mention the static.

## H. Mobile taps (Q17)
1. Every touch button and interaction card acts **on lift-off**, only when the finger lifts on it. A drag (moving off it, or past ~12 px) cancels, and the swipe turns the camera instead.
2. Actions that can cost a strike or can't be undone also need a **~0.4 s hold ring on touch**:
   - giving or refusing an item to an NPC;
   - bagging;
   - the back door;
   - checkout;
   - the Relic.

   Keyboard and gamepad are unchanged.
3. Sprint and Crouch stay instant (hold or toggle as set).

## I. Anomaly item models (Q18)
1. The Neon ball goes. Each random anomaly is one of **4 models at random**, lying on the floor where the ball was:
   - the cursed doll;
   - the unlabeled raw meat;
   - the wet mystery box;
   - the bloody trash bag.
2. Bagging, the red smoke aura and the 65 s timer stay. Glasses-only anomalies use the same models, hidden to the naked eye (`IsHiddenInNakedEye`), the way dropped stock already works.
3. The body bag and the red-barcode product are kept for their own events.
4. Needs uploading the doll, meat and box meshes as new assets (ask before each upload). Build their templates in `ServerStorage.AssetTemplates.Anomalies` like `item_trash_bag_bloody`.

## J. Event rate × players (Q19)
1. Event frequency by party size: **×1 solo, ×1.6 for 2, ×2.1 for 3, ×2.5 for 4**. The minimum gap between events is divided by it, and the NightPacing scales still apply on top.
2. Max events at once from 03:00: **1 solo, 2 for 2–3 players, 3 for 4**. Still 1 before 03:00, and while NightPacing `TwoEventsFromNight` is 0.
3. The per-event `PlayerScaling` weights stay as they are.

## K. Online save (Q20)
1. Install `lm-loleris/profilestore` 1.0.3 (the version wally.toml names) from its official source into `ServerScriptService.ServerPackages.ProfileStore`, in the shift place and the lobby (both project files map `ServerPackages`). **Ask before downloading.**
2. What's saved and the schema don't change. The mock stays only as the fallback when Studio has no API access.
3. To test saves in Studio, the user turns on Game Settings → Security → "Enable Studio Access to API Services".

## L. Leaderboard log (Q21)
1. Two scores, kept in the profile and in two `OrderedDataStore`s keyed by UserId (e.g. `MoonMart_LB_NightsSurvived`, `MoonMart_LB_CoinsEarned`), updated at each shift end. No board on screen yet.
2. **Days = nights survived:** each cleared shift counts 1, and each Endless night survived counts 1. This is a new `Stats.NightsSurvived`, counted at the Endless rollover and at a cleared end.
3. **Money = lifetime coins earned:** a new `Stats.CoinsEarned`, added in `AddMoonCoins`. Spending never lowers it.
4. Build default (not asked): the schema migration seeds existing profiles, so early players aren't zeroed: `NightsSurvived` from `ShiftsCleared`, `CoinsEarned` from the current `MoonCoins`.

## Open for the build
- The thud, whisper and lure sounds come from the Creator Store only (sound-source rule), and so does E's breathing.
- Clip keying needs the user's OK on each contact sheet before merging.
- I: each new mesh upload needs the user's yes first.
- K: downloading ProfileStore needs the user's yes first.

## List 2 build status (2026-12-06)
All of E–L is in the repo and pushed to Studio, and the place is saved (Team Create version 496, 2026-12-06). Pre-edit copies: `studio_backup/2026-12-06_docs24_list2_repo_before/` and `studio_backup/2026-12-06_docs24_F_before/`.

**Checked in Play (solo):**
- **E:** the 3rd strike shows the seated Haunter, the player stays unanchored for the 3 s stare, the bite fires at 3.0 s, the body parks at 3.25 s and the shift ends at 5.4 s. No script errors. The 3D voice and breathing (`SfxHaunterBreath`, Creator Store 9113983944) were not listened to.
- **G:** with the ghost on CAM 04, CAM 01–03 are pure static (`IsFeedJammed` true) and CAM 04 is clear. Staying on CAM 04 gave the `CctvLensStare` strike. The ghost itself didn't show in the one capture (probably already bursting out); the hop and the dead-spectator view weren't checked.
- **I:** all 4 models spawn on the floor at random (doll, raw meat, wet box, bloody bag), with no Neon ball. The glasses-only variant is hidden. Meshes: doll 128316486184749, meat 112738293032459 + shell 111618410240668, box 113892488728463 (uploaded 2026-12-06; Studio still said "content representation is being generated" for some ids during the test).
- **K:** ProfileStore 1.0.3 (Apache-2.0) is at `ServerScriptService.ServerPackages.ProfileStore`, byte-identical to the GitHub release. With Studio API access off it falls back to its own in-memory mock ("data will not be saved"). To test real saves, turn on Game Settings → Security → "Enable Studio Access to API Services". **The lobby place still needs the same ServerPackages copy** when it's next opened.
- **L:** profile schema 4 has `Stats.NightsSurvived` and `Stats.CoinsEarned`; the migration seeds them from `ShiftsCleared` and `MoonCoins`. Stores: `MoonMart_LB_NightsSurvived`, `MoonMart_LB_CoinsEarned`. The OrderedDataStore writes weren't checked (no API access in Studio).

**Not checked in Play:**
- **H:** touch can't be driven from Studio's MCP. `Shared.UI.TouchTap` (lift-off, 12 px drag cancel, 0.4 s hold ring) is wired into `PromptUIController`, `InteractableUIController`, `CounterCheckoutController`, `PocketController`, `EquipmentViewController`, `TodoPaperUIController` and `InputController`. Test on a phone or with the Device Simulator.
- **J:** the solo cap reads 1. The 2–4 player rates (×1.6 / 2.1 / 2.5; they shorten the gap and raise the roll chance) and caps (2 / 2 / 3 from 03:00) need a multi-client test.

**F: not reproduced.** Three solo runs started the next shift alive with 0 strikes and stayed alive 12–30 s into ActiveShift:
1. strike-3 death, then "เริ่มใหม่" (continue vote);
2. strike-3 death, then หน้าหลัก → Start Shift;
3. death while on the CCTV, then "เริ่มใหม่".

The server resets look right on every path. Two defensive resets went in:
- `CctvSpectatorController` now also resets on `WaitingForPlayers`. Restart, continue and menu start all pass through it, so a dead spectator can't carry the CCTV view into the next shift.
- `StrikeService:ResetForNewShift` clears `instantDeath`.

The co-op path (die while a teammate survives to dawn, then continue) still needs a 2-player test. Repro steps from the user would help: solo or co-op, Studio or live, and which button started the next shift.

**Studio vs repo:** Studio's `StrikeService` has LF line endings (the repo file is CRLF); the content is the same. `CutsceneController` in Studio differs from the repo by a peer's change (left alone).
