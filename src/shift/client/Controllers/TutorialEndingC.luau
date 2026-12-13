--!strict
--[[
	Moon Mart — the tutorial's ending, version C "face to face" (docs/23 E), client only.
	Day1Tutorial calls TutorialEndingC.Play(payload, atmosphere, camMove) for TutorialService's EndingC op. It yields
	until the screen is black; the caller then answers the server, which completes the tutorial.

	The player's camera is locked at the counter, facing พี่แอน (her back to the counter, the Haunter on the customer
	side behind her). After the fake manager has gone:
	  2  ~1.5 s of silence (the AC hum drops out); she turns to the player, smiling: "เรียบร้อย เก่งมากเลยนะคืนแรก"
	  3  her smile drops                       4  the Haunter rises behind her and screams (Scream)
	  5  it bites her shoulder and yanks her down behind the counter in one jerk: shake, blood sprays the counter,
	     a few drops hit the lens            6  silence, wet sounds from behind the counter
	  7  its head slowly rises over the counter edge and stares, jaw open (MouthScare): "กฎ..ก็ต้องเป็นกฎสิ"
	  8  cut to black
	Step 3 is ShoulderCurl (its claws come over her left shoulder from behind the counter; her face is baked into her
	texture, so the smile "drops" as a head tilt and a freeze) and step 5 GrabPull, both authored for this scene
	(haunter_tutorial_clips.py) and placed off her pivot. The wet sounds are still a stand-in (the Haunter's breathing).
	Mild gore; no red light; Reduce Flashing (docs/19) tones the shake down and drops the red flash.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage.Shared
local Haunter = require(Shared.ShiftHaunter)
local SettingsPanel = require(Shared.UI.SettingsPanel)
local i18n = require(Shared.i18n)
local PosDayCard = require(script.Parent.PosDayCard)
local StoryDialogue = require(script.Parent.StoryDialogue)

local TutorialEndingC = {}

local RENDER_BIND = "MoonMartTutorialEndingC"
local LENS_GUI = "MoonMartTutorialEndingLens"
local KEEP_GUIS = { MoonMartStoryDialogue = true, MoonMartPosDayCard = true, [LENS_GUI] = true }
local BLINK_IF_FARTHER = 3.5 -- studs: a player further from the ending spot is moved there under a quick black blink
local FOV = 58
local SILENCE_SECONDS = 1.5
local AMBIENCE_LOW = 0.04 -- the store ambience (AC hum, fridges) while the ending holds its breath
local BLOOD = Color3.fromRGB(96, 6, 9)
local BLOOD_WET = Color3.fromRGB(132, 10, 14)
local SMOKE_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"

-- Where the Haunter stands, relative to HaunterAt (its floor on the customer side, facing her)
local RISE_FROM_Y = -8.5 -- sunk: its head under the counter's sight line
local RISE_TO_Y = -3.0 -- risen: its screaming face over her head (in frame), its legs hidden by the counter
local RISE_SECONDS = 1.1
local RISE_BLEND = 0.45 -- seconds: the crouch (ShoulderCurl's last pose) eases into the scream's first as it rises
-- In her own frame (forward -Z, her right +X, behind her +Z), from her pivot (torso centre), as the clips were
-- authored (haunter_tutorial_clips.py): ShoulderCurl ends with its left wrist just over the back edge of her left
-- shoulder top, so the palm lies on it and the claws curl down over its front; GrabPull's mouth lands on the outer
-- edge of her right shoulder at GRAB_CONTACT
local CURL_WRIST = Vector3.new(-1.35, 1.3, 0.5) -- authored at (-1.0, 1.3, 0.45); out onto her upper arm's top, because
-- her real head with its bob is wider than the authoring box and the rising claws crossed her face
local BITE_POINT = Vector3.new(0.95, 1.05, 0.35)
local SMILE_DROP_AT = 0.95 -- seconds into ShoulderCurl: the claws land and her smile drops
local GRAB_STRIKE = 0.18 -- GrabPull: the anchor eases from the scream's spot to the bite's over the strike ...
local GRAB_CONTACT = 0.30 -- ... the bite ...
local GRAB_YANK_END = 0.60 -- ... the haul back over the counter (she tips back about the bite) ...
local HER_TILT = math.rad(70)
local SINK_FROM = 0.55 -- ... then it sinks with her out of sight
local SINK_SECONDS = 0.35
local SINK_DEPTH = 5.5
local BITE_MOUTH_FALLBACK = Vector3.new(0, 8.7, -4.6) -- rig space, if the Mouth landmark can't be read
local PEEK_FACE_FROM_Y = 1.0 -- world y of its face before / after it rises over the counter's far edge
local PEEK_FACE_TO_Y = 4.35
local PEEK_FACE_Z_BACK = 0.1 -- its face this far behind the far edge
local PEEK_SECONDS = 2.6
local PEEK_X = -0.6 -- its face a little to the player's left of HaunterAt, clear of the hanging "POS 1" sign
local LINE_SECONDS = 2.6 -- her line closes by itself: the ending keeps its own pace

local localPlayer = Players.LocalPlayer

local function reduceFlashing(): boolean
	local ok, state = pcall(function()
		return SettingsPanel.GetState()
	end)
	return ok and type(state) == "table" and state.ReduceFlashing == true
end

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local function easeOut(x: number): number
	x = math.clamp(x, 0, 1)
	return 1 - (1 - x) ^ 3
end

local function waitFor(seconds: number)
	local untilClock = os.clock() + seconds
	while os.clock() < untilClock do
		task.wait()
	end
end

-- docs/25: step 7 is a plain rise followed by a neck snap, in 3 test versions (workspace attribute
-- DebugTutorialPeekVariant "A" / "B" / "C", set on the Play server; A when unset). Times are seconds from the start of the rise.
local VOICE_SECONDS = 3.0 -- length of VoiceRuleIsRule as played; the cut to black comes this long (+ PEEK_END_GAP) after it starts
local PEEK_END_GAP = 0.3
local NECK_SHARE = 0.65 -- of a snap's rotation the Neck takes, the Head takes the rest
local CALM_DIM = 0.35 -- Reduce Flashing: the one slow dim's level

type Snap = { t: number, dur: number, roll: number, pitch: number, yaw: number } -- rotation added by this snap (radians)
type PeekSpec = {
	faceY: (t: number, calm: boolean) -> number,
	light: (t: number, calm: boolean) -> number, -- 1 = normal, 0 = out
	snaps: { Snap },
	crackPitch: { number },
	voiceAt: number,
	lift: number, -- the face rises this much with the snaps, so a folded head stays above the counter
}

local function stutter(t: number): number
	local idx = math.floor(t / 0.085)
	local h = math.sin(idx * 12.9898) * 43758.5453
	h -= math.floor(h)
	return if h < 0.55 then 0 else 0.4
end

-- One slow dim between `from` and `to` (Reduce Flashing): ramps down, holds, ramps back up
local function calmDim(t: number, from: number, to: number): number
	local down = smooth((t - from) / 0.6)
	local up = smooth((t - (to - 0.6)) / 0.6)
	return 1 - (1 - CALM_DIM) * down * (1 - up)
end

local PEEK_SPECS: { [string]: PeekSpec } = {
	-- A: slow rise to the shoulders, a 1 s stare, then one crack and the head folds sideways
	A = {
		faceY = function(t: number): number
			return PEEK_FACE_FROM_Y + (PEEK_FACE_TO_Y - PEEK_FACE_FROM_Y) * smooth(t / PEEK_SECONDS)
		end,
		light = function(t: number, calm: boolean): number
			if calm then
				return calmDim(t, 0, PEEK_SECONDS)
			end
			return if t < PEEK_SECONDS then stutter(t) else 1
		end,
		snaps = { { t = 3.6, dur = 0.07, roll = math.rad(100), pitch = 0, yaw = 0 } },
		crackPitch = { 1.0 },
		voiceAt = 4.1,
		lift = 0.8,
	},
	-- B: it moves only in the dark, a step higher each time; lights steady, then the head snaps back
	B = {
		faceY = function(t: number, calm: boolean): number
			if calm then
				return PEEK_FACE_FROM_Y + (PEEK_FACE_TO_Y - PEEK_FACE_FROM_Y) * smooth((t - 0.3) / 2.7)
			end
			local stages = {
				{ 0.3, 0.8, 3.3 },
				{ 1.4, 1.9, 3.85 },
				{ 2.5, 3.0, PEEK_FACE_TO_Y },
			}
			local y, prev = PEEK_FACE_FROM_Y, PEEK_FACE_FROM_Y
			for _, st in ipairs(stages) do
				y += (st[3] - prev) * smooth((t - st[1]) / (st[2] - st[1]))
				prev = st[3]
			end
			return y
		end,
		light = function(t: number, calm: boolean): number
			if calm then
				return calmDim(t, 0.3, 3.0)
			end
			if t < 0.3 then
				return if t < 0.18 then stutter(t) else 1
			end
			for _, w in ipairs({ { 0.3, 0.8 }, { 1.4, 1.9 }, { 2.5, 3.0 } }) do
				if t >= w[1] and t < w[2] then
					return 0
				end
			end
			return 1
		end,
		snaps = { { t = 3.8, dur = 0.07, roll = 0, pitch = math.rad(-75), yaw = 0 } },
		crackPitch = { 1.0 },
		voiceAt = 4.3,
		lift = 0.7,
	},
	-- C: fast rise to the chest, then three stepped cracks, the head twisting nearly upside down
	C = {
		faceY = function(t: number): number
			return PEEK_FACE_FROM_Y + (PEEK_FACE_TO_Y - PEEK_FACE_FROM_Y) * smooth(t / 0.8)
		end,
		light = function(t: number, calm: boolean): number
			if calm then
				return calmDim(t, 0, 0.8)
			end
			return if t < 0.8 then stutter(t) else 1
		end,
		snaps = {
			{ t = 1.3, dur = 0.06, roll = math.rad(50), pitch = 0, yaw = math.rad(15) },
			{ t = 1.75, dur = 0.06, roll = math.rad(70), pitch = 0, yaw = math.rad(25) },
			{ t = 2.2, dur = 0.06, roll = math.rad(55), pitch = math.rad(25), yaw = math.rad(20) },
		},
		crackPitch = { 0.9, 1.0, 1.12 },
		voiceAt = 2.7,
		lift = 0.8,
	},
}

------------------------------------------------------------------------------------------------------------------------

function TutorialEndingC.Play(p: { [string]: any }, atmosphere: any, camMove: any)
	local camera = workspace.CurrentCamera
	local char = localPlayer.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local anne = workspace:FindFirstChild(tostring(p.AnneName or ""))
	if not camera or not char or not hum or not root then
		PosDayCard.ToBlack(0.8)
		waitFor(0.9)
		return
	end
	local character = char :: Model
	local humanoid = hum :: Humanoid
	local calm = reduceFlashing()
	local anneAt: Vector3 = if typeof(p.AnneAt) == "Vector3" then p.AnneAt else Vector3.new(10.4, 3, 38.9)
	local playerAt: CFrame = if typeof(p.PlayerAt) == "CFrame"
		then p.PlayerAt
		else CFrame.lookAt(Vector3.new(10.6, 3, 42.9), anneAt)
	local haunterAt: CFrame = if typeof(p.HaunterAt) == "CFrame"
		then p.HaunterAt
		else CFrame.lookAt(Vector3.new(10.4, 0.07, 35.3), Vector3.new(10.4, 0.07, 40))
	local farEdgeZ = haunterAt.Position.Z + 0.3 -- the counter's customer-side edge, just ahead of its feet

	-- Take the game over: controls, camera, the HUD
	if camMove and camMove.SetCutsceneLock then
		pcall(function()
			camMove:SetCutsceneLock(true)
		end)
	end
	humanoid.AutoRotate = false
	humanoid:Move(Vector3.zero)
	local oldFov = camera.FieldOfView
	local hiddenGuis: { ScreenGui } = {}
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if pg then
		for _, g in ipairs(pg:GetChildren()) do
			if g:IsA("ScreenGui") and g.Enabled and not KEEP_GUIS[g.Name] then
				g.Enabled = false
				table.insert(hiddenGuis, g)
			end
		end
	end
	local ambienceGroup = SoundService:FindFirstChild("MoonMartAmbience") :: SoundGroup?
	local ambienceFrom = if ambienceGroup then ambienceGroup.Volume else 0
	local ambienceLevel = 1 -- fraction of ambienceFrom held every frame

	-- พี่แอน: her joints (posed locally; the server stops touching her during the ending)
	local anneModel: Model? = if anne and anne:IsA("Model") then anne else nil
	local anneJoints: { [string]: { Motor: Motor6D, Base: CFrame } } = {}
	local anneHead: BasePart? = nil
	if anneModel then
		for _, d in ipairs(anneModel:GetDescendants()) do
			if d:IsA("Motor6D") then
				anneJoints[d.Name] = { Motor = d, Base = d.C0 }
			end
		end
		local h = anneModel:FindFirstChild("Head", true)
		anneHead = if h and h:IsA("BasePart") then h else nil
	end
	local function anneJoint(name: string, rot: CFrame)
		local j = anneJoints[name]
		if j then
			j.Motor.C0 = j.Base * rot
		end
	end
	local function anneHeadPos(): Vector3
		return if anneHead then anneHead.Position else anneAt + Vector3.new(0, 1.5, 0)
	end

	-- Local props: the Haunter rig, blood on the counter, the lens drops
	local props: { Instance } = {}
	local rig: Haunter.Rig? = nil

	-- Per-frame state
	local eye = playerAt.Position + Vector3.new(0, 1.55, 0)
	local lookWant = anneHeadPos() + Vector3.new(0, -0.2, 0)
	local lookCur = lookWant
	local lookRate = 3.0
	local fovWant, fovCur = FOV, FOV
	local fovRate = 2.0
	local lookFn: (() -> Vector3)? = nil -- when set, what the camera eases toward, asked every frame
	local shakeBase, shakeKick = 0.0, 0.0
	local hClip: string? = nil
	local hClipStart, hClipFrom, hClipTo = 0, 0, 0
	local hBlendClip: string? = nil -- the clip it is easing out of (see blendFrom)
	local hBlendAt, hBlendStart, hBlendSeconds = 0, 0, 1
	local hAnchor: (now: number) -> CFrame = function(_now: number): CFrame
		return haunterAt
	end
	local anneFn: ((now: number) -> ())? = nil
	local hBoneRot: ((now: number) -> { [string]: CFrame }?)? = nil -- extra bone rotations (the neck snap)
	local tickFn: ((now: number) -> ())? = nil -- run every frame after the Haunter is posed (lights, blood)
	local startClock = os.clock()

	local function onRender(dt: number)
		local now = os.clock()
		local t = now - startClock
		-- Camera: the player's eyes, easing toward what the scene looks at; a tremor that kicks and settles
		local follow = lookFn
		if follow then
			lookWant = follow()
		end
		lookCur = lookCur:Lerp(lookWant, 1 - math.exp(-lookRate * dt))
		fovCur += (fovWant - fovCur) * (1 - math.exp(-fovRate * dt))
		shakeKick *= math.exp(-5 * dt)
		local s = (shakeBase + shakeKick) * (if calm then 0.35 else 1)
		camera.CameraType = Enum.CameraType.Scriptable
		camera.FieldOfView = fovCur
		camera.CFrame = CFrame.lookAt(eye, lookCur)
			* CFrame.new(math.sin(t * 83) * s, math.cos(t * 97) * s, 0)
			* CFrame.Angles(0, 0, math.sin(t * 61) * s * 0.5)
		-- The Haunter
		local r = rig
		local clip = hClip
		if r and clip then
			local ct = math.min(hClipFrom + (now - hClipStart), hClipTo)
			local blend: Haunter.PoseBlend? = nil
			local fromClip = hBlendClip
			if fromClip then
				local w = 1 - smooth((now - hBlendStart) / hBlendSeconds)
				if w > 0 then
					blend = { clip = fromClip, seconds = hBlendAt, weight = w }
				else
					hBlendClip = nil
				end
			end
			local boneFn = hBoneRot
			Haunter.Pose(r, clip, ct, hAnchor(now), nil, nil, blend, if boneFn then boneFn(now) else nil)
		end
		local tick = tickFn
		if tick then
			tick(now)
		end
		-- พี่แอน
		local fn = anneFn
		if fn then
			fn(now)
		end
		-- The player's own body would sit in front of the lens
		for _, d in ipairs(character:GetDescendants()) do
			if d:IsA("BasePart") or d:IsA("Decal") then
				d.LocalTransparencyModifier = 1
			end
		end
		-- The store holds its breath (the mixer would put the ambience back on its own)
		if ambienceGroup then
			ambienceGroup.Volume = ambienceFrom * ambienceLevel
		end
	end

	local function setClip(clip: string, from: number, to: number?)
		hClip = clip
		hClipFrom = from
		hClipTo = to or (Haunter.ClipLength(clip) or from)
		hClipStart = os.clock()
	end

	-- Eases out of `clip` held at `at` into whatever setClip plays, over `seconds`
	local function blendFrom(clip: string, at: number, seconds: number)
		hBlendClip = clip
		hBlendAt = at
		hBlendStart = os.clock()
		hBlendSeconds = seconds
	end

	local function cleanup()
		pcall(function()
			RunService:UnbindFromRenderStep(RENDER_BIND)
		end)
		tickFn = nil
		if atmosphere and atmosphere.EndScriptedLightLevel then
			pcall(function()
				atmosphere:EndScriptedLightLevel()
			end)
		end
		for _, inst in ipairs(props) do
			inst:Destroy()
		end
		table.clear(props)
		if rig then
			rig.model:Destroy()
			rig = nil
		end
		for _, d in ipairs(character:GetDescendants()) do
			if d:IsA("BasePart") or d:IsA("Decal") then
				d.LocalTransparencyModifier = 0
			end
		end
		for _, g in ipairs(hiddenGuis) do
			if g.Parent then
				g.Enabled = true
			end
		end
		if ambienceGroup then
			ambienceGroup.Volume = ambienceFrom
		end
		if atmosphere and atmosphere.DuckAmbience then
			pcall(function()
				atmosphere:DuckAmbience(1, 0) -- the mixer sets the ambience back to the player's settings
			end)
		end
		StoryDialogue.Close()
		humanoid.AutoRotate = true
		camera.FieldOfView = oldFov
		camera.CameraType = Enum.CameraType.Custom
		if camMove and camMove.SetCutsceneLock then
			pcall(function()
				camMove:SetCutsceneLock(false)
			end)
		end
	end

	local ok, err = pcall(function()
		-- 0. The player at the counter, facing her (a blink if they wandered off)
		if (root.Position - playerAt.Position).Magnitude > BLINK_IF_FARTHER then
			PosDayCard.ToBlack(0.25)
			waitFor(0.3)
			character:PivotTo(playerAt)
			PosDayCard.Reveal(0.45)
		else
			local from = character:GetPivot()
			local t0 = os.clock()
			while os.clock() - t0 < 0.5 do
				task.wait()
				character:PivotTo(from:Lerp(playerAt, smooth((os.clock() - t0) / 0.5)))
			end
			character:PivotTo(playerAt)
		end
		local head = character:FindFirstChild("Head")
		eye = (if head and head:IsA("BasePart") then head.Position else playerAt.Position + Vector3.new(0, 1.55, 0))
			+ playerAt.LookVector * 0.25
		startClock = os.clock()
		RunService:BindToRenderStep(RENDER_BIND, Enum.RenderPriority.Last.Value + 7, onRender)

		-- 2. Silence: the AC hum drops out; she still looks after him
		StoryDialogue.Open({ Letterbox = true })
		local quietFrom = os.clock()
		while os.clock() - quietFrom < SILENCE_SECONDS do
			ambienceLevel = 1 - (1 - AMBIENCE_LOW) * smooth((os.clock() - quietFrom) / 0.7)
			task.wait()
		end
		ambienceLevel = AMBIENCE_LOW

		-- She turns to the player, smiling
		if anneModel then
			local m = anneModel
			local from = m:GetPivot()
			local goal = CFrame.lookAt(anneAt, Vector3.new(eye.X, anneAt.Y, eye.Z))
			local t0 = os.clock()
			anneFn = function(now: number)
				local a = smooth((now - t0) / 0.6)
				m:PivotTo(from:Lerp(goal, a))
				if a >= 1 then
					anneFn = nil
				end
			end
		end
		waitFor(0.7)
		lookWant = anneHeadPos() + Vector3.new(0, -0.15, 0)
		StoryDialogue.Say(StoryDialogue.Speakers.Anne, i18n.Translate("tut.anne_done"), { AutoAdvance = LINE_SECONDS })
		StoryDialogue.HideBox()

		-- 3. Its claws come up over her left shoulder from behind the counter and curl over it (ShoulderCurl); her smile
		-- drops as they land. Every placement is measured once here, before it is seen.
		local herCF: CFrame = if anneModel then anneModel:GetPivot() else CFrame.lookAt(anneAt, anneAt + Vector3.zAxis)
		local r = Haunter.Create("TutorialEndingHaunter")
		rig = r
		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(255, 150, 130)
		light.Brightness = 1.3
		light.Range = 8
		light.Enabled = false -- on from the rise; behind the counter it would give it away
		light.Parent = r.model:FindFirstChild("Head", true) or r.model.PrimaryPart or r.model:FindFirstChildWhichIsA("BasePart", true)
		local curlLen = Haunter.ClipLength("ShoulderCurl") or 1.8
		local wristAt = herCF:PointToWorldSpace(CURL_WRIST)
		Haunter.Pose(r, "ShoulderCurl", curlLen, haunterAt)
		local wristWas = Haunter.BonePosition(r, "HandL") or wristAt
		local curlAnchor = CFrame.new(wristAt - wristWas) * haunterAt
		local shoulder = herCF:PointToWorldSpace(BITE_POINT)
		Haunter.Pose(r, "GrabPull", GRAB_CONTACT, haunterAt)
		local mouthWas = Haunter.LandmarkPosition(r, "Mouth") or haunterAt:PointToWorldSpace(BITE_MOUTH_FALLBACK)
		local biteAnchor = CFrame.new(shoulder - mouthWas) * haunterAt
		r.springClock = nil -- the hair starts from rest where it is first seen, not swung by the measuring
		hAnchor = function(_now: number): CFrame
			return curlAnchor
		end
		setClip("ShoulderCurl", 0)
		r.model.Parent = camera
		lookFn = nil
		lookRate = 1.1
		lookWant = anneHeadPos():Lerp(wristAt, 0.35) -- drifting toward the shoulder the claws come over
		waitFor(SMILE_DROP_AT)
		do -- the claws land: she freezes, head tipping
			local t0 = os.clock()
			anneFn = function(now: number)
				local a = smooth((now - t0) / 0.5)
				anneJoint("Neck", CFrame.Angles(-0.12 * a, 0.18 * a, 0.08 * a))
				anneJoint("RightShoulder", CFrame.Angles(0, 0, 0.06 * a))
				anneJoint("LeftShoulder", CFrame.Angles(0, 0, -0.06 * a))
			end
		end
		waitFor(curlLen - SMILE_DROP_AT + 0.7)

		-- 4. It rises behind her and screams: the crouch eases into the scream's first pose as it comes up
		light.Enabled = true
		local riseTo = haunterAt * CFrame.new(0, RISE_TO_Y, 0)
		local riseFrom = os.clock()
		hAnchor = function(now: number): CFrame
			return curlAnchor:Lerp(riseTo, easeOut((now - riseFrom) / RISE_SECONDS))
		end
		setClip("Scream", 0, 0)
		blendFrom("ShoulderCurl", curlLen, RISE_BLEND)
		-- the view lifts from her face to take in what is over her shoulder
		lookFn = function(): Vector3
			local face = Haunter.LandmarkPosition(r, "Face")
			return if face then anneHeadPos():Lerp(face, 0.55) else anneHeadPos() + Vector3.new(0, 1.2, 0)
		end
		lookRate = 1.6
		fovWant = FOV + 6
		waitFor(RISE_SECONDS * 0.8)
		setClip("Scream", 0)
		shakeBase = 0.018
		if atmosphere and atmosphere.PlaySfx then
			pcall(function()
				atmosphere:PlaySfx("SfxGhostScream", nil, 0.6, 2.2, 1.0, true)
				atmosphere:PlaySfx("SfxHorrorStinger", nil, 0.85, 2.0, 0.55, true)
			end)
		end
		do -- she flinches at the shriek behind her
			local t0 = os.clock()
			anneFn = function(now: number)
				local a = easeOut((now - t0) / 0.25)
				anneJoint("Neck", CFrame.Angles(-0.2 * a, 0.45 * a, 0.1))
				anneJoint("RightShoulder", CFrame.Angles(0.25 * a, 0, 0.18 * a))
				anneJoint("LeftShoulder", CFrame.Angles(0.25 * a, 0, -0.18 * a))
			end
		end
		waitFor((Haunter.ClipLength("Scream") or 1.2) - 0.05)

		-- 5. The bite and the yank (GrabPull): it strikes straight out of the scream (its first pose is the scream's
		-- last), its mouth lands on the outer edge of her right shoulder (the player's left), from behind, so its skull
		-- and eyes show beside her head; then one jerk hauls her back over the counter and it drags her down
		local biteStart = os.clock()
		hAnchor = function(now: number): CFrame
			local ct = now - biteStart
			local sink = SINK_DEPTH * smooth((ct - SINK_FROM) / SINK_SECONDS)
			return riseTo:Lerp(biteAnchor, smooth(ct / GRAB_STRIKE)) * CFrame.new(0, -sink, 0)
		end
		setClip("GrabPull", 0)
		-- the cut: a tighter shot on her head and the shoulder it goes for
		lookFn = nil
		lookCur = shoulder:Lerp(anneHeadPos(), 0.5) + Vector3.new(0, 0.25, 0)
		lookWant = lookCur
		lookRate = 4
		fovCur, fovWant = FOV - 8, FOV - 8
		shakeBase = 0.03
		waitFor(GRAB_CONTACT)

		-- contact: blood, the shout, the jolt
		if atmosphere and atmosphere.PlayHaunterJumpscare then
			pcall(function()
				atmosphere:PlayHaunterJumpscare()
			end)
		end
		shakeKick = 0.22
		local sprayPart = Instance.new("Part")
		sprayPart.Name = "EndingBloodSpray"
		sprayPart.Anchored = true
		sprayPart.CanCollide, sprayPart.CanQuery, sprayPart.CanTouch = false, false, false
		sprayPart.Transparency = 1
		sprayPart.Size = Vector3.new(0.3, 0.3, 0.3)
		sprayPart.CFrame = CFrame.lookAt(shoulder, shoulder + Vector3.new(0, 0.55, -1))
		sprayPart.Parent = camera
		table.insert(props, sprayPart)
		local function emitter(dir: Vector3, count: number, speed: NumberRange)
			local a = Instance.new("Attachment")
			a.CFrame = CFrame.lookAt(Vector3.zero, sprayPart.CFrame:VectorToObjectSpace(dir))
			a.Parent = sprayPart
			local e = Instance.new("ParticleEmitter")
			e.Texture = SMOKE_TEXTURE
			e.Color = ColorSequence.new(BLOOD_WET, BLOOD)
			e.LightEmission = 0
			e.LightInfluence = 1
			e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.16), NumberSequenceKeypoint.new(1, 0.06) })
			e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(1, 0.6) })
			e.Lifetime = NumberRange.new(0.45, 0.9)
			e.Speed = speed
			e.SpreadAngle = Vector2.new(28, 28)
			e.Acceleration = Vector3.new(0, -42, 0)
			e.Drag = 1.2
			e.EmissionDirection = Enum.NormalId.Front
			e.Rate = 0
			e.Parent = a
			e:Emit(count)
		end
		emitter(Vector3.new(0, 0.6, -1), 46, NumberRange.new(8, 17)) -- over the counter
		emitter(Vector3.new(0.3, 0.5, 1), 14, NumberRange.new(5, 9)) -- toward the player
		-- splatter on the counter top, landing a moment after
		task.delay(0.12, function()
			if rig == nil then
				return
			end
			local rng = Random.new(12)
			for i = 1, 9 do
				local d = rng:NextNumber(0.25, 1.05)
				local spot = Instance.new("Part")
				spot.Name = "EndingBloodSplat"
				spot.Shape = Enum.PartType.Cylinder
				spot.Anchored = true
				spot.CanCollide, spot.CanQuery, spot.CanTouch = false, false, false
				spot.CastShadow = false
				spot.Material = Enum.Material.SmoothPlastic
				spot.Color = if i % 3 == 0 then BLOOD_WET else BLOOD
				spot.Size = Vector3.new(0.02, d, d * rng:NextNumber(0.7, 1.0))
				local at = Vector3.new(shoulder.X + rng:NextNumber(-1.2, 1.4), 3.565, rng:NextNumber(35.9, 38.0))
				spot.CFrame = CFrame.new(at) * CFrame.Angles(0, rng:NextNumber(0, math.pi), math.rad(90))
				spot.Parent = camera
				table.insert(props, spot)
			end
		end)
		-- drops on the lens
		local lens = Instance.new("ScreenGui")
		lens.Name = LENS_GUI
		lens.IgnoreGuiInset = true
		lens.DisplayOrder = 30
		lens.ResetOnSpawn = false
		lens.Parent = pg
		table.insert(props, lens)
		if not calm then
			local flash = Instance.new("Frame")
			flash.Size = UDim2.fromScale(1, 1)
			flash.BackgroundColor3 = BLOOD_WET
			flash.BackgroundTransparency = 0.55
			flash.BorderSizePixel = 0
			flash.Parent = lens
			task.delay(0.09, function()
				flash.BackgroundTransparency = 0.8
				task.delay(0.08, function()
					flash:Destroy()
				end)
			end)
		end
		local drops: { { Frame: Frame, Y: number, Speed: number, W: number, H: number } } = {}
		local rngDrops = Random.new(7)
		for i = 1, 6 do
			local size = rngDrops:NextNumber(0.006, 0.019)
			local f = Instance.new("Frame")
			f.AnchorPoint = Vector2.new(0.5, 0.5)
			f.BackgroundColor3 = if i % 2 == 0 then BLOOD_WET else BLOOD
			f.BackgroundTransparency = rngDrops:NextNumber(0.3, 0.5)
			f.BorderSizePixel = 0
			f.SizeConstraint = Enum.SizeConstraint.RelativeXX
			local h = size * rngDrops:NextNumber(1.0, 1.3)
			f.Size = UDim2.fromScale(size, h)
			local y = rngDrops:NextNumber(0.1, 0.55)
			f.Position = UDim2.fromScale(rngDrops:NextNumber(0.55, 0.93), y)
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(1, 0)
			corner.Parent = f
			f.Parent = lens
			table.insert(drops, { Frame = f, Y = y, Speed = rngDrops:NextNumber(0.003, 0.012), W = size, H = h })
		end
		local dropsFrom = os.clock()
		local dropsConn = RunService.RenderStepped:Connect(function()
			local k = os.clock() - dropsFrom
			for _, d in ipairs(drops) do
				-- each runs a little way down the lens, leaving a short streak
				local run = d.Speed * k
				local x = d.Frame.Position.X.Scale
				d.Frame.Size = UDim2.fromScale(d.W, d.H + math.min(run * 1.4, d.W * 2.5))
				d.Frame.Position = UDim2.fromScale(x, d.Y + run * 0.5)
			end
		end)
		lens.Destroying:Once(function()
			dropsConn:Disconnect()
		end)

		-- the yank: she stays in its jaws, tipping back about the bite as it hauls her over the counter, and goes down
		-- with it out of sight
		if anneModel then
			local m = anneModel
			local herRot = herCF.Rotation
			local mouthAtContact: Vector3? = nil
			local tiltFrom = GRAB_CONTACT + 0.03
			anneFn = function(now: number)
				local ct = now - biteStart
				local mouth = Haunter.LandmarkPosition(r, "Mouth")
				if mouth then
					local first = mouthAtContact or mouth
					mouthAtContact = first
					local at = shoulder + (mouth - first)
					local tilt = HER_TILT * smooth((ct - tiltFrom) / (GRAB_YANK_END - tiltFrom))
					m:PivotTo(CFrame.new(at) * herRot * CFrame.Angles(tilt, 0, 0) * CFrame.new(-BITE_POINT))
				end
				local a = smooth((ct - tiltFrom) / (GRAB_YANK_END - tiltFrom))
				anneJoint("RightShoulder", CFrame.Angles(1.1 * a, 0, 0.4))
				anneJoint("LeftShoulder", CFrame.Angles(2.0 * a, 0, -0.3))
				if ct >= SINK_FROM + SINK_SECONDS then
					for _, d in ipairs(m:GetDescendants()) do
						if d:IsA("BasePart") or d:IsA("Decal") then
							d.LocalTransparencyModifier = 1
						end
					end
					anneFn = nil
				end
			end
		end
		lookRate = 2.2
		lookWant = Vector3.new(anneAt.X, 3.9, farEdgeZ + 1.2) -- the empty space over the counter where she stood
		waitFor(SINK_FROM + SINK_SECONDS - GRAB_CONTACT + 0.2)
		shakeBase = 0.006
		fovWant = FOV
		hClip = nil -- under the counter now
		r.model.Parent = nil

		-- 6. Silence; wet sounds from behind the counter (stand-in: its breathing)
		waitFor(0.9)
		local behind = Vector3.new(anneAt.X, 1.2, farEdgeZ - 0.6)
		if atmosphere and atmosphere.PlaySfx then
			pcall(function()
				atmosphere:PlaySfx("SfxHaunterBreath", behind, 0.72, 3.2, 0.75, true)
			end)
		end
		waitFor(1.8)

		-- 7. (docs/25) It rises behind the counter plainly, its neck snaps, and the line follows. 3 test versions.
		local variantName = workspace:GetAttribute("DebugTutorialPeekVariant")
		if variantName ~= "B" and variantName ~= "C" then
			variantName = "A"
		end
		local spec = PEEK_SPECS[variantName]
		Haunter.Pose(r, "IdleStanding", 0, haunterAt)
		local restFace = Haunter.LandmarkPosition(r, "Face")
		local faceLocal = if restFace then haunterAt:PointToObjectSpace(restFace) else Vector3.new(0, 8.5, -2.8)
		local faceZ = farEdgeZ - PEEK_FACE_Z_BACK
		local peekFrom = os.clock()
		hAnchor = function(now: number): CFrame
			local pt = now - peekFrom
			local snapped = 0
			for _, sn in ipairs(spec.snaps) do
				snapped += easeOut((pt - sn.t) / (sn.dur * 2)) / #spec.snaps
			end
			local face = Vector3.new(haunterAt.X + PEEK_X, spec.faceY(pt, calm) + spec.lift * snapped, faceZ)
			return CFrame.new(face - haunterAt.Rotation * faceLocal) * haunterAt.Rotation
		end
		-- the neck snap: every snap eases its rotation in over a few frames; the Neck takes most, the Head the rest
		hBoneRot = function(now: number): { [string]: CFrame }?
			local t = now - peekFrom
			local roll, pitch, yaw = 0, 0, 0
			for _, sn in ipairs(spec.snaps) do
				local k = easeOut((t - sn.t) / sn.dur)
				roll += sn.roll * k
				pitch += sn.pitch * k
				yaw += sn.yaw * k
			end
			-- plain: the jaw is closed (the idle keys it a little open)
			local jaw = CFrame.Angles(math.rad(7), 0, 0)
			if roll == 0 and pitch == 0 and yaw == 0 then
				return { Jaw = jaw }
			end
			return {
				Neck = CFrame.Angles(pitch * NECK_SHARE, yaw * NECK_SHARE, roll * NECK_SHARE),
				Head = CFrame.Angles(pitch * (1 - NECK_SHARE), yaw * (1 - NECK_SHARE), roll * (1 - NECK_SHARE)),
				Jaw = jaw,
			}
		end
		-- blood on the chin: two dark drops that follow the lower teeth (a stand-in for a painted mark)
		local drops: { BasePart } = {}
		for i = 1, 2 do
			local d = Instance.new("Part")
			d.Shape = Enum.PartType.Ball
			d.Size = Vector3.one * (if i == 1 then 0.34 else 0.2)
			d.Color = Color3.fromRGB(70, 6, 8)
			d.Material = Enum.Material.SmoothPlastic
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Parent = camera
			table.insert(props, d)
			drops[i] = d
		end
		local lastLevel = -1
		tickFn = function(now: number)
			local t = now - peekFrom
			local teeth = Haunter.LandmarkPosition(r, "TeethLower")
			if teeth then
				drops[1].Position = teeth + Vector3.new(0, -0.22, 0)
				drops[2].Position = teeth + Vector3.new(0.12, -0.5, 0)
			end
			local level = spec.light(t, calm)
			if math.abs(level - lastLevel) > 0.01 then
				lastLevel = level
				if atmosphere and atmosphere.SetScriptedLightLevel then
					pcall(function()
						atmosphere:SetScriptedLightLevel(level)
					end)
				end
			end
		end
		setClip("IdleStanding", 0, 0)
		r.model.Parent = camera
		lookRate = 0.9
		lookWant = Vector3.new(haunterAt.X + PEEK_X, PEEK_FACE_TO_Y - 0.2, faceZ)
		fovRate = 0.45
		fovWant = 44
		local function waitUntil(t: number)
			local left = t - (os.clock() - peekFrom)
			if left > 0 then
				waitFor(left)
			end
		end
		for i, sn in ipairs(spec.snaps) do
			waitUntil(sn.t)
			shakeKick = 0.07
			if atmosphere and atmosphere.PlaySfx then
				pcall(function()
					atmosphere:PlaySfx("SfxBoneCrack", nil, spec.crackPitch[i] or 1, 0.8, nil, true)
				end)
			end
		end
		waitUntil(spec.voiceAt)
		shakeBase = 0.01
		if atmosphere and atmosphere.PlayVoiceLine then
			pcall(function()
				atmosphere:PlayVoiceLine("VoiceRuleIsRule")
			end)
		end
		-- the broken head speaks: the jaw opens for the line
		local speakFrom = os.clock()
		local plainBoneRot = hBoneRot
		hBoneRot = function(now: number): { [string]: CFrame }?
			local out = if plainBoneRot then plainBoneRot(now) else nil
			if out then
				out.Jaw = CFrame.Angles(math.rad(7) - math.rad(22) * smooth((now - speakFrom) / 0.25), 0, 0)
			end
			return out
		end
		fovRate = 0.7
		fovWant = 38
		waitFor(VOICE_SECONDS + PEEK_END_GAP)

		-- 8. Cut to black
		PosDayCard.ToBlack(0)
		if ambienceGroup then
			ambienceLevel = 0
		end
		waitFor(1.4)
	end)
	if not ok then
		warn(`[TutorialEndingC] {err}`)
		PosDayCard.ToBlack(0)
	end
	cleanup()
end

return TutorialEndingC
