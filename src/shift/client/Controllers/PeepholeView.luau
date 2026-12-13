--!strict
--[[
	Moon Mart — the back door's peephole (docs/14 §2, ghost package 1)
	  * [Z] (gamepad Y) on the inside of the back door looks through the peephole: the camera sits just outside the
	    door looking into the alley, wide-angle, inside a round black lens.
	  * The real 03:00 driver looks normal (and his truck stands behind him); the false-delivery knocker is too tall
	    with its head bowed. Nightmare: it copies the driver.
	  * Purely local: peeking is never punished. Z / E / Esc, the on-screen button, walking away, or 8 s end it.
	Started from CutsceneController:Start. The prompt is made by StoreDutyService:BindBackdoor ("PeepholePrompt").
]]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Theme = require(Shared.UI.Theme)
local i18n = require(Shared.i18n)

local PeepholeView = {}

local PROMPT_NAME = "PeepholePrompt"
local MAX_SECONDS = 8
local EYE_HEIGHT = 5.3
local FOV = 100
local LEAVE_DISTANCE = 4 -- walking this far from where you started peeking ends it

local localPlayer = Players.LocalPlayer
local busy: () -> boolean = function()
	return false
end
local gui: ScreenGui? = nil
local active = false
local stopPeek: (() -> ())? = nil
local lastToggle = 0 -- a held or double-tapped Z must not flip the view open and shut again
local DEBOUNCE = 0.4

local function buildGui(): ScreenGui
	local g = Instance.new("ScreenGui")
	g.Name = "MoonMartPeephole"
	g.IgnoreGuiInset = true
	g.ResetOnSpawn = false
	g.DisplayOrder = 60
	g.Enabled = false

	-- the round lens: a transparent circle whose huge border stroke blacks out everything around it
	local lens = Instance.new("Frame")
	lens.Name = "Lens"
	lens.AnchorPoint = Vector2.new(0.5, 0.5)
	lens.Position = UDim2.fromScale(0.5, 0.5)
	lens.Size = UDim2.fromScale(0.9, 0.9)
	lens.BackgroundTransparency = 1
	local square = Instance.new("UIAspectRatioConstraint")
	square.AspectRatio = 1
	square.DominantAxis = Enum.DominantAxis.Height
	square.Parent = lens
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(0.5, 0)
	round.Parent = lens
	local blackout = Instance.new("UIStroke")
	blackout.Thickness = 2400
	blackout.Color = Color3.new(0, 0, 0)
	blackout.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	blackout.Parent = lens
	lens.Parent = g

	-- a soft dark rim just inside the lens edge
	local rim = Instance.new("Frame")
	rim.Name = "Rim"
	rim.AnchorPoint = Vector2.new(0.5, 0.5)
	rim.Position = UDim2.fromScale(0.5, 0.5)
	rim.Size = UDim2.fromScale(1, 1)
	rim.BackgroundTransparency = 1
	local rimRound = Instance.new("UICorner")
	rimRound.CornerRadius = UDim.new(0.5, 0)
	rimRound.Parent = rim
	-- three rings stepping inward, each fainter: the lens darkens towards its edge
	for i, transparency in ipairs({ 0.2, 0.5, 0.78 }) do
		local ring = Instance.new("Frame")
		ring.Name = `Ring{i}`
		ring.AnchorPoint = Vector2.new(0.5, 0.5)
		ring.Position = UDim2.fromScale(0.5, 0.5)
		ring.Size = UDim2.new(1, -(i - 1) * 28, 1, -(i - 1) * 28)
		ring.BackgroundTransparency = 1
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.5, 0)
		c.Parent = ring
		local s = Instance.new("UIStroke")
		s.Thickness = 16
		s.Transparency = transparency
		s.Color = Color3.new(0, 0, 0)
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		s.Parent = ring
		ring.Parent = rim
	end
	rim.Parent = lens

	local stop = Instance.new("TextButton")
	stop.Name = "Stop"
	stop.AnchorPoint = Vector2.new(0.5, 1)
	stop.Position = UDim2.new(0.5, 0, 1, -24)
	stop.Size = UDim2.fromOffset(200, Theme.MinTouchTarget)
	stop.BackgroundColor3 = Theme.Color.Soot
	stop.BackgroundTransparency = Theme.Alpha.HudBacking
	stop.BorderSizePixel = 0
	stop.TextColor3 = Theme.Color.TubeLight
	stop.Font = Theme.Font.Printed
	stop.TextSize = Theme.TextSize.Label
	stop.Text = i18n.Translate("peephole.stop")
	stop.AutoButtonColor = false
	Theme.Corner(stop, 3)
	Theme.Stroke(stop, Theme.Color.TubeLight, 1, Theme.Alpha.Hairline)
	stop.Parent = g
	i18n.OnLocaleChanged(function()
		if stop.Parent then
			stop.Text = i18n.Translate("peephole.stop")
		end
	end)
	stop.Activated:Connect(function()
		if stopPeek then
			stopPeek()
		end
	end)

	g.Parent = localPlayer:WaitForChild("PlayerGui")
	return g
end

local function startPeek(prompt: ProximityPrompt)
	if active or busy() or os.clock() - lastToggle < DEBOUNCE then
		return
	end
	local inside = prompt.Parent
	if not (inside and inside:IsA("Attachment")) then
		return
	end
	local panel = inside.Parent
	local outside = if panel then panel:FindFirstChild("PromptPoint_SideA") else nil
	local inPos = inside.WorldPosition
	local outPos = if outside and outside:IsA("Attachment") then outside.WorldPosition else inPos + Vector3.new(-1.3, 0, 0)
	local outward = Vector3.new(outPos.X - inPos.X, 0, outPos.Z - inPos.Z)
	if outward.Magnitude < 0.01 then
		return
	end
	outward = outward.Unit
	local char = localPlayer.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if not (root and root:IsA("BasePart")) then
		return
	end
	local startPos = root.Position

	local eye = Vector3.new(outPos.X, EYE_HEIGHT, outPos.Z) + outward * 0.25
	local view = CFrame.lookAt(eye, eye + outward + Vector3.new(0, -0.16, 0))
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	active = true
	local savedType = cam.CameraType
	local savedFov = cam.FieldOfView
	local g = gui or buildGui()
	gui = g
	g.Enabled = true

	-- the door's own prompts would float over the lens; hide them locally while peeking
	local hidden: { ProximityPrompt } = {}
	if panel then
		for _, d in ipairs(panel:GetDescendants()) do
			if d:IsA("ProximityPrompt") and d.Enabled then
				d.Enabled = false
				table.insert(hidden, d)
			end
		end
	end

	local started = os.clock()
	lastToggle = started
	local inputConn: RBXScriptConnection? = nil
	local finished = false
	local function finish()
		if finished then
			return
		end
		finished = true
		RunService:UnbindFromRenderStep("MoonMartPeephole")
		if inputConn then
			inputConn:Disconnect()
		end
		for _, p in ipairs(hidden) do
			p.Enabled = true
		end
		g.Enabled = false
		cam.FieldOfView = savedFov
		cam.CameraType = savedType
		active = false
		stopPeek = nil
		lastToggle = os.clock()
	end
	stopPeek = finish

	inputConn = UserInputService.InputBegan:Connect(function(input: InputObject, _processed: boolean)
		if os.clock() - started < DEBOUNCE then
			return
		end
		local k = input.KeyCode
		if k == Enum.KeyCode.Z or k == Enum.KeyCode.E or k == Enum.KeyCode.Escape or k == Enum.KeyCode.ButtonY or k == Enum.KeyCode.ButtonB then
			finish()
		end
	end)

	RunService:BindToRenderStep("MoonMartPeephole", Enum.RenderPriority.Last.Value, function()
		local r = localPlayer.Character and localPlayer.Character:FindFirstChild("HumanoidRootPart")
		local moved = not (r and r:IsA("BasePart")) or (r.Position - startPos).Magnitude > LEAVE_DISTANCE
		if moved or os.clock() - started > MAX_SECONDS or (busy() and os.clock() - started > 0.2) then
			finish()
			return
		end
		cam.CameraType = Enum.CameraType.Scriptable
		cam.FieldOfView = FOV
		cam.CFrame = view
	end)
end

-- `isBusy`: true while something else owns the camera (CCTV, cutscenes, jump scares)
function PeepholeView.Start(isBusy: (() -> boolean)?)
	if isBusy then
		busy = isBusy
	end
	ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt, player: Player)
		if player == localPlayer and prompt.Name == PROMPT_NAME then
			startPeek(prompt)
		end
	end)
end

return PeepholeView
