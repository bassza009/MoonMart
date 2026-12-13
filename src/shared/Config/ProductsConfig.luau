--!strict
--[[
	Moon Mart — Zone-Separated Product Catalogue & Retail Fixture Mapping
	Maps each of the 6 RetailShelf gondolas and 3 FreezerUnit cabinets to a specific
	convenience-store product zone, 3D template, pricing, and aisle browsing spots.
]]

export type BrowsingSpot = {
	EntryNode: string,
	StandPos: Vector3,
	LookAtPos: Vector3,
}

export type ProductVariantDef = {
	ProductId: string,
	ProductNameKey: string,
	TemplateName: string,
	PriceBaht: number,
	NeedsMicrowave: boolean,
}

export type PickedProductItem = {
	ZoneId: string,
	FixtureName: string,
	ProductId: string,
	ProductNameKey: string,
	TemplateName: string,
	PriceBaht: number,
	NeedsMicrowave: boolean,
}

export type ProductZoneDef = {
	ZoneId: string,
	FixtureName: string,
	FixtureType: "RetailShelf" | "Freezer",
	ZoneNameKey: string,
	ZoneSignShortTh: string,
	ZoneSignShortEn: string,
	ProductId: string,
	ProductNameKey: string,
	TemplateName: string,
	PriceBaht: number,
	NeedsMicrowave: boolean,
	Variants: { ProductVariantDef }?,
	VariantColors: { Color3 }?,
	AccentColor: Color3,
	BrowsingSpots: { BrowsingSpot },
}

local Zones: { ProductZoneDef } = {
	{
		ZoneId = "Snacks",
		FixtureName = "RetailShelf_1",
		FixtureType = "RetailShelf",
		ZoneNameKey = "zone.snacks",
		ZoneSignShortTh = "ขนมขบเคี้ยว",
		ZoneSignShortEn = "SNACKS",
		ProductId = "SnackChips",
		ProductNameKey = "product.snack_chips",
		TemplateName = "prod_snack_chip_bag",
		PriceBaht = 32,
		NeedsMicrowave = false,
		VariantColors = {
			Color3.fromRGB(218, 52, 46),
			Color3.fromRGB(48, 156, 78),
			Color3.fromRGB(232, 152, 38),
			Color3.fromRGB(46, 118, 206),
		},
		AccentColor = Color3.fromRGB(235, 132, 34),
		BrowsingSpots = {
			{ EntryNode = "A0_S", StandPos = Vector3.new(-12.0, 3.0, 19.5), LookAtPos = Vector3.new(-7.5, 3.0, 19.5) },
			{ EntryNode = "A0_M", StandPos = Vector3.new(-12.0, 3.0, 11.5), LookAtPos = Vector3.new(-7.5, 3.0, 11.5) },
			{ EntryNode = "A1_S", StandPos = Vector3.new(-3.0, 3.0, 19.5), LookAtPos = Vector3.new(-7.5, 3.0, 19.5) },
			{ EntryNode = "A1_M", StandPos = Vector3.new(-3.0, 3.0, 11.5), LookAtPos = Vector3.new(-7.5, 3.0, 11.5) },
		},
	},
	{
		ZoneId = "InstantNoodles",
		FixtureName = "RetailShelf_2",
		FixtureType = "RetailShelf",
		ZoneNameKey = "zone.instant_noodles",
		ZoneSignShortTh = "บะหมี่กึ่งสำเร็จรูป",
		ZoneSignShortEn = "INSTANT NOODLES",
		ProductId = "CupNoodles",
		ProductNameKey = "product.cup_noodles",
		TemplateName = "prod_cup_noodles",
		PriceBaht = 20,
		NeedsMicrowave = false,
		VariantColors = {
			Color3.fromRGB(214, 52, 48),
			Color3.fromRGB(234, 186, 48),
			Color3.fromRGB(52, 128, 212),
			Color3.fromRGB(58, 56, 62),
		},
		AccentColor = Color3.fromRGB(214, 58, 52),
		BrowsingSpots = {
			{ EntryNode = "A1_S", StandPos = Vector3.new(-1.0, 3.0, 19.5), LookAtPos = Vector3.new(3.5, 3.0, 19.5) },
			{ EntryNode = "A1_M", StandPos = Vector3.new(-1.0, 3.0, 12.0), LookAtPos = Vector3.new(3.5, 3.0, 12.0) },
			{ EntryNode = "A2_S", StandPos = Vector3.new(8.0, 3.0, 18.0), LookAtPos = Vector3.new(3.5, 3.0, 18.0) },
			{ EntryNode = "A2_M", StandPos = Vector3.new(8.0, 3.0, 12.0), LookAtPos = Vector3.new(3.5, 3.0, 12.0) },
		},
	},
	{
		ZoneId = "BottledWater",
		FixtureName = "RetailShelf_3",
		FixtureType = "RetailShelf",
		ZoneNameKey = "zone.bottled_water",
		ZoneSignShortTh = "น้ำดื่มสะอาด",
		ZoneSignShortEn = "BOTTLED WATER",
		ProductId = "WaterBottle",
		ProductNameKey = "product.water_bottle",
		TemplateName = "prod_water_bottle",
		PriceBaht = 12,
		NeedsMicrowave = false,
		VariantColors = {
			Color3.fromRGB(96, 186, 245),
			Color3.fromRGB(162, 224, 248),
			Color3.fromRGB(58, 148, 222),
			Color3.fromRGB(110, 214, 204),
		},
		AccentColor = Color3.fromRGB(56, 152, 224),
		BrowsingSpots = {
			{ EntryNode = "A2_S", StandPos = Vector3.new(10.0, 3.0, 16.5), LookAtPos = Vector3.new(14.5, 3.0, 16.5) },
			{ EntryNode = "A2_M", StandPos = Vector3.new(10.0, 3.0, 11.5), LookAtPos = Vector3.new(14.5, 3.0, 11.5) },
			{ EntryNode = "A3_S", StandPos = Vector3.new(19.0, 3.0, 19.5), LookAtPos = Vector3.new(14.5, 3.0, 19.5) },
			{ EntryNode = "A3_M", StandPos = Vector3.new(19.0, 3.0, 11.5), LookAtPos = Vector3.new(14.5, 3.0, 11.5) },
		},
	},
	{
		ZoneId = "DailyEssentials",
		FixtureName = "RetailShelf_4",
		FixtureType = "RetailShelf",
		ZoneNameKey = "zone.daily_essentials",
		ZoneSignShortTh = "ของใช้ประจำวัน",
		ZoneSignShortEn = "DAILY ESSENTIALS",
		ProductId = "TissueBox",
		ProductNameKey = "product.tissue_box",
		TemplateName = "prod_daily_essentials",
		PriceBaht = 45,
		NeedsMicrowave = false,
		VariantColors = {
			Color3.fromRGB(72, 168, 152),
			Color3.fromRGB(164, 128, 204),
			Color3.fromRGB(88, 158, 224),
			Color3.fromRGB(224, 152, 178),
		},
		AccentColor = Color3.fromRGB(72, 168, 152),
		BrowsingSpots = {
			{ EntryNode = "A0_M", StandPos = Vector3.new(-12.0, 3.0, -1.5), LookAtPos = Vector3.new(-7.5, 3.0, -1.5) },
			{ EntryNode = "A0_N", StandPos = Vector3.new(-12.0, 3.0, -6.5), LookAtPos = Vector3.new(-7.5, 3.0, -6.5) },
			{ EntryNode = "A1_M", StandPos = Vector3.new(-3.0, 3.0, -1.5), LookAtPos = Vector3.new(-7.5, 3.0, -1.5) },
			{ EntryNode = "A1_N", StandPos = Vector3.new(-3.0, 3.0, -6.5), LookAtPos = Vector3.new(-7.5, 3.0, -6.5) },
		},
	},
	{
		ZoneId = "Bakery",
		FixtureName = "RetailShelf_5",
		FixtureType = "RetailShelf",
		ZoneNameKey = "zone.bakery",
		ZoneSignShortTh = "เบเกอรี่ & ขนมปัง",
		ZoneSignShortEn = "BAKERY & BREAD",
		ProductId = "BakeryBread",
		ProductNameKey = "product.bakery_bread",
		TemplateName = "prod_bakery_pack",
		PriceBaht = 38,
		NeedsMicrowave = false,
		VariantColors = {
			Color3.fromRGB(218, 168, 78),
			Color3.fromRGB(142, 92, 58),
			Color3.fromRGB(238, 206, 142),
			Color3.fromRGB(226, 128, 148),
		},
		AccentColor = Color3.fromRGB(218, 168, 78),
		BrowsingSpots = {
			{ EntryNode = "A1_M", StandPos = Vector3.new(-1.0, 3.0, -1.5), LookAtPos = Vector3.new(3.5, 3.0, -1.5) },
			{ EntryNode = "A1_N", StandPos = Vector3.new(-1.0, 3.0, -6.5), LookAtPos = Vector3.new(3.5, 3.0, -6.5) },
			{ EntryNode = "A2_M", StandPos = Vector3.new(8.0, 3.0, -1.5), LookAtPos = Vector3.new(3.5, 3.0, -1.5) },
			{ EntryNode = "A2_N", StandPos = Vector3.new(8.0, 3.0, -6.5), LookAtPos = Vector3.new(3.5, 3.0, -6.5) },
		},
	},
	{
		ZoneId = "ReadyMeals",
		FixtureName = "RetailShelf_6",
		FixtureType = "RetailShelf",
		ZoneNameKey = "zone.ready_meals",
		ZoneSignShortTh = "อาหารอุ่นร้อน",
		ZoneSignShortEn = "HOT FOOD",
		ProductId = "BentoMeal",
		ProductNameKey = "product.bento_meal",
		TemplateName = "prod_bento_meal",
		PriceBaht = 59,
		NeedsMicrowave = true,
		Variants = {
			{
				ProductId = "BentoMeal",
				ProductNameKey = "product.bento_meal",
				TemplateName = "prod_bento_meal",
				PriceBaht = 59,
				NeedsMicrowave = true,
			},
			{
				ProductId = "Hamburger",
				ProductNameKey = "product.hamburger",
				TemplateName = "prod_hamburger",
				PriceBaht = 45,
				NeedsMicrowave = true,
			},
			{
				ProductId = "Sandwich",
				ProductNameKey = "product.sandwich",
				TemplateName = "prod_sandwich",
				PriceBaht = 35,
				NeedsMicrowave = true,
			},
		},
		VariantColors = {
			Color3.fromRGB(196, 68, 42),
			Color3.fromRGB(224, 162, 62),
			Color3.fromRGB(78, 164, 92),
			Color3.fromRGB(48, 46, 52),
		},
		AccentColor = Color3.fromRGB(196, 68, 42),
		BrowsingSpots = {
			{ EntryNode = "A2_M", StandPos = Vector3.new(10.0, 3.0, -1.5), LookAtPos = Vector3.new(14.5, 3.0, -1.5) },
			{ EntryNode = "A2_N", StandPos = Vector3.new(10.0, 3.0, -6.5), LookAtPos = Vector3.new(14.5, 3.0, -6.5) },
			{ EntryNode = "A3_M", StandPos = Vector3.new(19.0, 3.0, -1.5), LookAtPos = Vector3.new(14.5, 3.0, -1.5) },
			{ EntryNode = "A3_N", StandPos = Vector3.new(19.0, 3.0, -6.5), LookAtPos = Vector3.new(14.5, 3.0, -6.5) },
		},
	},
	{
		ZoneId = "DairyMilk",
		FixtureName = "FreezerUnit_1",
		FixtureType = "Freezer",
		ZoneNameKey = "zone.dairy_milk",
		ZoneSignShortTh = "นม & โยเกิร์ต",
		ZoneSignShortEn = "DAIRY & MILK",
		ProductId = "MilkCarton",
		ProductNameKey = "product.milk_carton",
		TemplateName = "prod_milk_carton",
		PriceBaht = 28,
		NeedsMicrowave = false,
		AccentColor = Color3.fromRGB(102, 178, 240),
		BrowsingSpots = {
			{ EntryNode = "A0_N", StandPos = Vector3.new(-11.0, 3.0, -13.2), LookAtPos = Vector3.new(-11.0, 3.0, -17.4) },
			{ EntryNode = "A1_N", StandPos = Vector3.new(-7.0, 3.0, -13.2), LookAtPos = Vector3.new(-7.0, 3.0, -17.4) },
		},
	},
	{
		ZoneId = "ColdSoda",
		FixtureName = "FreezerUnit_2",
		FixtureType = "Freezer",
		ZoneNameKey = "zone.cold_soda",
		ZoneSignShortTh = "น้ำอัดลมแช่เย็น",
		ZoneSignShortEn = "CHILLED SODA",
		ProductId = "SodaCan",
		ProductNameKey = "product.soda_can",
		TemplateName = "prod_soda_can",
		PriceBaht = 18,
		NeedsMicrowave = false,
		AccentColor = Color3.fromRGB(205, 48, 68),
		BrowsingSpots = {
			{ EntryNode = "A1_N", StandPos = Vector3.new(1.5, 3.0, -13.2), LookAtPos = Vector3.new(1.5, 3.0, -17.4) },
			{ EntryNode = "A2_N", StandPos = Vector3.new(5.5, 3.0, -13.2), LookAtPos = Vector3.new(5.5, 3.0, -17.4) },
		},
	},
	{
		ZoneId = "IcedCoffee",
		FixtureName = "FreezerUnit_3",
		FixtureType = "Freezer",
		ZoneNameKey = "zone.iced_coffee",
		ZoneSignShortTh = "กาแฟ & ชาเย็น",
		ZoneSignShortEn = "ICED COFFEE",
		ProductId = "IcedCoffee",
		ProductNameKey = "product.iced_coffee",
		TemplateName = "prod_iced_coffee_cup",
		PriceBaht = 42,
		NeedsMicrowave = false,
		AccentColor = Color3.fromRGB(152, 102, 64),
		BrowsingSpots = {
			{ EntryNode = "A2_N", StandPos = Vector3.new(14.5, 3.0, -13.2), LookAtPos = Vector3.new(14.5, 3.0, -17.4) },
			{ EntryNode = "A3_N", StandPos = Vector3.new(18.0, 3.0, -13.2), LookAtPos = Vector3.new(18.0, 3.0, -17.4) },
		},
	},
}

local ByZoneId: { [string]: ProductZoneDef } = {}
local ByFixtureName: { [string]: ProductZoneDef } = {}
local ByProductId: { [string]: ProductZoneDef } = {}
local BrowsingSpotsByFixture: { [string]: { BrowsingSpot } } = {}
local RetailShelfZoneIds: { string } = {}
local RetailShelfFixtureNames: { string } = {}

for _, zone in ipairs(Zones) do
	ByZoneId[zone.ZoneId] = zone
	ByFixtureName[zone.FixtureName] = zone
	ByProductId[zone.ProductId] = zone
	BrowsingSpotsByFixture[zone.FixtureName] = zone.BrowsingSpots
	if zone.FixtureType == "RetailShelf" then
		table.insert(RetailShelfZoneIds, zone.ZoneId)
		table.insert(RetailShelfFixtureNames, zone.FixtureName)
	end
	if zone.Variants then
		for _, v in ipairs(zone.Variants) do
			ByProductId[v.ProductId] = zone
		end
	end
end

local function PickZoneProduct(zone: ProductZoneDef, overrideFixtureName: string?): PickedProductItem
	local fname = overrideFixtureName or zone.FixtureName
	if zone.Variants and #zone.Variants > 0 then
		local picked = zone.Variants[math.random(1, #zone.Variants)]
		return {
			ZoneId = zone.ZoneId,
			FixtureName = fname,
			ProductId = picked.ProductId,
			ProductNameKey = picked.ProductNameKey,
			TemplateName = picked.TemplateName,
			PriceBaht = picked.PriceBaht,
			NeedsMicrowave = picked.NeedsMicrowave,
		}
	end
	return {
		ZoneId = zone.ZoneId,
		FixtureName = fname,
		ProductId = zone.ProductId,
		ProductNameKey = zone.ProductNameKey,
		TemplateName = zone.TemplateName,
		PriceBaht = zone.PriceBaht,
		NeedsMicrowave = zone.NeedsMicrowave,
	}
end

local function GetRandomZone(excludeZoneId: string?): ProductZoneDef
	local candidates: { ProductZoneDef } = {}
	for _, zone in ipairs(Zones) do
		if zone.ZoneId ~= excludeZoneId then
			table.insert(candidates, zone)
		end
	end
	if #candidates == 0 then
		return Zones[1]
	end
	return candidates[math.random(1, #candidates)]
end

return {
	Zones = Zones,
	ByZoneId = ByZoneId,
	ByFixtureName = ByFixtureName,
	ByProductId = ByProductId,
	BrowsingSpotsByFixture = BrowsingSpotsByFixture,
	RetailShelfZoneIds = RetailShelfZoneIds,
	RetailShelfFixtureNames = RetailShelfFixtureNames,
	PickZoneProduct = PickZoneProduct,
	GetRandomZone = GetRandomZone,
}
