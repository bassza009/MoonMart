--!strict
--[[
	Moon Mart — Third-Person Held-Item Pose Controller (R6 & R15)
	Poses every player's arms smoothly on RunService.Stepped via Motor6D.Transform
	based on their replicated held-item attributes (ActiveHeldItem / ActiveEquipment / CarryingBodyBag),
	leaving legs, torso, and walk/idle animations completely intact.
	Also hides the local player's ThirdPersonWornGlasses while in first-person camera.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry

type PoseSpec = {
	RightActive: boolean,
	LeftActive: boolean,
	WalkAnimBleed: number,
	R6Right: CFrame,
	R6Left: CFrame,
	R15RightShoulder: CFrame,
	R15RightElbow: CFrame,
	R15LeftShoulder: CFrame,
	R15LeftElbow: CFrame,
}

type CharacterJoints = {
	IsR15: boolean,
	RightShoulder: Motor6D?,
	LeftShoulder: Motor6D?,
	RightElbow: Motor6D?,
	LeftElbow: Motor6D?,
}

type PlayerPoseState = {
	Character: Model?,
	Joints: CharacterJoints?,
	RightAlpha: number,
	LeftAlpha: number,
	RightShoulderCF: CFrame,
	LeftShoulderCF: CFrame,
	RightElbowCF: CFrame,
	LeftElbowCF: CFrame,
}

local ThirdPersonPoseController = {
	Name = "ThirdPersonPoseController",
}

local localPlayer = Players.LocalPlayer
local playerStates: { [Player]: PlayerPoseState } = {}
local steppedConn: RBXScriptConnection? = nil
local renderConn: RBXScriptConnection? = nil

local POSE_BLEND_SPEED = 11.0
local FP_HIDE_DIST_STUDS = 2.2

-- R6 Right Shoulder C0 is rotated +90 deg Y (+Z = Torso +X, +X = Torso -Z, +Y = Torso +Y):
-- +Z pitches forward, +Y yaws forward arm inward, -X abducts outward.
local function r6Right(pitchDeg: number, inwardYawDeg: number, outwardRollDeg: number): CFrame
	return CFrame.Angles(0, math.rad(inwardYawDeg), 0)
		* CFrame.Angles(math.rad(-outwardRollDeg), 0, math.rad(pitchDeg))
end

-- R6 Left Shoulder C0 is rotated -90 deg Y (+Z = Torso -X, +X = Torso +Z, +Y = Torso +Y):
-- -Z pitches forward, -Y yaws forward arm inward, -X abducts outward.
local function r6Left(pitchDeg: number, inwardYawDeg: number, outwardRollDeg: number): CFrame
	return CFrame.Angles(0, math.rad(-inwardYawDeg), 0)
		* CFrame.Angles(math.rad(-outwardRollDeg), 0, math.rad(-pitchDeg))
end

-- R15 shoulders share UpperTorso axes (+X right, +Y up, -Z forward):
-- +X pitches forward; right inward is +Y, right outward is +Z; left inward is -Y, left outward is -Z.
local function r15RightShoulder(pitchDeg: number, inwardYawDeg: number, outwardRollDeg: number): CFrame
	return CFrame.Angles(0, math.rad(inwardYawDeg), math.rad(outwardRollDeg))
		* CFrame.Angles(math.rad(pitchDeg), 0, 0)
end

local function r15LeftShoulder(pitchDeg: number, inwardYawDeg: number, outwardRollDeg: number): CFrame
	return CFrame.Angles(0, math.rad(-inwardYawDeg), math.rad(-outwardRollDeg))
		* CFrame.Angles(math.rad(pitchDeg), 0, 0)
end

local function r15Elbow(bendDeg: number): CFrame
	return CFrame.Angles(math.rad(bendDeg), 0, 0)
end

local RELAXED_POSE: PoseSpec = {
	RightActive = false,
	LeftActive = false,
	WalkAnimBleed = 1.0,
	R6Right = CFrame.identity,
	R6Left = CFrame.identity,
	R15RightShoulder = CFrame.identity,
	R15RightElbow = CFrame.identity,
	R15LeftShoulder = CFrame.identity,
	R15LeftElbow = CFrame.identity,
}

local POSE_BY_ITEM: { [string]: PoseSpec } = {
	-- Flashlight: right arm raised forward ~68 deg (R6) / 72 deg combined (R15) aiming beam straight ahead
	Flashlight = {
		RightActive = true,
		LeftActive = false,
		WalkAnimBleed = 0.14,
		R6Right = r6Right(68, 4, 0),
		R6Left = CFrame.identity,
		R15RightShoulder = r15RightShoulder(40, 5, 0),
		R15RightElbow = r15Elbow(32),
		R15LeftShoulder = CFrame.identity,
		R15LeftElbow = CFrame.identity,
	},
	-- Mop & Broom: natural upright-angled two-hand janitor carry
	Mop = {
		RightActive = true,
		LeftActive = true,
		WalkAnimBleed = 0.20,
		R6Right = r6Right(38, 10, 0),
		R6Left = r6Left(28, 24, 0),
		R15RightShoulder = r15RightShoulder(22, 8, 0),
		R15RightElbow = r15Elbow(38),
		R15LeftShoulder = r15LeftShoulder(18, 22, 0),
		R15LeftElbow = r15Elbow(44),
	},
	Broom = {
		RightActive = true,
		LeftActive = true,
		WalkAnimBleed = 0.20,
		R6Right = r6Right(38, 10, 0),
		R6Left = r6Left(28, 24, 0),
		R15RightShoulder = r15RightShoulder(22, 8, 0),
		R15RightElbow = r15Elbow(38),
		R15LeftShoulder = r15LeftShoulder(18, 22, 0),
		R15LeftElbow = r15Elbow(44),
	},
	-- TrashBag: downward weighted arm carry slightly out from right hip
	TrashBag = {
		RightActive = true,
		LeftActive = false,
		WalkAnimBleed = 0.24,
		R6Right = r6Right(12, 0, 14),
		R6Left = CFrame.identity,
		R15RightShoulder = r15RightShoulder(8, 0, 14),
		R15RightElbow = r15Elbow(10),
		R15LeftShoulder = CFrame.identity,
		R15LeftElbow = CFrame.identity,
	},
	-- FilledTrashBag: heavier downward carry slightly clear of hip + subtle left counterweight
	FilledTrashBag = {
		RightActive = true,
		LeftActive = true,
		WalkAnimBleed = 0.22,
		R6Right = r6Right(12, 0, 16),
		R6Left = r6Left(4, 0, 8),
		R15RightShoulder = r15RightShoulder(8, 0, 16),
		R15RightElbow = r15Elbow(10),
		R15LeftShoulder = r15LeftShoulder(4, 0, 8),
		R15LeftElbow = r15Elbow(8),
	},
	-- ShoppingBasket: natural two-handed front carry cradling basket
	ShoppingBasket = {
		RightActive = true,
		LeftActive = true,
		WalkAnimBleed = 0.14,
		R6Right = r6Right(52, 16, 0),
		R6Left = r6Left(52, 16, 0),
		R15RightShoulder = r15RightShoulder(26, 14, 0),
		R15RightElbow = r15Elbow(54),
		R15LeftShoulder = r15LeftShoulder(26, 14, 0),
		R15LeftElbow = r15Elbow(54),
	},
	-- StockCrate: natural two-handed chest/front carry cradling crate
	StockCrate = {
		RightActive = true,
		LeftActive = true,
		WalkAnimBleed = 0.12,
		R6Right = r6Right(56, 15, 0),
		R6Left = r6Left(56, 15, 0),
		R15RightShoulder = r15RightShoulder(30, 14, 0),
		R15RightElbow = r15Elbow(52),
		R15LeftShoulder = r15LeftShoulder(30, 14, 0),
		R15LeftElbow = r15Elbow(52),
	},
	-- ColdMeal / HotMeal: forearm bent forward carrying tray/meal flat in front
	ColdMeal = {
		RightActive = true,
		LeftActive = false,
		WalkAnimBleed = 0.14,
		R6Right = r6Right(56, 10, 0),
		R6Left = CFrame.identity,
		R15RightShoulder = r15RightShoulder(18, 10, 0),
		R15RightElbow = r15Elbow(72),
		R15LeftShoulder = CFrame.identity,
		R15LeftElbow = CFrame.identity,
	},
	HotMeal = {
		RightActive = true,
		LeftActive = false,
		WalkAnimBleed = 0.14,
		R6Right = r6Right(56, 10, 0),
		R6Left = CFrame.identity,
		R15RightShoulder = r15RightShoulder(18, 10, 0),
		R15RightElbow = r15Elbow(72),
		R15LeftShoulder = CFrame.identity,
		R15LeftElbow = CFrame.identity,
	},
	-- AnomalyGlasses: worn cleanly on face, arms relaxed
	AnomalyGlasses = RELAXED_POSE,
	-- EnergyDrink: casual raised right hand
	EnergyDrink = {
		RightActive = true,
		LeftActive = false,
		WalkAnimBleed = 0.22,
		R6Right = r6Right(36, 8, 0),
		R6Left = CFrame.identity,
		R15RightShoulder = r15RightShoulder(16, 8, 0),
		R15RightElbow = r15Elbow(34),
		R15LeftShoulder = CFrame.identity,
		R15LeftElbow = CFrame.identity,
	},
	-- BodyBag: right shoulder is driven by BodyBagGhost's server C0 fireman-carry; only gently balance left arm
	BodyBag = {
		RightActive = false,
		LeftActive = true,
		WalkAnimBleed = 0.30,
		R6Right = CFrame.identity,
		R6Left = r6Left(8, 0, 10),
		R15RightShoulder = CFrame.identity,
		R15RightElbow = CFrame.identity,
		R15LeftShoulder = r15LeftShoulder(8, 0, 10),
		R15LeftElbow = r15Elbow(12),
	},
}

local function findMotor(parent: Instance?, name: string): Motor6D?
	if not parent then
		return nil
	end
	local inst = parent:FindFirstChild(name)
	return if inst and inst:IsA("Motor6D") then inst else nil
end

local function resolveCharacterJoints(char: Model): CharacterJoints?
	local torso = char:FindFirstChild("Torso")
	if torso then
		local rs = findMotor(torso, "Right Shoulder")
		local ls = findMotor(torso, "Left Shoulder")
		if rs or ls then
			return {
				IsR15 = false,
				RightShoulder = rs,
				LeftShoulder = ls,
				RightElbow = nil,
				LeftElbow = nil,
			}
		end
	end

	local rightUpper = char:FindFirstChild("RightUpperArm")
	local leftUpper = char:FindFirstChild("LeftUpperArm")
	local rightLower = char:FindFirstChild("RightLowerArm")
	local leftLower = char:FindFirstChild("LeftLowerArm")
	local rs15 = findMotor(rightUpper, "RightShoulder")
	local ls15 = findMotor(leftUpper, "LeftShoulder")
	if rs15 or ls15 then
		return {
			IsR15 = true,
			RightShoulder = rs15,
			LeftShoulder = ls15,
			RightElbow = findMotor(rightLower, "RightElbow"),
			LeftElbow = findMotor(leftLower, "LeftElbow"),
		}
	end
	return nil
end

local function jointsStillValid(joints: CharacterJoints?): boolean
	if not joints then
		return false
	end
	if joints.RightShoulder and joints.RightShoulder.Parent == nil then
		return false
	end
	if joints.LeftShoulder and joints.LeftShoulder.Parent == nil then
		return false
	end
	if joints.IsR15 then
		if joints.RightElbow and joints.RightElbow.Parent == nil then
			return false
		end
		if joints.LeftElbow and joints.LeftElbow.Parent == nil then
			return false
		end
	end
	return (joints.RightShoulder ~= nil) or (joints.LeftShoulder ~= nil)
end

local function resolveActivePose(player: Player): PoseSpec
	if player:GetAttribute("HidingInSpot") == true then
		return RELAXED_POSE
	end
	if player:GetAttribute("CarryingBodyBag") == true then
		return POSE_BY_ITEM.BodyBag
	end
	local held = player:GetAttribute("ActiveHeldItem")
	if type(held) ~= "string" or held == "" then
		held = player:GetAttribute("ActiveEquipment")
	end
	if type(held) ~= "string" or held == "" then
		held = player:GetAttribute("CarriedItem")
	end
	if type(held) ~= "string" or held == "" then
		local slotIdx = tonumber(player:GetAttribute("ActiveEquipSlot"))
		if slotIdx then
			held = player:GetAttribute("EquipSlot" .. tostring(math.floor(slotIdx)))
		end
	end
	if type(held) == "string" and held ~= "" then
		return POSE_BY_ITEM[held] or RELAXED_POSE
	end
	return RELAXED_POSE
end

local function ensurePlayerState(player: Player): PlayerPoseState
	local state = playerStates[player]
	if not state then
		state = {
			Character = nil,
			Joints = nil,
			RightAlpha = 0,
			LeftAlpha = 0,
			RightShoulderCF = CFrame.identity,
			LeftShoulderCF = CFrame.identity,
			RightElbowCF = CFrame.identity,
			LeftElbowCF = CFrame.identity,
		}
		playerStates[player] = state
	end
	return state
end

local function blendMotorTransform(motor: Motor6D?, poseCF: CFrame, alpha: number, walkBleed: number)
	if not motor or alpha <= 0.001 then
		return
	end
	local animT = motor.Transform
	local dampedAnim = CFrame.identity:Lerp(animT, walkBleed)
	local targetT = poseCF * dampedAnim
	motor.Transform = animT:Lerp(targetT, alpha)
end

local function stepPlayerPose(player: Player, dt: number)
	local char = player.Character
	local state = ensurePlayerState(player)
	if not char or not char.Parent then
		state.Character = nil
		state.Joints = nil
		state.RightAlpha = 0
		state.LeftAlpha = 0
		return
	end

	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end

	if state.Character ~= char or not jointsStillValid(state.Joints) then
		state.Character = char
		state.Joints = resolveCharacterJoints(char)
		state.RightAlpha = 0
		state.LeftAlpha = 0
		state.RightShoulderCF = CFrame.identity
		state.LeftShoulderCF = CFrame.identity
		state.RightElbowCF = CFrame.identity
		state.LeftElbowCF = CFrame.identity
	end

	local joints = state.Joints
	if not joints then
		return
	end

	local pose = resolveActivePose(player)
	local blend = 1 - math.exp(-POSE_BLEND_SPEED * math.min(dt, 0.1))

	local wasRightRelaxed = state.RightAlpha <= 0.002
	local wasLeftRelaxed = state.LeftAlpha <= 0.002

	local targetRightAlpha = if pose.RightActive then 1 else 0
	local targetLeftAlpha = if pose.LeftActive then 1 else 0
	state.RightAlpha += (targetRightAlpha - state.RightAlpha) * blend
	state.LeftAlpha += (targetLeftAlpha - state.LeftAlpha) * blend

	if state.RightAlpha < 0.002 and targetRightAlpha == 0 then
		state.RightAlpha = 0
	end
	if state.LeftAlpha < 0.002 and targetLeftAlpha == 0 then
		state.LeftAlpha = 0
	end

	if joints.IsR15 then
		local targetRS = if pose.RightActive then pose.R15RightShoulder else CFrame.identity
		local targetRE = if pose.RightActive then pose.R15RightElbow else CFrame.identity
		local targetLS = if pose.LeftActive then pose.R15LeftShoulder else CFrame.identity
		local targetLE = if pose.LeftActive then pose.R15LeftElbow else CFrame.identity

		if pose.RightActive then
			if wasRightRelaxed then
				state.RightShoulderCF = targetRS
				state.RightElbowCF = targetRE
			else
				state.RightShoulderCF = state.RightShoulderCF:Lerp(targetRS, blend)
				state.RightElbowCF = state.RightElbowCF:Lerp(targetRE, blend)
			end
		end
		if pose.LeftActive then
			if wasLeftRelaxed then
				state.LeftShoulderCF = targetLS
				state.LeftElbowCF = targetLE
			else
				state.LeftShoulderCF = state.LeftShoulderCF:Lerp(targetLS, blend)
				state.LeftElbowCF = state.LeftElbowCF:Lerp(targetLE, blend)
			end
		end

		blendMotorTransform(joints.RightShoulder, state.RightShoulderCF, state.RightAlpha, pose.WalkAnimBleed)
		blendMotorTransform(joints.RightElbow, state.RightElbowCF, state.RightAlpha, pose.WalkAnimBleed)
		blendMotorTransform(joints.LeftShoulder, state.LeftShoulderCF, state.LeftAlpha, pose.WalkAnimBleed)
		blendMotorTransform(joints.LeftElbow, state.LeftElbowCF, state.LeftAlpha, pose.WalkAnimBleed)
	else
		local targetRS = if pose.RightActive then pose.R6Right else CFrame.identity
		local targetLS = if pose.LeftActive then pose.R6Left else CFrame.identity

		if pose.RightActive then
			if wasRightRelaxed then
				state.RightShoulderCF = targetRS
			else
				state.RightShoulderCF = state.RightShoulderCF:Lerp(targetRS, blend)
			end
		end
		if pose.LeftActive then
			if wasLeftRelaxed then
				state.LeftShoulderCF = targetLS
			else
				state.LeftShoulderCF = state.LeftShoulderCF:Lerp(targetLS, blend)
			end
		end

		blendMotorTransform(joints.RightShoulder, state.RightShoulderCF, state.RightAlpha, pose.WalkAnimBleed)
		blendMotorTransform(joints.LeftShoulder, state.LeftShoulderCF, state.LeftAlpha, pose.WalkAnimBleed)
	end
end

local function updateLocalWornGlassesVisibility()
	local char = localPlayer.Character
	if not char then
		return
	end
	local wornGlasses = char:FindFirstChild("ThirdPersonWornGlasses")
	if not wornGlasses then
		return
	end
	local cam = workspace.CurrentCamera
	local head = char:FindFirstChild("Head")
	local hideForFP = true
	if cam and head and head:IsA("BasePart") then
		local dist = (cam.CFrame.Position - head.Position).Magnitude
		hideForFP = dist < FP_HIDE_DIST_STUDS
	end
	local targetMod = if hideForFP then 1 else 0
	for _, desc in ipairs(wornGlasses:GetDescendants()) do
		if desc:IsA("BasePart") and desc.LocalTransparencyModifier ~= targetMod then
			desc.LocalTransparencyModifier = targetMod
		end
	end
end

function ThirdPersonPoseController:Init(_registry: ServiceRegistry)
end

function ThirdPersonPoseController:Start()
	Players.PlayerRemoving:Connect(function(player: Player)
		playerStates[player] = nil
	end)

	if steppedConn then
		steppedConn:Disconnect()
	end
	steppedConn = RunService.Stepped:Connect(function(_time: number, dt: number)
		for _, player in ipairs(Players:GetPlayers()) do
			stepPlayerPose(player, dt)
		end
	end)

	if renderConn then
		renderConn:Disconnect()
	end
	renderConn = RunService.RenderStepped:Connect(function()
		updateLocalWornGlassesVisibility()
	end)
end

return ThirdPersonPoseController
