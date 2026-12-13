# 06 — แผนผัง UI (PC & Mobile), รายการเสียง SFX & ตารางตัวเลขบาลานซ์

---

## 1. ผัง UI หลักทั้ง PC และ Mobile (`StarterGui` / Controllers)

### 1.1 HUD ระหว่างยังมีชีวิต (First-Person Lock — ต้องโปร่งตา ไม่บังสายตาจับพิรุธ)

```text
+-----------------------------------------------------------------------+
| [02:41 AM]                    [Strike: ● ○ ○ (1/3)]       [Book] [Ping]|
|                                                                       |
|                         (จุดเล็งกึ่งกลางหน้าจอ)                         |
|                    [E / Tap] สแกน / ตรวจลูกค้า                        |
|                                                                       |
|  [POS จิ๋วมุมล่างขวา - เฉพาะตอนยืนหลังเคาน์เตอร์]                        |
|  รายการที่สแกน: 1/2  |  [ รับบริการ (Accept) ]  [ ปฏิเสธ (Refuse) ]     |
|                                                                       |
| [Stamina ████████░░]                     [Crouch] [Sprint] [Flash]    |
+-----------------------------------------------------------------------+
```

- **POS แบบ Diegetic + Non-Blocking**: ปุ่ม Accept / Refuse แสดงเป็นแถบเล็กมุมล่างขวา เพื่อไม่บังหน้าลูกค้าหรือตัวละครที่กำลังเดินเข้าประตูหลัง/หน้า
- **Pocket Rulebook Overlay (`R` / Tab)**: เปิดกางเป็น 2 หน้า (ซ้าย: กฎข้อ 1–7, ขวา: กฎข้อ 8–13) — ในโหมด **`Nightmare`** จะมีกระดาษโน้ตสีแดงแปะข้อความบิดเบี้ยว/รอยขีดฆ่าทับให้เห็นชัดเจน

### 1.2 ตารางปุ่ม Mobile Touch HUD (อิง `src/shared/Input/InputActions.luau`)

| Action ID | PC Key | Mobile Slot | แสดงตอนมีชีวิต | แสดงตอนดู CCTV |
| :--- | :---: | :--- | :---: | :---: |
| `Interact` | `E` | `ProximityPrompt` อัตโนมัติ | ใช่ | ไม่ |
| `Sprint` | `LeftShift` | `RightBottom1` (กดค้าง) | ใช่ | ไม่ |
| `Crouch` | `C` / `LCtrl` | `RightBottom2` (Toggle) | ใช่ | ไม่ |
| `Flashlight` | `F` | `RightMid1` | ใช่ | ไม่ |
| `DropItem` | `G` | `RightMid2` (โผล่เฉพาะตอนแบกของหนัก) | ใช่ | ไม่ |
| `Rulebook` | `R` / `Tab` | `TopRight1` | ใช่ | ใช่ |
| `QuickPing` | `Q` | `TopRight2` | ใช่ | ใช่ |
| `CctvPrev` | `A` / `Left` | `CctvLeft` | ไม่ | ใช่ |
| `CctvNext` | `D` / `Right` | `CctvRight` | ไม่ | ใช่ |
| `CctvExit` | `X` / `Esc` | `CctvBottom` (ซ่อนถ้าเป็น `DeadCctvSpectator`) | ไม่ | ใช่ |

### 1.3 HUD โหมดผู้เฝ้ากล้อง CCTV (Live Terminal & Dead Spectator)
- เอฟเฟกต์กรอบจอมอนิเตอร์ CRT + Timestamp สีเขียว/ขาว (`CAM_01 - COUNTER`, `CAM_02 - AISLES`, `CAM_03 - STOCKROOM`, `CAM_04 - BACKDOOR`, `CAM_05 - OUTSIDE`)
- ผู้เล่นที่ตายแล้ว (`DeadCctvSpectator`) จะมีแบนเนอร์ `"ui.cctv_spectator_banner"` ด้านบน + แผง Quick-Ping ด่วน 5 ปุ่ม (`ghost_counter`, `freezer_alert`, `backdoor_danger`, `breaker_help`, `rule_violation`)

---

## 2. รายการเสียงและระบบ Audio (`AtmosphereAudioController`)

| หมวดเสียง | ชื่อ Asset เสียง (เสนอ) | การทำงาน / Trigger |
| :--- | :--- | :--- |
| **Ambience ฐาน** | `amb_fluorescent_hum`, `amb_freezer_drone`, `amb_night_cicadas_street` | เปิดวน Spatial รอบเพดาน/ตู้แช่/หน้าร้าน ดับสนิททันทีเมื่อเกิด `PowerOutage` |
| **งานร้าน 7 ระบบ** | `sfx_door_chime_711`, `sfx_pos_beep`, `sfx_pos_error_buzz`, `sfx_microwave_hum`, `sfx_microwave_ding`, `sfx_freezer_creak`, `sfx_dumpster_metal_slam`, `sfx_mop_wipe` | เล่นแบบ 3D Spatial บนชิ้นส่วน `StoreProps` เพื่อให้เพื่อนได้ยินและรับรู้สถานการณ์ในร้าน |
| **สัญญาณอันตราย** | `sfx_knock_delivery_212` (`2-1-2`), `sfx_knock_ghost_frantic`, `sfx_phone_ring_normal`, `sfx_phone_ring_static`, `sfx_radio_whisper`, `sfx_stockroom_name_call` | เสียงแยกแยะกฎข้อ 6, 8, 11 (ต้องฟังชัดทั้งหูฟังและลำโพงมือถือ) |
| **Strike Horror** | `sfx_heartbeat_low` (Strike 1), `sfx_heartbeat_fast` + `sfx_tinnitus_ring` (Strike 2), `sfx_jumpscare_stinger` (Strike 3) | เล่น Local เฉพาะตัวผู้เล่นตามระดับ `Strikes (0..3)` |
| **UI & Ping** | `sfx_page_flip_rulebook`, `sfx_quick_ping_chime`, `sfx_cctv_static_switch` | Feedback ทันทีเมื่อเปิดสมุด, สลับกล้อง, หรือเพื่อนส่ง Ping |

---

## 3. ตารางตัวเลขบาลานซ์เกมเพลย์ & เศรษฐกิจ (Game Balancing Sheet)

### 3.1 การเคลื่อนที่, Stamina และน้ำหนักสิ่งของ

| พารามิเตอร์ | ค่าฐาน | หมายเหตุ |
| :--- | :---: | :--- |
| **Walk Speed (ปกติ)** | `12` Studs/s | ค่าสมดุลสำหรับร้าน ~55×75 Studs |
| **Sprint Speed** | `18` Studs/s | กิน Stamina `22 / วินาที` (ฟื้นฟู `14 / วินาที` เมื่อหยุดวิ่ง) |
| **Crouch Speed** | `7` Studs/s | ลดระดับกล้องลงและลดระยะการตรวจจับของผี |
| **Carry `tool_stock_crate`** | `8.5` Studs/s | ห้าม Sprint ขณะแบกลังสต็อก |
| **Carry `item_body_bag_anomalous`** | `7.2` Studs/s (`0.6x`) | ห้าม Sprint, หากวางทิ้งลงพื้นนานเกิน **15 วินาที** (`BodyBagDropAwakenSeconds`) `sghost_anomalous_corpse` จะตื่น! |

### 3.2 ความยาก, เศรษฐกิจ Moon Coins & ไอเทมร้านค้า

| หัวข้อ | ค่าบาลานซ์ | รายละเอียด |
| :--- | :---: | :--- |
| **ความยาว 1 กะปกติ** | `810 วินาที` (~13.5 นาที) | `135 วินาที` ต่อ 1 ชั่วโมงในเกม (`00:00` – `06:00`) |
| **ตัวคูณเงินตาม Difficulty** | `Normal = 1.0x`, `Endless = 1.25x`, `Nightmare = 1.6x` | คูณกับฐาน Moon Coins ของฉากจบแต่ละแบบ |
| **`GoodShiftClear` (ฐาน)** | `+100 Moon Coins` | รอดถึง 06:00 อย่างน้อย 1 คน |
| **`BadAllEliminated` (ฐาน)** | `+15 Moon Coins` | ปลอบใจเมื่อตายครบทีม |
| **`TrueTruthUncovered` (ฐาน)** | `+220 Moon Coins` | จบ Normal/Endless ด้วย **0 Strike ทั้งทีม** |
| **`SecretRule13Ending` (ฐาน)** | `+300 Moon Coins` | จบ **Nightmare** ด้วย **0 Strike ทั้งทีม** |
| **`tool_flashlight_pro`** | `180 Moon Coins` | ส่องไกลกว่ามาตรฐาน +45% และแสงนิ่งขึ้นระหว่างไฟกระพริบ |
| **`tool_thai_amulet`** | `250 Moon Coins` | ป้องกัน Strike แรก (ระดับ `PersonalStrike`) ได้ **1 ครั้งต่อกะ** (แตกสลายหลังใช้) |
| **`tool_energy_drink`** | `90 Moon Coins` | กดใช้ฟื้น Stamina เต็ม `100%` ทันที **1 ครั้งต่อกะ** |
