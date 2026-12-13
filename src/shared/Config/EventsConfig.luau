--!strict
--[[
	Moon Mart — AI Random Event Director Configuration
	Defines hourly weights, Conflict Matrix (prevents unwinnable event overlaps such as
	RedLightStockRitual overlapping BlueLightAnomaly or PowerOutage), and 1-4 player scaling multipliers.
]]

local Types = require(script.Parent.Parent.Types)

type DirectorEventDefinition = Types.DirectorEventDefinition

local EventsConfig: { [string]: DirectorEventDefinition } = {
	BlueLightAnomaly = {
		Id = "BlueLightAnomaly",
		TitleKey = "event.blue_light.title",
		MinHour = 1,
		DurationSeconds = 25,
		CooldownSeconds = 48,
		WeightByHour = { [1] = 22, [2] = 25, [3] = 22, [4] = 28, [5] = 30 },
		ConflictsWith = { "RedLightStockRitual", "PowerOutage" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.85, [2] = 1.0, [3] = 1.15, [4] = 1.25 },
	},
	-- docs/19 9.1–9.4: the red light is always the Shift Haunter hunt (RedLightHunt.luau). It keeps this Id (Index
	-- entry, rule 10, save data) but is not in the random roll: EventDirectorService plans at most one per shift
	-- (Constants.RedLightHunt), so it has no weights. DurationSeconds is the hunt's length (Nightmare 30 s).
	RedLightStockRitual = {
		Id = "RedLightStockRitual",
		TitleKey = "event.red_light.title",
		MinHour = 2,
		DurationSeconds = 45,
		CooldownSeconds = 55,
		WeightByHour = {},
		ConflictsWith = { "BlueLightAnomaly", "PowerOutage" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.85, [2] = 1.0, [3] = 1.15, [4] = 1.25 },
	},
	SpillIncident = {
		Id = "SpillIncident",
		TitleKey = "event.spill_incident.title",
		MinHour = 0,
		DurationSeconds = 75,
		CooldownSeconds = 35,
		WeightByHour = { [0] = 26, [1] = 24, [2] = 22, [3] = 18, [4] = 18, [5] = 15 },
		ConflictsWith = {},
		AllowConflictInNightmare = true,
		PlayerScaling = { [1] = 0.85, [2] = 1.0, [3] = 1.1, [4] = 1.25 },
	},
	AnomalousTrashDrop = {
		Id = "AnomalousTrashDrop",
		TitleKey = "event.anomalous_trash.title",
		MinHour = 0,
		DurationSeconds = 60,
		CooldownSeconds = 40,
		WeightByHour = { [0] = 22, [1] = 24, [2] = 26, [3] = 28, [4] = 26, [5] = 24 },
		ConflictsWith = { "BackdoorDelivery" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.8, [2] = 1.0, [3] = 1.15, [4] = 1.3 },
	},
	BackdoorDelivery = {
		Id = "BackdoorDelivery",
		TitleKey = "event.backdoor_delivery.title",
		MinHour = 1,
		DurationSeconds = 45,
		CooldownSeconds = 55,
		WeightByHour = { [1] = 15, [2] = 18, [3] = 32, [4] = 16, [5] = 12 },
		ConflictsWith = { "AnomalousTrashDrop" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.85, [2] = 1.0, [3] = 1.1, [4] = 1.25 },
	},
	NameCallerCustomer = {
		Id = "NameCallerCustomer",
		TitleKey = "event.name_caller.title",
		MinHour = 0,
		DurationSeconds = 20,
		CooldownSeconds = 35,
		WeightByHour = { [0] = 20, [1] = 22, [2] = 22, [3] = 22, [4] = 24, [5] = 24 },
		ConflictsWith = { "RestroomRequest", "PhantomPhoneRing" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.9, [2] = 1.0, [3] = 1.1, [4] = 1.2 },
	},
	RestroomRequest = {
		Id = "RestroomRequest",
		TitleKey = "event.restroom_request.title",
		MinHour = 0,
		DurationSeconds = 30,
		CooldownSeconds = 40,
		WeightByHour = { [0] = 20, [1] = 22, [2] = 20, [3] = 18, [4] = 18, [5] = 15 },
		ConflictsWith = { "NameCallerCustomer" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.9, [2] = 1.0, [3] = 1.1, [4] = 1.2 },
	},
	PowerOutage = {
		Id = "PowerOutage",
		TitleKey = "event.power_outage.title",
		MinHour = 1,
		DurationSeconds = 0, -- cleared by the breaker
		CooldownSeconds = 65,
		WeightByHour = { [1] = 12, [2] = 18, [3] = 20, [4] = 22, [5] = 18 },
		ConflictsWith = { "BlueLightAnomaly", "RedLightStockRitual", "CctvMandatoryPhantom", "FreezerDoorSurge" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.7, [2] = 1.0, [3] = 1.15, [4] = 1.3 },
	},
	CctvMandatoryPhantom = {
		Id = "CctvMandatoryPhantom",
		TitleKey = "event.cctv_phantom.title",
		MinHour = 2,
		DurationSeconds = 30,
		CooldownSeconds = 65,
		WeightByHour = { [2] = 10, [3] = 16, [4] = 24, [5] = 28 },
		ConflictsWith = { "PowerOutage", "SpecialGhostIncursion" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.7, [2] = 1.0, [3] = 1.15, [4] = 1.25 },
	},
	SpecialGhostIncursion = {
		Id = "SpecialGhostIncursion",
		TitleKey = "event.special_ghost.title",
		MinHour = 3,
		DurationSeconds = 60, -- docs/14 §5: the body bag's time to reach the dumpster (Nightmare 40, EventDirectorService)
		CooldownSeconds = 75,
		WeightByHour = { [3] = 10, [4] = 18, [5] = 25 },
		ConflictsWith = { "SpecialGhostIncursion", "CctvMandatoryPhantom" },
		AllowConflictInNightmare = false,
		PlayerScaling = { [1] = 0.7, [2] = 1.0, [3] = 1.2, [4] = 1.35 },
	},
	ShelfPoltergeistDrop = {
		Id = "ShelfPoltergeistDrop",
		TitleKey = "event.shelf_poltergeist.title",
		MinHour = 0,
		DurationSeconds = 12,
		CooldownSeconds = 55,
		WeightByHour = { [0] = 24, [1] = 24, [2] = 22, [3] = 20, [4] = 22, [5] = 24 },
		ConflictsWith = {},
		AllowConflictInNightmare = true,
		PlayerScaling = { [1] = 0.9, [2] = 1.0, [3] = 1.15, [4] = 1.25 },
	},
	PhantomPhoneRing = {
		Id = "PhantomPhoneRing",
		TitleKey = "event.phantom_phone.title",
		MinHour = 0,
		DurationSeconds = 28,
		CooldownSeconds = 50,
		WeightByHour = { [0] = 26, [1] = 24, [2] = 22, [3] = 20, [4] = 20, [5] = 22 },
		ConflictsWith = { "NameCallerCustomer" },
		AllowConflictInNightmare = true,
		PlayerScaling = { [1] = 0.95, [2] = 1.0, [3] = 1.1, [4] = 1.2 },
	},
	WindowWatcher = {
		Id = "WindowWatcher",
		TitleKey = "event.window_watcher.title",
		MinHour = 1,
		DurationSeconds = 16,
		CooldownSeconds = 60,
		WeightByHour = { [1] = 22, [2] = 24, [3] = 26, [4] = 24, [5] = 26 },
		ConflictsWith = {},
		AllowConflictInNightmare = true,
		PlayerScaling = { [1] = 0.95, [2] = 1.0, [3] = 1.1, [4] = 1.2 },
	},
	FreezerDoorSurge = {
		Id = "FreezerDoorSurge",
		TitleKey = "event.freezer_surge.title",
		MinHour = 1,
		DurationSeconds = 22,
		CooldownSeconds = 60,
		WeightByHour = { [1] = 20, [2] = 22, [3] = 24, [4] = 24, [5] = 24 },
		ConflictsWith = { "PowerOutage" },
		AllowConflictInNightmare = true,
		PlayerScaling = { [1] = 0.9, [2] = 1.0, [3] = 1.1, [4] = 1.2 },
	},
}

return table.freeze(EventsConfig)
