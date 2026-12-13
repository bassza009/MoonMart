--!strict
--[[
	Moon Mart — Lobby Room Matchmaking (12-Player Lobby -> 1-4 Player Shift Rooms)
	Server-authoritative creation, joining, ready states, difficulty selection, and ReservedServer teleport.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

local SharedServer = ServerScriptService.SharedServer
local TeleportUtil = require(SharedServer.TeleportUtil)

type DifficultyMode = Types.DifficultyMode
type PlayerProfile = Types.PlayerProfile
type ServiceRegistry = Types.ServiceRegistry
type TeleportPayload = Types.TeleportPayload

export type LobbyRoom = {
	RoomId: string,
	HostUserId: number,
	Difficulty: DifficultyMode,
	MemberUserIds: { number },
	ReadyMap: { [number]: boolean },
	IsLaunching: boolean,
}

local RoomMatchmakingService = {
	Name = "RoomMatchmakingService",
}

local profileStoreService: any = nil
local rooms: { [string]: LobbyRoom } = {}
local playerToRoomId: { [number]: string } = {}

local function isValidDifficulty(diff: unknown): boolean
	return diff == "Normal" or diff == "Endless"
end

-- docs/23 A4: Endless is locked until the player's Day-5 manager talk
local function isEndlessUnlocked(player: Player): boolean
	return profileStoreService ~= nil and profileStoreService:IsEndlessUnlocked(player) == true
end

local function broadcastRooms()
	local snapshot: { LobbyRoom } = {}
	for _, room in pairs(rooms) do
		table.insert(snapshot, room)
	end
	Remotes.GetEvent("Lobby", "RoomStateUpdated"):FireAllClients(snapshot)
end

function RoomMatchmakingService:Init(registry: ServiceRegistry)
	profileStoreService = registry.ProfileStoreService
end

function RoomMatchmakingService:Start()
	local roomActionRemote = Remotes.GetFunction("Lobby", "RoomAction")
	roomActionRemote.OnServerInvoke = function(player: Player, action: unknown, payload: unknown)
		if action == "CreateRoom" then
			return self:CreateRoom(player, payload)
		elseif action == "JoinRoom" and type(payload) == "string" then
			return self:JoinRoom(player, payload)
		elseif action == "LeaveRoom" then
			return self:LeaveRoom(player)
		elseif action == "SetDifficulty" then
			return self:SetDifficulty(player, payload)
		elseif action == "ToggleReady" then
			return self:ToggleReady(player)
		elseif action == "StartMatch" then
			return self:StartMatch(player)
		elseif action == "GetRooms" then
			local list: { LobbyRoom } = {}
			for _, room in pairs(rooms) do
				table.insert(list, room)
			end
			return true, list
		end
		return false, "InvalidRoomAction"
	end

	Players.PlayerRemoving:Connect(function(player: Player)
		self:LeaveRoom(player)
	end)
end

function RoomMatchmakingService:CreateRoom(player: Player, difficulty: unknown): (boolean, any)
	local profile = profileStoreService:GetProfile(player) :: PlayerProfile?
	if profile and not profile.HasCompletedTutorial then
		return false, "TutorialRequired"
	end
	if playerToRoomId[player.UserId] ~= nil then
		self:LeaveRoom(player)
	end

	local chosenDifficulty: DifficultyMode = if isValidDifficulty(difficulty)
		then (difficulty :: DifficultyMode)
		else "Normal"
	if chosenDifficulty == "Endless" and not isEndlessUnlocked(player) then
		chosenDifficulty = "Normal" -- docs/23 A4
	end

	local roomId = string.sub(HttpService:GenerateGUID(false), 1, 8)
	local newRoom: LobbyRoom = {
		RoomId = roomId,
		HostUserId = player.UserId,
		Difficulty = chosenDifficulty,
		MemberUserIds = { player.UserId },
		ReadyMap = { [player.UserId] = true },
		IsLaunching = false,
	}
	rooms[roomId] = newRoom
	playerToRoomId[player.UserId] = roomId
	broadcastRooms()
	return true, newRoom
end

function RoomMatchmakingService:JoinRoom(player: Player, roomId: string): (boolean, any)
	local profile = profileStoreService:GetProfile(player) :: PlayerProfile?
	if profile and not profile.HasCompletedTutorial then
		return false, "TutorialRequired"
	end
	local room = rooms[roomId]
	if not room or room.IsLaunching then
		return false, "RoomUnavailable"
	end
	if #room.MemberUserIds >= Constants.MaxRoomPlayers then
		return false, "RoomFull"
	end

	if playerToRoomId[player.UserId] ~= nil then
		self:LeaveRoom(player)
	end

	table.insert(room.MemberUserIds, player.UserId)
	room.ReadyMap[player.UserId] = false
	playerToRoomId[player.UserId] = roomId
	broadcastRooms()
	return true, room
end

function RoomMatchmakingService:LeaveRoom(player: Player): (boolean, any)
	local roomId = playerToRoomId[player.UserId]
	if not roomId then
		return false, "NotInRoom"
	end
	playerToRoomId[player.UserId] = nil

	local room = rooms[roomId]
	if not room then
		return true, nil
	end

	local idx = table.find(room.MemberUserIds, player.UserId)
	if idx then
		table.remove(room.MemberUserIds, idx)
	end
	room.ReadyMap[player.UserId] = nil

	if #room.MemberUserIds == 0 then
		rooms[roomId] = nil
	elseif room.HostUserId == player.UserId then
		room.HostUserId = room.MemberUserIds[1]
		room.ReadyMap[room.HostUserId] = true
	end

	broadcastRooms()
	return true, nil
end

function RoomMatchmakingService:SetDifficulty(player: Player, difficulty: unknown): (boolean, any)
	local roomId = playerToRoomId[player.UserId]
	local room = if roomId then rooms[roomId] else nil
	if not room or room.HostUserId ~= player.UserId then
		return false, "HostOnly"
	end
	if not isValidDifficulty(difficulty) then
		return false, "InvalidDifficulty"
	end
	if difficulty == "Endless" and not isEndlessUnlocked(player) then
		return false, "EndlessLocked" -- docs/23 A4: the host must have had the Day-5 talk
	end
	room.Difficulty = difficulty :: DifficultyMode
	broadcastRooms()
	return true, room
end

function RoomMatchmakingService:ToggleReady(player: Player): (boolean, any)
	local roomId = playerToRoomId[player.UserId]
	local room = if roomId then rooms[roomId] else nil
	if not room then
		return false, "NotInRoom"
	end
	room.ReadyMap[player.UserId] = not (room.ReadyMap[player.UserId] == true)
	broadcastRooms()
	return true, room
end

function RoomMatchmakingService:StartMatch(player: Player): (boolean, any)
	local roomId = playerToRoomId[player.UserId]
	local room = if roomId then rooms[roomId] else nil
	if not room or room.HostUserId ~= player.UserId or room.IsLaunching then
		return false, "CannotStart"
	end

	local partyPlayers: { Player } = {}
	for _, userId in ipairs(room.MemberUserIds) do
		if userId ~= room.HostUserId and not room.ReadyMap[userId] then
			return false, "MembersNotReady"
		end
		local member = Players:GetPlayerByUserId(userId)
		if member then
			table.insert(partyPlayers, member)
		end
	end

	if #partyPlayers < Constants.MinRoomPlayers then
		return false, "NotEnoughPlayers"
	end

	room.IsLaunching = true
	broadcastRooms()

	local hostProfile = profileStoreService:GetProfile(player) :: PlayerProfile?
	local payload: TeleportPayload = {
		MatchId = HttpService:GenerateGUID(false),
		Mode = "shift",
		Difficulty = room.Difficulty,
		HostUserId = room.HostUserId,
		PartyUserIds = table.clone(room.MemberUserIds),
		PartySize = #partyPlayers,
		PreferredLocale = if hostProfile then hostProfile.Settings.Locale else "th",
	}

	local ok = TeleportUtil.ReserveAndTeleportToShift(partyPlayers, payload)
	if not ok then
		room.IsLaunching = false
		broadcastRooms()
		return false, "TeleportDryRunOrFailed"
	end

	return true, payload.MatchId
end

return RoomMatchmakingService
