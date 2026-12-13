# Round 2026-12-05: product-ad posters + Now Hiring on the front glass

**Request (user, Thai, via /grill-me):** act as an expert poster designer and make 5 product-ad posters plus 1 job-recruitment poster. Hang them around the store. The recruitment poster goes on the glass near the shop door.

**Background:** this set already exists.
- 2026-11-30: the posters session made 6 posters at the user's request (`model/props/posters/ads/`, 768x1024 PNG, overview `posters_overview.png`). Source is `ads/src/posters.html` + `render_posters.py`, rendered with headless Edge.
- 2026-12-04 (docs/18 side task): the posters were uploaded and approved by moderation.
- A wall dry run is in `ads/src/hang_spots_dryrun.txt`, but nothing was hung. On 2026-12-05 Studio had none of these images in `workspace`.

| Poster | Decal | Image |
|---|---|---|
| Moon Slush | 85430584842433 | rbxassetid://123025957312573 |
| Noodle Cup | 140482419625242 | rbxassetid://109890684056341 |
| Ice Cream | 109750186372564 | rbxassetid://90332763171336 |
| Night Fuel (energy drink) | 131862020367715 | rbxassetid://93928933027897 |
| Hot Toastie | 109293991536906 | rbxassetid://70432697091900 |
| Now Hiring (night shift) | 81252365379174 | rbxassetid://130866293162157 |

## Locked decisions (grill, 5 questions, all recommended answers accepted except Q1)
| # | Topic | Decision |
|---|---|---|
| 1 | Artwork | **Use the 6 existing posters as they are.** No redesign and no new uploads. (I recommended a designer pass; the user chose as-is.) Moon Slush and Ice Cream stay, even though `ProductsConfig` has no slush or ice cream product. |
| 2 | Hiring spot | Front glass **north pane, right next to the 24H sign by the sliding door** (`GlassNotice_24H` at z 24.55). It sits between the pane's two transom bars (y 4.05 and 9.0), so the poster fits in y ≈ 4.3–8.8 at about z 19.5–23.3. |
| 3 | Hiring facing | **Faces the street**, taped on the inside of the glass like a real shop. From inside, the clerk sees white paper with a faint, left-right mirrored print showing through. No frame; tape strips at the corners. |
| 4 | Ad spots | **Near each product (point of sale)**, not the 12-04 west-wall dry run. Ice Cream at the freezers, Moon Slush beside the Slurpee machine, Hot Toastie and Noodle Cup around the hot-food / microwave corner, Night Fuel by the counter. I find clear spots, **send screenshots, and hang them only after the user OKs**. |
| 5 | Mount style | **By surface:** on walls, a frame like the 3 existing west-wall posters (`Poster_*_Frame` + `_Face`, ~0.28 border). On the counter front or a machine/fridge side, a flat sticker with no frame. |

## Settled without asking (standing rules / evidence)
- **Both stores:** `MoonMartGreybox` and `TitleBackdropStore` (+800 X), as with every store prop. The title-screen exterior shots (`TitleMenuController.exteriorShots`, cameras at x 34–51 looking at z 10–32) look through the front glass right where the hiring poster goes.
- **No uploads needed:** all 6 decals are already approved.
- **Saving the place:** ask the user first.
- **Back up anything moved or replaced** (`ServerStorage`).
- **Window Haunter:** the WindowWatcher event stands outside `FrontGlass_PaneSouth` (`EventDirectorService`). The hiring poster is on the north pane, so it doesn't hide that scare. `ShiftHaunterPlacement.FindWindowSpot` can use any front pane. The poster covers ~3.4 of the north pane's 46 studs, so a sighting can only rarely land behind it.
- **Don't cover more glass:** only the hiring poster goes on the front glass. Keep the rest of the windows clear for the outside scares.

## Built (2026-12-05, user OK'd the preview)
Script: `model/props/posters/ads/src/hang_ad_posters.luau` (Edit datamodel; `TARGETS` picks the stores). Output: `<store>.MainStoreDesign.AdPosters`, one `AdPoster_<Key>` Model per poster with attributes `PosterDecalId` and `Kind`. Preview shots: `model/props/posters/screens/ad_preview_*.jpg`.

| Poster | Kind | Spot (Greybox coords) | Face size |
|---|---|---|---|
| Now Hiring | glass | Paper at x 26.845 (0.03 inside the glass), z 21.915, y 6.525. Fits between FrontMullion_20 and GlassNotice_24H. Front GUI LightInfluence 0.35 / Brightness 1 so it reads from the dark street. Back GUI is mirrored (negative `ImageRectSize`) at ImageTransparency 0.84. 4 tape strips. | 2.903 × 3.87 (narrowed to fit the 3.37-stud gap) |
| Ice Cream | frame | Stockroom_SouthWall (24.7, 6.8, −19.6), facing +Z, in the nook east of FreezerUnit_3. Seen at the end of the window-bar walkway from the door. | 3.3 × 4.4 |
| Moon Slush | frame | Wall_South (25.525, 6.6, 50), facing −Z, between the hutch header (x ≤ 24.28) and FrontMullion_50 (x ≥ 26.75). At x 25.2 / 3.4 tall, the ALL CAFÉ header hid its title. | 2.025 × 2.7 |
| Night Fuel | sticker | Counter SegEastCorner panel, x 23.6, clear of the umbrella stand (x ≥ 25.15). | 1.5 × 2.0 |
| Hot Toastie | sticker | Counter SegMidWest panel between the two impulse racks, x 14.35 (in front of POS 1). | 1.5 × 2.0 |
| Noodle Cup | sticker | Counter WestHideCubby apron panel, x 6.85. | 1.5 × 2.0 |

- **Stickers:** on the panel face z 35.61 (sticker centre 35.598). The panels have CanQuery off, so raycast and overlap checks don't see them; I checked the geometry by hand.
- **TitleBackdropStore:** every reference part sits at exactly +800 X, so the copy is the Greybox folder shifted by +800.
- **Pre-existing artifact (not from the posters):** seen from outside, the clear water-bottle shells on RetailShelf_3 (`Realistic_ClearShell`, T 0.45) draw over opaque things in front of them: the poster and the black FrontMullion_20. They are visible straight through the front glass.

## Store facts found
- **Front door:** `InteractiveDoors.FrontDoor_Sliding` at x 27, z 26.2–33.8 (centre 30).
  - `FrontGlass_PaneNorth` runs z −20…26 (bars at y 4.05 and 9.0).
  - `FrontGlass_PaneSouth` runs z 34…50 (bar at y 9.0), with the cashier counter behind it.
- **Freezer wall:** `FreezerUnit_1..3` at z ≈ −17.4, x −16…22.7. The headers say DAIRY (x −9.5) and ICED COFFEE (x 16.2).
- **Hot food:** `HotFoodHutch_Upgrade` at x 8–24, z ≈ 48, along the south wall. `SlurpeeMachine` is at (22.6, 4.5, 48.0); `MicrowaveOven` is around x 10–12.
- **Counter:** `CashierCounter_Station` centre (14, 2.5, 40.4), size 24.9 × 10.9, with its front facing north at z ≈ 35.6.
- **Aisles:** shelves at x −7.5 / 3.5 / 14.5. The hanging signs read SNACKS / BAKERY / HOT FOOD.
- **West wall:** `WestWall_FlagshipFeature` already holds the user's 3 posters, at z −5.8, 10.0 and 41.2.
