--!strict
--[[
	Moon Mart — 3D Jumpscare Rig & Shaking Strobe Sequence, Death/Game Over Screen & End-of-Shift Receipt Report
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local BloodStainDecor = require(Shared.UI.BloodStainDecor)
local Theme = require(Shared.UI.Theme)
local SettingsPanel = require(Shared.UI.SettingsPanel)
local ViewportFit = require(Shared.UI.ViewportFit)
local Types = require(Shared.Types)

-- docs/19: Settings -> Graphics -> Reduce Flashing turns colour strobes into steady tints
local function reduceFlashing(): boolean
	return SettingsPanel.GetState().ReduceFlashing == true
end
local Haunter = require(Shared.ShiftHaunter)
local HaunterApparitions = require(script.Parent.HaunterApparitions)
local RedHuntView = require(script.Parent.RedHuntView)
local AnomalyAura = require(script.Parent.AnomalyAura)
local PeepholeView = require(script.Parent.PeepholeView)
local ManagerOfficeCutscene = require(script.Parent.ManagerOfficeCutscene)
local i18n = require(Shared.i18n)
local IndexConfig = require(Shared.Config.IndexConfig)
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)

type ServiceRegistry = Types.ServiceRegistry

local CutsceneController = {
	Name = "CutsceneController",
}

local localPlayer = Players.LocalPlayer
local cameraController: any = nil
local rulebookController: any = nil
local todoPaperController: any = nil
local equipmentViewController: any = nil
local atmosphereController: any = nil
local cctvController: any = nil
local titleMenuController: any = nil

local screenGui: ScreenGui? = nil
local blackFadeFrame: Frame? = nil
local strobeFrame: Frame? = nil
local gameOverCard: Frame? = nil
local isOverlayOpen = false
local isJumpscaring = false
local stopJumpscare: (() -> ())? = nil
local stopPrankScare: (() -> ())? = nil

-- Dynamic UI elements (mid-shift Co-op Death card only)
local goRuleLbl: TextLabel? = nil
local goTimeLbl: TextLabel? = nil
local goCoinsRow: Frame? = nil
local goCoinsLbl: TextLabel? = nil
local goCoopNoticeLbl: TextLabel? = nil
local goWatchCctvBtn: TextButton? = nil
local goRestartBtn: TextButton? = nil
local goMenuBtn: TextButton? = nil

-- Excel End-of-Shift Cutscene UI refs
local excelBackdrop: Frame? = nil
local excelContainer: Frame? = nil
local excelWindowShadow: Frame? = nil
local excelWindow: Frame? = nil
local excelWindowScale: UIScale? = nil
local excelShiftMetaLbl: TextLabel? = nil
local excelEndingBadge: Frame? = nil
local excelEndingBadgeLbl: TextLabel? = nil
local excelNameBoxLbl: TextLabel? = nil
local excelFormulaLbl: TextLabel? = nil
local excelRowsHolder: Frame? = nil
local excelFooterBand: Frame? = nil
local excelFooterTitleLbl: TextLabel? = nil
local excelFooterStatsLbl: TextLabel? = nil
local excelFooterRewardLbl: TextLabel? = nil
local excelEndlessBanner: Frame? = nil
local excelEndlessTitleLbl: TextLabel? = nil
local excelEndlessDescLbl: TextLabel? = nil
local excelStatusLbl: TextLabel? = nil
local excelSkipBtn: TextButton? = nil
local excelSelector: Frame? = nil
local excelDropdown: Frame? = nil
local excelDropSurvivedRow: Frame? = nil
local excelDropDeadRow: Frame? = nil
local excelCursor: Frame? = nil
local excelButtons: Frame? = nil
local excelNextShiftBtn: TextButton? = nil
local excelMenuBtn: TextButton? = nil
local excelWinTitleLbl: TextLabel? = nil
local excelMainTabLbl: TextLabel? = nil
local excelStatsTabLbl: TextLabel? = nil
local excelDropSurvivedLbl: TextLabel? = nil
local excelDropDeadLbl: TextLabel? = nil
local excelHeaderLabels: { { Label: TextLabel, Key: string } } = {}

local excelAnimToken = 0
local excelIsAnimating = false
local excelLastPayload: { [string]: any }? = nil
local excelEndlessUnlockedThisSummary = false
local excelRowBindings: { any } = {}
local currentKnownPhase = "TitleMenu"
local currentSummaryReason = "DawnReached"
local voteReadyCount = 0
local voteTotalCount = 1
local localHasVoted = false
local restartInvokeBusy = false

-- Co-op death: hide the death card and become a dead CCTV spectator (Watch CCTV click, or automatically a few
-- seconds after the card appears). The token cancels a pending auto-switch when the card closes another way.
local autoCctvToken = 0
local function enterCctvSpectate()
	autoCctvToken += 1
	CutsceneController:HideOverlays()
	task.spawn(function()
		Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("EnterCctvSpectate")
	end)
end

-- Death card: a staff incident report on duty paper. Design px, also passed to FitPanel and the unfold.
local REPORT_W = 560
local REPORT_H = 400
local REPORT_PAD = 40
local REPORT_LABEL_W = 130
local REPORT_BTN_W = 220
local REPORT_BTN_H = 50

-- End-of-shift Excel workbook dimensions (design px)
local EXCEL_WIN_W = 900
local EXCEL_WIN_H = 558
local EXCEL_BTN_H = 52
local EXCEL_BTN_GAP = 14
local EXCEL_TOTAL_H = EXCEL_WIN_H + EXCEL_BTN_GAP + EXCEL_BTN_H
local EXCEL_BTN_W = 248
local EXCEL_ENDLESS_BANNER_H = 58
local EXCEL_ENDLESS_GAP = 8
local EXCEL_ENDLESS_EXTRA_H = EXCEL_ENDLESS_BANNER_H + EXCEL_ENDLESS_GAP

local EXCEL_GRID_X = 14
local EXCEL_GRID_W = 872
local EXCEL_COL_ROW_W = 34
local EXCEL_COL_A_W = 86
local EXCEL_COL_B_W = 168
local EXCEL_COL_C_W = 266
local EXCEL_COL_D_W = 132
local EXCEL_COL_E_W = 186
local EXCEL_LETTER_Y = 92
local EXCEL_LETTER_H = 22
local EXCEL_HEADER_Y = EXCEL_LETTER_Y + EXCEL_LETTER_H
local EXCEL_HEADER_H = 34
local EXCEL_DATA_Y = EXCEL_HEADER_Y + EXCEL_HEADER_H
local EXCEL_ROW_H = 74
local EXCEL_MAX_ROWS = 4
local EXCEL_DROPDOWN_W = EXCEL_COL_E_W
local EXCEL_DROPDOWN_H = 72

local EXCEL_GREEN = Color3.fromRGB(33, 115, 70)
local EXCEL_GREEN_DARK = Color3.fromRGB(30, 70, 32)
local EXCEL_HEADER_BG = Color3.fromRGB(217, 234, 211)
local EXCEL_GRAY_BAR = Color3.fromRGB(230, 230, 230)
local EXCEL_RIBBON_BG = Color3.fromRGB(243, 242, 241)
local EXCEL_GRID_BORDER = Color3.fromRGB(212, 212, 212)
local EXCEL_TEXT_DARK = Color3.fromRGB(31, 31, 31)
local EXCEL_TEXT_MUTED = Color3.fromRGB(102, 102, 102)
local EXCEL_SURVIVED_BG = Color3.fromRGB(198, 239, 206)
local EXCEL_SURVIVED_FG = Color3.fromRGB(0, 97, 0)
local EXCEL_DEAD_BG = Color3.fromRGB(255, 199, 206)
local EXCEL_DEAD_FG = Color3.fromRGB(156, 0, 6)
local EXCEL_ROW_DEAD_WASH = Color3.fromRGB(255, 244, 245)

local EXCEL_COL_X = {
	ROW = 0,
	A = EXCEL_COL_ROW_W,
	B = EXCEL_COL_ROW_W + EXCEL_COL_A_W,
	C = EXCEL_COL_ROW_W + EXCEL_COL_A_W + EXCEL_COL_B_W,
	D = EXCEL_COL_ROW_W + EXCEL_COL_A_W + EXCEL_COL_B_W + EXCEL_COL_C_W,
	E = EXCEL_COL_ROW_W + EXCEL_COL_A_W + EXCEL_COL_B_W + EXCEL_COL_C_W + EXCEL_COL_D_W,
}

local DIFFICULTY_KEYS: { [string]: string } = {
	Normal = "lobby.difficulty_normal",
	Nightmare = "lobby.difficulty_nightmare",
	Endless = "lobby.difficulty_endless",
}

local function fieldLabel(key: string, param: string): string
	local text = i18n.Translate(key, { [param] = "" })
	return (string.gsub(text, "^%s*(.-)%s*$", "%1"))
end

local function refreshContinueVoteButtons()
	local total = math.max(1, voteTotalCount)
	local key = if currentSummaryReason == "AllEliminated" then "gameover.restart_vote" else "summary.continue_vote"
	local baseText = i18n.Translate(key, {
		ready = tostring(voteReadyCount),
		total = tostring(total),
	})
	local label = if localHasVoted and voteReadyCount < total then (`✓ {baseText}`) else baseText
	if excelNextShiftBtn then
		excelNextShiftBtn.Text = label
		excelNextShiftBtn.BackgroundColor3 = if localHasVoted then Color3.fromRGB(30, 70, 32) else Color3.fromRGB(33, 115, 70)
	end
	if goRestartBtn then
		goRestartBtn.Text = label
	end
end

local function invokeContinueOrRestartVote()
	if restartInvokeBusy then
		return
	end
	restartInvokeBusy = true
	task.spawn(function()
		local ok, invokedOk, resMode = pcall(function()
			return Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("RestartShift")
		end)
		restartInvokeBusy = false
		if ok and invokedOk and resMode == "ShiftRestarted" then
			CutsceneController:HideOverlays()
		end
	end)
end

local function makeButton(
	parent: Instance,
	text: string,
	order: number,
	width: number,
	fill: Color3,
	fillAlpha: number,
	ink: Color3,
	edge: Color3
): TextButton
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(0, width, 1, 0)
	btn.LayoutOrder = order
	btn.BackgroundColor3 = fill
	btn.BackgroundTransparency = fillAlpha
	btn.BorderSizePixel = 0
	btn.Font = Theme.Font.Printed
	btn.TextSize = Theme.TextSize.Label
	btn.TextScaled = true
	btn.TextWrapped = true
	btn.TextColor3 = ink
	btn.Text = text
	btn.ZIndex = 34
	btn.Parent = parent
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.Parent = btn
	local cap = Instance.new("UITextSizeConstraint")
	cap.MaxTextSize = Theme.TextSize.Label
	cap.MinTextSize = 12
	cap.Parent = btn
	Theme.Corner(btn, 2)
	Theme.Stroke(btn, edge, 1.5)
	return btn
end

-- Adds a transparent expanded touch hit target so scaled buttons stay >= 44px tall on 667x375 / 844x390 phones
local function attachTouchHitPad(btn: TextButton, extraW: number, targetHeight: number, onActivate: () -> ())
	local padBtn = Instance.new("TextButton")
	padBtn.Name = "TouchHitPad"
	padBtn.AnchorPoint = Vector2.new(0.5, 0.5)
	padBtn.Position = UDim2.fromScale(0.5, 0.5)
	padBtn.Size = UDim2.new(1, extraW, 0, targetHeight)
	padBtn.BackgroundTransparency = 1
	padBtn.Text = ""
	padBtn.ZIndex = btn.ZIndex + 2
	padBtn.Parent = btn
	padBtn.Activated:Connect(onActivate)
end

local function animatePageUnfold(card: Frame, targetW: number, targetH: number)
	card.ClipsDescendants = true
	card.Size = UDim2.new(0, 44, 0, targetH)
	card.Visible = true
	TweenService:Create(card, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = UDim2.new(0, targetW, 0, targetH),
	}):Play()
	if atmosphereController then
		atmosphereController:PlaySfx("SfxPageFlip")
	end
end

local function findCameraPoint(cameraId: string): BasePart?
	for _, point in ipairs(CollectionService:GetTagged(Constants.Tags.CutsceneCameraPoint)) do
		if point:IsA("BasePart") and point:GetAttribute(Constants.Attributes.CameraId) == cameraId then
			return point
		end
	end
	return nil
end


local function buildUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartCutsceneGui")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartCutsceneGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 35
	gui.Parent = pg
	screenGui = gui

	local fade = Instance.new("Frame")
	fade.Name = "BlackFadeScreen"
	fade.Size = UDim2.fromScale(1, 1)
	fade.BackgroundColor3 = Theme.Color.Soot
	fade.BackgroundTransparency = 1
	fade.BorderSizePixel = 0
	fade.Visible = false
	fade.ZIndex = 28
	fade.Parent = gui
	blackFadeFrame = fade

	local flash = Instance.new("Frame")
	flash.Name = "JumpscareStrobeFlash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Theme.Color.BloodBright
	flash.BackgroundTransparency = 1
	flash.Visible = false
	flash.ZIndex = 50
	flash.Parent = gui
	strobeFrame = flash

	-- === GAME OVER CARD (staff incident report on duty paper, filled in by hand, VOID stamped) ===
	local goCard = Instance.new("Frame")
	goCard.Name = "GameOverCard"
	goCard.AnchorPoint = Vector2.new(0.5, 0.5)
	goCard.Position = UDim2.fromScale(0.5, 0.5)
	goCard.Size = UDim2.new(0, REPORT_W, 0, REPORT_H)
	goCard.BackgroundColor3 = Theme.Color.DutyPaper
	goCard.BackgroundTransparency = Theme.Alpha.Paper
	goCard.BorderSizePixel = 0
	goCard.Visible = false
	goCard.ZIndex = 30
	goCard.Parent = gui
	ViewportFit.FitPanel(goCard, REPORT_W, REPORT_H) -- keep the death card's buttons on-screen on phones
	Theme.Corner(goCard, 2)
	Theme.Stroke(goCard, Theme.Color.PaperShade, 1.2)
	Theme.SketchBorder(goCard, Theme.Color.Ballpoint, 0.16, 35, 2)
	Theme.SketchCrosshatch(goCard, "TopRight", Theme.Color.PencilDust, 0.72, 31)
	BloodStainDecor.AddCornerSmudge(goCard, "BottomRight", 1, 31, 0.5)
	gameOverCard = goCard

	local goUnlock = Instance.new("TextButton")
	goUnlock.Size = UDim2.fromOffset(1, 1)
	goUnlock.BackgroundTransparency = 1
	goUnlock.Text = ""
	goUnlock.Modal = true
	goUnlock.Parent = goCard

	local goTitle = Instance.new("TextLabel")
	goTitle.Name = "Title"
	goTitle.Position = UDim2.fromOffset(REPORT_PAD, 30)
	goTitle.Size = UDim2.new(1, -(REPORT_PAD + 200), 0, 40) -- leaves the top-right corner to the VOID stamp
	goTitle.BackgroundTransparency = 1
	goTitle.Font = Theme.Font.Printed
	goTitle.TextSize = Theme.TextSize.Title
	goTitle.TextXAlignment = Enum.TextXAlignment.Left
	goTitle.TextColor3 = Theme.Color.Ballpoint
	goTitle.Text = i18n.Translate("gameover.title")
	goTitle.ZIndex = 34
	goTitle.Parent = goCard

	Theme.SketchRule(
		goCard,
		UDim2.fromOffset(REPORT_PAD, 74),
		UDim2.new(1, -REPORT_PAD * 2, 0, 5),
		Theme.Color.Ballpoint,
		0.35,
		33,
		"TitleRule"
	)

	-- The one loud moment in the whole UI
	local voidStamp = Theme.Stamp(goCard, i18n.Translate("gameover.void_stamp"), -11, 36)
	voidStamp.Name = "VoidStamp"
	voidStamp.AnchorPoint = Vector2.new(1, 0)
	voidStamp.Position = UDim2.new(1, -34, 0, 22)

	-- Form fields stack in a list so hidden rows (coins, co-op note) leave no gap
	local fields = Instance.new("Frame")
	fields.Name = "Fields"
	fields.Position = UDim2.fromOffset(REPORT_PAD, 86)
	fields.Size = UDim2.new(1, -REPORT_PAD * 2, 0, 190)
	fields.BackgroundTransparency = 1
	fields.ZIndex = 33
	fields.Parent = goCard
	local fieldsLayout = Instance.new("UIListLayout")
	fieldsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	fieldsLayout.Padding = UDim.new(0, 4)
	fieldsLayout.Parent = fields

	-- Printed label on the left; the handwritten value sits on the form's write-on line
	local function addField(order: number, labelText: string, height: number): (Frame, TextLabel)
		local row = Instance.new("Frame")
		row.Name = "Field"
		row.Size = UDim2.new(1, 0, 0, height)
		row.BackgroundTransparency = 1
		row.LayoutOrder = order
		row.ZIndex = 33
		row.Parent = fields

		local label = Instance.new("TextLabel")
		label.Name = "Label"
		label.AnchorPoint = Vector2.new(0, 1)
		label.Position = UDim2.new(0, 0, 1, -3)
		label.Size = UDim2.fromOffset(REPORT_LABEL_W, 30)
		label.BackgroundTransparency = 1
		label.Font = Theme.Font.Printed
		label.TextSize = Theme.TextSize.Label
		label.TextColor3 = Theme.Color.PaperInkMuted
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Bottom
		label.Text = labelText
		label.ZIndex = 34
		label.Parent = row

		local value = Instance.new("TextLabel")
		value.Name = "Value"
		value.Position = UDim2.fromOffset(REPORT_LABEL_W, 0)
		value.Size = UDim2.new(1, -REPORT_LABEL_W, 1, -3)
		value.BackgroundTransparency = 1
		value.Font = Theme.Font.Hand
		value.TextSize = Theme.TextSize.Lead
		value.TextColor3 = Theme.Color.Ballpoint
		value.TextWrapped = true
		value.TextXAlignment = Enum.TextXAlignment.Left
		value.TextYAlignment = Enum.TextYAlignment.Bottom
		value.Text = ""
		value.ZIndex = 34
		value.Parent = row

		local line = Instance.new("Frame")
		line.Name = "WriteOnLine"
		line.Position = UDim2.new(0, REPORT_LABEL_W, 1, -1)
		line.Size = UDim2.new(1, -REPORT_LABEL_W, 0, 1)
		line.BackgroundColor3 = Theme.Color.Ballpoint
		line.BackgroundTransparency = Theme.Alpha.RuledLine
		line.BorderSizePixel = 0
		line.ZIndex = 33
		line.Parent = row
		return row, value
	end

	-- The cause row is tall enough for a rule name that wraps onto a second line
	local _, causeValue = addField(1, fieldLabel("gameover.rule_violated", "rule"), 60)
	goRuleLbl = causeValue
	local _, timeValue = addField(2, fieldLabel("gameover.time_reached", "time"), 36)
	goTimeLbl = timeValue
	local coinsRow, coinsValue = addField(3, fieldLabel("menu.coins_label", "coins"), 36)
	coinsRow.Visible = false
	goCoinsRow = coinsRow
	goCoinsLbl = coinsValue

	local coopLbl = Instance.new("TextLabel")
	coopLbl.Name = "CoopNote"
	coopLbl.Size = UDim2.new(1, 0, 0, 30)
	coopLbl.LayoutOrder = 4
	coopLbl.BackgroundTransparency = 1
	coopLbl.Font = Theme.Font.Hand
	coopLbl.TextSize = Theme.TextSize.Lead
	coopLbl.TextWrapped = true
	coopLbl.TextXAlignment = Enum.TextXAlignment.Left
	coopLbl.TextYAlignment = Enum.TextYAlignment.Bottom
	coopLbl.TextColor3 = Theme.Color.PaperInkMuted
	coopLbl.Visible = false
	coopLbl.ZIndex = 34
	coopLbl.Parent = fields
	goCoopNoticeLbl = coopLbl

	-- Printed-form buttons. Watch CCTV and Restart never show together, so whichever is visible takes the
	-- primary slot on the left; the list layout skips hidden buttons.
	local goButtons = Instance.new("Frame")
	goButtons.Name = "Buttons"
	goButtons.Position = UDim2.new(0, REPORT_PAD, 1, -(30 + REPORT_BTN_H))
	goButtons.Size = UDim2.new(1, -REPORT_PAD * 2, 0, REPORT_BTN_H)
	goButtons.BackgroundTransparency = 1
	goButtons.ZIndex = 33
	goButtons.Parent = goCard
	local goButtonsLayout = Instance.new("UIListLayout")
	goButtonsLayout.FillDirection = Enum.FillDirection.Horizontal
	goButtonsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	goButtonsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	goButtonsLayout.Padding = UDim.new(0, 14)
	goButtonsLayout.Parent = goButtons

	local watchBtn = makeButton(
		goButtons,
		i18n.Translate("gameover.watch_cctv"),
		1,
		REPORT_BTN_W,
		Theme.Color.Ballpoint,
		0,
		Theme.Color.DutyPaper,
		Theme.Color.Ballpoint
	)
	watchBtn.Name = "WatchCctv"
	watchBtn.Visible = false
	goWatchCctvBtn = watchBtn
	watchBtn.MouseButton1Click:Connect(enterCctvSpectate)
	attachTouchHitPad(watchBtn, 8, 56, enterCctvSpectate)

	local restartBtn = makeButton(
		goButtons,
		i18n.Translate("gameover.restart_shift"),
		2,
		REPORT_BTN_W,
		Theme.Color.Ballpoint,
		0,
		Theme.Color.DutyPaper,
		Theme.Color.Ballpoint
	)
	restartBtn.Name = "Restart"
	goRestartBtn = restartBtn
	restartBtn.MouseButton1Click:Connect(invokeContinueOrRestartVote)
	attachTouchHitPad(restartBtn, 8, 56, invokeContinueOrRestartVote)

	-- Label is "Leave shift" while teammates are still alive, "Menu" otherwise (set when the card opens).
	-- Either way it only takes this player out.
	local function returnToMenuFromCard()
		CutsceneController:HideOverlays()
		task.spawn(function()
			Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("ReturnToMenu")
		end)
	end
	local menuBtn = makeButton(
		goButtons,
		i18n.Translate("gameover.return_menu"),
		3,
		REPORT_BTN_W,
		Theme.Color.DutyPaper,
		0,
		Theme.Color.Ballpoint,
		Theme.Color.Ballpoint
	)
	menuBtn.Name = "Menu"
	goMenuBtn = menuBtn
	menuBtn.MouseButton1Click:Connect(returnToMenuFromCard)
	attachTouchHitPad(menuBtn, 8, 56, returnToMenuFromCard)

	-- === END-OF-SHIFT EXCEL CUTSCENE WORKBOOK (replaces receipt & AllEliminated screen) ===
	local function addBorder(parent: GuiObject, col: Color3?)
		Theme.Stroke(parent, col or EXCEL_GRID_BORDER, 1, 0)
	end

	local backdrop = Instance.new("Frame")
	backdrop.Name = "ExcelCutsceneBackdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Theme.Color.Soot
	backdrop.BackgroundTransparency = 0.32
	backdrop.BorderSizePixel = 0
	backdrop.Visible = false
	backdrop.ZIndex = 29
	backdrop.Parent = gui
	excelBackdrop = backdrop

	local container = Instance.new("Frame")
	container.Name = "ExcelCutsceneContainer"
	container.AnchorPoint = Vector2.new(0.5, 0.5)
	container.Position = UDim2.fromScale(0.5, 0.5)
	container.Size = UDim2.fromOffset(EXCEL_WIN_W, EXCEL_TOTAL_H)
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.Visible = false
	container.ZIndex = 30
	container.Parent = gui
	ViewportFit.FitPanel(container, EXCEL_WIN_W, EXCEL_TOTAL_H + EXCEL_ENDLESS_EXTRA_H)
	excelContainer = container

	local exUnlock = Instance.new("TextButton")
	exUnlock.Name = "CursorUnlockModal"
	exUnlock.Size = UDim2.fromOffset(1, 1)
	exUnlock.BackgroundTransparency = 1
	exUnlock.Text = ""
	exUnlock.Modal = true
	exUnlock.Parent = container

	local winShadow = Instance.new("Frame")
	winShadow.Name = "WindowShadow"
	winShadow.Position = UDim2.fromOffset(6, 8)
	winShadow.Size = UDim2.fromOffset(EXCEL_WIN_W, EXCEL_WIN_H)
	winShadow.BackgroundColor3 = Theme.Color.Soot
	winShadow.BackgroundTransparency = 0.55
	winShadow.BorderSizePixel = 0
	winShadow.ZIndex = 30
	winShadow.Parent = container
	Theme.Corner(winShadow, 4)
	excelWindowShadow = winShadow

	local win = Instance.new("Frame")
	win.Name = "ExcelWindow"
	win.Position = UDim2.fromOffset(0, 0)
	win.Size = UDim2.fromOffset(EXCEL_WIN_W, EXCEL_WIN_H)
	win.BackgroundColor3 = Color3.new(1, 1, 1)
	win.BorderSizePixel = 0
	win.ClipsDescendants = false
	win.ZIndex = 31
	win.Parent = container
	Theme.Corner(win, 4)
	Theme.Stroke(win, EXCEL_GREEN, 1.5, 0)
	excelWindow = win

	local wScale = Instance.new("UIScale")
	wScale.Name = "WindowScale"
	wScale.Scale = 1
	wScale.Parent = win
	excelWindowScale = wScale

	-- Title Bar (Excel dark green)
	local titleBar = Instance.new("Frame")
	titleBar.Name = "TitleBar"
	titleBar.Size = UDim2.new(1, 0, 0, 34)
	titleBar.BackgroundColor3 = EXCEL_GREEN
	titleBar.BorderSizePixel = 0
	titleBar.ZIndex = 32
	titleBar.Parent = win

	local xBadge = Instance.new("Frame")
	xBadge.Name = "WorkbookIcon"
	xBadge.Position = UDim2.fromOffset(10, 7)
	xBadge.Size = UDim2.fromOffset(20, 20)
	xBadge.BackgroundColor3 = Color3.fromRGB(22, 92, 53)
	xBadge.BorderSizePixel = 0
	xBadge.ZIndex = 33
	xBadge.Parent = titleBar
	Theme.Corner(xBadge, 2)
	Theme.Stroke(xBadge, Color3.new(1, 1, 1), 1, 0.25)

	local xBadgeLbl = Instance.new("TextLabel")
	xBadgeLbl.Size = UDim2.fromScale(1, 1)
	xBadgeLbl.BackgroundTransparency = 1
	xBadgeLbl.Font = Enum.Font.GothamBold
	xBadgeLbl.TextSize = 13
	xBadgeLbl.TextColor3 = Color3.new(1, 1, 1)
	xBadgeLbl.Text = "X"
	xBadgeLbl.ZIndex = 34
	xBadgeLbl.Parent = xBadge

	local winTitleLbl = Instance.new("TextLabel")
	winTitleLbl.Name = "WindowTitle"
	winTitleLbl.Position = UDim2.fromOffset(38, 0)
	winTitleLbl.Size = UDim2.fromOffset(380, 34)
	winTitleLbl.BackgroundTransparency = 1
	winTitleLbl.Font = Enum.Font.GothamMedium
	winTitleLbl.TextSize = 14
	winTitleLbl.TextColor3 = Color3.new(1, 1, 1)
	winTitleLbl.TextXAlignment = Enum.TextXAlignment.Left
	winTitleLbl.Text = i18n.Translate("excel.window_title")
	winTitleLbl.ZIndex = 33
	winTitleLbl.Parent = titleBar
	excelWinTitleLbl = winTitleLbl

	local shiftMeta = Instance.new("TextLabel")
	shiftMeta.Name = "ShiftMeta"
	shiftMeta.AnchorPoint = Vector2.new(1, 0)
	shiftMeta.Position = UDim2.new(1, -110, 0, 0)
	shiftMeta.Size = UDim2.fromOffset(260, 34)
	shiftMeta.BackgroundTransparency = 1
	shiftMeta.Font = Theme.Font.Machine
	shiftMeta.TextSize = 13
	shiftMeta.TextColor3 = EXCEL_HEADER_BG
	shiftMeta.TextXAlignment = Enum.TextXAlignment.Right
	shiftMeta.Text = "00:00 - 06:00"
	shiftMeta.ZIndex = 33
	shiftMeta.Parent = titleBar
	excelShiftMetaLbl = shiftMeta

	for cIdx, sym in ipairs({ "—", "□", "×" }) do
		local cLbl = Instance.new("TextLabel")
		cLbl.Name = `WinCtrl_{cIdx}`
		cLbl.AnchorPoint = Vector2.new(1, 0)
		cLbl.Position = UDim2.new(1, -8 - (3 - cIdx) * 30, 0, 0)
		cLbl.Size = UDim2.fromOffset(28, 34)
		cLbl.BackgroundTransparency = 1
		cLbl.Font = Enum.Font.GothamMedium
		cLbl.TextSize = 14
		cLbl.TextColor3 = Color3.new(1, 1, 1)
		cLbl.TextTransparency = 0.25
		cLbl.Text = sym
		cLbl.ZIndex = 33
		cLbl.Parent = titleBar
	end

	-- Ribbon Tabs Bar
	local ribbon = Instance.new("Frame")
	ribbon.Name = "RibbonBar"
	ribbon.Position = UDim2.fromOffset(0, 34)
	ribbon.Size = UDim2.new(1, 0, 0, 28)
	ribbon.BackgroundColor3 = EXCEL_RIBBON_BG
	ribbon.BorderSizePixel = 0
	ribbon.ZIndex = 32
	ribbon.Parent = win

	local ribLine = Instance.new("Frame")
	ribLine.Position = UDim2.new(0, 0, 1, -1)
	ribLine.Size = UDim2.new(1, 0, 0, 1)
	ribLine.BackgroundColor3 = EXCEL_GRID_BORDER
	ribLine.BorderSizePixel = 0
	ribLine.ZIndex = 33
	ribLine.Parent = ribbon

	local ribX = 8
	for idx, tabName in ipairs({ "File", "Home", "Insert", "Layout", "Formulas", "Data", "Review", "View" }) do
		local isFile = idx == 1
		local isHome = idx == 2
		local w = if #tabName > 6 then 68 else 52
		local tab = Instance.new("TextLabel")
		tab.Name = `Tab_{tabName}`
		tab.Position = UDim2.fromOffset(ribX, 3)
		tab.Size = UDim2.fromOffset(w, 22)
		tab.BackgroundColor3 = if isFile then EXCEL_GREEN else EXCEL_RIBBON_BG
		tab.BackgroundTransparency = if isFile then 0 else 1
		tab.BorderSizePixel = 0
		tab.Font = if isHome then Enum.Font.GothamBold else Enum.Font.Gotham
		tab.TextSize = 12
		tab.TextColor3 = if isFile then Color3.new(1, 1, 1) elseif isHome then EXCEL_GREEN else EXCEL_TEXT_MUTED
		tab.Text = tabName
		tab.ZIndex = 33
		tab.Parent = ribbon
		if isFile then
			Theme.Corner(tab, 2)
		elseif isHome then
			local activeBar = Instance.new("Frame")
			activeBar.Position = UDim2.new(0, 4, 1, -2)
			activeBar.Size = UDim2.new(1, -8, 0, 2)
			activeBar.BackgroundColor3 = EXCEL_GREEN
			activeBar.BorderSizePixel = 0
			activeBar.ZIndex = 34
			activeBar.Parent = tab
		end
		ribX += w + 4
	end

	local endBadge = Instance.new("Frame")
	endBadge.Name = "EndingGradeBadge"
	endBadge.AnchorPoint = Vector2.new(1, 0.5)
	endBadge.Position = UDim2.new(1, -12, 0.5, 0)
	endBadge.AutomaticSize = Enum.AutomaticSize.X
	endBadge.Size = UDim2.fromOffset(0, 20)
	endBadge.BackgroundColor3 = EXCEL_HEADER_BG
	endBadge.BorderSizePixel = 0
	endBadge.Visible = false
	endBadge.ZIndex = 34
	endBadge.Parent = ribbon
	Theme.Corner(endBadge, 3)
	Theme.Stroke(endBadge, EXCEL_GREEN, 1, 0.35)
	excelEndingBadge = endBadge

	local badgePad = Instance.new("UIPadding")
	badgePad.PaddingLeft = UDim.new(0, 8)
	badgePad.PaddingRight = UDim.new(0, 8)
	badgePad.Parent = endBadge

	local endBadgeLbl = Instance.new("TextLabel")
	endBadgeLbl.Name = "BadgeText"
	endBadgeLbl.AutomaticSize = Enum.AutomaticSize.X
	endBadgeLbl.Size = UDim2.fromOffset(0, 20)
	endBadgeLbl.BackgroundTransparency = 1
	endBadgeLbl.Font = Enum.Font.GothamBold
	endBadgeLbl.TextSize = 12
	endBadgeLbl.TextColor3 = EXCEL_GREEN_DARK
	endBadgeLbl.Text = ""
	endBadgeLbl.ZIndex = 35
	endBadgeLbl.Parent = endBadge
	excelEndingBadgeLbl = endBadgeLbl

	-- Formula Bar (NameBox + fx + FormulaText)
	local formulaBar = Instance.new("Frame")
	formulaBar.Name = "FormulaBar"
	formulaBar.Position = UDim2.fromOffset(0, 62)
	formulaBar.Size = UDim2.new(1, 0, 0, 26)
	formulaBar.BackgroundColor3 = Color3.new(1, 1, 1)
	formulaBar.BorderSizePixel = 0
	formulaBar.ZIndex = 32
	formulaBar.Parent = win

	local formLine = Instance.new("Frame")
	formLine.Position = UDim2.new(0, 0, 1, -1)
	formLine.Size = UDim2.new(1, 0, 0, 1)
	formLine.BackgroundColor3 = EXCEL_GRID_BORDER
	formLine.BorderSizePixel = 0
	formLine.ZIndex = 33
	formLine.Parent = formulaBar

	local nameBox = Instance.new("Frame")
	nameBox.Name = "NameBox"
	nameBox.Position = UDim2.fromOffset(14, 3)
	nameBox.Size = UDim2.fromOffset(74, 20)
	nameBox.BackgroundColor3 = Color3.new(1, 1, 1)
	nameBox.BorderSizePixel = 0
	nameBox.ZIndex = 33
	nameBox.Parent = formulaBar
	addBorder(nameBox)

	local nameBoxLbl = Instance.new("TextLabel")
	nameBoxLbl.Size = UDim2.fromScale(1, 1)
	nameBoxLbl.BackgroundTransparency = 1
	nameBoxLbl.Font = Theme.Font.Machine
	nameBoxLbl.TextSize = 12
	nameBoxLbl.TextColor3 = EXCEL_TEXT_DARK
	nameBoxLbl.Text = "A2"
	nameBoxLbl.ZIndex = 34
	nameBoxLbl.Parent = nameBox
	excelNameBoxLbl = nameBoxLbl

	local fxLbl = Instance.new("TextLabel")
	fxLbl.Name = "FxSymbol"
	fxLbl.Position = UDim2.fromOffset(94, 3)
	fxLbl.Size = UDim2.fromOffset(26, 20)
	fxLbl.BackgroundTransparency = 1
	fxLbl.Font = Enum.Font.GothamBold
	fxLbl.TextSize = 12
	fxLbl.TextColor3 = EXCEL_TEXT_MUTED
	fxLbl.Text = "fx"
	fxLbl.ZIndex = 34
	fxLbl.Parent = formulaBar

	local formulaBox = Instance.new("Frame")
	formulaBox.Name = "FormulaBox"
	formulaBox.Position = UDim2.fromOffset(124, 3)
	formulaBox.Size = UDim2.new(1, -138, 0, 20)
	formulaBox.BackgroundColor3 = Color3.fromRGB(252, 252, 252)
	formulaBox.BorderSizePixel = 0
	formulaBox.ZIndex = 33
	formulaBox.Parent = formulaBar
	addBorder(formulaBox)

	local formulaTxt = Instance.new("TextLabel")
	formulaTxt.Name = "FormulaText"
	formulaTxt.Position = UDim2.fromOffset(8, 0)
	formulaTxt.Size = UDim2.new(1, -16, 1, 0)
	formulaTxt.BackgroundTransparency = 1
	formulaTxt.Font = Theme.Font.Machine
	formulaTxt.TextSize = 12
	formulaTxt.TextColor3 = EXCEL_TEXT_DARK
	formulaTxt.TextXAlignment = Enum.TextXAlignment.Left
	formulaTxt.TextTruncate = Enum.TextTruncate.AtEnd
	formulaTxt.Text = ""
	formulaTxt.ZIndex = 34
	formulaTxt.Parent = formulaBox
	excelFormulaLbl = formulaTxt

	-- Column Letters Row ("" | A | B | C | D | E)
	local letterSpecs = {
		{ Name = "Corner", X = EXCEL_COL_X.ROW, W = EXCEL_COL_ROW_W, Text = "" },
		{ Name = "ColA", X = EXCEL_COL_X.A, W = EXCEL_COL_A_W, Text = "A" },
		{ Name = "ColB", X = EXCEL_COL_X.B, W = EXCEL_COL_B_W, Text = "B" },
		{ Name = "ColC", X = EXCEL_COL_X.C, W = EXCEL_COL_C_W, Text = "C" },
		{ Name = "ColD", X = EXCEL_COL_X.D, W = EXCEL_COL_D_W, Text = "D" },
		{ Name = "ColE", X = EXCEL_COL_X.E, W = EXCEL_COL_E_W, Text = "E" },
	}
	for _, spec in ipairs(letterSpecs) do
		local cell = Instance.new("TextLabel")
		cell.Name = `Letter_{spec.Name}`
		cell.Position = UDim2.fromOffset(EXCEL_GRID_X + spec.X, EXCEL_LETTER_Y)
		cell.Size = UDim2.fromOffset(spec.W, EXCEL_LETTER_H)
		cell.BackgroundColor3 = EXCEL_GRAY_BAR
		cell.BorderSizePixel = 0
		cell.Font = Enum.Font.GothamMedium
		cell.TextSize = 12
		cell.TextColor3 = EXCEL_TEXT_MUTED
		cell.Text = spec.Text
		cell.ZIndex = 33
		cell.Parent = win
		addBorder(cell, Color3.fromRGB(198, 198, 198))
	end

	-- Spreadsheet Table Header (Row 1)
	table.clear(excelHeaderLabels)
	local headerSpecs = {
		{ Name = "Row1", X = EXCEL_COL_X.ROW, W = EXCEL_COL_ROW_W, Key = nil, Literal = "1" },
		{ Name = "HdrA", X = EXCEL_COL_X.A, W = EXCEL_COL_A_W, Key = "excel.col_avatar" },
		{ Name = "HdrB", X = EXCEL_COL_X.B, W = EXCEL_COL_B_W, Key = "excel.col_name" },
		{ Name = "HdrC", X = EXCEL_COL_X.C, W = EXCEL_COL_C_W, Key = "excel.col_rules" },
		{ Name = "HdrD", X = EXCEL_COL_X.D, W = EXCEL_COL_D_W, Key = "excel.col_duration" },
		{ Name = "HdrE", X = EXCEL_COL_X.E, W = EXCEL_COL_E_W, Key = "excel.col_status" },
	}
	for _, spec in ipairs(headerSpecs) do
		local isRowNum = spec.Key == nil
		local hdr = Instance.new("TextLabel")
		hdr.Name = spec.Name
		hdr.Position = UDim2.fromOffset(EXCEL_GRID_X + spec.X, EXCEL_HEADER_Y)
		hdr.Size = UDim2.fromOffset(spec.W, EXCEL_HEADER_H)
		hdr.BackgroundColor3 = if isRowNum then EXCEL_GRAY_BAR else EXCEL_HEADER_BG
		hdr.BorderSizePixel = 0
		hdr.Font = Enum.Font.GothamBold
		hdr.TextSize = if isRowNum then 12 else 14
		hdr.TextColor3 = if isRowNum then EXCEL_TEXT_MUTED else EXCEL_GREEN_DARK
		hdr.Text = if spec.Key then i18n.Translate(spec.Key) else (spec.Literal or "")
		hdr.ZIndex = 33
		hdr.Parent = win
		addBorder(hdr, if isRowNum then Color3.fromRGB(198, 198, 198) else Color3.fromRGB(172, 198, 174))
		if spec.Key then
			table.insert(excelHeaderLabels, { Label = hdr, Key = spec.Key })
		end
	end

	-- Data Rows Holder (4 rows high = 296 px)
	local rowsHolder = Instance.new("Frame")
	rowsHolder.Name = "ExcelRowsHolder"
	rowsHolder.Position = UDim2.fromOffset(EXCEL_GRID_X, EXCEL_DATA_Y)
	rowsHolder.Size = UDim2.fromOffset(EXCEL_GRID_W, EXCEL_MAX_ROWS * EXCEL_ROW_H)
	rowsHolder.BackgroundColor3 = Color3.new(1, 1, 1)
	rowsHolder.BorderSizePixel = 0
	rowsHolder.ClipsDescendants = false
	rowsHolder.ZIndex = 32
	rowsHolder.Parent = win
	excelRowsHolder = rowsHolder

	-- Bottom Summary Footer Strip (SUM totals band, revealed after dropdown animations finish)
	local footer = Instance.new("Frame")
	footer.Name = "ExcelSummaryFooter"
	footer.Position = UDim2.fromOffset(EXCEL_GRID_X, EXCEL_DATA_Y + EXCEL_MAX_ROWS * EXCEL_ROW_H + 8)
	footer.Size = UDim2.fromOffset(EXCEL_GRID_W, 66)
	footer.BackgroundColor3 = Color3.fromRGB(246, 248, 246)
	footer.BorderSizePixel = 0
	footer.Visible = false
	footer.ZIndex = 33
	footer.Parent = win
	addBorder(footer, Color3.fromRGB(198, 212, 200))
	excelFooterBand = footer

	local fTitle = Instance.new("TextLabel")
	fTitle.Name = "FooterEndingTitle"
	fTitle.Position = UDim2.fromOffset(12, 6)
	fTitle.Size = UDim2.new(0.62, -12, 0, 24)
	fTitle.BackgroundTransparency = 1
	fTitle.Font = Enum.Font.GothamBold
	fTitle.TextSize = 16
	fTitle.TextColor3 = EXCEL_GREEN_DARK
	fTitle.TextXAlignment = Enum.TextXAlignment.Left
	fTitle.TextTruncate = Enum.TextTruncate.AtEnd
	fTitle.Text = ""
	fTitle.ZIndex = 34
	fTitle.Parent = footer
	excelFooterTitleLbl = fTitle

	local fStats = Instance.new("TextLabel")
	fStats.Name = "FooterStats"
	fStats.Position = UDim2.fromOffset(12, 34)
	fStats.Size = UDim2.new(0.68, -12, 0, 24)
	fStats.BackgroundTransparency = 1
	fStats.Font = Enum.Font.Gotham
	fStats.TextSize = 13
	fStats.TextColor3 = EXCEL_TEXT_MUTED
	fStats.TextXAlignment = Enum.TextXAlignment.Left
	fStats.TextTruncate = Enum.TextTruncate.AtEnd
	fStats.Text = ""
	fStats.ZIndex = 34
	fStats.Parent = footer
	excelFooterStatsLbl = fStats

	local fReward = Instance.new("TextLabel")
	fReward.Name = "FooterReward"
	fReward.AnchorPoint = Vector2.new(1, 0.5)
	fReward.Position = UDim2.new(1, -14, 0.5, 0)
	fReward.Size = UDim2.fromOffset(280, 60)
	fReward.BackgroundTransparency = 1
	fReward.Font = Theme.Font.Machine
	fReward.TextSize = 15
	fReward.TextScaled = true
	fReward.TextColor3 = EXCEL_GREEN
	fReward.TextXAlignment = Enum.TextXAlignment.Right
	fReward.TextYAlignment = Enum.TextYAlignment.Center
	fReward.TextWrapped = true
	fReward.Text = ""
	fReward.ZIndex = 34
	fReward.Parent = footer
	local fRewardCap = Instance.new("UITextSizeConstraint")
	fRewardCap.MaxTextSize = 15
	fRewardCap.MinTextSize = 11
	fRewardCap.Parent = fReward
	excelFooterRewardLbl = fReward

	-- Day 5 Endless Unlocked celebration banner (shown below ExcelSummaryFooter only on the shift that unlocks Endless)
	local endlessBanner = Instance.new("Frame")
	endlessBanner.Name = "EndlessUnlockedBanner"
	endlessBanner.Position = UDim2.fromOffset(EXCEL_GRID_X, EXCEL_DATA_Y + EXCEL_MAX_ROWS * EXCEL_ROW_H + 8 + 66 + EXCEL_ENDLESS_GAP)
	endlessBanner.Size = UDim2.fromOffset(EXCEL_GRID_W, EXCEL_ENDLESS_BANNER_H)
	endlessBanner.BackgroundColor3 = Theme.Color.StripPaper:Lerp(Theme.Color.BrassLight, 0.3)
	endlessBanner.BorderSizePixel = 0
	endlessBanner.Visible = false
	endlessBanner.ZIndex = 33
	endlessBanner.Parent = win
	Theme.Corner(endlessBanner, 3)
	Theme.Stroke(endlessBanner, Theme.Color.SignAmber, 1.5, 0.1)
	Theme.SketchBorder(endlessBanner, Theme.Color.SignAmber, 0.35, 34, 0)
	excelEndlessBanner = endlessBanner

	local endlessAccent = Instance.new("Frame")
	endlessAccent.Name = "AccentBar"
	endlessAccent.Position = UDim2.fromOffset(0, 0)
	endlessAccent.Size = UDim2.new(0, 6, 1, 0)
	endlessAccent.BackgroundColor3 = Theme.Color.SignAmber
	endlessAccent.BorderSizePixel = 0
	endlessAccent.ZIndex = 34
	endlessAccent.Parent = endlessBanner

	local endlessBadge = Instance.new("Frame")
	endlessBadge.Name = "StarBadge"
	endlessBadge.AnchorPoint = Vector2.new(0, 0.5)
	endlessBadge.Position = UDim2.new(0, 16, 0.5, 0)
	endlessBadge.Size = UDim2.fromOffset(36, 36)
	endlessBadge.BackgroundColor3 = Theme.Color.SignAmber
	endlessBadge.BorderSizePixel = 0
	endlessBadge.ZIndex = 34
	endlessBadge.Parent = endlessBanner
	Theme.Corner(endlessBadge, 4)

	local endlessStar = Instance.new("TextLabel")
	endlessStar.Name = "StarIcon"
	endlessStar.Size = UDim2.fromScale(1, 1)
	endlessStar.BackgroundTransparency = 1
	endlessStar.Font = Theme.Font.Printed
	endlessStar.TextSize = 22
	endlessStar.TextColor3 = Theme.Color.StripPaper
	endlessStar.Text = "★"
	endlessStar.ZIndex = 35
	endlessStar.Parent = endlessBadge

	local endlessTitle = Instance.new("TextLabel")
	endlessTitle.Name = "EndlessTitle"
	endlessTitle.Position = UDim2.fromOffset(64, 5)
	endlessTitle.Size = UDim2.new(1, -76, 0, 24)
	endlessTitle.BackgroundTransparency = 1
	endlessTitle.Font = Theme.Font.Printed
	endlessTitle.TextSize = Theme.TextSize.Body
	endlessTitle.TextScaled = true
	endlessTitle.TextColor3 = Theme.Color.SignAmber:Lerp(Theme.Color.Ballpoint, 0.45)
	endlessTitle.TextXAlignment = Enum.TextXAlignment.Left
	endlessTitle.TextTruncate = Enum.TextTruncate.AtEnd
	endlessTitle.Text = i18n.Translate("summary.endless_unlocked_title")
	endlessTitle.ZIndex = 35
	endlessTitle.Parent = endlessBanner
	local eTitleCap = Instance.new("UITextSizeConstraint")
	eTitleCap.MaxTextSize = Theme.TextSize.Label
	eTitleCap.MinTextSize = 13
	eTitleCap.Parent = endlessTitle
	excelEndlessTitleLbl = endlessTitle

	local endlessDesc = Instance.new("TextLabel")
	endlessDesc.Name = "EndlessDesc"
	endlessDesc.Position = UDim2.fromOffset(64, 30)
	endlessDesc.Size = UDim2.new(1, -76, 0, 22)
	endlessDesc.BackgroundTransparency = 1
	endlessDesc.Font = Theme.Font.Hand
	endlessDesc.TextSize = Theme.TextSize.Body
	endlessDesc.TextScaled = true
	endlessDesc.TextColor3 = Theme.Color.Ballpoint
	endlessDesc.TextXAlignment = Enum.TextXAlignment.Left
	endlessDesc.TextTruncate = Enum.TextTruncate.AtEnd
	endlessDesc.Text = i18n.Translate("summary.endless_unlocked_desc")
	endlessDesc.ZIndex = 35
	endlessDesc.Parent = endlessBanner
	local eDescCap = Instance.new("UITextSizeConstraint")
	eDescCap.MaxTextSize = Theme.TextSize.Body
	eDescCap.MinTextSize = 12
	eDescCap.Parent = endlessDesc
	excelEndlessDescLbl = endlessDesc

	-- Bottom Sheet Tabs & Status Bar
	local statusBar = Instance.new("Frame")
	statusBar.Name = "SheetStatusBar"
	statusBar.Position = UDim2.new(0, 0, 1, -30)
	statusBar.Size = UDim2.new(1, 0, 0, 30)
	statusBar.BackgroundColor3 = EXCEL_GRAY_BAR
	statusBar.BorderSizePixel = 0
	statusBar.ZIndex = 33
	statusBar.Parent = win

	local mainTab = Instance.new("TextLabel")
	mainTab.Name = "ActiveSheetTab"
	mainTab.Position = UDim2.fromOffset(14, 0)
	mainTab.Size = UDim2.fromOffset(128, 26)
	mainTab.BackgroundColor3 = Color3.new(1, 1, 1)
	mainTab.BorderSizePixel = 0
	mainTab.Font = Enum.Font.GothamBold
	mainTab.TextSize = 12
	mainTab.TextColor3 = EXCEL_GREEN
	mainTab.Text = i18n.Translate("excel.sheet_main")
	mainTab.ZIndex = 34
	mainTab.Parent = statusBar
	excelMainTabLbl = mainTab

	local mainTabUnderline = Instance.new("Frame")
	mainTabUnderline.Position = UDim2.new(0, 0, 1, -2)
	mainTabUnderline.Size = UDim2.new(1, 0, 0, 2)
	mainTabUnderline.BackgroundColor3 = EXCEL_GREEN
	mainTabUnderline.BorderSizePixel = 0
	mainTabUnderline.ZIndex = 35
	mainTabUnderline.Parent = mainTab

	local statsTab = Instance.new("TextLabel")
	statsTab.Name = "StatsSheetTab"
	statsTab.Position = UDim2.fromOffset(146, 2)
	statsTab.Size = UDim2.fromOffset(116, 24)
	statsTab.BackgroundColor3 = Color3.fromRGB(220, 220, 220)
	statsTab.BorderSizePixel = 0
	statsTab.Font = Enum.Font.Gotham
	statsTab.TextSize = 12
	statsTab.TextColor3 = EXCEL_TEXT_MUTED
	statsTab.Text = i18n.Translate("excel.sheet_stats")
	statsTab.ZIndex = 34
	statsTab.Parent = statusBar
	excelStatsTabLbl = statsTab

	local stLbl = Instance.new("TextLabel")
	stLbl.Name = "StatusText"
	stLbl.AnchorPoint = Vector2.new(1, 0.5)
	stLbl.Position = UDim2.new(1, -136, 0.5, 0)
	stLbl.Size = UDim2.fromOffset(200, 24)
	stLbl.BackgroundTransparency = 1
	stLbl.Font = Enum.Font.GothamMedium
	stLbl.TextSize = 12
	stLbl.TextColor3 = EXCEL_TEXT_MUTED
	stLbl.TextXAlignment = Enum.TextXAlignment.Right
	stLbl.Text = i18n.Translate("excel.evaluating")
	stLbl.ZIndex = 34
	stLbl.Parent = statusBar
	excelStatusLbl = stLbl

	local skipBtn = Instance.new("TextButton")
	skipBtn.Name = "SkipCutsceneBtn"
	skipBtn.AnchorPoint = Vector2.new(1, 0.5)
	skipBtn.Position = UDim2.new(1, -10, 0.5, 0)
	skipBtn.Size = UDim2.fromOffset(116, 26)
	skipBtn.BackgroundColor3 = Color3.new(1, 1, 1)
	skipBtn.BorderSizePixel = 0
	skipBtn.Font = Enum.Font.GothamBold
	skipBtn.TextSize = 13
	skipBtn.TextColor3 = EXCEL_GREEN
	skipBtn.Text = i18n.Translate("excel.skip")
	skipBtn.ZIndex = 35
	skipBtn.Parent = statusBar
	Theme.Corner(skipBtn, 2)
	Theme.Stroke(skipBtn, EXCEL_GREEN, 1, 0.25)
	excelSkipBtn = skipBtn

	-- Floating Active Cell Selector Box (tweens across A..E cells)
	local selector = Instance.new("Frame")
	selector.Name = "ActiveCellSelector"
	selector.Position = UDim2.fromOffset(EXCEL_GRID_X + EXCEL_COL_X.A, EXCEL_DATA_Y)
	selector.Size = UDim2.fromOffset(EXCEL_COL_A_W, EXCEL_ROW_H)
	selector.BackgroundTransparency = 1
	selector.BorderSizePixel = 0
	selector.Visible = false
	selector.ZIndex = 42
	selector.Parent = win
	Theme.Stroke(selector, EXCEL_GREEN, 2.5, 0)
	excelSelector = selector

	local handleDot = Instance.new("Frame")
	handleDot.Name = "FillHandle"
	handleDot.AnchorPoint = Vector2.new(0.5, 0.5)
	handleDot.Position = UDim2.fromScale(1, 1)
	handleDot.Size = UDim2.fromOffset(7, 7)
	handleDot.BackgroundColor3 = EXCEL_GREEN
	handleDot.BorderSizePixel = 0
	handleDot.ZIndex = 43
	handleDot.Parent = selector

	-- Floating Status Dropdown Menu (opens under cell E with "รอด" / "ตาย")
	local dropdown = Instance.new("Frame")
	dropdown.Name = "StatusDropdownMenu"
	dropdown.Position = UDim2.fromOffset(EXCEL_GRID_X + EXCEL_COL_X.E, EXCEL_DATA_Y + EXCEL_ROW_H)
	dropdown.Size = UDim2.fromOffset(EXCEL_DROPDOWN_W, 0)
	dropdown.BackgroundColor3 = Color3.new(1, 1, 1)
	dropdown.BorderSizePixel = 0
	dropdown.ClipsDescendants = true
	dropdown.Visible = false
	dropdown.ZIndex = 46
	dropdown.Parent = win
	Theme.Corner(dropdown, 2)
	Theme.Stroke(dropdown, Color3.fromRGB(160, 160, 160), 1.2, 0)
	excelDropdown = dropdown

	local function buildDropOption(name: string, yOff: number, dotCol: Color3, txtCol: Color3, text: string): Frame
		local row = Instance.new("Frame")
		row.Name = name
		row.Position = UDim2.fromOffset(3, yOff)
		row.Size = UDim2.fromOffset(EXCEL_DROPDOWN_W - 6, 31)
		row.BackgroundColor3 = Color3.new(1, 1, 1)
		row.BorderSizePixel = 0
		row.ZIndex = 47
		row.Parent = dropdown
		Theme.Corner(row, 2)

		local dot = Instance.new("Frame")
		dot.Name = "Dot"
		dot.AnchorPoint = Vector2.new(0, 0.5)
		dot.Position = UDim2.new(0, 10, 0.5, 0)
		dot.Size = UDim2.fromOffset(10, 10)
		dot.BackgroundColor3 = dotCol
		dot.BorderSizePixel = 0
		dot.ZIndex = 48
		dot.Parent = row
		Theme.Round(dot)

		local lbl = Instance.new("TextLabel")
		lbl.Name = "OptionText"
		lbl.Position = UDim2.fromOffset(28, 0)
		lbl.Size = UDim2.new(1, -34, 1, 0)
		lbl.BackgroundTransparency = 1
		lbl.Font = Enum.Font.GothamBold
		lbl.TextSize = 14
		lbl.TextColor3 = txtCol
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.Text = text
		lbl.ZIndex = 48
		lbl.Parent = row
		return row
	end

	excelDropSurvivedRow = buildDropOption("OptionSurvived", 4, Color3.fromRGB(18, 148, 56), EXCEL_SURVIVED_FG, i18n.Translate("excel.status_survived"))
	excelDropDeadRow = buildDropOption("OptionDead", 37, Color3.fromRGB(196, 32, 44), EXCEL_DEAD_FG, i18n.Translate("excel.status_dead"))
	excelDropSurvivedLbl = excelDropSurvivedRow:FindFirstChild("OptionText") :: TextLabel?
	excelDropDeadLbl = excelDropDeadRow:FindFirstChild("OptionText") :: TextLabel?

	-- Procedural animated pointer cursor (pure Frame geometry, no dingbat font glyph issues)
	local cursor = Instance.new("Frame")
	cursor.Name = "ExcelCursor"
	cursor.Size = UDim2.fromOffset(18, 22)
	cursor.BackgroundTransparency = 1
	cursor.Visible = false
	cursor.ZIndex = 52
	cursor.Parent = win
	excelCursor = cursor

	local ptrHeadShadow = Instance.new("Frame")
	ptrHeadShadow.Position = UDim2.fromOffset(3, 3)
	ptrHeadShadow.Size = UDim2.fromOffset(12, 12)
	ptrHeadShadow.Rotation = -25
	ptrHeadShadow.BackgroundColor3 = Color3.new(0, 0, 0)
	ptrHeadShadow.BackgroundTransparency = 0.45
	ptrHeadShadow.BorderSizePixel = 0
	ptrHeadShadow.ZIndex = 52
	ptrHeadShadow.Parent = cursor

	local ptrHead = Instance.new("Frame")
	ptrHead.Name = "PointerHead"
	ptrHead.Position = UDim2.fromOffset(1, 1)
	ptrHead.Size = UDim2.fromOffset(12, 12)
	ptrHead.Rotation = -25
	ptrHead.BackgroundColor3 = Color3.new(1, 1, 1)
	ptrHead.BorderSizePixel = 0
	ptrHead.ZIndex = 53
	ptrHead.Parent = cursor
	Theme.Corner(ptrHead, 2)
	Theme.Stroke(ptrHead, Color3.new(0, 0, 0), 1.5, 0)

	local ptrTail = Instance.new("Frame")
	ptrTail.Name = "PointerTail"
	ptrTail.Position = UDim2.fromOffset(7, 10)
	ptrTail.Size = UDim2.fromOffset(4, 9)
	ptrTail.Rotation = -25
	ptrTail.BackgroundColor3 = Color3.new(1, 1, 1)
	ptrTail.BorderSizePixel = 0
	ptrTail.ZIndex = 53
	ptrTail.Parent = cursor
	Theme.Stroke(ptrTail, Color3.new(0, 0, 0), 1.2, 0)

	-- Action buttons below Excel window
	local exButtons = Instance.new("Frame")
	exButtons.Name = "Buttons"
	exButtons.AnchorPoint = Vector2.new(0.5, 1)
	exButtons.Position = UDim2.fromScale(0.5, 1)
	exButtons.Size = UDim2.new(1, 0, 0, EXCEL_BTN_H)
	exButtons.BackgroundTransparency = 1
	exButtons.Visible = false
	exButtons.ZIndex = 33
	exButtons.Parent = container
	excelButtons = exButtons

	local exBtnLayout = Instance.new("UIListLayout")
	exBtnLayout.FillDirection = Enum.FillDirection.Horizontal
	exBtnLayout.SortOrder = Enum.SortOrder.LayoutOrder
	exBtnLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	exBtnLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	exBtnLayout.Padding = UDim.new(0, 16)
	exBtnLayout.Parent = exButtons

	local exRestartBtn = makeButton(
		exButtons,
		i18n.Translate("summary.next_shift"),
		1,
		EXCEL_BTN_W,
		EXCEL_GREEN,
		0,
		Color3.new(1, 1, 1),
		EXCEL_HEADER_BG
	)
	exRestartBtn.Name = "NextShift"
	excelNextShiftBtn = exRestartBtn
	exRestartBtn.MouseButton1Click:Connect(invokeContinueOrRestartVote)
	attachTouchHitPad(exRestartBtn, 12, 78, invokeContinueOrRestartVote)

	local function returnToMenuFromExcel()
		CutsceneController:HideOverlays()
		task.spawn(function()
			Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("ReturnToMenu")
		end)
	end
	local exMenuBtn = makeButton(
		exButtons,
		i18n.Translate("summary.return_menu"),
		2,
		EXCEL_BTN_W,
		Theme.Color.Soot,
		Theme.Alpha.HudBacking,
		Theme.Color.TubeLight,
		Theme.Color.TubeLight
	)
	exMenuBtn.Name = "Menu"
	excelMenuBtn = exMenuBtn
	exMenuBtn.MouseButton1Click:Connect(returnToMenuFromExcel)
	attachTouchHitPad(exMenuBtn, 12, 78, returnToMenuFromExcel)
end

local function translateRuleName(ruleId: string?): string
	if not ruleId or ruleId == "" then
		return "-"
	end
	local num = string.match(ruleId, "(%d+)")
	if num then
		local padded = string.format("%02d", tonumber(num) or 0)
		return i18n.Translate(`rule.{padded}.title`)
	end
	-- Store-wide strikes from events that aren't numbered rules
	if ruleId == "FreezerDoorSurge" then
		return i18n.Translate("event.freezer_surge.title")
	end
	if ruleId == "CctvLensStare" then -- the CCTV lens phantom (docs/14 §4)
		return i18n.Translate("event.cctv_phantom.title")
	end
	-- Red-light hunt temporary rules (RedLightHunt.luau)
	local huntKey = ({
		REDHUNT_COUNTER = "redhunt.rule.1.title",
		REDHUNT_OUTSIDE = "redhunt.rule.2.title",
		REDHUNT_RELIC = "redhunt.rule.4.title",
		REDHUNT_CAUGHT = "redhunt.caught",
	} :: { [string]: string })[ruleId]
	if huntKey then
		return i18n.Translate(huntKey)
	end
	return ruleId
end

local function formatDurationMMSS(seconds: number): string
	local total = math.max(0, math.floor(seconds + 0.5))
	return string.format("%02d:%02d", math.floor(total / 60), total % 60)
end

local function formatBrokenRulesText(rules: { string }?): (string, number)
	if not rules or #rules == 0 then
		return i18n.Translate("excel.rules_none"), 0
	end
	local orderedIds: { string } = {}
	local counts: { [string]: number } = {}
	for _, rId in ipairs(rules) do
		local key = tostring(rId)
		if counts[key] == nil then
			table.insert(orderedIds, key)
			counts[key] = 1
		else
			counts[key] += 1
		end
	end
	local parts: { string } = {}
	for _, rId in ipairs(orderedIds) do
		local title = translateRuleName(rId)
		local n = counts[rId]
		if n > 1 then
			table.insert(parts, `{title} (×{n})`)
		else
			table.insert(parts, title)
		end
	end
	return table.concat(parts, ", "), #rules
end

local function commitRowStatusVisual(binding: any, survived: boolean)
	local statusText = if survived then `✓ {i18n.Translate("excel.status_survived")}` else `× {i18n.Translate("excel.status_dead")}`
	binding.StatusCell.BackgroundColor3 = if survived then EXCEL_SURVIVED_BG else EXCEL_DEAD_BG
	binding.StatusTextLbl.TextColor3 = if survived then EXCEL_SURVIVED_FG else EXCEL_DEAD_FG
	binding.StatusTextLbl.Text = statusText
	binding.DeadTint.Visible = not survived
	binding.RowBg.BackgroundColor3 = if survived then Color3.new(1, 1, 1) else EXCEL_ROW_DEAD_WASH
end

local function finishExcelCutsceneImmediately()
	excelIsAnimating = false
	for _, b in ipairs(excelRowBindings) do
		b.AvatarBox.Visible = true
		b.NameLbl.Visible = true
		b.SubNameLbl.Visible = b.HasSubName
		b.RulesLbl.Visible = true
		b.DurLbl.Visible = true
		b.ClockLbl.Visible = true
		commitRowStatusVisual(b, b.Record.IsAlive == true)
	end
	if excelSelector then excelSelector.Visible = false end
	if excelDropdown then excelDropdown.Visible = false end
	if excelCursor then excelCursor.Visible = false end
	if excelDropSurvivedRow then excelDropSurvivedRow.BackgroundColor3 = Color3.new(1, 1, 1) end
	if excelDropDeadRow then excelDropDeadRow.BackgroundColor3 = Color3.new(1, 1, 1) end
	if excelSkipBtn then excelSkipBtn.Visible = false end
	if excelStatusLbl then excelStatusLbl.Text = i18n.Translate("excel.ready") end
	if excelEndingBadge then excelEndingBadge.Visible = true end
	if excelFooterBand then excelFooterBand.Visible = true end
	if excelEndlessBanner then excelEndlessBanner.Visible = excelEndlessUnlockedThisSummary end
	if excelButtons then excelButtons.Visible = true end
end

local function createExcelRowSlot(rowIdx: number, record: Types.PlayerShiftRecord?): any?
	local holder = excelRowsHolder
	if not holder then
		return nil
	end
	local rowY = (rowIdx - 1) * EXCEL_ROW_H
	local rowBg = Instance.new("Frame")
	rowBg.Name = `ExcelRow_{rowIdx + 1}`
	rowBg.Position = UDim2.fromOffset(0, rowY)
	rowBg.Size = UDim2.fromOffset(EXCEL_GRID_W, EXCEL_ROW_H)
	rowBg.BackgroundColor3 = Color3.new(1, 1, 1)
	rowBg.BorderSizePixel = 0
	rowBg.ZIndex = 33
	rowBg.Parent = holder

	local rowNumCell = Instance.new("TextLabel")
	rowNumCell.Name = "RowNum"
	rowNumCell.Position = UDim2.fromOffset(EXCEL_COL_X.ROW, 0)
	rowNumCell.Size = UDim2.fromOffset(EXCEL_COL_ROW_W, EXCEL_ROW_H)
	rowNumCell.BackgroundColor3 = EXCEL_GRAY_BAR
	rowNumCell.BorderSizePixel = 0
	rowNumCell.Font = Enum.Font.GothamMedium
	rowNumCell.TextSize = 12
	rowNumCell.TextColor3 = EXCEL_TEXT_MUTED
	rowNumCell.Text = tostring(rowIdx + 1)
	rowNumCell.ZIndex = 34
	rowNumCell.Parent = rowBg
	Theme.Stroke(rowNumCell, Color3.fromRGB(198, 198, 198), 1, 0)

	local function makeCellFrame(name: string, colX: number, colW: number): Frame
		local cell = Instance.new("Frame")
		cell.Name = name
		cell.Position = UDim2.fromOffset(colX, 0)
		cell.Size = UDim2.fromOffset(colW, EXCEL_ROW_H)
		cell.BackgroundTransparency = 1
		cell.BorderSizePixel = 0
		cell.ZIndex = 34
		cell.Parent = rowBg
		Theme.Stroke(cell, EXCEL_GRID_BORDER, 1, 0)
		return cell
	end

	local cellA = makeCellFrame("CellA", EXCEL_COL_X.A, EXCEL_COL_A_W)
	local cellB = makeCellFrame("CellB", EXCEL_COL_X.B, EXCEL_COL_B_W)
	local cellC = makeCellFrame("CellC", EXCEL_COL_X.C, EXCEL_COL_C_W)
	local cellD = makeCellFrame("CellD", EXCEL_COL_X.D, EXCEL_COL_D_W)
	local cellE = makeCellFrame("CellE", EXCEL_COL_X.E, EXCEL_COL_E_W)
	cellE.BackgroundTransparency = 0
	cellE.BackgroundColor3 = Color3.new(1, 1, 1)

	if not record then
		return nil
	end

	-- Col A: Avatar box + portrait + procedural initial fallback + dead tint
	local avatarBox = Instance.new("Frame")
	avatarBox.Name = "AvatarBox"
	avatarBox.AnchorPoint = Vector2.new(0.5, 0.5)
	avatarBox.Position = UDim2.fromScale(0.5, 0.5)
	avatarBox.Size = UDim2.fromOffset(54, 54)
	avatarBox.BackgroundColor3 = Color3.fromRGB(235, 240, 237)
	avatarBox.BorderSizePixel = 0
	avatarBox.ClipsDescendants = true
	avatarBox.Visible = false
	avatarBox.ZIndex = 35
	avatarBox.Parent = cellA
	Theme.Corner(avatarBox, 6)
	Theme.Stroke(avatarBox, Color3.fromRGB(192, 206, 196), 1.2, 0)

	local initialLbl = Instance.new("TextLabel")
	initialLbl.Name = "InitialFallback"
	initialLbl.Size = UDim2.fromScale(1, 1)
	initialLbl.BackgroundTransparency = 1
	initialLbl.Font = Enum.Font.GothamBold
	initialLbl.TextSize = 22
	initialLbl.TextColor3 = EXCEL_GREEN_DARK
	local cleanName = if record.DisplayName ~= "" then record.DisplayName else record.Username
	initialLbl.Text = string.upper(string.sub(cleanName, 1, 1))
	initialLbl.ZIndex = 35
	initialLbl.Parent = avatarBox

	local avatarImg = Instance.new("ImageLabel")
	avatarImg.Name = "Portrait"
	avatarImg.Size = UDim2.fromScale(1, 1)
	avatarImg.BackgroundTransparency = 1
	avatarImg.ScaleType = Enum.ScaleType.Crop
	avatarImg.Image = ""
	avatarImg.Visible = false
	avatarImg.ZIndex = 36
	avatarImg.Parent = avatarBox

	local deadTint = Instance.new("Frame")
	deadTint.Name = "DeadTint"
	deadTint.Size = UDim2.fromScale(1, 1)
	deadTint.BackgroundColor3 = Theme.Color.DriedBlood
	deadTint.BackgroundTransparency = 0.58
	deadTint.BorderSizePixel = 0
	deadTint.Visible = false
	deadTint.ZIndex = 37
	deadTint.Parent = avatarBox

	if record.UserId and record.UserId > 0 then
		task.spawn(function()
			local resolvedThumb = ""
			for attempt = 1, 3 do
				local ok, thumb, ready = pcall(function()
					return Players:GetUserThumbnailAsync(record.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
				end)
				if ok and type(thumb) == "string" and thumb ~= "" then
					resolvedThumb = thumb
					if ready then
						break
					end
				end
				if attempt < 3 then
					task.wait(0.4)
				end
			end
			if resolvedThumb == "" then
				resolvedThumb = `rbxthumb://type=AvatarHeadShot&id={record.UserId}&w=150&h=150`
			end
			if avatarImg.Parent then
				avatarImg.Image = resolvedThumb
				avatarImg.Visible = true
				initialLbl.Visible = false
			end
		end)
	end

	-- Col B: Player DisplayName + @Username
	local hasSub = record.Username ~= "" and record.Username ~= record.DisplayName
	local nameLbl = Instance.new("TextLabel")
	nameLbl.Name = "NameLabel"
	nameLbl.Position = UDim2.fromOffset(10, if hasSub then 14 else 10)
	nameLbl.Size = UDim2.new(1, -20, 0, if hasSub then 26 else 54)
	nameLbl.BackgroundTransparency = 1
	nameLbl.Font = Enum.Font.GothamBold
	nameLbl.TextSize = 15
	nameLbl.TextColor3 = EXCEL_TEXT_DARK
	nameLbl.TextXAlignment = Enum.TextXAlignment.Left
	nameLbl.TextYAlignment = if hasSub then Enum.TextYAlignment.Bottom else Enum.TextYAlignment.Center
	nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
	nameLbl.Text = record.DisplayName ~= "" and record.DisplayName or record.Username
	nameLbl.Visible = false
	nameLbl.ZIndex = 35
	nameLbl.Parent = cellB

	local subNameLbl = Instance.new("TextLabel")
	subNameLbl.Name = "SubNameLabel"
	subNameLbl.Position = UDim2.fromOffset(10, 40)
	subNameLbl.Size = UDim2.new(1, -20, 0, 20)
	subNameLbl.BackgroundTransparency = 1
	subNameLbl.Font = Enum.Font.Gotham
	subNameLbl.TextSize = 12
	subNameLbl.TextColor3 = EXCEL_TEXT_MUTED
	subNameLbl.TextXAlignment = Enum.TextXAlignment.Left
	subNameLbl.TextYAlignment = Enum.TextYAlignment.Top
	subNameLbl.TextTruncate = Enum.TextTruncate.AtEnd
	subNameLbl.Text = `@{record.Username}`
	subNameLbl.Visible = false
	subNameLbl.ZIndex = 35
	subNameLbl.Parent = cellB

	-- Col C: Rules Broken
	local rulesText, ruleCount = formatBrokenRulesText(record.ViolatedRules)
	local rulesLbl = Instance.new("TextLabel")
	rulesLbl.Name = "RulesLabel"
	rulesLbl.Position = UDim2.fromOffset(10, 6)
	rulesLbl.Size = UDim2.new(1, -20, 1, -12)
	rulesLbl.BackgroundTransparency = 1
	rulesLbl.Font = Enum.Font.Gotham
	rulesLbl.TextSize = 14
	rulesLbl.TextColor3 = if ruleCount > 0 then EXCEL_DEAD_FG else EXCEL_TEXT_MUTED
	rulesLbl.TextXAlignment = Enum.TextXAlignment.Left
	rulesLbl.TextYAlignment = Enum.TextYAlignment.Center
	rulesLbl.TextWrapped = true
	rulesLbl.TextTruncate = Enum.TextTruncate.AtEnd
	rulesLbl.Text = rulesText
	rulesLbl.Visible = false
	rulesLbl.ZIndex = 35
	rulesLbl.Parent = cellC

	-- Col D: Duration MM:SS + clock time
	local durText = formatDurationMMSS(tonumber(record.DurationSeconds) or 0)
	local durLbl = Instance.new("TextLabel")
	durLbl.Name = "DurationLabel"
	durLbl.Position = UDim2.fromOffset(8, 14)
	durLbl.Size = UDim2.new(1, -16, 0, 26)
	durLbl.BackgroundTransparency = 1
	durLbl.Font = Theme.Font.Machine
	durLbl.TextSize = 16
	durLbl.TextColor3 = EXCEL_TEXT_DARK
	durLbl.TextXAlignment = Enum.TextXAlignment.Center
	durLbl.TextYAlignment = Enum.TextYAlignment.Bottom
	durLbl.Text = durText
	durLbl.Visible = false
	durLbl.ZIndex = 35
	durLbl.Parent = cellD

	local clkLbl = Instance.new("TextLabel")
	clkLbl.Name = "ClockLabel"
	clkLbl.Position = UDim2.fromOffset(8, 42)
	clkLbl.Size = UDim2.new(1, -16, 0, 18)
	clkLbl.BackgroundTransparency = 1
	clkLbl.Font = Theme.Font.Machine
	clkLbl.TextSize = 12
	clkLbl.TextColor3 = EXCEL_TEXT_MUTED
	clkLbl.TextXAlignment = Enum.TextXAlignment.Center
	clkLbl.TextYAlignment = Enum.TextYAlignment.Top
	clkLbl.Text = tostring(record.ClockReached or "06:00")
	clkLbl.Visible = false
	clkLbl.ZIndex = 35
	clkLbl.Parent = cellD

	-- Col E: Status cell + Excel dropdown button
	local statusTxtLbl = Instance.new("TextLabel")
	statusTxtLbl.Name = "StatusText"
	statusTxtLbl.Position = UDim2.fromOffset(10, 0)
	statusTxtLbl.Size = UDim2.new(1, -36, 1, 0)
	statusTxtLbl.BackgroundTransparency = 1
	statusTxtLbl.Font = Enum.Font.GothamBold
	statusTxtLbl.TextSize = 15
	statusTxtLbl.TextColor3 = EXCEL_TEXT_MUTED
	statusTxtLbl.TextXAlignment = Enum.TextXAlignment.Center
	statusTxtLbl.TextYAlignment = Enum.TextYAlignment.Center
	statusTxtLbl.Text = i18n.Translate("excel.status_pending")
	statusTxtLbl.ZIndex = 35
	statusTxtLbl.Parent = cellE

	local arrowBox = Instance.new("Frame")
	arrowBox.Name = "DropdownArrowBox"
	arrowBox.AnchorPoint = Vector2.new(1, 0.5)
	arrowBox.Position = UDim2.new(1, -8, 0.5, 0)
	arrowBox.Size = UDim2.fromOffset(20, 20)
	arrowBox.BackgroundColor3 = Color3.fromRGB(239, 239, 239)
	arrowBox.BorderSizePixel = 0
	arrowBox.ZIndex = 35
	arrowBox.Parent = cellE
	Theme.Corner(arrowBox, 2)
	Theme.Stroke(arrowBox, Color3.fromRGB(190, 190, 190), 1, 0)

	local chevL = Instance.new("Frame")
	chevL.AnchorPoint = Vector2.new(0.5, 0.5)
	chevL.Position = UDim2.new(0.5, -2, 0.5, 0)
	chevL.Size = UDim2.fromOffset(6, 2)
	chevL.Rotation = 45
	chevL.BackgroundColor3 = EXCEL_TEXT_MUTED
	chevL.BorderSizePixel = 0
	chevL.ZIndex = 36
	chevL.Parent = arrowBox

	local chevR = Instance.new("Frame")
	chevR.AnchorPoint = Vector2.new(0.5, 0.5)
	chevR.Position = UDim2.new(0.5, 2, 0.5, 0)
	chevR.Size = UDim2.fromOffset(6, 2)
	chevR.Rotation = -45
	chevR.BackgroundColor3 = EXCEL_TEXT_MUTED
	chevR.BorderSizePixel = 0
	chevR.ZIndex = 36
	chevR.Parent = arrowBox

	return {
		RowIndex = rowIdx,
		Record = record,
		DisplayName = nameLbl.Text,
		RulesText = rulesText,
		DurationText = durText,
		HasSubName = hasSub,
		RowBg = rowBg,
		AvatarBox = avatarBox,
		DeadTint = deadTint,
		NameLbl = nameLbl,
		SubNameLbl = subNameLbl,
		RulesLbl = rulesLbl,
		DurLbl = durLbl,
		ClockLbl = clkLbl,
		StatusCell = cellE,
		StatusTextLbl = statusTxtLbl,
	}
end

local function populateExcelWorkbook(payload: { [string]: any })
	excelLastPayload = payload
	table.clear(excelRowBindings)
	-- Re-apply active locale text so toggling EN / TH on Title Menu updates all headers, tabs, dropdown & buttons
	if excelWinTitleLbl then excelWinTitleLbl.Text = i18n.Translate("excel.window_title") end
	for _, entry in ipairs(excelHeaderLabels) do
		entry.Label.Text = i18n.Translate(entry.Key)
	end
	if excelMainTabLbl then excelMainTabLbl.Text = i18n.Translate("excel.sheet_main") end
	if excelStatsTabLbl then excelStatsTabLbl.Text = i18n.Translate("excel.sheet_stats") end
	if excelSkipBtn then excelSkipBtn.Text = i18n.Translate("excel.skip") end
	if excelDropSurvivedLbl then excelDropSurvivedLbl.Text = i18n.Translate("excel.status_survived") end
	if excelDropDeadLbl then excelDropDeadLbl.Text = i18n.Translate("excel.status_dead") end
	if excelMenuBtn then excelMenuBtn.Text = i18n.Translate("summary.return_menu") end
	if excelRowsHolder then
		for _, ch in ipairs(excelRowsHolder:GetChildren()) do
			if ch:IsA("GuiObject") then
				ch:Destroy()
			end
		end
	end

	local reason = tostring(payload.Reason or "DawnReached")
	local stats = if type(payload.Stats) == "table" then payload.Stats else {}
	local rewards = if type(payload.Rewards) == "table" then payload.Rewards else {}
	local grade = tostring(payload.Grade or "B")

	local endHour = math.floor(tonumber(payload.HourReached) or Constants.ShiftEndHour)
	if reason ~= "AllEliminated" and endHour <= Constants.ShiftStartHour then
		endHour = Constants.ShiftEndHour
	end
	local diffKey = DIFFICULTY_KEYS[tostring(payload.Difficulty or "Normal")] or DIFFICULTY_KEYS.Normal
	if excelShiftMetaLbl then
		excelShiftMetaLbl.Text = string.format("%02d:00 - %02d:00  |  %s", Constants.ShiftStartHour, endHour, i18n.Translate(diffKey))
	end

	local endingTitle = i18n.Translate(tostring(payload.TitleKey or "ending.good.title"))
	local endingDesc = i18n.Translate(tostring(payload.DescriptionKey or "ending.good.desc"))
	if excelEndingBadge and excelEndingBadgeLbl then
		excelEndingBadge.Visible = false
		excelEndingBadgeLbl.Text = `{i18n.Translate("summary.grade")}: {grade}  •  {endingTitle}`
		local isFail = reason == "AllEliminated" or grade == "F"
		excelEndingBadge.BackgroundColor3 = if isFail then EXCEL_DEAD_BG else EXCEL_HEADER_BG
		excelEndingBadgeLbl.TextColor3 = if isFail then EXCEL_DEAD_FG else EXCEL_GREEN_DARK
	end

	if excelFooterTitleLbl then
		excelFooterTitleLbl.Text = `{i18n.Translate("summary.ending")}: {endingTitle} — {endingDesc}`
		excelFooterTitleLbl.TextColor3 = if reason == "AllEliminated" then EXCEL_DEAD_FG else EXCEL_GREEN_DARK
	end
	if excelFooterStatsLbl then
		excelFooterStatsLbl.Text = `{i18n.Translate("summary.customers_served")}: {stats.CustomersServed or 0}   |   {i18n.Translate("summary.spills_cleaned")}: {stats.SpillsCleaned or 0}   |   {i18n.Translate("summary.anomalies_bagged")}: {stats.AnomaliesBagged or 0}   |   {i18n.Translate("summary.revenue")}: ฿{stats.RevenueBaht or 0}`
	end
	if excelFooterRewardLbl then
		local earned = math.floor(tonumber(rewards.TotalEarned) or 0)
		local bal = math.floor(tonumber(rewards.NewBalance) or 0)
		local gradeABonus = math.floor(tonumber(rewards.GradeABonus) or 0)
		local coinsName = (string.gsub(fieldLabel("menu.coins_label", "coins"), "%s*:$", ""))
		local bonusLine = if gradeABonus > 0
			then `\n{i18n.Translate("ending.grade_a_bonus", { bonus = tostring(gradeABonus) })}`
			else ""
		excelFooterRewardLbl.Text = `+{earned} {coinsName}{bonusLine}\n{i18n.Translate("summary.balance")}: {bal}`
		excelFooterRewardLbl.TextColor3 = if reason == "AllEliminated" then EXCEL_DEAD_FG else EXCEL_GREEN
	end
	local endlessUnlockedNow = payload.EndlessJustUnlocked == true
	excelEndlessUnlockedThisSummary = endlessUnlockedNow
	local extraH = if endlessUnlockedNow then EXCEL_ENDLESS_EXTRA_H else 0
	if excelWindow then
		excelWindow.Size = UDim2.fromOffset(EXCEL_WIN_W, EXCEL_WIN_H + extraH)
	end
	if excelWindowShadow then
		excelWindowShadow.Size = UDim2.fromOffset(EXCEL_WIN_W, EXCEL_WIN_H + extraH)
	end
	if excelContainer then
		excelContainer.Size = UDim2.fromOffset(EXCEL_WIN_W, EXCEL_TOTAL_H + extraH)
	end
	if excelEndlessTitleLbl then
		excelEndlessTitleLbl.Text = i18n.Translate("summary.endless_unlocked_title")
	end
	if excelEndlessDescLbl then
		excelEndlessDescLbl.Text = i18n.Translate("summary.endless_unlocked_desc")
	end
	if excelEndlessBanner then
		excelEndlessBanner.Visible = false
	end

	-- docs/17 C6: tonight's new Index entries, on a post-it stuck to the sheet's ribbon (same post-it as the Index):
	-- folded it shows the coins and how many; a tap unfolds the list over the sheet, another folds it back
	local win = excelWindow
	if win then
		local old = win:FindFirstChild("IndexNewPostIt")
		if old then
			old:Destroy()
		end
		local report = if type(payload.IndexReport) == "table" then payload.IndexReport else nil
		if report then
			local lines: { string } = {}
			local function nameOf(id: string): string
				local entry = IndexConfig.Get(id)
				return if entry then i18n.Translate(entry.NameKey) else id
			end
			for _, titleId in ipairs(report.Titles or {}) do
				local item = (ShopAndCodexConfig.ShopItems :: any)[titleId]
				table.insert(lines, i18n.Translate("index.summary_title_unlocked", { name = if item then i18n.Translate(item.NameKey) else titleId }))
			end
			local survived: { [string]: boolean } = {}
			for _, id in ipairs(report.Survived or {}) do
				survived[id] = true
				table.insert(lines, i18n.Translate("index.summary_survived", { name = nameOf(id) }))
			end
			for _, id in ipairs(report.Seen or {}) do
				if not survived[id] then -- met and survived tonight: one line
					table.insert(lines, i18n.Translate("index.summary_seen", { name = nameOf(id) }))
				end
			end
			local coins = math.floor(tonumber(report.Coins) or 0)
			local shown = math.min(#lines, 6)
			local more = #lines - shown
			local FOLDED_H = 74
			local openH = 34 + (shown + (if more > 0 then 1 else 0)) * 19 + (if coins > 0 then 26 else 6)

			local note = Instance.new("TextButton")
			note.Name = "IndexNewPostIt"
			note.Text = ""
			note.AutoButtonColor = false
			note.AnchorPoint = Vector2.new(1, 0)
			note.Position = UDim2.new(1, -16, 0, 6)
			note.Size = UDim2.fromOffset(232, FOLDED_H)
			note.Rotation = 2.5
			note.BackgroundColor3 = Theme.Color.DutyPaper
			note.BorderSizePixel = 0
			note.ZIndex = 40
			note.Parent = win
			Theme.Corner(note, 2)
			Theme.SketchBorder(note, Theme.Color.Ballpoint, 0.22, 43, 0)
			local glue = Instance.new("Frame")
			glue.Size = UDim2.new(1, 0, 0, 7)
			glue.BackgroundColor3 = Theme.Color.Tape
			glue.BackgroundTransparency = Theme.Alpha.Tape
			glue.BorderSizePixel = 0
			glue.ZIndex = 41
			glue.Parent = note
			local function line(y: number, text: string, bold: boolean, color: Color3, size: number): TextLabel
				local l = Instance.new("TextLabel")
				l.Position = UDim2.fromOffset(10, y)
				l.Size = UDim2.new(1, -20, 0, 18)
				l.BackgroundTransparency = 1
				l.FontFace = if bold then Theme.FontFace.HandBold else Theme.FontFace.Hand
				l.TextSize = size
				l.TextXAlignment = Enum.TextXAlignment.Left
				l.TextTruncate = Enum.TextTruncate.AtEnd
				l.TextColor3 = color
				l.Text = text
				l.ZIndex = 42
				l.Parent = note
				return l
			end
			local green = Color3.fromRGB(33, 115, 70)
			line(10, i18n.Translate("index.summary_title"), true, Theme.Color.DriedBlood, 16)
			-- folded
			local folded: { GuiObject } = {}
			if coins > 0 then
				table.insert(folded, line(30, i18n.Translate("index.summary_coins", { coins = tostring(coins) }), true, green, 15))
			end
			table.insert(folded, line(if coins > 0 then 50 else 30, i18n.Translate("index.summary_tap", { n = tostring(#lines) }), false, Theme.Color.PaperInkMuted, 14))
			-- unfolded
			local unfolded: { GuiObject } = {}
			for i = 1, shown do
				table.insert(unfolded, line(12 + i * 19, lines[i], false, Theme.Color.Ballpoint, 15))
			end
			if more > 0 then
				table.insert(unfolded, line(12 + (shown + 1) * 19, i18n.Translate("index.summary_more", { n = tostring(more) }), false, Theme.Color.PaperInkMuted, 14))
			end
			if coins > 0 then
				table.insert(unfolded, line(openH - 26, i18n.Translate("index.summary_coins", { coins = tostring(coins) }), true, green, 15))
			end
			local function show(list: { GuiObject }, on: boolean)
				for _, g in ipairs(list) do
					g.Visible = on
				end
			end
			show(unfolded, false)
			-- a rotated frame can't clip its children, so the text swaps around the size tween
			local isOpen, busy = false, false
			note.Activated:Connect(function()
				if busy then
					return
				end
				busy = true
				isOpen = not isOpen
				show(if isOpen then folded else unfolded, false)
				local tw = TweenService:Create(
					note,
					TweenInfo.new(if isOpen then 0.32 else 0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
					{ Size = UDim2.fromOffset(232, if isOpen then openH else FOLDED_H), Rotation = if isOpen then 1 else 2.5 }
				)
				tw.Completed:Once(function()
					show(if isOpen then unfolded else folded, true)
					busy = false
				end)
				tw:Play()
			end)
		end
	end

	local rawRecords = payload.PlayerRecords
	local records: { Types.PlayerShiftRecord } = {}
	if type(rawRecords) == "table" and #rawRecords > 0 then
		for i = 1, math.min(EXCEL_MAX_ROWS, #rawRecords) do
			table.insert(records, rawRecords[i] :: Types.PlayerShiftRecord)
		end
	else
		local fallbackRules: { string } = {}
		if type(payload.LastRuleId) == "string" and payload.LastRuleId ~= "" then
			table.insert(fallbackRules, payload.LastRuleId)
		end
		table.insert(records, {
			UserId = localPlayer.UserId,
			DisplayName = localPlayer.DisplayName,
			Username = localPlayer.Name,
			ViolatedRules = fallbackRules,
			Strikes = math.floor(tonumber(payload.TotalStrikes) or 0),
			MaxStrikes = Constants.MaxStrikes,
			DurationSeconds = tonumber(payload.DurationSeconds) or (endHour * Constants.RealSecondsPerHour),
			ClockReached = string.format("%02d:00", endHour),
			IsAlive = reason ~= "AllEliminated",
		})
	end

	currentSummaryReason = reason
	local voteInfo = if type(payload.ContinueVote) == "table" then (payload.ContinueVote :: { [string]: any }) else nil
	voteReadyCount = if voteInfo then math.max(0, math.floor(tonumber(voteInfo.Ready) or 0)) else 0
	voteTotalCount = if voteInfo then math.max(1, math.floor(tonumber(voteInfo.Total) or #records)) else math.max(1, #records)
	localHasVoted = false
	refreshContinueVoteButtons()

	for slot = 1, EXCEL_MAX_ROWS do
		local binding = createExcelRowSlot(slot, records[slot])
		if binding then
			table.insert(excelRowBindings, binding)
		end
	end
end

local function setUiLockedState(locked: boolean)
	isOverlayOpen = locked
	if cameraController then
		cameraController:SetCutsceneLock(locked)
	end
	local menuActive = (not locked) and titleMenuController ~= nil and titleMenuController:IsMenuActive()
	if not menuActive then
		if equipmentViewController then
			equipmentViewController:SetTemporarilyHidden(locked)
		end
		if todoPaperController then
			todoPaperController:SetTemporarilyHidden(locked)
		end
		if rulebookController then
			rulebookController:SetHudTemporarilyHidden(locked)
		end
	end
end

function CutsceneController:HideOverlays()
	if stopJumpscare then stopJumpscare() end
	if stopPrankScare then stopPrankScare() end
	ManagerOfficeCutscene.Stop(true)
	autoCctvToken += 1
	excelAnimToken += 1
	excelIsAnimating = false
	excelEndlessUnlockedThisSummary = false
	isJumpscaring = false
	localHasVoted = false
	restartInvokeBusy = false
	if blackFadeFrame then blackFadeFrame.Visible = false end
	if strobeFrame then strobeFrame.Visible = false end
	if gameOverCard then gameOverCard.Visible = false end
	if excelBackdrop then excelBackdrop.Visible = false end
	if excelContainer then excelContainer.Visible = false end
	if excelEndlessBanner then excelEndlessBanner.Visible = false end
	if excelDropdown then excelDropdown.Visible = false end
	if excelCursor then excelCursor.Visible = false end
	if excelSelector then excelSelector.Visible = false end
	setUiLockedState(false)
end

function CutsceneController:IsOverlayOpen(): boolean
	return isOverlayOpen or isJumpscaring or ManagerOfficeCutscene.IsPlaying()
end

function CutsceneController:Init(registry: ServiceRegistry)
	cameraController = registry.CameraAndMovementController
	rulebookController = registry.RulebookUIController
	todoPaperController = registry.TodoPaperUIController
	equipmentViewController = registry.EquipmentViewController
	atmosphereController = registry.AtmosphereAudioController
	cctvController = registry.CctvSpectatorController
	titleMenuController = registry.TitleMenuController
end

function CutsceneController:Start()
	HaunterApparitions.Start(atmosphereController)
	RedHuntView.Start(atmosphereController, rulebookController, todoPaperController)
	AnomalyAura.Start(atmosphereController)
	PeepholeView.Start(function()
		return CutsceneController:IsOverlayOpen()
			or (cctvController ~= nil and cctvController.IsViewingCctv ~= nil and cctvController:IsViewingCctv())
	end)
	buildUi()
	if excelSkipBtn then
		local function triggerSkip()
			if excelIsAnimating then
				excelAnimToken += 1
				finishExcelCutsceneImmediately()
			end
		end
		excelSkipBtn.MouseButton1Click:Connect(triggerSkip)
		attachTouchHitPad(excelSkipBtn, 24, 78, triggerSkip)
	end

	Remotes.GetEvent("Shift", "CutsceneCommand").OnClientEvent:Connect(function(payload: { [string]: any })
		if payload.Type == "TutorialHandover" then
			self:PlayTutorialHandover(payload)
		elseif payload.Type == "Jumpscare" then
			self:PlayJumpscare(payload)
		elseif payload.Type == "GhostScare" then
			self:PlayGhostScare(payload)
		elseif payload.Type == "HaunterMouthScare" then
			self:PlayHaunterMouthScare()
		elseif payload.Type == "PrankItemScare" then
			self:PlayPrankItemScare(payload)
		end
	end)

	Remotes.GetEvent("Shift", "ShiftSummary").OnClientEvent:Connect(function(payload: { [string]: any })
		self:ShowShiftSummary(payload)
	end)

	Remotes.GetEvent("Shift", "ShiftContinueVote").OnClientEvent:Connect(function(state: { [string]: any })
		voteReadyCount = math.max(0, math.floor(tonumber(state.Ready) or 0))
		voteTotalCount = math.max(1, math.floor(tonumber(state.Total) or 1))
		localHasVoted = (state.LocalVoted == true)
		if type(state.Reason) == "string" and state.Reason ~= "" then
			currentSummaryReason = state.Reason
		end
		refreshContinueVoteButtons()
	end)

	-- Hourly clock re-broadcasts repeat the same phase; hiding overlays then would remove the mid-shift death card.
	local lastPhase: string? = nil
	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		local phase = tostring(state.Phase or "")
		local phaseChanged = (phase ~= lastPhase)
		lastPhase = phase
		currentKnownPhase = phase

		local excelShowing = (excelContainer ~= nil and excelContainer.Visible)
			or (excelBackdrop ~= nil and excelBackdrop.Visible)
		local reportShowing = (gameOverCard ~= nil and gameOverCard.Visible)

		if phase == "TitleMenu" or phase == "WaitingForPlayers" or phase == "PreShift" or phase == "IntroOrTutorial" then
			if phaseChanged or isOverlayOpen or excelShowing or reportShowing then
				self:HideOverlays()
			end
		elseif phase == "ActiveShift" then
			if phaseChanged or excelShowing then
				self:HideOverlays()
			end
		end
	end)
end

function CutsceneController:PlayTutorialHandover(payload: { [string]: any })
	local subtitleKeys = payload.SubtitleKeys :: { string }?
	local cameraPointIds = payload.CameraPointIds :: { string }?

	if cameraPointIds and #cameraPointIds > 0 then
		local camPart = findCameraPoint(cameraPointIds[1])
		local camera = workspace.CurrentCamera
		if camPart and camera then
			camera.CameraType = Enum.CameraType.Scriptable
			camera.CFrame = camPart.CFrame
		end
	end

	if subtitleKeys and rulebookController then
		for _, key in ipairs(subtitleKeys) do
			rulebookController:ShowToast(i18n.Translate(key), false)
			task.wait(2.5)
		end
	end

	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Custom
	end
end

-- Each docs/14 ghost screams in its own voice (2026-11-28); the others keep the shared scream.
-- Seconds: how long the voice plays; Distort / Static: the lens phantom screams through the camera feed.
type ScareVoice = { Cue: string, Pitch: number, Volume: number, Seconds: number?, Distort: number?, Static: boolean? }
local DEFAULT_SCARE_VOICE: ScareVoice = { Cue = "SfxGhostScream", Pitch = 1.0, Volume = 1.0 }
local SCARE_VOICES: { [string]: ScareVoice } = {
	sghost_anomalous_corpse = { Cue = "SfxCorpseScare", Pitch = 0.95, Volume = 1.3, Seconds = 1.8 }, -- a zombie (user)
	ghost_backdoor_knocker = { Cue = "SfxKnockerRoar", Pitch = 0.8, Volume = 4.0, Seconds = 1.9 }, -- a deep beast roar (a quiet recording)
	sghost_former_manager = { Cue = "SfxHaunterJumpscare", Pitch = 0.97, Volume = 1.6, Seconds = 1.5 }, -- a man's scream
	sghost_lens_phantom = { Cue = "SfxGhostScream", Pitch = 1.08, Volume = 1.0, Distort = 0.55, Static = true },
}

-- Purely visual ~1.4s Thai occult jumpscare from coworker prank items (KwaiThanu / BlessedBuffaloHide):
-- zero movement softlock, zero strikes.
function CutsceneController:PlayPrankItemScare(payload: { [string]: any })
	if isJumpscaring then
		return
	end
	if stopPrankScare then
		stopPrankScare()
	end
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return
	end

	local itemId = tostring(payload.ItemId or "KwaiThanu")
	local senderName = tostring(payload.SenderName or "???")
	local itemNameKey = if itemId == "BlessedBuffaloHide" then "shop.buffalo_hide.name" else "shop.kwai_thanu.name"
	local itemName = i18n.Translate(itemNameKey)

	local posterImageId = ""
	local posterBg = Color3.fromRGB(46, 20, 22)
	local posterAccent = Color3.fromRGB(212, 152, 58)
	local configFolder = Shared:FindFirstChild("Config")
	local posterMod = if configFolder then configFolder:FindFirstChild("ShopPosterAssets") else nil
	if posterMod and posterMod:IsA("ModuleScript") then
		local ok, mod = pcall(require, posterMod :: any)
		if ok and type(mod) == "table" and type((mod :: any).Get) == "function" then
			local info = (mod :: any).Get(itemId)
			if type(info) == "table" then
				if type(info.ImageId) == "string" then
					posterImageId = info.ImageId
				end
				if typeof(info.BgColor) == "Color3" then
					posterBg = info.BgColor
				end
				if typeof(info.AccentColor) == "Color3" then
					posterAccent = info.AccentColor
				end
			elseif type(info) == "string" then
				posterImageId = info
			end
		end
	end

	if atmosphereController then
		if atmosphereController.PlayThaiJumpscare then
			atmosphereController:PlayThaiJumpscare()
		else
			atmosphereController:PlaySfx("SfxThaiJumpscare", nil, 1.22, 1.6, 0.96, true)
		end
	end

	local scareGui = Instance.new("ScreenGui")
	scareGui.Name = "MoonMartPrankItemScare"
	scareGui.IgnoreGuiInset = true
	scareGui.DisplayOrder = 60
	scareGui.ResetOnSpawn = false
	scareGui.Parent = pg

	local flash = Instance.new("Frame")
	flash.Name = "OccultFlash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Theme.Color.BloodBright
	flash.BackgroundTransparency = 0.35
	flash.BorderSizePixel = 0
	flash.ZIndex = 1
	flash.Parent = scareGui

	local card = Instance.new("Frame")
	card.Name = "OccultPoster"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.48)
	card.Size = UDim2.fromScale(0.54, 0.62)
	card.BackgroundColor3 = posterBg
	card.BackgroundTransparency = 0.08
	card.BorderSizePixel = 0
	card.ZIndex = 2
	card.Parent = scareGui
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = card
	local sizeLim = Instance.new("UISizeConstraint")
	sizeLim.MaxSize = Vector2.new(440, 440)
	sizeLim.MinSize = Vector2.new(180, 180)
	sizeLim.Parent = card
	Theme.Corner(card, 6)
	Theme.Stroke(card, posterAccent, 3, 0.1)

	if posterImageId ~= "" then
		local img = Instance.new("ImageLabel")
		img.Name = "PosterImage"
		img.Size = UDim2.fromScale(1, 1)
		img.BackgroundTransparency = 1
		img.Image = posterImageId
		img.ScaleType = Enum.ScaleType.Fit
		img.ZIndex = 3
		img.Parent = card
	else
		local inner = Instance.new("Frame")
		inner.AnchorPoint = Vector2.new(0.5, 0.5)
		inner.Position = UDim2.fromScale(0.5, 0.5)
		inner.Size = UDim2.new(1, -24, 1, -24)
		inner.BackgroundTransparency = 1
		inner.ZIndex = 3
		inner.Parent = card
		Theme.Stroke(inner, posterAccent, 2, 0.25)

		local glyph = Instance.new("TextLabel")
		glyph.AnchorPoint = Vector2.new(0.5, 0.5)
		glyph.Position = UDim2.fromScale(0.5, 0.44)
		glyph.Size = UDim2.new(0.85, 0, 0.45, 0)
		glyph.BackgroundTransparency = 1
		glyph.Font = Theme.Font.Printed
		glyph.TextScaled = true
		glyph.TextColor3 = posterAccent
		glyph.Text = itemName
		glyph.ZIndex = 4
		glyph.Parent = inner
	end

	local caption = Instance.new("TextLabel")
	caption.Name = "PrankCaption"
	caption.AnchorPoint = Vector2.new(0.5, 1)
	caption.Position = UDim2.new(0.5, 0, 1, -34)
	caption.Size = UDim2.new(0.86, 0, 0, 46)
	caption.BackgroundColor3 = Theme.Color.Soot
	caption.BackgroundTransparency = 0.25
	caption.BorderSizePixel = 0
	caption.Font = Theme.Font.Printed
	caption.TextSize = Theme.TextSize.Heading
	caption.TextScaled = true
	caption.TextColor3 = Theme.Color.SignAmber
	caption.Text = i18n.Translate("cutscene.prank_scare", {
		sender = senderName,
		item = itemName,
	})
	caption.ZIndex = 5
	caption.Parent = scareGui
	Theme.Corner(caption, 4)
	Theme.Stroke(caption, Theme.Color.DriedBlood, 1.5, 0.2)
	local capLim = Instance.new("UITextSizeConstraint")
	capLim.MaxTextSize = Theme.TextSize.Heading
	capLim.MinTextSize = 14
	capLim.Parent = caption

	local camera = workspace.CurrentCamera
	local oldFov = if camera then camera.FieldOfView else nil
	local duration = 1.4
	local startClock = os.clock()
	local cleaned = false
	local conn: RBXScriptConnection

	local function cleanup()
		if cleaned then
			return
		end
		cleaned = true
		conn:Disconnect()
		if scareGui.Parent then
			scareGui:Destroy()
		end
		if camera and oldFov ~= nil and not isJumpscaring then
			camera.FieldOfView = oldFov
		end
		if stopPrankScare == cleanup then
			stopPrankScare = nil
		end
	end
	stopPrankScare = cleanup

	conn = RunService.RenderStepped:Connect(function()
		local elapsed = os.clock() - startClock
		if elapsed >= duration then
			cleanup()
			return
		end
		if reduceFlashing() then
			-- steady dark-red veil that fades out, no colour cycling
			flash.BackgroundColor3 = Theme.Color.DriedBlood
			flash.BackgroundTransparency = 0.55 + (elapsed / duration) * 0.4
		else
			local step = math.floor(elapsed * 20) % 3
			flash.BackgroundColor3 = if step == 0
				then Theme.Color.BloodBright
				elseif step == 1 then Theme.Color.SignAmber
				else Theme.Color.Soot
			flash.BackgroundTransparency = 0.42 + (elapsed / duration) * 0.45
		end

		local shakeX = math.sin(elapsed * 75) * 0.025
		local shakeY = math.cos(elapsed * 90) * 0.025
		card.Position = UDim2.fromScale(0.5 + shakeX, 0.48 + shakeY)
		card.Rotation = math.sin(elapsed * 52) * 5

		if camera and oldFov ~= nil and not isJumpscaring then
			local punch = math.sin(math.clamp(elapsed / 0.35, 0, 1) * math.pi) * 14 - (1 - elapsed / duration) * 5
			camera.FieldOfView = math.clamp(oldFov + punch, 45, 105)
		end
	end)
end

-- docs/12 E: a special ghost's jump scare, not a death. Its own R6 cast model lunges at the camera with a scream and
-- a screen shake for ~1.25 s, then play goes on. Variants: "Lunge"; "Frost" (frost creeps over the screen, freezer
-- wraith); "FaceTwist" (the mimic's head twists round and stretches).
function CutsceneController:PlayGhostScare(payload: { [string]: any })
	if isJumpscaring then
		return
	end
	local camera = workspace.CurrentCamera
	local folder = ReplicatedStorage:FindFirstChild("GhostScareModels")
	local tpl = if folder then folder:FindFirstChild(tostring(payload.Template or "")) else nil
	if not camera or not tpl or not tpl:IsA("Model") then
		return
	end
	local variant = tostring(payload.Variant or "Lunge")
	isJumpscaring = true
	setUiLockedState(true)

	local ghost = tpl:Clone()
	for _, d in ipairs(ghost:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
		elseif d:IsA("Sound") then
			d:Destroy()
		end
	end
	local headInst = ghost:FindFirstChild("Head", true)
	local head: BasePart? = if headInst and headInst:IsA("BasePart") then headInst else nil
	local pivot = ghost:GetPivot()
	local headOffset = if head then pivot:PointToObjectSpace(head.Position) else Vector3.new(0, 1.5, 0)
	local headRel = if head then pivot:ToObjectSpace(head.CFrame) else CFrame.new()
	local headSize = if head then head.Size else Vector3.one
	local light = Instance.new("PointLight")
	light.Color = if variant == "Frost" then Color3.fromRGB(190, 225, 255) else Color3.fromRGB(255, 214, 190)
	light.Brightness = 2.6
	light.Range = 9
	light.Parent = head or ghost.PrimaryPart
	ghost.Parent = camera

	if atmosphereController then
		local voice = SCARE_VOICES[tostring(payload.Template or "")] or DEFAULT_SCARE_VOICE
		local scream = atmosphereController:PlaySfx(voice.Cue, nil, voice.Pitch, voice.Seconds or 1.6, voice.Volume, true)
		if scream and voice.Distort then
			local distortion = Instance.new("DistortionSoundEffect")
			distortion.Level = voice.Distort
			distortion.Parent = scream
		end
		if voice.Static then
			atmosphereController:PlaySfx("SfxCctvStatic", nil, 1.0, 1.2, 0.9, true)
		end
		atmosphereController:PlaySfx("SfxHorrorStinger", nil, 0.85, 1.4, 0.7, true)
	end

	local frost: Frame? = nil
	if variant == "Frost" and screenGui then
		local f = Instance.new("Frame")
		f.Name = "GhostScareFrost"
		f.Size = UDim2.fromScale(1, 1)
		f.BackgroundColor3 = Color3.fromRGB(214, 236, 252)
		f.BackgroundTransparency = 1
		f.BorderSizePixel = 0
		f.ZIndex = 40
		local edge = Instance.new("UIGradient")
		edge.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.28, 0.55),
			NumberSequenceKeypoint.new(0.5, 0.9),
			NumberSequenceKeypoint.new(0.72, 0.55),
			NumberSequenceKeypoint.new(1, 0),
		})
		edge.Parent = f
		f.Parent = screenGui
		frost = f
	end

	local baseCF = camera.CFrame
	camera.CameraType = Enum.CameraType.Scriptable
	local duration = 1.25
	local startClock = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local t = os.clock() - startClock
		if t >= duration then
			conn:Disconnect()
			ghost:Destroy()
			if frost then
				frost:Destroy()
			end
			isJumpscaring = false
			setUiLockedState(false)
			return
		end
		-- Lunge from 3.4 studs to just under 1 stud in front of the eyes (ease-out by 0.3 s), then hang there shaking
		local a = math.clamp(t / 0.3, 0, 1)
		a = 1 - (1 - a) ^ 3
		local dist = 3.4 - 2.45 * a
		local shake = if t > 0.18 then 0.065 else 0.02
		camera.CFrame = baseCF
			* CFrame.new(math.sin(t * 83) * shake, math.cos(t * 97) * shake, 0)
			* CFrame.Angles(0, 0, math.sin(t * 61) * math.rad(3))
		local faceCF = baseCF * CFrame.new(0, -0.05, -dist) * CFrame.Angles(0, math.pi, 0)
		ghost:PivotTo(faceCF * CFrame.new(-headOffset))
		if head and variant == "FaceTwist" then
			local twist = math.clamp((t - 0.15) / 0.6, 0, 1)
			head.Size = headSize * Vector3.new(1, 1 + 0.45 * twist, 1)
			head.CFrame = ghost:GetPivot() * headRel * CFrame.Angles(0, 0, math.rad(165) * twist)
		end
		if frost then
			frost.BackgroundTransparency = 1 - 0.72 * math.clamp(t / 0.7, 0, 1)
		end
	end)
end

-- docs/16 B: the window Haunter's scare for the player who walked up to it. No strike, no death card: the camera
-- locks, the Haunter's own rig lunges face-first at the lens with its jaw dropping wide (clip "MouthScare"), the
-- screen shakes under its shout and growl, and after ~1.3 s play goes on.
function CutsceneController:PlayHaunterMouthScare()
	if isJumpscaring then
		return
	end
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	isJumpscaring = true
	setUiLockedState(true)

	local rig = Haunter.Create("WindowMouthScareRig")
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 140, 122)
	light.Brightness = 3.2
	light.Range = 9
	light.Parent = rig.model:FindFirstChild("Head", true) or rig.model:FindFirstChild("Bald crown and upper face")

	if atmosphereController then
		if atmosphereController.PlayHaunterJumpscare then
			atmosphereController:PlayHaunterJumpscare() -- the bite's shout + growl, no voice line
		end
		atmosphereController:PlaySfx("SfxHorrorStinger", nil, 0.7, 1.6, 0.45, true)
	end

	local baseCF = camera.CFrame
	local function placement(t: number): CFrame
		-- Its face from 4.0 to 1.8 studs in front of the eyes (ease-out by 0.35 s); the gaping jaw hangs below it
		local rush = math.clamp(t / 0.35, 0, 1)
		rush = 1 - (1 - rush) ^ 3
		return baseCF * CFrame.new(0, 0.1, -(4.0 - 2.2 * rush)) * CFrame.Angles(0, math.pi, 0)
	end
	Haunter.Pose(rig, "MouthScare", 0, placement(0), "Face")
	rig.model.Parent = camera
	camera.CameraType = Enum.CameraType.Scriptable

	local duration = Constants.WindowWatcher.ScareSeconds
	local startClock = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local t = os.clock() - startClock
		if t >= duration then
			conn:Disconnect()
			rig.model:Destroy()
			isJumpscaring = false
			setUiLockedState(false)
			return
		end
		Haunter.Pose(rig, "MouthScare", t, placement(t), "Face")
		local shake = if t > 0.3 then 0.07 else 0.02
		camera.CFrame = baseCF
			* CFrame.new(math.sin(t * 83) * shake, math.cos(t * 97) * shake, 0)
			* CFrame.Angles(0, 0, math.sin(t * 61) * math.rad(if t > 0.3 then 3 else 1))
	end)
end

function CutsceneController:PlayJumpscare(payload: { [string]: any })
	if isJumpscaring then
		return
	end
	isJumpscaring = true
	setUiLockedState(true)

	local camera = workspace.CurrentCamera
	if not camera then
		isJumpscaring = false
		return
	end

	local rig = Haunter.Create("JumpscareGhostRig")
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 140, 122)
	light.Brightness = 3.6
	light.Range = 10
	-- The FBX face MeshPart holds its bind-pose origin while the skull is animated.
	-- Attach to the imported head bone so its light follows the bite.
	light.Parent = rig.model:FindFirstChild("Head", true) or rig.model:FindFirstChild("Bald crown and upper face")

	if atmosphereController then
		-- Deep old-man Shift Haunter jump scare voice leads the bite; stinger sits underneath as dark low-end impact
		if atmosphereController.PlayHaunterJumpscare then
			atmosphereController:PlayHaunterJumpscare()
		end
		atmosphereController:PlaySfx("SfxHorrorStinger", nil, 0.92, 2.3, 0.45, true)
		atmosphereController:PlaySfx("SfxHorrorStinger", nil, 0.58, 2.4, 0.40, true)
		-- docs/12 D: the user's "กฎ..ก็ต้องเป็นกฎสิ" is spoken during the stare before Strike-3 bite;
		-- keep as fallback only for non-stare deaths (not Red-Light Hunt instant bites).
		if payload.NoVoice == true then
			-- Caught by the red-light hunt: deep old-man jump scare voice + bite (no dialogue line)
		elseif atmosphereController.PlayVoiceLine then
			atmosphereController:PlayVoiceLine("VoiceRuleIsRule", 6)
		end
	end

	local baseCamCF = camera.CFrame
	local oldFov = camera.FieldOfView
	-- docs/19 variant C: no grab. The face rushes in and stops 0.8 stud from the player's eyes (front teeth),
	-- framed on the point halfway between its eyes and its lower front teeth; the neck cracks and the jaw
	-- unhinges in steps while it stares, then the frame drops to the gape and the player is pushed into the throat.
	-- The view is levelled (the player's pitch eases out over 0.12 s) and only trembles; it never rides the hands.
	-- 3rd strike: the Haunter that sat staring (StrikeService sends where it sat) is the one that lunges. The stare's
	-- camera hold ends here and its world model is hidden, so the bite's rig takes over from the same spot.
	local stareAnchor: CFrame? = if typeof(payload.HaunterAnchor) == "CFrame" then payload.HaunterAnchor else nil
	pcall(function()
		RunService:UnbindFromRenderStep(HaunterApparitions.STARE_LOCK)
	end)
	for _, inst in ipairs(CollectionService:GetTagged(Haunter.Tag)) do
		if inst:IsA("Model") and inst:GetAttribute("HaunterClip") == "IdleSeated"
			and inst:GetAttribute("TargetUserId") == Players.LocalPlayer.UserId
		then
			for _, d in ipairs(inst:GetDescendants()) do
				if d:IsA("BasePart") then
					d.LocalTransparencyModifier = 1
				end
			end
		end
	end
	local camPos = baseCamCF.Position
	local flatLook = Vector3.new(baseCamCF.LookVector.X, 0, baseCamCF.LookVector.Z)
	if stareAnchor then
		local toward = Vector3.new(stareAnchor.Position.X - camPos.X, 0, stareAnchor.Position.Z - camPos.Z)
		if toward.Magnitude > 0.5 then
			flatLook = toward
		end
	end
	if flatLook.Magnitude < 1e-3 then
		flatLook = Vector3.new(baseCamCF.UpVector.X, 0, baseCamCF.UpVector.Z)
	end
	if flatLook.Magnitude < 1e-3 then
		flatLook = Vector3.new(0, 0, -1)
	end
	local levelCF = CFrame.lookAt(camPos, camPos + flatLook.Unit)
	local ghostRot = levelCF.Rotation * CFrame.Angles(0, math.pi, 0)
	local NEAR = 0.95 -- studs from the front teeth when the rush lands ...
	local CREEP = 0.15 -- ... then it creeps in to 0.8 while it stares (decision 3)
	local P_DEPTH = 0.17 -- front teeth sit this far ahead of the eyes/teeth midpoint
	-- Pose with the Face landmark on the anchor, then keep the frame point where the camera wants it by
	-- correcting with last frame's Face -> frame point offset (it only changes by hundredths of a stud a frame).
	local frameOffset = Vector3.zero
	local function measureFrame(gapeMix: number): Vector3?
		local face = Haunter.LandmarkPosition(rig, "Face")
		local eyes = Haunter.LandmarkPosition(rig, "Eyes")
		local upper = Haunter.LandmarkPosition(rig, "TeethUpper")
		local lower = Haunter.LandmarkPosition(rig, "TeethLower")
		if not (face and eyes and upper and lower) then
			return nil
		end
		local framePoint = (eyes + lower) / 2
		local gape = (upper + lower) / 2
		return framePoint:Lerp(gape, gapeMix) - face
	end
	-- Where the rush starts: the seated stare's face, or (red-light catch) 4.2 studs ahead of the player
	local startFace: Vector3? = nil
	if stareAnchor then
		Haunter.Pose(rig, "IdleSeated", 0, stareAnchor)
		startFace = Haunter.LandmarkPosition(rig, "Face")
		rig.springClock = nil -- the bite's first pose starts the hair springs afresh
		-- docs/24 E: the player could walk off during the stare; it still comes from the seat's direction, but the
		-- rush starts at most 14 studs away so it doesn't fly across the store
		if startFace then
			local off = startFace - camPos
			if off.Magnitude > 14 then
				startFace = camPos + off.Unit * 14
			end
		end
	end
	Haunter.Pose(rig, "JumpScare", 0, levelCF * CFrame.new(0, 0, -4.2) * ghostRot, "Face")
	frameOffset = measureFrame(0) or Vector3.zero
	local startPoint = if startFace then startFace + frameOffset else levelCF:PointToWorldSpace(Vector3.new(0, 0, -4.2))
	if startFace then
		Haunter.Pose(rig, "JumpScare", 0, CFrame.new(startFace) * ghostRot, "Face")
	end
	rig.model.Parent = camera
	camera.CameraType = Enum.CameraType.Scriptable

	local calmStrobe = reduceFlashing()
	if strobeFrame then
		strobeFrame.Visible = true
		if calmStrobe then
			-- Reduce Flashing: one steady dark-red tint instead of the 8 Hz red/white/black strobe
			strobeFrame.BackgroundColor3 = Theme.Color.DriedBlood
			strobeFrame.BackgroundTransparency = 0.7
		end
	end

	-- JumpScare clip (variant C): crouch to 0.10 s, rush + stare 0.40 s, neck cracks and jaw unhinges in steps
	-- 0.40-1.26 s, mouth gapes 1.26-1.40 s, player pushed into the throat 1.45-1.72 s, screen black from
	-- 1.55-1.68 s, jaw snaps shut 1.86 s.
	local duration = 2.3
	local startClock = os.clock()
	local conn: RBXScriptConnection
	local function stop()
		conn:Disconnect()
		rig.model:Destroy()
		if strobeFrame then strobeFrame.Visible = false end
		-- The "eaten" blackout belongs to the jump scare; the all-dead path below shows its own fade again.
		if blackFadeFrame then blackFadeFrame.Visible = false end
		camera.FieldOfView = oldFov
		isJumpscaring = false
		stopJumpscare = nil
	end
	stopJumpscare = stop
	conn = RunService.RenderStepped:Connect(function()
		local elapsed = os.clock() - startClock
		if elapsed >= duration then
			stop()

			local livingCount = math.floor(tonumber(payload.LivingCount) or 0)
			local allDead = payload.AllEliminated == true
			local teammatesAlive = (not allDead) and (livingCount > 0)

			if allDead then
				-- Hold dark fade until EndingService fires ShiftSummary for the Excel Cutscene
				if blackFadeFrame and not (excelContainer and excelContainer.Visible) then
					blackFadeFrame.BackgroundTransparency = 0.08
					blackFadeFrame.Visible = true
				end
				setUiLockedState(true)
			elseif gameOverCard and not (excelContainer and excelContainer.Visible) then
				-- Co-op death while teammates survive: show Incident Report + Watch CCTV
				if goRuleLbl then
					goRuleLbl.Text = translateRuleName(tostring(payload.RuleId or ""))
				end
				if goTimeLbl then
					goTimeLbl.Text = string.format("%02d:00", math.floor(tonumber(payload.Hour) or 0))
				end
				if goCoinsRow then
					goCoinsRow.Visible = false
				end
				if goCoopNoticeLbl then
					goCoopNoticeLbl.Visible = teammatesAlive
					goCoopNoticeLbl.Text = i18n.Translate("gameover.coop_teammates_alive", { count = tostring(livingCount) })
				end
				if goWatchCctvBtn then
					goWatchCctvBtn.Visible = teammatesAlive
				end
				if goRestartBtn then
					goRestartBtn.Visible = false
				end
				if goMenuBtn then
					goMenuBtn.Text = i18n.Translate("gameover.leave_shift")
				end
				animatePageUnfold(gameOverCard, REPORT_W, REPORT_H)
				setUiLockedState(true)

				autoCctvToken += 1
				local myToken = autoCctvToken
				task.delay(4, function()
					if autoCctvToken == myToken
						and gameOverCard and gameOverCard.Visible
						and goWatchCctvBtn and goWatchCctvBtn.Visible
					then
						enterCctvSpectate()
					end
				end)
			end
			return
		end

		local function smooth(a: number, b: number): number
			local x = math.clamp((elapsed - a) / (b - a), 0, 1)
			return x * x * (3 - 2 * x)
		end

		-- Distance from the player's eye to the frame point: the rush lands (ease-out by 0.40 s) with the front
		-- teeth NEAR studs away and creeps in by CREEP while it stares; 1.26-1.45 s it closes to 0.5 stud of the
		-- gape (the teeth ring fills the screen) and 1.45-1.72 s the player is pushed through, into the throat.
		local rush = math.clamp(elapsed / 0.40, 0, 1)
		rush = 1 - (1 - rush) ^ 3
		local stop = NEAR + P_DEPTH - CREEP * smooth(0.40, 1.26)
		local k1, k2 = smooth(1.26, 1.45), smooth(1.45, 1.72)
		local dist = stop * (1 - k1) + (0.5 + P_DEPTH) * k1
		dist = dist * (1 - k2) - 0.5 * k2
		-- from where it started (the seat, or 4.2 studs ahead) to its place in front of the player's eyes
		local wantPoint = startPoint:Lerp(levelCF:PointToWorldSpace(Vector3.new(0, 0, -dist)), rush)
		Haunter.Pose(rig, "JumpScare", elapsed, CFrame.new(wantPoint - frameOffset) * ghostRot, "Face")
		frameOffset = measureFrame(smooth(1.20, 1.40)) or frameOffset

		-- A light tremor on the levelled view; the player's own pitch eases out over the first 0.12 s.
		local tremor = 0.04
		local shakenCF = levelCF
			* CFrame.new(math.sin(elapsed * 78) * tremor, math.cos(elapsed * 94) * tremor, 0)
			* CFrame.Angles(0, 0, math.sin(elapsed * 62) * math.rad(2))
		camera.CFrame = baseCamCF:Lerp(shakenCF, smooth(0, 0.12))
		-- Slight push-in once the face lands, with a pulse that settles before the gape.
		local zoom = smooth(0.30, 0.45)
		camera.FieldOfView = 70 - zoom * 8 + math.abs(math.sin(elapsed * 57)) * 4 * zoom * (1 - smooth(1.16, 1.26))

		-- Swallowed: the screen goes black inside its throat, before the jaw snaps shut at 1.86 s.
		local eaten = smooth(1.55, 1.68)
		if blackFadeFrame then
			blackFadeFrame.Visible = eaten > 0
			blackFadeFrame.BackgroundColor3 = Theme.Color.Soot
			blackFadeFrame.BackgroundTransparency = 1 - eaten
		end

		if strobeFrame and elapsed >= 1.26 then
			strobeFrame.Visible = false
		elseif strobeFrame and calmStrobe then
			strobeFrame.BackgroundTransparency = 0.7 + 0.15 * smooth(1.0, 1.26)
		elseif strobeFrame then
			local step = math.floor(elapsed * 24) % 3
			strobeFrame.BackgroundColor3 = if step == 0
				then Theme.Color.BloodBright
				elseif step == 1 then Theme.Color.TubeLight
				else Theme.Color.Soot
			strobeFrame.BackgroundTransparency = if step == 2 then 0.85 else 0.62
		end
	end)
end

local function moveSelectorTo(colX: number, colW: number, rowWinY: number, cellCoord: string, formulaText: string, instant: boolean?)
	if excelNameBoxLbl then
		excelNameBoxLbl.Text = cellCoord
	end
	if excelFormulaLbl then
		excelFormulaLbl.Text = formulaText
	end
	local selector = excelSelector
	if not selector then
		return
	end
	local targetPos = UDim2.fromOffset(EXCEL_GRID_X + colX, rowWinY)
	local targetSize = UDim2.fromOffset(colW, EXCEL_ROW_H)
	selector.Visible = true
	if instant then
		selector.Position = targetPos
		selector.Size = targetSize
	else
		TweenService:Create(selector, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = targetPos,
			Size = targetSize,
		}):Play()
	end
end

local function tweenCursorTo(x: number, y: number, dur: number)
	if not excelCursor then
		return
	end
	excelCursor.Visible = true
	TweenService:Create(excelCursor, TweenInfo.new(dur, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.fromOffset(x, y),
	}):Play()
end

local function highlightDropdownOption(choice: "Survived" | "Dead" | nil)
	if excelDropSurvivedRow then
		excelDropSurvivedRow.BackgroundColor3 = if choice == "Survived" then Color3.fromRGB(224, 242, 228) else Color3.new(1, 1, 1)
	end
	if excelDropDeadRow then
		excelDropDeadRow.BackgroundColor3 = if choice == "Dead" then Color3.fromRGB(252, 224, 227) else Color3.new(1, 1, 1)
	end
end

function CutsceneController:ShowShiftSummary(payload: { [string]: any })
	-- Wait cleanly if the final jumpscare is still finishing
	local waitStart = os.clock()
	while isJumpscaring and (os.clock() - waitStart) < 2.2 do
		task.wait(0.05)
	end
	if currentKnownPhase ~= "" and currentKnownPhase ~= "ShiftEnded" then
		return
	end

	-- Exit live/dead CCTV spectating first so CctvSpectatorController stops overriding workspace.CurrentCamera
	if cctvController and cctvController.ResetForNewShift then
		cctvController:ResetForNewShift()
	end

	setUiLockedState(true)
	if gameOverCard then gameOverCard.Visible = false end
	if blackFadeFrame then blackFadeFrame.Visible = false end
	if strobeFrame then strobeFrame.Visible = false end

	if not excelBackdrop or not excelContainer or not excelWindow then
		return
	end

	excelAnimToken += 1
	local myToken = excelAnimToken
	excelIsAnimating = true

	populateExcelWorkbook(payload)

	if excelFooterBand then excelFooterBand.Visible = false end
	if excelEndlessBanner then excelEndlessBanner.Visible = false end
	if excelEndingBadge then excelEndingBadge.Visible = false end
	if excelButtons then excelButtons.Visible = false end
	if excelSkipBtn then excelSkipBtn.Visible = true end
	if excelStatusLbl then excelStatusLbl.Text = i18n.Translate("excel.evaluating") end
	if excelSelector then excelSelector.Visible = false end
	if excelDropdown then
		excelDropdown.Visible = false
		excelDropdown.Size = UDim2.fromOffset(EXCEL_DROPDOWN_W, 0)
	end
	if excelCursor then excelCursor.Visible = false end
	highlightDropdownOption(nil)
	excelBackdrop.Visible = false
	excelContainer.Visible = false

	local function beginExcelWorkbook(from3DMonitor: boolean)
		if excelAnimToken ~= myToken or not excelIsAnimating then
			return
		end
		if not excelBackdrop or not excelContainer or not excelWindow then
			return
		end

		excelBackdrop.BackgroundTransparency = 1
		excelBackdrop.Visible = true
		TweenService:Create(excelBackdrop, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = if from3DMonitor then 0.42 else 0.32,
		}):Play()

		if excelWindowScale then
			excelWindowScale.Scale = if from3DMonitor then 0.72 else 0.92
		end
		excelContainer.Visible = true
		if excelWindowScale then
			TweenService:Create(excelWindowScale, TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				Scale = 1,
			}):Play()
		end
		if atmosphereController then
			atmosphereController:PlaySfx(if from3DMonitor then "SfxSwitchClick" else "SfxPageFlip")
		end

		task.spawn(function()
			local function aliveWait(sec: number): boolean
				task.wait(sec)
				return excelAnimToken == myToken and excelIsAnimating
			end

			if not aliveWait(0.32) then
				return
			end

			local survivedStr = i18n.Translate("excel.status_survived")
			local deadStr = i18n.Translate("excel.status_dead")

			for idx, binding in ipairs(excelRowBindings) do
				if excelAnimToken ~= myToken or not excelIsAnimating then
					return
				end
				local sheetRowNum = idx + 1
				local rowWinY = EXCEL_DATA_Y + (idx - 1) * EXCEL_ROW_H
				local isAlive = binding.Record.IsAlive == true

				-- Step 1: Column A (Avatar portrait)
				moveSelectorTo(EXCEL_COL_X.A, EXCEL_COL_A_W, rowWinY, `A{sheetRowNum}`, `=IMAGE("CLERK_{binding.Record.UserId}")`, idx == 1)
				binding.AvatarBox.Visible = true
				if atmosphereController then atmosphereController:PlaySfx("SfxDialogTick") end
				if not aliveWait(0.24) then return end

				-- Step 2: Column B (Name)
				moveSelectorTo(EXCEL_COL_X.B, EXCEL_COL_B_W, rowWinY, `B{sheetRowNum}`, `="{binding.DisplayName}"`)
				binding.NameLbl.Visible = true
				binding.SubNameLbl.Visible = binding.HasSubName
				if atmosphereController then atmosphereController:PlaySfx("SfxDialogTick") end
				if not aliveWait(0.24) then return end

				-- Step 3: Column C (Rules broken)
				moveSelectorTo(EXCEL_COL_X.C, EXCEL_COL_C_W, rowWinY, `C{sheetRowNum}`, `="{binding.RulesText}"`)
				binding.RulesLbl.Visible = true
				if atmosphereController then atmosphereController:PlaySfx("SfxDialogTick") end
				if not aliveWait(0.28) then return end

				-- Step 4: Column D (Duration)
				moveSelectorTo(EXCEL_COL_X.D, EXCEL_COL_D_W, rowWinY, `D{sheetRowNum}`, `=TEXT("{binding.DurationText}","mm:ss")`)
				binding.DurLbl.Visible = true
				binding.ClockLbl.Visible = true
				if atmosphereController then atmosphereController:PlaySfx("SfxDialogTick") end
				if not aliveWait(0.25) then return end

				-- Step 5: Column E (Animated Status Dropdown: รอด / ตาย)
				local colEWinX = EXCEL_GRID_X + EXCEL_COL_X.E
				moveSelectorTo(EXCEL_COL_X.E, EXCEL_COL_E_W, rowWinY, `E{sheetRowNum}`, `=IF(STRIKES<3, "{survivedStr}", "{deadStr}")`)

				if excelCursor then
					excelCursor.Position = UDim2.fromOffset(colEWinX - 30, rowWinY + 12)
					tweenCursorTo(colEWinX + EXCEL_COL_E_W - 18, rowWinY + EXCEL_ROW_H * 0.5 - 2, 0.22)
				end
				if not aliveWait(0.24) then return end
				if atmosphereController then atmosphereController:PlaySfx("SfxSwitchClick") end

				-- Drop downward under cell E (or flip upward on bottom row 4)
				local dropDownY = rowWinY + EXCEL_ROW_H + 1
				local flipUp = (dropDownY + EXCEL_DROPDOWN_H) > (EXCEL_DATA_Y + EXCEL_MAX_ROWS * EXCEL_ROW_H + 6)
				local menuY = if flipUp then (rowWinY - EXCEL_DROPDOWN_H - 1) else dropDownY
				if excelDropdown then
					excelDropdown.Position = UDim2.fromOffset(colEWinX, menuY)
					excelDropdown.Size = UDim2.fromOffset(EXCEL_DROPDOWN_W, 0)
					excelDropdown.Visible = true
					TweenService:Create(excelDropdown, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
						Size = UDim2.fromOffset(EXCEL_DROPDOWN_W, EXCEL_DROPDOWN_H),
					}):Play()
				end
				if not aliveWait(0.18) then return end

				local survCursorY = menuY + 18
				local deadCursorY = menuY + 51
				local cursorX = colEWinX + 86

				-- Oscillate dropdown selection between รอด and ตาย before landing on true outcome
				local steps: { "Survived" | "Dead" } = if isAlive
					then { "Dead", "Survived", "Dead", "Survived" }
					else { "Survived", "Dead", "Survived", "Dead" }
				for _, pick in ipairs(steps) do
					highlightDropdownOption(pick)
					tweenCursorTo(cursorX, if pick == "Survived" then survCursorY else deadCursorY, 0.16)
					if atmosphereController then atmosphereController:PlaySfx("SfxDialogTick") end
					if not aliveWait(0.21) then return end
				end

				-- Pause briefly on committed selection, click, SFX, collapse dropdown, apply conditional formatting
				if not aliveWait(0.16) then return end
				if atmosphereController then
					if isAlive then
						atmosphereController:PlaySfx("SfxPosBeep", nil, 1.2)
					else
						atmosphereController:PlaySfx("SfxDumpsterSlam", nil, 0.78)
					end
				end

				commitRowStatusVisual(binding, isAlive)
				if excelFormulaLbl then
					excelFormulaLbl.Text = `="{if isAlive then survivedStr else deadStr}"`
				end
				if excelDropdown then
					local twClose = TweenService:Create(excelDropdown, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
						Size = UDim2.fromOffset(EXCEL_DROPDOWN_W, 0),
					})
					twClose:Play()
				end
				if not aliveWait(0.14) then return end
				if excelDropdown then excelDropdown.Visible = false end
				highlightDropdownOption(nil)
			end

			if excelAnimToken == myToken and excelIsAnimating then
				finishExcelCutsceneImmediately()
			end
		end)
	end

	-- Play 3D Manager Office dolly cutscene (Wide -> OTS -> 3D Excel Monitor) before opening the 2D Excel workbook
	local reasonStr = tostring(payload.Reason or "DawnReached")
	local endHour = math.floor(tonumber(payload.HourReached) or Constants.ShiftEndHour)
	if reasonStr ~= "AllEliminated" and endHour <= Constants.ShiftStartHour then
		endHour = Constants.ShiftEndHour
	end
	local clockText = string.format("%02d:00", endHour)
	local rawRecs = payload.PlayerRecords
	if reasonStr == "AllEliminated" and type(rawRecs) == "table" and #rawRecs > 0 then
		local lastClk = rawRecs[#rawRecs] and rawRecs[#rawRecs].ClockReached
		if type(lastClk) == "string" and lastClk ~= "" then
			clockText = lastClk
		end
	end

	local played3D = false
	if screenGui then
		played3D = ManagerOfficeCutscene.PlayIntro({
			Reason = reasonStr,
			ClockText = clockText,
			ParentGui = screenGui,
			AtmosphereController = atmosphereController,
			OnComplete = function(_skipped: boolean)
				beginExcelWorkbook(true)
			end,
		})
	end
	if not played3D then
		beginExcelWorkbook(false)
	end
end

return CutsceneController
