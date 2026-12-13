# Round 2026-11-29 (b): pocket items, Robux shop, the Index and the two-section rulebook

Locked with the user through a grill-me interview on 2026-11-29 (22 questions). Build what this file says; don't re-ask these points.

User's request: items on the title-screen notebook that can be taken into a shift, bought with Moon Coins and with Robux; an Index as another section of the notebook; the rulebook reworked into a Rules section and an Index section.

## What the code does now
- **Title notebook** (`TitleMenuController`, in the shift place): tabs Shift / Shop / Codex / Tutorial. The Codex page lists the 5 endings and the 13 rule titles.
- **Shop** (`Lobby.ShopAction`, handled in `src/shift/server/init.server.luau` → `ProfileStoreService:BuyShopItem/EquipShopItem`): every item is a one-time permanent buy.
  - `Flashlight_Pro` 180: brighter beam.
  - `ThaiAmulet` 250: absorbs 1 strike per shift (`StrikeService:AddStrike`).
  - `EnergyDrink` 90: owners get 1 can every shift forever.
  - Titles.
  - `src/lobby/server/Services/ShopCodexService.luau` (BuyItem/EquipItem) belongs to the separate lobby place and isn't what the title notebook calls.
- **In a shift** (`InventoryService:GrantStarterLoadout`): owned Pro flashlight and energy drink go straight into the 2 hand slots (`Constants.MaxEquipmentSlots = 2`). These are the same slots as the stand flashlight, glasses, mop, broom, crates and bags. The drink is used from the hand: 1.32× speed for 20 s.
- **Coins:** a cleared Normal shift pays roughly 200–300 (ending base + duty bonus ≤140 + grade bonus) × difficulty (Normal 1.0, Endless 1.25, Nightmare 1.6). A shift is about 9 minutes.
- **No Robux** anywhere (no MarketplaceService, no ProcessReceipt).
- **Profile:** `Codex.RulesDiscovered` is set when you get a strike. `Codex.NpcsEncountered` and `Codex.LoreNotes` exist, but nothing writes them.
- **In-shift rulebook** (`RulebookUIController`, R/Tab): one duty-paper page with the 13 numbered rules. It's locked until the rules sheet (`RulesPickup`) is picked up.
- **Rooms:** up to 4 players (`Constants.MaxRoomPlayers`). Strikes reset to 0 at the start of every night (`StrikeService:ResetForNewShift`). Surviving multi-night runs keep inventory (`preserveContinuation`).
- **Free keys:** 3, 4 and 5 (1 and 2 select the hand slots).

## A. Items and the pocket
1. **Ownership: mixed.**
   - The in-shift items are consumables. You hold a stock count in your profile, and each use spends one.
   - The upgrades `Flashlight_Pro` and `ThaiAmulet` stay one-time permanent buys, unchanged.
   - `EnergyDrink` becomes a consumable. Every profile that owned the old permanent drink gets **5 cans** once, and the old ownership is removed.
2. **The pocket is separate from the 2 hand slots.**
   - It has **2 slots**, plus a **3rd slot from a Robux game pass** (section B).
   - Each slot holds one item type. Up to **3** energy drinks, rice bowls or incense sticks fit in a slot; the lucky cat and the yantra are **1** each, since each works once per night anyway.
   - A type can fill only one slot.
3. **The 5 consumables:**

   | Item | Use | Effect |
   |---|---|---|
   | Energy drink (`EnergyDrink`) | press | 1.32× walk speed for 20 s. As now; drinking again resets the timer to 20 s, and the boosts don't stack. |
   | Ghost rice bowl (`GhostRiceBowl`, ชามข้าวผี) | press | Sets a bowl of rice on the floor where you stand. Any ghost **chasing anyone** within 40 studs stops chasing, walks to the bowl and eats for 8 s, then goes back to its old target. If nothing is chasing when it's placed, the bowl waits up to 60 s for the first chase to start. One bowl feeds one ghost once, then it's gone. The current chasers are the body-bag corpse (`BodyBagGhost`) and the red-light Haunter (`RedLightHunt`). |
   | Incense (`Incense`, ธูป) | press | Plants a lit stick where you stand. For 45 s, every anomaly within 25 studs of it glows for **every** player, without glasses. It reveals the same set the anomaly glasses reveal. |
   | Lucky cat (`LuckyCat`, แมวกวัก) | automatic | Spent at the start of the night. If you're alive at dawn, that shift's payout is ×1.5. Index rewards aren't multiplied. If you die, it's lost. |
   | Yantra (`ReviveYantra`, ยันต์คืนชีพ) | automatic | Stops **any** elimination: the 3rd strike or an instant kill such as the red-light Haunter's catch. You come back with 2 strikes. (Q21 offered a black screen, a respawn at the shift-start spawn and the killing ghost dropping you as a target; the user answered with their own wording, so those details are a proposal.) It works **once per night**: after it fires, you can die normally for the rest of that night. In a multi-night run it **re-arms at the start of each new night**. It's spent when the run ends, if it fired at least once. If it never fired and you survived, it goes back to stock. The amulet absorbs a strike first; the yantra only steps in at elimination. |

   The temple bell was proposed and cut. The salt pouch was replaced by the rice bowl.
4. **Coin prices** (the user doubled the first proposal): energy drink **80**, incense **100**, rice bowl **120**, lucky cat **160**, yantra **600**. Pro flashlight 180 and amulet 250 are unchanged.
   - The lucky cat is a deliberate gamble: on a ~240-coin Normal shift, +50% (~120) doesn't cover its 160. It only pays off on big or Nightmare shifts. The user chose to keep it that way.
5. **Losing items:**
   - Items leave your stock only when used.
   - Alive at dawn: leftovers go back to stock, or stay in the pocket for the next night of a continuing run.
   - Eliminated with nothing left to save you, or leaving the game mid-shift: everything still in the pocket is lost.
6. **Co-op:** pocket items are personal. They can't be dropped, given or traded.
   - The drink, the lucky cat and the yantra affect only their user.
   - The incense glow and the rice bowl lure help the whole team by nature.
7. **Use:** keys **3 / 4 / 5** use the matching pocket slot at once.
   - The hand raises the item for about 0.6 s (drink, set the bowl down, plant the incense), then returns to whatever it held.
   - A small pocket strip on the HUD shows each slot's icon and count. Mobile gets tap buttons.
   - You can't use pocket items while hiding, during a jump scare or cutscene, or while dead.
8. **New players:** finishing the tutorial the first time gives 1 energy drink, 1 rice bowl and 1 incense. They're put in the pocket for the first shift. The tutorial itself has no pocket.

## B. Robux
1. **What Robux buys:**
   - Developer products: Moon Coin packs, and direct bundles of the same consumables.
   - One game pass: the 3rd pocket slot.
   - Nothing is Robux-only except that slot.
   - Permanent upgrades (Pro flashlight, amulet) and titles are **coins only**.
2. **Prices:**

   | Kind | Product | Robux |
   |---|---|---|
   | Dev product | 500 Moon Coins | 49 |
   | Dev product | 1,500 Moon Coins | 129 |
   | Dev product | 4,000 Moon Coins | 299 |
   | Dev product | Energy drink ×3 | 19 |
   | Dev product | Incense ×3 | 25 |
   | Dev product | Ghost rice bowl ×3 | 29 |
   | Dev product | Lucky cat ×1 | 15 |
   | Dev product | Yantra ×1 | 49 |
   | Game pass | 3rd pocket slot | 149 |

   Correction given during the interview: after the coin prices doubled, the direct bundles work out cheaper per coin than the 49 R$ pack (about 10 coins/R$) and dearer than the 299 R$ pack (about 13.4 coins/R$). The user accepted the numbers. They live in config, so they're easy to retune.
3. **Buying happens only in the title notebook.** There are no purchase prompts in a shift, not even a "revive for Robux" offer when you're eliminated. Dead players go to CCTV as now.
4. **Creating the products and the pass is outward-facing.** Ask the user before creating anything on Roblox. Until the IDs are in config (0 = missing), the Robux buttons stay hidden.

## C. The Index
1. **Four categories, 42 entries.** The endings move here from the Codex page; items aren't listed.

   | Category | Entries |
   |---|---|
   | Ghosts (10) | `Ghost_MimicCustomer`, `Ghost_UnblinkingStare`, `Ghost_StockroomStalker`, `Ghost_BackdoorKnocker`, `Ghost_RelicSeeker`, `SpecialGhost_LensPhantom`, `SpecialGhost_FreezerWraith`, `SpecialGhost_AnomalousCorpse`, `SpecialGhost_FormerManager`, and the Shift Haunter |
   | Events (15) | every `EventsConfig` event |
   | Customers (12) | 6 `Normal_*` and 6 `Special_*` from `NpcsConfig` |
   | Endings (5) | `ShopAndCodexConfig.Endings` |
2. **Three stages for each ghost, event and customer page:**
   - **Not seen:** a black silhouette and "???".
   - **Seen:** name, picture and story. The survival section shows "???". The user's words: an entry you met the first time and didn't survive keeps its way to survive hidden.
   - **Survived:** the "how to survive" section opens, with the related rule number in red.
   - Endings stay as they are now: unlocked when reached, or title-only in muted ink.
3. **What counts:**
   - **Seen** means you actually saw it: the subject was in your line of sight on screen, through a CCTV feed or through the peephole, or it targeted you. An event counts as seen if it happened while you were alive.
   - **Survived** means the event or encounter ended with you alive and without a strike or death from it.
   - A friend's encounter doesn't count for you.
4. **What a page shows:**
   - A taped Polaroid with a live 3D `ViewportFrame` of the in-game model, turning slowly. No image uploads. Events use their existing event-card icon.
   - The name.
   - A danger rating: ●○○ strike only, ●●○ strike plus chase or lunge, ●●● can kill.
   - The story, 2–3 handwritten lines.
   - How to survive, and the related rule number.
   - "Seen N times · survived N".
5. **Rewards:**
   - The first time you see an entry: **+20 coins**.
   - The first time you survive it: **+50 coins**.
   - Both are paid with the shift summary.
   - Surviving every entry in a category earns a free title for that category; for endings, reaching all five earns it. Claude writes the title names.
6. **Notifications:**
   - No pop-ups during a shift, so the scares stay intact.
   - Pages in the book update at once, and the Index bookmark gets a small red dot.
   - The end-of-shift summary has a "New entries" section with the new seen and survived pages and the coins they paid.

## D. The notebook and the rulebook
1. **Title notebook:** the Codex tab becomes **"Rulebook" (สมุดกฎ)**. Inside, two paper bookmarks switch between the **Rules** and **Index** sections. The top bar still has 4 tabs: Shift / Shop / Rulebook / Tutorial.
2. **The in-shift book** (R/Tab, unlocked by the rules sheet as now) has the same **Rules | Index** sections. Build it from the same component as the title notebook's Rulebook page, so the two look and behave the same. The Index in a shift is read-only.
3. **The Shift page** gets a **"Tonight's pocket" (กระเป๋าคืนนี้)** row next to the start button: 2 slots, and a 3rd that shows a padlock and "149 R$" until the pass is owned.
   - Tapping a slot picks an item from stock and a count (max 3, or 1 for the cat and the yantra).
   - It remembers the last set and refills it automatically when the stock allows.
4. **The Shop page** sells the consumables with "In stock × N", a coin buy (1 piece) and a Robux bundle buy. Permanent upgrades and titles stay as they are.

## E. Assets and text
1. **Models:** the rice bowl, incense stick, lucky cat and yantra are new realistic Thai-style Blender models, made the same way as the store props (`model/`). Each is uploaded as one permanent Model asset; **ask before uploading**. The energy drink already has a model. Shop and pocket icons are ViewportFrames of the same models.
2. **Text:** Claude writes all new strings straight into `th.luau` and `en.luau`, with no review pass first:
   - item names and descriptions;
   - the 42 Index stories and survival tips;
   - the danger labels;
   - the category titles;
   - the UI labels.

   Survival tips describe the mechanics as they really are in the code.

## Consequences (no need to ask)
- **Profile schema v2** (`ProfileStoreService`, `Types.PlayerProfile`):
  - New fields:
    - `Consumables {Id: count}`;
    - `PocketLoadout { {Id, Count} }`;
    - `InPocket` (the pocket of the shift in progress);
    - `Index { Seen {Id: n}, Survived {Id: n} }`;
    - `IndexRewardsPaid`;
    - `ProcessedReceipts`;
    - `GiftedStarterPocket`.
  - Migration: an old `OwnedItems.EnergyDrink` becomes `Consumables.EnergyDrink += 5`.
  - The old `Codex.NpcsEncountered` and `Codex.LoreNotes` stay as they are; nothing reads them.
- **Pocket bookkeeping:**
  - At shift start the chosen items move from `Consumables` into `InPocket`.
  - Alive at dawn: they move back.
  - Eliminated, or `PlayerRemoving` during an active shift: `InPocket` is cleared.
  - If a profile loads with a non-empty `InPocket` and no live shift (a server crash), the items go back to stock, because a crash isn't the player's fault.
- **Purchases:** `MarketplaceService.ProcessReceipt` is idempotent through `ProcessedReceipts`, the usual ProfileStore pattern. Slot 3 is checked with `UserOwnsGamePassAsync` at join and on `PromptGamePassPurchaseFinished`.
- **The energy drink leaves the hand slots:** remove it from `GrantStarterLoadout`'s hand slots and from `ShopAndCodexConfig` as a StarterTool. `EquipmentConfig.EnergyDrink` stays only as the viewmodel for the drink animation.
- **The lucky cat** multiplies only `EndingService`'s `totalCoins`.
- **Index subjects that never spawn** in the current build stay in config with `Enabled = false` until they do, so they don't block a category title. Check each of the 10 ghosts in a real shift first: the mimic, the stockroom stalker, the relic seeker and the freezer wraith may not spawn yet.
- **Seen detection** runs on the client: a camera-ray check on models carrying an `IndexId` attribute, plus the CCTV and peephole views. It sends a rate-limited remote, and the server accepts it only while that subject is active and the player is a living participant. The server records survival when the event or encounter ends.
- **Shared files:** the Game QA session also edits `src/`. Coordinate before touching `InventoryService`, `StrikeService`, `EndingService`, `ProfileStoreService`, `TitleMenuController`, `RulebookUIController` or `init.server.luau`.
- **New configs:** `ConsumablesConfig` (items, effects, stack caps, coin prices, Robux bundle product IDs), `MonetizationConfig` (coin packs, the slot-3 pass ID) and `IndexConfig` (entries, category, danger, related rule, model source, Enabled). All text goes through i18n keys.

## Build order
Each package: code + Studio push (3-way check, other tools' edits kept) + Play-test, then the user saves.
1. **Data and the coin shop:**
   - profile schema v2 and the migration;
   - `ConsumablesConfig`;
   - buying with coins;
   - the Shop page showing stock.
2. **The pocket in a shift:**
   - pocket state;
   - keys 3/4/5 and the mobile buttons;
   - the HUD strip;
   - the drink moved to the pocket;
   - incense, rice-bowl lure, lucky cat and yantra;
   - the keep/lose rules;
   - the tutorial gift.

   Simple stand-in models until package 5.
3. **The notebook:** the Shift page's pocket picker, and Codex → Rulebook with the Rules | Index sections shared with the in-shift book.
4. **The Index:**
   - `IndexConfig` and the 42 entries' text;
   - seen and survived tracking;
   - Polaroid pages;
   - rewards and category titles;
   - the "New entries" section in the shift summary and the red dot.
5. **Item models** (remodel session, can run alongside 2–4): the 4 Blender models; upload after the user's yes, then swap them in.
6. **Robux:** after the user's yes, create the 8 developer products and the 1 game pass, then add ProcessReceipt, the slot-3 pass check and the IDs in config, and test with Studio test purchases.

## Status
- 2026-11-29: designed.
- **Package 1 (2026-11-29): pushed to Studio, play-tested, and saved in place version 374.**
  - **New** `src/shared/Config/ConsumablesConfig.luau`:
    - the 5 items with coin prices, `MaxPerSlot`, `Use`, effect `Params` and `RobuxBundle {Count, Robux, ProductId = 0}`;
    - `Pocket {BaseSlots 2, MaxSlots 3}`;
    - `LegacyEnergyDrinkCans 5`;
    - `TutorialGift`.
  - **Profile schema v2** (`Types.PlayerProfile`, `ProfileStoreService`):
    - The new fields are `Consumables`, `PocketLoadout`, `InPocket`, `Index {Seen, Survived}`, `IndexRewardsPaid`, `ProcessedReceipts` and `GiftedStarterPocket`.
    - `migrateProfile` runs on every load, after `Reconcile` and for the Studio mock:
      - It fills any missing tables.
      - v1 → v2: `OwnedItems.EnergyDrink` becomes 5 cans, and an equipped drink switches to the Pro or standard flashlight.
      - It puts any leftover `InPocket` back in stock.
  - **Buying:**
    - New `BuyConsumable` (coins, one piece per buy) and `GetConsumableCount`.
    - `BuyShopItem` routes consumable ids to it, so the existing `Lobby.ShopAction "Buy"` handler in `init.server.luau` is unchanged.
    - `EnergyDrink` was removed from `ShopAndCodexConfig.ShopItems`.
  - **The notebook's Shop page** (`TitleMenuController`):
    - It opens with the "Shift supplies (used up)" section: each row has the name, description, a "Buy (price)" text link, and "In stock ×N" under the link.
    - Then the "Permanent gear" section.
    - Fixes found in testing:
      - The shop list now sorts by `LayoutOrder` (it was Name, which put the supplies last and in alphabetical order).
      - A purchase no longer throws the list back to the top: the scroll position is restored once the rebuilt canvas has grown back.
  - **i18n** (th/en): the 4 new items' names and descriptions, the energy drink's corrected description (speed, not stamina), `menu.in_stock` and the two section labels.
  - **Pushing:**
    - Studio's copies of the 6 shared files matched the repo apart from this package, so they were pushed whole.
    - Studio's `TitleMenuController` has another tool's older loading-screen version (floating motes, red bar, room host label), which the repo replaced and hasn't pushed. The push is Studio's copy plus only this package's 6 inserts (`studio_backup/2026-11-29_before_pocket_pkg1/push/`).
    - Pre-push copies: `studio_backup/2026-11-29_before_pocket_pkg1/`.
  - **Checked in Play** (Studio runs the in-memory mock profile; the ProfileStore package isn't installed):
    - both sides boot 13 modules with no errors;
    - a new profile loads as v2 with every field;
    - coin buys are refused when short, deduct the right amount and add stock, and a bogus id is refused;
    - the migration was run on fake v1 data: 5 cans once (not again on a second load), Pro flashlight restored, the crash pocket returned, junk ids dropped;
    - the shop page in EN and TH: order, stock counts, buying mid-list keeps the scroll, and Thai text fits.
  - **Known gap until package 2:** the drink can no longer be used in a shift. `InventoryService` still looks for the old permanent ownership, which the migration removes, so bought stock waits for the pocket. (Closed by package 2.)
- **Package 2 (2026-11-30): pushed to Studio, play-tested, and saved in place version 380.**
  - **Server, new** `PocketService.luau`:
    - **Pocket state.** `BeginNight` and `ResetForNewShift`. `OnShiftEnded`: alive at dawn → "Dawn", everyone else loses the pocket. `OnLeaveShift`: mid-night → lost, after dawn → back to stock; a server shutdown gives the items back.
    - **Using items.** `UseSlot` (only in ActiveShift, alive, not hiding, 0.7 s cooldown).
    - **Yantra.** `TryYantraSave`: once per night; black screen, then a random `PlayerSpawn` pad.
    - **Lucky cat.** `GetPayoutMultiplier`.
    - **Rice bowl.** `ClaimBowl` / `FinishBowl` / `ReleaseBowl`.
    - **Mirroring.** The profile's `InPocket` mirrors the live pocket; a yantra that already fired is left out of it.
    - **HUD data.** The player attribute `Pocket` (JSON: Id, Count, State = Active/Armed/Spent).
    - **3rd slot.** `GetSlotCount` reads the player attribute `HasPocketSlotPass`; package 6 will set it from the game pass.
  - **Server, edits:**
    - `Remotes`: new `Shift.PocketAction`.
    - `ProfileStoreService`:
      - `OnBeforeRelease` hooks, so the pocket is settled before the last save;
      - `SetPocketLoadout(player, slots, maxSlots)` for package 3's picker (clamps to `MaxPerSlot`, one type per slot, the slot count);
      - the tutorial gift in `MarkTutorialCompleted`.
    - `init.server.luau`:
      - `PocketService` is registered;
      - `ResetForNewShift` runs first in `resetAllShiftServices`;
      - `BeginNight` runs after the reset for "shift" sessions;
      - `OnLeaveShift` runs in `leaveShiftAlone` and `PlayerRemoving`;
      - new `ShopAction "SetPocket"`.
    - `InventoryService`: the drink is out of the hand slots; new `ApplyEnergyBoost`, which resets the 20 s timer.
    - `StrikeService`: at the elimination point, the yantra save (strikes → 2), otherwise `LosePocket`. Instant kills go through the same point.
    - `EndingService`: `OnShiftEnded` before the payout; each player's coins × `GetPayoutMultiplier`; the summary carries `LuckyCatMultiplier` and that player's `TotalEarned`.
    - `ShiftStateService`: each Endless night re-arms the yantra.
    - `BodyBagGhost`, `RedLightHunt`: the rice-bowl lure.
      - While lured: no catches.
      - While eating: the body bag's chase clock waits.
      - Then the old target again.
      - The body bag still stops at shut doors (`doorInTheWay`) and won't eat through one (`doorRay`). Checked with the Game QA session.
  - **Client:**
    - New `PocketController.luau`:
      - the pocket tags above the hand slots (key, short name, count or state), keys 3/4/5, and a tap on a tag;
      - the yantra black screen;
      - the incense reveal, the same as the glasses pass for anything within the radius, with an orange highlight.
    - `AnomalyAura`: hidden anomalies with `IncenseRevealed` show the full aura.
    - `init.client.luau` registers the controller.
  - **Stand-in models:** the incense stick and the rice bowl with chopsticks are plain parts in `workspace.PocketEffects`. The 0.6 s hand flourish waits for the package 5 models.
  - **Tutorial gift:** 3 items but only 2 base slots, so the drink and the incense go in the pocket and the rice bowl goes to stock (shop order).
  - **Pushing:** Studio's copies of all 13 changed files matched the repo before this package; th/en/ProfileStoreService were byte-identical to the package 1 push. Pushed whole, CRLF → LF to match Studio. Pre-push copies: `studio_backup/2026-11-29_before_pocket_pkg2/`.
  - **Checked in Play** (mock profile; both sides boot 14 modules; no game errors):
    - **Setting the pocket:** it clamps (rice bowl 5 → 3, a 3rd type dropped with 2 slots, a junk id dropped). The night start takes the items from stock, and `InPocket` mirrors them.
    - **Using items:** refused in PreShift (`NotNow`).
      - In the shift, keys 3/4 work: the drink sets `SpeedBoostActive`, the bowl is set down, and the counts drop.
      - The HUD tags show above the hand slots.
    - **Body bag + bowl:**
      - The corpse ate the bowl for 8 s, then went back to chasing.
      - It stopped at a shut door and pounded on it.
    - **Red-light Haunter + bowl:**
      - In a chase it ran to the bowl and ate for 8 s.
      - The player standing next to it wasn't caught.
      - Then it went back to the chase.
    - **Dawn:** the pocket was kept, and Return to Menu gave the leftovers back to stock.
    - **3rd slot** (test attribute): incense + cat + yantra. The cat was spent at the night start (Active); the yantra was Armed.
    - **Incense:** a hidden test part 6 studs away showed with a highlight; moved 40 studs away, it hid again.
    - **Yantra:**
      - An instant kill was saved (alive, 2 strikes, teleported from the sales floor to a spawn pad, state Spent, left out of `InPocket`).
      - A second kill eliminated the player and lost the whole pocket.
      - After a dawn, the fired yantra wasn't given back.
    - **Lucky cat:** the dawn paid 195 = (100 base + 30 grade) × 1.5; the summary showed `LuckyCatMultiplier` 1.5.
    - **Tutorial gift:** the first clear gave the items once; a second clear didn't gift again.
  - **Not yet:**
    - The yantra black screen and the incense smoke weren't looked at on screen.
    - Multi-player co-op wasn't tested.
    - The red hunt's lure was only tested with the bowl right next to the player.
- **Package 3 (2026-11-30): pushed to Studio, play-tested, and saved in place version 385 (with the bookmark-tab follow-up).**
  - **New** `src/shared/UI/RulebookSections.luau`, the one renderer for both books:
    - `BuildTabs`: two paper bookmarks, Rules | Index.
    - `FormatRules(difficulty)` and `RenderRules`: the in-shift duty-book rule rows (ruled lines, red numbers, notes, the Nightmare twist in red), moved out of `RulebookUIController`. Wrapped writing gets `LineHeight` = one text line per ruled line, and lines are counted from the real line step.
    - `RenderIndex`: for now the "Endings" category (✓ + note when reached, ? in pencil when not). Ghosts, events and customers join in package 4.
    - `DutyBookMetrics` / `NotebookMetrics`: fixed design widths, because both books sit under a `UIScale`.
  - **In-shift book** (`RulebookUIController`): the tabs sit under the header; the Rules and Index scrolls start at y 106. The Index reads `Shared.ProfileSync`, and both sections redraw on a language change.
    - **The book is upright now** (`modal.Rotation` 0; the shadow keeps its −0.8° tilt). The user chose this: Roblox doesn't clip inside a rotated frame, so scrolled rules spilled over the header and off the page (a bug that predates this package).
    - The pocket tags hide while the book is open (`PocketController`).
  - **Title notebook** (`TitleMenuController`):
    - The Codex tab is now titled "สมุดกฎ / Rulebook", with the same tabs and renderer. The endings moved into its Index section.
    - New "tonight's pocket" row (label line + slot links) in the solo panel (y 144) and in the online room lobby (y 204):
      - A slot opens a small paper card: "Leave this slot empty", then each item not already in another slot, with its stock and ×1/×2/×3 links (counts above the stock are greyed out).
      - Choosing saves through `ShopAction "SetPocket"`.
      - A slot shows red with stock/wanted when the stock is short, and ✕ when it's empty.
      - The 3rd slot only shows with `HasPocketSlotPass`; package 6 adds the padlock.
  - **i18n:** `rulebook.tab_rules` / `tab_index`, `index.category_endings`, `menu.pocket_*`, and `menu.codex_title` → สมุดกฎ / Rulebook.
  - **Pushing:**
    - RulebookUIController and th/en: Studio matched the repo before this package (th/en byte-identical to package 2), so they were pushed whole.
    - TitleMenuController: a 3-way merge. Studio's side was kept for the same 15 loading-screen hunks of the other tool (motes, red bar, host label); the repo's side was taken for this package's 16 hunks (`push/` folder).
    - Pre-push copies: `studio_backup/2026-11-30_before_pocket_pkg3/`.
  - **Checked in Play** (mock profile; both sides boot 14 modules; no errors):
    - **Pocket row:** shows the saved loadout, and the 3rd slot is hidden without the pass.
    - **Picker card:** it lists only free item types and greys out counts above the stock. Picking rice bowl ×2 saved drink ×2 + bowl ×2 on the server and refreshed the row. "Leave this slot empty" on slot 1 left bowl ×2.
    - **Night start:** it took what the stock allowed (3 drinks picked, 1 in stock → ×1).
    - **Rulebook tab:** the Rules section is ruled with red numbers; the Index section shows Endings with ✓/?.
    - **In-shift book:** the tabs work; Nightmare twists are red; wrapped notes sit one line per ruled line; the Index shows the endings from the profile; the book is upright; the pocket tags are hidden while it's open.
  - **Follow-up (2026-11-30, user: "make the night shift book tabs like the main page"):** the in-shift book's Rules | Index switch is now `RulebookSections.BuildBookmarkTabs`.
    - Paper bookmarks stand on the top edge, like the title notebook's `TopTabBar`: the inactive tab is PaperShade 62×36; the active one is in the duty-paper colour, 62×42, and runs into the page.
    - Icons: a ruled page with a red margin (Rules) and the 3×3 index grid (Index).
    - The header shows the section's name ("Night Shift Manual" / "Index").
    - The book stops clipping once its open tween ends, so the tabs show.
    - It now fits 720×640 on screen (page + tabs) and sits 20 px below centre.
    - The title notebook's Rulebook page keeps the inline tabs (`BuildTabs`).
    - Checked in Play: both tabs show above the page, a click switches the section and the header, no errors. Studio's copies before this push were the package 3 push (`studio_backup/2026-11-30_before_rulebook_tabs/`).
  - **Not checked:**
    - Thai text in the new row and card on screen.
- **Package 4, part A — the Index pages (2026-11-30): pushed to Studio, play-tested, and saved in place version 389.**
  - **The user's sketch (2026-11-30):**
    - Each entry is a photo pinned to the page, with a post-it stuck across its bottom edge carrying a rough summary.
    - Tapping the post-it unfolds it into the full entry; the unfold must be smooth.
    - Two cards side by side, the right one lower.
  - **New** `src/shared/UI/IndexBook.luau`:
    - **Card:** a taped Polaroid plus a yellow post-it (glue strip, soft shadow) on the outer side of the photo's bottom edge. The post-it shows the name and summary.
    - **Opening (tap):**
      1. Peel: 0.16 s; it turns ±9°, scales ×1.07, the shadow drops and the summary fades.
      2. Unfold: 0.38 s Quint Out; it covers the photo flat at ×1.
      3. The full entry fades in: name, danger ●●○, story, how to survive (??? until survived) with the rule number, seen/survived counts. It scrolls when long.
    - **Closing (tap again):** the text fades, it folds back still lifted (0.3 s), then is pressed down (0.16 s Back). One open at a time per page.
    - **Photos:**
      - Ghosts/customers are a `ViewportFrame` + `WorldModel` with a knees-up portrait of `ReplicatedStorage.IndexModels[id]`.
      - The Shift Haunter is `Haunter.Create` posed `IdleStanding`.
      - Events are a CCTV still (● REC, CAM nn, the event name; NO SIGNAL when unseen).
      - Endings are a night→dawn sky.
      - **Not seen:** the model is painted black with the lights off, a silhouette on the grey wall. (ImageColor3 black would have tinted the whole frame.)
      - Realistic NPCs wear SurfaceAppearance, which a ViewportFrame doesn't draw, so each part's ColorMap goes into `MeshPart.TextureID` (the Monk went from grey to orange).
    - **Layout:** the duty book has 2 columns, the right one 28 px lower, indented 62 px clear of the red margin and punched holes. The notebook has 1 column whose post-its alternate sides. Each category heading shows found/total.
    - **Lazy drawing:** both books draw the Index only while its section is open and clear it when switching back to Rules, because the photos are live viewports.
  - **New** `src/shared/Config/IndexConfig.luau` (generated): 42 entries (10 ghosts, 15 events, 12 customers, 5 endings) with category, name key, danger, rule numbers, photo kind and Enabled.
    - Text was drafted by a subagent from the docs and code (the code won where they disagree) and written into th/en as `index.<Id>.summary/.story/.tip`, plus `index.ShiftHaunter.name` = ผีประจำกะ / Shift Haunter and the UI labels.
    - All 37 subjects were found to appear in the current code, so none is disabled.
    - Its notes for package 4B:
      - The Evening Clerk appears only in the tutorial. Decide whether tutorial sightings count, or the Customers title can't be earned.
      - The Freezer Wraith is only ever seen by failing a cooler.
      - Several `NpcsConfig.RelatedRuleIds` are stale; the Index uses the rules from the code.
  - **New** `src/shift/server/Services/IndexModels.luau`: at server start (deferred from init.server) it copies every NpcsConfig template to `ReplicatedStorage.IndexModels` (21 models; scripts, prompts and sounds stripped; anchored, non-colliding).
  - **Checked in Play** (mock profile with entries at each stage; both sides boot 14 modules; no errors):
    - The duty book's 2-column layout and the notebook's 1 column, EN and TH.
    - Silhouettes for unseen ghosts and customers; a CCTV still for events; the dawn photo for the ending reached, a dark sky with "?" for the rest.
    - The open post-it with Thai text (หลวงพี่ …, กฎข้อ 5).
    - A video of the unfold: frames step through lift → unfold → full text.
  - **Left for 4B:** scrolled clipping after the upright fix (the user switched the book to the Index mid-check).
- **Package 4B (pushed 2026-11-30; saved by the user's yes in v400):** the Index records what each player has seen and survived (C3, C5, C6).
  - **New** `src/shift/server/Services/IndexService.luau`:
    - **Seen:** an event counts for every living participant when it starts (again each time it starts). A ghost or customer counts once a shift: when the player's client saw it (see below) and the server finds it really in the world, or on a jump scare (`GhostScares`). Counted during PreShift, the tutorial and the shift.
    - **Survived:** an event, and the ghost linked to it (`LINKED_GHOSTS`), is judged when the event ends; everything else at dawn. It counts if the player is alive and took no strike under the entry's rules (`RULE_nn` from RuleSlots plus `EXTRA_REASONS` such as `FreezerDoorSurge`, `CctvLensStare`, `REDHUNT_*`) since it was seen. An elimination ends nothing early: nothing open survives.
    - **Tutorial:** no dawn there, so whatever was met resolves when the tutorial closes (`ResetForNewShift`, while `GetMode()` is still "tutorial"). This is how the Evening Clerk can be filled in.
    - **Rewards** straight into the profile, each paid once (`IndexRewardsPaid["<id>:seen"/":survived"]`): +20 coins on the first sighting, +50 on the first survival. The four category titles (`Title_IndexGhosts/Events/Customers/Endings`, `UnlockOnly`: the shop shows "From the Index" and the server refuses to sell them) are given when a whole category is survived (Endings: all five reached), checked after each first survival and again when the summary is built.
    - **Client reports:** `Shift.IndexSeen` with a budget per player (burst 6, then 4 a second). Only Model/Haunter photo entries are accepted; the server keeps its own list of NpcId models to check against.
    - `Shift.IndexUpdate` tells the player something new was recorded.
  - **New** `src/shift/client/Controllers/IndexSightingController.luau`: every 0.25 s, NpcId models, the Haunter's sightings meant for this player and the red-light hunt; on screen, within 90 studs, a clear line (or see-through glass, Transparency ≥ 0.45) for 0.35 s → report once a shift, at most 2 a tick. It works from the camera, so CCTV and the peephole count.
  - **Hooks:** EventDirectorService (start/end), StrikeService (after the amulet), GhostScares, EndingService (dawn before the payout; `IndexReport` in the summary payload), init.server (registry, reset first), init.client.
  - **Summary:** a yellow post-it on the shift sheet's ribbon. Folded it shows "New in the Index", the coins and "N new · tap to read"; a tap unfolds the list (titles, Survived, Seen; an entry met and survived the same night is one line; 6 lines then "…and N more"), another tap folds it. It used to start open and cover the Duration/Status headers.
  - **In-shift book:** a red dot on the Index bookmark when `IndexUpdate` arrives while the Index isn't open; it clears when the Index opens.
  - **Checked in Play** (Normal solo, mock profile; both sides boot with no errors):
    - Looking at the delivery rider → Seen +20. Forcing BlueLightAnomaly → Seen +20 at start; looking at the Stare Ghost it spawned → Seen +20; at the event's end both Survived +50.
    - FreezerDoorSurge with a `FreezerDoorSurge` strike logged → Seen, not Survived.
    - Dawn → the rider and RedLightStockRitual (started by the director) Survived. Coins matched: 5 × 20 + 4 × 50 = +300 on the post-it.
    - The red dot showed after the first sighting. The lobby notebook's Index showed the Stare Ghost's photo and post-it afterwards.
    - The folded post-it in the ribbon with the right count (7 new, +490 coins).
  - **Not checked yet:** the tap to unfold (the test tool's clicks missed it, and the user was using the Play session); a jump-scare sighting; Haunter sightings; the tutorial resolving; a category title being earned; the red dot clearing on open.
