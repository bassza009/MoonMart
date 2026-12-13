# Round 2026-12-13: ending C step 7 redo, the neck snap

The user's request: redo the moment the Shift Haunter comes back up from behind the counter after it has eaten พี่แอน (docs/23 ending C, step 7). Make about 3 versions. In each it just rises up and then its neck snaps. The voice "กฎ..ก็ต้องเป็นกฎสิ" stays, and the lights flicker while it rises.

Grilled in 10 questions; every answer was the recommended one.

## Today's step 7 (to be replaced)
- **Rise:** `TutorialEndingC` holds `MouthScare` at 0 s and raises its face from y 1.0 to y 4.35 over 2.6 s. The face sits at the counter's far edge, 0.6 studs to the player's left of `HaunterAt`.
- **Line:** `MouthScare` plays with `VoiceRuleIsRule` while the FOV pushes in from 44° to 38°.
- **End:** step 8 cuts to black 3.2 s after the line.

## Locked decisions
1. **Purpose of the 3 versions:** they are test builds. The user picks one, and the other two are removed. No random pick at play time.
2. **The 3 versions:** each one rises plainly and then the neck snaps. They differ in the rise and in the snap.
   - **A (slow, still, snap):** it rises slowly (about 2.6 s) to its shoulders, then stares without moving for 1 s. Then one crack, and its head folds sideways about 100°.
   - **B (moves in the dark):** it moves only while the lights are off, and each time they come back on it is higher. The lights then come back on and stay steady, and its neck snaps backward so the head hangs back.
   - **C (snaps in steps):** it rises fast (about 0.8 s) to its chest. Then the neck snaps 2–3 times, and the head twists a step further each time until it is nearly upside down.
3. **How the snap is made:** in code, by rotating the Neck and Head bones on top of the held pose. It is easy to tune in Play, and it needs no Blender contact sheet. A keyed Blender clip can come later, but only if the user wants more detail after picking a version.
4. **Snap sound:** one short, dry bone crack from the Creator Store, played on every snap. In C each step plays it again with a slightly different pitch. Measure its loudness in Play before using it. Mild gore: no wet layer.
5. **Voice line:** "กฎ..ก็ต้องเป็นกฎสิ" plays about 0.5 s after the (last) snap. The broken head keeps its pose and its jaw opens to speak.
6. **Light flicker:** the whole store flickers, but only while it rises. The lights are steady by the snap and stay steady through the line. B needs real darkness, so lights near the counter alone are not enough.
7. **Reduce Flashing:** use the existing single slow dim (`AtmosphereAudioController:TriggerRuleLightFlicker` already does this when the setting is on) instead of the flicker. In B it rises once, during the dim. The snap's shake is scaled to 35 %, like the rest of ending C.
8. **Look while rising:** plain. Its mouth is closed, its arms hang at its sides, and it stares without blinking, with blood around its mouth instead of an open jaw. The jaw opens only for the line, after the snap.
9. **Review:** a new test switch, the workspace attribute `DebugTutorialPeekVariant` = `"A"`, `"B"` or `"C"`, set on the Play server alongside `DebugTutorialSkipDay0` and `DebugTutorialEnding`. Claude records every version and sends key-frame sheets. The user can also play them in Studio, because the ~9 fps capture can't show the flicker's timing or the sound.
10. **End:** a hard cut to black about 0.3 s after the last word, with no 3.2 s hold. Until the user picks, A plays by default.

## Build notes
- **Existing pieces:**
  - The flicker: `AtmosphereAudioController:TriggerRuleLightFlicker("StoreWide", nil, nil, seconds)`. It already handles Reduce Flashing.
  - The voice: `PlayVoiceLine("VoiceRuleIsRule")`.
  - The rig's bones: `Neck` (parent `Chest`) and `Head`.
  - The blood landmarks: `Mouth`, `TeethLower`.
- **Needs adding:**
  - A per-bone extra rotation in `ShiftHaunter.Pose` (today it only has `headYaw`).
  - A held pose with the arms down and the mouth closed (posed in code, or held from an existing clip).
  - A blood mark at the mouth.
  - A Creator Store crack sound in `AudioConfig`.
  - B's flicker must be driven from the ending, so the Haunter moves exactly while the lights are off. The existing flicker runs its own random pattern, so B needs its own on/off timing or a hook into the flicker.
- Step 8 waits for the line's length plus 0.3 s, not a fixed 3.2 s.
- **After the user picks:** remove the other two versions and the switch, and update docs/23 Package 6.

## Built 2026-12-13 (pushed to Studio and Play-tested, not saved)
- **Code:**
  - `TutorialEndingC` step 7 plays variant `workspace:GetAttribute("DebugTutorialPeekVariant")` (A when unset); the specs are in `PEEK_SPECS`.
  - `ShiftHaunter.Pose` takes `boneRot` (extra rotation by bone name).
  - `AtmosphereAudioController` has `SetScriptedLightLevel(level)` and `EndScriptedLightLevel()`. The ending also relights in its cleanup.
  - `AudioConfig` has `SfxBoneCrack` (asset 9113542363, Pro Sound Effects "Bone Cracks 10", 0.6 s, dry).
- **Variants as built:**
  - A: rise 2.6 s, still 1 s, crack at 3.6 s (roll 100°), voice at 4.1 s.
  - B: three dark windows (0.3–0.8, 1.4–1.9, 2.5–3.0 s), crack at 3.8 s (head back 75°), voice at 4.3 s.
  - C: rise 0.8 s, cracks at 1.3, 1.75 and 2.2 s (pitch 0.9 / 1.0 / 1.12), voice at 2.7 s.
  - The folded head lifts 0.7–0.8 studs with the snaps so it stays above the counter. The jaw is closed until the line, when it opens.
- **Test result:** all three ran with no script errors. Key frames: `docs/mockups/2026-12-13_ending_c_peek_variants.png`.
- **Not done or not checked:**
  - Blood is two dark balls on the chin, a stand-in for a painted mark.
  - The loudness of the crack and the real length of the voice line were not measured; `VOICE_SECONDS = 3.0` is an estimate, so the cut to black may come early or late.
  - Reduce Flashing was not run.
  - The flicker's timing and the sound can't be seen in the ~9 fps capture, so the user should play them.
- **Side finding:** the repo's `AtmosphereAudioController` had `Enum.EasingStyle.Completed` where Studio has `Enum.PlaybackState.Completed`. The repo now matches Studio.
- **Backups:** Studio's copies from before the push are in `studio_backup/2026-12-13_docs25_studio_before/`.
