--!strict
--[[
	Moon Mart — R6 First-Person Camera, Look-At Raycast, Camera Facing Report & Stamina/Crouch Controller
	Enforces First-Person Lock during active gameplay while cleanly unlocking camera & cursor
	during TitleMenu, Cutscene/Jumpscare, DialogueZoom, and Dead CCTV Spectate modes.
]]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local StoreNavigationGraph = require(Shared.Config.StoreNavigationGraph)
local Remotes = require(Shared.Network.Remotes)
local SettingsPanel = require(Shared.UI.SettingsPanel)
local Theme = require(Shared.UI.Theme)
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry
type StrikeSnapshot = Types.StrikeSnapshot

local CameraAndMovementController = {
	Name = "CameraAndMovementController",
}

local localPlayer = Players.LocalPlayer
local atmosphereController: any = nil
local cctvController: any = nil
local rulebookController: any = nil
local freeTimeShopController: any = nil

local isAlive = true
local isMenuLocked = true
local isCutsceneLocked = false
local isSprinting = false
local isCrouching = false
local isDialogueLocked = false
local dialogueTargetModel: Model? = nil
local counterFocusLane: number? = nil
local counterFocusMode: ("Scan" | "Change")? = nil
local handoffHold = false -- docs/22 E: the dialogue lock is waiting for the next step of the same sale
local hiddenLocalParts: { { Inst: BasePart | Decal } } = {}
local currentLightMode = "Normal"
local activeCamTween: Tween? = nil
local activeFovTween: Tween? = nil
local stamina = 100
local currentStrikes = 0
local lookReportCooldown = 0
local facingReportCooldown = 0
local choreBusyUntil = 0
local crouchBlend = 0
local walkBobPhase = 0
local lastStepIndex = 0
local lastFootstepAt = 0
local tremorTimer = 0
local strikeShakeTimer = 0
local strikeShakeDuration = 0.45
local strikeShakeAmp = 0
local strikeFovBleedTimer = 0
local fovPulseClock = 0
local ventCrawlStart = 0
local ventCrawlDuration = 0
local currentEyeLiftY = 0.65
local isFreeMouse = false
local savedMouseIconEnabled: boolean? = nil
local wasShopModalOpen = false
local savedShopMouseIconEnabled: boolean? = nil
local freeMouseGui: ScreenGui? = nil
local freeMouseModal: TextButton? = nil
local crosshairGui: ScreenGui? = nil
local crosshairDot: Frame? = nil
local crosshairAimTween: Tween? = nil
local isCrosshairAimed = false
local activePrompts: { [ProximityPrompt]: boolean } = {}
local activePromptCount = 0
local initSettings = SettingsPanel.GetState()
local isCameraBobEnabled = initSettings.CameraBob
local isCrosshairEnabled = initSettings.CrosshairEnabled
local settingsBaseFov = math.clamp(tonumber(initSettings.Fov) or 70, 65, 95)
local invertYEnabled = initSettings.InvertY == true
local prevInvertCamPitch: number? = nil
local lastInvertFlatDir: Vector3? = nil

local INVERT_Y_BIND_NAME = "MoonMartInvertYPitch"
local INVERT_Y_MAX_PITCH = math.rad(78)

local BASE_WALK_SPEED = 12
local SPRINT_WALK_SPEED = 18
local CROUCH_WALK_SPEED = 7
local CHORE_WALK_SPEED = 4

local function computeEyeLiftY(char: Model?): number
	if not char then
		return 0.55
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local head = char:FindFirstChild("Head") :: BasePart?
	if not hum or not root or not head then
		return 0.55
	end
	local hipOffset = if hum.RigType == Enum.HumanoidRigType.R15
		then hum.HipHeight + root.Size.Y * 0.5
		else 3.0
	local standingHeadAboveFloor = (head.Position.Y - root.Position.Y) + hipOffset
	-- Lift player first-person eye level slightly above standard counter props (~5.20 studs above floor)
	return math.clamp(5.20 - standingHeadAboveFloor, 0.45, 2.35)
end

local function canUseFreeMouse(): boolean
	return isAlive
		and not isMenuLocked
		and not isCutsceneLocked
		and not isDialogueLocked
		and not (cctvController and cctvController:IsViewingCctv())
		and localPlayer:GetAttribute("HidingInSpot") ~= true
end

local function applyFreeMouseState(enabled: boolean)
	local nextState = enabled and canUseFreeMouse()
	local changed = isFreeMouse ~= nextState
	isFreeMouse = nextState
	if freeMouseModal then
		freeMouseModal.Visible = nextState
	end
	if freeMouseGui then
		freeMouseGui.Enabled = nextState
	end
	if nextState then
		if changed then
			savedMouseIconEnabled = UserInputService.MouseIconEnabled
		end
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
	elseif changed then
		if savedMouseIconEnabled ~= nil then
			UserInputService.MouseIconEnabled = savedMouseIconEnabled
			savedMouseIconEnabled = nil
		end
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	end
end

local function buildFreeMouseOverlay()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartFreeMouseGui"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 14
	gui.Enabled = false
	gui.Parent = pg
	freeMouseGui = gui

	-- Invisible Modal button frees the mouse smoothly during LockFirstPerson without leaving 1P camera
	local modal = Instance.new("TextButton")
	modal.Name = "FreeMouseModal"
	modal.Size = UDim2.fromOffset(1, 1)
	modal.BackgroundTransparency = 1
	modal.Text = ""
	modal.AutoButtonColor = false
	modal.Modal = true
	modal.Visible = false
	modal.Parent = gui
	freeMouseModal = modal
end

local function refreshCrosshairAimState()
	local count = 0
	for prompt in pairs(activePrompts) do
		if prompt.Parent ~= nil and prompt.Enabled then
			count += 1
		else
			activePrompts[prompt] = nil
		end
	end
	activePromptCount = count
	local aimed = activePromptCount > 0
	if aimed ~= isCrosshairAimed then
		isCrosshairAimed = aimed
		if crosshairDot then
			if crosshairAimTween then
				crosshairAimTween:Cancel()
				crosshairAimTween = nil
			end
			local targetSize = if aimed then UDim2.fromOffset(9, 9) else UDim2.fromOffset(6, 6)
			local targetCol = if aimed then Theme.Color.SignAmber else Theme.Color.Cream
			local tw = TweenService:Create(
				crosshairDot,
				TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{
					Size = targetSize,
					BackgroundColor3 = targetCol,
				}
			)
			crosshairAimTween = tw
			tw:Play()
		end
	end
end

local function isFreeTimeShopOpen(): boolean
	if freeTimeShopController and freeTimeShopController.IsOpen and freeTimeShopController:IsOpen() == true then
		return true
	end
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if pg then
		local ftGui = pg:FindFirstChild("MoonMartFreeTimeShopGui")
		if ftGui and ftGui:IsA("ScreenGui") and ftGui.Enabled == true then
			return true
		end
	end
	return false
end

local function isCrosshairAllowed(): boolean
	if not isCrosshairEnabled then
		return false
	end
	if
		not isAlive
		or isMenuLocked
		or isCutsceneLocked
		or isDialogueLocked
		or isFreeMouse
		or isFreeTimeShopOpen()
		or (cctvController and cctvController:IsViewingCctv())
		or localPlayer:GetAttribute("HidingInSpot") == true
	then
		return false
	end
	if rulebookController and rulebookController.IsRulebookOpen and rulebookController:IsRulebookOpen() then
		return false
	end
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if pg then
		local rbGui = pg:FindFirstChild("MoonMartRulebookGui")
		if rbGui and rbGui:IsA("ScreenGui") and rbGui.Enabled == true then
			return false
		end
		local hudGui = pg:FindFirstChild("MoonMartHUD")
		if hudGui then
			local rbModal = hudGui:FindFirstChild("RulebookModal")
			if rbModal and rbModal:IsA("GuiObject") and rbModal.Visible == true then
				return false
			end
			local qpWheel = hudGui:FindFirstChild("QuickPingWheel")
			if qpWheel and qpWheel:IsA("GuiObject") and qpWheel.Visible == true then
				return false
			end
		end
		local ckGui = pg:FindFirstChild("CounterCheckoutGui")
		if ckGui and ckGui:IsA("ScreenGui") and ckGui.Enabled == true then
			return false
		end
		local radioGui = pg:FindFirstChild("MoonMartStoreRadioGui")
		if radioGui and radioGui:IsA("ScreenGui") then
			local radioCard = radioGui:FindFirstChild("RadioCard")
			if radioCard and radioCard:IsA("GuiObject") and radioCard.Visible == true then
				return false
			end
		end
		local layoutEditorGui = pg:FindFirstChild("MoonMartHudLayoutEditorGui")
		if layoutEditorGui and layoutEditorGui:IsA("ScreenGui") and layoutEditorGui.Enabled == true then
			return false
		end
	end
	return true
end

local function buildCrosshairOverlay()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartCrosshairGui")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartCrosshairGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 3
	gui.Enabled = false
	gui.Parent = pg
	crosshairGui = gui

	local dot = Instance.new("Frame")
	dot.Name = "CrosshairDot"
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.Size = UDim2.fromOffset(6, 6)
	dot.BackgroundColor3 = Theme.Color.Cream
	dot.BackgroundTransparency = 0
	dot.BorderSizePixel = 0
	dot.ZIndex = 2
	dot.Parent = gui
	Theme.Round(dot)
	Theme.Stroke(dot, Theme.Color.Ballpoint, 1.5, 0)
	crosshairDot = dot

	refreshCrosshairAimState()
end

local function applyFirstPersonLock(enabled: boolean)
	if enabled then
		localPlayer.CameraMode = Enum.CameraMode.LockFirstPerson
	else
		applyFreeMouseState(false)
		localPlayer.CameraMode = Enum.CameraMode.Classic
		if localPlayer:GetAttribute("HidingInSpot") ~= true then
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			if not isCutsceneLocked then
				UserInputService.MouseIconEnabled = true
			end
		end
	end
end

local function lockJumpAndClimbDisabled(hum: Humanoid)
	hum.JumpHeight = 0
	hum.JumpPower = 0
	if hum:GetStateEnabled(Enum.HumanoidStateType.Jumping) then
		hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	end
	if hum:GetStateEnabled(Enum.HumanoidStateType.Climbing) then
		hum:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
	end
end

local function updateHumanoidSpeed()
	local char = localPlayer.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not hum then
		return
	end
	lockJumpAndClimbDisabled(hum)
	if isDialogueLocked or isMenuLocked or isCutsceneLocked or not isAlive then
		hum.WalkSpeed = 0
		hum.CameraOffset = Vector3.zero
		return
	end
	local carryWeight = tonumber(localPlayer:GetAttribute("CarryWeight")) or 0
	-- docs/14 §5: dragging the body bag (BodyBagGhost) is slow and rules out sprinting
	local draggingBodyBag = localPlayer:GetAttribute("CarryingBodyBag") == true
	local weightMult = if carryWeight >= 2 or draggingBodyBag then Constants.BodyBagWalkSpeedMultiplier
		elseif carryWeight >= 1 then 0.8
		else 1.0
	local boostMult = if localPlayer:GetAttribute("SpeedBoostActive") == true then 1.32 else 1.0

	local targetSpeed = BASE_WALK_SPEED
	if os.clock() < choreBusyUntil then
		targetSpeed = CHORE_WALK_SPEED
	elseif isCrouching then
		targetSpeed = CROUCH_WALK_SPEED
	elseif isSprinting and stamina > 0 and not draggingBodyBag then
		targetSpeed = SPRINT_WALK_SPEED
	end
	hum.WalkSpeed = targetSpeed * weightMult * boostMult
end

local hookedCharModel: Model? = nil

local function attachRunningSilencer(root: Instance)
	local function muteIfRunning(child: Instance)
		if (child.Name == "Running" or child.Name == "Landing" or child.Name == "Jumping" or child.Name == "Climbing")
			and (child:IsA("Sound") or child:IsA("AudioPlayer"))
		then
			local snd = child :: any
			snd.Volume = 0
			if child:IsA("Sound") then
				child:Stop()
				child:GetPropertyChangedSignal("Volume"):Connect(function()
					if child.Volume ~= 0 then
						child.Volume = 0
					end
				end)
				child:GetPropertyChangedSignal("Playing"):Connect(function()
					if child.Playing then
						child.Volume = 0
						child:Stop()
					end
				end)
			end
		end
	end
	for _, ch in ipairs(root:GetChildren()) do
		muteIfRunning(ch)
	end
	root.ChildAdded:Connect(muteIfRunning)
end

local function silenceDefaultCharacterSounds(char: Model?)
	if not char or hookedCharModel == char then
		return
	end
	hookedCharModel = char
	local root = char:FindFirstChild("HumanoidRootPart")
	if root then
		attachRunningSilencer(root)
	else
		char.ChildAdded:Connect(function(ch: Instance)
			if ch.Name == "HumanoidRootPart" then
				attachRunningSilencer(ch)
			end
		end)
	end
end

function CameraAndMovementController:Init(registry: ServiceRegistry)
	atmosphereController = registry.AtmosphereAudioController
	cctvController = registry.CctvSpectatorController
	rulebookController = registry.RulebookUIController
	freeTimeShopController = registry.FreeTimeShopController
end

function CameraAndMovementController:SetMenuLock(locked: boolean)
	isMenuLocked = locked
	if locked then
		isSprinting = false
		isCrouching = false
		prevInvertCamPitch = nil
		applyFirstPersonLock(false)
	else
		if isAlive and not isCutsceneLocked and not isDialogueLocked and not (cctvController and cctvController:IsViewingCctv()) then
			local cam = workspace.CurrentCamera
			if cam then
				cam.CameraType = Enum.CameraType.Custom
				cam.FieldOfView = settingsBaseFov
			end
			applyFirstPersonLock(true)
		end
	end
	updateHumanoidSpeed()
end

local function computeDialogueCameraCFrame(targetPart: BasePart, bowDown: boolean): CFrame
	local facePos = targetPart.CFrame.Position
	if bowDown then
		local camPos = facePos + targetPart.CFrame.LookVector * 2.7 + Vector3.new(0, -0.25, 0)
		local flatDir = Vector3.new(facePos.X - camPos.X, 0, facePos.Z - camPos.Z)
		if flatDir.Magnitude < 0.01 then
			flatDir = -targetPart.CFrame.LookVector
		end
		flatDir = Vector3.new(flatDir.X, 0, flatDir.Z).Unit
		local yaw = math.atan2(-flatDir.X, -flatDir.Z)
		return CFrame.new(camPos) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(math.rad(-45), 0, 0)
	end
	local camPos = facePos + targetPart.CFrame.LookVector * 2.7 + Vector3.new(0, -0.12, 0)
	local lookAtPos = facePos + Vector3.new(0, -0.45, 0)
	return CFrame.lookAt(camPos, lookAtPos)
end

local function setLocalCharacterHiddenForCounter(hidden: boolean)
	for _, rec in ipairs(hiddenLocalParts) do
		if rec.Inst and rec.Inst.Parent then
			(rec.Inst :: any).LocalTransparencyModifier = 0
		end
	end
	table.clear(hiddenLocalParts)
	if not hidden then
		return
	end
	local char = localPlayer.Character
	if not char then
		return
	end
	for _, desc in ipairs(char:GetDescendants()) do
		if desc:IsA("BasePart") or desc:IsA("Decal") then
			table.insert(hiddenLocalParts, { Inst = desc })
			;(desc :: any).LocalTransparencyModifier = 1
		end
	end
end

local function computeCounterCameraCFrame(laneIdx: number, focusMode: "Scan" | "Change", bowDown: boolean): (CFrame, number)
	local laneDef = StoreNavigationGraph.CashierLanes[laneIdx] or StoreNavigationGraph.CashierLanes[1]
	local posName = if laneIdx == 2 then "POS_Dual_Right" else "POS_Dual_Left"
	local st = workspace:FindFirstChild("MoonMartGreybox")
	local props = st and st:FindFirstChild("InteriorProps")
	local station = props and props:FindFirstChild("CashierCounter_Station")
	local posModel = station and station:FindFirstChild(posName)
	local posX = if posModel and posModel:IsA("Model")
		then posModel:GetPivot().Position.X
		elseif laneIdx == 2 then 17.55
		else 11.75
	local dropX = laneDef.DropPos.X

	local camPos: Vector3
	local lookTarget: Vector3
	local fov: number
	if focusMode == "Change" then
		camPos = Vector3.new(posX + 0.08, 6.10, 41.15)
		lookTarget = Vector3.new(posX + 0.06, 4.18, 37.80)
		fov = 52
	else
		local midX = (posX + dropX) * 0.5 + 0.15
		camPos = Vector3.new(midX, 5.95, 41.35)
		lookTarget = Vector3.new(midX, 4.18, 37.35)
		fov = 58
	end
	if bowDown then
		-- Blue Light safety pitch (~46 deg downward over counter deck so player looks down safely)
		local flatDir = Vector3.new(lookTarget.X - camPos.X, 0, lookTarget.Z - camPos.Z)
		if flatDir.Magnitude < 0.01 then
			flatDir = Vector3.new(0, 0, -1)
		end
		flatDir = flatDir.Unit
		local yaw = math.atan2(-flatDir.X, -flatDir.Z)
		return CFrame.new(camPos + Vector3.new(0, 0.25, 0)) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(math.rad(-46), 0, 0), fov
	end
	return CFrame.lookAt(camPos, lookTarget), fov
end

local function refreshLockedDialogueCamera()
	if not isDialogueLocked then
		return
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	if counterFocusLane and counterFocusMode then
		if activeCamTween then
			activeCamTween:Cancel()
			activeCamTween = nil
		end
		local targetCF, fov = computeCounterCameraCFrame(counterFocusLane, counterFocusMode, currentLightMode == "Blue")
		local camTween = TweenService:Create(camera, TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			CFrame = targetCF,
			FieldOfView = fov,
		})
		activeCamTween = camTween
		camTween:Play()
		return
	end
	if not dialogueTargetModel or not dialogueTargetModel.Parent then
		return
	end
	local headInst = dialogueTargetModel:FindFirstChild("Head")
	local targetPart: BasePart? = if headInst and headInst:IsA("BasePart")
		then headInst
		else dialogueTargetModel.PrimaryPart
	if not targetPart then
		return
	end
	if activeCamTween then
		activeCamTween:Cancel()
		activeCamTween = nil
	end
	local targetCF = computeDialogueCameraCFrame(targetPart, currentLightMode == "Blue")
	local camTween = TweenService:Create(camera, TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		CFrame = targetCF,
	})
	activeCamTween = camTween
	camTween:Play()
end

function CameraAndMovementController:SetCutsceneLock(locked: boolean)
	isCutsceneLocked = locked
	if locked then
		isSprinting = false
		prevInvertCamPitch = nil
		applyFirstPersonLock(false)
	else
		if isAlive and not isMenuLocked and not isDialogueLocked and not (cctvController and cctvController:IsViewingCctv()) then
			local cam = workspace.CurrentCamera
			if cam then
				cam.CameraType = Enum.CameraType.Custom
				cam.FieldOfView = settingsBaseFov
			end
			applyFirstPersonLock(true)
		end
	end
	updateHumanoidSpeed()
end

function CameraAndMovementController:IsFreeMouse(): boolean
	return isFreeMouse
end

function CameraAndMovementController:SetFreeMouse(enabled: boolean)
	applyFreeMouseState(enabled)
end

function CameraAndMovementController:ToggleFreeMouse(): boolean
	if not canUseFreeMouse() then
		applyFreeMouseState(false)
		return false
	end
	applyFreeMouseState(not isFreeMouse)
	return isFreeMouse
end

function CameraAndMovementController:Start()
	task.spawn(buildFreeMouseOverlay)
	task.spawn(buildCrosshairOverlay)
	task.spawn(function()
		local successes = 0
		for _ = 1, 30 do
			local ok = pcall(StarterGui.SetCore, StarterGui, "ResetButtonCallback", false)
			if ok then
				successes += 1
				if successes >= 2 then
					break
				end
			end
			task.wait(0.5)
		end
	end)

	local function applySettingsState(s: SettingsPanel.SettingsState)
		UserInputService.MouseDeltaSensitivity = s.Sensitivity
		isCameraBobEnabled = s.CameraBob
		isCrosshairEnabled = s.CrosshairEnabled
		settingsBaseFov = math.clamp(tonumber(s.Fov) or 70, 65, 95)
		local nextInvertY = s.InvertY == true
		if nextInvertY ~= invertYEnabled then
			invertYEnabled = nextInvertY
			prevInvertCamPitch = nil
		end
		if crosshairGui then
			crosshairGui.Enabled = isCrosshairAllowed()
		end
	end
	applySettingsState(SettingsPanel.GetState())
	SettingsPanel.OnChanged(applySettingsState)

	local function isActiveFirstPersonForInvertY(cam: Camera?): boolean
		if not invertYEnabled or not cam or cam.CameraType ~= Enum.CameraType.Custom then
			return false
		end
		if not isAlive or isMenuLocked or isCutsceneLocked or isDialogueLocked then
			return false
		end
		if cctvController and cctvController:IsViewingCctv() then
			return false
		end
		if localPlayer:GetAttribute("HidingInSpot") == true then
			return false
		end
		if isFreeTimeShopOpen() then
			return false
		end
		local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
		if pg then
			local editorGui = pg:FindFirstChild("MoonMartHudLayoutEditorGui")
			if editorGui and editorGui:IsA("ScreenGui") and editorGui.Enabled == true then
				return false
			end
		end
		return true
	end

	RunService:UnbindFromRenderStep(INVERT_Y_BIND_NAME)
	RunService:BindToRenderStep(INVERT_Y_BIND_NAME, Enum.RenderPriority.Camera.Value + 1, function()
		local cam = workspace.CurrentCamera
		if not isActiveFirstPersonForInvertY(cam) or not cam then
			prevInvertCamPitch = nil
			return
		end
		local cf = cam.CFrame
		local look = cf.LookVector
		local currPitch = math.asin(math.clamp(look.Y, -0.9999, 0.9999))
		local flat = Vector3.new(look.X, 0, look.Z)
		local flatDir: Vector3
		if flat.Magnitude >= 1e-4 then
			flatDir = flat.Unit
			lastInvertFlatDir = flatDir
		else
			flatDir = lastInvertFlatDir or Vector3.new(0, 0, -1)
		end

		local prevPitch = prevInvertCamPitch
		if prevPitch == nil then
			prevInvertCamPitch = currPitch
			return
		end

		local deltaPitch = currPitch - prevPitch
		if math.abs(deltaPitch) > 1e-6 then
			local nextPitch = math.clamp(prevPitch - deltaPitch, -INVERT_Y_MAX_PITCH, INVERT_Y_MAX_PITCH)
			local newLook = flatDir * math.cos(nextPitch) + Vector3.new(0, math.sin(nextPitch), 0)
			local focusPos = cam.Focus.Position
			local dist = (focusPos - cf.Position).Magnitude
			if dist < 0.01 then
				cam.CFrame = CFrame.lookAt(cf.Position, cf.Position + newLook)
			else
				cam.CFrame = CFrame.lookAt(focusPos - newLook * dist, focusPos)
			end
			prevInvertCamPitch = nextPitch
		else
			prevInvertCamPitch = currPitch
		end
	end)

	ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt)
		activePrompts[prompt] = true
		refreshCrosshairAimState()
	end)
	ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
		activePrompts[prompt] = nil
		refreshCrosshairAimState()
	end)

	applyFirstPersonLock(not isMenuLocked)

	local function isRadioModalOpen(): boolean
		local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
		local radioGui = if pg then pg:FindFirstChild("MoonMartStoreRadioGui") else nil
		local radioCard = if radioGui and radioGui:IsA("ScreenGui") then radioGui:FindFirstChild("RadioCard") else nil
		return radioCard ~= nil and radioCard:IsA("GuiObject") and radioCard.Visible == true
	end

	localPlayer:GetAttributeChangedSignal("HidingInSpot"):Connect(function()
		if localPlayer:GetAttribute("HidingInSpot") == true and isFreeMouse then
			applyFreeMouseState(false)
		end
	end)

	RunService.RenderStepped:Connect(function()
		local shopOpen = isFreeTimeShopOpen()
		local radioOpen = isRadioModalOpen()
		local modalOpen = shopOpen or radioOpen
		if modalOpen then
			if not wasShopModalOpen then
				wasShopModalOpen = true
				savedShopMouseIconEnabled = UserInputService.MouseIconEnabled
			end
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			UserInputService.MouseIconEnabled = true
		elseif wasShopModalOpen then
			wasShopModalOpen = false
			if not isFreeMouse then
				if savedShopMouseIconEnabled ~= nil then
					UserInputService.MouseIconEnabled = savedShopMouseIconEnabled
				end
				if canUseFreeMouse() then
					UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
				end
			end
			savedShopMouseIconEnabled = nil
		end
		if isFreeMouse then
			if not canUseFreeMouse() then
				applyFreeMouseState(false)
			else
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
				UserInputService.MouseIconEnabled = true
				if freeMouseModal and not freeMouseModal.Visible then
					freeMouseModal.Visible = true
				end
			end
		elseif localPlayer:GetAttribute("HidingInSpot") ~= true then
			if isMenuLocked or isDialogueLocked or not isAlive then
				-- Keep cursor free on TitleMenu, dialogues, and post-death/end screens even if user's Roblox app uses CameraToggle
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
				if not (cctvController and cctvController:IsViewingCctv()) then
					UserInputService.MouseIconEnabled = true
				elseif isMenuLocked or isDialogueLocked then
					UserInputService.MouseIconEnabled = true
				end
			elseif isCutsceneLocked then
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			end
		end
		if crosshairGui then
			local allow = isCrosshairAllowed()
			if crosshairGui.Enabled ~= allow then
				crosshairGui.Enabled = allow
			end
			if allow and activePromptCount > 0 then
				refreshCrosshairAimState()
			end
		end
	end)

	localPlayer:GetAttributeChangedSignal("CarryWeight"):Connect(function()
		updateHumanoidSpeed()
	end)
	localPlayer:GetAttributeChangedSignal("CarryingBodyBag"):Connect(function()
		updateHumanoidSpeed()
	end)
	localPlayer:GetAttributeChangedSignal("SpeedBoostActive"):Connect(function()
		updateHumanoidSpeed()
	end)

	Remotes.GetEvent("Shift", "ActionAnim").OnClientEvent:Connect(function(payload: unknown)
		if type(payload) ~= "table" then
			return
		end
		local data = payload :: { [string]: any }
		if data.AnimId == "VentCrawl" then
			ventCrawlStart = os.clock()
			ventCrawlDuration = math.max(0.2, tonumber(data.Duration) or 0.95)
		end
	end)

	if localPlayer.Character then
		task.defer(function()
			currentEyeLiftY = computeEyeLiftY(localPlayer.Character)
			updateHumanoidSpeed()
			silenceDefaultCharacterSounds(localPlayer.Character)
		end)
	end

	localPlayer.CharacterAdded:Connect(function(newChar: Model)
		isSprinting = false
		isCrouching = false
		prevInvertCamPitch = nil
		task.defer(function()
			local hum = newChar:WaitForChild("Humanoid", 5)
			if hum and hum:IsA("Humanoid") then
				lockJumpAndClimbDisabled(hum)
			end
			task.wait(0.15)
			currentEyeLiftY = computeEyeLiftY(newChar)
			updateHumanoidSpeed()
			silenceDefaultCharacterSounds(newChar)
		end)
	end)

	-- The server re-sends the current phase every in-game hour (to sync the clock). Only reset on a real
	-- phase transition, otherwise each hour revives a dead player's camera and wipes strike feedback.
	local lastPhase: string? = nil
	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		local phase = tostring(state.Phase or "")
		if phase == lastPhase then
			return
		end
		lastPhase = phase
		if phase == "TitleMenu" or phase == "WaitingForPlayers" then
			if phase == "TitleMenu" then
				currentStrikes = 0
				strikeShakeTimer = 0
				strikeFovBleedTimer = 0
				fovPulseClock = 0
				isAlive = true
				stamina = 100
				isSprinting = false
				isCrouching = false
				currentLightMode = "Normal"
				if atmosphereController then
					atmosphereController:ApplyStrikeIntensity(0)
				end
			end
			isDialogueLocked = false
			isCutsceneLocked = false
			self:SetMenuLock(true)
		elseif phase == "PreShift" or phase == "IntroOrTutorial" or phase == "ActiveShift" then
			currentStrikes = 0
			strikeShakeTimer = 0
			strikeFovBleedTimer = 0
			fovPulseClock = 0
			isAlive = true
			stamina = 100
			isDialogueLocked = false
			isCutsceneLocked = false
			currentLightMode = "Normal"
			if atmosphereController then
				atmosphereController:ApplyStrikeIntensity(0)
			end
			self:SetMenuLock(false)
		elseif phase == "ShiftEnded" then
			strikeShakeTimer = 0
			strikeFovBleedTimer = 0
			isSprinting = false
			isCrouching = false
			prevInvertCamPitch = nil
			applyFirstPersonLock(false)
			updateHumanoidSpeed()
		end
	end)

	Remotes.GetEvent("Shift", "HudSync").OnClientEvent:Connect(function(hud: { [string]: any })
		local nextMode = tostring(hud.LightMode or "Normal")
		if nextMode ~= currentLightMode then
			currentLightMode = nextMode
			refreshLockedDialogueCamera()
		end
	end)

	Remotes.GetEvent("Shift", "DirectorEventSync").OnClientEvent:Connect(function(ev: { [string]: any })
		if ev.EventId == "BlueLightAnomaly" then
			local nextMode = if ev.IsActive then "Blue" else "Normal"
			if nextMode ~= currentLightMode then
				currentLightMode = nextMode
				refreshLockedDialogueCamera()
			end
		end
	end)

	Remotes.GetEvent("Shift", "StrikeUpdated").OnClientEvent:Connect(function(snap: StrikeSnapshot)
		if snap.UserId ~= localPlayer.UserId then
			return
		end
		local prevStrikes = currentStrikes
		currentStrikes = snap.Strikes
		if currentStrikes > prevStrikes and currentStrikes < Constants.MaxStrikes then
			strikeShakeDuration = if currentStrikes >= 2 then 0.55 else 0.38
			strikeShakeTimer = strikeShakeDuration
			strikeShakeAmp = if currentStrikes >= 2 then 0.38 else 0.22
			strikeFovBleedTimer = 7.0
			fovPulseClock = 0.08
		end
		-- Third strike is committed on the server. Movement remains available during the stare.
		isAlive = snap.IsAlive or snap.AwaitingBite == true

		if atmosphereController then
			atmosphereController:ApplyStrikeIntensity(currentStrikes)
		end

		if snap.IsCctvSpectator and cctvController then
			isCutsceneLocked = false
			applyFirstPersonLock(false)
			cctvController:EnterDeadSpectatorMode()
		end
		updateHumanoidSpeed()
	end)

	RunService.RenderStepped:Connect(function(dt: number)
		if not isAlive or isMenuLocked or isCutsceneLocked then
			return
		end

		if localPlayer:GetAttribute("SpeedBoostActive") == true then
			stamina = 100
		elseif isSprinting and not isCrouching then
			stamina = math.max(0, stamina - dt * 22)
			if stamina <= 0 then
				isSprinting = false
				updateHumanoidSpeed()
			end
		else
			stamina = math.min(100, stamina + dt * 14)
		end

		if choreBusyUntil > 0 and os.clock() >= choreBusyUntil then
			choreBusyUntil = 0
			updateHumanoidSpeed()
		end

		local cam = workspace.CurrentCamera
		local char = localPlayer.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if hum and not isDialogueLocked and not (cctvController and cctvController:IsViewingCctv()) then
			local targetCrouch = if isCrouching then 1 else 0
			crouchBlend = crouchBlend + (targetCrouch - crouchBlend) * math.min(1, dt * 9)

			local horizVel = if root then Vector3.new(root.AssemblyLinearVelocity.X, 0, root.AssemblyLinearVelocity.Z).Magnitude else 0
			local speedRatio = math.clamp(horizVel / BASE_WALK_SPEED, 0, 1.65)
			local isChoreSlow = os.clock() < choreBusyUntil
			local isSprintNow = isSprinting and stamina > 0 and not isCrouching and not isChoreSlow
			if horizVel > 0.85 then
				-- Realistic grounded gait cadence (radians/sec; one step every pi radians):
				-- Crouch ~0.66s (4.76 rad/s), Chore ~0.76s (4.15 rad/s), Walk ~0.52s (6.05 rad/s), Sprint ~0.34s (9.20 rad/s)
				local baseCadence: number
				local refSpeed: number
				if isChoreSlow then
					baseCadence = 4.15
					refSpeed = CHORE_WALK_SPEED
				elseif isCrouching then
					baseCadence = 4.76
					refSpeed = CROUCH_WALK_SPEED
				elseif isSprintNow then
					baseCadence = 9.20
					refSpeed = SPRINT_WALK_SPEED
				else
					baseCadence = 6.05
					refSpeed = BASE_WALK_SPEED
				end
				local velScale = math.clamp(horizVel / math.max(1, refSpeed), 0.45, 1.35)
				walkBobPhase += dt * (baseCadence * velScale)

				-- Trigger footsteps at the bottom trough of math.abs(math.sin(walkBobPhase)) * -amp (pi/2, 3*pi/2, ...)
				local stepIndex = math.floor((walkBobPhase + math.pi * 0.5) / math.pi)
				if stepIndex ~= lastStepIndex then
					lastStepIndex = stepIndex
					local now = os.clock()
					local minGap = if isSprintNow then 0.22 else 0.30
					if hum.FloorMaterial ~= Enum.Material.Air and (now - lastFootstepAt) >= minGap and atmosphereController and atmosphereController.PlayFootstep then
						lastFootstepAt = now
						local stepMode: "Walk" | "Sprint" | "Crouch" = if isCrouching
							then "Crouch"
							elseif isSprintNow then "Sprint"
							else "Walk"
						-- Detect exact floor surface underfoot (also catches thin non-collidable mats like CashierBlueMat/DoorEntryMat)
						local surfaceMat = hum.FloorMaterial
						if root and char then
							local rp = RaycastParams.new()
							rp.FilterType = Enum.RaycastFilterType.Exclude
							rp.FilterDescendantsInstances = { char }
							local hit = workspace:Raycast(root.Position, Vector3.new(0, -6.5, 0), rp)
							if hit and hit.Material ~= Enum.Material.Air then
								surfaceMat = hit.Material
							end
						end
						atmosphereController:PlayFootstep(stepMode, surfaceMat, stepIndex)
					end
				end
			else
				lastStepIndex = math.floor((walkBobPhase + math.pi * 0.5) / math.pi)
			end
			local bobAmpY = if isCrouching then 0.055 elseif isSprintNow then 0.112 else 0.085
			local bobAmpX = if isCrouching then 0.036 elseif isSprintNow then 0.072 else 0.055
			local bobScale = if isCameraBobEnabled then math.min(1, speedRatio) else 0
			local bobY = math.abs(math.sin(walkBobPhase)) * -bobAmpY * bobScale
			local bobX = math.cos(walkBobPhase * 0.5) * bobAmpX * bobScale

			-- Subtle dread tremor on Strike 2 + crisp damped impact recoil on Strike 1-2
			local tremorX = 0
			local tremorY = 0
			if currentStrikes == 2 then
				tremorTimer += dt * 38
				tremorX = math.sin(tremorTimer * 1.7) * 0.024
				tremorY = math.cos(tremorTimer * 2.3) * 0.022
			end
			local recoilX = 0
			local recoilY = 0
			if strikeShakeTimer > 0 then
				strikeShakeTimer = math.max(0, strikeShakeTimer - dt)
				local decay = (strikeShakeTimer / math.max(0.01, strikeShakeDuration)) ^ 2
				local t = os.clock()
				recoilX = math.sin(t * 54) * strikeShakeAmp * decay
				recoilY = math.cos(t * 67) * strikeShakeAmp * 0.8 * decay
			end
			local ventOffsetX, ventOffsetY = 0, 0
			if ventCrawlDuration > 0 then
				local vElapsed = os.clock() - ventCrawlStart
				if vElapsed >= 0 and vElapsed < ventCrawlDuration then
					local vt = vElapsed / ventCrawlDuration
					ventOffsetY = -1.85 * math.sin(vt * math.pi)
					ventOffsetX = math.sin(vt * math.pi * 4) * 0.14
				else
					ventCrawlDuration = 0
				end
			end
			hum.CameraOffset = Vector3.new(bobX + tremorX + recoilX + ventOffsetX, currentEyeLiftY + (-1.45 * crouchBlend) + bobY + tremorY + recoilY + ventOffsetY, 0)

			if strikeFovBleedTimer > 0 then
				strikeFovBleedTimer = math.max(0, strikeFovBleedTimer - dt)
			end
			local bleedFovOffset = 0
			if currentStrikes >= 1 and currentStrikes < Constants.MaxStrikes then
				local freshFrac = math.clamp(strikeFovBleedTimer / 7.0, 0, 1)
				local hz = if currentStrikes >= 2 then (1.45 + 0.80 * freshFrac) else (0.92 + 0.63 * freshFrac)
				fovPulseClock = (fovPulseClock + dt * hz) % 1
				local lub = math.exp(-((fovPulseClock - 0.14) / 0.055) ^ 2)
				local dub = 0.58 * math.exp(-((fovPulseClock - 0.30) / 0.068) ^ 2)
				local pulse = math.clamp(lub + dub, 0, 1)
				if currentStrikes == 1 then
					bleedFovOffset = -1.2 * freshFrac * pulse
				else
					bleedFovOffset = -(1.1 + 1.1 * freshFrac) * pulse
				end
			end

			if cam and cam.CameraType == Enum.CameraType.Custom and not activeFovTween then
				local targetFov = (if isCrouching then (settingsBaseFov - 5) elseif (isSprinting and stamina > 0 and speedRatio > 0.4) then (settingsBaseFov + 5) else settingsBaseFov) + bleedFovOffset
				cam.FieldOfView = cam.FieldOfView + (targetFov - cam.FieldOfView) * math.min(1, dt * 8)
			end
		end

		lookReportCooldown += dt
		if lookReportCooldown >= 0.12 then
			local stepDt = lookReportCooldown
			lookReportCooldown = 0
			self:CheckLookAtTarget(stepDt)
		end

		facingReportCooldown += dt
		if facingReportCooldown >= 0.15 then
			facingReportCooldown = 0
			local camera = workspace.CurrentCamera
			if camera and not isDialogueLocked and not (cctvController and cctvController:IsViewingCctv()) then
				Remotes.GetEvent("Shift", "CameraFacingReport"):FireServer(camera.CFrame.LookVector)
			end
		end
	end)
end

function CameraAndMovementController:CheckLookAtTarget(dtSlice: number)
	if isDialogueLocked and currentLightMode == "Blue" then
		return
	end
	if cctvController and cctvController:IsViewingCctv() then
		return
	end

	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	if localPlayer.Character then
		rayParams.FilterDescendantsInstances = { localPlayer.Character }
	end

	local origin = camera.CFrame.Position
	local direction = camera.CFrame.LookVector * Constants.LookAtMaxDistance
	local result = workspace:Raycast(origin, direction, rayParams)
	if not result or not result.Instance then
		return
	end

	local model = result.Instance:FindFirstAncestorOfClass("Model")
	if model and model:GetAttribute(Constants.Attributes.NpcId) ~= nil then
		local lookTarget = model:FindFirstChild(Constants.Attachments.LookTarget, true)
		if lookTarget and lookTarget:IsA("Attachment") then
			local toTarget = (lookTarget.WorldPosition - origin).Unit
			if camera.CFrame.LookVector:Dot(toTarget) >= Constants.LookAtDotThreshold then
				Remotes.GetEvent("Shift", "LookAtReport"):FireServer(model, dtSlice)
			end
		end
	end
end

-- docs/22 E: within one sale the camera goes straight from the checkout view, or from the last line of dialogue, to
-- the next step instead of returning to the player first. HoldForHandoff keeps the lock open for that hand-off; the
-- caller still releases it (StopDialogueZoom) if no next step comes.
function CameraAndMovementController:HoldForHandoff()
	handoffHold = isDialogueLocked
end

function CameraAndMovementController:StartDialogueZoom(targetModel: Model?)
	if isMenuLocked or isCutsceneLocked then
		return
	end
	local handingOff = isDialogueLocked and (handoffHold or counterFocusLane ~= nil)
	if isDialogueLocked and not handingOff then
		return
	end
	local camera = workspace.CurrentCamera
	if not camera or not targetModel then
		return
	end

	local headInst = targetModel:FindFirstChild("Head")
	local targetPart: BasePart? = if headInst and headInst:IsA("BasePart")
		then headInst
		else targetModel.PrimaryPart
	if not targetPart then
		return
	end

	handoffHold = false
	if handingOff and counterFocusLane ~= nil then
		counterFocusLane = nil
		counterFocusMode = nil
		setLocalCharacterHiddenForCounter(false)
	end
	isDialogueLocked = true
	isSprinting = false
	prevInvertCamPitch = nil
	dialogueTargetModel = targetModel
	updateHumanoidSpeed()
	applyFirstPersonLock(false)

	if activeCamTween then
		activeCamTween:Cancel()
		activeCamTween = nil
	end
	if activeFovTween then
		activeFovTween:Cancel()
		activeFovTween = nil
	end

	local targetCF = computeDialogueCameraCFrame(targetPart, currentLightMode == "Blue")

	camera.CameraType = Enum.CameraType.Scriptable
	local camTween = TweenService:Create(camera, TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		CFrame = targetCF,
	})
	local fovTween = TweenService:Create(camera, TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		FieldOfView = 48,
	})
	activeCamTween = camTween
	activeFovTween = fovTween
	camTween:Play()
	fovTween:Play()
end

function CameraAndMovementController:StartPhoneDialogueZoom(phoneModel: Model?)
	if isDialogueLocked or isMenuLocked or isCutsceneLocked then
		return
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end

	local phonePos = if phoneModel
		then (if phoneModel.PrimaryPart then phoneModel.PrimaryPart.Position else phoneModel:GetPivot().Position)
		else Vector3.new(25.54, 3.35, 45.73)
	local camPos = Vector3.new(23.1, 4.15, 44.8)
	local targetCF = CFrame.lookAt(camPos, phonePos)

	isDialogueLocked = true
	isSprinting = false
	prevInvertCamPitch = nil
	dialogueTargetModel = phoneModel
	updateHumanoidSpeed()
	applyFirstPersonLock(false)

	if activeCamTween then
		activeCamTween:Cancel()
		activeCamTween = nil
	end
	if activeFovTween then
		activeFovTween:Cancel()
		activeFovTween = nil
	end

	camera.CameraType = Enum.CameraType.Scriptable
	local camTween = TweenService:Create(camera, TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		CFrame = targetCF,
	})
	local fovTween = TweenService:Create(camera, TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		FieldOfView = 46,
	})
	activeCamTween = camTween
	activeFovTween = fovTween
	camTween:Play()
	fovTween:Play()
end

function CameraAndMovementController:StartCounterCheckoutZoom(laneIdx: number, focusMode: "Scan" | "Change")
	if isMenuLocked or isCutsceneLocked then
		return
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	handoffHold = false
	counterFocusLane = laneIdx
	counterFocusMode = focusMode
	dialogueTargetModel = nil
	isDialogueLocked = true
	isSprinting = false
	prevInvertCamPitch = nil
	updateHumanoidSpeed()
	applyFirstPersonLock(false)
	setLocalCharacterHiddenForCounter(true)
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true

	if activeCamTween then
		activeCamTween:Cancel()
		activeCamTween = nil
	end
	if activeFovTween then
		activeFovTween:Cancel()
		activeFovTween = nil
	end

	local targetCF, fov = computeCounterCameraCFrame(laneIdx, focusMode, currentLightMode == "Blue")
	camera.CameraType = Enum.CameraType.Scriptable
	local camTween = TweenService:Create(camera, TweenInfo.new(0.30, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		CFrame = targetCF,
	})
	local fovTween = TweenService:Create(camera, TweenInfo.new(0.30, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
		FieldOfView = fov,
	})
	activeCamTween = camTween
	activeFovTween = fovTween
	camTween:Play()
	fovTween:Play()
end

function CameraAndMovementController:StopCounterCheckoutZoom()
	if counterFocusLane ~= nil or isDialogueLocked then
		self:StopDialogueZoom()
	end
end

function CameraAndMovementController:StopDialogueZoom()
	handoffHold = false
	if not isDialogueLocked then
		return
	end
	isDialogueLocked = false
	dialogueTargetModel = nil
	counterFocusLane = nil
	counterFocusMode = nil
	setLocalCharacterHiddenForCounter(false)

	if activeCamTween then
		activeCamTween:Cancel()
		activeCamTween = nil
	end
	if activeFovTween then
		activeFovTween:Cancel()
		activeFovTween = nil
	end

	local camera = workspace.CurrentCamera
	if camera then
		local fovTween = TweenService:Create(camera, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			FieldOfView = settingsBaseFov,
		})
		activeFovTween = fovTween
		fovTween.Completed:Connect(function()
			if activeFovTween == fovTween then
				activeFovTween = nil
			end
		end)
		fovTween:Play()

		if not isMenuLocked and not isCutsceneLocked and not (cctvController and cctvController:IsViewingCctv()) then
			camera.CameraType = Enum.CameraType.Custom
		end
	end

	if isAlive and not isMenuLocked and not isCutsceneLocked and not (cctvController and cctvController:IsViewingCctv()) then
		applyFirstPersonLock(true)
	end
	updateHumanoidSpeed()
end

function CameraAndMovementController:IsInDialogue(): boolean
	return isDialogueLocked
end

function CameraAndMovementController:SetSprinting(active: boolean)
	isSprinting = active and stamina > 5
	updateHumanoidSpeed()
end

function CameraAndMovementController:IsSprinting(): boolean
	return isSprinting
end

function CameraAndMovementController:SetCrouching(active: boolean)
	isCrouching = active == true
	updateHumanoidSpeed()
end

function CameraAndMovementController:IsCrouching(): boolean
	return isCrouching
end

function CameraAndMovementController:ToggleCrouch()
	isCrouching = not isCrouching
	updateHumanoidSpeed()
end

function CameraAndMovementController:RefillStamina()
	stamina = 100
end

function CameraAndMovementController:GetStamina(): number
	return stamina
end

function CameraAndMovementController:SetChoreBusy(busy: boolean, duration: number?)
	if busy then
		choreBusyUntil = os.clock() + (duration or 1.4)
	else
		choreBusyUntil = 0
	end
	updateHumanoidSpeed()
end

return CameraAndMovementController
