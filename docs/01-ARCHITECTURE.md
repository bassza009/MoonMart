# 01 — สถาปัตยกรรมระบบหลัก (System Architecture)

เอกสารนี้กำหนดโครงสร้างทางเทคนิคทั้งหมดของ **Moon Mart** เพื่อให้ระบบมีความปลอดภัยระดับ Production, รองรับ Co-op 1–4 คนในห้องแยก, เทสใน Studio ได้ไว และขยายระบบได้ง่าย

---

## 1. สถาปัตยกรรม Multi-Place และ `TeleportPayload`

Moon Mart แยกเป็น **2 Places** ภายใน Experience เดียวกัน:

1. **Lobby Place** (`Constants.PlaceIds.Lobby`, Max 12 Players)
   - หน้าที่: ตรวจสอบสิทธิ์ Tutorial, ห้องรอสร้างปาร์ตี้ 1–4 คน, ร้านค้า Moon Coins, สมุดสะสม Codex, ปรับแต่ง Loadout และตั้งค่าภาษา
2. **Shift Place** (`Constants.PlaceIds.Shift`, Max 4 Players via `TeleportService:ReserveServer`)
   - หน้าที่: ใช้รันทั้ง **Strict Solo Tutorial** (`mode = "tutorial"`, 1 คน) และ **กะปกติ/Hard/Endless** (`mode = "shift"`, 1–4 คน) เพื่อไม่ต้องสร้าง Place ที่สามซ้ำซ้อน

### สัญญาข้อมูลข้าม Place (`TeleportPayload`)

```text
Lobby -> Shift (ส่งผ่าน TeleportOptions:SetTeleportData):
{
  MatchId: string,              -- UUID ของแมตช์ หรือ "TUTORIAL_<userId>"
  Mode: "tutorial" | "shift",   -- บังคับพฤติกรรม Shift Place
  Difficulty: "Normal" | "Nightmare" | "Endless",
  HostUserId: number,
  PartyUserIds: { number },     -- รายชื่อผู้เล่นที่คาดว่าจะเข้ามา
  PartySize: number,            -- 1..4 ใช้ทำ Scaling ตั้งแต่วินาทีแรก
  PreferredLocale: "th" | "en",
  IsDevMock: boolean?           -- true เมื่อสร้างขึ้นอัตโนมัติใน Studio
}
```

### Dev Solo Test Fallback (สำคัญสำหรับการพัฒนา)
เมื่อนักพัฒนาเปิด `shift.project.json` ใน Roblox Studio แล้วกด Play ทันทีโดยไม่ได้ผ่าน Lobby:
- `ShiftServer` (`src/shift/server/init.server.luau`) จะตรวจ `player:GetJoinData().TeleportData`
- หากไม่มีข้อมูลและ `RunService:IsStudio() == true` ระบบจะสร้าง **`DevMockPayload`** (`Mode = "shift"`, `Difficulty = "Normal"`, `PartySize = 1`, `IsDevMock = true`) ให้อัตโนมัติ ทำให้ทดสอบระบบกะดึก 13 กฎ, งานร้าน 7 อย่าง และ NPC ได้ภายในคลิกเดียว

---

## 2. Lifecycle & Module Bootstrapping (`Bootstrapper.luau`)

ไม่ใช้เฟรมเวิร์กหนักอย่าง Knit เพื่อลดปัญหา Legacy/Typing แต่ใช้ **Two-Phase Bootstrapper** บน Pure Typed Luau (`--!strict`):

```mermaid
flowchart TD
    S["init.server.luau / init.client.luau"] --> R["Register Modules (สร้าง Registry Map)"]
    R --> I["Phase 1: Init(registry) ครบทุกตัว (ผูก Event/อ่าน Config ห้ามยิงข้าม Service)"]
    I --> ST["Phase 2: Start() ครบทุกตัว (เริ่ม Clock, Director, UI, Loop)"]
```

- **ป้องกัน Circular Require**: Service/Controller ไม่ `require()` กันไปมาที่หัวไฟล์ แต่รับตาราง `registry: { [string]: any }` ใน `Init(registry)` เพื่อเก็บอ้างอิง Peer Service ที่จำเป็น หรือสื่อสารผ่าน `Signal`
- **Memory Management**: ทุก Service/Controller ใช้ `Trove` (จาก Wally `sleitnick/trove`) เก็บ Connections, Tasks และ Temp Instances เพื่อ Clean up เมื่อผู้เล่นออกหรือจบรอบ

---

## 3. โครงสร้าง Network & Anti-Exploit (`Remotes.luau`)

ทุกการสื่อสาร Client ↔ Server ผ่าน `ReplicatedStorage.MoonMartRemotes` แยกตามกลุ่ม `Lobby` และ `Shift`:

| Channel | ทิศทาง | จุดประสงค์ & Anti-Exploit Guardrail |
| :--- | :--- | :--- |
| `ShiftStateChanged` | Server -> Client | ส่งเฟสปัจจุบัน, ชั่วโมง (`0..6`), Difficulty, Active Rules |
| `StrikeUpdated` | Server -> Client | ส่งจำนวน Strike (`0..3`), สถานะ Dead/CCTV, เหตุผลกฎที่ผิด |
| `RuleAlert` | Server -> Client | แจ้งเตือนอีเวนต์/โน้ตกฎพิเศษเฉพาะผู้เล่นหรือทั้งทีม |
| `LookAtReport` | Client -> Server | Client รายงานว่ากล้องมองตรงจุด `LookTarget` ของ NPC (Server **ต้องตรวจซ้ำ** ด้วย Vector ระยะทาง, ทิศ HumanoidRootPart/LookVector, Line-of-Sight Raycast และ Rate limit ก่อนนับผิดกฎ) |
| `InteractDuty` | Client -> Server | ส่งคำสั่งทำงานร้าน 7 ระบบ (Server ตรวจระยะห่าง <= 12 studs, สถานะยังมีชีวิต, Cooldown และสถานะโต๊ะ/สถานี) |
| `CctvControl` | Client -> Server | เปิด/สลับกล้อง/ออกจาก CCTV (ใช้ได้เมื่ออยู่ที่โต๊ะ CCTV หรือสถานะ `DeadCctvSpectator`) |
| `QuickPing` | Client <-> Server | ส่งสัญญาณเตือนเพื่อนแบบมี Cooldown (ป้องกันสแปม UI) |
| `CutsceneCommand` | Server -> Client | สั่งเล่น Cutscene ส่งกะ / Jumpscare / Ending พร้อมคีย์ซับไตเติล |
| `InventoryAction` | Client <-> Server | หยิบ/ใช้/วางไอเทมและของหนัก (Server เป็นเจ้าของ Inventory 100%) |
| `RoomAction` | Client <-> Server | Lobby: สร้าง/เข้า/ออกห้อง 1–4 คน, ปรับความยาก, กด Ready, Start |
| `ShopAction` | Client <-> Server | Lobby: ซื้อ/สวมใส่อุปกรณ์ (Server ตรวจยอด `MoonCoins` จาก ProfileStore เท่านั้น) |
| `ProfileSync` | Server -> Client | ส่งข้อมูล Snapshot ที่อ่านได้อย่างเดียวไปแสดงใน UI |
| `SetLocale` | Client -> Server | เปลี่ยนภาษา `th` / `en` และบันทึกลง Profile |

**กฎเหล็ก Server-Authoritative**:
- Client **ห้าม** คำนวณการเพิ่ม/ลด Strike, การได้ Moon Coins, เวลา 00:00–06:00 หรือการปลดล็อก Ending เองเด็ดขาด
- Client ทำหน้าที่เพียง Render First-Person Camera, UI/Touch HUD, Audio, CCTV Local Visibility Layer และส่ง Input Intent ที่ผ่านการ Validate บน Server

---

## 4. โครงสร้างข้อมูลถาวร (`ProfileStoreService.luau`)

ใช้ `lm-loleris/profilestore@1.0.3` เก็บ Profile ของผู้เล่น 1 Key ต่อ UserId (`"MoonMart_Player_" .. userId`) โดยมี Studio Mock Fallback เมื่อยังไม่ได้ติดตั้ง `ServerPackages`:

```lua
PlayerProfile = {
    SchemaVersion = 1,
    HasCompletedTutorial = false, -- สำคัญ: false จะถูกบังคับเข้า Solo Tutorial ใน Lobby
    MoonCoins = 0,
    OwnedItems = {
        Flashlight_Standard = true,
    },
    EquippedLoadout = {
        StarterTool = "Flashlight_Standard",
        CharmId = nil,
        CosmeticTitle = "NightTrainee",
    },
    Codex = {
        RulesDiscovered = {},   -- [ruleId]: true
        NpcsEncountered = {},   -- [npcId]: number (count)
        LoreNotes = {},         -- [noteId]: true
    },
    EndingsUnlocked = {},       -- [endingId]: true
    Stats = {
        ShiftsCleared = 0,
        ShiftsFailed = 0,
        TotalStrikes = 0,
        DutiesCompleted = 0,
        GhostsDetected = 0,
    },
    Settings = {
        Locale = "th",          -- "th" | "en"
        CameraBob = true,
    },
}
```

---

## 5. ระบบควบคุม 2 แพลตฟอร์ม (PC + Mobile) & ระบบ 2 ภาษา (`i18n`)

### 5.1 Input Abstraction (`src/shared/Input/InputActions.luau`)
- การโต้ตอบกับวัตถุในฉากหลักใช้ **`ProximityPrompt`** (Roblox จัดการให้ทั้งกด `E` บน PC และแตะบนหน้าจอมือถืออัตโนมัติ พร้อมกำหนด MaxActivationDistance ที่สอดคล้องกัน)
- Action เสริม (`Sprint`, `Crouch`, `Flashlight`, `Rulebook`, `DropItem`, `QuickPing`, `CctvPrev`, `CctvNext`, `CctvExit`) ผูกผ่านตาราง `InputActions` เดียวกัน:
  - PC: ใช้ `UserInputService` ตรวจ KeyCode ที่กำหนด
  - Mobile: `InputController` สร้างปุ่ม Touch HUD อัตโนมัติตามฟิลด์ `ShowWhenAlive` / `ShowInCctv` และแสดงเฉพาะเมื่อ `UserInputService.TouchEnabled` (หรือจำลองใน Studio)

### 5.2 ระบบภาษา 2 ภาษา (`src/shared/i18n/`)
- แยกข้อความทั้งหมดออกจากโค้ดเป็น Key เช่น `"rule.01.title"`, `"duty.cashier.prompt"`, `"ping.ghost_counter"`
- มีไฟล์ `th.luau` และ `en.luau` ที่มีชุด Key ตรงกัน 100%
- `i18n.Translate(key, params)` รองรับตัวแปรแทรก `{player}`, `{hour}`, `{strikes}` และ fallback อัตโนมัติ `ActiveLocale -> en -> key`
