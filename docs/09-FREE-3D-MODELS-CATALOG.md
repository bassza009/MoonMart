# 09 — คลังโมเดล 3D ฟรีสำหรับ Moon Mart (Roblox Creator Store + Blender CC0 / PSX Horror Packs)

> รวมรายชื่อโมเดลฟรีที่ตรวจสอบแล้ว แบ่งเป็น 2 ฝั่งชัดเจน:
> 1. **Roblox Creator Store (Free Models)** — พร้อม Asset ID และลิงก์กดดู/วางใน Studio ได้ทันที (ควรวางลงโฟลเดอร์ชั่วคราวแล้วลบสคริปต์ก่อนใช้งานจริง)
> 2. **Blender / FBX / GLB (CC0 & PSX Packs)** — สำหรับนำไปปั้นต่อ/แต่งเพิ่มใน [model/](../model/README.md) แล้ว Export FBX กลับเข้า Studio
>
> **สถานะใน Roblox Studio (`MoonMart` — TeamCreate Version `18`)**: ดึงโมเดลสินค้า ไอเทม และพร็อพจำนวน **17 ชิ้น** เข้า `ServerStorage.AssetTemplates` (`Items/` 5, `Products/` 7, `Props/` 4, `Anomalies/` 1, และ `Npcs/` โฟลเดอร์รองรับ R6/Custom) พร้อมล้างสคริปต์/เสียง/GUI ออกทั้งหมด (`residualEffects = 0`, ปรับสเกล, ใส่ `RightGripAttachment` / `SpotLight` / `ItemId` / `CarryWeight` / `SourceAssetId` ครบถ้วน)

---

## 0. สรุปต้นแบบที่นำเข้า `ServerStorage.AssetTemplates` ใน Studio แล้ว (17 ชิ้น)

| โฟลเดอร์ (`ServerStorage.AssetTemplates`) | ชื่อโมเดล (`ItemId`) | AssetId | ขนาดปรับสเกล (Studs) | หมายเหตุการทำความสะอาด / จุดเด่น |
| :--- | :--- | :--- | :---: | :--- |
| `Items/` | `Flashlight_Standard` | `15430976589` | `0.22 × 0.33 × 1.30` | ล้าง `2` scripts/effects + ใส่ `RightGripAttachment` + `SpotLight` (`2.5`, `36`) |
| `Items/` | `Flashlight_Pro` | `6302063371` | `1.50 × 0.31 × 0.31` | ล้าง `2` scripts/effects + ใส่ `RightGripAttachment` + `SpotLight` (`4.5`, `60`) |
| `Items/` | `EnergyDrink` | `134433652467926` | `0.54 × 1.10 × 0.55` | ล้าง `3` scripts/effects + ใส่ `RightGripAttachment` |
| `Items/` | `MopCleaning` | `15556388189` | `2.00 × 4.47 × 2.85` | ยึด Pivot + ใส่ `RightGripAttachment` |
| `Items/` | `StockCrate` | `12084344112` | `1.60 × 1.46 × 2.20` | `CarryWeight = 1` + `RightGripAttachment` |
| `Products/` | `prod_bento_microwave_box` | `130134216856314` | `1.30 × 1.22 × 1.20` | ล้าง `3` scripts/effects |
| `Products/` | `prod_cup_noodles` | `9084240361` | `0.61 × 1.01 × 0.53` | สเกลพร้อมตั้งชั้นวาง/ถือมือ |
| `Products/` | `prod_snack_chip_bag` | `138970938588982` | `0.83 × 1.20 × 0.48` | ล้าง `1` hidden object + ย่อสเกลจาก `5.5` ลงพอดีชั้น |
| `Products/` | `prod_milk_carton` | `107990148049891` | `0.55 × 1.18 × 0.55` | ล้าง `1` script/effect |
| `Products/` | `prod_water_bottle` | `17409486314` | `1.20 × 0.51 × 0.51` | ปรับสเกลพร้อมใช้งาน |
| `Products/` | `prod_iced_coffee_cup` | `13194425616` | `0.60 × 1.10 × 0.50` | ปรับสเกลพร้อมใช้งาน |
| `Products/` | `prod_soda_can` | `10344397893` | `0.23 × 0.85 × 0.23` | กระป๋อง 1 Mesh ไร้สคริปต์ |
| `Anomalies/` | `item_trash_bag_bloody` | `132434769494508` | `2.60 × 1.56 × 1.95` | ล้าง `1` effect + ย้อมโทนเลือดคล้ำ + `CarryWeight = 1` + `RightGripAttachment` |
| `Props/` | `StockroomStainlessFridge` | `134625624886169` | `3.47 × 8.00 × 4.73` | ล้าง `1` script/effect สำหรับ `Stockroom` |
| `Props/` | `OfficeSet` | `2164770629` | `10.78 × 8.44 × 7.73` | ล้าง `1` script/effect สำหรับแต่งห้องผู้จัดการ |
| `Props/` | `FilingCabinet` | `32293622` | `2.36 × 5.50 × 4.32` | ตู้เอกสารแบบเปิดได้ (`78` parts) |
| `Props/` | `StoreRadio` | `359679720` | `1.13 × 1.80 × 1.13` | ล้าง `3` scripts/sounds สำหรับวางเคาน์เตอร์ |

---

## 1. โมเดลฟรีบน Roblox Creator Store (กดใส่ Studio ได้ทันที)

> [!CAUTION]
> ก่อนนำโมเดลใดๆ จาก Creator Store เข้าฉากหรือ `ServerStorage.AssetTemplates` ต้องตรวจและลบ **`Script`**, **`LocalScript`**, **`ModuleScript`**, **`ForceField`**, **`Fire`**, **`Smoke`**, **`Sound`**, **`BillboardGui`**, และ **`ScreenGui`** ที่แฝงมาทุกครั้ง พร้อมตั้ง **`Anchored = true`** สำหรับพร็อพตั้งโต๊ะ

### 1.1 อุปกรณ์ร้าน & เฟอร์นิเจอร์ (Store Fixtures & Appliances)

| ชิ้นส่วน / โซน | AssetId | ชื่อบน Creator Store | ผู้สร้าง | ลิงก์ Creator Store | สถานะ / หมายเหตุ |
| :--- | :--- | :--- | :--- | :--- | :--- |
| เครื่องคิดเงิน POS | `132320717726521` | `Cash Register Cashier Checkout Counter Shop Store` | Content Deleted - 158552482 | https://create.roblox.com/store/asset/132320717726521 | **ติดตั้ง & ล้างสคริปต์แล้ว** (`29` parts) |
| เครื่องคิดเงิน (สำรองไร้สคริปต์) | `5224666840` | `Cash Register {Without Scripts}` | `Maciooo7` | https://create.roblox.com/store/asset/5224666840 | ทางเลือกไร้สคริปต์ |
| ไมโครเวฟหน้าร้าน | `9587284235` | `Sleek Kitchen Microwave` | `ObviouslyD4vid` | https://create.roblox.com/store/asset/9587284235 | **ติดตั้งแล้ว** (ไร้สคริปต์, ปรับสีเข้มได้) |
| เครื่องชงกาแฟ All Café | `137684149373338` | `Coffee Machine Maker Espresso Kitchen Appliance` | Content Deleted - 158552482 | https://create.roblox.com/store/asset/137684149373338 | **ติดตั้ง & ล้างสคริปต์แล้ว** (`31` parts) |
| ตู้เย็นสแตนเลสห้องสต็อก | `134625624886169` | `Commercial Kitchen Fridgerator Frige Mesh Food` | `Klabemm6535` | https://create.roblox.com/store/asset/134625624886169 | Mesh เดียว ไร้สคริปต์ |
| ตู้แช่เครื่องดื่มร้านค้า | `99343765259230` | `Market Fridge Grocery Store Cooler Soda Food` | `Shadon0860` | https://create.roblox.com/store/asset/99343765259230 | ต้องลบ Scripts + Credits UI ก่อนใช้ |
| กล้อง CCTV | `124467846150114` | `Security Integration Solutions CCTV Camera City` | Content Deleted - 158552482 | https://create.roblox.com/store/asset/124467846150114 | **ติดตั้งครบ 6 ตัว & ล้างสคริปต์แล้ว** |
| โถสุขภัณฑ์ (`StaffRestroom`) | `13232590585` | `Toilet` | `wesfilms` | https://create.roblox.com/store/asset/13232590585 | **ติดตั้งแล้ว** (`9` parts, ไร้สคริปต์) |
| อ่างล้างหน้า + ตู้ (`StaffRestroom`) | `85567649577374` | `Bathroom Sink Cabinet` | `JT3LL3R` | https://create.roblox.com/store/asset/85567649577374 | **ติดตั้งแล้ว** (`26` parts, ไร้สคริปต์) |
| ล็อกเกอร์พนักงาน / ห้องสต็อก | `3745880927` | `Locker` | `LocalGambino` | https://create.roblox.com/store/asset/3745880927 | **ติดตั้งแล้ว** (`EmployeeRoom` & `Stockroom`) |
| ชุดโต๊ะทำงานผู้จัดการ | `2164770629` | `[ORIGINAL] OFFICE SET` | `vinceops` | https://create.roblox.com/store/asset/2164770629 | ชุดโต๊ะ/เก้าอี้สำนักงาน |
| ตู้เอกสารเหล็ก (`ManagerOffice`) | `32293622` | `BlackMesaFileCabinetOpened2` | `redking1000` | https://create.roblox.com/store/asset/32293622 | ตู้เอกสารแบบเปิดได้ |
| กองถุงขยะข้างถังขยะ | `132434769494508` | `Garbage Bags Trash Rubbish Pile Dumpster Mesh 1a` | `Balizapu461` | https://create.roblox.com/store/asset/132434769494508 | **ติดตั้ง & ล้างสคริปต์แล้ว** (`DumpsterZone`) |
| วิทยุ / สเตอริโอตั้งโต๊ะ | `359679720` | `Stereo` | `simon0613` | https://create.roblox.com/store/asset/359679720 | เหมาะแต่งเคาน์เตอร์ (สำรอง `17329615784` ต้องลบสคริปต์) |

---

### 1.2 สินค้าในร้าน — ตรงกับ `model/items/products/`

| ไฟล์เป้าหมาย (`.blend`) | AssetId | ชื่อบน Creator Store | ผู้สร้าง | ลิงก์ Creator Store | หมายเหตุ |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `prod_bento_microwave_box.blend` | `130134216856314` | `Meal Box` | `cube3D` | https://create.roblox.com/store/asset/130134216856314 | กล่องอาหารสไตล์การ์ตูน/สไตไลซ์ |
| `prod_bento_microwave_box.blend` (สำรอง) | `78872688495313` | `Plastic Food Box Bento Lunchbox Container` | `Byte9yStormc` | https://create.roblox.com/store/asset/78872688495313 | กล่องเบนโตะพลาสติก |
| `prod_cup_noodles.blend` | `9084240361` | `Cup Noodles` | `LumiyaNikki` | https://create.roblox.com/store/asset/9084240361 | บะหมี่ถ้วย (สำรอง: `6149242924`, `16244087614`) |
| `prod_snack_chip_bag.blend` | `138970938588982` | `Potato Chips Snack Bag Food Potatoes Snacks Crisps` | `Reneniza981` | https://create.roblox.com/store/asset/138970938588982 | 1 Mesh ไร้สคริปต์ (ปรับสเกลจาก `3.8×5.5×2.2` ลงตามชั้นวาง) |
| `prod_milk_carton.blend` | `107990148049891` | `Milk Carton Dairy Grocery Kitchen Decor Box Fridge` | Content Deleted - 158552482 | https://create.roblox.com/store/asset/107990148049891 | 1 Mesh `0.5×1.2×0.5` Studs ไร้สคริปต์ (สำรอง: `1176309320`) |
| `prod_water_bottle.blend` | `17409486314` | `Water Bottle` | `MaxBaxPamparapa` | https://create.roblox.com/store/asset/17409486314 | โมเดลขวดน้ำรายละเอียดชัด (สำรอง: `9387474288`) |
| `prod_iced_coffee_cup.blend` | `13194425616` | `Boba` | `MYPELMESHKA` | https://create.roblox.com/store/asset/13194425616 | แก้วเครื่องดื่มเย็นฝาโดม (สำรอง: `4633444180`, `8309326047`) |
| กระป๋องน้ำอัดลมเสริมชั้นวาง/ตู้แช่ | `10344397893` | `My Cola Mesh (free)` | `airsnail` | https://create.roblox.com/store/asset/10344397893 | กระป๋องโซดา Mesh ฟรี |

---

### 1.3 อุปกรณ์พกพา & งานร้าน — ตรงกับ `model/items/tools/`

| ไฟล์เป้าหมาย (`.blend`) | AssetId | ชื่อบน Creator Store | ผู้สร้าง | ลิงก์ Creator Store | หมายเหตุ |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `tool_flashlight_standard.blend` | `15430976589` | `Flashlight Tool` | `Kubix_6655` | https://create.roblox.com/store/asset/15430976589 | ไฟฉายพื้นฐาน (ตรวจสคริปต์เดิม/แทนที่ด้วยระบบเกม) |
| `tool_flashlight_pro.blend` | `6302063371` / `516522664` | `Advanced Flashlight` / `Realistic Flashlight` | `ArzticFrog` / `tucann` | https://create.roblox.com/store/asset/6302063371 | ไฟฉายกำลังสูง (สำรองบรรยากาศหลอน: `9997156660`) |
| `tool_energy_drink.blend` | `134433652467926` | `Energy Drink Can` | `cube3D` | https://create.roblox.com/store/asset/134433652467926 | กระป๋องเครื่องดื่มชูกำลัง (สำรอง: `45862551`, `117542695493367` ต้องลบสคริปต์) |
| `tool_mop_cleaning.blend` | `15556388189` | `Bucket and Broom` | `Cattime_1236` | https://create.roblox.com/store/asset/15556388189 | อุปกรณ์ถูพื้น + ถังทำความสะอาด |
| `tool_stock_crate.blend` | `12084344112` | `Cardboard Box` | `NickiBreeki` | https://create.roblox.com/store/asset/12084344112 | กล่องลังสต็อกสินค้า (สำรอง: `87544352617159`, `249271009`) |

---

## 2. แพ็กโมเดลฟรีสำหรับ Blender (`.blend` / `.fbx` / `.glb`)

### 2.1 itch.io — สไตล์ PSX / Night-Shift Convenience Store Horror (ตรงธีมที่สุด)

| แพ็ก / ผู้สร้าง | รูปแบบไฟล์ | สิทธิ์ใช้งาน | เนื้อหาที่เหมาะกับ Moon Mart | คำค้น / แหล่งค้นหา |
| :--- | :--- | :--- | :--- | :--- |
| **PSX - Convenience Store Assets Pack** (`PolyNomad`) | FBX, OBJ, GLB + Low-res PNG | Free (Name your own price), Commercial OK | เคาน์เตอร์, POS, สแกนเนอร์, ตู้แช่, ชั้นวาง, ตะกร้า/ลัง, สินค้ากระป๋องและกล่อง | ค้นหาบน https://itch.io : `PSX - Convenience Store Assets Pack PolyNomad` |
| **PSX Late-Night Konbini – Free Low-Poly Horror Asset Kit** | `.blend`, GLB | Free | คิทมินิมาร์ทดึกสไตล์ญี่ปุ่น-เอเชียสำหรับงานสยองขวัญ | ค้นหาบน https://itch.io : `PSX Late-Night Konbini` |
| **PSX Mall Kit Free - Supermarket Kit Sampler** (`heyheythere`) | FBX, GLB, OBJ | Free | ผนัง, ประตูเลื่อน, ชั้นวาง, ตู้แช่, เครื่องคิดเงิน (15 ชิ้น) | ค้นหาบน https://itch.io : `PSX Mall Kit Free heyheythere` |
| **PSX Gas Station & Convenience Store Starter Packs** (`Lowbit Lab`) | FBX, GLB, Blend | Free Sample | ป้ายนีออน, โทรศัพท์สาธารณะ, พร็อพหน้าร้านกลางคืน | ค้นหาบน https://itch.io : `Lowbit Lab PSX Gas Station` |
| **PSX Horror Props / Monsters Samplers** (`bitkiln`) | GLB, OBJ | Free | พร็อพสยองขวัญ, จอ CRT, และเบสโมเดลสัตว์ประหลาด PS1 | ค้นหาบน https://itch.io : `bitkiln PSX Horror Props` |
| **WRONG TURN // PSX Roadside Horror Assets** (`Blind Meridian`) | FBX, GLB | Free | พร็อพริมถนนกลางคืนและเวอร์ชันหลอน | ค้นหาบน https://itch.io : `WRONG TURN PSX Roadside Horror` |
| **PSX First Person Arms** (`Drillimpact`) | `.blend` / FBX | **CC0** | แขนมุมมองบุคคลที่หนึ่งสไตล์ PS1 | ค้นหาบน https://itch.io : `PSX First Person Arms Drillimpact` |
| **ตัวละครผี PSX ฟรี** (`imaginais`, `Puck`, `Codyanka`) | `.blend` / FBX | Free (เช็กหน้าดาวน์โหลด) | โมเดลผี/โครงกระดูก/ตัวประหลาดสไตล์ PS1 สำหรับอ้างอิงสัดส่วนใน `ghosts/` | ค้นหาบน https://itch.io แท็ก `#psx` / `#ps1-horror` |

---

### 2.2 คลัง 100% CC0 (Public Domain — ใช้ได้ฟรีไม่ติดลิขสิทธิ์)

| แพลตฟอร์ม & URL | แพ็กแนะนำสำหรับ Moon Mart | ไฟล์ที่ได้ | เหมาะกับ |
| :--- | :--- | :--- | :--- |
| **Kenney** — https://kenney.nl/assets | • *Food Kit* (~200 ชิ้น)<br>• *Furniture Kit* (~140 ชิ้น)<br>• *City Kit (Commercial / Roads / Industrial)* | `.fbx`, `.obj`, `.glb` | สินค้า `items/products/`, เฟอร์นิเจอร์ห้องพักพนักงาน/ผู้จัดการ, ถนน & ภายนอก |
| **Quaternius** — https://quaternius.com | • *Ultimate Food Pack* (~100 ชิ้น)<br>• *Ultimate Animated Character Pack* / *Universal Base Characters*<br>• *Ultimate Monsters*<br>• *Downtown City MegaKit* | `.blend`, `.fbx`, `.obj`, `.gltf` | สินค้าในร้าน, หุ่นต้นแบบตัวละคร/ผีมีกระดูก, อาคารและพร็อพเมือง |
| **Poly Pizza** — https://poly.pizza | ค้นหาตรง: `flashlight`, `cardboard boxes`, `soda`, `bottle`, `food` | `.glb`, `.fbx`, `.obj` | โหลดชิ้นเดี่ยว low-poly ฟรีทันทีโดยไม่ต้องล็อกอิน |
| **Poly Haven** — https://polyhaven.com/models | พร็อพเครื่องใช้ & วัสดุพื้นผิว PBR | `.blend`, `.fbx`, `.gltf` | นำมาลดขนาด Texture เหลือ `256×256`–`512×512` เพื่อคุมสไตล์ PSX |

---

### 2.3 โมเดลเฉพาะทางไทย / เอเชีย & งานแอนิเมชัน R6

| แหล่งค้นหา | คำค้น / ผู้สร้างแนะนำ | การใช้งานร่วมกับ Moon Mart |
| :--- | :--- | :--- |
| **Sketchfab** — https://sketchfab.com *(เปิดฟิลเตอร์ Downloadable + CC0 / CC-BY)* | • ศาลพระภูมิ: `"Old Spirit House"` (`pipatha`) / `"San Phra Phum"`<br>• ตู้แช่ร้าน: `"Store Refrigerator (low-poly) Prop Cooler"` (`derfmode`)<br>• บะหมี่ & ข้าวกล่อง: `"Cup Noodles"` (`ZaneMago`), `"Low-Poly Blank Cup Noodle"`, `"Japanese Bento Box"`<br>• เสาไฟสายพัน: `"Asian street pole"`, `"utility pole tangled wires"` | กดเช็กสิทธิ์ **CC0** หรือ **CC-BY** เสมอก่อนดาวน์โหลด; หากใช้ชิ้น CC-BY ให้ใส่เครดิตผู้สร้างในหน้า Credits เกม |
| **Mixamo** — https://www.mixamo.com | ใช้คู่กับหุ่น [Blender R6.blend](../model/Blender%20R6.blend) หรือตัวละครใน `model/people/` | Auto-rig & ดาวน์โหลดท่าเดิน/วิ่ง/ตกใจฟรี แล้ว Export กลับ Roblox (`1 Stud = 0.28 m`) |

---

## 3. เช็กลิสต์นำเข้า (Workflow สั้นสำหรับ Moon Mart)

1. **ฝั่ง Roblox Studio**: โหลด/วางเข้าโฟลเดอร์พัก (`AssetStaging` หรือ `Temp`) → ลบ `Script` / `LocalScript` / `ModuleScript` / `Sound` / `GUI` ที่ไม่ได้เขียนเอง → เช็กขนาดเทียบตัวละคร R6 (`~5.5 Studs`) → ติด Tag / Attribute / Attachment ตาม [04-MODEL-AND-ASSET-PLAN.md](04-MODEL-AND-ASSET-PLAN.md) → ย้ายเข้าเกมหรือ `ServerStorage.AssetTemplates`
2. **ฝั่ง Blender → Studio**: ตั้งหน่วย Metric **`1 Stud = 0.28 m`**, หันหน้าโมเดลไปทาง **`-Y`**, ตั้ง Pivot ที่ฐานล่างศูนย์กลาง (`Z = 0`), Export FBX (`Forward: -Z`, `Up: Y`, Apply Transform) → นำเข้า Studio แล้วตรวจความพร้อมด้วย Playtest (`[AssetValidator] Store map validated OK`)
