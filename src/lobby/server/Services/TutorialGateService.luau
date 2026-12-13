--!strict
--[[
	Moon Mart — Strict Forced Solo Tutorial Gate
	First-time players with HasCompletedTutorial == false are routed to a Solo Reserved Shift Place
	(mode = "tutorial") before Lobby co-op rooms unlock. Also handles Replay Tutorial requests.
]]

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

local SharedServer = ServerScriptService.SharedServer
local TeleportUtil = require(SharedServer.TeleportUtil)

type PlayerProfile = Types.PlayerProfile
type ServiceRegistry = Types.ServiceRegistry
type TeleportPayload = Types.TeleportPayload

local TutorialGateService = {
	Name = "TutorialGateService",
	AllowStudioLobbyBypass = true, -- Set to false when testing strict forced tutorial teleport in live Places
}

local profileStoreService: any = nil

function TutorialGateService:Init(registry: ServiceRegistry)
	profileStoreService = registry.ProfileStoreService
end

function TutorialGateService:Start()
	local replayRemote = Remotes.GetEvent("Lobby", "ReplayTutorial")
	replayRemote.OnServerEvent:Connect(function(player: Player)
		local profile = profileStoreService:GetProfile(player) :: PlayerProfile?
		local locale = if profile then profile.Settings.Locale else "th"
		self:SendToSoloTutorial(player, locale)
	end)
end

function TutorialGateService:CheckPlayerGate(player: Player, profile: PlayerProfile)
	if profile.HasCompletedTutorial then
		return
	end

	if RunService:IsStudio() and self.AllowStudioLobbyBypass then
		warn(
			`[TutorialGateService] {player.Name} has HasCompletedTutorial == false (bypassed in Studio because AllowStudioLobbyBypass = true).`
		)
		return
	end

	self:SendToSoloTutorial(player, profile.Settings.Locale)
end

function TutorialGateService:SendToSoloTutorial(player: Player, locale: Types.LocaleCode)
	local payload: TeleportPayload = {
		MatchId = `TUTORIAL_{player.UserId}_{HttpService:GenerateGUID(false)}`,
		Mode = "tutorial",
		Difficulty = "Normal",
		HostUserId = player.UserId,
		PartyUserIds = { player.UserId },
		PartySize = 1,
		PreferredLocale = locale,
	}
	TeleportUtil.ReserveAndTeleportToShift({ player }, payload)
end

return TutorialGateService
