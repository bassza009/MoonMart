# Moon Mart — Stockroom Redesign & Global No-Jump/No-Climb Spec

## Part A: Stockroom Redesign (`Zone_Stockroom`, Gritty Industrial Cold-Storage Warehouse)
- **Physical Bounds:** `X = -16.6..+26.6`, `Z = -50.0..-20.4` (`43.2 × 29.6` studs), `Y = 0.04..14.0`.
- **Preserved Gameplay Contracts:**
  - All 7 `StockroomRack_*` (`StockCrateSource`), `BreakerPanel` + `Decor_BreakerDetail` (`X = 18.6..21.0, Z = -50..-48.6`), `HideSpot_StockroomLocker` (`SE corner X = 24.4..26.4, Z = -24.8..-21.2`), `Door_Stockroom`, `LightSwitch_Stockroom`, `CAM_04_STOCK` (`NE corner Y = 12.7`), `AnomalousTrashSpawn_2` (`-4, -30`), `NpcSpawn_Stockroom` (`10, -33`), and clear floor space below `Y = 9.0` for `CryingStockroomGhost`.
- **Architecture & Hard-Surface Modeling:**
  - Raw sealed concrete floor (`StockroomFloorMat`) with yellow/black industrial safety zone borders (doorway aisle, `BREAKER` keep-clear hazard zone, pallet staging bays).
  - Exposed `14`-stud industrial warehouse ceiling: dark steel I-beam trusses (`Y = 12.6..13.9`), galvanized HVAC ducts, cable trays, and suspended metal cage high-bay fixtures (`Y = 10.6..11.2`, unobstructed for `CAM_04_STOCK` & `CryingStockroomGhost` raycast).
  - Industrial two-tone concrete walls (dark grey lower scuff-guard dado + yellow/black warning stripe + raw concrete upper + galvanized steel electrical conduit feeding `BreakerPanel`).
  - **South Wall (behind Main Store Freezers, `Z = -20.4`):** Hard-surface walk-in chiller compressor rack, copper/foam-insulated refrigerant piping, pressure gauges, temperature controller panel with glowing green/amber status LEDs, wooden pallets + stacked cartons + blue milk crates, steel hand-truck / pallet jack, flattened cardboard stack, and a compact steel receiving checklist desk near `Door_Stockroom`.
- **Lighting & Intermittent Dying-Ballast Flicker:**
  - `Light_Stockroom_W` steady dim-cold `5000K` fluorescent (`StoreLight`, `ZoneId = "Stockroom"`).
  - `Light_Stockroom_E` (and its suspended Neon bulb in the East industrial cage) marked with `AmbientFlicker = "BallastSputter"` and driven client-side in `AtmosphereAudioController` (intermittent natural sputter every ~4–10s: 2–3 quick dips -> 0.5–1.5s dark beat -> snap back ON; automatically pauses when `LightSwitch_Stockroom` is OFF or during Outage/Red/Blue).
- **Minimal English Signage (`AutoLocalize = false`):** `BREAKER`, `HIGH VOLTAGE`, `CHILLER UNIT`, `RECEIVING`, `LOCKER`, `EXIT`.
- **Safety:** Reversible backup in `ServerStorage.StockroomBackup_20261127`, idempotent builder at `model/store/studio/redesign_stockroom.luau`, visual mirror to `TitleBackdropStore` (`+800, 0, 0`, zero tags/prompts).

## Part B: Global Disable Jump & Climb
- **Studio (`StarterPlayer`):** `CharacterJumpHeight = 0`, `CharacterJumpPower = 0`.
- **Server (`src/shift/server/init.server.luau`):** Enforce `JumpHeight = 0`, `JumpPower = 0` on every `CharacterAdded`.
- **Client (`src/shift/client/Controllers/CameraAndMovementController.luau`):** Disable `Enum.HumanoidStateType.Jumping` and `Enum.HumanoidStateType.Climbing` + enforce `JumpHeight = 0` & `JumpPower = 0` on every character spawn & speed update (hides mobile Jump button automatically; Sprint/Crouch/Hide/Seat remain 100% functional).
