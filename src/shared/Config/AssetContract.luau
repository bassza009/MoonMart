--!strict
--[[
	Moon Mart — Model & Map Asset Integration Contract
	Machine-readable contract read by AssetValidator.luau to verify Greybox & final 3D models.
]]

local Constants = require(script.Parent.Parent.Constants)

local Tags = Constants.Tags
local Attachments = Constants.Attachments

local AssetContract = {
	RequiredMapTags = {
		{ Tag = Tags.StoreZone, MinCount = 1, Description = "Store zones with ZoneId attribute" },
		{ Tag = Tags.PlayerSpawn, MinCount = 1, Description = "Player spawn pads (1-4)" },
		{ Tag = Tags.NpcSpawn, MinCount = 1, Description = "NPC/Ghost spawn pads" },
		{ Tag = Tags.CashierCounter, MinCount = 1, Description = "Cashier counter station" },
		{ Tag = Tags.CctvTerminal, MinCount = 1, Description = "CCTV desk monitor" },
		{ Tag = Tags.CctvMount, MinCount = 1, Description = "CCTV camera mount points" },
		{ Tag = Tags.BreakerPanel, MinCount = 1, Description = "Electrical breaker panel" },
		{ Tag = Tags.LightSwitch, MinCount = 1, Description = "Zone light switch" },
		{ Tag = Tags.StoreLight, MinCount = 1, Description = "Zone lights" },
		{ Tag = Tags.ShutterDoor, MinCount = 1, Description = "Front/back lockable shutters" },
		{ Tag = Tags.StorePhone, MinCount = 1, Description = "Store telephone" },
		{ Tag = Tags.StockCrateSource, MinCount = 1, Description = "Stockroom crate pickup" },
		{ Tag = Tags.ShelfRestock, MinCount = 1, Description = "Store shelf restock target" },
		{ Tag = Tags.CleanSpillPoint, MinCount = 1, Description = "Cleaning/spill maintenance spots" },
		{ Tag = Tags.FreezerDoor, MinCount = 1, Description = "Drink freezer doors" },
		{ Tag = Tags.MicrowaveStation, MinCount = 1, Description = "Microwave & drinks station" },
		{ Tag = Tags.BackdoorPeephole, MinCount = 1, Description = "Backdoor peephole" },
		{ Tag = Tags.DeliveryDropZone, MinCount = 1, Description = "Backdoor delivery drop zone" },
		{ Tag = Tags.AnomalousTrashSpawn, MinCount = 1, Description = "Anomalous trash/body spawn points" },
		{ Tag = Tags.DisposalDumpster, MinCount = 1, Description = "Back-alley industrial dumpster with sealable lid" },
		{ Tag = Tags.HideSpot, MinCount = 1, Description = "Player hiding spots" },
		{ Tag = Tags.RuleBoard, MinCount = 1, Description = "Store 13-rule board" },
		{ Tag = Tags.CutsceneCameraPoint, MinCount = 1, Description = "Cutscene camera anchor" },
		{ Tag = Tags.UniformLocker, MinCount = 1, Description = "Employee room staff uniform locker" },
	},

	RequiredZones = {
		"CounterArea",
		"Aisles1To3",
		"FreezerWall",
		"MicrowaveCorner",
		"Stockroom",
		"EmployeeRoom",
		"ManagerOffice",
		"StaffRestroom",
		"BackdoorAlley",
		"DumpsterZone",
		"OutsideEntrance",
	},

	RigRequirements = {
		R6 = {
			RequiredParts = {
				"HumanoidRootPart",
				"Head",
				"Torso",
				"Left Arm",
				"Right Arm",
				"Left Leg",
				"Right Leg",
			},
			RequiredAttachments = {
				Attachments.LookTarget,
				Attachments.JumpscareCameraAnchor,
				Attachments.RightGripAttachment,
			},
		},
		Custom = {
			RequiredParts = {
				"HumanoidRootPart",
			},
			RequiredAttachments = {
				Attachments.LookTarget,
				Attachments.JumpscareCameraAnchor,
			},
		},
	},
}

return table.freeze(AssetContract)
