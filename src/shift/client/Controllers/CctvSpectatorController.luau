--!strict
--[[
	Moon Mart — CCTV Terminal & Dead-Player CCTV Support Controller
	- Automatically pans each security camera smoothly back and forth (±28°, ~10s cycle with
	  brief endpoint dwell) and turns the physical camera head parts (the dome's lens ball) in sync.
	- The operator can aim the camera they are watching (2026-11-27): drag the mouse (either button), the
	  arrow keys, touch drag or the right stick pan/tilt it (±70° around its resting direction, 5-75° down),
	  the wheel zooms (FOV 30-80). The aim goes to the server (CctvControl "Aim" -> CctvAim.luau) and comes back
	  as the mount's AimYaw/AimPitch attributes, so everyone sees that dome's lens ball turn. Switching or leaving
	  hands it back to the auto-pan. Dead spectators aim only their own view.
	- The view orbits the camera's pivot (the dome's centre), so it matches the lens ball.
	- [A]/[D] camera switching and [E]/[Esc] exit, plus naked-eye vs CCTV discrepancy layers.
]]

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry

type CameraScanRecord = {
	Mount: Instance,
	BaseLensCF: CFrame,
	PivotPos: Vector3,
	HeadParts: { { Part: BasePart, OrigCF: CFrame } },
	PhaseOffset: number,
	BaseYaw: number, -- Roblox yaw of the resting view
	BasePitch: number, -- how far the resting view looks down (radians)
	Dist: number, -- pivot to lens
	BaseFrameInv: CFrame, -- undoes the resting aim (for turning the head parts)
	CurYaw: number, -- the aim shown right now: yaw offset from rest...
	CurPitch: number, -- ...and pitch down, eased towards the target
}

local CctvSpectatorController = {
	Name = "CctvSpectatorController",
}

local ROTATING_HEAD_NAMES: { [string]: boolean } = {
	Body = true,
	Lens = true,
	LensBody = true,
	LED = true,
}

local PAN_MAX_ANGLE = math.rad(28)
local SCAN_HALF_PERIOD = 5.0 -- ~10s full left-right-left security sweep

-- Operator aiming
local AIM_MAX_YAW = math.rad(70)
local AIM_MIN_PITCH = math.rad(5)
local AIM_MAX_PITCH = math.rad(75)
local AIM_KEY_SPEED = math.rad(60) -- per second, arrow keys / stick at full tilt
local AIM_MOUSE = 0.005 -- radians per pixel at FOV 70
local AIM_SEND_INTERVAL = 0.1
local FOV_DEFAULT, FOV_MIN, FOV_MAX = 70, 30, 80
local AIM_EASE = 8 -- how quickly other people's aims and the auto-pan are followed

local isViewingCctv = false
local isDeadSpectator = false
local enterRequested = false
local feedOffline = workspace:GetAttribute("StorePowerOut") == true
local atmosphereController: any = nil
local cameraMounts: { Instance } = {}
local scanRecords: { [Instance]: CameraScanRecord } = {}
local scanClock = 0
local currentCamIndex = 1
local originalTransparencies: { [BasePart]: number } = {}
local manualAim = false -- the local operator is aiming the current camera
local aimYaw = 0
local aimPitch = 0
local zoomFov = FOV_DEFAULT
local savedFov: number? = nil
local savedCameraCFrame: CFrame? = nil
local lastSwitchClock = 0
local restoreCamBound = false
local RESTORE_CAM_STEP_NAME = "MoonMartCctvRestoreCam"
local lastAimSent = 0
local sentYaw, sentPitch = math.huge, math.huge
local stickAim = Vector2.zero

local function cancelPendingCameraRestore()
	if restoreCamBound then
		restoreCamBound = false
		RunService:UnbindFromRenderStep(RESTORE_CAM_STEP_NAME)
	end
end

local function captureEntryCameraState(force: boolean)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	if force or savedCameraCFrame == nil then
		savedCameraCFrame = cam.CFrame
	end
	if force or savedFov == nil then
		savedFov = cam.FieldOfView
	end
end

local function restoreEntryCameraState()
	cancelPendingCameraRestore()
	local camera = workspace.CurrentCamera
	local targetCF = savedCameraCFrame
	local targetFov = savedFov
	savedCameraCFrame = nil
	savedFov = nil
	if not camera then
		return
	end
	if targetFov then
		camera.FieldOfView = targetFov
	end
	-- Set the saved CFrame BEFORE switching back to Custom so Roblox's CameraModule reads the exact facing vector
	if targetCF then
		camera.CFrame = targetCF
	end
	camera.CameraType = Enum.CameraType.Custom
	if targetCF then
		camera.CFrame = targetCF
		-- Reinforce once right before CameraModule steps on the next frame so mouse-exit delta cannot hijack facing
		restoreCamBound = true
		local framesLeft = 2
		RunService:BindToRenderStep(RESTORE_CAM_STEP_NAME, Enum.RenderPriority.Camera.Value - 1, function()
			framesLeft -= 1
			local curCam = workspace.CurrentCamera
			if isViewingCctv or not curCam then
				cancelPendingCameraRestore()
				return
			end
			curCam.CameraType = Enum.CameraType.Custom
			curCam.CFrame = targetCF
			if framesLeft <= 0 then
				cancelPendingCameraRestore()
			end
		end)
	end
end

local function syncCctvPromptSuppression()
	local lp = Players.LocalPlayer
	if lp then
		lp:SetAttribute("InCctv", isViewingCctv)
	end
	local inMenu = lp ~= nil and lp:GetAttribute("InTitleMenu") == true
	ProximityPromptService.Enabled = (not isViewingCctv) and (not inMenu)
end

-- Trapezoidal security-camera sweep: holds briefly (~1.2s) at left/right extremes before panning back
local function computePanAngle(t: number): number
	local u = (t % (SCAN_HALF_PERIOD * 2)) / SCAN_HALF_PERIOD -- 0..2
	local tri = if u <= 1 then u else (2 - u) -- 0..1..0
	local dwellEdge = 0.14
	local sweep = math.clamp((tri - dwellEdge) / (1 - dwellEdge * 2), 0, 1)
	local smooth = sweep * sweep * (3 - 2 * sweep)
	return (smooth * 2 - 1) * PAN_MAX_ANGLE
end

local function buildScanRecord(mount: Instance, index: number): CameraScanRecord
	local lens = mount:FindFirstChild(Constants.Attachments.LensAnchor, true)
	local motor = mount:FindFirstChild("Motor", true)
	local baseLensCF = if lens and lens:IsA("Attachment")
		then lens.WorldCFrame
		elseif mount:IsA("BasePart") then mount.CFrame
		else CFrame.new(20, 12, 35)
	local pivotPos = if motor and motor:IsA("BasePart")
		then motor.Position
		elseif mount:IsA("BasePart") then mount.Position
		else baseLensCF.Position

	local headParts: { { Part: BasePart, OrigCF: CFrame } } = {}
	for _, desc in ipairs(mount:GetDescendants()) do
		if desc:IsA("BasePart") and ROTATING_HEAD_NAMES[desc.Name] then
			table.insert(headParts, {
				Part = desc,
				OrigCF = desc.CFrame,
			})
		end
	end

	local look = baseLensCF.LookVector
	local baseYaw = math.atan2(-look.X, -look.Z)
	local basePitch = math.asin(math.clamp(-look.Y, -1, 1))
	local baseFrame = CFrame.new(pivotPos) * CFrame.Angles(0, baseYaw, 0) * CFrame.Angles(-basePitch, 0, 0)
	return {
		Mount = mount,
		BaseLensCF = baseLensCF,
		PivotPos = pivotPos,
		HeadParts = headParts,
		PhaseOffset = (index - 1) * 1.7,
		BaseYaw = baseYaw,
		BasePitch = basePitch,
		Dist = (baseLensCF.Position - pivotPos).Magnitude,
		BaseFrameInv = baseFrame:Inverse(),
		CurYaw = 0,
		CurPitch = basePitch,
	}
end

-- The aim's frame at the pivot: yaw offset from rest, then looking `pitch` down.
local function aimFrame(rec: CameraScanRecord, yawOff: number, pitch: number): CFrame
	return CFrame.new(rec.PivotPos) * CFrame.Angles(0, rec.BaseYaw + yawOff, 0) * CFrame.Angles(-pitch, 0, 0)
end

local function viewCFrame(rec: CameraScanRecord): CFrame
	return aimFrame(rec, rec.CurYaw, rec.CurPitch) * CFrame.new(0, 0, -rec.Dist)
end

local function refreshCameraMounts()
	cameraMounts = CollectionService:GetTagged(Constants.Tags.CctvMount)
	table.sort(cameraMounts, function(a: Instance, b: Instance)
		local idA = tostring(a:GetAttribute(Constants.Attributes.CameraId) or a.Name)
		local idB = tostring(b:GetAttribute(Constants.Attributes.CameraId) or b.Name)
		return idA < idB
	end)

	local activeSet: { [Instance]: boolean } = {}
	for idx, mount in ipairs(cameraMounts) do
		activeSet[mount] = true
		local rec = scanRecords[mount]
		if rec then
			rec.PhaseOffset = (idx - 1) * 1.7
		else
			scanRecords[mount] = buildScanRecord(mount, idx)
		end
	end
	for inst in pairs(scanRecords) do
		if not activeSet[inst] then
			scanRecords[inst] = nil
		end
	end
end

local function applyCctvPartVisibility(inst: Instance, cctvActive: boolean)
	if not inst:IsA("BasePart") then return end
	-- "CctvOnly": seen on the feeds and nowhere else (the CCTV lens phantom, docs/14 §4). Kept apart from
	-- IsHiddenInNakedEye, whose parts the glasses pass makes fully transparent.
	if inst:GetAttribute("CctvOnly") == true then
		inst.LocalTransparencyModifier = if cctvActive then 0 else 1
		return
	end
	local hiddenNaked = inst:GetAttribute(Constants.Attributes.IsHiddenInNakedEye) == true
	local hiddenCctv = inst:GetAttribute(Constants.Attributes.IsHiddenInCctv) == true
	if hiddenNaked or hiddenCctv then
		if originalTransparencies[inst] == nil then
			originalTransparencies[inst] = inst.LocalTransparencyModifier
		end
		if hiddenNaked then
			inst.LocalTransparencyModifier = if cctvActive then 0 else 1
		elseif hiddenCctv then
			inst.LocalTransparencyModifier = if cctvActive then 1 else 0
		end
	end
end

local function applyCctvDiscrepancyVisibility(cctvActive: boolean)
	for _, inst in ipairs(workspace:GetDescendants()) do
		applyCctvPartVisibility(inst, cctvActive)
	end
end

-- Where a camera should be aimed this frame: the local operator's aim, someone else's (mount attributes), or
-- the auto-pan sweep. The third result is true for the local operator's aim (shown without easing).
local function targetAim(rec: CameraScanRecord, isMine: boolean): (number, number, boolean)
	if isMine and manualAim then
		return aimYaw, aimPitch, true
	end
	local ay = rec.Mount:GetAttribute("AimYaw")
	local ap = rec.Mount:GetAttribute("AimPitch")
	if type(ay) == "number" and type(ap) == "number" then
		return math.rad(ay), math.rad(ap), false
	end
	return computePanAngle(scanClock + rec.PhaseOffset), rec.BasePitch, false
end

local function snapCameraToCurrentMount()
	local camera = workspace.CurrentCamera
	local mount = cameraMounts[currentCamIndex]
	if not camera or not mount then
		return
	end

	camera.CameraType = Enum.CameraType.Scriptable
	local rec = scanRecords[mount]
	if rec then
		local y, p = targetAim(rec, true)
		rec.CurYaw, rec.CurPitch = y, p
		camera.CFrame = viewCFrame(rec)
	else
		local lens = mount:FindFirstChild(Constants.Attachments.LensAnchor, true)
		if lens and lens:IsA("Attachment") then
			camera.CFrame = lens.WorldCFrame
		elseif mount:IsA("BasePart") then
			camera.CFrame = mount.CFrame
		end
	end
end

function CctvSpectatorController:Init(registry: ServiceRegistry)
	atmosphereController = registry.AtmosphereAudioController
end

function CctvSpectatorController:Start()
	refreshCameraMounts()
	applyCctvDiscrepancyVisibility(false)
	-- Encounter actors can arrive after Start or while a player is already watching a feed.
	workspace.DescendantAdded:Connect(function(inst)
		applyCctvPartVisibility(inst, isViewingCctv and not feedOffline)
	end)
	workspace.DescendantRemoving:Connect(function(inst)
		if inst:IsA("BasePart") then originalTransparencies[inst] = nil end
	end)

	local function setFeedPower(out: boolean)
		if out == feedOffline and not out then
			return
		end
		feedOffline = out
		if out then
			enterRequested = false
			if isDeadSpectator then
				isViewingCctv = true
				lastSwitchClock = os.clock()
				syncCctvPromptSuppression()
				applyCctvDiscrepancyVisibility(false)
				if atmosphereController then
					atmosphereController:SetCctvStaticActive(false)
				end
			elseif isViewingCctv then
				self:ExitCctvIfAlive()
			else
				savedCameraCFrame = nil
				savedFov = nil
			end
		elseif isDeadSpectator then
			self:EnterLiveCctvTerminal()
		end
	end
	workspace:GetAttributeChangedSignal("StorePowerOut"):Connect(function()
		setFeedPower(workspace:GetAttribute("StorePowerOut") == true)
	end)
	Remotes.GetEvent("Shift", "CctvControl").OnClientEvent:Connect(function(data)
		if data.Action == "Power" then
			setFeedPower(data.Out == true)
		elseif data.Action == "Offline" then
			setFeedPower(true)
		elseif data.Action == "Enter" and enterRequested and not feedOffline then
			enterRequested = false
			cancelPendingCameraRestore()
			captureEntryCameraState(false)
			isViewingCctv = true
			lastSwitchClock = os.clock()
			manualAim = false
			zoomFov = FOV_DEFAULT
			syncCctvPromptSuppression()
			applyCctvDiscrepancyVisibility(true)
			snapCameraToCurrentMount()
			if atmosphereController then
				atmosphereController:SetCctvStaticActive(true)
				atmosphereController:PlaySfx("SfxSwitchClick", nil, 1.25, 0.25)
				atmosphereController:PlaySfx("SfxCctvSwitchBurst", nil, 1.0, 0.30)
			end
		end
	end)

	CollectionService:GetInstanceAddedSignal(Constants.Tags.CctvMount):Connect(refreshCameraMounts)
	CollectionService:GetInstanceRemovedSignal(Constants.Tags.CctvMount):Connect(refreshCameraMounts)

	-- docs/24 G: a jammed feed hisses loud; the clear one (the ghost's) goes back to the normal low hiss
	local wasJammed = false
	RunService.Heartbeat:Connect(function()
		local jammed = self:IsFeedJammed()
		if jammed ~= wasJammed then
			wasJammed = jammed
			if atmosphereController and atmosphereController.SetCctvJammed then
				atmosphereController:SetCctvJammed(jammed)
			end
		end
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		-- docs/24 F: WaitingForPlayers starts every new session (restart, continue, menu start), so a dead
		-- spectator never carries the CCTV view into the next shift
		if state.Phase == "TitleMenu" or state.Phase == "IntroOrTutorial" or state.Phase == "WaitingForPlayers" then
			self:ResetForNewShift()
		end
	end)

	-- The arrow keys aim while a feed is up; sink them so the default controls don't also walk the character.
	-- (The aim reads them with IsKeyDown, which still sees them.)
	ContextActionService:BindActionAtPriority("MoonMartCctvAimKeys", function()
		return if isViewingCctv then Enum.ContextActionResult.Sink else Enum.ContextActionResult.Pass
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Left, Enum.KeyCode.Right)

	-- Operator aiming: drag (either mouse button), wheel zoom, touch drag, right stick
	UserInputService.InputChanged:Connect(function(input: InputObject, processed: boolean)
		if not isViewingCctv or feedOffline then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
				or UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
			then
				local k = AIM_MOUSE * (zoomFov / FOV_DEFAULT)
				self:NudgeAim(-input.Delta.X * k, input.Delta.Y * k)
			end
		elseif input.UserInputType == Enum.UserInputType.MouseWheel then
			if not processed then
				zoomFov = math.clamp(zoomFov - input.Position.Z * 5, FOV_MIN, FOV_MAX)
			end
		elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
			local v = Vector2.new(input.Position.X, -input.Position.Y)
			stickAim = if v.Magnitude > 0.15 then v else Vector2.zero
		end
	end)
	UserInputService.TouchMoved:Connect(function(touch: InputObject, processed: boolean)
		if not isViewingCctv or feedOffline or processed then
			return
		end
		local k = AIM_MOUSE * 1.4 * (zoomFov / FOV_DEFAULT)
		self:NudgeAim(-touch.Delta.X * k, touch.Delta.Y * k)
	end)
	UserInputService.TouchPinch:Connect(function(_, scale: number, _, state: Enum.UserInputState, processed: boolean)
		if not isViewingCctv or feedOffline or processed or state ~= Enum.UserInputState.Change then
			return
		end
		zoomFov = math.clamp(zoomFov / math.max(scale, 0.01) ^ 0.05, FOV_MIN, FOV_MAX)
	end)

	RunService.RenderStepped:Connect(function(dt: number)
		if feedOffline then
			return
		end
		scanClock += dt
		local currentMount = if isViewingCctv then cameraMounts[currentCamIndex] else nil

		-- the operator's arrow keys / right stick
		if isViewingCctv and currentMount then
			local kx = (if UserInputService:IsKeyDown(Enum.KeyCode.Left) then 1 else 0)
				- (if UserInputService:IsKeyDown(Enum.KeyCode.Right) then 1 else 0)
				- stickAim.X
			local ky = (if UserInputService:IsKeyDown(Enum.KeyCode.Down) then 1 else 0)
				- (if UserInputService:IsKeyDown(Enum.KeyCode.Up) then 1 else 0)
				+ stickAim.Y
			if math.abs(kx) > 0.05 or math.abs(ky) > 0.05 then
				self:NudgeAim(kx * AIM_KEY_SPEED * dt, ky * AIM_KEY_SPEED * dt)
			end
		end

		-- Turn every camera's head parts (the dome's lens ball) to where that camera is aimed
		local ease = math.clamp(dt * AIM_EASE, 0, 1)
		for mount, rec in pairs(scanRecords) do
			if rec.Mount and rec.Mount.Parent then
				local ty, tp, direct = targetAim(rec, mount == currentMount)
				if direct then
					rec.CurYaw, rec.CurPitch = ty, tp
				else
					rec.CurYaw += (ty - rec.CurYaw) * ease
					rec.CurPitch += (tp - rec.CurPitch) * ease
				end
				local turn = aimFrame(rec, rec.CurYaw, rec.CurPitch) * rec.BaseFrameInv
				for _, entry in ipairs(rec.HeadParts) do
					if entry.Part and entry.Part.Parent then
						entry.Part.CFrame = turn * entry.OrigCF
					end
				end
			end
		end

		-- Enforce the Scriptable view (and zoom) while monitoring the CCTV terminal
		if isViewingCctv then
			local rec = if currentMount then scanRecords[currentMount] else nil
			local camera = workspace.CurrentCamera
			if camera and rec then
				camera.CameraType = Enum.CameraType.Scriptable
				camera.CFrame = viewCFrame(rec)
				camera.FieldOfView = zoomFov
			end
			-- tell the server where the living operator is aiming (everyone sees the dome turn)
			if manualAim and not isDeadSpectator then
				local now = os.clock()
				local dy, dp = math.deg(aimYaw), math.deg(aimPitch)
				if now - lastAimSent >= AIM_SEND_INTERVAL
					and (math.abs(dy - sentYaw) > 0.4 or math.abs(dp - sentPitch) > 0.4)
				then
					lastAimSent = now
					sentYaw, sentPitch = dy, dp
					Remotes.GetEvent("Shift", "CctvControl"):FireServer("Aim", currentCamIndex, dy, dp)
				end
			end
		end
	end)
end

function CctvSpectatorController:ResetForNewShift()
	cancelPendingCameraRestore()
	isDeadSpectator = false
	enterRequested = false
	manualAim = false
	zoomFov = FOV_DEFAULT
	savedCameraCFrame = nil
	if isViewingCctv then
		isViewingCctv = false
		local cam = workspace.CurrentCamera
		if cam and savedFov then
			cam.FieldOfView = savedFov
		end
		savedFov = nil
		syncCctvPromptSuppression()
		applyCctvDiscrepancyVisibility(false)
		if atmosphereController then
			atmosphereController:SetCctvStaticActive(false)
		end
		local camera = workspace.CurrentCamera
		if camera then
			camera.CameraType = Enum.CameraType.Custom
		end
	else
		savedFov = nil
	end
end

function CctvSpectatorController:EnterLiveCctvTerminal()
	refreshCameraMounts()
	if #cameraMounts == 0 then
		warn("[CctvSpectatorController] No CctvMount instances found in Workspace.")
		return
	end
	if not isViewingCctv and not isDeadSpectator then
		cancelPendingCameraRestore()
		captureEntryCameraState(true)
	end
	enterRequested = true
	Remotes.GetEvent("Shift", "CctvControl"):FireServer("Enter", currentCamIndex)
end

function CctvSpectatorController:EnterDeadSpectatorMode()
	isDeadSpectator = true
	if feedOffline then
		isViewingCctv = true
		syncCctvPromptSuppression()
		return
	end
	self:EnterLiveCctvTerminal()
end

-- The operator moves the aim (radians: + yaw = left, + pitch = further down). The first nudge takes the camera off
-- its auto-pan from wherever it was pointing; a camera someone else is aiming can only be watched.
function CctvSpectatorController:NudgeAim(dYaw: number, dPitch: number)
	if not isViewingCctv or feedOffline then
		return
	end
	local mount = cameraMounts[currentCamIndex]
	local rec = if mount then scanRecords[mount] else nil
	if not mount or not rec then
		return
	end
	if not manualAim then
		local by = mount:GetAttribute("AimBy")
		local lp = Players.LocalPlayer
		if by ~= nil and lp ~= nil and by ~= lp.UserId and not isDeadSpectator then
			return
		end
		manualAim = true
		aimYaw, aimPitch = rec.CurYaw, rec.CurPitch
	end
	aimYaw = math.clamp(aimYaw + dYaw, -AIM_MAX_YAW, AIM_MAX_YAW)
	aimPitch = math.clamp(aimPitch + dPitch, AIM_MIN_PITCH, AIM_MAX_PITCH)
end

-- Back to the auto-pan and the normal zoom (the server releases the aim on Switch/Exit)
local function releaseAim()
	manualAim = false
	zoomFov = FOV_DEFAULT
	sentYaw, sentPitch = math.huge, math.huge
	stickAim = Vector2.zero
end

function CctvSpectatorController:CycleCamera(delta: number)
	if feedOffline or not isViewingCctv or #cameraMounts == 0 then
		return
	end
	releaseAim()
	currentCamIndex = ((currentCamIndex - 1 + delta) % #cameraMounts) + 1
	lastSwitchClock = os.clock()
	snapCameraToCurrentMount()
	if atmosphereController then
		atmosphereController:PlaySfx("SfxSwitchClick", nil, 1.35, 0.25)
		atmosphereController:PlaySfx("SfxCctvSwitchBurst", nil, 1.05, 0.30)
	end
	Remotes.GetEvent("Shift", "CctvControl"):FireServer("Switch", currentCamIndex)
end

function CctvSpectatorController:ExitCctvIfAlive()
	if isDeadSpectator or not isViewingCctv then
		return
	end
	isViewingCctv = false
	releaseAim()
	syncCctvPromptSuppression()
	applyCctvDiscrepancyVisibility(false)
	if atmosphereController then
		atmosphereController:SetCctvStaticActive(false)
		atmosphereController:PlaySfx("SfxSwitchClick", nil, 0.90, 0.25)
	end
	restoreEntryCameraState()
	Remotes.GetEvent("Shift", "CctvControl"):FireServer("Exit")
end

function CctvSpectatorController:GetLastSwitchClock(): number
	return lastSwitchClock
end

function CctvSpectatorController:IsViewingCctv(): boolean
	return isViewingCctv
end

function CctvSpectatorController:IsFeedOffline(): boolean
	return feedOffline
end

-- docs/24 G: while the lens ghost stands in front of one camera (LensPhantom sets workspace LensPhantomCam to that
-- camera's index, numbered as here), every other feed is jammed: pure static, no picture. Dead spectators too.
function CctvSpectatorController:IsFeedJammed(): boolean
	if not isViewingCctv or feedOffline then
		return false
	end
	local ghostCam = workspace:GetAttribute("LensPhantomCam")
	return type(ghostCam) == "number" and ghostCam >= 1 and ghostCam ~= currentCamIndex
end

function CctvSpectatorController:IsDeadSpectator(): boolean
	return isDeadSpectator
end

-- Read-only getters for the CCTV monitor overlay (InteractableUIController)
function CctvSpectatorController:GetCurrentCameraIndex(): number
	return currentCamIndex
end

function CctvSpectatorController:GetCurrentCameraLabelKey(): string?
	local mount = cameraMounts[currentCamIndex]
	if not mount then
		return nil
	end
	local key = mount:GetAttribute(Constants.Attributes.CameraLabelKey)
	if type(key) == "string" and key ~= "" then
		return key
	end
	return nil
end

function CctvSpectatorController:GetCurrentCameraId(): string?
	local mount = cameraMounts[currentCamIndex]
	if not mount then
		return nil
	end
	return tostring(mount:GetAttribute(Constants.Attributes.CameraId) or mount.Name)
end

return CctvSpectatorController
