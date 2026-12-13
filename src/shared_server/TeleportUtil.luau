--!strict
--[[
	Moon Mart — Safe Teleport & Reserved Server Utility
	Handles Lobby <-> Shift Place teleports with Studio dry-run protection and retry backoff.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Types = require(Shared.Types)

type TeleportPayload = Types.TeleportPayload

local TeleportUtil = {}

local function filterValidPlayers(players: { Player }): { Player }
	local out: { Player } = {}
	for _, p in ipairs(players) do
		if p and p.Parent == Players then
			table.insert(out, p)
		end
	end
	return out
end

function TeleportUtil.ReserveAndTeleportToShift(players: { Player }, payload: TeleportPayload): boolean
	local validPlayers = filterValidPlayers(players)
	if #validPlayers == 0 then
		return false
	end

	local shiftPlaceId = if Constants.PlaceIds.Shift ~= 0 then Constants.PlaceIds.Shift else game.PlaceId
	if RunService:IsStudio() or shiftPlaceId == 0 then
		warn(
			`[TeleportUtil] Studio/Unset Shift PlaceId ({shiftPlaceId}) — dry-run teleport for {#validPlayers} player(s) in mode '{payload.Mode}'`
		)
		return false
	end

	local okReserve, accessCodeOrErr = pcall(function()
		return TeleportService:ReserveServer(shiftPlaceId)
	end)
	if not okReserve or type(accessCodeOrErr) ~= "string" or accessCodeOrErr == "" then
		warn(`[TeleportUtil] ReserveServer failed: {accessCodeOrErr}`)
		return false
	end

	local tpData: { [string]: any } = {}
	for k, v in pairs(payload :: { [string]: any }) do
		tpData[k] = v
	end
	if tpData.ReturnPlaceId == nil and game.PlaceId ~= 0 then
		tpData.ReturnPlaceId = game.PlaceId
	end

	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = accessCodeOrErr
	options:SetTeleportData(tpData)

	for attempt = 1, 3 do
		local okTp, errTp = pcall(function()
			TeleportService:TeleportAsync(shiftPlaceId, validPlayers, options)
		end)
		if okTp then
			return true
		end
		warn(`[TeleportUtil] TeleportAsync attempt {attempt} failed: {errTp}`)
		task.wait(attempt * 0.75)
	end

	return false
end

function TeleportUtil.TeleportBackToLobby(
	players: { Player },
	summaryData: { [string]: any }?,
	returnPlaceId: number?
): boolean
	local validPlayers = filterValidPlayers(players)
	if #validPlayers == 0 then
		return false
	end

	local lobbyPlaceId = if Constants.PlaceIds.Lobby ~= 0
		then Constants.PlaceIds.Lobby
		elseif returnPlaceId and returnPlaceId > 0 then returnPlaceId
		else game.PlaceId
	if RunService:IsStudio() or lobbyPlaceId == 0 then
		warn(
			`[TeleportUtil] Studio/Unset Lobby PlaceId ({lobbyPlaceId}) — dry-run return to Lobby for {#validPlayers} player(s)`
		)
		return false
	end

	local options = Instance.new("TeleportOptions")
	if summaryData ~= nil then
		options:SetTeleportData(summaryData)
	end

	for attempt = 1, 3 do
		local okTp, errTp = pcall(function()
			TeleportService:TeleportAsync(lobbyPlaceId, validPlayers, options)
		end)
		if okTp then
			return true
		end
		warn(`[TeleportUtil] Return to Lobby attempt {attempt} failed: {errTp}`)
		task.wait(attempt * 0.75)
	end

	return false
end

function TeleportUtil.FollowPlayerServer(player: Player, targetUserId: number): (boolean, string)
	if RunService:IsStudio() then
		warn(`[TeleportUtil] FollowPlayerServer skipped in Studio (targetUserId={targetUserId})`)
		return false, "StudioUnsupported"
	end
	if
		player.Parent ~= Players
		or type(targetUserId) ~= "number"
		or targetUserId ~= targetUserId
		or targetUserId <= 0
	then
		return false, "InvalidTarget"
	end

	local uid = math.floor(targetUserId)
	if uid == player.UserId then
		return false, "InvalidTarget"
	end

	local okLookup, currentInstance, errMsg, placeId, jobId = pcall(function()
		return TeleportService:GetPlayerPlaceInstanceAsync(uid)
	end)
	if not okLookup then
		warn(`[TeleportUtil] GetPlayerPlaceInstanceAsync failed: {currentInstance}`)
		return false, "FollowFailed"
	end
	if currentInstance == true then
		return false, "AlreadyInServer"
	end
	if type(errMsg) == "string" and errMsg ~= "" then
		warn(`[TeleportUtil] Follow lookup unavailable for {uid}: {errMsg}`)
		return false, "FollowUnavailable"
	end
	if type(placeId) ~= "number" or placeId <= 0 or type(jobId) ~= "string" or jobId == "" then
		return false, "FollowUnavailable"
	end

	local okTp, tpErr = pcall(function()
		TeleportService:TeleportToPlaceInstance(placeId, jobId, player)
	end)
	if not okTp then
		warn(`[TeleportUtil] TeleportToPlaceInstance failed: {tpErr}`)
		return false, "FollowFailed"
	end

	return true, "Following"
end

return TeleportUtil
