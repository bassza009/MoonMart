# Main Store Sales Floor Redesign Plan (Modern Thai Flagship Café-Mart)

**Locked with the user via `/grill-me` on 2026-11-27.**

## 1. Goal & Constraints
- Redesign the main retail hall of `MoonMartGreybox` (`X = -17..+27`, `Z = -20..+50`, 44×70 studs, `Y = 0.04..14.0`) into a **Modern Thai Flagship Café-Mart** (warm cream, espresso-brown, Thai oak slats, matte charcoal loft ceiling, bilingual Thai/EN signage) cohesive with the ALL CAFÉ counter while preserving late-night Thai horror atmosphere.
- **Keep exact core gameplay layout 100% untouched:** `RetailShelf_1..6` (`ShelfRestock`), `FreezerUnit_1..3` (`FreezerDoor`), `CashierCounter_Station` (2 POS lanes, `HotFoodHutch_Upgrade`, `CCTV_CounterTerminal`, `StoreTelephone`, `MicrowaveOven`, `CoffeeBarMachine`, `SlurpeeMachine`, `HideSpot`s), `WindowSeat_1..3`, `CleanSpill_1..3`, `LightSwitch_Counter/Aisles`, `RuleBoard_13Rules`, `StoreFloorMap_Counter`, `StoreShoppingBasket`, and `StoreNavigationGraph` clearances (`>= 6.0` studs walkways).
- **Mirror to `TitleBackdropStore` (`+800, 0, 0`):** Copy the visual overhaul cleanly onto `TitleBackdropStore` with all gameplay tags & prompts stripped so the Title Menu displays the redesigned flagship store immediately.

## 2. Architectural & Visual Upgrades
- **Floor (`Y = 0.04`):** Replace blinding snowy white tile with warm matte cream-beige porcelain (`Color3.fromRGB(204, 196, 182)`), add warm oak wood-grain floor strips under the East window bar (`X = +21.8..+26.8`) & Café/Counter front (`Z = +34..+49.5`), dark charcoal `MOON MART 24H` entrance welcome mat at `Z = +26..+34`, and subtle floor queue strips (`กรุณารอคิว / PLEASE WAIT HERE`) for Cashier Lanes 1 & 2.
- **Ceiling (`Y = 14.0`):** Retain matte charcoal loft deck; add suspended warm oak wood louver baffle panels over `CounterArea` and `WindowSeat_1..3`, matte charcoal exposed HVAC ducts & vent grilles, suspended linear LED track housings, and bilingual hanging aisle category signs (`เครื่องดื่ม / COLD DRINKS`, `บะหมี่ & อาหาร / INSTANT MEALS`, `ขนมขบเคี้ยว / SNACKS`, `ของใช้จำเป็น / DAILY GOODS`, `ชำระเงิน / CASHIER • ALL CAFÉ`), carefully kept clear of all `CctvMount` sightlines.
- **Walls, SW Corner & Entrance:**
  - **SW Corner (`X = -16.8..+2.0, Z = +36..+50`):** Warm oak slat feature panel framing `RuleBoard_13Rules` & `StoreFloorMap_Counter`, sanitized Creator Store ATM / Top-Up Kiosk, 3-compartment recycling trash station (`ขยะทั่วไป / พลาสติก / แก้วกาแฟ`), and shopping basket stand beside `StoreShoppingBasket`.
  - **West Wall (`X = -17`, 70 studs):** Dark wood/charcoal lower bumper rail, alternating vertical oak slat bays & framed Thai promo posters (`ALL CAFÉ`, `อุ่นร้อน 24 ชม.`, `Moon Point`), illuminated `สำหรับพนักงานเท่านั้น / STAFF ONLY` header sign over the double Staff Corridor doors (`Z = +30`), and a slim wall-mounted instant-noodle / hot-water condiment shelf (`Z = +6..+14`, shallow ~1.3 studs keeping `> 6.2` studs walkway).
  - **North Freezer Bulkhead (`Z = -20, Y = 8.8..14`):** Matte charcoal & oak soffit closing the concrete gap above `FreezerUnit_1..3` with an illuminated `COLD DRINKS & CHILLED BEVERAGES` header fascia.
  - **East Front Entrance (`X = +27, Z = +26..+34`):** Overhead air-curtain blower above sliding glass doors, indoor umbrella stand, `OPEN 24 HOURS` / store notices on entrance glass.
- **Existing Fixtures Reskin & Accents:**
  - Reskin structural parts of `RetailShelf_1..6` (warm cream backplanes, dark espresso/walnut uprights, oak end-cap trim frames, bilingual Thai promo header toppers `"2 ชิ้นสุดคุ้ม"` / `"สินค้าขายดี"` / `"ของว่างยามดึก"`) while preserving every stocked product model and `ShelfRestock` tag/prompt.
  - Add subtle warm 3000K under-lip LED accent strips to `WindowSeat_1..3` and cohesive trim around `CashierCounter_Station`.
- **3-Temperature Lighting ("Fluorescent Aquarium"):**
  - `CounterArea` & Window Bar: Warm `3200K` café glow (`StoreLight`, `ZoneId = "CounterArea"`).
  - `Aisles1To3`: Crisp `4500K` linear LEDs tuned to preserve aisle depth/shadows (`StoreLight`, `ZoneId = "Aisles1To3"`).
  - `FreezerWall`: Cool `6000K` chiller wash spilling across the north floor (`StoreLight`, `ZoneId = "FreezerWall"`).

## 3. Safety & Backup
- Archive modified/reskinned originals into `ServerStorage.MainStoreBackup_20261127` (all tags stripped).
- Strip all Scripts, LocalScripts, ModuleScripts, Sounds, ClickDetectors, ProximityPrompts, Seats, and Lights from any inserted Creator Store props.
- Idempotent Luau builder saved at `model/store/studio/redesign_main_store.luau`.

- Dynamic per-shift randomized shelf signage sync wired in `src/shift/server/Services/StoreDutyService.luau` (`syncMainStoreShelfSignage` inside `RandomizeRetailShelves`): syncs `ShelfTrim_1..6` (`PromoTopper_S`) and `HangingSign_Aisle1..3` (`SignBlade` + `AccentBar`) with each shelf's randomized `ProductZoneId`, and aligns `FreezerHeader_1..3` to `ProductsConfig` (`DairyMilk`, `ColdSoda`, `IcedCoffee`).
