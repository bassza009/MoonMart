# Round 2026-12-05: "Day N" label under the shift clock

The user's ask: show "Day N" when the shift starts, under the clock time, and design 3 variants. The decisions below were locked in a grill (7 questions).

## Locked decisions

1. **Duration:** the label shows big at shift start (about 3 s), then shrinks to a small label under the time and stays there all shift.
2. **When:**
   - The big label shows at 00:00, when PreShift ends and the clock starts (`ShiftStateService` → `ActiveShift`). That is when `NightPacing.SetNight` runs.
   - No label during PreShift (11:45).
   - No server change: the client reads `workspace:GetAttribute("ShiftNight")`.
3. **Text:**
   - Localized: TH "วันที่ 3", EN "DAY 3" (new i18n keys).
   - Thai glyphs always fall back to Roblox's Thai font, so only the digits and Latin letters take the variant's font.
4. **Modes:**
   - Endless: the big label shows again on every new night (4, 5, …), and the small label updates.
   - Tutorial: no label.
5. **Sound:** an existing `AudioConfig` cue per variant, with no new audio.
6. **Variants:**
   - **A — POS display:** a soot panel with a hairline border, a "NIGHT SHIFT 00:00-06:00" caption, "วันที่ 03" in RobotoMono, and a block cursor. Small form: muted mono text under the time. Sound: `SfxPosBeep`.
   - **B — Paper slip:** a taped, ruled paper strip with a red margin line and "วันที่ 3" in Kalam bold, slightly rotated. Small form: a small taped tag. Sound: `SfxPageFlip`.
   - **C — Blood stamp:** a dried-blood rubber stamp (SpecialElite) with a splatter and drips that slams in with a small shake. Small form: a bright-blood stamp on a soot backing. Sound: `SfxMetalGroan`.
7. **Preview:** static mockups first; build only the variant the user picks.

## Layout notes (`RulebookUIController`)

- The dome clock (`ShiftTimeHud`) sits top centre: y 12, height 86 (104 as built). `TimeClockReadout` is at y 54, and `ClosingStatusBadge` at y 86 (104 as built; closing hour only).
- Alert slips stack from `ALERT_STACK_TOP` (y 106; 124 as built).
- The small label needs about 20 px under the readout, so `ClosingStatusBadge` and the alert stack must move down by that much.
- GUI `AbsolutePosition` excludes the 58 px topbar inset, even in `IgnoreGuiInset` GUIs.

## Mockups

- [mockups/2026-12-05_day_n_mockups.png](mockups/2026-12-05_day_n_mockups.png): the live HUD in Play, with a temporary client GUI (no game code changed). Rows A/B/C; columns are big (shift start) and small (rest of shift).
- **Pick (2026-12-05):** variant B for the big label only. At shift start the paper slip shows, then animates falling off, and variant A's small mono text stays under the time. A's panel, B's small tag and all of C are not built.

## As built (2026-12-05)

- [mockups/2026-12-05_day_n_built.png](mockups/2026-12-05_day_n_built.png): 23:59 (no label), 00:00 (slip, alerts below it), then the small label after the fall. Taken from Play.
- **`src/shift/client/Controllers/DayLabel.luau`** (new):
  - `Build(timeHud, atmosphere, onRoomChanged)` adds the small label `DayLabelSmall` at y 84 in `ShiftTimeHud`. It uses RobotoMono at Body size (16), TubeMuted with a soot stroke, and shows "วันที่ 03" / "DAY 03".
  - `Show(n, withSlip)` builds the slip `DayLabelSlip`, a CanvasGroup at y 100 (214×72 ruled paper, red margin, Kalam bold "วันที่ 3"), plus a separate tape strip.
    1. The slip drops in over 0.35 s (Back out, rotation −9° → −2.5°) with `SfxPageFlip`.
    2. It hangs for 3.2 s.
    3. Then it falls over 1.1 s (Quad in, +340 px, rotation 24°, fading over the last 0.5 s), with `SfxPageFlip` at pitch 0.78. The tape fades where it was.
    4. The small label fades in 0.25 s after the fall starts.
  - Night changes inside the same slip window only refresh the text, so the phase change and the `ShiftNight` attribute can arrive in either order.
  - `Hide()` clears everything. `RefreshText()` runs on locale change.
- **`RulebookUIController`:**
  - `CLOCK_HUD_HEIGHT` 86 → 104 and `ClosingStatusBadge` y 86 → 104, to make room for the small label.
  - Show with the slip on the phase change into `ActiveShift`, and again on every `ShiftNight` change during `ActiveShift` (Endless). Not in the tutorial (`state.Mode == "tutorial"`). Hide in every other phase.
  - While the slip hangs, `dayLabelRoom` (slip bottom minus the HUD height) moves the alert stack (hazard and toast slips) below it. When the slip falls, the room goes back to 0 and the alerts slide back up over 0.35 s (`placeAlertHolder`). The falling slip switches to ZIndex 13, so it drops in front of the alerts (≤ 12).
  - The first build had the "Shift started (00:00)" toast covering most of the slip. The room push fixed that.
- **i18n:** `hud.day_label` = "DAY {n}" / "วันที่ {n}".
- **Studio:**
  - Pushed 2026-12-05 01:37 (backup: `studio_backup/2026-12-05_dayn_studio_before`, plus `round2/`).
  - A publish (v460) at 01:47 by someone other than this session includes it. Studio was then closed at 02:37.
- **Checked in Play (Normal, night 1):** slip at 00:00 → toast pushed to y 200 → fall at +3.2 s → toast back to y 124 → small "DAY 01" under the time, with no errors.
- **Not checked:**
  - The Endless re-show in video. The code path is the same `Show(n, true)`.
  - TH text in Play.
  - Compact (phone) layout.
  - In the last recording the clock HUD was missing from many frames, before the slip existed too. This looks like a capture artifact, not this change, but it was not confirmed before Studio closed.
