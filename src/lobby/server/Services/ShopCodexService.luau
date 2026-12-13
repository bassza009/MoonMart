--!strict
--[[
	Moon Mart — Lobby Shop, Loadout & Codex Service
	Server-authoritative Moon Coins purchases and starter equipment equipping.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

type PlayerProfile = Types.PlayerProfile
type ServiceRegistry = Types.ServiceRegistry

local ShopCodexService = {
	Name = "ShopCodexService",
}

local profileStoreService: any = nil

function ShopCodexService:Init(registry: ServiceRegistry)
	profileStoreService = registry.ProfileStoreService
end

function ShopCodexService:Start()
	local shopRemote = Remotes.GetFunction("Lobby", "ShopAction")
	shopRemote.OnServerInvoke = function(player: Player, action: unknown, itemId: unknown)
		if type(itemId) ~= "string" then
			return false, "InvalidItemId"
		end
		if action == "BuyItem" then
			return self:BuyItem(player, itemId)
		elseif action == "EquipItem" then
			return self:EquipItem(player, itemId)
		end
		return false, "InvalidShopAction"
	end
end

function ShopCodexService:BuyItem(player: Player, itemId: string): (boolean, string)
	local itemDef = ShopAndCodexConfig.ShopItems[itemId]
	if not itemDef then
		return false, "UnknownItem"
	end

	local profile = profileStoreService:GetProfile(player) :: PlayerProfile?
	if not profile then
		return false, "ProfileNotLoaded"
	end

	if profile.OwnedItems[itemId] then
		return false, "AlreadyOwned"
	end

	if profile.MoonCoins < itemDef.PriceMoonCoins then
		return false, "InsufficientMoonCoins"
	end

	profile.MoonCoins -= itemDef.PriceMoonCoins
	profile.OwnedItems[itemId] = true
	profileStoreService:SyncToClient(player)
	return true, "Purchased"
end

function ShopCodexService:EquipItem(player: Player, itemId: string): (boolean, string)
	local itemDef = ShopAndCodexConfig.ShopItems[itemId]
	if not itemDef then
		return false, "UnknownItem"
	end

	local profile = profileStoreService:GetProfile(player) :: PlayerProfile?
	if not profile then
		return false, "ProfileNotLoaded"
	end

	if not profile.OwnedItems[itemId] then
		return false, "NotOwned"
	end

	if itemDef.Category == "StarterTool" then
		profile.EquippedLoadout.StarterTool = itemId
	elseif itemDef.Category == "Charm" then
		profile.EquippedLoadout.CharmId = itemId
	elseif itemDef.Category == "CosmeticTitle" then
		profile.EquippedLoadout.CosmeticTitle = itemId
	end

	profileStoreService:SyncToClient(player)
	return true, "Equipped"
end

return ShopCodexService
