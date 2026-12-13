--!strict
--[[
	Moon Mart — 7 Store Duties Configuration
	Maps each convenience-store duty to its canonical CollectionService tag and duration.
]]

local Constants = require(script.Parent.Parent.Constants)
local Types = require(script.Parent.Parent.Types)

type StoreDutyId = Types.StoreDutyId
type StoreDutyConfig = Types.StoreDutyConfig

local StoreDutiesConfig: { [StoreDutyId]: StoreDutyConfig } = {
	Cashier = {
		Id = "Cashier",
		NameKey = "duty.cashier.name",
		PromptKey = "duty.cashier.prompt",
		TagName = Constants.Tags.CashierCounter,
		BaseDurationSeconds = 4,
		RewardWeight = 1.0,
	},
	SecurityUtilities = {
		Id = "SecurityUtilities",
		NameKey = "duty.security.name",
		PromptKey = "duty.security.prompt",
		TagName = Constants.Tags.CctvTerminal,
		BaseDurationSeconds = 2,
		RewardWeight = 0.8,
	},
	RestockStockroom = {
		Id = "RestockStockroom",
		NameKey = "duty.restock.name",
		PromptKey = "duty.restock.prompt",
		TagName = Constants.Tags.ShelfRestock,
		BaseDurationSeconds = 5,
		RewardWeight = 1.2,
	},
	CleaningMaintenance = {
		Id = "CleaningMaintenance",
		NameKey = "duty.cleaning.name",
		PromptKey = "duty.cleaning.prompt",
		TagName = Constants.Tags.CleanSpillPoint,
		BaseDurationSeconds = 4,
		RewardWeight = 0.9,
	},
	MicrowaveDrinks = {
		Id = "MicrowaveDrinks",
		NameKey = "duty.microwave.name",
		PromptKey = "duty.microwave.prompt",
		TagName = Constants.Tags.MicrowaveStation,
		BaseDurationSeconds = 6,
		RewardWeight = 1.0,
	},
	BackdoorDelivery = {
		Id = "BackdoorDelivery",
		NameKey = "duty.delivery.name",
		PromptKey = "duty.delivery.prompt",
		TagName = Constants.Tags.BackdoorPeephole,
		BaseDurationSeconds = 5,
		RewardWeight = 1.3,
	},
	AnomalousDisposal = {
		Id = "AnomalousDisposal",
		NameKey = "duty.disposal.name",
		PromptKey = "duty.disposal.prompt",
		TagName = Constants.Tags.DisposalDumpster,
		BaseDurationSeconds = 6,
		RewardWeight = 1.5,
	},
}

return table.freeze(StoreDutiesConfig)
