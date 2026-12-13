--!strict
--[[
	Moon Mart — Lobby Place Server Entry Point (12 Players Max)
	Boots SharedServer & Lobby Services via Bootstrapper and handles PlayerAdded gate + locale sync.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Bootstrapper = require(Shared.Bootstrapper)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

local SharedServer = ServerScriptService.SharedServer
local ProfileStoreService = require(SharedServer.ProfileStoreService)
local MonetizationService = require(SharedServer.MonetizationService)

local Services = script.Services
local TutorialGateService = require(Services.TutorialGateService)
local RoomMatchmakingService = require(Services.RoomMatchmakingService)
local ShopCodexService = require(Services.ShopCodexService)

type LocaleCode = Types.LocaleCode

Remotes.Init()

Bootstrapper.Run("LobbyServer", {
	ProfileStoreService,
	MonetizationService,
	TutorialGateService,
	RoomMatchmakingService,
	ShopCodexService,
})

local function onPlayerAdded(player: Player)
	local profile = ProfileStoreService:LoadProfile(player)
	if not profile then
		return
	end
	TutorialGateService:CheckPlayerGate(player, profile)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

Remotes.GetEvent("Shared", "SetLocale").OnServerEvent:Connect(function(player: Player, locale: unknown)
	if locale == "th" or locale == "en" then
		ProfileStoreService:SetLocale(player, locale :: LocaleCode)
	end
end)
