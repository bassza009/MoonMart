# Round 2026-12-05: UI fixes, red-light rules, relic fakes, uniform, seamless checkout

Locked with the user through a grill-me interview on 2026-12-05 (11 questions). Build what this file says; don't re-ask these points.

User's list (translated): fix bugs; keep the text on theme; remove the 0/3 box; during the red light the text shifts flush against the left edge of its frame, and the other rules' text isn't blurred (the rules board not checked yet); the relic ghost strikes whatever you press, its choices are "give" and "don't give", and the correct answer is the X (the fake monk and fake manager aren't used yet); fix the shirt that slips off the shoulders so it looks sleeveless and loses its sleeve edges; a conversation that continues shouldn't drop out of the dialogue screen.

## A. Text theme
1. **The 0/3 box goes.** It is `ModeBadge` in `CounterCheckoutController` (thermal-paper box, amber `UIStroke`, RobotoMono). Hide it during scanning only; the POS screen already shows "Scanned x/y". In the change step it keeps showing the cash on the counter (฿).
2. **Scope:** everything this round touches follows the paper theme of the To-Do tab (`Theme.Font.Hand`/`HandBold` = Kalam, `Printed` = Special Elite, on paper colours). That covers the checkout, the red-light rules, the relic dialogue and the conversations. No full audit of other HUD text this round.
3. **Machines use `Theme.Font.Machine` (RobotoMono)** wherever text belongs to a machine:
   - the POS screens (`CashierPosController`, now Gotham; the 8 Edit-saved SurfaceGuis in both stores too);
   - the checkout cash box;
   - receipts and price stickers;
   - the phone screen and other displays.

## B. Red light: rulebook and rules board
1. **Left edge:** the red rules list (`RedHuntView.buildRuleList` inside `showRulebookRules`) must use the same left inset as the normal rule rows, so it no longer hugs the frame's edge.
2. **Fake blur on the normal rules (rulebook):** while the red light is on, each normal rule row is drawn as 3–4 faint copies offset by 1–2 px, so it looks smudged and out of focus. The red rules stay sharp. Rule 9 keeps its red line through it. Everything goes back to normal when the light does.
3. **Rules board matches the rulebook:** the board's own 13 rules stay in place, fake-blurred, and the 4 red rules are written over them in red ink. This replaces today's full red sheet (`showBoardRules`, paper colour 232,224,205). Check how the board draws its rules (SurfaceGui text or a decal) before choosing how to blur it.

## C. Relic ghost and its fakes
1. **The X is the right answer.** Pressing X (close) never strikes; the ghost grumbles and leaves (the existing Ignoring → Farewell "...." path). "Give Relic" and "Refuse" both strike (RULE_05).
   - The server's `Close` path in `NpcDirectorService:HandlePlayerChoice` doesn't report a violation, but the user gets a strike whatever they press. Find the real cause in Play first: the client's X, a stare check, the wait timer, or something else.
2. **Fakes are added now.** When the relic ghost's visit comes, it takes one of three shapes at random, 1/3 each:
   - the black-clad ghost (`ghost_relic_seeker`, as now);
   - a fake monk, built from `npc_special_monk`;
   - a fake manager, built from `npc_special_manager`.

   The real monk/manager visit (`SpawnRelicCollectorEncounter`) is unchanged and stays separate.
3. **Tells, and only these:**
   - the low, wrong door chime (pitch 0.72, as the ghost has now);
   - pale grey skin.

   No wrong words and no outfit change: a fake says exactly the real visitor's line.
4. **A fake's dialogue** shows the real visitor's buttons, "ส่งมอบ Relic" and "เก็บไว้ก่อน". Either one strikes (RULE_05, like the ghost). Only X is safe, through the same grumble-and-leave path.
5. **Text and Index:** update the Index entries (`index.Ghost_RelicSeeker.*`, `index.Special_Monk.tip`, `index.Special_Manager.tip`) so they hint at the grey skin and the low chime, in Thai and English.

## D. Staff uniform
- The polo slips down the shoulders: it looks sleeveless and the sleeve edges disappear (user screenshot of a blocky R6 figure in fog).
- Fix the fit (`UniformService`, template `ServerStorage.AssetTemplates.StaffUniform`).
- Check it on an R6 player, an R15 player (the Studio test avatar is R15), and the three staff NPCs (`npc_special_evening_clerk`, `npc_special_manager`, `sghost_former_manager`).

## E. Seamless checkout conversation
- **Found:** when a customer pays short, the server sends `CloseCounter`, so the checkout screen closes and the camera zooms out. Then `OpenDialogueForPlayer` opens a fresh dialogue and the camera zooms back in. Asking for the rest of the money ("AskFullPayment") does the same again.
- **Decision:** within one customer's sale, the camera stays on the customer and the screen swaps straight between the dialogue and the checkout screen, with no zoom out or in. This covers:
  - short pay → dialogue;
  - ask for the rest → dialogue or change;
  - extra cash → change;
  - wrong change.

  It only zooms out when the sale ends or the player leaves.

## Build order
1. E (seamless checkout) and A1 (the 0/3 box): same files (`CounterCheckoutController`, `InteractableUIController`, `NpcDirectorService` cash stage).
2. C1 (find and fix the X strike), then C2–C5 (fakes).
3. B (red-light rulebook and board).
4. D (uniform fit).
5. A3 (machine fonts), with a pass over everything touched for A2.

Each package: code + Studio push (3-way check, other tools' edits kept) + Play-test, then the user saves. Peer sessions edit `RulebookUIController`, `CutsceneController`, `NpcDirectorService` and i18n too: tell them before editing and keep their hunks.

## Status
### Package 1 (E + A1): pushed to Studio and Play-tested 2026-12-05, saved
- **Camera** (`CameraAndMovementController`): new `HoldForHandoff()` keeps the dialogue lock open for the next step of the same sale. `StartDialogueZoom` may now re-target while that hold is on, or straight from the checkout view (it drops the counter focus and shows the player's own body again).
- **Checkout screen** (`CounterCheckoutController`): `Close(notifyAbort, handoff)`. With `handoff`, the HUD stays hidden and the camera stays put; if no dialogue or checkout screen has opened 0.6 s later, everything comes back as on a normal close. Opening the scan or change screen closes an open dialogue with the hand-off.
- **Dialogue** (`InteractableUIController`): a choice in a sale dialogue (`NormalCheckout`, `ProductRequest`) closes with the hand-off and the same 0.6 s fallback. Other dialogues close as before.
- **Server** (`NpcDirectorService`): `CloseCounter` carries `Handoff = true` when a dialogue follows straight away (prank granny before change, exact cash, short pay, the microwave line after scanning). With change mode off it carries `Handoff = not wasWarmed`.
- **A1:** the 0/3 badge is hidden on the scan screen. The change screen still shows the cash on the counter.
- Studio copies before the push: `studio_backup/2026-12-05_docs22_pkg1_before/`. Studio's `CounterCheckoutController` kept another tool's line 1332 (`tooltipLbl.TextColor3 = Theme.Color.SignAmber`); the repo still has `Ballpoint` there.
- Both sides boot in Play (server 15 modules, client 17).
- **Play-test** (solo shift, change mode forced on, customer set to pay 5 baht short): a client log recorded each camera, checkout-screen and dialogue change.
  - Scan screen opens with the 0/3 badge hidden.
  - Last item scanned → the short-pay dialogue appears with no zoom out (camera stays `Scriptable`).
  - "ขอรับเพิ่มให้ครบ" → the customer pays with a 100 note → the change screen opens 70 ms later, still no zoom out. The badge shows "รับมา ฿100".
  - Wrong change: the change screen and camera stay in place.
  - Correct change: the screen closes and the camera goes back to the player (`Custom`).
  - In sales that someone else played in the same session, one dialogue led straight into the next about 0.1 s later with no zoom out. Where a sale ended on a dialogue choice, the camera went back to the player 0.6 s later.
  - Not seen directly: "ask for the rest" answered with the exact amount (the game picks exact or a bigger note at random).

### Package C (relic ghost + fakes): pushed to Studio and Play-tested 2026-12-05, saved
- **Real cause of "every choice strikes" (C1):** not the buttons. `Ghost_RelicSeeker` has the `SpecialGhost` archetype, so `SpawnNpc` gives its model `EyeContactHazard`. While it stands at the counter (and the dialogue camera looks straight at it), RULE_10 strikes every 1.5 s of eye contact, whatever the player presses. In the probe run, three RULE_10 strikes came before and during the dialogue, and the third ended the run.
  - Fix: `SpawnRelicGhostEncounter` clears `EyeContactHazard` on its model. The X path itself never struck.
  - The Index tip that said "without holding its gaze" is rewritten to match.
- **Second X bug (C1):** after X, the ghost's "...." Farewell line has an 8 s timeout. The expired-wait loop read `rec.WaitSeqToken` after `clearRecordWait` had already wiped it, so `RelicFarewell` never resolved: an unanswered "...." left the ghost at the counter for good. The `RelicGhost` and `RelicCollector` "same night" checks passed every time for the same reason. Fix: a `waitSeq` local read before the clear.
- **Fakes (C2–C4):** `SpawnRelicGhostEncounter` picks one of three shapes, 1/3 each:
  - the black-clad ghost;
  - a fake monk (`Special_Monk` model);
  - a fake manager (`Special_Manager` model).

  A fake has the real visitor's line (`prompt.relic_monk_body` / `prompt.relic_manager_body`), its buttons ("ส่งมอบ Relic" / "เก็บไว้ก่อน") and its name. The client is told `EncounterType = "RelicCollector"`, so the title is in normal ink, not ghost red. It still runs the ghost's logic:
  - a button strikes RULE_05 (`HandoverRelic` counts as giving);
  - X is safe;
  - the door chime is the low one (pitch 0.72).
- **Pale grey skin (C3):** `SurfaceAppearance.Color` = (0.78, 0.84, 0.90) on Head, Torso and both arms, which multiplies the skin texture toward ashen grey. A fallback block rig lerps its colours to grey instead.
- **Testing a shape:** workspace attribute `DebugRelicGhostShape` = `Ghost` / `FakeMonk` / `FakeManager` forces one.
- **Index (C5):** th/en `index.Ghost_RelicSeeker.story` / `.tip`, `index.Special_Monk.tip` and `index.Special_Manager.tip` now hint at the grey skin and the low chime, and say that any button strikes.
- **Play-test**, with a strike hook printing every violation:
  - Fake monk: 3 s of eye contact at the counter, no strike. Its dialogue showed the real monk's line and buttons, titled "หลวงพี่" in normal ink. X led to the Farewell, then it left, no strike.
  - Black-clad ghost: its own line and shuffled "ปฏิเสธ" / "มอบ Relic ให้". X led to the Farewell, then it left, no strike.
  - Fake manager: "ส่งมอบ Relic" gave RULE_05 and it walked out. Its tint was set on server and client.
  - Second run: X, then nobody answers "....". The ghost resolved and left 18.2 s later.
- **Not verified:**
  - How the grey tint actually looks. Studio's screen capture drew a blank 3D view in Play, so this needs a look in Studio.
  - The chime pitch for fakes. This shares the ghost's existing 0.72 code path.
- **Studio:** the copies before the push matched `studio_backup/2026-12-05_docs22_pkgC_repo_before/` byte for byte. After the push, `NpcDirectorService` (142778), `th` and `en` in Studio equal the repo.
- **Saved (2026-12-05):** the user said save. Before saving, all package C hunks were still in Studio and all three scripts compiled. By then the storyboard session's docs/23 hooks (`FetchRequest` / `FetchState`) had been added on top, so Studio was `NpcDirectorService` 143688, `en` 88206, `th` 146745. `save_place` answered `NotNeeded`: Team Create had already stored the place, so packages 1 and C are in the saved version.
- **Seen during the test, not looked into:** a cold-meal prank ghost stayed at the lane-2 counter as `Resolved` + `Acting` and blocked the queue. Studio Assistant was running its own commands in the same Play session at the time, so the cause is unclear.

### Package B (red light: rulebook and rules board): pushed to Studio and Play-tested 2026-12-05, not saved
All in `RedHuntView` (client). Studio's copy before the push equalled the repo snapshot `studio_backup/2026-12-05_docs22_pkgB_repo_before/` (24231 bytes). After the push, Studio = repo (31860 bytes, hash 1322900525).
- **B1, left edge:** the red list in the book now uses the book's own layout (`RulebookSections.DutyBookMetrics`): words at x 94, the number in the red margin at x 56. It used to start 10 px from the edge. In Play, the red and the book's own rule titles both start at x 299.2 and their numbers at x 268.8.
- **B2, smudge in the book:** each of the book's own rule labels (number, title, note) gets 4 faint copies, nudged 2 px around it. The label drops to 50% and the copies are at 80% transparency. The red rules stay sharp, and rule 9 keeps its red strike over the smudge. When the light ends, everything goes back to how it was (labels at alpha 0, no copies left).
- **B3, rules board:** the board is `RuleBoard_13Rules.RulesBoardGui`, a SurfaceGui saved in the place (960×760 canvas, 13 Gotham 21 px labels in a list), not a decal. Its 13 rules stay in place, smudged with 3 px nudges, at 72%/86% transparency. The 4 red rules (Kalam bold 38 / 28) are written over them in the same list area. This replaces the full red sheet. A board without that gui still gets the old red sheet.
- **Fixes found on the way:**
  - The book redraws its page on every `ShiftStateChanged` that carries a difficulty (the hourly clock re-broadcast) and on a language change. That wiped the red rules and the rule 9 strike. They are now put back after each redraw.
  - `findRulesScroll` took the first `RulesScroll` in PlayerGui, and the title notebook has one too. It now takes the one under `RulebookModal`.
  - The book's ink smear was parented inside the rules list, so its layout pushed the rows down a whole page for about 2 s. It now runs on a cover laid over the list.
- **Play-test** (solo shift; a stand-in `RedLightHunt` folder with `Active` = true, which is what the client keys on, without the Haunter):
  - Board: 13 labels smudged (52 copies), the red rules over them and ending at y 534 of 744. The screenshot reads as smudged old rules with clear red ones on top.
  - Book (opened with R): the ink ran, then the red rules showed at the book's inset with the book's rules smudged; rule 9 struck through.
  - Forced redraw with the rows marked first: the rows were rebuilt and the red rules, smudge and strike came back.
  - `Active` = false: the book and the board went back to normal with nothing left over. No errors; the client booted 18 modules.
- **Not tested:** a real red light (`RedLightHunt.Start`) with the Haunter, and the to-do row smear (unchanged).
- The board's own text is still Gotham, not the paper theme. That belongs with A3/A2.

### Package D (staff uniform): fixed in Studio and Play-tested 2026-12-05, saved
Saved 2026-12-05 at the user's word, as place version 485. A save stores the whole place, so anything else that was in Studio then (package B included) is in that version too.

Done by the docs/23 storyboard session, because the user saw the same problems on พี่แอน: knitted texture, see-through cuffs, and a dropped shoulder that looked off-shoulder.
- **Causes:**
  - Every face of the sculpt's sleeves and black cuffs pointed inward. Roblox draws one side, so the cuffs vanished. The yellow sleeves only showed because Studio had set them `DoubleSided`.
  - The sleeve top was chamfered down to z 3.92 and stopped at 3.98, under the R6 arm top (4.0). The arm's top corners poked out at the shoulder.
  - The sleeve's chamfered vertical edges cut 0.03 stud into the arm box, so the arm's own colour showed as a stripe down each sleeve edge: black on the manager, white on the test player.
  - The baked NPC copies were `Fabric` (the knitted look); the `StaffUniform` template was already `SmoothPlastic`.
- **Fix (`model/_pipeline/characters/build_staff_uniform.py`, `fix_sleeve`):**
  - The sleeve and cuff faces are reversed outward.
  - The sleeve top is flattened at z 4.015, level with the shirt's shoulders.
  - The sleeve and cuff cross-sections are widened 1.07× about their centre.
  - Asserts check that every face points outward and that every arm corner sits inside the walls.
  - `uniform.blend` itself is untouched.
- **Upload:** the user approved it. The FBX went up as **revision 2 of Model asset 102591598937459** (Approved). It brought 4 new meshes:
  - SleeveL_Main `110307339242828`;
  - SleeveL_Trim `102071658136073`;
  - SleeveR_Main `126577832113527`;
  - SleeveR_Trim `103370891695034`.

  The other 5 pieces kept their mesh ids.
- **Studio:**
  - The 4 sleeve pieces were swapped in `AssetTemplates.StaffUniform` (new `RestOffset`: Main y 0.5458 → 0.5629, Trim unchanged) and in the 4 baked NPCs (`npc_special_evening_clerk`, `npc_special_manager`, `sghost_former_manager`, `npc_special_trainer_anne`). Their welds were re-pointed and sit 0 off the template rest.
  - The 1.07 widening came after the upload. It is applied as `MeshPart.Size` X/Z (attribute `SleeveWiden` = 1.07), so the revision-2 meshes plus that Size equal the current FBX. A future upload of this FBX needs no Size change (drop the attribute).
  - All 24 `Uniform_*` shirt pieces on the 4 NPCs are now `SmoothPlastic`.
  - `UniformService` needed no change: it fits players from the template's `Size` and `RestOffset`.
- **Play-test** (Studio mock):
  - ฝน, พี่แอน and the manager each spawned with `NpcCastModels.Clone`, and the R15 test player was dressed through the live `UniformService:ApplyUniform`.
  - Front, high 3/4 and close shots show smooth yellow, flat shoulders level with the shirt, black cuffs on every arm, and no arm stripe on the sleeve edges.
  - Boot: 15 server and 18 client modules, no new console errors.
- **Not checked:**
  - an R6 player (the Studio avatar is R15);
  - an R15 avatar whose lower arm is bent further forward by its animation, which may cover the front of the cuff again (the test avatar's lower arm sits 0.07 forward of the upper arm at idle);
  - the uniform locker interaction itself (the test called `ApplyUniform`).
