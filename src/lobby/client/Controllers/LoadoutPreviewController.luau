--!strict
--[[
	Moon Mart — Lobby Loadout & R6 Cosmetic Preview Controller
	Applies equipped starter tools, charms, and titles to the local Lobby preview UI/rig.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry

local LoadoutPreviewController = {
	Name = "LoadoutPreviewController",
}

function LoadoutPreviewController:Init(_registry: ServiceRegistry)
end

function LoadoutPreviewController:Start()
end

function LoadoutPreviewController:ApplyLoadout(loadout: { StarterTool: string, CharmId: string?, CosmeticTitle: string })
	local starterTool = ShopAndCodexConfig.ShopItems[loadout.StarterTool]
	local titleDef = ShopAndCodexConfig.ShopItems[loadout.CosmeticTitle]
	-- TODO(Phase 4/5): Preview starter tool/charm on Lobby R6 rig and update title badge
	local _ = starterTool and titleDef
end

return LoadoutPreviewController
