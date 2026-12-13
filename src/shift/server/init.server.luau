--!strict
--[[
	Moon Mart — Shift Place Server Entry Point (Title Menu, Single-Place Start/Restart, 1-4 Players)
	Starts in TitleMenu phase over an animated exterior & CCTV camera backdrop, then handles
	Create New Shift, Tutorial, Restart Shift, Return to Title Menu, Shop & Codex in-place.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

Players.CharacterAutoLoads = false
local IS_RESERVED_SHIFT = game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0

local Shared = ReplicatedStorage.Shared
local Bootstrapper = require(Shared.Bootstrapper)
local ConsumablesConfig = require(Shared.Config.ConsumablesConfig)
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

local SharedServer = ServerScriptService.SharedServer
local AssetValidator = require(SharedServer.AssetValidator)
local MonetizationService = require(SharedServer.MonetizationService)
local ProfileStoreService = require(SharedServer.ProfileStoreService)
local TeleportUtil = require(SharedServer.TeleportUtil)

local Services = script.Services
local ShiftStateService = require(Services.ShiftStateService)
local TutorialService = require(Services.TutorialService)
local StrikeService = require(Services.StrikeService)
local RuleEngineService = require(Services.RuleEngineService)
local StoreDutyService = require(Services.StoreDutyService)
local NpcDirectorService = require(Services.NpcDirectorService)
local EventDirectorService = require(Services.EventDirectorService)
local InventoryService = require(Services.InventoryService)
local PocketService = require(Services.PocketService)
local IndexService = require(Services.IndexService)
local UniformService = require(Services.UniformService)
local EndingService = require(Services.EndingService)
local DoorService = require(Services.DoorService)
local OnlineRoomService = require(Services.OnlineRoomService)

type DifficultyMode = Types.DifficultyMode
type LocaleCode = Types.LocaleCode
type TeleportPayload = Types.TeleportPayload

Remotes.Init()
AssetValidator.ValidateStoreMap()
-- Free-model props that are Roblox Tools get picked up by walking into them and freeze the player (anchored parts)
require(Services.PropToolGuard).Start()
-- docs/17 C4: the Index's 3D photos need client copies of the ghost and customer models
task.defer(function()
	require(Services.IndexModels).Publish()
end)

Bootstrapper.Run("ShiftServer", {
	ProfileStoreService,
	MonetizationService,
	ShiftStateService,
	StrikeService,
	InventoryService,
	PocketService,
	IndexService,
	UniformService,
	RuleEngineService,
	StoreDutyService,
	NpcDirectorService,
	EventDirectorService,
	TutorialService,
	EndingService,
	DoorService,
	OnlineRoomService,
})

local lastDifficulty: DifficultyMode = "Normal"
local lastPartyMode = "Solo"
local continueVotes: { [number]: boolean } = {}
local unstuckCooldowns: { [number]: number } = {}
local UNSTUCK_COOLDOWN_SEC = 30
local reservedPayload: TeleportPayload? = nil
local reservedSessionBooted = false
local loadedProfilePlayers: { [Player]: boolean } = {}
local sessionInitializedUsers: { [number]: boolean } = {}

local function destroyPlayerCharacter(player: Player)
	local char = player.Character
	if char then
		player.Character = nil
		char:Destroy()
	end
end

local function extractValidTeleportPayload(player: Player): TeleportPayload?
	local joinData = player:GetJoinData()
	local rawTeleportData = joinData and joinData.TeleportData
	if
		type(rawTeleportData) == "table"
		and (rawTeleportData :: any).MatchId ~= nil
		and not (rawTeleportData :: any).IsDevMock
	then
		return rawTeleportData :: TeleportPayload
	end
	return nil
end

local function isUserInPayloadParty(userId: number, payload: TeleportPayload): boolean
	if type(payload.PartyUserIds) ~= "table" or #payload.PartyUserIds == 0 then
		return payload.HostUserId == userId
	end
	return table.find(payload.PartyUserIds, userId) ~= nil
end

local function isInteriorPos(pos: Vector3): boolean
	local b = (Constants.RedHunt and Constants.RedHunt.BuildingBounds) or Constants.PremisesBounds
	if not b then
		return false
	end
	return pos.X >= b.MinX
		and pos.X <= b.MaxX
		and pos.Z >= b.MinZ
		and pos.Z <= b.MaxZ
		and pos.Y >= -5
		and pos.Y <= 40
end

local function findInteriorUnstuckCFrame(): CFrame
	local candidates: { BasePart } = {}
	for _, inst in ipairs(workspace:GetDescendants()) do
		if inst:IsA("SpawnLocation") and isInteriorPos(inst.Position) then
			table.insert(candidates, inst)
		end
	end
	if #candidates == 0 then
		for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.PlayerSpawn)) do
			if inst:IsA("BasePart") and isInteriorPos(inst.Position) then
				table.insert(candidates, inst)
			end
		end
	end
	if #candidates > 0 then
		table.sort(candidates, function(a: BasePart, b: BasePart)
			return a.Name < b.Name
		end)
		return candidates[1].CFrame * CFrame.new(0, 3.2, 0)
	end
	return CFrame.new(0, 4, 2)
end

local function positionPlayersAtSpawns(anchored: boolean, targetPlayers: { Player }?)
	local spawns: { BasePart } = {}
	for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.PlayerSpawn)) do
		if inst:IsA("BasePart") then
			table.insert(spawns, inst)
		end
	end
	table.sort(spawns, function(a: BasePart, b: BasePart)
		return a.Name < b.Name
	end)

	local list = targetPlayers or Players:GetPlayers()
	for idx, player in ipairs(list) do
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if char and hrp then
			local hum = char:FindFirstChildOfClass("Humanoid")
			if hum and hum.Sit then
				hum.Sit = false
			end
			local pad = spawns[((idx - 1) % math.max(1, #spawns)) + 1]
			local targetCF = if pad then pad.CFrame * CFrame.new(0, 3.2, 0) else CFrame.new(6, 3.5, 42)
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
			char:PivotTo(targetCF)
			hrp.Anchored = anchored
		end
	end
end

local function ensureParticipantCharactersLoaded(participants: { Player })
	local pending = 0
	for _, player in ipairs(participants) do
		if player.Parent == Players then
			local char = player.Character
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if not char or not char.Parent or not hum or hum.Health <= 0 or not hrp then
				pending += 1
				task.spawn(function()
					local ok, err = pcall(function()
						player:LoadCharacter()
					end)
					if not ok then
						warn(`[ShiftServer] LoadCharacter failed for {player.Name}: {err}`)
					end
					pending -= 1
				end)
			end
		end
	end
	local deadline = os.clock() + 8
	while pending > 0 and os.clock() < deadline do
		task.wait(0.05)
	end
end

local function resetAllShiftServices(isContinuation: boolean?)
	table.clear(continueVotes)
	table.clear(unstuckCooldowns)
	table.clear(sessionInitializedUsers)
	-- docs/17: settle pockets first (an abandoned night loses them; a finished run returns leftovers)
	PocketService:ResetForNewShift(isContinuation)
	-- docs/17 C: close the Index sightings first (an abandoned night earns nothing; the tutorial resolves here)
	IndexService:ResetForNewShift()
	EventDirectorService:ResetForNewShift()
	NpcDirectorService:ResetForNewShift()
	RuleEngineService:ResetForNewShift()
	StoreDutyService:ResetForNewShift(isContinuation)
	StrikeService:ResetForNewShift()
	InventoryService:ResetForNewShift(isContinuation)
	EndingService:ResetForNewShift(isContinuation)
	TutorialService:ResetForNewShift()
	DoorService:ResetForNewShift()
	UniformService:ResetForNewShift(isContinuation)
end

local function startShiftSession(
	requestPlayer: Player,
	mode: "shift" | "tutorial",
	difficulty: DifficultyMode,
	partyMode: string,
	customPartyIds: { number }?,
	isContinuation: boolean?,
	existingPayload: TeleportPayload?
)
	if difficulty == "Nightmare" then
		difficulty = "Normal" -- Older room reservations can still carry Nightmare.
	end
	lastDifficulty = difficulty
	lastPartyMode = partyMode

	workspace:SetAttribute("StoreRadioPlaying", false)
	workspace:SetAttribute("StoreRadioAssetId", "")
	workspace:SetAttribute("StoreRadioVolume", 0.5)
	workspace:SetAttribute("StoreRadioUser", "")

	local partyIds: { number } = {}
	local participantSet: { [number]: boolean } = {}
	if existingPayload and type(existingPayload.PartyUserIds) == "table" and #existingPayload.PartyUserIds > 0 then
		for _, uid in ipairs(existingPayload.PartyUserIds) do
			if not participantSet[uid] then
				participantSet[uid] = true
				table.insert(partyIds, uid)
			end
		end
	elseif customPartyIds and #customPartyIds > 0 then
		for _, uid in ipairs(customPartyIds) do
			if not participantSet[uid] and Players:GetPlayerByUserId(uid) then
				participantSet[uid] = true
				table.insert(partyIds, uid)
			end
		end
	elseif partyMode == "Coop" then
		for _, p in ipairs(Players:GetPlayers()) do
			participantSet[p.UserId] = true
			table.insert(partyIds, p.UserId)
		end
	end
	if #partyIds == 0 and requestPlayer.Parent == Players then
		participantSet[requestPlayer.UserId] = true
		table.insert(partyIds, requestPlayer.UserId)
	end

	local participants: { Player } = {}
	local readyParticipants: { Player } = {}
	local nonParticipants: { Player } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if participantSet[p.UserId] then
			table.insert(participants, p)
			if existingPayload == nil or loadedProfilePlayers[p] then
				table.insert(readyParticipants, p)
			end
		else
			table.insert(nonParticipants, p)
		end
	end

	resetAllShiftServices(isContinuation)
	for _, p in ipairs(nonParticipants) do
		destroyPlayerCharacter(p)
	end

	local sessionTargets = if existingPayload ~= nil then readyParticipants else participants
	for _, p in ipairs(sessionTargets) do
		sessionInitializedUsers[p.UserId] = true
	end
	if mode == "shift" and #sessionTargets > 0 then
		PocketService:BeginNight(sessionTargets, isContinuation == true, true)
	end

	local prevPayload = ShiftStateService:GetPayload()
	local payload: TeleportPayload
	if existingPayload then
		payload = existingPayload
	else
		local reqProfile = ProfileStoreService:GetProfile(requestPlayer)
		local prefLocale: LocaleCode = if reqProfile
				and reqProfile.Settings
				and (reqProfile.Settings.Locale == "en" or reqProfile.Settings.Locale == "th")
			then reqProfile.Settings.Locale
			elseif prevPayload then prevPayload.PreferredLocale
			else "th"
		payload = {
			MatchId = `MOONMART_{os.time()}_{requestPlayer.UserId}`,
			Mode = mode,
			Difficulty = difficulty,
			HostUserId = requestPlayer.UserId,
			PartyUserIds = partyIds,
			PartySize = #partyIds,
			PreferredLocale = prefLocale,
			IsDevMock = RunService:IsStudio(),
		}
		if prevPayload and (prevPayload :: any).ReturnPlaceId then
			local payloadAny: { [string]: any } = payload
			payloadAny.ReturnPlaceId = (prevPayload :: any).ReturnPlaceId
		end
	end

	ShiftStateService:StartNewSession(payload, isContinuation)

	-- Load & position ONLY active shift participants (non-participants never spawn into the store)
	ensureParticipantCharactersLoaded(sessionTargets)
	local keepAnchored = (mode == "shift") and (ShiftStateService:GetPhase() == "WaitingForPlayers")
	positionPlayersAtSpawns(keepAnchored, sessionTargets)
end

local function cleanupForTitleMenu()
	workspace:SetAttribute("StoreRadioPlaying", false)
	workspace:SetAttribute("StorePhoneRinging", false)
	workspace:SetAttribute("StorePhoneCallerKey", "")
	table.clear(continueVotes)
	OnlineRoomService:ClearAllRooms()
	resetAllShiftServices()
	for _, p in ipairs(Players:GetPlayers()) do
		destroyPlayerCharacter(p)
	end
end

local function returnToTitleMenu()
	ShiftStateService:ReturnToTitleMenu()
end

local function cleanupLeavingPlayerState(player: Player)
	OnlineRoomService:LeaveRoom(player)
	StoreDutyService:ReleasePlayer(player)
	NpcDirectorService:ReleasePlayer(player)
	RuleEngineService:SetPlayerWearingGlasses(player, false)
	Remotes.GetEvent("Shift", "GlassesToggle"):FireClient(player, false)
	UniformService:RemoveUniform(player, true)
	InventoryService:GrantStarterLoadout(player, ProfileStoreService:GetProfile(player))
	destroyPlayerCharacter(player)
end

-- Removes only `player` from a running shift (Return to Menu in co-op) so teammates keep playing.
-- Returns false when they were the last participant; the caller then resets the whole server.
local function leaveShiftAlone(player: Player): boolean
	PocketService:OnLeaveShift(player) -- mid-night: lost; after dawn: back to stock
	local remaining = ShiftStateService:RemoveParticipant(player)
	if remaining <= 0 then
		return false
	end
	cleanupLeavingPlayerState(player)
	-- Clears their CCTV viewer slot, then ends the run if only dead participants remain
	StrikeService:OnParticipantLeft(player)
	return true
end

OnlineRoomService:SetStartShiftCallback(startShiftSession)
ShiftStateService:SetReturnToMenuCallback(cleanupForTitleMenu)
ShiftStateService:SetUnanchorCallback(function(activeList: { Player })
	for _, p in ipairs(activeList) do
		local char = p.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if hrp then
			hrp.Anchored = false
		end
	end
end)

Remotes.GetFunction("Shift", "RadioAction").OnServerInvoke = function(player: Player, payload: any): (boolean, string)
	if type(payload) ~= "table" then
		return false, "InvalidPayload"
	end
	local action = tostring(payload.Action or "")
	if action == "Stop" then
		workspace:SetAttribute("StoreRadioPlaying", false)
		return true, "Stopped"
	elseif action == "SetVolume" then
		local vol = math.clamp(tonumber(payload.Volume) or 0.5, 0, 1)
		workspace:SetAttribute("StoreRadioVolume", vol)
		return true, "VolumeUpdated"
	elseif action == "Play" then
		if workspace:GetAttribute("StorePowerOut") == true then
			return false, "PowerOut"
		end
		for _, p in ipairs(ShiftStateService:GetParticipants()) do
			local snap = StrikeService:GetSnapshot(p)
			if snap and snap.Strikes >= 1 then
				return false, "StrikeLocked"
			end
		end
		local rawId = tostring(payload.AssetId or "")
		local digits = string.match(rawId, "%d+")
		if not digits or #digits < 4 then
			return false, "InvalidAssetId"
		end
		local vol = math.clamp(tonumber(payload.Volume) or tonumber(workspace:GetAttribute("StoreRadioVolume")) or 0.5, 0, 1)
		workspace:SetAttribute("StoreRadioAssetId", "rbxassetid://" .. digits)
		workspace:SetAttribute("StoreRadioVolume", vol)
		workspace:SetAttribute("StoreRadioUser", player.DisplayName)
		workspace:SetAttribute("StoreRadioPlaying", true)
		return true, "Playing"
	end
	return false, "UnknownAction"
end

local function getShiftEndedParticipants(excludePlayer: Player?): { Player }
	local out: { Player } = {}
	for _, p in ipairs(ShiftStateService:GetParticipants()) do
		if p ~= excludePlayer and p.Parent ~= nil then
			table.insert(out, p)
		end
	end
	return out
end

local function broadcastContinueVoteState(excludePlayer: Player?)
	local participants = getShiftEndedParticipants(excludePlayer)
	local total = math.max(1, #participants)
	local ready = 0
	for _, p in ipairs(participants) do
		if continueVotes[p.UserId] then
			ready += 1
		end
	end
	local reason = EndingService:GetLastReason() or "DawnReached"
	local voteEvt = Remotes.GetEvent("Shift", "ShiftContinueVote")
	for _, p in ipairs(participants) do
		voteEvt:FireClient(p, {
			Ready = ready,
			Total = total,
			LocalVoted = continueVotes[p.UserId] == true,
			Reason = reason,
		})
	end
end

local function tryAdvanceFromContinueVotes(triggerPlayer: Player?, excludePlayer: Player?): boolean
	if ShiftStateService:GetPhase() ~= "ShiftEnded" then
		return false
	end
	local participants = getShiftEndedParticipants(excludePlayer)
	if #participants == 0 then
		returnToTitleMenu()
		return true
	end
	local ready = 0
	local restartIds: { number } = {}
	for _, p in ipairs(participants) do
		table.insert(restartIds, p.UserId)
		if continueVotes[p.UserId] then
			ready += 1
		end
	end
	if ready < #participants then
		return false
	end
	local host = if triggerPlayer and triggerPlayer.Parent ~= nil and triggerPlayer ~= excludePlayer
		then triggerPlayer
		else participants[1]
	local keepRunProgress = (EndingService:GetLastReason() == "DawnReached")
	table.clear(continueVotes)
	startShiftSession(host, "shift", lastDifficulty, lastPartyMode, restartIds, keepRunProgress)
	return true
end

Remotes.GetFunction("Shift", "MenuAction").OnServerInvoke = function(player: Player, action: unknown, arg: unknown)
	if action == "GetMenuState" then
		if
			ShiftStateService:GetPhase() == "WaitingForPlayers"
			and ShiftStateService:IsParticipant(player)
			and not ShiftStateService:IsPlayerReady(player)
		then
			task.defer(function()
				if player.Parent == Players then
					ShiftStateService:OnPlayerJoined(player)
				end
			end)
		end
		return {
			Phase = ShiftStateService:GetPhase(),
			Difficulty = lastDifficulty,
			PartyMode = lastPartyMode,
			Profile = ProfileStoreService:GetProfile(player),
			ReservedServer = IS_RESERVED_SHIFT, -- docs/23 B1: a reserved server starts its own session (clients can't tell)
		}
	elseif action == "StartShift" then
		if ShiftStateService:IsShiftActive() then
			return false, "ShiftInProgress"
		end
		local opts = if type(arg) == "table" then (arg :: { [string]: any }) else {}
		local rawDiff = tostring(opts.Difficulty or lastDifficulty)
		if rawDiff == "Nightmare" then
			return false, "InvalidDifficulty"
		end
		local diff: DifficultyMode = if rawDiff == "Endless" then "Endless" else "Normal"
		local party = if opts.PartyMode == "Coop" then "Coop" else "Solo"
		-- docs/23 A4: Endless stays locked until the Day-5 manager talk
		if diff == "Endless" and not ProfileStoreService:IsEndlessUnlocked(player) then
			return false, "EndlessLocked"
		end

		if not RunService:IsStudio() and not IS_RESERVED_SHIFT then
			local profile = ProfileStoreService:GetProfile(player)
			local prefLocale: LocaleCode = if profile
					and profile.Settings
					and (profile.Settings.Locale == "en" or profile.Settings.Locale == "th")
				then profile.Settings.Locale
				else "th"
			local payload: TeleportPayload = {
				MatchId = `MOONMART_{os.time()}_{player.UserId}`,
				Mode = "shift",
				Difficulty = diff,
				HostUserId = player.UserId,
				PartyUserIds = { player.UserId },
				PartySize = 1,
				PreferredLocale = prefLocale,
				IsDevMock = false,
			}
			local payloadAny: { [string]: any } = payload
			payloadAny.ReturnPlaceId = game.PlaceId
			local okTp = TeleportUtil.ReserveAndTeleportToShift({ player }, payload)
			if not okTp then
				return false, "TeleportFailed"
			end
			return true, "TeleportingToShift"
		end

		startShiftSession(player, "shift", diff, party)
		return true, "ShiftStarted"
	elseif action == "StartTutorial" then
		if ShiftStateService:IsShiftActive() then
			return false, "ShiftInProgress"
		end
		ProfileStoreService:MarkTutorialV2Seen(player) -- docs/23 A6: clears the "NEW" badge

		if not RunService:IsStudio() and not IS_RESERVED_SHIFT then
			local profile = ProfileStoreService:GetProfile(player)
			local prefLocale: LocaleCode = if profile
					and profile.Settings
					and (profile.Settings.Locale == "en" or profile.Settings.Locale == "th")
				then profile.Settings.Locale
				else "th"
			local payload: TeleportPayload = {
				MatchId = `TUTORIAL_{os.time()}_{player.UserId}`,
				Mode = "tutorial",
				Difficulty = "Normal",
				HostUserId = player.UserId,
				PartyUserIds = { player.UserId },
				PartySize = 1,
				PreferredLocale = prefLocale,
				IsDevMock = false,
			}
			local payloadAny: { [string]: any } = payload
			payloadAny.ReturnPlaceId = game.PlaceId
			local okTp = TeleportUtil.ReserveAndTeleportToShift({ player }, payload)
			if not okTp then
				return false, "TeleportFailed"
			end
			return true, "TeleportingToTutorial"
		end

		startShiftSession(player, "tutorial", "Normal", "Solo")
		return true, "TutorialStarted"
	elseif action == "RestartShift" then
		if ShiftStateService:IsShiftActive() and ShiftStateService:GetPhase() ~= "ShiftEnded" then
			return false, "ShiftInProgress"
		end
		if ShiftStateService:IsShiftActive() and not ShiftStateService:IsParticipant(player) then
			return false, "NotParticipant"
		end
		if ShiftStateService:GetPhase() == "ShiftEnded" then
			continueVotes[player.UserId] = not (continueVotes[player.UserId] == true)
			broadcastContinueVoteState()
			if tryAdvanceFromContinueVotes(player) then
				return true, "ShiftRestarted"
			end
			return true, "VoteUpdated"
		end
		local participants = ShiftStateService:GetParticipants()
		local restartIds: { number } = {}
		for _, p in ipairs(participants) do
			table.insert(restartIds, p.UserId)
		end
		if #restartIds == 0 then
			table.insert(restartIds, player.UserId)
		end
		local keepRunProgress = (EndingService:GetLastReason() == "DawnReached")
		startShiftSession(player, "shift", lastDifficulty, lastPartyMode, restartIds, keepRunProgress)
		return true, "ShiftRestarted"
	elseif action == "ReturnToMenu" then
		continueVotes[player.UserId] = nil
		local curPayload = ShiftStateService:GetPayload() or reservedPayload
		local returnPlaceId = if curPayload then tonumber((curPayload :: any).ReturnPlaceId) else nil

		if IS_RESERVED_SHIFT then
			if ShiftStateService:IsShiftActive() then
				if not ShiftStateService:IsParticipant(player) then
					destroyPlayerCharacter(player)
					local okTp = TeleportUtil.TeleportBackToLobby({ player }, nil, returnPlaceId)
					return okTp, if okTp then "TeleportingToLobby" else "TeleportFailed"
				end
				local wasShiftEnded = ShiftStateService:GetPhase() == "ShiftEnded"
				if leaveShiftAlone(player) then
					if wasShiftEnded then
						broadcastContinueVoteState(player)
						tryAdvanceFromContinueVotes(nil, player)
					end
					local okTp = TeleportUtil.TeleportBackToLobby({ player }, nil, returnPlaceId)
					return true, if okTp then "TeleportingToLobby" else "LeftShift"
				end
				cleanupLeavingPlayerState(player)
				local okTp = TeleportUtil.TeleportBackToLobby({ player }, nil, returnPlaceId)
				if okTp then
					table.clear(continueVotes)
					OnlineRoomService:ClearAllRooms()
					resetAllShiftServices()
					ShiftStateService:BeginReturningToLobby()
					task.delay(8, function()
						if player.Parent == Players and ShiftStateService:GetPhase() == "ReturningToLobby" then
							returnToTitleMenu()
						end
					end)
					return true, "TeleportingToLobby"
				end
				returnToTitleMenu()
				return true, "ReturnedToMenu"
			else
				destroyPlayerCharacter(player)
				local okTp = TeleportUtil.TeleportBackToLobby({ player }, nil, returnPlaceId)
				if okTp then
					return true, "TeleportingToLobby"
				end
				returnToTitleMenu()
				return true, "ReturnedToMenu"
			end
		end

		if ShiftStateService:IsShiftActive() then
			if not ShiftStateService:IsParticipant(player) then
				destroyPlayerCharacter(player)
				return false, "NotParticipant"
			end
			local wasShiftEnded = ShiftStateService:GetPhase() == "ShiftEnded"
			-- Only the caller leaves; teammates keep playing. The last participant out resets the server.
			if leaveShiftAlone(player) then
				if wasShiftEnded then
					broadcastContinueVoteState(player)
					tryAdvanceFromContinueVotes(nil, player)
				end
				return true, "LeftShift"
			end
		end
		returnToTitleMenu()
		return true, "ReturnedToMenu"
	elseif action == "EnterCctvSpectate" then
		StrikeService:EnterDeadCctvSpectate(player)
		return true, "SpectatingCctv"
	elseif action == "Unstuck" then
		local phase = ShiftStateService:GetPhase()
		if
			not ShiftStateService:IsShiftActive()
			or phase == "WaitingForPlayers"
			or phase == "ShiftEnded"
			or not ShiftStateService:IsParticipant(player)
			or not StrikeService:IsAlive(player)
			or player:GetAttribute("HidingInSpot") == true
		then
			return false, "Blocked"
		end
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if not char or not hrp or hrp.Anchored then
			return false, "Blocked"
		end
		local now = os.clock()
		local readyAt = unstuckCooldowns[player.UserId]
		if readyAt and now < readyAt then
			return false, "Cooldown", math.max(1, math.ceil(readyAt - now))
		end
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum and hum.Sit then
			hum.Sit = false
		end
		local targetCF = findInteriorUnstuckCFrame()
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
		char:PivotTo(targetCF)
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
		unstuckCooldowns[player.UserId] = now + UNSTUCK_COOLDOWN_SEC
		return true, UNSTUCK_COOLDOWN_SEC
	end
	return false, "UnknownMenuAction"
end

Remotes.GetFunction("Lobby", "ShopAction").OnServerInvoke = function(player: Player, action: unknown, itemId: unknown)
	if action == "GetProfile" then
		return true, ProfileStoreService:GetProfile(player)
	elseif action == "Buy" and type(itemId) == "string" then
		return ProfileStoreService:BuyShopItem(player, itemId)
	elseif action == "BuyRobux" and type(itemId) == "string" then
		return MonetizationService:PromptPurchase(player, "Product", itemId)
	elseif action == "Equip" and type(itemId) == "string" then
		return ProfileStoreService:EquipShopItem(player, itemId)
	elseif action == "SetPocket" then
		-- docs/17 D3: the Shift page's "tonight's pocket" (itemId carries the slot list)
		return ProfileStoreService:SetPocketLoadout(player, itemId, PocketService:GetSlotCount(player))
	end
	return false, "InvalidShopAction"
end

local function buildFreeTimeShopState(player: Player, openUi: boolean?): { [string]: any }
	local profile = ProfileStoreService:GetProfile(player)
	local state: { [string]: any } = {
		MoonCoins = if profile then (profile.MoonCoins or 0) else 0,
		OwnedItems = if profile and profile.OwnedItems then table.clone(profile.OwnedItems) else {},
		Consumables = if profile and profile.Consumables then table.clone(profile.Consumables) else {},
		EquippedLoadout = if profile and profile.EquippedLoadout
			then {
				StarterTool = profile.EquippedLoadout.StarterTool or "Flashlight_Standard",
				CharmId = profile.EquippedLoadout.CharmId,
				CosmeticTitle = profile.EquippedLoadout.CosmeticTitle or "Title_NightTrainee",
			}
			else {
				StarterTool = "Flashlight_Standard",
				CharmId = nil,
				CosmeticTitle = "Title_NightTrainee",
			},
		PocketSlots = PocketService:GetLiveSlotsSnapshot(player),
		MaxPocketSlots = PocketService:GetSlotCount(player),
		ExtraSlotOwned = MonetizationService:HasExtraSlot(player),
		PreShiftRemaining = ShiftStateService:GetPreShiftRemaining(),
		IsPreShift = ShiftStateService:GetPhase() == "PreShift",
	}
	if openUi ~= nil then
		state.OpenUI = openUi
	end
	return state
end

local function pushFreeTimeShopSync(player: Player, openUi: boolean?)
	if player.Parent ~= Players then
		return
	end
	Remotes.GetEvent("Shift", "FreeTimeShopSync"):FireClient(player, buildFreeTimeShopState(player, openUi))
end

StoreDutyService:SetFreeTimeFridgeCallback(function(player: Player)
	if ShiftStateService:GetPhase() ~= "PreShift" or not ShiftStateService:IsParticipant(player) then
		return
	end
	pushFreeTimeShopSync(player, true)
end)

MonetizationService:Start(function(player: Player, payload: Types.MonetizationGrantedPayload)
	if payload.Kind == "Permanent" and payload.ItemId == "Flashlight_Pro" then
		if ShiftStateService:GetPhase() == "PreShift" and ShiftStateService:IsParticipant(player) then
			ProfileStoreService:EquipShopItem(player, "Flashlight_Pro")
			if (InventoryService :: any).ApplyFreeTimeStarterTool then
				(InventoryService :: any):ApplyFreeTimeStarterTool(player, "Flashlight_Pro")
			end
		end
	end
	if ShiftStateService:IsParticipant(player) then
		pushFreeTimeShopSync(player)
	end
end)

Remotes.GetFunction("Shift", "FreeTimeShopAction").OnServerInvoke = function(player: Player, action: unknown, payload: unknown)
	if action == "GetState" then
		return true, buildFreeTimeShopState(player)
	end

	if not ShiftStateService:IsParticipant(player) or ShiftStateService:GetPhase() ~= "PreShift" then
		return false, "NotPreShift"
	end

	if action == "BuyMoonCoins" then
		local itemId = if type(payload) == "table"
			then (payload :: { [string]: any }).ItemId or (payload :: { [string]: any }).itemId
			elseif type(payload) == "string" then payload
			else nil
		if type(itemId) ~= "string" then
			return false, "InvalidItem"
		end
		local isConsumable = ConsumablesConfig.Get(itemId) ~= nil
		if not isConsumable then
			local shopDef = ShopAndCodexConfig.ShopItems[itemId]
			if not shopDef or shopDef.UnlockOnly or shopDef.Category == "CosmeticTitle" or itemId ~= "Flashlight_Pro" then
				return false, "InvalidItem"
			end
		end
		local ok, reason = ProfileStoreService:BuyShopItem(player, itemId)
		if ok and itemId == "Flashlight_Pro" and (InventoryService :: any).ApplyFreeTimeStarterTool then
			(InventoryService :: any):ApplyFreeTimeStarterTool(player, "Flashlight_Pro")
		end
		local state = buildFreeTimeShopState(player)
		Remotes.GetEvent("Shift", "FreeTimeShopSync"):FireClient(player, state)
		return ok, if ok then state else reason
	elseif action == "EquipStarterTool" then
		local itemId = if type(payload) == "table"
			then (payload :: { [string]: any }).ItemId or (payload :: { [string]: any }).itemId
			elseif type(payload) == "string" then payload
			else nil
		if itemId ~= "Flashlight_Standard" and itemId ~= "Flashlight_Pro" then
			return false, "InvalidItem"
		end
		local ok, reason = ProfileStoreService:EquipShopItem(player, itemId)
		if ok and (InventoryService :: any).ApplyFreeTimeStarterTool then
			(InventoryService :: any):ApplyFreeTimeStarterTool(player, itemId)
		end
		local state = buildFreeTimeShopState(player)
		Remotes.GetEvent("Shift", "FreeTimeShopSync"):FireClient(player, state)
		return ok, if ok then state else reason
	elseif action == "SetPocketSlots" then
		local desiredSlots = if type(payload) == "table" and (payload :: { [string]: any }).Slots ~= nil
			then (payload :: { [string]: any }).Slots
			else payload
		local ok, reason = PocketService:SetFreeTimeLoadout(player, desiredSlots)
		local state = buildFreeTimeShopState(player)
		Remotes.GetEvent("Shift", "FreeTimeShopSync"):FireClient(player, state)
		return ok, if ok then state else reason
	elseif action == "BuyRobux" then
		if type(payload) ~= "table" then
			return false, "InvalidPayload"
		end
		local p = payload :: { [string]: any }
		local kind = p.Kind or p.kind
		local targetId = p.TargetId or p.targetId
		if (kind ~= "Product" and kind ~= "GamePass") or type(targetId) ~= "string" then
			return false, "InvalidPayload"
		end
		return MonetizationService:PromptPurchase(player, kind :: ("Product" | "GamePass"), targetId)
	end

	return false, "InvalidFreeTimeShopAction"
end

local function onPlayerAdded(player: Player)
	destroyPlayerCharacter(player)
	local incomingPayload = extractValidTeleportPayload(player)

	if IS_RESERVED_SHIFT then
		if reservedPayload == nil and incomingPayload ~= nil then
			reservedPayload = incomingPayload
		end
		local activeReservedPayload = reservedPayload or ShiftStateService:GetPayload()
		if activeReservedPayload ~= nil and not isUserInPayloadParty(player.UserId, activeReservedPayload) then
			if not RunService:IsStudio() then
				task.spawn(
					TeleportUtil.TeleportBackToLobby,
					{ player },
					nil,
					tonumber((activeReservedPayload :: any).ReturnPlaceId)
				)
			end
			return
		end
	end

	local profile = ProfileStoreService:LoadProfile(player)
	if player.Parent ~= Players then
		return
	end
	loadedProfilePlayers[player] = true

	StrikeService:RegisterPlayer(player)
	InventoryService:GrantStarterLoadout(player, profile)
	UniformService:RegisterPlayer(player)

	local function syncSpawnAnchor(targetPlayer: Player)
		local phase = ShiftStateService:GetPhase()
		if not ShiftStateService:IsShiftActive() or not ShiftStateService:IsParticipant(targetPlayer) then
			destroyPlayerCharacter(targetPlayer)
			return
		end
		if phase == "WaitingForPlayers" then
			positionPlayersAtSpawns(true, { targetPlayer })
		else
			local char = targetPlayer.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
			if hrp then
				hrp.Anchored = false
			end
		end
	end

	local function disableJumpAndClimb(char: Model)
		local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 5)
		if hum and hum:IsA("Humanoid") then
			hum.JumpHeight = 0
			hum.JumpPower = 0
		end
	end

	player.CharacterAdded:Connect(function(char: Model)
		task.defer(function()
			disableJumpAndClimb(char)
			local hrp = char:WaitForChild("HumanoidRootPart", 5) :: BasePart?
			if hrp then
				syncSpawnAnchor(player)
			end
		end)
	end)

	local arrivalPayload = if IS_RESERVED_SHIFT then (reservedPayload or incomingPayload) else incomingPayload
	if arrivalPayload ~= nil and not reservedSessionBooted and not ShiftStateService:HasPayload() then
		reservedSessionBooted = true
		local partyCount = if type(arrivalPayload.PartyUserIds) == "table"
			then #arrivalPayload.PartyUserIds
			else (arrivalPayload.PartySize or 1)
		local partyMode = if partyCount > 1 or (arrivalPayload.PartySize or 1) > 1 then "Coop" else "Solo"
		local hostPlayer = Players:GetPlayerByUserId(arrivalPayload.HostUserId) or player
		startShiftSession(
			hostPlayer,
			arrivalPayload.Mode,
			arrivalPayload.Difficulty,
			partyMode,
			arrivalPayload.PartyUserIds,
			false,
			arrivalPayload
		)
	elseif arrivalPayload ~= nil and ShiftStateService:IsShiftActive() and ShiftStateService:IsParticipant(player) then
		if not sessionInitializedUsers[player.UserId] then
			sessionInitializedUsers[player.UserId] = true
			if ShiftStateService:GetMode() == "shift" then
				local delayCatConsume = ShiftStateService:GetPhase() ~= "ActiveShift"
				PocketService:BeginNight({ player }, false, delayCatConsume)
			end
			ensureParticipantCharactersLoaded({ player })
			local keepAnchored = ShiftStateService:GetMode() == "shift"
				and ShiftStateService:GetPhase() == "WaitingForPlayers"
			positionPlayersAtSpawns(keepAnchored, { player })
		end
		ShiftStateService:OnPlayerJoined(player)
		StoreDutyService:BroadcastPosSync(player)
	else
		destroyPlayerCharacter(player)
		ShiftStateService:OnPlayerJoined(player)
		StoreDutyService:BroadcastPosSync(player)
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player: Player)
	loadedProfilePlayers[player] = nil
	sessionInitializedUsers[player.UserId] = nil
	continueVotes[player.UserId] = nil
	unstuckCooldowns[player.UserId] = nil
	local wasShiftEnded = ShiftStateService:GetPhase() == "ShiftEnded"
	local wasParticipant = ShiftStateService:IsShiftActive() and ShiftStateService:IsParticipant(player)
	PocketService:OnLeaveShift(player)
	NpcDirectorService:ReleasePlayer(player)
	StoreDutyService:ReleasePlayer(player)
	StrikeService:UnregisterPlayer(player)
	InventoryService:CleanupPlayer(player)
	UniformService:CleanupPlayer(player)
	if wasParticipant then
		local remaining = ShiftStateService:RemoveParticipant(player)
		if wasShiftEnded then
			if remaining <= 0 then
				returnToTitleMenu()
			else
				broadcastContinueVoteState(player)
				tryAdvanceFromContinueVotes(nil, player)
			end
		elseif remaining <= 0 then
			returnToTitleMenu()
		end
	end
end)

Remotes.GetEvent("Shared", "SetLocale").OnServerEvent:Connect(function(player: Player, locale: unknown)
	if locale == "th" or locale == "en" then
		ProfileStoreService:SetLocale(player, locale :: LocaleCode)
	end
end)
