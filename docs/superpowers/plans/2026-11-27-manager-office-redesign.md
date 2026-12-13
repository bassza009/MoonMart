# Manager's Office Redesign Plan (Thai Retro Back-Office & Cutscene Stage)

**Locked with the user via `/grill-me` on 2026-11-27.**

## 1. Goal & Role
- Redesign `Workspace.MoonMartGreybox` Manager's Office (`X = -38..-23`, `Z = -50..-18`, 15×32 studs) into a cinematic **Thai Retro Back-Office** staged for **End-of-Shift / Ending cutscenes** linked with the Excel shift evaluation workbook.
- **Cutscene Flow (1-Shot Dolly-In):**
  1. `Cutscene_Manager_Wide` — South foreground wide establishing shot looking North down the central aisle.
  2. `Cutscene_Manager_OTS` — Smooth dolly straight over the seated manager's (`npc_special_manager`) shoulder toward the glowing dual monitors & North hero backdrop wall.
  3. `Cutscene_Manager_Monitor` — Close push-in on the primary monitor displaying the Excel shift evaluation workbook.
- **Gameplay Presence:** `Door_ManagerOffice` stays locked all shift (`Locked = true`), with frosted/ribbed corridor glazing beside the door so passing players glimpse the dim amber lamp glow and the seated manager's silhouette inside.
- **Scope:** Full 3D room redesign, architecture, hybrid props, custom Thai SurfaceGuis, posed seated `npc_special_manager`, 2-mode lighting rig, and 3 `CutsceneCameraPoint` anchors. Do **not** modify `CutsceneController.luau` in this phase.

## 2. Architecture & Zoning
- **Ceiling:** Lowered interior **T-bar acoustic drop ceiling** at `Y ≈ 10.8` studs (under the 14.2-stud `StoreCeiling`) with recessed/mounted fluorescent fixtures wired to `StoreLight` (`ZoneId = "ManagerOffice"`).
- **Walls & Floor:** Aged cream plaster walls, dark walnut/brown wood skirting & trim (cohesive with Moon Mart's cream-and-brown store refresh), warm dark plank floor + worn burgundy-brown woven office rug.
- **West Wall (`X = -38.5`, facing back alley):** Split cleanly to create a **real window** with Thai steel burglar bars (เหล็กดัด) and angled Venetian blinds (มู่ลี่) casting diagonal side-light from the alley across the manager and desk (also visible from outside during trash disposal!).
- **East Wall (`X = -23.0`, facing Staff Corridor):** Keep `Door_ManagerOffice` (`Z = -25`) and `LightSwitch_Manager` (`Z = -20.5`), and insert a **frosted/ribbed glass corridor transom/sidelight window** north of the door (`Z = -36..-29`) so warm light and silhouette subtly bleed into the corridor.
- **North Hero Zone (`Z = -50..-37`):**
  - L-shaped executive back-office desk facing **North (`-Z`)** so the manager sits with his back to the door.
  - Primary monitor (3D Excel SurfaceGui), secondary monitor (3D CCTV 4-cam feed SurfaceGui), keyboard, mouse, mouse pad, banker/vintage desk lamp, folders, rubber stamp & ink pad, coffee mug, desk calendar, pen cup.
  - North hero wall (`Z = -50`): Corkboard with employee shift schedule, post-its & faintly crossed-out former clerk names (Subtle Thai Urban Legend), Thai hanging wall calendar, wall clock (~05:55), old wall-mounted split AC unit, small high Thai shrine shelf (หิ้งพระ) with dried marigold garland, wall-mounted conduit pipes.
- **South Foreground Zone (`Z = -34..-18`, open central dolly corridor):**
  - West side: Worn brown leather sofa + low wooden coffee table (receipt stack, mug, folder) + potted indoor plant.
  - East/South side: Steel filing cabinets, stacked archive cardboard boxes, relocated `DigitalSafe` + `SafeKeypad` (reclaimed from outside the west wall at `X = -49.3`), mini-fridge + electric water boiler (กระติกน้ำร้อน) tea/coffee corner.

## 3. Lighting (2 Switchable Moods)
Stored cleanly under `ManagerOfficeDesign/LightingRig` with explicit mood attributes (`Mood = "NightNoir"` / `"Dawn06"`):
- **`NightNoir` (Default during shift & `AllEliminated` ending):** Ceiling fluorescent dimmed/off; warm tungsten desk lamp Key Light + cool teal/green Excel & CCTV monitor glow + faint cold alley streetlight filtering through the West Venetian blinds.
- **`Dawn06` (`DawnReached` 06:00 AM survival ending):** Soft golden-blue early-morning sunbeams streaming diagonally through the West barred window blinds onto the desk and floor alongside the quiet desk lamp.

## 4. Safety & Reversible Backup
- Archive all replaced/modified Manager Office shell parts and props into `ServerStorage.ManagerOfficeBackup_20261127` with all `CollectionService` tags stripped.
- Preserve existing `Zone_ManagerOffice` (`StoreZone`), `Door_ManagerOffice` (`Locked`), `LightSwitch_Manager` (`LightSwitch`), and `StoreLight` (`ZoneId = "ManagerOffice"`).
- Strip every Script, LocalScript, ModuleScript, Sound, Seat, and ClickDetector from any Creator Store models inserted.
- Idempotent Luau build script saved to `model/store/studio/redesign_manager_office.luau`.
