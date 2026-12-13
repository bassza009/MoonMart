# Cream and brown counter implementation plan

**Goal:** Refine the existing L-shaped checkout with cream as the dominant color and physically supported equipment, as approved by the user.

**Architecture:** Preserve the detailed live Studio station, including two POS lanes, interaction anchors and customer paths. Apply an idempotent scene repair with an archived original, and resolve customer product heights against the actual countertop.

**Tech stack:** Roblox Studio, Luau, existing MeshParts and surface displays.

## Scope and accepted design

- Cream cabinet faces and matte cream worktops, brown wood trim and recessed plinth.
- Fill the measured 0.33-stud gap below the cabinet without changing its working height.
- Put the cashier floor mat on the floor and provide real support/contact for QR stands and scanners.
- Keep the existing checkout lanes and all functional screen content.
- Customer products must touch the actual worktop. UI layout is outside this pass.

## Tasks

- [x] Save a reversible scene baseline; recolor structural surfaces by role rather than multiplying their existing black atlas.
- [x] Add a floor-supported plinth, QR/scanner bases and small glass clamps; align the mat and accessory groups with their supporting surfaces.
- [x] Replace fixed product placement height with a downward query restricted to countertop surfaces; retain contact shadows.
- [x] Verify original lane tags and anchors, countertop contacts, body-floor continuity, source compilation, product placement after changing tabletop height, and front/clerk-side screenshots.
- [x] Remove temporary test objects, save the place and record final results.

Source files: model/store/studio/refine_counter_cream_brown.luau and src/shift/server/Services/NpcDirectorService.luau. The older full-station Blender source and newer six-mesh hutch export are different models, so neither is imported over the live detailed station.

## Verification results

- Reversible original: ServerStorage.CounterBeforeCreamBrown_20261127, with tags removed from the archive to prevent gameplay registration.
- Eight support parts added. Both plinths contact the floor at Y=0.04. The mat sits 0.003 studs above the floor to avoid flicker; both QR signs and scanners touch their supports within 0.000001 stud.
- Original CashierPoint_1 and CashierPoint_2 lane attributes, tags and positions retained. Functional surface displays retained.
- Added CounterSurface.luau to resolve worktop height. Old navigation height was 3.06; measured top is 3.55063 studs.
- CounterPlacement.spec.luau passed with bento, water bottle, cup noodles and soda across both lanes. It also checks missing-surface fallback and follows a temporary 0.7-stud worktop height change. Temporary models and probe module removed by the test.
- All four changed/new Luau implementation and test files compile. Front and clerk-side screenshots inspected in Studio.
- Reapplying the scene repair produces no position drift. Final check found no test product models or probe module. The new sources match their Studio copies, and the game boots its 13 server and 11 client modules successfully.
