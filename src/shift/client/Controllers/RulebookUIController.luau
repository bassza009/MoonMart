--!strict
--[[
	Moon Mart — On-shift HUD & the duty-notebook rulebook (visual spec: docs/ui-redesign-preview.html §1, §4)
	- Status card: translucent soot with a dried-blood spine; strikes are three punched holes.
	- Moon dome clock (model/time_interface.png) with machine digits under the dome.
	- Toasts print out as thermal slips under the clock; hazards are dried-blood bands in the same slip shape.
	- Rulebook: duty paper, ruled lines, red margin, masking tape, handwritten numbered rules.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local EquipmentConfig = require(Shared.Config.EquipmentConfig)
local RulesConfig = require(Shared.Config.RulesConfig)
local Constants = require(Shared.Constants)
local ClosingPolicy = require(Shared.ShiftClosingPolicy)
local Remotes = require(Shared.Network.Remotes)
local BloodStainDecor = require(Shared.UI.BloodStainDecor)
local ViewportFit = require(Shared.UI.ViewportFit)
local ManualBinder = require(Shared.UI.ManualBinder)
local ManualReader = require(Shared.UI.ManualReader)
local Theme = require(Shared.UI.Theme)
local RulebookSections = require(Shared.UI.RulebookSections)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local DayLabel = require(script.Parent.DayLabel)

type DifficultyMode = Types.DifficultyMode
type ServiceRegistry = Types.ServiceRegistry

local RulebookUIController = {
	Name = "RulebookUIController",
}

local localPlayer = Players.LocalPlayer
local atmosphereController: any = nil
local todoPaperController: any = nil
local isRulebookOpen = false
local isHudTemporarilyHidden = false
local currentDifficulty: DifficultyMode = "Normal"
local manualStateEvent: RemoteEvent? = nil
local rulebookClosedCallbacks: { () -> () } = {}

-- UI References
local screenGui: ScreenGui? = nil
local leftStatusBox: Frame? = nil
local compactKeyLegend: TextLabel? = nil
local binder: any
local reader: any
local latestProfile: { [string]: any }? = nil
local quickPingFrame: Frame? = nil
local quickPingHeaderLbl: TextLabel? = nil
local quickPingOptionLabels: { { Key: string, Label: TextLabel } } = {}
local isQuickPingOpen = false
local clockLabel: TextLabel? = nil
local strikeLabel: TextLabel? = nil
local cleanValueLabel: TextLabel? = nil
local shelfValueLabel: TextLabel? = nil
local counterValueLabel: TextLabel? = nil
local glassesValueLabel: TextLabel? = nil
local glassesBarFill: Frame? = nil
local carryValueLabel: TextLabel? = nil
local hazardLabel: TextLabel? = nil
local toastLabel: TextLabel? = nil
local strikeHoles: { Frame } = {}
local strikeHoleStrokes: { UIStroke } = {}
local toastToken = 0
local hazardAnimToken = 0
local currentShiftPhase = "TitleMenu"
local syncedHour = 0
local syncedHourProgress = 0
local lastSyncClock = os.clock()
local rulesUnlocked = false
local preShiftRemaining = 0
local lastPreShiftSyncClock = os.clock()

local function syncLocalRulesPickupVisibility()
	for _, pickup in ipairs(CollectionService:GetTagged(Constants.Tags.RulesPickup)) do
		for _, desc in ipairs(pickup:GetDescendants()) do
			if desc:IsA("BasePart") then
				desc.LocalTransparencyModifier = if rulesUnlocked then 1 else 0
			elseif desc:IsA("ProximityPrompt") then
				desc.Enabled = not rulesUnlocked
			elseif desc:IsA("SurfaceGui") or desc:IsA("BillboardGui") then
				desc.Enabled = not rulesUnlocked
			end
		end
		if pickup:IsA("BasePart") then
			pickup.LocalTransparencyModifier = if rulesUnlocked then 1 else 0
		end
	end
end

-- Top-right Event Status dock (shown once a brief HazardSlip broadcast transitions)
local eventStatusDock: Frame? = nil
local eventCardsHolder: Frame? = nil
local eventDockScale: UIScale? = nil
local eventTooltipBox: Frame? = nil
local eventTooltipLabel: TextLabel? = nil
local currentBroadcastId: string? = nil

type EventVisualSpec = {
	Source: "Director" | "Hud",
	BroadcastKey: string,
	TitleKey: string,
	Accent: Color3,
	IconKind: string,
	DefaultDuration: number,
	Order: number,
}

type ActiveEventEntry = {
	Id: string,
	Spec: EventVisualSpec,
	State: "Broadcasting" | "Docked",
	ExpiresAt: number,
	BroadcastEndsAt: number,
	BroadcastText: string,
	TooltipText: string,
	Card: Frame?,
	CardStroke: UIStroke?,
	TopBar: Frame?,
	CircleStroke: UIStroke?,
}

local activeEventEntries: { [string]: ActiveEventEntry } = {}

local EVENT_CARD_WIDTH = 66
local EVENT_CARD_HEIGHT = 76
local EVENT_CARD_GAP = 10
-- The dock currently has no end caps; refreshEventDockScale still counts them, so they measure 0
local EVENT_CAP_WIDTH = 0
local BROADCAST_MIN_SEC = 1.5
local BROADCAST_MAX_SEC = 2.8

local EVENT_VISUAL_SPECS: { [string]: EventVisualSpec } = {
	PreShiftFreeTime = {
		Source = "Hud",
		BroadcastKey = "event.preshift.broadcast",
		TitleKey = "event.preshift.title",
		Accent = Theme.Color.BrassLight,
		IconKind = "PrepClock",
		DefaultDuration = Constants.PreShiftDurationSeconds,
		Order = 0,
	},
	BlueLightAnomaly = {
		Source = "Director",
		BroadcastKey = "hud.hazard_blue",
		TitleKey = "event.blue_light.title",
		Accent = Theme.Color.TubeLight,
		IconKind = "EyeSlash",
		DefaultDuration = 25,
		Order = 1,
	},
	RedLightStockRitual = {
		Source = "Director",
		BroadcastKey = "hud.hazard_red",
		TitleKey = "event.red_light.title",
		Accent = Theme.Color.BloodBright,
		IconKind = "Crate",
		DefaultDuration = 45,
		Order = 2,
	},
	PowerOutage = {
		Source = "Director",
		BroadcastKey = "event.power_outage.title",
		TitleKey = "event.power_outage.title",
		Accent = Theme.Color.BrassLight,
		IconKind = "Bolt",
		DefaultDuration = 0,
		Order = 3,
	},
	StockroomLureVoice = {
		Source = "Director",
		BroadcastKey = "hud.hazard_stock_voice",
		TitleKey = "event.stockroom_voice.title",
		Accent = Theme.Color.DriedBlood,
		IconKind = "SoundWaves",
		DefaultDuration = 22,
		Order = 4,
	},
	FreezerDoorSurge = {
		Source = "Director",
		BroadcastKey = "event.freezer_surge.alert",
		TitleKey = "event.freezer_surge.title",
		Accent = Theme.Color.TubeMuted,
		IconKind = "Snowflake",
		DefaultDuration = 22,
		Order = 5,
	},
	PhantomPhoneRing = {
		Source = "Director",
		BroadcastKey = "event.phantom_phone.title",
		TitleKey = "event.phantom_phone.title",
		Accent = Theme.Color.TubeLight,
		IconKind = "RetroPhone",
		DefaultDuration = 14,
		Order = 6,
	},
	WindowWatcher = {
		Source = "Director",
		BroadcastKey = "event.window_watcher.alert",
		TitleKey = "event.window_watcher.title",
		Accent = Theme.Color.TubeMuted,
		IconKind = "WindowEye",
		DefaultDuration = 16,
		Order = 7,
	},
	BackdoorDelivery = {
		Source = "Director",
		BroadcastKey = "event.backdoor_delivery.title",
		TitleKey = "event.backdoor_delivery.title",
		Accent = Theme.Color.Brass,
		IconKind = "DeliveryTruck",
		DefaultDuration = 45,
		Order = 8,
	},
	CctvMandatoryPhantom = {
		Source = "Director",
		BroadcastKey = "event.cctv_phantom.title",
		TitleKey = "event.cctv_phantom.title",
		Accent = Theme.Color.RecRed,
		IconKind = "CctvEye",
		DefaultDuration = 30,
		Order = 9,
	},
	SpecialGhostIncursion = {
		Source = "Director",
		BroadcastKey = "event.special_ghost.title",
		TitleKey = "event.special_ghost.title",
		Accent = Theme.Color.BloodBright,
		IconKind = "GhostSkull",
		DefaultDuration = 35,
		Order = 10,
	},
	BackTurnPrep = {
		Source = "Hud",
		BroadcastKey = "hud.hazard_backturn_prep",
		TitleKey = "hud.hazard_backturn_prep",
		Accent = Theme.Color.Brass,
		IconKind = "Microwave",
		DefaultDuration = 5,
		Order = 11,
	},
	RestroomOccupied = {
		Source = "Hud",
		BroadcastKey = "hud.hazard_restroom",
		TitleKey = "hud.hazard_restroom",
		Accent = Theme.Color.TubeMuted,
		IconKind = "ToiletNo",
		DefaultDuration = 18,
		Order = 12,
	},
	Window0300 = {
		Source = "Hud",
		BroadcastKey = "hud.hazard_0300_window",
		TitleKey = "hud.hazard_0300_window",
		Accent = Theme.Color.BrassLight,
		IconKind = "DeliveryTruck",
		DefaultDuration = Constants.RealSecondsPerHour,
		Order = 13,
	},
}

-- Celestial Top-Center Minimalist Horizon Dial refs
local timeHudFrame: Frame? = nil
local timeHudScale: UIScale? = nil
local timeSkyGradient: UIGradient? = nil
local celestialWheel: Frame? = nil
local moonShadowDisc: Frame? = nil
local sunDiscFrame: Frame? = nil
local sunHaloFrame: Frame? = nil
local timeClockReadout: TextLabel? = nil
local teamRelicsBadge: Frame? = nil
local teamRelicsLabel: TextLabel? = nil
local sunRays: { Frame } = {}
local skyStars: { Frame } = {}

local bloodVeinOverlay: Frame? = nil
local veinTunnelImg: ImageLabel? = nil
local veinTrunksImg: ImageLabel? = nil
local veinMidImg: ImageLabel? = nil
local veinCapillariesImg: ImageLabel? = nil
local veinSplatterImg: ImageLabel? = nil
local bloodStrikeLevel = 0
local cardiacCycle = 0
local hemorrhageTimer = 0
local hemorrhageDuration = 7.0
local splatterTimer = 0
local splatterDuration = 4.8
local isBreachHemorrhage = false
local lastBreachClock = 0
local strikeTriggeredAtClock = 0
local splatterFlip = false

-- Layout (design px). Colours, faces and sizes come from Theme.
local STATUS_CARD_WIDTH = 272
local STATUS_CARD_HEIGHT = 234
local STRIKE_HOLE_SIZE = 15
local STRIKE_HOLE_GAP = 7

local CLOCK_HUD_TOP = 12
local CLOCK_HUD_HEIGHT = 104 -- dome + time + the small day label under it (docs/21)
local ALERT_STACK_TOP = CLOCK_HUD_TOP + CLOCK_HUD_HEIGHT + 8 -- slips print out just under the dome clock
local ALERT_STACK_GAP = 8
-- docs/21: while the big day slip hangs under the clock, the alert stack starts below it (px in clock-HUD space)
local dayLabelRoom = 0
local alertMoveTweens: { [GuiObject]: Tween } = {}
local SLIP_MIN_WIDTH = 220
local SLIP_MAX_WIDTH = 560
local SLIP_MIN_HEIGHT = 44
local SLIP_PAD_LEFT = 24
local SLIP_PAD_RIGHT = 24
local SLIP_PAD_Y = 9
local SLIP_TEXT_WRAP_SLACK = 14
local SLIP_SHADOW_X = 4
local SLIP_SHADOW_Y = 5
local SLIP_PERFORATION_DOTS = 16

local DRIED_BLOOD_HEX = "#" .. Theme.Color.DriedBlood:ToHex()

type AlertSlip = {
	Holder: Frame,
	Shadow: Frame,
	Paper: Frame,
	Label: TextLabel,
	Perforation: Frame,
	AccentBar: Frame,
	PinDot: Frame,
	Scale: UIScale,
	Width: number,
	Height: number,
}

local toastSlip: AlertSlip? = nil
local hazardSlip: AlertSlip? = nil

local function getViewportSize(): (number, number)
	local gui = screenGui
	if gui and gui.AbsoluteSize.X > 0 and gui.AbsoluteSize.Y > 0 then
		return gui.AbsoluteSize.X, gui.AbsoluteSize.Y
	end
	local cam = workspace.CurrentCamera
	if cam and cam.ViewportSize.X > 0 and cam.ViewportSize.Y > 0 then
		return cam.ViewportSize.X, cam.ViewportSize.Y
	end
	return 1280, 720
end

local function computeTopHudMetrics(): (boolean, number, number, number)
	local vw, vh = getViewportSize()
	local isCompact = (vw <= 960 or vh <= 480)
	local clockScale = if isCompact then math.clamp(math.min(vw / 960, vh / 500), 0.68, 0.84) else 1
	local clockTop = if isCompact then 6 else CLOCK_HUD_TOP
	local slipScale = if isCompact then math.clamp(math.min(vw / 920, vh / 480), 0.72, 0.88) else 1
	return isCompact, clockScale, clockTop, slipScale
end

local function makeCorner(parent: GuiObject, radius: number)
	Theme.Corner(parent, radius)
end

local function escapeRichText(text: string): string
	return (string.gsub(string.gsub(string.gsub(text, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

-- A paper-strip shaped alert: warm paper shadow, paper body, left accent ribbon, pushpin, and perforated left edge.
local function buildAlertSlip(
	gui: ScreenGui,
	holderName: string,
	paperName: string,
	paperColor: Color3,
	textColor: Color3,
	dotColor: Color3,
	dotAlpha: number,
	accentColor: Color3,
	borderColor: Color3,
	richText: boolean
): AlertSlip
	local holder = Instance.new("Frame")
	holder.Name = holderName
	holder.AnchorPoint = Vector2.new(0.5, 0)
	holder.Position = UDim2.new(0.5, 0, 0, ALERT_STACK_TOP)
	holder.Size = UDim2.fromOffset(SLIP_MIN_WIDTH + SLIP_SHADOW_X, SLIP_MIN_HEIGHT + SLIP_SHADOW_Y)
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.ClipsDescendants = true -- lets the slip "print out" downward when its height tweens open
	holder.Visible = false
	holder.ZIndex = 8
	holder.Parent = gui

	local shadow = Instance.new("Frame")
	shadow.Name = "SlipShadow"
	shadow.Position = UDim2.fromOffset(SLIP_SHADOW_X, SLIP_SHADOW_Y)
	shadow.Size = UDim2.fromOffset(SLIP_MIN_WIDTH, SLIP_MIN_HEIGHT)
	shadow.BackgroundColor3 = Color3.fromRGB(58, 50, 42)
	shadow.BackgroundTransparency = 0.68
	shadow.BorderSizePixel = 0
	shadow.ZIndex = 7
	shadow.Parent = holder

	local paper = Instance.new("Frame")
	paper.Name = `{paperName}Paper`
	paper.Position = UDim2.fromOffset(0, 0)
	paper.Size = UDim2.fromOffset(SLIP_MIN_WIDTH, SLIP_MIN_HEIGHT)
	paper.BackgroundColor3 = paperColor
	paper.BackgroundTransparency = Theme.Alpha.Paper
	paper.BorderSizePixel = 0
	paper.ZIndex = 8
	paper.Parent = holder
	Theme.SketchBorder(paper, borderColor, 0.24, 11, 0)

	local accentBar = Instance.new("Frame")
	accentBar.Name = "LeftAccent"
	accentBar.Position = UDim2.fromOffset(0, 0)
	accentBar.Size = UDim2.new(0, 4, 1, 0)
	accentBar.BackgroundColor3 = accentColor
	accentBar.BorderSizePixel = 0
	accentBar.ZIndex = 9
	accentBar.Parent = paper

	local pinDot = Instance.new("Frame")
	pinDot.Name = "PinDot"
	pinDot.AnchorPoint = Vector2.new(0.5, 0.5)
	pinDot.Position = UDim2.new(1, -10, 0, 9)
	pinDot.Size = UDim2.fromOffset(7, 7)
	pinDot.BackgroundColor3 = accentColor
	pinDot.BorderSizePixel = 0
	pinDot.ZIndex = 12
	pinDot.Parent = paper
	Theme.Round(pinDot)
	Theme.Stroke(pinDot, Theme.Color.Ballpoint, 1, 0.2)

	-- Perforated tear edge: sits inside paper right of LeftAccent, clear of SketchBorder and text
	local perforation = Instance.new("Frame")
	perforation.Name = "SlipPerforation"
	perforation.Position = UDim2.fromOffset(10, 6)
	perforation.Size = UDim2.fromOffset(4, SLIP_MIN_HEIGHT - 12)
	perforation.BackgroundTransparency = 1
	perforation.BorderSizePixel = 0
	perforation.ClipsDescendants = true
	perforation.ZIndex = 9
	perforation.Parent = paper
	local dotList = Instance.new("UIListLayout")
	dotList.FillDirection = Enum.FillDirection.Vertical
	dotList.Padding = UDim.new(0, 4)
	dotList.SortOrder = Enum.SortOrder.LayoutOrder
	dotList.Parent = perforation
	for dotIdx = 1, SLIP_PERFORATION_DOTS do
		local dot = Instance.new("Frame")
		dot.Name = `Perf_{dotIdx}`
		dot.LayoutOrder = dotIdx
		dot.Size = UDim2.fromOffset(4, 4)
		dot.BackgroundColor3 = dotColor
		dot.BackgroundTransparency = dotAlpha
		dot.BorderSizePixel = 0
		dot.ZIndex = 9
		dot.Parent = perforation
	end

	local label = Instance.new("TextLabel")
	label.Name = paperName
	label.Position = UDim2.fromOffset(SLIP_PAD_LEFT, SLIP_PAD_Y)
	label.Size = UDim2.new(1, -(SLIP_PAD_LEFT + SLIP_PAD_RIGHT), 1, -(SLIP_PAD_Y * 2))
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = Theme.Font.Printed
	label.TextSize = Theme.TextSize.Lead
	label.TextColor3 = textColor
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextWrapped = true
	label.RichText = richText
	label.Text = ""
	label.ZIndex = 10
	label.Parent = paper

	local slipScaleObj = Instance.new("UIScale")
	slipScaleObj.Name = "SlipScale"
	slipScaleObj.Scale = 1
	slipScaleObj.Parent = holder

	return {
		Holder = holder,
		Shadow = shadow,
		Paper = paper,
		Label = label,
		Perforation = perforation,
		AccentBar = accentBar,
		PinDot = pinDot,
		Scale = slipScaleObj,
		Width = SLIP_MIN_WIDTH,
		Height = SLIP_MIN_HEIGHT,
	}
end

-- Sizes a slip to its (plain) text: grows sideways up to SLIP_MAX_WIDTH (or viewport limit), then wraps downward.
local function layoutAlertSlip(slip: AlertSlip, plainText: string)
	local vw = select(1, getViewportSize())
	local _, _, _, slipScale = computeTopHudMetrics()
	local effectiveMaxW = math.clamp(math.floor((vw - 32) / math.max(0.5, slipScale)), SLIP_MIN_WIDTH, SLIP_MAX_WIDTH)
	local horizontalChrome = SLIP_PAD_LEFT + SLIP_PAD_RIGHT
	local verticalChrome = SLIP_PAD_Y * 2
	local maxTextWidth = math.max(120, effectiveMaxW - horizontalChrome - SLIP_TEXT_WRAP_SLACK)
	local bounds = TextService:GetTextSize(plainText, slip.Label.TextSize, slip.Label.Font, Vector2.new(maxTextWidth, 1000))
	local width = math.clamp(math.ceil(bounds.X) + horizontalChrome + SLIP_TEXT_WRAP_SLACK, SLIP_MIN_WIDTH, effectiveMaxW)
	local height = math.max(SLIP_MIN_HEIGHT, math.ceil(bounds.Y) + verticalChrome + 6)
	slip.Width = width
	slip.Height = height
	slip.Paper.Size = UDim2.fromOffset(width, height)
	slip.Shadow.Size = UDim2.fromOffset(width, height)
	slip.Perforation.Size = UDim2.fromOffset(4, math.max(8, height - 12))
end

local function slipFullSize(slip: AlertSlip): UDim2
	return UDim2.fromOffset(slip.Width + SLIP_SHADOW_X, slip.Height + SLIP_SHADOW_Y)
end

-- Feeds the slip out from under the clock like POS paper.
local function printOutSlip(slip: AlertSlip)
	local full = slipFullSize(slip)
	slip.Holder.Size = UDim2.fromOffset(full.X.Offset, 0)
	slip.Holder.Visible = true
	TweenService:Create(slip.Holder, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = full,
	}):Play()
end

-- Hazard band sits first under the clock; the toast slip prints below it when both are up.
-- Scales compactly on 375–412px-tall phones so neither slip ever reaches the center reticle.
-- animate: slide a visible slip to its new place (the day slip making room / letting go) instead of jumping
local function placeAlertHolder(holder: GuiObject, y: number, animate: boolean?)
	local pos = UDim2.new(0.5, 0, 0, y)
	local running = alertMoveTweens[holder]
	if running then
		running:Cancel()
		alertMoveTweens[holder] = nil
	end
	if animate and holder.Visible and holder.Position ~= pos then
		local tween = TweenService:Create(holder, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = pos })
		alertMoveTweens[holder] = tween
		tween:Play()
	else
		holder.Position = pos
	end
end

local function layoutAlertStack(animate: boolean?)
	local isCompact, clockScale, clockTop, slipScale = computeTopHudMetrics()
	if timeHudFrame then
		timeHudFrame.Position = UDim2.new(0.5, 0, 0, clockTop)
	end
	if timeHudScale then
		timeHudScale.Scale = clockScale
	end

	local stackTop = clockTop + math.ceil((CLOCK_HUD_HEIGHT + dayLabelRoom) * clockScale) + (if isCompact then 4 else 8)
	local stackGap = if isCompact then 4 else ALERT_STACK_GAP
	if hazardSlip then
		hazardSlip.Scale.Scale = slipScale
		placeAlertHolder(hazardSlip.Holder, stackTop, animate)
	end
	local toastY = stackTop
	if hazardSlip and hazardSlip.Holder.Visible then
		toastY += math.ceil(hazardSlip.Height * slipScale) + stackGap
	end
	if toastSlip then
		toastSlip.Scale.Scale = slipScale
		placeAlertHolder(toastSlip.Holder, toastY, animate)
	end
end

local function setHazardText(text: string?)
	local slip = hazardSlip
	if not slip then
		return
	end
	hazardAnimToken += 1
	if text == nil then
		if slip.Holder.Visible then
			slip.Holder.Visible = false
			layoutAlertStack()
		end
		return
	end
	local wasVisible = slip.Holder.Visible
	local textChanged = slip.Label.Text ~= text
	if textChanged or not wasVisible then
		slip.Label.Text = text
		layoutAlertSlip(slip, text)
	end
	if wasVisible and not textChanged then
		slip.Holder.Size = slipFullSize(slip)
	else
		printOutSlip(slip)
	end
	layoutAlertStack()
end

local function retractHazardSlip()
	local slip = hazardSlip
	if not slip or not slip.Holder.Visible then
		return
	end
	hazardAnimToken += 1
	local myToken = hazardAnimToken
	TweenService:Create(slip.Holder, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Size = UDim2.fromOffset(slip.Width + SLIP_SHADOW_X, 0),
	}):Play()
	task.delay(0.19, function()
		if hazardAnimToken == myToken and currentBroadcastId == nil then
			slip.Holder.Visible = false
			layoutAlertStack()
		end
	end)
end

local function refreshEventDockScale()
	local scaleObj = eventDockScale
	local gui = screenGui
	if not scaleObj or not gui then
		return
	end
	local absW, absH = getViewportSize()
	local isCompact, clockScale = computeTopHudMetrics()
	local rightInset = if isCompact then 86 else 108
	local topInset = if isCompact then 6 else 10
	if eventStatusDock then
		eventStatusDock.Position = UDim2.new(1, -rightInset, 0, topInset)
	end
	local activeCardCount = 0
	for _, entry in pairs(activeEventEntries) do
		if entry.State == "Docked" then
			activeCardCount += 1
		end
	end
	if absW >= 1120 and absH > 480 then
		scaleObj.Scale = 1
	else
		local designWidth = EVENT_CAP_WIDTH * 2
			+ math.max(1, activeCardCount) * EVENT_CARD_WIDTH
			+ (math.max(1, activeCardCount) + 1) * EVENT_CARD_GAP
		local clockHalfW = math.ceil(180 * clockScale)
		local availableW = math.max(96, absW * 0.5 - clockHalfW - rightInset - 8)
		local maxCompactScale = if isCompact then 0.72 else 1
		scaleObj.Scale = math.clamp(availableW / designWidth, 0.48, maxCompactScale)
	end
	if eventTooltipBox then
		local scaledDockH = math.ceil((EVENT_CARD_HEIGHT + 22) * scaleObj.Scale)
		eventTooltipBox.Position = UDim2.new(1, -rightInset, 0, topInset + scaledDockH + 4)
	end
end

local function hideEventTooltip()
	if eventTooltipBox then
		eventTooltipBox.Visible = false
	end
end

local SCRAP_PAPER_SHADES = {
	Theme.Color.DutyPaper,
	Theme.Color.ThermalPaper,
	Theme.Color.Cream,
	Theme.Color.DutyPaper:Lerp(Theme.Color.PaperShade, 0.35),
}

local function buildEventIconGlyph(canvas: Frame, iconKind: string, _accent: Color3)
	local ink = Theme.Color.Ballpoint
	local crimson = Theme.Color.DriedBlood
	-- Muted vintage ballpoint blue / frost slate harmonised with DutyPaper (no neon cyan)
	local blueInk = Color3.fromRGB(52, 86, 138)
	local brassInk = Theme.Color.SignAmber:Lerp(Theme.Color.Ballpoint, 0.25)
	local iceInk = Color3.fromRGB(78, 120, 152)
	local porcelain = Theme.Color.StripPaper

	local function addBar(name: string, xOff: number, yOff: number, w: number, h: number, rot: number?, col: Color3?, radius: number?, zOff: number?): Frame
		local f = Instance.new("Frame")
		f.Name = name
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.new(0.5, xOff, 0.5, yOff)
		f.Size = UDim2.fromOffset(w, h)
		f.Rotation = rot or 0
		f.BackgroundColor3 = col or ink
		f.BorderSizePixel = 0
		f.ZIndex = canvas.ZIndex + 1 + (zOff or 0)
		f.Parent = canvas
		if radius then
			makeCorner(f, radius)
		end
		return f
	end

	local function addRing(name: string, xOff: number, yOff: number, w: number, h: number, rot: number?, thick: number?, col: Color3?, round: boolean?, cornerR: number?, zOff: number?, fillCol: Color3?): Frame
		local f = Instance.new("Frame")
		f.Name = name
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.new(0.5, xOff, 0.5, yOff)
		f.Size = UDim2.fromOffset(w, h)
		f.Rotation = rot or 0
		f.BackgroundColor3 = fillCol or Color3.new(1, 1, 1)
		f.BackgroundTransparency = if fillCol then 0 else 1
		f.BorderSizePixel = 0
		f.ZIndex = canvas.ZIndex + 1 + (zOff or 0)
		f.Parent = canvas
		if round then
			Theme.Round(f)
		elseif cornerR then
			makeCorner(f, cornerR)
		end
		Theme.Stroke(f, col or ink, thick or 2.0, 0)
		return f
	end

	if iconKind == "ToiletNo" then
		-- Toilet side silhouette with red prohibition ring & slash
		addRing("Tank", -5, -7, 10, 12, 0, 1.8, ink, false, 2, 0, porcelain)
		addBar("Handle", -10, -10, 3, 2, 0, ink, 1, 1)
		addRing("Bowl", 2, 4, 15, 9, 0, 1.8, ink, false, 4, 0, porcelain)
		addBar("SeatRim", 2, -1, 17, 3, 0, ink, 1, 1)
		addBar("Pedestal", 0, 11, 10, 5, 0, ink, 1, 0)
		addRing("NoCircle", 0, 0, 38, 38, 0, 3.2, crimson, true, nil, 3)
		addBar("NoSlash", 0, 0, 34, 3.5, -45, crimson, 1, 4)
	elseif iconKind == "RetroPhone" then
		-- Vintage handset/mobile with antenna, screen, buttons & ring marks
		addBar("Antenna", -6, -15, 3, 9, 0, ink, 1, 0)
		addRing("Body", 0, 1, 18, 28, 0, 2.0, ink, false, 3, 0, Color3.fromRGB(54, 54, 58))
		addRing("LcdScreen", 0, -6, 12, 7, 0, 1.2, ink, false, 1, 1, Color3.fromRGB(168, 204, 156))
		for _, ky in ipairs({ 3, 7, 11 }) do
			for _, kx in ipairs({ -4, 0, 4 }) do
				addBar(`Key_{kx}_{ky}`, kx, ky, 2.5, 2.5, 0, porcelain, 1, 1)
			end
		end
		addBar("RingArcA", 13, -11, 7, 2.4, -32, crimson, 1, 2)
		addBar("RingArcB", 15, -5, 7, 2.4, -6, crimson, 1, 2)
	elseif iconKind == "DeliveryTruck" then
		-- Box delivery truck facing left (-X)
		addRing("CargoBox", 4, -2, 19, 15, 0, 2.0, ink, false, 2, 0, porcelain)
		addBar("CargoStripe", 4, -2, 13, 2.5, 0, brassInk, 1, 1)
		addRing("Cab", -9, 0, 10, 11, 0, 2.0, ink, false, 2, 0, Color3.fromRGB(224, 188, 124))
		addBar("Windshield", -10, -2, 5, 5, 0, iceInk, 1, 1)
		addBar("Headlight", -15, 2, 2.5, 3, 0, Color3.fromRGB(242, 196, 48), 1, 2)
		addRing("WheelF", -8, 9, 7, 7, 0, 2.0, ink, true, nil, 2, Color3.fromRGB(36, 36, 38))
		addRing("WheelB", 8, 9, 7, 7, 0, 2.0, ink, true, nil, 2, Color3.fromRGB(36, 36, 38))
	elseif iconKind == "GhostSkull" then
		addRing("Cranium", 0, -3, 22, 19, 0, 2.2, ink, true, nil, 0, porcelain)
		addRing("Jaw", 0, 8, 13, 7, 0, 2.0, ink, false, 2, 0, porcelain)
		addBar("EyeL", -4, -3, 5, 5.5, 0, crimson, 2, 2)
		addBar("EyeR", 4, -3, 5, 5.5, 0, crimson, 2, 2)
		addBar("Tooth1", -3, 8, 1.8, 5, 0, ink, 0, 2)
		addBar("Tooth2", 0, 8, 1.8, 5, 0, ink, 0, 2)
		addBar("Tooth3", 3, 8, 1.8, 5, 0, ink, 0, 2)
	elseif iconKind == "EyeSlash" then
		addRing("EyeOutline", 0, 0, 28, 16, 0, 2.2, blueInk, true, nil, 0, porcelain)
		addBar("Pupil", 0, 0, 8, 8, 0, blueInk, 4, 1)
		addBar("Slash", 0, 0, 32, 3, -40, crimson, 1, 2)
	elseif iconKind == "Crate" then
		addRing("CrateBox", 0, 0, 24, 24, 0, 2.2, crimson, false, 2, 0, porcelain)
		addBar("CrateBrace", 0, 0, 26, 2.5, -45, crimson, 1, 1)
		addBar("CrateNotch", 0, -6, 18, 2, 0, ink, 1, 1)
	elseif iconKind == "Bolt" then
		addBar("BoltTop", -2, -7, 5, 14, 26, brassInk, 1, 1)
		addBar("BoltMid", 0, 0, 14, 4, 0, brassInk, 1, 1)
		addBar("BoltBot", 2, 7, 5, 14, 26, brassInk, 1, 1)
	elseif iconKind == "SoundWaves" then
		addBar("SpeakerCore", -8, 0, 7, 13, 0, ink, 1, 0)
		addBar("WaveInner", 2, 0, 3, 14, 0, crimson, 1, 1)
		addBar("WaveOuter", 9, 0, 3, 22, 0, crimson, 1, 1)
	elseif iconKind == "Snowflake" then
		addBar("ArmA", 0, 0, 26, 2.5, 0, iceInk, 1, 0)
		addBar("ArmB", 0, 0, 26, 2.5, 60, iceInk, 1, 0)
		addBar("ArmC", 0, 0, 26, 2.5, 120, iceInk, 1, 0)
		addBar("CenterDot", 0, 0, 7, 7, 0, ink, 3, 1)
	elseif iconKind == "WindowEye" then
		addRing("PaneFrame", 0, 0, 24, 24, 0, 2.0, ink, false, 2, 0, Color3.fromRGB(228, 234, 242))
		addBar("PaneV", 0, 0, 2, 24, 0, ink, 0, 1)
		addBar("PaneH", 0, 0, 24, 2, 0, ink, 0, 1)
		addBar("ShadowSpot", 0, 0, 9, 9, 0, crimson, 4, 2)
	elseif iconKind == "CctvEye" then
		addRing("LensOuter", 0, 0, 26, 26, 0, 2.4, ink, true, nil, 0, porcelain)
		addBar("RecDot", 0, 0, 11, 11, 0, crimson, 5, 2)
	elseif iconKind == "Microwave" then
		addRing("OvenBox", 0, 3, 26, 17, 0, 2.0, ink, false, 2, 0, porcelain)
		addBar("OvenDoor", -3, 3, 14, 10, 0, ink, 1, 1)
		addBar("HeatA", -4, -10, 2.5, 7, 12, crimson, 1, 2)
		addBar("HeatB", 4, -10, 2.5, 7, -12, crimson, 1, 2)
	elseif iconKind == "PrepClock" then
		-- Sketched pocket clock reading ~11:45 before midnight shift start
		addBar("CrownStem", 0, -13, 4, 4, 0, ink, 1, 0)
		addRing("CrownLoop", 0, -17, 8, 5, 0, 1.8, brassInk, true, nil, 0)
		addRing("ClockFace", 0, 2, 28, 28, 0, 2.2, ink, true, nil, 0, porcelain)
		addBar("Tick12", 0, -8, 2, 4, 0, ink, 0, 1)
		addBar("Tick9", -9, 2, 4, 2, 0, crimson, 0, 1)
		addBar("HourHand", -1, -2, 2.4, 8, -14, ink, 1, 2)
		addBar("MinHand", -4, 2, 9, 2.2, 0, crimson, 1, 2)
		addBar("CenterPin", 0, 2, 4, 4, 0, brassInk, 2, 3)
	else -- AlertBang
		addBar("BangStem", 0, -4, 4, 16, 0, crimson, 1, 1)
		addBar("BangDot", 0, 9, 5, 5, 0, crimson, 2, 1)
	end
end

local function createEventStatusCard(entry: ActiveEventEntry): Frame
	local holder = eventCardsHolder :: Frame
	local spec = entry.Spec
	local paperCol = SCRAP_PAPER_SHADES[math.random(1, #SCRAP_PAPER_SHADES)]
	local rotDeg = math.random(-9, 9)
	local staggerY = math.random(-4, 6)

	-- Outer slot keeps layout orderly while allowing tilted scrap inside without clipping
	local slotFrame = Instance.new("Frame")
	slotFrame.Name = `EventCard_{entry.Id}`
	slotFrame.LayoutOrder = math.random(1, 99)
	slotFrame.Size = UDim2.fromOffset(EVENT_CARD_WIDTH + 8, EVENT_CARD_HEIGHT + 16)
	slotFrame.BackgroundTransparency = 1
	slotFrame.BorderSizePixel = 0
	slotFrame.ZIndex = 8
	slotFrame.Parent = holder

	local scrap = Instance.new("Frame")
	scrap.Name = "ScrapPaperNote"
	scrap.AnchorPoint = Vector2.new(0.5, 0.5)
	scrap.Position = UDim2.new(0.5, 0, 0.5, staggerY)
	scrap.Size = UDim2.fromOffset(EVENT_CARD_WIDTH - 2, EVENT_CARD_HEIGHT - 8)
	scrap.Rotation = rotDeg
	scrap.BackgroundColor3 = paperCol
	scrap.BorderSizePixel = 0
	scrap.ZIndex = 9
	scrap.Parent = slotFrame
	entry.CardStroke = Theme.Stroke(scrap, Theme.Color.Ballpoint, 1.0, 0.65)
	Theme.SketchBorder(scrap, Theme.Color.Ballpoint, 0.22, 11, 2)

	-- Torn top & bottom paper edges (jagged scrap strips)
	local numTeeth = 6
	local toothW = math.floor((EVENT_CARD_WIDTH - 4) / numTeeth)
	for idx = 1, numTeeth do
		local xPos = (idx - 1) * toothW + 2
		for _, isTop in ipairs({ true, false }) do
			if math.random() < 0.72 then
				local toothH = math.random(3, 6)
				local tooth = Instance.new("Frame")
				tooth.Name = if isTop then `TearTop_{idx}` else `TearBot_{idx}`
				tooth.Position = UDim2.fromOffset(xPos + math.random(-1, 1), if isTop then -toothH + 1 else (EVENT_CARD_HEIGHT - 9))
				tooth.Size = UDim2.fromOffset(toothW - math.random(0, 2), toothH)
				tooth.Rotation = math.random(-6, 6)
				tooth.BackgroundColor3 = paperCol
				tooth.BorderSizePixel = 0
				tooth.ZIndex = 9
				tooth.Parent = scrap
			end
		end
	end

	-- Masking tape tab pinning the scrap note
	local tape = Instance.new("Frame")
	tape.Name = "MaskingTape"
	tape.AnchorPoint = Vector2.new(0.5, 0.5)
	tape.Position = UDim2.new(math.random(35, 65) / 100, 0, 0, -2)
	tape.Size = UDim2.fromOffset(22, 8)
	tape.Rotation = math.random(-16, 16)
	tape.BackgroundColor3 = Theme.Color.Tape
	tape.BackgroundTransparency = Theme.Alpha.Tape
	tape.BorderSizePixel = 0
	tape.ZIndex = 12
	tape.Parent = scrap

	local pin = Instance.new("Frame")
	pin.Name = "PinAccent"
	pin.AnchorPoint = Vector2.new(0.5, 0.5)
	pin.Position = UDim2.new(0.5, 0, 0, 1)
	pin.Size = UDim2.fromOffset(6, 6)
	pin.BackgroundColor3 = if spec.Order >= 8 or spec.IconKind == "Crate" or spec.IconKind == "GhostSkull"
		then Theme.Color.DriedBlood
		else Theme.Color.SignAmber
	pin.BorderSizePixel = 0
	pin.ZIndex = 13
	pin.Parent = scrap
	Theme.Round(pin)
	Theme.Stroke(pin, Theme.Color.Ballpoint, 1, 0.25)

	local iconCanvas = Instance.new("Frame")
	iconCanvas.Name = "IconCanvas"
	iconCanvas.AnchorPoint = Vector2.new(0.5, 0.5)
	iconCanvas.Position = UDim2.fromScale(0.5, 0.52)
	iconCanvas.Size = UDim2.fromOffset(44, 44)
	iconCanvas.BackgroundTransparency = 1
	iconCanvas.BorderSizePixel = 0
	iconCanvas.ZIndex = 10
	iconCanvas.Parent = scrap
	buildEventIconGlyph(iconCanvas, spec.IconKind, spec.Accent)

	slotFrame.MouseEnter:Connect(function()
		if eventTooltipBox and eventTooltipLabel and entry.TooltipText ~= "" then
			eventTooltipLabel.Text = entry.TooltipText
			eventTooltipBox.Visible = true
		end
	end)
	slotFrame.MouseLeave:Connect(hideEventTooltip)

	local popScale = Instance.new("UIScale")
	popScale.Name = "CardPopScale"
	popScale.Scale = 0.72
	popScale.Parent = slotFrame
	TweenService:Create(popScale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Scale = 1,
	}):Play()

	return slotFrame
end

local function dockEventCard(entry: ActiveEventEntry)
	if entry.State == "Docked" then
		return
	end
	entry.State = "Docked"
	if currentBroadcastId == entry.Id then
		currentBroadcastId = nil
		retractHazardSlip()
	end
	if eventCardsHolder and not entry.Card then
		entry.Card = createEventStatusCard(entry)
	end
	refreshEventDockScale()
end

local function endEvent(eventId: string)
	local entry = activeEventEntries[eventId]
	if not entry then
		return
	end
	activeEventEntries[eventId] = nil
	if currentBroadcastId == eventId then
		currentBroadcastId = nil
		retractHazardSlip()
	end
	if entry.Card then
		entry.Card:Destroy()
		entry.Card = nil
	end
	hideEventTooltip()
	if eventStatusDock then
		local anyDocked = false
		for _, other in pairs(activeEventEntries) do
			if other.State == "Docked" then
				anyDocked = true
				break
			end
		end
		eventStatusDock.Visible = anyDocked
	end
	refreshEventDockScale()
end

local function clearAllActiveEvents()
	for _, entry in pairs(activeEventEntries) do
		if entry.Card then
			entry.Card:Destroy()
			entry.Card = nil
		end
	end
	table.clear(activeEventEntries)
	currentBroadcastId = nil
	hideEventTooltip()
	if eventStatusDock then
		eventStatusDock.Visible = false
	end
	if hazardSlip then
		hazardAnimToken += 1
		hazardSlip.Holder.Visible = false
		layoutAlertStack()
	end
end

local function startOrUpdateEvent(eventId: string, durationSeconds: number?)
	local spec = EVENT_VISUAL_SPECS[eventId]
	if not spec then
		return
	end
	local now = os.clock()
	local existing = activeEventEntries[eventId]
	if existing then
		if durationSeconds ~= nil and eventId ~= "PowerOutage" then
			local targetDur = math.max(0.5, durationSeconds)
			local currentRem = existing.ExpiresAt - now
			local threshold = if spec.Source == "Hud" then 1.35 else 0.85
			if math.abs(currentRem - targetDur) > threshold then
				existing.ExpiresAt = now + targetDur
			end
		end
		return
	end
	local dur = math.max(0.5, durationSeconds or spec.DefaultDuration)

	-- If another event was currently broadcasting in HazardSlip, dock it immediately so nothing stalls
	if currentBroadcastId and currentBroadcastId ~= eventId then
		local prevEntry = activeEventEntries[currentBroadcastId]
		if prevEntry then
			dockEventCard(prevEntry)
		else
			currentBroadcastId = nil
		end
	end

	local secParam = math.max(1, math.ceil(dur))
	local broadcastText = i18n.Translate(spec.BroadcastKey, { sec = secParam })
	local tooltipText = i18n.Translate(spec.TitleKey, { sec = secParam })
	local broadcastDur = if eventId == "PowerOutage" then BROADCAST_MAX_SEC
		elseif dur <= 2.0 then 0 else math.clamp(dur * 0.35, BROADCAST_MIN_SEC, BROADCAST_MAX_SEC)

	local entry: ActiveEventEntry = {
		Id = eventId,
		Spec = spec,
		State = "Broadcasting",
		ExpiresAt = if eventId == "PowerOutage" then math.huge else now + dur,
		BroadcastEndsAt = now + broadcastDur,
		BroadcastText = broadcastText,
		TooltipText = tooltipText,
		Card = nil,
		CardStroke = nil,
		TopBar = nil,
		CircleStroke = nil,
	}
	activeEventEntries[eventId] = entry

	if broadcastDur <= 0 then
		dockEventCard(entry)
	else
		currentBroadcastId = eventId
		setHazardText(broadcastText)
	end
end

local function buildEventStatusDock(gui: ScreenGui)
	local dock = Instance.new("Frame")
	dock.Name = "EventStatusDock"
	dock.AnchorPoint = Vector2.new(1, 0)
	dock.Position = UDim2.new(1, -108, 0, 10)
	dock.AutomaticSize = Enum.AutomaticSize.X
	dock.Size = UDim2.fromOffset(0, EVENT_CARD_HEIGHT + 24)
	dock.BackgroundTransparency = 1
	dock.BorderSizePixel = 0
	dock.Visible = false
	dock.ZIndex = 7
	dock.Parent = gui
	eventStatusDock = dock

	local dScale = Instance.new("UIScale")
	dScale.Name = "EventDockScale"
	dScale.Scale = 1
	dScale.Parent = dock
	eventDockScale = dScale

	local dockLayout = Instance.new("UIListLayout")
	dockLayout.FillDirection = Enum.FillDirection.Horizontal
	dockLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	dockLayout.VerticalAlignment = Enum.VerticalAlignment.Top
	dockLayout.Padding = UDim.new(0, EVENT_CARD_GAP)
	dockLayout.SortOrder = Enum.SortOrder.LayoutOrder
	dockLayout.Parent = dock

	local cardsHolder = Instance.new("Frame")
	cardsHolder.Name = "EventCardsHolder"
	cardsHolder.LayoutOrder = 1
	cardsHolder.AutomaticSize = Enum.AutomaticSize.X
	cardsHolder.Size = UDim2.fromOffset(0, EVENT_CARD_HEIGHT + 24)
	cardsHolder.BackgroundTransparency = 1
	cardsHolder.BorderSizePixel = 0
	cardsHolder.ZIndex = 8
	cardsHolder.Parent = dock
	eventCardsHolder = cardsHolder

	local cardsLayout = Instance.new("UIListLayout")
	cardsLayout.FillDirection = Enum.FillDirection.Horizontal
	cardsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	cardsLayout.VerticalAlignment = Enum.VerticalAlignment.Top
	cardsLayout.Padding = UDim.new(0, EVENT_CARD_GAP)
	cardsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	cardsLayout.Parent = cardsHolder

	-- Hover tooltip anchored directly beneath EventStatusDock (paper-strip tag)
	local tipBox = Instance.new("Frame")
	tipBox.Name = "EventTooltip"
	tipBox.AnchorPoint = Vector2.new(1, 0)
	tipBox.Position = UDim2.new(1, -108, 0, 14 + EVENT_CARD_HEIGHT + 22)
	tipBox.AutomaticSize = Enum.AutomaticSize.XY
	tipBox.Size = UDim2.fromOffset(0, 0)
	tipBox.BackgroundColor3 = Theme.Color.StripPaper
	tipBox.BackgroundTransparency = Theme.Alpha.Paper
	tipBox.BorderSizePixel = 0
	tipBox.Visible = false
	tipBox.ZIndex = 12
	tipBox.Parent = gui
	makeCorner(tipBox, 2)
	Theme.SketchBorder(tipBox, Theme.Color.Ballpoint, 0.22, 13, 2)
	eventTooltipBox = tipBox

	local tipPin = Instance.new("Frame")
	tipPin.Name = "TooltipPin"
	tipPin.AnchorPoint = Vector2.new(0.5, 0.5)
	tipPin.Position = UDim2.fromOffset(8, 10)
	tipPin.Size = UDim2.fromOffset(6, 6)
	tipPin.BackgroundColor3 = Theme.Color.SignAmber
	tipPin.BorderSizePixel = 0
	tipPin.ZIndex = 14
	tipPin.Parent = tipBox
	Theme.Round(tipPin)
	Theme.Stroke(tipPin, Theme.Color.Ballpoint, 1, 0.25)

	local tipLbl = Instance.new("TextLabel")
	tipLbl.Name = "TooltipText"
	tipLbl.AutomaticSize = Enum.AutomaticSize.XY
	tipLbl.Size = UDim2.fromOffset(0, 0)
	tipLbl.BackgroundTransparency = 1
	tipLbl.Font = Theme.Font.Hand
	tipLbl.TextSize = Theme.TextSize.Body
	tipLbl.TextColor3 = Theme.Color.Ballpoint
	tipLbl.Text = ""
	tipLbl.ZIndex = 13
	tipLbl.Parent = tipBox
	local tipPad = Instance.new("UIPadding")
	tipPad.PaddingLeft = UDim.new(0, 18)
	tipPad.PaddingRight = UDim.new(0, 10)
	tipPad.PaddingTop = UDim.new(0, 5)
	tipPad.PaddingBottom = UDim.new(0, 5)
	tipPad.Parent = tipLbl
	eventTooltipLabel = tipLbl

	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		refreshEventDockScale()
		layoutAlertStack()
	end)
	refreshEventDockScale()
end

local function updateEventStatusVisuals(nowClock: number)
	local inGameplay = (currentShiftPhase == "PreShift" or currentShiftPhase == "ActiveShift" or currentShiftPhase == "IntroOrTutorial") and not isHudTemporarilyHidden
	if not inGameplay then
		if eventStatusDock then
			eventStatusDock.Visible = false
		end
		if hazardSlip and hazardSlip.Holder.Visible then
			hazardAnimToken += 1
			hazardSlip.Holder.Visible = false
			layoutAlertStack()
		end
		hideEventTooltip()
		return
	end

	local toDock: { ActiveEventEntry } = {}
	local toExpire: { string } = {}
	for eventId, entry in pairs(activeEventEntries) do
		if nowClock >= entry.ExpiresAt + 0.15 then
			table.insert(toExpire, eventId)
		elseif entry.State == "Broadcasting" and nowClock >= entry.BroadcastEndsAt then
			table.insert(toDock, entry)
		end
	end
	for _, entry in ipairs(toDock) do
		dockEventCard(entry)
	end
	for _, eventId in ipairs(toExpire) do
		endEvent(eventId)
	end

	local dockedCount = 0
	for _, entry in pairs(activeEventEntries) do
		if entry.State == "Docked" then
			dockedCount += 1
		end
	end

	if eventStatusDock then
		eventStatusDock.Visible = dockedCount > 0
	end
end

-- Punched holes: hairline rings, filled with dried blood (and a faint glow) per strike.
local function updateStrikeHoles(strikes: number, maxStrikes: number)
	for idx, hole in ipairs(strikeHoles) do
		local hit = idx <= strikes
		hole.Visible = idx <= maxStrikes
		hole.BackgroundColor3 = Theme.Color.DriedBlood
		hole.BackgroundTransparency = if hit then 0 else 1
		local ring = strikeHoleStrokes[idx]
		if ring then
			ring.Color = if hit then Theme.Color.BloodBright else Theme.Color.TubeLight
			ring.Thickness = if hit then 2 else 1
			ring.Transparency = if hit then 0.5 else Theme.Alpha.Hairline
		end
	end
end

local function buildCelestialTimeHud(gui: ScreenGui)
	table.clear(sunRays)
	table.clear(skyStars)

	local hud = Instance.new("Frame")
	hud.Name = "ShiftTimeHud"
	hud.AnchorPoint = Vector2.new(0.5, 0)
	hud.Position = UDim2.new(0.5, 0, 0, CLOCK_HUD_TOP)
	hud.Size = UDim2.new(0, 360, 0, CLOCK_HUD_HEIGHT)
	hud.BackgroundTransparency = 1
	hud.BorderSizePixel = 0
	hud.Visible = false
	hud.ZIndex = 7
	hud.Parent = gui
	timeHudFrame = hud

	local tScale = Instance.new("UIScale")
	tScale.Name = "ShiftTimeHudScale"
	tScale.Scale = 1
	tScale.Parent = hud
	timeHudScale = tScale

	-- Tube-light hairlines either side of the dome (the horizon in the sketch)
	local function makeFlankLine(name: string, pos: UDim2)
		local line = Instance.new("Frame")
		line.Name = name
		line.Position = pos
		line.Size = UDim2.new(0, 114, 0, 1)
		line.BackgroundColor3 = Theme.Color.TubeLight
		line.BackgroundTransparency = Theme.Alpha.Hairline
		line.BorderSizePixel = 0
		line.ZIndex = 8
		line.Parent = hud
	end
	makeFlankLine("LeftHorizonLine", UDim2.new(0, 0, 0, 51))
	makeFlankLine("RightHorizonLine", UDim2.new(1, -114, 0, 51))

	local domeClip = Instance.new("Frame")
	domeClip.Name = "DomeClip"
	domeClip.AnchorPoint = Vector2.new(0.5, 0)
	domeClip.Position = UDim2.new(0.5, 0, 0, 0)
	domeClip.Size = UDim2.new(0, 108, 0, 52)
	domeClip.BackgroundTransparency = 1
	domeClip.ClipsDescendants = true
	domeClip.ZIndex = 8
	domeClip.Parent = hud

	local domeCircle = Instance.new("Frame")
	domeCircle.Name = "DomeSkyCircle"
	domeCircle.Size = UDim2.fromOffset(108, 108)
	domeCircle.Position = UDim2.fromOffset(0, 0)
	domeCircle.BackgroundColor3 = Color3.new(1, 1, 1)
	domeCircle.BackgroundTransparency = 0.22
	domeCircle.BorderSizePixel = 0
	domeCircle.ClipsDescendants = true
	domeCircle.ZIndex = 8
	domeCircle.Parent = domeClip
	makeCorner(domeCircle, 54)
	Theme.Stroke(domeCircle, Theme.Color.TubeLight, 1, Theme.Alpha.Hairline)

	local skyGrad = Instance.new("UIGradient")
	skyGrad.Rotation = 90
	skyGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(12, 15, 22)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(24, 30, 42)),
	})
	skyGrad.Parent = domeCircle
	timeSkyGradient = skyGrad

	local baseLine = Instance.new("Frame")
	baseLine.Name = "HorizonBaseLine"
	baseLine.Position = UDim2.new(0, 0, 1, -1)
	baseLine.Size = UDim2.new(1, 0, 0, 1)
	baseLine.BackgroundColor3 = Theme.Color.TubeLight
	baseLine.BackgroundTransparency = Theme.Alpha.Hairline
	baseLine.BorderSizePixel = 0
	baseLine.ZIndex = 13
	baseLine.Parent = domeClip

	for idx, pt in ipairs({
		{ x = 0.22, y = 0.26, sz = 1 },
		{ x = 0.42, y = 0.14, sz = 2 },
		{ x = 0.68, y = 0.22, sz = 1 },
		{ x = 0.80, y = 0.34, sz = 2 },
	}) do
		local star = Instance.new("Frame")
		star.Name = `SkyStar_{idx}`
		star.AnchorPoint = Vector2.new(0.5, 0.5)
		star.Position = UDim2.fromScale(pt.x, pt.y)
		star.Size = UDim2.fromOffset(pt.sz, pt.sz)
		star.BackgroundColor3 = Theme.Color.TubeLight
		star.BackgroundTransparency = 0.25
		star.BorderSizePixel = 0
		star.ZIndex = 9
		star.Parent = domeCircle
		table.insert(skyStars, star)
	end

	-- Rotating celestial dial centered at horizon midpoint
	local wheel = Instance.new("Frame")
	wheel.Name = "CelestialDialWheel"
	wheel.AnchorPoint = Vector2.new(0.5, 0.5)
	wheel.Position = UDim2.new(0.5, 0, 1, 0)
	wheel.Size = UDim2.fromOffset(108, 108)
	wheel.BackgroundTransparency = 1
	wheel.ZIndex = 10
	wheel.Parent = domeClip
	celestialWheel = wheel

	-- Subtle dawn/night dividing arc between moon and rising sun
	local divArc = Instance.new("Frame")
	divArc.Name = "DawnTerminator"
	divArc.AnchorPoint = Vector2.new(0.5, 1)
	divArc.Position = UDim2.new(0.5, 0, 0.5, 0)
	divArc.Rotation = -50
	divArc.Size = UDim2.fromOffset(1, 52)
	divArc.BackgroundColor3 = Theme.Color.TubeMuted
	divArc.BackgroundTransparency = 0.55
	divArc.BorderSizePixel = 0
	divArc.ZIndex = 10
	divArc.Parent = wheel

	-- Moon anchored at 0 deg (top center at 00.00, sets rightward by 06.00)
	local moonAnchor = Instance.new("Frame")
	moonAnchor.Name = "MoonAnchor"
	moonAnchor.AnchorPoint = Vector2.new(0.5, 0.5)
	moonAnchor.Position = UDim2.new(0.5, 0, 0.5, -31)
	moonAnchor.Size = UDim2.fromOffset(22, 22)
	moonAnchor.BackgroundTransparency = 1
	moonAnchor.ZIndex = 11
	moonAnchor.Parent = wheel

	local moonHalo = Instance.new("Frame")
	moonHalo.Name = "MoonHalo"
	moonHalo.AnchorPoint = Vector2.new(0.5, 0.5)
	moonHalo.Position = UDim2.fromScale(0.5, 0.5)
	moonHalo.Size = UDim2.fromOffset(23, 23)
	moonHalo.BackgroundColor3 = Theme.Color.TubeLight
	moonHalo.BackgroundTransparency = 0.84
	moonHalo.BorderSizePixel = 0
	moonHalo.ZIndex = 11
	moonHalo.Parent = moonAnchor
	makeCorner(moonHalo, 12)

	local moonDisc = Instance.new("Frame")
	moonDisc.Name = "MoonDisc"
	moonDisc.AnchorPoint = Vector2.new(0.5, 0.5)
	moonDisc.Position = UDim2.fromScale(0.5, 0.5)
	moonDisc.Size = UDim2.fromOffset(15, 15)
	moonDisc.BackgroundColor3 = Theme.Color.TubeLight
	moonDisc.BorderSizePixel = 0
	moonDisc.ClipsDescendants = true
	moonDisc.ZIndex = 12
	moonDisc.Parent = moonAnchor
	makeCorner(moonDisc, 8)

	local moonShadow = Instance.new("Frame")
	moonShadow.Name = "MoonShadow"
	moonShadow.Position = UDim2.fromOffset(4, 1)
	moonShadow.Size = UDim2.fromOffset(11, 11)
	moonShadow.BackgroundColor3 = Color3.fromRGB(16, 20, 30)
	moonShadow.BackgroundTransparency = 0.18
	moonShadow.BorderSizePixel = 0
	moonShadow.ZIndex = 12
	moonShadow.Parent = moonDisc
	makeCorner(moonShadow, 6)
	moonShadowDisc = moonShadow

	-- Sun anchored at -100 deg (rises up left limb at 04.00, reaches top at 06.00)
	local sunX = math.round(31 * math.sin(math.rad(-100)))
	local sunY = math.round(-31 * math.cos(math.rad(-100)))
	local sunAnchor = Instance.new("Frame")
	sunAnchor.Name = "SunAnchor"
	sunAnchor.AnchorPoint = Vector2.new(0.5, 0.5)
	sunAnchor.Position = UDim2.new(0.5, sunX, 0.5, sunY)
	sunAnchor.Rotation = -100
	sunAnchor.Size = UDim2.fromOffset(26, 26)
	sunAnchor.BackgroundTransparency = 1
	sunAnchor.ZIndex = 11
	sunAnchor.Parent = wheel

	local sHalo = Instance.new("Frame")
	sHalo.Name = "SunHalo"
	sHalo.AnchorPoint = Vector2.new(0.5, 0.5)
	sHalo.Position = UDim2.fromScale(0.5, 0.5)
	sHalo.Size = UDim2.fromOffset(24, 24)
	sHalo.BackgroundColor3 = Theme.Color.BrassLight
	sHalo.BackgroundTransparency = 1
	sHalo.BorderSizePixel = 0
	sHalo.ZIndex = 11
	sHalo.Parent = sunAnchor
	makeCorner(sHalo, 12)
	sunHaloFrame = sHalo

	local sDisc = Instance.new("Frame")
	sDisc.Name = "SunDisc"
	sDisc.AnchorPoint = Vector2.new(0.5, 0.5)
	sDisc.Position = UDim2.fromScale(0.5, 0.5)
	sDisc.Size = UDim2.fromOffset(15, 15)
	sDisc.BackgroundColor3 = Theme.Color.BrassLight
	sDisc.BackgroundTransparency = 1
	sDisc.BorderSizePixel = 0
	sDisc.ZIndex = 12
	sDisc.Parent = sunAnchor
	makeCorner(sDisc, 8)
	sunDiscFrame = sDisc

	for rayIdx = 1, 5 do
		local ang = -60 + (rayIdx - 1) * 30
		local rx = math.round(13 * math.sin(math.rad(ang)))
		local ry = math.round(-13 * math.cos(math.rad(ang)))
		local tick = Instance.new("Frame")
		tick.Name = `SunTick_{rayIdx}`
		tick.AnchorPoint = Vector2.new(0.5, 0.5)
		tick.Position = UDim2.new(0.5, rx, 0.5, ry)
		tick.Size = UDim2.fromOffset(1, 6)
		tick.Rotation = ang
		tick.BackgroundColor3 = Theme.Color.BrassLight
		tick.BackgroundTransparency = 1
		tick.BorderSizePixel = 0
		tick.ZIndex = 11
		tick.Parent = sunAnchor
		table.insert(sunRays, tick)
	end

	local readout = Instance.new("TextLabel")
	readout.Name = "TimeClockReadout"
	readout.AnchorPoint = Vector2.new(0.5, 0)
	readout.Position = UDim2.new(0.5, 0, 0, 54)
	readout.Size = UDim2.new(0, 120, 0, 30)
	readout.BackgroundTransparency = 1
	readout.Font = Theme.Font.Machine
	readout.TextSize = Theme.TextSize.Clock
	readout.TextColor3 = Theme.Color.TubeLight
	readout.TextStrokeColor3 = Theme.Color.Soot
	readout.TextStrokeTransparency = 0.6
	readout.Text = "00:00"
	readout.ZIndex = 9
	readout.Parent = hud
	timeClockReadout = readout

	-- Closing-hour pending customer badge (Team Relics moved to pinned paper note in bottom inventory HUD)
	local rBadge = Instance.new("Frame")
	rBadge.Name = "ClosingStatusBadge"
	rBadge.AnchorPoint = Vector2.new(0.5, 0)
	rBadge.Position = UDim2.new(0.5, 0, 0, 104) -- below the day label
	rBadge.AutomaticSize = Enum.AutomaticSize.X
	rBadge.Size = UDim2.fromOffset(0, 26)
	rBadge.BackgroundColor3 = Theme.Color.Soot
	rBadge.BackgroundTransparency = Theme.Alpha.HudBacking
	rBadge.BorderSizePixel = 0
	rBadge.Visible = false
	rBadge.ZIndex = 9
	rBadge.Parent = hud
	Theme.Corner(rBadge, 3)
	Theme.Stroke(rBadge, Theme.Color.TubeLight, 1, Theme.Alpha.Hairline)
	local rPad = Instance.new("UIPadding")
	rPad.PaddingLeft = UDim.new(0, 12)
	rPad.PaddingRight = UDim.new(0, 12)
	rPad.Parent = rBadge
	teamRelicsBadge = rBadge

	local rLbl = Instance.new("TextLabel")
	rLbl.Name = "ClosingStatusLabel"
	rLbl.AutomaticSize = Enum.AutomaticSize.X
	rLbl.Size = UDim2.new(0, 0, 1, 0)
	rLbl.BackgroundTransparency = 1
	rLbl.Font = Theme.Font.Printed
	rLbl.TextSize = Theme.TextSize.Body
	rLbl.TextColor3 = Theme.Color.TubeLight
	rLbl.Text = ""
	rLbl.ZIndex = 10
	rLbl.Parent = rBadge
	teamRelicsLabel = rLbl
end

local function updateCelestialTimeVisuals(nowClock: number)
	if not timeHudFrame then
		return
	end
	local inGameplay = (currentShiftPhase == "PreShift" or currentShiftPhase == "ActiveShift" or currentShiftPhase == "IntroOrTutorial") and not isHudTemporarilyHidden
	timeHudFrame.Visible = inGameplay
	-- Status card is turned off per user design (2026-11-24); it stays built so its update code keeps working
	if leftStatusBox then
		leftStatusBox.Visible = false
	end
	if not inGameplay then
		return
	end

	if currentShiftPhase == "PreShift" then
		local totalDur = math.max(1, Constants.PreShiftDurationSeconds)
		local smoothRem = math.clamp(preShiftRemaining - math.clamp(nowClock - lastPreShiftSyncClock, 0, 1.25), 0, totalDur)
		local elapsed = math.max(0, totalDur - smoothRem)
		local preProg = math.clamp(elapsed / totalDur, 0, 0.999)
		local preMinOffset = math.clamp(math.floor(elapsed * (15 / totalDur) + 0.0001), 0, 14)

		if celestialWheel then
			celestialWheel.Rotation = -4 * (1 - preProg)
		end
		if moonShadowDisc then
			moonShadowDisc.BackgroundTransparency = 0.18
		end
		if sunDiscFrame then
			sunDiscFrame.BackgroundTransparency = 1
		end
		if sunHaloFrame then
			sunHaloFrame.BackgroundTransparency = 1
		end
		for _, ray in ipairs(sunRays) do
			ray.BackgroundTransparency = 1
		end
		if timeSkyGradient then
			timeSkyGradient.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, Color3.fromRGB(12, 15, 22)),
				ColorSequenceKeypoint.new(1, Color3.fromRGB(24, 30, 42)),
			})
		end
		for idx, star in ipairs(skyStars) do
			local twinkle = 0.72 + 0.28 * math.sin(nowClock * (1.4 + idx * 0.35) + idx)
			star.BackgroundTransparency = 1 - twinkle
		end
		if timeClockReadout then
			timeClockReadout.Text = string.format("23:%02d", 45 + preMinOffset)
		end
		return
	end

	local extrapolatedProg = syncedHourProgress + math.clamp((nowClock - lastSyncClock) / Constants.RealSecondsPerHour, 0, 0.99)
	local totalHours = math.clamp(syncedHour + math.clamp(extrapolatedProg, 0, 0.999), 0, ClosingPolicy.CapMinutes / 60)
	local shiftProg = math.clamp(totalHours / 6, 0, 1)

	-- Rotate horizon dial clockwise: 0 deg at 00.00 -> 66.7 deg at 04.00 -> 100 deg at 06.00
	if celestialWheel then
		celestialWheel.Rotation = shiftProg * 100
	end

	-- Moon crescent shadow softly fades out as sun fades in (from 03.00 -> 06.00)
	local dawnAlpha = math.clamp((totalHours - 2.8) / 3.2, 0, 1)
	if moonShadowDisc then
		moonShadowDisc.BackgroundTransparency = 0.18 + dawnAlpha * 0.45
	end
	if sunDiscFrame then
		sunDiscFrame.BackgroundTransparency = 1 - math.clamp((totalHours - 2.4) / 1.4, 0, 0.96)
	end
	if sunHaloFrame then
		sunHaloFrame.BackgroundTransparency = 1 - dawnAlpha * 0.22
	end
	for _, ray in ipairs(sunRays) do
		ray.BackgroundTransparency = 1 - dawnAlpha * 0.68
	end

	-- Muted non-cartoon realistic sky palette: charcoal night -> cold slate -> muted ochre dawn
	if timeSkyGradient then
		local topCol: Color3
		local botCol: Color3
		if shiftProg < 0.55 then
			local k = shiftProg / 0.55
			topCol = Color3.fromRGB(12, 15, 22):Lerp(Color3.fromRGB(22, 27, 40), k)
			botCol = Color3.fromRGB(24, 30, 42):Lerp(Color3.fromRGB(38, 44, 62), k)
		else
			local k = (shiftProg - 0.55) / 0.45
			topCol = Color3.fromRGB(22, 27, 40):Lerp(Color3.fromRGB(54, 64, 84), k)
			botCol = Color3.fromRGB(38, 44, 62):Lerp(Color3.fromRGB(138, 110, 86), k)
		end
		timeSkyGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, topCol),
			ColorSequenceKeypoint.new(1, botCol),
		})
	end

	local starVisAlpha = math.clamp(1 - (totalHours - 2.8) / 1.8, 0, 1)
	for idx, star in ipairs(skyStars) do
		local twinkle = 0.72 + 0.28 * math.sin(nowClock * (1.4 + idx * 0.35) + idx)
		star.BackgroundTransparency = 1 - starVisAlpha * twinkle
	end

	if timeClockReadout then
		timeClockReadout.Text = ClosingPolicy.FormatClock(totalHours, 0)
	end
end

-- Anatomical lub-dub cardiac wave: sharp systole -> dicrotic secondary notch -> diastolic tail
local function computeCardiacPulse(phase01: number): number
	local p = phase01 % 1
	local lub = math.exp(-((p - 0.14) / 0.055) ^ 2)
	local dub = 0.58 * math.exp(-((p - 0.30) / 0.068) ^ 2)
	local base = 0.12 * math.max(0, 1 - p * 1.15)
	return math.clamp(lub + dub + base, 0, 1)
end

local function buildBloodVeinOverlay(gui: ScreenGui)
	local overlay = Instance.new("Frame")
	overlay.Name = "StrikeBloodVeinOverlay"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundTransparency = 1
	overlay.ZIndex = 1
	overlay.Visible = false
	overlay.Active = false
	overlay.Parent = gui
	bloodVeinOverlay = overlay

	local function makeEdgeLayer(name: string, imageId: string, zOrder: number): ImageLabel
		local img = Instance.new("ImageLabel")
		img.Name = name
		img.AnchorPoint = Vector2.new(0.5, 0.5)
		img.Position = UDim2.fromScale(0.5, 0.5)
		img.Size = UDim2.fromScale(1, 1)
		img.BackgroundTransparency = 1
		img.Image = imageId
		img.ImageTransparency = 1
		img.ScaleType = Enum.ScaleType.Stretch
		img.Active = false
		img.ZIndex = zOrder
		img.Parent = overlay
		return img
	end

	veinTunnelImg = makeEdgeLayer("TunnelVignette", Theme.Asset.IsleTunnelVignette, 1)
	veinTrunksImg = makeEdgeLayer("VeinTrunks", Theme.Asset.IsleVeinsTrunks, 2)
	local midImg = makeEdgeLayer("VeinMid", Theme.Asset.IsleVeinsMid, 3)
	midImg.Visible = false
	veinMidImg = midImg
	local capImg = makeEdgeLayer("VeinCapillaries", Theme.Asset.IsleVeinsCapillaries, 4)
	capImg.Visible = false
	veinCapillariesImg = capImg
	local splatter = makeEdgeLayer("BloodSplatter", Theme.Asset.IsleBloodSplatter, 5)
	splatter.Visible = false
	veinSplatterImg = splatter
end

local function updateBloodVeinVisuals(pTrunk: number?, pCap: number?)
	if not bloodVeinOverlay then
		return
	end
	if bloodStrikeLevel <= 0 then
		bloodVeinOverlay.Visible = false
		if veinTunnelImg then
			veinTunnelImg.ImageTransparency = 1
		end
		if veinTrunksImg then
			veinTrunksImg.ImageTransparency = 1
		end
		if veinMidImg then
			veinMidImg.ImageTransparency = 1
			veinMidImg.Visible = false
		end
		if veinCapillariesImg then
			veinCapillariesImg.ImageTransparency = 1
			veinCapillariesImg.Visible = false
		end
		if veinSplatterImg then
			veinSplatterImg.ImageTransparency = 1
			veinSplatterImg.Visible = false
		end
		return
	end
	bloodVeinOverlay.Visible = true

	local pulseT = pTrunk or 0.5
	local pulseC = pCap or pulseT
	local pulseM = if pTrunk and pCap then (pTrunk * 0.55 + pCap * 0.45) else pulseT
	local heat = if hemorrhageDuration > 0 then math.clamp(hemorrhageTimer / hemorrhageDuration, 0, 1) ^ 1.35 else 0

	local freshTint = Color3.fromRGB(255, 225, 225)
	local clottedVeinTint = if bloodStrikeLevel >= 2 then Color3.fromRGB(178, 62, 68) else Color3.fromRGB(148, 52, 58)
	local clottedTunnelTint = if bloodStrikeLevel >= 2 then Color3.fromRGB(190, 96, 102) else Color3.fromRGB(165, 92, 98)

	local veinColor = clottedVeinTint:Lerp(freshTint, heat)
	local tunnelColor = clottedTunnelTint:Lerp(Color3.fromRGB(255, 228, 228), heat)

	local tunnelTrans: number
	local trunkTrans: number
	local midTrans: number
	local capTrans: number
	local vigScale = 1
	local trunkAmp = 0.026
	local splatScale = 1
	local splatPeakTrans = 0.01

	if bloodStrikeLevel == 1 then
		-- Strike 1 ("ติดขอบๆจอ"): keep vignette, trunks & light splatter hugged strictly to the extreme screen border
		vigScale = 1.26 + 0.08 * (1 - heat)
		trunkAmp = 0.016
		tunnelTrans = 0.58 - 0.24 * heat - pulseT * (0.04 + 0.04 * heat)
		trunkTrans = 0.34 - 0.24 * heat - pulseT * (0.07 + 0.04 * heat)
		midTrans = 1
		capTrans = 1
		splatScale = 1.22
		splatPeakTrans = if isBreachHemorrhage then 0.10 else 0.20
	elseif bloodStrikeLevel == 2 then
		-- Strike 2 (between 1 & 3): rim + mid-edge arterial band reaching 12-18% inward, deep capillaries still sealed
		vigScale = 1.13 + 0.05 * (1 - heat)
		trunkAmp = 0.022
		tunnelTrans = 0.34 - 0.18 * heat - pulseT * (0.04 + 0.04 * heat)
		trunkTrans = 0.22 - 0.16 * heat - pulseT * (0.06 + 0.03 * heat)
		midTrans = 0.28 - 0.22 * heat - pulseM * (0.07 + 0.04 * heat)
		capTrans = 1
		splatScale = 1.11
		splatPeakTrans = if isBreachHemorrhage then 0.04 else 0.08
	else
		-- Strike 3+: full-depth critical closure during final encounter
		tunnelTrans = 0.05 - pulseT * 0.03
		trunkTrans = 0.02
		midTrans = 0.03
		capTrans = 0.04 - pulseC * 0.03
	end

	-- Systole pulls outer vessels slightly taut toward the center edge while keeping full >= 1.0 coverage (no seams)
	local trunkExpand = trunkAmp * (1 - pulseT)
	local midExpand = 0.026 * (1 - pulseM)
	local capExpand = 0.034 * (1 - pulseC)

	if veinTunnelImg then
		veinTunnelImg.Size = UDim2.fromScale(vigScale, vigScale)
		veinTunnelImg.ImageColor3 = tunnelColor
		veinTunnelImg.ImageTransparency = math.clamp(tunnelTrans, 0, 1)
	end
	if veinTrunksImg then
		veinTrunksImg.ImageColor3 = veinColor
		veinTrunksImg.ImageTransparency = math.clamp(trunkTrans, 0, 1)
		veinTrunksImg.Size = UDim2.fromScale(1 + trunkExpand, 1 + trunkExpand)
	end
	if veinMidImg then
		if bloodStrikeLevel < 2 then
			veinMidImg.ImageTransparency = 1
			veinMidImg.Visible = false
		else
			veinMidImg.Visible = true
			veinMidImg.ImageColor3 = veinColor
			veinMidImg.ImageTransparency = math.clamp(midTrans, 0, 1)
			veinMidImg.Size = UDim2.fromScale(1 + midExpand, 1 + midExpand)
		end
	end
	if veinCapillariesImg then
		if bloodStrikeLevel < 3 then
			veinCapillariesImg.ImageTransparency = 1
			veinCapillariesImg.Visible = false
		else
			veinCapillariesImg.Visible = true
			veinCapillariesImg.ImageColor3 = veinColor
			veinCapillariesImg.ImageTransparency = math.clamp(capTrans, 0, 1)
			veinCapillariesImg.Size = UDim2.fromScale(1 + capExpand, 1 + capExpand)
		end
	end
	if veinSplatterImg then
		if splatterTimer > 0 then
			local sFrac = math.clamp(splatterTimer / math.max(0.01, splatterDuration), 0, 1) ^ 0.85
			local sTrans = 1 - (1 - splatPeakTrans) * sFrac
			veinSplatterImg.Size = UDim2.fromScale(splatScale, splatScale)
			veinSplatterImg.ImageTransparency = math.clamp(sTrans, 0, 1)
			veinSplatterImg.ImageColor3 = Color3.fromRGB(255, 226, 226):Lerp(Color3.fromRGB(158, 46, 52), 1 - sFrac)
			veinSplatterImg.Visible = veinSplatterImg.ImageTransparency < 0.985
		else
			veinSplatterImg.ImageTransparency = 1
			veinSplatterImg.Visible = false
		end
	end
end

local function ensureBloodBuildAnchor() end

local function setQuickPingOpen(open: boolean)
	isQuickPingOpen = open
	if quickPingFrame then
		quickPingFrame.Visible = open
	end
end

local function emitManualState(open: boolean)
	if manualStateEvent then
		manualStateEvent:FireServer({ Open = open })
		return
	end
	task.spawn(function()
		local ok, ev = pcall(function()
			return Remotes.GetEvent("Shift", "ManualState")
		end)
		if ok and ev then
			manualStateEvent = ev
			ev:FireServer({ Open = open })
		end
	end)
end

local function setRulebookOpen(open: boolean, immediate: boolean?)
	if isRulebookOpen == open then
		return
	end
	isRulebookOpen = open
	if open then
		setQuickPingOpen(false)
		if todoPaperController and todoPaperController.CloseTodoPaper then
			todoPaperController:CloseTodoPaper()
		end
	end
	emitManualState(isRulebookOpen)
	if binder then
		if open then
			binder.Host.Visible = true
			binder:Reset(false)
			binder:Turn(0, 1, function() reader:Visible(true) end)
		else
			reader:Visible(false)
			binder:Reset(false)
			binder.Host.Visible = false
		end
	end
	if not immediate and atmosphereController then
		atmosphereController:PlaySfx("SfxPageFlip")
	end
	if not isRulebookOpen then
		for _, cb in ipairs(table.clone(rulebookClosedCallbacks)) do
			task.spawn(cb)
		end
	end
end

local function buildQuickPingWheel(gui: ScreenGui)
	table.clear(quickPingOptionLabels)

	local qp = Instance.new("Frame")
	qp.Name = "QuickPingWheel"
	qp.AnchorPoint = Vector2.new(0.5, 0.5)
	qp.Position = UDim2.fromScale(0.5, 0.5)
	qp.Size = UDim2.fromOffset(320, 344)
	qp.Rotation = -0.6
	qp.BackgroundColor3 = Theme.Color.DutyPaper
	qp.BackgroundTransparency = Theme.Alpha.Paper
	qp.BorderSizePixel = 0
	qp.Visible = false
	qp.ZIndex = 20
	qp.Parent = gui
	ViewportFit.FitPanel(qp, 320, 380)
	makeCorner(qp, 3)
	Theme.SketchBorder(qp, Theme.Color.Ballpoint, 0.16, 23, 2)
	Theme.SketchCrosshatch(qp, "BottomRight", Theme.Color.PencilDust, 0.74, 21)
	quickPingFrame = qp

	-- Invisible Modal trigger button to unlock cursor cleanly during LockFirstPerson
	local unlockBtn = Instance.new("TextButton")
	unlockBtn.Name = "QuickPingCursorModal"
	unlockBtn.Size = UDim2.fromOffset(1, 1)
	unlockBtn.BackgroundTransparency = 1
	unlockBtn.Text = ""
	unlockBtn.Modal = true
	unlockBtn.Parent = qp

	local tape = Instance.new("Frame")
	tape.Name = "MaskingTape"
	tape.AnchorPoint = Vector2.new(0.5, 0.5)
	tape.Position = UDim2.new(0.5, 0, 0, 0)
	tape.Size = UDim2.fromOffset(88, 18)
	tape.Rotation = -2
	tape.BackgroundColor3 = Theme.Color.Tape
	tape.BackgroundTransparency = Theme.Alpha.Tape
	tape.BorderSizePixel = 0
	tape.ZIndex = 23
	tape.Parent = qp

	local topPin = Instance.new("Frame")
	topPin.Name = "TopPin"
	topPin.AnchorPoint = Vector2.new(0.5, 0.5)
	topPin.Position = UDim2.new(0.5, 0, 0, 2)
	topPin.Size = UDim2.fromOffset(8, 8)
	topPin.BackgroundColor3 = Theme.Color.DriedBlood
	topPin.BorderSizePixel = 0
	topPin.ZIndex = 24
	topPin.Parent = qp
	Theme.Round(topPin)
	Theme.Stroke(topPin, Theme.Color.Ballpoint, 1, 0.2)

	local headerLbl = Instance.new("TextLabel")
	headerLbl.Name = "Header"
	headerLbl.Position = UDim2.new(0, 16, 0, 12)
	headerLbl.Size = UDim2.new(1, -68, 0, 32)
	headerLbl.BackgroundTransparency = 1
	headerLbl.FontFace = Theme.FontFace.HandBold
	headerLbl.TextSize = Theme.TextSize.Heading
	headerLbl.TextColor3 = Theme.Color.DriedBlood
	headerLbl.TextXAlignment = Enum.TextXAlignment.Left
	headerLbl.TextTruncate = Enum.TextTruncate.AtEnd
	headerLbl.Text = if i18n.HasKey("input.quick_ping") then i18n.Translate("input.quick_ping") else "Quick Ping"
	headerLbl.ZIndex = 22
	headerLbl.Parent = qp
	quickPingHeaderLbl = headerLbl

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseQuickPingBtn"
	closeBtn.AnchorPoint = Vector2.new(1, 0)
	closeBtn.Position = UDim2.new(1, -8, 0, 6)
	closeBtn.Size = UDim2.fromOffset(Theme.MinTouchTarget, Theme.MinTouchTarget)
	closeBtn.BackgroundTransparency = 1
	closeBtn.BorderSizePixel = 0
	closeBtn.AutoButtonColor = false
	closeBtn.FontFace = Theme.FontFace.HandBold
	closeBtn.TextSize = Theme.TextSize.Heading
	closeBtn.TextColor3 = Theme.Color.DriedBlood
	closeBtn.Text = "X"
	closeBtn.ZIndex = 23
	closeBtn.Parent = qp
	closeBtn.MouseEnter:Connect(function()
		closeBtn.TextColor3 = Theme.Color.BloodBright
	end)
	closeBtn.MouseLeave:Connect(function()
		closeBtn.TextColor3 = Theme.Color.DriedBlood
	end)
	closeBtn.Activated:Connect(function()
		setQuickPingOpen(false)
	end)

	Theme.SketchRule(qp, UDim2.new(0, 12, 0, 48), UDim2.new(1, -24, 0, 4), Theme.Color.Ballpoint, 0.35, 22, "HeaderRule")

	local pingSpecs: { { Key: string, PinColor: Color3 } } = {
		{ Key = "ping.ghost_counter", PinColor = Theme.Color.DriedBlood },
		{ Key = "ping.freezer_alert", PinColor = Theme.Color.SignAmber },
		{ Key = "ping.backdoor_danger", PinColor = Theme.Color.DriedBlood },
		{ Key = "ping.breaker_help", PinColor = Theme.Color.SignAmber },
		{ Key = "ping.rule_violation", PinColor = Theme.Color.DriedBlood },
	}

	for idx, spec in ipairs(pingSpecs) do
		local yPos = 60 + (idx - 1) * 54
		local stripBtn = Instance.new("TextButton")
		stripBtn.Name = `PingOption_{idx}`
		stripBtn.Position = UDim2.fromOffset(14, yPos)
		stripBtn.Size = UDim2.new(1, -28, 0, 46)
		stripBtn.BackgroundColor3 = Theme.Color.StripPaper
		stripBtn.BackgroundTransparency = 0
		stripBtn.BorderSizePixel = 0
		stripBtn.AutoButtonColor = false
		stripBtn.Text = ""
		stripBtn.ZIndex = 22
		stripBtn.Parent = qp
		Theme.Corner(stripBtn, 3)
		Theme.SketchBorder(stripBtn, Theme.Color.Ballpoint, 0.32, 23, 0)

		local pin = Instance.new("Frame")
		pin.Name = "PinDot"
		pin.AnchorPoint = Vector2.new(0.5, 0.5)
		pin.Position = UDim2.new(0, 14, 0.5, 0)
		pin.Size = UDim2.fromOffset(8, 8)
		pin.BackgroundColor3 = spec.PinColor
		pin.BorderSizePixel = 0
		pin.ZIndex = 23
		pin.Parent = stripBtn
		Theme.Round(pin)
		Theme.Stroke(pin, Theme.Color.Ballpoint, 1, 0.2)

		local lbl = Instance.new("TextLabel")
		lbl.Name = "OptionText"
		lbl.Position = UDim2.fromOffset(26, 0)
		lbl.Size = UDim2.new(1, -34, 1, 0)
		lbl.BackgroundTransparency = 1
		lbl.Font = Theme.Font.Hand
		lbl.TextSize = Theme.TextSize.Label
		lbl.TextColor3 = Theme.Color.Ballpoint
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.TextTruncate = Enum.TextTruncate.AtEnd
		lbl.Text = i18n.Translate(spec.Key)
		lbl.ZIndex = 23
		lbl.Parent = stripBtn
		table.insert(quickPingOptionLabels, { Key = spec.Key, Label = lbl })

		stripBtn.MouseEnter:Connect(function()
			stripBtn.BackgroundColor3 = Theme.Color.Cream
		end)
		stripBtn.MouseLeave:Connect(function()
			stripBtn.BackgroundColor3 = Theme.Color.StripPaper
		end)
		stripBtn.Activated:Connect(function()
			setQuickPingOpen(false)
			RulebookUIController:SendQuickPing(spec.Key)
		end)
	end
end

local function buildUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartHUD")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartHUD"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.Parent = pg
	screenGui = gui

	clearAllActiveEvents()
	buildBloodVeinOverlay(gui)
	buildCelestialTimeHud(gui)
	if timeHudFrame then
		DayLabel.Build(timeHudFrame, atmosphereController, function(slipBottom: number)
			local room = math.max(0, slipBottom - CLOCK_HUD_HEIGHT)
			if room ~= dayLabelRoom then
				dayLabelRoom = room
				layoutAlertStack(true)
			end
		end)
	end
	buildEventStatusDock(gui)
	buildQuickPingWheel(gui)

	-- Status card: translucent soot so the store shows through, with a dried-blood spine on the left
	local statusBox = Instance.new("Frame")
	statusBox.Name = "LeftStatusBox"
	statusBox.AnchorPoint = Vector2.new(0, 0.5)
	statusBox.Position = UDim2.new(0, 16, 0.5, 0)
	statusBox.Size = UDim2.new(0, STATUS_CARD_WIDTH, 0, STATUS_CARD_HEIGHT)
	statusBox.BackgroundColor3 = Theme.Color.Soot
	statusBox.BackgroundTransparency = Theme.Alpha.HudBacking
	statusBox.BorderSizePixel = 0
	statusBox.ZIndex = 2
	statusBox.Visible = false -- shown by updateCelestialTimeVisuals during gameplay
	statusBox.Parent = gui
	leftStatusBox = statusBox
	-- Shrinks on short (phone landscape) screens: about 0.62 at 390 px tall, full size from ~614 px
	ViewportFit.FitPanel(statusBox, STATUS_CARD_WIDTH, 590)

	local spine = Instance.new("Frame")
	spine.Name = "BloodSpine"
	spine.Size = UDim2.new(0, 3, 1, 0)
	spine.BackgroundColor3 = Theme.Color.DriedBlood
	spine.BorderSizePixel = 0
	spine.ZIndex = 3
	spine.Parent = statusBox

	-- A single faint dried-blood smudge
	BloodStainDecor.AddCornerSmudge(statusBox, "TopRight", 0.6, 3, 0.72)

	-- Header: shift clock readout (machine digits)
	local clockLbl = Instance.new("TextLabel")
	clockLbl.Name = "ClockStat"
	clockLbl.Position = UDim2.new(0, 16, 0, 10)
	clockLbl.Size = UDim2.new(0, 120, 0, 28)
	clockLbl.BackgroundTransparency = 1
	clockLbl.Font = Theme.Font.Machine
	clockLbl.TextSize = Theme.TextSize.Heading
	clockLbl.TextXAlignment = Enum.TextXAlignment.Left
	clockLbl.TextColor3 = Theme.Color.TubeLight
	clockLbl.Text = "00:00"
	clockLbl.ZIndex = 5
	clockLbl.Parent = statusBox
	clockLabel = clockLbl

	-- Strikes: three punched holes followed by the printed count
	table.clear(strikeHoles)
	table.clear(strikeHoleStrokes)
	for holeIdx = 1, Constants.MaxStrikes do
		local hole = Instance.new("Frame")
		hole.Name = `StrikeHole_{holeIdx}`
		hole.Position = UDim2.fromOffset(16 + (holeIdx - 1) * (STRIKE_HOLE_SIZE + STRIKE_HOLE_GAP), 48)
		hole.Size = UDim2.fromOffset(STRIKE_HOLE_SIZE, STRIKE_HOLE_SIZE)
		hole.BackgroundColor3 = Theme.Color.DriedBlood
		hole.BackgroundTransparency = 1
		hole.BorderSizePixel = 0
		hole.ZIndex = 5
		hole.Parent = statusBox
		Theme.Round(hole)
		table.insert(strikeHoles, hole)
		table.insert(strikeHoleStrokes, Theme.Stroke(hole, Theme.Color.TubeLight, 1, Theme.Alpha.Hairline))
	end

	local strikeLabelX = 16 + Constants.MaxStrikes * (STRIKE_HOLE_SIZE + STRIKE_HOLE_GAP) + 2
	local strikeLbl = Instance.new("TextLabel")
	strikeLbl.Name = "StrikeStat"
	strikeLbl.Position = UDim2.new(0, strikeLabelX, 0, 44)
	strikeLbl.Size = UDim2.new(1, -(strikeLabelX + 14), 0, 22)
	strikeLbl.BackgroundTransparency = 1
	strikeLbl.Font = Theme.Font.Printed
	strikeLbl.TextSize = Theme.TextSize.Body
	strikeLbl.TextXAlignment = Enum.TextXAlignment.Left
	strikeLbl.TextTruncate = Enum.TextTruncate.AtEnd
	strikeLbl.TextColor3 = Theme.Color.TubeMuted
	strikeLbl.Text = i18n.Translate("ui.strike_count", { strikes = 0, max = Constants.MaxStrikes })
	strikeLbl.ZIndex = 5
	strikeLbl.Parent = statusBox
	strikeLabel = strikeLbl
	updateStrikeHoles(0, Constants.MaxStrikes)

	-- Rows: printed labels on the left, machine readouts on the right
	local function makeTelemetryRow(rowName: string, labelText: string, initVal: string, yPos: number): TextLabel
		local keyLbl = Instance.new("TextLabel")
		keyLbl.Name = `{rowName}Key`
		keyLbl.Position = UDim2.new(0, 16, 0, yPos)
		keyLbl.Size = UDim2.new(1, -116, 0, 24)
		keyLbl.BackgroundTransparency = 1
		keyLbl.Font = Theme.Font.Printed
		keyLbl.TextSize = Theme.TextSize.Body
		keyLbl.TextXAlignment = Enum.TextXAlignment.Left
		keyLbl.TextTruncate = Enum.TextTruncate.AtEnd
		keyLbl.TextColor3 = Theme.Color.TubeMuted
		keyLbl.Text = labelText
		keyLbl.ZIndex = 5
		keyLbl.Parent = statusBox

		local valLbl = Instance.new("TextLabel")
		valLbl.Name = rowName
		valLbl.Position = UDim2.new(1, -98, 0, yPos)
		valLbl.Size = UDim2.new(0, 84, 0, 24)
		valLbl.BackgroundTransparency = 1
		valLbl.Font = Theme.Font.Machine
		valLbl.TextSize = Theme.TextSize.Body
		valLbl.TextXAlignment = Enum.TextXAlignment.Right
		valLbl.TextTruncate = Enum.TextTruncate.AtEnd
		valLbl.TextColor3 = Theme.Color.TubeLight
		valLbl.Text = initVal
		valLbl.ZIndex = 5
		valLbl.Parent = statusBox

		return valLbl
	end

	cleanValueLabel = makeTelemetryRow("CleanStat", i18n.Translate("hud.label_clean"), "100%", 76)
	shelfValueLabel = makeTelemetryRow("ShelfStat", i18n.Translate("hud.label_stock"), "100%", 104)
	counterValueLabel = makeTelemetryRow("CounterStat", i18n.Translate("hud.label_counter"), "0/180s", 132)
	glassesValueLabel = makeTelemetryRow("GlassesStat", i18n.Translate("hud.label_glasses"), "0.0/12s", 160)

	-- Glasses wear meter: a thin tube-light bar on a faint track
	local barBg = Instance.new("Frame")
	barBg.Name = "GlassesBarBg"
	barBg.Position = UDim2.new(0, 16, 0, 188)
	barBg.Size = UDim2.new(1, -30, 0, 3)
	barBg.BackgroundColor3 = Theme.Color.TubeLight
	barBg.BackgroundTransparency = 0.85
	barBg.BorderSizePixel = 0
	barBg.ZIndex = 5
	barBg.Parent = statusBox

	local barFill = Instance.new("Frame")
	barFill.Name = "GlassesBarFill"
	barFill.Size = UDim2.new(0, 0, 1, 0)
	barFill.BackgroundColor3 = Theme.Color.TubeLight
	barFill.BorderSizePixel = 0
	barFill.ZIndex = 6
	barFill.Parent = barBg
	glassesBarFill = barFill

	local carryLabelText = i18n.Translate("hud.label_carry")
	carryValueLabel = makeTelemetryRow("CarryStat", carryLabelText, "-", 198)

	-- Quiet key legend tucked under the status card
	local legend = Instance.new("TextLabel")
	legend.Name = "CompactKeyLegend"
	legend.AnchorPoint = Vector2.new(0, 0)
	legend.Position = UDim2.new(0, 16, 0.5, STATUS_CARD_HEIGHT / 2 + 8)
	legend.Size = UDim2.new(0, STATUS_CARD_WIDTH, 0, 62)
	legend.BackgroundTransparency = 1
	legend.Font = Theme.Font.Printed
	legend.TextSize = Theme.TextSize.Body
	legend.TextXAlignment = Enum.TextXAlignment.Left
	legend.TextYAlignment = Enum.TextYAlignment.Top
	legend.TextColor3 = Theme.Color.TubeMuted
	legend.TextStrokeColor3 = Theme.Color.Soot
	legend.TextStrokeTransparency = 0.7
	legend.Text = `[R] {i18n.Translate("touch.manual")}   [T] {i18n.Translate("touch.notes")}\n[E] {i18n.Translate("touch.use")}   [F] {i18n.Translate("touch.light")}   [V] {i18n.Translate("touch.glasses")}\n[Alt] {i18n.Translate("input.free_mouse")}`
	legend.ZIndex = 3
	legend.Visible = false
	legend.Parent = gui
	compactKeyLegend = legend

	-- Hazard: a paper-strip notice with dried-blood ink, left ribbon, and pin
	local hazard = buildAlertSlip(
		gui,
		"HazardSlip",
		"HazardBanner",
		Theme.Color.DutyPaper,
		Theme.Color.DriedBlood,
		Theme.Color.DriedBlood,
		0.1,
		Theme.Color.DriedBlood,
		Theme.Color.DriedBlood,
		false
	)
	hazardSlip = hazard
	hazardLabel = hazard.Label

	-- Toast: a paper-strip slip that prints out under the clock
	local toast = buildAlertSlip(
		gui,
		"ToastSlip",
		"ToastAlert",
		Theme.Color.StripPaper,
		Theme.Color.Ballpoint,
		Theme.Color.DriedBlood,
		0,
		Theme.Color.SignAmber,
		Theme.Color.Ballpoint,
		true
	)
	toastSlip = toast
	toastLabel = toast.Label
	layoutAlertStack()

	-- The clock, alerts and quick pings remain independent of the manual.
	binder = ManualBinder.new(gui, "RulebookModal", false)
	binder.Host.Visible = false
	local unlock = Instance.new("TextButton")
	unlock.Name = "CursorUnlockModal"
	unlock.Size = UDim2.fromOffset(1, 1)
	unlock.BackgroundTransparency = 1
	unlock.Text = ""
	unlock.Modal = true
	unlock.Parent = binder.Host
	reader = ManualReader.new(binder, nil, {
		Profile = function() return latestProfile end,
		Difficulty = function() return currentDifficulty end,
		Close = function() setRulebookOpen(false) end,
		Sound = function()
			if atmosphereController then atmosphereController:PlaySfx("SfxPageFlip") end
		end,
	})
end

function RulebookUIController:ShowToast(text: string, isDanger: boolean?)
	local slip = toastSlip
	if not toastLabel or not slip then
		return
	end
	toastToken += 1
	local myToken = toastToken
	local accent = if isDanger then Theme.Color.DriedBlood else Theme.Color.SignAmber
	slip.AccentBar.BackgroundColor3 = accent
	slip.PinDot.BackgroundColor3 = accent
	-- Danger slips print their prefix (e.g. "Warning 1/3:") in dried blood, or the whole line if it has none
	local colon = if isDanger then string.find(text, ":", 1, true) else nil
	if isDanger and colon and colon < #text then
		toastLabel.TextColor3 = Theme.Color.Ballpoint
		toastLabel.Text = `<font color="{DRIED_BLOOD_HEX}">{escapeRichText(string.sub(text, 1, colon))}</font>{escapeRichText(string.sub(text, colon + 1))}`
	else
		toastLabel.TextColor3 = if isDanger then Theme.Color.DriedBlood else Theme.Color.Ballpoint
		toastLabel.Text = escapeRichText(text)
	end
	layoutAlertSlip(slip, text)
	layoutAlertStack()
	printOutSlip(slip)
	task.delay(4.5, function()
		if toastToken == myToken then
			slip.Holder.Visible = false
		end
	end)
end

function RulebookUIController:PopulateRulebookCards()
	if reader and reader.Active then reader:Refresh() end
end

function RulebookUIController:Init(registry: ServiceRegistry)
	atmosphereController = registry.AtmosphereAudioController
	todoPaperController = registry.TodoPaperUIController
end

function RulebookUIController:Start()
	buildUi()
	self:PopulateRulebookCards()
	manualStateEvent = Remotes.GetEvent("Shift", "ManualState")
	-- the Index reads the profile (endings reached); both sections follow the language
	Remotes.GetEvent("Shared", "ProfileSync").OnClientEvent:Connect(function(prof: { [string]: any })
		if type(prof) == "table" then
			latestProfile = prof
			if reader.Active and reader.Section == "Index" then reader:Refresh() end
		end
	end)
	Remotes.GetEvent("Shift", "IndexUpdate").OnClientEvent:Connect(function()
		if not (isRulebookOpen and reader.Section == "Index") then
			reader.NewEntry = true
			if reader.Dot and reader.Dot.Parent then reader.Dot.Visible = true end
		end
	end)
	i18n.OnLocaleChanged(function()
		self:PopulateRulebookCards()
		DayLabel.RefreshText()
		if quickPingHeaderLbl then
			quickPingHeaderLbl.Text = if i18n.HasKey("input.quick_ping") then i18n.Translate("input.quick_ping") else "Quick Ping"
		end
		for _, entry in ipairs(quickPingOptionLabels) do
			entry.Label.Text = i18n.Translate(entry.Key)
		end
	end)
	syncLocalRulesPickupVisibility()
	CollectionService:GetInstanceAddedSignal(Constants.Tags.RulesPickup):Connect(syncLocalRulesPickupVisibility)

	Remotes.GetEvent("Shift", "DocUnlockSync").OnClientEvent:Connect(function(data: { [string]: any })
		if type(data) ~= "table" then
			return
		end
		rulesUnlocked = data.RulesUnlocked == true
		if not rulesUnlocked and isRulebookOpen then
			setRulebookOpen(false, true)
		end
		syncLocalRulesPickupVisibility()
	end)

	-- Tracked separately from currentShiftPhase, which HudSync also writes.
	local lastStatePhase: string? = nil
	local currentShiftMode = "shift"
	-- docs/21: a new Endless night shows the day slip again
	workspace:GetAttributeChangedSignal("ShiftNight"):Connect(function()
		if currentShiftPhase == "ActiveShift" and currentShiftMode ~= "tutorial" then
			DayLabel.Show(tonumber(workspace:GetAttribute("ShiftNight")) or 1, true)
		end
	end)
	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		-- Hourly clock re-broadcasts repeat the same phase; only reset strike visuals on a real transition.
		local phaseChanged = state.Phase ~= nil and tostring(state.Phase) ~= lastStatePhase
		if type(state.Mode) == "string" then
			currentShiftMode = state.Mode
		end
		if state.Phase then
			lastStatePhase = tostring(state.Phase)
			currentShiftPhase = tostring(state.Phase)
		end
		if type(state.Hour) == "number" then
			syncedHour = state.Hour
			syncedHourProgress = tonumber(state.HourProgress) or 0
			lastSyncClock = os.clock()
		end
		if type(state.PreShiftRemaining) == "number" then
			preShiftRemaining = state.PreShiftRemaining
			lastPreShiftSyncClock = os.clock()
		end
		if state.Difficulty ~= currentDifficulty and (state.Difficulty == "Normal" or state.Difficulty == "Nightmare" or state.Difficulty == "Endless") then
			currentDifficulty = state.Difficulty
			self:PopulateRulebookCards()
		end
		if phaseChanged then
			if state.Phase == "TitleMenu" or state.Phase == "IntroOrTutorial" or state.Phase == "WaitingForPlayers" or state.Phase == "PreShift" or state.Phase == "ShiftEnded" then
				bloodStrikeLevel = 0
				cardiacCycle = 0
				hemorrhageTimer = 0
				splatterTimer = 0
				isBreachHemorrhage = false
				lastBreachClock = 0
				updateBloodVeinVisuals(0, 0)
			end
			if state.Phase == "TitleMenu" or state.Phase == "IntroOrTutorial" or state.Phase == "PreShift" or state.Phase == "ActiveShift" then
				clearAllActiveEvents()
			end
			if state.Phase == "TitleMenu" or state.Phase == "ShiftEnded" then
				setQuickPingOpen(false)
			end
			if state.Phase == "TitleMenu" then
				reader.Section = "Rules"
				reader.At = { Rules = 1, Index = 1, Settings = 1 }
				rulesUnlocked = false
				syncLocalRulesPickupVisibility()
				if isRulebookOpen then
					setRulebookOpen(false, true)
				end
			elseif state.Phase == "ShiftEnded" and isRulebookOpen then
				setRulebookOpen(false, true)
			end
			-- docs/21: the day slip at 00:00, then the small day label for the rest of the shift
			if state.Phase == "ActiveShift" and currentShiftMode ~= "tutorial" then
				DayLabel.Show(tonumber(workspace:GetAttribute("ShiftNight")) or 1, true)
			else
				DayLabel.Hide()
			end
		end
		if currentShiftPhase == "PreShift" and preShiftRemaining > 0 then
			startOrUpdateEvent("PreShiftFreeTime", preShiftRemaining)
		elseif phaseChanged then
			endEvent("PreShiftFreeTime")
		end
		local nowClock = os.clock()
		updateCelestialTimeVisuals(nowClock)
		updateEventStatusVisuals(nowClock)
	end)

	Remotes.GetEvent("Shift", "StrikeUpdated").OnClientEvent:Connect(function(snap: { [string]: any })
		if snap.UserId == localPlayer.UserId then
			if snap.IsAlive == false and isRulebookOpen then
				setRulebookOpen(false, true)
			end
			if snap.IsCctvSpectator == true then
				bloodStrikeLevel = 0
				hemorrhageTimer = 0
				splatterTimer = 0
				isBreachHemorrhage = false
				updateBloodVeinVisuals(0, 0)
				return
			end
			local prevStrikes = bloodStrikeLevel
			local newStrikes = math.max(0, math.floor(tonumber(snap.Strikes) or 0))
			bloodStrikeLevel = newStrikes
			if newStrikes > prevStrikes and (currentShiftPhase == "ActiveShift" or currentShiftPhase == "PreShift" or currentShiftPhase == "IntroOrTutorial") then
				local nowClock = os.clock()
				strikeTriggeredAtClock = nowClock
				isBreachHemorrhage = (nowClock - lastBreachClock) < 1.2
				hemorrhageDuration = if isBreachHemorrhage then 8.0 else 7.0
				hemorrhageTimer = hemorrhageDuration
				splatterDuration = if isBreachHemorrhage then 5.6 else 4.8
				splatterTimer = splatterDuration
				splatterFlip = not splatterFlip
				if veinSplatterImg then
					veinSplatterImg.Rotation = if splatterFlip then 180 else 0
				end
				updateBloodVeinVisuals(1, 0.85)
			else
				updateBloodVeinVisuals(nil, nil)
			end
		end
	end)

	RunService.RenderStepped:Connect(function(dt: number)
		local now = os.clock()
		updateCelestialTimeVisuals(now)
		updateEventStatusVisuals(now)
		if bloodStrikeLevel <= 0 then
			return
		end
		if hemorrhageTimer > 0 then
			hemorrhageTimer = math.max(0, hemorrhageTimer - dt)
		end
		if splatterTimer > 0 then
			splatterTimer = math.max(0, splatterTimer - dt)
		end
		local heat = if hemorrhageDuration > 0 then math.clamp(hemorrhageTimer / hemorrhageDuration, 0, 1) else 0
		local baseHz = if bloodStrikeLevel >= 3 then 2.45 elseif bloodStrikeLevel == 2 then 1.45 else 0.92
		local freshHz = if bloodStrikeLevel >= 3 then 2.65 elseif bloodStrikeLevel == 2 then 2.25 else 1.55
		local beatHz = baseHz + (freshHz - baseHz) * heat
		cardiacCycle = (cardiacCycle + dt * beatHz) % 1
		local pTrunk = computeCardiacPulse(cardiacCycle)
		local pCap = computeCardiacPulse(cardiacCycle - 0.09)
		updateBloodVeinVisuals(pTrunk, pCap)
	end)

	Remotes.GetEvent("Shift", "RuleAlert").OnClientEvent:Connect(function(alert: { [string]: any })
		local key = tostring(alert.MessageKey or "")
		-- Freezer surge and 03:00 window use the HazardSlip broadcast -> EventStatusDock pipeline instead of ToastSlip.
		if key == "event.freezer_surge.alert" or key == "hud.hazard_0300_window" then
			return
		end
		-- "{ruleTitle}" (strike / store-breach toasts): the server only sends RuleId, so look the title up here
		local params = alert
		for pKey, pVal in pairs(alert) do
			if type(pVal) == "string" and string.sub(pVal, 1, 1) == "@" then
				if params == alert then
					params = table.clone(alert)
				end
				params[pKey] = i18n.Translate(string.sub(pVal, 2))
			end
		end
		if type(alert.itemKeys) == "table" and #alert.itemKeys > 0 then
			if params == alert then
				params = table.clone(params)
			end
			local translatedItems: { string } = {}
			for _, rawKey in ipairs(alert.itemKeys) do
				if type(rawKey) == "string" and rawKey ~= "" then
					table.insert(translatedItems, i18n.Translate(rawKey))
				end
			end
			local sep = if type(alert.itemKeySep) == "string" then alert.itemKeySep else ", "
			params.items = table.concat(translatedItems, sep)
		end
		if type(alert.item) == "string" and alert.item ~= "" then
			local eqDef = EquipmentConfig.Get(alert.item)
			if eqDef then
				if params == alert then
					params = table.clone(params)
				end
				params.item = i18n.Translate(eqDef.DisplayNameKey)
			end
		end
		local ruleId = alert.RuleId
		if alert.ruleTitle == nil and type(ruleId) == "string" and ruleId ~= "" then
			if params == alert then
				params = table.clone(alert)
			end
			local num = string.match(ruleId, "^RULE_(%d+)$")
			if num then
				params.ruleTitle = i18n.Translate(string.format("rule.%02d.title", tonumber(num) or 0))
			elseif ruleId == "FreezerDoorSurge" then
				params.ruleTitle = i18n.Translate("event.freezer_surge.title")
			elseif ruleId == "CctvLensStare" then -- the CCTV lens phantom (docs/14 §4)
				params.ruleTitle = i18n.Translate("event.cctv_phantom.title")
			elseif ruleId == "REDHUNT_RELIC" then
				params.ruleTitle = i18n.Translate("redhunt.rule.4.title")
			else
				params.ruleTitle = ruleId
			end
		end
		local msg = i18n.Translate(key, params)
		if key == "strike.store_breach" then
			local alertClock = os.clock()
			lastBreachClock = alertClock
			-- Living participants see the visceral screen-edge bleed without text popups; only fall back to ToastSlip if Strikes did not advance (e.g., dead spectator or Thai Amulet).
			task.delay(0.18, function()
				if strikeTriggeredAtClock < alertClock and currentShiftPhase ~= "TitleMenu" and currentShiftPhase ~= "ShiftEnded" then
					self:ShowToast(msg, true)
				end
			end)
			return
		end
		local isDanger = alert.Severity == "Warning" or alert.Severity == "StoreWideBreach"
		self:ShowToast(msg, isDanger)
	end)

	Remotes.GetEvent("Shift", "DirectorEventSync").OnClientEvent:Connect(function(ev: { [string]: any })
		local evId = tostring(ev.EventId or "")
		if evId == "" then
			return
		end
		if ev.IsActive == true then
			startOrUpdateEvent(evId, tonumber(ev.DurationSeconds))
		else
			endEvent(evId)
		end
	end)

	Remotes.GetEvent("Shift", "QuickPing").OnClientEvent:Connect(function(pingData: { [string]: any })
		local msg = i18n.Translate(tostring(pingData.PingKey or "ping.rule_violation"))
		if atmosphereController then
			atmosphereController:PlaySfx("SfxPosBeep", nil, 1.35)
		end
		local fromName = if type(pingData.FromName) == "string" then `{pingData.FromName}: ` else ""
		local camSuffix = if type(pingData.CameraIndex) == "number" then ` (CAM {pingData.CameraIndex})` else ""
		self:ShowToast(`[PING] {fromName}{msg}{camSuffix}`, false)
	end)

	Remotes.GetEvent("Shift", "HudSync").OnClientEvent:Connect(function(hud: { [string]: any })
		local hr = tonumber(hud.Hour) or 0
		syncedHour = hr
		syncedHourProgress = tonumber(hud.HourProgress) or 0
		lastSyncClock = os.clock()
		if type(hud.PreShiftRemaining) == "number" then
			preShiftRemaining = hud.PreShiftRemaining
			lastPreShiftSyncClock = os.clock()
		end
		if hud.Phase then
			currentShiftPhase = tostring(hud.Phase)
		end
		updateCelestialTimeVisuals(lastSyncClock)
		if clockLabel then
			if currentShiftPhase == "PreShift" then
				local totalDur = math.max(1, Constants.PreShiftDurationSeconds)
				local elapsed = math.max(0, totalDur - preShiftRemaining)
				local preMinOffset = math.clamp(math.floor(elapsed * (15 / totalDur) + 0.0001), 0, 14)
				clockLabel.Text = string.format("11:%02d", 45 + preMinOffset)
				clockLabel.TextColor3 = Theme.Color.TubeLight
			else
				clockLabel.Text = ClosingPolicy.FormatClock(hr, syncedHourProgress)
				clockLabel.TextColor3 = if hud.Is0300Window then Theme.Color.Brass else Theme.Color.TubeLight
			end
		end
		if teamRelicsBadge and teamRelicsLabel then
			-- Relic display now lives on the pinned paper card in the bottom inventory dock (EquipmentViewController).
			-- Keep this compact top-center pill exclusively for 06:00 closing customer count.
			if hud.Closing == true then
				teamRelicsBadge.Visible = true
				teamRelicsLabel.Text = i18n.Translate("hud.closing_customers", { count = tostring(math.max(0, tonumber(hud.PendingCustomers) or 0)) })
				teamRelicsLabel.TextColor3 = Theme.Color.BrassLight
			else
				teamRelicsBadge.Visible = false
			end
		end
		if strikeLabel then
			local strikes = math.floor(tonumber(hud.Strikes) or 0)
			local maxStrikes = math.floor(tonumber(hud.MaxStrikes) or Constants.MaxStrikes)
			strikeLabel.Text = i18n.Translate("ui.strike_count", { strikes = strikes, max = maxStrikes })
			strikeLabel.TextColor3 = if strikes > 0 then Theme.Color.TubeLight else Theme.Color.TubeMuted
			updateStrikeHoles(strikes, maxStrikes)
		end
		if cleanValueLabel then
			local cleanPct = math.floor(tonumber(hud.CleanlinessPct) or 100)
			cleanValueLabel.Text = `{cleanPct}%`
			cleanValueLabel.TextColor3 = if cleanPct <= 50 then Theme.Color.BloodBright else Theme.Color.TubeLight
		end
		if shelfValueLabel then
			local minS = math.floor(tonumber(hud.MinShelfPct) or 100)
			shelfValueLabel.Text = `{minS}%`
			shelfValueLabel.TextColor3 = if minS <= 30 then Theme.Color.BloodBright else Theme.Color.TubeLight
		end
		if counterValueLabel then
			local cSec = math.floor(tonumber(hud.CounterAwaySec) or 0)
			local cMax = math.floor(tonumber(hud.CounterAwayMax) or Constants.CounterMaxUnattendedSeconds)
			counterValueLabel.Text = `{cSec}/{cMax}s`
			counterValueLabel.TextColor3 = if cSec >= cMax * 0.65 then Theme.Color.BloodBright else Theme.Color.TubeLight
		end
		if glassesValueLabel then
			local gSec = math.floor((tonumber(hud.GlassesWearSec) or 0) * 10) / 10
			local gMax = tonumber(hud.GlassesMaxSec) or Constants.GlassesMaxWearSeconds
			glassesValueLabel.Text = string.format("%.1f/%ds", gSec, math.floor(gMax))
			glassesValueLabel.TextColor3 = if hud.GlassesOn then Theme.Color.BrassLight else Theme.Color.TubeLight
			if glassesBarFill and gMax > 0 then
				local ratio = math.clamp(gSec / gMax, 0, 1)
				glassesBarFill.Size = UDim2.new(ratio, 0, 1, 0)
				glassesBarFill.BackgroundColor3 = if ratio >= 0.72 then Theme.Color.BloodBright else Theme.Color.TubeLight
			end
		end
		if carryValueLabel then
			local itemTxt = if hud.CarriedItem and hud.CarriedItem ~= "" then tostring(hud.CarriedItem) else i18n.Translate("hud.none")
			carryValueLabel.Text = itemTxt
			carryValueLabel.TextColor3 = if itemTxt ~= "-" then Theme.Color.Brass else Theme.Color.TubeMuted
		end

		-- Authoritative 1s reconciliation for Director events + Hud-sourced rule/clock timers.
		local syncedMap = hud.ActiveEvents
		if type(syncedMap) == "table" then
			for evId, remSec in pairs(syncedMap) do
				local rem = tonumber(remSec) or 0
				if rem > 0 or evId == "PowerOutage" then
					startOrUpdateEvent(tostring(evId), rem)
				end
			end
			local staleDirectorIds: { string } = {}
			for evId, entry in pairs(activeEventEntries) do
				if entry.Spec.Source == "Director" then
					if syncedMap[evId] == nil then
						table.insert(staleDirectorIds, evId)
					end
				end
			end
			for _, evId in ipairs(staleDirectorIds) do
				endEvent(evId)
			end
		end

		-- docs/19: the red light is always the Shift Haunter hunt; RedRitualRemaining is its time left
		if hud.LightMode == "Red" and (hud.RedRitualRemaining or 0) > 0 then
			startOrUpdateEvent("RedLightStockRitual", tonumber(hud.RedRitualRemaining))
		elseif hud.LightMode == "Blue" then
			if not activeEventEntries.BlueLightAnomaly then
				startOrUpdateEvent("BlueLightAnomaly", nil)
			end
		elseif hud.LightMode == "Outage" then
			if not activeEventEntries.PowerOutage then
				startOrUpdateEvent("PowerOutage", nil)
			end
		elseif hud.LightMode == "Normal" then
			endEvent("BlueLightAnomaly")
			endEvent("RedLightStockRitual")
			endEvent("PowerOutage")
		end

		if hud.StockroomVoice == true then
			if not activeEventEntries.StockroomLureVoice then
				startOrUpdateEvent("StockroomLureVoice", nil)
			end
		else
			endEvent("StockroomLureVoice")
		end

		-- Rule 4 (dumpster no-look) stays deliberately hidden; track only timed Hud hazards + 03:00 window.
		if (hud.BackTurnPrepSec or 0) > 0 then
			startOrUpdateEvent("BackTurnPrep", tonumber(hud.BackTurnPrepSec))
		else
			endEvent("BackTurnPrep")
		end

		if (hud.RestroomOccupiedSec or 0) > 0 then
			startOrUpdateEvent("RestroomOccupied", tonumber(hud.RestroomOccupiedSec))
		else
			endEvent("RestroomOccupied")
		end

		if hud.Is0300Window == true then
			local winRem = math.max(1, (1 - math.clamp(tonumber(hud.HourProgress) or 0, 0, 0.999)) * Constants.RealSecondsPerHour)
			startOrUpdateEvent("Window0300", winRem)
		else
			endEvent("Window0300")
		end

		if currentShiftPhase == "PreShift" and preShiftRemaining > 0 then
			startOrUpdateEvent("PreShiftFreeTime", preShiftRemaining)
		else
			endEvent("PreShiftFreeTime")
		end

		updateEventStatusVisuals(lastSyncClock)
	end)
end

function RulebookUIController:SetHudTemporarilyHidden(hidden: boolean)
	isHudTemporarilyHidden = hidden
	if hidden then
		setQuickPingOpen(false)
	end
	-- Status card visibility is recomputed in updateCelestialTimeVisuals below.
	-- The key legend stays permanently hidden per user design.
	if compactKeyLegend then
		compactKeyLegend.Visible = false
	end
	local nowClock = os.clock()
	updateCelestialTimeVisuals(nowClock)
	updateEventStatusVisuals(nowClock)
end

function RulebookUIController:GetFormattedRules(): { { Slot: number, Title: string, Description: string, Twist: string? } }
	return RulebookSections.FormatRules(currentDifficulty)
end

function RulebookUIController:ToggleRulebook(allowFromWallBoard: boolean?)
	if not isRulebookOpen and not rulesUnlocked and not allowFromWallBoard then
		self:ShowToast(i18n.Translate("doc.rules_locked"), true)
		return
	end
	setRulebookOpen(not isRulebookOpen)
end

function RulebookUIController:ToggleQuickPingWheel()
	if currentShiftPhase ~= "ActiveShift" and currentShiftPhase ~= "PreShift" and currentShiftPhase ~= "IntroOrTutorial" then
		setQuickPingOpen(false)
		return
	end
	if isRulebookOpen then
		setRulebookOpen(false)
	end
	setQuickPingOpen(not isQuickPingOpen)
end

function RulebookUIController:SendQuickPing(pingKey: string)
	Remotes.GetEvent("Shift", "QuickPing"):FireServer({
		PingKey = pingKey,
	})
end

function RulebookUIController:IsRulebookOpen(): boolean
	return isRulebookOpen
end

function RulebookUIController:OnRulebookClosed(cb: () -> ()): () -> ()
	table.insert(rulebookClosedCallbacks, cb)
	local active = true
	return function()
		if not active then
			return
		end
		active = false
		local idx = table.find(rulebookClosedCallbacks, cb)
		if idx then
			table.remove(rulebookClosedCallbacks, idx)
		end
	end
end

function RulebookUIController:IsUnlocked(): boolean
	return rulesUnlocked
end

-- Studio Edit preview helper: renders The Isle screen-edge bleed overlay inside a test ScreenGui.
function RulebookUIController:PopulateIslePreview(parentGui: ScreenGui, strikes: number, mode: "fresh" | "clotted", isBreach: boolean?)
	screenGui = parentGui
	timeClockReadout = nil
	buildBloodVeinOverlay(parentGui)
	buildCelestialTimeHud(parentGui)
	if timeHudFrame then
		timeHudFrame.Visible = true
	end
	if timeClockReadout then
		timeClockReadout.Text = "02:15"
	end
	bloodStrikeLevel = math.clamp(math.floor(strikes), 0, Constants.MaxStrikes)
	isBreachHemorrhage = isBreach == true
	hemorrhageDuration = if isBreachHemorrhage then 8.0 else 7.0
	splatterDuration = if isBreachHemorrhage then 5.6 else 4.8
	if mode == "fresh" then
		hemorrhageTimer = hemorrhageDuration
		splatterTimer = splatterDuration * 0.85
		updateBloodVeinVisuals(0.95, 0.82)
	else
		hemorrhageTimer = 0
		splatterTimer = 0
		updateBloodVeinVisuals(0.35, 0.25)
	end
end

return RulebookUIController
