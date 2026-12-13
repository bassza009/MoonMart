--!strict
--[[
	Moon Mart — Central Monetization Configuration
	Single source of truth for Robux Developer Products and GamePasses.
	Replace 0 IDs with live Creator Dashboard IDs when ready to enable Robux purchases.
]]

local ConsumablesConfig = require(script.Parent.ConsumablesConfig)
local Types = require(script.Parent.Parent.Types)

export type GamePassDef = {
	Id: number,
	Robux: number,
	AttributeName: string,
	LegacyAttributeName: string,
}

export type FlashlightProProductDef = {
	Id: number,
	Robux: number,
	ItemId: string,
}

export type ProductTargetInfo = {
	ProductId: number,
	Robux: number,
	Kind: "Consumable" | "Permanent" | "MoonCoins" | "StarterPack",
	ItemId: string,
	Count: number,
}

export type MoonCoinPackDef = {
	Id: number,
	Robux: number,
	Coins: number,
	ItemId: string,
	NameKey: string,
}

type MonetizationProductReward = Types.MonetizationProductReward

local MonetizationConfig = {}

-- 3rd Hand Equipment Slot GamePass (checked via HasExtraSlot + legacy HasPocketSlotPass compat)
MonetizationConfig.ExtraEquipSlotGamePass = table.freeze({
	Id = 2111294899,
	Robux = 149,
	AttributeName = "HasExtraSlot",
	LegacyAttributeName = "HasPocketSlotPass",
}) :: GamePassDef

-- Developer Product for 3rd Hand Equipment Slot (when created as a Product instead of a GamePass)
MonetizationConfig.ExtraEquipSlotProduct = table.freeze({
	Id = 3740658303,
	Robux = 149,
	ItemId = "ExtraEquipSlot",
}) :: FlashlightProProductDef

-- One-time Lobby Starter Pack Developer Product
MonetizationConfig.StarterPackProduct = table.freeze({
	Id = 3740658154,
	Robux = 69,
	ItemId = "StarterPack",
}) :: FlashlightProProductDef

-- Robux Developer Product for Pro Flashlight (0 = not configured yet)
MonetizationConfig.FlashlightProProduct = table.freeze({
	Id = 2108583039,
	Robux = 49,
	ItemId = "Flashlight_Pro",
}) :: FlashlightProProductDef

-- Lobby-only Robux Moon Coin Packs
MonetizationConfig.MoonCoinPacks = table.freeze({
	table.freeze({
		Id = 3740804764,
		Robux = 210,
		Coins = 10000,
		ItemId = "MoonCoin_10000",
		NameKey = "shop.mooncoin_10k.name",
	}),
	table.freeze({
		Id = 3740804880,
		Robux = 410,
		Coins = 25000,
		ItemId = "MoonCoin_25000",
		NameKey = "shop.mooncoin_25k.name",
	}),
	table.freeze({
		Id = 3740804904,
		Robux = 800,
		Coins = 50000,
		ItemId = "MoonCoin_50000",
		NameKey = "shop.mooncoin_50k.name",
	}),
}) :: { MoonCoinPackDef }

--[[
	Resolves a Roblox Developer ProductId to its reward payload.
	Checks ConsumablesConfig.List() (RobuxBundle.ProductId > 0), FlashlightProProduct, ExtraEquipSlotProduct, and MoonCoinPacks.
]]
function MonetizationConfig.ResolveProduct(productId: number): MonetizationProductReward?
	if type(productId) ~= "number" or productId ~= productId or productId <= 0 then
		return nil
	end

	for _, pack in ipairs(MonetizationConfig.MoonCoinPacks) do
		if pack.Id > 0 and pack.Id == productId then
			return {
				Kind = "MoonCoins",
				ItemId = pack.ItemId,
				Count = pack.Coins,
			}
		end
	end

	if MonetizationConfig.StarterPackProduct.Id > 0 and MonetizationConfig.StarterPackProduct.Id == productId then
		return {
			Kind = "StarterPack",
			ItemId = MonetizationConfig.StarterPackProduct.ItemId,
			Count = 1,
		}
	end

	if MonetizationConfig.ExtraEquipSlotProduct.Id > 0 and MonetizationConfig.ExtraEquipSlotProduct.Id == productId then
		return {
			Kind = "Permanent",
			ItemId = MonetizationConfig.ExtraEquipSlotProduct.ItemId,
			Count = 1,
		}
	end

	if MonetizationConfig.FlashlightProProduct.Id > 0 and MonetizationConfig.FlashlightProProduct.Id == productId then
		return {
			Kind = "Permanent",
			ItemId = MonetizationConfig.FlashlightProProduct.ItemId,
			Count = 1,
		}
	end

	for _, def in ipairs(ConsumablesConfig.List()) do
		if def.RobuxBundle and def.RobuxBundle.ProductId > 0 and def.RobuxBundle.ProductId == productId then
			return {
				Kind = "Consumable",
				ItemId = def.Id,
				Count = def.RobuxBundle.Count,
			}
		end
	end

	return nil
end

--[[
	Looks up product metadata by target item ID (e.g. "Flashlight_Pro", "EnergyDrink").
]]
function MonetizationConfig.GetProductByTargetId(targetId: string): ProductTargetInfo?
	if type(targetId) ~= "string" or targetId == "" then
		return nil
	end

	if targetId == MonetizationConfig.StarterPackProduct.ItemId or targetId == "StarterPackProduct" then
		return {
			ProductId = MonetizationConfig.StarterPackProduct.Id,
			Robux = MonetizationConfig.StarterPackProduct.Robux,
			Kind = "StarterPack",
			ItemId = MonetizationConfig.StarterPackProduct.ItemId,
			Count = 1,
		}
	end

	if targetId == MonetizationConfig.ExtraEquipSlotProduct.ItemId or targetId == "ExtraEquipSlotProduct" then
		return {
			ProductId = MonetizationConfig.ExtraEquipSlotProduct.Id,
			Robux = MonetizationConfig.ExtraEquipSlotProduct.Robux,
			Kind = "Permanent",
			ItemId = MonetizationConfig.ExtraEquipSlotProduct.ItemId,
			Count = 1,
		}
	end

	if targetId == MonetizationConfig.FlashlightProProduct.ItemId or targetId == "FlashlightProProduct" then
		return {
			ProductId = MonetizationConfig.FlashlightProProduct.Id,
			Robux = MonetizationConfig.FlashlightProProduct.Robux,
			Kind = "Permanent",
			ItemId = MonetizationConfig.FlashlightProProduct.ItemId,
			Count = 1,
		}
	end

	for _, pack in ipairs(MonetizationConfig.MoonCoinPacks) do
		if targetId == pack.ItemId then
			return {
				ProductId = pack.Id,
				Robux = pack.Robux,
				Kind = "MoonCoins",
				ItemId = pack.ItemId,
				Count = pack.Coins,
			}
		end
	end

	local def = ConsumablesConfig.Get(targetId)
	if def and def.RobuxBundle then
		return {
			ProductId = def.RobuxBundle.ProductId,
			Robux = def.RobuxBundle.Robux,
			Kind = "Consumable",
			ItemId = def.Id,
			Count = def.RobuxBundle.Count,
		}
	end

	return nil
end

--[[
	Looks up GamePass metadata by target identifier or attribute name.
]]
function MonetizationConfig.GetGamePass(targetId: string?): GamePassDef?
	local pass = MonetizationConfig.ExtraEquipSlotGamePass
	if
		targetId == nil
		or targetId == ""
		or targetId == "ExtraEquipSlot"
		or targetId == "ExtraEquipSlotGamePass"
		or targetId == pass.AttributeName
		or targetId == pass.LegacyAttributeName
	then
		return pass
	end
	return nil
end

function MonetizationConfig.IsProductConfigured(targetId: string): boolean
	local info = MonetizationConfig.GetProductByTargetId(targetId)
	return info ~= nil and info.ProductId > 0
end

function MonetizationConfig.IsGamePassConfigured(targetId: string?): boolean
	local pass = MonetizationConfig.GetGamePass(targetId)
	if pass ~= nil and pass.Id > 0 then
		return true
	end
	return MonetizationConfig.ExtraEquipSlotProduct.Id > 0
end

return table.freeze(MonetizationConfig)
