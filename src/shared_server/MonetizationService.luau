--!strict
--[[
	Moon Mart — Robux Monetization Service (SharedServer)
	Handles MarketplaceService.ProcessReceipt for Developer Products, GamePass ownership
	replication (HasExtraSlot), and safe purchase prompting across Lobby & Shift servers.
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local MonetizationConfig = require(Shared.Config.MonetizationConfig)
local Types = require(Shared.Types)

local DefaultProfileStoreService = require(script.Parent.ProfileStoreService)

type ServiceRegistry = Types.ServiceRegistry
type MonetizationGrantedPayload = Types.MonetizationGrantedPayload
export type GrantedCallback = (Player, MonetizationGrantedPayload) -> ()

local MonetizationService = {
	Name = "MonetizationService",
}

local profileStoreService: any = DefaultProfileStoreService
local grantedCallbacks: { GrantedCallback } = {}
local started = false
local assetKindCache: { [number]: "Product" | "GamePass" } = {}

local function detectAssetKind(assetId: number): "Product" | "GamePass" | "Unknown"
	if assetId <= 0 then
		return "Unknown"
	end
	local cached = assetKindCache[assetId]
	if cached then
		return cached
	end
	local okProd, prodInfo = pcall(function()
		return MarketplaceService:GetProductInfo(assetId, Enum.InfoType.Product)
	end)
	if okProd and type(prodInfo) == "table" then
		assetKindCache[assetId] = "Product"
		return "Product"
	end
	local okPass, passInfo = pcall(function()
		return MarketplaceService:GetProductInfo(assetId, Enum.InfoType.GamePass)
	end)
	if okPass and type(passInfo) == "table" then
		assetKindCache[assetId] = "GamePass"
		return "GamePass"
	end
	return "Unknown"
end

local function fireGranted(player: Player, payload: MonetizationGrantedPayload)
	local snapshot = table.clone(grantedCallbacks)
	for _, cb in ipairs(snapshot) do
		local ok, err = pcall(cb, player, payload)
		if not ok then
			warn(`[MonetizationService] onGranted callback error: {err}`)
		end
	end
end

local function grantExtraSlotAttribute(player: Player, passId: number, notify: boolean)
	local pass = MonetizationConfig.ExtraEquipSlotGamePass
	local alreadyHad = player:GetAttribute(pass.AttributeName) == true
		or player:GetAttribute(pass.LegacyAttributeName) == true
	if player:GetAttribute(pass.AttributeName) ~= true then
		player:SetAttribute(pass.AttributeName, true)
	end
	if notify and not alreadyHad then
		fireGranted(player, {
			Kind = "GamePass",
			ItemId = "ExtraEquipSlot",
			Count = 1,
			GamePassId = passId,
		})
	end
end

local function checkPlayerGamePasses(player: Player)
	local pass = MonetizationConfig.ExtraEquipSlotGamePass
	-- Preserve legacy or Studio test attributes when present
	if player:GetAttribute(pass.LegacyAttributeName) == true and player:GetAttribute(pass.AttributeName) ~= true then
		player:SetAttribute(pass.AttributeName, true)
	end
	if player:GetAttribute(pass.AttributeName) ~= true and pass.Id > 0 then
		task.spawn(function()
			local ok, owns = pcall(function()
				return MarketplaceService:UserOwnsGamePassAsync(player.UserId, pass.Id)
			end)
			if player.Parent ~= Players then
				return
			end
			if ok and owns == true then
				grantExtraSlotAttribute(player, pass.Id, true)
			elseif not ok then
				warn(`[MonetizationService] UserOwnsGamePassAsync failed for {player.Name}: {owns}`)
			end
		end)
	end

	local proProd = MonetizationConfig.FlashlightProProduct
	if proProd.Id > 0 then
		task.spawn(function()
			if detectAssetKind(proProd.Id) ~= "GamePass" then
				return
			end
			local ok, owns = pcall(function()
				return MarketplaceService:UserOwnsGamePassAsync(player.UserId, proProd.Id)
			end)
			if player.Parent ~= Players or not (ok and owns == true) then
				if not ok then
					warn(`[MonetizationService] UserOwnsGamePassAsync failed for {player.Name} ({proProd.ItemId}): {owns}`)
				end
				return
			end
			local deadline = os.clock() + 5.0
			while
				player.Parent == Players
				and (not profileStoreService or not profileStoreService:GetProfile(player))
				and os.clock() < deadline
			do
				task.wait(0.25)
			end
			if player.Parent ~= Players or not profileStoreService then
				return
			end
			local prof = profileStoreService:GetProfile(player)
			if prof and not (prof.OwnedItems and prof.OwnedItems.Flashlight_Pro == true) then
				if profileStoreService:GrantPermanentItem(player, "Flashlight_Pro") then
					fireGranted(player, {
						Kind = "Permanent",
						ItemId = "Flashlight_Pro",
						Count = 1,
						GamePassId = proProd.Id,
					})
				end
			end
		end)
	end
end

local function grantProductReward(player: Player, reward: Types.MonetizationProductReward): boolean
	if not profileStoreService or not profileStoreService:GetProfile(player) then
		return false
	end
	if reward.Kind == "Permanent" then
		local granted = profileStoreService:GrantPermanentItem(player, reward.ItemId)
		if granted and reward.ItemId == "ExtraEquipSlot" then
			grantExtraSlotAttribute(player, 0, false)
		end
		return granted
	elseif reward.Kind == "Consumable" then
		return profileStoreService:GrantConsumableCount(player, reward.ItemId, reward.Count)
	elseif reward.Kind == "MoonCoins" then
		profileStoreService:AddMoonCoins(player, reward.Count)
		profileStoreService:SyncToClient(player)
		return true
	elseif reward.Kind == "StarterPack" then
		return profileStoreService:GrantStarterPack(player)
	end
	return false
end

local function processReceipt(receiptInfo: { [string]: any }): Enum.ProductPurchaseDecision
	local playerId = receiptInfo.PlayerId
	local productId = receiptInfo.ProductId
	local receiptId = receiptInfo.PurchaseId
	if type(playerId) ~= "number" or type(productId) ~= "number" or type(receiptId) ~= "string" or receiptId == "" then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local player = Players:GetPlayerByUserId(playerId)
	if not player or player.Parent ~= Players then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	if not profileStoreService or not profileStoreService:GetProfile(player) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	if profileStoreService:HasProcessedReceipt(player, receiptId) then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	local reward = MonetizationConfig.ResolveProduct(productId)
	if not reward then
		warn(`[MonetizationService] Unrecognized or unconfigured ProductId: {productId}`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local granted = grantProductReward(player, reward)

	if not granted then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	profileStoreService:RecordProcessedReceipt(player, receiptId)
	fireGranted(player, {
		Kind = reward.Kind,
		ItemId = reward.ItemId,
		Count = reward.Count,
		ProductId = productId,
	})
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function MonetizationService:Init(registry: ServiceRegistry)
	if registry and registry.ProfileStoreService then
		profileStoreService = registry.ProfileStoreService
	end
end

function MonetizationService:OnGranted(callback: GrantedCallback): () -> ()
	if type(callback) ~= "function" then
		return function() end
	end
	if table.find(grantedCallbacks, callback) == nil then
		table.insert(grantedCallbacks, callback)
	end
	return function()
		local idx = table.find(grantedCallbacks, callback)
		if idx then
			table.remove(grantedCallbacks, idx)
		end
	end
end

function MonetizationService:Start(onGrantedCallback: GrantedCallback?)
	if onGrantedCallback ~= nil then
		self:OnGranted(onGrantedCallback)
	end

	if started then
		return
	end
	started = true

	MarketplaceService.ProcessReceipt = processReceipt

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(
		function(player: Player, gamePassId: number, wasPurchased: boolean)
			if not wasPurchased or player.Parent ~= Players then
				return
			end
			local pass = MonetizationConfig.ExtraEquipSlotGamePass
			if pass.Id > 0 and gamePassId == pass.Id then
				grantExtraSlotAttribute(player, pass.Id, true)
				return
			end
			local reward = MonetizationConfig.ResolveProduct(gamePassId)
			if not reward or not profileStoreService then
				return
			end
			local prof = profileStoreService:GetProfile(player)
			if not prof then
				return
			end
			if reward.Kind == "Permanent" then
				if not (prof.OwnedItems and prof.OwnedItems[reward.ItemId] == true) then
					if grantProductReward(player, reward) then
						fireGranted(player, {
							Kind = reward.Kind,
							ItemId = reward.ItemId,
							Count = reward.Count,
							GamePassId = gamePassId,
						})
					end
				end
			else
				local receiptKey = "GP_" .. tostring(gamePassId)
				if not profileStoreService:HasProcessedReceipt(player, receiptKey) then
					if grantProductReward(player, reward) then
						profileStoreService:RecordProcessedReceipt(player, receiptKey)
						fireGranted(player, {
							Kind = reward.Kind,
							ItemId = reward.ItemId,
							Count = reward.Count,
							GamePassId = gamePassId,
						})
					end
				end
			end
		end
	)

	Players.PlayerAdded:Connect(function(player: Player)
		checkPlayerGamePasses(player)
	end)

	for _, player in ipairs(Players:GetPlayers()) do
		checkPlayerGamePasses(player)
	end
end

function MonetizationService:HasExtraSlot(player: Player): boolean
	local pass = MonetizationConfig.ExtraEquipSlotGamePass
	if player:GetAttribute(pass.AttributeName) == true
		or player:GetAttribute(pass.LegacyAttributeName) == true
	then
		return true
	end
	if profileStoreService and profileStoreService.GetProfile then
		local prof = profileStoreService:GetProfile(player)
		if prof and prof.OwnedItems and prof.OwnedItems.ExtraEquipSlot == true then
			return true
		end
	end
	return false
end

function MonetizationService:PromptPurchase(
	player: Player,
	kind: "Product" | "GamePass",
	targetId: string
): (boolean, string)
	if not player or player.Parent ~= Players then
		return false, "InvalidPlayer"
	end
	if type(targetId) ~= "string" or targetId == "" then
		return false, "InvalidTarget"
	end

	if kind == "Product" then
		local info = MonetizationConfig.GetProductByTargetId(targetId)
		if not info then
			return false, "UnknownProduct"
		end
		local prof = if profileStoreService and profileStoreService.GetProfile
			then profileStoreService:GetProfile(player)
			else nil
		if info.Kind == "StarterPack" then
			if prof and prof.OwnedItems and prof.OwnedItems.StarterPack == true then
				return false, "AlreadyOwned"
			end
		elseif info.Kind == "Permanent" then
			if info.ItemId == "ExtraEquipSlot" and self:HasExtraSlot(player) then
				return false, "AlreadyOwned"
			end
			if prof and prof.OwnedItems and prof.OwnedItems[info.ItemId] == true then
				return false, "AlreadyOwned"
			end
		end
		if info.ProductId <= 0 then
			return false, "NotConfigured"
		end
		local detectedKind = detectAssetKind(info.ProductId)
		if detectedKind == "GamePass" then
			if info.Kind ~= "Permanent" and profileStoreService and profileStoreService:HasProcessedReceipt(player, "GP_" .. tostring(info.ProductId)) then
				return false, "AlreadyOwned"
			end
			local ok, err = pcall(function()
				MarketplaceService:PromptGamePassPurchase(player, info.ProductId)
			end)
			if not ok then
				warn(`[MonetizationService] PromptGamePassPurchase failed ({targetId}): {err}`)
				return false, "PromptFailed"
			end
			return true, "Prompted"
		end
		local ok, err = pcall(function()
			MarketplaceService:PromptProductPurchase(player, info.ProductId)
		end)
		if not ok then
			warn(`[MonetizationService] PromptProductPurchase failed ({targetId}): {err}`)
			return false, "PromptFailed"
		end
		return true, "Prompted"
	elseif kind == "GamePass" then
		local pass = MonetizationConfig.GetGamePass(targetId)
		if not pass then
			return false, "UnknownGamePass"
		end
		if self:HasExtraSlot(player) then
			return false, "AlreadyOwned"
		end
		if pass.Id > 0 then
			local ok, err = pcall(function()
				MarketplaceService:PromptGamePassPurchase(player, pass.Id)
			end)
			if not ok then
				warn(`[MonetizationService] PromptGamePassPurchase failed ({targetId}): {err}`)
				return false, "PromptFailed"
			end
			return true, "Prompted"
		end
		local fallbackProd = MonetizationConfig.ExtraEquipSlotProduct
		if fallbackProd.Id > 0 then
			local ok, err = pcall(function()
				MarketplaceService:PromptProductPurchase(player, fallbackProd.Id)
			end)
			if not ok then
				warn(`[MonetizationService] PromptProductPurchase failed ({targetId}): {err}`)
				return false, "PromptFailed"
			end
			return true, "Prompted"
		end
		return false, "NotConfigured"
	end

	return false, "InvalidKind"
end

return MonetizationService
