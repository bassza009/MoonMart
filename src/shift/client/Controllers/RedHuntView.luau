--!strict
--[[
	Moon Mart — client side of the red-light Shift Haunter hunt (docs/12 C; server: RedLightHunt.luau)
	  * Draws the hunting Haunter from its replicated attributes (HuntAnchor / HuntClip / HuntClipStart /
	    HuntVisible), smoothing the 10 Hz anchor, looping Walk/Run, with heavy footsteps.
	  * Eyes under the centre clock while it's after YOU: darting eyes = curious (keep still), red eyes "!" = chase.
	  * The red "กฎร้านเปลี่ยนแล้ว" banner, then the temporary rules swap in with an ink-smear ("ink running when wet")
	    on the in-store rule board (right away), the rulebook (first open; at once if it's open) and the to-do
	    list's event row (first open). Everything reverts when the red light ends.
	  * docs/22 B: the board and the book keep their own rules, smudged (fake blur), with the red rules written over
	    them on the board and above them in the book, at the book's own inset.
]]

local CollectionService = game:GetService("CollectionService")
local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Haunter = require(Shared.ShiftHaunter)
local Theme = require(Shared.UI.Theme)
local i18n = require(Shared.i18n)
local RulebookSections = require(Shared.UI.RulebookSections)

local View = {}

local TAG = "MoonMartRedHunter"
local CLIP_LENGTH = { Walk = 1.25, Run = 0.62, IdleSeated = 3 } -- docs/18: IdleStanding loops inside Haunter.Pose (breaths + twitch); Scream plays once
local INK_WET = Color3.fromRGB(96, 10, 12)
local RULE_RED = Theme.Color.DriedBlood
local RULE_RED_NOTE = Color3.fromRGB(122, 30, 30)

local localPlayer = Players.LocalPlayer
local atmosphere: any = nil
local rulebook: any = nil
local todo: any = nil

type HunterView = {
	Rig: Haunter.Rig,
	Shown: CFrame?,
	LastPhase: number,
	Hidden: boolean,
}
local hunters: { [Model]: HunterView } = {}

-- ------------------------------------------------------------------ ink smear
-- Wet ink runs down over `host` (drips + a dark wash), then `onSwap` replaces the text and the ink fades.
local function inkSmear(host: GuiObject, onSwap: (() -> ())?)
	local overlay = Instance.new("Frame")
	overlay.Name = "InkSmear"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundTransparency = 1
	overlay.ClipsDescendants = true
	overlay.ZIndex = 40
	overlay.Parent = host
	local wash = Instance.new("Frame")
	wash.Size = UDim2.fromScale(1, 1)
	wash.BackgroundColor3 = INK_WET
	wash.BackgroundTransparency = 1
	wash.BorderSizePixel = 0
	wash.ZIndex = 40
	wash.Parent = overlay
	local drips: { Frame } = {}
	local rng = Random.new()
	for _ = 1, 18 do
		local d = Instance.new("Frame")
		d.BackgroundColor3 = INK_WET
		d.BackgroundTransparency = rng:NextNumber(0.05, 0.3)
		d.BorderSizePixel = 0
		d.AnchorPoint = Vector2.new(0.5, 0)
		d.Position = UDim2.new(rng:NextNumber(0.02, 0.98), 0, rng:NextNumber(-0.05, 0.35), 0)
		d.Size = UDim2.new(rng:NextNumber(0.008, 0.028), 0, 0, 0)
		d.ZIndex = 41
		Theme.Round(d)
		local grad = Instance.new("UIGradient")
		grad.Rotation = 90
		grad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.35),
			NumberSequenceKeypoint.new(0.85, 0),
			NumberSequenceKeypoint.new(1, 0),
		})
		grad.Parent = d
		d.Parent = overlay
		table.insert(drips, d)
		TweenService:Create(d, TweenInfo.new(rng:NextNumber(0.6, 1.1), Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Size = UDim2.new(d.Size.X.Scale, 0, rng:NextNumber(0.45, 1.05), 0),
		}):Play()
	end
	TweenService:Create(wash, TweenInfo.new(0.9, Enum.EasingStyle.Sine), { BackgroundTransparency = 0.22 }):Play()
	task.delay(1.0, function()
		if onSwap then
			onSwap()
		end
		TweenService:Create(wash, TweenInfo.new(0.7, Enum.EasingStyle.Sine), { BackgroundTransparency = 1 }):Play()
		for _, d in ipairs(drips) do
			TweenService:Create(d, TweenInfo.new(0.8, Enum.EasingStyle.Sine), { BackgroundTransparency = 1 }):Play()
		end
		task.delay(0.9, function()
			overlay:Destroy()
		end)
	end)
end

local function ruleLines(): { { Title: string, Desc: string } }
	local out = {}
	for i = 1, 4 do
		table.insert(out, { Title = i18n.Translate(`redhunt.rule.{i}.title`), Desc = i18n.Translate(`redhunt.rule.{i}.desc`) })
	end
	return out
end

-- A column of the 4 temporary rules in red ink (used on the rule board and in the rulebook)
type ListOpts = {
	TitleSize: number,
	DescSize: number,
	TextX: number, -- left inset of the writing
	NumberX: number?, -- the rule number sits in the margin at this x, like the book's own rules (nil: "1. " before the title)
	RightPad: number,
	TopPad: number,
	Gap: number,
	Paper: Color3?, -- a sheet behind the list (nil: see-through)
}

local function redLabel(parent: GuiObject, name: string, order: number, text: string, face: Font, size: number, color: Color3): TextLabel
	local t = Instance.new("TextLabel")
	t.Name = name
	t.LayoutOrder = order
	t.Size = UDim2.new(1, 0, 0, size + 4)
	t.AutomaticSize = Enum.AutomaticSize.Y
	t.BackgroundTransparency = 1
	t.FontFace = face
	t.TextSize = size
	t.TextColor3 = color
	t.TextXAlignment = Enum.TextXAlignment.Left
	t.TextYAlignment = Enum.TextYAlignment.Top
	t.TextWrapped = true
	t.Text = text
	t.ZIndex = 31
	t.Parent = parent
	return t
end

local function buildRuleList(parent: GuiObject, o: ListOpts): Frame
	local list = Instance.new("Frame")
	list.Name = "RedHuntRuleList"
	list.Size = UDim2.fromScale(1, 1)
	list.BackgroundTransparency = if o.Paper then 0 else 1
	list.BackgroundColor3 = o.Paper or Color3.new(1, 1, 1)
	list.BorderSizePixel = 0
	list.ZIndex = 30
	list.Parent = parent
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, o.TextX)
	pad.PaddingRight = UDim.new(0, o.RightPad)
	pad.PaddingTop = UDim.new(0, o.TopPad)
	pad.PaddingBottom = UDim.new(0, o.TopPad)
	pad.Parent = list
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, o.Gap)
	layout.Parent = list
	redLabel(list, "Header", 0, i18n.Translate("redhunt.rules_header"), Theme.FontFace.HandBold, o.TitleSize + 2, RULE_RED)
	for i, r in ipairs(ruleLines()) do
		local rule = Instance.new("Frame")
		rule.Name = `RedRule_{i}`
		rule.LayoutOrder = i
		rule.Size = UDim2.fromScale(1, 0)
		rule.AutomaticSize = Enum.AutomaticSize.Y
		rule.BackgroundTransparency = 1
		rule.ZIndex = 30
		rule.Parent = list
		local ruleLayout = Instance.new("UIListLayout")
		ruleLayout.SortOrder = Enum.SortOrder.LayoutOrder
		ruleLayout.Parent = rule
		local title = redLabel(rule, `RuleTitle_{i}`, 1, if o.NumberX then r.Title else `{i}. {r.Title}`, Theme.FontFace.HandBold, o.TitleSize, RULE_RED)
		redLabel(rule, `RuleDesc_{i}`, 2, r.Desc, Theme.FontFace.Hand, o.DescSize, RULE_RED_NOTE)
		if o.NumberX then
			-- docs/22 B1: the number in the red margin and the words at the book's own inset, like its other rules
			local num = Instance.new("TextLabel")
			num.Name = "RuleNumber"
			num.Position = UDim2.fromOffset(o.NumberX - o.TextX, 0)
			num.Size = UDim2.new(0, math.max(16, o.TextX - o.NumberX - 6), 1, 0)
			num.BackgroundTransparency = 1
			num.FontFace = Theme.FontFace.HandBold
			num.TextSize = o.TitleSize
			num.TextColor3 = RULE_RED
			num.TextXAlignment = Enum.TextXAlignment.Left
			num.TextYAlignment = Enum.TextYAlignment.Top
			num.Text = tostring(i)
			num.ZIndex = 31
			num.Parent = title
		end
	end
	return list
end

-- ------------------------------------------------------------------ fake blur (docs/22 B2)
-- Roblox can't blur text, so a smudged rule is its own text faded, with faint copies nudged a pixel or two around
-- it. `step` scales the nudge to the surface (1 = the rulebook's pixels).
local BLUR_NUDGES = { Vector2.new(-1, 0), Vector2.new(1, 0.5), Vector2.new(0, -1), Vector2.new(0.5, 1) }
local BLUR_ATTR = "RedHuntBlurAlpha"

local function blurLabel(lbl: TextLabel, mainAlpha: number, copyAlpha: number, step: number)
	if lbl:GetAttribute(BLUR_ATTR) ~= nil or lbl.Text == "" then
		return
	end
	lbl:SetAttribute(BLUR_ATTR, lbl.TextTransparency)
	for _, n in ipairs(BLUR_NUDGES) do
		local c = Instance.new("TextLabel")
		c.Name = "RedHuntBlur"
		c.BackgroundTransparency = 1
		c.Position = UDim2.fromOffset(math.round(n.X * step), math.round(n.Y * step))
		c.Size = UDim2.fromScale(1, 1)
		c.FontFace = lbl.FontFace
		c.TextSize = lbl.TextSize
		c.TextScaled = lbl.TextScaled
		c.TextColor3 = lbl.TextColor3
		c.TextXAlignment = lbl.TextXAlignment
		c.TextYAlignment = lbl.TextYAlignment
		c.TextWrapped = lbl.TextWrapped
		c.TextTruncate = lbl.TextTruncate
		c.LineHeight = lbl.LineHeight
		c.RichText = lbl.RichText
		c.Text = lbl.Text
		c.TextTransparency = copyAlpha
		c.ZIndex = lbl.ZIndex
		c.Parent = lbl
	end
	lbl.TextTransparency = mainAlpha
end

local function unblurLabels(root: Instance)
	for _, d in ipairs(root:GetDescendants()) do
		if d.Name == "RedHuntBlur" then
			d:Destroy()
		elseif d:IsA("TextLabel") then
			local alpha = d:GetAttribute(BLUR_ATTR)
			if type(alpha) == "number" then
				d.TextTransparency = alpha
				d:SetAttribute(BLUR_ATTR, nil)
			end
		end
	end
end

-- inkSmear on a list: its own layout would stack the overlay like another row, so run it on a cover laid over it
local function inkSmearOver(target: GuiObject, onSwap: (() -> ())?)
	local parent = target.Parent
	if not (parent and parent:IsA("GuiObject")) then
		if onSwap then
			onSwap()
		end
		return
	end
	local cover = Instance.new("Frame")
	cover.Name = "InkSmearCover"
	cover.AnchorPoint = target.AnchorPoint
	cover.Position = target.Position
	cover.Size = target.Size
	cover.BackgroundTransparency = 1
	cover.ZIndex = 40
	cover.Parent = parent
	inkSmear(cover, onSwap)
	task.delay(2.2, function()
		cover:Destroy()
	end)
end

-- ------------------------------------------------------------------ rule surfaces
local boardHost: GuiObject? = nil -- the board paper the red rules are on
local boardGui: SurfaceGui? = nil -- only for a board without its own rules gui (the red sheet fallback)
local rulebookOn = false -- the red rules are in force for the rulebook
local rulebookShown = false -- ...and the ink has run in the book: red list showing, the book's own rules smudged
local rulebookConn: RBXScriptConnection? = nil
local rulebookApplyQueued = false
local rulebookSmearPending = false
local todoSmearPending = false

local function boardFace(part: BasePart): Enum.NormalId
	-- The face that looks into the store (the board hangs on the wall behind the counter, facing -Z)
	local best, bestDot = Enum.NormalId.Front, -math.huge
	for _, n in ipairs(Enum.NormalId:GetEnumItems()) do
		local dot = part.CFrame:VectorToWorldSpace(Vector3.FromNormalId(n)):Dot(Vector3.new(0, 0, -1))
		if dot > bestDot then
			best, bestDot = n, dot
		end
	end
	return best
end

local function findBoard(): BasePart?
	for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.RuleBoard)) do
		if inst:IsA("BasePart") and inst:IsDescendantOf(workspace) then
			return inst
		elseif inst:IsA("Model") and inst:IsDescendantOf(workspace) then
			local p = inst:FindFirstChildWhichIsA("BasePart", true)
			if p then
				return p
			end
		end
	end
	return nil
end

-- The store's own board (saved in the place): RulesBoardGui > paper Frame > red header + a list Frame of the 13 rules
local function boardRulesGui(board: BasePart): (Frame?, Frame?)
	local gui = board:FindFirstChild("RulesBoardGui") or board:FindFirstChildWhichIsA("SurfaceGui")
	local paper = if gui then gui:FindFirstChildWhichIsA("Frame") else nil
	if not paper then
		return nil, nil
	end
	for _, ch in ipairs(paper:GetChildren()) do
		if ch:IsA("Frame") and ch:FindFirstChildWhichIsA("UIListLayout") then
			return paper :: Frame, ch
		end
	end
	return nil, nil
end

local function showBoardRules()
	local board = findBoard()
	if not board then
		return
	end
	local paper, rules = boardRulesGui(board)
	if paper and rules then
		-- docs/22 B3: the board keeps its 13 rules in place, smudged, and the red ones are written over them
		boardHost = paper
		inkSmear(paper, function()
			if boardHost ~= paper or not rules.Parent then
				return
			end
			for _, lbl in ipairs(rules:GetChildren()) do
				if lbl:IsA("TextLabel") then
					blurLabel(lbl, 0.72, 0.86, 3)
				end
			end
			local over = Instance.new("Frame")
			over.Name = "RedHuntOver"
			over.AnchorPoint = rules.AnchorPoint
			over.Position = rules.Position
			over.Size = rules.Size
			over.BackgroundTransparency = 1
			over.ZIndex = 30
			over.Parent = paper
			buildRuleList(over, { TitleSize = 38, DescSize = 28, TextX = 6, RightPad = 6, TopPad = 6, Gap = 30 })
		end)
		return
	end
	-- A board without its own rules gui: a red sheet over it
	local gui = Instance.new("SurfaceGui")
	gui.Name = "RedHuntRuleBoard"
	gui.Adornee = board
	gui.Face = boardFace(board)
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 60
	gui.LightInfluence = 0.6
	gui.ResetOnSpawn = false
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	boardGui = gui
	local host = Instance.new("Frame")
	host.Name = "Host"
	host.Size = UDim2.fromScale(1, 1)
	host.BackgroundTransparency = 1
	host.Parent = gui
	boardHost = host
	-- The old rules run first, then the new ones are there in red
	inkSmear(host, function()
		if boardHost == host and gui.Parent then
			buildRuleList(host, { TitleSize = 22, DescSize = 15, TextX = 10, RightPad = 10, TopPad = 6, Gap = 2, Paper = Color3.fromRGB(232, 224, 205) })
		end
	end)
end

local function findRulesScroll(): ScrollingFrame?
	-- The duty book's rules page (RulebookUIController); the title notebook has a "RulesScroll" of its own
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local modal = if pg then pg:FindFirstChild("RulebookModal", true) else nil
	local scroll = if modal then modal:FindFirstChild("RulesScroll") else nil
	return if scroll and scroll:IsA("ScrollingFrame") then scroll else nil
end

-- Puts the red rules into the book: the list on top (shown once the ink has run), the book's own rules smudged and
-- rule 9 struck through. Safe to run again: the book redraws its page (language, the hourly state sync), and that
-- wipes all of it.
local function applyRulebookRules()
	if not rulebookOn then
		return
	end
	local scroll = findRulesScroll()
	if not scroll then
		return
	end
	local frame = scroll:FindFirstChild("RedHuntRules")
	if not (frame and frame:IsA("GuiObject")) then
		local m = RulebookSections.DutyBookMetrics
		local f = Instance.new("Frame")
		f.Name = "RedHuntRules"
		f.LayoutOrder = -100
		f.Size = UDim2.new(1, -8, 0, 0) -- as wide as the book's own rule rows
		f.AutomaticSize = Enum.AutomaticSize.Y
		f.BackgroundTransparency = 1
		f.ZIndex = 13
		f.Parent = scroll
		local list = buildRuleList(f, { TitleSize = m.TitleSize, DescSize = Theme.TextSize.Body, TextX = m.TextX, NumberX = m.NumberX, RightPad = 8, TopPad = 6, Gap = 4 })
		list.Size = UDim2.fromScale(1, 0)
		list.AutomaticSize = Enum.AutomaticSize.Y
		frame = f
	end
	local redFrame = frame :: GuiObject
	redFrame.Visible = rulebookShown
	if not rulebookShown then
		return
	end
	for _, row in ipairs(scroll:GetChildren()) do
		if row:IsA("Frame") and string.match(row.Name, "^RuleRow_%d+$") then
			for _, lbl in ipairs(row:GetChildren()) do
				if lbl:IsA("TextLabel") then
					blurLabel(lbl, 0.5, 0.8, 2)
				end
			end
		end
	end
	-- Rule 9 (counter) is paused: struck through in red, over the smudge
	local row9 = scroll:FindFirstChild("RuleRow_9")
	local title9 = if row9 then row9:FindFirstChild("RuleTitle") else nil
	if title9 and title9:IsA("GuiObject") and not title9:FindFirstChild("RedHuntPaused") then
		local line = Instance.new("Frame")
		line.Name = "RedHuntPaused"
		line.AnchorPoint = Vector2.new(0, 0.5)
		line.Position = UDim2.fromScale(0, 0.55)
		line.Size = UDim2.new(0.8, 0, 0, 2)
		line.BackgroundColor3 = RULE_RED
		line.BorderSizePixel = 0
		line.ZIndex = 20
		line.Parent = title9
	end
end

local function queueRulebookApply()
	if rulebookApplyQueued then
		return
	end
	rulebookApplyQueued = true
	task.defer(function() -- after the book has put back all its rows
		rulebookApplyQueued = false
		applyRulebookRules()
	end)
end

local function showRulebookRules()
	rulebookOn = true
	rulebookShown = false
	applyRulebookRules()
	local scroll = findRulesScroll()
	if scroll and not rulebookConn then
		rulebookConn = scroll.ChildAdded:Connect(function(child)
			if string.match(child.Name, "^RuleRow_") then
				queueRulebookApply()
			end
		end)
	end
	rulebookSmearPending = true
end

local function hideRules()
	local host = boardHost
	boardHost = nil
	if host and host.Parent then
		-- The red ink runs off again and the board's own rules come back into focus
		inkSmear(host, function()
			for _, name in ipairs({ "RedHuntOver", "RedHuntRuleList" }) do
				local ch = host:FindFirstChild(name)
				if ch then
					ch:Destroy()
				end
			end
			unblurLabels(host)
		end)
	end
	if boardGui then
		local gui = boardGui
		boardGui = nil
		task.delay(2.2, function()
			gui:Destroy()
		end)
	end
	rulebookOn = false
	rulebookShown = false
	if rulebookConn then
		rulebookConn:Disconnect()
		rulebookConn = nil
	end
	local scroll = findRulesScroll()
	if scroll then
		local frame = scroll:FindFirstChild("RedHuntRules")
		if frame then
			frame:Destroy()
		end
		for _, d in ipairs(scroll:GetDescendants()) do
			if d.Name == "RedHuntPaused" then
				d:Destroy()
			end
		end
		unblurLabels(scroll)
	end
	rulebookSmearPending = false
	todoSmearPending = false
end

local function pollRuleSmears()
	if rulebookSmearPending and rulebook and rulebook.IsRulebookOpen and rulebook:IsRulebookOpen() then
		rulebookSmearPending = false
		local scroll = findRulesScroll()
		local modal = if scroll then scroll.Parent else nil
		if scroll and modal and modal:IsA("GuiObject") then
			task.delay(0.3, function() -- let the book finish opening
				inkSmearOver(scroll, function()
					if rulebookOn then
						rulebookShown = true
						applyRulebookRules()
					end
					scroll.CanvasPosition = Vector2.zero
				end)
			end)
		elseif rulebookOn then
			rulebookShown = true
			applyRulebookRules()
		end
	end
	if todoSmearPending and todo and todo.IsOpen and todo:IsOpen() then
		todoSmearPending = false
		local pg = localPlayer:FindFirstChild("PlayerGui")
		local row = if pg then pg:FindFirstChild("TodoRow_7", true) else nil
		if row and row:IsA("GuiObject") then
			task.delay(0.25, function()
				inkSmear(row, nil)
			end)
		end
	end
end

-- ------------------------------------------------------------------ banner + eyes
local CURIOUS_CELL_W = 340
local CURIOUS_CELL_H = 170
local CURIOUS_SCAN_STEPS: { { Frame: number, Dur: number } } = {
	{ Frame = 0, Dur = 0.34 },
	{ Frame = 1, Dur = 0.05 },
	{ Frame = 2, Dur = 0.22 },
	{ Frame = 3, Dur = 0.05 },
	{ Frame = 4, Dur = 0.36 },
	{ Frame = 3, Dur = 0.05 },
	{ Frame = 2, Dur = 0.06 },
	{ Frame = 1, Dur = 0.05 },
	{ Frame = 0, Dur = 0.24 },
	{ Frame = 5, Dur = 0.05 },
	{ Frame = 6, Dur = 0.22 },
	{ Frame = 7, Dur = 0.05 },
	{ Frame = 8, Dur = 0.36 },
	{ Frame = 7, Dur = 0.05 },
	{ Frame = 6, Dur = 0.06 },
	{ Frame = 5, Dur = 0.05 },
}

local hudGui: ScreenGui? = nil
local eyesFrame: Frame? = nil
local eyesLabel: TextLabel? = nil
local curiousEyeImg: ImageLabel? = nil
local chaseEyeGroup: Frame? = nil
local chaseIrisImg: ImageLabel? = nil

local function setCuriousEyeFrame(frameIndex: number)
	if not curiousEyeImg then
		return
	end
	local col = frameIndex % 3
	local row = math.floor(frameIndex / 3)
	curiousEyeImg.ImageRectOffset = Vector2.new(col * CURIOUS_CELL_W, row * CURIOUS_CELL_H)
end

local function buildHud()
	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartRedHunt"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 9
	gui.IgnoreGuiInset = false
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	hudGui = gui

	-- Under the centre clock (RulebookUIController's ShiftTimeHud: top 12, 86 tall)
	local eyes = Instance.new("Frame")
	eyes.Name = "HuntEyes"
	eyes.AnchorPoint = Vector2.new(0.5, 0)
	eyes.Position = UDim2.new(0.5, 0, 0, 102)
	eyes.Size = UDim2.fromOffset(176, 94)
	eyes.BackgroundTransparency = 1
	eyes.Visible = false
	eyes.Parent = gui
	eyesFrame = eyes

	-- State 1 ("Curious"): 3x3 sprite sheet of almond eye scanning left/center/right with corner clipping
	local cImg = Instance.new("ImageLabel")
	cImg.Name = "CuriousEye"
	cImg.AnchorPoint = Vector2.new(0.5, 0.5)
	cImg.Position = UDim2.new(0.5, 0, 0, 34)
	cImg.Size = UDim2.fromOffset(136, 68)
	cImg.BackgroundTransparency = 1
	cImg.ScaleType = Enum.ScaleType.Stretch
	cImg.Image = Theme.Asset.HuntEyeCuriousSheet
	cImg.ImageRectSize = Vector2.new(CURIOUS_CELL_W, CURIOUS_CELL_H)
	cImg.ImageRectOffset = Vector2.zero
	cImg.Visible = true
	cImg.Parent = eyes
	curiousEyeImg = cImg

	-- State 2 ("Chase"): bloodshot almond sclera + enlarged trembling crimson iris + crisp rim
	local chaseWrap = Instance.new("Frame")
	chaseWrap.Name = "ChaseEyeGroup"
	chaseWrap.AnchorPoint = Vector2.new(0.5, 0.5)
	chaseWrap.Position = UDim2.new(0.5, 0, 0, 34)
	chaseWrap.Size = UDim2.fromOffset(136, 68)
	chaseWrap.BackgroundTransparency = 1
	chaseWrap.Visible = false
	chaseWrap.Parent = eyes
	chaseEyeGroup = chaseWrap

	local sclera = Instance.new("ImageLabel")
	sclera.Name = "ScleraVeins"
	sclera.Size = UDim2.fromScale(1, 1)
	sclera.BackgroundTransparency = 1
	sclera.ScaleType = Enum.ScaleType.Fit
	sclera.Image = Theme.Asset.HuntEyeChaseSclera
	sclera.ZIndex = 1
	sclera.Parent = chaseWrap

	local iris = Instance.new("ImageLabel")
	iris.Name = "ChaseIris"
	iris.AnchorPoint = Vector2.new(0.5, 0.5)
	iris.Position = UDim2.fromScale(0.5, 0.5)
	iris.Size = UDim2.fromOffset(42, 42)
	iris.BackgroundTransparency = 1
	iris.ScaleType = Enum.ScaleType.Fit
	iris.Image = Theme.Asset.HuntEyeChaseIris
	iris.ZIndex = 2
	iris.Parent = chaseWrap
	chaseIrisImg = iris

	local rim = Instance.new("ImageLabel")
	rim.Name = "AlmondRim"
	rim.Size = UDim2.fromScale(1, 1)
	rim.BackgroundTransparency = 1
	rim.ScaleType = Enum.ScaleType.Fit
	rim.Image = Theme.Asset.HuntEyeChaseRim
	rim.ZIndex = 3
	rim.Parent = chaseWrap

	local lbl = Instance.new("TextLabel")
	lbl.Name = "Caption"
	lbl.AnchorPoint = Vector2.new(0.5, 0)
	lbl.Position = UDim2.new(0.5, 0, 0, 70)
	lbl.Size = UDim2.new(1, 40, 0, 22)
	lbl.BackgroundTransparency = 1
	lbl.FontFace = Theme.FontFace.HandBold
	lbl.TextSize = Theme.TextSize.Body
	lbl.TextColor3 = Theme.Color.TubeLight
	lbl.TextStrokeTransparency = 0.35
	lbl.Parent = eyes
	eyesLabel = lbl

	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync({ cImg, sclera, iris, rim })
		end)
	end)
end

-- docs/13 B: no centre box. One handwritten line in dried-blood red at a random point on a screen edge (clear of
-- the clock and the hotbar), tilted at random, written on left to right, held, then the ink runs and it fades.
local function showBanner()
	local gui = hudGui
	if not gui then
		return
	end
	local rng = Random.new()
	local edge = rng:NextInteger(1, 4)
	local sideX = if rng:NextNumber() < 0.5 then rng:NextNumber(0.1, 0.28) else rng:NextNumber(0.72, 0.9)
	local anchor, pos
	if edge == 1 then -- top, beside the clock
		anchor, pos = Vector2.new(0.5, 0.5), UDim2.fromScale(sideX, rng:NextNumber(0.07, 0.15))
	elseif edge == 2 then -- bottom, beside the hotbar
		anchor, pos = Vector2.new(0.5, 0.5), UDim2.fromScale(sideX, rng:NextNumber(0.8, 0.88))
	elseif edge == 3 then -- left
		anchor, pos = Vector2.new(0, 0.5), UDim2.new(0, rng:NextInteger(18, 60), rng:NextNumber(0.28, 0.72), 0)
	else -- right
		anchor, pos = Vector2.new(1, 0.5), UDim2.new(1, -rng:NextInteger(18, 60), rng:NextNumber(0.28, 0.72), 0)
	end
	local text = i18n.Translate("redhunt.banner")
	local label = Instance.new("TextLabel")
	label.Name = "RulesChangedScrawl"
	label.AnchorPoint = anchor
	label.Position = pos
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.Size = UDim2.fromOffset(0, 0)
	label.BackgroundTransparency = 1
	label.FontFace = Theme.FontFace.HandBold
	label.TextSize = 46
	label.TextColor3 = Theme.Color.DriedBlood
	label.TextStrokeColor3 = Color3.fromRGB(20, 4, 6)
	label.TextStrokeTransparency = 0.55
	label.Rotation = rng:NextNumber(-15, 15)
	label.Text = text
	label.MaxVisibleGraphemes = 0
	label.ZIndex = 5
	label.Parent = gui
	-- Written on, stroke by stroke
	local count = utf8.len(text) or #text
	task.spawn(function()
		local t0 = os.clock()
		while label.Parent and os.clock() - t0 < 0.6 do
			label.MaxVisibleGraphemes = math.floor(count * (os.clock() - t0) / 0.6)
			task.wait()
		end
		label.MaxVisibleGraphemes = -1
	end)
	task.delay(4.6, function()
		if not label.Parent then
			return
		end
		-- The wet ink runs down from the letters, then it all fades
		for _ = 1, 7 do
			local drip = Instance.new("Frame")
			drip.AnchorPoint = Vector2.new(0.5, 0)
			drip.Position = UDim2.new(rng:NextNumber(0.05, 0.95), 0, 0.72, 0)
			drip.Size = UDim2.fromOffset(rng:NextInteger(3, 6), 0)
			drip.BackgroundColor3 = Theme.Color.DriedBlood
			drip.BorderSizePixel = 0
			drip.ZIndex = 4
			Theme.Round(drip)
			drip.Parent = label
			TweenService:Create(drip, TweenInfo.new(rng:NextNumber(0.6, 1.1), Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Size = UDim2.fromOffset(drip.Size.X.Offset, rng:NextInteger(14, 46)),
			}):Play()
			task.delay(0.5, function()
				TweenService:Create(drip, TweenInfo.new(0.8), { BackgroundTransparency = 1 }):Play()
			end)
		end
		TweenService:Create(label, TweenInfo.new(1.2, Enum.EasingStyle.Sine), {
			TextTransparency = 1,
			TextStrokeTransparency = 1,
		}):Play()
		task.delay(1.4, function()
			label:Destroy()
		end)
	end)
end

local curiousStepIdx = 1
local curiousNextStepAt = 0
local shakeRng = Random.new()
local lastEyesMode: string? = nil
local function updateEyes(mode: string?)
	local eyes = eyesFrame
	if not eyes then
		return
	end
	eyes.Visible = mode ~= nil
	if not mode then
		lastEyesMode = nil
		return
	end
	local chase = mode == "Chase"
	if curiousEyeImg then
		curiousEyeImg.Visible = not chase
	end
	if chaseEyeGroup then
		chaseEyeGroup.Visible = chase
	end
	if eyesLabel then
		eyesLabel.Text = i18n.Translate(if chase then "redhunt.eyes_chase" else "redhunt.eyes_curious")
		eyesLabel.TextColor3 = if chase then Theme.Color.BloodBright else Theme.Color.TubeLight
	end

	local now = os.clock()
	if chase then
		-- Violent high-frequency tremble on both the eyeball and enlarged crimson iris
		if chaseEyeGroup then
			local jx = shakeRng:NextNumber(-3.2, 3.2)
			local jy = shakeRng:NextNumber(-2.6, 2.6)
			chaseEyeGroup.Position = UDim2.new(0.5, jx, 0, 34 + jy)
			chaseEyeGroup.Rotation = shakeRng:NextNumber(-3.0, 3.0)
		end
		if chaseIrisImg then
			local t = now * 65
			local ix = shakeRng:NextNumber(-4.2, 4.2) + math.sin(t) * 1.8
			local iy = shakeRng:NextNumber(-2.0, 2.0) + math.cos(t * 0.87) * 0.8
			local pulse = math.round(42 + math.sin(now * 28) * 1.5)
			chaseIrisImg.Position = UDim2.new(0.5, ix, 0.5, iy)
			chaseIrisImg.Size = UDim2.fromOffset(pulse, pulse)
		end
	else
		if lastEyesMode ~= "Curious" then
			curiousStepIdx = 1
			curiousNextStepAt = now + CURIOUS_SCAN_STEPS[1].Dur
			setCuriousEyeFrame(CURIOUS_SCAN_STEPS[1].Frame)
		elseif now >= curiousNextStepAt then
			curiousStepIdx = (curiousStepIdx % #CURIOUS_SCAN_STEPS) + 1
			local stepSpec = CURIOUS_SCAN_STEPS[curiousStepIdx]
			curiousNextStepAt = now + stepSpec.Dur
			setCuriousEyeFrame(stepSpec.Frame)
		end
	end
	lastEyesMode = mode
end

-- ------------------------------------------------------------------ the Haunter
local function setHidden(view: HunterView, hidden: boolean)
	if view.Hidden == hidden then
		return
	end
	view.Hidden = hidden
	for _, d in ipairs(view.Rig.model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

local function bind(inst: Instance)
	if not inst:IsA("Model") or hunters[inst] then
		return
	end
	local rig = Haunter.Bind(inst)
	if not rig then
		return
	end
	hunters[inst] = { Rig = rig, Shown = nil, LastPhase = 0, Hidden = false }
end

local function footstep(pos: Vector3, running: boolean)
	if atmosphere and atmosphere.PlaySfx then
		pcall(function()
			atmosphere:PlaySfx("SfxFootstepWalk", pos, if running then 0.62 else 0.5, 0.45, if running then 1.5 else 1.1, true)
		end)
	end
end

local function stepHunters(dt: number)
	local now = workspace:GetServerTimeNow()
	local eyesMode: string? = nil
	for model, view in pairs(hunters) do
		if not model.Parent then
			hunters[model] = nil
			continue
		end
		local target = model:GetAttribute("HuntAnchor")
		local clip = model:GetAttribute("HuntClip")
		local start = model:GetAttribute("HuntClipStart")
		if typeof(target) ~= "CFrame" or type(clip) ~= "string" or type(start) ~= "number" then
			continue
		end
		local folder = model.Parent
		local ending = folder and folder:GetAttribute("Active") == false
		setHidden(view, model:GetAttribute("HuntVisible") == false or ending == true)
		-- Smooth the 10 Hz anchor; snap on a teleport
		local shown = view.Shown
		if not shown or (shown.Position - target.Position).Magnitude > 12 then
			shown = target
		else
			shown = shown:Lerp(target, 1 - math.exp(-14 * dt))
		end
		view.Shown = shown
		local t = math.max(0, now - start)
		local len = CLIP_LENGTH[clip]
		local phase = 0
		if len then
			t = t % len
			phase = t / len
		end
		Haunter.Pose(view.Rig, clip, t, shown :: CFrame, false, 0)
		if (clip == "Walk" or clip == "Run") and not view.Hidden then
			-- A heavy footfall at each half cycle
			if (view.LastPhase < 0.5 and phase >= 0.5) or phase < view.LastPhase then
				footstep(shown.Position, clip == "Run")
			end
		end
		view.LastPhase = phase
		local state = model:GetAttribute("HuntState")
		if model:GetAttribute("HuntTargetUserId") == localPlayer.UserId and not view.Hidden then
			if state == "Chase" then
				eyesMode = "Chase"
			elseif state == "Curious" and eyesMode == nil then
				eyesMode = "Curious"
			end
		end
	end
	updateEyes(eyesMode)
end

-- ------------------------------------------------------------------ hunt start / end
local huntFolder: Instance? = nil
local function onFolderActive(folder: Instance)
	if folder:GetAttribute("Active") == true then
		if huntFolder == folder then
			return
		end
		huntFolder = folder
		showBanner()
		task.delay(1.2, function()
			if huntFolder == folder then
				showBoardRules()
				showRulebookRules()
				todoSmearPending = true
			end
		end)
	elseif huntFolder == folder then
		huntFolder = nil
		hideRules()
	end
end

local function watchFolder(inst: Instance)
	if inst.Name ~= "RedLightHunt" or not inst:IsA("Folder") then
		return
	end
	onFolderActive(inst)
	inst:GetAttributeChangedSignal("Active"):Connect(function()
		onFolderActive(inst)
	end)
	inst.Destroying:Connect(function()
		if huntFolder == inst then
			huntFolder = nil
			hideRules()
		end
	end)
end

function View.Start(atmosphereController: any?, rulebookController: any?, todoController: any?)
	atmosphere = atmosphereController
	rulebook = rulebookController
	todo = todoController
	buildHud()
	CollectionService:GetInstanceAddedSignal(TAG):Connect(bind)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(inst)
		if inst:IsA("Model") then
			hunters[inst] = nil
		end
	end)
	for _, inst in ipairs(CollectionService:GetTagged(TAG)) do
		bind(inst)
	end
	workspace.ChildAdded:Connect(watchFolder)
	for _, ch in ipairs(workspace:GetChildren()) do
		watchFolder(ch)
	end
	RunService.RenderStepped:Connect(function(dt)
		if next(hunters) ~= nil or (eyesFrame and eyesFrame.Visible) then
			stepHunters(dt)
		end
		if rulebookSmearPending or todoSmearPending then
			pollRuleSmears()
		end
	end)
end

return View
