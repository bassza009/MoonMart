# CCTV: dome cameras and operator aiming (2026-11-27)

User request: replace every CCTV camera with a dome camera like their reference photo, place them so they see the whole store, and let the player at the CCTV aim the camera.

## Cameras
- **Model:** built from parts by `model/props/cctv/BuildDomeCamera.luau`, with no uploads and no brand logo. It is a white ceiling plate and housing, a dark tinted glass dome, and a black lens ball with a lens barrel, blue-black glass, two IR LEDs and a red recording dot. Variants: `buildDome` (ceiling), `buildPendantDome` (hangs from a pole, not used now) and `buildWallDome` (on a bracket, outdoors).
- **Structure the code relies on:** the root part is tagged `CctvMount` and carries `CameraId`, `CameraLabelKey`, `ZoneId`, `BaseYaw` and `BasePitch`. `LensAnchor` (the feed's view) sits just in front of the lens. `Motor` is the pivot at the dome's centre. The CCTV code turns `LensBody`, `Lens` and `LED`, so the ball turns inside the dome.
- **Old cameras:** the six bullet cameras moved to `ServerStorage.CctvBackup_20261127`, untagged. Their old path and tags are kept in the attributes `BackupOrigPath` and `BackupOrigTags`.
- **Placement:** planned with a coverage map (floor plan from the walls and fixtures, 3D line of sight from y 13.2 to a standing torso, a view cone of FOV plus the ±28° pan). The map is `model/props/cctv/cctv_coverage_map.png`; the planner is in the session scratchpad.

| Feed | Where | Label (en / th) |
|---|---|---|
| CAM 01 | above the queue, looking at the counter | Counter / เคาน์เตอร์ |
| CAM 02 | NE corner of the shop floor | Shop floor · window side / ในร้าน ฝั่งกระจก |
| CAM 03 | NW corner (freezers) | Shop floor · freezers / ในร้าน ฝั่งตู้แช่ |
| CAM 04 | SW corner | Shop floor · staff door side / ในร้าน ฝั่งประตูพนักงาน |
| CAM 05 | mid-south, down the aisles | Aisles / ทางเดินชั้นวาง |
| CAM 06 | stockroom SE | Stockroom · east / ห้องสต็อก ฝั่งขวา |
| CAM 07 | stockroom NW | Stockroom · west / ห้องสต็อก ฝั่งซ้าย |
| CAM 08 | staff hall, south end | Staff hall · south / ทางเดินพนักงาน ด้านใต้ |
| CAM 09 | staff hall, north end | Staff hall · north / ทางเดินพนักงาน ด้านเหนือ |
| CAM 10 | back-door corner (inside) | Back door / ประตูหลัง |
| CAM 11 | staff room | Staff room / ห้องพนักงาน |
| CAM 12 | manager's office | Manager's office / ห้องผู้จัดการ |
| CAM 13 | outside wall above the back door | Back alley / ซอยหลังร้าน |
| CAM 14 | over the front door, under the canopy | Car park / ลานจอดรถ |

- **No camera in the restroom.**
- **Coverage, standing-height floor seen** (the old six cameras in brackets): sales floor 99% (69%), stockroom 87% (74%), staff hall 81% (2%), staff room 95% (0%), manager's office 94% (0%), back-door corner 88% (0%).
- **Translations:** the label keys were missing from the translations before, so the feed showed raw keys such as "cctv.outside". All 14 are now in `en.luau` / `th.luau`.

## Operator aiming
- **Controls (`CctvSpectatorController`):** drag with either mouse button, the arrow keys, touch drag or the right stick to pan and tilt, within ±70° of the camera's resting direction and 5–75° down. The wheel (or pinch) zooms, FOV 30–80. While a feed is up, the arrow keys are captured at high priority so they don't also walk the character.
- **The view:** it orbits the dome's centre, so it lines up with the turning lens ball.
- **Sharing the aim:** the living operator sends ("Aim", camIndex, yawDeg, pitchDeg) on `CctvControl` at up to 10 Hz. `CctvAim.luau` (new, server) stores it on the mount as `AimYaw`, `AimPitch` and `AimBy`, so every client turns that dome's ball. A camera someone else is aiming can only be watched.
- **Releasing:** switching, leaving the CCTV or leaving the game hands the camera back to its auto-pan. Dead spectators aim only their own view.
- **Lens phantom (docs/14 §4):** on a camera the viewer is aiming, the 4 s stare only counts while the phantom is within about 40° of the middle of the picture. Looking away restarts the count without making it hop.

## Status
- Pushed to Studio and checked in Play:
  - The feed names show properly, and so does the new hint.
  - Aiming CAM 01 turned the view, and the server held the aim (12°, 50°, by the user).
  - Switching away released the aim, and CAM 08 shows the staff hall.
- Saved in place version 289.
