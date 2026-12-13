# Moon Mart — Master Plan (แผนแม่บทระบบทั้งหมด)

> **วิสัยทัศน์**: เกมแนว **Night Shift Horror + The Rules** บน Roblox ฉากร้านสะดวกซื้อไทยกะดึก (**00:00 – 06:00**) ที่ผู้เล่น 1–4 คนต้องช่วยกันทำงานร้าน 7 ระบบ จับพิรุธ NPC ทั้ง 4 กลุ่ม (คน / คนพิเศษ / ผี / ผีพิเศษ) และปฏิบัติตาม **13 กฎ** ท่ามกลาง Random Event หลังจบ Tutorial บังคับเดี่ยว โดยมีสัญญาเชื่อมต่อโมเดลแยก (`Tag`/`Attribute`/`Attachment`) เพื่อให้ปั้นโมเดลร้าน/คน/ผีแยกแล้วนำมาเสียบได้ทันทีโดยไม่ต้องแก้โค้ด

---

## 1. สรุปการตัดสินใจสถาปัตยกรรมและเกมดีไซน์ (16 ข้อที่ล็อกแล้ว)

| หัวข้อ | การตัดสินใจที่ล็อกแล้ว | เหตุผลหลัก |
| :--- | :--- | :--- |
| **1. Dev Workflow** | **Rojo + Rokit** ซิงก์โค้ด Luau จาก `E:\MoonMart` เข้า Studio | แยกโค้ด (`src/`) ออกจากโมเดล (`model/`), ใช้ Git คุมเวอร์ชันได้เต็มที่ |
| **2. Server & Place** | **Multi-Place**: Lobby Place (12 คน) + Shift Place (1–4 คน `ReserveServer`) + Dev Solo Test Fallback | แยก Lighting/เสียง/AI ผีขาดต่อห้อง 100% และกดเทสกะดึกเดี่ยวใน Studio ได้ทันที |
| **3. Luau Stack** | **Pure Typed Luau (`--!strict`)** + Custom `Bootstrapper` (`Init` -> `Start`) + Wally (`Signal`, `Trove`, `ProfileStore`) | มาตรฐาน Roblox ปัจจุบัน ไม่มี Overhead หรือเฟรมเวิร์กที่เลิกพัฒนา |
| **4. 3-Strike System** | **Hybrid**: นับ Strike แยกคนละ 3 ครั้ง (ตายแล้วเป็น **CCTV Support Role**) + กฎวิกฤตบางข้อกระทบทั้งร้าน | กันคนเดียวทำทีมพังทั้งห้อง คนตายยังมีบทบาทส่องกล้องช่วยเพื่อนเตือนภัย |
| **5. Shift Loop & Pacing** | **Single-Shift Replayable** (`00:00`–`06:00` ≈ 12–15 นาทีจริง, ~135 วิ/ชม.) + Difficulty (`Normal`, `Nightmare`, `Endless`) | จบรอบพอดีกับพฤติกรรมผู้เล่น Roblox และไต่ความกดดันทุกชั่วโมง |
| **6. Tutorial & Cutscene** | **Strict Forced Solo Tutorial**: เข้าครั้งแรกบังคับเล่น Tutorial + Cutscene เดี่ยวให้จบก่อนปลดล็อก Lobby | คุมอารมณ์ Cutscene ส่งกะ สอนกฎและงานร้านครบ โดยไม่ค้างคิวห้อง Co-op |
| **7. Store Duties (7 ระบบ)** | แคชเชียร์, ความปลอดภัย/ไฟฟ้า, เติมของ/สต็อก, ทำความสะอาด/ตู้แช่, ไมโครเวฟ/เครื่องดื่ม, รับของหลังร้าน, **ทิ้งขยะ/ศพ/สิ่งแปลกปลอม** | สร้างจุดปะทะกับ 13 กฎครบทุกโซนร้านทั้งโซนสว่างและโซนมืดหลังร้าน |
| **8. 13-Rule Engine** | **Fixed 13 Core Rules** (อ่านจากบอร์ด/สมุดกฎได้ตั้งแต่ต้น) + Engine แยก 3 ประเภท + โหมด `Nightmare` บิด/แทรกกฎปลอม | คงแก่นความหลอนแนว *The Rules* และรองรับการเพิ่มความพลิกแพลง |
| **9. NPC 4 กลุ่ม & Counterplay** | `NormalPerson`, `SpecialPerson`, `NormalGhost`, `SpecialGhost` + **Multi-Channel Tell** (ตาเปล่า/CCTV/บทสนทนา/สินค้า/เสียง) + Rule Counterplay | เชื่อมงานร้าน กล้อง CCTV และการตัดสินใจตามกฎเข้าด้วยกัน |
| **10. Random Event Director** | **AI Director** หลัง Tutorial + กราฟความเข้มข้น 00:00–06:00 + **Conflict Matrix** (กันอีเวนต์ขัดแย้งตายฟรี) + Scaling 1–4 คน | เกมยุติธรรมทั้ง Solo 1 คน และ Co-op 4 คน |
| **11. Camera & State** | **First-Person Lock** + Stamina/Crouch/Hide + Inventory + Spatial Voice + Quick-Ping (อาการหลอนผูกกับ Strike 1–2 แทน Sanity) | เช็กทิศสายตา ("ห้ามสบตา/ห้ามหันหลัง") แม่นยำและโฟกัสกับ 13 กฎเต็มที่ |
| **12. Persistence & Lobby** | **Full Retention Loop** (`ProfileStore`): Tutorial Gate, Moon Coins, Shop, Codex, Multiple Endings + Badges | ให้ Lobby 12 คนมีเป้าหมายเล่นซ้ำระยะยาว |
| **13. Platform & Input** | **PC + Mobile** ตั้งแต่วันแรก (`InputActions` Abstraction + `ProximityPrompt` + Touch HUD) | รองรับฐานผู้เล่นมือถือของ Roblox โดยไม่ต้องรื้อ UI ทีหลัง |
| **14. Localization** | **2 ภาษา (`th` / `en`)** ผ่านตาราง Key กลาง `src/shared/i18n/` + Auto-detect & Settings toggle | สนับสนุนทั้งกลุ่มผู้เล่นไทยและ Global |
| **15. Rig & Asset Contract** | **Greybox Test Store** (12 โซน + `EmployeeRoom`, ลานจอดรถ 5 ช่อง + ทางสามแพร่ง, สไตล์ Retro-Dark PSX) + **R6** (คน 10 + ผี 4) + **Custom Rig** (ผีพิเศษ 4) | เทสเกมได้ก่อนปั้นโมเดลจริง และสลับโมเดล .blend ทั้ง 68 ชิ้นได้โดยไม่แก้โค้ด |
| **16. Deliverable** | เอกสาร Master Plan + ลงลึกครบ **8 ฉบับ** (`docs/00..07`), ไฟล์ `.blend` เปล่า **68 ชิ้น** (`model/`), Rojo/Rokit/Wally & Typed Luau (`src/`) | พร้อมซิงก์และเริ่มปั้นโมเดล + พัฒนา Phase 0 ได้ทันที |

---

## 2. สถาปัตยกรรมภาพรวม Multi-Place

```mermaid
flowchart LR
    P["ผู้เล่นเข้าเกม (Start Place)"] --> L["Lobby Place (สูงสุด 12 คน)"]
    L -->|"Profile.HasCompletedTutorial == false"| TS["Shift Place: Solo Tutorial (Reserved 1p)"]
    TS -->|"จบ Cutscene + งานสอน + อัปเดต Profile"| L
    L -->|"สร้าง/เข้าห้อง 1-4 คน + กด Start"| MS["Shift Place: Active Shift (Reserved 1-4p)"]
    MS -->|"06:00 รอดชีวิต / ตายหมด / Secret Ending"| L
    L <-->|"อ่าน/เซฟข้อมูล"| DB[("ProfileStore DataStore")]
    TS <-->|"บันทึกผ่าน Tutorial"| DB
    MS <-->|"บันทึก Moon Coins, Codex, Endings"| DB
    DEV["Roblox Studio Playtest"] -->|"ไม่มี TeleportData -> Mock Dev Solo Payload"| MS
```

---

## 3. โครงสร้างโฟลเดอร์โปรเจกต์

```text
E:\MoonMart\
├── docs/
│   ├── 00-MASTER-PLAN.md               # แผนแม่บทฉบับนี้ (Roadmap & Overview)
│   ├── 01-ARCHITECTURE.md              # Multi-Place, Bootstrapper, Network, ProfileStore, Input, i18n
│   ├── 02-GAMEPLAY-AND-RULES.md        # Shift Loop, 7 งานร้าน, 13 กฎ, Hybrid 3 Strikes, Endings
│   ├── 03-NPC-AND-DIRECTOR.md          # 4 กลุ่ม NPC (18 ตัว), Multi-Channel Tells, AI Director, Tutorial
│   ├── 04-MODEL-AND-ASSET-PLAN.md      # 12 โซนร้าน, สเปก R6/Custom Rig, Tag/Attribute/Attachment, Greybox
│   ├── 05-RULES-SCRIPT-AND-DIALOGUES.md# รายละเอียด 13 กฎเต็ม, บท Cutscene, บทสนทนา NPC 18 ตัว, Endings
│   ├── 06-UI-AUDIO-AND-BALANCING.md    # ผัง UI PC+Mobile, รายการเสียง SFX และตัวเลขบาลานซ์
│   └── 07-BLENDER-ASSET-MANIFEST.md    # สเปก 1:1 ของไฟล์ .blend เปล่าครบทั้ง 68 ชิ้น
├── model/                              # ไฟล์ .blend เปล่า 68 ชิ้น แยก 9 โฟลเดอร์ย่อย
│   ├── README.md
│   ├── store/{building,props}/
│   ├── people/{normal,special}/
│   ├── ghosts/{normal,special}/
│   └── items/{tools,products,anomalies}/
└── src/
    ├── shared/                    # ReplicatedStorage.Shared (Types, Constants, Config, i18n, Input, Remotes)
    ├── shared_server/             # ServerScriptService.SharedServer (ProfileStore, AssetValidator, TeleportUtil)
    ├── lobby/                     # Lobby Place (Server Services & Client Controllers)
    └── shift/                     # Shift Place (Server Services & Client Controllers)
```

---

## 4. แผนการพัฒนาทีละเฟส (Phased Roadmap: Phase 0 – Phase 6)

### Phase 0: Toolchain & Greybox Foundation
- **เป้าหมาย**: ตั้งค่า Studio + Rojo + Wally ให้พร้อมรันและสร้างฉาก Greybox ขั้นต่ำ
- **งานหลัก**:
  - ติดตั้ง Roblox Studio, Rokit (`rokit install`), Wally (`wally install`) และเชื่อม Rojo Plugin
  - ตั้ง Avatar Type = `R6` และเปิด API Services ทั้ง Lobby Place และ Shift Place
  - สร้าง Greybox ร้าน Moon Mart ตาม Checklist ใน [04-MODEL-AND-ASSET-PLAN.md](04-MODEL-AND-ASSET-PLAN.md)
- **Exit Criteria / Playtest Gate**: กด Play ใน Shift Place (Dev Solo Test) แล้ว `[AssetValidator]` รายงานผ่านทั้งหมด (0 missing required tags) และตัวละคร R6 เดินในร้านได้

### Phase 1: Core Shift Loop & First-Person Controller
- **เป้าหมาย**: เล่นกะ 00:00–06:00 แบบครบวงจรพื้นฐานได้ทั้ง PC และ Mobile
- **งานหลัก**:
  - Implement `ShiftStateService` (นาฬิกา 00:00–06:00), `CameraAndMovementController` (First-Person Lock + Stamina + Crouch/Hide), `InputController` (PC + Mobile Touch HUD)
  - Implement `InventoryService` + `StoreDutyService` ครบทั้ง 7 งานร้านบน Greybox
  - ตรวจสอบการสลับภาษา `th`/`en` ผ่าน `i18n`
- **Exit Criteria / Playtest Gate**: ทดสอบทำงานร้านทั้ง 7 ระบบตั้งแต่ 00:00 จนถึง 06:00 จบรอบได้ทั้งบน Emulator มือถือและ PC

### Phase 2: 13-Rule Engine & Hybrid 3-Strike System
- **เป้าหมาย**: กฎทั้ง 13 ข้อทำงานจริงและระบบลงโทษ 3 Strike สมบูรณ์
- **งานหลัก**:
  - Implement `RuleEngineService` (`Passive`, `EventTriggered`, `EntitySpecific`) + ตรวจสอบ `LookAtReport` (ห้ามสบตา/หันหลัง) แบบ Server-Authoritative
  - Implement `StrikeService` (Strike 1–2 อาการหลอนเสียง/ภาพ, Strike 3 Jumpscare + สลับเข้าโหมด **Dead CCTV Support** ดูกล้อง & Quick-Ping) และ `StoreWideBreach`
  - Implement `RulebookUIController` (สมุดกฎ + โน้ตบิดใน Nightmare)
- **Exit Criteria / Playtest Gate**: ทดสอบทำผิดกฎ 13 ข้อให้เกิด Strike 1 -> 2 -> 3, ตัวละครตายแล้วส่อง CCTV + Ping บอกเพื่อนที่รอดได้ และทีมตายครบทุกคนเข้าสู่ Bad Ending

### Phase 3: NPC 4 กลุ่ม, Multi-Channel Tells & AI Director
- **เป้าหมาย**: ร้านมีชีวิตและความสยองจาก NPC และ Random Event แบบคุมความยุติธรรม
- **งานหลัก**:
  - Implement `NpcDirectorService` สำหรับ 4 กลุ่ม (`NormalPerson`, `SpecialPerson`, `NormalGhost`, `SpecialGhost`) + Pathfinding + Chase State
  - Implement **CCTV-vs-Naked-Eye Discrepancy Tells** ฝั่ง Client และ Visual/Dialogue/Item/Audio Tells
  - Implement `EventDirectorService` (กราฟความเข้มข้นตามชั่วโมง, `ConflictMatrix`, 1–4 Player Scaling)
- **Exit Criteria / Playtest Gate**: เล่น Co-op 1 คน และ 4 คน ผ่านตั้งแต่ 00:00–06:00 โดยไม่เกิดอีเวนต์ขัดแย้งที่ทำให้ตายฟรี และพิรุธบนกล้อง CCTV ตรงกับเงื่อนไขกฎ

### Phase 4: Strict Solo Tutorial, Cutscene & Lobby Hub
- **เป้าหมาย**: เชื่อมประสบการณ์ผู้เล่นตั้งแต่เข้าเกมครั้งแรกจนจบรอบซ้ำได้จริง
- **งานหลัก**:
  - Implement `TutorialGateService` ใน Lobby + `TutorialService` & `CutsceneController` ใน Shift Place (ส่งมอบกะ + เดโม + บันทึก `HasCompletedTutorial`)
  - Implement `RoomMatchmakingService` (ล็อบบี้ 12 คน, ห้อง 1–4 คน, เลือกระดับความยาก)
  - Implement `ProfileStoreService`, `ShopCodexService`, `EndingService` (Moon Coins, Shop, Codex, 4 Endings + Badges)
- **Exit Criteria / Playtest Gate**: บัญชีใหม่เข้า Lobby -> ถูกส่งเข้า Solo Tutorial อัตโนมัติ -> เล่นจบ Cutscene + งานสอน -> กลับ Lobby ปลดล็อกสร้างห้อง 1–4 คนได้

### Phase 5: 3D Asset Swap & Audio/VFX Polish
- **เป้าหมาย**: นำโมเดลจริงจาก `model/` (ร้าน, คน, ผี R6/Custom, ไอเทม) มาเสียบแทน Greybox
- **งานหลัก**:
  - นำเข้าโมเดลจาก `model/` เข้า Studio, ติด Tag/Attribute/Attachment ตามสัญญาในเอกสาร 04
  - ใส่ Lighting โซนร้าน, Animation Tracks และ Sound Effects/Spatial Voice
- **Exit Criteria / Playtest Gate**: `[AssetValidator]` ผ่าน 100% บนโมเดลจริงโดยไม่ต้องแก้สคริปต์ระบบหลัก, Frame rate ลื่นไหลบนมือถือ

### Phase 6: Balancing, QA & Anti-Exploit Audit
- **เป้าหมาย**: ปรับบาลานซ์เวลา, ความถี่ผี, ตรวจช่องโหว่ Exploit และเตรียม Launch
- **งานหลัก**:
  - ตรวจสอบ Sanity Check ของ RemoteEvent ทุกตัว, ทดสอบ Multi-Player Latency, ปรับจูนรางวัล Moon Coins และความยาก `Nightmare` / `Endless`
- **Exit Criteria / Playtest Gate**: ผ่านการทดสอบ Playtest เต็มรูปแบบทั้ง 1 คน และ 4 คน บน PC และ Mobile โดยไม่มี Error ใน Server/Client Console
