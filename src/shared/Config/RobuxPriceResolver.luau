--!strict
--[[
	Moon Mart — Robux Price Resolver
	Prefetches live regional Robux prices via MarketplaceService:GetProductInfo
	and caches them by ItemId, falling back cleanly to configured Robux values.
]]

local MarketplaceService = game:GetService("MarketplaceService")

local ConsumablesConfig = require(script.Parent.ConsumablesConfig)
local MonetizationConfig = require(script.Parent.MonetizationConfig)

type FetchTarget = {
	Key: string,
	AssetId: number,
	PreferredInfoType: Enum.InfoType?,
}

local TARGET_ALIASES: { [string]: string } = {
	StarterPackProduct = "StarterPack",
	ExtraEquipSlotProduct = "ExtraEquipSlot",
	ExtraEquipSlotGamePass = "ExtraEquipSlot",
	FlashlightProProduct = "Flashlight_Pro",
}

local RobuxPriceResolver = {}

local priceCache: { [string]: number } = {}
local callbacks: { () -> () } = {}
local prefetchStarted = false

local function fetchLivePrice(assetId: number, preferredInfoType: Enum.InfoType?): number?
	if type(assetId) ~= "number" or assetId <= 0 then
		return nil
	end

	local primaryType = preferredInfoType or Enum.InfoType.Product
	local secondaryType = if primaryType == Enum.InfoType.Product
		then Enum.InfoType.GamePass
		else Enum.InfoType.Product

	local okPrimary, primaryInfo = pcall(function()
		return MarketplaceService:GetProductInfo(assetId, primaryType)
	end)
	if okPrimary and type(primaryInfo) == "table" then
		local price = primaryInfo.PriceInRobux
		if type(price) == "number" and price > 0 then
			return price
		end
	end

	local okSecondary, secondaryInfo = pcall(function()
		return MarketplaceService:GetProductInfo(assetId, secondaryType)
	end)
	if okSecondary and type(secondaryInfo) == "table" then
		local price = secondaryInfo.PriceInRobux
		if type(price) == "number" and price > 0 then
			return price
		end
	end

	return nil
end

local function fireCallbacks()
	local snapshot = table.clone(callbacks)
	for _, cb in ipairs(snapshot) do
		local ok, err = pcall(cb)
		if not ok then
			warn(`[RobuxPriceResolver] OnPricesUpdated callback error: {err}`)
		end
	end
end

local function buildFetchTargets(): { FetchTarget }
	local targets: { FetchTarget } = {}

	if MonetizationConfig.StarterPackProduct.Id > 0 then
		table.insert(targets, {
			Key = MonetizationConfig.StarterPackProduct.ItemId,
			AssetId = MonetizationConfig.StarterPackProduct.Id,
			PreferredInfoType = Enum.InfoType.Product,
		})
	end

	if MonetizationConfig.ExtraEquipSlotProduct.Id > 0 then
		table.insert(targets, {
			Key = MonetizationConfig.ExtraEquipSlotProduct.ItemId,
			AssetId = MonetizationConfig.ExtraEquipSlotProduct.Id,
			PreferredInfoType = Enum.InfoType.Product,
		})
	end

	if MonetizationConfig.ExtraEquipSlotGamePass.Id > 0 then
		table.insert(targets, {
			Key = "ExtraEquipSlotGamePass",
			AssetId = MonetizationConfig.ExtraEquipSlotGamePass.Id,
			PreferredInfoType = Enum.InfoType.GamePass,
		})
	end

	if MonetizationConfig.FlashlightProProduct.Id > 0 then
		table.insert(targets, {
			Key = MonetizationConfig.FlashlightProProduct.ItemId,
			AssetId = MonetizationConfig.FlashlightProProduct.Id,
			PreferredInfoType = Enum.InfoType.Product,
		})
	end

	for _, pack in ipairs(MonetizationConfig.MoonCoinPacks) do
		if pack.Id > 0 then
			table.insert(targets, {
				Key = pack.ItemId,
				AssetId = pack.Id,
				PreferredInfoType = Enum.InfoType.Product,
			})
		end
	end

	for _, def in ipairs(ConsumablesConfig.List()) do
		if def.RobuxBundle and def.RobuxBundle.ProductId > 0 then
			table.insert(targets, {
				Key = def.Id,
				AssetId = def.RobuxBundle.ProductId,
				PreferredInfoType = Enum.InfoType.Product,
			})
		end
	end

	return targets
end

--[[
	Returns the cached live PriceInRobux if loaded (> 0), otherwise fallbackRobux.
]]
function RobuxPriceResolver.GetDisplayPrice(targetId: string, fallbackRobux: number): number
	if type(targetId) == "string" and targetId ~= "" then
		local direct = priceCache[targetId]
		if type(direct) == "number" and direct > 0 then
			return direct
		end
		local alias = TARGET_ALIASES[targetId]
		if alias then
			local aliased = priceCache[alias]
			if type(aliased) == "number" and aliased > 0 then
				return aliased
			end
		end
		if targetId == "ExtraEquipSlot" then
			local passPrice = priceCache["ExtraEquipSlotGamePass"]
			if type(passPrice) == "number" and passPrice > 0 then
				return passPrice
			end
		end
	end
	return fallbackRobux
end

--[[
	Idempotently prefetches live Robux prices for all configured products and game passes.
	Fires OnPricesUpdated callbacks once the batch finishes updating cached prices.
]]
function RobuxPriceResolver.PrefetchAll(): ()
	if prefetchStarted then
		return
	end
	prefetchStarted = true

	task.spawn(function()
		local targets = buildFetchTargets()
		local pending = #targets
		if pending == 0 then
			return
		end

		local dirty = false
		for _, target in ipairs(targets) do
			task.spawn(function()
				local price = fetchLivePrice(target.AssetId, target.PreferredInfoType)
				if price and price > 0 and priceCache[target.Key] ~= price then
					priceCache[target.Key] = price
					dirty = true
				end
				pending -= 1
			end)
		end

		local deadline = os.clock() + 3.0
		while pending > 0 and os.clock() < deadline do
			task.wait(0.05)
		end

		if dirty then
			dirty = false
			fireCallbacks()
		end

		-- If any slow call remained past the initial 3s batch window, flush once more when done.
		if pending > 0 then
			while pending > 0 do
				task.wait(0.1)
			end
			if dirty then
				dirty = false
				fireCallbacks()
			end
		end
	end)
end

--[[
	Registers a callback invoked when live prices are updated. Returns a disconnect function.
]]
function RobuxPriceResolver.OnPricesUpdated(callback: () -> ()): () -> ()
	if type(callback) ~= "function" then
		return function() end
	end
	if table.find(callbacks, callback) == nil then
		table.insert(callbacks, callback)
	end
	return function()
		local idx = table.find(callbacks, callback)
		if idx then
			table.remove(callbacks, idx)
		end
	end
end

return table.freeze(RobuxPriceResolver)
