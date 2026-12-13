# Store lighting, power, walls and footsteps

Implemented in the MoonMart Studio place and matching local Luau sources, 2026-11-26.

## Behavior

- Eight independent lighting zones: existing six switches plus FreezerWall and MicrowaveCorner. Each controls every fixture and furniture light assigned to its zone. Visible Neon tubes and Light emitters switch together. Power restoration and blue/red lighting modes preserve manual switch state.
- Blackout lasts until the breaker is reset or the shift ends. Cashier service, dialogue choices, microwave operations and CCTV are blocked while power is out. Active cooking and customer patience use a paused power clock. A cooking order resumes its remaining time on restoration.
- Live CCTV exits on power loss. Dead spectators see an opaque offline screen, with Leave shift retained; the feed resumes when power returns.
- The 22 rectangular plaster wall panels now use flat Part surfaces and one tiled plaster MaterialVariant. Their positions, dimensions and collision flags match the original panels. Originals remain in ServerStorage.WallRepairBackups. The edit script is model/store/studio/repair_wall_surfaces.luau.
- Replaced generic shoe recordings with Creator Store tile impacts. Walk/crouch use asset 135712042029119; sprint uses 106319783012941. Updated both AudioConfig and SoundService.MoonMartAudio overrides. Lowered volume, reduced pitch variation and shortened impacts to 0.30/0.21 seconds with a 25 ms tail fade.

## Audio sources

- [Tile footstep 1 — TheAngelMGR](https://create.roblox.com/store/asset/135712042029119), free Creator Store Audio, loaded duration 0.4245 seconds.
- [Tile footstep 4 — TheAngelMGR](https://create.roblox.com/store/asset/106319783012941), free Creator Store Audio, loaded duration 0.2938 seconds.

## Verification

- All 53 local shift/shared Luau sources compile.
- Studio boots 13 server modules and 11 client modules without runtime errors in the test log.
- Temporary integration harness: tests/studio/StoreSystems.server.luau and StoreSystems.client.luau. 25 server checks and 15 client checks passed. Temporary Script/LocalScript instances were removed from the Edit DataModel afterward.
- Checked all eight zones on server and client, including blue/red/normal modes, outage and restoration. All 31 gameplay light emitters returned after switching their zones back on.
- Interrupted an active five-second microwave order with a blackout longer than the cook duration. It stayed Heating, then finished only after the remaining powered time elapsed.
- Confirmed cashier and microwave server rejection during outage, CCTV denial and forced exit, dead spectator feed recovery, and walk/sprint/crouch audio playback and cleanup.
- Visually inspected the repaired staff doorway wall and the opaque CCTV offline screen. All 22 repaired wall transforms, sizes and CanCollide values match their backups.

The automated audio checks confirm loading, playback and timing; they do not substitute for listening in the player's audio setup. This pass used Studio solo, not a multi-client session.
