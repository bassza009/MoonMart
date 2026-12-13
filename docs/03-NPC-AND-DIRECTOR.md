# 03 — ระบบ NPC 4 กลุ่ม, AI Director & Tutorial Timeline

---

## 1. 4 กลุ่ม NPC และ State Machine (`NpcDirectorService`)

ระบบแบ่ง Entity ออกเป็น 4 ประเภทชัดเจน เพื่อให้ทีมออกแบบโมเดลและทีมเขียนเอนจินใช้สัญญาเดียวกัน:

| Archetype | Rig มาตรฐาน | ลักษณะพฤติกรรมหลัก | ตัวอย่างเบื้องต้นใน `NpcsConfig` |
| :--- | :--- | :--- | :--- |
| **`NormalPerson`** | **R6 Classic** | ลูกค้าทั่วไป 6 บุคลิก เข้าประตูหน้า เดินหยิบของ ต่อคิวเคาน์เตอร์ จ่ายเงินแล้วเดินออก | `Normal_OfficeWorker`, `Normal_CollegeStudent`, `Normal_TaxiDriver`, `Normal_NightTeen`, `Normal_Auntie`, `Normal_DeliveryRider` |
| **`SpecialPerson`** | **R6 Classic** | บุคคลสำคัญ 4 บทบาทตามกฎ ไม่ใช่ผี ต้องแยกให้ออกและรับมือตามเงื่อนไขเฉพาะ | `Special_EveningClerk` (Tutorial), `Special_Inspector`, `Special_DeliveryDriver` (`2-1-2`), `Special_PatrolOfficer` |
| **`NormalGhost`** | **R6 Classic** | ผี 4 แบบที่ปลอมเป็นคนหรือก่อกวนงานร้าน มีพิรุธ 1–2 ช่องทาง ต้องจับผิดแล้วปฏิเสธ/แก้ตามกฎ | `Ghost_MimicCustomer`, `Ghost_UnblinkingStare`, `Ghost_StockroomStalker`, `Ghost_BackdoorKnocker` |
| **`SpecialGhost`** | **Custom Rig** | ผีพิเศษ 4 ตนประจำจุดสำคัญ มี Mechanic เฉพาะตัวและไล่ล่าได้เมื่อเกิด Breach | `SpecialGhost_LensPhantom`, `SpecialGhost_FreezerWraith`, `SpecialGhost_AnomalousCorpse`, `SpecialGhost_FormerManager` |

### AI Lifecycle ของ NPC

```mermaid
stateDiagram-v2
    [*] --> Spawning
    Spawning --> Approaching : "สุ่มจาก NpcsConfig + แนบ Tell"
    Approaching --> Acting : "ถึงคิวเคาน์เตอร์ / ชั้นวาง / ประตูหลัง / กล้อง"
    Acting --> ResolvedLeave : "ผู้เล่นรับมือถูกกฎ (รับ/ปฏิเสธ/ปิดไฟ/ซ่อน)"
    Acting --> BreachChase : "ผู้เล่นฝ่าฝืนกฎที่เกี่ยวกับ NPC ตัวนั้น"
    BreachChase --> Jumpscare : "จับตัวได้ / หมดเวลา Counterplay"
    Jumpscare --> ResolvedLeave : "หลังส่ง Strike / ฆ่าเป้าหมาย"
    ResolvedLeave --> [*]
```

---

## 2. ระบบจับพิรุธหลายช่องทาง (Multi-Channel Tell System)

เมื่อ NPC เกิดขึ้น (`NpcDirectorService`), Server จะกำหนด `ActiveTellChannel` และส่ง Metadata ไปให้ Client แสดงผล โดยแบ่งออกเป็น 4 ช่องทาง:

1. **Visual / Rig / Animation Tell (ตาเปล่า)**:
   - คอเอียงผิดธรรมชาติ, ไม่มีเงา (ปลด `CastShadow`), แอนิเมชันกระตุก (`TwitchTell`), ยืนหันหลังให้เคาน์เตอร์
2. **CCTV-vs-Naked-Eye Discrepancy (ทีเด็ดของเกม)**:
   - ใช้ Attribute `IsHiddenInNakedEye` / `IsHiddenInCctv` หรือ Variant Mesh ที่ `CctvSpectatorController` ควบคุมการมองเห็น **Local ฝั่ง Client**:
     - โหมดปกติ (ตาเปล่า): เห็นเป็นลูกค้าธรรมดายืนหน้าเคาน์เตอร์
     - โหมดกล้อง CCTV (ทั้งผู้เล่นที่โต๊ะ CCTV และเพื่อนที่ตายแล้วดูกล้องอยู่): มองเห็นร่างจริง, หน้าผี, หรือข้อความเตือนบนตัว NPC ชัดเจน! -> บังคับให้ทีมสื่อสารกันด้วย Voice Chat หรือ Quick-Ping
3. **Dialogue & Item Tell (บทสนทนา & สินค้า)**:
   - บทสนทนาที่พูดประโยคแปลก/ผิดยุคสมัย หรือหยิบสินค้าต้องห้าม/บาร์โค้ดสีแดงมาวางหน้าแคชเชียร์
4. **Environment & Audio Tell (สภาพแวดล้อม & เสียง)**:
   - ไฟเหนือหัวกระพริบเมื่อเดินผ่าน, เสียงหัวใจ/เสียงซ่าวิทยุเข้าใกล้, ตู้แช่เปิดเองพร้อมไอน้ำ, จังหวะเคาะประตูหลัง

---

## 3. AI Random Event Director & Conflict Matrix (`EventDirectorService`)

หลังจบ Tutorial กะปกติจะเปิดใช้ **AI Director** เต็มรูปแบบตลอด 00:00 – 06:00 โดยคุมทั้ง **ความเข้มข้นรายชั่วโมง**, **ไม่ให้สุ่มซ้อนจนผู้เล่นตายฟรี (Conflict Matrix)** และ **ปรับสมดุลตามจำนวนคน 1–4 คน**

### 3.1 กราฟความเข้มข้นตามชั่วโมง

| ชั่วโมง | อารมณ์ของกะ (Pacing) | Cooldown อีเวนต์ | โอกาส Special NPC / Ghost |
| :---: | :--- | :---: | :--- |
| **00:00** | ตั้งตัวและทำงานร้านแรก ๆ มีลูกค้าปกติเป็นหลัก | ยาว (~40 วิ) | ต่ำมาก (เน้นสอนจังหวะ + Tell ง่าย) |
| **01:00** | เริ่มมีเหตุแปลกประหลาด: ตู้แช่เปิด, โทรศัพท์, คนส่งของ | ปานกลาง (~32 วิ) | ปานกลาง (`SpecialPerson`, `NormalGhost`) |
| **02:00** | เริ่มปะทะกฎกลางคืน: ไฟดับ, ไมโครเวฟเพี้ยน, ผีปลอมตัวถี่ขึ้น | ปานกลาง (~26 วิ) | สูงขึ้น (`NormalGhost` + `Microwave` + `Phone`) |
| **03:00** | **Witching Hour**: ขยะ/ศพแปลกปลอม, กฎห้องสต็อกมืด | สั้น (~20 วิ) | สูง (`AnomalousTrashDrop`, `SpecialGhost`) |
| **04:00** | แรงกดดันสูงสุดของร้าน: ผีพิเศษ CCTV และอีเวนต์ซ้อนเชิงกลยุทธ์ | สั้น (~18 วิ) | สูงมาก |
| **05:00** | **Last Hour Climax**: กฎข้อ 13 ทำงาน, ลวงให้เดินออกนอกร้าน | เร่งสูงสุด (~15 วิ) | สูงสุดก่อนรุ่งสาง 06:00 |

### 3.2 Conflict Matrix (กันอีเวนต์ขัดแย้งตายฟรี)

AI Director จะ **ไม่อนุญาต** ให้สุ่ม Event ที่มี Conflict กันพร้อมกัน (ยกเว้นบางกรณีในโหมด `Nightmare` ที่ระบุ `AllowConflictInNightmare = true`):

| Event A | ห้ามซ้อนกับ Event B | เหตุผลป้องกันตายฟรี |
| :--- | :--- | :--- |
| `PowerOutage` (ไฟดับทั้งร้าน) | `CctvMandatoryPhantom` (บังคับเปิดจอกล้อง) | เมื่อไฟดับ จอ CCTV ใช้งานไม่ได้ จะบังคับให้ผู้เล่นดูกล้องไม่ยุติธรรม |
| `BackdoorDelivery` (คนมาส่งของหลังร้าน) | `AnomalousTrashDrop` (ต้องทิ้งศพ/ขยะหลังร้านด่วน) | ป้องกันบังคับเปิดประตูหลังชนกับเหตุการณ์ล่อให้ถูกบุกพร้อมกัน |
| `SpecialGhostIncursion` (ผีพิเศษบุก) | `SpecialGhostIncursion` ตัวที่ 2 | ป้องกันบอส 2 ตัวปิดทางหนีและที่ซ่อนพร้อมกันทั้งร้าน |
| `PhoneCallWarning` (สายเรียกเข้า) | `RadioStaticBroadcast` (วิทยุแทรก) | ป้องกันเสียงซ้อนกันจนผู้เล่นฟังจังหวะจริงไม่ออก |

### 3.3 Scaling ตามจำนวนผู้เล่น (`PartySize: 1..4`)

| จำนวนผู้เล่น (`PartySize`) | อัตราเกิดลูกค้า & งานร้าน | เพดานอีเวนต์พร้อมกัน | ระยะเวลาเตือน/ตอบสนองกฎ |
| :---: | :---: | :---: | :--- |
| **1 คน (Solo)** | `0.65x` | สูงสุด 1 อีเวนต์ใหญ่ (+1 งานย่อย) | **ใจดีขึ้น +25%** (ให้เวลาวิ่งไปซ่อน/เช็กกล้อง) |
| **2 คน** | `0.85x` | สูงสุด 2 อีเวนต์ | มาตรฐาน `1.0x` |
| **3 คน** | `1.05x` | สูงสุด 2 อีเวนต์ + 1 งานย่อย | มาตรฐาน `0.95x` |
| **4 คน (Full Squad)** | `1.30x` | สูงสุด 3 อีเวนต์ | ตึงขึ้น `0.85x` (บังคับแบ่งงานคุมหน้าร้าน-หลังร้าน-กล้อง) |

---

## 4. ไทม์ไลน์ Strict Forced Solo Tutorial + Cutscene (`TutorialService`)

เมื่อผู้เล่นใหม่เข้า **Lobby Place** และ `Profile.HasCompletedTutorial == false`:
1. ระบบส่งเข้า **Shift Place (`mode = "tutorial"`)** ทันที (ไม่สามารถข้ามหรือสร้างห้องเล่นกับเพื่อนได้จนกว่าจะจบ)
2. **Stage 1 — Shift Handover Cutscene (~30 วิ)**:
   - กล้องเคลื่อนจากป้ายหน้าร้าน Moon Mart เข้ามาเคาน์เตอร์ผ่าน `CutsceneCameraPoint`
   - พนักงานกะเย็นส่งมอบกุญแจและชี้ไปที่ **ป้าย 13 กฎ** พร้อมประโยคเตือนทิ้งท้ายก่อนเดินออกจากร้าน (ใช้ซับไตเติล `i18n`)
3. **Stage 2 — Guided Store Duties (~60 วิ)**:
   - ผู้เล่นหยิบ **สมุดกฎ** + **ไฟฉาย** -> คิดเงินลูกค้าคนธรรมดา 1 คน + ลองอุ่นอาหารในไมโครเวฟ
4. **Stage 3 — Guided Rule & CCTV Tell (~60 วิ)**:
   - เจอถุงขยะเปื้อนเลือดตกและฝึกนำไปทิ้งใน **ถังขยะใหญ่หลังร้าน (`DisposalDumpster`) พร้อมปิดล็อกฝา** + ฝึกส่อง **กล้อง CCTV** เพื่อจับพิรุธของ `Ghost_MimicCustomer` ที่ตาเปล่าดูเหมือนคน แล้วกดปุ่มปฏิเสธอย่างถูกต้อง (ดูสคริปต์เต็มใน [05-RULES-SCRIPT-AND-DIALOGUES.md](05-RULES-SCRIPT-AND-DIALOGUES.md))
5. **Stage 4 — Tutorial Completion (~15 วิ)**:
   - สัญญาณแจ้งว่าผ่านการฝึกงาน -> `ProfileStoreService.MarkTutorialCompleted(player)` -> ส่งตัวกลับ **Lobby Place** เพื่อปลดล็อกระบบห้อง Co-op 1–4 คน, ร้านค้า และ Codex (สามารถกด "เล่น Tutorial ซ้ำ" จาก Lobby ได้ทุกเมื่อ)
