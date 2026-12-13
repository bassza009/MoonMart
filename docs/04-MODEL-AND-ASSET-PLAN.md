# 04 — แผนประกอบโมเดล ร้าน / คน / ผี / ไอเทม & Greybox Checklist

> **หลักการสำคัญ**: คุณสามารถปั้นโมเดลร้าน Moon Mart, คน, ผี และไอเทมแยกใน Blender ตามไฟล์ `.blend` ทั้ง 68 ชิ้นใน [07-BLENDER-ASSET-MANIFEST.md](07-BLENDER-ASSET-MANIFEST.md) ได้เต็มที่โดยไม่ต้องรอเขียนโค้ดใหม่ ขอเพียงตั้งค่า **`CollectionService` Tag**, **`Attribute`** และ **`Attachment`** ให้ตรงตามสัญญานี้ โค้ดใน `src/` จะรู้จักและผูกระบบให้อัตโนมัติทันที

---

## 1. ระบบตรวจสอบความพร้อมอัตโนมัติ (`AssetValidator.luau`)

ทุกครั้งที่ Shift Place เริ่มทำงาน (รวมถึงตอนกด Play ทดสอบใน Studio), `AssetValidator.ValidateStoreMap()` จะตรวจ `Workspace` เทียบกับ `src/shared/Config/AssetContract.luau` และพิมพ์สรุปลงหน้าต่าง Output:
- หาก Tag หรือ Attachment ครบ: `[AssetValidator] Store map validated OK`
- หากขาดจุดใด: `[AssetValidator][WARN] Missing required tag 'CctvMount'` -> รู้ทันทีว่ายังไม่ได้ติด Tag ชิ้นไหนในฉาก!

---

## 2. แผนผังโซนร้าน Moon Mart (`StoreZone`) & ข้อกำหนด Pathfinding

ร้าน Moon Mart ขนาดกลาง (ตัวอาคาร **65×100 Studs** ช่วง `X = -38..+27, Z = -50..+50` + ลาน `backside` ฝั่งตะวันตก `X = -58..-38` + ลานจอดรถ 5 ช่องฝั่งตะวันออก `X = +27..+56` + ถนนทางสามแพร่ง `X = +60..+110`) ออกแบบให้มี **12 โซนหลัก** ตามแบบแปลนล่าสุด เชื่อมต่อกัน (ติด Tag `StoreZone` และ Attribute `ZoneId` ตามชื่อด้านล่าง):

```mermaid
flowchart LR
    OUT["OutsideEntrance (ทางสามแพร่ง X=+60..+110 + ลานจอดรถ 5 ช่อง + ศาลพระภูมิ)"] --- FRONT["CounterArea (เคาน์เตอร์มุม SE ติดกระจกหน้า X=-6..+26.5, Z=+36..+49.5 + ประตูเลื่อน Z=+26..+34 + ป้าย 13 กฎ)"]
    FRONT --- SEC["SecurityDesk (ครึ่งตะวันตกของหลังเคาน์เตอร์ SE: CCTV 4 จอ + โทรศัพท์ร้าน)"]
    FRONT --- MW["MicrowaveCorner (ครึ่งตะวันออกของหลังเคาน์เตอร์ SE: ไมโครเวฟ + กาแฟ/Slurpee)"]
    FRONT --- AISLE["Aisles1To3 (ชั้นวาง 5 ตัว + บาร์นั่งริมกระจก 3 จุด X=+24..+26.8)"]
    AISLE --- FRZ["FreezerWall (ตู้แช่ 2 ตู้: ตู้ NE หัน -X และตู้ NW ติดผนัง Stockroom หัน +Z)"]
    AISLE --- STK["Stockroom (ห้องสต็อก X=-17..+27, Z=-50..-20 + เบรกเกอร์)"]
    FRONT --- CORR["โถงทางเดินพนักงาน (Staff Corridor X=-23..-17)"]
    STK --- CORR
    CORR --- MGR["ManagerOffice (manager room 15×32 Studs: X=-38..-23, Z=-50..-18)"]
    CORR --- EMP["EmployeeRoom (ห้องพักพนักงาน 15×38 Studs: X=-38..-23, Z=-18..+20 + โต๊ะ/โซฟา/ล็อกเกอร์)"]
    CORR --- REST["StaffRestroom (toilet 15×16 Studs: X=-38..-23, Z=+20..+36 + ประตูเชื่อม Exit)"]
    CORR --- EXIT["BackdoorAlley (Exit 15×14 Studs: X=-38..-23, Z=+36..+50 + ประตูหลัง X=-38, Z=+43 + ตาแมว)"]
    EXIT --- DUMP["DumpsterZone (backside X=-58..-38 + ถังขยะใหญ่ X=-53, Z=+4)"]
```

### กฎขนาดสำหรับ R6 Pathfinding & มุมกล้อง First-Person
- **ทางเดินระหว่างชั้นวางสินค้า**: กว้างอย่างน้อย **7.3–11 Studs** (กัน NPC เดินสวนกับผู้เล่นแล้วติดค้าง)
- **ความกว้างประตูทุกบาน** (ประตูหน้าร้าน `Z=+26..+34`, ประตูห้องสต็อก `Z=-38..-30`, ประตูหลัง `Z=+40..+46`): กว้าง **6–8 Studs** และสูง **8.5–9 Studs**
- **เพดานร้าน**: สูง **14 Studs** (`Y = 14..15` เพดานสีชาร์โคลเข้มสไตล์แฟล็กชิป 2020+) เพื่อติดกล้อง CCTV มุมสูง (`CctvMount`) ได้สวยและเห็นทั้งทางเดิน
- **แสงสว่างแยกโซน**: ใช้ `Light` (`PointLight` / `SpotLight` / `SurfaceLight`) ที่มี Tag `StoreLight` และ Attribute `ZoneId` เพื่อให้ระบบไฟดับ (`PowerOutage`) และสวิตช์ไฟคุมได้เฉพาะโซนอย่างแม่นยำ

---

## 3. ตารางอ้างอิง Tag, Attribute & Attachment สำหรับร้าน (Store Map Contract)

| Component | `CollectionService` Tag | Required Attributes | Required Child / Attachment | ระบบที่ใช้ |
| :--- | :--- | :--- | :--- | :--- |
| **จุดเกิดผู้เล่น** | `PlayerSpawn` | - | `SpawnLocation` หรือ `BasePart` (หัน `-Z` เข้าร้าน) | Spawn ผู้เล่น 1–4 คน |
| **จุดเกิด NPC/ผี** | `NpcSpawn` | `ZoneId: string` (`"Outside"` / `"Backdoor"` / `"Stockroom"`) | `BasePart` | `NpcDirectorService` |
| **โซนร้าน** | `StoreZone` | `ZoneId: string` | Part / Volume ครอบโซน | `RuleEngine`, Lighting |
| **เคาน์เตอร์คิดเงิน** | `CashierCounter` | `DutyId = "Cashier"` | Attachment `QueuePoint`, `ScanZone`, `CustomerStand` | งานแคชเชียร์ & NPC คิว |
| **โต๊ะดูกล้อง CCTV** | `CctvTerminal` | `DutyId = "SecurityUtilities"` | `ProximityPrompt` / หน้าจอ Part | `CctvSpectatorController` |
| **กล้องวงจรปิด** | `CctvMount` | `CameraId: string`, `CameraLabelKey: string`, `ZoneId: string` | `Attachment` ชื่อ `LensAnchor` หรือ Part หันหน้า `-Z` ไปทิศมุมกล้อง | มุมมองกล้อง CCTV + Dead Role |
| **ตู้เบรกเกอร์ไฟ** | `BreakerPanel` | `DutyId = "SecurityUtilities"` | `BasePart` | `EventDirector` (`PowerOutage`) |
| **สวิตช์ไฟโซน** | `LightSwitch` | `DutyId = "SecurityUtilities"`, `ZoneId: string` | `BasePart` | เปิด/ปิดไฟโซน (กฎข้อ 3) |
| **ดวงไฟในร้าน** | `StoreLight` | `ZoneId: string` | มี `Light` (`PointLight`/`SpotLight`) อยู่ข้างใน | ไฟกระพริบ, ไฟดับ |
| **ประตูชัตเตอร์ / ล็อก** | `ShutterDoor` | `DutyId = "SecurityUtilities"`, `ZoneId: string` | `BasePart` | ล็อกประตูหน้าร้าน/หลังร้าน |
| **โทรศัพท์ร้าน** | `StorePhone` | `DutyId = "SecurityUtilities"` | `BasePart` | `PhoneCallWarning` (กฎข้อ 8) |
| **แหล่งหยิบลังสต็อก** | `StockCrateSource` | `DutyId = "RestockStockroom"` | `BasePart` | งานเติมของ (หยิบลัง) |
| **ชั้นวางเติมของ** | `ShelfRestock` | `DutyId = "RestockStockroom"`, `ZoneId: string` | `BasePart` | งานเติมของ (วางสินค้า) |
| **จุดพื้นเปื้อน/งานเก็บกวาด** | `CleanSpillPoint` | `DutyId = "CleaningMaintenance"` | `BasePart` | งานถูพื้น/เก็บของตก |
| **ประตูตู้แช่** | `FreezerDoor` | `DutyId = "CleaningMaintenance"`, `ZoneId: string` | `BasePart` | ปิดตู้แช่ & `FreezerAnomaly` |
| **มุมไมโครเวฟ/เครื่องดื่ม** | `MicrowaveStation` | `DutyId = "MicrowaveDrinks"` | `BasePart` | อุ่นอาหารตามกฎข้อ 7 |
| **ตาแมวประตูหลัง** | `BackdoorPeephole` | `DutyId = "BackdoorDelivery"` | `Attachment` ชื่อ `PeepCameraAnchor` | ส่องตรวจคนส่งของหลังร้าน |
| **จุดรับลังส่งของ** | `DeliveryDropZone` | `DutyId = "BackdoorDelivery"` | `BasePart` | วางลังรับของประตูหลัง |
| **จุดสุ่มเกิดขยะ/ศพ/สิ่งแปลกปลอม** | `AnomalousTrashSpawn` | `DutyId = "AnomalousDisposal"` | `BasePart` | สุ่มเกิดถุงเลือด/ถุงศพ/วัตถุต้องสาป |
| **ถังขยะใหญ่หลังร้าน (มีฝาล็อก)** | `DisposalDumpster` | `DutyId = "AnomalousDisposal"` | `BasePart` (ฝาเปิด-ปิดได้) | ทิ้งขยะพิเศษ 3 ระดับและปิดฝาล็อก (กฎข้อ 10) |
| **จุดซ่อนตัว (ใต้เคาน์เตอร์/ล็อกเกอร์)** | `HideSpot` | `ZoneId: string` | `Attachment` ชื่อ `HideAnchor`, `ExitAnchor` | ซ่อนตัวจากผี & ไฟดับ |
| **ป้าย 13 กฎหน้าร้าน** | `RuleBoard` | - | `BasePart` (แปะ SurfaceGui หรือวาง Prompt เปิดอ่าน) | อ่านกฎ 13 ข้อในฉาก |
| **จุดกล้อง Cutscene** | `CutsceneCameraPoint` | `CameraId: string` (`"Tutorial_01"` ฯลฯ) | `BasePart` หันหน้า `-Z` ไปจุดโฟกัส | `CutsceneController` |

---

## 4. สัญญาโมเดลตัวละคร: คน, ผี (R6) และ ผีพิเศษ (Custom Rig)

### 4.1 กลุ่ม R6 Classic (`NormalPerson`, `SpecialPerson`, `NormalGhost` และผู้เล่น)
- เก็บต้นแบบโมเดลไว้ใน `ServerStorage.AssetTemplates.Npcs` (หรือโฟลเดอร์ชื่อตรงกัน)
- **ชิ้นส่วนบังคับของ R6**:
  - `Humanoid` (ตั้ง `RigType = Enum.HumanoidRigType.R6`), `PrimaryPart = HumanoidRootPart`
  - `Head`, `Torso`, `Left Arm`, `Right Arm`, `Left Leg`, `Right Leg`
- **Attachments บังคับ**:
  - `LookTarget` (ใส่ใน `Head`) — ใช้คำนวณ Raycast/Dot Product ว่าระดับสายตาผู้เล่นกำลัง "สบตา" กับ NPC หรือไม่
  - `JumpscareCameraAnchor` (ใส่ใน `Head` ห่างด้านหน้า `~2.2–2.8` Studs หันกลับเข้าหาหน้า NPC) — ใช้ล็อกกล้องตอน Jumpscare ให้เฟรมเป๊ะทุกตัวละครโดยไม่ต้องแก้โค้ด
  - `RightGripAttachment` (ใน `Right Arm`) — สำหรับถือสินค้าหรือของประกอบบท
  - `OverheadTagPoint` (เหนือ `Head`)
- **CCTV Tell Layer (สำหรับโมเดลที่มี Tell เฉพาะบน CCTV)**:
  - ชิ้นส่วนผีที่ต้องการให้เห็น **เฉพาะบนกล้อง CCTV** ให้ติด Attribute `IsHiddenInNakedEye = true`
  - ชิ้นส่วนคนปกติที่ต้องการให้หายไป/เปลี่ยนเป็นอีกแบบบนกล้อง CCTV ให้ติด Attribute `IsHiddenInCctv = true`

### 4.2 กลุ่ม Custom Rig (`SpecialGhost`)
- เก็บต้นแบบใน `ServerStorage.AssetTemplates.Npcs`
- **เงื่อนไขบังคับ**:
  - `Model.PrimaryPart` ต้องตั้งเป็น `HumanoidRootPart`
  - มี `Humanoid` หรือ `AnimationController` ที่มี `Animator` อยู่ด้านใน
  - มี Attachment `LookTarget` และ `JumpscareCameraAnchor` (แบบเดียวกับ R6 เพื่อให้ระบบ LookAt และ Jumpscare ใช้งานได้เหมือนกัน 100%)
- **Animation Track Keys ที่ระบบเรียกใช้**:
  - `Idle`, `Walk`, `HoldItem`, `Interact`, `TwitchTell`, `Attack`, `Jumpscare`

---

## 5. สัญญาไอเทมถือและของหนัก (`items/`)

- เก็บต้นแบบ Tool / Accessory ใน `ServerStorage.AssetTemplates.Items`
- **ไอเทมมาตรฐาน**: `Flashlight_Standard`, `Flashlight_Pro`, `Scanner`, `Rulebook`, `ThaiAmulet`, `EnergyDrink`
- **ของหนัก & สิ่งแปลกปลอมที่แบกในฉาก (`CarryAnchor` Attachment)**: `StockCrate`, `BloodyTrashBag`, `AnomalousBodyBag`, `CursedDoll`, `RawMeatUnlabeled`, `WetMysteryBox`, `Mop`
- ทุก Model/Tool ต้องตั้ง Attribute `ItemId: string` และ `CarryWeight: number` (`0` = ปกติ, `> 0` = ลดความเร็วเดินตามน้ำหนัก)

---

## 6. Greybox Build Checklist (สร้างใน Studio ~30 นาทีเพื่อเริ่มเทสได้ทันที)

เมื่อเปิด Roblox Studio และซิงก์ Rojo ครั้งแรก ให้สร้างโฟลเดอร์ `MoonMartGreybox` ใน `Workspace` (พร้อมโฟลเดอร์ `AssetStaging` สำหรับ Wave 2) ด้วย Part กล่องสี่เหลี่ยมธรรมดาและติด Tag ตามรายการขั้นต่ำนี้:
1. พื้นร้าน + กำแพงกั้น **12 โซน** (`StoreZone` + `ZoneId` รวมถึง `EmployeeRoom` และ `SecurityDesk`) ตามผัง: ตัวร้าน **65×100 Studs** (`X = -38..+27, Z = -50..+50`, เพดานชาร์โคลเข้ม `Y = 14..15`), ปีกพนักงานฝั่งตะวันตกขยายลึก 15 Studs (`X = -38..-23`: `ManagerOffice` `15×32`, `EmployeeRoom` `15×38`, `StaffRestroom` `15×16`, `Exit` `15×14`), โถง `Staff Corridor` กว้าง 6 Studs (`X = -23..-17`), ห้อง `Stockroom` (`X = -17..+27, Z = -50..-20`), ลาน `backside` + `trash` (`X = -58..-38`), ลานจอดรถ 5 ช่อง (`X = +27..+56`) และถนนทางสามแพร่งหน้าร้าน (`X = +60..+110`) โดยเว้นทางเดิน >= 7.3 Studs, ประตู >= 6–8 Studs
2. `PlayerSpawn` 4 จุด (หลังเคาน์เตอร์มุม SE ที่ `Y = 3`, หัน `-Z` ในโซน `CounterArea`), `NpcSpawn` 4 จุด (`Outside`, `TJunction`, `Backdoor`, `Stockroom`)
3. `CashierCounter` (เคาน์เตอร์มุม SE ชิดกระจกหน้า `X = -6..+26.5, Z = +36..+49.5` + พรมน้ำเงิน + `PromptPoint`) และ `RuleBoard` (ป้าย 13 กฎบนผนังใต้หลังเคาน์เตอร์ `Z = +49.6`)
4. `CctvTerminal` + `StorePhone` (บนหลังเคาน์เตอร์ SE ครึ่งตะวันตก `ZoneId="SecurityDesk"` ส่วน `EmployeeRoom` เป็นห้องพักพนักงานล้วน) + `CctvMount` 6 ตัว (`CAM_01_COUNTER`, `CAM_02_AISLE`, `CAM_03_FREEZER`, `CAM_04_STOCK`, `CAM_05_BACKDOOR`, `CAM_06_OUTSIDE`, มี `LensAnchor` + `CamAttach`)
5. `BreakerPanel` 1 ตัว (ใน `Stockroom` ผนัง `X = -16.25`) + `LightSwitch` 6 ตัว + `StoreLight` ครอบทุกโซน + `ShutterDoor` 2 บาน (`FrontShutterDoor` ที่ `X = +27, Z = +26..+34` ตรงแนวประตูโถง `X = -17` และ `BackMetalDoor` ที่ `X = -38.5, Z = +43`)
6. `StockCrateSource` 3 ชั้นใน `Stockroom` + `ShelfRestock` **5 จุด (แถวใต้ 3 ตัว `Z = +12`, แถวเหนือ 2 ตัว `Z = -6`, มี `ShelfIndex`/`SlotIndex` & `PromptPoint`)** + `WindowSeat_1..3` (บาร์นั่งลูกค้าริมกระจกหน้าฝั่ง NE) + `CleanSpillPoint` 3 จุด + `FreezerDoor` **2 ตู้ (`FreezerUnit_1` ช่อง NE หัน `-X` และ `FreezerUnit_2` ชิดผนัง Stockroom ด้าน NW หัน `+Z`)** + `MicrowaveStation` (หลังเคาน์เตอร์ SE ครึ่งตะวันออก `ZoneId="MicrowaveCorner"`)
7. `BackdoorPeephole` 1 จุด + `DeliveryDropZone` 1 จุด (`X = -33.5, Z = +43`) + `AnomalousTrashSpawn` 3 จุด + `DisposalDumpster` 1 ใบ (จุด `trash` ชิดกำแพงซ้ายของ `backside` รอบ `X = -53, Z = +4`)
8. `HideSpot` 3 จุด (`UnderCounter` ที่เคาน์เตอร์ SE, `EmployeeLocker` ในห้องพัก, `StockroomLocker` พร้อม `HideAnchor` และ `ExitAnchor`) + `CutsceneCameraPoint` 3 จุด (`Tutorial_01..03`)
9. กด Play เพื่อดูผล `[AssetValidator]` ใน Output — หากขึ้นสีเขียวครบ แปลว่าฐานเกมพร้อมรันทุก Phase แล้ว!
