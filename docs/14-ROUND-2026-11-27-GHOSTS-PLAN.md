# Round 2026-11-27 (b): the five ghosts that only stood still

Locked with the user through a design interview on 2026-11-27, after round 12's package 5. Build what this file says; don't re-ask these points.

## Where they stood before this round
All five already appear, but only as standing props (`EventCast.luau` via `NpcCastModels.Clone`) with none of their designed mechanics. Docs 05 and 07 and `NpcsConfig.RelatedRuleIds` still use the old rule numbers.

| Ghost | Cast id | Before this round |
|---|---|---|
| Unblinking stare | `Ghost_UnblinkingStare` | stands at (19.5, 3, 4.5) during BlueLightAnomaly; counts for the rule 10 look check |
| Backdoor knocker | `Ghost_BackdoorKnocker` | stands at the back door on every false (non-03:00) delivery |
| CCTV lens | `SpecialGhost_LensPhantom` | stands at (9, 3, -12.8) during CctvMandatoryPhantom, visible on CCTV only |
| Body-bag corpse | `SpecialGhost_AnomalousCorpse` | half of SpecialGhostIncursion rolls: stands at (9, 3, 4.5) |
| Former manager | `SpecialGhost_FormerManager` | the other half: stands at (29.3, 3, 41.2) |

## Decisions
1. **Penalties use the existing rules; no new rules in the book.** Knocker → RULE_05 (delivery), stare → RULE_10 (blue light), manager → RULE_01 (stay inside), body bag → RULE_02 (anomalies). The CCTV lens gets its own strike reason, like the freezer ghost's `FreezerDoorSurge`. Fix every ghost's stale `RelatedRuleIds`.
2. **Backdoor knocker:** a separate, safe "look through the peephole" action with a fisheye view of whoever is outside. The real driver looks normal; the knocker is too tall with its head bowed. Peeking is never punished. Opening the door to the knocker gives a lunge jump scare plus the rule 5 strike.
3. **Unblinking stare:** during the blue light it walks in, stands in the counter queue, and its head slowly turns to follow the nearest player. Looking at it for 1.5 s breaks rule 10 and it lunges (jump scare). It leaves when the blue light ends.
4. **CCTV lens:** it appears on one camera feed, staring into the lens. Whoever keeps watching that feed for 4 s without switching gets it bursting out of the screen (jump scare) plus its own personal strike. Switching cameras makes it hop to another feed after a few seconds.
5. **Body-bag corpse:** a body bag appears on the store floor. Someone must carry it (slow, no sprint: `Constants.BodyBagWalkSpeedMultiplier`) to the back-alley dumpster within 60 s. If it lies untouched on the floor for 15 s (`Constants.BodyBagDropAwakenSeconds`), or the 60 s run out, the corpse tears out and chases the nearest player for about 12 s. A catch gives a jump scare plus a rule 2 strike, not death.
6. **Former manager:** once a night between 05:00 and 06:00 he stands outside the front glass under the street lamp and slowly beckons. The front door slides open by itself. Anyone who steps out the front door before 06:00 is grabbed (jump scare) plus a rule 1 strike. On CCTV only his empty uniform shows.
7. **Nightmare:** the knocker copies the driver's face, so the peephole can't tell them apart and only the knock rhythm (real 2-1-2 vs the knocker's fast knocking) works. The CCTV lens hops feeds twice as fast. The body bag allows 40 s instead of 60. The stare ghost and the manager are unchanged.
8. **Build order:** one package per ghost, simplest first: 1 knocker, 2 stare, 3 CCTV lens, 4 manager, 5 body bag. Each is pushed (3-way check, other tools' edits kept) and play-tested, then the user saves before the next one starts.

## Consequences (no need to ask)
- `SpecialGhostIncursion` becomes the body-bag event only. The manager is scheduled once in hour 5 instead of rolling there.
- The lunges reuse the special-ghost scare (`GhostScares.luau` + `CutsceneController:PlayGhostScare`: 1.25 s lunge, scream, shake, no death card).
- The old static `EventCast` placements are replaced as each ghost gets its mechanic.

## Status
- **Ghost 1, the backdoor knocker (2026-11-27):** pushed to Studio and play-tested in a real shift; not saved yet.
  - Tested: Z opens the round lens and shows the tall, head-bowed knocker filling the view; Z closes it; opening the door then makes the knocker lunge, and the strike follows.
  - Fixes found while testing:
    - The prompt is now created after DoorService adds the side prompt points.
    - The Z press that opens the view no longer closes it again a frame later (deferred input events); a 0.4 s debounce covers that and double taps.
    - The orange task highlight no longer outlines cast actors (NpcId) or the delivery truck through the door.
  - Saved in place version 272.
- **Ghost 2, the unblinking stare (2026-11-27):** pushed to Studio and play-tested in a real shift; not saved yet.
  - **Arrival:** `StareGhost.luau` (new) replaces EventCast's static blue-light actor. When the blue light starts it walks in from the street through the front door, about 5 s, and takes the back spot of a free queue lane (C2_Q3, then C1_Q3, then C2_Q2), facing the counter.
  - **Head:** the Neck C0 turns toward the nearest player at 70°/s, within ±80° yaw and ±35° pitch.
  - **Leaving:** when the light ends it walks back out to the street and is removed. Shift reset cancels it.
  - **Lunge:** `RuleEngineService` adds the lunge (`GhostScares`, "ghost_unblinking_stare") when the blue-light look check reports RULE_10 on this ghost.
  - **Shared walk helper:** `CastWalk.luau` (new) walks R6 cast models (PivotTo plus swinging joints), for the later ghosts.
  - **Tested:**
    - It walked in and stood at (21, 28.4).
    - Head yaw: +47° with the player to the east, −48° to the west; it was still turning toward its 80° limit with the player behind it.
    - It left when the light ended.
    - Looking at it gave RULE_10 twice. The lunge isn't confirmed on screen, but it is the same path as the knocker's, and its model is published.
  - **Pushing:** only this package's hunks went into Studio's `RuleEngineService` and `EventCast`. Another tool's shift-closing work in the repo copies is still unpushed.
  - Saved in place version 282.
- **Ghost 3, the CCTV lens (2026-11-27):** pushed to Studio, play-tested in a real shift, and saved in place version 289 (with the dome CCTV cameras, docs/15).
  - **Push order:** another tool pushed the repo copies of EventCast, StrikeService, CutsceneController, RulebookUIController and LensPhantom first, so this package's hunks reached Studio that way.
  - **Tested:** it stood in the car park on CAM 06, visible on the feed only. After 4 s on that feed the strike landed, and it was gone from that camera.
  - **Fixes from testing:**
    - Its parts use a new `CctvOnly` attribute, handled in `CctvSpectatorController.applyCctvPartVisibility`, instead of `IsHiddenInNakedEye`, because the glasses pass made those fully transparent.
    - The floor raycast now ignores shelf and counter tops; it had once stood on a shelf.
  - **Placement:** `LensPhantom.luau` (new) replaces EventCast's static CCTV actor. While CctvMandatoryPhantom runs it stands 8–18 studs in front of one camera's lens, at the first distance with a clear line of sight from the lens to its head. It faces the camera with its head tilted up into the lens. Its parts are `IsHiddenInNakedEye`, so only the feeds show it.
  - **Burst-out:** watching its feed for 4 s (server-side, `StrikeService:GetCctvViewers()`, new) gives that living viewer the lunge plus `AddStrike(player, "CctvLensStare")`, then it hops to another camera.
  - **Hopping:** a viewer switching away from its feed makes it hop 4 s later (Nightmare 2 s).
  - **Strike name:** the client shows "CctvLensStare" as the event's title (`event.cctv_phantom.title`) in strike toasts (RulebookUIController) and on the death card (CutsceneController).
  - **Patched copies:** `studio_backup/2026-11-27_before_aura/p10_patched/` holds Studio copies with only this package's hunks, for EventCast, StrikeService and RulebookUIController.
  - **Peephole:** `StoreDutyService` adds a `PeepholePrompt` ([Z], gamepad Y) on the back door's inside prompt point (`PromptPoint_SideB`). It waits for DoorService to create that point.
  - **View:** client `PeepholeView.luau` (started by CutsceneController). The camera sits just outside the door at eye height, FOV 100, inside a round black lens (a UIStroke mask, no image). The door's own prompts are hidden locally while you look. It ends on Z / E / Esc / gamepad Y or B, the on-screen button, walking 4 studs away, 8 s, or when CCTV or a cutscene takes over.
  - **Knocker:** on false deliveries it is scaled 1.18× with its head bowed (Neck C0 −38°). In Nightmare the driver's model stands there with a box instead.
  - **Opening the door to it:** `GhostScares.Scare(player, "ghost_backdoor_knocker", "Lunge")` plus RULE_05. All five ghost templates are now published to `ReplicatedStorage.GhostScareModels`.
  - **Config:** `NpcsConfig.RelatedRuleIds` for the five ghosts now use the current rule numbers.
- **Ghost 4, the former manager (2026-11-27):** pushed to Studio, play-tested in a real shift, and saved in place version 290.
  - **Module:** `FormerManager.luau` (new, server) replaces EventCast's manager half of SpecialGhostIncursion. EventCast's SpecialGhostIncursion is now the body-bag corpse only. `EventCast.ClearAll` also clears the manager.
  - **Schedule:** the module watches the shift clock itself. Once per shift, in shift mode, he shows at a random moment 8–40% into the 05:00 hour. He is cleared when the phase leaves ActiveShift.
  - **Where he stands:** at the foot of the street lamp nearest the front door, facing the door. The spot is the first of several around the lamp from which someone just inside the door can see his head and torso (the sign pillar hides some spots). In the test he stood at (58.1, 3.1, 48.4).
  - **Look:** he slowly beckons with his right arm and tilts his head. He casts no shadow. His head and hair are `IsHiddenInCctv`, so the feeds show the uniform with its badge, tie and key ring and no head.
  - **The door:** `DoorService:SetFrontDoorHeldOpen` (new) keeps the sliding front door open while he is there. Clearing him releases it, and the proximity sensor closes the door 1.8 s later when nobody is near. `ResetForNewShift` also releases it.
  - **The grab:** any living participant past the front glass (x > 28.2, along the store front) is grabbed: the special-ghost lunge (`sghost_former_manager`) plus `ReportViolation("RULE_01")`. Then he is gone. The usual rule 1 premises check is separate; the car park is inside the premises, so stepping out the door gives one strike, not two.
  - **Tested:**
    - He appeared at the lamp, visible from inside through the open door, and the door was held open.
    - Stepping out to (31, 3, 30) made him vanish and gave RULE_01 (two test grabs gave two strikes, both RULE_01).
    - The CCTV-hidden flags were on Head, Acc_Hair and Acc_HairSide.
  - **Not checked:**
    - The door closing after he left. A queuing customer stood 7.6 studs from the door, so the normal sensor kept it open.
    - The headless look on the car-park feed (CAM 14).
    - The natural 05:00 schedule. Tests called `Show()` directly.
  - **Pushing:** Studio's FormerManager and DoorService match the repo. EventCast got only this package's hunks. Another tool's `NpcSpawningClosed` guard in the repo copy is still unpushed.
- **Ghost 5, the body bag (2026-11-28):** pushed to Studio, play-tested in a real shift, and saved.
  - **Saving:** at the user's "Save it", Studio reported no unsaved changes. Team Create had already saved everything, including the last pushes; the place had reopened at version 320.
  - **Module:** `BodyBagGhost.luau` (new, server). `SpecialGhostIncursion` is now only this event: EventCast.Show starts it, EventCast.Clear (the director's timer) runs the deadline, and ClearAll removes it.
  - **Time:** `EventsConfig` gives the event 60 s. `EventDirectorService` gives it 40 s in Nightmare, so the event card counts the same time as the bag.
  - **The bag:** built from parts, no uploads. It is a black vinyl bag with rounded ends, chest, head and foot bulges, a zip, straps and a toe tag. It appears on a clear patch of the shop floor, away from the counter and the doorway, out of everyone's sight when such a spot exists. Lying there, it twitches now and then and thrashes for the last 5 s before it wakes.
  - **Carrying:**
    - [E] on the bag ("แบกถุงใส่ศพ") picks it up. You drag it behind you, the head end in your hand.
    - The `CarryingBodyBag` player attribute makes `CameraAndMovementController` use `BodyBagWalkSpeedMultiplier` (12 → 7.2) and blocks sprinting.
    - [G] puts it down: `InventoryService`'s drop action checks the bag first.
    - If the carrier dies, hides or leaves, it drops where they were.
  - **The dumpster:** while someone carries the bag, the dumpster prompt reads "ทิ้งถุงใส่ศพ". Its trigger in `StoreDutyService.BindDumpster` throws the bag in at any hour, before the 03:00 trash duty. That ends the event and counts it as handled.
  - **Rule 5 exception (follows from the design):** opening the back door while carrying the bag is not a rule 5 breach (`StoreDutyService:OnBackdoorDoorOpened`). Otherwise reaching the dumpster outside 03:00 would always cost a strike.
  - **Waking:** after 15 s untouched on the floor, or when the time runs out (even while it is being carried), the bag thrashes for about 1 s, tears and goes flat. The corpse sits up out of it.
  - **The chase:** the corpse chases the nearest living, unhidden player for 12 s at 15 studs/s (walking is 12, sprinting 18). It re-paths every 0.35 s, through doors, and goes straight at the player when close and in sight.
  - **Ending:** a catch (3 studs) gives its lunge plus RULE_02. If it catches no one, it falls on its face and fades.
  - **Tested:**
    - The bag appeared out of sight. [E] picked it up and the walk speed was 7.2. The drag offset was as designed.
    - Someone in the session carried it out the back door at 00:00 and into the dumpster. The event ended with no RULE_05 strike, and the dumpster's text came back.
    - Left alone, it woke at 15.6 s and ran about 40 studs across the shop floor. It caught a standing player at 21 s: one RULE_02 strike, then the event ended.
    - With the only player marked hidden, it stood there for 12 s, fell and faded, and was all gone at 32 s.
    - [G] put it down behind the player, anchored, with its prompt back on.
  - **Found while testing:**
    - `Enum.Material.Paper` does not exist; the toe tag is SmoothPlastic now.
    - The first bag looked like a dumbbell; its ends are now stretched-sphere meshes, and it has a chest mound.
    - The shelves' restock prompts also use [E], and only one prompt per key shows at a time. Standing in an aisle looking straight ahead, a shelf prompt took the key. Looking down at the bag picks it up.
  - **Closed doors stop it (user, 2026-11-28: "the corpse can't walk through a closed door"):**
    - First test: the corpse walked through the shut staff-hall door (it only had its path allowed through doors), so this was changed. Doors still don't open for it.
    - Its path may still lead through a doorway. Each step it checks a 1.5 × 3 × 1.5 box round its chest, and refuses a step that would touch a door panel it isn't touching yet, or go deeper into one. Shut panels have collision on; open ones don't, so an open doorway is passable.
    - At a shut door it stands facing it and pounds on it (fists beating, a deep knock every 0.55–0.9 s at the panel) until its 12 s run out.
    - It can't catch anyone through a shut panel: a catch needs no door panel between them.
    - With no path to the target, it keeps the last path instead of heading straight at them through walls.
    - When its time runs out it falls on its face, or on its back if a wall or door is within 4.6 studs in front, or straight down if both ways are blocked.
    - **Tested:** every door shut, the player anchored 1.6 studs behind the staff-hall door (2.7 from where the corpse stopped, inside catch range). The corpse stood at the door for 9 s, nobody was caught and no strike was logged, and it fell on its back on the sales-floor side.
    - **Customers open doors:** `DoorService` opens an interior door whenever a customer comes within 7 studs. In one run a customer opened the staff-hall door just as the corpse reached it, and it caught the player through the open doorway. So a shut door is only safe until a customer walks by. The final test kept customers away from the door sensor. User: keep it that way.
  - **Nightmare, checked (2026-11-28):** triggered through `EventDirectorService:TriggerEvent` in a Nightmare shift.
    - The event card's first count was 39.5 s.
    - A carry held from 4.2 s woke on the shoulder at 40.0 s. The bag dropped beside the carrier and the corpse rose 1.1 s later.
    - The corpse chased the player into the staff hall (`(-20, 3, 0)`, through the open staff-hall door) and caught them at 45 s with RULE_02.
    - The director's card ended at 40.9 s while the corpse was still running, as designed: the event's time is up, the chase plays out.
  - **The "drop" explained (2026-11-28):** something outside the test was driving the character during these runs. It walked a carrier about 14 studs at carry speed and put the bag down; another time it walked one out to the dumpster. With the character anchored, the carry held for the full 36 s with no drop. So the earlier unexplained drop at 18 s was most likely the same outside input, not the bag's code.
  - **Redesign from the user's sketches (2026-11-28), in progress:**
    - **Writhing:** the bag is now a chain of 6 bending segments (`ReplicatedStorage.Shared.BodyBagRig`, new, used by server and client). On the floor it bends through the sketch: flat, a wave, an arch, the wave, flat, the head end curling up, both ends up. Occasional runs at first (0.55 s per pose, 60% bend); non-stop and faster in the last 5 s (0.3 s per pose); a last violent run as it tears.
    - **Carry:** over the right shoulder, a fireman's carry (feet hang in front, head down the back), welded to the carrier. The right arm is raised 70° for everyone else. Player characters are R15 with AnimationConstraint joints (Roblox's avatar joint upgrade), so the arm turns via the torso-side `RightShoulderRigAttachment`. R6 and Motor6D rigs are handled too.
    - **Own view:** `EquipmentViewController` hides the real bag for the carrier and draws a 0.45-scale copy at the top right, with the avatar's right arm reaching up to it. The held item's viewmodel is hidden while carrying.
    - **[E] clash fixed:** a lying bag within 8.5 studs now switches off nearby shelf prompts, like other floor pickups. Tested: the shelf prompts went off and E picked the bag up.
    - **Checked:** the writhe poses (side by side in Edit and live on the floor) and the shoulder drape (on a stand-in NPC model).
    - **Checked on a real player (2026-11-28):**
      - The shoulder attachment turned 70° on pickup and went back to 0 when the bag came off.
      - From outside, the bag drapes over the right shoulder with both ends down (front-right and side views).
      - The first-person copy was tuned in Play to `VM_BAG_POS` (1.2, 0.95, -1.05), tipped back 30°: the bag fills the top-right corner and the forearm reaches up to it from below.
      - The final view was checked with a test copy using identical numbers. The shipped version was captured on 2026-11-28: the dark bag runs down the right edge from the top, with the hand reaching up from the bottom right.
    - **The drop seen once:** it did not happen again in three long carries (25 s watched; twice held until the 60 s deadline, when the bag woke on the shoulder as designed). The server now drops it only after the carrier has been invalid for 0.4 s, unless they left or lost their character.
    - **Pushed to Studio:** `BodyBagRig` (new), BodyBagGhost and EquipmentViewController. Studio's EquipmentViewController matched the repo apart from these changes.
  - **Pushing:** all files match the repo except `InventoryService`, which got only this package's hunk. Another tool's StockCrate change in the repo copy is still unpushed; the patched copy is `studio_backup/2026-11-27_before_aura/p11_patched/`, and Studio's copies from before are in `p11_before/`.

## Sounds (2026-11-28)
User: "add sounds to all of them; the bag ghost sounds like a zombie when it chases, and its jump scare is a zombie too". Source: Creator Store audio only (the user chose no downloads and no uploads). I can't listen, so picks were measured in Play: every candidate loaded, then its length, loudness envelope (`PlaybackLoudness`) and brightness (`AudioAnalyzer` spectrum) were compared. Obvious rips from other games (Call of Duty, Plants vs Zombies, Half-Life) were left out. Each cue is in `AudioConfig` and as a Sound in `SoundService.MoonMartAudio`, so a SoundId can be swapped in Studio.

- **Body-bag corpse:**
  - Getting up: `SfxCorpseRoar` (125527826480866, "Berserk Zombie Roar").
  - Chasing: `SfxCorpseGroan_1/2/3` (106129958887908, 109819443674858, 81688518376248) every 1.3–2.6 s at pitch 0.82–0.96, riding on its head so they follow it.
  - Catch: its jump scare plays `SfxCorpseScare` (84953255674209, "Zombie Roar", loud from the first 0.1 s).
- **Each ghost's jump-scare voice** (`CutsceneController` `SCARE_VOICES`):
  - Knocker: `SfxKnockerRoar` (9113980319, Pro Sound Effects creature roar) at pitch 0.8. The recording is quiet, so it plays at volume 4.
  - Former manager: the male scream already in the game (`SfxHaunterJumpscare`) at pitch 0.97.
  - Lens phantom: the shared scream with a `DistortionSoundEffect` and a burst of CCTV static.
  - Stare ghost, crying stockroom ghost, mimic, freezer wraith: the shared scream as before.
- **Sounds on a part:** `AudioCue` can now carry `AttachTo` (the sound rides on that part), `LoopKey` (one looping sound per key; sending it again only changes the pitch/volume) and `StopLoopKey`. If the part hasn't streamed in for a client, a one-shot plays at the `Position` sent with it and a loop is skipped (`AtmosphereAudioController:PlayAttached`).
- **Checked in Play:**
  - Corpse: the roar as it got up (at its spot; the head hadn't streamed in yet), two groans on its head during the chase, and `SfxCorpseScare` on the catch.
  - Each scare template played its own voice: knocker roar, manager scream, lens scream with distortion and static, stare scream.
- **Not heard in a run yet:** the truck's sounds (docs/12 G), because Play was stopped from outside while the truck test was starting.
- **Pushing:** Studio's AudioConfig, BodyBagGhost, DeliveryTruckRun and CutsceneController matched the repo before these changes. AtmosphereAudioController got only these hunks; the repo copy also has another tool's three comment lines. Studio's copies from before are in `studio_backup/2026-11-27_before_aura/p13_before/`, and the patched one is in `p13_patched/`.
