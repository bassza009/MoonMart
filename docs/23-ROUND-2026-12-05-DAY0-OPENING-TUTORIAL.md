# Round 2026-12-05: Day 0 opening, the Day 1 tutorial, the 5-day campaign and Endless pacing

Locked with the user through a grill-me interview on 2026-12-05 (24 questions). Build what this file says; don't re-ask these points. Nothing is built yet.

Source: the user's storyboard `C:\Users\pawat\Downloads\S-moon.pdf` (13 shots + a dialogue page), plus their notes (translated):
- The first time a player enters the game: a black screen with "DAY 0", then the scene.
- After the manager's line "คืนพรุ่งนี้เริ่มงานได้เลยนะ", add "และสิ่งสำคัญ กฎ..ก็ต้องเป็นกฎ". **Updated after the grill (2026-12-05):** Day 0 ends with the manager saying "จำไว้นะ กฎ...ก็ต้องเป็นกฎ" instead. Storyboard shots 12–13 are dropped; the game goes straight to DAY 1, which is the tutorial.
- Day 1: a coworker in the staff room tells you to put on the shirt, pick up the rulebook and pick up the to-do list. A pinned paper on the middle left shows the tasks; the same paper is used when a customer asks you to fetch something. The coworker walks you to the counter (outlined) and has you read the rules first. You can ask her 2 questions; then "เริ่มฝึกสอนต่อ". First customer with change; she explains change. Chores. Cut to 03:00: trash and the relic. She accidentally gives the relic to a ghost and the Shift Haunter eats her. Then the manager asks if you'll keep working: yes → Normal. The same talk after night 5: yes → Endless.
- Endless pacing is random, drawn from the 5 nights' values.

## What the code does now
- **Tutorial:** `TutorialService:RunSoloTutorial` clones `Special_EveningClerk` (ฝน) at the counter, fires `CutsceneCommand` `TutorialHandover` (3 toast lines over 2 camera points), then 4 `RuleAlert` steps 3.2 s apart, then `CompleteTutorial` → `ProfileStoreService:MarkTutorialCompleted` (also gifts the starter pocket, docs/17 A8) → title after 2.5 s. This whole flow is replaced.
- **Entry:** the lobby's `TutorialGateService` sends players with `HasCompletedTutorial == false` to a reserved solo shift server in `Mode = "tutorial"` (bypassed in Studio). In the shift place, the title menu's Tutorial button calls `MenuAction("StartTutorial")`. In tutorial mode `ShiftStateService:BeginIntroFlow` goes to `IntroOrTutorial` with the clock stopped.
- **Nights:** `NightPacing` night = fewest `Stats.ShiftsCleared` among the participants + 1, in every mode, with no cap. Endless adds 1 per loop. `Constants.NightPacing` holds 4 curves of 5 values (`EventChance` 0.35–1.0, `EventGapScale` 2.0–1.0, `TwoEventsFromNight` 0/0/1/1/1, `HaunterIntervalScale` 1.6–1.0); nights past 5 use the last value. `EndingService` adds 1 to `ShiftsCleared` on every clear, in any mode.
- **Red hunt (docs/19):** Normal: none before night 5, always on night 5, 5% after. Nightmare/Endless: 5% every night.
- **03:00:** the guaranteed delivery and the red-hunt roll only run in `Mode == "shift"`, so the tutorial must script its own 03:00.
- **Change:** `NpcDirectorService.isChangeModeEnabled` = the `ForceCashChangeMode` attribute, Nightmare, or a party bigger than 1. The trainer's line about change matches this.
- **Docs and uniform:** the staff room already has the `UniformLocker`, `RulesPickup` and `TodoPickup` prompts (`UniformService`, `StoreDutyService.bindDocPickup`, `DocUnlockSync`).
- **Duty note:** `TodoPaperUIController` is a taped paper on the right of the screen ([T] folds it) with 6 standing duties.
- **Fetch requests:** only the dialogue (`prompt.product_request_body`) says what to fetch; nothing stays on screen.
- **Manager's office:** `ManagerOfficeCutscene` (Wide → OTS → monitor, `Dawn06` / `NightNoir` lighting, `ManagerNpc_Seated`) runs before the Excel shift summary.
- **Fake manager:** docs/22 C2 adds it (built from `npc_special_manager`; tells: pale grey skin and the low door chime, pitch 0.72).
- **Haunter:** data-driven rig (`ShiftHaunterRig.luau`), clips Walk, Run, IdleStanding, IdleSeated, LungeBite, JumpScare, MouthScare, Scream, IdleTwitch. Its voice line `VoiceRuleIsRule` ("กฎ..ก็ต้องเป็นกฎสิ", asset 114057857037092) plays deepened.
- **Co-op continue:** after a shift, every participant must vote to continue (`tryAdvanceFromContinueVotes`).

## A. Campaign, days and modes
1. **The tutorial is Day 1** and counts as the first cleared night. The first real Normal shift is **Day 2** (pacing values of night 2). The manager talk comes after Day 5, so a new player plays 4 real Normal shifts before it.
2. **Normal after Day 5 keeps counting** (Day 6, 7, …). From Day 6 on, the pacing is random (see G). Dying replays the same day, as now.
3. **The manager talk** (F) plays after the tutorial and after a cleared Day 5. "Yes" goes straight into the next shift: Normal Day 2 after the tutorial, Endless after Day 5. **"No" returns to the title menu with nothing lost**; the next Start Shift gives the next day (Day 2, or Day 6 in Normal).
4. **Endless is locked in the title menu** until the player has had the Day-5 talk (either answer unlocks it). Existing players with `ShiftsCleared ≥ 5` are unlocked already. Locked, the button shows a lock and "ผ่านวันที่ 5 เพื่อปลดล็อก" / "Clear Day 5 to unlock"; the server refuses a locked Endless start too.
5. **Endless days start at Day 6** (from the talk or the menu) and count up each loop.
6. **Existing players** (`HasCompletedTutorial == true` from the old tutorial) are not forced through the new one. The Tutorial button gets a "ใหม่" / "NEW" badge until they start it. A replay never changes their day.

## B. Day 0 cutscene
1. **When:** first-time players go straight into Day 0 after the loading screen (no title menu). Replays come from the Tutorial button.
2. **No skipping the first time:** not Day 0, the tutorial, the ending or the manager talk. On replays every cutscene can be held to skip, and a "ข้ามบทฝึก" option ends the replay and returns to the title.
3. **Where and when:** the real store map (`MoonMartGreybox`) at **dusk**: orange-purple sky, store lights and street lamps on. The player's own avatar in their own clothes (no uniform). Pedestrians are ambience sound only, no walking NPCs.
4. **Cast:** the counter clerk is **ฝน** (`Special_EveningClerk`, existing model; given long hair on 2026-12-06 because her old short hair read as a man, see Package 4). The manager is `Special_Manager` (dark suit, red tie). **ฝน is not the trainer**; she only appears in Day 0.
5. **The player's ครับ/ค่ะ:** at shot 6 the player picks one of two lines, the same sentence ending in "ครับ" or "ค่ะ". The pick is saved to the profile (`SpeechParticle`) and used for every later player line. English shows one line. This also teaches the dialogue choices.
6. **Dialogue look:** black letterbox bars and a dialogue box at the bottom with the speaker's name, the text typed letter by letter, E/click to go on. Same paper theme as in-game conversations (docs/22 A2). **No voice acting:** each character has a soft typing blip at its own pitch (Creator Store sounds). On the manager's closing line ("จำไว้นะ กฎ...ก็ต้องเป็นกฎ") the music cuts to silence and a low drone hits, so the player remembers it when the Haunter says the same words.
7. **Day cards:** a black screen with a **POS display typing the day** letter by letter (docs/21 variant A look scaled up: RobotoMono, block cursor, `SfxPosBeep`), localized: "วันที่ 00" / "DAY 00", "วันที่ 01" / "DAY 01".

### Shot list
| # | Shot | What happens | Sound |
|---|---|---|---|
| 0 | Black | POS card "วันที่ 00" | POS beeps |
| 1 | Front tracking | The player walks up the main road past the store toward the camera, full body at first and half body by the end. Short of the soi, the head turns to the Now Hiring poster and they stop (user's sketch, 2026-12-06 rework) | street ambience, wind, people |
| 2 | Store view + zoom | Cut to behind the player's right shoulder, looking over the parking lot at the store: the player turns sideways (large, left), the poster (front glass, north pane by the 24H sign, docs/20) is small on the right. A small zoom on the poster, the thought line, back out. The player walks over to the poster, down the walkway and to the door (user's sketch, 2026-12-06 rework) | light, curious music |
| 3 | WS | The player walks through the automatic door | sliding door, entry chime |
| 4 | CU | ฝน at the counter greets them | blip |
| 5 | MS | The player walks to the counter | footsteps, store ambience, soft AC |
| 6 | OTS | The player's choice: the ครับ or ค่ะ line | blip |
| 7 | MS, tracking | The manager walks up from the back | footsteps, AC |
| 8 | MS | The manager arrives in front of the player | footsteps |
| 9 | CU | The manager: "คุณเห็นป้ายนั่นใช่มั้ย? …คืนพรุ่งนี้เริ่มงานได้เลยนะ", then the closing line "จำไว้นะ กฎ...ก็ต้องเป็นกฎ" | music cuts, low drone |
| 10 | Black | POS card "วันที่ 01", then Day 1 in the staff room | POS beeps |

## C. Day 1 tutorial
**Rules of the tutorial:** solo, the clock is frozen (it shows 00:00, then 03:00 after the cut), no random events, no Haunter sightings, no strikes, no death. The small "วันที่ 01" label shows under the clock (no paper slip; the POS card did that job). Soft, relaxed music plays from the staff room until the 03:00 card (from storyboard shots 12–13), then only the night ambience.

**The trainer: พี่แอน**, a new character. Female, about 28, Thai, realistic, in the same staff uniform (`StaffUniform`) with a "แอน" nametag. She must read clearly different from ฝน (ฝน has a low ponytail with a navy scrunchie), for example a short bob. Per the character-sculpt plan: R6 + smooth skin, ~12k tris, Creator Store first, Blender if nothing fits. Ask before any upload. Config id `Special_TrainerAnne`.

**Highlights:** whatever the current step needs gets an outline (Roblox `Highlight`, outline only, warm amber, a soft pulse), client-side.

| Step | What happens | Done when |
|---|---|---|
| 1 | Staff room. พี่แอน introduces herself and says to put on the uniform and pick up the rulebook and the to-do list. Note: ☐ uniform ☐ rulebook ☐ to-do list. **Any order.** After ~20 s idle she reminds the player what is left. | all 3 picked up |
| 2 | "ตามพี่มา": she walks to the counter; the counter is outlined. | the player is behind the counter |
| 3 | She says to read the rules first. Note: ☐ read the rulebook. | the player has **turned to the last rules page** and closed the book |
| 4 | Talk to พี่แอน: 3 choices **from the start**: "ทำงานที่นี่สนุกไหม", "กฎพวกนี้คืออะไรอ่ะ", "เริ่มฝึกสอนต่อ". An asked question disappears; the questions are optional. | "เริ่มฝึกสอนต่อ" |
| 5 | Customer 1: a normal customer brings items; scan, the customer overpays, give change (change mode forced for this customer only). Then the dialogue comes back and พี่แอน explains change. | sale done |
| 6 | Customer 2 asks the player to fetch 1 item. It shows on the **current-task note** (D); its shelf is outlined. Then the sale (exact cash). | sale done |
| 7 | Chores: พี่แอน says to sweep, mop and restock. The tutorial spawns 1 store trash, 1 spill and 1 low shelf. Any order. | all 3 done |
| 8 | Black screen, POS card "03:00"; back at the counter with the clock at 03:00. | – |
| 9 | พี่แอน: take the trash out back, then the delivery driver will knock at the back door with the Relic. Trash first; the 2-1-2 knock comes after it; she says to peek with [Z] before opening. | the player holds the Relic |
| 10 | Back at the counter she asks for the Relic to hold until the manager collects it. One choice: "ส่งให้พี่แอน". | she holds it |
| 11 | The **fake manager** (docs/22: pale grey skin, low door chime) walks in. พี่แอน, tired: "อ้าว ผู้จัดการ มาเร็วจังเลยค่ะ" and hands it over before the player can stop her. | → ending (E) |
| 12 | Ending C, then the tutorial is recorded as complete (below), then the manager talk (F). | – |

**Completion** (when the ending finishes, before the talk): `HasCompletedTutorial = true`, the starter-pocket gift as now, the player's Normal day becomes at least 2, and `ShiftsCleared` goes up by 1 the first time only. A replay changes nothing.

## D. Current-task note (pinned paper, middle left)
- **A new, separate note**: a small paper with a red pushpin in its top-right corner, at the middle of the left edge. The right-side duty note stays as it is.
- It shows only the tasks of the moment: the tutorial's steps, and **in every shift, customer fetch requests** ("หยิบ {items} ให้ลูกค้า"). Several requests stack as lines.
- Done lines get the red strike-through like the duty note, then fade. With no task the note slides away.
- Same paper theme as the duty note (Kalam). Hidden while viewing CCTV, like the duty note. Movable in the HUD layout editor (`HudLayoutStore`).

## E. Tutorial ending: version C, "face to face" (the only version)
The user picked C alone; A, B and D are not made. The player's camera is locked at the counter, facing พี่แอน. Mild gore (character-sculpt plan): blood spray, no wound detail. No red light (docs/19: red = hunt only). Reduce Flashing (docs/19) tones down the shake and flashes.

1. The fake manager takes the Relic, smiles and walks out; low chime.
2. About 1.5 s of silence (the AC hum drops out). พี่แอน turns to the player, smiling: "เรียบร้อย เก่งมากเลยนะคืนแรก".
3. Long clawed fingers slowly curl over her shoulder from behind. Her smile drops.
4. The Haunter rises behind her and screams (`Scream`, ~1.2 s, jaw unhinging).
5. **New clip `GrabPull`:** it bites her shoulder and yanks her down behind the counter in one jerk (~0.5 s). Screen shake; blood sprays the counter and a few drops hit the lens.
6. Silence; wet sounds from behind the counter.
7. The Haunter's head slowly rises over the counter edge and stares at the player, jaw open (`MouthScare`). `VoiceRuleIsRule`: "กฎ..ก็ต้องเป็นกฎสิ".
8. Cut to black → manager talk.

**Making `GrabPull`:** Claude keys it on Rigify in a **new file** (`model/ghosts/special/shift_haunter_anim_tutorial.blend`, copied from `shift_haunter_anim.blend`; the original is never written to) and sends a rendered contact sheet for review. Until it is approved, the scene uses `LungeBite` with a camera cut as a stand-in. **The export must not drop the user's clip edits:** `haunter_anim_export.py` writes the whole `ShiftHaunterRig.luau`, so either the user moves the approved action into the main file and exports from there, or only `GrabPull` is merged into the current rig data. พี่แอน's reaction is posed in code (Motor6D, like `ManagerOfficeCutscene`), timed to the clip.

## F. Manager talk
- **Where:** the manager's office at dawn (`ManagerOfficeDesign`, `Dawn06`), with the existing office staging, ending on the manager facing the player for the dialogue.
- **After the tutorial:** no Excel summary. The manager **covers up**: "แอนเหรอ? ลาออกไปเมื่อคืนแล้วล่ะ", smiling, then asks if the player will keep working.
- **After a cleared Day 5:** the Excel summary first (as every night), then the talk: five nights, few last this long, no days off from here on.
- **Choices:** "ทำต่อครับ/ค่ะ" → the next shift starts (Normal Day 2 / Endless Day 6); "ขอคิดดูก่อนครับ/ค่ะ" → title menu.
- **Co-op Day 5:** everyone sees the talk; the existing continue vote applies (all must say yes for Endless). A player who says no goes to the title and drops out of the vote. Everyone who saw it unlocks Endless.

## G. Random pacing (Endless every night, Normal from Day 6)
- At the start of each such night, **each of the 4 curves rolls its own night 1–5** and takes that night's value (event chance, event gap, two overlapping events, Haunter interval). So one night can have day-5 event chance with a day-1 Haunter interval.
- The day label shows the real day count (Endless: 6, 7, …).
- The red hunt is unchanged: 5% on those nights (Normal Day 5 stays guaranteed).
- Nightmare is unchanged (fixed per night, last value after 5).
- In co-op the server rolls once for the team.

## Lines (drafts; the user may reword)
Storyboard lines are the user's, verbatim. Everything else is a draft from the user's notes.

| Key (suggested) | Who | TH | EN |
|---|---|---|---|
| `day0.thought_poster` | player (thought) | เอ๊ะ! ร้านนี้กำลังรับสมัครพนักงานกะกลางคืนด้วยหรอ โห! ราคาดีนะเนี่ย ตั้งคืนละ 1000 บาทเลย | Huh! They're hiring for the night shift? Whoa, 1,000 baht a night! |
| `day0.fon_greet` | ฝน | สวัสดีค่ะ Moon Mart ยินดีต้อนรับค่ะ | Hello, welcome to Moon Mart! |
| `day0.player_ask_krub` / `_ka` | player (choice) | สวัสดีครับ/ค่ะ พอดีเห็นป้ายหน้าร้านเปิดรับสมัครพนักงานกะกลางคืนอยู่ ตอนนี้เต็มรึยังครับ/ค่ะ | Hi, I saw the night-shift sign out front. Is the job still open? |
| `day0.manager_hire` | manager | คุณเห็นป้ายนั่นใช่มั้ย? กะกลางคืนขาดคนอยู่พอดีเลย คืนพรุ่งนี้เริ่มงานได้เลยนะ | You saw the sign, right? We're short on nights. You can start tomorrow night. |
| `day0.manager_rule` | manager | จำไว้นะ กฎ...ก็ต้องเป็นกฎ (user's line) | Remember... a rule is a rule. |
| `tut.anne_intro` | พี่แอน | อ้าว น้องใหม่ใช่ไหม พี่ชื่อแอน คืนนี้พี่สอนเอง ใส่เสื้อพนักงาน แล้วหยิบสมุดกฎกับใบงานก่อนนะ | You're the new one? I'm Anne, I'll train you tonight. Put on the uniform and grab the rulebook and the to-do list. |
| `tut.anne_nudge` | พี่แอน | ยังขาด{item}อยู่นะ | You still need: {item}. |
| `tut.anne_follow` | พี่แอน | ครบแล้ว ตามพี่มาที่เคาน์เตอร์เลย | All set. Follow me to the counter. |
| `tut.anne_read_rules` | พี่แอน | ก่อนทำอะไร อ่านกฎให้ครบทุกข้อก่อน ที่นี่กฎสำคัญที่สุด | Before anything, read every rule. Here, the rules come first. |
| `tut.q_fun` → `tut.a_fun` | player → พี่แอน | ทำงานที่นี่สนุกไหม → สนุกดีนะ ตอนแรกก็มีคนอื่นทำงานด้วยกันอยู่หรอก แต่... ช่างมันเถอะ อย่าลืมทำตามกฎล่ะ | Is it fun working here? → It's fun. There were others working with me at first, but... never mind. Don't forget to follow the rules. |
| `tut.q_rules` → `tut.a_rules` | player → พี่แอน | กฎพวกนี้คืออะไรอ่ะ → กฎพวกนี้จะปกป้องเธอเอง อย่าลืมทำตามล่ะ | What are these rules? → These rules will protect you. Don't forget to follow them. |
| `tut.continue` | player | เริ่มฝึกสอนต่อ | Continue training |
| `tut.anne_customer1` | พี่แอน | ลูกค้ามาแล้ว ลองคิดเงินดู | A customer. Try ringing them up. |
| `tut.anne_change` | พี่แอน | เก่งมาก ปกติถ้าเฝ้าร้านคนเดียว ลูกค้ามักจ่ายพอดี ไม่ค่อยต้องทอนหรอก แต่ถ้ามีเพื่อนเข้ากะด้วย หรือในโหมด Nightmare จะได้ทอนเงินบ่อยเลย | Nice. Alone, customers usually pay exact, so you rarely give change. With coworkers on shift, or in Nightmare, you'll give change a lot. |
| `tut.anne_customer2` | พี่แอน | คนนี้ฝากหยิบของ ดูรายการที่กระดาษทางซ้ายนะ | This one wants you to fetch something. Check the note on the left. |
| `tut.anne_chores` | พี่แอน | ว่างเมื่อไหร่ก็ทำงานบ้าน กวาดขยะ ถูพื้น เติมของบนชั้น | When it's quiet: sweep the trash, mop the floor, restock the shelves. |
| `tut.anne_0300` | พี่แอน | ตีสามแล้ว เอาขยะไปทิ้งหลังร้านก่อน แล้วรอรถส่งของเคาะประตูหลัง เขาจะเอา Relic มาให้ | It's 3 AM. Take the trash out back, then wait for the driver to knock at the back door with the Relic. |
| `tut.anne_peek` | พี่แอน | ส่องดูก่อนทุกครั้งนะ [Z] เคาะ 2-1-2 ค่อยเปิด | Always peek first [Z]. Open only for a 2-1-2 knock. |
| `tut.anne_hold_relic` / `tut.give_anne` | พี่แอน / player | เอามาให้พี่เก็บไว้ เดี๋ยวผู้จัดการมารับเอง / ส่งให้พี่แอน | Give it here, I'll hold it till the manager picks it up. / Hand it to Anne |
| `tut.anne_mistake` | พี่แอน | อ้าว ผู้จัดการ มาเร็วจังเลยค่ะ | Oh, sir, you're early! |
| `tut.anne_done` | พี่แอน | เรียบร้อย เก่งมากเลยนะคืนแรก | All done. Great first night. |
| `talk1.morning` | manager | อรุณสวัสดิ์ คืนแรกเป็นยังไงบ้าง | Morning. How was your first night? |
| `talk1.player_anne` | player (one choice) | พี่แอน... เขา... | Anne... she... |
| `talk1.cover` | manager | แอนเหรอ? ลาออกไปเมื่อคืนแล้วล่ะ ตอนนี้กะดึกเลยเหลือคุณคนเดียว... จะทำงานต่อไหม? | Anne? She quit last night. So nights are all yours now... Will you keep working? |
| `talk5.open` | manager | ห้าคืนแล้วนะ ไม่ค่อยมีใครอยู่ได้นานขนาดนี้หรอก จะอยู่ต่อไหม? ต่อจากนี้... ไม่มีวันหยุดนะ | Five nights. Not many last this long. Will you stay on? From here on... there are no days off. |
| `talk.yes` / `talk.no` | player | ทำต่อครับ/ค่ะ / ขอคิดดูก่อนครับ/ค่ะ | I'll keep working. / Let me think about it. |
| `talk.after_yes` | manager | ดีมาก คืนนี้เจอกัน อย่าลืมล่ะ กฎ..ก็ต้องเป็นกฎ | Good. See you tonight. Remember: a rule is a rule. |
| `talk.after_no` | manager | ไม่เป็นไร พร้อมเมื่อไหร่ก็กลับมานะ ร้านเราเปิด 24 ชั่วโมง | No problem. Come back when you're ready. We're open 24 hours. |

## Defaults (not asked)
- **Day counter:** Normal progress is a new profile field (`NormalDay`), separate from `ShiftsCleared`, because `ShiftsCleared` counts every mode and would let Nightmare clears skip the Day-5 talk. Migration for existing players: `NormalDay = max(2, ShiftsCleared + 1)`. In co-op the team's day is the lowest `NormalDay`; a clear sets each participant to `max(own, teamDay + 1)`. Nightmare keeps using `ShiftsCleared`.
- **Other new profile fields:** `SpeechParticle` ("krub" / "ka"), `EndlessUnlocked`, and a flag for the "ใหม่" badge.
- **Replays:** "ทำต่อ" in a replay starts the player's current Normal day; "ขอคิดดูก่อน" goes to the title.
- **Tutorial customers** are normal human cast NPCs. ฝน is not in Day 1.
- **Shared UI built once:** the cutscene dialogue box (letterbox, typing, choices, blips), the POS day card and the highlight helper serve Day 0, the tutorial, the ending and the talks.
- **Sounds and music:** Creator Store only, measured in Play (memory `sound-source-creator-store`).

## Open checks before building
- The Now Hiring poster image (asset 130866293162157, docs/20): does it show 1,000 baht a night, like the player's thought line?
- `RulebookUIController` needs a hook for "reached the last rules page".
- Does `HudSync` / the duty note run in tutorial mode? (The 03:00 delivery and the dumpster window don't.)
- The fake manager comes from docs/22 C2; build that first.
- `ShiftStateService:StartNewSession` and the test harnesses skip parts of the normal start (docs/16); the tutorial's scripted spawns must not depend on them.

## Build order
1. **Progression:** the profile fields and migration, `NightPacing` (Normal day, per-curve random rolls for Normal Day ≥ 6 and Endless, Endless from Day 6), the Endless lock (title menu, `MenuAction`, online rooms), the "ใหม่" badge.
2. **Shared UI:** the cutscene dialogue box, the POS day card, the highlight helper, the current-task note (including fetch requests in normal shifts).
3. **พี่แอน's model** (in parallel): Creator Store search first, Blender if nothing fits. Ask before uploading.
4. **Day 0** cutscene: dusk lighting, shots 0–10, ฝน, the manager, the ครับ/ค่ะ choice.
5. **Day 1** tutorial: rewrite `TutorialService` (steps 1–11), after docs/22 C2's fake manager exists.
6. **Ending C:** block it with `LungeBite` as a stand-in → key `GrabPull` in the separate blend → contact sheet → user OK → merge the clip → polish. (Done through the merge 2026-12-13; see Package 6 below.)
7. **Manager talk:** the tutorial and Day-5 versions, the Day-5 hook after the Excel summary, co-op votes into Endless.
8. **Lines:** the user reviews the drafts above; then i18n (th/en).

Each package: code + Studio push through the Studio MCP (3-way check, other tools' edits kept) + Play-test, then the user saves.

**Shared files** (other sessions edit them too; coordinate before editing and keep their hunks): `TutorialService`, `ShiftStateService`, `NightPacing`, `EventDirectorService`, `EndingService`, `ProfileStoreService`, `TitleMenuController`, `CutsceneController`, `ManagerOfficeCutscene`, `RulebookUIController`, `TodoPaperUIController`, `InteractableUIController`, `NpcDirectorService`, `StoreDutyService`, `DayLabel`, `init.server.luau`, i18n th/en.

**Changes earlier rounds:** docs/21 said the tutorial shows no day label; it now shows the small "วันที่ 01".

## Status
### Package 1 (progression): pushed to Studio and Play-tested 2026-12-05, in the saved place
- **Profile** (`ProfileStoreService`, `Types`): schema 3.
  - New fields: `NormalDay` (1), `EndlessUnlocked` (false), `SpeechParticle` (nil), `SeenTutorialV2` (false).
  - Migration from schema < 3: `NormalDay = max(ShiftsCleared + 1, 2 if HasCompletedTutorial else 1)`, `EndlessUnlocked = ShiftsCleared >= 5`. The values are cleaned up on every load.
  - New methods: `AdvanceNormalDay`, `UnlockEndless`, `IsEndlessUnlocked`, `SetSpeechParticle`, `MarkTutorialV2Seen`.
  - `MarkTutorialCompleted` counts the tutorial as one clear, the first time only, and lifts `NormalDay` to 2.
  - **Differs from Defaults:** a player with no clears and no finished tutorial stays on Day 1, so the tutorial is still their Day 1. Defaults said `max(2, ShiftsCleared + 1)`.
- **`NightPacing`:**
  - `Begin(n, difficulty)`.
  - `FromParticipants`: Normal takes the lowest `NormalDay`, Nightmare works as before, Endless takes Day 6.
  - Random rolls per curve for Normal Day ≥ 6 and every Endless night. Each Endless loop adds a day and rolls again.
  - Called from `ShiftStateService` at ActiveShift and in the Endless loop.
- **`EndingService`:** a cleared Normal shift (shift mode, any ending except `BadAllEliminated`) moves each participant to `max(own, day + 1)`.
- **Endless lock:**
  - Server: `StartShift` returns `false, "EndlessLocked"`. `OnlineRoomService` downgrades a new Endless room to Normal, and `SetDifficulty` refuses Endless.
  - Title menu: the solo, online and lobby rows read "Endless — ผ่านวันที่ 5 เพื่อปลดล็อก" and ignore clicks. Rooms show "Endless (ล็อก)".
  - `RoomMatchmakingService` (lobby place) has the same lock in the repo but is **not pushed**, because the lobby place isn't open in Studio.
- **"ใหม่!" badge:** sits on the Tutorial button for players who finished the old tutorial and haven't opened the new one. `StartTutorial` marks it seen.
- **i18n th/en:** `menu.diff_endless_locked`, `menu.diff_endless_locked_short`, `menu.tutorial_new`.
- **Left for later packages:** the Day-5 talk calls `UnlockEndless` (package 7). The ครับ/ค่ะ choice calls `SetSpeechParticle` (package 4).
- **Studio backup:** Studio's copies from before the push are in `studio_backup/2026-12-05_docs23_pkg1_studio_before/`.
- **`Constants` not touched:** Studio's `NightPacing` values differ from the repo and were left as they are.
- **Play-test** (Studio mock profile, so nothing persists):
  - A fresh profile is schema 3, Day 1, Endless locked.
  - `FromParticipants`: Normal 1, Nightmare 1, Endless 6.
  - Pacing: `Begin(3 or 5, "Normal")` is fixed and `Begin(6, "Normal")` is random. Endless rolls hit all 5 `EventChance` values. Nightmare night 2 is not random.
  - Locked state: all three Endless buttons are locked and muted, and `StartShift` with Endless returns `false, EndlessLocked`.
  - Day changes: `MarkTutorialCompleted` gives Day 2 and cleared 1, and a replay changes nothing. `AdvanceNormalDay(2)` gives 3, and calling it again stays at 3.
  - After `UnlockEndless` the buttons read "Endless (×1.25)". The "ใหม่!" badge sits on the right end of the Tutorial button, inside its bounds (x 291–351 of 77–359).
  - A Normal shift started after the tutorial mark ran as night 2: "วันที่ 02" on the HUD, with fixed pacing.
  - **Not checked:**
    - the v2 → v3 migration on a real saved profile;
    - the day advance through a real dawn.
  - The badge was later seen by eye during the package 2 Play-test, when Play opened on the title cover: red, tilted, at the right end of ฝึกงาน.

### Package 2 (shared UI): pushed to Studio and Play-tested 2026-12-05, in the saved place
Saved 2026-12-05: the user asked Game QA to save. `save_place` answered that there were no unsaved changes, because Team Create had already stored packages 1–2 (and docs/22's packages).

Nothing calls these yet except the fetch line. Day 0 (package 4), the tutorial (5) and the manager talk (7) are their users.

- **`StoryDialogue`** (`src/shift/client/Controllers/StoryDialogue.luau`, a plain module, not booted). The cutscene dialogue box.
  - API:
    - `Attach(atmo)`, `Open({Letterbox})`, `Close()`, `IsOpen()`.
    - `Say(speaker, text, {AutoAdvance, NoWait}) -> boolean` yields until the player advances.
    - `Choose({{Id, Text}}, {Speaker, Text}) -> string?` gives at most 3 numbered choices.
    - `SetSkippable(enabled, onSkip)`, `SetSkipHeld(bool)`, `Advance()`, `PickChoice(i)`.
  - Speakers:

    | Key | Name | Blip pitch |
    |---|---|---|
    | `Player` | the player's name | 1.0 |
    | `PlayerThought` | "{name} (คิดในใจ)" in muted handwriting, no blip | — |
    | `Fon` | ฝน | 1.3 |
    | `Manager` | ผู้จัดการ | 0.78 |
    | `Anne` | พี่แอน | 1.14 |

  - Look and behaviour:
    - The ScreenGui is `MoonMartStoryDialogue` (DisplayOrder 40). The letterbox bars slide in.
    - The box is a paper box at the bottom with a paper-strip name tag.
    - Text types out by grapheme with pauses at punctuation, and blips with `SfxDialogTick`.
  - Input:
    - Advance: E, Enter, a click or tap, or gamepad A.
    - Choices: number keys 1–3, or click a choice.
    - Skip: hold Space or gamepad B for 1 s, which fills a bar.
  - `ProximityPromptService` is off while the box is open and restored on Close.
- **`PosDayCard`** (`.../PosDayCard.luau`). The POS screen on black that types "วันที่ 0N" in RobotoMono with a block cursor and a POS beep for each character.
  - Captions: "MOON MART  POS-01" and "NIGHT SHIFT 00:00-06:00".
  - API: `Play(text, {Caption, HoldSeconds, CharSeconds, FadeIn, KeepBlack})` yields. Also `DayText(n)`, `Reveal(s)`, `ToBlack(s)`, `IsShowing()`, `Hide()`.
  - `KeepBlack` leaves the screen black so the next shot can be set up before `Reveal`.
- **`StoryHighlight`** (`.../StoryHighlight.luau`). Client-only outlines.
  - API: `Set(key, ModelOrPart, {Color, ThroughWalls, Pulse})`, `Clear`, `Has`, `ClearAll`.
  - The outline is brass-amber with no fill, shows through walls by default, and pulses. It clears itself when the target leaves the world.
- **`TaskNoteController`** (`.../TaskNoteController.luau`, booted as the 18th client module). The pinned "ตอนนี้ต้องทำ" paper at the middle left.
  - Paper: duty paper with a red pin and a hand-drawn border.
  - Lines: Kalam, wrapped and measured with `TextService`.
  - Finishing a line: one red strike for each wrapped line, a pencil-scratch sound (`SfxPageFlip` at pitch 1.5), then the line fades.
  - Showing and hiding:
    - The note slides in when the first line arrives and out when the last one goes.
    - It hides during CCTV, open dialogues and the title menu.
    - It clears at TitleMenu, WaitingForPlayers, PreShift and ShiftEnded.
  - Its position can be changed with the HUD layout editor (target `TaskNote`, added to `HudLayoutStore`).
  - Server API: the remote `CutsceneCommand {Type="TaskNote", Op="Set"|"Done"|"Remove"|"Clear", Id, Key, Args, Text}`.
  - Client API: `SetLine`, `CompleteLine`, `RemoveLine`, `Clear`, `HasLines`, `SetTemporarilyHidden`.
- **Fetch requests in normal shifts** (`NpcDirectorService`, 3 small hooks; Game QA was told):
  1. `OpenDialogueForPlayer` on a ProductRequest tags the customer `MoonMartFetchRequest` with `FetchItems` / `FetchRuntimeId`. The note then shows "หยิบ {items} ให้ลูกค้า".
  2. A successful `DeliverBasket` sets `FetchState = "Done"`, which strikes the line.
  3. `StartLeaveStore` removes the tag, which removes the line if it wasn't done.
- **i18n th/en:** `task.note_title`, `task.fetch_items`, `story.name_fon`, `story.name_manager`, `story.name_anne`, `story.thinking`, `story.next_hint`, `story.hold_skip`, `layout.target.TaskNote`.
- **Studio backup:** Studio's copies from before the push are in `studio_backup/2026-12-05_docs23_pkg2_studio_before/`. Studio equalled the base snapshot for every file, so the pushes were clean replaces. After the tests, all 9 files in Studio equal the repo.
- **Play-test** (Studio mock):
  - Boot: 15 server and 18 client modules, no errors.
  - Dialogue:
    - Letterbox, name strip, typing and the "[E] ถัดไป" hint all show.
    - A click and the E key both advance.
    - Three choice strips show. A click on choice 3 and the number key 2 each returned the right Id.
    - The thought line shows in muted handwriting.
    - Holding Space skips and calls `onSkip`.
    - On Close the GUI turns off and prompts come back.
  - POS card: "วันที่ 00" typed with the cursor, held black, then `Reveal(0.8)` closed it.
  - Highlight: the amber outline of the cashier counter showed through the walls and pulsed. `Clear` removed it.
  - Task note:
    - Set, Done and Remove all worked, and a two-line Thai line got two strikes.
    - Hook 1 showed "หยิบ กาแฟเย็น, บะหมี่ถ้วย, มันฝรั่งทอด ให้ลูกค้า".
    - Hook 2 was a real `HandlePlayerChoice(DeliverBasket)` with a matching basket: `FetchState = Done` was set and the line was struck and removed.
    - Hook 3: `StartLeaveStore` removed the tag and the line within 0.5 s. A customer who ran out of patience after a long queue also cleared their line.
    - ShiftEnded cleared a line.
  - Fixed during the test:
    - A wrapped Thai line was cut off. Rows are now measured with `TextService`.
    - The strike sat too low, like an underline.
    - The note stayed on screen behind the end-of-shift report. It now clears on ShiftEnded.
  - **Not checked:**
    - whether the blips and POS beeps are audible at the right volume (needs ears);
    - gamepad input;
    - the layout editor drag for `TaskNote`;
    - a phone-sized screen.
  - **Might want polish later:** the dialogue box is a little tall for a one-line sentence.
- **For package 5 (from Game QA):** set the workspace attribute `DebugRelicGhostShape = "FakeManager"` (or `"FakeMonk"` / `"Ghost"`) before `SpawnRelicGhostEncounter()` to force the fake manager.

### Package 3 (พี่แอน's model): in Studio and Play-tested 2026-12-05, saved
Saved 2026-12-05 at the user's word, as place version 485 (with the uniform fix below).

The user chose the same R6 pipeline as the rest of the cast, not the Creator Store. They approved the look and the upload.

- **Look:**
  - Thai woman in her mid-20s with warm tan skin, rose blush and a winged lash line.
  - Dark-brown bob (`#33221A`) with a side part, a piecey fringe and clumps.
  - A yellow crescent-moon hair clip on her left side.
  - The staff uniform from the user's `model/items/shirt/uniform.blend` and `name_tag.blend` (yellow polo, black trim, name tag "แอน").
- **Blender:** `model/_pipeline/characters/build_trainer_anne.py` builds from `r6_clean_base.blend` through `build_r6_cast.build_one`.
  - Commands:
    - Run it with no arguments to build.
    - `-- --hair-fbx` builds and writes the upload FBX.
    - `-- --hair-fbx-only` writes only the upload FBX.
  - It adds `Special_TrainerAnne` to the painter's `SPECS` and the cast's `NPC_ID_MAP` at run time. It never touches the other cast files and never runs `all`.
  - Output: `model/people/special/npc_special_trainer_anne.blend` (9,657 tris, of which the hair is 6,070).
  - Exports: the FBX, a preview, the stats, the sheet, the 2048×1024 colour and roughness atlas in `exports/textures/`, and `exports/npc_special_trainer_anne_hair_upload.fbx` (hair, clip and the textured head).
- **Upload:** Model asset **119784324231223** (Approved). It contains:
  - hair mesh `139337343250849`;
  - clip mesh `108188808215085`;
  - head mesh `110785187337016`;
  - colour map `133727334050592` (the roughness map is ฝน's `95090954439498`).
- **Studio template** `ServerStorage.AssetTemplates.Npcs.npc_special_trainer_anne`:
  - It is a clone of ฝน's `npc_special_evening_clerk`, which keeps the same body meshes, Motor6Ds, attachments and baked `Uniform_*` StaffUniform pieces.
  - ฝน's five hair parts are replaced by `Acc_HairBob` (51,34,26) and `Acc_MoonClip` (255,209,0), both SmoothPlastic, massless and non-colliding, each welded to the Head with `WeldToHead`. They sit where they sat on the uploaded head.
  - The `ColorMap` of all 6 body SurfaceAppearances is set to Anne's atlas.
  - The `NameTagGui.NameText` reads "แอน".
  - The `CastSource` attribute names the asset.
  - The temporary `_AnneImport` was deleted.
- **Config:**
  - `NpcsConfig.Special_TrainerAnne` (SpecialPerson, R6, template `npc_special_trainer_anne`, WalkSpeed 10).
  - i18n `npc.special_trainer_anne.name` = พี่แอน / Trainer Anne.
  - She is in no random pool and not in `IndexConfig` (IndexModels still builds a photo model for her, which is harmless: 25 now).
  - Nothing spawns her yet. Package 5's `TutorialService` will, through `NpcCastModels.Clone("Special_TrainerAnne", …)`.
- **Studio backup:** the Studio copies of NpcsConfig, th and en from before the push are in `studio_backup/2026-12-05_docs23_pkg3_studio_before/src/shared/`. Each one equalled the repo minus this hunk, so the push was a clean replace. All three now equal the repo.
- **Play-test** (Studio mock):
  - Boot: 15 server and 18 client modules.
  - `NpcCastModels.Clone` placed her on the sales floor (feet on the tile).
  - Front, close 3/4 and back views (with a temporary light, because that spot is dark) show the bob, the fringe, the moon clip, the face paint, the yellow uniform and the "แอน" tag.
  - The orange dot on her chin in the shots is the HUD crosshair.
  - Console: no new errors. The "TexturePack … Referenced Asset 13" warning was already there in earlier sessions. A "being generated" warning for `rbxassetid://80143151875949` is not one of Anne's assets and is not referenced anywhere in the place.
- **Not checked:**
  - her walk and idle animation (nothing spawns her as a moving NPC yet);
  - how she looks under the Day 0 dusk light (package 4).
- **Note:** ฝน's own `.blend` still shows her old navy polo; in game she wears the baked yellow StaffUniform, as Anne does.
- **Shirt follow-up (same day):** the user wanted the shirt smooth, the cuffs not see-through, and no dropped shoulder.
  - The fix went into the shared uniform, so it covers Anne, ฝน, both managers and players. The details are in docs/22 "Package D".
  - The uniform asset is now revision 2. The baked shirts went from Fabric to SmoothPlastic.
  - Anne's `.blend` was rebuilt with the fixed uniform FBX.

### Package 4 (Day 0): pushed to Studio 2026-12-06 and Play-tested, saved
Saved 2026-12-06 at the user's word, as place version 490.

- **Client: `src/shift/client/Controllers/Day0Cutscene.luau` (new).**
  - It runs shots 0–10 with a Scriptable camera, bound at `RenderPriority.Last + 6`.
  - It walks the player's own character with `Humanoid:MoveTo` and footsteps.
  - It moves the two server-spawned actors locally (anchored pivots plus Motor6D C0 swings, the CastWalk way).
  - It sets the dusk locally (Lighting, Atmosphere, Sky, MoonMartMoodCC, EdgeFade hidden) and restores it afterwards.
  - It hides other GUIs and plays its own sounds.
  - It sends `StoryAction`: `Day0Speech {Particle}`, `Day0Cue {ManagerWalk|ManagerArrived}`, `Day0Black`, `Day0Done`, plus `Day0Alive` every 10 s.
  - Shot 10 waits for `Day0Placed`, then reveals the staff room.
  - On replays it is skippable: hold Space or gamepad B.
- **Server: `TutorialService.RunDay0`.** It runs before the old overview inside `RunSoloTutorial`.
  - It clones ฝน (`Day0_Fon`, lane 1 till) and the manager (`Day0_Manager`, behind `Door_StaffHall`). Both are Persistent-streamed.
  - It puts the player on the main road at (62.5, 3.3, 51), facing north up it (the 2026-12-06 rework; first the parking lot, then the soi at (99, 3.3, 3.5)).
  - It sends `Day0Start {Token, Skippable = HasCompletedTutorial, FonName, ManagerName, StartCFrame}`.
  - On `Day0Black` it clears the actors, closes the door and moves the player to the first `PlayerSpawn` pad, then sends `Day0Placed`.
  - It waits for `Day0Done` (25 s at most).
  - If the client goes quiet for 45 s, or after 30 minutes, it sends `Day0Abort` and goes on. This replaced a fixed 300 s timeout, which fired while a player sat at a line. It then moved the player and started the old overview's camera while the client was still mid-scene, so card 01 showed over the game.
  - The old overview (handover toasts and four rule tips) remains a placeholder until package 5.
- **Other code:**
  - `Remotes.Shift.StoryAction`.
  - `AtmosphereAudioController:SetStoryMusicOverride` (silences the game BGM loops during the scene).
  - `StoryDialogue.HideBox`.
  - i18n `day0.*` (thought, ฝน's greeting, the ครับ and ค่ะ lines, the manager's two lines, the wage note).
  - `TitleMenuController`: first-timer auto-start. Outside a reserved server, after the loading screen, it calls `MenuAction "StartTutorial"` with no title menu. In Studio it does this only with the workspace attribute `Day0AutoStartInStudio = true`.
  - The server's `GetMenuState` returns `ReservedServer`, because clients can't read `PrivateServerId`.
- **Sounds (Creator Store):**

  | Cue | Asset | Group | Volume | Measured `PlaybackLoudness` |
  |---|---|---|---|---|
  | `AmbStreetDusk` | 9112822203 | Ambience, looped | 1.0 | ~9 at 0.5 (raised) |
  | `AmbEveningWind` | 9112777807 | Ambience, looped | 0.6 | ~5 at 0.35 (raised) |
  | `BgmDay0Curious` | 1839885864 | Bgm, looped | 0.5 | ~141 average, 390 peak |
  | `SfxLowDroneHit` | 9125484367 | Horror, speed 0.82 | 0.9 | ~116 average, 348 peak |

  The two raised volumes were pushed after the user's Play session stopped. Only those two lines went to Studio. Studio's `AudioConfig` was missing the docs/24 session's `SfxHaunterBreath` hunk, which is in the repo but not yet pushed, so it was left for that session. Studio now equals the repo minus that hunk.
- **Studio map (Edit):**
  - A yellow 1,000-baht sticky note (`NowHiring_WageNote`, `NowHiring_WageNoteTape`, TextLabel `I18nKey = day0.wage_note`) is on the Now Hiring poster, because the poster shows no wage.
  - Both `AdPoster_NowHiring` models are now `ModelStreamingMode = Atomic`.
- **ฝน's look (user, 2026-12-06):** her short swept hair read as a man.
  - In `npc_special_evening_clerk`, `Acc_Hair`, `Acc_HairSide` and the three `Acc_HairFix_*` parts are replaced by `Acc_HairLong`. It is a Part with the SpecialMesh `365591808` from the free Creator Store model **1855962850** ("Black Long and Straight Hair"), with the texture removed, recoloured to her old hair colour, SmoothPlastic and welded to the Head.
  - The old template is in `ServerStorage.TemplateBackup_2026-12-06_FonHair`.
  - Four Creator Store hairs were compared on her; this one fit best and differs from Anne's bob. No upload.
  - Her `.blend` and her face paint are unchanged.
- **Route (user, 2026-12-06; replaced by the rework below):** shot 1 started in the soi across the main road and ran on to the poster:
  - **1a:** from the parking lot's road edge, looking into the soi.
  - **1b:** from further down the walkway, looking back up it, as the player crosses the lot and walks down the walkway to the poster.
  - **Shot 2:** behind the player's shoulder, the field of view zooms from 52° to 21° onto the poster, holds for the thought line, then zooms back out to 54°. The player turns and walks to the door under that frame. Shot 3 cuts inside for the last steps through the door.
- **Camera fixes after the first Play-test:**
  - ฝน's close-up (shot 4), the over-the-shoulder choice (shot 6) and the manager's close-ups (shot 9) were too tight: a face or the player's hair filled half the frame. They now sit 1.5–2 studs further back, with the head above the dialogue box.
- **Walk fix (user, 2026-12-06, after the save; pushed to Studio, saved in place version 509):**
  - **The bug:** the player walked backwards. In first person (camera-relative rotation) a body with `AutoRotate` on keeps facing the camera, and the cutscene camera looks back at the player.
  - **The fix:** the cutscene turns `AutoRotate` off and turns the body itself toward where it is going (velocity, or the next point), easing at a turn rate of 9.
  - **The staging the user asked for:** the player walks down the walkway as if passing the store. From z 11.5 on, the head turns toward the Now Hiring poster (the Neck motor, up to ±72°) and the walk slows from 5.5 to 4.2. The player stops, faces the poster for the zoom, then walks in.
  - Play-tested in screenshots: the walk faces forward, the head turns to the poster, the stop, the walk in.
  - Backups: `studio_backup/2026-12-06_docs23_day0walk_repo_before/` (Studio equalled it before the push).
- **Opening rework (user's sketch, 2026-12-06, after the walk fix; pushed to Studio, saved in place version 509 at the user's word):**
  - **The sketch:**
    - **Map:** start at the south end of the main road, walk north, stop just short of the soi and look, then go left to the Now Hiring poster, down along the store front and in at the door.
    - **Frame 1:** start on the full body; the player walks in until half body.
    - **Frame 2:** a view toward the store, the player stopped and turned sideways (large, left), a small zoom on the poster, then the walk in.
  - **Shot 1 (front tracking):**
    - Start: `DAY0_PLAYER_START` = (62.5, 3.3, 51), facing north (−Z), on MainRoad_NS's west lane.
    - The camera stays ahead of the player, 0.9 west of their line, at a field of view of 40°. Its distance follows the player's progress up the road: 10.5 studs at the start (full body), 6.4 at the stop (half body). The look rises from the hips to the chest.
    - From z 24 the head turns to the poster and the walk slows from 8 to 4.2. The stop is at (62.5, 15), just south of the soi mouth (z 12).
  - **Shot 2 (store view):**
    - The camera cuts to the player's head + (4.2, 0.1, −4.9), looking at the head + (−13.4, −0.9, 4.5): the player large on the left (about 0.27 of the width), the poster right of centre.
    - The body turns north-west (side-on to this camera) and the head turns the rest.
    - The camera creeps in, then zooms on the poster: 50° → 22° plus a 2.2-stud push, music in. The thought line follows, then it eases back out to 48°.
    - The walk: (37, 24) south of the wheel stop at x 35.5 → (32.6, 23.6) on the walkway in front of the poster, south of the bollard at (32.2, 20) → (31.6, 28.4) → the door (30.5, 29.6). The camera trails up to 15 studs after the player, and the field of view narrows to 38°.
    - Shot 3 (inside, through the door) and the rest are unchanged.
  - **Fixes found in the Play-tests:**
    - **Head turn:** the head turn never ran on the Studio avatar. Its joints are AnimationConstraints (the newer R15 joints), not Motor6Ds, so no `Neck` motor was found. `updateHead` now turns either kind: a Motor6D by its C0, an AnimationConstraint by its Attachment0 (the torso's NeckRigAttachment). It puts the frame back at the end.
    - **Walk pauses:** `Humanoid:MoveTo` can call a point reached about a stud short and stand there, while the walk waited for 0.7. That left a 2–3 s pause until the deadline moved the player on. Waypoints now pass at 1.4 studs, and standing still within 1.6 studs of the last point counts as arriving.
    - **Framing:** the first stop distance (4.8) gave a face close-up rather than half body, so it was moved out to 6.4. The first body turn (west-north-west) showed only the player's back in shot 2, so it was changed to north-west.
  - **Play-test (Studio, four runs, the last clean):**
    - Full body → half body; the head turns about 72° to the poster; the stop.
    - Shot 2 matches frame 2 of the sketch: side-on player on the left, the store and the poster to the right; then the zoom and the thought.
    - The walk flows over the lot to the poster and down to the door, then shot 3 and ฝน's greeting.
    - Console: no script errors.
    - Key frames: `docs/mockups/2026-12-06_day0_opening_route.png`.
  - **Not checked:** the rest of Day 0 after ฝน's greeting in this build; an R6 avatar.
  - **Backups:**
    - Repo, before the rework: `studio_backup/2026-12-06_docs23_day0route_repo_before/`.
    - Studio, before the push: `studio_backup/2026-12-06_docs23_day0route_studio_before/`. Studio equalled the repo copies.
- **Play-test (Studio mock, two runs):**
  - Card 00 typed on black.
  - The dusk walkway shot shows the pink sky, the power pole, the parking bays and the store glass.
  - The player stops at the poster, and ฝน (now with long hair) greets at lane 1.
  - The ครับ pick showed the player's line.
  - The manager came through the open staff-hall door, then the two-shot and his close-up with the hire line, and the music and street cut to the drone.
  - Console: no new errors (only the old "TexturePack … Referenced Asset 13" warning).
  - Lines that seemed to skip themselves were the user clicking and pressing keys in the same Play window (an input log showed real mouse and keyboard input), not a bug.
- **Not checked:**
  - **The view:**
    - Shot 1a in a capture.
    - The full zoom framing of shot 2: one capture caught it mid zoom-out, with the top of the poster under the letterbox.
  - **The ending:** card 01 and the staff-room reveal after the keepalive fix.
  - **Untested paths:**
    - the replay skip;
    - the first-timer auto-start;
    - the live reserved-server path;
    - the English locale.
- **For the user to decide:**
  - The poster says "START TONIGHT", but the manager says "คืนพรุ่งนี้เริ่มงานได้เลยนะ" (tomorrow night).
  - The two-shot in shot 8 is from behind the player and the manager, toward ฝน.
- **Notes:**
  - The ค่ะ question line ends in "คะ" ("เต็มรึยังคะ").
  - English shows one line and saves no particle.
  - The health warning may show twice after the live teleport to the reserved server (follow-up).
- **Backups:**
  - `studio_backup/2026-12-06_docs23_pkg4_studio_before/`. The second push re-backed up `TutorialService` over the first copy, so the copy from before package 4 is in `studio_backup/2026-12-05_docs23_repo_before/`.
  - The repo copies from before today's fixes are in the session scratchpad only.

### Package 5 (Day 1 tutorial): pushed to Studio 2026-12-06, Play-tested and saved (place version 500)
Steps 1–11 run in Studio. Saved 2026-12-06 with the face zoom below, as place version 500 (Team Create). Before the save, Studio's Edit copies of all 8 changed scripts matched the repo byte for byte. The test switch was not set in Edit, and no tutorial actors were left in the workspace. After step 11 a placeholder stands in for ending C (package 6): พี่แอน's "tut.anne_done" line, black, then the tutorial completes and returns to the title.

- **Code:**
  - **`TutorialService`:** after `RunDay0`, `RunDay1(player, token)` runs the steps.
    - It spawns พี่แอน (`Special_TrainerAnne`, model `Tut_Anne`, streaming Persistent) in the staff room and walks her with `CastWalk` (speed 7).
    - Her route goes through `Door_EmployeeRoom`, the corridor (x −20), `Door_StaffHall` and the counter's swing gate. The service opens the two hinged doors for her.
    - While she stands, she turns to face the player.
    - The client is driven by `CutsceneCommand {Type = "Tut", Op = Begin | Say | Note | Highlight | WatchRules | Card | Reveal | Black | End}`. It answers on `StoryAction {Op = "TutReply", Token, Seq, Choice?}`.
  - **New client module `Day1Tutorial`** (booted as the 20th client module):
    - Say and Choose go through `StoryDialogue`; the letterbox is on only for the talk and the fake manager.
    - Note lines go through `TaskNoteController`. Args: "@key" is translated, and a list of keys becomes their names joined with ", ".
    - Outlines go through `StoryHighlight`. A target that hasn't streamed in yet is looked up again by its path.
    - It shows `DayLabel.Show(1, false)` and plays the music cue `BgmTutorialSoft` with `SetStoryMusicOverride`.
    - The rules read: `RulesScroll` scrolled to the bottom while the rulebook is open, then the book closed. The note line changes to "อ่านครบแล้ว ปิดสมุดกฎ" in between.
    - It tidies up at `TitleMenu`.
  - **Shared-file hooks (only these hunks):**
    - `NpcDirectorService:SpawnCustomerVisit(forceReadyMeal, opts?)` takes `{NpcId, Kind, RequestCount, ZoneCount}`. With opts it skips the prank roll and the hot-meal roll, and it returns the record.
    - `ShiftStateService:SetDisplayHour(hour)` works in tutorial mode only.
  - **Test switch:** the workspace attribute `DebugTutorialSkipDay0 = true`, set on the Play server, skips Day 0. It was never set in Edit, so it is not in the place.
- **How each step is done:**

  | Step | Done when |
  |---|---|
  | 1 | Uniform: the `WearingUniform` attribute. Rulebook and to-do list: `ProximityPromptService.PromptTriggered` on prompts under the `RulesPickup` / `TodoPickup` tags, because StoreDutyService keeps its unlock table private. A nudge (`tut.anne_nudge`, which names what's missing, auto-advances after 4.5 s) comes after 22 s with no progress. |
  | 2 | The player's root is inside `Constants.CounterBounds` with z ≥ 38.3, which means behind the counter front. |
  | 5 | `ForceCashChangeMode` + `DebugCashOfferKind = "Overpaid"` are set only for this customer. Customer: `Normal_OfficeWorker`, NormalCheckout, 1 zone. Done on `rec.CheckoutCompleted`. Patience is topped up (`WaitDeadline`); a customer who leaves without a sale is replaced. |
  | 6 | `Normal_CollegeStudent`, ProductRequest, 1 item. When the fetch tag appears, the requested shelf and the basket stack are outlined; the fetch line is the package 2 hook. |
  | 7 | `SpawnStoreTrash((9, 0, 26))`, `SpawnSpill()` (the new `DynamicSpill_*` is found by comparing before and after), and `RetailShelf_2` (nearest the counter; its zone is dealt per shift) taken down to ≤ 35 % with `ConsumeShelfProduct` + `SyncShelfVisuals`. Outlined: the broom, bag and mop stands, and the stock rack for that zone. |
  | 8 | The POS card "03:00" on black, then `SetDisplayHour(3)`. The player is placed at lane 1, พี่แอน at the counter, then the reveal. The tutorial music fades at the card. |
  | 9 | `DumpDone0300`; a bag dumped during the chores counts. Then `StartDeliveryWindow(true, 120)`; done when `GetSharedRelicCount() > 0`. |
  | 10 | Back behind the counter, then the one choice "ส่งให้พี่แอน" → `ConsumeSharedRelic()`. |
  | 11 | A static `Special_Manager` clone with the docs/22 ashen tint walks in with the low chime (pitch 0.72) while the front door is held open. พี่แอน says the mistake line, leans over and hands it across, and he walks out with the chime. |

- **Sound:** the music cue `BgmTutorialSoft` = "Late Shift Loops" (Creator Store 130636789071578), Bgm group, Volume 0.4. In Play it loaded (168.5 s), looped, and measured PlaybackLoudness ~152 on average (peak ~229). The other candidate, "Midnight Coffee with You" (138693920798127), was not measured.
- **New draft lines (not in the doc's table; the user may reword):**
  - `tut.anne_any_questions` "อ่านครบแล้วนะ มีอะไรอยากถามพี่ไหม" and `tut.anne_more_questions` "มีอะไรอีกไหม".
  - The 3 item names for the nudge.
  - 14 task-note lines (`tut.task_*`).
- **Play-test (Studio mock, one full run, the user playing along, Day 0 skipped with the test switch):**
  - Boot: 15 server and 20 client modules, no errors.
  - The first-timer auto-start started the tutorial.
  - "วันที่ 01" showed under the 00:00 clock.
  - Step 1: all 3 items were done, each struck on the note.
  - Steps 2–4: the counter walk, the rules read, and both questions asked, so only "เริ่มฝึกสอนต่อ" was left.
  - Step 5: the office worker overpaid and the sale finished. The change flags were cleared right after, and the change line played.
  - Step 6: the note showed "หยิบ มันฝรั่งทอด ให้ลูกค้า" with `RetailShelf_4` (Snacks that shift) and the baskets outlined.
  - Step 7: trash, spill and the BottledWater restock (shelf at 30 %) were each struck.
  - Step 8: the clock read 03:00.
  - Step 9: the dump was done, then the delivery note at the back door with the peephole prompt.
  - Steps 10–11: the relic went to พี่แอน. The fake manager walked from the door to lane 1 and out, and the actors were removed.
  - Back at the title: the "ใหม่" badge was gone and the console had no errors.
  - A route check by raycast found only the closed door panels, which the tutorial opens.
  - Second run (the zoom test): the idle nudge came up and named what was missing ("ยังขาดสมุดกฎ, ใบงานอยู่นะ").
- **Face zoom on พี่แอน's lines (added 2026-12-06 at the user's request, saved in version 500):**
  - The user asked for the customer-talk camera in the tutorial: during a talk, the camera zooms onto the staff member's face.
  - `Day1Tutorial` now calls the customer-talk camera, `CameraAndMovementController:StartDialogueZoom(Tut_Anne)` (FOV 48, 2.7 studs in front of her head), for every พี่แอน line that waits for the player (Say with a `Seq`). It calls `StopDialogueZoom()` when the box closes (after the 0.35 s grace), and at the card, the black and the tidy-up.
  - **No zoom when:**
    - the line is a nudge that advances by itself;
    - her head is more than 18 studs from the player;
    - a customer talk already holds the camera.
  - Before zooming it waits up to 0.6 s for her head to turn to the player, so the camera doesn't land on her side.
  - **Play-test (second run, the user playing along):** her change line after the first customer showed her face full-screen with the box under it. After the line the camera went back to first person by itself; the next step's note was already up.
  - **Testing lesson:** don't run long client-side `execute_luau` probes during a talk. The MCP harness restores the camera type it saw when the script started, and that left the camera stuck as Scriptable once (fixed in that run with a deferred reset to Custom). Use screen captures and server-side probes.
  - Backups: Studio's copy before the push is `studio_backup/2026-12-06_docs23_pkg5_zoom_studio_before/Day1Tutorial.luau`; the repo's copy is `studio_backup/2026-12-06_docs23_pkg5_zoom_repo_before/Day1Tutorial.luau`.
- **Not checked:**
  - **The full path:** Day 0 then Day 1 without the test switch.
  - **The zoom:** not captured on the other lines (the Q&A choices, the 03:00 reveal, the relic handover, the mistake line), only on the change line.
  - **Branches not hit:**
    - a customer replaced after walking out;
    - a bag dumped during the chores.
  - **Untested:** the English locale.
  - **Not seen in a capture:**
    - พี่แอน's walk;
    - the fake manager's tint;
    - the handover pose.
  - **Music:** whether the level sits right against the shift music.
- **Polish noted:**
  - In the task note's Kalam font, "[Z]" looked like "[2]". The note's delivery line now says "ส่องตาแมวก่อน" with no key; พี่แอน's spoken line keeps [Z].
  - "Nightmare" in พี่แอน's change line shows in the dialogue font's Latin face.
- **Backups:**
  - Studio's copies from before the push: `studio_backup/2026-12-06_docs23_pkg5_studio_before/`.
  - The repo's copies from before the edits: `studio_backup/2026-12-06_docs23_pkg5_repo_before/`.
  - Studio equalled the repo base for all 7 files, so every push was a clean replace. `Day1Tutorial` is new.

### Package 6 (ending C): stand-in saved in place version 509; the real clips `ShoulderCurl` and `GrabPull` were approved, merged, pushed and Play-tested 2026-12-13 (not saved yet)
- **Server (`TutorialService`):**
  - After the fake manager leaves, step 12 walks พี่แอน to the ending spot `(10.4, 3, 38.9)` (her back to the counter), still looking after him. It sends `EndingC { AnneName, AnneAt, PlayerAt, HaunterAt }` and waits for the reply. The tutorial then completes as before.
  - The player's spot is `(10.6, 3, 42.9)`, facing her. The Haunter's floor is `(10.4, 0.07, 35.3)` on the customer side, facing her.
  - New test switch: the workspace attribute `DebugTutorialEnding = true`, set on the Play server with `DebugTutorialSkipDay0`, jumps straight to the ending 8 s after Day 1 begins (the store lights come up first).
- **Client (new module `TutorialEndingC`, required by `Day1Tutorial` for the new `EndingC` op):**
  - **Takeover:** it locks the camera at the player's eyes (the body hidden), hides the HUD, keeps the store ambience at 4 % and moves a player who wandered off back under a short black blink.
  - **Steps 2–3:** 1.5 s of silence, then she turns to the player and says "เรียบร้อย เก่งมากเลยนะคืนแรก" (the line closes itself after 2.6 s). The stand-in had only her smile dropping (a head tilt and a freeze); since 2026-12-13 step 3 is `ShoulderCurl` (see "Clips wired in" below).
  - **Step 4:** the Haunter (its own client rig) rises behind her over 1.1 s and plays `Scream` with `SfxGhostScream` and `SfxHorrorStinger`; she flinches. The view lifts to take in its face above her head.
  - **Step 5 (the stand-in, replaced by `GrabPull` 2026-12-13):** a cut to a tighter shot. `LungeBite` from 0.30 s, placed so its mouth lands on the outer edge of her right shoulder at 0.56 s, so its eyes show beside her head. At contact: `PlayHaunterJumpscare`, a blood spray, splats on the counter top, 6 drops on the lens that run down, a red flash (none with Reduce Flashing) and a shake kick. She is dragged back over the counter and down in 0.36 s, then hidden.
  - **Step 6:** silence, and its breathing from behind the counter (a stand-in for the wet sounds).
  - **Step 7 (to be redone per docs/25: 3 test versions of a plain rise and a neck snap, the user picks one):** its head rises over the counter's far edge for 2.6 s (0.6 studs to the left, clear of the hanging "POS 1" sign). Then `MouthScare` with `VoiceRuleIsRule`, while the field of view pushes in to 38°.
  - **Step 8:** a cut to black, held black for the manager talk (package 7). The client then answers.
  - Reduce Flashing scales the shake to 35 % and drops the red flash.
- **PosDayCard fix (shared UI):** its cut to black showed the empty POS box. A CanvasGroup at GroupTransparency 1 still drew its last frame, so the box is now hidden with `Visible` whenever it isn't typing. Checked: `ToBlack` gives plain black, and a card still types "03:00".
- **Play-test (Studio, test switch, 3 runs):**
  - All steps play in order, with no errors in the console.
  - **First run:** she stood 2.9 studs from the camera and hid the Haunter's scream. The bite happened behind her body. The lens drops were large red discs.
  - **Fixes:** she now stands 4 studs away. The scream ends with its face in frame over her head. The bite is on the outer edge of her shoulder. The drops are smaller and run into streaks.
  - **Last run:** the scream over her head, its face at her shoulder in the cut, the red flash and the drag down, then the head rising past the POS sign with its arms spread over the counter.
- **New clips (approved by the user 2026-12-13, "Use them"):**
  - `GrabPull` (step 5) and `ShoulderCurl` (step 3) are keyed on the Rigify controls in `model/ghosts/special/shift_haunter_anim_tutorial.blend`, a copy of `shift_haunter_anim.blend`; the original is not written to.
  - Both are authored with `model/_pipeline/characters/haunter_tutorial_clips.py` (`build`, then `sheet` for the contact sheet).
  - **Added beyond the spec:** step 3's fingers curling over her shoulder need a clip of their own, so `ShoulderCurl` is new too.
  - Only these two clips were merged into `ShiftHaunterRig.luau` (exported from the tutorial blend and spliced in after `Scream`; a header note there says a re-export from `shift_haunter_anim.blend` alone would drop them, so copy the two actions over first).
  - **Baked and checked 2026-12-06:** both clips sit on the controls with no error (FK 0.00 cm / 0.00°). `shift_haunter_anim.blend` is byte for byte what it was (same MD5).
  - **The anim blend's game skeleton has extra helper bones** (`follow_*`), so `haunter_rig_clips.to_blender` fails there. The script keys only the 65 game bones.
  - **Sheets for review:**
    - `model/ghosts/special/review/tutorial_clips_sheet_2026-12-06.png`: rows 1–2 are `ShoulderCurl` at 0 / 0.5 / 0.9 / 1.3 / 1.8 s, rows 3–4 are `GrabPull` at 0 / 0.18 / 0.30 (bite) / 0.42 / 0.60 s, each from the player's side and from three-quarter. A yellow R6 box stands in for พี่แอน where the game places her.
    - `tutorial_ending_ingame_2026-12-06.png`: key frames of the stand-in in Play.
- **Clips wired in (2026-12-13; pushed to Studio, not saved):**
  - **`ShiftHaunter.Pose` takes an optional blend** `{ clip, seconds, weight }`: the pose is lerped toward that clip's pose (root, joints and slides) by `weight`. Existing callers pass nothing and are unchanged.
  - **Step 3 (`ShoulderCurl`):** the rig is made and measured before it is seen. Its anchor puts the left wrist (`HandL`, at the clip's end) at `(-1.35, 1.3, 0.5)` in her frame (her pivot is the torso centre; her right is +X, behind her is +Z). The clip was authored for `(-1.0, 1.3, 0.45)`, but there the rising claws crossed her face: her real head with its bob is wider than the authoring box. The light stays off behind the counter. At 0.95 s the claws land and her smile drops (the head tilt and freeze); the shot holds 0.7 s after the clip ends.
  - **Step 4:** the light comes on. The anchor eases from the curl's to the rise's over 1.1 s while the pose blends from `ShoulderCurl`'s last pose into `Scream`'s first over 0.45 s, so it does not pop. The rest is as before.
  - **Step 5 (`GrabPull`):** it strikes straight out of the scream (its first pose is the scream's last); the anchor eases to the bite spot over 0.18 s. The mouth lands at 0.30 s on `(0.95, 1.05, 0.35)` in her frame, the outer edge of her right shoulder. The contact effects are unchanged. She then follows the Mouth landmark, tipping back about the bite up to 70° by 0.60 s, arms flung out. From 0.55 s it sinks 5.5 studs over 0.35 s with her, then she is hidden and the rig removed.
  - **Play-test (Studio, test switches, 4 runs, no script errors):** the claws come up beside her head and settle over her left shoulder; their tips sweep briefly over the top of her hair (about 0.25 s) before they settle. On the rise the hand slides down her front for about a frame. Then the head rises behind her and screams, the strike and bite land on her right shoulder with its eyes beside her head, she is hauled back and gone under the counter about 0.6 s after the bite, and the peek follows as before. Key frames: `docs/mockups/2026-12-13_ending_c_clips.png`.
  - **Backups:** the repo's copies from before the edits are in `studio_backup/2026-12-06_docs23_clips_repo_before/` (`ShiftHaunterRig`, `ShiftHaunter`, `TutorialEndingC`, and this doc). Studio's copies from before the pushes are in `studio_backup/2026-12-06_docs23_clips_studio_before/` (2026-12-06) and `studio_backup/2026-12-13_docs23_clips_studio_before/` (2026-12-13). Studio equalled the repo base each time (`ShiftHaunterRig` was already the merged copy), so each push was a clean replace.
- **Not checked:**
  - The full path from Day 0 without the test switches.
  - The English locale.
  - The Reduce Flashing setting in a run.
  - The wet sounds: no Creator Store candidate has been measured yet; the breathing stands in.
- **Backups:**
  - The repo's copies from before the edits: `studio_backup/2026-12-06_docs23_pkg6_repo_before/` (`TutorialService`, `Day1Tutorial`) and `studio_backup/2026-12-06_docs23_pkg6b_repo_before/` (`PosDayCard`).
  - Studio's copies from before the pushes: `studio_backup/2026-12-06_docs23_day0walk_studio_before/`. All of them equalled the repo base, so each push was a clean replace. `TutorialEndingC` is new.
