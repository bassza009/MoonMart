--!strict
--[[
	Moon Mart — who is aiming which CCTV camera (2026-11-27, user: "the player at the CCTV can control the camera")
	The operator's client sends ("Aim", camIndex, yawOffsetDeg, pitchDeg) on the CctvControl remote (StrikeService
	routes it here). The aim is put on that camera's mount as replicated attributes, so every client turns the
	dome's lens ball the same way (CctvSpectatorController) and LensPhantom knows where the camera is looking:
	  AimYaw   - degrees left/right of the camera's resting direction
	  AimPitch - degrees it looks down
	  AimBy    - the operator's UserId
	Switching cameras, leaving the CCTV or leaving the game hands the camera back to its auto-pan.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Constants = require(ReplicatedStorage.Shared.Constants)

local CctvAim = {}

local MIN_INTERVAL = 0.05
local lastAim: { [Player]: number } = {}

-- The CCTV mounts in the order the client numbers them (CctvSpectatorController.refreshCameraMounts).
local function mounts(): { Instance }
	local list = CollectionService:GetTagged(Constants.Tags.CctvMount)
	table.sort(list, function(a: Instance, b: Instance)
		local idA = tostring(a:GetAttribute(Constants.Attributes.CameraId) or a.Name)
		local idB = tostring(b:GetAttribute(Constants.Attributes.CameraId) or b.Name)
		return idA < idB
	end)
	return list
end

function CctvAim.Release(player: Player)
	for _, m in ipairs(CollectionService:GetTagged(Constants.Tags.CctvMount)) do
		if m:GetAttribute("AimBy") == player.UserId then
			m:SetAttribute("AimYaw", nil)
			m:SetAttribute("AimPitch", nil)
			m:SetAttribute("AimBy", nil)
		end
	end
end

function CctvAim.Set(player: Player, camIndex: unknown, yawDeg: unknown, pitchDeg: unknown)
	local now = os.clock()
	if lastAim[player] and now - lastAim[player] < MIN_INTERVAL then
		return
	end
	lastAim[player] = now
	if type(camIndex) ~= "number" or camIndex ~= camIndex then
		return
	end
	if yawDeg == nil then
		CctvAim.Release(player)
		return
	end
	if type(yawDeg) ~= "number" or type(pitchDeg) ~= "number" or yawDeg ~= yawDeg or pitchDeg ~= pitchDeg then
		return
	end
	local mount = mounts()[math.floor(camIndex)]
	if not mount then
		return
	end
	local by = mount:GetAttribute("AimBy")
	if by ~= nil and by ~= player.UserId then
		return -- someone else already has this camera
	end
	mount:SetAttribute("AimYaw", math.clamp(yawDeg, -90, 90))
	mount:SetAttribute("AimPitch", math.clamp(pitchDeg, 0, 89))
	mount:SetAttribute("AimBy", player.UserId)
end

Players.PlayerRemoving:Connect(function(player: Player)
	CctvAim.Release(player)
	lastAim[player] = nil
end)

return CctvAim
