# Moon Mart — Employee Room Redesign Spec (Thai Back-Office Retro)

- **Target Zone:** `Workspace.MoonMartGreybox` → `Zone_EmployeeRoom` (`X = -38.0..-23.0`, `Z = -18.0..+20.0`, `15 × 38` studs, `Y = 0.04..14.0`).
- **Role:** Primary player spawn & staging room (`PlayerSpawn_1..4`), uniform locker (`StaffUniformLocker`), briefing pickups (`Pickup_TodoClipboard`, `Pickup_RulesBinder`), store map (`StoreFloorMap_EmployeeRoom`), and stealth hide locker (`HideSpot_EmployeeLocker`, 4 animated bays).
- **Style:** Thai Back-Office Retro — architectural sister room to `ManagerOfficeDesign` (`Z = -50..-18`).

## Architectural Shell
- **Drop Ceiling:** Lowered T-bar acoustic drop ceiling at `Y ≈ 10.6` (matching Manager's Office), charcoal plenum above, aluminum grid rails, cream-grey acoustic tiles, AC diffuser grilles, 2 recessed troffer lights.
- **Floor & Walls:** Retro warm-muted vinyl/linoleum tile floor (`EmployeeRoomFloorMat`), espresso baseboard skirting, two-tone back-office walls (lower dusty sage-slate wainscot + oak chair-rail trim + upper warm cream plaster).
- **Real West Alley Window:** Cut opening in `Wall_West_Mgr_SouthSeg` across `Z = -8.0..-1.0, Y = 4.6..8.2` (100% clear of exterior AC condensers at `Z >= 10.4` and sconce at `Z = 4.0`). Aluminum frame, recessed sill, steel burglar bars, partially-open Venetian blinds looking out to the dark Back Alley / Delivery Truck zone.

## 3-Zone Interior Layout & Hard-Surface Modeling
1. **North Zone (`Z = -18.0..-7.0`) — Staff Pantry & Rest Nook:**
   - Built-in retro laminate pantry counter along North wall (`Z = -17.6..-15.2`), beveled counter overhang, recessed stainless sink + gooseneck faucet, backsplash tile, upper wall dish cabinet with subtle 3000K under-cabinet LED strip, electric kettle/coffee mugs, under-counter bin, and compact staff Mini-Fridge (`NE` corner) with magnets/notes.
   - Upgraded worn-vinyl 2-seat Staff Sofa (`NW` corner, `Z = -14.2..-8.6`) + slim side table + framed cork `SHIFT BOARD` & retro round wall clock above.
2. **Center Zone (`Z = -6.5..+2.5`) — Briefing & Shift Table:**
   - Replaces blocky `EmployeeBreakTable` with a clean beveled wood-top + tubular charcoal metal break table & 4 proportioned retro chairs, **exact tabletop height `Y = 2.16`** so `Pickup_TodoClipboard` (`Y = 2.18..2.33`) and `Pickup_RulesBinder` (`Y = 2.16..2.41`) sit flush and remain 100% interactable.
   - Framed trim around `StoreFloorMap_EmployeeRoom` on East wall (`Z = -5.5..+1.1`), clear of `LightSwitch_Employee` (`Z = 2.5`).
3. **South Zone (`Z = +3.0..+20.0`) — Locker, Clock-In & Spawn Zone:**
   - Preserves 100% clear spawn pad around `PlayerSpawn_1..4` (`X = -30.5..-26.8, Z = 4.8..10.6`), `Door_EmployeeRoom` (`Z = 4..10`), `StaffUniformLocker` (`X = -37.8..-35.2, Z = 3.9..8.5`), and `HideSpot_EmployeeLocker` (`X = -37.8..-35.8, Z = 11.0..18.0`, zero obstruction to hinged locker doors!).
   - Adds wall-mounted **Time-Punch Clock + Card Rack (`TIME CLOCK`)** on East wall beside door (`Z = 10.8..13.2`), slim **Wooden Locker Changing Bench + Shoe Rack** along South wall (`Z = 18.2..19.5`), wall **Full-Length Mirror + Coat Hooks**, and wall-mounted **Fire Extinguisher** (`SE` corner).

## Lighting & Minimal English Signage
- **Layered Backroom Split Lighting:** 2 recessed 4200K ceiling troffers (Center table + North-center walkway), soft warm 3000K under-cabinet pantry strip, subtle atmospheric shadow falloff in the South locker corner for stealth tension. Every light & emissive diffuser is tagged `StoreLight` with `ZoneId = "EmployeeRoom"` so `LightSwitch_Employee`, Blackout, Red Light, and Blue Light control 100% of them.
- **Minimal All-English Signage (`AutoLocalize = false`):** `PANTRY`, `SHIFT BOARD`, `UNIFORM`, `LOCKERS`, `TIME CLOCK`, `EXIT`.

## Safety & Verification
- Reversible backup in `ServerStorage.EmployeeRoomBackup_20261127`.
- Idempotent builder script: `model/store/studio/redesign_employee_room.luau`.
- Visual inspection of all angles + live Playtest (`AssetValidator`, `TodoPickup`/`RulesPickup`, `UniformLocker`, `HideSpot_EmployeeLocker`, `LightSwitch_Employee`). Do not auto-save.
