--!strict
--[[
	Moon Mart — Manager's Office 3D End-of-Shift Cutscene
	Plays a seamless 1-shot cinematic dolly inside Workspace.MoonMartGreybox.ManagerOfficeDesign:
		1. Wide Establishing Shot (South foreground -> barred window light -> seated manager silhouette)
		2. Smooth Dolly-In to Over-The-Shoulder behind ManagerNpc_Seated (North hero wall, corkboard, CCTV, shrine)
		3. Push-In straight onto the 3D Excel Monitor, handing off cleanly to CutsceneController's 2D Excel workbook.
	Switches ManagerOfficeDesign.LightingRig between "Dawn06" (survived) and "NightNoir" (AllEliminated),
	gently animates the seated manager's typing/breathing via Motor6D.Transform (zero permanent C0 drift),
	and cleans up / restores default NightNoir mood when stopped.
]]

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Theme = require(Shared.UI.Theme)
local i18n = require(Shared.i18n)

export type PlayOptions = {
	Reason: string,
	ClockText: string,
	ParentGui: ScreenGui,
	AtmosphereController: any?,
	OnComplete: (skipped: boolean) -> (),
}

local ManagerOfficeCutscene = {}

-- Timing constants (seconds)
local FADE_IN_DUR = 0.60
local WIDE_HOLD_END = 0.70
local DOLLY_OTS_END = 2.55
local OTS_HOLD_END = 3.65
local PUSH_MON_END = 5.10
local CLEAN_HOLD_END = 5.42 -- ~0.32s clean beat on centered 3D monitor (manager invisible) before Excel 2D pops in

local activeToken = 0
local isPlaying = false
local renderConn: RBXScriptConnection? = nil
local inputConn: RBXScriptConnection? = nil
local skipConn: RBXScriptConnection? = nil
local savedCameraFov: number? = nil

-- Cached cinematic overlay UI (built lazily inside CutsceneController's ScreenGui)
local overlayRoot: Frame? = nil
local topBar: Frame? = nil
local bottomBar: Frame? = nil
local fadeCover: Frame? = nil
local locationLbl: TextLabel? = nil
local skipBtn: TextButton? = nil

-- Active actor Motor6D refs (only .Transform is animated; reset cleanly on Stop)
local activeMotors: { [string]: Motor6D } = {}
-- Active fade targets (ManagerNpc_Seated + ManagerSwivelChair) for client-only LocalTransparencyModifier fade
local fadeParts: { BasePart } = {}
local fadeDecals: { { Decal: Decal | Texture, OrigTransparency: number } } = {}

local function smoothstep(t: number): number
	local x = math.clamp(t, 0, 1)
	return x * x * (3 - 2 * x)
end

local function cubicInOut(t: number): number
	local x = math.clamp(t, 0, 1)
	if x < 0.5 then
		return 4 * x * x * x
	end
	return 1 - ((-2 * x + 2) ^ 3) * 0.5
end

local function findCameraPoint(cameraId: string): BasePart?
	for _, point in ipairs(CollectionService:GetTagged(Constants.Tags.CutsceneCameraPoint)) do
		if point:IsA("BasePart") and point:GetAttribute(Constants.Attributes.CameraId) == cameraId then
			return point
		end
	end
	return nil
end

local function getDesignRoot(): Folder?
	local store = workspace:FindFirstChild("MoonMartGreybox")
	if not store then
		return nil
	end
	local design = store:FindFirstChild("ManagerOfficeDesign")
	return if design and design:IsA("Folder") then design else nil
end

local function setMoodFolderEnabled(folder: Instance?, enabled: boolean)
	if not folder then
		return
	end
	for _, d in ipairs(folder:GetDescendants()) do
		if d:IsA("Light") or d:IsA("Beam") then
			d.Enabled = enabled
		end
	end
end

function ManagerOfficeCutscene.SetLightingMood(mood: "NightNoir" | "Dawn06")
	local design = getDesignRoot()
	if not design then
		return
	end
	local rig = design:FindFirstChild("LightingRig")
	if not rig then
		return
	end
	local isDawn = (mood == "Dawn06")
	setMoodFolderEnabled(rig:FindFirstChild("Mood_NightNoir"), not isDawn)
	setMoodFolderEnabled(rig:FindFirstChild("Mood_Dawn06"), isDawn)
	-- Keep desk practicals always enabled during the cutscene (even after a shift blackout)
	setMoodFolderEnabled(rig:FindFirstChild("Mood_AlwaysOnPracticals"), true)
	rig:SetAttribute("ActiveMood", mood)
end

local function sync3DMonitorHeader(clockText: string, isAllEliminated: boolean)
	local design = getDesignRoot()
	if not design then
		return
	end
	local screen = design:FindFirstChild("ExcelScreenPart", true)
	if not screen then
		return
	end
	local gui = screen:FindFirstChild("ExcelMonitorGui")
	if not gui then
		return
	end
	for _, d in ipairs(gui:GetDescendants()) do
		if d:IsA("TextLabel") and string.find(d.Text, "MoonMart_ShiftSummary", 1, true) then
			d.Text = i18n.Translate("cutscene.manager_monitor_title", {
				time = if isAllEliminated then clockText else "06:00",
			})
			break
		end
	end
end

local function collectFadeTargets()
	table.clear(fadeParts)
	table.clear(fadeDecals)
	local design = getDesignRoot()
	local targets: { Instance } = {}

	local actors = if design then design:FindFirstChild("CutsceneActors") else nil
	local mgr = if actors then actors:FindFirstChild("ManagerNpc_Seated") else nil
	if not mgr then
		for _, tagged in ipairs(CollectionService:GetTagged("CutsceneManagerNpc")) do
			mgr = tagged
			break
		end
	end
	if mgr then
		table.insert(targets, mgr)
	end

	local furn = if design then design:FindFirstChild("Furniture") else nil
	local csProps = if furn then furn:FindFirstChild("CuratedCreatorStoreProps") else nil
	local chair = if csProps then csProps:FindFirstChild("ManagerSwivelChair") else nil
	if chair then
		table.insert(targets, chair)
	end

	for _, rootInst in ipairs(targets) do
		for _, d in ipairs(rootInst:GetDescendants()) do
			if d:IsA("BasePart") then
				table.insert(fadeParts, d)
			elseif d:IsA("Decal") or d:IsA("Texture") then
				table.insert(fadeDecals, {
					Decal = d,
					OrigTransparency = d.Transparency,
				})
			end
		end
	end
end

local function applyActorFade(alpha: number)
	local a = math.clamp(alpha, 0, 1)
	for _, p in ipairs(fadeParts) do
		if p and p.Parent then
			p.LocalTransparencyModifier = a
		end
	end
	for _, entry in ipairs(fadeDecals) do
		if entry.Decal and entry.Decal.Parent then
			entry.Decal.Transparency = entry.OrigTransparency + (1 - entry.OrigTransparency) * a
		end
	end
end

local function restoreActorFade()
	applyActorFade(0)
	table.clear(fadeParts)
	table.clear(fadeDecals)
end

local function quadBezier(p0: Vector3, p1: Vector3, p2: Vector3, t: number): Vector3
	local u = 1 - t
	return p0 * (u * u) + p1 * (2 * u * t) + p2 * (t * t)
end

local function collectManagerMotors()
	table.clear(activeMotors)
	local design = getDesignRoot()
	local actors = if design then design:FindFirstChild("CutsceneActors") else nil
	local mgr = if actors then actors:FindFirstChild("ManagerNpc_Seated") else nil
	if not mgr then
		for _, tagged in ipairs(CollectionService:GetTagged("CutsceneManagerNpc")) do
			mgr = tagged
			break
		end
	end
	if not mgr then
		return
	end
	for _, mName in ipairs({ "RootJoint", "Neck", "LeftShoulder", "RightShoulder" }) do
		local m = mgr:FindFirstChild(mName, true)
		if m and m:IsA("Motor6D") then
			activeMotors[mName] = m
		end
	end
end

local function resetManagerMotors()
	for _, m in pairs(activeMotors) do
		if m and m.Parent then
			m.Transform = CFrame.new()
		end
	end
	table.clear(activeMotors)
end

local function applyManagerIdlePose(t: number, pauseTyping: boolean)
	local breathe = math.sin(t * 2.1)
	if activeMotors.RootJoint then
		activeMotors.RootJoint.Transform = CFrame.new(0, breathe * 0.014, 0) * CFrame.Angles(math.rad(breathe * 0.8), 0, 0)
	end
	if activeMotors.Neck then
		local scanYaw = math.sin(t * 0.85) * 2.8
		local nodPitch = if pauseTyping then -2.5 else (math.sin(t * 1.9) * 1.2)
		activeMotors.Neck.Transform = CFrame.Angles(math.rad(nodPitch), math.rad(scanYaw), 0)
	end
	if activeMotors.LeftShoulder then
		local tapL = if pauseTyping then 0 else math.max(0, math.sin(t * 11.5)) * 2.8
		activeMotors.LeftShoulder.Transform = CFrame.Angles(math.rad(tapL), 0, 0)
	end
	if activeMotors.RightShoulder then
		local tapR = if pauseTyping then -1.4 else math.max(0, math.sin(t * 11.5 + 2.2)) * 2.6
		local mouseShift = if pauseTyping then -2.2 else 0
		activeMotors.RightShoulder.Transform = CFrame.Angles(math.rad(tapR), math.rad(mouseShift), 0)
	end
end

local function ensureOverlay(parentGui: ScreenGui)
	if overlayRoot and overlayRoot.Parent == parentGui then
		return
	end
	if overlayRoot then
		overlayRoot:Destroy()
	end

	local root = Instance.new("Frame")
	root.Name = "ManagerCutsceneOverlay"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Visible = false
	root.ZIndex = 42
	root.Parent = parentGui
	overlayRoot = root

	local cursorUnlock = Instance.new("TextButton")
	cursorUnlock.Name = "CursorUnlockModal"
	cursorUnlock.Size = UDim2.fromOffset(1, 1)
	cursorUnlock.BackgroundTransparency = 1
	cursorUnlock.Text = ""
	cursorUnlock.Modal = true
	cursorUnlock.Parent = root

	local fade = Instance.new("Frame")
	fade.Name = "FadeCover"
	fade.Size = UDim2.fromScale(1, 1)
	fade.BackgroundColor3 = Color3.new(0, 0, 0)
	fade.BackgroundTransparency = 1
	fade.BorderSizePixel = 0
	fade.ZIndex = 45
	fade.Parent = root
	fadeCover = fade

	local top = Instance.new("Frame")
	top.Name = "LetterboxTop"
	top.Position = UDim2.fromScale(0, -0.10)
	top.Size = UDim2.fromScale(1, 0.095)
	top.BackgroundColor3 = Color3.new(0, 0, 0)
	top.BorderSizePixel = 0
	top.ZIndex = 43
	top.Parent = root
	topBar = top

	local bottom = Instance.new("Frame")
	bottom.Name = "LetterboxBottom"
	bottom.AnchorPoint = Vector2.new(0, 1)
	bottom.Position = UDim2.fromScale(0, 1.10)
	bottom.Size = UDim2.fromScale(1, 0.095)
	bottom.BackgroundColor3 = Color3.new(0, 0, 0)
	bottom.BorderSizePixel = 0
	bottom.ZIndex = 43
	bottom.Parent = root
	bottomBar = bottom

	local loc = Instance.new("TextLabel")
	loc.Name = "LocationStamp"
	loc.AnchorPoint = Vector2.new(0, 0.5)
	loc.Position = UDim2.new(0, 28, 0.5, 0)
	loc.Size = UDim2.new(0.65, 0, 0, 28)
	loc.BackgroundTransparency = 1
	loc.Font = Theme.Font.Machine
	loc.TextSize = 15
	loc.TextXAlignment = Enum.TextXAlignment.Left
	loc.TextColor3 = Color3.fromRGB(224, 218, 202)
	loc.TextTransparency = 1
	loc.Text = ""
	loc.ZIndex = 44
	loc.Parent = bottom
	locationLbl = loc

	local skip = Instance.new("TextButton")
	skip.Name = "SkipCutsceneBtn"
	skip.AnchorPoint = Vector2.new(1, 0.5)
	skip.Position = UDim2.new(1, -24, 0.5, 0)
	skip.Size = UDim2.fromOffset(108, 30)
	skip.BackgroundColor3 = Color3.fromRGB(24, 24, 24)
	skip.BackgroundTransparency = 0.25
	skip.BorderSizePixel = 0
	skip.Font = Theme.Font.Printed
	skip.TextSize = 13
	skip.TextColor3 = Color3.fromRGB(228, 224, 214)
	skip.Text = i18n.Translate("excel.skip")
	skip.AutoButtonColor = true
	skip.ZIndex = 46
	skip.Parent = bottom
	Theme.Corner(skip, 3)
	Theme.Stroke(skip, Color3.fromRGB(140, 134, 120), 1, 0.45)
	skipBtn = skip
end

local function hideOverlayBars(instant: boolean)
	if not overlayRoot then
		return
	end
	if instant then
		if topBar then topBar.Position = UDim2.fromScale(0, -0.10) end
		if bottomBar then bottomBar.Position = UDim2.fromScale(0, 1.10) end
		if fadeCover then fadeCover.BackgroundTransparency = 1 end
		if locationLbl then locationLbl.TextTransparency = 1 end
		overlayRoot.Visible = false
		return
	end
	if topBar then
		TweenService:Create(topBar, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.fromScale(0, -0.10),
		}):Play()
	end
	if bottomBar then
		TweenService:Create(bottomBar, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.fromScale(0, 1.10),
		}):Play()
	end
	if locationLbl then
		TweenService:Create(locationLbl, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			TextTransparency = 1,
		}):Play()
	end
	local myToken = activeToken
	task.delay(0.30, function()
		if activeToken == myToken and overlayRoot then
			overlayRoot.Visible = false
		end
	end)
end

function ManagerOfficeCutscene.IsPlaying(): boolean
	return isPlaying
end

function ManagerOfficeCutscene.Stop(restoreDefaultLighting: boolean?)
	activeToken += 1
	isPlaying = false
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	if inputConn then
		inputConn:Disconnect()
		inputConn = nil
	end
	if skipConn then
		skipConn:Disconnect()
		skipConn = nil
	end
	hideOverlayBars(true)
	resetManagerMotors()
	restoreActorFade()

	if restoreDefaultLighting ~= false then
		ManagerOfficeCutscene.SetLightingMood("NightNoir")
		local cam = workspace.CurrentCamera
		if cam and savedCameraFov then
			cam.FieldOfView = savedCameraFov
		end
		savedCameraFov = nil
	end
end

-- Starts the 3D Manager Office dolly cutscene. Returns true if started, or false if the room/anchors are missing.
function ManagerOfficeCutscene.PlayIntro(opts: PlayOptions): boolean
	local camWide = findCameraPoint("Manager_Wide")
	local camOts = findCameraPoint("Manager_OTS")
	local camMon = findCameraPoint("Manager_Monitor")
	local camera = workspace.CurrentCamera
	if not camWide or not camOts or not camMon or not camera then
		return false
	end

	ManagerOfficeCutscene.Stop(false)
	activeToken += 1
	local myToken = activeToken
	isPlaying = true

	local isAllEliminated = (opts.Reason == "AllEliminated")
	local mood: "NightNoir" | "Dawn06" = if isAllEliminated then "NightNoir" else "Dawn06"
	ManagerOfficeCutscene.SetLightingMood(mood)
	sync3DMonitorHeader(opts.ClockText, isAllEliminated)
	collectManagerMotors()
	collectFadeTargets()
	applyActorFade(0)

	if savedCameraFov == nil then
		savedCameraFov = camera.FieldOfView
	end

	local wideCF = camWide.CFrame
	local otsCF = camOts.CFrame
	local monBaseCF = camMon.CFrame

	-- Resolve exact 3D Excel screen center so Panel 3 centers the monitor bezel squarely (~70-75% viewport)
	local design = getDesignRoot()
	local excelScreen = if design then design:FindFirstChild("ExcelScreenPart", true) else nil
	local monScreenPos = if excelScreen and excelScreen:IsA("BasePart")
		then excelScreen.Position
		else ((camMon:GetAttribute("LookTarget") :: Vector3?) or (monBaseCF.Position + monBaseCF.LookVector * 2.0))
	local otsLookPos = (camOts:GetAttribute("LookTarget") :: Vector3?) or monScreenPos

	-- Panel 3 final camera sits cleanly 2.85 studs straight in front of the monitor (manager + chair are 100% invisible!)
	local monCleanPos = Vector3.new(monScreenPos.X, monScreenPos.Y, monScreenPos.Z + 2.85)
	local monCleanCF = CFrame.lookAt(monCleanPos, monScreenPos)

	-- Panel 2 quadratic Bézier control point swings gently East (+X) past the manager's right shoulder/ear
	local arcCtrlPos = Vector3.new(otsCF.Position.X + 0.30, (otsCF.Position.Y + monCleanPos.Y) * 0.50, -43.95)

	local wideFov = tonumber(camWide:GetAttribute("FieldOfView")) or 56
	local otsFov = tonumber(camOts:GetAttribute("FieldOfView")) or 48
	local monCleanFov = 42

	ensureOverlay(opts.ParentGui)
	if overlayRoot then
		overlayRoot.Visible = true
	end
	if fadeCover then
		fadeCover.BackgroundTransparency = 0
		TweenService:Create(fadeCover, TweenInfo.new(FADE_IN_DUR, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		}):Play()
	end
	if topBar then
		topBar.Position = UDim2.fromScale(0, -0.10)
		TweenService:Create(topBar, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = UDim2.fromScale(0, 0),
		}):Play()
	end
	if bottomBar then
		bottomBar.Position = UDim2.fromScale(0, 1.10)
		TweenService:Create(bottomBar, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = UDim2.fromScale(0, 1),
		}):Play()
	end
	if locationLbl then
		locationLbl.Text = i18n.Translate("cutscene.manager_header", { time = opts.ClockText })
		locationLbl.TextTransparency = 1
		task.delay(0.35, function()
			if activeToken == myToken and locationLbl then
				TweenService:Create(locationLbl, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					TextTransparency = 0.12,
				}):Play()
			end
		end)
	end
	if skipBtn then
		skipBtn.Text = i18n.Translate("excel.skip")
		skipBtn.Visible = true
	end

	local finished = false
	local function finishCutscene(skipped: boolean)
		if finished or activeToken ~= myToken then
			return
		end
		finished = true
		isPlaying = false
		if inputConn then
			inputConn:Disconnect()
			inputConn = nil
		end
		if skipConn then
			skipConn:Disconnect()
			skipConn = nil
		end
		if skipBtn then
			skipBtn.Visible = false
		end
		-- Ensure manager + chair are 100% invisible and camera sits cleanly centered on Panel 3 monitor
		applyActorFade(1)
		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = monCleanCF
		camera.FieldOfView = monCleanFov
		if skipped then
			hideOverlayBars(true)
		end
		opts.OnComplete(skipped)
	end

	if skipBtn then
		skipConn = skipBtn.MouseButton1Click:Connect(function()
			finishCutscene(true)
		end)
	end
	inputConn = UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed or not isPlaying then
			return
		end
		if input.KeyCode == Enum.KeyCode.Space or input.KeyCode == Enum.KeyCode.Return then
			finishCutscene(true)
		end
	end)

	camera.CameraType = Enum.CameraType.Scriptable
	camera.CFrame = wideCF
	camera.FieldOfView = wideFov

	local atm = opts.AtmosphereController
	if atm and atm.SetLightMode then
		-- Clear any lingering RedLight/BlueLight/Blackout color grading before framing the Manager's Office
		pcall(function()
			atm:SetLightMode("Normal")
		end)
	end
	if atm and atm.PlaySfx then
		if isAllEliminated then
			atm:PlaySfx("SfxAmbientCreak", nil, 0.85, 2.2, 0.25)
		else
			atm:PlaySfx("SfxDoorChime", nil, 0.90, 2.0, 0.22)
		end
	end

	local startClock = os.clock()
	local nextKeyClick = 0.55
	local mouseClickPlayed = false
	local barsRetracted = false

	renderConn = RunService.RenderStepped:Connect(function()
		if activeToken ~= myToken then
			if renderConn then
				renderConn:Disconnect()
				renderConn = nil
			end
			return
		end
		local t = os.clock() - startClock

		-- While 2D Excel workbook is open after intro completes, keep camera squarely on clean centered 3D monitor
		if finished then
			local breathSway = CFrame.new(math.sin(t * 0.45) * 0.008, math.cos(t * 0.62) * 0.006, 0)
			applyActorFade(1)
			camera.CameraType = Enum.CameraType.Scriptable
			camera.CFrame = monCleanCF * breathSway
			camera.FieldOfView = monCleanFov
			return
		end

		local targetCF = wideCF
		local targetFov = wideFov
		local pauseTyping = false
		local fadeAlpha = 0

		if t < WIDE_HOLD_END then
			-- Phase 1A: Hold on Wide Establishing shot with subtle drift forward
			local a = smoothstep(t / WIDE_HOLD_END)
			targetCF = wideCF:Lerp(otsCF, a * 0.05)
			targetFov = wideFov
		elseif t < DOLLY_OTS_END then
			-- Phase 1B: Seamless dolly down the center aisle into Panel 1 (Over-The-Shoulder)
			local a = cubicInOut((t - WIDE_HOLD_END) / (DOLLY_OTS_END - WIDE_HOLD_END))
			targetCF = wideCF:Lerp(otsCF, 0.05 + 0.95 * a)
			targetFov = wideFov + (otsFov - wideFov) * a
		elseif t < OTS_HOLD_END then
			-- Panel 1 Hold: Over-The-Shoulder framing head on left, monitor on right, North hero wall behind
			local a = smoothstep((t - DOLLY_OTS_END) / (OTS_HOLD_END - DOLLY_OTS_END))
			local p = quadBezier(otsCF.Position, arcCtrlPos, monCleanPos, a * 0.06)
			local look = otsLookPos:Lerp(monScreenPos, a * 0.06)
			targetCF = CFrame.lookAt(p, look)
			targetFov = otsFov + (monCleanFov - otsFov) * (a * 0.06)
			pauseTyping = (t >= DOLLY_OTS_END + 0.50)
			if not mouseClickPlayed and t >= DOLLY_OTS_END + 0.68 then
				mouseClickPlayed = true
				if atm and atm.PlaySfx then
					atm:PlaySfx("SfxSwitchClick", nil, 1.18, 0.4, 0.35)
				end
			end
		elseif t < PUSH_MON_END then
			-- Panel 2 -> Panel 3: Curved Bézier arc past the manager's right shoulder as head glides off left edge,
			-- smoothly fading manager + chair to 100% invisible before centering cleanly square on the 3D monitor!
			local raw = (t - OTS_HOLD_END) / (PUSH_MON_END - OTS_HOLD_END)
			local a = cubicInOut(raw)
			local u = 0.06 + 0.94 * a
			local p = quadBezier(otsCF.Position, arcCtrlPos, monCleanPos, u)
			local look = otsLookPos:Lerp(monScreenPos, u)
			targetCF = CFrame.lookAt(p, look)
			targetFov = otsFov + (monCleanFov - otsFov) * u
			-- Smooth local fade 0 -> 1 right as camera brushes past shoulder/head (complete by raw = 0.58)
			fadeAlpha = smoothstep((raw - 0.16) / 0.42)
			pauseTyping = true
		elseif t < CLEAN_HOLD_END then
			-- Panel 3 Clean Beat (~0.32s): Unobstructed centered 3D monitor (manager 100% invisible), letterbox retracts
			targetCF = monCleanCF
			targetFov = monCleanFov
			fadeAlpha = 1
			pauseTyping = true
			if not barsRetracted then
				barsRetracted = true
				hideOverlayBars(false)
			end
		else
			finishCutscene(false)
			return
		end

		-- Soft typing key clicks as camera glides toward the manager's desk
		if not pauseTyping and t >= nextKeyClick and t < DOLLY_OTS_END + 0.48 then
			nextKeyClick = t + 0.16 + ((math.floor(t * 17) % 3) * 0.05)
			if atm and atm.PlaySfx then
				local proximityVol = 0.05 + 0.09 * math.clamp(t / DOLLY_OTS_END, 0, 1)
				local pitch = 1.65 + ((math.floor(t * 29) % 4) * 0.08)
				atm:PlaySfx("SfxDialogTick", nil, pitch, 0.2, proximityVol)
			end
		end

		-- Subtle organic handheld camera breathing (fades to zero as we center on the monitor!)
		local swayScale = 1 - smoothstep((t - OTS_HOLD_END) / 0.85)
		local camBreath = CFrame.new(
			math.sin(t * 1.35) * 0.020 * swayScale,
			math.cos(t * 1.75) * 0.014 * swayScale,
			0
		)

		applyActorFade(fadeAlpha)
		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = targetCF * camBreath
		camera.FieldOfView = targetFov
		if fadeAlpha < 0.99 then
			applyManagerIdlePose(t, pauseTyping)
		end
	end)

	return true
end

return ManagerOfficeCutscene
