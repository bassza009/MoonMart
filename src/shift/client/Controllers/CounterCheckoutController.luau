--!strict
--[[
	Moon Mart — Counter Barcode Scanner & 3D Cash Drawer Change Controller
	Handles locked counter camera interactions for NormalCheckout:
	  - OpenScan: cursor-following 3D handheld BarcodeScanner with red laser beam; click each counter item 1-by-1.
	  - OpenChange: click directly on 3D banknotes (฿20..฿1000) & coins (฿1..฿10) in the open CashDrawerTray.
	Supports Esc/Exit at any time (preserving order progress) for Blue Light / Outage safety.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Remotes = require(Shared.Network.Remotes)
local StoreNavigationGraph = require(Shared.Config.StoreNavigationGraph)
local Theme = require(Shared.UI.Theme)
local TouchTap = require(Shared.UI.TouchTap) -- docs/24 H
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type ServiceRegistry = Types.ServiceRegistry

local CounterCheckoutController = {
	Name = "CounterCheckoutController",
}

local HANDHELD_SCAN_SCALE = 0.68

local BANKNOTE_DENOMS: { [number]: number } = {
	[1] = 20,
	[2] = 50,
	[3] = 100,
	[4] = 500,
	[5] = 1000,
}

local COIN_DENOMS: { [number]: number } = {
	[1] = 1,
	[2] = 2,
	[3] = 5,
	[4] = 10,
}

type DenomSpec = {
	Value: number,
	Kind: "Note" | "Coin",
	SlotIndex: number,
	Accent: Color3,
}

local NOTE_SPECS: { DenomSpec } = {
	{ Value = 20, Kind = "Note", SlotIndex = 1, Accent = Color3.fromRGB(64, 162, 86) },
	{ Value = 50, Kind = "Note", SlotIndex = 2, Accent = Color3.fromRGB(58, 134, 212) },
	{ Value = 100, Kind = "Note", SlotIndex = 3, Accent = Color3.fromRGB(198, 56, 62) },
	{ Value = 500, Kind = "Note", SlotIndex = 4, Accent = Color3.fromRGB(138, 76, 174) },
	{ Value = 1000, Kind = "Note", SlotIndex = 5, Accent = Color3.fromRGB(178, 158, 126) },
}

local COIN_SPECS: { DenomSpec } = {
	{ Value = 1, Kind = "Coin", SlotIndex = 1, Accent = Color3.fromRGB(195, 200, 208) },
	{ Value = 2, Kind = "Coin", SlotIndex = 2, Accent = Color3.fromRGB(182, 188, 198) },
	{ Value = 5, Kind = "Coin", SlotIndex = 3, Accent = Color3.fromRGB(210, 214, 222) },
	{ Value = 10, Kind = "Coin", SlotIndex = 4, Accent = Color3.fromRGB(220, 180, 66) },
}

type DrawerTagRefs = {
	Spec: DenomSpec,
	Container: Frame,
	Scale: UIScale,
	KindLabel: TextLabel,
	Target: BasePart?,
	Enabled: boolean,
}

local ACCENT_EMERALD = Color3.fromRGB(72, 198, 126)

local localPlayer = Players.LocalPlayer
local cameraController: any = nil
local todoPaperController: any = nil
local rulebookController: any = nil
local equipmentViewController: any = nil
local atmosphereController: any = nil
local interactableUIController: any = nil

local activeMode: ("None" | "Scan" | "Change") = "None"
local activeRuntimeId = ""
local activeLane = 1
local customerNameKey = ""
local expectedCount = 0
local scannedSet: { [number]: boolean } = {}
local pendingScanAt: { [number]: number } = {}
local orderTotalBaht = 0
local receivedBaht = 0
local changeDueBaht = 0
local hideChangeDue = false
local selectedDenoms: { number } = {}
local prankKind = ""
local prankBannerKey = ""
local prankHintKey = ""
local canFinishClean = false

-- 3D handheld scanner & visual helpers
local hiddenScannerOriginal: Model? = nil
local savedScannerTransparencies: { { Part: BasePart, Transparency: number, CastShadow: boolean } } = {}
local scannerClone: Model? = nil
local scannerRayAttachment: Attachment? = nil
local scannerEmitterOffset = Vector3.new(0, 0.165, -0.20)
local laserBeamPart: BasePart? = nil
local zapUntil = 0
local lastAimPos: Vector3? = nil
local hoverHighlight: Highlight? = nil
local currentHoverDenom: number? = nil

-- Minimal MoonMart HUD references
local screenGui: ScreenGui? = nil
local modalBtn: TextButton? = nil
local modeCard: Frame? = nil
local modeCardScale: UIScale? = nil
local modeCardMax: UISizeConstraint? = nil
local textStackMax: UISizeConstraint? = nil
local titleLbl: TextLabel? = nil
local subHintLbl: TextLabel? = nil
local exitBtn: TextButton? = nil
local exitBtnLbl: TextLabel? = nil
local statusBannerBox: Frame? = nil
local statusBannerLbl: TextLabel? = nil
local statusBannerMax: UISizeConstraint? = nil
local statusBannerLabelMax: UISizeConstraint? = nil
local prankSubtitleBox: Frame? = nil
local prankSubtitleLbl: TextLabel? = nil
local prankSubtitleMax: UISizeConstraint? = nil
local prankSubtitleLabelMax: UISizeConstraint? = nil
local pendingCheckoutData: { [string]: any }? = nil
local scanActionBar: Frame? = nil
local scanBarScale: UIScale? = nil
local finishCleanBtn: TextButton? = nil
local finishCleanLbl: TextLabel? = nil
local changeBar: Frame? = nil
local changeBarScale: UIScale? = nil
local undoBtn: TextButton? = nil
local undoBtnLbl: TextLabel? = nil
local clearBtn: TextButton? = nil
local clearBtnLbl: TextLabel? = nil
local confirmBtn: TextButton? = nil
local confirmBtnLbl: TextLabel? = nil
local drawerTagsLayer: Frame? = nil
local drawerTags: { DrawerTagRefs } = {}
local tooltipFrame: Frame? = nil
local tooltipLbl: TextLabel? = nil
local bannerToken = 0
local prevModalEnabled: boolean? = nil

local function updateResponsiveLayout()
	local gui = screenGui
	if not gui then
		return
	end
	local vp = gui.AbsoluteSize
	local vw, vh = vp.X, vp.Y
	if vw <= 0 or vh <= 0 then
		local cam = Workspace.CurrentCamera
		if cam then
			vw, vh = cam.ViewportSize.X, cam.ViewportSize.Y
		else
			vw, vh = 1280, 720
		end
	end

	local isCompact = (vw <= 920 or vh <= 460)
	local topInset = math.max(GuiService:GetGuiInset().Y, 36)
	local topY = if isCompact then (topInset + 4) else (topInset + 10)
	local edgePad = if isCompact then 10 else 18
	local headerScale = if isCompact then math.clamp(math.min(vw / 940, vh / 460), 0.72, 0.90) else 1

	local exitRightPad = if isCompact then 62 else 68
	local exitW = if exitBtn and exitBtn.AbsoluteSize.X > 0 then exitBtn.AbsoluteSize.X else 104
	local maxCardScreenW = math.max(200, vw - edgePad - exitRightPad - math.max(exitW, 92) - 10)
	local maxCardDesignW = math.floor(maxCardScreenW / headerScale)

	if modeCard then
		modeCard.Position = UDim2.fromOffset(edgePad, topY)
	end
	if modeCardScale then
		modeCardScale.Scale = headerScale
	end
	if modeCardMax then
		modeCardMax.MaxSize = Vector2.new(maxCardDesignW, 56)
	end
	if textStackMax then
		textStackMax.MaxSize = Vector2.new(math.max(140, maxCardDesignW - 36), 48)
	end
	if exitBtn then
		exitBtn.Position = UDim2.new(1, -exitRightPad, 0, topY)
	end

	local bannerTop = topY + math.ceil(50 * headerScale) + 6
	local maxBannerW = math.max(220, vw - edgePad * 2)
	if prankSubtitleBox then
		prankSubtitleBox.Position = UDim2.new(0.5, 0, 0, bannerTop)
	end
	if prankSubtitleMax then
		prankSubtitleMax.MaxSize = Vector2.new(maxBannerW, 80)
	end
	if prankSubtitleLabelMax then
		prankSubtitleLabelMax.MaxSize = Vector2.new(maxBannerW, 80)
	end
	local statusTop = if prankSubtitleBox and prankSubtitleBox.Visible
		then (bannerTop + math.max(36, math.ceil(prankSubtitleBox.AbsoluteSize.Y) + 6))
		else (if isCompact then bannerTop else topY)
	if statusBannerBox then
		statusBannerBox.Position = UDim2.new(0.5, 0, 0, statusTop)
	end
	if statusBannerMax then
		statusBannerMax.MaxSize = Vector2.new(maxBannerW, 80)
	end
	if statusBannerLabelMax then
		statusBannerLabelMax.MaxSize = Vector2.new(maxBannerW, 80)
	end

	local bottomOffset = if isCompact then -10 else -16
	local scanScaleVal = 1
	if scanActionBar then
		scanActionBar.Position = UDim2.new(0.5, 0, 1, bottomOffset)
		if scanBarScale then
			local curS = math.max(0.1, scanBarScale.Scale)
			local designW = if scanActionBar.AbsoluteSize.X > 0 then (scanActionBar.AbsoluteSize.X / curS) else 240
			scanScaleVal = math.clamp((vw - 24) / math.max(1, designW), 0.78, 1)
			scanBarScale.Scale = scanScaleVal
		end
	end

	local changeScaleVal = 1
	if changeBar then
		changeBar.Position = UDim2.new(0.5, 0, 1, bottomOffset)
		if changeBarScale then
			local curS = math.max(0.1, changeBarScale.Scale)
			local designW = if changeBar.AbsoluteSize.X > 0 then (changeBar.AbsoluteSize.X / curS) else 380
			changeScaleVal = math.clamp((vw - 24) / math.max(1, designW), 0.74, 1)
			changeBarScale.Scale = changeScaleVal
		end
	end
end

local function formatBaht(amount: number): string
	local n = math.max(0, math.floor(amount))
	local s = tostring(n)
	local rev = string.reverse(s):gsub("(%d%d%d)", "%1,")
	return `฿{string.reverse(rev):gsub("^,", "")}`
end

local function computeSelectedSum(): number
	local sum = 0
	for _, v in ipairs(selectedDenoms) do
		sum += v
	end
	return sum
end

local function setAuxHudHidden(hidden: boolean)
	if todoPaperController and todoPaperController.SetTemporarilyHidden then
		todoPaperController:SetTemporarilyHidden(hidden)
	end
	if rulebookController and rulebookController.SetHudTemporarilyHidden then
		rulebookController:SetHudTemporarilyHidden(hidden)
	end
	if equipmentViewController and equipmentViewController.SetTemporarilyHidden then
		equipmentViewController:SetTemporarilyHidden(hidden)
	end
	if atmosphereController and atmosphereController.SetDialogueDuck then
		atmosphereController:SetDialogueDuck(hidden)
	end
end

local function setCheckoutTouchModalLocked(locked: boolean)
	if locked then
		if prevModalEnabled == nil then
			prevModalEnabled = UserInputService.ModalEnabled
		end
		UserInputService.ModalEnabled = true
	else
		if prevModalEnabled ~= nil then
			UserInputService.ModalEnabled = prevModalEnabled
			prevModalEnabled = nil
		end
	end
end

local function translateOr(key: string, fallback: string, params: { [string]: any }?): string
	local val = i18n.Translate(key, params)
	return if val == key then fallback else val
end

local function clearHoverHighlight()
	if hoverHighlight then
		hoverHighlight.Adornee = nil
		hoverHighlight.Enabled = false
	end
	currentHoverDenom = nil
	if tooltipFrame then
		tooltipFrame.Visible = false
	end
end

local function cleanupScannerVisuals()
	if scannerClone then
		scannerClone:Destroy()
		scannerClone = nil
	end
	scannerRayAttachment = nil
	if laserBeamPart then
		laserBeamPart:Destroy()
		laserBeamPart = nil
	end
	for _, rec in ipairs(savedScannerTransparencies) do
		if rec.Part and rec.Part.Parent then
			rec.Part.Transparency = rec.Transparency
			rec.Part.CastShadow = rec.CastShadow
		end
	end
	table.clear(savedScannerTransparencies)
	hiddenScannerOriginal = nil
	lastAimPos = nil
end

local function findStationModel(): Model?
	local map = Workspace:FindFirstChild("MoonMartGreybox")
	local props = map and map:FindFirstChild("InteriorProps")
	local station = props and props:FindFirstChild("CashierCounter_Station")
	return if station and station:IsA("Model") then station else nil
end

local function ensureTrayQueryEnabled(laneIdx: number): Model?
	local station = findStationModel()
	if not station then
		return nil
	end
	local posName = if laneIdx == 2 then "POS_Dual_Right" else "POS_Dual_Left"
	local posModel = station:FindFirstChild(posName)
	local tray = posModel and posModel:FindFirstChild("CashDrawerTray")
	if tray and tray:IsA("Model") then
		for _, desc in ipairs(tray:GetDescendants()) do
			if desc:IsA("BasePart") then
				local n = desc.Name
				local isCashTarget = string.sub(n, 1, 13) == "BanknoteStack"
					or string.sub(n, 1, 14) == "BanknoteTopFan"
					or string.sub(n, 1, 9) == "NoteStrap"
					or string.sub(n, 1, 5) == "Coins"
					or string.sub(n, 1, 9) == "CoinScoop"
				desc.CanQuery = isCashTarget
			end
		end
		return tray
	end
	return nil
end

local function spawnScannerVisuals(laneIdx: number)
	cleanupScannerVisuals()
	local laneDef = StoreNavigationGraph.CashierLanes[laneIdx] or StoreNavigationGraph.CashierLanes[1]
	lastAimPos = laneDef.DropPos + Vector3.new(0, 0.25, 0)

	-- Hide the resting cradle scanner so it feels picked up into the clerk's hand
	local station = findStationModel()
	local posName = if laneIdx == 2 then "POS_Dual_Right" else "POS_Dual_Left"
	local posModel = station and station:FindFirstChild(posName)
	local cradleScanner = posModel and posModel:FindFirstChild("CounterHandheldScanner")
	if cradleScanner and cradleScanner:IsA("Model") then
		hiddenScannerOriginal = cradleScanner
		for _, desc in ipairs(cradleScanner:GetDescendants()) do
			if desc:IsA("BasePart") then
				table.insert(savedScannerTransparencies, {
					Part = desc,
					Transparency = desc.Transparency,
					CastShadow = desc.CastShadow,
				})
				desc.Transparency = 1
				desc.CastShadow = false
			end
		end
	end

	-- Clone the sculpted Blender tool_barcode_scanner template from ReplicatedStorage
	local eqFolder = ReplicatedStorage:FindFirstChild("EquipmentModels")
	local tmpl = eqFolder and eqFolder:FindFirstChild("BarcodeScanner")
	local gun: Model
	if tmpl and tmpl:IsA("Model") and tmpl.PrimaryPart then
		gun = tmpl:Clone()
		gun.Name = "ActiveHandheldScanner"
		gun:ScaleTo(gun:GetScale() * HANDHELD_SCAN_SCALE)
		for _, desc in ipairs(gun:GetDescendants()) do
			if desc:IsA("BasePart") then
				desc.Anchored = true
				desc.CanCollide = false
				desc.CanTouch = false
				desc.CanQuery = false
				desc.CastShadow = false
			end
		end

		local rayAtt = gun:FindFirstChild("ScanRayOrigin", true)
		if rayAtt and rayAtt:IsA("Attachment") then
			scannerRayAttachment = rayAtt
			scannerEmitterOffset = rayAtt.Position
			local glow = Instance.new("PointLight")
			glow.Name = "ScanLaserGlow"
			glow.Color = Color3.fromRGB(255, 58, 66)
			glow.Brightness = 0.65
			glow.Range = 2.2
			glow.Shadows = false
			glow.Parent = rayAtt
		else
			scannerRayAttachment = nil
			scannerEmitterOffset = Vector3.new(0, 0.165, -0.20)
		end
	else
		-- Minimal safety fallback if template is missing
		gun = Instance.new("Model")
		gun.Name = "ActiveHandheldScanner"
		local p = Instance.new("Part")
		p.Name = "Handle"
		p.Size = Vector3.new(0.18, 0.22, 0.42)
		p.Color = Color3.fromRGB(28, 30, 34)
		p.Material = Enum.Material.SmoothPlastic
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CastShadow = false
		p.Parent = gun
		gun.PrimaryPart = p
		scannerEmitterOffset = Vector3.new(0, 0.04, -0.21)
	end

	gun.Parent = Workspace
	scannerClone = gun

	local laser = Instance.new("Part")
	laser.Name = "ScannerLaserBeam"
	laser.Material = Enum.Material.Neon
	laser.Color = Color3.fromRGB(255, 44, 52)
	laser.Transparency = 0.24
	laser.Anchored = true
	laser.CanCollide = false
	laser.CanQuery = false
	laser.CastShadow = false
	laser.Size = Vector3.new(0.022, 0.022, 1)
	laser.Parent = Workspace
	laserBeamPart = laser
end

local function resolveCounterProductFromInstance(inst: Instance?): (Model?, number?)
	local cur: Instance? = inst
	while cur and cur ~= Workspace do
		if cur:IsA("Model") and cur:GetAttribute("CheckoutRuntimeId") == activeRuntimeId then
			local idx = tonumber(cur:GetAttribute("CheckoutItemIndex"))
			local already = cur:GetAttribute("CheckoutScanned") == true
			if idx and not already and not scannedSet[idx] then
				return cur, idx
			end
			return nil, nil
		end
		cur = cur.Parent
	end
	return nil, nil
end

local function resolveCashPartDenomination(part: BasePart): (number?, Instance?)
	local n = part.Name
	local noteIdx = string.match(n, "^BanknoteStack_(%d+)$")
		or string.match(n, "^BanknoteTopFan_(%d+)$")
		or string.match(n, "^NoteStrap_(%d+)$")
	if noteIdx then
		local idxNum = tonumber(noteIdx)
		local val = if idxNum then BANKNOTE_DENOMS[idxNum] else nil
		if val and part.Parent then
			local highlightTarget = part.Parent:FindFirstChild(`BanknoteStack_{idxNum}`) or part
			return val, highlightTarget
		end
	end

	local coinIdx = string.match(n, "^Coins_(%d+)_")
		or string.match(n, "^CoinScoopBase_(%d+)$")
		or string.match(n, "^CoinScoopRamp_(%d+)$")
	if coinIdx then
		local idxNum = tonumber(coinIdx)
		local val = if idxNum then COIN_DENOMS[idxNum] else nil
		if val then
			return val, part
		end
	end

	return nil, nil
end

local function updateDrawerTagPositions()
	if not drawerTagsLayer then
		return
	end
	local show = activeMode == "Change"
	drawerTagsLayer.Visible = show
	if not show then
		for _, rec in ipairs(drawerTags) do
			rec.Container.Visible = false
		end
		return
	end
	local cam = Workspace.CurrentCamera
	if not cam then
		for _, rec in ipairs(drawerTags) do
			rec.Container.Visible = false
		end
		return
	end
	local vh = if screenGui and screenGui.AbsoluteSize.Y > 0
		then screenGui.AbsoluteSize.Y
		else cam.ViewportSize.Y
	local tagScale = math.clamp(vh / 720, 0.55, 1)
	local halfH = (24 * tagScale) * 0.5
	local maxCenterY = math.huge
	if changeBar and changeBar.Visible and changeBar.AbsoluteSize.Y > 0 then
		local barTopY = changeBar.AbsolutePosition.Y + GuiService:GetGuiInset().Y
		maxCenterY = math.floor(barTopY - halfH - 4)
	end
	for _, rec in ipairs(drawerTags) do
		if rec.Enabled and rec.Target and rec.Target.Parent then
			local offset = if rec.Spec.Kind == "Note"
				then Vector3.new(0, 0.09, -0.04)
				else Vector3.new(0, 0.11, -0.02)
			local vp, onScreen = cam:WorldToViewportPoint(rec.Target.Position + offset)
			if onScreen and vp.Z > 0 then
				local py = math.min(math.round(vp.Y), maxCenterY)
				rec.Container.Position = UDim2.fromOffset(math.round(vp.X), py)
				rec.Scale.Scale = tagScale
				rec.Container.Visible = true
			else
				rec.Container.Visible = false
			end
		else
			rec.Container.Visible = false
		end
	end
end

local function syncDrawerTagTargets(laneIdx: number, enabled: boolean)
	local tray = if enabled then ensureTrayQueryEnabled(laneIdx) else nil
	for _, rec in ipairs(drawerTags) do
		if not enabled or not tray then
			rec.Enabled = false
			rec.Target = nil
		else
			local prefix = if rec.Spec.Kind == "Note" then "BanknoteStack_" else "CoinScoopBase_"
			local target = tray:FindFirstChild(`{prefix}{rec.Spec.SlotIndex}`)
			if not target and rec.Spec.Kind == "Coin" then
				target = tray:FindFirstChild(`Coins_{rec.Spec.SlotIndex}_1`)
			end
			if target and target:IsA("BasePart") then
				rec.Target = target
				rec.Enabled = true
			else
				rec.Target = nil
				rec.Enabled = false
			end
		end
	end
	updateDrawerTagPositions()
end

local function refreshHud()
	if not screenGui then
		return
	end
	local isOpen = activeMode ~= "None"
	screenGui.Enabled = isOpen
	if modalBtn then
		modalBtn.Visible = isOpen
	end
	if not isOpen then
		syncDrawerTagTargets(activeLane, false)
		return
	end

	local custTitle = if customerNameKey ~= "" then i18n.Translate(customerNameKey) else ""
	if exitBtnLbl then
		exitBtnLbl.Text = i18n.Translate("checkout.exit_btn")
	end

	if activeMode == "Scan" then
		syncDrawerTagTargets(activeLane, false)
		if titleLbl then
			local base = i18n.Translate("checkout.scan_title", { lane = tostring(activeLane) })
			titleLbl.Text = if custTitle ~= "" then `{base} · {custTitle}` else base
		end
		if subHintLbl then
			subHintLbl.Text = if prankHintKey ~= ""
				then i18n.Translate(prankHintKey)
				else i18n.Translate("checkout.scan_hint")
		end
		if prankSubtitleBox then
			prankSubtitleBox.Visible = false
		end
		if scanActionBar then
			scanActionBar.Visible = canFinishClean
		end
		if finishCleanLbl then
			finishCleanLbl.Text = i18n.Translate("checkout.prank_kid_finish_clean")
		end
		if changeBar then
			changeBar.Visible = false
		end
	elseif activeMode == "Change" then
		syncDrawerTagTargets(activeLane, true)
		local given = computeSelectedSum()
		if titleLbl then
			local base = i18n.Translate("checkout.change_title", { lane = tostring(activeLane) })
			titleLbl.Text = if custTitle ~= "" then `{base} · {custTitle}` else base
		end
		if subHintLbl then
			if prankHintKey ~= "" then
				subHintLbl.Text = i18n.Translate(prankHintKey)
			else
				subHintLbl.Text = if hideChangeDue
					then i18n.Translate("checkout.change_hint_hardcore")
					else i18n.Translate("checkout.change_hint")
			end
		end
		if prankSubtitleLbl and prankSubtitleBox then
			if prankBannerKey ~= "" then
				prankSubtitleLbl.Text = i18n.Translate(prankBannerKey)
				prankSubtitleBox.Visible = true
			else
				prankSubtitleBox.Visible = false
			end
		end
		if scanActionBar then
			scanActionBar.Visible = false
		end
		if changeBar then
			changeBar.Visible = true
		end
		local noteShort = translateOr("checkout.note_short", "Note")
		local coinShort = translateOr("checkout.coin_short", "Coin")
		for _, rec in ipairs(drawerTags) do
			rec.KindLabel.Text = if rec.Spec.Kind == "Note" then noteShort else coinShort
		end
		local hasSelection = #selectedDenoms > 0
		if undoBtn and undoBtnLbl then
			undoBtnLbl.Text = i18n.Translate("checkout.undo_btn")
			undoBtn.Active = hasSelection
			undoBtnLbl.TextTransparency = if hasSelection then 0 else 0.55
		end
		if clearBtn and clearBtnLbl then
			clearBtnLbl.Text = i18n.Translate("checkout.clear_btn")
			clearBtn.Active = hasSelection
			clearBtnLbl.TextTransparency = if hasSelection then 0 else 0.55
		end
		if confirmBtn and confirmBtnLbl then
			confirmBtnLbl.Text = i18n.Translate("checkout.confirm_change_btn", { amount = tostring(given) })
			local allOneBaht = true
			if prankKind == "GrannyCoin" then
				for _, v in ipairs(selectedDenoms) do
					if v ~= 1 then
						allOneBaht = false
						break
					end
				end
			end
			local exactMatch = not hideChangeDue and given == changeDueBaht and given > 0 and allOneBaht
			confirmBtn.BackgroundColor3 = if exactMatch then Color3.fromRGB(224, 238, 214) else Theme.Color.DutyPaper
		end
	end
	updateResponsiveLayout()
end

local function showStatusBanner(msg: string, duration: number)
	if not statusBannerLbl or not statusBannerBox then
		return
	end
	bannerToken += 1
	local myToken = bannerToken
	statusBannerLbl.Text = msg
	statusBannerBox.Visible = true
	updateResponsiveLayout()
	task.delay(duration, function()
		if bannerToken == myToken and statusBannerBox then
			statusBannerBox.Visible = false
		end
	end)
end

local function pushChangePreviewToServer()
	if activeMode ~= "Change" or activeRuntimeId == "" then
		return
	end
	Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireServer({
		Action = "SyncChangePreview",
		RuntimeId = activeRuntimeId,
		GivenBaht = computeSelectedSum(),
	})
end

-- handoff (docs/22 E): the sale goes on in a dialogue, so the HUD stays hidden and the camera stays put for the
-- dialogue to take over; if no dialogue has opened after HANDOFF_SECONDS, everything comes back as on a normal close.
local HANDOFF_SECONDS = 0.6
local handoffToken = 0

function CounterCheckoutController:Close(notifyAbort: boolean, handoff: boolean?)
	if activeMode == "None" then
		return
	end
	local closingId = activeRuntimeId
	activeMode = "None"
	activeRuntimeId = ""
	customerNameKey = ""
	prankKind = ""
	prankBannerKey = ""
	prankHintKey = ""
	canFinishClean = false
	table.clear(scannedSet)
	table.clear(pendingScanAt)
	table.clear(selectedDenoms)

	clearHoverHighlight()
	cleanupScannerVisuals()
	syncDrawerTagTargets(activeLane, false)
	if statusBannerBox then
		statusBannerBox.Visible = false
	end
	if prankSubtitleBox then
		prankSubtitleBox.Visible = false
	end
	if scanActionBar then
		scanActionBar.Visible = false
	end
	refreshHud()
	local function dialogIsOpen(): boolean
		return interactableUIController ~= nil
			and interactableUIController.IsDialogOpen ~= nil
			and interactableUIController:IsDialogOpen()
	end
	handoffToken += 1
	setCheckoutTouchModalLocked(false)
	if not dialogIsOpen() then
		ProximityPromptService.Enabled = true
		if handoff == true then
			if cameraController and cameraController.HoldForHandoff then
				cameraController:HoldForHandoff()
			end
			local token = handoffToken
			task.delay(HANDOFF_SECONDS, function()
				if token ~= handoffToken or activeMode ~= "None" or dialogIsOpen() then
					return
				end
				setAuxHudHidden(false)
				if cameraController and cameraController.StopCounterCheckoutZoom then
					cameraController:StopCounterCheckoutZoom()
				end
			end)
		else
			setAuxHudHidden(false)
			if cameraController and cameraController.StopCounterCheckoutZoom then
				cameraController:StopCounterCheckoutZoom()
			end
		end
	end
	if notifyAbort and closingId ~= "" then
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireServer({
			Action = "AbortCounter",
			RuntimeId = closingId,
		})
	end
end

local function openScanSession(data: { [string]: any })
	if interactableUIController and interactableUIController.IsDialogOpen and interactableUIController:IsDialogOpen() then
		interactableUIController:CloseCustomerDialog(false, true)
	end
	handoffToken += 1
	activeMode = "Scan"
	activeRuntimeId = tostring(data.RuntimeId or "")
	activeLane = math.clamp(tonumber(data.LaneIndex) or 1, 1, 2)
	customerNameKey = tostring(data.CustomerNameKey or "")
	expectedCount = math.max(1, math.floor(tonumber(data.ExpectedCount) or 1))
	prankKind = tostring(data.PrankKind or "")
	prankBannerKey = ""
	prankHintKey = tostring(data.PrankHintKey or "")
	canFinishClean = data.CanFinishClean == true
	table.clear(scannedSet)
	table.clear(pendingScanAt)
	table.clear(selectedDenoms)

	if type(data.ScannedIndices) == "table" then
		for _, v in ipairs(data.ScannedIndices) do
			local idx = tonumber(v)
			if idx then
				scannedSet[idx] = true
			end
		end
	end

	clearHoverHighlight()
	spawnScannerVisuals(activeLane)
	ProximityPromptService.Enabled = false
	setCheckoutTouchModalLocked(true)
	setAuxHudHidden(true)
	if statusBannerBox then
		statusBannerBox.Visible = false
	end
	refreshHud()
	if cameraController and cameraController.StartCounterCheckoutZoom then
		cameraController:StartCounterCheckoutZoom(activeLane, "Scan")
	end
end

local function openChangeSession(data: { [string]: any })
	if interactableUIController and interactableUIController.IsDialogOpen and interactableUIController:IsDialogOpen() then
		interactableUIController:CloseCustomerDialog(false, true)
	end
	handoffToken += 1
	activeMode = "Change"
	activeRuntimeId = tostring(data.RuntimeId or "")
	activeLane = math.clamp(tonumber(data.LaneIndex) or 1, 1, 2)
	customerNameKey = tostring(data.CustomerNameKey or "")
	orderTotalBaht = math.floor(tonumber(data.TotalBaht) or 0)
	receivedBaht = math.floor(tonumber(data.ReceivedBaht) or 0)
	changeDueBaht = math.floor(tonumber(data.ChangeDueBaht) or 0)
	hideChangeDue = data.HideChangeDue == true
	prankKind = tostring(data.PrankKind or "")
	prankBannerKey = tostring(data.PrankBannerKey or "")
	prankHintKey = tostring(data.PrankHintKey or "")
	canFinishClean = false
	table.clear(selectedDenoms)
	table.clear(pendingScanAt)

	clearHoverHighlight()
	cleanupScannerVisuals()
	ensureTrayQueryEnabled(activeLane)
	ProximityPromptService.Enabled = false
	setCheckoutTouchModalLocked(true)
	setAuxHudHidden(true)
	if statusBannerBox then
		statusBannerBox.Visible = false
	end
	refreshHud()
	if cameraController and cameraController.StartCounterCheckoutZoom then
		cameraController:StartCounterCheckoutZoom(activeLane, "Change")
	end
end

local function selectDenomination(denom: number)
	if activeMode ~= "Change" or denom <= 0 then
		return
	end
	table.insert(selectedDenoms, denom)
	if atmosphereController and atmosphereController.PlaySfx then
		local laneDef = StoreNavigationGraph.CashierLanes[activeLane] or StoreNavigationGraph.CashierLanes[1]
		if denom <= 10 then
			atmosphereController:PlaySfx("SfxCoinClink", laneDef.ScannerPos, 0.96 + math.random() * 0.10, nil, 0.38)
		else
			atmosphereController:PlaySfx("SfxBanknoteSnap", laneDef.ScannerPos, 0.96 + math.random() * 0.08, nil, 0.36)
		end
	end
	refreshHud()
	pushChangePreviewToServer()
end

local function makePaperKey(
	parent: Instance,
	name: string,
	textColor: Color3,
	layoutOrder: number,
	baseColor: Color3?,
	padX: number?
): (TextButton, TextLabel)
	local bgCol = baseColor or Theme.Color.StripPaper
	local hPad = padX or 14

	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.LayoutOrder = layoutOrder
	btn.AutomaticSize = Enum.AutomaticSize.X
	btn.Size = UDim2.fromOffset(Theme.MinTouchTarget, Theme.MinTouchTarget)
	btn.BackgroundColor3 = bgCol
	btn.BackgroundTransparency = if baseColor then 0 else Theme.Alpha.Paper
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.Text = ""
	btn.ZIndex = 24
	btn.Parent = parent
	Theme.Corner(btn, if baseColor then 3 else 2)
	if not baseColor then
		Theme.Stroke(btn, Theme.Color.Ballpoint, 1, 0.72)
	end
	Theme.SketchBorder(btn, Theme.Color.Ballpoint, if baseColor then 0.22 else 0.24, 25, 0)

	local lbl = Instance.new("TextLabel")
	lbl.Name = "Label"
	lbl.AutomaticSize = Enum.AutomaticSize.X
	lbl.Size = UDim2.fromOffset(0, Theme.MinTouchTarget)
	lbl.BackgroundTransparency = 1
	lbl.Font = Theme.Font.Printed
	lbl.TextSize = Theme.TextSize.Label
	lbl.TextColor3 = textColor
	lbl.Text = ""
	lbl.ZIndex = 24
	lbl.Parent = btn
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, hPad)
	pad.PaddingRight = UDim.new(0, hPad)
	pad.Parent = lbl

	btn.MouseEnter:Connect(function()
		btn.BackgroundColor3 = Theme.Color.PaperShade
	end)
	btn.MouseLeave:Connect(function()
		if name == "ConfirmBtn" and activeMode == "Change" then
			refreshHud()
		else
			btn.BackgroundColor3 = bgCol
		end
	end)
	return btn, lbl
end

local function buildUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "CounterCheckoutGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 22
	gui.Enabled = false
	gui.Parent = pg
	screenGui = gui

	local modal = Instance.new("TextButton")
	modal.Name = "CounterCursorModal"
	modal.Size = UDim2.fromOffset(1, 1)
	modal.BackgroundTransparency = 1
	modal.Text = ""
	modal.Modal = true
	modal.Visible = false
	modal.Parent = gui
	modalBtn = modal

	local topInset = math.max(GuiService:GetGuiInset().Y, 36)
	local topY = topInset + 10

	-- Top-left compact duty-paper mode tag (uncluttered; leaves center 3D POS & items wide open)
	local card = Instance.new("Frame")
	card.Name = "CheckoutModeTag"
	card.Position = UDim2.fromOffset(18, topY)
	card.AutomaticSize = Enum.AutomaticSize.X
	card.Size = UDim2.fromOffset(0, 50)
	card.BackgroundColor3 = Theme.Color.DutyPaper
	card.BackgroundTransparency = Theme.Alpha.Paper
	card.BorderSizePixel = 0
	card.ClipsDescendants = true
	card.ZIndex = 22
	card.Parent = gui
	Theme.Corner(card, 2)
	Theme.Stroke(card, Theme.Color.Ballpoint, 1, 0.72)
	Theme.SketchBorder(card, Theme.Color.Ballpoint, 0.22, 24, 0)
	modeCard = card

	local cScale = Instance.new("UIScale")
	cScale.Name = "ModeCardScale"
	cScale.Scale = 1
	cScale.Parent = card
	modeCardScale = cScale

	local cMax = Instance.new("UISizeConstraint")
	cMax.MaxSize = Vector2.new(900, 56)
	cMax.Parent = card
	modeCardMax = cMax

	local accent = Instance.new("Frame")
	accent.Name = "AmberBar"
	accent.Size = UDim2.new(0, 3, 1, -12)
	accent.Position = UDim2.fromOffset(8, 6)
	accent.BackgroundColor3 = Theme.Color.SignAmber
	accent.BorderSizePixel = 0
	accent.ZIndex = 23
	accent.Parent = card

	local infoCol = Instance.new("Frame")
	infoCol.Name = "InfoCol"
	infoCol.AutomaticSize = Enum.AutomaticSize.X
	infoCol.Size = UDim2.new(0, 0, 1, 0)
	infoCol.Position = UDim2.fromOffset(18, 0)
	infoCol.BackgroundTransparency = 1
	infoCol.ZIndex = 23
	infoCol.Parent = card
	local rowPad = Instance.new("UIPadding")
	rowPad.PaddingRight = UDim.new(0, 14)
	rowPad.Parent = infoCol
	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Padding = UDim.new(0, 12)
	rowLayout.Parent = infoCol

	local textStack = Instance.new("Frame")
	textStack.Name = "TextStack"
	textStack.LayoutOrder = 1
	textStack.AutomaticSize = Enum.AutomaticSize.X
	textStack.Size = UDim2.new(0, 0, 1, -8)
	textStack.BackgroundTransparency = 1
	textStack.ClipsDescendants = true
	textStack.ZIndex = 23
	textStack.Parent = infoCol
	local tsMax = Instance.new("UISizeConstraint")
	tsMax.MaxSize = Vector2.new(720, 48)
	tsMax.Parent = textStack
	textStackMax = tsMax
	local stackLayout = Instance.new("UIListLayout")
	stackLayout.FillDirection = Enum.FillDirection.Vertical
	stackLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	stackLayout.SortOrder = Enum.SortOrder.LayoutOrder
	stackLayout.Parent = textStack

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.LayoutOrder = 1
	title.AutomaticSize = Enum.AutomaticSize.X
	title.Size = UDim2.fromOffset(0, 22)
	title.BackgroundTransparency = 1
	title.Font = Theme.Font.Printed
	title.TextSize = Theme.TextSize.Label
	title.TextColor3 = Theme.Color.Ballpoint
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.ZIndex = 23
	title.Parent = textStack
	titleLbl = title

	local sub = Instance.new("TextLabel")
	sub.Name = "SubHint"
	sub.LayoutOrder = 2
	sub.AutomaticSize = Enum.AutomaticSize.X
	sub.Size = UDim2.fromOffset(0, 18)
	sub.BackgroundTransparency = 1
	sub.Font = Theme.Font.Hand
	sub.TextSize = Theme.TextSize.Body
	sub.TextColor3 = Theme.Color.PaperInkMuted
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.TextTruncate = Enum.TextTruncate.AtEnd
	sub.ZIndex = 23
	sub.Parent = textStack
	subHintLbl = sub

	-- Top-right compact Exit paper tag ([Esc] / Exit) — shifted left of the mute icon, >= 44px touch target
	local exit, exitLbl = makePaperKey(gui, "ExitBtn", Theme.Color.DriedBlood, 99)
	exit.AnchorPoint = Vector2.new(1, 0)
	exit.Position = UDim2.new(1, -68, 0, topY)
	exit.Size = UDim2.fromOffset(Theme.MinTouchTarget, Theme.MinTouchTarget)
	TouchTap.Bind(exit, function()
		CounterCheckoutController:Close(true)
	end)
	exitBtn = exit
	exitBtnLbl = exitLbl

	-- Customer wrong-change banner (unpadded Frame holds SketchBorder cleanly; never obscures drawer/POS)
	local bannerBox = Instance.new("Frame")
	bannerBox.Name = "StatusBannerBox"
	bannerBox.AnchorPoint = Vector2.new(0.5, 0)
	bannerBox.Position = UDim2.new(0.5, 0, 0, topY)
	bannerBox.AutomaticSize = Enum.AutomaticSize.XY
	bannerBox.Size = UDim2.fromOffset(0, 0)
	bannerBox.BackgroundColor3 = Theme.Color.StripPaper
	bannerBox.BackgroundTransparency = Theme.Alpha.Paper
	bannerBox.BorderSizePixel = 0
	bannerBox.Visible = false
	bannerBox.ZIndex = 25
	bannerBox.Parent = gui
	local bnMax = Instance.new("UISizeConstraint")
	bnMax.MaxSize = Vector2.new(640, 80)
	bnMax.Parent = bannerBox
	statusBannerMax = bnMax
	Theme.Corner(bannerBox, 2)
	Theme.Stroke(bannerBox, Theme.Color.DriedBlood, 1.4, 0.35)
	Theme.SketchBorder(bannerBox, Theme.Color.DriedBlood, 0.22, 26, 0)
	statusBannerBox = bannerBox

	local banner = Instance.new("TextLabel")
	banner.Name = "StatusBanner"
	banner.AutomaticSize = Enum.AutomaticSize.XY
	banner.Size = UDim2.fromOffset(0, 0)
	banner.BackgroundTransparency = 1
	banner.BorderSizePixel = 0
	banner.Font = Theme.Font.Hand
	banner.TextSize = Theme.TextSize.Body
	banner.TextColor3 = Theme.Color.DriedBlood
	banner.TextWrapped = true
	banner.ZIndex = 25
	banner.Parent = bannerBox
	local bnLblMax = Instance.new("UISizeConstraint")
	bnLblMax.MaxSize = Vector2.new(640, 80)
	bnLblMax.Parent = banner
	statusBannerLabelMax = bnLblMax
	local bnPad = Instance.new("UIPadding")
	bnPad.PaddingLeft = UDim.new(0, 14)
	bnPad.PaddingRight = UDim.new(0, 14)
	bnPad.PaddingTop = UDim.new(0, 7)
	bnPad.PaddingBottom = UDim.new(0, 7)
	bnPad.Parent = banner
	statusBannerLbl = banner

	-- Persistent subtle paper speech pill for Granny's ฿1-coin demand during Change Mode
	local pSubBox = Instance.new("Frame")
	pSubBox.Name = "PrankSubtitleBox"
	pSubBox.AnchorPoint = Vector2.new(0.5, 0)
	pSubBox.Position = UDim2.new(0.5, 0, 0, topY + 56)
	pSubBox.AutomaticSize = Enum.AutomaticSize.XY
	pSubBox.Size = UDim2.fromOffset(0, 0)
	pSubBox.BackgroundColor3 = Theme.Color.StripPaper
	pSubBox.BackgroundTransparency = Theme.Alpha.Paper
	pSubBox.BorderSizePixel = 0
	pSubBox.Visible = false
	pSubBox.ZIndex = 24
	pSubBox.Parent = gui
	local psMax = Instance.new("UISizeConstraint")
	psMax.MaxSize = Vector2.new(640, 80)
	psMax.Parent = pSubBox
	prankSubtitleMax = psMax
	Theme.Corner(pSubBox, 2)
	Theme.Stroke(pSubBox, Theme.Color.SignAmber, 1.4, 0.15)
	Theme.SketchBorder(pSubBox, Theme.Color.Ballpoint, 0.24, 25, 0)
	prankSubtitleBox = pSubBox

	local pSub = Instance.new("TextLabel")
	pSub.Name = "PrankSubtitleBanner"
	pSub.AutomaticSize = Enum.AutomaticSize.XY
	pSub.Size = UDim2.fromOffset(0, 0)
	pSub.BackgroundTransparency = 1
	pSub.BorderSizePixel = 0
	pSub.Font = Theme.Font.Hand
	pSub.TextSize = Theme.TextSize.Body
	pSub.TextColor3 = Theme.Color.Ballpoint
	pSub.TextWrapped = true
	pSub.ZIndex = 24
	pSub.Parent = pSubBox
	local psLblMax = Instance.new("UISizeConstraint")
	psLblMax.MaxSize = Vector2.new(640, 80)
	psLblMax.Parent = pSub
	prankSubtitleLabelMax = psLblMax
	local psPad = Instance.new("UIPadding")
	psPad.PaddingLeft = UDim.new(0, 14)
	psPad.PaddingRight = UDim.new(0, 14)
	psPad.PaddingTop = UDim.new(0, 6)
	psPad.PaddingBottom = UDim.new(0, 6)
	psPad.Parent = pSub
	prankSubtitleLbl = pSub

	-- Bottom-center compact finish tray for TrickKid Scan Mode once all real items are scanned
	local sBar = Instance.new("Frame")
	sBar.Name = "ScanActionBar"
	sBar.AnchorPoint = Vector2.new(0.5, 1)
	sBar.Position = UDim2.new(0.5, 0, 1, -16)
	sBar.AutomaticSize = Enum.AutomaticSize.X
	sBar.Size = UDim2.fromOffset(0, 56)
	sBar.BackgroundColor3 = Theme.Color.Cream
	sBar.BackgroundTransparency = Theme.Alpha.Paper
	sBar.BorderSizePixel = 0
	sBar.Visible = false
	sBar.ZIndex = 23
	sBar.Parent = gui
	Theme.Corner(sBar, 2)
	Theme.Stroke(sBar, Theme.Color.Ballpoint, 1, 0.72)
	Theme.SketchBorder(sBar, Theme.Color.Ballpoint, 0.24, 24, 0)
	local sScale = Instance.new("UIScale")
	sScale.Name = "ScanBarScale"
	sScale.Scale = 1
	sScale.Parent = sBar
	scanBarScale = sScale
	local sBarInner = Instance.new("Frame")
	sBarInner.Name = "Content"
	sBarInner.AutomaticSize = Enum.AutomaticSize.X
	sBarInner.Size = UDim2.fromOffset(0, 56)
	sBarInner.BackgroundTransparency = 1
	sBarInner.ZIndex = 23
	sBarInner.Parent = sBar
	local sBarPad = Instance.new("UIPadding")
	sBarPad.PaddingLeft = UDim.new(0, 8)
	sBarPad.PaddingRight = UDim.new(0, 8)
	sBarPad.Parent = sBarInner
	local sBarLayout = Instance.new("UIListLayout")
	sBarLayout.FillDirection = Enum.FillDirection.Horizontal
	sBarLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	sBarLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	sBarLayout.SortOrder = Enum.SortOrder.LayoutOrder
	sBarLayout.Parent = sBarInner
	scanActionBar = sBar

	local finBtn, finLbl = makePaperKey(sBarInner, "FinishCleanScanBtn", Theme.Color.Ballpoint, 1, Theme.Color.DutyPaper, 16)
	finBtn.Size = UDim2.fromOffset(180, Theme.MinTouchTarget)
	TouchTap.Bind(finBtn, function()
		if activeMode ~= "Scan" or not canFinishClean or activeRuntimeId == "" then
			return
		end
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireServer({
			Action = "FinishCleanScan",
			RuntimeId = activeRuntimeId,
		})
	end)
	finishCleanBtn = finBtn
	finishCleanLbl = finLbl

	-- Bottom-center compact action tray for Change Mode
	local bar = Instance.new("Frame")
	bar.Name = "ChangeActionBar"
	bar.AnchorPoint = Vector2.new(0.5, 1)
	bar.Position = UDim2.new(0.5, 0, 1, -16)
	bar.AutomaticSize = Enum.AutomaticSize.X
	bar.Size = UDim2.fromOffset(0, 56)
	bar.BackgroundColor3 = Theme.Color.Cream
	bar.BackgroundTransparency = Theme.Alpha.Paper
	bar.BorderSizePixel = 0
	bar.Visible = false
	bar.ZIndex = 23
	bar.Active = true
	bar.Parent = gui
	Theme.Corner(bar, 2)
	Theme.Stroke(bar, Theme.Color.Ballpoint, 1, 0.72)
	Theme.SketchBorder(bar, Theme.Color.Ballpoint, 0.24, 24, 0)
	local cBarScale = Instance.new("UIScale")
	cBarScale.Name = "ChangeBarScale"
	cBarScale.Scale = 1
	cBarScale.Parent = bar
	changeBarScale = cBarScale
	local barInner = Instance.new("Frame")
	barInner.Name = "Content"
	barInner.AutomaticSize = Enum.AutomaticSize.X
	barInner.Size = UDim2.fromOffset(0, 56)
	barInner.BackgroundTransparency = 1
	barInner.ZIndex = 23
	barInner.Parent = bar
	local barPad = Instance.new("UIPadding")
	barPad.PaddingLeft = UDim.new(0, 8)
	barPad.PaddingRight = UDim.new(0, 8)
	barPad.Parent = barInner
	local barLayout = Instance.new("UIListLayout")
	barLayout.FillDirection = Enum.FillDirection.Horizontal
	barLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	barLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	barLayout.Padding = UDim.new(0, 8)
	barLayout.SortOrder = Enum.SortOrder.LayoutOrder
	barLayout.Parent = barInner
	changeBar = bar

	local uBtn, uLbl = makePaperKey(barInner, "UndoBtn", Theme.Color.Ballpoint, 1)
	TouchTap.Bind(uBtn, function()
		if activeMode ~= "Change" or #selectedDenoms == 0 then
			return
		end
		table.remove(selectedDenoms)
		refreshHud()
		pushChangePreviewToServer()
	end)
	undoBtn = uBtn
	undoBtnLbl = uLbl

	local cBtn, cLbl = makePaperKey(barInner, "ClearBtn", Theme.Color.DriedBlood, 2)
	TouchTap.Bind(cBtn, function()
		if activeMode ~= "Change" or #selectedDenoms == 0 then
			return
		end
		table.clear(selectedDenoms)
		refreshHud()
		pushChangePreviewToServer()
	end)
	clearBtn = cBtn
	clearBtnLbl = cLbl

	-- Warm DutyPaper slip confirm button (immediate single tap on iPad/Mobile & PC)
	local okBtn, okLbl = makePaperKey(barInner, "ConfirmBtn", Theme.Color.Ballpoint, 3, Theme.Color.DutyPaper, 16)
	okBtn.Size = UDim2.fromOffset(140, Theme.MinTouchTarget)
	TouchTap.Bind(okBtn, function()
		if activeMode ~= "Change" or activeRuntimeId == "" then
			return
		end
		local copy: { number } = {}
		for _, v in ipairs(selectedDenoms) do
			table.insert(copy, v)
		end
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireServer({
			Action = "ConfirmChange",
			RuntimeId = activeRuntimeId,
			Denominations = copy,
		})
	end)
	confirmBtn = okBtn
	confirmBtnLbl = okLbl

	-- Projected 3D ScreenGui denomination tags over CashDrawerTray bays on BOTH PC & Touch in Change Mode
	table.clear(drawerTags)
	local tagLayer = Instance.new("Frame")
	tagLayer.Name = "DrawerTagsLayer"
	tagLayer.Size = UDim2.fromScale(1, 1)
	tagLayer.BackgroundTransparency = 1
	tagLayer.BorderSizePixel = 0
	tagLayer.Visible = false
	tagLayer.Active = false
	tagLayer.ZIndex = 19
	tagLayer.Parent = gui
	drawerTagsLayer = tagLayer

	local function buildDrawerTag(spec: DenomSpec)
		local isNote = spec.Kind == "Note"
		local cardW = if spec.Value >= 1000 then 50 else 45
		local tagCard = Instance.new("Frame")
		tagCard.Name = `DrawerTag_{spec.Kind}_{spec.SlotIndex}`
		tagCard.AnchorPoint = Vector2.new(0.5, 0.5)
		tagCard.Size = UDim2.fromOffset(cardW, 24)
		tagCard.BackgroundColor3 = Theme.Color.ThermalPaper
		tagCard.BackgroundTransparency = 0.05
		tagCard.BorderSizePixel = 0
		tagCard.Visible = false
		tagCard.Active = false
		tagCard.ZIndex = 20
		tagCard.Parent = tagLayer
		Theme.Corner(tagCard, if isNote then 2 else 8)
		Theme.Stroke(tagCard, if isNote then spec.Accent else Theme.Color.Ballpoint, 1.3, if isNote then 0.15 else 0.35)

		local tScale = Instance.new("UIScale")
		tScale.Name = "TagScale"
		tScale.Scale = 1
		tScale.Parent = tagCard

		if isNote then
			local stripe = Instance.new("Frame")
			stripe.Position = UDim2.fromOffset(2, 3)
			stripe.Size = UDim2.fromOffset(3, 18)
			stripe.BackgroundColor3 = spec.Accent
			stripe.BorderSizePixel = 0
			stripe.Active = false
			stripe.ZIndex = 21
			stripe.Parent = tagCard
			Theme.Corner(stripe, 1)
		else
			local dot = Instance.new("Frame")
			dot.Position = UDim2.fromOffset(4, 3)
			dot.Size = UDim2.fromOffset(6, 6)
			dot.BackgroundColor3 = spec.Accent
			dot.BorderSizePixel = 0
			dot.Active = false
			dot.ZIndex = 21
			dot.Parent = tagCard
			Theme.Round(dot)
			Theme.Stroke(dot, Theme.Color.Ballpoint, 1, 0.5)
		end

		local kLbl = Instance.new("TextLabel")
		kLbl.Name = "KindTag"
		kLbl.Position = UDim2.fromOffset(if isNote then 7 else 12, 1)
		kLbl.Size = UDim2.new(1, -(if isNote then 8 else 14), 0, 10)
		kLbl.BackgroundTransparency = 1
		kLbl.Font = Theme.Font.Hand
		kLbl.TextSize = 9
		kLbl.TextXAlignment = Enum.TextXAlignment.Left
		kLbl.TextTruncate = Enum.TextTruncate.AtEnd
		kLbl.TextColor3 = Theme.Color.PaperInkMuted
		kLbl.Text = if isNote then "Note" else "Coin"
		kLbl.Active = false
		kLbl.ZIndex = 21
		kLbl.Parent = tagCard

		local tLbl = Instance.new("TextLabel")
		tLbl.Name = "ValueText"
		tLbl.Position = UDim2.fromOffset(if isNote then 6 else 2, 10)
		tLbl.Size = UDim2.new(1, -(if isNote then 7 else 4), 0, 13)
		tLbl.BackgroundTransparency = 1
		tLbl.Font = Theme.Font.Machine
		tLbl.TextSize = if spec.Value >= 1000 then 11 else 12
		tLbl.TextColor3 = Theme.Color.Ballpoint
		tLbl.Text = `฿{spec.Value}`
		tLbl.Active = false
		tLbl.ZIndex = 21
		tLbl.Parent = tagCard

		table.insert(drawerTags, {
			Spec = spec,
			Container = tagCard,
			Scale = tScale,
			KindLabel = kLbl,
			Target = nil,
			Enabled = false,
		})
	end
	for _, spec in ipairs(NOTE_SPECS) do
		buildDrawerTag(spec)
	end
	for _, spec in ipairs(COIN_SPECS) do
		buildDrawerTag(spec)
	end

	-- Minimal hover denomination / scan thermal paper chip
	local tip = Instance.new("Frame")
	tip.Name = "CursorTooltip"
	tip.AnchorPoint = Vector2.new(0.5, 1)
	tip.AutomaticSize = Enum.AutomaticSize.X
	tip.Size = UDim2.fromOffset(0, 26)
	tip.BackgroundColor3 = Theme.Color.ThermalPaper
	tip.BackgroundTransparency = Theme.Alpha.Paper
	tip.BorderSizePixel = 0
	tip.Visible = false
	tip.ZIndex = 28
	tip.Parent = gui
	Theme.Corner(tip, 2)
	Theme.Stroke(tip, Theme.Color.Ballpoint, 1, 0.45)
	local tipPad = Instance.new("UIPadding")
	tipPad.PaddingLeft = UDim.new(0, 8)
	tipPad.PaddingRight = UDim.new(0, 8)
	tipPad.Parent = tip
	tooltipFrame = tip

	local tLbl = Instance.new("TextLabel")
	tLbl.Name = "Label"
	tLbl.AutomaticSize = Enum.AutomaticSize.X
	tLbl.Size = UDim2.new(0, 0, 1, 0)
	tLbl.BackgroundTransparency = 1
	tLbl.Font = Theme.Font.Machine
	tLbl.TextSize = 14
	tLbl.TextColor3 = Theme.Color.Ballpoint
	tLbl.ZIndex = 29
	tLbl.Parent = tip
	tooltipLbl = tLbl

	-- Shared Highlight instance for hovered counter item or cash bay
	local hl = Instance.new("Highlight")
	hl.Name = "CounterCheckoutHoverHighlight"
	hl.FillColor = Theme.Color.SignAmber
	hl.FillTransparency = 0.74
	hl.OutlineColor = Theme.Color.SignAmber
	hl.OutlineTransparency = 0.08
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.Enabled = false
	hl.Parent = pg
	hoverHighlight = hl

	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateResponsiveLayout)
	updateResponsiveLayout()
end

local function raycastPointer(includeOnlyTray: boolean, screenPos: Vector2?): RaycastResult?
	local camera = Workspace.CurrentCamera
	if not camera then
		return nil
	end
	local unitRay: Ray
	if screenPos then
		-- InputObject.Position from Touch/MouseButton1 is GUI-inset-adjusted screen coordinates
		unitRay = camera:ScreenPointToRay(screenPos.X, screenPos.Y)
	else
		local mousePos = UserInputService:GetMouseLocation()
		unitRay = camera:ViewportPointToRay(mousePos.X, mousePos.Y)
	end
	local params = RaycastParams.new()
	if includeOnlyTray then
		local tray = ensureTrayQueryEnabled(activeLane)
		if not tray then
			return nil
		end
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { tray }
	else
		params.FilterType = Enum.RaycastFilterType.Exclude
		local exclude: { Instance } = {}
		if localPlayer.Character then
			table.insert(exclude, localPlayer.Character)
		end
		if scannerClone then
			table.insert(exclude, scannerClone)
		end
		if laserBeamPart then
			table.insert(exclude, laserBeamPart)
		end
		if hiddenScannerOriginal then
			table.insert(exclude, hiddenScannerOriginal)
		end
		params.FilterDescendantsInstances = exclude
	end
	return Workspace:Raycast(unitRay.Origin, unitRay.Direction * 24, params)
end

local function stepFrame()
	if activeMode == "None" then
		return
	end
	if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
	if not UserInputService.MouseIconEnabled then
		UserInputService.MouseIconEnabled = true
	end
	if ProximityPromptService.Enabled then
		ProximityPromptService.Enabled = false
	end

	local isTouchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local mousePos = UserInputService:GetMouseLocation()
	if activeMode == "Scan" then
		local hit = if isTouchOnly then nil else raycastPointer(false)
		local hoveredProduct: Model? = nil
		local hoveredIdx: number? = nil
		local aimTarget = lastAimPos or (StoreNavigationGraph.CashierLanes[activeLane].DropPos + Vector3.new(0, 0.55, 0))
		if hit then
			aimTarget = hit.Position
			lastAimPos = aimTarget
			hoveredProduct, hoveredIdx = resolveCounterProductFromInstance(hit.Instance)
		end

		if hoveredProduct and hoveredIdx then
			local isCursed = hoveredProduct:GetAttribute("PrankCursedItem") == true
			local hlColor = if isCursed then Theme.Color.DriedBlood else ACCENT_EMERALD
			if hoverHighlight then
				hoverHighlight.Adornee = hoveredProduct
				hoverHighlight.FillColor = hlColor
				hoverHighlight.OutlineColor = hlColor
				hoverHighlight.Enabled = true
			end
			if tooltipFrame and tooltipLbl then
				tooltipLbl.Text = "SCAN"
				tooltipLbl.TextColor3 = if isCursed then Theme.Color.DriedBlood else Theme.Color.Ballpoint
				tooltipFrame.Position = UDim2.fromOffset(mousePos.X, math.max(60, mousePos.Y - 14))
				tooltipFrame.Visible = true
			end
		else
			clearHoverHighlight()
		end

		local now = os.clock()
		local isZapping = now < zapUntil
		if scannerClone then
			local zDip = if isZapping then -0.09 else 0
			local handPos = aimTarget + Vector3.new(0.24, 0.78 + zDip, 0.86)
			local gunCF = CFrame.lookAt(handPos, aimTarget) * CFrame.Angles(math.rad(-4), 0, math.rad(-8))
			scannerClone:PivotTo(gunCF)

			if laserBeamPart then
				local nozzle = if scannerRayAttachment and scannerRayAttachment.Parent
					then scannerRayAttachment.WorldPosition
					else gunCF:PointToWorldSpace(scannerEmitterOffset)
				local dist = math.max(0.05, (aimTarget - nozzle).Magnitude)
				local mid = (nozzle + aimTarget) * 0.5
				laserBeamPart.CFrame = CFrame.lookAt(mid, aimTarget)
				local thickness = if isZapping then 0.044 else 0.020
				laserBeamPart.Size = Vector3.new(thickness, thickness, dist)
				laserBeamPart.Color = if isZapping
					then Color3.fromRGB(255, 230, 120)
					elseif hoveredProduct ~= nil then Color3.fromRGB(60, 255, 130)
					else Color3.fromRGB(255, 42, 52)
				laserBeamPart.Transparency = if isZapping then 0.05 else 0.24
			end
		end
	elseif activeMode == "Change" then
		if drawerTags[1] and (drawerTags[1].Target == nil or not drawerTags[1].Target.Parent) then
			syncDrawerTagTargets(activeLane, true)
		else
			updateDrawerTagPositions()
		end
		if isTouchOnly then
			clearHoverHighlight()
			return
		end
		local hit = raycastPointer(true)
		local denom: number? = nil
		local hlTarget: Instance? = nil
		if hit and hit.Instance:IsA("BasePart") then
			denom, hlTarget = resolveCashPartDenomination(hit.Instance)
		end
		currentHoverDenom = denom
		if denom and hlTarget and hoverHighlight then
			hoverHighlight.Adornee = hlTarget
			hoverHighlight.FillColor = Theme.Color.SignAmber
			hoverHighlight.OutlineColor = Theme.Color.SignAmber
			hoverHighlight.Enabled = true
			if tooltipFrame and tooltipLbl then
				tooltipLbl.Text = `+{formatBaht(denom)}`
				tooltipLbl.TextColor3 = Theme.Color.Ballpoint
				tooltipFrame.Position = UDim2.fromOffset(mousePos.X, math.max(60, mousePos.Y - 14))
				tooltipFrame.Visible = true
			end
		else
			clearHoverHighlight()
		end
	end
end

local function handlePointerClick(screenPos: Vector2?)
	if activeMode == "Scan" then
		local hit = raycastPointer(false, screenPos)
		if not hit then
			return
		end
		lastAimPos = hit.Position
		local prod, idx = resolveCounterProductFromInstance(hit.Instance)
		if not prod or not idx then
			return
		end
		local now = os.clock()
		if pendingScanAt[idx] and (now - pendingScanAt[idx]) < 0.75 then
			return
		end
		pendingScanAt[idx] = now
		zapUntil = now + 0.16
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireServer({
			Action = "ScanItem",
			RuntimeId = activeRuntimeId,
			ItemIndex = idx,
		})
	elseif activeMode == "Change" then
		local denom: number? = nil
		local hit = raycastPointer(true, screenPos)
		if hit and hit.Instance:IsA("BasePart") then
			denom = resolveCashPartDenomination(hit.Instance)
		end
		if not denom then
			return
		end
		selectDenomination(denom)
	end
end

function CounterCheckoutController:IsActive(): boolean
	return activeMode ~= "None"
end

function CounterCheckoutController:Init(registry: ServiceRegistry)
	cameraController = registry.CameraAndMovementController
	todoPaperController = registry.TodoPaperUIController
	rulebookController = registry.RulebookUIController
	equipmentViewController = registry.EquipmentViewController
	atmosphereController = registry.AtmosphereAudioController
	interactableUIController = registry.InteractableUIController
end

function CounterCheckoutController:Start()
	buildUi()

	local function flushPendingCheckout()
		if not pendingCheckoutData then
			return
		end
		if rulebookController and rulebookController.IsRulebookOpen and rulebookController:IsRulebookOpen() then
			return
		end
		local data = pendingCheckoutData
		pendingCheckoutData = nil
		if tostring(data.Action or "") == "OpenScan" then
			openScanSession(data)
		elseif tostring(data.Action or "") == "OpenChange" then
			openChangeSession(data)
		end
	end

	Remotes.GetEvent("Shift", "CounterCheckoutAction").OnClientEvent:Connect(function(data: { [string]: any })
		if type(data) ~= "table" then
			return
		end
		local action = tostring(data.Action or "")
		if action == "OpenScan" then
			if rulebookController and rulebookController.IsRulebookOpen and rulebookController:IsRulebookOpen() then
				pendingCheckoutData = data
				return
			end
			pendingCheckoutData = nil
			openScanSession(data)
		elseif action == "ScanProgress" then
			if activeMode == "Scan" and tostring(data.RuntimeId or "") == activeRuntimeId then
				table.clear(scannedSet)
				if type(data.ScannedIndices) == "table" then
					for _, v in ipairs(data.ScannedIndices) do
						local idx = tonumber(v)
						if idx then
							scannedSet[idx] = true
							pendingScanAt[idx] = nil
						end
					end
				end
				if data.CanFinishClean ~= nil then
					canFinishClean = data.CanFinishClean == true
				end
				zapUntil = os.clock() + 0.15
				refreshHud()
			end
		elseif action == "OpenChange" then
			if rulebookController and rulebookController.IsRulebookOpen and rulebookController:IsRulebookOpen() then
				pendingCheckoutData = data
				return
			end
			pendingCheckoutData = nil
			openChangeSession(data)
		elseif action == "ChangeRejected" then
			if activeMode == "Change" and tostring(data.RuntimeId or "") == activeRuntimeId then
				local tooLow = data.TooLow == true
				local customKey = if type(data.DialogueKey) == "string" and data.DialogueKey ~= ""
					then data.DialogueKey
					else nil
				showStatusBanner(
					if customKey
						then i18n.Translate(customKey)
						elseif tooLow then i18n.Translate("alert.wrong_change_short")
						else i18n.Translate("alert.wrong_change_over"),
					3.0
				)
				if atmosphereController and atmosphereController.PlaySfx then
					local laneDef = StoreNavigationGraph.CashierLanes[activeLane] or StoreNavigationGraph.CashierLanes[1]
					atmosphereController:PlaySfx("SfxSwitchClick", laneDef.ScannerPos, 0.45, nil, 0.4)
				end
			end
		elseif action == "CloseCounter" or action == "ForceClose" or action == "Cancel" then
			local targetId = tostring(data.RuntimeId or "")
			local clearedPending = false
			if pendingCheckoutData and (targetId == "" or tostring(pendingCheckoutData.RuntimeId or "") == targetId) then
				pendingCheckoutData = nil
				clearedPending = true
			end
			local wasActive = activeMode ~= "None" and (targetId == "" or targetId == activeRuntimeId)
			if wasActive then
				-- Handoff: the server opens this customer's next line straight after (docs/22 E)
				self:Close(false, action == "CloseCounter" and data.Handoff == true)
			end
			if (wasActive or clearedPending) and action == "ForceClose" and type(data.ReasonKey) == "string" and rulebookController and rulebookController.ShowToast then
				rulebookController:ShowToast(i18n.Translate(data.ReasonKey), false)
			end
		end
	end)

	if rulebookController and rulebookController.OnRulebookClosed then
		rulebookController:OnRulebookClosed(flushPendingCheckout)
	end

	Remotes.GetEvent("Shift", "StrikeUpdated").OnClientEvent:Connect(function(snap: { [string]: any })
		if snap.UserId == localPlayer.UserId and snap.IsAlive == false then
			pendingCheckoutData = nil
			self:Close(true)
		end
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		if state.Phase == "TitleMenu" or state.Phase == "IntroOrTutorial" or state.Phase == "ShiftEnded" then
			pendingCheckoutData = nil
			self:Close(false)
		end
	end)

	i18n.OnLocaleChanged(refreshHud)

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if activeMode == "None" then
			return
		end
		if input.KeyCode == Enum.KeyCode.Escape or (not gameProcessed and input.KeyCode == Enum.KeyCode.Q) then
			self:Close(true)
			return
		end
		if gameProcessed then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			handlePointerClick(Vector2.new(input.Position.X, input.Position.Y))
		end
	end)

	RunService.RenderStepped:Connect(stepFrame)
end

return CounterCheckoutController
