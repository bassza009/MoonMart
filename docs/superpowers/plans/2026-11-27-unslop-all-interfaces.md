# Moon Mart — Full Interface Unslop Audit & Implementation Plan

**Date:** 2026-11-27  
**Scope:** Both **Copywriting Unslop** (`unslop` skill + `crisp-human.md` preset) AND **Visual UI De-Slop** across all 14 `ScreenGui` interfaces, `en.luau`/`th.luau` (550+ keys 1:1), all Server `ProximityPrompt`s, and a new **Custom `Theme.luau` `ProximityPromptController`** with real-time per-client TH/EN sync.

---

## 1. Locked Decisions (from `/grill-me`)

1. **Dual Scope:** Copywriting Unslop (`en.luau`, `th.luau`, hardcoded UI strings, Server `ProximityPrompt`s) + Visual UI De-Slop across all 14 `ScreenGui`s.
2. **Bilingual Parity (1:1 EN + TH):** Keep full EN + TH support with exact 1:1 key parity. Eliminate every hardcoded Thai string and raw internal identifier (`[Flashlight]`, `Door_Stockroom`, `LightSwitch_Stockroom`, `Dropped Equipment`).
3. **Copy Voice (`unslop` `crisp-human` preset):** Short, direct, utilitarian night-clerk convenience-store voice. Remove em-dash clutter (`—`), robotic filler ("protocols", "Wait Ready..."), duplicate `[E]` inside prompt text, and inconsistent time formats (`03.00` vs `03:00 AM` → unified `00:00` / `03:00` / `06:00`). Preserve 100% of gameplay mechanics, numbers, timings, and horror dread.
4. **Visual North Star (`Theme.luau`):** Keep Moon Mart's diegetic **Staff Duty Notebook + POS Thermal Receipt + Dark Soot Chrome** identity (preserving authentic diegetic screens like the Microsoft Excel End-of-Shift window and CCTV terminal). Fix every off-theme screen, strip decorative slop (e.g., floating loading bubbles + gradient pill bar, default `GothamMedium` grey button, raw `Color3` bypasses, `—` placeholder slots), and tighten hierarchy/spacing across all 14 `ScreenGui`s.
5. **Custom `Theme.luau` `ProximityPrompt` + Per-Client Localization:** Replace Roblox's default grey rounded `ProximityPrompt` with a custom `Theme.luau` Dark Soot + Chalk/Amber prompt card supporting PC keyboard, Touch tap/hold, and Gamepad, dynamically translated per-client on `i18n.OnLocaleChanged`.
6. **Coverage & Verification:** Equal full sweep across all 14 `ScreenGui`s + Server prompts + Studio sync + `unslop` Python validation gates (`banned_phrase_scan.py`, `structure_scan.py`, `validate_preservation.py`, `readability_metrics.py`) + 1:1 `en/th` parity test + Live Playtest visual screenshot verification of key interfaces. Studio remains **unsaved** until user reviews and presses `Ctrl+S`.

---

## 2. Empirical Audit Findings (Before → After)

### A. Copywriting & `i18n` (`en.luau` & `th.luau`, 550 keys)
| Defect Category | Current Count | Concrete Examples (Before) | Target (After, `crisp-human`) |
|---|---:|---|---|
| Em-dash AI tells (`—`) | 13 EN / 8 TH | `"3 Strikes — Eliminated."`, `"Power out — reset breaker!"`, `"Bagged ({count}/{max}) — collect more or dump at 03.00."` | `"3 strikes. Shift over."`, `"Power out. Reset the breaker."`, `"Bagged {count}/{max}. Dump out back at 03:00."` |
| Duplicate `[E]` in prompt labels | 16 keys | `"Open Door [E]"`, `"Take {item} [E]"`, `"Cashier 1 [E]"`, `"Answer Phone [E]"` | `"Open"`, `"Take {item}"`, `"Serve Lane 1"`, `"Answer"` (keycap badge already shows `E`) |
| Robotic / awkward phrasing | 9+ keys | `"Watch the protocols!"`, `"Stay alert & follow protocols"`, `"Wait Ready..."`, `"Training done! Returning to manual..."` | `"Watch the rules!"`, `"Store quiet"`, `"Waiting for ready"`, `"Training complete."` |
| Clock format mismatch | 2 colon vs 23 dot | `"03:00 AM"`, `"00:00 AM"`, `"03.00"`, `"06.00"` | Unified 24-hour `"00:00"`, `"03:00"`, `"06:00"` (matching store `TIME CLOCK` & `CutsceneController`) |
| Overly dense rules | 4+ rules | `rule.02.desc` (158 chars), `rule.03.desc` (144 chars), `prompt.phone_real_1` (`cleanly—confirm you got this`) | Tightened concrete instructions keeping every mechanic, tool requirement, and carryover rule intact |

### B. Server `ProximityPrompt` Hardcoded Leaks (~35 call sites across 5 Services)
| File | Current Hardcoded / Raw IDs | New i18n-Driven Prompt (EN / TH) |
|---|---|---|
| `DoorService.luau` | `ObjectText = inst.Name` (`Door_Stockroom`, `Door_ManagerOffice`, `Door_Backdoor`, `Door_Restroom`) | Mapped via clean i18n keys (`obj.door_stockroom` → `"Stockroom"` / `"ห้องสต็อก"`, etc.) |
| `StoreDutyService.luau` (Lights) | `"เปิด/ปิดไฟโซน"` / `ObjectText = inst.Name` (`LightSwitch_Stockroom`) | `"Toggle light"` / `"เปิด-ปิดไฟ"` + mapped zone name (`"Stockroom Switch"` / `"สวิตช์ห้องสต็อก"`) |
| `StoreDutyService.luau` (Equipment) | `"หยิบอุปกรณ์ [{def.Id}]"` (`[AnomalyGlasses]`) / `"Moon Mart Gear"` | `"Take {item}"` / `"หยิบ{item}"` using localized `def.DisplayNameKey` (`UV Glasses` / `แว่นตา`) |
| `InventoryService.luau` (Dropped) | `"หยิบ [{def.Id}] (ของ {owner})"` / `"Dropped Equipment"` | Localized item name + `prompt.take_owned` / `obj.dropped_item` |
| `StoreDutyService.luau` (Duties) | Hardcoded Thai `ActionText` + English `ObjectText` (`"เช็ดคราบพื้น (ใช้ไม้ถูพื้น) [E]"` / `"Floor Spill"`, `"มองผ่านตาแมว"` / `"ประตูหลัง"`, `"ไมโครเวฟ #1: ใส่อาหาร [E]"`, `"ชั้นวางสินค้า"`, `"รับสายโทรศัพท์ร้าน [E]"`, `"ยกสวิตช์เบรกเกอร์"`, `"วางของจาก Stock"`) | 100% localized via `PromptMeta` attributes (`PromptActionKey`, `PromptObjectKey`, `PromptArgsJson`) + EN fallback so every player sees their chosen language |
| `UniformService.luau` | `"สวมชุดพนักงาน Moon Mart"` / `"Staff Uniform Locker"` | `uniform.prompt_put_on` / `uniform.prompt_take_off` + `uniform.object_name` |

### C. All 14 `ScreenGui` Interfaces — Visual & Hardcoded-Text Audit
| # | ScreenGui / File | Current Slop / Defects Found | Planned Fix |
|---|---|---|---|
| 1 | `MoonMartPeephole` (`PeepholeView.luau`) | No `Theme.luau`; generic `Enum.Font.GothamMedium`, `Color3.fromRGB(20,20,22)`, `CornerRadius(8)`, hardcoded `"[Z] เลิกมอง"` | Migrate to `Theme.luau` Dark Soot + `Theme.Font.Printed` + `3px` corner + `Theme.Stroke` + `i18n` (`peephole.stop`) reactive on locale toggle |
| 2 | `MoonMartLaunchLoadingGui` (`MoonMartLoadingScreen.client.luau`) | 8 floating translucent specular "moon mote" circles + `UIGradient` candy-crimson pill bar + hardcoded `"Loading..."` | Clean pitch-soot backdrop (`#09080A`), centered Moon Mart logo with subtle breathing, thin crisp `3px` `DriedBlood` progress track/fill (no floating bubbles or glossy gradient pill), clean `Loading` caption |
| 3 | `MoonMartShiftLoadingGui` (`TitleMenuController.luau`) | Duplicates the same 8 floating moon motes + raw `Color3` + gradient pill bar | Match the clean `Theme.luau` pitch-soot loading screen with zero raw `Color3` |
| 4 | `MoonMartProximityPrompt` (**NEW** `PromptUIController.luau`) | Currently Roblox default grey rounded prompt | Custom `Theme.luau` Dark Soot card (`Alpha 0.14`), crisp `1px` border, `SignAmber` keycap badge, `Theme.Font.Printed` action + muted `Theme.Color.TubeMuted` object label, hold-progress bar, Touch/Gamepad/Keyboard support, live per-client TH/EN sync |
| 5 | `MoonMartHUD` & Rulebook (`RulebookUIController.luau`) | 45 raw `Color3.fromRGB` literals; hardcoded `"[✓] Relic Sealed"`; `"00.00"`/`"02.15"` dot-clock; dense alert/event wording | Route colors cleanly through `Theme.Color` (keeping paper/ink/blue/red roles); localize Relic Sealed; unify clock to `00:00`; tighten alert/HUD padding and visual clarity |
| 6 | `MoonMartEquipmentBar` (`EquipmentViewController.luau`) | `slotSubLabels[idx].Text = "—"` (em-dash clutter on empty slots) | Clean empty slot state (`""` / subtle slot key `[1]`/`[2]`), crisp localized tool names & short action hints, live locale refresh |
| 7 | `MoonMartCutsceneGui` (`CutsceneController.luau`) & `ManagerOfficeCutscene.luau` | Hardcoded Thai + `—` / `•` in `ManagerOfficeCutscene` (`"กะดึก 00:00 - 06:00"`, `"ห้องผู้จัดการ สาขา 04"`); raw fonts/colors in non-Excel cards | Keep authentic Excel spreadsheet palette intact; pull all cutscene headers/banners/receipt copy into `i18n`; verify Z-Report thermal receipt & Game Over `VOID` card strictly follow `Theme.luau` |
| 8 | `MoonMartTitleMenu` (`TitleMenuController.luau`) | 6 raw `Color3`, hardcoded `"Host"` fallback, `"Wait Ready..."`, `"Protocols & Endings"` | Zero raw `Color3`, localize `"Host"` & all lobby/shop/codex strings via `crisp` i18n, tighten spacing & remove any em-dash/filler text |
| 9 | `MoonMartInteractUI` (`InteractableUIController.luau`) | Verbose checkout/phone/relic dialogue copy in i18n; verify CCTV overlay & customer slip spacing | Crisp customer/phone/relic copy, crisp CCTV header (`CAM 01 · Counter` with clean `RobotoMono` machine format), live locale refresh |
| 10 | `MoonMartTodoPaper` (`TodoPaperUIController.luau`) | Messy `"RED HUNT: Relic (x/y) • Counter <10s"`, `"Stay alert & follow protocols"` | Clean crisp duty checklist copy, live locale refresh on `EN / TH` toggle |
| 11 | `MoonMartHideView` (`HideViewController.luau`) | Does not import `Theme.luau`; raw `Color3.fromRGB(8, 8, 10)` | Import `Theme.luau` (`Theme.Color.Soot`) |
| 12 | `MoonMartHideExitHud` & `MoonMartTouchHud` (`InputController.luau`) | Verify zero hardcoded Thai strings, clean `Theme.luau` buttons (`>= 44px` touch target), live locale refresh | Audit & bind `i18n.OnLocaleChanged` so touch/exit labels update live on `EN / TH` toggle |
| 13 | `MoonMartRedHunt` (`RedHuntView.luau`) | Clean red-hunt temporary rules wording (`"Rule 9 (never leave the counter)..."` → concise crisp rules) & check raw `Color3` tokens | Consolidate colors to `Theme.Color` (`DriedBlood`/`BloodBright`/`Soot`/`DutyPaper`), crisp rules copy |
| 14 | `MoonMartAudioMuteGui` (`AtmosphereAudioController.luau`) & `LobbyUIController.luau` | Verify speaker icon visual crispness & ensure `LobbyUIController` has zero stale slop/hardcoded copy | Audit and polish cleanly |

---

## 3. Execution Phases

1. **Phase 1 — `i18n` Foundation + `unslop` Prose Pass:**
   - Add `i18n.OnLocaleChanged(cb)` to `src/shared/i18n/init.luau` + create `src/shared/Network/PromptMeta.luau` (shared attribute contract for per-client prompt localization).
   - Rewrite confirmed defects in `src/shared/i18n/en.luau` and `src/shared/i18n/th.luau` using `unslop` `crisp-human` preset, adding all new prompt/door/switch/cutscene/peephole keys with exact 1:1 parity.
   - Run `unslop` Python validation suite (`banned_phrase_scan.py`, `structure_scan.py`, `validate_preservation.py`, `readability_metrics.py`) + 1:1 key parity script.
2. **Phase 2 — Server `ProximityPrompt` Standardization + Custom `Theme.luau` `PromptUIController`:**
   - Update `DoorService.luau`, `StoreDutyService.luau`, `InventoryService.luau`, `UniformService.luau`, and `RedLightHunt.luau` to stamp `PromptMeta` attributes (`ActionKey`, `ObjectKey`, `ArgsJson`) + set `ProximityPromptStyle.Custom` cleanly.
   - Build `src/shift/client/Controllers/PromptUIController.luau` and register it in `src/shift/client/init.client.luau` — rendering `Theme.luau` Dark Soot + Chalk/Amber prompts with full Keyboard/Touch/Gamepad support and instant per-client TH/EN switching.
3. **Phase 3 — All 14 `ScreenGui` Visual & Copy De-Slop Pass:**
   - Clean `MoonMartLoadingScreen.client.luau`, `PeepholeView.luau`, `HideViewController.luau`, `TitleMenuController.luau`, `RulebookUIController.luau`, `EquipmentViewController.luau`, `TodoPaperUIController.luau`, `InteractableUIController.luau`, `CutsceneController.luau`, `ManagerOfficeCutscene.luau`, `RedHuntView.luau`, `InputController.luau`, `AtmosphereAudioController.luau`, `LobbyUIController.luau`.
   - Wire `i18n.OnLocaleChanged` across controllers so toggling `EN / TH` updates every visible UI instantaneously.
4. **Phase 4 — Studio Sync & Live Playtest Verification:**
   - Sync every modified/new script into Roblox Studio (`ReplicatedFirst`, `ReplicatedStorage.Shared`, `ServerScriptService.ShiftServer`, `StarterPlayer.StarterPlayerScripts.ShiftClient`).
   - Run Live Playtest: verify `[AssetValidator] OK`, zero Luau errors, capture and inspect screenshots of Title Menu, In-Shift HUD + Custom Prompt + Equipment Bar + To-Do Paper, Rulebook, Peephole/CCTV, and EN ↔ TH live toggle!
   - Return Studio cleanly to `Edit` mode (**unsaved** for user review + `Ctrl+S`).
