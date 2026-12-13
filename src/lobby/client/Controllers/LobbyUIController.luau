--!strict
--[[
	Moon Mart — Lobby UI Controller
	Handles Room Creator (1-4P), Replay Tutorial, Shop/Codex sync, and TH/EN language toggle.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type DifficultyMode = Types.DifficultyMode
type LocaleCode = Types.LocaleCode
type PlayerProfile = Types.PlayerProfile
type ServiceRegistry = Types.ServiceRegistry

local LobbyUIController = {
	Name = "LobbyUIController",
}

local latestProfile: PlayerProfile? = nil
local latestRooms: { any } = {}
local loadoutPreviewController: any = nil

function LobbyUIController:Init(registry: ServiceRegistry)
	loadoutPreviewController = registry.LoadoutPreviewController
end

function LobbyUIController:Start()
	Remotes.GetEvent("Shared", "ProfileSync").OnClientEvent:Connect(function(profile: PlayerProfile)
		latestProfile = profile
		if profile.Settings and profile.Settings.Locale then
			i18n.SetLocale(profile.Settings.Locale)
		end
		if loadoutPreviewController then
			loadoutPreviewController:ApplyLoadout(profile.EquippedLoadout)
		end
		-- TODO(Phase 4): Refresh Lobby Shop, Codex, MoonCoins, and Tutorial Replay buttons
	end)

	Remotes.GetEvent("Lobby", "RoomStateUpdated").OnClientEvent:Connect(function(rooms: { any })
		latestRooms = rooms
		-- TODO(Phase 4): Re-render Lobby Room Browser (1-4P rooms)
	end)
end

function LobbyUIController:CreateRoom(difficulty: DifficultyMode): (boolean, any)
	return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("CreateRoom", difficulty)
end

function LobbyUIController:JoinRoom(roomId: string): (boolean, any)
	return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("JoinRoom", roomId)
end

function LobbyUIController:LeaveRoom(): (boolean, any)
	return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("LeaveRoom")
end

function LobbyUIController:StartMatch(): (boolean, any)
	return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("StartMatch")
end

function LobbyUIController:ReplayTutorial()
	Remotes.GetEvent("Lobby", "ReplayTutorial"):FireServer()
end

function LobbyUIController:SetLocale(locale: LocaleCode)
	i18n.SetLocale(locale)
	Remotes.GetEvent("Shared", "SetLocale"):FireServer(locale)
end

function LobbyUIController:GetLatestProfile(): PlayerProfile?
	return latestProfile
end

function LobbyUIController:GetLatestRooms(): { any }
	return latestRooms
end

return LobbyUIController
