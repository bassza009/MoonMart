--!strict
--[[
	Moon Mart — Day 0 opening cutscene (docs/23 B)
	The first scene of the game, in the real store at dusk with the player's own avatar:
	  0 black, POS card "วันที่ 00"                 6 OTS: the player's ครับ / ค่ะ line (a choice)
	  1 front: up the main road toward the camera, 7 MS tracking: the manager walks up from the back
	    full body to half body; the head turns to  8 MS: he stops in front of the player
	    the poster, a stop short of the soi
	  2 behind the right shoulder, over the lot at
	    the store: a turn sideways, a small zoom on
	    the Now Hiring poster, a thought, back out,
	    the walk over and down to the door
	  3 WS: in through the automatic door           9 CU: "...คืนพรุ่งนี้เริ่มงานได้เลยนะ", music cut, low hit,
	  4 CU: ฝน greets from the counter                "จำไว้นะ กฎ...ก็ต้องเป็นกฎ"
	  5 MS: the player walks to the counter         10 black, POS card "วันที่ 01", then the staff room

	The server (TutorialService) spawns ฝน and the manager (anchored models, moved here locally), puts the player at
	the start and sends CutsceneCommand { Type = "Day0Start", Token, Skippable, FonName, ManagerName, StartCFrame }.
	This module runs the camera, walks the player's own character, lights the dusk locally, plays the sounds and the
	dialogue, and answers on StoryAction (Day0Speech / Day0Cue / Day0Black / Day0Done, and Day0Alive every few
	seconds while it runs). The server confirms the move to the staff room with CutsceneCommand { Type = "Day0Placed" }
	and gives up with { Type = "Day0Abort" } if the client goes quiet. First time: no skipping (B2); replays may hold
	Space to skip to the end.
]]

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local AudioConfig = require(Shared.Config.AudioConfig)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local PosDayCard = require(script.Parent.PosDayCard)
local StoryDialogue = require(script.Parent.StoryDialogue)

type ServiceRegistry = Types.ServiceRegistry

local Day0Cutscene = {
	Name = "Day0Cutscene",
}

-- Staging (world space). TutorialService places the player at the start and the cast at the counter / back door.
-- The route is the user's sketch (2026-12-06): up the main road (MainRoad_NS, west lane) past the store, a stop just
-- short of the soi (SideRoad_East) to look at the Now Hiring poster, then over the parking lot to the poster, down the
-- walkway in front of the store (FrontSidewalk, x 27-33) and in at the door.
local POSTER_CENTER = Vector3.new(27.1, 6.7, 22.1)
local ROAD_START_Z = 51 -- TutorialService's DAY0_PLAYER_START (x 62.5, facing north, -Z)
local ROAD_STOP = Vector3.new(62.5, 3, 15) -- just south of the soi mouth (z 12)
local NOTICE_FROM_Z = 24 -- on the road: from here on the head turns to the poster and the walk slows
local WALK_TO_STORE: { Vector3 } = { -- over the parking lot to the poster, then down the walkway to the door
	Vector3.new(37.0, 3, 24.0), -- south of the wheel stop at x 35.5 (z 14-22)
	Vector3.new(32.6, 3, 23.6), -- on the walkway in front of the poster, south of the bollard at (32.2, 20)
	Vector3.new(31.6, 3, 28.4),
}
local WALK_DOOR: { Vector3 } = { Vector3.new(30.5, 3, 29.6), Vector3.new(23.5, 3, 30) }
-- Shot A: in front of the player, looking back at them: full body at the start, half body at the stop
local FRONT_FAR, FRONT_NEAR = 10.5, 6.4 -- camera distance ahead of the player
local FRONT_SIDE = -0.9 -- a little to the west of the player's line (a three-quarter front)
-- Shot B: behind the player's right shoulder, looking over the lot at the store: the player large on the left, the
-- poster small to the right
local STORE_VIEW_OFFSET = Vector3.new(4.2, 0.1, -4.9) -- camera, from the player's head at the stop
local STORE_VIEW_LOOK = Vector3.new(-13.4, -0.9, 4.5) -- look point, from the player's head at the stop
local BODY_TURN_TOWARD = Vector3.new(-8, 0, -9) -- the body turns north-west (side on to shot B); the head the rest
local POSTER_ZOOM_FOV = 22 -- "a little" zoom on the poster, from the road
local WALK_CAMERA_TRAVEL = Vector3.new(-15, 0.3, 2.5) -- how far the camera trails after the player over the lot
local KEEPALIVE_SECONDS = 10 -- tells TutorialService the scene is still running (a player may sit at a line)
local WALK_COUNTER: { Vector3 } = { Vector3.new(15.2, 3, 29.4), Vector3.new(14.6, 3, 34.2) } -- lane 1 (C1_Q1)
local MANAGER_PATH: { Vector3 } = {
	Vector3.new(-17, 3, 30), -- through Door_StaffHall
	Vector3.new(-13, 3, 30.3),
	Vector3.new(7.5, 3, 31.2),
	Vector3.new(11.2, 3, 32.4), -- in front of the player, to their left
}
local DOOR_CHIME_POS = Vector3.new(27, 6.5, 30)
local STORE_FRONT_X = 27.4 -- crossing it = inside

local WALK_SPEED = 8 -- a stroll (the shift walk is faster)
local NOTICE_SPEED = 4.2 -- slowing down on catching sight of the poster
local TURN_RATE = 9 -- how fast the body turns to the walking direction
local HEAD_TURN_RATE = 4.5
local HEAD_MAX_YAW = 1.25 -- radians either way
local MANAGER_SPEED = 6.5
local HEAD_UP = 1.5 -- cast models: head centre above the pivot

-- Dusk (B3): orange-purple sky from the default sky + atmosphere; store lights and street lamps stay on
local DUSK_LIGHTING: { [string]: any } = {
	ClockTime = 17.97,
	Brightness = 2.2,
	Ambient = Color3.fromRGB(70, 56, 78),
	OutdoorAmbient = Color3.fromRGB(150, 112, 128),
	ExposureCompensation = 0,
	FogStart = 0,
	FogEnd = 420,
	FogColor = Color3.fromRGB(140, 92, 110),
	EnvironmentDiffuseScale = 0.6,
	EnvironmentSpecularScale = 0.4,
	GeographicLatitude = 0,
}
local DUSK_ATMOSPHERE: { [string]: any } = {
	Density = 0.36,
	Offset = 0.18,
	Color = Color3.fromRGB(255, 138, 82),
	Decay = Color3.fromRGB(96, 62, 146),
	Glare = 3,
	Haze = 2.6,
}
local DUSK_SKY: { [string]: any } = {
	SkyboxBk = "",
	SkyboxDn = "",
	SkyboxFt = "",
	SkyboxLf = "",
	SkyboxRt = "",
	SkyboxUp = "",
	StarCount = 0,
	SunAngularSize = 16,
	SunTextureId = "rbxasset://sky/sun.jpg",
	CelestialBodiesShown = true,
}
local KEEP_GUIS = {
	MoonMartStoryDialogue = true,
	MoonMartPosDayCard = true,
	MoonMartLaunchLoadingGui = true,
	Freecam = true,
}

local localPlayer = Players.LocalPlayer
local atmosphere: any = nil
local camMove: any = nil

local running = false
local runToken = 0
local skipRequested = false
local serverToken = 0
local placedToken = -1

local savedProps: { { Inst: Instance, Prop: string, Value: any } } = {}
local hiddenGuis: { ScreenGui } = {}
local storySounds: { [string]: Sound } = {}
local savedMouseIcon: boolean? = nil
local guardConn: RBXScriptConnection? = nil
local CAMERA_BIND = "MoonMartDay0Camera"

-- Camera: one shot at a time; each shot returns the camera CFrame for (seconds into the shot, frame dt)
type ShotFn = (number, number) -> CFrame
local shotFn: ShotFn? = nil
local shotStart = 0
local shotFov = 50
local walkingSpeed: number? = nil

-- The player's head turn (their own Neck joint): eased toward headTarget each frame; nil = straight ahead
local headTarget: Vector3? = nil
local headYaw = 0
local headPitch = 0
-- The Neck joint: a Motor6D (turned by its C0) or, on avatars with the newer joints, an AnimationConstraint (turned
-- by its Attachment0, the torso's NeckRigAttachment); neckBase is that frame untouched
local neckJoint: Instance? = nil
local neckBase: CFrame? = nil

------------------------------------------------------------------------------------------------------------------------
-- Helpers

local function alive(myRun: number): boolean
	return running and runToken == myRun and not skipRequested
end

local function sleep(seconds: number, myRun: number): boolean
	local untilClock = os.clock() + seconds
	while os.clock() < untilClock do
		if not alive(myRun) then
			return false
		end
		task.wait()
	end
	return alive(myRun)
end

local function send(op: string, extra: { [string]: any }?)
	local payload: { [string]: any } = { Op = op, Token = serverToken }
	if extra then
		for k, v in pairs(extra) do
			payload[k] = v
		end
	end
	Remotes.GetEvent("Shift", "StoryAction"):FireServer(payload)
end

local function character(): (Model?, Humanoid?, BasePart?)
	local char = localPlayer.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	return char, hum, root
end

local function playerHead(): Vector3
	local char, _, root = character()
	local head = if char then char:FindFirstChild("Head") :: BasePart? else nil
	if head then
		return head.Position
	end
	return if root then root.Position + Vector3.new(0, 1.6, 0) else Vector3.new(30, 4.5, 22)
end

local function actorHead(model: Model?): Vector3
	if not model then
		return Vector3.new(14.6, 4.5, 41.3)
	end
	local head = model:FindFirstChild("Head", true)
	if head and head:IsA("BasePart") then
		return head.Position
	end
	return model:GetPivot().Position + Vector3.new(0, HEAD_UP, 0)
end

local function setShot(fov: number, fn: ShotFn)
	shotFn = fn
	shotStart = os.clock()
	shotFov = fov
end

-- Exponential follow: frame-rate independent smoothing toward a moving target
local function follow(current: Vector3, target: Vector3, rate: number, dt: number): Vector3
	return current:Lerp(target, 1 - math.exp(-rate * dt))
end

local function easeInOut(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

------------------------------------------------------------------------------------------------------------------------
-- Lighting, GUIs, sounds (all local; restored at the end)

local function saveAndSet(inst: Instance?, props: { [string]: any })
	if not inst then
		return
	end
	for prop, value in pairs(props) do
		local ok, old = pcall(function()
			return (inst :: any)[prop]
		end)
		if ok then
			table.insert(savedProps, { Inst = inst, Prop = prop, Value = old })
			pcall(function()
				(inst :: any)[prop] = value
			end)
		end
	end
end

local function applyDusk()
	saveAndSet(Lighting, DUSK_LIGHTING)
	saveAndSet(Lighting:FindFirstChildOfClass("Atmosphere"), DUSK_ATMOSPHERE)
	saveAndSet(Lighting:FindFirstChildOfClass("Sky"), DUSK_SKY)
	local moodCC = Lighting:FindFirstChild("MoonMartMoodCC")
	if moodCC then
		saveAndSet(moodCC, { Enabled = false }) -- the night grade cools and darkens everything
	end
	local shaderCC = Lighting:FindFirstChild("MoonMartShaderCC")
	if shaderCC then
		saveAndSet(shaderCC, { Enabled = false })
	end
	local dof = Lighting:FindFirstChild("DepthOfField")
	if dof then
		saveAndSet(dof, { Enabled = false })
	end
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	local vignetteGui = if pg then pg:FindFirstChild("MoonMartShaderVignette") else nil
	if vignetteGui and vignetteGui:IsA("ScreenGui") then
		saveAndSet(vignetteGui, { Enabled = false })
	end
	-- The black edge-fade walls (docs/07) would stand against the bright sky
	local greybox = workspace:FindFirstChild("MoonMartGreybox")
	local exterior = if greybox then greybox:FindFirstChild("Exterior") else nil
	local edgeFade = if exterior then exterior:FindFirstChild("EdgeFade") else nil
	if edgeFade then
		for _, d in ipairs(edgeFade:GetDescendants()) do
			if d:IsA("SurfaceGui") then
				saveAndSet(d, { Enabled = false })
			end
		end
	end
end

-- Puts back every saved property (newest first, so a property saved twice ends on its first value)
local function restoreProps()
	for i = #savedProps, 1, -1 do
		local rec = savedProps[i]
		if rec.Inst.Parent then
			pcall(function()
				(rec.Inst :: any)[rec.Prop] = rec.Value
			end)
		end
	end
	table.clear(savedProps)
end

-- The wage note taped on the Now Hiring poster carries its text key (attribute I18nKey); the map stores the Thai text
local function localizePosterNote()
	local greybox = workspace:FindFirstChild("MoonMartGreybox")
	local design = if greybox then greybox:FindFirstChild("MainStoreDesign") else nil
	local posters = if design then design:FindFirstChild("AdPosters") else nil
	local poster = if posters then posters:FindFirstChild("AdPoster_NowHiring") else nil
	if not poster then
		return
	end
	for _, d in ipairs(poster:GetDescendants()) do
		local key = d:GetAttribute("I18nKey")
		if d:IsA("TextLabel") and type(key) == "string" then
			d.Text = i18n.Translate(key)
		end
	end
end

local function hideOtherGuis()
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return
	end
	for _, g in ipairs(pg:GetChildren()) do
		if g:IsA("ScreenGui") and g.Enabled and not KEEP_GUIS[g.Name] then
			g.Enabled = false
			if not table.find(hiddenGuis, g) then
				table.insert(hiddenGuis, g)
			end
		end
	end
end

local function restoreGuis()
	for _, g in ipairs(hiddenGuis) do
		if g.Parent then
			g.Enabled = true
		end
	end
	table.clear(hiddenGuis)
end

local function storySound(cueId: string): Sound?
	local existing = storySounds[cueId]
	if existing and existing.Parent then
		return existing
	end
	local cfg = AudioConfig[cueId]
	if not cfg then
		return nil
	end
	local s = Instance.new("Sound")
	s.Name = `Day0_{cueId}`
	s.SoundId = cfg.AssetId
	s.Looped = cfg.Looped
	s.PlaybackSpeed = cfg.PlaybackSpeed
	s.Volume = 0
	local group = SoundService:FindFirstChild(`MoonMart{cfg.Group}`)
	if group and group:IsA("SoundGroup") then
		s.SoundGroup = group
	end
	s.Parent = SoundService
	storySounds[cueId] = s
	return s
end

-- Fades a story sound to `level` (a fraction of its configured volume) over `seconds`
local function fadeSound(cueId: string, level: number, seconds: number)
	local s = storySound(cueId)
	local cfg = AudioConfig[cueId]
	if not s or not cfg then
		return
	end
	local target = cfg.Volume * level
	if target > 0 and not s.IsPlaying then
		s:Play()
	end
	if seconds <= 0 then
		s.Volume = target
		if target <= 0 then
			s:Stop()
		end
		return
	end
	local tw = TweenService:Create(s, TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		Volume = target,
	})
	tw:Play()
	if target <= 0 then
		tw.Completed:Once(function(state)
			if state == Enum.PlaybackState.Completed and s.Volume <= 0.001 then
				s:Stop()
			end
		end)
	end
end

local function playOnce(cueId: string)
	local cfg = AudioConfig[cueId]
	local s = storySound(cueId)
	if not s or not cfg then
		return
	end
	s.Volume = cfg.Volume
	s.TimePosition = 0
	s:Play()
end

local function stopAllSounds(fadeSeconds: number)
	for cueId in pairs(storySounds) do
		fadeSound(cueId, 0, fadeSeconds)
	end
	task.delay(fadeSeconds + 0.1, function()
		if running then
			return
		end
		for id, s in pairs(storySounds) do
			s:Destroy()
			storySounds[id] = nil
		end
	end)
end

------------------------------------------------------------------------------------------------------------------------
-- Moving people

-- Walks the local player's own character through the points (the client owns it). Yields; false if cut short.
-- The body is turned to the walking direction here: in first person the camera module makes the body face the way
-- the camera looks (RotationType CameraRelative), which walked the player backwards toward a camera looking at them.
-- onStep may return a new pace (studs/s), eased in; `speed` is the starting pace.
local function walkPlayer(points: { Vector3 }, myRun: number, onStep: ((Vector3) -> number?)?, speed: number?): boolean
	local _, hum, root = character()
	if not hum or not root then
		return false
	end
	hum.AutoRotate = false
	local targetPace = speed or WALK_SPEED
	local pace = targetPace
	walkingSpeed = pace
	local face = root.CFrame.LookVector * Vector3.new(1, 0, 1)
	face = if face.Magnitude > 0.01 then face.Unit else Vector3.new(0, 0, -1)
	local stepClock = 0
	local stepIndex = 0
	for index, target in ipairs(points) do
		local flatStart = Vector3.new(target.X - root.Position.X, 0, target.Z - root.Position.Z).Magnitude
		local deadline = os.clock() + flatStart / math.min(pace, NOTICE_SPEED) * 1.6 + 1.5
		-- A waypoint is passed a little early, so the walk flows on; the Humanoid's own MoveTo may also call a point
		-- reached about a stud short and stand still there, which counts as arriving
		local reach = if index < #points then 1.4 else 0.7
		local stalled = 0
		while true do
			if not alive(myRun) then
				walkingSpeed = nil
				hum:Move(Vector3.zero)
				return false
			end
			hum.WalkSpeed = pace
			hum:MoveTo(target)
			local flat = Vector3.new(target.X - root.Position.X, 0, target.Z - root.Position.Z)
			if flat.Magnitude < reach or (flat.Magnitude < 1.6 and stalled > 0.25) then
				break
			end
			if os.clock() > deadline then
				-- Blocked by something: place them at the point and go on
				local char = localPlayer.Character
				if char then
					local at = Vector3.new(target.X, root.Position.Y, target.Z)
					char:PivotTo(CFrame.lookAt(at, at + root.CFrame.LookVector * Vector3.new(1, 0, 1)))
				end
				break
			end
			local dt = task.wait()
			-- Face the way we go (the velocity once moving, else the next point)
			local vel = root.AssemblyLinearVelocity * Vector3.new(1, 0, 1)
			stalled = if vel.Magnitude < 0.5 then stalled + dt else 0
			local want = if vel.Magnitude > 1 then vel.Unit else (if flat.Magnitude > 0.01 then flat.Unit else face)
			local turned = face:Lerp(want, 1 - math.exp(-TURN_RATE * dt))
			if turned.Magnitude > 0.01 then
				face = turned.Unit
				root.CFrame = CFrame.lookAt(root.Position, root.Position + face)
			end
			-- Footsteps keep time with the pace
			stepClock += dt
			if stepClock >= 0.42 * WALK_SPEED / math.max(pace, 1) then
				stepClock = 0
				stepIndex += 1
				if atmosphere and atmosphere.PlayFootstep then
					pcall(function()
						atmosphere:PlayFootstep("Walk", hum.FloorMaterial, stepIndex)
					end)
				end
			end
			if onStep then
				local newPace = onStep(root.Position)
				if newPace then
					targetPace = newPace
				end
			end
			pace += (targetPace - pace) * (1 - math.exp(-3 * dt))
			walkingSpeed = pace
		end
	end
	walkingSpeed = nil
	hum.WalkSpeed = 0
	hum:MoveTo(root.Position)
	return alive(myRun)
end

-- Turns the player's character to face a point over `seconds`. Yields.
local function facePlayer(point: Vector3, seconds: number, myRun: number): boolean
	local char, hum, root = character()
	if not char or not hum or not root then
		return false
	end
	hum.AutoRotate = false
	local start = root.CFrame
	local pos = start.Position
	local goal = CFrame.lookAt(pos, Vector3.new(point.X, pos.Y, point.Z))
	local t = 0
	while t < seconds do
		if not alive(myRun) then
			return false
		end
		t += task.wait()
		local cf = start:Lerp(goal, easeInOut(t / seconds))
		char:PivotTo(CFrame.new(root.Position) * cf.Rotation)
	end
	return true
end

-- The torso-side frame of a Neck joint (C0 or Attachment0.CFrame), and the torso it sits on
local function neckFrame(joint: Instance): (CFrame?, BasePart?)
	if joint:IsA("Motor6D") then
		return joint.C0, joint.Part0
	elseif joint:IsA("AnimationConstraint") then
		local att = joint.Attachment0
		local torso = if att then att.Parent else nil
		if att and torso and torso:IsA("BasePart") then
			return att.CFrame, torso
		end
	end
	return nil, nil
end

local function setNeckFrame(joint: Instance, cf: CFrame)
	if joint:IsA("Motor6D") then
		joint.C0 = cf
	elseif joint:IsA("AnimationConstraint") and joint.Attachment0 then
		joint.Attachment0.CFrame = cf
	end
end

-- Eases the player's head toward headTarget (yaw about the torso's up axis, a little pitch). R6, R15 and the newer
-- AnimationConstraint rigs all have a Neck joint framed on the torso (forward = -Z); animations write Transform, so
-- the turn on the torso-side frame rides on top.
local function updateHead(dt: number)
	if headTarget == nil and math.abs(headYaw) + math.abs(headPitch) < 0.002 then
		if neckJoint and neckBase and (headYaw ~= 0 or headPitch ~= 0) then
			setNeckFrame(neckJoint, neckBase)
			headYaw, headPitch = 0, 0
		end
		return
	end
	local char = localPlayer.Character
	if not char then
		return
	end
	if not neckJoint or not neckJoint:IsDescendantOf(char) then
		neckJoint, neckBase = nil, nil
		for _, d in ipairs(char:GetDescendants()) do
			if d.Name == "Neck" and (d:IsA("Motor6D") or d:IsA("AnimationConstraint")) then
				local frame = neckFrame(d)
				if frame then
					neckJoint, neckBase = d, frame
					break
				end
			end
		end
	end
	local neck, base = neckJoint, neckBase
	local torso: BasePart? = nil
	if neck then
		local _frame, neckTorso = neckFrame(neck)
		torso = neckTorso
	end
	local head = char:FindFirstChild("Head")
	if not neck or not base or not torso or not head or not head:IsA("BasePart") then
		return
	end
	local wantYaw, wantPitch = 0, 0
	local target = headTarget
	if target then
		local d = torso.CFrame:VectorToObjectSpace(target - head.Position)
		local flat = math.sqrt(d.X * d.X + d.Z * d.Z)
		if flat > 0.05 then
			wantYaw = math.clamp(math.atan2(-d.X, -d.Z), -HEAD_MAX_YAW, HEAD_MAX_YAW)
			wantPitch = math.clamp(math.atan2(d.Y, flat), -0.3, 0.35)
		end
	end
	local k = 1 - math.exp(-HEAD_TURN_RATE * dt)
	headYaw += (wantYaw - headYaw) * k
	headPitch += (wantPitch - headPitch) * k
	setNeckFrame(neck, CFrame.new(base.Position) * CFrame.Angles(0, headYaw, 0) * CFrame.Angles(headPitch, 0, 0) * base.Rotation)
end

local function resetHead()
	headTarget = nil
	if neckJoint and neckBase and neckJoint.Parent then
		setNeckFrame(neckJoint, neckBase)
	end
	neckJoint, neckBase = nil, nil
	headYaw, headPitch = 0, 0
end

-- A cast actor walked locally (TutorialService's model; same joints and gait as the server's CastWalk)
type Joint = { Motor: Motor6D, Base: CFrame }
type Actor = { Model: Model, Joints: { [string]: Joint }, Y: number }

local function makeActor(model: Model?): Actor?
	if not model then
		return nil
	end
	local joints: { [string]: Joint } = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("Motor6D") then
			joints[d.Name] = { Motor = d, Base = d.C0 }
		end
	end
	return { Model = model, Joints = joints, Y = model:GetPivot().Position.Y }
end

local function setJoint(a: Actor, name: string, rotation: CFrame)
	local j = a.Joints[name]
	if j then
		j.Motor.C0 = j.Base * rotation
	end
end

local function poseActor(a: Actor, swing: number, bob: number)
	setJoint(a, "RootJoint", CFrame.new(0, bob, 0))
	setJoint(a, "LeftHip", CFrame.Angles(swing, 0, 0))
	setJoint(a, "RightHip", CFrame.Angles(-swing, 0, 0))
	setJoint(a, "LeftShoulder", CFrame.Angles(-swing * 0.65, 0, 0))
	setJoint(a, "RightShoulder", CFrame.Angles(swing * 0.65, 0, 0))
end

local function walkActor(a: Actor, points: { Vector3 }, speed: number, myRun: number): boolean
	local model = a.Model
	local phase = 0
	local stepClock = 0
	local stepIndex = 0
	for _, target in ipairs(points) do
		while true do
			if not alive(myRun) or not model.Parent then
				poseActor(a, 0, 0)
				return false
			end
			local dt = RunService.Heartbeat:Wait()
			local cur = model:GetPivot()
			local flat = Vector3.new(target.X - cur.X, 0, target.Z - cur.Z)
			local dist = flat.Magnitude
			local step = speed * dt
			if dist <= step then
				local at = Vector3.new(target.X, a.Y, target.Z)
				model:PivotTo(if dist > 0.01 then CFrame.lookAt(at, at + flat.Unit) else CFrame.new(at) * cur.Rotation)
				break
			end
			local dir = flat.Unit
			local nextPos = Vector3.new(cur.X + dir.X * step, a.Y, cur.Z + dir.Z * step)
			model:PivotTo((CFrame.new(nextPos) * cur.Rotation):Lerp(CFrame.lookAt(nextPos, nextPos + dir), math.clamp(dt * 8, 0, 1)))
			phase += dt * speed * 0.85
			poseActor(a, math.sin(phase) * 0.6, math.abs(math.cos(phase)) * 0.07)
			stepClock += dt
			if stepClock >= 0.46 then
				stepClock = 0
				stepIndex += 1
				if atmosphere and atmosphere.PlayFootstep then
					pcall(function()
						atmosphere:PlayFootstep("Walk", Enum.Material.Marble, stepIndex)
					end)
				end
			end
		end
	end
	poseActor(a, 0, 0)
	return true
end

local function turnActor(a: Actor?, lookAt: Vector3, seconds: number, myRun: number): boolean
	if not a then
		return true
	end
	local model = a.Model
	local start = model:GetPivot()
	local goal = CFrame.lookAt(start.Position, Vector3.new(lookAt.X, start.Position.Y, lookAt.Z))
	local t = 0
	while t < seconds do
		if not alive(myRun) or not model.Parent then
			return false
		end
		t += RunService.Heartbeat:Wait()
		model:PivotTo(start:Lerp(goal, easeInOut(t / seconds)))
	end
	return true
end

------------------------------------------------------------------------------------------------------------------------
-- Per-frame: the camera shot, the player's character shown (first person hides it), the dusk held

local function onRenderStep(dt: number)
	local camera = workspace.CurrentCamera
	local fn = shotFn
	if not camera or not fn then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	local cf = fn(os.clock() - shotStart, dt) -- may change shotFov (the poster zoom)
	camera.FieldOfView = shotFov
	camera.CFrame = cf
	if localPlayer.CameraMode ~= Enum.CameraMode.Classic then
		localPlayer.CameraMode = Enum.CameraMode.Classic
	end
	local char = localPlayer.Character
	if char then
		for _, d in ipairs(char:GetDescendants()) do
			if d:IsA("BasePart") or d:IsA("Decal") then
				d.LocalTransparencyModifier = 0
			end
		end
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.WalkSpeed = walkingSpeed or 0
		end
	end
	updateHead(dt)
end

local function startGuard()
	if guardConn then
		guardConn:Disconnect()
	end
	local acc = 0
	guardConn = RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < 0.3 then
			return
		end
		acc = 0
		-- Something put the night back (e.g. a light-mode change): put the dusk back
		if math.abs(Lighting.ClockTime - DUSK_LIGHTING.ClockTime) > 0.01 then
			for prop, value in pairs(DUSK_LIGHTING) do
				pcall(function()
					(Lighting :: any)[prop] = value
				end)
			end
		end
		hideOtherGuis()
	end)
end

------------------------------------------------------------------------------------------------------------------------
-- The shots

local function runShots(myRun: number, fon: Model?, managerModel: Model?, skippable: boolean)
	local manager = makeActor(managerModel)
	local fonActor = makeActor(fon)

	-- 0: POS card
	PosDayCard.Play(PosDayCard.DayText(0), { KeepBlack = true, HoldSeconds = 1.2 })
	if not alive(myRun) then
		return
	end

	-- 1: shot A, in front of the player, looking back down the main road: they walk up it toward the camera at dusk
	-- (street, wind), full body at first, closing to half body. Short of the soi their head turns to the Now Hiring
	-- poster across the parking lot, the walk slows, and they stop (user's sketch, 2026-12-06).
	local frontPos: Vector3? = nil
	local frontLook = playerHead()
	setShot(40, function(_t: number, dt: number): CFrame
		local _, _, root = character()
		local at = if root then root.Position else Vector3.new(ROAD_STOP.X, 3, ROAD_START_Z)
		local k = easeInOut((ROAD_START_Z - at.Z) / (ROAD_START_Z - ROAD_STOP.Z))
		local dist = FRONT_FAR + (FRONT_NEAR - FRONT_FAR) * k
		local wantPos = Vector3.new(at.X + FRONT_SIDE, at.Y + 0.8 + 0.65 * k, at.Z - dist)
		local wantLook = Vector3.new(at.X, at.Y - 0.3 + 1.05 * k, at.Z)
		local pos = if frontPos then follow(frontPos, wantPos, 7, dt) else wantPos
		frontPos = pos
		frontLook = follow(frontLook, wantLook, 7, dt)
		return CFrame.lookAt(pos, frontLook)
	end)
	StoryDialogue.Open()
	if skippable then
		StoryDialogue.SetSkippable(true, function()
			skipRequested = true
			StoryDialogue.Close()
		end)
	end
	fadeSound("AmbStreetDusk", 1, 2.0)
	fadeSound("AmbEveningWind", 1, 2.5)
	PosDayCard.Reveal(1.4)
	if not sleep(1.0, myRun) then
		return
	end
	if not walkPlayer({ ROAD_STOP }, myRun, function(pos: Vector3): number?
		if pos.Z < NOTICE_FROM_Z then
			headTarget = POSTER_CENTER
			return NOTICE_SPEED
		end
		return nil
	end) then
		return
	end
	headTarget = POSTER_CENTER
	if not sleep(0.7, myRun) then
		return
	end

	-- 2: shot B, cut to behind the player's right shoulder, looking over the parking lot at the store: they turn
	-- sideways to the poster (the body part way, the head the rest), a small zoom on the poster (light, curious
	-- music), a thought, back out, and they walk over to the poster, down the walkway to the door
	local stopHead = playerHead()
	local viewPos = stopHead + STORE_VIEW_OFFSET
	local viewLook = stopHead + STORE_VIEW_LOOK
	local posterLook = POSTER_CENTER + Vector3.new(0.4, -0.35, 0)
	local towardPoster = (POSTER_CENTER - viewPos).Unit
	local zoom = { Fov = 50, Look = viewLook, Pos = viewPos, Clock = os.clock(), From = 50, To = 50,
		FromLook = viewLook, ToLook = viewLook, FromPos = viewPos, ToPos = viewPos, Seconds = 1 }
	local function zoomTo(fov: number, look: Vector3, pos: Vector3, seconds: number)
		zoom.From, zoom.To = zoom.Fov, fov
		zoom.FromLook, zoom.ToLook = zoom.Look, look
		zoom.FromPos, zoom.ToPos = zoom.Pos, pos
		zoom.Clock, zoom.Seconds = os.clock(), seconds
	end
	setShot(50, function(_t: number, _dt: number): CFrame
		local a = easeInOut((os.clock() - zoom.Clock) / zoom.Seconds)
		zoom.Fov = zoom.From + (zoom.To - zoom.From) * a
		zoom.Look = zoom.FromLook:Lerp(zoom.ToLook, a)
		zoom.Pos = zoom.FromPos:Lerp(zoom.ToPos, a)
		shotFov = zoom.Fov
		return CFrame.lookAt(zoom.Pos, zoom.Look)
	end)
	zoomTo(48, viewLook, viewPos + towardPoster * 0.6, 2.0) -- a slow creep in while they turn
	if not sleep(0.35, myRun) then
		return
	end
	-- Square on to the lot, not quite to the poster: the head covers the rest
	local stopAt = Vector3.new(stopHead.X, 0, stopHead.Z)
	if not facePlayer(stopAt + BODY_TURN_TOWARD, 0.9, myRun) then
		return
	end
	fadeSound("BgmDay0Curious", 1, 2.0)
	if not sleep(0.5, myRun) then
		return
	end
	zoomTo(POSTER_ZOOM_FOV, posterLook, viewPos + towardPoster * 2.2, 2.4) -- in on the poster, a little
	if not sleep(2.6, myRun) then
		return
	end
	StoryDialogue.Say(StoryDialogue.Speakers.PlayerThought, i18n.Translate("day0.thought_poster"))
	StoryDialogue.HideBox()
	if not alive(myRun) then
		return
	end
	zoomTo(48, viewLook, viewPos + towardPoster * 0.6, 1.8) -- back out
	if not sleep(1.0, myRun) then
		return
	end
	headTarget = nil
	-- The walk over: the camera trails a little way after the player and eases its look after them
	local walkFrom = zoom.Pos
	local walkLook = zoom.Look
	local walkCamPos = walkFrom
	setShot(48, function(_t: number, dt: number): CFrame
		local _, _, root = character()
		local at = if root then root.Position else WALK_DOOR[1]
		local k = easeInOut((ROAD_STOP.X - at.X) / (ROAD_STOP.X - WALK_TO_STORE[1].X))
		walkCamPos = follow(walkCamPos, walkFrom + WALK_CAMERA_TRAVEL * k, 1.6, dt)
		walkLook = follow(walkLook, playerHead() + Vector3.new(0, -0.6, 0), 1.6, dt)
		shotFov = 48 - 10 * k
		return CFrame.lookAt(walkCamPos, walkLook)
	end)
	if not walkPlayer({ WALK_TO_STORE[1], WALK_TO_STORE[2], WALK_DOOR[1] }, myRun) then
		return
	end

	-- 3: WS, in through the automatic door (sliding door, entry chime)
	setShot(50, function(t: number, _dt: number): CFrame
		local a = easeInOut(t / 5)
		local pos = Vector3.new(13.5, 8.3, 22.0):Lerp(Vector3.new(15.0, 7.9, 23.0), a)
		return CFrame.lookAt(pos, Vector3.new(26.5, 4.4, 29.2))
	end)
	local chimed = false
	local ok3 = walkPlayer({ WALK_DOOR[2] }, myRun, function(pos: Vector3): number?
		if not chimed and pos.X < STORE_FRONT_X then
			chimed = true
			if atmosphere and atmosphere.PlaySfx then
				pcall(function()
					atmosphere:PlaySfx("SfxDoorChime", DOOR_CHIME_POS, 1.0, 2.0, 0.42)
				end)
			end
			fadeSound("AmbStreetDusk", 0.22, 1.4) -- through the glass now
			fadeSound("AmbEveningWind", 0, 1.2)
			fadeSound("BgmDay0Curious", 0.75, 1.4)
		end
		return nil
	end)
	if not ok3 then
		return
	end

	-- 4: CU, ฝน greets from the counter
	turnActor(fonActor, playerHead(), 0.35, myRun)
	local fonHead = actorHead(fon)
	setShot(38, function(t: number, _dt: number): CFrame
		local a = easeInOut(t / 4)
		local pos = fonHead + Vector3.new(0.9, 0.35, -5.4):Lerp(Vector3.new(0.75, 0.3, -4.8), a)
		return CFrame.lookAt(pos, fonHead + Vector3.new(0, -0.55, 0))
	end)
	if not sleep(0.5, myRun) then
		return
	end
	StoryDialogue.Say(StoryDialogue.Speakers.Fon, i18n.Translate("day0.fon_greet"))
	StoryDialogue.HideBox()
	if not alive(myRun) then
		return
	end

	-- 5: MS, the player walks to the counter (footsteps, store ambience, AC); seen from over the till
	local msLook = playerHead()
	setShot(46, function(_t: number, dt: number): CFrame
		msLook = follow(msLook, playerHead() + Vector3.new(0, -0.4, 0), 3.0, dt)
		return CFrame.lookAt(Vector3.new(19.8, 7.2, 39.6), msLook)
	end)
	if not walkPlayer(WALK_COUNTER, myRun) then
		return
	end
	if not facePlayer(fonHead, 0.35, myRun) then
		return
	end
	turnActor(fonActor, playerHead(), 0.3, myRun)

	-- 6: OTS, the player's line: the ครับ or the ค่ะ one (saved as SpeechParticle). English shows one line.
	local headNow = playerHead()
	setShot(40, function(t: number, _dt: number): CFrame
		local a = easeInOut(t / 6)
		local pos = headNow + Vector3.new(-2.2, 1.0, -4.4):Lerp(Vector3.new(-2.0, 0.95, -4.0), a)
		return CFrame.lookAt(pos, fonHead + Vector3.new(0, -0.45, 0))
	end)
	if not sleep(0.4, myRun) then
		return
	end
	local picked: string?
	if i18n.GetLocale() == "th" then
		picked = StoryDialogue.Choose({
			{ Id = "krub", Text = i18n.Translate("day0.player_ask_krub") },
			{ Id = "ka", Text = i18n.Translate("day0.player_ask_ka") },
		})
	else
		picked = StoryDialogue.Choose({ { Id = "one", Text = i18n.Translate("day0.player_ask_krub") } })
	end
	if not alive(myRun) or picked == nil then
		return
	end
	if picked == "krub" or picked == "ka" then
		send("Day0Speech", { Particle = picked })
	end
	local lineKey = if picked == "ka" then "day0.player_ask_ka" else "day0.player_ask_krub"
	StoryDialogue.Say(StoryDialogue.Speakers.Player, i18n.Translate(lineKey))
	StoryDialogue.HideBox()
	if not alive(myRun) then
		return
	end

	-- 7: MS tracking, the manager walks up from the back (the server opens the staff-hall door)
	if manager then
		send("Day0Cue", { Cue = "ManagerWalk" })
		local mHead = actorHead(manager.Model)
		local camPos = mHead + Vector3.new(7.5, 0.7, 1.6)
		setShot(46, function(_t: number, dt: number): CFrame
			local h = actorHead(manager.Model)
			mHead = follow(mHead, h, 6, dt)
			camPos = follow(camPos, h + Vector3.new(7.0, 0.6, 1.3), 2.6, dt)
			return CFrame.lookAt(camPos, mHead + Vector3.new(0, -0.35, 0))
		end)
		turnActor(fonActor, MANAGER_PATH[1], 0.5, myRun) -- ฝน glances toward the back
		if not sleep(0.6, myRun) then
			return
		end
		local midPath = { MANAGER_PATH[1], MANAGER_PATH[2], MANAGER_PATH[3] }
		if not walkActor(manager, midPath, MANAGER_SPEED, myRun) then
			return
		end
		send("Day0Cue", { Cue = "ManagerArrived" })

		-- 8: MS, he stops in front of the player; both turn to each other
		local twoShotLook = (playerHead() + actorHead(manager.Model)) / 2
		setShot(46, function(_t: number, dt: number): CFrame
			local target = (playerHead() + actorHead(manager.Model)) / 2 + Vector3.new(0, -0.3, 0)
			twoShotLook = follow(twoShotLook, target, 3, dt)
			return CFrame.lookAt(Vector3.new(12.4, 6.1, 27.6), twoShotLook)
		end)
		if not walkActor(manager, { MANAGER_PATH[4] }, MANAGER_SPEED * 0.8, myRun) then
			return
		end
		task.spawn(turnActor, manager, playerHead(), 0.45, myRun)
		task.spawn(turnActor, fonActor, actorHead(manager.Model), 0.5, myRun)
		if not facePlayer(actorHead(manager.Model), 0.5, myRun) then
			return
		end
		if not sleep(0.5, myRun) then
			return
		end

		-- 9: CU, the manager: the job, then the closing line on a cut to silence and a low hit
		local mh = actorHead(manager.Model)
		local toPlayer = (playerHead() - mh) * Vector3.new(1, 0, 1)
		local dir = if toPlayer.Magnitude > 0.01 then toPlayer.Unit else Vector3.new(1, 0, 0)
		local right = dir:Cross(Vector3.yAxis)
		setShot(36, function(t: number, _dt: number): CFrame
			local d = 5.4 - 0.6 * easeInOut(t / 8)
			return CFrame.lookAt(mh + dir * d - right * 0.7 + Vector3.new(0, 0.3, 0), mh + Vector3.new(0, -0.6, 0))
		end)
		if not sleep(0.3, myRun) then
			return
		end
		StoryDialogue.Say(StoryDialogue.Speakers.Manager, i18n.Translate("day0.manager_hire"))
		if not alive(myRun) then
			return
		end
		fadeSound("BgmDay0Curious", 0, 0)
		fadeSound("AmbStreetDusk", 0, 0)
		StoryDialogue.HideBox()
		if atmosphere and atmosphere.DuckAmbience then
			pcall(function()
				atmosphere:DuckAmbience(0.35, 6)
			end)
		end
		if not sleep(0.7, myRun) then
			return
		end
		playOnce("SfxLowDroneHit")
		setShot(32, function(t: number, _dt: number): CFrame
			local d = 4.3 - 0.4 * easeInOut(t / 6)
			return CFrame.lookAt(mh + dir * d - right * 0.35 + Vector3.new(0, 0.2, 0), mh + Vector3.new(0, -0.5, 0))
		end)
		StoryDialogue.Say(StoryDialogue.Speakers.Manager, i18n.Translate("day0.manager_rule"))
		StoryDialogue.HideBox()
		sleep(0.6, myRun)
	end
end

------------------------------------------------------------------------------------------------------------------------
-- Start / finish

local function lockForCutscene()
	if camMove and camMove.SetCutsceneLock then
		pcall(function()
			camMove:SetCutsceneLock(true)
		end)
	end
	if savedMouseIcon == nil then
		savedMouseIcon = UserInputService.MouseIconEnabled
	end
	UserInputService.MouseIconEnabled = true
	-- The scene turns the body itself (walkPlayer / facePlayer); left on, the first-person camera module would turn
	-- it to the camera's look, away from a camera facing the player
	local _, hum = character()
	if hum then
		hum.AutoRotate = false
	end
	pcall(function()
		RunService:UnbindFromRenderStep(CAMERA_BIND)
	end)
	RunService:BindToRenderStep(CAMERA_BIND, Enum.RenderPriority.Last.Value + 6, onRenderStep)
	if atmosphere and atmosphere.SetStoryMusicOverride then
		atmosphere:SetStoryMusicOverride(true)
	end
end

-- Gives the game back: camera, controls, lights, GUIs, sounds
local function releaseCutscene()
	running = false
	shotFn = nil
	walkingSpeed = nil
	pcall(function()
		RunService:UnbindFromRenderStep(CAMERA_BIND)
	end)
	resetHead()
	if guardConn then
		guardConn:Disconnect()
		guardConn = nil
	end
	StoryDialogue.Close()
	restoreProps()
	restoreGuis()
	stopAllSounds(0.4)
	if atmosphere and atmosphere.SetStoryMusicOverride then
		atmosphere:SetStoryMusicOverride(false)
	end
	if savedMouseIcon ~= nil then
		UserInputService.MouseIconEnabled = savedMouseIcon
		savedMouseIcon = nil
	end
	local _, hum = character()
	if hum then
		hum.AutoRotate = true
	end
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Custom
	end
	if camMove and camMove.SetCutsceneLock then
		pcall(function()
			camMove:SetCutsceneLock(false)
		end)
	end
end

local function waitForLoadingScreen()
	local pg = localPlayer:WaitForChild("PlayerGui", 10)
	local deadline = os.clock() + 240
	while pg and pg:FindFirstChild("MoonMartLaunchLoadingGui") and os.clock() < deadline do
		task.wait(0.1)
	end
end

local function play(payload: { [string]: any })
	if running then
		releaseCutscene()
	end
	running = true
	runToken += 1
	local myRun = runToken
	skipRequested = false
	serverToken = tonumber(payload.Token) or 0

	-- Keep TutorialService waiting while the scene runs (it gives up on a client that went quiet)
	task.spawn(function()
		while running and runToken == myRun do
			send("Day0Alive")
			task.wait(KEEPALIVE_SECONDS)
		end
	end)

	-- Black at once (under the loading screen), then set the scene up behind it
	PosDayCard.ToBlack(0)
	lockForCutscene()
	hideOtherGuis()
	applyDusk()
	startGuard()

	local fonName = payload.FonName
	local managerName = payload.ManagerName
	local fon = if type(fonName) == "string" then workspace:WaitForChild(fonName, 8) :: Model? else nil
	local managerModel = if type(managerName) == "string" then workspace:WaitForChild(managerName, 8) :: Model? else nil

	-- The character must be here and at the start (the server put it there; do it here too)
	local deadline = os.clock() + 10
	while os.clock() < deadline and runToken == myRun do
		local _, hum, root = character()
		if hum and root then
			break
		end
		task.wait(0.1)
	end
	local char = localPlayer.Character
	if char and typeof(payload.StartCFrame) == "CFrame" then
		char:PivotTo(payload.StartCFrame)
	end
	waitForLoadingScreen()
	if runToken ~= myRun or not running then
		return
	end
	localizePosterNote()
	setShot(40, function(_t: number, _dt: number): CFrame -- under the black card: shot A's first frame
		return CFrame.lookAt(Vector3.new(ROAD_STOP.X + FRONT_SIDE, 3.8, ROAD_START_Z - FRONT_FAR), Vector3.new(ROAD_STOP.X, 2.7, ROAD_START_Z))
	end)

	runShots(myRun, fon, if managerModel and managerModel:IsA("Model") then managerModel else nil, payload.Skippable == true)
	if runToken ~= myRun or not running then
		return -- aborted (title menu, a new run)
	end

	-- 10: black, POS card "วันที่ 01", then the staff room (Day 1)
	StoryDialogue.Close()
	PosDayCard.ToBlack(if skipRequested then 0.25 else 0.9)
	task.wait(if skipRequested then 0.3 else 1.0)
	send("Day0Black")
	fadeSound("BgmDay0Curious", 0, 0.6)
	fadeSound("AmbStreetDusk", 0, 0.6)
	fadeSound("AmbEveningWind", 0, 0.6)
	PosDayCard.Play(PosDayCard.DayText(1), { KeepBlack = true, HoldSeconds = 1.3 })
	local placeDeadline = os.clock() + 8
	while placedToken ~= serverToken and os.clock() < placeDeadline and runToken == myRun do
		task.wait(0.1)
	end
	if runToken ~= myRun then
		return
	end
	releaseCutscene()
	task.wait(0.2)
	PosDayCard.Reveal(0.9)
	send("Day0Done")
end

function Day0Cutscene:Init(registry: ServiceRegistry)
	atmosphere = registry.AtmosphereAudioController
	camMove = registry.CameraAndMovementController
end

function Day0Cutscene:Start()
	StoryDialogue.Attach(atmosphere)
	PosDayCard.Attach(atmosphere)

	Remotes.GetEvent("Shift", "CutsceneCommand").OnClientEvent:Connect(function(payload: { [string]: any })
		if type(payload) ~= "table" then
			return
		end
		if payload.Type == "Day0Start" then
			task.spawn(play, payload)
		elseif payload.Type == "Day0Placed" then
			placedToken = tonumber(payload.Token) or -1
		elseif payload.Type == "Day0Abort" and running and tonumber(payload.Token) == serverToken then
			-- The server gave up on this scene (it heard nothing for too long): give the game back
			runToken += 1
			releaseCutscene()
			PosDayCard.Hide()
		end
	end)

	-- Back to the title mid-scene (left the tutorial, the server reset): give everything back at once
	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		if running and tostring(state.Phase or "") == "TitleMenu" then
			runToken += 1
			releaseCutscene()
			PosDayCard.Hide()
		end
	end)
end

return Day0Cutscene
