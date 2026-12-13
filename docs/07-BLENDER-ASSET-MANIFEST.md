# 07 — Blender Asset Manifest (สเปกครบทั้ง 68 ไฟล์ `.blend` แบบ 1:1)

เอกสารนี้จับคู่ **ไฟล์ `.blend` เปล่าทุกไฟล์ใน `E:\MoonMart\model\` (ครบทั้ง 68 ไฟล์)** กับสเปกการปั้นใน Blender (สไตล์ Retro-Dark / PSX-Inspired R6), งบ Triangle, ขนาด Stud และ Tag/Attribute/Attachment ที่ต้องติดเมื่อนำเข้า Roblox Studio (สอดคล้องกับแบบแปลน 12 โซน + ลานจอดรถ 5 ช่อง + ทางสามแพร่ง)

---

## มาตรฐานการปั้นใน Blender ก่อน Export FBX

- **Unit Scale**: ใช้ Metric โดย `1 Stud = 0.28 m` (เช่น กำแพงสูง 14 Studs = `3.92 m`, ประตู 6×8.5 Studs = `1.68 × 2.38 m`)
- **Orientation**: หันด้านหน้าโมเดลไปทาง **`-Y`** ใน Blender (Export FBX: `Forward: -Z Forward`, `Up: Y Up`, Apply Transform)
- **Textures**: ใช้ความละเอียด 256×256 ถึง 512×512 (UV Pixelated / Retro crisp) และแยก Material ID ชัดเจนสำหรับหน้าจอที่เรืองแสง (Neon, จอ POS, จอ CCTV, ตู้แช่)

---

## 1. โครงสร้างอาคารและโซนร้าน — `model/store/building/` (8 ไฟล์)

| # | ไฟล์ `.blend` | ขนาดประมาณ (Studs W×H×D) | งบ Tris | ลักษณะ & สัญญา Studio (`Tag` / `Attribute`) |
| :-: | :--- | :---: | :---: | :--- |
| 1 | `model/store/building/store_shell_main.blend` | 65 × 14 × 100 | ≤ 6,500 | ตัวร้านหลัก (`X = -38..+27, Z = -50..+50`) พื้นกระเบื้อง เพดานชาร์โคลเข้ม `Y = 14..15` ผนังกระจกฝั่งตะวันออก (`X = +27`) ประตูหน้า-หลัง; ครอบ volume ติด `StoreZone` (`CounterArea`, `Aisles1To3`, `MicrowaveCorner`, `FreezerWall`) |
| 2 | `model/store/building/store_street_exterior.blend` | 85 × 18 × 140 | ≤ 5,500 | ฟุตบาทหน้าร้าน (`X = +27..+33`) ลานจอดรถ **5 ช่อง** (`X = +33..+56`, เส้นน้ำเงิน+หมอนล้อ), ถนน **ทางสามแพร่ง** (`X = +60..+110`), เสาไฟฟ้า; `StoreZone` (`ZoneId="OutsideEntrance"`) + `NpcSpawn` |
| 3 | `model/store/building/store_spirit_house_san_phra_phum.blend` | 4.6 × 6.7 × 4.6 | ≤ 1,500 | ศาลพระภูมิไทยตั้งอยู่มุมฟุตบาท NE (`X = +30, Z = -45.5`) มีพวงมาลัยซีดและธูปเก่า (พร็อพสร้างบรรยากาศตำนานเมือง) |
| 4 | `model/store/building/store_stockroom_interior.blend` | 44 × 14 × 30 | ≤ 3,500 | ห้องสต็อกมืดด้านเหนือ (`X = -17..+27, Z = -50..-20`) หลังผนังตู้แช่ ประตูเชื่อมโถงพนักงานกว้าง 8 Studs (`X = -17, Z = -38..-30`); `StoreZone` (`ZoneId="Stockroom"`) + `NpcSpawn` |
| 5 | `model/store/building/store_employee_room.blend` | 15 × 14 × 38 | ≤ 3,000 | ห้องพักพนักงานขยายลึก 15 Studs (`X = -38..-23, Z = -18..+20`) โต๊ะพัก โซฟา ล็อกเกอร์พนักงาน (ไม่มีโต๊ะ CCTV/เครื่องดื่ม); `StoreZone` (`ZoneId="EmployeeRoom"`) |
| 6 | `model/store/building/store_manager_office.blend` | 15 × 14 × 32 | ≤ 3,000 | ห้องผู้จัดการขยายลึก 15 Studs มุมตะวันตกเฉียงเหนือ (`X = -38..-23, Z = -50..-18`) โต๊ะทำงานเก่า ตู้เอกสาร; `StoreZone` (`ZoneId="ManagerOffice"`) |
| 7 | `model/store/building/store_staff_restroom.blend` | 15 × 14 × 16 | ≤ 2,500 | ห้องน้ำพนักงาน (`toilet` `X = -38..-23, Z = +20..+36`) มีประตูเชื่อมโถงและเชื่อมโซน `Exit`; `StoreZone` (`ZoneId="StaffRestroom"`) |
| 8 | `model/store/building/store_back_alley.blend` | 20 × 14 × 100 | ≤ 4,500 | ลาน `backside` หลังร้าน (`X = -58..-38, Z = -50..+50`) กำแพงอิฐแดงด้านเหนือ (`Z = -50`), รั้วตะวันตก (`X = -58`), แนวขอบฟ้าด้านใต้ (`Z = +50`); `StoreZone` (`BackdoorAlley`, `DumpsterZone`) + `NpcSpawn` |

---

## 2. พร็อพและอุปกรณ์ในร้าน — `model/store/props/` (22 ไฟล์)

| # | ไฟล์ `.blend` | ขนาด (Studs) | งบ Tris | สัญญา Studio (`Tag` / `Attribute` / `Attachment`) |
| :-: | :--- | :---: | :---: | :--- |
| 9 | `model/store/props/prop_neon_sign_moonmart.blend` | 34 × 3.8 × 0.8 | ≤ 1,200 | ป้ายไฟนีออน "MOON MART 24H" บนหลังคาฝั่งตะวันออก + ป้ายเสาริมถนน (มีส่วน Emission แยกสำหรับไฟกระพริบ) |
| 10 | `model/store/props/prop_cashier_counter_lshape.blend` | 32.5 × 3.4 × 13.5 | ≤ 1,800 | เคาน์เตอร์ `casier` มุม SE ชิดกระจกหน้าและผนังใต้ (`X = -6..+26.5, Z = +36..+49.5`) พร้อมพรมน้ำเงิน + โต๊ะหลัง; ติด `CashierCounter` (`DutyId="Cashier"`), Attachments: `PromptPoint`, `QueuePoint`, `ScanZone`, `CustomerStand` |
| 11 | `model/store/props/prop_pos_register_monitor.blend` | 2 × 1.6 × 1.6 | ≤ 900 | จอคิดเงิน + ลิ้นชักเก็บเงิน บนเคาน์เตอร์ SE; ใส่ `SurfaceGui` / `ViewPoint` |
| 12 | `model/store/props/prop_rule_board_13rules.blend` | 4.8 × 3.6 × 0.4 | ≤ 400 | กระดานไม้/อะคริลิกแปะ 13 กฎหน้าร้านบนผนังใต้หลังเคาน์เตอร์ (`Z = +49.6` หัน `-Z`); ติด Tag `RuleBoard` + `PromptPoint`, `ViewPoint` |
| 13 | `model/store/props/prop_retail_shelf_aisle.blend` | 3.6 × 6.2 × 12 | ≤ 1,500 | ชั้นวางสินค้ากลางร้าน (**วางเรียง 5 ตัว**: แถวใต้ `Z = +12` 3 ตัว, แถวเหนือ `Z = -6` 2 ตัว, เว้นทางเดิน ≥ 7.3 Studs + บาร์นั่งลูกค้าริมกระจก `WindowSeat_1..3`); ติด `ShelfRestock` (`DutyId="RestockStockroom"`, `ZoneId="Aisles1To3"`, `ShelfIndex`/`SlotIndex`) + `PromptPoint` |
| 14 | `model/store/props/prop_freezer_glass_double.blend` | 4 × 8.4 × 12 / 13 × 8.4 × 4.2 | ≤ 2,000 | ตู้แช่เครื่องดื่ม (**วาง 2 ตู้**: `FreezerUnit_1` ช่อง NE หัน `-X` และ `FreezerUnit_2` ชิดผนัง `Stockroom` NW หัน `+Z`); ติด `FreezerDoor` (`DutyId="CleaningMaintenance"`, `ZoneId="FreezerWall"`, `SlotIndex`) + `PromptPoint` |
| 15 | `model/store/props/prop_microwave_oven.blend` | 2.8 × 1.6 × 2.2 | ≤ 800 | ไมโครเวฟบนหลังเคาน์เตอร์ SE ครึ่งตะวันออก (`ZoneId="MicrowaveCorner"`); ติด `MicrowaveStation` (`DutyId="MicrowaveDrinks"`) + `PromptPoint` |
| 16 | `model/store/props/prop_drink_slurpee_machine.blend` | 3.2 × 3 × 2.2 | ≤ 1,100 | ตู้กดน้ำหวาน/กาแฟ บนหลังเคาน์เตอร์ SE ครึ่งตะวันออก (`ZoneId="MicrowaveCorner"`); ผูกกับ `MicrowaveDrinks` |
| 17 | `model/store/props/prop_cctv_desk_monitors.blend` | 12 × 3.2 × 3.2 | ≤ 1,400 | โต๊ะจอมอนิเตอร์ 4 จอบนหลังเคาน์เตอร์ SE ครึ่งตะวันตก (`ZoneId="SecurityDesk"`); ติด `CctvTerminal` (`DutyId="SecurityUtilities"`) + `PromptPoint`, `ViewPoint` |
| 18 | `model/store/props/prop_cctv_camera_mount.blend` | 1 × 0.9 × 1.6 | ≤ 500 | กล้องติดมุมเพดาน; ติด `CctvMount` (`CameraId`, `CameraLabelKey`, `ZoneId`) + Attachment `LensAnchor`, `CamAttach` |
| 19 | `model/store/props/prop_breaker_panel.blend` | 0.7 × 3.2 × 2.6 | ≤ 700 | ตู้เบรกเกอร์เหล็กในห้องสต็อกผนัง `X = -16.25` (ฝาเปิด+คันโยกแยกชิ้น); ติด `BreakerPanel` (`DutyId="SecurityUtilities"`) + `PromptPoint` |
| 20 | `model/store/props/prop_light_switch_wall.blend` | 0.3 × 0.9 × 0.8 | ≤ 200 | สวิตช์ไฟติดผนัง (6 จุดแยกโซน); ติด `LightSwitch` (`DutyId="SecurityUtilities"`, `ZoneId`, `LightId`) + `PromptPoint` |
| 21 | `model/store/props/prop_fluorescent_ceiling_light.blend` | 4.8 × 0.3 × 1 | ≤ 300 | รางหลอดฟลูออเรสเซนต์คู่ติดเพดาน (`Y = 13.7`); ติด `StoreLight` (`ZoneId`, `LightId`) + ใส่ `PointLight`/`SpotLight` |
| 22 | `model/store/props/prop_front_shutter_door.blend` | 0.4 × 9 × 8 | ≤ 900 | ประตูกระจกบานเลื่อนฝั่งตะวันออก (`X = +27, Z = +26..+34` ตรงแนวประตูโถง `X = -17`); ติด `ShutterDoor` (`DutyId="SecurityUtilities"`, `ZoneId="CounterArea"`, `DoorId="FrontDoor"`) + `PromptPoint` |
| 23 | `model/store/props/prop_backdoor_metal_peephole.blend` | 0.5 × 8.5 × 6 | ≤ 1,000 | ประตูเหล็กหลังร้านโซน `Exit` (`X = -38.5, Z = +43`) พร้อมช่องตาแมว; ติด `BackdoorPeephole`, `ShutterDoor` (`DutyId="BackdoorDelivery"`, `DoorId="BackDoor"`) + `PeepCameraAnchor`, `ViewPoint`, `PromptPoint` + `DeliveryDropZone` |
| 24 | `model/store/props/prop_store_telephone.blend` | 1.2 × 0.8 × 1.2 | ≤ 500 | โทรศัพท์ตั้งโต๊ะสายบิด (หูแยกชิ้นได้); ติด `StorePhone` (`DutyId="SecurityUtilities"`) + `PromptPoint` |
| 25 | `model/store/props/prop_store_radio.blend` | 1.4 × 0.9 × 0.7 | ≤ 500 | วิทยุตั้งโต๊ะเก่าบนเคาน์เตอร์ (เปิดเสียงซ่า/เพลงแผ่ว) |
| 26 | `model/store/props/prop_stockroom_rack.blend` | 10 × 7.5 × 3.2 | ≤ 1,000 | ชั้นเหล็กเก็บลังในห้องสต็อก (3 ชั้น); ติด `StockCrateSource` (`DutyId="RestockStockroom"`, `SlotIndex`) + `PromptPoint` |
| 27 | `model/store/props/prop_dumpster_backalley.blend` | 7.4 × 4.7 × 12.4 | ≤ 1,600 | **ถังขยะอุตสาหกรรมหลังร้าน (`trash` ชิดกำแพงซ้ายของ `backside` รอบ `X = -53, Z = +4`) พร้อมฝาเปิด-ปิดล็อกได้**; ติด `DisposalDumpster` (`DutyId="AnomalousDisposal"`) + `PromptPoint` |
| 28 | `model/store/props/prop_hide_locker.blend` | 3.2 × 7 × 4 | ≤ 900 | ตู้ล็อกเกอร์พนักงานใน `EmployeeRoom`/`Stockroom`; ติด `HideSpot` (`ZoneId`) + `HideAnchor`, `ExitAnchor`, `PromptPoint` |
| 29 | `model/store/props/prop_hide_under_counter.blend` | 4.2 × 3.2 × 3.8 | ≤ 600 | ช่องใต้เคาน์เตอร์สำหรับหมอบซ่อน; ติด `HideSpot` (`ZoneId="CounterArea"`) + `HideAnchor`, `ExitAnchor`, `PromptPoint` |
| 30 | `model/store/props/prop_restroom_cracked_mirror.blend` | 0.25 × 3.4 × 4.2 | ≤ 400 | กระจกร้าวในห้องน้ำพนักงาน (ใช้สร้างบรรยากาศ/หลอกเงา) |

---

## 3. NPC คนธรรมดา — `model/people/normal/` (6 ไฟล์, R6 Classic Rig)

ทุกตัวใช้สัดส่วน **R6 Classic (`~5.5 Studs`)**, งบ **≤ 2,500 Tris**, มี `HumanoidRootPart`, `Head`, `Torso`, `Left/Right Arm/Leg`, Attachments: `LookTarget`, `JumpscareCameraAnchor`, `RightGripAttachment`, `OverheadTagPoint`, Animation Keys: `Idle`, `Walk`, `HoldItem`, `Interact`

| # | ไฟล์ `.blend` | บทบาท & รูปลักษณ์ Retro-Dark |
| :-: | :--- | :--- |
| 31 | `model/people/normal/npc_normal_office_worker.blend` | พนักงานออฟฟิศเสื้อเชิ้ตยับ เนกไทคลาย กระเป๋าสะพาย |
| 32 | `model/people/normal/npc_normal_college_student.blend` | นักศึกษาใส่เสื้อช็อป/ฮู้ด สะพายเป้ สวมหูฟังคล้องคอ |
| 33 | `model/people/normal/npc_normal_taxi_driver.blend` | คนขับแท็กซี่เสื้อเชิ้ตสีฟ้าอ่อน/ผ้าขาวม้าพาดบ่า |
| 34 | `model/people/normal/npc_normal_night_teen.blend` | วัยรุ่นกลางคืนเสื้อยืดโอเวอร์ไซส์ หมวกแก๊ป |
| 35 | `model/people/normal/npc_normal_auntie.blend` | คุณป้าแถวบ้าน เสื้อคอกระเช้า/ผ้าคลุมไหล่ ถือตะกร้าเล็ก |
| 36 | `model/people/normal/npc_normal_delivery_rider.blend` | ไรเดอร์ส่งอาหาร เสื้อแจ็คเก็ตแขนยาว หมวกกันน็อกเปิดหน้า |

---

## 4. NPC คนพิเศษ — `model/people/special/` (4 ไฟล์, R6 Classic Rig)

สเปก R6 เหมือนกลุ่มบน (≤ 3,000 Tris) + `Attribute: Archetype = "SpecialPerson"`

| # | ไฟล์ `.blend` | บทบาทพิเศษ |
| :-: | :--- | :--- |
| 37 | `model/people/special/npc_special_evening_clerk.blend` | พนักงานกะเย็นยูนิฟอร์ม Moon Mart (ตัวละครส่งมอบกะใน Tutorial Cutscene) |
| 38 | `model/people/special/npc_special_inspector.blend` | ผู้ตรวจสาขา ใส่สูทคลุมถือแฟ้มตรวจงาน ป้ายคล้องคอชัดเจน |
| 39 | `model/people/special/npc_special_delivery_driver.blend` | พนักงานส่งของหลังร้าน ชุดยูนิฟอร์มขนส่ง ถือใบส่งของและลัง (เคาะรหัส `2-1-2`) |
| 40 | `model/people/special/npc_special_patrol_officer.blend` | ตำรวจสายตรวจกะดึก ชุดกากี/สะท้อนแสง ไฟฉายคาดเอว |

---

## 5. ผีธรรมดา — `model/ghosts/normal/` (4 ไฟล์, R6 Classic Rig)

สเปก R6 (≤ 3,200 Tris) + Animation `TwitchTell`, `Attack`, `Jumpscare` + ชิ้นส่วน Tell แยก Attribute `IsHiddenInNakedEye` / `IsHiddenInCctv`

| # | ไฟล์ `.blend` | ลักษณะหลอน & Tell เฉพาะ |
| :-: | :--- | :--- |
| 41 | `model/ghosts/normal/ghost_mimic_customer.blend` | รูปร่างภายนอกเหมือนลูกค้า แต่มี Layer ปากฉีก/ตาโบ๋ที่ตั้ง `IsHiddenInNakedEye = true` (เห็นชัดใน CCTV!) |
| 42 | `model/ghosts/normal/ghost_unblinking_stare.blend` | ลูกค้าตาเบิกโพลง คอเอียง/ยืนหันหลัง; ผูก `EyeContactHazard` (`RULE_02`) |
| 43 | `model/ghosts/normal/ghost_stockroom_stalker.blend` | เงาดำสูงโปร่งแบบ R6 ดวงตาเรืองแสงจางในความมืดห้องสต็อก (`RULE_11`) |
| 44 | `model/ghosts/normal/ghost_backdoor_knocker.blend` | ร่างเลียนแบบคนส่งของหลังประตู ผิวซีดคล้ำ แขนยาวผิดส่วนเล็กน้อยในตาแมว (`RULE_06`) |

---

## 6. ผีพิเศษ — `model/ghosts/special/` (4 ไฟล์, Custom Rig)

ใช้ **Custom Rig** (`PrimaryPart = HumanoidRootPart`, มี `Humanoid` หรือ `AnimationController` + `Animator`, Attachments: `LookTarget`, `JumpscareCameraAnchor`), งบ **≤ 6,000 Tris**, Animation Keys: `Idle`, `Walk`, `TwitchTell`, `Attack`, `Jumpscare`

| # | ไฟล์ `.blend` | ขนาดประมาณ | ลักษณะเฉพาะตัว |
| :-: | :--- | :---: | :--- |
| 45 | `model/ghosts/special/sghost_lens_phantom.blend` | สูง 8.5 Studs | ร่างผอมเกร็ง แขน-นิ้วยาวผิดมนุษย์ มี Layer จ้องทะลุกล้อง (`RULE_12`) |
| 46 | `model/ghosts/special/sghost_freezer_wraith.blend` | สูง 6.5 Studs | ร่างแช่แข็งเกาะเกล็ดน้ำแข็ง ขากะเผลก/ลอยต่ำ (`RULE_04`) |
| 47 | `model/ghosts/special/sghost_anomalous_corpse.blend` | สูง 6 Studs | ร่างบิดเบี้ยวโผล่จากเศษถุงห่อศพขาดวิ่นเมื่อผู้เล่นวางถุงนานเกิน 15 วิ (`RULE_10`) |
| 48 | `model/ghosts/special/sghost_former_manager.blend` | สูง 6.2 Studs | เงาอดีตผู้จัดการในชุดยูนิฟอร์ม Moon Mart ขาดรุ่งริ่ง ยืนล่อหน้ากระจกตอน 05:00 (`RULE_13`) |

---

## 7. เครื่องมือและของใช้ — `model/items/tools/` (8 ไฟล์)

| # | ไฟล์ `.blend` | ประเภท / งบ Tris | `ItemId` & หมายเหตุ |
| :-: | :--- | :---: | :--- |
| 49 | `model/items/tools/tool_flashlight_standard.blend` | Tool (≤ 500) | `Flashlight_Standard` (มีส่วนปลาย Attachment ปล่อย SpotLight) |
| 50 | `model/items/tools/tool_flashlight_pro.blend` | Tool (≤ 700) | `Flashlight_Pro` (กระบอกโลหะใหญ่ ลำแสงไกล) |
| 51 | `model/items/tools/tool_barcode_scanner.blend` | Tool/Prop (≤ 500) | `Scanner` (เครื่องยิงบาร์โค้ดมือถือบนเคาน์เตอร์) |
| 52 | `model/items/tools/tool_pocket_rulebook.blend` | Tool (≤ 400) | `Rulebook` (สมุดคู่มือพกเปิดหน้าได้) |
| 53 | `model/items/tools/tool_thai_amulet.blend` | Charm (≤ 600) | `ThaiAmulet` (พระเครื่องห้อยคอ/ถือขนาดเล็ก) |
| 54 | `model/items/tools/tool_energy_drink.blend` | Tool (≤ 350) | `EnergyDrink` (ขวด/กระป๋องเครื่องดื่มชูกำลัง) |
| 55 | `model/items/tools/tool_mop_cleaning.blend` | Carryable (≤ 500) | `Mop` (ไม้ถูพื้นสำหรับ `CleanSpillPoint`) |
| 56 | `model/items/tools/tool_stock_crate.blend` | Carryable (≤ 600) | `StockCrate` (ลังกระดาษสินค้าขนาด 2×1.5×1.8 Studs, `CarryWeight = 1`) |

---

## 8. สินค้าปกติในร้าน — `model/items/products/` (6 ไฟล์, ≤ 400 Tris/ชิ้น)

| # | ไฟล์ `.blend` | รายละเอียด |
| :-: | :--- | :--- |
| 57 | `model/items/products/prod_bento_microwave_box.blend` | ข้าวกล่องพลาสติกใสพร้อมฝา สำหรับงานแคชเชียร์ & อุ่นไมโครเวฟ |
| 58 | `model/items/products/prod_water_bottle.blend` | ขวดน้ำดื่มพลาสติกใส |
| 59 | `model/items/products/prod_snack_chip_bag.blend` | ซองขนมอบกรอบพองสไตล์ร้านสะดวกซื้อ |
| 60 | `model/items/products/prod_milk_carton.blend` | กล่องนมกระดาษจั่ว |
| 61 | `model/items/products/prod_cup_noodles.blend` | ถ้วยบะหมี่กึ่งสำเร็จรูป |
| 62 | `model/items/products/prod_iced_coffee_cup.blend` | แก้วกาแฟเย็นพร้อมฝาโดมและหลอด |

---

## 9. สิ่งแปลกปลอมและขยะต้องคำสาป — `model/items/anomalies/` (6 ไฟล์)

| # | ไฟล์ `.blend` | งบ Tris | ระดับ & กฎที่เชื่อมโยง |
| :-: | :--- | :---: | :--- |
| 63 | `model/items/anomalies/item_trash_bag_bloody.blend` | ≤ 700 | **ระดับ 1**: ถุงขยะดำเปื้อนเลือดซึม -> หยิบไปทิ้ง `prop_dumpster_backalley` & ปิดฝา |
| 64 | `model/items/anomalies/item_body_bag_anomalous.blend` | ≤ 1,100 | **ระดับ 2**: ถุงห่อศพขนาดยาว (~5.5 Studs), `CarryWeight = 2`, เดินช้า 40%, ห้ามวางเกิน 15 วิ |
| 65 | `model/items/anomalies/item_cursed_doll.blend` | ≤ 900 | **ระดับ 3**: ตุ๊กตาเก่าตาโบ๋ปะปนบนชั้นวาง -> ห้ามสแกน ให้เอาไปทิ้งถังขยะหลังร้าน |
| 66 | `model/items/anomalies/item_raw_meat_unlabeled.blend` | ≤ 600 | **ระดับ 3**: แพ็กเนื้อสดไร้ฉลาก -> ห้ามสแกน ให้เอาไปทิ้งถังขยะหลังร้าน |
| 67 | `model/items/anomalies/item_wet_mystery_box.blend` | ≤ 600 | **ระดับ 3**: กล่องกระดาษเปียกชุ่มมีรอยมือ -> ห้ามเปิดดู ให้เอาไปทิ้งถังขยะหลังร้าน |
| 68 | `model/items/anomalies/item_red_barcode_product.blend` | ≤ 500 | สินค้าที่มีแถบบาร์โค้ดสีแดงฉาน (Tell งานแคชเชียร์: เจอให้กด Refuse ทันที!) |

---

## 10. Realistic pass (Nov 2026) — notes for Studio import

> Style for **items / store props / building** moved from Retro-Dark PSX to **realistic PBR**. Scale and contract are unchanged: 1 stud = 0.28 m, front = Blender `-Y`, FBX export `Forward -Z / Up Y / FBX_SCALE_ALL`, every object/empty name the code uses is kept. Generator scripts: `model/_pipeline/` (`build_items.py`, `realify.py`, `mmlib.py`, `report.py`). Per-asset triangle counts and texture sizes: table at the end of `model/README.md`.

- **NPCs (people + ghosts, 18 files)**: NOT part of the realistic pass. They use the user's own **R6 prototype rig** (`Blender R6.blend`: `InternalArmature` / `__PrimaryArmature`, `*_MBlocky` parts, studs, faces `+Y`) placed in each file. Keep R6 (`Head`, `Torso`, `Left/Right Arm`, `Left/Right Leg`, `HumanoidRootPart`).
- **Textures**: PNG, max 1024², in each folder's `exports/textures/`. Set them on a `SurfaceAppearance` (ColorMap = `_color` (AO baked in), NormalMap = `_normal`, RoughnessMap = `_roughness`, MetalnessMap = `_metalness` when present). Building/full-scene parts use shared seamless 2 m tiles in `store/exports/textures/tiles/` (UV map `TileUV`, world-scale box projection).
- **Attachments**: contract points are Empties with the exact code name **plus** a tiny mesh `<Name>_Att` parented to the owning part — Roblox's 3D Importer converts meshes ending in `_Att` into `Attachment`s (items: `CarryAnchor`, `PromptPoint`, `GripPoint`, `BeamOrigin`, ...). Store props keep their original Studio empties untouched.
- **Neon / Glass parts** in props keep plain (untextured) materials; custom props `RobloxMaterial`, `RobloxColor`, `Transparency` record what to set in Studio. Clear item shells (bottle, cup lid, bento lid, cling film, amulet acrylic) are separate `ClearShell` meshes with `Transparency ≈ 0.55`.
- **Item ids**: products keep the code `TemplateName` (e.g. `prod_bento_microwave_box.blend` exports a model whose `TemplateName` prop is `prod_bento_meal`); anomalies carry `ItemId` + `CarryWeight` (`AnomalousBodyBag` = 2). The held flashlight's SpotLight is still created by `InventoryService` (Face = Left on the root part); `BeamOrigin` marks the lens.
- **Budgets**: the PSX triangle budgets in sections 1–9 are superseded for realistic assets by "each MeshPart < 20k tris"; actual counts are in the README table.
- **Backups**: each upgraded store file has its pristine Studio sync saved once as `<name>.bak.blend`; `realify.py` always rebuilds from that backup, so reruns are safe.
- **Prop remodel** (`realify.py -- <file> atlas 1024 remodel`, rules in `model/_pipeline/remodel.py`): simple Studio box parts (≤ 40 verts) are rebuilt with real shapes inside their own local box — e.g. steel back door with kick plates, hinges and panic bar; dumpster with tapered body, fork pockets, ribbed lids and casters; steel lockers with vents and number plates; angle-iron rack uprights with plank decks, crates and totes; keyboard, mouse and office chair with a star base; microwave with keypad; desk phone and handset; bottle rows; and an open freezer cabinet so the drinks show through the glass. Part names, transforms, origins, empties and per-part bounding boxes are unchanged (each rebuilt mesh is fitted back to its original box). Extra detail objects are named `<Model>__Decal_<Name>` (signs, stencils, number plates, pins) and can be deleted freely. Meshes the user modelled in Blender (more than 40 verts, e.g. retail shelves, cashier POS, breaker panel, sink) keep their shape and only get realistic materials.
- **Rule board**: the 13 rules are printed onto `RuleBoard_13Rules__Decal_RuleSheet` (one quad) using its own texture `store/props/exports/textures/prop_rule_board_13rules_RuleSheet_color.png`, rendered from `remodel.py` (Thai font Leelawadee UI Bold). To change the wording, edit `titles` in `remodel.py` and rerun.
- **Steel**: bare metal (Studio `Metal`/`DiamondPlate`/`CorrodedMetal` that is grey and not dark) uses metalness 0.55 / roughness 0.42 so it still reads as steel under the dark night lighting (fully metallic surfaces turn black). The building and full scene share these tiles; after changing metal settings, delete the cached `store/exports/textures/tiles/tile_Metal_*` sets first, otherwise `realify.py` reuses them.
- **Glasses & trash (Nov 2026)**, built by `build_items.py -- <asset>` at the size and pivot of the current Studio templates:
  - `items/tools/tool_anomaly_glasses` → `ReplicatedStorage.EquipmentModels.AnomalyGlasses`: thick black acetate nerd frames (taped bridge, two-dot rivets, metal hinges, UV emitter module on the right temple). Origin = bridge centre, lenses face `-Y`. Parts: `Frame` (PrimaryPart) + `Lenses` (set Material `Glass`, Transparency 0.3).
  - `items/tools/tool_trash_bag_roll` → `EquipmentModels.TrashBag` (empty-bag tool): roll of black garbage bags with a peeled sheet and red MOON MART label.
  - `items/trash/trash_bag_filled` → `EquipmentModels.FilledTrashBag` (collected trash): tied black sack, red drawstring, contents pressing through; `CarryAnchor` + `PromptPoint`.
  - `items/trash/trash_store_litter_1..3` → `ServerStorage.AssetTemplates.Hazards.StoreTrash_1..3` (uncollected floor litter; three different piles: fast food / drinks / snacks). Each keeps the invisible `TrashAnchor` box (2.2 × 0.8 × 2.0 studs, Transparency 1, PrimaryPart, pivot at its centre) that `StoreDutyService:SpawnStoreTrash` uses for the sweep prompt; the litter is one `Litter` MeshPart whose lowest point is 0.355 stud below the pivot, so it rests on the store floor top (y = −0.01) when the game spawns the pivot at y = 0.35. The anchor's own bottom face is 0.045 stud lower, inside the floor.
  - **In Studio (pushed 2026-11-24)**: uploaded as Model assets on the owner's account — AnomalyGlasses `95843628653188`, TrashBag `99051999676306`, FilledTrashBag `90258468178688`, StoreTrash_1 `79625936396975`, StoreTrash_2 `132742844227490`, StoreTrash_3 `126232346285680`. The templates in `ReplicatedStorage.EquipmentModels`, the fallback copies in `ServerStorage.AssetTemplates.Items` and `ServerStorage.AssetTemplates.Hazards` were rebuilt from those meshes (glTF imports arrive at 1 m = 1 stud, so each part was scaled ×1/0.28). Each keeps the old template's pivot (PrimaryPart `PivotOffset`) and has the Attachments recreated at their design positions (the exported `_Att` markers import as tiny MeshParts at the part centre, so they were dropped). The old box templates are kept in `ServerStorage.TemplateBackup_2026-11-24`.
- **Studio remodel, step 1 (store interior, saved as place version 125)**: the Blender props had drifted from the live Studio models, so models are now re-synced straight from Studio. Pipeline: (1) a tiny local receiver (`127.0.0.1:34901`, on the Assistant HTTP allowlist) saves Studio part dumps to `model/studio_sync/*.json`; (2) `model/_pipeline/studio_sync.py` rebuilds them as `.blend` in the old sync convention (pivot-relative, Studio (x, y, z) → Blender (x, −z, y) × 0.28, names `<Unit>__<Part>`, `--bundle` packs small units side by side); (3) `realify.py … atlas <tex> remodel`; (4) units with hundreds of parts are merged into ≤ 18k-tri chunks by `merge_export.py` (Roblox's importer fails on ~400+ meshes per file); (5) upload the GLB, insert, and swap in Studio with `ServerStorage._RemodelTools` (`Swap` / `Apply` / `MergeSwap`): each mesh lands on its exact Studio part (same size and CFrame turned 180°, Box collision), prompts/attachments/tags/attributes move across, welds are re-pointed, and the old parts go to `ServerStorage.RemodelBackup_Step1_InteriorProps`. Applied to the store and `TitleBackdropStore`. Asset IDs are in `model/_pipeline/studio_assets.json`.
- **Studio remodel, step 2 (items & products, place version 127)**: item templates in `ReplicatedStorage.EquipmentModels`, `ServerStorage.AssetTemplates.Items/Products/Anomalies` get the realistic items via `ServerStorage._RemodelTools.Overlay`: the template keeps its PrimaryPart (made invisible, with its lights and grip attachments) and pivot, so held, dropped and shelf placement are unchanged; old visible parts go to `ServerStorage.RemodelBackup_Step2_Items`. The new model is stood upright along the template's world-up axis, the flashlight lens points where the template's SpotLight shines, the other axes match the old bounding box by length, and it is scaled longest-to-longest. Done: Flashlight_Standard/Pro, EnergyDrink, StockCrate, MopStickOnly, MealBox_Cold/Hot, prod_bento_microwave_box, prod_cup_noodles, prod_snack_chip_bag, prod_milk_carton, prod_water_bottle (now upright), prod_iced_coffee_cup, item_trash_bag_bloody. Still box/free models (step 5 gaps): prod_soda_can, prod_bento_meal, prod_bakery_pack, prod_daily_essentials, prod_hamburger, prod_sandwich, Broom, ShoppingBasket, MopCleaning, DeliveryRelic.
- **Studio remodel, step 3 (building shell, place version 129)**: walls, floors, door frames and roof (86 parts) were rebuilt at their true world positions (`studio_sync.py --world`) and given the shared seamless 2 m tiles (`realify.py … tile 512`); the 7 interactive doors (steel and wood with kick plates, handles and vision panels, plus the glass slider) and the ceiling lights and CCTV cameras use the normal detailed pass. Glass panes, vision windows, neon tubes and lenses keep their original Glass/Neon parts. Roblox names imported MeshParts after the Blender mesh data, so `studio_sync.py` now names mesh data `<Unit>__<Part>` too. Old parts: `ServerStorage.RemodelBackup_Step3_Building`.
- **Studio remodel, step 4 (outdoors, place version 138)**: roads, sidewalks, curbs, boundary walls, lane/parking paint, wheel stops, sign posts, pylon, cables and AC pipes were rebuilt at world positions with the seamless tiles (`W_Exterior`); the dumpster and wall sconce got the detailed pass; the spirit house is the bespoke `store_spirit_house_san_phra_phum` model laid over the Studio one (`Overlay`). Free Creator Store models (IDs in `model/_pipeline/studio_assets.json` → `free_models`, scripts stripped, templates kept in `ServerStorage._RemodelTools.FreeModelTemplates`): realistic trees for the 6 foliage spheres, street lamps (the old bulb parts, with their PointLights, moved to the new lamp heads), a Thai concrete utility pole (one pole cut from a two-pole set; the existing cables stay), Daikin outdoor AC units and a PBR bollard. The original box parts stay as invisible colliders (`RemodelHiddenBy` attribute), so collisions and lights are unchanged. The import staging folders now live in `ServerStorage._RemodelTools` (they had been in Workspace — visible in play — in versions 125–129).
- **Studio remodel, step 5 (gap models)**: new realistic product builders in `build_items.py` — `prod_soda_can`, `prod_bento_meal` (tray, rice, katsu curry, broccoli, clear lid, sleeve), `prod_hamburger` (open clamshell, buns, patty, cheese, lettuce, sesame), `prod_sandwich` (wedge pack), `prod_bakery_pack` (loaf in bag), `prod_daily_essentials` (tissue box) — laid over their templates with `Overlay`. Broom gets the whole-model overlay, the delivery relic and the shopping-basket templates the synced swap (basket slots kept), and the alley garbage pile three realistic filled bags. **Importer gotcha:** for parts rotated at non-90° angles Roblox's importer bakes the rotation into the mesh; 207 such parts (baskets, stools, wet-floor signs, tilted POS screens, impulse racks…) were re-placed from an undistorted anchor in the same model with the mesh's own size. `MopCleaning` (bucket + mop) is unused by the equipment config and stays as is.
- **Studio remodel, step 6 (lighting)**: only `Lighting.OutdoorAmbient` changed, from RGB (12, 15, 22) to (19, 23, 32), so the tiled asphalt, sidewalks and street furniture read faintly at night; the old value is stored in the Lighting attribute `RemodelPrevOutdoorAmbient`. Interior lights, `Ambient`, `Brightness` and exposure are unchanged, so the blackout effect (AtmosphereAudioController) is untouched. `Lighting.Technology` cannot be read or set from scripts (needs RobloxScript capability) — check it is **Future** in Studio's Lighting properties.
- **Step 7 (LED battens + playtest bug fixes, place version 145)**. Old parts are in `ServerStorage.RemodelBackup_Step7_Fixes`.
  - **Ceiling lights → LED T8 battens.** New builder `fixture_t8_led_batten` in `build_items.py` (group `fixtures`, `model/items/fixtures/`). It is a single 1.2 m T8 tube on a 1.25 m white rail with end holders and metal caps, 3.2k tris, 512² atlas. Parts: `Body` (atlas) and `Tube` (custom prop `RobloxMaterial = Neon`). Uploaded as Model `128502374776779`. All 18 `StoreLight` fixtures in both store copies were swapped:
    - the tagged `Light_*` Neon panel stays as the invisible carrier (Transparency 1, CastShadow off), with its `PointLight`, tag and `ZoneId`/`LightId` attributes unchanged, so blackouts, red/blue modes and switches still work;
    - `BattenBody` and `BattenTube` are children of the panel (Tube is Neon in the fixture's own colour; no shadows, no queries);
    - the old `BattenHousing` went to the backup;
    - 16 battens hang under the ceiling at y = 14.0; the two `Light_BackAlley` units are mounted on the nearest wall (above the back door, and on the west boundary wall).
    - The tube does not dim during an outage; only the PointLight does, as before.
  - **Bug fixes (both copies where present).**
    - Impulse racks: the bulging `OakRoundCornerL/R` cylinders were removed, and `OakTopCap` was widened to the sill width, giving square corners.
    - `WindowSeat_2`: stool 1 had drifted to z = 12.8, overlapping the next bar's stool; it was moved back to z = −1.6. The middle stool (still greybox cylinders) was swapped to the stool meshes.
    - `ManagerDesk`: one monitor per copy was placed 180° flipped and 4.2 studs off, and has been put back. The pedestals and chair lost their near-black atlas and now use Roblox Wood, Fabric and Metal materials.
    - Back door: the brown-block `PeepholeRing` became a chrome cylinder ring with a dark `PeepholeLens`.
    - Freezers: each `LEDTube` now sits behind a door mullion (4 per unit), instead of hanging in the middle of the door opening.
    - `FreezerUnit_2`: its 63 slots showed untextured free-model bottles. Each slot now also holds the realistic `prod_soda_can` can (`Realistic_Product`, `OrigTransparency` 0). The bottle is kept invisible (`OrigTransparency` 1), so `setProductSlotVisible` still works.
    - `ToolStand_Broom.DisplayProp` now shows the realistic `EquipmentModels.Broom`, aligned on its `Handle`. `ToolStand_Mop`'s `Bucket and Broom.Broom` model now holds the realistic `MopStickOnly` standing in the bucket; the model name `Broom` is kept, so `EquipmentViewController` still hides it when the mop is taken.
  - **Not model bugs.**
    - The blue see-through uniform locker is the task-guide `Highlight` (AlwaysOnTop) from `AtmosphereAudioController`.
    - The jagged black edges on floors and walls are point-light shadow-map aliasing at low graphics quality (a +160% `Ambient` test barely changed them). They smooth out at higher graphics quality.
  - **See-through walls (inside-out meshes), 2026-11-25. Saved in place version 176.**
    - **Cause.** `studio_sync.py` wrote box faces wound inward, and `realify.py` kept that winding. So 569 of the uploaded synced meshes are inside-out: all of `W_BuildingShell` and `W_Exterior`, the merged retail-shelf chunks, and most box parts in `B_*`/`MMG_*` (checked per connected piece of each exported GLB).
    - **Symptoms.** Roblox back-face culls the near side, so you see the far face of each wall, lit from the other room ("โปร่ง"). You can see the outside wall's interior paint from the alley. Each floor shows its underside 0.5 stud down, z-fighting with the Baseplate, which gave the black jagged floor patches and dark floors.
    - **Fix.** `MeshPart.DoubleSided = true` on every part whose `RemodelSource` is an inside-out mesh: 513 in MoonMartGreybox, 472 in TitleBackdropStore, 51 in AssetTemplates and 31 in ReplicatedStorage. Each changed part carries the attribute `RemodelDoubleSidedFix = true`; to undo, set `DoubleSided = false` on those. Names, CFrames and sizes are unchanged.
    - **Pipeline.** `studio_sync.py` now runs `recalc_face_normals` on every synced part, so new syncs face outward.
    - **Existing files.** The `.blend` and `.bak.blend` files under `store/studio/` and the uploaded meshes are still inside-out. Rebuilding and re-uploading them would let `DoubleSided` be switched back off, but it isn't needed for the look.
  - **Outdoor fog (2026-11-26, saved in place version 176).**
    - **Atmosphere:** `Lighting.Atmosphere` Density 0.30 → 0.36, Haze 0 → 1.6, Color #c7c7c7 → #8e98a6, Decay #6a707d → #545c6a. The old values are stored as `RemodelPrev*` attributes on the Atmosphere. Game code only touches the legacy `FogEnd`/`FogColor` (blackout), which Roblox ignores while an Atmosphere exists.
    - **Ground mist:** `Exterior.OutdoorFog` in both MoonMartGreybox and TitleBackdropStore (+800 X) holds 13 invisible, anchored, non-colliding `FogVolume_*` boxes (2.5 studs tall, at ground level). They cover the parking lot, front sidewalk, main road, side road, back alley and south side, and stop outside the store walls, so the interior stays clear.
    - **Emitters:** each box has one `GroundMist` ParticleEmitter: built-in `smoke_main.dds` texture, size 9→16, lifetime 14–20 s, slow drift, lit by nearby lamps (LightInfluence ~0.5). The total is about 600 live particles per store copy.
    - **To remove:** delete the `OutdoorFog` folders and copy the `RemodelPrev*` values back onto the Atmosphere.
  - **Black edge fade, invisible wall, NPC street routes and glass (2026-11-27, saved in place version 230).** Decisions are in memory `edge-fade-npc-routes-plan`.
    - **Edge fade.** `Exterior.EdgeFade` (both stores; the TitleBackdropStore copy is offset +800 X) holds 5 rings of 4 curtain parts.
      - The rings start at x −90 / x 104 / z ±64 and are spaced 4 studs apart, ending in solid black 16 studs out.
      - Each curtain is an invisible, non-colliding, non-query part with a `SurfaceGui` facing inward: a black frame plus a vertical `UIGradient`. Bottom transparency runs 0.86 / 0.70 / 0.50 / 0.26 / 0 by ring, fading to fully clear at the top (40 studs), so the sky stays visible.
    - **Atmosphere.** Color #8e98a6 → #262b34 and Decay #545c6a → #16191f, so distant geometry fades to near-black instead of blue haze. The previous values are stored as the `EdgeFadePrev*` attributes.
    - **Invisible wall.** `Exterior.EdgeInvisibleWall` (MoonMartGreybox only) is 4 anchored parts, CanCollide on and CanQuery off, 2 studs thick and 120 tall, halfway into the fade (x 112, z ±72, x −98). Play test: a player walking east stops at x 111.5. NPCs are anchored and moved by `PivotTo`, so the wall doesn't affect them.
    - **Glass.** Roblox's `Glass` material hides transparent objects behind it, including particles, `SurfaceGui`s and see-through parts, so the fog and the fade vanished when you looked out through the windows. Fix: `FrontGlass_Pane*`, the sliding door `LeafGlass` and the freezer `DoorGlassPane`s (24 parts across both stores) are now `SmoothPlastic` with the same colour, transparency and reflectance; attribute `RemodelPrevMaterial = "Glass"`.
    - **NPC street routes** (`src/shift/server/Services/NpcDirectorService.luau`, pushed to Studio).
      - When a front-door NPC is spawned at `OutsideSpawn`, `SpawnNpc` instead starts it at one of 3 dark road ends: main road north (66.5, −88), main road south (66.5, 88) or side road east (124, 7). It stores the walk-in as `PendingStreetIn`, and `SetRecordPath` prepends it to the encounter's first path.
      - `LEAVE_STREET_ROUTES` has 3 random exits: south, north (new) and east (extended to x 124).
      - Arrivals use lanes x 66.5 / z 7 and exits use x 63.5 / z 4. All 6 routes are clear of obstacles at walking height (the lamp poles end at x ≤ 60.1).
      - NPCs now reach the door about 12–17 s later than before.
      - Verified in a live Play shift (2026-11-29, Normal, about 3 minutes, 0 errors):
        - 6 customers. Arrivals came from the north road end (4) and the south road end (1), walked lane x 66.5 to the door, and went inside.
        - Exits: two went out the north road to z −87, and one went out the east side road to x 120, then despawned.
        - Not seen in that run: an east arrival and a south exit. They use the same code with other waypoints, and the obstacle check passed earlier.
  - **Studio Edit camera**: after `screen_capture`, the Studio MCP plugin can leave `workspace.CurrentCamera.CameraType = Scriptable`, so the editor camera only zooms. Each `execute_luau` call restores the camera state it saw when the call started, so to fix it run `task.delay(1, function() workspace.CurrentCamera.CameraType = Enum.CameraType.Fixed end)`, or set it from the Command Bar.
  - **Round 16 products (2026-11-29, saved in place version 362).** Full notes are in `docs/16-ROUND-2026-11-29-SHELVES-WINDOW-HAUNTER.md` §Status.
    - **Tissue box.** The realistic `prod_daily_essentials` is uploaded as Model 101730685910769, overlaid onto the template, and `RetailShelf_4` is rebuilt in both stores.
    - **Flavour tint.** The six realistic products have new tint-ready colour maps (`exports/textures/<product>_color_tint.png`, uploaded as Decals). Their `SurfaceAppearance` is `AlphaMode = Overlay` with alpha 0.42 over the flavour area.
    - **Tint colour.** The template `Realistic_Product.Color` is the zone `AccentColor`, so the shuffle's `tintProductVariant` gives each slot one of the zone's `VariantColors`.
    - **Tools.** Rebuild the maps with `model/_pipeline/tint_uvmask.py` (Blender) and then `model/_pipeline/tint_colormap.py`.
  - **Staff uniform (2026-11-30).** The user sculpted a new staff polo and name tag: `model/items/shirt/uniform.blend` and `name_tag.blend`, both on the R6 rig. The place was not saved yet at the time of writing.
    - **Look.** Yellow polo (#FFD100) with a black collar, placket and cuffs, and a black pocket patch with a yellow "M" on the character's left chest. The name tag goes on the right chest: a black plate with a yellow "M" above a light-grey name card.
    - **Export.** `model/_pipeline/characters/build_staff_uniform.py` (Blender) writes `exports/staff_uniform_upload.fbx` + `.json`.
      - It splits the sculpt into 9 rigid single-colour pieces: `Torso_Main/Trim`, `SleeveL_Main/Trim`, `SleeveR_Main/Trim`, `NameTag_Plate/Card/Logo`. Colours are keyed by base colour, because the tag file's appended materials get renumbered.
      - It also exports a `RefTorso` box to measure offsets from.
      - The sculpt's shirt surfaces sit exactly on the R6 body (front/back at y ±0.5), so the export inflates each piece about its body part (torso ×1.01/×1.04, sleeves ×1.02/×1.04) to avoid z-fighting.
    - **Upload.** Model asset 102591598937459 ("MoonMart Staff Uniform"). It imports at ×100 (FBX cm), so the template was scaled ×0.01.
    - **Template.** `ServerStorage.AssetTemplates.StaffUniform`: the 9 MeshParts in R6 rest pose with the Torso at the origin.
      - Each part carries `WeldTo` (Torso / Left Arm / Right Arm) and `RestOffset` (a CFrame relative to that part).
      - `NameTag_Card` holds `NameTagGui.NameText`.
      - The sleeve faces point inward in the sculpt, so `SleeveL_Main`/`SleeveR_Main` are `DoubleSided`.
    - **Players.** `UniformService` (Wear Uniform at the locker) clones the pieces and welds them on.
      - R6 uses the offsets as they are. R15 (the Studio test avatar is R15, even though docs/00 says R6) stretches the torso pieces over UpperTorso + LowerTorso and puts the sleeves on the upper arms. The name tag keeps its proportions.
      - The tag shows `DisplayName`.
      - The avatar's classic Shirt and R15 layered tops (Shirt/TShirt/Jacket/Sweater) come off while the uniform is worn and go back on when it's removed.
    - **NPCs.** The pieces are baked into `npc_special_evening_clerk`, `npc_special_manager` and `sghost_former_manager` (parts `Uniform_*`, WeldConstraints, tags "Evening Clerk" / "Store Manager" / "Manager", the ghost's faded).
      - Their old `Acc_NameBadge` / `Acc_ManagerBadge` were removed. The managers keep their tie.
      - The originals are in `ServerStorage.TemplateBackup_2026-11-30_Uniform`.
