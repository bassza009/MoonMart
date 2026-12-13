# Moon Mart — Character Design Spec (18 NPCs)

Visual board for approval: [`character-design-board.html`](character-design-board.html) (Thai). This file is the sculptor's spec. Both files come from one data source, so heights, palettes and triangle counts match.

**Sources read:** `docs/07-BLENDER-ASSET-MANIFEST.md`, `src/shared/Config/NpcsConfig.luau`, `src/shared/i18n/th.luau` + `en.luau`, `src/shift/server/Services/NpcDirectorService.luau` (fallback rig, spawn, movement, `poseJoints`), `RuleEngineService.luau` (eye-contact check), `CctvSpectatorController.luau` + `AtmosphereAudioController.luau` (hidden-tell handling), `UniformService.luau` + `Constants.Uniform` (player uniform), `docs/04-MODEL-AND-ASSET-PLAN.md`, `docs/05-RULES-SCRIPT-AND-DIALOGUES.md`.

---

## 1. Locked decisions (from the user)

1. **R6 with smooth skin.** Every character has the 6 R6 parts (Head, Torso, Left/Right Arm, Left/Right Leg) with skin blending across the joints. Standard human ≈ 5.5 studs (1 stud = 0.28 m). Special ghosts are R6 too, may be taller and carry extra accessory meshes. Designs must survive rigid R6 limb swing: no long capes; skirts short or fitted.
2. **People** are realistic Thai / Southeast Asian adults and teens, realistic skin and cloth, 1024² textures (seen up close across the counter).
3. **Ghosts** are creepy with little blood: pale/grey skin, wrong eyes or proportions, frost, dirt, torn clothes, only light unrealistic stains. No open wounds, gore or realistic blood (Roblox Mild).
4. **Budget** ≈ 12,000 triangles per character, accessories included.
5. **Near-normal ghosts** carry subtle tells as separately named, code-toggleable parts (`Tell_*`).
6. **Distinct silhouette + colour block** per character, readable at 20 studs in a dim store.

## 2. Global build rules (apply to every character)

### 2.1 Parts and hierarchy

```
<template name>            Model, PrimaryPart = HumanoidRootPart (pivot = HRP centre)
├─ Humanoid                RigType = R6
├─ HumanoidRootPart        2 × 2 × 1, Transparency 1, CanCollide false
├─ Head, Torso, Left Arm, Right Arm, Left Leg, Right Leg     skinned MeshParts
├─ Acc_*                   accessory MeshParts (WeldConstraint to the listed R6 part)
├─ Tell_*                  tell MeshParts (same rules + attributes listed per entry)
├─ Var_*, Face_Blink       alternative / blink meshes, Transparency 1 by default
└─ Motor6D: RootJoint (in HRP); Neck, LeftShoulder, RightShoulder, LeftHip, RightHip (in Torso)
```

- Template Model name = the `.blend` file name, stored in `ServerStorage.AssetTemplates.Npcs`.
- Keep `Acc_*` / `Tell_*` / `Var_*` **directly under the Model, never inside a sub-Model**: the look-at raycast (`CameraAndMovementController`) climbs to the first ancestor `Model` and expects the NPC.
- Every non-root part: Anchored false, CanCollide false, Massless true. CanQuery true on body + accessories; false on `Tell_GlitchShell` and `Tell_ShadowProxy`.

### 2.2 Smooth skin across R6 joints

- Sculpt one continuous body, then split it into the 6 R6 MeshParts at the neck, shoulder and hip seams. One bone per joint, at the Motor6D pivot (2.3).
- Weight a seam ring about 0.25 stud either side of each joint as a blend of the two parts, so skin and cloth bend instead of shearing at 37° leg swing, 24° arm swing and the 85° reach.
- Final MeshPart names are the Roblox R6 names (the prototype's `*_MBlocky` objects are renamed on export). Keep the prototype's orientation and scale (`model/Blender R6.blend`, 1 stud = 0.28 m).
- **Pilot first:** test the skinned import in Studio on the pilot character before building the rest. If skinning fails, fall back to rigid R6 MeshParts with the same names, attachments and `Tell_*` parts (seams hidden by sleeves, collars and cuffs).

### 2.3 Pivot and joints — dictated by the code

- `NpcDirectorService:StepActiveNpcs` sets the model pivot to **y = 3.0** every frame. The HRP centre must therefore sit **exactly 3.0 studs above the soles** (above the floor, for hovering ghosts), whatever the character's height.
- `poseJoints` writes only **C0**, always with the standard R6 values. Keep C0 standard and put every per-character difference into **C1**:

| Motor6D | Part0 → Part1 | C0 (fixed; code writes it) | C1 (per character, see §5) |
| :-- | :-- | :-- | :-- |
| `RootJoint` | HRP → Torso | (0, 0, 0) | (0, −(L + hover − 2), 0) |
| `Neck` | Torso → Head | (0, 1, 0) | (0, −(neck + head)/2, 0); code never writes Neck, so rest tilt/bow can be baked in |
| `LeftShoulder` / `RightShoulder` | Torso → Arm | (−1.5, 0.5, 0) / (1.5, 0.5, 0) | (0, A/2 − 0.5, 0) |
| `LeftHip` / `RightHip` | Torso → Leg | (−0.5, −1, 0) / (0.5, −1, 0) | (0, L/2, 0) |

- L = leg length, A = arm length (shoulder top to fingertip), hover = gap under the soles. Joint names have no spaces: they match the fallback rig in `createFallbackR6Model`.
- The Torso stays about 2 × 2 × 1 (±0.1) on everyone so the fixed shoulder and hip C0s stay on the body. Extra height goes into the legs, the neck (modelled as part of the Head mesh) and the arms.

### 2.4 Required attachments

| Attachment | Part | Position |
| :-- | :-- | :-- |
| `LookTarget` | Head | Between the eyes, on the face surface (y in §5) |
| `JumpscareCameraAnchor` | Head | Same height, 2.5 studs in front of the face, looking back at it |
| `OverheadTagPoint` | Head | 0.6 stud above the top of the hair/hat (y in §5) |
| `RightGripAttachment` | Right Arm | Palm centre: (0, −A/2, −0.35); standard arm = (0, −1, −0.35) |

Extra per-character attachments are named `Att_*` in the entries (voice, mist, rustle).

### 2.5 Tell parts and other code-facing names

- `Tell_*`: a part that gives a ghost away. Attribute **on the BasePart itself** (the CCTV code ignores attributes on Models/folders):
  - `IsHiddenInNakedEye = true` → seen only on CCTV and through the UV glasses [V] (the glasses also add a Highlight).
  - `IsHiddenInCctv = true` → seen only by the naked eye.
  - no attribute → always visible, but named so code can toggle Transparency.
- `Var_*`: alternative look, Transparency 1 by default.
- `Face_Blink`: closed upper eyelids, Transparency 1 by default, flashed ~0.12 s every 3–6 s by code. Every character that blinks has one; `ghost_unblinking_stare` has none.
- `Att_*`: extra Attachments for sounds and particles.

### 2.6 Materials and textures

- `SurfaceAppearance`: ColorMap (AO baked), NormalMap, RoughnessMap; MetalnessMap only where there is metal (zippers, buckles, watches, flashlight).
- One 1024² atlas for body + clothes, giving the Head/face at least 30% of the UV space (seen 3–5 studs away across the counter). Accessories share a second 1024² atlas, or pack into the first when small.
- Neon bits (eye glows, REC dot, phone screen) are separate untextured parts with custom prop `RobloxMaterial = Neon`. Glass bits (visor, lenses, icicles) use `RobloxMaterial = Glass` + `Transparency`.
- People: realistic skin (roughness 0.5–0.6, pore normal detail). Ghost skins drop the pores and flatten roughness for a waxy, wrong look.

### 2.7 Rating guard (Mild)

No open wounds, gore, exposed flesh or realistic blood on anyone. Ghost stains are dirt, soot, mould-grey, frost and faded smears only. Torn clothing reveals intact (pale/grey) skin.

### 2.8 Rigid-limb clearance

- Arms swing ±24°, legs ±37°; the right arm lifts to 65° when holding a product and 85° when reaching.
- No capes, long coats, long skirts, or hair below the shoulder blades. Hems end at most 0.4 stud below the hip line. Nothing sits on the outer side of the hips or thighs where the arms pass: bags ride at the rear, belt items at the front.
- The right hand belongs to the code (products). Permanent hand props go in the **left** hand.

### 2.9 Creator Store first

Search the keywords in each entry. Take only free items, strip scripts (the pipeline already does this), re-colour to the palette and re-fit to the rig table. Classic R6 Creator Store avatars will not have realistic Thai faces, so expect to reuse clothes and accessories and sculpt the heads.

### 2.10 Colour blocks at 20 studs


| Character | Height | Dominant block | Silhouette hook |
| :-- | --: | :-- | :-- |
| `npc_normal_office_worker` | 5.6 | `#E9E7E1` เชิ้ตขาวคอตตอนยับ | white shirt, diagonal bag strap, loose tie |
| `npc_normal_college_student` | 5.5 | `#6E1F2A` เสื้อช็อปเลือดหมู | backpack hump, open maroon jacket, neck headphones |
| `npc_normal_taxi_driver` | 5.3 | `#9EC3E0` เชิ้ตฟ้าอ่อน | short and stocky, check cloth on one shoulder |
| `npc_normal_night_teen` | 5.4 | `#D9A425` เสื้อยืดมัสตาร์ด | boxy tee + flat cap brim |
| `npc_normal_auntie` | 4.9 | `#F2EEE6` เสื้อคอกระเช้าขาว | shortest, shawl, basket at the left hand |
| `npc_normal_delivery_rider` | 5.8 | `#2E8B57` แจ็คเก็ตเขียว | helmet dome (biggest head) |
| `npc_special_evening_clerk` | 5.3 | `#183058` ยูนิฟอร์มกรม | player-uniform navy + gold stripe |
| `npc_special_inspector` | 5.4 | `#3A3C42` สูทเทาถ่าน | dark jacket, red lanyard + white card, clipboard |
| `npc_special_delivery_driver` | 5.6 | `#1F5FBF` หมวก/โปโลน้ำเงิน | blue cap + crate box |
| `npc_special_patrol_officer` | 5.8 | `#735C3B` ชุดสีกากี | neon vest + peaked cap |
| `ghost_mimic_customer` | 5.5 | `#C8B89A` โปโลเบจ | plain beige polo (deliberately average) |
| `ghost_unblinking_stare` | 5.5 | `#8A8A8C` คาร์ดิแกนเทา | grey cardigan, bob, tilted head |
| `ghost_stockroom_stalker` | 7 | `#0D0D10` ดำเขม่า | 7-stud black stick figure, two eye points |
| `ghost_backdoor_knocker` | 6 | `#3E5F8C` น้ำเงินซีด | driver silhouette, taller, arms to the knee, bowed |
| `sghost_lens_phantom` | 8.5 | `#D8D7CF` ผิวขาวโอเวอร์ | 8.5 studs, long neck, arms below the knee |
| `sghost_freezer_wraith` | 6.5 | `#DCE7EF` ผิวขาวน้ำแข็ง | white-blue, frost spikes on shoulders, floating |
| `sghost_anomalous_corpse` | 6 | `#8B8491` ผิวเทาอมม่วง | hunched, lopsided, black wrappings |
| `sghost_former_manager` | 6.2 | `#22344F` เสื้อกั๊กกรมซีด | navy vest over white sleeves, red tie, too tall |

## 3. Contradictions found and how they were resolved

| # | Contradiction | Resolution |
| :-: | :-- | :-- |
| 1 | Manifest §6 and `NpcsConfig` (`RigType = "Custom"`) give the 4 special ghosts a Custom rig; the user locked R6. | Built as R6 (6 parts, Humanoid R6). An R6 model also satisfies `AssetContract.RigRequirements.Custom` (HRP + `LookTarget` + `JumpscareCameraAnchor`), so no config change is needed. |
| 2 | Manifest budgets 2,500 / 3,000 / 3,200 / 6,000 tris; the user locked ~12k. | ~12k per character, every split ≤ 12,000. |
| 3 | Manifest asks for 256–512² retro textures; the user locked realistic 1024². | 1024² atlases (§2.6). |
| 4 | Manifest, `NpcsConfig.RelatedRuleIds` and doc 05 use the **old** rule numbers; `th.luau`/`en.luau` were renumbered (now RULE_04 = trash at 03:00, RULE_10 = light signals, RULE_13 = stockroom voices…). | Each ghost follows the mechanic the manifest/doc 05 describe, and its look also supports the current in-game text where it overlaps (stalker → stockroom voices + UV glasses; former manager → beckoning outside + voice; lens phantom → stands behind you at the microwave). The rule IDs in config still need re-syncing by whoever owns the rules. |
| 5 | Manifest + doc 05 give `ghost_unblinking_stare` the `EyeContactHazard`; the code sets it only for `SpecialGhost` (and reports the violation as RULE_10). | The stare template carries `EyeContactHazard = true` as a Model attribute: template attributes survive `Clone()`, so it works without code changes. |
| 6 | Code forces the NPC pivot to y = 3.0, but heights range from 4.9 to 8.5 studs. | HRP centre fixed at 3.0 above the soles; height differences go into C1 offsets (§2.3, §5). |
| 7 | The code's fallback palette has a yellow taxi shirt and a teal student; the manifest says light-blue shirt and a shop jacket. | Followed the manifest (light-blue shirt; maroon shop jacket). |
| 8 | Manifest wants the mimic's CCTV layer to be a "torn mouth". | Kept the idea but made it bloodless: a thin black seam to the ears and empty black sockets, no teeth or flesh. |
| 9 | `NpcsConfig` has 3 extra NPCs with no `.blend` (`Special_Monk`, `Special_Manager`, `Ghost_RelicSeeker`). | Out of scope. Palettes here leave room for them (saffron monk; living manager in a dark suit, distinct from the ghost manager's staff vest). |
| 10 | Lens Phantom at 8.5 studs equals the 8.5-stud door height. | Kept 8.5; it needs a head-bowed walk through doors. |

## 4. Code follow-ups these models assume (not done in this task)

1. **Templates don't animate.** `SpawnNpc` fills `Joints` only for the fallback rig, so a cloned template glides without limb swing. After `template:Clone()`, look up the Motor6Ds by the names in §2.3 and fill the `R6JointSet`.
2. **CCTV-only tells leak on spawn.** `CctvSpectatorController` hides `IsHiddenInNakedEye` parts only on start and when CCTV opens or closes, so an NPC spawned later shows its CCTV-only parts to the naked eye until then. Hide them when the NPC is added.
3. **Blink driver** for `Face_Blink` (optional): flash it every 3–6 s on people and the mimic.
4. **Eye aiming** for `Tell_StareEyes` (optional): turn the eyeballs toward the nearest player.
5. **Freezer lurk phase** (optional): set `IsHiddenInNakedEye` on the wraith's body parts while she lurks, clear it on breach.
6. **Rule ID re-sync** between `NpcsConfig`, the manifest and `th/en.luau` (see contradiction 4).
7. **Former manager's CCTV tell:** add `CctvDiscrepancy` to `SpecialGhost_FormerManager.DefaultTellChannels` (the parts already swap by attribute; follow-up 2 also applies to them).


## 5. Height and rig table (all values in studs)

C1 values follow §2.3. `LookTarget` y and `OverheadTagPoint` y are in Head-local space (Head bounds include the neck stub; hair and hats are separate accessories).

| Template | Height | Legs L | Arms A | Neck | Head | Hover | RootJoint C1 y | Hip C1 y | Shoulder C1 y | Neck C1 y | Grip y | LookTarget y | OverheadTag y | Tris |
| :-- | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: | --: |
| `npc_normal_office_worker` | 5.6 | 2.05 | 2 | 0.1 | 1.2 | 0 | -0.05 | 1.025 | 0.5 | -0.65 | -1 | 0.11 | 1.5 | 11,480 |
| `npc_normal_college_student` | 5.5 | 2 | 2 | 0.1 | 1.2 | 0 | 0 | 1 | 0.5 | -0.65 | -1 | 0.11 | 1.45 | 11,530 |
| `npc_normal_taxi_driver` | 5.3 | 1.9 | 1.95 | 0.05 | 1.2 | 0 | 0.1 | 0.95 | 0.475 | -0.625 | -0.975 | 0.085 | 1.375 | 11,010 |
| `npc_normal_night_teen` | 5.4 | 1.95 | 1.95 | 0.05 | 1.15 | 0 | 0.05 | 0.975 | 0.475 | -0.6 | -0.975 | 0.083 | 1.45 | 10,140 |
| `npc_normal_auntie` | 4.9 | 1.75 | 1.85 | 0 | 1.1 | 0 | 0.25 | 0.875 | 0.425 | -0.55 | -0.925 | 0.055 | 1.25 | 11,860 |
| `npc_normal_delivery_rider` | 5.8 | 2.05 | 2 | 0.1 | 1.2 | 0 | -0.05 | 1.025 | 0.5 | -0.65 | -1 | 0.11 | 1.7 | 10,630 |
| `npc_special_evening_clerk` | 5.3 | 1.95 | 1.9 | 0.05 | 1.15 | 0 | 0.05 | 0.975 | 0.45 | -0.6 | -0.95 | 0.083 | 1.4 | 11,240 |
| `npc_special_inspector` | 5.4 | 2.05 | 1.95 | 0.05 | 1.15 | 0 | -0.05 | 1.025 | 0.475 | -0.6 | -0.975 | 0.083 | 1.35 | 11,030 |
| `npc_special_delivery_driver` | 5.6 | 2.05 | 2 | 0.1 | 1.2 | 0 | -0.05 | 1.025 | 0.5 | -0.65 | -1 | 0.11 | 1.5 | 10,170 |
| `npc_special_patrol_officer` | 5.8 | 2.1 | 2 | 0.1 | 1.2 | 0 | -0.1 | 1.05 | 0.5 | -0.65 | -1 | 0.11 | 1.65 | 11,080 |
| `ghost_mimic_customer` | 5.5 | 2 | 2 | 0.1 | 1.2 | 0 | 0 | 1 | 0.5 | -0.65 | -1 | 0.11 | 1.45 | 10,420 |
| `ghost_unblinking_stare` | 5.5 | 2 | 1.95 | 0.2 | 1.15 | 0 | 0 | 1 | 0.475 | -0.675 | -0.975 | 0.158 | 1.425 | 10,600 |
| `ghost_stockroom_stalker` | 7 | 3 | 2.8 | 0.6 | 1.4 | 0 | -1 | 1.5 | 0.9 | -1 | -1.4 | 0.37 | 1.6 | 8,060 |
| `ghost_backdoor_knocker` | 6 | 2.4 | 2.6 | 0.15 | 1.2 | 0 | -0.4 | 1.2 | 0.8 | -0.675 | -1.3 | 0.135 | 1.525 | 10,240 |
| `sghost_lens_phantom` | 8.5 | 3.6 | 3.4 | 1.4 | 1.5 | 0 | -1.6 | 1.8 | 1.2 | -1.45 | -1.7 | 0.775 | 2.05 | 11,840 |
| `sghost_freezer_wraith` | 6.5 | 2.3 | 2.05 | 0.3 | 1.2 | 0.5 | -0.8 | 1.15 | 0.525 | -0.75 | -1.025 | 0.21 | 1.55 | 11,400 |
| `sghost_anomalous_corpse` | 6 | 2.3 | 2.1 | 0.2 | 1.2 | 0 | -0.3 | 1.15 | 0.55 | -0.7 | -1.05 | 0.16 | 1.5 | 11,560 |
| `sghost_former_manager` | 6.2 | 2.5 | 2.05 | 0.3 | 1.2 | 0 | -0.5 | 1.25 | 0.525 | -0.75 | -1.025 | 0.21 | 1.55 | 11,860 |

## 6. People — normal (`model/people/normal/`)

### 1. `npc_normal_office_worker` — ลูกค้า (พนักงานออฟฟิศ) / Customer (Office Worker)

- **File / template:** `model/people/normal/npc_normal_office_worker.blend` → Model `npc_normal_office_worker` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Normal_OfficeWorker` · NormalPerson · WalkSpeed 10 · Tell channels: — · Rules: RULE_01
- **Role:** Tired office worker just off overtime; buys iced coffee + a bento (doc 05 line 1).
- **Height:** 5.6 studs (1.57 m) · legs 2.05 · arms 2 · neck 0.1 · head 1.2
- **Build / age:** Male, ~32, average slim build, slight end-of-day slouch.
- **Face:** Oval face, tired under-eye shadows, light stubble. Black hair, side part, gone a bit messy. No glasses. Expression: exhausted, half-lidded, polite.
- **Outfit (inner → outer):**
  1. White long-sleeve dress shirt, visibly wrinkled, sleeves rolled to mid-forearm, top button open, shirt tail half untucked at the back.
  2. Maroon tie pulled loose, knot hanging at the second button.
  3. Navy slacks with a plain black belt.
- **Footwear:** Black leather oxfords, scuffed toes.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#E9E7E1` | Shirt - cotton poplin, strong wrinkle normal map | เชิ้ตขาวคอตตอนยับ |
| `#262E40` | Slacks - wool/poly, matte | กางเกงสแล็คกรม |
| `#8C2A33` | Tie - silk, low roughness sheen | เนกไทแดงเลือดหมู |
| `#4A3426` | Messenger bag - faux leather, worn edges | กระเป๋าหนังเทียมน้ำตาล |
| `#C99A73` | Skin - medium tan | ผิวสองสี |
| `#16130F` | Hair - black | ผมดำ |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Hair` | Head | 1,300 | Side-part short hair, a few loose strands. |
| `Acc_Tie` | Torso | 300 | Loosened tie, hangs inside the torso width. |
| `Acc_MessengerBag` | Torso | 1,100 | Strap over the RIGHT shoulder to a bag riding on the rear-left hip (behind the hip, so the left arm swing clears it). |
| `Face_Blink` | Head | 80 | Closed upper eyelids, Transparency 1 by default. |

**Gameplay notes**

- Products go in the right hand (RightGripAttachment).
- Bag sits behind the hip, never on the outer thigh where the arm swings.

**Creator Store search:** `office worker`, `dress shirt loose tie`, `messenger bag`, `businessman`, `salaryman`. Must match: White rolled-sleeve shirt + loose tie + navy slacks. A Creator Store shirt/pants pair can supply cloth detail; sculpt the Thai head.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,600 | 2,300 | 1,000 | 1,000 | 900 | 900 | 2,780 | **11,480** |

### 2. `npc_normal_college_student` — ลูกค้า (นักศึกษา) / Customer (Student)

- **File / template:** `model/people/normal/npc_normal_college_student.blend` → Model `npc_normal_college_student` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Normal_CollegeStudent` · NormalPerson · WalkSpeed 11 · Tell channels: — · Rules: RULE_01
- **Role:** Polite engineering student cramming for a deadline; asks for a microwaved bento. Tutorial step 2 customer.
- **Height:** 5.5 studs (1.54 m) · legs 2 · arms 2 · neck 0.1 · head 1.2
- **Build / age:** Male, ~20, lean.
- **Face:** Youthful, slightly round face. Messy black fringe. Thin black rectangular glasses. Expression: polite, sleepy half-smile.
- **Outfit (inner → outer):**
  1. White short-sleeve Thai university shirt, tucked in.
  2. Maroon (blood-red, "lued moo") engineering shop jacket worn open, sleeves pushed to the elbows; embroidered gear patch on the left chest, name embroidery on the right chest.
  3. Black trousers, black belt with a silver university buckle.
- **Footwear:** Black canvas sneakers with white rubber soles.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#6E1F2A` | Shop jacket - heavy cotton twill, faded at seams | เสื้อช็อปเลือดหมู |
| `#ECEAE4` | Uni shirt - cotton | เชิ้ตนักศึกษาขาว |
| `#1E1E22` | Trousers - poly, matte | กางเกงดำ |
| `#3A3D42` | Backpack - nylon | เป้ไนลอนเทาเข้ม |
| `#F1F1F1` | Headphones - glossy plastic | หูฟังขาว |
| `#D7AA84` | Skin - light tan | ผิวขาวเหลือง |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Hair` | Head | 1,200 | Messy fringe. |
| `Acc_Glasses` | Head | 250 | Thin black rectangular frames, lenses as one Glass quad pair. |
| `Acc_Headphones` | Torso | 600 | Over-ear headphones resting around the neck on the collarbones (welded to Torso, not Head, so they stay on the shoulders). |
| `Acc_Backpack` | Torso | 1,100 | Square backpack; straps run over the shoulders inside the arm line. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- First customer of the tutorial: must read friendly and plainly human.
- Right hand holds the bento.

**Creator Store search:** `student backpack`, `headphones around neck`, `school backpack accessory`, `university uniform`, `work jacket`. Must match: Open maroon work jacket over white shirt; backpack and neck headphones are common free accessories.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,500 | 2,200 | 950 | 950 | 850 | 850 | 3,230 | **11,530** |

### 3. `npc_normal_taxi_driver` — ลูกค้า (คนขับแท็กซี่) / Customer (Taxi Driver)

- **File / template:** `model/people/normal/npc_normal_taxi_driver.blend` → Model `npc_normal_taxi_driver` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Normal_TaxiDriver` · NormalPerson · WalkSpeed 10 · Tell channels: — · Rules: RULE_01
- **Role:** Chatty night taxi driver on a break; cup noodles + water; checks his wristwatch.
- **Height:** 5.3 studs (1.48 m) · legs 1.9 · arms 1.95 · neck 0.05 · head 1.2
- **Build / age:** Male, ~55, stocky with a belly, shorter than average.
- **Face:** Broad square face, deep smile lines, sun-darkened skin, short grey-black crew cut, thin moustache. Expression: easy-going smile.
- **Outfit (inner → outer):**
  1. Light-blue short-sleeve button shirt, untucked; breast pocket with a pen and folded receipts.
  2. Pha khao ma (red/green check cotton cloth) draped over the LEFT shoulder: front end to mid-chest, back end to the shoulder blade, kept inside the arm line.
  3. Grey-khaki work trousers.
- **Footwear:** Black/navy thick rubber sandals, bare toes.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#9EC3E0` | Shirt - cotton, sweat-soft | เชิ้ตฟ้าอ่อน |
| `#B4372E` | Pha khao ma check - red, woven cotton | ผ้าขาวม้าแดง |
| `#2F6B3E` | Pha khao ma check - green | ผ้าขาวม้าเขียว |
| `#6A6455` | Trousers - poly twill | กางเกงกากีเทา |
| `#A87650` | Skin - sun-tanned | ผิวคล้ำแดด |
| `#233044` | Sandals - rubber; watch steel #9A9A9A | รองเท้าแตะยาง |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Hair` | Head | 700 | Short crew cut, grey at the temples. |
| `Acc_PhaKhaoMa` | Torso | 900 | Draped check cloth, stiff (no cloth sim). |
| `Acc_Watch` | Left Arm | 250 | Steel watch on the LEFT wrist, dial facing up. |
| `Acc_PocketPen` | Torso | 80 | Pen in the breast pocket. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- Interact animation lifts the left wrist to look at the watch (doc 05).
- Right hand holds products.

**Creator Store search:** `taxi driver`, `plaid scarf shoulder`, `old man shirt`, `dad`, `sandals`. Must match: Light-blue short-sleeve shirt; the pha khao ma can start from a plaid scarf accessory, recoloured red/green.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,600 | 2,500 | 1,000 | 1,000 | 950 | 950 | 2,010 | **11,010** |

### 4. `npc_normal_night_teen` — ลูกค้า (วัยรุ่น) / Customer (Teen)

- **File / template:** `model/people/normal/npc_normal_night_teen.blend` → Model `npc_normal_night_teen` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Normal_NightTeen` · NormalPerson · WalkSpeed 11 · Tell channels: — · Rules: RULE_01
- **Role:** Teen out late; buys a bag of chips; says the fog outside is weird tonight.
- **Height:** 5.4 studs (1.51 m) · legs 1.95 · arms 1.95 · neck 0.05 · head 1.15
- **Build / age:** Female, ~17, slim.
- **Face:** Small oval face, light makeup, small stud earrings, low ponytail pulled through the back of the cap. Expression: bored, chewing gum, eyes drifting to her phone.
- **Outfit (inner → outer):**
  1. Mustard oversized tee with a large black abstract print (no real brand). Dropped shoulders to the elbow; hem ends 0.35 stud below the hip line and flares slightly so the legs swing inside it.
  2. Black bike shorts to mid-thigh.
  3. White crew socks.
- **Footwear:** Chunky white sneakers with grey soles.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#D9A425` | Tee - cotton jersey, washed | เสื้อยืดมัสตาร์ด |
| `#18181B` | Cap + shorts + print - twill/lycra | หมวก/กางเกงดำ |
| `#EDEDED` | Socks + sneakers - knit/leather | ถุงเท้า/รองเท้าขาว |
| `#8C8C8C` | Sneaker soles - rubber | พื้นรองเท้าเทา |
| `#D9AD8A` | Skin - light | ผิวขาวเหลือง |
| `#2A1E16` | Hair - dark brown-black | ผมน้ำตาลเข้ม |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Cap` | Head | 700 | Black baseball cap, flat brim, worn forward. |
| `Acc_Ponytail` | Head | 600 | Through the cap gap, ends at the nape (clear of the torso). |
| `Acc_Phone` | Left Arm | 200 | Phone in the LEFT hand; screen is a separate face (custom prop RobloxMaterial = Neon, dim). |
| `Acc_Earrings` | Head | 60 | Small studs. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- Phone stays in the left hand; right hand is free for products.
- Brightest colour block among the customers: reads at 20 studs.

**Creator Store search:** `oversized t-shirt`, `baseball cap ponytail`, `streetwear girl`, `chunky sneakers`, `phone in hand`. Must match: Oversized tee + cap + bike shorts; keep the tee hem short (no long dress-like tee).

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,500 | 2,000 | 1,000 | 1,000 | 1,000 | 1,000 | 1,640 | **10,140** |

### 5. `npc_normal_auntie` — ลูกค้า (คุณป้า) / Customer (Auntie)

- **File / template:** `model/people/normal/npc_normal_auntie.blend` → Model `npc_normal_auntie` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Normal_Auntie` · NormalPerson · WalkSpeed 8.5 · Tell channels: — · Rules: RULE_01
- **Role:** Neighbourhood auntie buying milk for her grandchild; "why is this store so cold"; walks slower than others.
- **Height:** 4.9 studs (1.37 m) · legs 1.75 · arms 1.85 · neck 0 · head 1.1
- **Build / age:** Female, ~65, short, soft rounded build, slight forward stoop (8 deg, baked into the Neck C1 rotation and torso sculpt).
- **Face:** Round face, kind wrinkles, grey hair in a low bun with a few loose strands, small gold earrings. Expression: warm, a little worried.
- **Outfit (inner → outer):**
  1. Suea kho krachao: thin white cotton blouse with a scalloped lace neckline, short sleeves.
  2. Lilac-magenta light knit shawl over the shoulders, loosely knotted at the chest. Back drape stops at the shoulder blades; sides stop at the shoulder point so the arms swing free.
  3. Dark-green batik pha thung cut as split-leg wide trousers to mid-calf (reads as a sarong, but each R6 leg swings cleanly).
- **Footwear:** Brown flat leather sandals.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#F2EEE6` | Blouse - thin cotton + lace trim | เสื้อคอกระเช้าขาว |
| `#A0568F` | Shawl - light wool knit | ผ้าคลุมไหล่ม่วงชมพู |
| `#2F4A3A` | Batik base - cotton | ผ้าถุงบาติกเขียว |
| `#B38A3E` | Batik motif + rattan basket | ลายบาติก/หวาย |
| `#B98763` | Skin - medium, aged | ผิวสองสี |
| `#A8A39C` | Hair - grey | ผมหงอก |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_HairBun` | Head | 900 | Low grey bun with loose strands. |
| `Acc_Shawl` | Torso | 1,200 | Short knit shawl, knot at the chest; never past the shoulder point. |
| `Acc_Basket` | Left Arm | 1,300 | Small rattan basket (0.9 x 0.6 x 0.6 stud) held by its handle in the LEFT hand; a folded cloth and a coin purse inside. |
| `Acc_Amulet` | Torso | 120 | Small Buddha amulet on a thin gold chain. |
| `Acc_Earrings` | Head | 60 | Small gold hoops. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- Carries the basket per the manifest, in the LEFT hand. RightGripAttachment stays free for the product the code hands her.
- Short legs (1.75): the rig table gives the matching hip and RootJoint C1.

**Creator Store search:** `grandma`, `old lady`, `wicker basket`, `shawl`, `thai traditional blouse`. Must match: Old-lady body with shawl; replace any long skirt with split-leg batik trousers.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,600 | 2,000 | 950 | 950 | 850 | 850 | 3,660 | **11,860** |

### 6. `npc_normal_delivery_rider` — ลูกค้า (ไรเดอร์) / Customer (Rider)

- **File / template:** `model/people/normal/npc_normal_delivery_rider.blend` → Model `npc_normal_delivery_rider` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Normal_DeliveryRider` · NormalPerson · WalkSpeed 11.5 · Tell channels: — · Rules: RULE_01
- **Role:** Food-delivery rider grabbing water between jobs; in a hurry.
- **Height:** 5.8 studs (1.62 m) · legs 2.05 · arms 2 · neck 0.1 · head 1.2
- **Build / age:** Male, ~28, wiry.
- **Face:** Lean face, hair hidden by the helmet (sideburns only), chin strap under the jaw, light stubble, slight sweat sheen (lower roughness on forehead). Expression: hurried.
- **Outfit (inner → outer):**
  1. Generic green long-sleeve riding jacket, half-zipped; NO real app logo (a plain chest panel with a white generic scooter glyph). Silver reflective bands around both upper arms and across the back.
  2. Black jeans.
  3. Black fingerless riding gloves (baked into the arm mesh).
- **Footwear:** Grey running shoes.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#2E8B57` | Jacket - nylon, slight sheen | แจ็คเก็ตเขียว |
| `#C8CCCF` | Reflective bands - retroreflective, low roughness | แถบสะท้อนแสงเงิน |
| `#1B1D20` | Helmet shell + gloves - ABS / synthetic leather | หมวก/ถุงมือดำ |
| `#22252A` | Jeans - denim | ยีนส์ดำ |
| `#A0704C` | Skin - tanned | ผิวคล้ำ |
| `#6E6E6E` | Shoes - mesh | รองเท้าเทา |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Helmet` | Head | 1,500 | Open-face 3/4 helmet, green stripe, chin strap. |
| `Acc_HelmetVisor` | Head | 150 | Clear visor flipped up (Glass, Transparency 0.6). |
| `Acc_Phone` | Left Arm | 200 | Phone in the LEFT hand. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- Biggest head silhouette among the people (helmet).
- Right hand free for the water bottle.

**Creator Store search:** `delivery rider jacket`, `open face helmet`, `motorcycle helmet accessory`, `reflective jacket`, `biker gloves`. Must match: Open-face helmet accessory + green jacket; strip any real delivery-app logos.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,400 | 2,300 | 1,100 | 1,100 | 900 | 900 | 1,930 | **10,630** |

## 7. People — special (`model/people/special/`)

### 7. `npc_special_evening_clerk` — พนักงานกะเย็น / Evening Clerk

- **File / template:** `model/people/special/npc_special_evening_clerk.blend` → Model `npc_special_evening_clerk` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Special_EveningClerk` · SpecialPerson · WalkSpeed 10 · Tell channels: Dialogue · Rules: —
- **Role:** Evening-shift clerk who hands over the store in the tutorial cutscene, points at the 13-rule board and speaks the three handover lines.
- **Height:** 5.3 studs (1.48 m) · legs 1.95 · arms 1.9 · neck 0.05 · head 1.15
- **Build / age:** Female, ~24, slim.
- **Face:** Soft oval face, tired but kind, black hair in a low ponytail with a navy scrunchie, minimal makeup. Expression: calm, a flicker of worry on line 2 (cutscene close-up, so the face gets the most texture space).
- **Outfit (inner → outer):**
  1. Moon Mart staff top matching the player's uniform exactly (Constants.Uniform): navy body #183058, navy short sleeves covering the top 56% of the arm, gold chest trim strip #F4C648 across the upper chest, cream nameplate on the LEFT chest reading 'MOON MART STAFF / ฝน', gold 'MOON MART' print across the upper back.
  2. Black work trousers.
- **Footwear:** Black work sneakers.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#183058` | Uniform - poly-cotton (= Constants.Uniform.VestColor) | ยูนิฟอร์มกรม |
| `#F4C648` | Chest trim + back print - satin tape (= TrimColor) | แถบทอง |
| `#F6F2E4` | Nameplate - plastic | ป้ายชื่อครีม |
| `#1C1D22` | Trousers - poly | กางเกงดำ |
| `#D9AE8C` | Skin - light | ผิวขาวเหลือง |
| `#15120F` | Hair - black; tote canvas #CBB89A | ผมดำ |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Hair` | Head | 1,300 | Low ponytail ending at the nape, navy scrunchie. |
| `Acc_Nameplate` | Torso | 60 | Cream plate with a gold border, text 'MOON MART STAFF / ฝน'. |
| `Acc_ToteBag` | Torso | 900 | Beige canvas tote on the LEFT shoulder, hanging at the rear-left (she is going home). |
| `Acc_Watch` | Left Arm | 200 | Small black watch. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- Uniform must match the player vest colours so the handover reads "colleague".
- Right hand stays free: the Interact animation points at the rule board.

**Creator Store search:** `store employee uniform`, `cashier uniform`, `convenience store worker`, `ponytail girl`, `tote bag`. Must match: Navy staff polo with a gold stripe; re-colour any free uniform to #183058 / #F4C648.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,700 | 2,200 | 1,000 | 1,000 | 900 | 900 | 2,540 | **11,240** |

### 8. `npc_special_inspector` — ผู้ตรวจสาขา / Store Inspector

- **File / template:** `model/people/special/npc_special_inspector.blend` → Model `npc_special_inspector` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Special_Inspector` · SpecialPerson · WalkSpeed 10.5 · Tell channels: Dialogue, Item · Rules: RULE_09
- **Role:** Branch inspector checking receipts and shelves. A real person: refusing her without checking the ID breaks RULE_09.
- **Height:** 5.4 studs (1.51 m) · legs 2.05 · arms 1.95 · neck 0.05 · head 1.15
- **Build / age:** Female, ~45, upright posture, medium build.
- **Face:** Firm oval face, short black bob with grey streaks at the temples, thin gold rectangular glasses, small pearl studs. Expression: neutral-stern, professional.
- **Outfit (inner → outer):**
  1. Pale blue-white blouse.
  2. Charcoal tailored suit jacket ending AT the hip line (no long coat), one button closed.
  3. Charcoal slacks.
- **Footwear:** Black low block-heel pumps (0.1 stud heel, baked into the leg).

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#3A3C42` | Suit + slacks - wool, fine twill | สูทเทาถ่าน |
| `#DCE3EA` | Blouse - cotton | เชิ้ตฟ้าซีด |
| `#C0282D` | Lanyard - polyester webbing | สายคล้องแดง |
| `#F4F4F2` | ID card - PVC, glossy | บัตรขาว |
| `#7A5A3A` | Clipboard - hardboard + steel clip | แฟ้มน้ำตาล |
| `#CFA07C` | Skin - light tan | ผิวสองสี |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Hair` | Head | 1,200 | Short bob, grey streaks. |
| `Acc_Glasses` | Head | 300 | Thin gold rectangular frames. |
| `Acc_Lanyard` | Torso | 150 | Red lanyard from the neck to mid-chest. |
| `Acc_IdCard` | Torso | 100 | 0.55 x 0.8 stud white card, front-facing: Moon Mart logo, 'ผู้ตรวจสาขา', photo, QR. Big enough to read across the counter. |
| `Acc_Clipboard` | Left Arm | 600 | Clipboard with a checklist and a pen, held against the LEFT forearm. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- "Item" tell channel = the ID card + clipboard: the proof players check before serving (RULE_09).
- Clipboard in the left hand keeps the right grip free.

**Creator Store search:** `business woman suit`, `lanyard id card`, `clipboard accessory`, `inspector`, `glasses`. Must match: Hip-length charcoal blazer + slacks; lanyard and clipboard are common free accessories.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,600 | 2,300 | 1,000 | 1,000 | 850 | 850 | 2,430 | **11,030** |

### 9. `npc_special_delivery_driver` — คนส่งของ / Delivery Driver

- **File / template:** `model/people/special/npc_special_delivery_driver.blend` → Model `npc_special_delivery_driver` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Special_DeliveryDriver` · SpecialPerson · WalkSpeed 11 · Tell channels: Dialogue, EnvironmentAudio · Rules: RULE_06, RULE_09
- **Role:** The real 03:00 back-door delivery man: knocks 2-1-2; seen through the peephole with a crate, the delivery slip and a blue cap (doc 05).
- **Height:** 5.6 studs (1.57 m) · legs 2.05 · arms 2 · neck 0.1 · head 1.2
- **Build / age:** Male, ~40, broad-shouldered, solid.
- **Face:** Square face, clean-shaven, short hair under the cap, friendly tired eyes clearly visible under the brim (the knocker ghost hides its face). Expression: neutral-friendly.
- **Outfit (inner → outer):**
  1. Logistics polo: cobalt body, light-grey shoulder yoke, a yellow reflective band across the chest, generic box-logo patch on the left chest, white name tape 'สมชาย' on the right chest.
  2. Dark-grey cargo pants.
- **Footwear:** Dark brown leather work boots.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#1F5FBF` | Cap + polo body - poly piqué | หมวก/โปโลน้ำเงิน |
| `#C9CDD2` | Shoulder yoke - poly | บ่าเทาอ่อน |
| `#E8C43A` | Chest band - reflective tape | แถบสะท้อนเหลือง |
| `#3A3D40` | Cargo pants - cotton canvas | กางเกงคาร์โก้เทาเข้ม |
| `#2B2420` | Boots - leather | รองเท้าบูทน้ำตาลเข้ม |
| `#B07E58` | Skin - tan | ผิวสองสี |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Cap` | Head | 600 | Cobalt cap, curved brim. |
| `Acc_Crate` | Torso | 450 | Cardboard crate (2 x 1.5 x 1.8 stud, same as tool_stock_crate) at waist height with the yellow delivery slip clipped on the lid. Shown for the peephole idle (both arms forward); hidden when walking. |
| `Acc_SlipHand` | Right Arm | 200 | Yellow carbon-copy slip on a mini clipboard at RightGripAttachment, used when the crate is put down. |
| `Acc_NameTape` | Torso | 40 | White tape 'สมชาย' on the right chest. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- What the peephole fisheye sees (~2 studs): cap, friendly face, name tape, crate + slip. Spend detail there.
- In Nightmare the knocker can copy his face; his true tells are the 2-1-2 knock (audio), the slip and the name tape.
- Acc_Crate and Acc_SlipHand are toggled by code (Transparency).

**Creator Store search:** `delivery man`, `courier uniform cap`, `cardboard box carry`, `logistics worker`, `work boots`. Must match: Courier polo + cap + boots; any free cardboard box matching tool_stock_crate.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,400 | 2,400 | 1,050 | 1,050 | 950 | 950 | 1,370 | **10,170** |

### 10. `npc_special_patrol_officer` — ตำรวจสายตรวจ / Patrol Officer

- **File / template:** `model/people/special/npc_special_patrol_officer.blend` → Model `npc_special_patrol_officer` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Special_PatrolOfficer` · SpecialPerson · WalkSpeed 11 · Tell channels: Dialogue · Rules: RULE_09, RULE_10
- **Role:** Night patrol officer (02:00-04:00) who warns about someone in the back alley. A real person (RULE_09).
- **Height:** 5.8 studs (1.62 m) · legs 2.1 · arms 2 · neck 0.1 · head 1.2
- **Build / age:** Male, ~38, sturdy.
- **Face:** Square jaw, short side-cut hair, clean-shaven. Expression: calm, firm.
- **Outfit (inner → outer):**
  1. Brown-khaki long-sleeve police-style uniform shirt with epaulettes, a generic shield patch on the left sleeve (NOT the real Royal Thai Police crest) and a name bar.
  2. Neon-yellow reflective vest over the shirt: two silver bands, "ตำรวจ" printed across the back (separate mesh).
  3. Khaki-brown trousers; black duty belt with a flashlight holder at the FRONT-left (inside the torso width) and a radio on the left chest.
- **Footwear:** Black polished boots.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#735C3B` | Uniform shirt + trousers - poly twill | ชุดสีกากี |
| `#CFE23A` | Reflective vest - mesh, low roughness | เสื้อกั๊กสะท้อนแสง |
| `#C8CCCF` | Vest bands - retroreflective | แถบเงิน |
| `#151515` | Belt + boots - leather | เข็มขัด/บูทดำ |
| `#2A2A2A` | Flashlight + radio - anodised metal / plastic | ไฟฉาย/วิทยุ |
| `#A9774F` | Skin - tan | ผิวคล้ำ |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_PoliceCap` | Head | 800 | Peaked cap: khaki crown, black visor, generic badge. |
| `Acc_ReflectiveVest` | Torso | 700 | Separate shell so it can be removed. |
| `Acc_DutyBelt` | Torso | 500 | Black belt with pouches. |
| `Acc_BeltFlashlight` | Torso | 300 | Flashlight in a holder at the front-left of the belt (manifest: ไฟฉายคาดเอว). |
| `Acc_ShoulderRadio` | Torso | 300 | Radio clipped on the left chest strap. |
| `Face_Blink` | Head | 80 | Eyelids. |

**Gameplay notes**

- Reads "police" instantly at 20 studs through the vest colour.
- No firearm (keeps the look neutral and saves tris).

**Creator Store search:** `police officer reflective vest`, `police cap`, `duty belt flashlight`, `security guard uniform`, `hi-vis vest`. Must match: Hi-vis vest + peaked cap + duty belt; re-colour the uniform to khaki-brown and remove real insignia.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,400 | 2,200 | 1,000 | 1,000 | 900 | 900 | 2,680 | **11,080** |

## 8. Ghosts — normal (`model/ghosts/normal/`)

### 11. `ghost_mimic_customer` — ผีเลียนแบบ / Mimic Customer

- **File / template:** `model/ghosts/normal/ghost_mimic_customer.blend` → Model `ghost_mimic_customer` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Ghost_MimicCustomer` · NormalGhost · WalkSpeed 10 · ChaseSpeed 18 · Tell channels: Visual, CctvDiscrepancy, Item · Rules: RULE_01
- **Role:** Ghost passing as an ordinary customer; the tutorial step 4 target (refuse after checking CCTV).
- **Height:** 5.5 studs (1.54 m) · legs 2 · arms 2 · neck 0.1 · head 1.2
- **Build / age:** Looks male, ~30s, average height and build: deliberately forgettable.
- **Face:** Average face, short neat black hair parted in the middle, a polite closed-mouth smile that never changes. Skin is a touch too even: waxy, no pores, flat roughness. Blinks normally (it copies people).
- **Outfit (inner → outer):**
  1. Beige short-sleeve polo with a small chest logo printed MIRRORED (text reads backwards).
  2. Indigo jeans.
- **Footwear:** White sneakers, left and right swapped (toe curves point outward).

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#C8B89A` | Polo - cotton piqué | โปโลเบจ |
| `#2D3A52` | Jeans - denim | ยีนส์คราม |
| `#E6E4DE` | Sneakers - leather | รองเท้าขาว |
| `#CDAE93` | Skin - waxy, flat roughness 0.35 | ผิวเรียบเหมือนขี้ผึ้ง |
| `#141210` | Hair - black | ผมดำ |
| `#050507` | CCTV face void - matte black | ดำโบ๋ (เฉพาะกล้อง) |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Hair` | Head | 1,100 | Middle-part short hair. |
| `Face_Blink` | Head | 80 | Eyelids (it blinks like a person). |

**Scare tells** (what the game toggles)

| Tell | Part | Attribute / type | Tris | What it shows |
| :-- | :-- | :-- | --: | :-- |
| `Tell_CctvFace` | Head | IsHiddenInNakedEye = true | 600 | Face overlay 0.01 stud above the face: matte-black hollow eye sockets with no eyes, and the smile stretched into a thin black seam up to both ears. No teeth, no blood. Seen only on CCTV and through the UV glasses. |
| `Tell_ShadowProxy` | Torso | IsHiddenInCctv = true | 300 | Low-poly body silhouette inside the body; every other part has CastShadow = false. Naked eye: the proxy casts a normal shadow. CCTV: proxy hidden, so no shadow on the floor. Verify in Studio that LocalTransparencyModifier also drops the shadow; if not, code toggles CastShadow on the CCTV switch. |
| `Tell_MirrorLogo` | Torso | (always visible) | 40 | Separate decal quad for the mirrored chest logo, so code can swap it (correct logo = harder difficulty). |
| `Item (code)` | Right Arm | RightGripAttachment | 0 | Code puts item_red_barcode_product in the right hand (Item channel). |

**Gameplay notes**

- Must be indistinguishable from people at a glance: no grey skin, no stains, normal blink.
- Tutorial step 4: the player opens CCTV, sees Tell_CctvFace, refuses on the POS.

**Creator Store search:** `normal man polo jeans`, `casual guy`, `npc customer`, `creepy smile face (CCTV face reference only)`. Must match: Any plain polo + jeans guy; the CCTV face overlay is bespoke.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,500 | 2,100 | 950 | 950 | 900 | 900 | 2,120 | **10,420** |

### 12. `ghost_unblinking_stare` — ผีจ้องตา / Stare Ghost

- **File / template:** `model/ghosts/normal/ghost_unblinking_stare.blend` → Model `ghost_unblinking_stare` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Ghost_UnblinkingStare` · NormalGhost · WalkSpeed 9.5 · ChaseSpeed 18.5 · Tell channels: Visual, CctvDiscrepancy · Rules: RULE_01, RULE_02
- **Role:** Customer who never blinks, tilts her head and sometimes stands with her back turned; looking at her face too long is a strike.
- **Height:** 5.5 studs (1.54 m) · legs 2 · arms 1.95 · neck 0.2 · head 1.15
- **Build / age:** Looks female, ~35, thin, unnaturally still.
- **Face:** Narrow pale face, faint grey under the eyes. Eyes 15% larger than normal: dark irises with white visible all the way round (scleral show), wet gloss. Straight shoulder-length black bob with a heavy blunt fringe ending just above the eyes. Mouth closed. Expression: blank.
- **Outfit (inner → outer):**
  1. White blouse buttoned to the collar.
  2. Grey knit cardigan, slightly too big.
  3. Black wide-leg slacks.
- **Footwear:** Black flats.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#8A8A8C` | Cardigan - wool knit, pilled | คาร์ดิแกนเทา |
| `#E4E1DA` | Blouse - cotton | เสื้อเชิ้ตขาว |
| `#1A1A1E` | Slacks - poly crepe | กางเกงขากว้างดำ |
| `#CDB9A8` | Skin - pale, grey under-eye | ผิวซีด |
| `#0E0D0C` | Hair - blue-black | ผมดำสนิท |
| `#F2F0EA` | Eye whites - glossy | ตาขาวเงา |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_HairFront` | Head | 900 | Front + sides of the bob and the blunt fringe. Ends at the shoulder, clear of the torso when the head tilts 45 deg. |

**Scare tells** (what the game toggles)

| Tell | Part | Attribute / type | Tris | What it shows |
| :-- | :-- | :-- | --: | :-- |
| `Tell_StareEyes` | Head | (always visible) | 300 | Two eyeball meshes pivoted at their centres so code can aim them at the nearest player. LookTarget sits between them. There is NO Face_Blink mesh, so she never blinks. |
| `Tell_BackFace` | Head (rear) | IsHiddenInNakedEye = true | 500 | A second pale face on the back of the head. On CCTV, when she stands with her back turned, a face still stares at the camera. |
| `Tell_HairBack` | Head (rear) | IsHiddenInCctv = true | 500 | Back of the bob; hidden on CCTV so Tell_BackFace shows through. |
| `Neck tilt` | Neck Motor6D C1 | (pose) | 0 | Rest tilt 12 deg baked into Neck C1 (code never writes Neck); the TwitchTell animation snaps it to 45 deg. |
| `EyeContactHazard` | Model attribute | EyeContactHazard = true | 0 | Baked on the template. Code only sets it for SpecialGhost, but template attributes survive Clone(). The look check reports RULE_10 in the current code. |

**Gameplay notes**

- LookTarget between the eyes, on the face surface.
- Nothing else ghostly: no stains, normal skin texture. The eyes and stillness do the work.

**Creator Store search:** `creepy woman cardigan`, `bob haircut fringe`, `office lady`, `stare eyes`. Must match: Plain woman in a cardigan; the eye meshes and back face are bespoke.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,800 | 2,000 | 950 | 950 | 850 | 850 | 2,200 | **10,600** |

### 13. `ghost_stockroom_stalker` — เงาห้องสต็อก / Stockroom Stalker

- **File / template:** `model/ghosts/normal/ghost_stockroom_stalker.blend` → Model `ghost_stockroom_stalker` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Ghost_StockroomStalker` · NormalGhost · WalkSpeed 12 · ChaseSpeed 20 · Tell channels: EnvironmentAudio, CctvDiscrepancy · Rules: RULE_02, RULE_11
- **Role:** Tall shadow figure in dark stockroom corners that calls players by name; turning to look is the mistake (doc 05 RULE_11; in-game text now: Stockroom Voices + UV glasses).
- **Height:** 7 studs (1.96 m) · legs 3 · arms 2.8 · neck 0.6 · head 1.4
- **Build / age:** No age or sex. Very thin, long limbs, narrow shoulders (torso mesh 1.6 wide).
- **Face:** Small, smooth, slightly elongated featureless head. Two faint pale-amber eye points set a little too far apart. No mouth.
- **Outfit (inner → outer):**
  1. No clothes: the body reads as layered matte soot / ash cloth. Edges fray into short, stiff ragged tatters at the wrists, elbows, knees and shoulder line (max 0.3 stud long, they do not flow).
- **Footwear:** Thin pointed feet, no shoes.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#0D0D10` | Body - soot, roughness 0.95 | ดำเขม่า |
| `#26262C` | Tatter edges - dark grey ash | ขอบผ้าขาดเทาเข้ม |
| `#E8D9A0` | Eye glow - Neon, dim | ตาเรืองเหลืองซีด |
| `#D9D4C8` | CCTV mask - porcelain | หน้ากากขาว (เฉพาะกล้อง) |
| `#5A5550` | Dust - ash grey | ฝุ่นเถ้า |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Tatters_Torso` | Torso | 500 | Short stiff tatters on the shoulder line and hem. |
| `Acc_Tatters_LArm` | Left Arm | 150 | Wrist + elbow tatters. |
| `Acc_Tatters_RArm` | Right Arm | 150 | Wrist + elbow tatters. |
| `Acc_Tatters_LLeg` | Left Leg | 150 | Knee tatters. |
| `Acc_Tatters_RLeg` | Right Leg | 150 | Knee tatters. |

**Scare tells** (what the game toggles)

| Tell | Part | Attribute / type | Tris | What it shows |
| :-- | :-- | :-- | --: | :-- |
| `Tell_EyeGlow` | Head | (always visible) | 60 | Two small spheres, RobloxMaterial = Neon, dim amber; optional PointLight Range 4, Brightness 0.3. In the dark stockroom the eyes are all you see. |
| `Tell_CctvMask` | Head | IsHiddenInNakedEye = true | 500 | A smooth pale porcelain-like oval face with only two eye holes: on CCTV / UV glasses the shadow has a face. |
| `Att_VoiceSource` | Head | Attachment | 0 | Emitter point for the 3D name-calling voice (EnvironmentAudio). |

**Gameplay notes**

- Legs 3.0, neck 0.6, arms 2.8 (see rig table).
- Under budget on purpose: it is seen mostly as a silhouette; spend spare tris on a ragged outline.

**Creator Store search:** `shadow man`, `slender`, `dark figure`, `tall shadow creature`. Must match: Any tall thin dark humanoid; re-proportion to the rig table and add the eye/mask parts.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 1,200 | 1,600 | 900 | 900 | 900 | 900 | 1,660 | **8,060** |

### 14. `ghost_backdoor_knocker` — ผีเคาะประตูหลัง / Backdoor Knocker

- **File / template:** `model/ghosts/normal/ghost_backdoor_knocker.blend` → Model `ghost_backdoor_knocker` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `Ghost_BackdoorKnocker` · NormalGhost · WalkSpeed 10 · ChaseSpeed 20 · Tell channels: Visual, EnvironmentAudio · Rules: RULE_06
- **Role:** Imitates the delivery driver behind the back door and knocks the wrong rhythm (fast, not 2-1-2). Seen through the peephole.
- **Height:** 6 studs (1.68 m) · legs 2.4 · arms 2.6 · neck 0.15 · head 1.2
- **Build / age:** Looks male; thin, 0.4 stud taller than the real driver, arms too long.
- **Face:** Mostly hidden: cap pulled low, head bowed 25 deg. Visible chin and mouth: pallid grey-dark skin, thin grey lips. When the head lifts (TwitchTell) the eyes are small, all dark, set too far apart.
- **Outfit (inner → outer):**
  1. Same cut as the real driver, but faded and dirty: washed-out cobalt polo, grey yoke streaked with dust, reflective band dull and peeling, BLANK name tape.
  2. Dusty grey cargo pants.
- **Footwear:** The driver's brown boots, caked in grey mud.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#3E5F8C` | Cap + polo - faded cobalt | น้ำเงินซีด |
| `#A3A7AB` | Yoke - dusty grey | บ่าเทาฝุ่น |
| `#8C9294` | Skin - pallid grey-dark (ซีดคล้ำ) | ผิวซีดคล้ำ |
| `#4A4B4C` | Cargo pants - dusty | คาร์โก้เทาฝุ่น |
| `#2B2725` | Boots - leather + grey mud | บูทเปื้อนโคลน |
| `#4C4E52` | Knuckle grime - dirt, no blood | ข้อนิ้วดำคล้ำ |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_CapLow` | Head | 600 | Faded cobalt cap pulled down over the eyes. |
| `Var_DriverFace` | Head | 700 | Copy of the real driver's face. Transparency 1 by default; code shows it in Nightmare (doc 05: the ghost can fake the driver's face). |

**Scare tells** (what the game toggles)

| Tell | Part | Attribute / type | Tris | What it shows |
| :-- | :-- | :-- | --: | :-- |
| `Long arms` | Left/Right Arm | (baked) | 0 | Arms 2.6 studs (driver: 2.0); long thin fingers; fingertips reach the knee. RightGripAttachment moved to the new palm (rig table). |
| `Tell_BlankNameTape` | Torso | (always visible) | 40 | Blank patch where the real driver has 'สมชาย'. No slip, no crate: hands empty. |
| `Tell_GreyKnuckles` | Left/Right Arm | (texture) | 0 | Knuckles worn dark-grey from knocking (dirt only). |
| `Head bow` | Neck Motor6D C1 | (pose) | 0 | Rest bow 25 deg forward; TwitchTell lifts the head. |

**Gameplay notes**

- Peephole view: cap, chin, empty long-fingered hands, blank tape.
- Same silhouette family as the driver on purpose; differences are height, arm length, empty hands and faded colour.

**Creator Store search:** `delivery man`, `zombie long arms`, `creepy courier`, `pale skin`. Must match: Start from the driver's model: lengthen arms, fade the textures, swap the face.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,600 | 2,200 | 1,100 | 1,100 | 950 | 950 | 1,340 | **10,240** |

## 9. Ghosts — special (`model/ghosts/special/`)

All four are R6 (see contradiction 1). The code sets `EyeContactHazard = true` on every SpecialGhost at spawn, so each needs a clear `LookTarget` on its face.

### 15. `sghost_lens_phantom` — เงาในเลนส์ CCTV / Lens Phantom

- **File / template:** `model/ghosts/special/sghost_lens_phantom.blend` → Model `sghost_lens_phantom` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `SpecialGhost_LensPhantom` · SpecialGhost · WalkSpeed 14 · ChaseSpeed 23 · Tell channels: CctvDiscrepancy, EnvironmentAudio, Visual · Rules: RULE_12, RULE_05
- **Role:** Lives in the CCTV feed from 04:00; staring at its camera for over 4 s lets it out (doc 05 RULE_12). When it breaches it stands behind players, which also fits the current RULE_12 text (do not turn while prepping).
- **Height:** 8.5 studs (2.38 m) · legs 3.6 · arms 3.4 · neck 1.4 · head 1.5
- **Build / age:** Gaunt and rigid; inhumanly long neck (1.4), arms (3.4) and fingers (+0.5).
- **Face:** Small bald head. The face is smooth with ONE large glossy black lens-eye in the centre (aperture-blade rings) and a tiny red REC dot. No nose; thin closed slit mouth.
- **Outfit (inner → outer):**
  1. Torn grey thermal long-sleeve top and trousers, shredded at cuffs and hems (short frayed edges), clinging; torn at knees and elbows showing overexposed bone-white skin.
  2. Faint horizontal scanline banding baked into the colour map (video-noise look).
- **Footwear:** Barefoot; long thin toes.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#D8D7CF` | Skin - overexposed bone-white | ผิวขาวโอเวอร์ |
| `#6F7072` | Thermal cloth - knit, torn | ผ้าเทอร์มอลเทา |
| `#9B9B98` | Scanline banding - grey | เส้นสแกนไลน์ |
| `#08090B` | Lens - gloss black, roughness 0.05 | เลนส์ดำเงา |
| `#D21F1F` | REC dot - Neon | ไฟ REC แดง |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Shreds` | Torso + limbs | 800 | Short torn cloth edges at cuffs, hems and knees (split per part: Acc_Shreds_Torso, _LArm, _RArm, _LLeg, _RLeg). |

**Scare tells** (what the game toggles)

| Tell | Part | Attribute / type | Tris | What it shows |
| :-- | :-- | :-- | --: | :-- |
| `Tell_LensEye` | Head | (always visible) | 400 | Glossy black lens with aperture rings. LookTarget at its centre (code sets EyeContactHazard on all SpecialGhosts). |
| `Tell_RecDot` | Head | (always visible, Neon) | 40 | Tiny red dot in the lens; code can blink it at 1 Hz like a recording LED. |
| `Tell_CctvStare` | Head | IsHiddenInNakedEye = true | 600 | A ring of six smaller lens-eyes around the main one: on CCTV / UV glasses the face is all lenses. |
| `Tell_GlitchShell` | Torso | IsHiddenInNakedEye = true | 1,200 | Duplicate outline of torso + head offset 0.15 stud sideways, scanline texture, Transparency 0.5: the CCTV picture doubles. |

**Gameplay notes**

- Legs 3.6, neck 1.4, arms 3.4. Doors are 8.5-9 studs: needs a head-bowed walk to pass.
- Hands reach below the knee (silhouette tell at 20 studs).

**Creator Store search:** `slender man`, `long arms creature`, `tall pale creature`, `scp`. Must match: Tall thin pale creature; replace the head with the lens face.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 1,800 | 2,000 | 1,300 | 1,300 | 1,200 | 1,200 | 3,040 | **11,840** |

### 16. `sghost_freezer_wraith` — วิญญาณตู้แช่ / Freezer Wraith

- **File / template:** `model/ghosts/special/sghost_freezer_wraith.blend` → Model `sghost_freezer_wraith` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `SpecialGhost_FreezerWraith` · SpecialGhost · WalkSpeed 13 · ChaseSpeed 22 · Tell channels: EnvironmentAudio, CctvDiscrepancy, Visual · Rules: RULE_04
- **Role:** Frozen woman who opens the drink freezer from inside; players must check CCTV before closing the door (doc 05 RULE_04). Limps / hovers low.
- **Height:** 6.5 studs (1.82 m) · legs 2.3 · arms 2.05 · neck 0.3 · head 1.2 · hover 0.5
- **Build / age:** Looks female, gaunt. Floats 0.5 stud above the floor; the left leg drags.
- **Face:** Frost-white face, blue-grey lips, brows and lashes rimed with ice. Eyes pale icy-blue with no pupils (frosted over). Black hair under a crust of frost, frozen stiff in strands to the shoulders (rigid on the Head), icicles on the tips.
- **Outfit (inner → outer):**
  1. Old grey-blue knit cardigan stiff with frost, sleeves frayed.
  2. White blouse beneath.
  3. Fitted dark trousers, frosted at the knees.
- **Footwear:** One flat shoe on the RIGHT foot; the LEFT foot is bare and frosted (matches the dragged leg).

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#DCE7EF` | Skin - ice white, subsurface-ish | ผิวขาวน้ำแข็ง |
| `#8DB6D6` | Frost crust - crystalline | เกล็ดน้ำแข็งฟ้า |
| `#2D4862` | Deep shadow blue - trousers, hair roots | น้ำเงินเงาลึก |
| `#7F8C99` | Cardigan - frosted wool | คาร์ดิแกนเกาะน้ำแข็ง |
| `#CFE9F7` | Icicles - Glass, Transparency 0.3 | น้ำแข็งย้อยใส |
| `#5A7A99` | Lips - cold blue | ปากม่วงฟ้า |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_FrozenHair` | Head | 1,200 | Stiff frozen strands to the shoulders, icicle tips; ends above the torso surface. |
| `Acc_FrostShoulders` | Torso | 900 | Crystal clusters on top of the shoulders and upper back, inside the torso width (clear of the arm swing). |
| `Acc_Icicles_LArm` | Left Arm | 300 | Short icicles under the forearm (max 0.3 stud). |
| `Acc_Icicles_RArm` | Right Arm | 300 | Short icicles under the forearm. |
| `Acc_FrostKnees` | Left/Right Leg | 400 | Frost patches on both knees (200 each). |

**Scare tells** (what the game toggles)

| Tell | Part | Attribute / type | Tris | What it shows |
| :-- | :-- | :-- | --: | :-- |
| `Tell_HoverGap` | Rig (RootJoint C1) | (built in) | 0 | Soles sit 0.5 stud above the floor (code forces the pivot to y = 3.0; the rig adds the gap). Left foot turned in, toes down. |
| `Att_FrostMist_L / _R` | Left/Right Leg (sole) | Attachment | 0 | Mount points for a cold-mist ParticleEmitter and for code to drop frost footprints. |
| `Att_Breath` | Head (mouth) | Attachment | 0 | Cold breath puffs. |
| `Lurk phase (code)` | All body parts | IsHiddenInNakedEye toggled | 0 | While she lurks inside the freezer, code sets IsHiddenInNakedEye on each body part so she shows only on CAM_03_FREEZER; cleared on breach. (The CCTV code reads the attribute on BaseParts only.) |

**Gameplay notes**

- Legs 2.3 + 0.5 hover (rig table).
- Frost is light blue and white: reads as cold, not injury.

**Creator Store search:** `frozen zombie`, `ice ghost`, `frost creature`, `frozen woman`. Must match: Frozen humanoid; keep trousers (no long dress) and add the hover gap in the rig.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,400 | 2,000 | 1,000 | 1,000 | 950 | 950 | 3,100 | **11,400** |

### 17. `sghost_anomalous_corpse` — ร่างในถุงดำ / Body-Bag Entity

- **File / template:** `model/ghosts/special/sghost_anomalous_corpse.blend` → Model `sghost_anomalous_corpse` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `SpecialGhost_AnomalousCorpse` · SpecialGhost · WalkSpeed 12 · ChaseSpeed 22.5 · Tell channels: Visual, EnvironmentAudio · Rules: RULE_10
- **Role:** The thing inside item_body_bag_anomalous: tears out when the bag is left down over 15 s or opened (doc 05 RULE_10).
- **Height:** 6 studs (1.68 m) · legs 2.3 · arms 2.1 · neck 0.2 · head 1.2
- **Build / age:** Gaunt and twisted, hunched (about 6.6 studs if it stood straight). Right shoulder 0.25 stud higher, spine kinked, head turned 30 deg to its left.
- **Face:** Grey-violet bloodless skin with mottled darker patches (discolouration, not wounds). Milky white eyes without pupils. Jaw hangs slightly open (dark mouth, no gore). Thin dark hair wisps stuck to the scalp.
- **Outfit (inner → outer):**
  1. Wrapped in torn black body-bag vinyl: a wrap around torso and hips with a broken brass zipper running diagonally; torn strips around the upper arms and thighs.
  2. Bare grey shoulders, forearms and shins. Light dried-mud smears only.
- **Footwear:** Bare feet; a manila toe tag tied to the right big toe.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#8B8491` | Skin - grey-violet, mottled | ผิวเทาอมม่วง |
| `#121315` | Body-bag vinyl - gloss 0.25 | ไวนิลดำ |
| `#3A3C40` | Vinyl inner lining - grey | ซับในเทา |
| `#9C8452` | Zipper - brass, metalness 0.6 | ซิปทองเหลือง |
| `#D9C79A` | Toe tag - manila card | ป้ายผูกนิ้วเท้า |
| `#5E5240` | Mud smears - dry, light | คราบโคลนจาง |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_BagWrap_Torso` | Torso | 1,200 | Torn vinyl wrap with the diagonal zipper; flaps max 0.4 stud. |
| `Acc_ZipperPull` | Torso | 80 | Brass zipper pull. |
| `Acc_BagShred_LArm` | Left Arm | 300 | Vinyl strip around the upper arm. |
| `Acc_BagShred_RArm` | Right Arm | 300 | Vinyl strip around the upper arm. |
| `Acc_BagShred_LLeg` | Left Leg | 300 | Vinyl strip around the thigh. |
| `Acc_BagShred_RLeg` | Right Leg | 300 | Vinyl strip around the thigh. |
| `Acc_ToeTag` | Right Leg | 80 | Manila tag on string. |

**Scare tells** (what the game toggles)

| Tell | Part | Attribute / type | Tris | What it shows |
| :-- | :-- | :-- | --: | :-- |
| `Tell_BagCocoon` | Torso | (code toggled) | 900 | Full-body closed bag shell around the standing body; shown during the emergence animation, hidden when it tears free. |
| `Asymmetry` | Torso / Neck | (baked) | 0 | Raised right shoulder, kinked spine and turned head: the silhouette reads "wrong" even at distance. |
| `Att_RustleSource` | Torso | Attachment | 0 | Emitter for vinyl rustle and zipper sounds (EnvironmentAudio). |

**Gameplay notes**

- Legs 2.3 with knees bent in the sculpt (rig table).
- No open wounds, no blood: grey skin, milky eyes and the bag carry the horror.

**Creator Store search:** `body bag`, `zombie`, `corpse`, `mummy wrap`, `toe tag`. Must match: Thin grey zombie body + a torn black wrap; keep wounds off any free model you start from.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,200 | 2,000 | 1,000 | 1,000 | 950 | 950 | 3,460 | **11,560** |

### 18. `sghost_former_manager` — เงาอดีตผู้จัดการ / Manager Shadow

- **File / template:** `model/ghosts/special/sghost_former_manager.blend` → Model `sghost_former_manager` in `ServerStorage.AssetTemplates.Npcs`
- **Config:** `SpecialGhost_FormerManager` · SpecialGhost · WalkSpeed 11 · ChaseSpeed 24 · Tell channels: Visual, EnvironmentAudio, Dialogue · Rules: RULE_13
- **Role:** Shade of the old store manager: stands outside the front glass under the street lamp 05:00-05:59 beckoning players out (doc 05 RULE_13). The current RULE_13 text is 'Stockroom Voices'; his voice also fits those calls (Dialogue channel).
- **Height:** 6.2 studs (1.74 m) · legs 2.5 · arms 2.05 · neck 0.3 · head 1.2
- **Build / age:** Male, looks ~55, gaunt, slightly stooped, a little too tall.
- **Face:** Hollow cheeks, ashen grey skin, thinning grey hair combed back. Dark sunken eye sockets with two pinpoint reflections. Expression: faint, patient smile.
- **Outfit (inner → outer):**
  1. Older Moon Mart manager uniform: yellowed white long-sleeve shirt; faded navy staff vest with tarnished gold trim (same layout as the player's vest, older colours); red manager tie; dark trousers.
  2. Torn: right sleeve ripped open at the elbow (short torn edge, no wound), vest frayed at the hem, dust on the shoulders.
- **Footwear:** Cracked black leather shoes.

**Palette**

| Swatch | Where / material | ไทย |
| :-- | :-- | :-- |
| `#22344F` | Vest - faded navy poly-cotton | เสื้อกั๊กกรมซีด |
| `#A88B3C` | Trim - tarnished gold tape | แถบทองหมอง |
| `#CFC8B6` | Shirt - yellowed cotton | เชิ้ตขาวเหลือง |
| `#8E2A2E` | Manager tie - silk, faded | เนกไทแดงผู้จัดการ |
| `#9A958E` | Skin - ashen grey | ผิวเทาเถ้า |
| `#1F2128` | Trousers - wool, dusty | กางเกงเข้ม |

**Accessories** (MeshParts, WeldConstraint to the listed part)

| Name | Welds to | Tris | Notes |
| :-- | :-- | --: | :-- |
| `Acc_Hair` | Head | 900 | Thin combed-back grey hair. |
| `Acc_Tie` | Torso | 300 | Red manager tie. |
| `Acc_ManagerBadge` | Torso | 60 | Nameplate 'ผู้จัดการ' with the name scratched out (Tell_ScratchedBadge is its decal). |
| `Acc_KeyRing` | Torso | 400 | Big ring of store keys at the front-right hip, inside the torso width (jingle = EnvironmentAudio). |

**Scare tells** (what the game toggles)

| Tell | Part | Attribute / type | Tris | What it shows |
| :-- | :-- | :-- | --: | :-- |
| `Tell_NoShadow` | All parts | CastShadow = false | 0 | Under the street lamp he casts no shadow on the pavement. |
| `Tell_EyeShine` | Head | (always visible, Neon) | 40 | Two tiny pinpoints in the dark sockets; visible through the glass at night. |
| `Tell_ScratchedBadge` | Torso | (always visible) | 20 | Scratched-out name on the badge (separate decal quad). |
| `Beckon` | Right Arm | (animation) | 0 | TwitchTell raises the right forearm and curls the fingers (กวักมือ); the right hand is modelled with separated fingers. |
| `CCTV: body gone` | Head, Torso, Left/Right Arm, Left/Right Leg, Acc_Hair, Tell_EyeShine | IsHiddenInCctv = true | 0 | Through the glass he is there; on CCTV (CAM_06_OUTSIDE) his body and face vanish. Acc_Tie, Acc_ManagerBadge and Acc_KeyRing stay visible in both views (they belong to the uniform). |
| `Tell_CctvEmptyUniform_Torso / _LArm / _RArm / _LLeg / _RLeg` | Torso / Left Arm / Right Arm / Left Leg / Right Leg | IsHiddenInNakedEye = true | 1,100 | Hollow shell of his clothes (vest over shirt, sleeves incl. the torn right one, trousers, shoes), 0.02 stud outside the body surface, one piece per R6 part so it swings with the limbs. Open collar, cuffs and trouser hems show a dark empty inside (#0B0C0F). On CCTV an empty uniform stands and walks where he is. |
| `Tell_CctvShadow` | HumanoidRootPart | IsHiddenInNakedEye = true | 40 | Flat dark quad in his silhouette lying on the pavement 0.02 stud above the soles (3.0 below the HRP centre), stretched ~6 studs forward toward what he faces (the store). CanQuery false, CastShadow false. In person he has no shadow (Tell_NoShadow); on CCTV the shadow is there and nobody casts it. |

**Gameplay notes**

- Legs 2.5 (rig table).
- Must not be confused with the living Special_Manager (config, no .blend yet): the ghost wears the staff vest, the living manager should wear a dark suit.
- CCTV tell approved by the user: body hidden on camera, empty uniform + shadow shown. The CCTV controller swaps the parts by attribute alone; his config DefaultTellChannels should also gain CctvDiscrepancy (code follow-up 7).

**Creator Store search:** `manager uniform vest tie`, `old man ghost`, `store manager`, `torn shirt`. Must match: Vest + tie + long-sleeve shirt; re-colour to the faded Moon Mart navy/gold.

**Triangle split**

| Head | Torso | Left Arm | Right Arm | Left Leg | Right Leg | Accessories + tells | **Total** |
| --: | --: | --: | --: | --: | --: | --: | --: |
| 2,600 | 2,400 | 1,050 | 1,150 | 900 | 900 | 2,860 | **11,860** |


## 10. Open choices for the user

1. **Former manager on CCTV — decided (yes):** on camera his body is gone; an empty uniform (`Tell_CctvEmptyUniform_*`) and a shadow (`Tell_CctvShadow`) remain. See entry 18.
2. **Genders / ages chosen:** student male 20, teen female 17, evening clerk female 24, inspector female 45, delivery driver male 40, patrol officer male 38. Any can be swapped without changing the rig.
3. **Auntie's pha thung** is cut as split-leg batik trousers so R6 legs swing cleanly; a real tube skirt would clip.
4. **Neutral real-world details:** the police officer has no firearm and no real crest; the rider's jacket has no real delivery-app logo.
5. **Code follow-ups** in §4 are needed before the templates behave as designed (limb swing, hidden tells on spawn, blinking).
