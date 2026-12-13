--!strict
--[[
	Moon Mart — Shop, Loadout, Codex & Endings Configuration
]]

local Types = require(script.Parent.Parent.Types)

type ShopItemDefinition = Types.ShopItemDefinition
type EndingDefinition = Types.EndingDefinition
type EndingId = Types.EndingId

local ShopAndCodexConfig = {}

ShopAndCodexConfig.ShopItems = table.freeze({
	Flashlight_Standard = {
		Id = "Flashlight_Standard",
		NameKey = "shop.flashlight_std.name",
		DescriptionKey = "shop.flashlight_std.desc",
		Category = "StarterTool",
		PriceMoonCoins = 0,
		CarryWeight = 0,
	},
	Flashlight_Pro = {
		Id = "Flashlight_Pro",
		NameKey = "shop.flashlight_pro.name",
		DescriptionKey = "shop.flashlight_pro.desc",
		Category = "StarterTool",
		PriceMoonCoins = 180,
		CarryWeight = 0,
	},
	-- EnergyDrink & ThaiAmulet are consumables now (ConsumablesConfig)
	Title_NightTrainee = {
		Id = "Title_NightTrainee",
		NameKey = "shop.title_trainee.name",
		DescriptionKey = "shop.title_trainee.desc",
		Category = "CosmeticTitle",
		PriceMoonCoins = 0,
		CarryWeight = 0,
	},
	Title_IndexGhosts = {
		Id = "Title_IndexGhosts",
		NameKey = "shop.title_index_ghosts.name",
		DescriptionKey = "shop.title_index_ghosts.desc",
		Category = "CosmeticTitle",
		PriceMoonCoins = 0,
		CarryWeight = 0,
		UnlockOnly = true, -- docs/17 C5: earned by surviving every Index entry of a category
	},
	Title_IndexEvents = {
		Id = "Title_IndexEvents",
		NameKey = "shop.title_index_events.name",
		DescriptionKey = "shop.title_index_events.desc",
		Category = "CosmeticTitle",
		PriceMoonCoins = 0,
		CarryWeight = 0,
		UnlockOnly = true, -- docs/17 C5: earned by surviving every Index entry of a category
	},
	Title_IndexCustomers = {
		Id = "Title_IndexCustomers",
		NameKey = "shop.title_index_customers.name",
		DescriptionKey = "shop.title_index_customers.desc",
		Category = "CosmeticTitle",
		PriceMoonCoins = 0,
		CarryWeight = 0,
		UnlockOnly = true, -- docs/17 C5: earned by surviving every Index entry of a category
	},
	Title_IndexEndings = {
		Id = "Title_IndexEndings",
		NameKey = "shop.title_index_endings.name",
		DescriptionKey = "shop.title_index_endings.desc",
		Category = "CosmeticTitle",
		PriceMoonCoins = 0,
		CarryWeight = 0,
		UnlockOnly = true, -- docs/17 C5: earned by surviving every Index entry of a category
	},
	Title_MidnightSurvivor = {
		Id = "Title_MidnightSurvivor",
		NameKey = "shop.title_survivor.name",
		DescriptionKey = "shop.title_survivor.desc",
		Category = "CosmeticTitle",
		PriceMoonCoins = 300,
		CarryWeight = 0,
	},
} :: { [string]: ShopItemDefinition })

ShopAndCodexConfig.Endings = table.freeze({
	GoodShiftClear = {
		Id = "GoodShiftClear",
		TitleKey = "ending.good.title",
		DescriptionKey = "ending.good.desc",
		BaseMoonCoins = 100,
		BadgeId = 0, -- Replace with actual Roblox BadgeId
	},
	BadAllEliminated = {
		Id = "BadAllEliminated",
		TitleKey = "ending.bad.title",
		DescriptionKey = "ending.bad.desc",
		BaseMoonCoins = 15,
		BadgeId = 0,
	},
	TrueTruthUncovered = {
		Id = "TrueTruthUncovered",
		TitleKey = "ending.true.title",
		DescriptionKey = "ending.true.desc",
		BaseMoonCoins = 220,
		BadgeId = 0,
	},
	SecretRule13Ending = {
		Id = "SecretRule13Ending",
		TitleKey = "ending.secret.title",
		DescriptionKey = "ending.secret.desc",
		BaseMoonCoins = 300,
		BadgeId = 0,
	},
	SecretRelicPurified = {
		Id = "SecretRelicPurified",
		TitleKey = "ending.relic_purified.title",
		DescriptionKey = "ending.relic_purified.desc",
		BaseMoonCoins = 420,
		BadgeId = 0,
	},
} :: { [EndingId]: EndingDefinition })

return table.freeze(ShopAndCodexConfig)
