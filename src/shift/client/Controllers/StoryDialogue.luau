--!strict
-- docs/23 B6: the story dialogue box shared by Day 0, the Day 1 tutorial, the tutorial ending and the manager talks.
-- Black letterbox bars, a duty-paper box at the bottom with the speaker's name on a torn strip, the line typed letter
-- by letter with a soft typing blip at each speaker's own pitch (no voice acting), and E / click / tap to go on.
-- Choices are paper strips stacked above the box (click, tap or the number keys). On replays a cutscene may be held
-- to skip (hold Space, gamepad B, or press and hold the hint).
--
-- Usage (from a coroutine; Say and Choose yield):
--   StoryDialogue.Attach(atmosphereController)
--   StoryDialogue.Open()
--   StoryDialogue.Say(StoryDialogue.Speakers.Fon, i18n.Translate("day0.fon_greet"))
--   local pick = StoryDialogue.Choose({ { Id = "krub", Text = "..." }, { Id = "ka", Text = "..." } })
--   StoryDialogue.Close()
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Theme = require(Shared.UI.Theme)
local i18n = require(Shared.i18n)

export type Speaker = {
	NameKey: string?, -- i18n key of the name on the strip
	Name: string?, -- a literal name (wins over NameKey)
	Player: boolean?, -- the local player's display name
	Thought: boolean?, -- an inner thought: handwriting, muted ink, "(thinking)" tag, no blip
	Pitch: number?, -- typing blip pitch (1 = the default tick)
}

export type Choice = { Id: string, Text: string }

local StoryDialogue = {}

StoryDialogue.Speakers = table.freeze({
	Player = table.freeze({ Player = true, Pitch = 1.0 } :: Speaker),
	PlayerThought = table.freeze({ Player = true, Thought = true } :: Speaker),
	Fon = table.freeze({ NameKey = "story.name_fon", Pitch = 1.3 } :: Speaker),
	Manager = table.freeze({ NameKey = "story.name_manager", Pitch = 0.78 } :: Speaker),
	Anne = table.freeze({ NameKey = "story.name_anne", Pitch = 1.14 } :: Speaker),
})

local CHAR_SECONDS = 0.027
local PAUSE_SECONDS = { ["."] = 0.16, ["?"] = 0.2, ["!"] = 0.2, [","] = 0.1, ["…"] = 0.26, [" "] = 0.03 }
local BLIP_MIN_GAP = 0.055
local BAR_SCALE = 0.11 -- letterbox bar height (screen fraction)
local SKIP_HOLD_SECONDS = 1.0
local MAX_CHOICES = 3

local ACTION_ADVANCE = "MoonMartStoryAdvance"
local ACTION_CHOICE = "MoonMartStoryChoice"
local ACTION_SKIP = "MoonMartStorySkip"
local ACTION_PRIORITY = Enum.ContextActionPriority.High.Value + 100

local localPlayer = Players.LocalPlayer
local atmosphere: any = nil

local gui: ScreenGui? = nil
local topBar: Frame? = nil
local bottomBar: Frame? = nil
local box: Frame? = nil
local nameStrip: Frame? = nil
local nameLabel: TextLabel? = nil
local bodyLabel: TextLabel? = nil
local nextHint: TextLabel? = nil
local choiceStack: Frame? = nil
local choiceButtons: { TextButton } = {}
local choiceLabels: { TextLabel } = {}
local skipButton: TextButton? = nil
local skipFill: Frame? = nil
local skipLabel: TextLabel? = nil

local isOpen = false
local openToken = 0
local typing = false
local revealAll = false
local advanceEvent = Instance.new("BindableEvent")
local choiceEvent = Instance.new("BindableEvent")
local choosing: { Choice }? = nil
local lastBlip = 0
local hintTween: Tween? = nil
local promptsWereEnabled: boolean? = nil

local skippable = false
local onSkip: (() -> ())? = nil
local skipHeld = false
local skipHeldSince = 0
local skipConn: RBXScriptConnection? = nil

local function blip(speaker: Speaker)
	if speaker.Thought or not atmosphere or not atmosphere.PlaySfx then
		return
	end
	local now = os.clock()
	if now - lastBlip < BLIP_MIN_GAP then
		return
	end
	lastBlip = now
	local pitch = (speaker.Pitch or 1) * (0.97 + math.random() * 0.06)
	pcall(function()
		atmosphere:PlaySfx("SfxDialogTick", nil, pitch, 0.14, 0.11, true)
	end)
end

local function speakerName(speaker: Speaker): string
	local name = if speaker.Name then speaker.Name
		elseif speaker.Player then localPlayer.DisplayName
		elseif speaker.NameKey then i18n.Translate(speaker.NameKey)
		else ""
	if speaker.Thought then
		return i18n.Translate("story.thinking", { name = name })
	end
	return name
end

local function setHintVisible(visible: boolean)
	local hint = nextHint
	if not hint then
		return
	end
	if hintTween then
		hintTween:Cancel()
		hintTween = nil
	end
	hint.Visible = visible
	if visible then
		hint.TextTransparency = 0
		local tw = TweenService:Create(hint, TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			TextTransparency = 0.65,
		})
		hintTween = tw
		tw:Play()
	end
end

local function build()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartStoryDialogue")
	if old then
		old:Destroy()
	end
	table.clear(choiceButtons)
	table.clear(choiceLabels)

	local screen = Instance.new("ScreenGui")
	screen.Name = "MoonMartStoryDialogue"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.DisplayOrder = 40
	screen.Enabled = false
	screen.Parent = pg
	gui = screen

	-- Clicking anywhere goes on; Modal frees the mouse from first person while the box is up
	local catcher = Instance.new("TextButton")
	catcher.Name = "AdvanceCatcher"
	catcher.Size = UDim2.fromScale(1, 1)
	catcher.BackgroundTransparency = 1
	catcher.Text = ""
	catcher.AutoButtonColor = false
	catcher.Modal = true
	catcher.ZIndex = 1
	catcher.Parent = screen
	catcher.Activated:Connect(function()
		StoryDialogue.Advance()
	end)

	for _, which in ipairs({ "Top", "Bottom" }) do
		local bar = Instance.new("Frame")
		bar.Name = `Letterbox{which}`
		bar.AnchorPoint = Vector2.new(0, if which == "Top" then 0 else 1)
		bar.Position = UDim2.fromScale(0, if which == "Top" then 0 else 1)
		bar.Size = UDim2.fromScale(1, 0)
		bar.BackgroundColor3 = Color3.new(0, 0, 0)
		bar.BorderSizePixel = 0
		bar.ZIndex = 2
		bar.Parent = screen
		if which == "Top" then
			topBar = bar
		else
			bottomBar = bar
		end
	end

	local paper = Instance.new("Frame")
	paper.Name = "StoryBox"
	paper.AnchorPoint = Vector2.new(0.5, 1)
	paper.Position = UDim2.new(0.5, 0, 1, -22)
	paper.Size = UDim2.new(0.7, 0, 0, 150)
	paper.BackgroundColor3 = Theme.Color.DutyPaper
	paper.BackgroundTransparency = Theme.Alpha.Paper
	paper.BorderSizePixel = 0
	paper.Rotation = -0.4
	paper.Visible = false
	paper.ZIndex = 10
	paper.Parent = screen
	local sizeCap = Instance.new("UISizeConstraint")
	sizeCap.MinSize = Vector2.new(300, 120)
	sizeCap.MaxSize = Vector2.new(880, 190)
	sizeCap.Parent = paper
	Theme.Corner(paper, 2)
	Theme.SketchBorder(paper, Theme.Color.Ballpoint, 0.22, 13, 2)
	Theme.SketchCrosshatch(paper, "BottomLeft", Theme.Color.PencilDust, 0.78, 11)
	box = paper

	-- The speaker's name on a torn strip taped over the top edge
	local strip = Instance.new("Frame")
	strip.Name = "NameStrip"
	strip.Position = UDim2.fromOffset(26, -18)
	strip.AutomaticSize = Enum.AutomaticSize.X
	strip.Size = UDim2.fromOffset(0, 32)
	strip.ZIndex = 14
	strip.Parent = paper
	Theme.PaperStrip(strip, 3)
	nameStrip = strip
	local name = Instance.new("TextLabel")
	name.Name = "SpeakerName"
	name.AutomaticSize = Enum.AutomaticSize.X
	name.Size = UDim2.fromScale(0, 1)
	name.BackgroundTransparency = 1
	name.Font = Theme.Font.Printed
	name.TextSize = Theme.TextSize.Heading
	name.TextColor3 = Theme.Color.Ballpoint
	name.Text = ""
	name.ZIndex = 15
	name.Parent = strip
	local namePad = Instance.new("UIPadding")
	namePad.PaddingLeft = UDim.new(0, 14)
	namePad.PaddingRight = UDim.new(0, 14)
	namePad.Parent = name
	nameLabel = name

	local body = Instance.new("TextLabel")
	body.Name = "StoryLine"
	body.Position = UDim2.fromOffset(28, 26)
	body.Size = UDim2.new(1, -56, 1, -44)
	body.BackgroundTransparency = 1
	body.Font = Theme.Font.Printed
	body.TextSize = 20
	body.TextColor3 = Theme.Color.Ballpoint
	body.TextWrapped = true
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.TextYAlignment = Enum.TextYAlignment.Top
	body.Text = ""
	body.ZIndex = 12
	body.Parent = paper
	bodyLabel = body

	local hint = Instance.new("TextLabel")
	hint.Name = "NextHint"
	hint.AnchorPoint = Vector2.new(1, 1)
	hint.Position = UDim2.new(1, -14, 1, -6)
	hint.Size = UDim2.fromOffset(120, 22)
	hint.BackgroundTransparency = 1
	hint.FontFace = Theme.FontFace.HandBold
	hint.TextSize = Theme.TextSize.Body
	hint.TextColor3 = Theme.Color.PencilDust
	hint.TextXAlignment = Enum.TextXAlignment.Right
	hint.Text = i18n.Translate("story.next_hint")
	hint.Visible = false
	hint.ZIndex = 12
	hint.Parent = paper
	nextHint = hint

	-- Choice strips stack upward from the box's top-right corner
	local stack = Instance.new("Frame")
	stack.Name = "ChoiceStack"
	stack.AnchorPoint = Vector2.new(1, 1)
	stack.Position = UDim2.new(1, -8, 0, -26)
	stack.Size = UDim2.new(0.62, 0, 0, 3 * 50)
	stack.BackgroundTransparency = 1
	stack.Visible = false
	stack.ZIndex = 16
	stack.Parent = paper
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.VerticalAlignment = Enum.VerticalAlignment.Bottom
	list.HorizontalAlignment = Enum.HorizontalAlignment.Right
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 8)
	list.Parent = stack
	choiceStack = stack
	for idx = 1, MAX_CHOICES do
		local btn = Instance.new("TextButton")
		btn.Name = `StoryChoice_{idx}`
		btn.LayoutOrder = idx
		btn.Size = UDim2.new(1, 0, 0, 42)
		btn.AutoButtonColor = false
		btn.Text = ""
		btn.Visible = false
		btn.ZIndex = 17
		btn.Parent = stack
		Theme.PaperStrip(btn, idx + 5)
		local lbl = Instance.new("TextLabel")
		lbl.Name = "ChoiceText"
		lbl.Position = UDim2.fromOffset(14, 0)
		lbl.Size = UDim2.new(1, -24, 1, 0)
		lbl.BackgroundTransparency = 1
		lbl.FontFace = Theme.FontFace.HandBold
		lbl.TextSize = Theme.TextSize.Lead
		lbl.TextScaled = true
		lbl.TextWrapped = true
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.TextColor3 = Theme.Color.Ballpoint
		lbl.Text = ""
		lbl.ZIndex = 18
		lbl.Parent = btn
		local cap = Instance.new("UITextSizeConstraint")
		cap.MaxTextSize = Theme.TextSize.Lead
		cap.MinTextSize = 12
		cap.Parent = lbl
		btn.MouseEnter:Connect(function()
			lbl.TextColor3 = Theme.Color.DriedBlood
		end)
		btn.MouseLeave:Connect(function()
			lbl.TextColor3 = Theme.Color.Ballpoint
		end)
		btn.Activated:Connect(function()
			StoryDialogue.PickChoice(idx)
		end)
		table.insert(choiceButtons, btn)
		table.insert(choiceLabels, lbl)
	end

	-- Replays only: hold to skip the whole cutscene
	local skip = Instance.new("TextButton")
	skip.Name = "HoldToSkip"
	skip.AnchorPoint = Vector2.new(1, 1)
	skip.Position = UDim2.new(1, -18, 1, -12)
	skip.Size = UDim2.fromOffset(230, 30)
	skip.BackgroundTransparency = 1
	skip.AutoButtonColor = false
	skip.Text = ""
	skip.Visible = false
	skip.ZIndex = 20
	skip.Parent = screen
	local skipText = Instance.new("TextLabel")
	skipText.Name = "SkipText"
	skipText.Size = UDim2.new(1, 0, 1, -4)
	skipText.BackgroundTransparency = 1
	skipText.Font = Theme.Font.Machine
	skipText.TextSize = Theme.TextSize.Caption
	skipText.TextColor3 = Theme.Color.TubeMuted
	skipText.TextXAlignment = Enum.TextXAlignment.Right
	skipText.Text = i18n.Translate("story.hold_skip")
	skipText.ZIndex = 21
	skipText.Parent = skip
	skipLabel = skipText
	local track = Instance.new("Frame")
	track.Name = "SkipTrack"
	track.AnchorPoint = Vector2.new(1, 1)
	track.Position = UDim2.fromScale(1, 1)
	track.Size = UDim2.new(1, 0, 0, 2)
	track.BackgroundColor3 = Theme.Color.TubeLight
	track.BackgroundTransparency = 0.8
	track.BorderSizePixel = 0
	track.ZIndex = 21
	track.Parent = skip
	local fill = Instance.new("Frame")
	fill.Name = "SkipFill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = Theme.Color.TubeLight
	fill.BorderSizePixel = 0
	fill.ZIndex = 22
	fill.Parent = track
	skipFill = fill
	skip.MouseButton1Down:Connect(function()
		StoryDialogue.SetSkipHeld(true)
	end)
	skip.MouseButton1Up:Connect(function()
		StoryDialogue.SetSkipHeld(false)
	end)
	skip.MouseLeave:Connect(function()
		StoryDialogue.SetSkipHeld(false)
	end)

	i18n.OnLocaleChanged(function()
		if nextHint then
			nextHint.Text = i18n.Translate("story.next_hint")
		end
		if skipLabel then
			skipLabel.Text = i18n.Translate("story.hold_skip")
		end
	end)
end

local function ensureBuilt(): boolean
	if not gui or not gui.Parent then
		build()
	end
	return gui ~= nil
end

local function bindInput()
	ContextActionService:BindActionAtPriority(ACTION_ADVANCE, function(_, state: Enum.UserInputState)
		if state == Enum.UserInputState.Begin then
			StoryDialogue.Advance()
		end
		return Enum.ContextActionResult.Sink
	end, false, ACTION_PRIORITY, Enum.KeyCode.E, Enum.KeyCode.Return, Enum.KeyCode.KeypadEnter, Enum.KeyCode.ButtonA)
	ContextActionService:BindActionAtPriority(ACTION_SKIP, function(_, state: Enum.UserInputState)
		if not skippable then
			return Enum.ContextActionResult.Pass
		end
		if state == Enum.UserInputState.Begin then
			StoryDialogue.SetSkipHeld(true)
		elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
			StoryDialogue.SetSkipHeld(false)
		end
		return Enum.ContextActionResult.Sink
	end, false, ACTION_PRIORITY, Enum.KeyCode.Space, Enum.KeyCode.ButtonB)
end

local function unbindInput()
	ContextActionService:UnbindAction(ACTION_ADVANCE)
	ContextActionService:UnbindAction(ACTION_SKIP)
	ContextActionService:UnbindAction(ACTION_CHOICE)
end

local function setChoicesVisible(choices: { Choice }?)
	local stack = choiceStack
	if not stack then
		return
	end
	for idx, btn in ipairs(choiceButtons) do
		local c = if choices then choices[idx] else nil
		btn.Visible = c ~= nil
		choiceLabels[idx].Text = if c then `{idx}. {c.Text}` else ""
		choiceLabels[idx].TextColor3 = Theme.Color.Ballpoint
	end
	stack.Visible = choices ~= nil and #choices > 0
	if choices and #choices > 0 then
		ContextActionService:BindActionAtPriority(ACTION_CHOICE, function(_, state: Enum.UserInputState, input: InputObject)
			if state ~= Enum.UserInputState.Begin then
				return Enum.ContextActionResult.Sink
			end
			local k = input.KeyCode
			local idx = if k == Enum.KeyCode.One or k == Enum.KeyCode.KeypadOne then 1
				elseif k == Enum.KeyCode.Two or k == Enum.KeyCode.KeypadTwo then 2
				elseif k == Enum.KeyCode.Three or k == Enum.KeyCode.KeypadThree then 3
				else 0
			if idx > 0 then
				StoryDialogue.PickChoice(idx)
			end
			return Enum.ContextActionResult.Sink
		end, false, ACTION_PRIORITY, Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three,
			Enum.KeyCode.KeypadOne, Enum.KeyCode.KeypadTwo, Enum.KeyCode.KeypadThree)
		if GuiService:IsTenFootInterface() or (choiceButtons[1] and choiceButtons[1].Visible and GuiService.SelectedObject ~= nil) then
			GuiService.SelectedObject = choiceButtons[1]
		end
	else
		ContextActionService:UnbindAction(ACTION_CHOICE)
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(stack) then
			GuiService.SelectedObject = nil
		end
	end
end

-- Shows the letterbox (and the box from the first line on). Safe to call when already open.
function StoryDialogue.Open(opts: { Letterbox: boolean? }?)
	if not ensureBuilt() then
		return
	end
	local screen = gui :: ScreenGui
	local useBars = not (opts and opts.Letterbox == false)
	if not isOpen then
		isOpen = true
		openToken += 1
		screen.Enabled = true
		if box then
			box.Visible = false
		end
		bindInput()
		if promptsWereEnabled == nil then
			promptsWereEnabled = ProximityPromptService.Enabled
		end
		ProximityPromptService.Enabled = false
	end
	for _, bar in ipairs({ topBar, bottomBar }) do
		if bar then
			TweenService:Create(bar, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = UDim2.fromScale(1, if useBars then BAR_SCALE else 0),
			}):Play()
		end
	end
end

-- Hides everything and releases any Say/Choose still waiting (they return false / nil)
function StoryDialogue.Close()
	if not isOpen then
		return
	end
	isOpen = false
	openToken += 1
	local myToken = openToken
	typing = false
	choosing = nil
	setChoicesVisible(nil)
	setHintVisible(false)
	unbindInput()
	StoryDialogue.SetSkippable(false)
	if promptsWereEnabled ~= nil then
		ProximityPromptService.Enabled = promptsWereEnabled
		promptsWereEnabled = nil
	end
	if box then
		box.Visible = false
	end
	for _, bar in ipairs({ topBar, bottomBar }) do
		if bar then
			TweenService:Create(bar, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Size = UDim2.fromScale(1, 0),
			}):Play()
		end
	end
	task.delay(0.36, function()
		if myToken == openToken and not isOpen and gui then
			gui.Enabled = false
		end
	end)
	advanceEvent:Fire()
	choiceEvent:Fire(nil)
end

function StoryDialogue.IsOpen(): boolean
	return isOpen
end

-- Hides the box between lines (e.g. while the scene walks on); the letterbox stays. The next Say shows it again.
function StoryDialogue.HideBox()
	if typing then
		revealAll = true
	end
	setChoicesVisible(nil)
	setHintVisible(false)
	if box then
		box.Visible = false
	end
end

-- E / Enter / click / tap / gamepad A: finish the typing first, then go on
function StoryDialogue.Advance()
	if not isOpen or choosing ~= nil then
		return
	end
	if typing then
		revealAll = true
		return
	end
	advanceEvent:Fire()
end

function StoryDialogue.PickChoice(idx: number)
	local list = choosing
	if not isOpen or not list then
		return
	end
	local c = list[idx]
	if not c then
		return
	end
	choosing = nil
	if atmosphere and atmosphere.PlayUiClick then
		pcall(function()
			atmosphere:PlayUiClick()
		end)
	end
	setChoicesVisible(nil)
	choiceEvent:Fire(c.Id)
end

-- Types one line and waits for the player (or opts.AutoAdvance seconds). Returns false if the box closed meanwhile.
function StoryDialogue.Say(speaker: Speaker, text: string, opts: { AutoAdvance: number?, NoWait: boolean? }?): boolean
	if not isOpen then
		StoryDialogue.Open()
	end
	local paper, name, body, strip = box, nameLabel, bodyLabel, nameStrip
	if not paper or not name or not body or not strip then
		return false
	end
	local myToken = openToken
	setChoicesVisible(nil)
	setHintVisible(false)

	local thought = speaker.Thought == true
	name.Text = speakerName(speaker)
	name.Font = if thought then Theme.Font.Hand else Theme.Font.Printed
	name.TextColor3 = if thought then Theme.Color.PaperInkMuted else Theme.Color.Ballpoint
	strip.Visible = name.Text ~= ""
	body.Font = if thought then Theme.Font.Hand else Theme.Font.Printed
	body.TextSize = if thought then 21 else 20
	body.TextColor3 = if thought then Theme.Color.PaperInkMuted else Theme.Color.Ballpoint
	body.Text = ""
	paper.Visible = true

	-- Type letter by letter (by grapheme, so Thai vowels and tone marks land together with their consonant)
	typing = true
	revealAll = false
	local shown = 0
	for first, last in utf8.graphemes(text) do
		if myToken ~= openToken or not isOpen then
			typing = false
			return false
		end
		if revealAll then
			break
		end
		shown = last
		body.Text = string.sub(text, 1, last)
		local ch = string.sub(text, first, last)
		if ch ~= " " then
			blip(speaker)
		end
		task.wait(CHAR_SECONDS + (PAUSE_SECONDS[ch] or 0))
	end
	if shown < #text then
		body.Text = text
	end
	typing = false
	revealAll = false
	if myToken ~= openToken or not isOpen then
		return false
	end
	if opts and opts.NoWait then
		return true
	end
	if opts and opts.AutoAdvance then
		local untilClock = os.clock() + opts.AutoAdvance
		while os.clock() < untilClock and myToken == openToken and isOpen do
			task.wait(0.05)
		end
		return myToken == openToken and isOpen
	end
	setHintVisible(true)
	advanceEvent.Event:Wait()
	setHintVisible(false)
	if atmosphere and atmosphere.PlayUiClick and myToken == openToken and isOpen then
		pcall(function()
			atmosphere:PlayUiClick()
		end)
	end
	return myToken == openToken and isOpen
end

-- Shows up to 3 choices (optionally after a line) and returns the picked Id, or nil if the box closed meanwhile
function StoryDialogue.Choose(choices: { Choice }, opts: { Speaker: Speaker?, Text: string? }?): string?
	if not isOpen then
		StoryDialogue.Open()
	end
	if opts and opts.Speaker and opts.Text then
		if not StoryDialogue.Say(opts.Speaker, opts.Text, { NoWait = true }) then
			return nil
		end
	end
	local paper = box
	if not isOpen or not paper or not choiceStack then
		return nil
	end
	local myToken = openToken
	local list: { Choice } = {}
	for i = 1, math.min(#choices, MAX_CHOICES) do
		table.insert(list, choices[i])
	end
	if #list == 0 then
		return nil
	end
	-- A standalone choice can follow HideBox(), which also hides the choice stack's parent.
	if not (opts and opts.Speaker and opts.Text) then
		if bodyLabel then
			bodyLabel.Text = ""
		end
		if nameStrip then
			nameStrip.Visible = false
		end
	end
	paper.Visible = true
	setHintVisible(false)
	choosing = list
	setChoicesVisible(list)
	local picked = choiceEvent.Event:Wait()
	if myToken ~= openToken or not isOpen then
		return nil
	end
	return if type(picked) == "string" then picked else nil
end

-- Replays: hold Space / gamepad B (or press and hold the hint) for a second to run onSkip
function StoryDialogue.SetSkippable(enabled: boolean, callback: (() -> ())?)
	skippable = enabled
	onSkip = if enabled then callback else nil
	skipHeld = false
	if skipButton == nil and gui then
		skipButton = gui:FindFirstChild("HoldToSkip") :: TextButton?
	end
	if skipButton then
		skipButton.Visible = enabled
	end
	if skipFill then
		skipFill.Size = UDim2.fromScale(0, 1)
	end
	if skipConn then
		skipConn:Disconnect()
		skipConn = nil
	end
	if not enabled then
		return
	end
	skipConn = RunService.RenderStepped:Connect(function()
		local fill = skipFill
		if not fill then
			return
		end
		if not skipHeld then
			fill.Size = UDim2.fromScale(0, 1)
			return
		end
		local t = math.clamp((os.clock() - skipHeldSince) / SKIP_HOLD_SECONDS, 0, 1)
		fill.Size = UDim2.fromScale(t, 1)
		if t >= 1 then
			skipHeld = false
			local cb = onSkip
			StoryDialogue.SetSkippable(false)
			if cb then
				task.spawn(cb)
			end
		end
	end)
end

function StoryDialogue.SetSkipHeld(held: boolean)
	if not skippable then
		return
	end
	if held and not skipHeld then
		skipHeldSince = os.clock()
	end
	skipHeld = held
end

function StoryDialogue.Attach(atmosphereController: any)
	atmosphere = atmosphereController
	ensureBuilt()
end

return StoryDialogue
