# Round 2026-11-29: old shelf models, the window Haunter

Locked with the user through a grill-me interview on 2026-11-29. Build what this file says; don't re-ask these points.

## A. Shelves still show old models
User: "the shelf models use the old models when the positions are shuffled". Screenshot from a Studio playtest, in a shift: blocky ready meals (burgers, sandwiches, bento), cup noodles and boxes.

What the code does now:
- `StoreDutyService:RandomizeRetailShelves` rebuilds every retail-shelf slot from `ServerStorage.AssetTemplates.Products`. Each template keeps its old parts at Transparency 1 (saved as `OrigTransparency`) and shows a `Realistic_Product` mesh (Blender, 1,000–4,500 tris).
- Checked in an open session (title menu, 2026-11-29): the main store's Bakery, Snacks, Ready Meals, Bottled Water and Instant Noodles shelves showed only realistic meshes.
- Still old:
  - Daily Essentials: `prod_daily_essentials` has no realistic mesh. Its upload (operation `7187930f-c770-4e04-b890-8557756d8dc0`) has been stuck at `done: false` since November.
  - The milk fridge (`FreezerUnit_1`, old "Milk Carton" mesh only) and the iced-coffee fridge (`FreezerUnit_3`).
  - The title-screen store (`TitleBackdropStore`): every shelf except the soda fridge.

Decisions:
1. **Reproduce the screenshot in a Studio shift** and fix whatever brings the old models back. The blocky ready meals and noodles weren't seen in the checks above.
2. **Tissue boxes:** re-upload the existing Blender model (`model/items/products/prod_daily_essentials.blend`, 1,395 tris) as one new permanent Model asset on the user's account (approved). Use it in the template like the other products: old parts hidden, `Realistic_Product` shown.
3. **The milk and iced-coffee fridges and the title-screen store** use the realistic templates too.

## B. The Haunter at the shop window (the "Shadow outside the glass" event, `WindowWatcher`)
User: it only vanishes when someone stares at it from the counter; with nobody at the counter it just stands there. They want it to leave by itself after a while, and a player who walks up to it gets a jump scare with a new mouth-opening animation, but no strike.

Now: `EquipmentViewController.spawnWindowWatcher` (client) puts the Haunter rig outside `FrontGlass_PaneSouth`. It knocks 3 times and chuckles. A 0.45 s stare at its face from anywhere within 40 studs makes it vanish with the sting. The event lasts 16 s.

Decisions:
1. **Scope:** the window event only. The private 4 s sightings (`ShiftHaunterEncounter` "Window" variant) stay as they are.
2. **Timeout:** if nobody stares it away, it leaves when the event card runs out (16 s, unchanged). The user saw it stay longer, so check it really goes.
3. **Stare rule:** only a stare from behind the counter makes it vanish (0.45 s, the sting). Anywhere else, a player can look at it and walk up to it.
4. **Trigger:** any living participant within 6 studs of it, on either side of the glass.
5. **The scare:**
   - A full-screen lunge of about 1.3 s with the camera locked, played only for the player who came close.
   - A new mouth-open clip on the Haunter's own rig: the `Jaw` bone drops wide and the face comes at the camera.
   - Screen shake and its deep roar: the bite's shout and growl (`SfxHaunterJumpscare` + `SfxHaunterGrowl`), no voice line.
   - **No strike.**
   - Afterwards it's gone for everyone and the event card ends.

### Status
- **Package 1 (2026-11-29): done in Studio and saved in place version 351.** It also carries the earlier unsaved Studio changes: the docs/14 sounds and the corpse door fix.
  - **The cause:** the shelves were saved in Edit with the old models. Only the per-shift shuffle (`RandomizeRetailShelves`, run by `resetAllShiftServices` on New Shift, Restart and the return to the title) swapped in the realistic templates. So old models showed:
    - on the title screen before the first shift;
    - in shifts started straight through `ShiftStateService:StartNewSession` (test harnesses), which skip the shuffle. The screenshot's layout (noodles, tissue boxes, ready meals) is the unshuffled Edit layout;
    - always in the milk and iced-coffee fridges, which are never shuffled.
  - **The fix (Studio only, no code change):** in Edit, every slot was rebuilt from the realistic templates, the way the shuffle builds them (variants, size, bottom-centred, ±7° turn, colour tint, old parts hidden with `OrigTransparency`). This covers the five retail shelves and the milk and iced-coffee fridges in `MoonMartGreybox` and in `TitleBackdropStore`. The fridges keep each old slot's size. The tissue-box shelf waits for package 2.
  - **Backup:** the old `ShelfProducts` folders are in `ServerStorage.ShelfContentBackup_20261129`.
  - **Checked:**
    - In Edit (screenshots): the Ready Meals shelf, the milk fridge and the iced-coffee fridge.
    - In Play, on the client: the title screen and a running shift. The only old parts visible anywhere were the tissue boxes (one shelf in each store).
    - The normal New Shift shuffle ran in 0.95 s without errors.
- **Package 2 (2026-11-29): done in Studio, saved in place version 362.**
  - New Model asset **101730685910769** ("prod_daily_essentials", 1,395 tris), from `model/items/products/prod_daily_essentials.blend`. The stuck operation `7187930f-…` no longer matters.
  - `ServerStorage.AssetTemplates.Products.prod_daily_essentials` now has the overlay: the old `TissueBox` part is invisible (PrimaryPart), and `Realistic_Product` is shown. The old template is in `ServerStorage.TemplateBackup_2026-11-29` (`prod_daily_essentials_before`).
  - `RetailShelf_4` was rebuilt the package-1 way in both stores: 100 slots each. The old slots are in `ServerStorage.ShelfContentBackup_20261129`, and the shelf folder has the attribute `TissueRebuilt`.
  - Checked in Edit: 100 realistic boxes per store, bottoms at y 0.63–5.15, longest side 0.80–0.84, no old box visible.
- **Package 3 (2026-11-29): code pushed to Studio, saved in place version 362.** Each Studio script matches the repo byte for byte. The pre-push copies are in `ServerStorage.ScriptBackup_2026-11-29_pkg3`.
  - `Constants.WindowWatcher`:
    - `StareSeconds` 0.45, `StareMaxStuds` 40;
    - the counter box `CounterMin`/`CounterMax` = (3, −1, 37.8)–(24.5, 14, 49.5);
    - `ApproachStuds` 6, plus 3 studs of server slack;
    - `ScareSeconds` 1.3.
  - New remote `Shift.WindowWatcherApproach` (client → server).
  - `EquipmentViewController.spawnWindowWatcher` (client):
    - the stare counts only while the camera is inside the counter box;
    - the first time the local HRP is within 6 studs (flat) of the Haunter, it fires `WindowWatcherApproach` once.
  - `EventDirectorService:HandleWindowWatcherApproach` (server) needs all of these:
    - the event is still active and the scare hasn't run yet;
    - the player is a living participant;
    - the HRP is within 9 studs.

    Then it sends `CutsceneCommand {Type="HaunterMouthScare"}` to that player only and ends the event (gone for everyone). There is no strike.
  - `CutsceneController:PlayHaunterMouthScare`:
    - the camera is locked and the UI is locked;
    - the face rushes from 4.0 to 1.8 studs in 0.35 s;
    - the screen shakes after 0.3 s;
    - sound: `PlayHaunterJumpscare` (shout + growl) plus a soft stinger, no voice line;
    - it lasts 1.3 s.
  - New Haunter clip `MouthScare` (`build_shift_haunter.py` `mouth_scare()`, regenerated into `ShiftHaunterRig.luau`): a recoil, then the "rear" posture with the jaw at −84…−88° and a tremble every 0.06 s.
  - Checked in Play:
    - Left alone, it left on its own when the card ran out (about 16 s).
    - A stare from the sales floor didn't make it vanish. From behind the counter it vanished in 0.6 s.
    - Walking up fired the remote exactly once, then the scare played. The event ended, there was no strike, and there were 0 errors.
  - Not yet seen: the event firing by itself in a full live shift.
- **Extra (2026-11-29): flavour tint on the realistic products (saved in v362).** The shuffle's `tintProductVariant` only recolours parts whose own colour is saturated, so the realistic meshes (grey, s 0.02) kept one look.
  - Each product's colour map was rebuilt with an alpha mask over its "flavour" area. `SurfaceAppearance.AlphaMode = Overlay` shows `MeshPart.Color` there at 58%.
  - The flavour areas:
    - the chip bag;
    - the noodle cup's red band;
    - the water label;
    - the tissue box;
    - the bakery sticker and tie;
    - the bento sleeves.

    The template's `Realistic_Product.Color` is now the zone `AccentColor`, so the existing shuffle tints it with no code change.
  - New Decals and their images:

    | Product | Decal | Image |
    |---|---|---|
    | chips | 75582765373166 | 114980421125123 |
    | noodles | 93585236209780 | 104093225367985 |
    | water | 108127524848088 | 128093800722247 |
    | tissue | 121155903850526 | 136452079782460 |
    | bakery | 77041590078789 | 99894087948830 |
    | bento | 98824704377821 | 100882417923499 |
  - Each template keeps its old map and colour in the attributes `TintPrevColorMap` / `TintPrevColor`.
  - The 1,581 Edit slots in both stores got the new map and a random zone `VariantColor`.
  - Left as they were:
    - `ClearShell` parts (AlphaMode Transparency);
    - `ReplicatedStorage.EquipmentModels` bento;
    - the `_RemodelTools` staging copies.
  - Checked in a live Play shift: after the New Shift shuffle, each of the 6 tinted maps showed all 4 of its zone's colours on the shelves.
  - How to rebuild the textures:
    1. Run `model/_pipeline/tint_uvmask.py` in Blender on each `.blend`. It writes the UV triangles of the tint materials to `exports/tint_uv/<product>.json`.
    2. Run `model/_pipeline/tint_colormap.py`. It draws the mask (alpha 0.42, 2 px dilation) and writes `exports/textures/<product>_color_tint.png`.

    The tint materials per product:

    | Product | Material(s) |
    |---|---|
    | chips | MM_CH_Bag |
    | noodles | MM_CN_Red |
    | water | MM_WB_Label2 |
    | tissue | MM_TS_Box |
    | bakery | MM_BK_Sticker, MM_BK_Tie |
    | bento | MM_BM_Sleeve |

## Build order
1. A1 + A3: find and fix the old models, fridges, title-screen store.
2. A2: the tissue-box upload.
3. B: the window event.

Each package: code + Studio push (3-way check, other tools' edits kept) + Play-test, then the user saves.
