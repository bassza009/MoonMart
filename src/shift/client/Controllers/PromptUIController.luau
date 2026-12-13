--!strict
--[[
	Moon Mart — Custom Theme.luau ProximityPrompt Controller
	Replaces Roblox's default grey rounded prompt with a diegetic Dark Soot / Chalk / SignAmber
	ScreenGui prompt card projected to each prompt's 3D world anchor via Camera:WorldToViewportPoint.
	Supports Keyboard, Touch tap/hold, Gamepad, stacked UIOffset, and live per-client TH/EN switching.
]]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PromptMeta = require(Shared.Network.PromptMeta)
local Theme = require(Shared.UI.Theme)
local TouchTap = require(Shared.UI.TouchTap)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

-- Touch prompts fire on tap lift-off (drag cancels) unless native HoldDuration > 0.

type ServiceRegistry = Types.ServiceRegistry

local PromptUIController = {
	Name = "PromptUIController",
}

local localPlayer = Players.LocalPlayer
local RENDER_STEP_NAME = "MoonMartPromptProject"

type ActivePromptEntry = {
	Prompt: ProximityPrompt,
	Card: TextButton,
	KeyBadge: Frame,
	KeyLabel: TextLabel,
	ActionLabel: TextLabel,
	ObjectLabel: TextLabel,
	HoldFill: Frame,
	HoldTween: Tween?,
	Connections: { RBXScriptConnection },
}

local hostGui: ScreenGui? = nil
local activeEntries: { [ProximityPrompt]: ActivePromptEntry } = {}
local activeCount = 0
local projectionBound = false

local GAMEPAD_KEY_LABELS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.ButtonX] = "X",
	[Enum.KeyCode.ButtonY] = "Y",
	[Enum.KeyCode.ButtonA] = "A",
	[Enum.KeyCode.ButtonB] = "B",
	[Enum.KeyCode.ButtonL1] = "LB",
	[Enum.KeyCode.ButtonR1] = "RB",
}

local function getKeyBadgeText(prompt: ProximityPrompt, inputType: Enum.ProximityPromptInputType): string
	if inputType == Enum.ProximityPromptInputType.Touch then
		return "●"
	elseif inputType == Enum.ProximityPromptInputType.Gamepad then
		return GAMEPAD_KEY_LABELS[prompt.GamepadKeyCode] or "X"
	end
	local keyStr = UserInputService:GetStringForKeyCode(prompt.KeyboardKeyCode)
	if keyStr and keyStr ~= "" then
		return string.upper(keyStr)
	end
	return string.upper(prompt.KeyboardKeyCode.Name)
end

local function getPromptWorldPos(prompt: ProximityPrompt): Vector3?
	local adornee = prompt.Parent
	if not adornee then
		return nil
	end
	if adornee:IsA("Attachment") then
		return adornee.WorldPosition
	elseif adornee:IsA("BasePart") then
		return adornee.Position
	elseif adornee:IsA("Model") then
		return adornee:GetPivot().Position
	end
	return nil
end

local function positionEntry(entry: ActivePromptEntry)
	local cam = Workspace.CurrentCamera
	if not cam then
		entry.Card.Visible = false
		return
	end
	local worldPos = getPromptWorldPos(entry.Prompt)
	if not worldPos then
		entry.Card.Visible = false
		return
	end
	local vp, onScreen = cam:WorldToViewportPoint(worldPos)
	if (not onScreen) or vp.Z <= 0.1 then
		entry.Card.Visible = false
		return
	end
	local view = cam.ViewportSize
	local halfW = math.max(64, math.ceil(entry.Card.AbsoluteSize.X * 0.5) + 8)
	local halfH = math.max(24, math.ceil(entry.Card.AbsoluteSize.Y * 0.5) + 8)
	local topClear = math.max(46, halfH)
	local bottomClear = if UserInputService.TouchEnabled and view.Y <= 480 then math.max(halfH, 86) else halfH
	local x = math.clamp(vp.X + entry.Prompt.UIOffset.X, halfW, math.max(halfW, view.X - halfW))
	local y = math.clamp(vp.Y + entry.Prompt.UIOffset.Y, topClear, math.max(topClear, view.Y - bottomClear))
	entry.Card.Position = UDim2.fromOffset(math.round(x), math.round(y))
	entry.Card.Visible = true
end

local function syncProjectionLoop()
	if activeCount > 0 and not projectionBound then
		projectionBound = true
		RunService:BindToRenderStep(RENDER_STEP_NAME, Enum.RenderPriority.Last.Value, function()
			for _, entry in pairs(activeEntries) do
				positionEntry(entry)
			end
		end)
	elseif activeCount <= 0 and projectionBound then
		projectionBound = false
		RunService:UnbindFromRenderStep(RENDER_STEP_NAME)
	end
end

local function refreshEntryText(entry: ActivePromptEntry)
	local actionText, objectText = PromptMeta.Resolve(entry.Prompt)
	entry.ActionLabel.Text = actionText
	if objectText ~= "" then
		entry.ObjectLabel.Text = objectText
		entry.ObjectLabel.Visible = true
	else
		entry.ObjectLabel.Text = ""
		entry.ObjectLabel.Visible = false
	end
end

local function setPressedVisual(entry: ActivePromptEntry, pressed: boolean)
	if pressed then
		entry.KeyBadge.BackgroundColor3 = Theme.Color.SignAmber
		entry.KeyLabel.TextColor3 = Theme.Color.Ballpoint
	else
		entry.KeyBadge.BackgroundColor3 = Theme.Color.Cream
		entry.KeyLabel.TextColor3 = Theme.Color.Ballpoint
	end
end

local function destroyEntry(prompt: ProximityPrompt)
	local entry = activeEntries[prompt]
	if not entry then
		return
	end
	activeEntries[prompt] = nil
	activeCount = math.max(0, activeCount - 1)
	if entry.HoldTween then
		entry.HoldTween:Cancel()
		entry.HoldTween = nil
	end
	for _, conn in ipairs(entry.Connections) do
		conn:Disconnect()
	end
	if entry.Card and entry.Card.Parent then
		entry.Card:Destroy()
	end
	syncProjectionLoop()
end

local function createEntry(prompt: ProximityPrompt, inputType: Enum.ProximityPromptInputType)
	if activeEntries[prompt] then
		destroyEntry(prompt)
	end
	local container = hostGui
	if not container or not container.Parent then
		return
	end
	if not getPromptWorldPos(prompt) then
		return
	end

	local isTouch = (inputType == Enum.ProximityPromptInputType.Touch)
		or (UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled)
	local effectiveInputType = if isTouch then Enum.ProximityPromptInputType.Touch else inputType
	local minHeight = if isTouch then math.max(Theme.MinTouchTarget, 48) else 42

	-- Ensure ProximityPrompt accepts tap/click activation on touch screens
	pcall(function()
		prompt.ClickablePrompt = true
	end)

	local cam = Workspace.CurrentCamera
	local maxCardW = if cam and cam.ViewportSize.X <= 720 then math.min(280, cam.ViewportSize.X - 24) else 320

	local card = Instance.new("TextButton")
	card.Name = "PromptCard_" .. prompt.Name
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromOffset(0, minHeight)
	card.AutomaticSize = Enum.AutomaticSize.X
	card.BackgroundColor3 = Theme.Color.StripPaper
	card.BackgroundTransparency = Theme.Alpha.Paper
	card.BorderSizePixel = 0
	card.AutoButtonColor = false
	card.Active = true
	card.Text = ""
	card.ClipsDescendants = true
	card.ZIndex = 20
	card.Parent = container
	Theme.Corner(card, 2)
	Theme.Stroke(card, Theme.Color.Ballpoint, 1, 0.72)
	Theme.SketchBorder(card, Theme.Color.Ballpoint, 0.24, 24, 0)

	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(118, minHeight)
	sizeConstraint.MaxSize = Vector2.new(maxCardW, 56)
	sizeConstraint.Parent = card

	-- Crisp amber vertical index bar (left edge)
	local accent = Instance.new("Frame")
	accent.Name = "Accent"
	accent.Position = UDim2.fromOffset(0, 0)
	accent.Size = UDim2.new(0, 3, 1, 0)
	accent.BackgroundColor3 = Theme.Color.SignAmber
	accent.BorderSizePixel = 0
	accent.ZIndex = 22
	accent.Parent = card

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.Size = UDim2.new(0, 0, 1, 0)
	content.AutomaticSize = Enum.AutomaticSize.X
	content.BackgroundTransparency = 1
	content.ZIndex = 21
	content.Parent = card

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 10)
	pad.PaddingRight = UDim.new(0, 13)
	pad.PaddingTop = UDim.new(0, 5)
	pad.PaddingBottom = UDim.new(0, 5)
	pad.Parent = content

	local row = Instance.new("UIListLayout")
	row.FillDirection = Enum.FillDirection.Horizontal
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	row.Padding = UDim.new(0, 9)
	row.SortOrder = Enum.SortOrder.LayoutOrder
	row.Parent = content

	-- Keycap badge
	local badgeSize = if isTouch then 28 else 26
	local keyBadge = Instance.new("Frame")
	keyBadge.Name = "KeyBadge"
	keyBadge.LayoutOrder = 1
	keyBadge.Size = UDim2.fromOffset(badgeSize, badgeSize)
	keyBadge.BackgroundColor3 = Theme.Color.Cream
	keyBadge.BorderSizePixel = 0
	keyBadge.ZIndex = 22
	keyBadge.Parent = content
	Theme.Corner(keyBadge, 3)
	Theme.Stroke(keyBadge, Theme.Color.SignAmber, 1.4, 0.1)

	local keyLabel = Instance.new("TextLabel")
	keyLabel.Name = "KeyText"
	keyLabel.Size = UDim2.fromScale(1, 1)
	keyLabel.BackgroundTransparency = 1
	keyLabel.Font = Theme.Font.Machine
	keyLabel.TextSize = if isTouch then Theme.TextSize.Caption else Theme.TextSize.Body
	keyLabel.TextColor3 = Theme.Color.Ballpoint
	keyLabel.Text = getKeyBadgeText(prompt, effectiveInputType)
	keyLabel.ZIndex = 23
	keyLabel.Parent = keyBadge

	-- Text stack (action + object)
	local textStack = Instance.new("Frame")
	textStack.Name = "TextStack"
	textStack.LayoutOrder = 2
	textStack.Size = UDim2.fromOffset(0, 0)
	textStack.AutomaticSize = Enum.AutomaticSize.XY
	textStack.BackgroundTransparency = 1
	textStack.ZIndex = 22
	textStack.Parent = content

	local stackLayout = Instance.new("UIListLayout")
	stackLayout.FillDirection = Enum.FillDirection.Vertical
	stackLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	stackLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	stackLayout.Padding = UDim.new(0, 0)
	stackLayout.SortOrder = Enum.SortOrder.LayoutOrder
	stackLayout.Parent = textStack

	local actionLabel = Instance.new("TextLabel")
	actionLabel.Name = "ActionLabel"
	actionLabel.LayoutOrder = 1
	actionLabel.Size = UDim2.fromOffset(0, 18)
	actionLabel.AutomaticSize = Enum.AutomaticSize.X
	actionLabel.BackgroundTransparency = 1
	actionLabel.Font = Theme.Font.Printed
	actionLabel.TextSize = Theme.TextSize.Body
	actionLabel.TextColor3 = Theme.Color.Ballpoint
	actionLabel.TextXAlignment = Enum.TextXAlignment.Left
	actionLabel.TextTruncate = Enum.TextTruncate.AtEnd
	actionLabel.ZIndex = 23
	actionLabel.Parent = textStack

	local objectLabel = Instance.new("TextLabel")
	objectLabel.Name = "ObjectLabel"
	objectLabel.LayoutOrder = 2
	objectLabel.Size = UDim2.fromOffset(0, 16)
	objectLabel.AutomaticSize = Enum.AutomaticSize.X
	objectLabel.BackgroundTransparency = 1
	objectLabel.Font = Theme.Font.Hand
	objectLabel.TextSize = Theme.TextSize.Caption
	objectLabel.TextColor3 = Theme.Color.PaperInkMuted
	objectLabel.TextXAlignment = Enum.TextXAlignment.Left
	objectLabel.TextTruncate = Enum.TextTruncate.AtEnd
	objectLabel.ZIndex = 23
	objectLabel.Parent = textStack

	-- Bottom hold-progress hairline
	local holdFill = Instance.new("Frame")
	holdFill.Name = "HoldFill"
	holdFill.AnchorPoint = Vector2.new(0, 1)
	holdFill.Position = UDim2.new(0, 0, 1, 0)
	holdFill.Size = UDim2.new(0, 0, 0, 2)
	holdFill.BackgroundColor3 = Theme.Color.SignAmber
	holdFill.BorderSizePixel = 0
	holdFill.ZIndex = 24
	holdFill.Parent = card

	local entry: ActivePromptEntry = {
		Prompt = prompt,
		Card = card,
		KeyBadge = keyBadge,
		KeyLabel = keyLabel,
		ActionLabel = actionLabel,
		ObjectLabel = objectLabel,
		HoldFill = holdFill,
		HoldTween = nil,
		Connections = {},
	}
	activeEntries[prompt] = entry
	activeCount += 1
	refreshEntryText(entry)
	positionEntry(entry)
	syncProjectionLoop()

	-- Touch / click interaction directly on the custom prompt card (tracks UserInputState so dragging off still releases cleanly)
	local isHolding = false
	local activeStateConn: RBXScriptConnection? = nil
	local function onPressUp()
		if not isHolding then
			return
		end
		isHolding = false
		if activeStateConn then
			activeStateConn:Disconnect()
			activeStateConn = nil
		end
		setPressedVisual(entry, false)
		prompt:InputHoldEnd()
	end
	local function onPressDown(input: InputObject)
		if isHolding then
			return
		end
		isHolding = true
		setPressedVisual(entry, true)
		prompt:InputHoldBegin()
		if activeStateConn then
			activeStateConn:Disconnect()
		end
		local conn = input:GetPropertyChangedSignal("UserInputState"):Connect(function()
			local st = input.UserInputState
			if st == Enum.UserInputState.End or st == Enum.UserInputState.Cancel then
				onPressUp()
			end
		end)
		activeStateConn = conn
		table.insert(entry.Connections, conn)
	end
	-- docs/24 H: on touch a card fires on a lift-off tap; a drag past TouchTap.DRAG_PX cancels it, so a camera
	-- swipe that starts on a card does nothing. Cards with their own native HoldDuration keep the native hold,
	-- also cancelled by a drag. Mouse clicks are unchanged.
	local touchInput: InputObject? = nil
	local touchStart = Vector3.zero
	local touchConns: { RBXScriptConnection } = {}
	local function endTouch()
		touchInput = nil
		for _, c in ipairs(touchConns) do
			c:Disconnect()
		end
		table.clear(touchConns)
		entry.HoldFill.Size = UDim2.new(0, 0, 0, 2)
		setPressedVisual(entry, false)
	end
	local function fireTap()
		if activeEntries[prompt] ~= entry or not prompt.Enabled then
			return
		end
		prompt:InputHoldBegin()
		task.defer(function()
			prompt:InputHoldEnd()
		end)
	end
	local function onTouchBegan(input: InputObject)
		if touchInput then
			return
		end
		touchInput = input
		touchStart = input.Position
		setPressedVisual(entry, true)
		local native = prompt.HoldDuration > 0
		if native then
			prompt:InputHoldBegin() -- the native hold fills the bar (PromptButtonHoldBegan below)
		end
		table.insert(touchConns, input:GetPropertyChangedSignal("Position"):Connect(function()
			if touchInput == input and (input.Position - touchStart).Magnitude > TouchTap.DRAG_PX then
				if native then
					prompt:InputHoldEnd()
				end
				endTouch()
			end
		end))
		table.insert(touchConns, input:GetPropertyChangedSignal("UserInputState"):Connect(function()
			local st = input.UserInputState
			if touchInput ~= input or (st ~= Enum.UserInputState.End and st ~= Enum.UserInputState.Cancel) then
				return
			end
			local tap = not native and st == Enum.UserInputState.End
			if native then
				prompt:InputHoldEnd()
			end
			endTouch()
			if tap then
				fireTap()
			end
		end))
	end
	table.insert(entry.Connections, card.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch then
			onTouchBegan(input)
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
			onPressDown(input)
		end
	end))
	table.insert(entry.Connections, card.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			onPressUp()
		end
	end))

	-- Keep live prompt text synced if server updates attributes or ActionText/ObjectText while shown
	local function onPromptMutated()
		if activeEntries[prompt] == entry then
			refreshEntryText(entry)
		end
	end
	table.insert(entry.Connections, prompt:GetAttributeChangedSignal(PromptMeta.Attr.ActionKey):Connect(onPromptMutated))
	table.insert(entry.Connections, prompt:GetAttributeChangedSignal(PromptMeta.Attr.ActionArgs):Connect(onPromptMutated))
	table.insert(entry.Connections, prompt:GetAttributeChangedSignal(PromptMeta.Attr.ObjectKey):Connect(onPromptMutated))
	table.insert(entry.Connections, prompt:GetAttributeChangedSignal(PromptMeta.Attr.ObjectArgs):Connect(onPromptMutated))
	table.insert(entry.Connections, prompt:GetPropertyChangedSignal("ActionText"):Connect(onPromptMutated))
	table.insert(entry.Connections, prompt:GetPropertyChangedSignal("ObjectText"):Connect(onPromptMutated))
	table.insert(entry.Connections, prompt.AncestryChanged:Connect(function(_, parent)
		if not parent then
			destroyEntry(prompt)
		end
	end))

	-- Crisp entrance fade
	card.BackgroundTransparency = 0.55
	TweenService:Create(card, TweenInfo.new(0.10, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = Theme.Alpha.Paper,
	}):Play()
end

function PromptUIController:Init(_registry: ServiceRegistry)
end

function PromptUIController:Start()
	local pg = localPlayer:WaitForChild("PlayerGui", 15) :: PlayerGui?
	if not pg then
		return
	end
	for _, child in ipairs(pg:GetChildren()) do
		if child.Name == "MoonMartProximityPrompt"
			or child.Name == "MoonMartProximityPrompts"
			or string.sub(child.Name, 1, 15) == "MoonMartPrompt_" then
			child:Destroy()
		end
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartProximityPrompt"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 15
	gui.Parent = pg
	hostGui = gui

	ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt, inputType: Enum.ProximityPromptInputType)
		if prompt.Style == Enum.ProximityPromptStyle.Custom then
			createEntry(prompt, inputType)
		end
	end)

	ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
		destroyEntry(prompt)
	end)

	ProximityPromptService.PromptButtonHoldBegan:Connect(function(prompt: ProximityPrompt)
		local entry = activeEntries[prompt]
		if not entry then
			return
		end
		setPressedVisual(entry, true)
		if entry.HoldTween then
			entry.HoldTween:Cancel()
			entry.HoldTween = nil
		end
		if prompt.HoldDuration > 0 then
			entry.HoldFill.Size = UDim2.new(0, 0, 0, 2)
			local tw = TweenService:Create(entry.HoldFill, TweenInfo.new(prompt.HoldDuration, Enum.EasingStyle.Linear), {
				Size = UDim2.new(1, 0, 0, 2),
			})
			entry.HoldTween = tw
			tw:Play()
		end
	end)

	ProximityPromptService.PromptButtonHoldEnded:Connect(function(prompt: ProximityPrompt)
		local entry = activeEntries[prompt]
		if not entry then
			return
		end
		setPressedVisual(entry, false)
		if entry.HoldTween then
			entry.HoldTween:Cancel()
			entry.HoldTween = nil
		end
		entry.HoldFill.Size = UDim2.new(0, 0, 0, 2)
	end)

	ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt)
		local entry = activeEntries[prompt]
		if not entry then
			return
		end
		setPressedVisual(entry, true)
		task.delay(0.10, function()
			if activeEntries[prompt] == entry then
				setPressedVisual(entry, false)
			end
		end)
	end)

	-- Live per-client TH/EN refresh when player toggles language
	i18n.OnLocaleChanged(function()
		for _, entry in pairs(activeEntries) do
			refreshEntryText(entry)
		end
	end)
end

return PromptUIController
