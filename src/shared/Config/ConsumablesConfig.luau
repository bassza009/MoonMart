--!strict
--[[
	Moon Mart — Consumable pocket items (docs/17 A)
	Stock lives in PlayerProfile.Consumables ({Id: count}); each use spends one. Before a shift the player
	fills the pocket (2 slots, a 3rd from a game pass), one item type per slot, up to MaxPerSlot of it.
	The upgrade Flashlight_Pro stays a permanent ShopItem (ShopAndCodexConfig).
]]

export type ConsumableUse = "Press" | "Auto"

export type ConsumableDef = {
	Id: string,
	NameKey: string,
	DescriptionKey: string,
	PriceMoonCoins: number,
	MaxPerSlot: number,
	Use: ConsumableUse, -- Press = keys 3/4/5; Auto = works by itself (lucky cat, yantra)
	SortOrder: number,
	-- Robux bundle (developer product, docs/17 B). ProductId 0 = not created yet: the Robux button stays hidden.
	RobuxBundle: { Count: number, Robux: number, ProductId: number },
	Params: { [string]: number },
}

local ITEMS: { [string]: ConsumableDef } = {
	EnergyDrink = {
		Id = "EnergyDrink",
		NameKey = "shop.energy_drink.name",
		DescriptionKey = "shop.energy_drink.desc",
		PriceMoonCoins = 80,
		MaxPerSlot = 3,
		Use = "Press",
		SortOrder = 1,
		RobuxBundle = { Count = 3, Robux = 19, ProductId = 3740804922 },
		Params = { SpeedMultiplier = 1.32, DurationSeconds = 20 },
	},
	Incense = {
		Id = "Incense",
		NameKey = "shop.incense.name",
		DescriptionKey = "shop.incense.desc",
		PriceMoonCoins = 100,
		MaxPerSlot = 3,
		Use = "Press",
		SortOrder = 2,
		RobuxBundle = { Count = 3, Robux = 25, ProductId = 3740804944 },
		Params = { DurationSeconds = 45, RadiusStuds = 25 },
	},
	GhostRiceBowl = {
		Id = "GhostRiceBowl",
		NameKey = "shop.rice_bowl.name",
		DescriptionKey = "shop.rice_bowl.desc",
		PriceMoonCoins = 120,
		MaxPerSlot = 3,
		Use = "Press",
		SortOrder = 3,
		RobuxBundle = { Count = 3, Robux = 29, ProductId = 3740804971 },
		Params = { LureRadiusStuds = 40, EatSeconds = 8, WaitSeconds = 60 },
	},
	LuckyCat = {
		Id = "LuckyCat",
		NameKey = "shop.lucky_cat.name",
		DescriptionKey = "shop.lucky_cat.desc",
		PriceMoonCoins = 160,
		MaxPerSlot = 1,
		Use = "Auto",
		SortOrder = 4,
		RobuxBundle = { Count = 3, Robux = 15, ProductId = 3740804999 },
		Params = { PayoutMultiplier = 1.5 },
	},
	ThaiAmulet = {
		Id = "ThaiAmulet",
		NameKey = "shop.thai_amulet.name",
		DescriptionKey = "shop.thai_amulet.desc",
		PriceMoonCoins = 600,
		MaxPerSlot = 1,
		Use = "Auto",
		SortOrder = 5,
		RobuxBundle = { Count = 1, Robux = 49, ProductId = 3740805030 },
		Params = { StrikesAfterRevive = 2 },
	},
	KwaiThanu = {
		Id = "KwaiThanu",
		NameKey = "shop.kwai_thanu.name",
		DescriptionKey = "shop.kwai_thanu.desc",
		PriceMoonCoins = 5000,
		MaxPerSlot = 1,
		Use = "Press",
		SortOrder = 6,
		RobuxBundle = { Count = 1, Robux = 199, ProductId = 3740805063 },
		Params = {},
	},
	BlessedBuffaloHide = {
		Id = "BlessedBuffaloHide",
		NameKey = "shop.buffalo_hide.name",
		DescriptionKey = "shop.buffalo_hide.desc",
		PriceMoonCoins = 13999,
		MaxPerSlot = 1,
		Use = "Press",
		SortOrder = 7,
		RobuxBundle = { Count = 1, Robux = 399, ProductId = 3740805083 },
		Params = {},
	},
}

local ConsumablesConfig = {}

ConsumablesConfig.Items = table.freeze(ITEMS)

-- Pocket slots: BaseSlots for everyone, MaxSlots with the 3rd-slot game pass (pass id lives in MonetizationConfig, docs/17 B)
ConsumablesConfig.Pocket = table.freeze({
	BaseSlots = 2,
	MaxSlots = 3,
})

-- Profiles that owned the old permanent EnergyDrink get this many cans once (schema v1 -> v2)
ConsumablesConfig.LegacyEnergyDrinkCans = 5

-- First tutorial clear: put in the pocket for the first shift (docs/17 A8)
ConsumablesConfig.TutorialGift = table.freeze({
	EnergyDrink = 1,
	GhostRiceBowl = 1,
	Incense = 1,
})

function ConsumablesConfig.Get(id: string?): ConsumableDef?
	if type(id) ~= "string" then
		return nil
	end
	return ITEMS[id]
end

-- Items in shop order
function ConsumablesConfig.List(): { ConsumableDef }
	local list: { ConsumableDef } = {}
	for _, def in pairs(ITEMS) do
		table.insert(list, def)
	end
	table.sort(list, function(a, b)
		return a.SortOrder < b.SortOrder
	end)
	return list
end

return table.freeze(ConsumablesConfig)
