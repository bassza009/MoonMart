--!strict
--[[
	Moon Mart — Contextual Station, Customer Dialogue & CCTV Monitor Overlay Controller
	Customer dialogue keeps the user's talk sketch (model/talk_interface.png): the zoomed face up top,
	a pen line with the customer's name and speech bottom-left, slanted paper answer slips on the
	right behind a "\" pen stroke, and a stroked [X] close box.
	The CCTV bar is the monitor's own overlay: CAM n + camera label, blinking REC + clock, soot keys.
	Visual reference: docs/ui-redesign-preview.html (sections 2 and 3). Tokens: Shared/UI/Theme.
]]

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local ClosingPolicy = require(Shared.ShiftClosingPolicy)
local Remotes = require(Shared.Network.Remotes)
local SettingsPanel = require(Shared.UI.SettingsPanel)
local Theme = require(Shared.UI.Theme)
local TouchTap = require(Shared.UI.TouchTap) -- docs/24 H
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type ServiceRegistry = Types.ServiceRegistry

local InteractableUIController = {
	Name = "InteractableUIController",
}

local localPlayer = Players.LocalPlayer
local cctvController: any = nil
local rulebookController: any = nil
local cameraController: any = nil
local todoPaperController: any = nil
local equipmentViewController: any = nil
local atmosphereController: any = nil
local counterCheckoutController: any = nil

local interactScreenGui: ScreenGui? = nil
local dialogDock: Frame? = nil
local dialogDockMin: UISizeConstraint? = nil
local dialogTitle: TextLabel? = nil
local orderBadgeFrame: Frame? = nil
local orderBadgeLabel: TextLabel? = nil
local orderBadgeMax: UISizeConstraint? = nil
local orderBadgeLabelMax: UISizeConstraint? = nil
local dialogBody: TextLabel? = nil
local closeDialogBtn: TextButton? = nil
local choiceButtons: { TextButton } = {}
local choiceLabels: { TextLabel } = {}
local choiceTextCaps: { UITextSizeConstraint } = {}
local choiceSlips: { Frame } = {}
local choiceSlantEdges: { Frame } = {}
local choiceRisky: { boolean } = { false, false }
local choiceIds: { string } = { "", "" }
local dialogHasOrderBadge = false
local queuedDialogs: { { [string]: any } } = {}

-- CCTV monitor overlay refs
local cctvOverlay: Frame? = nil
local cctvStaticLayer: Frame? = nil
local cctvScanBar: Frame? = nil
local cctvGlitchLine: Frame? = nil
local cctvBurstFlash: Frame? = nil
local cctvGrainTiles: { Frame } = {}
local cctvTearBars: { Frame } = {}
local cctvScanBarPos = -0.15
local cctvGrainAccum = 0
local cctvBurstRemaining = 0
local cctvLastObservedSwitch = 0
local cctvFlickerCooldown = 3.5
local reduceFlashing = false -- docs/19 #8: SettingsPanel ReduceFlashing (no strobing static burst on the CCTV feed)
local cctvCamLabel: TextLabel? = nil
local cctvRecRow: Frame? = nil
local cctvRecDot: Frame? = nil
local cctvRecLabel: TextLabel? = nil
local cctvBanner: TextLabel? = nil
local cctvBannerMax: UISizeConstraint? = nil
local cctvScanHint: TextLabel? = nil
local cctvKeyRow: Frame? = nil
local cctvKeyRowScale: UIScale? = nil
local cctvKeyLayout: UIListLayout? = nil
local cctvPrevBtn: TextButton? = nil
local cctvNextBtn: TextButton? = nil
local cctvPingBtn: TextButton? = nil
-- Exit key: "exit cameras" while alive; for a dead spectator it becomes "leave shift" (Return to Menu)
local cctvExitBtn: TextButton? = nil
local cctvExitStroke: UIStroke? = nil
local cctvOsdLocale = ""

local CCTV_SCANLINE_COUNT = 30
local CCTV_GRAIN_COUNT = 52
local CCTV_TEAR_COUNT = 6
local CCTV_BURST_DURATION = 0.28

-- docs/24 G: a feed jammed by the lens ghost is pure analog snow with no picture. Thin opaque strips, each with a
-- UIGradient of random greys; every tick each strip takes a random pre-built pattern and offset (no asset needed).
local CCTV_JAM_STRIPS = 110
local CCTV_JAM_PATTERNS = 36
local cctvJamLayer: Frame? = nil
local cctvJamGradients: { UIGradient } = {}
local cctvJamPatterns: { ColorSequence } = {}
local cctvJamCalmPatterns: { ColorSequence } = {}
local cctvJamAccum = 0

-- In-game clock for the REC readout (HudSync Hour/HourProgress); os.date until the first sync arrives
local syncedHour = -1
local syncedHourProgress = 0
local lastHudSyncClock = 0

local currentRuntimeId = ""
local typewriterToken = 0
local isDialogOpen = false
-- docs/22 E: a choice in a sale's dialogue hands the camera straight to the next step (another line or the checkout
-- screen); the HUD and camera only come back if nothing follows within HANDOFF_SECONDS.
local SALE_ENCOUNTERS = { NormalCheckout = true, ProductRequest = true }
local HANDOFF_SECONDS = 0.6
local currentEncType = ""
local handoffToken = 0

local C = Theme.Color
local PEN_LINE_ALPHA = 0.26 -- 2 px Ballpoint pen strokes on paper
local SLANT_DEG = 24 -- slope of the sketch's "\" answer deck
local SLANT_TAN = math.tan(math.rad(SLANT_DEG))
local RIGHT_STEP = 14 -- the answer deck's top line sits a step above the name line (sketch)
local SLIP_HEIGHT = 48
local SLIP_GAP = 12
local SLIP_EDGE_WIDTH = 40
local OSD_RIGHT_CLEAR = 110 -- keeps the REC readout clear of the round mute button (top-right)

-- Machine print that has no i18n key yet: use the key once it exists, else the literal
local function translateOr(key: string, fallback: string): string
	local text = i18n.Translate(key)
	return if text == key then fallback else text
end

-- Blackout (until the breaker is reset): StorePower's replicated workspace attribute, or the client light mode
local function isStorePowerOut(): boolean
	if workspace:GetAttribute("StorePowerOut") == true then
		return true
	end
	return atmosphereController ~= nil
		and atmosphereController.GetLightMode ~= nil
		and atmosphereController:GetLightMode() == "Outage"
end

-- Same message the server sends for the cashier and microwave during a blackout
local function showPowerOutToast()
	if rulebookController and rulebookController.ShowToast then
		rulebookController:ShowToast(i18n.Translate("alert.device_without_power"), true)
	end
end

local function isLocalPlayerAtCounter(): boolean
	local char = localPlayer.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not root then
		return false
	end
	local pos = root.Position
	local b = Constants.CounterBounds
	return pos.X >= b.MinX and pos.X <= b.MaxX and pos.Z >= b.MinZ and pos.Z <= b.MaxZ
end

local function makePenLine(parent: GuiObject, name: string, position: UDim2, size: UDim2, zIndex: number): ImageLabel
	local h = if size.Y.Offset > 0 then math.max(5, size.Y.Offset + 3) else size.Y.Offset
	local sz = UDim2.new(size.X.Scale, size.X.Offset, size.Y.Scale, h)
	return Theme.SketchRule(parent, position, sz, C.Ballpoint, PEN_LINE_ALPHA, zIndex, name)
end

-- Answer slips: StripPaper with Ballpoint print; a risky (Danger tone) answer is printed on DriedBlood
local function paintChoiceSlip(idx: number, hovered: boolean)
	local btn = choiceButtons[idx]
	local lbl = choiceLabels[idx]
	local edge = choiceSlantEdges[idx]
	if not btn or not edge then
		return
	end
	local risky = choiceRisky[idx] == true
	local fill = if risky
		then (if hovered then C.BloodBright else C.DriedBlood)
		else (if hovered then C.PaperShade else C.StripPaper)
	btn.BackgroundColor3 = fill
	edge.BackgroundColor3 = fill
	local ink = if risky then C.TubeLight else C.Ballpoint
	btn.TextColor3 = ink
	if lbl then
		lbl.TextColor3 = ink
	end
end

-- Soot overlay key: translucent soot, TubeLight hairline, Printed label
local function makeOsdKey(parent: GuiObject, name: string, order: number): (TextButton, UIStroke)
	local key = Instance.new("TextButton")
	key.Name = name
	key.LayoutOrder = order
	key.AutomaticSize = Enum.AutomaticSize.X
	key.Size = UDim2.new(0, Theme.MinTouchTarget, 1, 0)
	key.BackgroundColor3 = C.Soot
	key.BackgroundTransparency = Theme.Alpha.HudBacking
	key.BorderSizePixel = 0
	key.AutoButtonColor = false
	key.Font = Theme.Font.Printed
	key.TextSize = Theme.TextSize.Label
	key.TextColor3 = C.TubeLight
	key.Text = ""
	key.ZIndex = 19
	key.Parent = parent
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 16)
	pad.PaddingRight = UDim.new(0, 16)
	pad.Parent = key
	Theme.Corner(key, 3)
	local stroke = Theme.Stroke(key, C.TubeLight, 1, Theme.Alpha.Hairline)
	key.MouseEnter:Connect(function()
		if key.BackgroundColor3 == C.Soot then
			key.BackgroundColor3 = C.SootRaised
		end
	end)
	key.MouseLeave:Connect(function()
		if key.BackgroundColor3 == C.SootRaised then
			key.BackgroundColor3 = C.Soot
		end
	end)
	return key, stroke
end

local function getCctvCamText(): string
	if not cctvController or not cctvController.GetCurrentCameraIndex then
		return ""
	end
	local idx = tonumber(cctvController:GetCurrentCameraIndex()) or 1
	local camText = i18n.Translate("cctv.cam_label", { n = string.format("%02d", idx) })
	local labelKey = cctvController:GetCurrentCameraLabelKey()
	local place = if type(labelKey) == "string" then i18n.Translate(labelKey) else cctvController:GetCurrentCameraId()
	if type(place) == "string" and place ~= "" then
		return `{camText}  {place}`
	end
	return camText
end

local function getCctvClockText(): string
	if syncedHour >= 0 then
		local elapsed = (os.clock() - lastHudSyncClock) / Constants.RealSecondsPerHour
		return ClosingPolicy.FormatClock(syncedHour, math.clamp(syncedHourProgress + elapsed, 0, 0.999))
	end
	return os.date("%H:%M")
end

local function getViewportSize(): (number, number)
	local gui = interactScreenGui
	if gui and gui.AbsoluteSize.X > 0 and gui.AbsoluteSize.Y > 0 then
		return gui.AbsoluteSize.X, gui.AbsoluteSize.Y
	end
	local cam = workspace.CurrentCamera
	if cam and cam.ViewportSize.X > 0 and cam.ViewportSize.Y > 0 then
		return cam.ViewportSize.X, cam.ViewportSize.Y
	end
	return 1280, 720
end

local function updateDialogBodyPlacement()
	if not dialogBody then
		return
	end
	local vw, vh = getViewportSize()
	local isCompact = (vw <= 920 or vh <= 460)
	local leftX = if isCompact then 18 else 38
	local rightTrim = if isCompact then 30 else 60
	local bodyTop = if isCompact
		then (if dialogHasOrderBadge then 64 else 38)
		else (if dialogHasOrderBadge then 80 else 48)
	dialogBody.Position = UDim2.new(0, leftX, 0, bodyTop)
	dialogBody.Size = UDim2.new(1, -rightTrim, 1, -(bodyTop + 8))
end

local function refreshResponsiveLayout()
	local vw, vh = getViewportSize()
	local isCompact = (vw <= 920 or vh <= 460)
	local isTouch = UserInputService.TouchEnabled

	-- 1. Customer dialogue dock: never exceeds 55% of a 375px phone screen; choice slips stay >= 44px tall
	if dialogDock and dialogDockMin then
		if isCompact then
			local dockH = math.clamp(math.floor(vh * 0.44), 156, 196)
			dialogDock.Size = UDim2.new(1, 0, 0, dockH)
			dialogDockMin.MinSize = Vector2.new(0, 150)
		else
			dialogDock.Size = UDim2.new(1, 0, 0.30, 0)
			dialogDockMin.MinSize = Vector2.new(0, 168)
		end
	end
	if dialogTitle then
		dialogTitle.Position = UDim2.new(0, if isCompact then 18 else 36, 0, if isCompact then 8 else 12)
		dialogTitle.Size = UDim2.new(1, if isCompact then -28 else -56, 0, if isCompact then 24 else 28)
		dialogTitle.TextSize = if isCompact then 18 else Theme.TextSize.Heading
	end
	if orderBadgeFrame then
		orderBadgeFrame.Position = UDim2.new(0, if isCompact then 18 else 36, 0, if isCompact then 35 else 46)
		orderBadgeFrame.Size = UDim2.new(0, 0, 0, if isCompact then 24 else 26)
	end
	if orderBadgeLabel then
		orderBadgeLabel.TextSize = if isCompact then 14 else Theme.TextSize.Body
	end
	local leftPanelW = math.floor(vw * 0.58) - 6
	local badgeMaxSize = Vector2.new(
		if isCompact then math.max(150, leftPanelW - 28) else 420,
		if isCompact then 24 else 26
	)
	if orderBadgeMax then
		orderBadgeMax.MaxSize = badgeMaxSize
	end
	if orderBadgeLabelMax then
		orderBadgeLabelMax.MaxSize = badgeMaxSize
	end
	if dialogBody then
		dialogBody.TextSize = if isCompact then 15 else Theme.TextSize.Lead
	end
	updateDialogBodyPlacement()

	local slipH = if isCompact then 46 else SLIP_HEIGHT
	local slipGap = if isCompact then 8 else SLIP_GAP
	local firstTop = if isCompact then 42 else 46
	local slant = math.floor(slipH * SLANT_TAN + 0.5)
	for idx = 1, #choiceSlips do
		local top = firstTop + (idx - 1) * (slipH + slipGap)
		local left = math.floor(-12 + top * SLANT_TAN + (if isCompact then 12 else 18) + 0.5)
		local rightPad = if isCompact then 10 else 18
		local slip = choiceSlips[idx]
		local edge = choiceSlantEdges[idx]
		local btn = choiceButtons[idx]
		local cap = choiceTextCaps[idx]
		if slip then
			slip.Position = UDim2.new(0, left, 0, top)
			slip.Size = UDim2.new(1, -left - rightPad, 0, slipH)
		end
		if edge then
			edge.Position = UDim2.fromOffset(
				slant / 2 + (SLIP_EDGE_WIDTH / 2) / math.cos(math.rad(SLANT_DEG)),
				slipH / 2
			)
			edge.Size = UDim2.fromOffset(SLIP_EDGE_WIDTH, slipH * 2)
		end
		if btn then
			btn.Position = UDim2.fromOffset(slant, 0)
			btn.Size = UDim2.new(1, -slant, 1, 0)
		end
		if cap then
			cap.MaxTextSize = if isCompact then 16 else Theme.TextSize.Lead
		end
	end

	-- 2. CCTV OSD & bottom control bar: zero horizontal overflow at 667x375 / 844x390
	local topInset = math.max(GuiService:GetGuiInset().Y, 36)
	local osdTop = if isCompact then (topInset + 10) else (topInset + 22)
	if cctvCamLabel then
		cctvCamLabel.Position = UDim2.new(0, if isCompact then 14 else 24, 0, osdTop)
		cctvCamLabel.TextSize = if isCompact then 18 else Theme.TextSize.Heading
	end
	if cctvRecRow then
		cctvRecRow.Position = UDim2.new(1, -(if isCompact then 74 else OSD_RIGHT_CLEAR), 0, osdTop)
	end
	if cctvBanner then
		cctvBanner.Position = UDim2.new(0.5, 0, 0, osdTop + (if isCompact then 30 else 40))
	end
	if cctvBannerMax then
		cctvBannerMax.MaxSize = Vector2.new(math.max(220, vw - 28), 64)
	end
	if cctvKeyLayout then
		cctvKeyLayout.Padding = UDim.new(0, if isCompact then 6 else 10)
	end
	if cctvKeyRow then
		local rowH = if isTouch then 46 else Theme.MinTouchTarget
		cctvKeyRow.Position = UDim2.new(0.5, 0, 1, if isCompact then -12 else -18)
		cctvKeyRow.Size = UDim2.fromOffset(0, rowH)
		if cctvKeyRowScale then
			local curS = math.max(0.1, cctvKeyRowScale.Scale)
			local designW = if cctvKeyRow.AbsoluteSize.X > 0 then (cctvKeyRow.AbsoluteSize.X / curS) else 480
			cctvKeyRowScale.Scale = math.clamp((vw - 24) / math.max(1, designW), 0.72, 1)
		end
	end
	if cctvScanHint then
		cctvScanHint.Position = UDim2.new(0.5, 0, 1, -(18 + Theme.MinTouchTarget + 6))
	end
end

-- Labels, exit/leave key state and the dead-spectator banner
local function refreshCctvOverlay()
	cctvOsdLocale = i18n.GetLocale()
	local isDead = cctvController ~= nil and cctvController:IsDeadSpectator() == true
	local offline = cctvController ~= nil and cctvController:IsFeedOffline()
	if cctvOverlay then
		cctvOverlay.BackgroundColor3 = C.Soot
		cctvOverlay.BackgroundTransparency = if offline then 0 else 1
	end
	if cctvPrevBtn then
		cctvPrevBtn.Visible = not offline
		cctvPrevBtn.Text = i18n.Translate("cctv.prev")
	end
	if cctvNextBtn then
		cctvNextBtn.Visible = not offline
		cctvNextBtn.Text = i18n.Translate("cctv.next")
	end
	if cctvPingBtn then
		cctvPingBtn.Visible = not offline
		cctvPingBtn.Text = i18n.Translate("cctv.ping")
	end
	if cctvExitBtn then
		cctvExitBtn.Text = i18n.Translate(if isDead then "cctv.leave_shift" else "cctv.exit")
		cctvExitBtn.BackgroundColor3 = if isDead then C.DriedBlood else C.Soot
		cctvExitBtn.BackgroundTransparency = if isDead then 0 else Theme.Alpha.HudBacking
	end
	if cctvExitStroke then
		cctvExitStroke.Color = if isDead then C.DriedBlood else C.TubeLight
		cctvExitStroke.Transparency = if isDead then 0 else Theme.Alpha.Hairline
	end
	if cctvBanner then
		cctvBanner.Text = i18n.Translate("ui.cctv_spectator_banner")
		cctvBanner.Visible = isDead
	end
	if cctvScanHint then
		cctvScanHint.Text = i18n.Translate("cctv.auto_pan_hint")
		cctvScanHint.Visible = not offline and UserInputService.KeyboardEnabled and not UserInputService.TouchEnabled
	end
	task.defer(refreshResponsiveLayout)
end

-- Live readouts (camera label, REC blink, clock); also hides the overlay if the view already closed
local function updateCctvOsd()
	if not cctvOverlay or not cctvController then
		return
	end
	if not cctvController:IsViewingCctv() then
		cctvOverlay.Visible = false
		return
	end
	if i18n.GetLocale() ~= cctvOsdLocale then
		refreshCctvOverlay()
	end
	if cctvCamLabel then
		cctvCamLabel.Text = if cctvController:IsFeedOffline() then i18n.Translate("alert.device_without_power") else getCctvCamText()
	end
	if cctvRecLabel then
		cctvRecLabel.Visible = not cctvController:IsFeedOffline()
		cctvRecLabel.Text = `{translateOr("cctv.rec", "REC")} {getCctvClockText()}`
	end
	if cctvRecDot then
		cctvRecDot.Visible = not cctvController:IsFeedOffline()
		-- Blink via transparency so the list layout never reflows
		cctvRecDot.BackgroundTransparency = if (os.clock() % 1.6) < 0.8 then 0 else 1
	end
end

local function syncCctvOverlayVisibility()
	if not cctvOverlay then
		return
	end
	local viewing = cctvController ~= nil and cctvController:IsViewingCctv() == true
	local wasVisible = cctvOverlay.Visible
	cctvOverlay.Visible = viewing
	if cctvStaticLayer then
		cctvStaticLayer.Visible = viewing
	end
	if viewing then
		if not wasVisible then
			-- Trigger a crisp monitor power-on static burst when entering the CCTV feed
			cctvBurstRemaining = CCTV_BURST_DURATION
			cctvScanBarPos = -0.15
			if cctvController and cctvController.GetLastSwitchClock then
				cctvLastObservedSwitch = cctvController:GetLastSwitchClock()
			end
		end
		refreshCctvOverlay()
		updateCctvOsd()
	else
		cctvBurstRemaining = 0
		if cctvBurstFlash then
			cctvBurstFlash.BackgroundTransparency = 1
		end
		if cctvGlitchLine then
			cctvGlitchLine.Visible = false
		end
	end
end

-- Pre-built analog CCTV CRT static, scanlines, rolling sync bar & channel-switch burst (zero per-frame instances)
local function buildCctvStaticLayer(parent: Frame)
	table.clear(cctvGrainTiles)
	table.clear(cctvTearBars)

	local layer = Instance.new("Frame")
	layer.Name = "CctvStaticLayer"
	layer.Size = UDim2.fromScale(1, 1)
	layer.BackgroundColor3 = C.Soot
	layer.BackgroundTransparency = 0.90
	layer.BorderSizePixel = 0
	layer.ClipsDescendants = true
	layer.Visible = false
	layer.Active = false
	layer.ZIndex = 18
	layer.Parent = parent
	cctvStaticLayer = layer

	-- docs/24 G: the jammed-feed snow, first child so the scanlines, reticle and OSD still sit on top of it
	table.clear(cctvJamGradients)
	table.clear(cctvJamPatterns)
	table.clear(cctvJamCalmPatterns)
	local function snowPattern(lo: number, hi: number): ColorSequence
		local keys: { ColorSequenceKeypoint } = {}
		for k = 0, 19 do
			local t = if k == 0 then 0 elseif k == 19 then 1 else (k + (math.random() - 0.5) * 0.6) / 19
			local g = lo + math.random() * (hi - lo)
			table.insert(keys, ColorSequenceKeypoint.new(math.clamp(t, 0, 1), Color3.new(g, g, g)))
		end
		table.sort(keys, function(a, b)
			return a.Time < b.Time
		end)
		return ColorSequence.new(keys)
	end
	for _ = 1, CCTV_JAM_PATTERNS do
		table.insert(cctvJamPatterns, snowPattern(0.04, 0.92))
		table.insert(cctvJamCalmPatterns, snowPattern(0.22, 0.58)) -- Reduce Flashing: softer contrast
	end
	local jam = Instance.new("Frame")
	jam.Name = "JamStatic"
	jam.Size = UDim2.fromScale(1, 1)
	jam.BackgroundColor3 = Color3.fromRGB(70, 70, 70)
	jam.BackgroundTransparency = 0
	jam.BorderSizePixel = 0
	jam.Active = false
	jam.Visible = false
	jam.ZIndex = 18
	jam.Parent = layer
	cctvJamLayer = jam
	for i = 1, CCTV_JAM_STRIPS do
		local strip = Instance.new("Frame")
		strip.Name = `Snow_{i}`
		strip.Position = UDim2.fromScale(0, (i - 1) / CCTV_JAM_STRIPS)
		strip.Size = UDim2.new(1, 0, 1 / CCTV_JAM_STRIPS, 1)
		strip.BackgroundColor3 = Color3.new(1, 1, 1)
		strip.BorderSizePixel = 0
		strip.Active = false
		strip.ZIndex = 18
		strip.Parent = jam
		local grad = Instance.new("UIGradient")
		grad.Color = cctvJamPatterns[math.random(1, #cctvJamPatterns)]
		grad.Parent = strip
		table.insert(cctvJamGradients, grad)
	end

	-- 4-edge CRT tube vignette gradients (pure Soot fading inward)
	local edges: { { Name: string, Anchor: Vector2, Pos: UDim2, Size: UDim2, Rot: number } } = {
		{ Name = "VigTop", Anchor = Vector2.new(0, 0), Pos = UDim2.fromScale(0, 0), Size = UDim2.new(1, 0, 0.16, 0), Rot = 90 },
		{ Name = "VigBot", Anchor = Vector2.new(0, 1), Pos = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0.18, 0), Rot = -90 },
		{ Name = "VigLeft", Anchor = Vector2.new(0, 0), Pos = UDim2.fromScale(0, 0), Size = UDim2.new(0.11, 0, 1, 0), Rot = 0 },
		{ Name = "VigRight", Anchor = Vector2.new(1, 0), Pos = UDim2.fromScale(1, 0), Size = UDim2.new(0.11, 0, 1, 0), Rot = 180 },
	}
	for _, spec in ipairs(edges) do
		local vig = Instance.new("Frame")
		vig.Name = spec.Name
		vig.AnchorPoint = spec.Anchor
		vig.Position = spec.Pos
		vig.Size = spec.Size
		vig.BackgroundColor3 = C.Soot
		vig.BackgroundTransparency = 0
		vig.BorderSizePixel = 0
		vig.Active = false
		vig.ZIndex = 18
		vig.Parent = layer
		local grad = Instance.new("UIGradient")
		grad.Rotation = spec.Rot
		grad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.36),
			NumberSequenceKeypoint.new(0.45, 0.78),
			NumberSequenceKeypoint.new(1, 1),
		})
		grad.Parent = vig
	end

	-- Security monitor 4-corner framing reticle brackets
	local corners: { { X: number, Y: number, AX: number, AY: number, OX: number, OY: number } } = {
		{ X = 0, Y = 0, AX = 0, AY = 0, OX = 14, OY = 14 },
		{ X = 1, Y = 0, AX = 1, AY = 0, OX = -14, OY = 14 },
		{ X = 0, Y = 1, AX = 0, AY = 1, OX = 14, OY = -14 },
		{ X = 1, Y = 1, AX = 1, AY = 1, OX = -14, OY = -14 },
	}
	for idx, c in ipairs(corners) do
		local hBar = Instance.new("Frame")
		hBar.Name = `ReticleH_{idx}`
		hBar.AnchorPoint = Vector2.new(c.AX, c.AY)
		hBar.Position = UDim2.new(c.X, c.OX, c.Y, c.OY)
		hBar.Size = UDim2.fromOffset(22, 2)
		hBar.BackgroundColor3 = C.TubeLight
		hBar.BackgroundTransparency = 0.62
		hBar.BorderSizePixel = 0
		hBar.Active = false
		hBar.ZIndex = 18
		hBar.Parent = layer

		local vBar = Instance.new("Frame")
		vBar.Name = `ReticleV_{idx}`
		vBar.AnchorPoint = Vector2.new(c.AX, c.AY)
		vBar.Position = UDim2.new(c.X, c.OX, c.Y, c.OY)
		vBar.Size = UDim2.fromOffset(2, 22)
		vBar.BackgroundColor3 = C.TubeLight
		vBar.BackgroundTransparency = 0.62
		vBar.BorderSizePixel = 0
		vBar.Active = false
		vBar.ZIndex = 18
		vBar.Parent = layer
	end

	-- Horizontal CRT scanlines
	for i = 1, CCTV_SCANLINE_COUNT do
		local line = Instance.new("Frame")
		line.Name = `Scanline_{i}`
		line.Position = UDim2.fromScale(0, (i - 0.5) / CCTV_SCANLINE_COUNT)
		line.Size = UDim2.new(1, 0, 0, 1)
		line.BackgroundColor3 = C.Soot
		line.BackgroundTransparency = 0.80
		line.BorderSizePixel = 0
		line.Active = false
		line.ZIndex = 18
		line.Parent = layer
	end

	-- Slow rolling vertical-sync CRT scan bar
	local scanBar = Instance.new("Frame")
	scanBar.Name = "CrtScanBar"
	scanBar.Position = UDim2.fromScale(0, -0.15)
	scanBar.Size = UDim2.new(1, 0, 0.14, 0)
	scanBar.BackgroundColor3 = C.TubeLight
	scanBar.BackgroundTransparency = 0
	scanBar.BorderSizePixel = 0
	scanBar.Active = false
	scanBar.ZIndex = 18
	scanBar.Parent = layer
	local scanGrad = Instance.new("UIGradient")
	scanGrad.Rotation = 90
	scanGrad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.42, 0.90),
		NumberSequenceKeypoint.new(0.50, 0.84),
		NumberSequenceKeypoint.new(0.58, 0.90),
		NumberSequenceKeypoint.new(1, 1),
	})
	scanGrad.Parent = scanBar
	cctvScanBar = scanBar

	-- Thin tracking-glitch horizontal line (briefly flashes on channel switch / interference)
	local glitch = Instance.new("Frame")
	glitch.Name = "CrtTrackingGlitch"
	glitch.Position = UDim2.fromScale(0, 0.5)
	glitch.Size = UDim2.new(1, 0, 0, 2)
	glitch.BackgroundColor3 = C.TubeLight
	glitch.BackgroundTransparency = 0.55
	glitch.BorderSizePixel = 0
	glitch.Visible = false
	glitch.Active = false
	glitch.ZIndex = 18
	glitch.Parent = layer
	cctvGlitchLine = glitch

	-- Pre-allocated animated grain/snow speckles
	for i = 1, CCTV_GRAIN_COUNT do
		local tile = Instance.new("Frame")
		tile.Name = `Grain_{i}`
		tile.Position = UDim2.fromScale(math.random(), math.random())
		tile.Size = UDim2.fromOffset(math.random(2, 6), math.random(1, 3))
		tile.BackgroundColor3 = if (i % 3 == 0) then C.Soot else C.TubeLight
		tile.BackgroundTransparency = 0.84
		tile.BorderSizePixel = 0
		tile.Active = false
		tile.ZIndex = 18
		tile.Parent = layer
		table.insert(cctvGrainTiles, tile)
	end

	-- Pre-allocated horizontal interference tear streaks
	for i = 1, CCTV_TEAR_COUNT do
		local bar = Instance.new("Frame")
		bar.Name = `Tear_{i}`
		bar.Position = UDim2.fromScale(0, math.random())
		bar.Size = UDim2.new(0.25, 0, 0, 2)
		bar.BackgroundColor3 = if (i % 2 == 0) then C.TubeLight else C.Soot
		bar.BackgroundTransparency = 0.92
		bar.BorderSizePixel = 0
		bar.Active = false
		bar.ZIndex = 18
		bar.Parent = layer
		table.insert(cctvTearBars, bar)
	end

	-- Brief full-frame static burst veil (spikes on Enter / CycleCamera / power flicker)
	local burst = Instance.new("Frame")
	burst.Name = "StaticBurstFlash"
	burst.Size = UDim2.fromScale(1, 1)
	burst.BackgroundColor3 = C.TubeLight
	burst.BackgroundTransparency = 1
	burst.BorderSizePixel = 0
	burst.Active = false
	burst.ZIndex = 18
	burst.Parent = layer
	cctvBurstFlash = burst
end

local function stepCctvStatic(dt: number)
	if not cctvOverlay or not cctvOverlay.Visible or not cctvStaticLayer then
		return
	end
	if not cctvController or not cctvController:IsViewingCctv() then
		cctvOverlay.Visible = false
		cctvStaticLayer.Visible = false
		return
	end

	local offline = cctvController:IsFeedOffline() == true

	-- docs/24 G: a feed jammed by the lens ghost is pure snow over the picture (Reduce Flashing: slower and softer)
	local jammed = cctvController.IsFeedJammed ~= nil and cctvController:IsFeedJammed() == true
	if cctvJamLayer then
		cctvJamLayer.Visible = jammed
		if jammed then
			cctvJamAccum += dt
			if cctvJamAccum >= (if reduceFlashing then 0.16 else 0.04) then
				cctvJamAccum = 0
				local pool = if reduceFlashing then cctvJamCalmPatterns else cctvJamPatterns
				for _, g in ipairs(cctvJamGradients) do
					g.Color = pool[math.random(1, #pool)]
					g.Offset = Vector2.new((math.random() - 0.5) * 0.6, 0)
				end
			end
		end
	end

	-- Detect channel switch from CctvSpectatorController (handles both [A]/[D] keys and OSD clicks)
	if cctvController.GetLastSwitchClock then
		local sw = cctvController:GetLastSwitchClock()
		if sw > cctvLastObservedSwitch then
			cctvLastObservedSwitch = sw
			cctvBurstRemaining = CCTV_BURST_DURATION
		end
	end

	-- Rare subtle analog interference hiccup during live viewing
	cctvFlickerCooldown -= dt
	if cctvFlickerCooldown <= 0 then
		cctvFlickerCooldown = 4.5 + math.random() * 6.5
		if not offline and not reduceFlashing then
			cctvBurstRemaining = math.max(cctvBurstRemaining, 0.09)
		end
	end

	if cctvBurstRemaining > 0 then
		cctvBurstRemaining = math.max(0, cctvBurstRemaining - dt)
	end
	local burstFrac = math.clamp(cctvBurstRemaining / CCTV_BURST_DURATION, 0, 1)

	-- Smooth vertical sync scan bar drift
	local barSpeed = if burstFrac > 0 then 0.85 else 0.22
	cctvScanBarPos += dt * barSpeed
	if cctvScanBarPos > 1.06 then
		cctvScanBarPos = -0.16
	end
	if cctvScanBar then
		cctvScanBar.Position = UDim2.fromScale(0, cctvScanBarPos)
	end

	-- Throttle grain snow randomization to ~26 Hz (crisp NTSC analog cadence, low CPU)
	cctvGrainAccum += dt
	if cctvGrainAccum < 0.038 then
		return
	end
	cctvGrainAccum = 0

	if cctvBurstFlash then
		if burstFrac > 0.01 and reduceFlashing then
			-- Reduce Flashing: one steady dark veil that fades out, no bright/dark strobing
			cctvBurstFlash.BackgroundColor3 = C.Soot
			cctvBurstFlash.BackgroundTransparency = 1 - (0.32 * burstFrac)
		elseif burstFrac > 0.01 then
			local jitter = 0.65 + math.random() * 0.35
			cctvBurstFlash.BackgroundColor3 = if math.random() < 0.35 then C.Soot else C.TubeLight
			cctvBurstFlash.BackgroundTransparency = 1 - (0.32 * burstFrac * jitter)
		else
			cctvBurstFlash.BackgroundTransparency = 1
		end
	end

	if cctvGlitchLine then
		local showGlitch = offline or burstFrac > 0.05 or math.random() < 0.06
		cctvGlitchLine.Visible = showGlitch
		if showGlitch then
			cctvGlitchLine.Position = UDim2.fromScale(0, math.random())
			cctvGlitchLine.Size = UDim2.new(1, 0, 0, if burstFrac > 0.25 then math.random(2, 5) else 2)
			cctvGlitchLine.BackgroundTransparency = if burstFrac > 0.1 then (0.35 + math.random() * 0.25) else (0.72 + math.random() * 0.2)
		end
	end

	local minAlpha = if offline then 0.55 elseif burstFrac > 0.05 then (0.76 - 0.44 * burstFrac) else 0.78
	local maxAlpha = if offline then 0.86 elseif burstFrac > 0.05 then (0.92 - 0.28 * burstFrac) else 0.93
	for _, tile in ipairs(cctvGrainTiles) do
		tile.Position = UDim2.fromScale(math.random(), math.random())
		local w = if burstFrac > 0.2 then math.random(3, 14) else math.random(2, 6)
		local h = if burstFrac > 0.2 then math.random(1, 4) else math.random(1, 3)
		tile.Size = UDim2.fromOffset(w, h)
		tile.BackgroundTransparency = minAlpha + math.random() * (maxAlpha - minAlpha)
	end

	for _, bar in ipairs(cctvTearBars) do
		local activeTear = offline or burstFrac > 0.05 or math.random() < 0.18
		bar.Visible = activeTear
		if activeTear then
			local widthScale = if burstFrac > 0.1 then (0.25 + math.random() * 0.65) else (0.10 + math.random() * 0.32)
			bar.Position = UDim2.fromScale(math.random() * (1 - widthScale), math.random())
			bar.Size = UDim2.new(widthScale, 0, 0, if burstFrac > 0.25 then math.random(2, 4) else 1)
			bar.BackgroundTransparency = if burstFrac > 0.05 then (0.48 + math.random() * 0.30) elseif offline then (0.68 + math.random() * 0.22) else (0.84 + math.random() * 0.12)
		end
	end
end

local function buildInteractUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartInteractUI")
	if old then
		old:Destroy()
	end
	table.clear(choiceButtons)
	table.clear(choiceLabels)
	table.clear(choiceTextCaps)
	table.clear(choiceSlips)
	table.clear(choiceSlantEdges)

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartInteractUI"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.Parent = pg
	interactScreenGui = gui

	-- Bottom customer dialogue dock (talk sketch geometry); never shorter than 168 px on desktop or > 55% on phones
	local dock = Instance.new("Frame")
	dock.Name = "CustomerDialogDock"
	dock.AnchorPoint = Vector2.new(0, 1)
	dock.Position = UDim2.new(0, 0, 1, 0)
	dock.Size = UDim2.new(1, 0, 0.30, 0)
	dock.BackgroundTransparency = 1
	dock.Visible = false
	dock.ZIndex = 20
	dock.Parent = gui
	dialogDock = dock
	local dockMin = Instance.new("UISizeConstraint")
	dockMin.MinSize = Vector2.new(0, 168)
	dockMin.Parent = dock
	dialogDockMin = dockMin

	local modalBtn = Instance.new("TextButton")
	modalBtn.Name = "DialogCursorUnlock"
	modalBtn.Size = UDim2.fromOffset(1, 1)
	modalBtn.BackgroundTransparency = 1
	modalBtn.Text = ""
	modalBtn.Modal = true
	modalBtn.Parent = dock

	-- Warm DutyPaper desk sheet behind both halves
	local backing = Instance.new("Frame")
	backing.Name = "DialogBacking"
	backing.Size = UDim2.fromScale(1, 1)
	backing.BackgroundColor3 = C.DutyPaper
	backing.BackgroundTransparency = Theme.Alpha.Paper
	backing.BorderSizePixel = 0
	backing.ZIndex = 20
	backing.Parent = dock
	Theme.SketchCrosshatch(backing, "BottomLeft", C.PencilDust, 0.78, 21)

	-- Left dialogue area: pen line, customer name, order slip, speech
	local leftPanel = Instance.new("Frame")
	leftPanel.Name = "DialogueLeftPanel"
	leftPanel.Position = UDim2.new(0, 0, 0, 0)
	leftPanel.Size = UDim2.new(0.58, -6, 1, 0)
	leftPanel.BackgroundTransparency = 1
	leftPanel.BorderSizePixel = 0
	leftPanel.ZIndex = 21
	leftPanel.Parent = dock

	makePenLine(leftPanel, "TopDividerLine", UDim2.new(0, 20, 0, 0), UDim2.new(1, -20, 0, 2), 23)

	local tLbl = Instance.new("TextLabel")
	tLbl.Name = "CustomerNameLabel"
	tLbl.Position = UDim2.new(0, 36, 0, 12)
	tLbl.Size = UDim2.new(1, -56, 0, 28)
	tLbl.BackgroundTransparency = 1
	tLbl.TextXAlignment = Enum.TextXAlignment.Left
	tLbl.TextColor3 = C.Ballpoint
	tLbl.Font = Theme.Font.Printed
	tLbl.TextSize = Theme.TextSize.Heading
	tLbl.TextTruncate = Enum.TextTruncate.AtEnd
	tLbl.ZIndex = 25
	tLbl.Parent = leftPanel
	dialogTitle = tLbl

	-- Order: a torn strip/thermal-paper slip on the duty sheet (unpadded Frame holds SketchBorder cleanly)
	local orderFrame = Instance.new("Frame")
	orderFrame.Name = "OrderBadgeSlip"
	orderFrame.Position = UDim2.new(0, 36, 0, 46)
	orderFrame.AutomaticSize = Enum.AutomaticSize.X
	orderFrame.Size = UDim2.new(0, 0, 0, 26)
	orderFrame.BackgroundColor3 = C.StripPaper
	orderFrame.BackgroundTransparency = Theme.Alpha.Paper
	orderFrame.BorderSizePixel = 0
	orderFrame.ClipsDescendants = true
	orderFrame.Visible = false
	orderFrame.ZIndex = 25
	orderFrame.Parent = leftPanel
	local orderMax = Instance.new("UISizeConstraint")
	orderMax.MaxSize = Vector2.new(420, 26)
	orderMax.Parent = orderFrame
	orderBadgeMax = orderMax
	Theme.Corner(orderFrame, 2)
	Theme.SketchBorder(orderFrame, C.Ballpoint, 0.34, 26, 0)
	orderBadgeFrame = orderFrame

	local orderLbl = Instance.new("TextLabel")
	orderLbl.Name = "OrderBadgeLabel"
	orderLbl.AutomaticSize = Enum.AutomaticSize.X
	orderLbl.Size = UDim2.new(0, 0, 1, 0)
	orderLbl.BackgroundTransparency = 1
	orderLbl.BorderSizePixel = 0
	orderLbl.TextXAlignment = Enum.TextXAlignment.Left
	orderLbl.TextColor3 = C.Ballpoint
	orderLbl.Font = Theme.Font.Printed
	orderLbl.TextSize = Theme.TextSize.Body
	orderLbl.TextTruncate = Enum.TextTruncate.AtEnd
	orderLbl.ZIndex = 25
	orderLbl.Parent = orderFrame
	local orderPad = Instance.new("UIPadding")
	orderPad.PaddingLeft = UDim.new(0, 10)
	orderPad.PaddingRight = UDim.new(0, 10)
	orderPad.Parent = orderLbl
	local orderLblMax = Instance.new("UISizeConstraint")
	orderLblMax.MaxSize = Vector2.new(420, 26)
	orderLblMax.Parent = orderLbl
	orderBadgeLabelMax = orderLblMax
	orderBadgeLabel = orderLbl

	local bLbl = Instance.new("TextLabel")
	bLbl.Name = "DialogueBodyLabel"
	bLbl.Position = UDim2.new(0, 38, 0, 80)
	bLbl.Size = UDim2.new(1, -60, 1, -90)
	bLbl.BackgroundTransparency = 1
	bLbl.TextXAlignment = Enum.TextXAlignment.Left
	bLbl.TextYAlignment = Enum.TextYAlignment.Top
	bLbl.TextWrapped = true
	bLbl.TextTruncate = Enum.TextTruncate.AtEnd
	bLbl.TextColor3 = C.Ballpoint
	bLbl.Font = Theme.Font.Printed
	bLbl.TextSize = Theme.TextSize.Lead
	bLbl.ZIndex = 25
	bLbl.Parent = leftPanel
	dialogBody = bLbl

	-- Right slanted answer deck (stepped DutyPaper tab outlined in Ballpoint pen)
	local rightPanel = Instance.new("Frame")
	rightPanel.Name = "ChoiceRightPanel"
	rightPanel.Position = UDim2.new(0.58, 0, 0, -RIGHT_STEP)
	rightPanel.Size = UDim2.new(0.42, 0, 1, RIGHT_STEP)
	rightPanel.BackgroundTransparency = 1
	rightPanel.BorderSizePixel = 0
	rightPanel.ZIndex = 22
	rightPanel.Parent = dock

	local rightDeckClip = Instance.new("Frame")
	rightDeckClip.Name = "RightDeckClip"
	rightDeckClip.Position = UDim2.new(0, -12, 0, 0)
	rightDeckClip.Size = UDim2.new(1, 12, 1, 0)
	rightDeckClip.BackgroundTransparency = 1
	rightDeckClip.BorderSizePixel = 0
	rightDeckClip.ClipsDescendants = true
	rightDeckClip.ZIndex = 20
	rightDeckClip.Parent = rightPanel

	local rightSlantHolder = Instance.new("Frame")
	rightSlantHolder.Name = "RightSlantHolder"
	rightSlantHolder.SizeConstraint = Enum.SizeConstraint.RelativeYY
	rightSlantHolder.Position = UDim2.fromOffset(0, 0)
	rightSlantHolder.Size = UDim2.fromScale(1, 1)
	rightSlantHolder.BackgroundTransparency = 1
	rightSlantHolder.ZIndex = 20
	rightSlantHolder.Parent = rightDeckClip

	local rightSlantFill = Instance.new("Frame")
	rightSlantFill.Name = "RightSlantFill"
	rightSlantFill.AnchorPoint = Vector2.new(0, 0.5)
	rightSlantFill.Position = UDim2.fromScale(SLANT_TAN / 2, 0.5)
	rightSlantFill.Size = UDim2.new(5, 0, 5, 0)
	rightSlantFill.Rotation = -SLANT_DEG
	rightSlantFill.BackgroundColor3 = C.DutyPaper
	rightSlantFill.BorderSizePixel = 0
	rightSlantFill.ZIndex = 20
	rightSlantFill.Parent = rightSlantHolder

	makePenLine(rightPanel, "RightTopLine", UDim2.new(0, -12, 0, 0), UDim2.new(1, 4, 0, 2), 24)

	-- The deck's "\" pen stroke, drawn inside a square holder so its slope follows the panel height
	local diagHolder = Instance.new("Frame")
	diagHolder.Name = "DiagonalHolder"
	diagHolder.SizeConstraint = Enum.SizeConstraint.RelativeYY
	diagHolder.Position = UDim2.new(0, -12, 0, 0)
	diagHolder.Size = UDim2.fromScale(1, 1)
	diagHolder.BackgroundTransparency = 1
	diagHolder.ZIndex = 24
	diagHolder.Parent = rightPanel

	local diagDivider = Instance.new("Frame")
	diagDivider.Name = "DiagonalDivider"
	diagDivider.AnchorPoint = Vector2.new(0.5, 0.5)
	diagDivider.Position = UDim2.fromScale(SLANT_TAN / 2, 0.5)
	diagDivider.Size = UDim2.new(0, 2, 1 / math.cos(math.rad(SLANT_DEG)), 0)
	diagDivider.Rotation = -SLANT_DEG
	diagDivider.BackgroundColor3 = C.Ballpoint
	diagDivider.BackgroundTransparency = PEN_LINE_ALPHA
	diagDivider.BorderSizePixel = 0
	diagDivider.ZIndex = 25
	diagDivider.Parent = diagHolder

	-- Borderless crimson X close button sitting cleanly on top-right of the DutyPaper deck (44x44px hit target)
	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseDialogBtn"
	closeBtn.AnchorPoint = Vector2.new(1, 0)
	closeBtn.Position = UDim2.new(1, -8, 0, 2)
	closeBtn.Size = UDim2.fromOffset(Theme.MinTouchTarget, Theme.MinTouchTarget)
	closeBtn.BackgroundTransparency = 1
	closeBtn.BorderSizePixel = 0
	closeBtn.AutoButtonColor = false
	closeBtn.Text = ""
	closeBtn.ZIndex = 28
	closeBtn.Parent = rightPanel
	local closeCrossBars: { Frame } = {}
	for _, angle in ipairs({ 45, -45 }) do
		local crossStroke = Instance.new("Frame")
		crossStroke.Name = "CrossStroke"
		crossStroke.AnchorPoint = Vector2.new(0.5, 0.5)
		crossStroke.Position = UDim2.fromScale(0.5, 0.5)
		crossStroke.Size = UDim2.fromOffset(20, 2.5)
		crossStroke.Rotation = angle
		crossStroke.BackgroundColor3 = C.DriedBlood
		crossStroke.BorderSizePixel = 0
		crossStroke.ZIndex = 29
		crossStroke.Parent = closeBtn
		table.insert(closeCrossBars, crossStroke)
	end
	local function setDialogCloseHover(active: boolean)
		local col = if active then C.BloodBright else C.DriedBlood
		for _, bar in ipairs(closeCrossBars) do
			bar.BackgroundColor3 = col
		end
	end
	closeBtn.MouseEnter:Connect(function()
		setDialogCloseHover(true)
	end)
	closeBtn.MouseLeave:Connect(function()
		setDialogCloseHover(false)
	end)
	closeBtn.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			setDialogCloseHover(true)
		end
	end)
	closeBtn.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			setDialogCloseHover(false)
		end
	end)
	TouchTap.Bind(closeBtn, function()
		InteractableUIController:CloseCustomerDialog(true)
	end)
	closeDialogBtn = closeBtn

	-- 2 answer slips cascading down the "\" slope, each with a slanted paper edge parallel to it
	local slant = math.floor(SLIP_HEIGHT * SLANT_TAN + 0.5)
	local slipTops = { 46, 46 + SLIP_HEIGHT + SLIP_GAP }
	for idx, top in ipairs(slipTops) do
		local left = math.floor(-12 + top * SLANT_TAN + 18 + 0.5)
		local slip = Instance.new("Frame")
		slip.Name = `ChoiceSlip_{idx}`
		slip.Position = UDim2.new(0, left, 0, top)
		slip.Size = UDim2.new(1, -left - 18, 0, SLIP_HEIGHT)
		slip.BackgroundTransparency = 1
		slip.BorderSizePixel = 0
		slip.ClipsDescendants = true
		slip.ZIndex = 25
		slip.Parent = rightPanel

		-- Rotated paper strip clipped by the slip: only its slanted left edge shows
		local edge = Instance.new("Frame")
		edge.Name = "SlipSlantEdge"
		edge.AnchorPoint = Vector2.new(0.5, 0.5)
		edge.Position = UDim2.fromOffset(
			slant / 2 + (SLIP_EDGE_WIDTH / 2) / math.cos(math.rad(SLANT_DEG)),
			SLIP_HEIGHT / 2
		)
		edge.Size = UDim2.fromOffset(SLIP_EDGE_WIDTH, SLIP_HEIGHT * 2)
		edge.Rotation = -SLANT_DEG
		edge.BackgroundColor3 = C.StripPaper
		edge.BorderSizePixel = 0
		edge.ZIndex = 25
		edge.Parent = slip

		local btn = Instance.new("TextButton")
		btn.Name = `ChoiceBtn_{idx}`
		btn.Position = UDim2.fromOffset(slant, 0)
		btn.Size = UDim2.new(1, -slant, 1, 0)
		btn.BackgroundColor3 = C.StripPaper
		btn.BackgroundTransparency = Theme.Alpha.Paper
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = false
		btn.Text = ""
		btn.ZIndex = 26
		btn.Parent = slip
		Theme.SketchBorder(btn, C.Ballpoint, 0.30, 27, 0)

		local btnLbl = Instance.new("TextLabel")
		btnLbl.Name = "ChoiceLabel"
		btnLbl.Position = UDim2.fromOffset(6, 0)
		btnLbl.Size = UDim2.new(1, -18, 1, 0)
		btnLbl.BackgroundTransparency = 1
		btnLbl.TextColor3 = C.Ballpoint
		btnLbl.FontFace = Theme.FontFace.HandBold
		btnLbl.TextSize = Theme.TextSize.Lead
		btnLbl.TextScaled = true
		btnLbl.TextWrapped = true
		btnLbl.TextXAlignment = Enum.TextXAlignment.Left
		btnLbl.TextTruncate = Enum.TextTruncate.AtEnd
		btnLbl.Text = ""
		btnLbl.ZIndex = 26
		btnLbl.Parent = btn

		local btnCap = Instance.new("UITextSizeConstraint")
		btnCap.MaxTextSize = Theme.TextSize.Lead
		btnCap.MinTextSize = 12
		btnCap.Parent = btnLbl

		btn.MouseEnter:Connect(function()
			paintChoiceSlip(idx, true)
		end)
		btn.MouseLeave:Connect(function()
			paintChoiceSlip(idx, false)
		end)

		-- Touch-safe lift-off tap (drag cancels so camera swipes don't trigger)
		TouchTap.Bind(btn, function()
			local chosenId = choiceIds[idx] or ""
			if chosenId == "" or not isDialogOpen then
				return
			end
			local rid = currentRuntimeId
			InteractableUIController:CloseCustomerDialog(false, SALE_ENCOUNTERS[currentEncType] == true)
			Remotes.GetEvent("Shift", "NpcPromptAction"):FireServer({
				RuntimeId = rid,
				Choice = chosenId,
			})
		end)

		table.insert(choiceButtons, btn)
		table.insert(choiceLabels, btnLbl)
		table.insert(choiceTextCaps, btnCap)
		table.insert(choiceSlips, slip)
		table.insert(choiceSlantEdges, edge)
	end

	-- CCTV monitor overlay: the camera feed's own on-screen display
	local topInset = math.max(GuiService:GetGuiInset().Y, 36)
	local osdTop = topInset + 22

	local camBar = Instance.new("Frame")
	camBar.Name = "CctvOverlay"
	camBar.Size = UDim2.fromScale(1, 1)
	camBar.BackgroundTransparency = 1
	camBar.Visible = false
	camBar.ZIndex = 17
	camBar.Parent = gui
	cctvOverlay = camBar

	buildCctvStaticLayer(camBar)

	local camModal = Instance.new("TextButton")
	camModal.Name = "CctvCursorUnlock"
	camModal.Size = UDim2.fromOffset(1, 1)
	camModal.BackgroundTransparency = 1
	camModal.Text = ""
	camModal.Modal = true
	camModal.Parent = camBar

	-- Top-left: CAM nn + camera label (machine print)
	local camLbl = Instance.new("TextLabel")
	camLbl.Name = "CctvCamLabel"
	camLbl.Position = UDim2.new(0, 24, 0, osdTop)
	camLbl.Size = UDim2.new(0.5, -40, 0, 28)
	camLbl.BackgroundTransparency = 1
	camLbl.Font = Theme.Font.Machine
	camLbl.TextSize = Theme.TextSize.Heading
	camLbl.TextColor3 = C.TubeLight
	camLbl.TextStrokeColor3 = C.Soot
	camLbl.TextStrokeTransparency = 0.4
	camLbl.TextXAlignment = Enum.TextXAlignment.Left
	camLbl.TextTruncate = Enum.TextTruncate.AtEnd
	camLbl.Text = ""
	camLbl.ZIndex = 19
	camLbl.Parent = camBar
	cctvCamLabel = camLbl

	-- Top-right: blinking REC dot + REC + clock
	local recRow = Instance.new("Frame")
	recRow.Name = "CctvRecReadout"
	recRow.AnchorPoint = Vector2.new(1, 0)
	recRow.Position = UDim2.new(1, -OSD_RIGHT_CLEAR, 0, osdTop)
	recRow.AutomaticSize = Enum.AutomaticSize.X
	recRow.Size = UDim2.new(0, 0, 0, 28)
	recRow.BackgroundTransparency = 1
	recRow.ZIndex = 19
	recRow.Parent = camBar
	cctvRecRow = recRow
	local recLayout = Instance.new("UIListLayout")
	recLayout.FillDirection = Enum.FillDirection.Horizontal
	recLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	recLayout.SortOrder = Enum.SortOrder.LayoutOrder
	recLayout.Padding = UDim.new(0, 8)
	recLayout.Parent = recRow

	local recDot = Instance.new("Frame")
	recDot.Name = "RecDot"
	recDot.LayoutOrder = 1
	recDot.Size = UDim2.fromOffset(12, 12)
	recDot.BackgroundColor3 = C.RecRed
	recDot.BorderSizePixel = 0
	recDot.ZIndex = 19
	recDot.Parent = recRow
	Theme.Round(recDot)
	cctvRecDot = recDot

	local recLbl = Instance.new("TextLabel")
	recLbl.Name = "RecClock"
	recLbl.LayoutOrder = 2
	recLbl.AutomaticSize = Enum.AutomaticSize.X
	recLbl.Size = UDim2.new(0, 0, 1, 0)
	recLbl.BackgroundTransparency = 1
	recLbl.Font = Theme.Font.Machine
	recLbl.TextSize = Theme.TextSize.Lead
	recLbl.TextColor3 = C.TubeLight
	recLbl.TextStrokeColor3 = C.Soot
	recLbl.TextStrokeTransparency = 0.4
	recLbl.Text = ""
	recLbl.ZIndex = 19
	recLbl.Parent = recRow
	cctvRecLabel = recLbl

	-- Centre: dead-spectator banner
	local banner = Instance.new("TextLabel")
	banner.Name = "CctvSpectatorBanner"
	banner.AnchorPoint = Vector2.new(0.5, 0)
	banner.Position = UDim2.new(0.5, 0, 0, osdTop + 40)
	banner.AutomaticSize = Enum.AutomaticSize.XY
	banner.Size = UDim2.new(0, 0, 0, 34)
	banner.BackgroundColor3 = C.Soot
	banner.BackgroundTransparency = Theme.Alpha.HudBacking
	banner.BorderSizePixel = 0
	banner.Font = Theme.Font.Printed
	banner.TextSize = Theme.TextSize.Label
	banner.TextColor3 = C.TubeLight
	banner.TextWrapped = true
	banner.Text = ""
	banner.Visible = false
	banner.ZIndex = 19
	banner.Parent = camBar
	local bannerMax = Instance.new("UISizeConstraint")
	bannerMax.MaxSize = Vector2.new(640, 64)
	bannerMax.Parent = banner
	cctvBannerMax = bannerMax
	local bannerPad = Instance.new("UIPadding")
	bannerPad.PaddingLeft = UDim.new(0, 14)
	bannerPad.PaddingRight = UDim.new(0, 14)
	bannerPad.PaddingTop = UDim.new(0, 6)
	bannerPad.PaddingBottom = UDim.new(0, 6)
	bannerPad.Parent = banner
	Theme.Corner(banner, 3)
	Theme.Stroke(banner, C.DriedBlood, 1.5, 0.2)
	cctvBanner = banner

	-- Bottom: key hint (keyboard-only players) above a responsive centered row of soot keys
	local scanHint = Instance.new("TextLabel")
	scanHint.Name = "CctvScanHint"
	scanHint.AnchorPoint = Vector2.new(0.5, 1)
	scanHint.Position = UDim2.new(0.5, 0, 1, -(18 + Theme.MinTouchTarget + 6))
	scanHint.Size = UDim2.new(1, -32, 0, 22)
	scanHint.BackgroundTransparency = 1
	scanHint.Font = Theme.Font.Printed
	scanHint.TextSize = Theme.TextSize.Body
	scanHint.TextColor3 = C.TubeMuted
	scanHint.TextStrokeColor3 = C.Soot
	scanHint.TextStrokeTransparency = 0.4
	scanHint.Text = i18n.Translate("cctv.auto_pan_hint")
	scanHint.Visible = UserInputService.KeyboardEnabled and not UserInputService.TouchEnabled
	scanHint.ZIndex = 19
	scanHint.Parent = camBar
	cctvScanHint = scanHint

	local keyRow = Instance.new("Frame")
	keyRow.Name = "CctvKeyRow"
	keyRow.AnchorPoint = Vector2.new(0.5, 1)
	keyRow.Position = UDim2.new(0.5, 0, 1, -18)
	keyRow.AutomaticSize = Enum.AutomaticSize.X
	keyRow.Size = UDim2.fromOffset(0, Theme.MinTouchTarget)
	keyRow.BackgroundTransparency = 1
	keyRow.ZIndex = 18
	keyRow.Parent = camBar
	cctvKeyRow = keyRow
	local keyScale = Instance.new("UIScale")
	keyScale.Name = "CctvKeyRowScale"
	keyScale.Scale = 1
	keyScale.Parent = keyRow
	cctvKeyRowScale = keyScale
	local keyLayout = Instance.new("UIListLayout")
	keyLayout.FillDirection = Enum.FillDirection.Horizontal
	keyLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	keyLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	keyLayout.SortOrder = Enum.SortOrder.LayoutOrder
	keyLayout.Padding = UDim.new(0, 10)
	keyLayout.Parent = keyRow
	cctvKeyLayout = keyLayout

	local prevBtn = makeOsdKey(keyRow, "CctvPrevKey", 1)
	cctvPrevBtn = prevBtn
	TouchTap.Bind(prevBtn, function()
		if cctvController then
			cctvController:CycleCamera(-1)
			updateCctvOsd()
		end
	end)

	-- Quick-Ping (tappable on mobile): warn living teammates about what this camera shows
	local pingBtn, pingStroke = makeOsdKey(keyRow, "CctvPingKey", 2)
	pingBtn.TextColor3 = C.BrassLight
	pingStroke.Color = C.Brass
	pingStroke.Transparency = 0
	cctvPingBtn = pingBtn
	TouchTap.Bind(pingBtn, function()
		if rulebookController then
			rulebookController:SendQuickPing("ping.ghost_counter")
		end
	end)

	local nextBtn = makeOsdKey(keyRow, "CctvNextKey", 3)
	cctvNextBtn = nextBtn
	TouchTap.Bind(nextBtn, function()
		if cctvController then
			cctvController:CycleCamera(1)
			updateCctvOsd()
		end
	end)

	local exitBtn, exitStroke = makeOsdKey(keyRow, "CctvExitKey", 4)
	cctvExitBtn = exitBtn
	cctvExitStroke = exitStroke
	TouchTap.Bind(exitBtn, function()
		if not cctvController then
			return
		end
		if cctvController:IsDeadSpectator() then
			-- Dead spectators can't leave the cameras, only the shift; this only removes this player (H1)
			task.spawn(function()
				Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("ReturnToMenu")
			end)
			return
		end
		cctvController:ExitCctvIfAlive()
		camBar.Visible = cctvController:IsViewingCctv()
	end)

	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshResponsiveLayout)
	refreshCctvOverlay()
	refreshResponsiveLayout()
end

local function playTypewriter(label: TextLabel, fullText: string)
	typewriterToken += 1
	local myToken = typewriterToken
	label.Text = ""
	local len = utf8.len(fullText) or #fullText
	if len <= 0 then
		return
	end
	task.spawn(function()
		local idx = 0
		for _, codepoint in utf8.codes(fullText) do
			if typewriterToken ~= myToken or not isDialogOpen then
				return
			end
			idx += 1
			local byteEnd = utf8.offset(fullText, idx + 1)
			if byteEnd then
				label.Text = string.sub(fullText, 1, byteEnd - 1)
			else
				label.Text = fullText
			end
			local _ = codepoint
			if (idx % 3 == 1) and atmosphereController and atmosphereController.PlayDialogTick then
				atmosphereController:PlayDialogTick()
			end
			task.wait(0.018)
		end
	end)
end

local function removeQueuedDialogs(runtimeId: string?): boolean
	if runtimeId == nil or runtimeId == "" then
		local had = #queuedDialogs > 0
		table.clear(queuedDialogs)
		return had
	end
	local removed = false
	for i = #queuedDialogs, 1, -1 do
		if tostring(queuedDialogs[i].RuntimeId or "") == runtimeId then
			table.remove(queuedDialogs, i)
			removed = true
		end
	end
	return removed
end

local function enqueueDialog(data: { [string]: any })
	local rid = tostring(data.RuntimeId or "")
	if rid ~= "" then
		removeQueuedDialogs(rid)
	end
	table.insert(queuedDialogs, data)
end

local function drainQueuedDialogs()
	if isDialogOpen then
		return
	end
	if rulebookController and rulebookController.IsRulebookOpen and rulebookController:IsRulebookOpen() then
		return
	end
	if counterCheckoutController and counterCheckoutController.IsActive and counterCheckoutController:IsActive() then
		return
	end
	while #queuedDialogs > 0 do
		local nextData = table.remove(queuedDialogs, 1)
		if nextData then
			InteractableUIController:OpenCustomerDialog(nextData)
			if isDialogOpen then
				break
			end
		end
	end
end

function InteractableUIController:OpenCustomerDialog(data: { [string]: any })
	if rulebookController and rulebookController.IsRulebookOpen and rulebookController:IsRulebookOpen() then
		enqueueDialog(data)
		return
	end
	local bypassCounter = data.BypassCounterCheck == true or data.EncounterType == "PhoneCall"
	if not bypassCounter and not isLocalPlayerAtCounter() then
		Remotes.GetEvent("Shift", "NpcPromptAction"):FireServer({
			RuntimeId = tostring(data.RuntimeId or ""),
			Choice = "Close",
		})
		return
	end
	if not dialogDock or not dialogTitle or not dialogBody then
		return
	end
	if counterCheckoutController and counterCheckoutController.IsActive and counterCheckoutController:IsActive() then
		-- this dialogue takes the camera over from the checkout screen without a zoom out (docs/22 E)
		counterCheckoutController:Close(false, true)
	end

	handoffToken += 1
	currentRuntimeId = tostring(data.RuntimeId or "")
	local encType = tostring(data.EncounterType or "NormalCheckout")
	currentEncType = encType
	local targetName = tostring(data.TargetName or localPlayer.DisplayName)
	local custNameKey = tostring(data.CustomerNameKey or "")
	local bodyKey = tostring(data.DialogueKey or "prompt.checkout_body_1")
	local choices = if type(data.Choices) == "table" then data.Choices else {}
	local pickedItems = if type(data.PickedItems) == "table" then data.PickedItems else {}
	local totalPrice = math.floor(tonumber(data.TotalPrice) or 0)

	local itemNames: { string } = {}
	for _, itemEntry in ipairs(pickedItems) do
		if type(itemEntry) == "table" and itemEntry.ProductNameKey then
			table.insert(itemNames, i18n.Translate(tostring(itemEntry.ProductNameKey)))
		end
	end
	local itemsText = table.concat(itemNames, " + ")

	dialogHasOrderBadge = #itemNames > 0
	if orderBadgeLabel then
		if dialogHasOrderBadge then
			orderBadgeLabel.Text = i18n.Translate("prompt.order_badge", {
				items = itemsText,
				price = tostring(totalPrice),
			})
			orderBadgeLabel.Visible = true
		else
			orderBadgeLabel.Text = ""
			orderBadgeLabel.Visible = false
		end
	end
	if orderBadgeFrame then
		orderBadgeFrame.Visible = dialogHasOrderBadge
	end
	refreshResponsiveLayout()

	dialogTitle.Text = if custNameKey ~= "" then i18n.Translate(custNameKey) else targetName
	dialogTitle.TextColor3 = if encType == "NameCall" or encType == "RelicGhost" or encType == "PhoneCall" then C.DriedBlood else C.Ballpoint
	local bodyArgs: { [string]: string } = {
		name = targetName,
		items = itemsText,
		price = tostring(totalPrice),
	}
	if data.ReceivedBaht ~= nil then
		bodyArgs.paid = tostring(math.floor(tonumber(data.ReceivedBaht) or 0))
	end
	if type(data.DialogueArgs) == "table" then
		for k, v in pairs(data.DialogueArgs) do
			bodyArgs[tostring(k)] = tostring(v)
		end
	end
	local bodyText = i18n.Translate(bodyKey, bodyArgs)

	for idx = 1, 2 do
		local spec = choices[idx]
		local btn = choiceButtons[idx]
		local lbl = choiceLabels[idx]
		local slip = choiceSlips[idx]
		if btn and spec then
			choiceIds[idx] = tostring(spec.Id or "")
			local labelArgs: { [string]: string } = { name = targetName }
			if type(spec.LabelArgs) == "table" then
				for k, v in pairs(spec.LabelArgs) do
					labelArgs[tostring(k)] = tostring(v)
				end
			end
			local choiceText = i18n.Translate(tostring(spec.LabelKey or ""), labelArgs)
			if lbl then
				lbl.Text = choiceText
			else
				btn.Text = choiceText
			end
			choiceRisky[idx] = tostring(spec.Tone or "Neutral") == "Danger"
			paintChoiceSlip(idx, false)
			if slip then
				slip.Visible = true
			end
		elseif btn then
			choiceIds[idx] = ""
			choiceRisky[idx] = false
			if lbl then
				lbl.Text = ""
			end
			if slip then
				slip.Visible = false
			end
		end
	end

	isDialogOpen = true
	dialogDock.Visible = true
	if closeDialogBtn then
		closeDialogBtn.Visible = not (data.HideCloseButton == true)
	end
	if todoPaperController then
		todoPaperController:SetTemporarilyHidden(true)
	end
	if rulebookController then
		rulebookController:SetHudTemporarilyHidden(true)
	end
	if equipmentViewController then
		equipmentViewController:SetTemporarilyHidden(true)
	end
	if atmosphereController and atmosphereController.SetDialogueDuck then
		atmosphereController:SetDialogueDuck(true)
	end
	if cameraController then
		if encType == "PhoneCall" then
			local focusMdl = if typeof(data.CameraFocusModel) == "Instance" and (data.CameraFocusModel :: Instance):IsA("Model")
				then data.CameraFocusModel :: Model
				else nil
			if cameraController.StartPhoneDialogueZoom then
				cameraController:StartPhoneDialogueZoom(focusMdl)
			elseif focusMdl then
				cameraController:StartDialogueZoom(focusMdl)
			end
		elseif typeof(data.NpcModel) == "Instance" and (data.NpcModel :: Instance):IsA("Model") then
			if data.OnlyZoomIfAtCounter ~= true or isLocalPlayerAtCounter() then
				cameraController:StartDialogueZoom(data.NpcModel :: Model)
			end
		end
	end

	playTypewriter(dialogBody, bodyText)
end

local function restoreAfterDialog()
	if todoPaperController then
		todoPaperController:SetTemporarilyHidden(false)
	end
	if rulebookController then
		rulebookController:SetHudTemporarilyHidden(false)
	end
	if equipmentViewController then
		equipmentViewController:SetTemporarilyHidden(false)
	end
	if atmosphereController and atmosphereController.SetDialogueDuck then
		atmosphereController:SetDialogueDuck(false)
	end
	if cameraController then
		cameraController:StopDialogueZoom()
	end
end

-- handoff: the sale goes on (docs/22 E). The HUD stays hidden and the camera stays where it is, so the next line or
-- the checkout screen takes over directly; if neither has opened after HANDOFF_SECONDS, everything comes back.
function InteractableUIController:CloseCustomerDialog(sendCloseToServer: boolean?, handoff: boolean?)
	if not isDialogOpen then
		return
	end
	isDialogOpen = false
	typewriterToken += 1
	local closingId = currentRuntimeId
	currentRuntimeId = ""
	currentEncType = ""

	if dialogDock then
		dialogDock.Visible = false
	end
	handoffToken += 1
	if handoff == true and cameraController and cameraController.HoldForHandoff then
		cameraController:HoldForHandoff()
		local token = handoffToken
		task.delay(HANDOFF_SECONDS, function()
			if token ~= handoffToken or isDialogOpen then
				return
			end
			if counterCheckoutController and counterCheckoutController.IsActive and counterCheckoutController:IsActive() then
				return -- the checkout screen took over; it restores the HUD and camera when it closes
			end
			restoreAfterDialog()
		end)
	else
		restoreAfterDialog()
	end
	if sendCloseToServer and closingId ~= "" then
		Remotes.GetEvent("Shift", "NpcPromptAction"):FireServer({
			RuntimeId = closingId,
			Choice = "Close",
		})
	end
	if #queuedDialogs > 0 then
		task.defer(drainQueuedDialogs)
	end
end

function InteractableUIController:IsDialogOpen(): boolean
	return isDialogOpen
end

function InteractableUIController:Init(registry: ServiceRegistry)
	cctvController = registry.CctvSpectatorController
	rulebookController = registry.RulebookUIController
	cameraController = registry.CameraAndMovementController
	todoPaperController = registry.TodoPaperUIController
	equipmentViewController = registry.EquipmentViewController
	atmosphereController = registry.AtmosphereAudioController
	counterCheckoutController = registry.CounterCheckoutController
end

function InteractableUIController:Start()
	buildInteractUi()

	reduceFlashing = SettingsPanel.GetState().ReduceFlashing == true
	SettingsPanel.OnChanged(function(s: SettingsPanel.SettingsState)
		reduceFlashing = s.ReduceFlashing == true
	end)

	Remotes.GetEvent("Shift", "NpcPromptAction").OnClientEvent:Connect(function(data: { [string]: any })
		if type(data) ~= "table" then
			return
		end
		if data.Action == "ForceClose" or data.Action == "Cancel" then
			local rid = if data.RuntimeId ~= nil then tostring(data.RuntimeId) else nil
			local removedQueued = removeQueuedDialogs(rid)
			local matchesOpen = isDialogOpen and (rid == nil or rid == "" or rid == currentRuntimeId)
			if matchesOpen then
				self:CloseCustomerDialog(false)
			end
			if (matchesOpen or removedQueued) and type(data.ReasonKey) == "string" and data.ReasonKey ~= "" and rulebookController then
				rulebookController:ShowToast(i18n.Translate(data.ReasonKey), false)
			end
			return
		end
		self:OpenCustomerDialog(data)
	end)

	if rulebookController and rulebookController.OnRulebookClosed then
		rulebookController:OnRulebookClosed(drainQueuedDialogs)
	end

	Remotes.GetEvent("Shift", "StrikeUpdated").OnClientEvent:Connect(function(snap: { [string]: any })
		if snap.UserId == localPlayer.UserId and snap.IsAlive == false then
			table.clear(queuedDialogs)
			self:CloseCustomerDialog(false)
		end
	end)

	ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt, triggerPlayer: Player)
		if triggerPlayer ~= localPlayer then
			return
		end
		if cctvController and cctvController:IsViewingCctv() then
			return
		end
		local inst = prompt.Parent
		local check: Instance? = inst
		while check and check ~= workspace do
			if CollectionService:HasTag(check, Constants.Tags.CctvTerminal) then
				if isStorePowerOut() then
					showPowerOutToast()
					return
				end
				if cctvController then
					cctvController:EnterLiveCctvTerminal()
					syncCctvOverlayVisibility()
				end
				return
			elseif CollectionService:HasTag(check, Constants.Tags.RuleBoard) then
				if rulebookController and not rulebookController:IsRulebookOpen() then
					rulebookController:ToggleRulebook(true)
				end
				return
			elseif check.Name == "StoreRadio" or CollectionService:HasTag(check, "StoreRadio") then
				if isStorePowerOut() then
					showPowerOutToast()
					return
				end
				if self.OpenStoreRadioModal then
					self:OpenStoreRadioModal()
				end
				return
			end
			check = check.Parent
		end
	end)

	-- Server echoes every CCTV Enter/Switch/Exit, including the dead-spectator auto-enter
	Remotes.GetEvent("Shift", "CctvControl").OnClientEvent:Connect(function()
		task.defer(syncCctvOverlayVisibility)
	end)
	localPlayer:GetAttributeChangedSignal("InCctv"):Connect(syncCctvOverlayVisibility)
	i18n.OnLocaleChanged(syncCctvOverlayVisibility)
	workspace:GetAttributeChangedSignal("StorePowerOut"):Connect(function()
		task.defer(syncCctvOverlayVisibility)
	end)

	-- Blackout: the monitor goes dark, so a living clerk is dropped out of the cameras (dead spectators keep them)
	local function exitCctvOnBlackout()
		if not isStorePowerOut() or not cctvController or not cctvController:IsViewingCctv() then
			return
		end
		if cctvController.IsDeadSpectator and cctvController:IsDeadSpectator() then
			return
		end
		cctvController:ExitCctvIfAlive()
		syncCctvOverlayVisibility()
		showPowerOutToast()
	end
	workspace:GetAttributeChangedSignal("StorePowerOut"):Connect(exitCctvOnBlackout)
	Remotes.GetEvent("Shift", "DirectorEventSync").OnClientEvent:Connect(function(ev: { [string]: any })
		if type(ev) == "table" and ev.EventId == "PowerOutage" and ev.IsActive == true then
			task.defer(exitCctvOnBlackout)
		end
	end)

	-- In-game time for the REC clock
	Remotes.GetEvent("Shift", "HudSync").OnClientEvent:Connect(function(hud: { [string]: any })
		if type(hud) ~= "table" then
			return
		end
		local hour = tonumber(hud.Hour)
		if hour then
			syncedHour = hour
			syncedHourProgress = tonumber(hud.HourProgress) or 0
			lastHudSyncClock = os.clock()
		end
	end)

	-- Overlay readouts tick at 5 Hz while the monitor is open; CRT static runs smoothly on RenderStepped
	RunService.RenderStepped:Connect(stepCctvStatic)

	local osdElapsed = 0
	RunService.Heartbeat:Connect(function(dt: number)
		if not cctvOverlay or not cctvOverlay.Visible then
			return
		end
		osdElapsed += dt
		if osdElapsed < 0.2 then
			return
		end
		osdElapsed = 0
		updateCctvOsd()
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		if type(state.Hour) == "number" then
			syncedHour = state.Hour
			syncedHourProgress = tonumber(state.HourProgress) or 0
			lastHudSyncClock = os.clock()
		end
		if state.Phase == "TitleMenu" or state.Phase == "IntroOrTutorial" or state.Phase == "ShiftEnded" then
			table.clear(queuedDialogs)
			self:CloseCustomerDialog(false)
			if self.CloseStoreRadioModal then
				self:CloseStoreRadioModal()
			end
			if cctvOverlay then
				cctvOverlay.Visible = false
			end
			if cctvStaticLayer then
				cctvStaticLayer.Visible = false
			end
		end
	end)

	-- Store Radio Modal (counter boombox next to CCTV monitor)
	local radioOverlay: Frame? = nil
	local function ensureRadioModal(): Frame
		if radioOverlay and radioOverlay.Parent then
			return radioOverlay
		end
		local pg = localPlayer:WaitForChild("PlayerGui")
		local sg = pg:FindFirstChild("MoonMartStoreRadioGui") :: ScreenGui?
		if not sg then
			sg = Instance.new("ScreenGui")
			sg.Name = "MoonMartStoreRadioGui"
			sg.ResetOnSpawn = false
			sg.DisplayOrder = 45
			sg.Parent = pg
		end

		local card = Instance.new("Frame")
		card.Name = "RadioCard"
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.Size = UDim2.fromOffset(380, 260)
		card.BackgroundColor3 = Color3.fromRGB(22, 24, 30)
		card.BorderSizePixel = 0
		card.Visible = false
		card.Parent = sg
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 12)
		corner.Parent = card
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(90, 185, 255)
		stroke.Thickness = 1.5
		stroke.Parent = card

		local cursorUnlock = Instance.new("TextButton")
		cursorUnlock.Name = "RadioCursorUnlock"
		cursorUnlock.Size = UDim2.fromOffset(1, 1)
		cursorUnlock.BackgroundTransparency = 1
		cursorUnlock.Text = ""
		cursorUnlock.AutoButtonColor = false
		cursorUnlock.Active = false
		cursorUnlock.Modal = true
		cursorUnlock.Parent = card

		local title = Instance.new("TextLabel")
		title.BackgroundTransparency = 1
		title.Position = UDim2.fromOffset(18, 12)
		title.Size = UDim2.new(1, -60, 0, 28)
		title.Font = Enum.Font.GothamBold
		title.TextSize = 18
		title.TextXAlignment = Enum.TextXAlignment.Left
		title.TextColor3 = Color3.fromRGB(245, 248, 255)
		title.Text = "วิทยุร้าน / Store Radio"
		title.Parent = card

		local closeBtn = Instance.new("TextButton")
		closeBtn.Position = UDim2.new(1, -40, 0, 10)
		closeBtn.Size = UDim2.fromOffset(30, 30)
		closeBtn.BackgroundColor3 = Color3.fromRGB(52, 56, 68)
		closeBtn.Text = "✕"
		closeBtn.Font = Enum.Font.GothamBold
		closeBtn.TextSize = 15
		closeBtn.TextColor3 = Color3.fromRGB(240, 240, 245)
		closeBtn.Parent = card
		local cc = Instance.new("UICorner")
		cc.CornerRadius = UDim.new(0, 8)
		cc.Parent = closeBtn
		closeBtn.MouseButton1Click:Connect(function()
			card.Visible = false
		end)

		local hint = Instance.new("TextLabel")
		hint.BackgroundTransparency = 1
		hint.Position = UDim2.fromOffset(18, 44)
		hint.Size = UDim2.new(1, -36, 0, 20)
		hint.Font = Enum.Font.Gotham
		hint.TextSize = 12
		hint.TextXAlignment = Enum.TextXAlignment.Left
		hint.TextColor3 = Color3.fromRGB(170, 180, 198)
		hint.Text = "ใส่ Roblox Audio ID (เช่น 1839885864)"
		hint.Parent = card

		local idBox = Instance.new("TextBox")
		idBox.Name = "AudioIdInput"
		idBox.Position = UDim2.fromOffset(18, 68)
		idBox.Size = UDim2.new(1, -36, 0, 36)
		idBox.BackgroundColor3 = Color3.fromRGB(34, 38, 48)
		idBox.Font = Enum.Font.GothamMedium
		idBox.TextSize = 14
		idBox.TextColor3 = Color3.fromRGB(255, 255, 255)
		idBox.PlaceholderText = "Roblox Audio ID..."
		idBox.PlaceholderColor3 = Color3.fromRGB(120, 130, 148)
		idBox.ClearTextOnFocus = false
		idBox.Text = ""
		idBox.Parent = card
		local ibc = Instance.new("UICorner")
		ibc.CornerRadius = UDim.new(0, 8)
		ibc.Parent = idBox

		local volLabel = Instance.new("TextLabel")
		volLabel.BackgroundTransparency = 1
		volLabel.Position = UDim2.fromOffset(18, 114)
		volLabel.Size = UDim2.fromOffset(140, 28)
		volLabel.Font = Enum.Font.GothamMedium
		volLabel.TextSize = 13
		volLabel.TextXAlignment = Enum.TextXAlignment.Left
		volLabel.TextColor3 = Color3.fromRGB(220, 228, 240)
		volLabel.Parent = card

		local function makeSmallBtn(txt: string, xOff: number): TextButton
			local b = Instance.new("TextButton")
			b.Position = UDim2.new(1, xOff, 0, 114)
			b.Size = UDim2.fromOffset(36, 28)
			b.BackgroundColor3 = Color3.fromRGB(54, 60, 74)
			b.Font = Enum.Font.GothamBold
			b.TextSize = 16
			b.TextColor3 = Color3.fromRGB(245, 248, 255)
			b.Text = txt
			b.Parent = card
			local bc = Instance.new("UICorner")
			bc.CornerRadius = UDim.new(0, 6)
			bc.Parent = b
			return b
		end
		local volDownBtn = makeSmallBtn("-", -98)
		local volUpBtn = makeSmallBtn("+", -54)

		local statusLbl = Instance.new("TextLabel")
		statusLbl.Name = "StatusLabel"
		statusLbl.BackgroundTransparency = 1
		statusLbl.Position = UDim2.fromOffset(18, 150)
		statusLbl.Size = UDim2.new(1, -36, 0, 38)
		statusLbl.Font = Enum.Font.Gotham
		statusLbl.TextSize = 12
		statusLbl.TextWrapped = true
		statusLbl.TextXAlignment = Enum.TextXAlignment.Left
		statusLbl.TextColor3 = Color3.fromRGB(165, 215, 255)
		statusLbl.Parent = card

		local playBtn = Instance.new("TextButton")
		playBtn.Position = UDim2.fromOffset(18, 200)
		playBtn.Size = UDim2.fromOffset(165, 40)
		playBtn.BackgroundColor3 = Color3.fromRGB(48, 145, 92)
		playBtn.Font = Enum.Font.GothamBold
		playBtn.TextSize = 14
		playBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
		playBtn.Text = "▶ เปิดเพลง / Play"
		playBtn.Parent = card
		local pc = Instance.new("UICorner")
		pc.CornerRadius = UDim.new(0, 8)
		pc.Parent = playBtn

		local stopBtn = Instance.new("TextButton")
		stopBtn.Position = UDim2.new(1, -183, 0, 200)
		stopBtn.Size = UDim2.fromOffset(165, 40)
		stopBtn.BackgroundColor3 = Color3.fromRGB(160, 62, 62)
		stopBtn.Font = Enum.Font.GothamBold
		stopBtn.TextSize = 14
		stopBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
		stopBtn.Text = "■ หยุด / Stop"
		stopBtn.Parent = card
		local sc = Instance.new("UICorner")
		sc.CornerRadius = UDim.new(0, 8)
		sc.Parent = stopBtn

		local function refreshUi()
			local vol = tonumber(workspace:GetAttribute("StoreRadioVolume")) or 0.5
			volLabel.Text = string.format("ความดัง / Vol: %d%%", math.round(vol * 100))
			local playing = workspace:GetAttribute("StoreRadioPlaying") == true
			local aid = tostring(workspace:GetAttribute("StoreRadioAssetId") or "")
			if idBox.Text == "" and aid ~= "" then
				idBox.Text = string.match(aid, "%d+") or ""
			end
			if workspace:GetAttribute("StorePowerOut") == true then
				statusLbl.Text = "ไฟดับ: วิทยุไม่สามารถใช้งานได้ชั่วคราว"
				statusLbl.TextColor3 = Color3.fromRGB(255, 130, 130)
			elseif playing and aid ~= "" then
				local who = tostring(workspace:GetAttribute("StoreRadioUser") or "")
				statusLbl.Text = string.format("กำลังเปิด %s (%s)", aid, who)
				statusLbl.TextColor3 = Color3.fromRGB(140, 235, 175)
			else
				statusLbl.Text = "สถานะ: ปิดอยู่ (ปิดอัตโนมัติเมื่อโดน Strike)"
				statusLbl.TextColor3 = Color3.fromRGB(175, 185, 205)
			end
		end

		local radioFn = Remotes.GetFunction("Shift", "RadioAction")
		playBtn.MouseButton1Click:Connect(function()
			local vol = tonumber(workspace:GetAttribute("StoreRadioVolume")) or 0.5
			local ok, msg = radioFn:InvokeServer({ Action = "Play", AssetId = idBox.Text, Volume = vol })
			if not ok then
				statusLbl.Text = "เปิดไม่ได้: " .. tostring(msg)
				statusLbl.TextColor3 = Color3.fromRGB(255, 130, 130)
			else
				refreshUi()
			end
		end)
		stopBtn.MouseButton1Click:Connect(function()
			radioFn:InvokeServer({ Action = "Stop" })
			refreshUi()
		end)
		volDownBtn.MouseButton1Click:Connect(function()
			local cur = tonumber(workspace:GetAttribute("StoreRadioVolume")) or 0.5
			radioFn:InvokeServer({ Action = "SetVolume", Volume = math.max(0, cur - 0.1) })
			refreshUi()
		end)
		volUpBtn.MouseButton1Click:Connect(function()
			local cur = tonumber(workspace:GetAttribute("StoreRadioVolume")) or 0.5
			radioFn:InvokeServer({ Action = "SetVolume", Volume = math.min(1, cur + 0.1) })
			refreshUi()
		end)

		workspace:GetAttributeChangedSignal("StoreRadioPlaying"):Connect(refreshUi)
		workspace:GetAttributeChangedSignal("StoreRadioAssetId"):Connect(refreshUi)
		workspace:GetAttributeChangedSignal("StoreRadioVolume"):Connect(refreshUi)
		workspace:GetAttributeChangedSignal("StorePowerOut"):Connect(refreshUi)
		refreshUi()
		radioOverlay = card
		return card
	end

	function InteractableUIController:OpenStoreRadioModal()
		local card = ensureRadioModal()
		card.Visible = true
	end

	function InteractableUIController:CloseStoreRadioModal()
		if radioOverlay then
			radioOverlay.Visible = false
		end
	end
end

return InteractableUIController
