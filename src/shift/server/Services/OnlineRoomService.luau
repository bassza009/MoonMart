--!strict
--[[
	Moon Mart — In-Place Online Co-op Room Browser & Lobby Session Coordinator (1-4P)
	Allows players on the Almanac Title Menu to create, browse, join, ready up, and launch
	multiplayer shifts together inside the same Place, while locking late joiners until shift end.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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

type InternalRoom = {
	RoomId: string,
	HostUserId: number,
	Difficulty: DifficultyMode,
	FriendsOnly: boolean,
	MemberUserIds: { number },
	ReadyMap: { [number]: boolean },
	IsLaunching: boolean,
}

export type StartShiftCallback = (
	hostPlayer: Player,
	mode: "shift" | "tutorial",
	difficulty: DifficultyMode,
	partyMode: string,
	partyUserIds: { number }
) -> ()

local OnlineRoomService = {
	Name = "OnlineRoomService",
}

local shiftStateService: any = nil
local profileStoreService: any = nil
local startShiftCallback: StartShiftCallback? = nil
local rooms: { [string]: InternalRoom } = {}
local playerToRoomId: { [number]: string } = {}

local function isValidDifficulty(diff: unknown): boolean
	return diff == "Normal" or diff == "Endless"
end

-- docs/23 A4: Endless is locked until the player's Day-5 manager talk
local function isEndlessUnlocked(player: Player): boolean
	return profileStoreService ~= nil and profileStoreService:IsEndlessUnlocked(player) == true
end

local function isShiftInProgress(): boolean
	if not shiftStateService or not shiftStateService.IsShiftActive then
		return false
	end
	return shiftStateService:IsShiftActive() == true
end

local function extractTargetUserId(arg: unknown): number?
	if type(arg) == "number" and arg == arg and arg > 0 then
		return math.floor(arg)
	elseif type(arg) == "table" then
		local t = arg :: { [string]: any }
		local raw = t.TargetUserId or t.UserId or t.VisitorId
		if type(raw) == "number" and raw == raw and raw > 0 then
			return math.floor(raw)
		end
	end
	return nil
end

local function isFriendsWithHost(player: Player, hostUserId: number): boolean
	if player.UserId == hostUserId then
		return true
	end
	local okPlayer, isFriend = pcall(function()
		return player:IsFriendsWith(hostUserId)
	end)
	if okPlayer and isFriend == true then
		return true
	end
	local hostPlayer = Players:GetPlayerByUserId(hostUserId)
	if hostPlayer then
		local okHost, hostFriend = pcall(function()
			return hostPlayer:IsFriendsWith(player.UserId)
		end)
		if okHost and hostFriend == true then
			return true
		end
	end
	return false
end

local function removeRoom(roomId: string)
	local room = rooms[roomId]
	rooms[roomId] = nil
	if room then
		for _, uid in ipairs(room.MemberUserIds) do
			if playerToRoomId[uid] == roomId then
				playerToRoomId[uid] = nil
			end
		end
	end
	for uid, rid in pairs(playerToRoomId) do
		if rid == roomId then
			playerToRoomId[uid] = nil
		end
	end
end

local function serializeRooms(): { { [string]: any } }
	local list: { { [string]: any } } = {}
	for _, room in pairs(rooms) do
		local hostPlayer = Players:GetPlayerByUserId(room.HostUserId)
		local members = {}
		for _, uid in ipairs(room.MemberUserIds) do
			local p = Players:GetPlayerByUserId(uid)
			table.insert(members, {
				UserId = uid,
				DisplayName = if p then p.DisplayName else ("Player " .. tostring(uid)),
				Ready = room.ReadyMap[uid] == true,
			})
		end
		table.insert(list, {
			RoomId = room.RoomId,
			HostUserId = room.HostUserId,
			HostName = if hostPlayer then hostPlayer.DisplayName else ("Player " .. tostring(room.HostUserId)),
			Difficulty = room.Difficulty,
			FriendsOnly = room.FriendsOnly == true,
			Members = members,
			IsLaunching = room.IsLaunching,
		})
	end
	table.sort(list, function(a, b)
		return tostring(a.RoomId) < tostring(b.RoomId)
	end)
	return list
end

local function buildSnapshot(): { [string]: any }
	return {
		ShiftInProgress = isShiftInProgress(),
		Phase = if shiftStateService then tostring(shiftStateService:GetPhase()) else "TitleMenu",
		CurrentHour = if shiftStateService then shiftStateService:GetCurrentHour() else 0,
		Rooms = serializeRooms(),
	}
end

function OnlineRoomService:SetStartShiftCallback(cb: StartShiftCallback)
	startShiftCallback = cb
end

function OnlineRoomService:BroadcastState()
	Remotes.GetEvent("Lobby", "RoomStateUpdated"):FireAllClients(buildSnapshot())
end

function OnlineRoomService:ClearAllRooms()
	table.clear(rooms)
	table.clear(playerToRoomId)
	self:BroadcastState()
end

function OnlineRoomService:Init(registry: ServiceRegistry)
	shiftStateService = registry.ShiftStateService
	profileStoreService = registry.ProfileStoreService
	if shiftStateService and shiftStateService.SetOnlineRoomService then
		shiftStateService:SetOnlineRoomService(self)
	end
end

function OnlineRoomService:Start()
	local roomFn = Remotes.GetFunction("Lobby", "RoomAction")
	roomFn.OnServerInvoke = function(player: Player, action: unknown, arg: unknown)
		if action == "GetState" or action == "GetRooms" then
			return true, buildSnapshot()
		elseif action == "CreateRoom" then
			return self:CreateRoom(player, arg)
		elseif action == "JoinRoom" then
			local targetRoomId: string? = if type(arg) == "string"
				then arg
				elseif type(arg) == "table" and type((arg :: { [string]: any }).RoomId) == "string" then (
					arg :: { [string]: any }
				).RoomId
				else nil
			if targetRoomId then
				return self:JoinRoom(player, targetRoomId)
			end
		elseif action == "LeaveRoom" then
			return self:LeaveRoom(player)
		elseif action == "SetDifficulty" then
			return self:SetDifficulty(player, arg)
		elseif action == "SetFriendsOnly" then
			return self:SetFriendsOnly(player, arg)
		elseif action == "ToggleReady" then
			return self:ToggleReady(player)
		elseif action == "FollowFriend" then
			return self:FollowFriend(player, arg)
		elseif action == "StartRoomShift" or action == "StartMatch" then
			return self:StartRoomShift(player)
		end
		return false, "InvalidRoomAction"
	end

	Players.PlayerAdded:Connect(function()
		task.defer(function()
			self:BroadcastState()
		end)
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		self:LeaveRoom(player)
	end)
end

function OnlineRoomService:CreateRoom(player: Player, arg: unknown): (boolean, any)
	if isShiftInProgress() then
		return false, "ShiftInProgress"
	end
	if playerToRoomId[player.UserId] ~= nil then
		self:LeaveRoom(player)
	end

	local rawDifficulty: unknown = arg
	local friendsOnly = false
	if type(arg) == "table" then
		local opts = arg :: { [string]: any }
		rawDifficulty = opts.Difficulty
		friendsOnly = opts.FriendsOnly == true
	end

	local chosenDiff: DifficultyMode = if isValidDifficulty(rawDifficulty)
		then (rawDifficulty :: DifficultyMode)
		else "Normal"
	if chosenDiff == "Endless" and not isEndlessUnlocked(player) then
		chosenDiff = "Normal" -- docs/23 A4
	end

	local roomId = string.upper(string.sub(HttpService:GenerateGUID(false), 1, 6))
	rooms[roomId] = {
		RoomId = roomId,
		HostUserId = player.UserId,
		Difficulty = chosenDiff,
		FriendsOnly = friendsOnly,
		MemberUserIds = { player.UserId },
		ReadyMap = { [player.UserId] = true },
		IsLaunching = false,
	}
	playerToRoomId[player.UserId] = roomId
	self:BroadcastState()
	return true, buildSnapshot()
end

function OnlineRoomService:JoinRoom(player: Player, roomId: string): (boolean, any)
	if isShiftInProgress() then
		return false, "ShiftInProgress"
	end
	local room = rooms[roomId]
	if not room or room.IsLaunching then
		return false, "RoomUnavailable"
	end
	if playerToRoomId[player.UserId] == roomId then
		return true, buildSnapshot()
	end
	if #room.MemberUserIds >= Constants.MaxRoomPlayers then
		return false, "RoomFull"
	end

	if room.FriendsOnly and player.UserId ~= room.HostUserId then
		if not isFriendsWithHost(player, room.HostUserId) then
			return false, "FriendsOnly"
		end
		-- Re-validate after yielding IsFriendsWith social lookup
		if player.Parent ~= Players then
			return false, "RoomUnavailable"
		end
		if isShiftInProgress() then
			return false, "ShiftInProgress"
		end
		room = rooms[roomId]
		if not room or room.IsLaunching then
			return false, "RoomUnavailable"
		end
		if #room.MemberUserIds >= Constants.MaxRoomPlayers then
			return false, "RoomFull"
		end
	end

	if playerToRoomId[player.UserId] ~= nil then
		self:LeaveRoom(player)
	end

	table.insert(room.MemberUserIds, player.UserId)
	room.ReadyMap[player.UserId] = false
	playerToRoomId[player.UserId] = roomId
	self:BroadcastState()
	return true, buildSnapshot()
end

function OnlineRoomService:LeaveRoom(player: Player): (boolean, any)
	local roomId = playerToRoomId[player.UserId]
	if not roomId then
		return false, "NotInRoom"
	end
	playerToRoomId[player.UserId] = nil

	local room = rooms[roomId]
	if not room then
		self:BroadcastState()
		return true, buildSnapshot()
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

	self:BroadcastState()
	return true, buildSnapshot()
end

function OnlineRoomService:SetDifficulty(player: Player, difficulty: unknown): (boolean, any)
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
	self:BroadcastState()
	return true, buildSnapshot()
end

function OnlineRoomService:SetFriendsOnly(player: Player, arg: unknown): (boolean, any)
	local roomId = playerToRoomId[player.UserId]
	local room = if roomId then rooms[roomId] else nil
	if not room or room.HostUserId ~= player.UserId then
		return false, "HostOnly"
	end
	if room.IsLaunching then
		return false, "RoomUnavailable"
	end

	local nextFriendsOnly: boolean
	if type(arg) == "boolean" then
		nextFriendsOnly = arg
	elseif type(arg) == "table" and type((arg :: { [string]: any }).FriendsOnly) == "boolean" then
		nextFriendsOnly = (arg :: { [string]: any }).FriendsOnly == true
	else
		nextFriendsOnly = not room.FriendsOnly
	end

	room.FriendsOnly = nextFriendsOnly
	self:BroadcastState()
	return true, buildSnapshot()
end

function OnlineRoomService:ToggleReady(player: Player): (boolean, any)
	local roomId = playerToRoomId[player.UserId]
	local room = if roomId then rooms[roomId] else nil
	if not room then
		return false, "NotInRoom"
	end
	if room.HostUserId == player.UserId then
		room.ReadyMap[player.UserId] = true
	else
		room.ReadyMap[player.UserId] = not (room.ReadyMap[player.UserId] == true)
	end
	self:BroadcastState()
	return true, buildSnapshot()
end

function OnlineRoomService:FollowFriend(player: Player, arg: unknown): (boolean, any)
	local targetUserId = extractTargetUserId(arg)
	if not targetUserId then
		return false, "InvalidTarget"
	end
	return TeleportUtil.FollowPlayerServer(player, targetUserId)
end

function OnlineRoomService:StartRoomShift(player: Player): (boolean, any)
	if isShiftInProgress() then
		return false, "ShiftInProgress"
	end
	local roomId = playerToRoomId[player.UserId]
	local room = if roomId then rooms[roomId] else nil
	if not room or room.HostUserId ~= player.UserId or room.IsLaunching then
		return false, "CannotStart"
	end

	local partyIds: { number } = {}
	local partyPlayers: { Player } = {}
	for _, uid in ipairs(room.MemberUserIds) do
		if uid ~= room.HostUserId and not room.ReadyMap[uid] then
			return false, "MembersNotReady"
		end
		local member = Players:GetPlayerByUserId(uid)
		if member and member.Parent == Players then
			table.insert(partyIds, uid)
			table.insert(partyPlayers, member)
		end
	end
	if #partyPlayers == 0 then
		return false, "NotEnoughPlayers"
	end

	room.IsLaunching = true
	local chosenDiff = room.Difficulty
	self:BroadcastState()

	if not RunService:IsStudio() then
		local hostProfile = if profileStoreService
			then (profileStoreService:GetProfile(player) :: PlayerProfile?)
			else nil
		local preferredLocale = if hostProfile and hostProfile.Settings and hostProfile.Settings.Locale
			then hostProfile.Settings.Locale
			else "th"
		local payload: TeleportPayload = {
			MatchId = `MOONMART_{os.time()}_{room.HostUserId}_{room.RoomId}`,
			Mode = "shift",
			Difficulty = chosenDiff,
			HostUserId = room.HostUserId,
			PartyUserIds = table.clone(partyIds),
			PartySize = #partyPlayers,
			PreferredLocale = preferredLocale,
			IsDevMock = false,
		}
		local payloadAny: { [string]: any } = payload
		payloadAny.ReturnPlaceId = game.PlaceId

		local okTp = TeleportUtil.ReserveAndTeleportToShift(partyPlayers, payload)
		if not okTp then
			if rooms[roomId :: string] == room then
				room.IsLaunching = false
				self:BroadcastState()
			end
			return false, "TeleportFailed"
		end

		removeRoom(roomId :: string)
		self:BroadcastState()
		return true, "TeleportingToShift"
	end

	self:ClearAllRooms()
	if startShiftCallback then
		startShiftCallback(player, "shift", chosenDiff, "Coop", partyIds)
	end
	return true, "ShiftStarted"
end

return OnlineRoomService
