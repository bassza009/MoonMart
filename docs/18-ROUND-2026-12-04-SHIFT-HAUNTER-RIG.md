# Round 2026-12-04: new Shift Haunter rig and animation

The user sculpted a new Shift Haunter in `model/ghosts/special/shift_haunter_artist_head_mirror.blend`:
- **Look:** gaunt and hunched, with long arms and long clawed fingers, long silver hair, a loincloth, and an open fanged mouth.
- **Collection `01 | Fresh sculpt`:**

  | Object | What it is | Tris (evaluated) |
  |---|---|---|
  | `GEO-Fresh_anatomy_from_block` | body | 146k |
  | `GEO-Plica_silver_layers` | hair | 227k |
  | `GEO-Riven_flax_and_folded_waist` | cloth | 40k |
  | `head` | head | 4.6k |
  | `Eye` | eyes | 1.9k |
  | `GEO-Fresh_crowns_and_tongue` | teeth + tongue | 3.5k |

- **Current state:** no vertex groups. The `metarig` is empty. The rest pose is the sculpted hunch.
- **Textures:** some still point at `%TEMP%` folders (`MoonMart_fresh_groom_v1`, `MM_fresh_skull_maps`). Copy them into `model/ghosts/special/textures/` before baking.

## Locked decisions (grill, 8 questions)

| # | Topic | Decision |
|---|---|---|
| 1 | Animation system | **Keep the data-driven rig.** Blender exports a new `src/shared/Config/ShiftHaunterRig.luau` (bones, parts, clips, landmarks); `ShiftHaunter.luau` poses the Bones itself. No Animation uploads. Same bone names as today where they exist, so the 6 callers keep working. **Add a mouth-only face rig**, because the scares lean on the mouth opening. |
| 2 | Mouth rig | **Unhinging jaw + tongue, 8 bones:** Jaw, UpperLip, LowerLip, MouthCornerL/R, Tongue1–3. The jaw can drop to the chest and slide forward; the corners stretch past human limits. The lower teeth follow the Jaw and the upper teeth follow the Head. The tongue is split out of `GEO-Fresh_crowns_and_tongue` into its own skinned part. The rest pose stays the sculpted half-open snarl. |
| 3 | Fingers | **2 joints per finger**, 5 fingers per hand: 20 bones. They curl the claws in LungeBite/JumpScare/IdleTwitch. |
| 4 | Hair and cloth | **Spring in code.** Hair gets 4 chains × 3 bones and the loincloth 3 chains × 2. `Haunter.Pose` adds lag and sway on top of every clip, so they aren't keyed. |
| 5 | Triangle budget | **About 45k in 4 skinned MeshParts:** body 18k, head + teeth + tongue + eyes 12k, hair 10k as cards, cloth 5k. Normal maps are baked from the sculpt. Each part must stay under Roblox's 20k triangle limit. Textures are 1024 (Roblox caps images at 1024). |
| 6 | Motion feel | **Smooth body with twitchy neck, head and fingers.** The torso and limbs move slow and heavy. Neck, head and fingers get short held frames and sudden snaps (constant-interpolation beats). |
| 7 | Clips | **Redo all 7** to fit the new body: Walk, Run, IdleStanding, IdleSeated, LungeBite, JumpScare, MouthScare. **Add Scream** (stands, jaw unhinges, tongue writhes) **and IdleTwitch** (neck cracks to the side, fingers curl; plays in random turns with IdleStanding). |
| 8 | Scream in the hunt | **When the red-light hunt first spots a player:** it stops, screams for about 1.2 s, then runs. At most once per chase. |

## Defaults (not asked)
- **Height:** stays 9.5 studs in game. The runtime scales the authored rig (`scale` in the rig data). Landmarks Face/Mouth/Skull/Throat are re-measured on the new head.
- **Spine:** gets a Spine bone between Pelvis and Chest so the hunch can bend and crack.
- **Review:** each clip is reviewed as a rendered contact sheet in Blender before anything goes to Studio.
- **Old Haunter:** the old mesh and rig data are kept as backups (`ghost_shift_haunter*.blend`, the current `ShiftHaunterRig.luau` in a Studio backup).
- **Ask the user first:**
  - before uploading the 4 meshes and their textures;
  - before saving the place.

## Build order
1. **Prep:** copy textures out of `%TEMP%`; split the tongue from the teeth; apply mirrors.
2. **Low-poly:** decimate or retopo each part to budget, with UVs; bake normal, color and roughness from the sculpt.
3. **Armature:** 22 existing bones + Spine + 8 mouth + 20 fingers + 12 hair + 6 cloth = 69 bones. Weight-paint, then check deformation in extreme poses (jaw unhinged, fingers curled, deep crouch).
4. **Clips:** key the 9 clips at 30 fps with the motion feel above; render a contact sheet for each for the user's review.
5. **Export:** the skinned FBX (4 parts) and the generated `ShiftHaunterRig.luau`.
6. **Code (needs Studio):**
   - spring chains in `Haunter.Pose`;
   - IdleTwitch rotation in apparitions and hunt idles;
   - Scream on the hunt's first sighting (`RedLightHunt` Patrol→Chase).
7. **Studio:** ask before uploading; import into `ShiftHaunterMesh`; play-test the apparitions, hunt, jump scare, mouth scare and Index photo; ask before saving.

**Blocked now:** the Roblox Studio MCP fails to connect from this session (`Server's protocol version is not supported`). Steps 1–5 run in Blender (`D:\SteamLibrary\steamapps\common\Blender\blender.exe`, 5.3) without Studio.

## As built (2026-12-04, steps 1–5 done, 6–7 staged)
Where it differs from the plan above, this section wins.
- **Scripts** (`model/_pipeline/characters/`, rerun in this order from the user's sculpt; none of them saves the sculpt):
  1. `haunter_rig_prep.py`: relinks the textures, then builds the "GAME | Shift Haunter" meshes and saves `model/ghosts/special/shift_haunter_rig.blend`.
  2. `haunter_rig_bake.py`: bakes the body maps from the subdivided sculpt and resizes the head and cloth maps.
  3. `haunter_rig_armature.py`: builds the armature and weights, then writes `haunter_rig_bones.json`.
  4. `haunter_rig_clips.py`: writes the Blender actions and `out/ShiftHaunterRig.luau`.
  5. `haunter_rig_export.py`: writes the FBX.
  - `haunter_sheet.py` renders the review sheets.
- **Meshes:** 7 skinned parts, 39,844 tris in all:
  | Part | Tris | Studio setup |
  |---|---|---|
  | Body | 17,910 | SurfaceAppearance (Color / Normal / Roughness 1024) |
  | Head | 4,592 | SurfaceAppearance, 1024 |
  | Cloth | 4,974 | SurfaceAppearance, 512 |
  | Hair | 6,944 | 170 alpha cards; SurfaceAppearance (AlphaMode Transparency), DoubleSided |
  | Eyes | 1,920 | Neon |
  | Teeth | 3,000 | plain colour |
  | Tongue | 504 | plain colour |

  Roblox allows one SurfaceAppearance per MeshPart, so the eyes, teeth and tongue are separate parts with their own material.
- **Armature: 65 bones, not 69.** Pelvis, Spine, Chest, Neck, Head; 8 mouth bones; per side Arm/Forearm/Hand, 5 fingers × 2, Thigh/Shin/Foot/Toes; hair 4 chains × 3; cloth 3 chains × 2. The plan's count of 22 "existing" bones was too high. The old Throat bone is now a landmark on the Head, and the old hair chains were renamed (HairFL/FR/BL/BR). No caller uses either: callers ask only for HandL/HandR and the Face/Throat landmarks, and all of those exist. Each vertex has at most 4 influences, and every vertex is weighted.
- **Clips (30 fps, linear keys plus held snaps):**
  - IdleStanding 3 s, IdleTwitch 2.6 s, IdleSeated 3 s (the gargoyle squat with the hands planted on the floor), Walk 1.25 s, Run 0.62 s, LungeBite 1.1 s, JumpScare 2.3 s (timing unchanged for CutsceneController), MouthScare 1.3 s, Scream 1.2 s.
  - The review sheets are `model/ghosts/special/review/clip_*.png`, plus `feet_closeup.png`.
  - **Feet planted:** the user said the feet floated. Every key now levels each foot that is within ~6 cm of the floor (Foot, then Toes), back to the sculpt's sole slope, before the pelvis height is solved. Stance feet in Walk/Run and the squat feet in IdleSeated/JumpScare lie flat; swing feet keep their authored pitch.
  - **Jaw unhinge:** the user said the lower jaw sank into the neck, then drew the side profile they want (red lines): the lower jaw drops straight down under the upper teeth, the front of the open mouth is a vertical line, both teeth rows stay level, and the under-jaw line runs back to the throat. `mouth(jaw)` is on a 0–100 scale:
    - Up to 24 the jaw swings on its hinge.
    - Past 24 the hinge only eases to 28° at 100. The rest of the opening is a slide of the whole jaw, solved from the real teeth (`solve_jaw_slide`): at 100 the lower front teeth sit 19 cm straight below the upper front teeth and 1.2 cm behind them. The slide is 7.8 cm forward and 6.6 cm down. The mouth corners slide half that.
    - `level_head` counter-rotates the Head so the skull points 6–8° up in MouthScare, Scream and the JumpScare rear/devour, so the open mouth faces forward instead of folding into the throat.
    - The close-up is `review/jaw_closeup.png` (Scream side, MouthScare front, JumpScare).
    - The bind pose is unchanged, so the FBX needs no re-export.
  - **New data field:** the slide is a new `move` field in the rig data: studs in the parent's frame, delta-encoded like `rot`, applied before the rotation. The staged `ShiftHaunter.luau` decodes it.
  - **Data fix:** a `lua()` bug had written numpy floats as `np.float64(...)`, so the 131 KB file would not have loaded. It is fixed: the file is now 111 KB with balanced braces.
- **Rig blend backups:** at 20:46 something other than these scripts saved over `shift_haunter_rig.blend` with a version that has no armature or actions. That copy is kept as `shift_haunter_rig_overwritten_2046.blend`. The good 20:36 copy is `shift_haunter_rig_good_2036.blend`, and it was restored before the foot fix.
- **Rig data:** `out/ShiftHaunterRig.luau`, 111 KB, version 2. Frames are delta-encoded: each one lists only the bones that changed since the previous frame.
- **Export:** `model/ghosts/special/exports/ghost_shift_haunter_rig.fbx` (9.1 MB, textures embedded), plus `ghost_shift_haunter_rig_textures/` (the 10 PNGs to upload for the SurfaceAppearances) and `ghost_shift_haunter_rig_stats.json`. A re-import check found all 65 bones, bind positions within 0.01 mm, and 7 skinned meshes.
- **Runtime (staged in `model/_pipeline/characters/out/`, not in `src` yet):**
  - `ShiftHaunter.luau` decodes the delta frames.
  - Hair and cloth springs: they hang toward the world, use 60 Hz substeps, trail behind when the anchor moves, and lie on the floor instead of sinking (except in the face-framed cutscenes).
  - `IdleStanding` loops forever inside `Haunter.Pose` as two breaths and then one IdleTwitch, so callers don't change.
  - `RUNTIME_PATCHES.md` lists the `RedHuntView` / `RedLightHunt` edits for the Scream. These need Game QA's go-ahead and Studio.

## Hand-editing rig (Rigify), 2026-12-04
The user asked for a Rigify rig like Blender's human rig, so they can edit the clips themselves.
- **File:** `model/ghosts/special/shift_haunter_anim.blend`. This is the hand-editing file. Rigify ships with Blender and must be enabled. For the IK/FK panel, let the rig's script run: allow Auto Run Python Scripts, or open the text `CTRL-Shift_Haunter_ui.py` and click Run Script.
- **Objects:**
  - `CTRL-Shift_Haunter`: the generated Rigify rig. Animate this one.
  - `RIG-Shift_Haunter`: the 65-bone game skeleton. It follows the controls through constraints. Don't key it.
  - `META-Shift_Haunter`: the metarig (hidden). Regenerate from it only to change the controls themselves.
- **Actions:**
  - The 9 clips are keyed on the controls, at the original key frames, with linear keys.
  - Limbs start in FK (`IK_FK` = 1), which plays the clips exactly. Switch a limb to IK in the Rigify panel; IK lands within about 3 cm on most clips, and 5–8 cm on the deep bends (IdleSeated, LungeBite, JumpScare), so snap IK to FK with the panel before editing in IK.
  - Preview of the controls: `review/rig_controls.png`.
  - Walk and Run carry a `length` property (1.25 s and 0.62 s), because those lengths aren't whole frames at 30 fps; the export stretches the frames to it.
  - `loop` = 1 makes the export's last frame equal its first.
  - A new clip is a duplicated action that keeps the `haunter_clip` property.
- **What reaches the game:**
  - The game rig only rotates body bones. So the torso, spine, neck, head, arm, leg and finger controls count by their rotation.
  - Stretching a limb (IK stretch) or moving a limb tweak does not show in the game. The limb tweak collections are hidden for that reason. The spine tweaks do count.
  - `torso` moves the whole body (the `root`). The mouth controls (jaw, lips, corners, tongue) may also slide (`move`).
  - Hair and the loincloth have no controls. The game's springs move them.
- **Export:** save the blend in Blender, then run:
  `blender -b model/ghosts/special/shift_haunter_anim.blend --python-exit-code 1 --python model/_pipeline/characters/haunter_anim_export.py`
  - It writes `out/ShiftHaunterRig.luau`.
  - It samples every frame and keeps only the frames the game's slerp can't reproduce (within 0.35°).
  - It refuses to write if the game's own FK on the exported numbers misses Blender's pose by more than 0.05 studs or 1°. The first export is within 0.02 studs and 0.33°, at 87 KB.
- **Scripts:**
  - `haunter_rig_controls.py` builds the anim blend from `shift_haunter_rig.blend` and bakes the clips. It refuses to overwrite the anim blend without `--force`, and backs it up first when forced.
  - `haunter_rig_luau.py` holds the shared skeleton tables, FK and Luau writer.
  - `haunter_rig_clips.py` stops writing the Luau once the anim blend exists (`--luau PATH` still writes the procedural version). The refactor was checked: same content as before.
- **How it's wired:**
  - Rigify re-rolls limb and finger bones. So each game bone copies a hidden `follow_<bone>` helper that sits at the game bone's rest pose and rides on the Rigify ORG bone through an Armature constraint.
  - ORG bones are used, not DEF: DEF bones carry B-bone curves and Rigify's anti-twist.
  - The first finger joints follow their control, because Rigify's finger rig takes their twist from the hand.
  - The knee and elbow hinges are rolled to world X, the game's hinge, so IK bends the same way.
- **Bake check:** on every key of all 9 clips, the game skeleton driven by the controls is 0.00 cm and 0.00° from the original clips.

## Side task: store posters (from the posters session)
- **Done there:** 6 posters (5 ads + Now Hiring) uploaded and approved by moderation.
  - Decals: Moon Slush 85430584842433, Noodle Cup 140482419625242, Ice Cream 109750186372564, Night Fuel 131862020367715, Hot Toastie 109293991536906, Now Hiring 81252365379174.
  - A dry run placed all 6 spots in both stores (MoonMartGreybox and TitleBackdropStore) with nothing overlapping. The session ran out of usage before hanging them.
- **Left:** hang them once the Studio MCP is back, play-test, and save on the user's yes. The image-id lookup and the `local SPOTS` dry run (code + result) are copied to `model/props/posters/ads/src/hang_spots_dryrun.txt`:
  - IceCream: west slat bay N, z −12.5
  - HotToastie: west, z 1.0
  - NoodleCup: west, z 19.4
  - NightFuel: stockroom south wall
  - MoonSlush: south wall
  - NowHiring: east stockroom wall
