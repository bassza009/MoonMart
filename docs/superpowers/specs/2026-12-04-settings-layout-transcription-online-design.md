# MoonMart Design Spec: Transcription, Expanded Settings + Custom Layout, Online Room & Server Isolation, Codex Tab Cleanup

**Date:** 2026-12-04  
**Scope:** Four coordinated upgrades while keeping strict adherence to `src/shared/UI/Theme.luau` (handwritten ink, `DutyPaper`/`ThermalPaper`/`StripPaper`, `SketchBorder`, `TextLink`, `>= 44px` touch targets).

---

## 1. Audio & Voice Transcription System (`ระบบ Transcription`)

### Goal
Provide live, non-spoiler paper captions for spoken entity voice lines and key spatial/store horror audio cues, toggleable in Settings (`TranscriptionEnabled`, default `true`).

### Design
- **Caption UI (`src/shift/client/Controllers/AudioCaptionController.luau` + `AtmosphereAudioController.luau` hook):**
  - Renders `ScreenGui` `"MoonMartCaptionGui"` (`DisplayOrder = 18`, `IgnoreGuiInset = true`).
  - Anchored bottom-center clear of `BottomInventoryDock` (`~118px` above bottom on desktop, dynamically above dock/contextual bar on mobile — also controllable via the HUD Layout Editor as target `TranscriptionBox`).
  - Displays up to 3 stacked `ThermalPaper` / `DutyPaper` slips styled with `Theme.SketchBorder`, left ink/blood/amber accent bar (`LeftAccent`), and inner `TextLabel` padding (`UIPadding` on label only, never on bordered frame).
- **Triggers & Filtering:**
  - `AtmosphereAudioController:PlayVoiceLine(cueId, ...)` and `playClippedRuleSyllable` emit localized voice captions (e.g., `Shift Haunter: "..."`).
  - `AudioCue` / `PlayBackdoorKnockPattern` / key horror/store cues (`SfxBackdoorKnock`, `SfxDoorChime`, `SfxPowerOutage`, `SfxMicrowaveBeep`, `SfxStockroomVoice`, `SfxStockroomEcho`, `SfxDumpsterSlam`, `SfxHorrorStinger`) emit captions through a central `CaptionRegistry` table (`AudioConfig` cue metadata -> `i18n` key + channel category `Voice | Horror | Store`).
  - **Spatial distance gate:** Positional 3D cues only display a caption if camera/character distance `<= RollOffMax` (or `<= 75` studs default), preventing cross-map info leaks. Ambient loops (`AmbFluorescentHum`, footsteps, UI click/hover ticks) are excluded.
  - **No gameplay spoilers:** Captions describe only the sound heard (`[เสียงเคาะประตูหลังร้าน]`, `[เสียงร้องไห้ในห้องสต็อก]`) without revealing Mimic vs Real identities or rule penalties.

---

## 2. Expanded Settings, Full ProfileStore Persistence & Custom Button Layout

### 2.1 ProfileStore Persistence & Additional Settings
- **Expanded `Types.PlayerProfile.Settings` & `ProfileStoreService.luau` (`DEFAULT_PROFILE` + `migrateProfile`):**
  - Persist all client settings in `Profile.Settings`:
    - `Locale`: `"th" | "en"`
    - `LowDetail`: `boolean`
    - `BrightMode`: `boolean`
    - `ShadowsEnabled`: `boolean` *(new: controls `Lighting.GlobalShadows` unless `LowDetail` forces off)*
    - `CameraBob`: `boolean`
    - `Fov`: `number` *(new: `65..95`, default `70`)*
    - `MasterVolume`, `AmbienceVolume`, `SfxVolume`: `number` (`0..1`)
    - `Muted`: `boolean`
    - `Sensitivity`: `number` (`0.5..2.0`)
    - `InvertY`: `boolean` *(new)*
    - `SprintMode`: `"Hold" | "Toggle"` *(new, default `"Hold"`)*
    - `CrouchMode`: `"Toggle" | "Hold"` *(new, default `"Toggle"`)*
    - `CrosshairEnabled`: `boolean`
    - `TranscriptionEnabled`: `boolean` *(new, default `true`)*
    - `CustomHudLayout`: `{ Touch: { [string]: HudSlotTransform }, Desktop: { [string]: HudSlotTransform } }` *(new)*
- **Sync Remote (`Remotes.Shared.SaveSettings`):**
  - Client `SettingsPanel` debounces (`~0.35s`) non-cooldown setting changes and fires `SaveSettings` (`RemoteEvent`) to server; `ProfileStoreService` validates, clamps numbers/enums, saves into active session, and preserves local changes cleanly on `ProfileSync`.
- **Controller Wiring:**
  - `CameraAndMovementController`: applies base `Fov` dynamically (preserving crouch/sprint/pulse deltas and zoom tweens), `Sensitivity`, `CrosshairEnabled`, `CameraBob`, and `InvertY` (pitch delta inversion during active 1P gameplay, excluding menus/checkout/CCTV).
  - `AtmosphereAudioController`: combines `LowDetail` and `ShadowsEnabled` for `Lighting.GlobalShadows`, plus volume groups and `Muted`.
  - `InputController`: supports `SprintMode` (`Hold` vs `Toggle`) and `CrouchMode` (`Toggle` vs `Hold`) consistently across PC keys and Touch buttons.

### 2.2 Custom HUD Layout Editor (`จัดวางปุ่มเอง`)
- **Shared Store & Overlay (`src/shared/UI/HudLayoutStore.luau` + `src/shared/UI/HudLayoutEditor.luau`):**
  - Openable from **Settings -> Controls -> Customize Button Layout (`จัดวางปุ่มเอง`)** in both Lobby (`TitleMenuController`) and In-Shift (`RulebookUIController`).
  - Uses pure `Theme.luau` paper aesthetics: translucent `Soot` backdrop with faint graphite gridlines, `ThermalPaper` / `StripPaper` preview tiles for each HUD element with `Theme.SketchBorder`, drag handles, and a bottom `DutyPaper` control strip (`Scale -/+`, `Reset`, `Save & Close`, `Cancel`) built via `Theme.TextLink` / paper buttons (`>= 44px`).
  - **Editable Targets (`Touch` profile & `Desktop` profile separated cleanly):**
    - Touch controls: `Touch_Crouch`, `Touch_Sprint`, `Touch_Rulebook`, `Touch_QuickPing`, `Touch_Flashlight`, `Touch_Glasses`, `Touch_PutBack`, `Touch_Drop`, `HideExitButton`.
    - Shared HUD elements: `TodoCollapsedTab`, `EquipmentDock`, `AudioMuteBtn`, `TranscriptionBox`.
    - **Default vs Custom Positioning:** When a touch button has no custom entry, it keeps its responsive `UIListLayout` placement inside `CoreControlsCluster` / `ContextualActionBar`. Once customized, it detaches to direct screen-normalized `AnchorPoint(0.5, 0.5)` positioning (`XScale`, `YScale` + `UIScale`) inside `TouchHUDGui` so any button can be dragged independently anywhere on screen.
  - **Coordinate Contract:** Stores normalized `(XScale, YScale, Scale)` relative to viewport size (`XScale` clamped `0.04..0.96`, `YScale` clamped `0.08..0.94`, `Scale` clamped `0.70..1.40`), so layouts stay inside screen bounds across phone/tablet/desktop aspect ratios. Clicking **Reset** clears only the active device profile (`Touch` or `Desktop`).
  - **Consumer Integration:** `InputController`, `TodoPaperUIController`, `EquipmentViewController`, `AtmosphereAudioController` (mute button), and `AudioCaptionController` subscribe to `HudLayoutStore.OnChanged` and apply custom transforms whenever saved or reset.

---

## 3. Online System Overhaul & Dedicated Server per Shift

### 3.1 Eliminate Frozen Lobby Friends in Store (`CharacterAutoLoads` + Clean Isolation)
- **`src/shift/server/init.server.luau`:**
  - Set `Players.CharacterAutoLoads = false` on startup.
  - Players sitting in `TitleMenu` (or non-participants in a Studio single-instance test) do **not** have a physical `Character` in `Workspace`; any existing character is destroyed when returning to `TitleMenu` (`returnToTitleMenu` / `leaveShiftAlone`).
  - `player:LoadCharacter()` is called inside `startShiftSession` **only for `participants`** (then `CharacterAdded` positions them at `PlayerSpawn` tags and disables jump/climb). Result: non-participating friends in the lobby never stand frozen inside the store when you play Solo.

### 3.2 True Dedicated Reserved Servers (`TeleportUtil` + `OnlineRoomService` + `init.server.luau`)
- **`TeleportUtil.ReserveAndTeleportToShift` & `TeleportBackToLobby`:**
  - Target PlaceId resolves cleanly even in single-place development: `local shiftPlaceId = if Constants.PlaceIds.Shift ~= 0 then Constants.PlaceIds.Shift else game.PlaceId`, and lobby PlaceId falls back to `game.PlaceId`.
  - On live Roblox (`not RunService:IsStudio()`): launching **either Solo (`StartShift` / `StartTutorial`) OR Online Room (`StartRoomShift`)** calls `TeleportService:ReserveServer(shiftPlaceId)` + `TeleportAsync(shiftPlaceId, partyPlayers, options)` with `TeleportPayload` (`MatchId`, `Mode`, `Difficulty`, `PartyMode`, `HostUserId`, `PartyUserIds`, `PartySize`, `PreferredLocale`).
  - Server detects isolated shift instance via `game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0`:
    - Reads joining player `GetJoinData().TeleportData`, transitions immediately into `WaitingForPlayers`, loads only party members (with join grace timeout), and auto-starts the shift.
    - When exiting to lobby (`ReturnToMenu` / post-shift Return) in a Reserved Server, calls `TeleportBackToLobby` (normal non-reserved `TeleportAsync(lobbyPlaceId, {player})`) to place them back into a public lobby server instead of keeping them inside the shift server.
  - **Studio Fallback (`RunService:IsStudio() == true`):** Because Studio cannot run `TeleportAsync`, launches fall back smoothly in-place with strict participant isolation (`CharacterAutoLoads = false` -> only party characters loaded, non-participants remain characterless on TitleMenu).

### 3.3 Avatars, Friends-Only Lock & Friend Search (`OnlineRoomService` + `TitleMenuController`)
- **`OnlineRoomService.luau`:**
  - Add `FriendsOnly: boolean` to `InternalRoom` and serialized room snapshots.
  - Support `"CreateRoom"` payload `{ Difficulty, FriendsOnly }` (keeping backwards-compatible string `difficulty`), new `"SetFriendsOnly"` action (host-only), and server-authoritative check inside `"JoinRoom"`: when `room.FriendsOnly == true` and `player.UserId ~= room.HostUserId`, verify friendship via `pcall` `Players:GetPlayerByUserId(room.HostUserId):IsFriendsWith(player.UserId)` (or `player:IsFriendsWith(room.HostUserId)`), returning `(false, "FriendsOnly")` if false.
- **`TitleMenuController.luau` Online Page (pure `Theme.luau` paper UI):**
  - **Member Avatar Portraits:** Each member row inside `OnlineLobbyView` (and host preview on open room strips) renders a `36x36` square/framed `ImageLabel` loaded asynchronously via `Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)` with fallback tint and `SketchBorder` paper photo frame.
  - **Friends-Only Toggle:** Ink toggle link/strip (`สาธารณะ / เฉพาะเพื่อน`) visible on room browser creation and to the room host inside the room lobby.
  - **Search & Friends Directory:**
    - Paper search input (`TextBox` underlined with `Theme.SketchRule`) filtering both open room strips (by room `#ID` or host name) and the player's Friends list.
    - Async Friends feed (`Players:GetFriendsAsync` + `localPlayer:GetFriendsOnlineAsync()`) inside a ruled paper section showing friend avatar + name + status:
      - Friend in same server & open room -> 1-click **`Join Room`** `TextLink`.
      - Friend playing MoonMart in another public server -> **`Follow`** (`TeleportService:TeleportToPlaceInstance` when `PlaceId == game.PlaceId` and joinable; shows `"In Shift"` if in a private/reserved server).
      - Invite Friends button (`SocialService:PromptGameInvite(localPlayer)`) to invite Roblox friends into the lobby.

---

## 4. Remove Duplicate `Settings` Tab from Lobby Codex (`RulebookSections` & `TitleMenuController`)
- **`src/shared/UI/RulebookSections.luau` (`BuildTabs`):**
  - `BuildTabs` (used by `TitleMenuController.CodexPage` — shown in user's screenshot) renders **only `{ "Rules", "Index" }`**, removing the redundant non-functional third `"Settings"` tab since `TitleMenuController` already provides its own top-level `Settings` bookmark tab. Adjust 2-tab spacing cleanly inside the `346px` notebook page (`2 * 136 + 12 = 284px`).
- **`BuildBookmarkTabs` (in-shift `RulebookUIController`):**
  - Keeps all 3 icon tabs `{ "Rules", "Index", "Settings" }` unchanged so players mid-shift can still edit Settings, Custom Layout, Unstuck, and Exit cleanly.
