--!strict
--[[
	Moon Mart — Vintage Thai Shop Poster & Fallback Card Metadata
	Maps each Shop / Consumable / Prank / Title item ID to its square 1:1 poster
	Roblox AssetId and fallback paper card styling.
]]

export type PosterInfo = {
	ImageId: string,
	BadgeTextKey: string,
	BgColor: Color3,
	AccentColor: Color3,
}

local ITEMS: { [string]: PosterInfo } = {
	EnergyDrink = {
		ImageId = "rbxassetid://77252683328783",
		BadgeTextKey = "shop.badge_consumable",
		BgColor = Color3.fromRGB(241, 232, 210),
		AccentColor = Color3.fromRGB(224, 134, 34),
	},
	Incense = {
		ImageId = "rbxassetid://121430389935176",
		BadgeTextKey = "shop.badge_consumable",
		BgColor = Color3.fromRGB(238, 227, 204),
		AccentColor = Color3.fromRGB(184, 34, 38),
	},
	GhostRiceBowl = {
		ImageId = "rbxassetid://103417564091941",
		BadgeTextKey = "shop.badge_consumable",
		BgColor = Color3.fromRGB(226, 209, 174),
		AccentColor = Color3.fromRGB(164, 78, 32),
	},
	LuckyCat = {
		ImageId = "rbxassetid://75636940020207",
		BadgeTextKey = "shop.badge_consumable",
		BgColor = Color3.fromRGB(244, 236, 214),
		AccentColor = Color3.fromRGB(244, 140, 34),
	},
	ThaiAmulet = {
		ImageId = "rbxassetid://89258577558007",
		BadgeTextKey = "shop.badge_consumable",
		BgColor = Color3.fromRGB(234, 221, 192),
		AccentColor = Color3.fromRGB(184, 24, 34),
	},
	KwaiThanu = {
		ImageId = "rbxassetid://135840675913299",
		BadgeTextKey = "shop.badge_prank",
		BgColor = Color3.fromRGB(46, 20, 22),
		AccentColor = Color3.fromRGB(212, 152, 58),
	},
	BlessedBuffaloHide = {
		ImageId = "rbxassetid://80585627218831",
		BadgeTextKey = "shop.badge_prank",
		BgColor = Color3.fromRGB(28, 26, 30),
		AccentColor = Color3.fromRGB(208, 48, 38),
	},
	Flashlight_Pro = {
		ImageId = "rbxassetid://124039482521217",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(22, 26, 36),
		AccentColor = Color3.fromRGB(244, 174, 58),
	},
	Flashlight_Standard = {
		ImageId = "",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(226, 219, 202),
		AccentColor = Color3.fromRGB(92, 88, 78),
	},
	Title_NightTrainee = {
		ImageId = "",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(238, 232, 217),
		AccentColor = Color3.fromRGB(56, 54, 60),
	},
	Title_IndexGhosts = {
		ImageId = "",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(234, 226, 209),
		AccentColor = Color3.fromRGB(184, 24, 34),
	},
	Title_IndexEvents = {
		ImageId = "",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(236, 229, 212),
		AccentColor = Color3.fromRGB(214, 122, 28),
	},
	Title_IndexCustomers = {
		ImageId = "",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(238, 232, 217),
		AccentColor = Color3.fromRGB(74, 84, 102),
	},
	Title_IndexEndings = {
		ImageId = "",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(230, 220, 198),
		AccentColor = Color3.fromRGB(152, 24, 34),
	},
	Title_MidnightSurvivor = {
		ImageId = "",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(36, 34, 40),
		AccentColor = Color3.fromRGB(244, 168, 52),
	},
	MoonCoin_10000 = {
		ImageId = "rbxassetid://93433975795250",
		BadgeTextKey = "shop.badge_mooncoins",
		BgColor = Color3.fromRGB(243, 234, 210),
		AccentColor = Color3.fromRGB(204, 138, 28),
	},
	MoonCoin_25000 = {
		ImageId = "rbxassetid://113415902901054",
		BadgeTextKey = "shop.badge_mooncoins",
		BgColor = Color3.fromRGB(243, 234, 210),
		AccentColor = Color3.fromRGB(214, 146, 32),
	},
	MoonCoin_50000 = {
		ImageId = "rbxassetid://91059397591691",
		BadgeTextKey = "shop.badge_mooncoins",
		BgColor = Color3.fromRGB(243, 234, 210),
		AccentColor = Color3.fromRGB(228, 158, 36),
	},
	StarterPack = {
		ImageId = "rbxassetid://116073854105739",
		BadgeTextKey = "shop.badge_bundle",
		BgColor = Color3.fromRGB(243, 234, 210),
		AccentColor = Color3.fromRGB(184, 34, 38),
	},
	ExtraEquipSlot = {
		ImageId = "rbxassetid://102953863628216",
		BadgeTextKey = "shop.badge_gear",
		BgColor = Color3.fromRGB(243, 234, 210),
		AccentColor = Color3.fromRGB(204, 138, 28),
	},
}

local ShopPosterAssets = {}

ShopPosterAssets.Items = table.freeze(ITEMS)

function ShopPosterAssets.Get(itemId: string?): PosterInfo?
	if type(itemId) ~= "string" or itemId == "" then
		return nil
	end
	return ITEMS[itemId]
end

return table.freeze(ShopPosterAssets)
