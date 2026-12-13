--!strict
local CollectionService = game:GetService("CollectionService")
local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Haunter = require(ReplicatedStorage.Shared.ShiftHaunter)
local Constants = require(ReplicatedStorage.Shared.Constants)
local Apparitions = {}

-- docs/12 D, for the local player's own standing sighting: a deep chuckle when it appears (plus knocks on the
-- glass when it's outside the shop window). Looking straight at it within LookWindowSeconds plays the sting and it
-- vanishes on the spot; otherwise the server removes it after VisibleSeconds.
type Sighting = { Appeared: number, Done: boolean, Stung: boolean }

local function hideLocally(model: Model)
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = 1
		end
	end
end

local function headPosition(model: Model): Vector3
	local cf, size = model:GetBoundingBox()
	return cf.Position + Vector3.new(0, size.Y * 0.36, 0)
end

-- Straight look with a clear line (glass and other see-through parts don't block it)
local function isLookedAt(model: Model, target: Vector3): boolean
	local cam = workspace.CurrentCamera
	if not cam then
		return false
	end
	local from = cam.CFrame.Position
	local offset = target - from
	if offset.Magnitude > 90 or cam.CFrame.LookVector:Dot(offset.Unit) < 0.965 then
		return false
	end
	local ignore: { Instance } = { model }
	if Players.LocalPlayer.Character then
		table.insert(ignore, Players.LocalPlayer.Character)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	for _ = 1, 6 do
		params.FilterDescendantsInstances = ignore
		local hit = workspace:Raycast(from, target - from, params)
		if not hit then
			return true
		end
		if hit.Instance.Transparency < 0.5 then
			return false
		end
		table.insert(ignore, hit.Instance)
	end
	return true
end

-- The 3rd-strike stare. docs/24 E: the view is no longer turned or held and the player isn't anchored; they can look
-- around and walk for the ~3 s before the bite. A dim red light lifts its face out of the dark aisle, and its voice
-- and breathing come from where it sits (started in `added` below), so the player finds it by ear.
-- STARE_LOCK stays as a name only: CutsceneController.PlayJumpscare still unbinds it, which is harmless now.
Apparitions.STARE_LOCK = "MoonMartHaunterStareLock"

local function startStareLight(model: Model)
	local head = model:FindFirstChild("Head", true)
	if head and (head:IsA("Attachment") or head:IsA("BasePart")) then
		local light = Instance.new("PointLight")
		light.Name = "StareLight"
		light.Color = Color3.fromRGB(255, 110, 96)
		light.Brightness = 2.4
		light.Range = 10
		light.Shadows = false
		light.Parent = head
	end
end

function Apparitions.Start(atmosphere: any?)
	-- Fetch its meshes and skin now: otherwise the first time it appears in a session (the 3rd-strike stare
	-- included) it stays invisible for a second or two while they download.
	task.spawn(function()
		local mesh = ReplicatedStorage.Shared:FindFirstChild("ShiftHaunterMesh")
		if mesh then
			pcall(function()
				ContentProvider:PreloadAsync({ mesh })
			end)
		end
	end)
	local visible: {[Model]: Haunter.Rig} = {}
	local mine: {[Model]: Sighting} = {}
	local lookWindow = Constants.ShiftHaunterApparition.LookWindowSeconds or 1.5

	local function sfx(cueId: string, pos: Vector3?, pitch: number?, maxDuration: number?, volume: number?)
		if atmosphere and atmosphere.PlaySfx then
			pcall(function()
				atmosphere:PlaySfx(cueId, pos, pitch, maxDuration, volume)
			end)
		end
	end

	local function added(inst: Instance)
		if not inst:IsA("Model") then return end
		local standing = inst:GetAttribute("HaunterClip") == "IdleStanding"
		-- A standing sighting is private to the player it was made for (docs/12 D); hide other players' ones here.
		if standing and inst:GetAttribute("TargetUserId") ~= Players.LocalPlayer.UserId then
			hideLocally(inst)
			return
		end
		visible[inst] = Haunter.Bind(inst)
		-- A seated Haunter aimed at this player is the 3rd-strike stare (StrikeService -> Encounter.BeginStare): it
		-- says "กฎ..ก็ต้องเป็นกฎสิ" while it stares, in the quiet before the bite, so the line is actually heard.
		-- docs/24 E: the breathing and the line come from its head, in 3D, instead of straight into the ears.
		if inst:GetAttribute("HaunterClip") == "IdleSeated" and inst:GetAttribute("TargetUserId") == Players.LocalPlayer.UserId then
			startStareLight(inst)
			local rig = visible[inst]
			local function voicePos(): Vector3
				return (rig and Haunter.LandmarkPosition(rig, "Face")) or headPosition(inst)
			end
			sfx("SfxHaunterBreath", voicePos(), nil, 3.0, 0.5)
			task.delay(0.3, function()
				if inst.Parent and atmosphere and atmosphere.PlayVoiceLine then
					pcall(function()
						atmosphere:PlayVoiceLine("VoiceRuleIsRule", nil, voicePos())
					end)
				end
			end)
		end
		if standing then
			local sighting: Sighting = { Appeared = os.clock(), Done = false, Stung = false }
			mine[inst] = sighting
			task.defer(function()
				if not inst.Parent then return end
				sfx("SfxHaunterChuckle", headPosition(inst), nil, 3.5, nil)
				local anchor = inst:GetAttribute("HaunterAnchor")
				if inst:GetAttribute("HaunterVariant") == "Window" and typeof(anchor) == "CFrame" then
					-- Knuckles on the glass in front of it
					local knockAt = (anchor * CFrame.new(0, 5.6, -2.0)).Position
					for i = 0, 2 do
						task.delay(0.3 + i * 0.4, function()
							if inst.Parent and not sighting.Stung then
								sfx("SfxBackdoorKnock", knockAt, 1.25, 0.45, 0.85)
							end
						end)
					end
				end
			end)
		end
	end
	CollectionService:GetInstanceAddedSignal(Haunter.Tag):Connect(added)
	CollectionService:GetInstanceRemovedSignal(Haunter.Tag):Connect(function(inst)
		if inst:IsA("Model") then
			visible[inst] = nil
			mine[inst] = nil
		end
	end)
	for _, inst in ipairs(CollectionService:GetTagged(Haunter.Tag)) do added(inst) end
	local accumulator = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulator += dt
		if accumulator < 1 / 24 or next(visible) == nil then return end
		accumulator = 0
		local now = workspace:GetServerTimeNow()
		for model, rig in pairs(visible) do
			local anchor = model:GetAttribute("HaunterAnchor")
			local clip = model:GetAttribute("HaunterClip")
			local start = model:GetAttribute("HaunterStartTime")
			if typeof(anchor) ~= "CFrame" or type(start) ~= "number" or type(clip) ~= "string" then continue end
			local yaw = 0
			if clip == "IdleSeated" then
				local target = Players:GetPlayerByUserId(model:GetAttribute("TargetUserId"))
				local root = target and target.Character and target.Character:FindFirstChild("HumanoidRootPart")
				if root and root:IsA("BasePart") then
					local delta = anchor:PointToObjectSpace(root.Position)
					yaw = math.clamp(math.atan2(-delta.X, -delta.Z), -1.3, 1.3)
				end
			end
			Haunter.Pose(rig, clip, math.max(0, now - start), anchor, false, yaw)
		end
		-- Caught looking at it in time: the sting, and it's gone
		for model, s in pairs(mine) do
			if not s.Done then
				if os.clock() - s.Appeared > lookWindow then
					s.Done = true
				elseif isLookedAt(model, (visible[model] and Haunter.LandmarkPosition(visible[model] :: Haunter.Rig, "Face")) or headPosition(model)) then
					s.Done = true
					s.Stung = true
					sfx("SfxHaunterSting", nil, nil, 1.6, nil)
					hideLocally(model)
				end
			end
		end
	end)
end

return Apparitions
