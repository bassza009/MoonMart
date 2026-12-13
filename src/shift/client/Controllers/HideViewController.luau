--!strict
--[[
	Moon Mart — Hiding view (docs/12 B, package 2)
	Every client animates hide spots from the server's HideSpotAnim event: a locker door swings open and shut around
	its hinge. The hider's own camera walks up to the locker, steps in and turns to face out, then looks out through
	the vent slats with a little room to turn the head. Under the counter it crouches and slides in under the top.
	Leaving reverses it; being yanked out (the Shift Haunter, the red-light counter rule) just drops the view.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Theme = require(Shared.UI.Theme)
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry

local HideViewController = {
	Name = "HideViewController",
}

local localPlayer = Players.LocalPlayer
local cutsceneController: any = nil
local atmosphereController: any = nil

local HIDING_ATTR = "HidingInSpot"
local DOOR_OPEN_ANGLE = math.rad(105)
local STAND_EYE_ABOVE_FLOOR = 5.20 -- matches CameraAndMovementController's eye lift
-- Inside a locker the eye sits level with the middle of the door's three vent slits (82% up the door) just behind
-- the door, so you peek out through the real slits; no screen overlay (the user asked for this 2026-11-26). The
-- slits were cut through the doors in Studio (GeometryService, attribute VentSlitsCut20261126).
local LOCKER_VENT_HEIGHT = 0.82
local LOCKER_EYE_BEHIND_DOOR = 0.22
-- How far the head can turn while hidden (radians): {yaw, pitch down, pitch up}
local LOOK_LIMITS = {
	Locker = { math.rad(25), math.rad(-8), math.rad(8) },
	UnderCounter = { math.rad(55), math.rad(-8), math.rad(18) },
}
local MOUSE_SENSITIVITY = 0.0035
local TOUCH_SENSITIVITY = 0.006
local PAD_SPEED = 1.8

-- ---------------------------------------------------------------- door animation (every client)
type DoorState = { Original: CFrame, Value: NumberValue, Tween: Tween?, Hinge: Vector3, Sign: number }
local doors: { [BasePart]: DoorState } = {}

-- The hinge is the door's vertical edge; the sign is the swing that brings the door out toward `outside`
local function computeHinge(door: BasePart, orig: CFrame, outside: Vector3): (Vector3, number)
	type Axis = { Dir: Vector3, Len: number }
	local axes: { Axis } = {
		{ Dir = orig.RightVector, Len = door.Size.X },
		{ Dir = orig.UpVector, Len = door.Size.Y },
		{ Dir = orig.LookVector, Len = door.Size.Z },
	}
	table.sort(axes, function(a: Axis, b: Axis)
		return a.Len < b.Len
	end)
	-- Thinnest axis is the door's normal; of the other two the more horizontal one is its width
	local a2, a3 = axes[2], axes[3]
	local widthAxis = if math.abs(a2.Dir.Y) < math.abs(a3.Dir.Y) then a2 else a3
	local w = Vector3.new(widthAxis.Dir.X, 0, widthAxis.Dir.Z)
	w = if w.Magnitude > 1e-3 then w.Unit else Vector3.xAxis
	local hinge = orig.Position + w * (widthAxis.Len * 0.5)
	local function centreAt(angle: number): Vector3
		return (CFrame.new(hinge) * CFrame.Angles(0, angle, 0) * CFrame.new(-hinge) * orig).Position
	end
	local sign = if (centreAt(1.2) - outside).Magnitude < (centreAt(-1.2) - outside).Magnitude then 1 else -1
	return hinge, sign
end

local function swingDoor(door: BasePart, outside: Vector3, open: boolean, duration: number, style: Enum.EasingStyle?)
	local state = doors[door]
	if not state then
		local orig = door.CFrame
		local hinge, sign = computeHinge(door, orig, outside)
		local value = Instance.new("NumberValue")
		local newState: DoorState = { Original = orig, Value = value, Tween = nil, Hinge = hinge, Sign = sign }
		value.Changed:Connect(function(angle: number)
			if door.Parent then
				door.CFrame = CFrame.new(newState.Hinge) * CFrame.Angles(0, angle, 0) * CFrame.new(-newState.Hinge) * newState.Original
			end
		end)
		doors[door] = newState
		state = newState
	end
	local s = state :: DoorState
	if s.Tween then
		s.Tween:Cancel()
	end
	local target = if open then DOOR_OPEN_ANGLE * s.Sign else 0
	local tween = TweenService:Create(s.Value, TweenInfo.new(duration, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Value = target,
	})
	s.Tween = tween
	tween:Play()
end

local function playSfx(cueId: string, pos: Vector3, pitch: number, maxDuration: number, volume: number)
	if atmosphereController and atmosphereController.PlaySfx then
		pcall(function()
			atmosphereController:PlaySfx(cueId, pos, pitch, maxDuration, volume)
		end)
	end
end

-- ---------------------------------------------------------------- spot geometry
local function anchorOf(spot: Instance, name: string): Attachment?
	local a = spot:FindFirstChild(name, true)
	return if a and a:IsA("Attachment") then a else nil
end

-- Horizontal unit direction from the hiding place out into the room
local function outDirOf(spot: Instance): Vector3
	local hide = anchorOf(spot, Constants.Attachments.HideAnchor)
	local exit = anchorOf(spot, Constants.Attachments.ExitAnchor)
	if hide and exit then
		local d = (exit.WorldPosition - hide.WorldPosition) * Vector3.new(1, 0, 1)
		if d.Magnitude > 0.05 then
			return d.Unit
		end
	end
	if hide then
		local look = hide.WorldCFrame.LookVector * Vector3.new(1, 0, 1)
		if look.Magnitude > 0.05 then
			return look.Unit
		end
	end
	return Vector3.zAxis
end

local function floorBelow(pos: Vector3, ignore: { Instance }): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	local hit = workspace:Raycast(pos + Vector3.new(0, 2, 0), Vector3.new(0, -10, 0), params)
	return if hit then hit.Position.Y else nil
end

-- Where the eye sits inside the spot, and the approach / exit standpoints outside it
local function spotViewPoints(spot: Instance, kind: string, door: BasePart?): (Vector3, Vector3, Vector3, Vector3)
	local hide = anchorOf(spot, Constants.Attachments.HideAnchor)
	local exit = anchorOf(spot, Constants.Attachments.ExitAnchor)
	local hidePos = if hide then hide.WorldPosition else (spot :: any):GetPivot().Position
	local out = outDirOf(spot)
	local exitPos = if exit then exit.WorldPosition else hidePos + out * 3
	local ignore: { Instance } = { spot }
	if localPlayer.Character then
		table.insert(ignore, localPlayer.Character)
	end
	local floorY = floorBelow(exitPos, ignore) or (exitPos.Y - 3)
	local standEyeY = floorY + STAND_EYE_ABOVE_FLOOR
	local inside: Vector3
	local approach: Vector3
	if kind == "UnderCounter" then
		inside = hidePos + Vector3.new(0, 0.85, 0) + out * 0.15
		approach = Vector3.new(exitPos.X, inside.Y + 0.15, exitPos.Z)
	else
		if door then
			-- Right behind the door that swings, level with its vent slits (the door's longest axis is its height)
			local height = math.max(door.Size.X, door.Size.Y, door.Size.Z)
			local eyeY = door.Position.Y - height * 0.5 + height * LOCKER_VENT_HEIGHT
			inside = Vector3.new(door.Position.X, eyeY, door.Position.Z) - out * LOCKER_EYE_BEHIND_DOOR
		else
			inside = Vector3.new(hidePos.X, hidePos.Y + 1.35, hidePos.Z) + out * 0.2
		end
		approach = Vector3.new(inside.X, standEyeY, inside.Z) + out * 2.1
	end
	local exitEye = Vector3.new(exitPos.X, standEyeY, exitPos.Z)
	return inside, approach, exitEye, out
end

-- ---------------------------------------------------------------- overlay
local overlayGui: ScreenGui? = nil
local counterFrame: Frame? = nil

local function block(parent: Instance, name: string, pos: UDim2, size: UDim2, color: Color3, transparency: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Position = pos
	f.Size = size
	f.BackgroundColor3 = color
	f.BackgroundTransparency = transparency
	f.BorderSizePixel = 0
	f.Parent = parent
	return f
end

local function fade(parent: Instance, name: string, pos: UDim2, size: UDim2, rotation: number)
	local f = block(parent, name, pos, size, Color3.fromRGB(6, 7, 9), 0)
	local g = Instance.new("UIGradient")
	g.Rotation = rotation
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	g.Parent = f
end

local function buildOverlay()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartHideView"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 4 -- under the exit button (5)
	gui.Enabled = false
	gui.Parent = pg
	overlayGui = gui

	-- Lockers have no overlay: the camera looks out through the door's real vent slits.
	-- Under the counter: the counter top overhead, darkness at the sides
	local counter = Instance.new("Frame")
	counter.Name = "UnderCounter"
	counter.Size = UDim2.fromScale(1, 1)
	counter.BackgroundTransparency = 1
	counter.Parent = gui
	counterFrame = counter
	block(counter, "Top", UDim2.fromScale(0, 0), UDim2.fromScale(1, 0.24), Theme.Color.Soot, 0)
	fade(counter, "TopFade", UDim2.fromScale(0, 0.24), UDim2.fromScale(1, 0.16), 90)
	fade(counter, "SideL", UDim2.fromScale(0, 0), UDim2.fromScale(0.16, 1), 0)
	fade(counter, "SideR", UDim2.fromScale(0.84, 0), UDim2.fromScale(0.16, 1), 180)
end

local function showOverlay(kind: string?)
	if not overlayGui then
		return
	end
	local gui = overlayGui :: ScreenGui
	gui.Enabled = kind == "UnderCounter"
	if counterFrame then
		counterFrame.Visible = kind == "UnderCounter"
	end
end

-- ---------------------------------------------------------------- the hider's own camera
type View = {
	Spot: Instance,
	Kind: string,
	Base: CFrame,
	Yaw: number,
	Pitch: number,
	Looking: boolean, -- true once the walk-in has finished and the slat view is live
	Token: number,
}
local view: View? = nil
local viewToken = 0
local camTween: Tween? = nil

local function cancelCamTween()
	if camTween then
		camTween:Cancel()
		camTween = nil
	end
end

local function tweenCamera(cf: CFrame, duration: number, style: Enum.EasingStyle, dir: Enum.EasingDirection): Tween?
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	cancelCamTween()
	local t = TweenService:Create(cam, TweenInfo.new(duration, style, dir), { CFrame = cf })
	camTween = t
	t:Play()
	return t
end

local function cutsceneHasCamera(): boolean
	return cutsceneController ~= nil and cutsceneController.IsOverlayOpen ~= nil and cutsceneController:IsOverlayOpen()
end

local function restoreCamera()
	cancelCamTween()
	showOverlay(nil)
	local cam = workspace.CurrentCamera
	if cam and not cutsceneHasCamera() then
		cam.CameraType = Enum.CameraType.Custom
	end
end

local function enterView(spot: Instance, kind: string, door: BasePart?)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	viewToken += 1
	local myToken = viewToken
	local inside, approach, _exitEye, out = spotViewPoints(spot, kind, door)
	local base = CFrame.lookAt(inside, inside + out)
	view = { Spot = spot, Kind = kind, Base = base, Yaw = 0, Pitch = 0, Looking = false, Token = myToken }
	cam.CameraType = Enum.CameraType.Scriptable
	local lookIn = if kind == "UnderCounter" then inside else inside - out * 0.5
	-- 1) Up to the locker door / down to the counter gap, facing in
	tweenCamera(CFrame.lookAt(approach, lookIn), if kind == "UnderCounter" then 0.38 else 0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	task.delay(if kind == "UnderCounter" then 0.38 else 0.32, function()
		if viewToken ~= myToken then
			return
		end
		-- 2) Step in (turning round to face out) / slide in under the top
		local turnVia = if kind == "Locker"
			then CFrame.lookAt((approach + inside) * 0.5, (approach + inside) * 0.5 + out:Cross(Vector3.yAxis))
			else nil
		if turnVia then
			tweenCamera(turnVia, 0.22, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
			task.wait(0.22)
			if viewToken ~= myToken then
				return
			end
		end
		tweenCamera(base, if kind == "UnderCounter" then 0.45 else 0.3, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
		task.wait(if kind == "UnderCounter" then 0.3 else 0.2)
		if viewToken ~= myToken then
			return
		end
		showOverlay(kind)
		task.wait(0.15)
		if viewToken == myToken and view then
			cancelCamTween()
			view.Looking = true
		end
	end)
end

local function exitView(spot: Instance?, kind: string?, yanked: boolean)
	viewToken += 1
	local myToken = viewToken
	view = nil
	showOverlay(nil)
	if yanked or not spot or cutsceneHasCamera() then
		restoreCamera()
		return
	end
	local _, _, exitEye, out = spotViewPoints(spot, kind or "Locker", nil)
	tweenCamera(CFrame.lookAt(exitEye, exitEye + out), if kind == "UnderCounter" then 0.5 else 0.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	task.delay(if kind == "UnderCounter" then 0.55 else 0.45, function()
		if viewToken == myToken then
			restoreCamera()
		end
	end)
end

local function hideOwnBody()
	local char = localPlayer.Character
	if not char then
		return
	end
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("BasePart") or d:IsA("Decal") then
			(d :: any).LocalTransparencyModifier = 1
		end
	end
end

local function addLook(dx: number, dy: number)
	local v = view
	if not v or not v.Looking then
		return
	end
	local lim = LOOK_LIMITS[v.Kind] or LOOK_LIMITS.Locker
	v.Yaw = math.clamp(v.Yaw - dx, -lim[1], lim[1])
	v.Pitch = math.clamp(v.Pitch - dy, lim[2], lim[3])
end

function HideViewController:Init(registry: ServiceRegistry)
	cutsceneController = registry.CutsceneController
	atmosphereController = registry.AtmosphereAudioController
end

function HideViewController:Start()
	task.spawn(buildOverlay)

	Remotes.GetEvent("Shift", "HideSpotAnim").OnClientEvent:Connect(function(payload: { [string]: any })
		local spot = payload.Spot
		if typeof(spot) ~= "Instance" then
			return
		end
		local kind = if payload.Kind == "UnderCounter" then "UnderCounter" else "Locker"
		local action = tostring(payload.Action)
		local door = payload.Door
		local doorPart: BasePart? = if typeof(door) == "Instance" and door:IsA("BasePart") then door else nil
		local out = outDirOf(spot)

		-- Every client: the door swings
		if doorPart then
			local outside = doorPart.Position + out * 3
			if action == "Yank" then
				swingDoor(doorPart, outside, true, 0.12, Enum.EasingStyle.Back)
				playSfx("SfxMetalGroan", doorPart.Position, 1.25, 0.9, 0.9)
				task.delay(1.4, function()
					swingDoor(doorPart, outside, false, 0.5)
				end)
			else
				swingDoor(doorPart, outside, true, if action == "Enter" then 0.3 else 0.25)
				playSfx("SfxMetalGroan", doorPart.Position, 1.75, 0.5, 0.45)
				task.delay(0.75, function()
					swingDoor(doorPart, outside, false, 0.35, Enum.EasingStyle.Quad)
					task.delay(0.33, function()
						playSfx("SfxDoorToggle", doorPart.Position, 1.12, 1.0, 0.58)
					end)
				end)
			end
		end

		-- The hider: camera
		if payload.UserId ~= localPlayer.UserId then
			return
		end
		if action == "Enter" then
			enterView(spot, kind, doorPart)
		else
			exitView(spot, kind, action == "Yank")
		end
	end)

	-- Safety net: released without an exit animation (struck out, spot swept) -> drop the view
	localPlayer:GetAttributeChangedSignal(HIDING_ATTR):Connect(function()
		if localPlayer:GetAttribute(HIDING_ATTR) ~= true and view then
			local v = view :: View
			local myToken = viewToken
			task.delay(0.25, function()
				if viewToken == myToken and view == v then
					exitView(v.Spot, v.Kind, false)
				end
			end)
		end
	end)

	UserInputService.InputChanged:Connect(function(input: InputObject, gameProcessed: boolean)
		if not view then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			addLook(input.Delta.X * MOUSE_SENSITIVITY, input.Delta.Y * MOUSE_SENSITIVITY)
		elseif input.UserInputType == Enum.UserInputType.Touch and not gameProcessed then
			addLook(input.Delta.X * TOUCH_SENSITIVITY, input.Delta.Y * TOUCH_SENSITIVITY)
		end
	end)

	local clock = 0
	RunService.RenderStepped:Connect(function(dt: number)
		local v = view
		if not v then
			return
		end
		if cutsceneHasCamera() then
			-- A jump scare took the camera (e.g. struck out while hidden): let it
			view = nil
			viewToken += 1
			showOverlay(nil)
			return
		end
		hideOwnBody()
		if not v.Looking then
			return
		end
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		if cam.CameraType ~= Enum.CameraType.Scriptable then
			cam.CameraType = Enum.CameraType.Scriptable
		end
		if not UserInputService.TouchEnabled or UserInputService.MouseEnabled then
			UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		end
		local pad = UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1)
		for _, st in ipairs(pad) do
			if st.KeyCode == Enum.KeyCode.Thumbstick2 and st.Position.Magnitude > 0.15 then
				addLook(st.Position.X * PAD_SPEED * dt, -st.Position.Y * PAD_SPEED * dt)
			end
		end
		clock += dt
		local breathe = CFrame.new(0, math.sin(clock * 1.7) * 0.012, 0)
		cam.CFrame = v.Base * CFrame.Angles(0, v.Yaw, 0) * CFrame.Angles(v.Pitch, 0, 0) * breathe
	end)
end

return HideViewController
