--!strict
--[[
	Moon Mart — Duty note (visual spec: docs/ui-redesign-preview.html §1)
	A sheet of duty paper taped to the right side of the screen: ballpoint handwriting on faint ruled lines,
	a dried-blood margin, done items struck through in red, urgent items written in red, and a [T] fold toggle.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local BloodStainDecor = require(Shared.UI.BloodStainDecor)
local HudLayoutStore = require(Shared.UI.HudLayoutStore)
local Theme = require(Shared.UI.Theme)
local TouchTap = require(Shared.UI.TouchTap) -- docs/24 H
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type ServiceRegistry = Types.ServiceRegistry

local TodoPaperUIController = {
	Name = "TodoPaperUIController",
}

type TodoRowRefs = {
	UrgentBang: TextLabel,
	CheckMark: TextLabel,
	TaskText: TextLabel,
	StrikeLine: Frame,
}

local localPlayer = Players.LocalPlayer
local atmosphereController: any = nil
local rulebookController: any = nil
local cctvController: any = nil
local todoUnlocked = false
local tempHidden = false
local cctvHidden = false -- docs/13 A3: the list stays off screen while the player watches the CCTV
local isOpen = false
local toggleToken = 0

local todoScreenGui: ScreenGui? = nil
local paperShadow: Frame? = nil
local paperShadowScale: UIScale? = nil
local paperSheet: Frame? = nil
local paperSheetScale: UIScale? = nil
local headerLabelRef: TextLabel? = nil
local footerLabelRef: TextLabel? = nil
local collapsedTab: TextButton? = nil
local collapsedAlertDot: Frame? = nil
local rows: { TodoRowRefs } = {}

-- Kalam bold for urgent lines and the heading (from shared Theme.FontFace)
local HAND_REGULAR = Theme.FontFace.Hand
local HAND_BOLD = Theme.FontFace.HandBold
local DONE_TEXT_ALPHA = 0.35 -- done lines fade like older ink

local SHEET_WIDTH = 314
local SHEET_HEIGHT = 336
local MARGIN_X = 36

local function getViewportSize(): Vector2
	if todoScreenGui then
		local abs = todoScreenGui.AbsoluteSize
		if abs.X > 0 and abs.Y > 0 then
			return abs
		end
	end
	local cam = workspace.CurrentCamera
	return if cam then cam.ViewportSize else Vector2.new(1280, 720)
end

local function getMuteButtonRectInTodoGui(): (boolean, number, number, number, number)
	local gui = todoScreenGui
	if not gui then
		return false, 0, 0, 0, 0
	end
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	local audioGui = if pg then pg:FindFirstChild("MoonMartAudioMuteGui") else nil
	local targetBtn = if audioGui then audioGui:FindFirstChild("MuteToggleButton") else nil
	if audioGui and audioGui:IsA("ScreenGui") and audioGui.Enabled and targetBtn and targetBtn:IsA("GuiObject") and targetBtn.Visible then
		local absSize = targetBtn.AbsoluteSize
		if absSize.X > 0 and absSize.Y > 0 then
			local relPos = targetBtn.AbsolutePosition - audioGui.AbsolutePosition
			return true, relPos.X, relPos.Y, relPos.X + absSize.X, relPos.Y + absSize.Y
		end
	end
	return false, 0, 0, 0, 0
end

local function applyResponsiveTodoLayout()
	local vp = getViewportSize()
	local isTouch = UserInputService.TouchEnabled
	local isCompact = isTouch or vp.Y <= 480 or vp.X <= 760

	-- Measure live MuteToggleButton bounds in MoonMartTodoPaper coordinates (both IgnoreGuiInset = false)
	local hasMute, mLeft, mTop, mRight, mBottom = getMuteButtonRectInTodoGui()
	if not hasMute then
		mRight = vp.X - 12
		mLeft = mRight - Theme.MinTouchTarget
		mTop = 12
		mBottom = 12 + Theme.MinTouchTarget
	end
	local muteInTopRight = (mRight >= vp.X - 160 and mTop <= 140)
	local safeRightTop = if muteInTopRight then math.max(70, math.ceil(mBottom) + 14) else 14

	-- Bottom reserve at right edge for Touch coreCluster + contextual bar + jump button
	local isInputCompact = (vp.Y <= 420 or vp.X <= 760)
	local rightBottomReserve = if isTouch then (if isInputCompact then 258 else 290) else 20
	local rightBandBottom = vp.Y - rightBottomReserve
	local useSideBySideTab = isCompact and ((rightBandBottom - safeRightTop) < (Theme.MinTouchTarget + 10)) and muteInTopRight

	if collapsedTab then
		local defaultAnchor: Vector2
		local defaultPos: UDim2
		local defaultSize: UDim2
		if useSideBySideTab then
			-- Short landscape phone: tuck CollapsedTab left of MuteToggleButton so neither Mute nor contextBar overlaps
			defaultAnchor = Vector2.new(1, 0)
			local rightPad = math.max(68, math.ceil(vp.X - mLeft) + 12)
			defaultPos = UDim2.new(1, -rightPad, 0, math.max(8, math.round(mTop)))
			defaultSize = UDim2.fromOffset(102, Theme.MinTouchTarget)
		elseif isCompact then
			-- iPad / Touch tablet / Portrait: upper-right strictly below MuteToggleButton and above touch controls
			defaultAnchor = Vector2.new(1, 0)
			defaultPos = UDim2.new(1, -14, 0, safeRightTop)
			defaultSize = UDim2.fromOffset(102, Theme.MinTouchTarget)
		else
			local centerY = math.clamp(math.round(vp.Y * 0.5) + 18, safeRightTop + 26, math.max(safeRightTop + 26, vp.Y - 36))
			defaultAnchor = Vector2.new(1, 0.5)
			defaultPos = UDim2.new(1, -14, 0, centerY)
			defaultSize = UDim2.fromOffset(112, Theme.MinTouchTarget)
		end
		HudLayoutStore.ApplyGuiTransform(collapsedTab, "TodoCollapsedTab", defaultAnchor, defaultPos, defaultSize)
	end

	local sheetScale = 1
	local sheetCenterY: number
	local sheetRightPad = 14
	if isCompact then
		local sheetBandTop = safeRightTop
		local sheetBandBottom = rightBandBottom
		if useSideBySideTab then
			sheetRightPad = math.max(68, math.ceil(vp.X - mLeft) + 12)
			sheetBandTop = 10
			sheetBandBottom = math.max(sheetBandTop + 170, vp.Y - 96)
		end
		local availH = math.max(170, sheetBandBottom - sheetBandTop)
		local availW = math.max(180, (vp.X - sheetRightPad) * 0.48)
		sheetScale = math.clamp(math.min(1, availH / SHEET_HEIGHT, availW / SHEET_WIDTH), 0.50, 1)
		sheetCenterY = math.round((sheetBandTop + sheetBandBottom) * 0.5)
	else
		local minDesktopTop = safeRightTop
		local availH = math.max(200, vp.Y - minDesktopTop - 24)
		sheetScale = math.clamp(math.min(1, availH / SHEET_HEIGHT), 0.65, 1)
		local halfH = math.ceil(SHEET_HEIGHT * sheetScale * 0.5)
		local desiredCenter = math.round(vp.Y * 0.5) + 18
		sheetCenterY = math.clamp(desiredCenter, minDesktopTop + halfH, math.max(minDesktopTop + halfH, vp.Y - 18 - halfH))
		sheetRightPad = 18
	end

	if paperSheetScale then
		paperSheetScale.Scale = sheetScale
	end
	if paperShadowScale then
		paperShadowScale.Scale = sheetScale
	end

	if paperSheet and paperShadow then
		paperSheet.AnchorPoint = Vector2.new(1, 0.5)
		paperShadow.AnchorPoint = Vector2.new(1, 0.5)
		paperSheet.Position = UDim2.new(1, -sheetRightPad, 0, sheetCenterY)
		paperShadow.Position = UDim2.new(1, -sheetRightPad + math.round(5 * sheetScale), 0, sheetCenterY + math.round(6 * sheetScale))
	end
end

local function setRowVisual(row: TodoRowRefs?, text: string, done: boolean, urgent: boolean)
	if not row then
		return
	end
	row.TaskText.Text = text
	row.UrgentBang.Visible = urgent and not done
	if done then
		row.CheckMark.Text = "✓"
		row.CheckMark.TextColor3 = Theme.Color.Ballpoint
		row.TaskText.TextColor3 = Theme.Color.Ballpoint
		row.TaskText.TextTransparency = DONE_TEXT_ALPHA
		row.TaskText.FontFace = HAND_REGULAR
		row.StrikeLine.Visible = true
		row.StrikeLine.BackgroundColor3 = Theme.Color.DriedBlood
	elseif urgent then
		row.CheckMark.Text = ""
		row.TaskText.TextColor3 = Theme.Color.DriedBlood
		row.TaskText.TextTransparency = 0
		row.TaskText.FontFace = HAND_BOLD
		row.StrikeLine.Visible = false
	else
		row.CheckMark.Text = ""
		row.TaskText.TextColor3 = Theme.Color.Ballpoint
		row.TaskText.TextTransparency = 0
		row.TaskText.FontFace = HAND_REGULAR
		row.StrikeLine.Visible = false
	end
end

local function buildTodoUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartTodoPaper")
	if old then
		old:Destroy()
	end
	table.clear(rows)

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartTodoPaper"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 6
	gui.Parent = pg
	todoScreenGui = gui

	-- Soft drop shadow beneath the paper sheet
	local shadow = Instance.new("Frame")
	shadow.Name = "PaperShadow"
	shadow.AnchorPoint = Vector2.new(1, 0.5)
	shadow.Position = UDim2.new(1, -13, 0.5, 24)
	shadow.Size = UDim2.new(0, SHEET_WIDTH, 0, SHEET_HEIGHT)
	shadow.Rotation = -1.5
	shadow.BackgroundColor3 = Theme.Color.Soot
	shadow.BackgroundTransparency = 0.5
	shadow.BorderSizePixel = 0
	shadow.ZIndex = 1
	shadow.Parent = gui
	Theme.Corner(shadow, 4)
	local sScale = Instance.new("UIScale")
	sScale.Name = "ResponsiveScale"
	sScale.Scale = 1
	sScale.Parent = shadow
	paperShadow = shadow
	paperShadowScale = sScale

	-- Duty paper sheet
	local sheet = Instance.new("Frame")
	sheet.Name = "PaperSheet"
	sheet.AnchorPoint = Vector2.new(1, 0.5)
	sheet.Position = UDim2.new(1, -18, 0.5, 18)
	sheet.Size = UDim2.new(0, SHEET_WIDTH, 0, SHEET_HEIGHT)
	sheet.Rotation = -1.5
	sheet.BackgroundColor3 = Theme.Color.DutyPaper
	sheet.BackgroundTransparency = Theme.Alpha.Paper
	sheet.BorderSizePixel = 0
	sheet.Active = true
	sheet.ZIndex = 2
	sheet.Parent = gui
	local pScale = Instance.new("UIScale")
	pScale.Name = "ResponsiveScale"
	pScale.Scale = 1
	pScale.Parent = sheet
	paperSheet = sheet
	paperSheetScale = pScale
	local paper = Instance.new("ImageLabel")
	paper.Name = "CoffeeStainedPaper"
	paper.Image = "rbxassetid://126294237910551"
	paper.BackgroundTransparency = 1
	paper.ImageTransparency = .13
	paper.Size = UDim2.fromScale(1, 1)
	paper.ZIndex = 2
	paper.Parent = sheet
	-- Torn edge on both ends, independent of the progress rows.
	local rng = Random.new(407)
	for _, side in {0, 1} do
		for i = 0, 44 do
			local bit = Instance.new("Frame")
			bit.Name = "TornEdge"
			bit.BorderSizePixel = 0
			bit.BackgroundColor3 = Color3.fromRGB(243,226,194)
			bit.AnchorPoint = Vector2.new(.5,.5)
			bit.Position = UDim2.new((i+.5)/45,0,side,0)
			bit.Size = UDim2.fromOffset(9,rng:NextInteger(3,10))
			bit.Rotation = rng:NextInteger(-27,27)
			bit.ZIndex = 3
			bit.Parent = sheet
		end
	end

	-- One faint dried-blood smudge
	BloodStainDecor.AddCornerSmudge(sheet, "BottomRight", 0.7, 4, 0.62)

	-- Dried-blood margin line
	local marginLine = Instance.new("Frame")
	marginLine.Name = "RedMarginLine"
	marginLine.Position = UDim2.new(0, MARGIN_X, 0, 0)
	marginLine.Size = UDim2.new(0, 2, 1, 0)
	marginLine.BackgroundColor3 = Theme.Color.DriedBlood
	marginLine.BackgroundTransparency = Theme.Alpha.MarginLine
	marginLine.BorderSizePixel = 0
	marginLine.ZIndex = 3
	marginLine.Parent = sheet

	-- Three binder punch holes along the left edge
	for idx, holeY in ipairs({ 54, 166, 278 }) do
		local hole = Instance.new("Frame")
		hole.Name = `PunchHole_{idx}`
		hole.Position = UDim2.new(0, 11, 0, holeY)
		hole.Size = UDim2.fromOffset(14, 14)
		hole.BackgroundColor3 = Theme.Color.Soot
		hole.BackgroundTransparency = Theme.Alpha.HudBacking
		hole.BorderSizePixel = 0
		hole.ZIndex = 4
		hole.Parent = sheet
		Theme.Round(hole)
		Theme.Stroke(hole, Theme.Color.PaperShade, 1)
	end

	-- 9 faint ballpoint ruled lines
	local ruledYs = { 54, 89, 124, 159, 194, 229, 264, 299 }
	for idx, lineY in ipairs(ruledYs) do
		local ruleLine = Instance.new("Frame")
		ruleLine.Name = `RuledLine_{idx}`
		ruleLine.Position = UDim2.new(0, 8, 0, lineY)
		ruleLine.Size = UDim2.new(1, -16, 0, 1)
		ruleLine.BackgroundColor3 = Theme.Color.Ballpoint
		ruleLine.BackgroundTransparency = Theme.Alpha.RuledLine
		ruleLine.BorderSizePixel = 0
		ruleLine.ZIndex = 3
		ruleLine.Parent = sheet
	end

	-- Masking tape at top-center (click to fold note)
	local tapeBtn = Instance.new("TextButton")
	tapeBtn.Name = "MaskingTapeToggle"
	tapeBtn.AnchorPoint = Vector2.new(0.5, 0.5)
	tapeBtn.Position = UDim2.new(0.5, 0, 0, 2)
	tapeBtn.Size = UDim2.fromOffset(96, 22)
	tapeBtn.Rotation = 3
	tapeBtn.BackgroundColor3 = Theme.Color.Tape
	tapeBtn.BackgroundTransparency = Theme.Alpha.Tape
	tapeBtn.BorderSizePixel = 0
	tapeBtn.Text = ""
	tapeBtn.AutoButtonColor = false
	tapeBtn.ZIndex = 7
	tapeBtn.Parent = sheet
	TouchTap.Bind(tapeBtn, function()
		TodoPaperUIController:ToggleTodoPaper()
	end)

	-- Handwritten heading (trimmed width so it never collides with CloseTodoBtn)
	local headerLbl = Instance.new("TextLabel")
	headerLbl.Name = "TodoHeader"
	headerLbl.Position = UDim2.new(0, MARGIN_X + 8, 0, 16)
	headerLbl.Size = UDim2.new(1, -(MARGIN_X + 54), 0, 32)
	headerLbl.BackgroundTransparency = 1
	headerLbl.FontFace = HAND_BOLD
	headerLbl.TextSize = 22
	headerLbl.TextXAlignment = Enum.TextXAlignment.Left
	headerLbl.TextTruncate = Enum.TextTruncate.AtEnd
	headerLbl.TextColor3 = Theme.Color.Ballpoint
	headerLbl.Text = i18n.Translate("todo.title")
	headerLbl.ZIndex = 5
	headerLbl.Parent = sheet
	headerLabelRef = headerLbl
	Theme.SketchRule(sheet, UDim2.new(0, MARGIN_X + 6, 0, 46), UDim2.new(1, -(MARGIN_X + 54), 0, 5), Theme.Color.Ballpoint, 0.35, 5, "TodoHeaderRule")

	-- Unmistakable, touch-friendly borderless crimson X close button at top-right corner of the paper sheet (44x44px hit target)
	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseTodoBtn"
	closeBtn.AnchorPoint = Vector2.new(1, 0)
	closeBtn.Position = UDim2.new(1, -6, 0, 6)
	closeBtn.Size = UDim2.fromOffset(Theme.MinTouchTarget, Theme.MinTouchTarget)
	closeBtn.BackgroundTransparency = 1
	closeBtn.BorderSizePixel = 0
	closeBtn.AutoButtonColor = false
	closeBtn.Text = ""
	closeBtn.ZIndex = 9
	closeBtn.Parent = sheet
	local closeBars: { Frame } = {}
	for _, angle in ipairs({ 45, -45 }) do
		local bar = Instance.new("Frame")
		bar.Name = "CloseCrossBar"
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Position = UDim2.fromScale(0.5, 0.5)
		bar.Size = UDim2.fromOffset(18, 2)
		bar.Rotation = angle
		bar.BackgroundColor3 = Theme.Color.DriedBlood
		bar.BorderSizePixel = 0
		bar.ZIndex = 10
		bar.Parent = closeBtn
		table.insert(closeBars, bar)
	end

	local function setCloseBtnState(active: boolean)
		local col = if active then Theme.Color.BloodBright else Theme.Color.DriedBlood
		for _, bar in ipairs(closeBars) do
			bar.BackgroundColor3 = col
		end
	end
	closeBtn.MouseEnter:Connect(function()
		setCloseBtnState(true)
	end)
	closeBtn.MouseLeave:Connect(function()
		setCloseBtnState(false)
	end)
	closeBtn.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			setCloseBtnState(true)
		end
	end)
	closeBtn.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			setCloseBtnState(false)
		end
	end)
	TouchTap.Bind(closeBtn, function()
		if isOpen then
			TodoPaperUIController:ToggleTodoPaper()
		end
	end)

	-- 7 handwritten checklist rows resting cleanly on ruled lines 1..7
	local defaultKeys = {
		"todo.item_uniform",
		"todo.item_counter",
		"todo.item_shelves",
		"todo.item_clean",
		"todo.item_anomalies",
		"todo.item_0300",
		"todo.event_idle",
	}

	for i = 1, 7 do
		local rowTopY = ruledYs[i] + 3
		local rowFrame = Instance.new("Frame")
		rowFrame.Name = `TodoRow_{i}`
		rowFrame.Position = UDim2.new(0, 18, 0, rowTopY)
		rowFrame.Size = UDim2.new(1, -28, 0, 28)
		rowFrame.BackgroundTransparency = 1
		rowFrame.ZIndex = 5
		rowFrame.Parent = sheet

		local bangLbl = Instance.new("TextLabel")
		bangLbl.Name = "UrgentBang"
		bangLbl.Position = UDim2.fromOffset(0, 2)
		bangLbl.Size = UDim2.fromOffset(14, 24)
		bangLbl.BackgroundTransparency = 1
		bangLbl.FontFace = HAND_BOLD
		bangLbl.TextSize = Theme.TextSize.Lead
		bangLbl.TextColor3 = Theme.Color.DriedBlood
		bangLbl.Text = "!"
		bangLbl.Visible = (i == 1)
		bangLbl.ZIndex = 6
		bangLbl.Parent = rowFrame

		-- Pen-drawn tick box
		local checkBox = Instance.new("Frame")
		checkBox.Name = "CheckBox"
		checkBox.Position = UDim2.fromOffset(22, 5)
		checkBox.Size = UDim2.fromOffset(16, 16)
		checkBox.BackgroundTransparency = 1
		checkBox.ZIndex = 5
		checkBox.Parent = rowFrame
		Theme.Stroke(checkBox, Theme.Color.Ballpoint, 1.4)

		local checkMark = Instance.new("TextLabel")
		checkMark.Name = "CheckMark"
		checkMark.Position = UDim2.fromOffset(-2, -4)
		checkMark.Size = UDim2.fromOffset(22, 22)
		checkMark.BackgroundTransparency = 1
		checkMark.FontFace = HAND_BOLD
		checkMark.TextSize = Theme.TextSize.Heading
		checkMark.TextColor3 = Theme.Color.Ballpoint
		checkMark.Text = ""
		checkMark.ZIndex = 6
		checkMark.Parent = checkBox

		local taskLbl = Instance.new("TextLabel")
		taskLbl.Name = "TaskText"
		taskLbl.Position = UDim2.fromOffset(44, 1)
		taskLbl.Size = UDim2.new(1, -48, 0, 26)
		taskLbl.BackgroundTransparency = 1
		taskLbl.FontFace = if i == 1 then HAND_BOLD else HAND_REGULAR
		taskLbl.TextSize = Theme.TextSize.Label
		taskLbl.TextXAlignment = Enum.TextXAlignment.Left
		taskLbl.TextScaled = true
		taskLbl.TextWrapped = true
		local max = Instance.new("UITextSizeConstraint")
		max.MaxTextSize = Theme.TextSize.Label
		max.Parent = taskLbl
		taskLbl.TextColor3 = if i == 1 then Theme.Color.DriedBlood else Theme.Color.Ballpoint
		taskLbl.Text = i18n.Translate(defaultKeys[i], {
			sec = 0,
			max = Constants.CounterMaxUnattendedSeconds,
			pct = 100,
			count = 0,
		})
		taskLbl.ZIndex = 5
		taskLbl.Parent = rowFrame

		-- Red pencil underline for completed jobs
		local strikeLine = Instance.new("Frame")
		strikeLine.Name = "StrikeLine"
		strikeLine.Position = UDim2.fromOffset(44, 24)
		strikeLine.Size = UDim2.new(1, -54, 0, 2)
		strikeLine.Rotation = -0.7
		strikeLine.BackgroundColor3 = Theme.Color.DriedBlood
		strikeLine.BorderSizePixel = 0
		strikeLine.Visible = false
		strikeLine.ZIndex = 6
		strikeLine.Parent = rowFrame

		table.insert(rows, {
			UrgentBang = bangLbl,
			CheckMark = checkMark,
			TaskText = taskLbl,
			StrikeLine = strikeLine,
		})
	end

	-- Bottom handwritten hint strip
	local footerLbl = Instance.new("TextLabel")
	footerLbl.Name = "FooterHint"
	footerLbl.Position = UDim2.new(0, MARGIN_X + 8, 0, 309)
	footerLbl.Size = UDim2.new(1, -(MARGIN_X + 20), 0, 22)
	footerLbl.BackgroundTransparency = 1
	footerLbl.Font = Theme.Font.Hand
	footerLbl.TextSize = Theme.TextSize.Body
	footerLbl.TextXAlignment = Enum.TextXAlignment.Left
	footerLbl.TextTruncate = Enum.TextTruncate.AtEnd
	footerLbl.TextColor3 = Theme.Color.PaperInkMuted
	footerLbl.Text = i18n.Translate("todo.footer_hint")
	footerLbl.ZIndex = 5
	footerLbl.Parent = sheet
	footerLabelRef = footerLbl

	-- Folded sticky tab when collapsed (touch-sized)
	local tabBtn = Instance.new("TextButton")
	tabBtn.Name = "CollapsedTab"
	tabBtn.AnchorPoint = Vector2.new(1, 0.5)
	tabBtn.Position = UDim2.new(1, -14, 0.5, 18)
	tabBtn.Size = UDim2.fromOffset(112, Theme.MinTouchTarget)
	tabBtn.Rotation = -2
	tabBtn.BackgroundColor3 = Theme.Color.DutyPaper
	tabBtn.BackgroundTransparency = Theme.Alpha.Paper
	tabBtn.AutoButtonColor = false
	tabBtn.Font = Theme.Font.Hand
	tabBtn.TextSize = Theme.TextSize.Lead
	tabBtn.TextColor3 = Theme.Color.Ballpoint
	tabBtn.Text = i18n.Translate("todo.tab_collapsed")
	tabBtn.Visible = not isOpen
	tabBtn.ZIndex = 5
	tabBtn.Parent = gui
	Theme.Corner(tabBtn, 2)
	Theme.SketchBorder(tabBtn, Theme.Color.Ballpoint, 0.24, 6, 2)
	TouchTap.Bind(tabBtn, function()
		TodoPaperUIController:ToggleTodoPaper()
	end)
	collapsedTab = tabBtn

	local tabTape = Instance.new("Frame")
	tabTape.Name = "TabTape"
	tabTape.AnchorPoint = Vector2.new(0.5, 0.5)
	tabTape.Position = UDim2.new(0.5, 0, 0, 1)
	tabTape.Size = UDim2.fromOffset(44, 14)
	tabTape.Rotation = 4
	tabTape.BackgroundColor3 = Theme.Color.Tape
	tabTape.BackgroundTransparency = Theme.Alpha.Tape
	tabTape.BorderSizePixel = 0
	tabTape.ZIndex = 6
	tabTape.Parent = tabBtn

	local dot = Instance.new("Frame")
	dot.Name = "AlertDot"
	dot.Position = UDim2.new(0, 6, 0, 6)
	dot.Size = UDim2.fromOffset(10, 10)
	dot.BackgroundColor3 = Theme.Color.DriedBlood
	dot.BorderSizePixel = 0
	dot.Visible = true
	dot.ZIndex = 6
	dot.Parent = tabBtn
	Theme.Round(dot)
	collapsedAlertDot = dot

	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyResponsiveTodoLayout)
	gui:GetPropertyChangedSignal("AbsolutePosition"):Connect(applyResponsiveTodoLayout)
	gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if gui.Enabled then
			applyResponsiveTodoLayout()
			task.defer(applyResponsiveTodoLayout)
		end
	end)
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(applyResponsiveTodoLayout)
	end
	local muteBtnWatchConns: { RBXScriptConnection } = {}
	local function bindMuteButtonWatcher()
		for _, c in ipairs(muteBtnWatchConns) do
			c:Disconnect()
		end
		table.clear(muteBtnWatchConns)
		local audioGui = pg:FindFirstChild("MoonMartAudioMuteGui")
		local targetBtn = if audioGui then audioGui:FindFirstChild("MuteToggleButton") else nil
		if targetBtn and targetBtn:IsA("GuiObject") then
			table.insert(muteBtnWatchConns, targetBtn:GetPropertyChangedSignal("AbsolutePosition"):Connect(applyResponsiveTodoLayout))
			table.insert(muteBtnWatchConns, targetBtn:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyResponsiveTodoLayout))
			table.insert(muteBtnWatchConns, targetBtn:GetPropertyChangedSignal("Visible"):Connect(applyResponsiveTodoLayout))
		end
		applyResponsiveTodoLayout()
	end
	bindMuteButtonWatcher()
	local pgChildConn = pg.ChildAdded:Connect(function(child)
		if child.Name == "MoonMartAudioMuteGui" then
			task.defer(bindMuteButtonWatcher)
		end
	end)
	local unsubLayout = HudLayoutStore.OnChanged(function()
		task.defer(applyResponsiveTodoLayout)
	end)
	gui.Destroying:Connect(function()
		unsubLayout()
		pgChildConn:Disconnect()
		for _, c in ipairs(muteBtnWatchConns) do
			c:Disconnect()
		end
		table.clear(muteBtnWatchConns)
	end)
	applyResponsiveTodoLayout()
end

local function applyTodoUnlockVisuals()
	if todoScreenGui then
		todoScreenGui.Enabled = todoUnlocked and not tempHidden and not cctvHidden
	end
	if collapsedTab then
		collapsedTab.Visible = todoUnlocked and not isOpen
	end
	for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.TodoPickup)) do
		for _, d in ipairs(inst:GetDescendants()) do
			if d:IsA("BasePart") then
				d.LocalTransparencyModifier = if todoUnlocked then 1 else 0
			elseif d:IsA("SurfaceGui") then
				d.Enabled = not todoUnlocked
			elseif d:IsA("ProximityPrompt") then
				d.Enabled = not todoUnlocked
			end
		end
	end
end

function TodoPaperUIController:Init(registry: ServiceRegistry)
	atmosphereController = registry.AtmosphereAudioController
	rulebookController = registry.RulebookUIController
	cctvController = registry.CctvSpectatorController
end

function TodoPaperUIController:Start()
	buildTodoUi()
	if paperSheet then paperSheet.Visible = false end
	if paperShadow then paperShadow.Visible = false end
	applyTodoUnlockVisuals()

	i18n.OnLocaleChanged(function()
		if headerLabelRef then
			headerLabelRef.Text = i18n.Translate("todo.title")
		end
		if footerLabelRef then
			footerLabelRef.Text = i18n.Translate("todo.footer_hint")
		end
		if collapsedTab then
			collapsedTab.Text = i18n.Translate("todo.tab_collapsed")
		end
	end)

	-- Follow the CCTV view (terminal, death spectate, every way in and out) without hooking each of them
	RunService.Heartbeat:Connect(function()
		local viewing = cctvController ~= nil and cctvController.IsViewingCctv ~= nil and cctvController:IsViewingCctv() == true
		if viewing ~= cctvHidden then
			cctvHidden = viewing
			applyTodoUnlockVisuals()
		end
	end)

	Remotes.GetEvent("Shift", "DocUnlockSync").OnClientEvent:Connect(function(data: { [string]: any })
		todoUnlocked = data.TodoUnlocked == true
		-- docs/13 A2: picking the list up no longer opens it; only the collapsed tab shows until the player presses T
		if not todoUnlocked then
			toggleToken += 1
			isOpen = false
			if paperSheet then paperSheet.Visible = false end
			if paperShadow then paperShadow.Visible = false end
		end
		applyTodoUnlockVisuals()
	end)

	Remotes.GetEvent("Shift", "HudSync").OnClientEvent:Connect(function(hud: { [string]: any })
		local hr = tonumber(hud.Hour) or 0
		local wearingUniform = hud.WearingUniform == true
		local counterAwaySec = math.floor(tonumber(hud.CounterAwaySec) or 0)
		local counterAwayMax = math.floor(tonumber(hud.CounterAwayMax) or Constants.CounterMaxUnattendedSeconds)
		local minShelf = math.floor(tonumber(hud.MinShelfPct) or 100)
		local activeSpills = math.floor(tonumber(hud.ActiveSpills) or 0)
		local activeTrash = math.floor(tonumber(hud.ActiveStoreTrash) or 0)
		local activeAnoms = math.floor(tonumber(hud.ActiveAnomalies) or 0)
		local dumpDone = hud.DumpDone0300 == true
		local delivDone = hud.DeliveryDone0300 == true
		local lightMode = tostring(hud.LightMode or "Normal")
		local stockVoice = hud.StockroomVoice == true
		local restroomSec = math.floor(tonumber(hud.RestroomOccupiedSec) or 0)
		-- docs/19: the red light is always the hunt; RedRitual* carry its relic task (the stock-crate line is gone)
		local redRem = math.floor(tonumber(hud.RedRitualRemaining) or 0)
		local redPlaced = math.floor(tonumber(hud.RedRitualPlaced) or 0)
		local redTotal = math.floor(tonumber(hud.RedRitualTotal) or 0)

		-- 1. Uniform
		local urgent1 = not wearingUniform
		setRowVisual(rows[1], i18n.Translate("todo.item_uniform"), wearingUniform, urgent1)

		local redHuntFolder = workspace:FindFirstChild("RedLightHunt")
		local isRedHunt = (hud.RedHunt == true)
			or (redHuntFolder ~= nil and redHuntFolder:GetAttribute("Active") == true)

		-- 2. Counter attendance (Rule 9, or temp rule during Red-Light Hunt)
		local counterDone = counterAwaySec <= 0
		local counterUrgent = counterAwaySec >= 90
		if lightMode == "Red" and isRedHunt then
			setRowVisual(rows[2], i18n.Translate("todo.item_counter_redhunt"), false, true)
			counterUrgent = true
		else
			setRowVisual(rows[2], i18n.Translate("todo.item_counter", { sec = counterAwaySec, max = counterAwayMax }), counterDone, counterUrgent)
		end

		-- 3. Shelf stock (Rule 8)
		local shelfDone = minShelf >= 80
		local shelfUrgent = minShelf <= 35
		setRowVisual(rows[3], i18n.Translate("todo.item_shelves", { pct = minShelf }), shelfDone, shelfUrgent)

		-- 4. Cleanliness / Spills + Store Trash (Rule 2)
		local cleanCount = activeSpills + activeTrash
		local cleanDone = cleanCount == 0
		local cleanUrgent = cleanCount > 0
		local cleanText = if activeTrash > 0 and activeSpills == 0
			then i18n.Translate("todo.item_trash", { count = activeTrash })
			elseif activeTrash > 0 then i18n.Translate("todo.item_clean", { count = activeSpills }) .. " · " .. i18n.Translate("todo.item_trash", { count = activeTrash })
			else i18n.Translate("todo.item_clean", { count = activeSpills })
		setRowVisual(rows[4], cleanText, cleanDone, cleanUrgent)

		-- 5. Anomalies (Rules 3 & 11)
		local anomDone = activeAnoms == 0
		local anomUrgent = activeAnoms > 0
		setRowVisual(rows[5], i18n.Translate("todo.item_anomalies", { count = activeAnoms }), anomDone, anomUrgent)

		-- 6. 03:00 Window duties (Rules 4 & 5)
		local windowDone = (hr > Constants.DeliveryAndTrashHour) or (dumpDone and delivDone)
		local windowUrgent = (hr == Constants.DeliveryAndTrashHour) and not windowDone
		setRowVisual(rows[6], i18n.Translate("todo.item_0300"), windowDone, windowUrgent)

		-- 7. Live event / special alert
		local evText = i18n.Translate("todo.event_idle")
		local evDone = false
		local evUrgent = false
		if lightMode == "Red" and isRedHunt then
			local totalReq = math.max(1, redTotal)
			local placedCount = math.clamp(redPlaced, 0, totalReq)
			evText = i18n.Translate("todo.event_redhunt", { placed = placedCount, total = totalReq, sec = redRem })
			evDone = placedCount >= totalReq
			evUrgent = true
		elseif lightMode == "Blue" then
			evText = i18n.Translate("todo.event_blue")
			evUrgent = true
		elseif stockVoice then
			evText = i18n.Translate("todo.event_voice")
			evUrgent = true
		elseif restroomSec > 0 then
			evText = i18n.Translate("todo.event_restroom", { sec = restroomSec })
			evUrgent = true
		elseif lightMode == "Outage" then
			evText = i18n.Translate("todo.event_outage")
			evUrgent = true
		end
		setRowVisual(rows[7], evText, evDone, evUrgent)

		if collapsedAlertDot then
			collapsedAlertDot.Visible = urgent1 or counterUrgent or shelfUrgent or cleanUrgent or anomUrgent or windowUrgent or evUrgent
		end
	end)
end

local function setTodoOpen(open: boolean, playSfx: boolean?)
	if isOpen == open then
		return
	end
	isOpen = open
	toggleToken += 1
	local myToken = toggleToken

	if paperSheet and paperShadow then
		applyResponsiveTodoLayout()
		if isOpen then
			paperSheet.Size = UDim2.new(0, 16, 0, SHEET_HEIGHT)
			paperShadow.Size = UDim2.new(0, 16, 0, SHEET_HEIGHT)
			paperSheet.Visible = true
			paperShadow.Visible = true
			TweenService:Create(paperSheet, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = UDim2.new(0, SHEET_WIDTH, 0, SHEET_HEIGHT),
			}):Play()
			TweenService:Create(paperShadow, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = UDim2.new(0, SHEET_WIDTH, 0, SHEET_HEIGHT),
			}):Play()
		else
			local tw = TweenService:Create(paperSheet, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Size = UDim2.new(0, 16, 0, SHEET_HEIGHT),
			})
			TweenService:Create(paperShadow, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Size = UDim2.new(0, 16, 0, SHEET_HEIGHT),
			}):Play()
			tw:Play()
			task.delay(0.19, function()
				if toggleToken == myToken and not isOpen then
					if paperSheet then
						paperSheet.Visible = false
						paperSheet.Size = UDim2.new(0, SHEET_WIDTH, 0, SHEET_HEIGHT)
					end
					if paperShadow then
						paperShadow.Visible = false
						paperShadow.Size = UDim2.new(0, SHEET_WIDTH, 0, SHEET_HEIGHT)
					end
				end
			end)
		end
	end
	if collapsedTab then
		collapsedTab.Visible = todoUnlocked and not isOpen
	end
	if playSfx and atmosphereController then
		atmosphereController:PlaySfx("SfxPageFlip", nil, 1.15)
	end
end

function TodoPaperUIController:CloseTodoPaper()
	setTodoOpen(false, false)
end

function TodoPaperUIController:ToggleTodoPaper()
	if not todoUnlocked then
		if rulebookController and rulebookController.ShowToast then
			rulebookController:ShowToast(i18n.Translate("doc.todo_locked"), true)
		end
		return
	end
	setTodoOpen(not isOpen, true)
end

function TodoPaperUIController:SetTemporarilyHidden(hidden: boolean)
	tempHidden = hidden
	applyTodoUnlockVisuals()
end

function TodoPaperUIController:IsUnlocked(): boolean
	return todoUnlocked
end

function TodoPaperUIController:IsOpen(): boolean
	return isOpen
end

return TodoPaperUIController
