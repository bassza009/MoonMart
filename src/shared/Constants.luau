--!strict
--[[
	Moon Mart — Canonical Constants
	Centralizes PlaceIds, shift pacing, limits, and CollectionService/Attribute/Attachment contracts.
]]

local Constants = {
	-- Replace 0 with actual Roblox PlaceIds after creating Lobby & Shift sub-places in Studio.
	PlaceIds = {
		Lobby = 0,
		Shift = 0,
	},

	MaxLobbyPlayers = 12,
	MaxRoomPlayers = 4,
	MinRoomPlayers = 1,
	MaxStrikes = 3,
	MaxEquipmentSlots = 2,
	MaxTrashBagItems = 5,
	MaxBasketItems = 4,
	MaxStoreTrashBeforeStrike = 6,
	-- Seconds between store-trash piles at full pacing; divided by the night's NightPacing.EventChance
	StoreTrashSpawnIntervalSec = 52,
	StoreTrashSpawnIntervalNightmareSec = 38,

	ShiftStartHour = 0,
	ShiftEndHour = 6,
	PreShiftDurationSeconds = 45,
	RealSecondsPerHour = 90, -- 6 hours * 60s = 360s (6 real minutes)

	DifficultyMultipliers = {
		Normal = 1.0,
		Nightmare = 1.6,
		Endless = 1.25,
	},

	InteractionMaxDistance = 12,
	LookAtMaxDistance = 40,
	LookAtDotThreshold = 0.92,
	BodyBagDropAwakenSeconds = 15,
	BodyBagWalkSpeedMultiplier = 0.6,
	RealDeliveryKnockPattern = "2-1-2",

	-- Store spatial boundaries (65x100 store + extended west alley to cover relocated dumpster & delivery bay)
	PremisesBounds = { MinX = -96, MaxX = 56, MinZ = -52, MaxZ = 54 },
	RestroomBounds = { MinX = -38, MaxX = -23, MinZ = 20, MaxZ = 36 },
	StockroomBounds = { MinX = -17, MaxX = 27, MinZ = -50, MaxZ = -20 },
	CounterBounds = { MinX = -7, MaxX = 27, MinZ = 34, MaxZ = 50 },
	EmployeeRoomBounds = table.freeze({ MinX = -38.5, MaxX = -23.0, MinY = -1, MaxY = 14, MinZ = -18.2, MaxZ = 20.0 }),

	-- Store-owned tools shared across players via stands/racks (ShoppingBasket stays non-shared-locked)
	SharedStoreToolIds = table.freeze({
		AnomalyGlasses = true,
		Flashlight = true,
		Broom = true,
		Mop = true,
	} :: { [string]: boolean }),

	-- Rule enforcement timers
	CounterMaxUnattendedSeconds = 60, -- 1 minute max counter unattended (tuned in Studio 2026-11-26)
	GlassesMaxWearSeconds = 12, -- max continuous wear before strain
	CleaningToolFloorMaxSeconds = 20, -- TrashBag / FilledTrashBag / Broom / Mop left outside safe cleaning zones
	CleaningCornerBounds = { MinX = -34.2, MaxX = -23.0, MinZ = 43.8, MaxZ = 50.4 },
	RestroomTrashCornerBounds = { MinX = -27.8, MaxX = -23.0, MinZ = 20.0, MaxZ = 24.6 },
	-- Rule 4 (hidden timer, no countdown shown): after the 03:00 dump the player gets a short grace to turn away,
	-- then looking at the dumpster counts as a mistake for the window below.
	DumpsterNoLookGraceSeconds = 1,
	DumpsterNoLookBackSeconds = 2,
	DumpsterNoLookNightmareGraceSeconds = 0.3,
	DumpsterNoLookNightmareSeconds = 4,
	BackTurnPrepSeconds = 5, -- microwave/drinks prep duration while back is turned
	RestroomUseSeconds = 22, -- customer restroom occupancy duration
	ShelfEmptyGraceSeconds = 20, -- grace once any shelf drops to 0%
	SpillTimeoutSeconds = 60, -- uncleaned spill strike timeout
	DeliveryAndTrashHour = 3, -- 03:00 hour window

	-- Shift Haunter sightings outside the red light (docs/12 D). Every living player has their own timer and only
	-- they see their sighting. Seconds of real time; raise the numbers to make it rarer.
	ShiftHaunterApparition = {
		IntervalMin = 100, -- Normal/Endless: next sighting for the same player after 100–200 s (tuned in Studio)
		IntervalMax = 200,
		NightmareIntervalMin = 90, -- Nightmare: 1.5–3 minutes
		NightmareIntervalMax = 180,
		FirstDelayScale = 0.5, -- the first sighting of a shift comes after half an interval (1–2 min on Normal)
		VisibleMinSeconds = 4, -- docs/12 D: it vanishes after 4 s ...
		VisibleMaxSeconds = 4,
		LookWindowSeconds = 1.5, -- ... or at once, with the sting, if the player looks straight at it within 1.5 s
		WindowChance = 0.45, -- chance a sighting is the Haunter knocking on the shop window (player on the sales floor)
	},

	-- The Shift Haunter outside the shop window (event "WindowWatcher", docs/16 B). It leaves when the event card
	-- runs out (EventsConfig.WindowWatcher.DurationSeconds).
	WindowWatcher = {
		StareSeconds = 0.45, -- a stare this long makes it vanish (sting) ...
		StareMaxStuds = 40,
		CounterMin = Vector3.new(3.0, -1, 37.8), -- ... but only from behind the counter (the cashier walkway)
		CounterMax = Vector3.new(24.5, 14, 49.5),
		ApproachStuds = 6, -- a living participant this close (either side of the glass) gets the mouth scare, no strike
		ApproachServerSlackStuds = 3, -- server-side tolerance for latency when checking that distance
		ScareSeconds = 1.3,
	},

	-- Special-ghost scares (docs/12 E, GhostScares.luau)
	GhostScares = {
		StockroomCheckSeconds = 30, -- how often the crying stockroom ghost may appear
		StockroomChance = 0.1, -- per check, times the night's event chance (NightPacing)
		StockroomLifetimeSeconds = 50, -- then it's gone again
		StockroomScareDistance = 6, -- studs: walking this close triggers the scare
		FreezerCloseSeconds = 20, -- after the freezer door swings open (Nightmare below)
		FreezerCloseSecondsNightmare = 15,
	},

	-- docs/13 C: team-wide caps (InventoryService). Crates come from the stockroom racks, bags from the bag stand.
	TeamItemCap = {
		StockCrate = 3,
		TrashBag = 4, -- empty and filled bags together
		FloorExpireSeconds = 120, -- a crate or an empty bag left on the floor this long vanishes (filled bags stay)
	},

	-- Red-light Shift Haunter hunt (docs/12 C, RedLightHunt.luau / RedHuntView.luau). docs/19 9.1–9.4: every red light
	-- is this hunt (the stock-crate ritual is gone) and it is no longer in the director's random roll. One roll at
	-- shift start (EventDirectorService:RollRedLightHunt), at most one hunt per shift:
	--   Normal: no hunt before GuaranteedNight, always one on it (again if the team replays it), Chance from the
	--           night after. Nightmare / Endless: Chance from night 1, no guarantee.
	-- Nights are NightPacing.GetNight(). Length is EventsConfig.RedLightStockRitual (45 s, Nightmare 30 s).
	RedLightHunt = {
		GuaranteedNight = 5, -- Normal only
		Chance = 0.05, -- per shift (about 1 in 20)
		StartHourMin = 2, -- game clock: it starts at a random time between 02:00 ...
		StartHourMax = 4, -- ... and 04:00, so it ends before 06:00
		GiveUpHour = 4.5, -- can't start yet (blue light / outage on, no room)? Retry each director tick until 04:30
		WalkSpeed = 7, -- studs/s (players: walk 12, sprint 18, crouch 7)
		RunSpeed = 15,
		SightRange = 75, -- studs it can see a player from
		NearDistance = 18, -- any glimpse closer than this = chase
		FullViewFraction = 0.7, -- share of the player's body it must see for a chase from afar (less = curious)
		FovDot = 0.15, -- half-angle ~81 degrees either side of where it faces
		CuriousLoseInterestSeconds = 4, -- standing still this long while stared at = it walks on
		CuriousCooldownSeconds = 6, -- then it ignores that player's glimpses for this long
		MoveWhileStaredStuds = 1.5, -- moving this far while stared at = chase
		ChaseLoseSeconds = 5, -- out of sight this long = it gives up and patrols
		CatchDistance = 3.4,
		CounterMaxSeconds = 10, -- temp rule 1 (RULE_09 pauses)
		OutsideMaxSeconds = 1, -- temp rule 2
		OutsideGraceSeconds = 4, -- players caught outside when it starts get this long to get in
		StartGraceSeconds = 4, -- it appears out of sight and stands still this long before it starts hunting
		RitualStandSeconds = 10, -- relic placed: it walks to the circle and stands there this long
		-- The building's walls (Studio 2026-11-27: X -39..27.5, front door at X 27 Z 28): outside this = outside.
		-- A little slack so standing in a doorway isn't "outside".
		BuildingBounds = { MinX = -39.4, MaxX = 27.9, MinZ = -51.4, MaxZ = 51.4 },
		YantraDecalAssetId = 77606663709785, -- Decal asset; the image below is what the Decal shows
		YantraTexture = "rbxassetid://103549805547963",
		CircleSize = 7,
	},

	-- Anomaly aura (src/shift/client/Controllers/AnomalyAura.luau; decisions: the 2026-11-27 VFX interview): low dark
	-- smoke creeping ~3 studs across the floor, glowing red near the anomaly and black further out, breathing in and
	-- out. (Unused earlier tries: Decals 133746173182456, 97282892611906, 107647036976685.)
	AnomalyAura = {
		Enabled = true, -- false = no aura (the glasses keep the purple Highlight on anomalies)
		-- Decal 117801239534693 ("MoonMart Anomaly Smoke Puff", model/props/fx/make_smoke_puff.py): 4 puffs on a 2x2
		-- flipbook. Roblox's built-in smoke_main.dds was too see-through to show on the bright store floor.
		SmokeTexture = "rbxassetid://133852240996909",
		ImplodeTexture = "rbxasset://textures/particles/explosion01_implosion_main.dds",
		ShockTexture = "rbxasset://textures/particles/explosion01_shockwave_main.dds",
		Radius = 3, -- studs the smoke reaches
		BreathSeconds = 3, -- one breath, out then in
		PanicSeconds = 20, -- the last this-many seconds before the anomaly expires (RULE_02) ...
		PanicBreathSeconds = 1.1, -- ... the breath speeds up to this, and the red grows
	},

	-- Night-by-night pacing (src/shift/server/Services/NightPacing.luau). Entry N is night N: night 1 is the team's
	-- first shift (fewest shifts cleared + 1), Endless adds a night per loop. Nights past the end use the last entry,
	-- which is the full pacing the game had before. Lower chance / bigger scale = quieter.
	NightPacing = {
		EventChance = { 0.135, 0.315, 0.495, 0.585, 0.675 }, -- multiplies each director roll's chance (events, ghosts, item drops); divides the store-trash interval
		EventGapScale = { 2.5, 2.2, 1.8, 1.7, 1.6 }, -- multiplies the minimum gap between director events
		TwoEventsFromNight = { 0, 0, 1, 1, 1 }, -- 1 = two events may overlap (3+ players after 03:00), 0 = one at a time
		HaunterIntervalScale = { 1.6, 1.4, 1.2, 1.1, 1.0 }, -- multiplies the Shift Haunter sighting interval
	},

	-- Canonical CollectionService tags (must match docs/04-MODEL-AND-ASSET-PLAN.md)
	Tags = {
		StoreZone = "StoreZone",
		PlayerSpawn = "PlayerSpawn",
		NpcSpawn = "NpcSpawn",
		CashierCounter = "CashierCounter",
		CctvTerminal = "CctvTerminal",
		CctvMount = "CctvMount",
		BreakerPanel = "BreakerPanel",
		LightSwitch = "LightSwitch",
		StoreLight = "StoreLight",
		ShutterDoor = "ShutterDoor",
		StorePhone = "StorePhone",
		StockCrateSource = "StockCrateSource",
		ShelfRestock = "ShelfRestock",
		CleanSpillPoint = "CleanSpillPoint",
		FreezerDoor = "FreezerDoor",
		MicrowaveStation = "MicrowaveStation",
		BackdoorPeephole = "BackdoorPeephole",
		DeliveryDropZone = "DeliveryDropZone",
		AnomalousTrashSpawn = "AnomalousTrashSpawn",
		DisposalDumpster = "DisposalDumpster",
		HideSpot = "HideSpot",
		RuleBoard = "RuleBoard",
		CutsceneCameraPoint = "CutsceneCameraPoint",
		UniformLocker = "UniformLocker",
		EquipmentStation = "EquipmentStation",
		TitleCctvMount = "TitleCctvMount",
		AutoSlidingDoor = "AutoSlidingDoor",
		HingedDoor = "HingedDoor",
		ShoppingBasket = "ShoppingBasket",
		StoreTrash = "StoreTrash",
		EmergencyLight = "EmergencyLight",
		TodoPickup = "TodoPickup",
		RulesPickup = "RulesPickup",
		StaffMiniFridge = "StaffMiniFridge",
	},

	TitleBackdropOffset = Vector3.new(800, 0, 0),

	-- Canonical Instance Attributes
	Attributes = {
		ZoneId = "ZoneId",
		CameraId = "CameraId",
		CameraLabelKey = "CameraLabelKey",
		DutyId = "DutyId",
		NpcId = "NpcId",
		Archetype = "Archetype",
		RigType = "RigType",
		IsHiddenInNakedEye = "IsHiddenInNakedEye",
		IsHiddenInCctv = "IsHiddenInCctv",
		HasTell = "HasTell",
		TellChannel = "TellChannel",
		CarryWeight = "CarryWeight",
		ItemId = "ItemId",
		EquipmentId = "EquipmentId",
		OccupantUserId = "OccupantUserId",
		LightId = "LightId",
		WearingUniform = "WearingUniform",
		ProductZoneId = "ProductZoneId",
		OwnerUserId = "OwnerUserId",
		OwnerDisplayName = "OwnerDisplayName",
		UnitIndex = "UnitIndex",
		CashierLane = "CashierLane",
		TrashBagCount = "TrashBagCount",
		TrashBagCountSlot1 = "TrashBagCountSlot1",
		TrashBagCountSlot2 = "TrashBagCountSlot2",
		MealTemplateName = "MealTemplateName",
		StockCrateZoneId = "StockCrateZoneId",
		DoorKind = "DoorKind",
		SwingAngle = "SwingAngle",
		BasketItemsJson = "BasketItemsJson",
		EnergyDrinkCharges = "EnergyDrinkCharges",
		SharedRelicCount = "SharedRelicCount",
		PurchasedItemOwnerId = "PurchasedItemOwnerId",
		PersistentShopDrop = "PersistentShopDrop",
		DropOrigin = "DropOrigin", -- "Store" | "Shop"
		DroppedShopPersonal = "DroppedShopPersonal",
		MealRuntimeId = "MealRuntimeId",
	},

	-- Staff Uniform Defaults (ServerStorage.AssetTemplates.MoonMartUniformShirt overrides ShirtTemplate if non-empty)
	Uniform = {
		-- The user's sculpted polo + name tag (model/items/shirt, asset 102591598937459), welded onto R6 rigs by
		-- UniformService. The staff NPC templates have the same pieces baked in (ServerStorage.AssetTemplates.Npcs).
		TemplateName = "StaffUniform",
		HidePlayerShirt = true, -- the polo is short-sleeved: bare forearms instead of the avatar's own sleeves
		ShirtTemplate = "",
		PantsTemplate = "",
		RemovePlayerShirtGraphic = true,
		-- Box vest + nameplate, only for rigs the sculpted uniform doesn't fit (no R6 Torso/arms)
		VestColor = Color3.fromRGB(24, 48, 88),
		TrimColor = Color3.fromRGB(244, 198, 72),
		BadgeText = "MOON MART\nSTAFF",
	},

	-- Canonical Attachment & Child Node Names
	Attachments = {
		FaceFrontAttachment = "FaceFrontAttachment",
		RightGripAttachment = "RightGripAttachment",
		OverheadTagPoint = "OverheadTagPoint",
		LookTarget = "LookTarget",
		JumpscareCameraAnchor = "JumpscareCameraAnchor",
		CarryAnchor = "CarryAnchor",
		EyeLevel = "EyeLevel",
		HideAnchor = "HideAnchor",
		ExitAnchor = "ExitAnchor",
		LensAnchor = "LensAnchor",
		PeepCameraAnchor = "PeepCameraAnchor",
		QueuePoint = "QueuePoint",
		ScanZone = "ScanZone",
		CustomerStand = "CustomerStand",
		PromptPoint = "PromptPoint",
	},
}

return table.freeze(Constants)
