# Transcription, Expanded Settings + Custom Layout, Online Room & Server Isolation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or execute strictly per assigned file ownership in the swarm brief. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver (1) live paper-strip Audio/Voice Transcription captions, (2) full Settings persistence + Gameplay/Graphics/Controls expansion + Custom Paper HUD Layout Editor, (3) Online Room avatars, Friends-Only lock, Friend Search/Follow/Invite, dedicated Reserved Servers per shift, and eliminating frozen non-participant friend characters on Solo, and (4) removing the redundant Settings tab from Lobby Codex (`BuildTabs`).

**Architecture:** Clean shared state contracts live in `src/shared/` (`Types.luau`, `Remotes.luau`, `HudLayoutStore.luau`, `HudLayoutEditor.luau`, `SettingsPanel.luau`, `RulebookSections.luau`, `i18n`), synced to `ProfileStoreService` on server, and consumed independently by shift/lobby client controllers (`AudioCaptionController`, `AtmosphereAudioController`, `CameraAndMovementController`, `InputController`, `TodoPaperUIController`, `EquipmentViewController`, `TitleMenuController`) and isolated shift/online server services (`TeleportUtil`, `OnlineRoomService`, `ShiftStateService`, `Shift/server/init.server.luau`). Zero shared write-file collisions between swarm workers.

**Tech Stack:** Luau (`--!strict`), Roblox Services (`Players`, `TeleportService`, `SocialService`, `Lighting`, `SoundService`, `UserInputService`, `TweenService`, `RunService`), `Theme.luau` UI system.

## Global Constraints

- **Theme fidelity:** Every new button, panel, card, search box, photo frame, and layout-editor control MUST use `src/shared/UI/Theme.luau` (`DutyPaper`, `ThermalPaper`, `StripPaper`, `Cream`, `Soot`, `Ballpoint`, `DriedBlood`, `SignAmber`, `Theme.Corner`, `Theme.Stroke`, `Theme.SketchBorder`, `Theme.SketchRule`, `Theme.TextLink`, `Theme.PaperStrip`, `Theme.MinTouchTarget >= 44px`).
- **UIPadding + SketchBorder rule:** Never parent `UIPadding` onto the same `Frame`/`TextButton` that holds `Theme.SketchBorder`; put `UIPadding` only on inner `TextLabel`/content children.
- **No outcome/timer spoilers:** Audio captions/transcriptions describe only what is heard right now (`[เสียงเคาะประตูหลังร้าน]`, never Mimic/Real or penalty spoilers).
- **Strict `--!strict` Luau** and zero syntax/delimiter errors across all modified files.
- **Frozen i18n keys:** All workers use the exact key strings defined in Task 2 below; `i18n-locale` owns `en.luau` and `th.luau`.

---

## Task 1 (`settings-core`): Shared Types, Remotes, ProfileStore Persistence, SettingsPanel, Custom HUD Layout Store & Editor, Codex Tab Cleanup

**Files (exclusive ownership):**
- Modify: `e:/MoonMart/src/shared/Types.luau`
- Modify: `e:/MoonMart/src/shared/Network/Remotes.luau`
- Modify: `e:/MoonMart/src/shared_server/ProfileStoreService.luau`
- Create: `e:/MoonMart/src/shared/UI/HudLayoutStore.luau`
- Create: `e:/MoonMart/src/shared/UI/HudLayoutEditor.luau`
- Modify: `e:/MoonMart/src/shared/UI/SettingsPanel.luau`
- Modify: `e:/MoonMart/src/shared/UI/RulebookSections.luau`

**Interfaces Produced:**
1. **`Types.luau`**:
   - `export type ControlHoldMode = "Hold" | "Toggle"`
   - `export type HudLayoutDeviceProfile = "Touch" | "Desktop"`
   - `export type HudSlotTransform = { XScale: number, YScale: number, Scale: number }`
   - `export type CustomHudLayoutMap = { Touch: { [string]: HudSlotTransform }, Desktop: { [string]: HudSlotTransform } }`
   - Expand `PlayerProfile.Settings`:
     `Locale`, `LowDetail`, `BrightMode`, `ShadowsEnabled`, `CameraBob`, `Fov`, `MasterVolume`, `AmbienceVolume`, `SfxVolume`, `Muted`, `Sensitivity`, `InvertY`, `SprintMode`, `CrouchMode`, `CrosshairEnabled`, `TranscriptionEnabled`, `CustomHudLayout`.
2. **`Remotes.luau`**:
   - Under `REMOTE_SPECS.Shared`: add `SaveSettings = "RemoteEvent"`.
3. **`ProfileStoreService.luau`**:
   - Update `DEFAULT_PROFILE.Settings` with defaults: `Locale = "th"`, `LowDetail = false`, `BrightMode = false`, `ShadowsEnabled = true`, `CameraBob = true`, `Fov = 70`, `MasterVolume = 1.0`, `AmbienceVolume = 0.72`, `SfxVolume = 0.92`, `Muted = false`, `Sensitivity = 1.0`, `InvertY = false`, `SprintMode = "Hold"`, `CrouchMode = "Toggle"`, `CrosshairEnabled = true`, `TranscriptionEnabled = true`, `CustomHudLayout = { Touch = {}, Desktop = {} }`.
   - `migrateProfile`: backfill missing `Settings` fields without clobbering existing fields; normalize `CustomHudLayout`.
   - `ProfileStoreService:SaveSettings(player: Player, patch: { [string]: any })`: validates/clamps all fields (`Fov` `65..95`, volumes `0..1`, `Sensitivity` `0.5..2.0`, `SprintMode`/`CrouchMode`, `HudSlotTransform` `XScale 0.04..0.96`, `YScale 0.08..0.94`, `Scale 0.70..1.40`), updates session, fires `ProfileSync`.
   - Connect `Remotes.GetEvent("Shared", "SaveSettings").OnServerEvent` in `Start()`.
4. **`HudLayoutStore.luau`**:
   - Target metadata list `HudLayoutStore.TARGETS`:
     `Touch_Crouch`, `Touch_Sprint`, `Touch_Rulebook`, `Touch_QuickPing`, `Touch_Flashlight`, `Touch_Glasses`, `Touch_PutBack`, `Touch_Drop`, `HideExitButton`, `TodoCollapsedTab`, `EquipmentDock`, `AudioMuteBtn`, `TranscriptionBox`.
   - `HudLayoutStore.GetActiveDeviceProfile(): "Touch" | "Desktop"` (`UserInputService.TouchEnabled` -> `"Touch"` else `"Desktop"`)
   - `HudLayoutStore.GetAll(): CustomHudLayoutMap`
   - `HudLayoutStore.HydrateFromRaw(raw: unknown)`
   - `HudLayoutStore.SetMap(nextMap: CustomHudLayoutMap, persistFn?)`
   - `HudLayoutStore.GetTargetTransform(targetId: string, profileOverride: ("Touch"|"Desktop")?): HudSlotTransform?`
   - `HudLayoutStore.ResetProfile(deviceProfile: ("Touch"|"Desktop")?)`
   - `HudLayoutStore.OnChanged(cb: (CustomHudLayoutMap) -> ()): () -> ()`
   - `HudLayoutStore.ApplyGuiTransform(guiObj: GuiObject, targetId: string, defaultAnchor: Vector2, defaultPos: UDim2, baseSize: UDim2?): boolean` (clamps within safe bounds, manages `UIScale` child `"CustomHudScale"` without breaking existing layout!)
5. **`HudLayoutEditor.luau`**:
   - `HudLayoutEditor.Open(onClosed: (() -> ())?)` & `HudLayoutEditor.Close()` & `HudLayoutEditor.IsOpen(): boolean`
   - Paper/ink full-screen overlay (`ScreenGui "MoonMartHudLayoutEditorGui"`, `DisplayOrder = 42`), translucent `Soot` backdrop with faint ruled/grid lines, `DutyPaper` bottom control strip (`Scale - / +` selected target, `Reset Default`, `Save`, `Cancel`, switching `Touch`/`Desktop` preview if wanted, plus `Modal` unlock button), draggable `StripPaper`/`SketchBorder` preview tiles for all editable targets (`>= 44px` hit areas, `X`/`Y`/`Scale` clamped). On Save: writes to `HudLayoutStore` and invokes `SettingsPanel.Update({ CustomHudLayout = ... })`.
6. **`SettingsPanel.luau`**:
   - Add `ShadowsEnabled` (`true`), `Fov` (`70`, stepper `65..95` step `5`), `InvertY` (`false`), `SprintMode` (`"Hold"` / `"Toggle"`), `CrouchMode` (`"Toggle"` / `"Hold"`), `TranscriptionEnabled` (`true`), `CustomHudLayout` state fields + `SettingsPanel.HydrateFromProfile(profile)`.
   - Wire `Remotes.GetEvent("Shared", "ProfileSync")` (hydrate once / when server updates without losing unsent edits) and debounced (`0.35s`) `Remotes.GetEvent("Shared", "SaveSettings"):FireServer(...)` on setting changes (excluding ephemeral `UnstuckCooldownUntil`).
   - Render rows in `SettingsPanel.Render`:
     - Graphics: `LowDetail`, `ShadowsEnabled`, `BrightMode`, `CameraBob`, `Fov` (`65°..95°`)
     - Audio: `MasterVolume`, `AmbienceVolume`, `SfxVolume`, `Muted`, `TranscriptionEnabled`
     - Controls & Language: `Language`, `Sensitivity`, `InvertY`, `SprintMode`, `CrouchMode`, `CrosshairEnabled`, `Custom Layout` paper button (`settings.custom_layout_btn` -> closes book temporarily or opens `HudLayoutEditor.Open` cleanly)
     - System (when `InShift`): `Unstuck`, `Exit to Lobby`
7. **`RulebookSections.luau`**:
   - `BuildTabs`: change `{ "Rules", "Index", "Settings" }` to `{ "Rules", "Index" }` (`2 * 136 + 12 = 284px` cleanly fit inside 346px page). Keep `BuildBookmarkTabs` with all 3 icon tabs `{ "Rules", "Index", "Settings" }`!

- [ ] Implement all 7 files, verify `--!strict` types and zero `UIPadding`+`SketchBorder` overlap.

---

## Task 2 (`i18n-locale`): Complete Bilingual Localization Keys (`en.luau`, `th.luau`)

**Files (exclusive ownership):**
- Modify: `e:/MoonMart/src/shared/i18n/en.luau`
- Modify: `e:/MoonMart/src/shared/i18n/th.luau`

**Frozen Keys Required (must exist identically in both `en.luau` and `th.luau`):**
- **Settings expansion:**
  - `settings.shadows`: `"Shadows"` / `"เงาในร้าน"`
  - `settings.fov`: `"Field of View (FOV)"` / `"มุมมองกล้อง (FOV)"`
  - `settings.invert_y`: `"Invert Y-Axis"` / `"กลับแกนก้ม-เงย (Invert Y)"`
  - `settings.sprint_mode`: `"Sprint Mode"` / `"โหมดวิ่ง"`
  - `settings.crouch_mode`: `"Crouch Mode"` / `"โหมดย่อตัว"`
  - `settings.mode_hold`: `"Hold"` / `"กดค้าง"`
  - `settings.mode_toggle`: `"Toggle"` / `"กดสลับ"`
  - `settings.transcription`: `"Audio Captions"` / `"ซับไตเติ้ลเสียง (Transcription)"`
  - `settings.custom_layout`: `"Button Layout"` / `"จัดวางปุ่มเอง"`
  - `settings.custom_layout_btn`: `"Customize HUD"` / `"แก้ไขตำแหน่งปุ่ม"`
- **HUD Layout Editor (`layout.*`):**
  - `layout.title`: `"Customize HUD Layout ({mode})"` / `"จัดวางตำแหน่งปุ่ม ({mode})"`
  - `layout.hint`: `"Drag buttons on screen or adjust size below"` / `"ลากปุ่มบนจอเพื่อย้ายตำแหน่ง หรือปรับขนาดด้านล่าง"`
  - `layout.mode_touch`: `"Mobile / Touch"` / `"มือถือ / ทัชสกรีน"`
  - `layout.mode_desktop`: `"PC / Desktop"` / `"คอมพิวเตอร์"`
  - `layout.scale_label`: `"Size: {pct}%"` / `"ขนาด: {pct}%"`
  - `layout.reset`: `"Reset"` / `"รีเซ็ต"`
  - `layout.save`: `"Save"` / `"บันทึก"`
  - `layout.cancel`: `"Cancel"` / `"ยกเลิก"`
  - `layout.target.Touch_Crouch`: `"Crouch"` / `"ย่อตัว"`
  - `layout.target.Touch_Sprint`: `"Sprint"` / `"วิ่ง"`
  - `layout.target.Touch_Rulebook`: `"Manual"` / `"คู่มือ"`
  - `layout.target.Touch_QuickPing`: `"Ping"` / `"ส่งสัญญาณ"`
  - `layout.target.Touch_Flashlight`: `"Flashlight"` / `"ไฟฉาย"`
  - `layout.target.Touch_Glasses`: `"Glasses"` / `"แว่น"`
  - `layout.target.Touch_PutBack`: `"Put Back"` / `"วางคืน"`
  - `layout.target.Touch_Drop`: `"Drop"` / `"ทิ้ง"`
  - `layout.target.HideExitButton`: `"Exit Hide"` / `"ออกจากที่ซ่อน"`
  - `layout.target.TodoCollapsedTab`: `"To-Do Tab"` / `"แท็บ To-Do"`
  - `layout.target.EquipmentDock`: `"Inventory Bar"` / `"ช่องเก็บของ"`
  - `layout.target.AudioMuteBtn`: `"Mute Icon"` / `"ปุ่มปิดเสียง"`
  - `layout.target.TranscriptionBox`: `"Captions"` / `"แถบซับเสียง"`
- **Audio Transcription Captions (`caption.*`, strictly non-spoiler):**
  - `caption.voice_rule_is_rule`: `Shift Haunter: "The rule is the rule."` / `Shift Haunter: "กฎก็คือกฎ..."`
  - `caption.voice_rule_syllable`: `Shift Haunter: "...Rule..."` / `Shift Haunter: "...กฎ..."`
  - `caption.sfx_stockroom_voice`: `"[Faint sobbing echoes from the stockroom]"` / `"[เสียงร้องไห้แผ่วๆ ดังมาจากห้องสต็อก]"`
  - `caption.sfx_backdoor_knock`: `"[Heavy knocking on the back door]"` / `"[เสียงเคาะประตูหลังร้าน]"`
  - `caption.sfx_door_chime`: `"[Front door bell chimes]"` / `"[เสียงกริ่งประตูหน้าร้านดังขึ้น]"`
  - `caption.sfx_power_outage`: `"[Breaker trips — lights shut off]"` / `"[เสียงสับไฟดับทั้งร้าน]"`
  - `caption.sfx_microwave_beep`: `"[Microwave beeps]"` / `"[เสียงไมโครเวฟดังขึ้น]"`
  - `caption.sfx_dumpster_slam`: `"[Dumpster lid slams shut]"` / `"[เสียงฝาถังขยะปิดกระแทก]"`
  - `caption.sfx_horror_stinger`: `"[Sharp eerie chord rings out]"` / `"[เสียงหวีดแหลมเย็นยะเยือกดังขึ้น]"`
  - `caption.sfx_creak`: `"[Old shelf creaks in the dark]"` / `"[เสียงไม้ลั่นเบาๆ ในความมืด]"`
  - `caption.sfx_door_toggle`: `"[Door latch clicks]"` / `"[เสียงเปิด-ปิดประตู]"`
  - `caption.sfx_freezer_drone`: `"[Cold freezer hums loudly]"` / `"[เสียงคอมเพรสเซอร์ตู้แช่ดังหึ่ง]"`
- **Online Friends & Room Privacy (`menu.*`):**
  - `menu.room_friends_only`: `"Friends Only"` / `"เฉพาะเพื่อน"`
  - `menu.room_public`: `"Public Room"` / `"ห้องสาธารณะ"`
  - `menu.room_privacy_toggle`: `"Privacy: {state}"` / `"สิทธิ์เข้าห้อง: {state}"`
  - `menu.room_locked_friends_err`: `"This room is locked to the host's friends only."` / `"ห้องนี้ล๊อคให้เข้าได้เฉพาะเพื่อนของหัวหน้าห้องเท่านั้น"`
  - `menu.search_placeholder`: `"Search friend or room #code..."` / `"ค้นหาชื่อเพื่อน หรือรหัสห้อง #..."`
  - `menu.friends_header`: `"Friends"` / `"รายชื่อเพื่อน"`
  - `menu.no_friends_found`: `"No matching friends online right now."` / `"ไม่พบเพื่อนที่ค้นหาในขณะนี้"`
  - `menu.friend_in_room`: `"In Room #{id}"` / `"อยู่ในห้อง #{id}"`
  - `menu.friend_in_moonmart`: `"Playing MoonMart"` / `"กำลังเล่น MoonMart"`
  - `menu.friend_in_private_shift`: `"In Shift"` / `"กำลังเข้ากะ"`
  - `menu.friend_online_other`: `"Online"` / `"ออนไลน์"`
  - `menu.friend_offline`: `"Offline"` / `"ออฟไลน์"`
  - `menu.follow_friend_btn`: `"Follow"` / `"ตามเพื่อน"`
  - `menu.invite_friends_btn`: `"Invite Friends"` / `"ชวนเพื่อน"`
  - `menu.friend_follow_err`: `"Cannot join that server right now (private shift or full)."` / `"ยังตามเข้าเซิร์ฟนี้ไม่ได้ (เพื่อนกำลังเข้ากะแยกหรือห้องเต็ม)"`

- [ ] Add all keys symmetrically with 0 duplicates and verify parity.

---

## Task 3 (`audio-captions`): Audio Transcription Controller & Audio/Shadow Settings Wiring

**Files (exclusive ownership):**
- Create: `e:/MoonMart/src/shift/client/Controllers/AudioCaptionController.luau`
- Modify: `e:/MoonMart/src/shift/client/Controllers/AtmosphereAudioController.luau`
- Modify: `e:/MoonMart/src/shift/client/init.client.luau`

**Interfaces & Wiring:**
- **`AudioCaptionController`**:
  - Implements standard `{ Name = "AudioCaptionController", Init, Start }`.
  - Exports `AudioCaptionController:EmitCue(cueId: string, position: Vector3?, overrideCategory: ("Voice"|"Horror"|"Store")?)`.
  - Registers caption mappings for voice lines (`VoiceRuleIsRule`, `VoiceRuleSyllable`) and SFX (`SfxStockroomVoice`, `SfxStockroomEcho`, `SfxBackdoorKnock`, `SfxDoorChime`, `SfxPowerOutage`, `SfxMicrowaveBeep`, `SfxDumpsterSlam`, `SfxHorrorStinger`, `SfxAmbientCreak`, `SfxMetalGroan`, `SfxDoorToggle`, `AmbFreezerDrone`).
  - Distance gate: if `position` provided, compares distance to `workspace.CurrentCamera.CFrame.Position` (falling back to player HRP) against `AudioConfig[cueId].RollOffMax` or `75`; drops distant cues. Cooldown/dedup (`1.5s` for looping/repeated cues, immediate replace/stack for voice lines).
  - Visuals: `ScreenGui "MoonMartCaptionGui"` containing `TranscriptionBox` anchor frame (`AnchorPoint(0.5, 1)`, default `UDim2.new(0.5, 0, 1, -118)`), stacking up to 3 `ThermalPaper` / `DutyPaper` caption slips (`Theme.SketchBorder`, `LeftAccent`, `PinDot`, `UIPadding` inside `TextLabel`), hidden on `TitleMenu` / when `SettingsPanel.GetState().TranscriptionEnabled == false`.
  - Subscribes to `HudLayoutStore.OnChanged` to move/scale `TranscriptionBox` cleanly and `SettingsPanel.OnChanged` for `TranscriptionEnabled`.
- **`AtmosphereAudioController`**:
  - Wire `shadowsEnabled` (`SettingsPanel.GetState().ShadowsEnabled`) into `applyGraphicsSettings()`: `Lighting.GlobalShadows = (not lowDetailEnabled) and shadowsEnabled and cachedLightingDefaults.GlobalShadows` (fall back safely if cached false, actually respect explicit user choice when `not lowDetailEnabled`!).
  - Call `audioCaptionController:EmitCue(...)` inside `PlayVoiceLine`, `playClippedRuleSyllable`, `PlayBackdoorKnockPattern`, `PlaySfx` / `AudioCue`, and periodic stockroom voice audible check (debounced 8s while near stockroom).
  - Apply `HudLayoutStore.ApplyGuiTransform(btn, "AudioMuteBtn", ...)` in `buildMuteButton` + subscribe to layout changes.
- **`Shift/client/init.client.luau`**:
  - Require `Controllers.AudioCaptionController` and pass it into `Bootstrapper.Run("ShiftClient", ...)`.

- [ ] Create `AudioCaptionController.luau`, wire `AtmosphereAudioController.luau` + `init.client.luau`.

---

## Task 4 (`controls-hud`): FOV, InvertY, Sprint/Crouch Mode, Custom HUD Layout Application

**Files (exclusive ownership):**
- Modify: `e:/MoonMart/src/shift/client/Controllers/CameraAndMovementController.luau`
- Modify: `e:/MoonMart/src/shift/client/Controllers/InputController.luau`
- Modify: `e:/MoonMart/src/shift/client/Controllers/TodoPaperUIController.luau`
- Modify: `e:/MoonMart/src/shift/client/Controllers/EquipmentViewController.luau`

**Wiring Details:**
- **`CameraAndMovementController`**:
  - Read initial `Fov`, `InvertY`, `SprintMode`, `CrouchMode`, `Sensitivity`, `CameraBob`, `CrosshairEnabled` from `SettingsPanel.GetState()`, and subscribe to `SettingsPanel.OnChanged`.
  - Replace hardcoded `70` base FOV with `settingsBaseFov` (default `70`, range `65..95`), keeping crouch `-5`, sprint `+5`, strike bleed offset, and tween restoration cleanly aligned!
  - Implement safe `InvertY`: bind `RunService:BindToRenderStep("MoonMartInvertYPitch", Enum.RenderPriority.Camera.Value + 1, ...)` in active 1P mode (`cam.CameraType == Enum.CameraType.Custom and not isMenuLocked and not isCutsceneLocked and not isDialogueLocked and not viewingCctv`). Track previous frame camera pitch relative to world Y; when `invertYEnabled`, invert pitch delta `nextPitch = clamp(prevPitch - deltaPitch, -80deg, 80deg)` while keeping camera yaw and distance untouched.
- **`InputController`**:
  - Support `SprintMode`: `"Hold"` (default, current behavior) vs `"Toggle"` (tap Shift or `Touch_Sprint` toggles `sprintHeld`/sprint on/off, auto-clears if stamina hits 0 or menu opens!).
  - Support `CrouchMode`: `"Toggle"` (default, current behavior) vs `"Hold"` (holding `C`/`LeftControl` or `Touch_Crouch` stays crouched, releasing uncrouches!).
  - Custom layout consumer: subscribe to `HudLayoutStore.OnChanged`. For `Touch_Rulebook`, `Touch_QuickPing`, `Touch_Crouch`, `Touch_Sprint`, `Touch_Flashlight`, `Touch_Glasses`, `Touch_PutBack`, `Touch_Drop`, when `HudLayoutStore.GetTargetTransform(id)` is non-nil, detach button into direct child of `touchGui` (or `hideExitGui` for `HideExitButton`) and call `HudLayoutStore.ApplyGuiTransform(...)`! When reset (`nil`), reparent back into its `UIListLayout` row cleanly!
- **`TodoPaperUIController`**:
  - Apply `HudLayoutStore.ApplyGuiTransform(collapsedTab, "TodoCollapsedTab", ...)` inside `applyResponsiveTodoLayout` & on `HudLayoutStore.OnChanged`.
- **`EquipmentViewController`**:
  - Apply `HudLayoutStore.ApplyGuiTransform(hotbarContainer, "EquipmentDock", ...)` when positioning `BottomInventoryDock` & on `HudLayoutStore.OnChanged`.

- [ ] Implement controls, FOV, InvertY, and custom layout hooks cleanly across all 4 client controllers.

---

## Task 5 (`online-server`): Dedicated Reserved Servers, Character Isolation, Friends-Only Lock & Friend Follow

**Files (exclusive ownership):**
- Modify: `e:/MoonMart/src/shared_server/TeleportUtil.luau`
- Modify: `e:/MoonMart/src/shift/server/Services/OnlineRoomService.luau`
- Modify: `e:/MoonMart/src/shift/server/Services/ShiftStateService.luau`
- Modify: `e:/MoonMart/src/shift/server/init.server.luau`

**Implementation Details:**
- **`TeleportUtil.luau`**:
  - `ReserveAndTeleportToShift(players, payload)`: use `local shiftPlaceId = if Constants.PlaceIds.Shift ~= 0 then Constants.PlaceIds.Shift else game.PlaceId`. Still returns `false` cleanly if `RunService:IsStudio()` (dry-run).
  - `TeleportBackToLobby(players, summaryData)`: use `local lobbyPlaceId = if Constants.PlaceIds.Lobby ~= 0 then Constants.PlaceIds.Lobby else game.PlaceId` and call `TeleportAsync(lobbyPlaceId, players, options)` with NO `ReservedServerAccessCode` so players return cleanly to public servers!
  - `FollowPlayerServer(player, targetUserId)` helper: calls `TeleportService:GetPlayerPlaceInstanceAsync(targetUserId)` safely via `pcall` then `TeleportService:TeleportToPlaceInstance(placeId, instanceId, player)`.
- **`OnlineRoomService.luau`**:
  - Add `FriendsOnly: boolean` to `InternalRoom` & `serializeRooms()`.
  - `CreateRoom(player, arg)`: accept either `string` (`difficulty`) or `{ Difficulty: string, FriendsOnly: boolean? }`.
  - Add `"SetFriendsOnly"` action (host only -> toggles `room.FriendsOnly`).
  - `JoinRoom(player, roomId)`: when `room.FriendsOnly == true` and `player.UserId ~= room.HostUserId`, verify friendship (`hostPlayer:IsFriendsWith(player.UserId)` or `player:IsFriendsWith(room.HostUserId)` wrapped in `pcall`). If false, return `false, "FriendsOnly"`.
  - `StartRoomShift(player)`: on **Live Roblox (`not RunService:IsStudio()`)**, lock `room.IsLaunching = true`, build `TeleportPayload` (marking `ReturnPlaceId = game.PlaceId`), remove/clear launching room AFTER calling `TeleportUtil.ReserveAndTeleportToShift(partyPlayers, payload)` (keeping room & returning `(false, "TeleportFailed")` if reserve/teleport fails!); on **Studio (`RunService:IsStudio()`)**, clear room & call `startShiftCallback(...)` in-place!
- **`Shift/server/init.server.luau` + `ShiftStateService.luau`**:
  - Set `Players.CharacterAutoLoads = false` immediately!
  - `positionPlayersAtSpawns(anchored, list)` ONLY loads/positions `participants` (calling `player:LoadCharacter()` if `!player.Character`), and explicitly **destroys** any `Character` on `nonParticipants` and inside `returnToTitleMenu` / `leaveShiftAlone` so non-participating TitleMenu players NEVER appear standing inside the store!
  - On Reserved Server boot (`local IS_RESERVED_SHIFT = game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0`):
    - Reject unsolicited/non-party joiners? Wait: allow party members (`TeleportData.PartyUserIds`); capture first joining `TeleportData`, call `ShiftStateService:SetPayload(payload)` and wait up to 5s for `PartyUserIds` inside `WaitingForPlayers`, spawning only party members and starting the shift!
    - On `"StartShift"` / `"StartTutorial"` (`MenuAction`) in **Live public server** (`not RunService:IsStudio() and not IS_RESERVED_SHIFT`): also reserve & teleport to an isolated Reserved Server (`TeleportUtil.ReserveAndTeleportToShift({ player }, payload)`) so Solo players ALSO run in their own clean isolated server!
    - On `"ReturnToMenu"` inside `IS_RESERVED_SHIFT`: settle pocket/leave shift and call `TeleportUtil.TeleportBackToLobby({ player })`!

- [ ] Implement server isolation, no-character lobby isolation, FriendsOnly validation, and FollowFriend cleanly.

---

## Task 6 (`online-ui`): Lobby Online UI Overhaul (Avatars, Friends-Only Lock, Search & Friends List)

**Files (exclusive ownership):**
- Modify: `e:/MoonMart/src/shift/client/Controllers/TitleMenuController.luau`

**Details (pure `Theme.luau` paper UI):**
- **Room Cards & Member Avatars:**
  - Cached async thumbnail helper `loadAvatarThumbnail(userId)` using `Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)`.
  - Room member rows in `OnlineLobbyView`: `34x34` paper-framed portrait (`SketchBorder` + pin/tape aesthetic) beside display name + `หัวหน้า / พร้อม / รอ` status on ruled line.
  - Open Room cards in `OnlineRoomsScroll`: host avatar thumbnail (`32x32`), room `#ID`, host name, player count, difficulty, and Friends-Only badge (`เฉพาะเพื่อน` in `DriedBlood`) if `room.FriendsOnly == true`.
- **Friends-Only Toggle (`เฉพาะเพื่อน` / `สาธารณะ`):**
  - Ink toggle button/link on `BrowserView` before creating a room (passes `{ Difficulty = selectedDifficulty, FriendsOnly = createFriendsOnly }`) AND in `OnlineLobbyView` for host (`InvokeServer("SetFriendsOnly", not room.FriendsOnly)`).
  - Show localized paper status/error text if joining fails (`"FriendsOnly"` -> `menu.room_locked_friends_err`).
- **Search & Friends Directory:**
  - Ruled-line `TextBox` search bar (`menu.search_placeholder`, ballpoint ink + `SketchRule` underline) filtering open rooms (room ID or host name) AND the Friends section.
  - Scrollable/integrated Friends section on the Online page loading `Players:GetFriendsAsync(localPlayer.UserId)` + `localPlayer:GetFriendsOnlineAsync()` (refreshed smoothly without blocking UI, cached nicely):
    - Friend in an active open room in current server -> `[เข้าห้อง]` `TextLink` (`JoinRoom`).
    - Friend playing MoonMart in another public server (`LocationType == 4` or `PlaceId == game.PlaceId`) -> `[ตามเพื่อน]` (`InvokeServer("FollowFriend", friend)`).
    - Friend in private reserved shift -> `"กำลังเข้ากะ (In Shift)"` muted ink status.
    - Invite Friends button -> `SocialService:PromptGameInvite(localPlayer)`.
- Keep all buttons/text styled with `Theme.luau` (`TextLink`, `PaperStrip`, `ThermalPaper`, `SketchBorder`, `>= 44px` hit height).

- [ ] Implement all UI additions in `TitleMenuController.luau`.

---

## Task 7 (`verifier`): Cross-File Static, Contract & Studio Prep Verification

**Files (Read-only across all repo files; writes only verification script under `.system_generated`/scratch):**
- Run Python/PowerShell checks:
  - Balanced delimiters (`()[]{}`) & Luau `do/then/function` block structure across all created/modified files.
  - Exact i18n parity check (`en.luau` == `th.luau`, zero missing keys across every `i18n.Translate` / `HasKey` call in `src/`).
  - Verify `UIPadding` never sits on a container holding `SketchBorder`.
  - Verify caption strings remain non-spoiler (`CaptionRegistry` / `i18n`).
  - Prepare comprehensive `Edit` + `Play` verification Luau snippet in scratch for coordinator to run via Roblox Studio MCP (`execute_luau` + `save_place`).
