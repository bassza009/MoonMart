--!strict
--[[
	Moon Mart — Dual Cashier POS Display & Cash Drawer Controller
	Drives ClerkLCD (employee side), CustLCD (customer side), and the 3D sliding
	cash drawer tray on both POS lanes (POS_Dual_Left = Lane 1, POS_Dual_Right = Lane 2).
	Supports StreamingEnabled and consecutive rapid checkouts cleanly without tween fighting or stuck drawers.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type ServiceRegistry = Types.ServiceRegistry

export type PosItemEntry = {
	ProductNameKey: string,
	PriceBaht: number,
}

export type PosLaneMode = "Idle" | "Active" | "Hold" | "Change" | "Paid"

export type PosLaneSnapshot = {
	Mode: PosLaneMode,
	Items: { PosItemEntry },
	TotalPrice: number,
	DrawerPulseSeq: number,
	ScanExpectedCount: number?,
	DrawerOpen: boolean?,
	ReceivedBaht: number?,
	ChangeDueBaht: number?,
	HideChangeDue: boolean?,
	ChangeGivenBaht: number?,
}

export type PosSyncPayload = {
	RevenueBaht: number,
	CustomersServed: number,
	PowerOut: boolean,
	Lanes: { [number]: PosLaneSnapshot }?,
}

local CashierPosController = {
	Name = "CashierPosController",
}

local MAX_VISIBLE_ROWS = 3
local DRAWER_OPEN_STUDS = 0.88
local DRAWER_HOLD_SECONDS = 1.30

-- Light POS theme (user, 2026-11-30): white screen, dark text. Text colours are the darker shades so they
-- read on white; the yellow stays on the accent bars. The blackout overlay stays black (screen off).
local PALETTE = {
	ScreenBg = Color3.fromRGB(255, 255, 255),
	BgBlackout = Color3.fromRGB(10, 12, 15),
	PanelCard = Color3.fromRGB(236, 239, 244),
	Yellow711 = Color3.fromRGB(245, 194, 34),
	GoldText = Color3.fromRGB(150, 100, 0),
	Ink = Color3.fromRGB(22, 26, 34),
	Muted = Color3.fromRGB(92, 100, 114),
	Emerald = Color3.fromRGB(8, 122, 72),
	EmeraldPill = Color3.fromRGB(210, 242, 226),
	AmberPill = Color3.fromRGB(253, 238, 196),
	HoldOrange = Color3.fromRGB(180, 84, 6),
	HoldPill = Color3.fromRGB(254, 226, 200),
	IdleBlue = Color3.fromRGB(28, 96, 176),
	IdlePill = Color3.fromRGB(214, 232, 250),
}

type OrderRowRefs = {
	Root: Frame,
	NameLbl: TextLabel,
	PriceLbl: TextLabel,
}

type ScreenRefs = {
	Gui: SurfaceGui,
	Root: Frame,
	StatusPill: Frame,
	StatusLbl: TextLabel,
	IdleView: Frame,
	RevenueCaption: TextLabel,
	RevenueAmount: TextLabel,
	IdleSubLbl: TextLabel,
	OrderView: Frame,
	Rows: { OrderRowRefs },
	MoreLbl: TextLabel,
	FooterBar: Frame,
	FooterLeft: TextLabel,
	FooterTotal: TextLabel,
	OfflineOverlay: Frame,
	OfflineLbl: TextLabel,
}

type LaneRig = {
	LaneIdx: number,
	Model: Model,
	Clerk: ScreenRefs?,
	Cust: ScreenRefs?,
	TrayModel: Model?,
	TrayClosedCF: CFrame?,
	TrayOffsetVal: NumberValue?,
	ActiveTween: Tween?,
	AnimToken: number,
	LastDrawerSeq: number,
	PersistentDrawerOpen: boolean,
}

type GroupedItem = {
	Name: string,
	Qty: number,
	LineTotal: number,
}

local laneRigs: { [number]: LaneRig } = {}
local atmosphereController: any = nil
local lastSnapshot: PosSyncPayload = {
	RevenueBaht = 0,
	CustomersServed = 0,
	PowerOut = Workspace:GetAttribute("StorePowerOut") == true,
	Lanes = {
		[1] = { Mode = "Idle", Items = {}, TotalPrice = 0, DrawerPulseSeq = 0 },
		[2] = { Mode = "Idle", Items = {}, TotalPrice = 0, DrawerPulseSeq = 0 },
	},
}

local function formatBaht(amount: number): string
	local n = math.max(0, math.floor(amount))
	local s = tostring(n)
	local formatted = string.reverse(s):gsub("(%d%d%d)", "%1,")
	formatted = string.reverse(formatted):gsub("^,", "")
	return `฿ {formatted}`
end

local function createTextLabel(
	parent: Instance,
	name: string,
	pos: UDim2,
	size: UDim2,
	color: Color3,
	alignX: Enum.TextXAlignment,
	font: Enum.Font,
	maxTextSize: number
): TextLabel
	local lbl = Instance.new("TextLabel")
	lbl.Name = name
	lbl.Position = pos
	lbl.Size = size
	lbl.BackgroundTransparency = 1
	lbl.Font = font
	lbl.TextColor3 = color
	lbl.TextXAlignment = alignX
	lbl.TextYAlignment = Enum.TextYAlignment.Center
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	lbl.TextWrapped = true
	lbl.TextScaled = true
	lbl.AutoLocalize = false
	lbl.Parent = parent

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = maxTextSize
	constraint.MinTextSize = 8
	constraint.Parent = lbl
	return lbl
end

local function buildScreenUI(lcdPart: BasePart, laneIdx: number, isClerk: boolean): ScreenRefs
	for _, old in ipairs(lcdPart:GetChildren()) do
		if old:IsA("SurfaceGui") then
			old:Destroy()
		end
	end

	local gui = Instance.new("SurfaceGui")
	gui.Name = if isClerk then "PosClerkSurfaceGui" else "PosCustSurfaceGui"
	gui.Face = if isClerk then Enum.NormalId.Back else Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = if isClerk then 240 else 280
	gui.LightInfluence = 0.05
	gui.Brightness = 1.15
	gui.ClipsDescendants = true
	gui.AutoLocalize = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = lcdPart

	local root = Instance.new("Frame")
	root.Name = "PosRoot"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundColor3 = PALETTE.ScreenBg
	root.BorderSizePixel = 0
	root.ClipsDescendants = true
	root.Parent = gui

	local accentTop = Instance.new("Frame")
	accentTop.Name = "AccentTop"
	accentTop.Size = UDim2.fromScale(1, 0.035)
	accentTop.BackgroundColor3 = PALETTE.Yellow711
	accentTop.BorderSizePixel = 0
	accentTop.ZIndex = 3
	accentTop.Parent = root

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Position = UDim2.fromScale(0, 0.035)
	header.Size = UDim2.fromScale(1, 0.165)
	header.BackgroundColor3 = PALETTE.PanelCard
	header.BorderSizePixel = 0
	header.ZIndex = 2
	header.Parent = root

	local headerTitle = createTextLabel(
		header,
		"HeaderTitle",
		UDim2.fromScale(0.04, 0.12),
		UDim2.fromScale(0.54, 0.76),
		PALETTE.GoldText,
		Enum.TextXAlignment.Left,
		Enum.Font.GothamBold,
		18
	)
	headerTitle.Text = if isClerk then `POS #{laneIdx}` else "MOON MART #04"

	local statusPill = Instance.new("Frame")
	statusPill.Name = "StatusPill"
	statusPill.AnchorPoint = Vector2.new(1, 0.5)
	statusPill.Position = UDim2.fromScale(0.96, 0.5)
	statusPill.Size = UDim2.fromScale(0.36, 0.72)
	statusPill.BackgroundColor3 = PALETTE.IdlePill
	statusPill.BorderSizePixel = 0
	statusPill.Parent = header

	local pillCorner = Instance.new("UICorner")
	pillCorner.CornerRadius = UDim.new(0.28, 0)
	pillCorner.Parent = statusPill

	local statusLbl = createTextLabel(
		statusPill,
		"StatusLbl",
		UDim2.fromScale(0.08, 0.1),
		UDim2.fromScale(0.84, 0.8),
		PALETTE.Ink,
		Enum.TextXAlignment.Center,
		Enum.Font.GothamBold,
		13
	)

	-- Idle View (Store Revenue + Ready status)
	local idleView = Instance.new("Frame")
	idleView.Name = "IdleView"
	idleView.Position = UDim2.fromScale(0.04, 0.23)
	idleView.Size = UDim2.fromScale(0.92, 0.54)
	idleView.BackgroundColor3 = PALETTE.PanelCard
	idleView.BorderSizePixel = 0
	idleView.Parent = root

	local idleCorner = Instance.new("UICorner")
	idleCorner.CornerRadius = UDim.new(0.08, 0)
	idleCorner.Parent = idleView

	local revCap = createTextLabel(
		idleView,
		"RevenueCaption",
		UDim2.fromScale(0.05, 0.08),
		UDim2.fromScale(0.90, 0.24),
		PALETTE.Muted,
		Enum.TextXAlignment.Center,
		Enum.Font.GothamBold,
		14
	)

	local revAmt = createTextLabel(
		idleView,
		"RevenueAmount",
		UDim2.fromScale(0.05, 0.30),
		UDim2.fromScale(0.90, 0.44),
		PALETTE.Emerald,
		Enum.TextXAlignment.Center,
		Enum.Font.GothamBlack,
		34
	)

	local idleSub = createTextLabel(
		idleView,
		"IdleSub",
		UDim2.fromScale(0.05, 0.73),
		UDim2.fromScale(0.90, 0.22),
		PALETTE.GoldText,
		Enum.TextXAlignment.Center,
		Enum.Font.GothamSemibold,
		13
	)

	-- Active / Paid Itemized View
	local orderView = Instance.new("Frame")
	orderView.Name = "OrderView"
	orderView.Position = UDim2.fromScale(0.04, 0.22)
	orderView.Size = UDim2.fromScale(0.92, 0.53)
	orderView.BackgroundTransparency = 1
	orderView.Visible = false
	orderView.Parent = root

	local rows: { OrderRowRefs } = {}
	local rowH = 0.28
	local rowGap = 0.02
	for r = 1, MAX_VISIBLE_ROWS do
		local y = (r - 1) * (rowH + rowGap)
		local row = Instance.new("Frame")
		row.Name = `Row_{r}`
		row.Position = UDim2.fromScale(0, y)
		row.Size = UDim2.fromScale(1, rowH)
		row.BackgroundColor3 = PALETTE.PanelCard
		row.BorderSizePixel = 0
		row.Visible = false
		row.Parent = orderView

		local rCorner = Instance.new("UICorner")
		rCorner.CornerRadius = UDim.new(0.18, 0)
		rCorner.Parent = row

		local nameLbl = createTextLabel(
			row,
			"ItemName",
			UDim2.fromScale(0.04, 0.08),
			UDim2.fromScale(0.67, 0.84),
			PALETTE.Ink,
			Enum.TextXAlignment.Left,
			Enum.Font.GothamSemibold,
			16
		)
		local priceLbl = createTextLabel(
			row,
			"ItemPrice",
			UDim2.fromScale(0.72, 0.08),
			UDim2.fromScale(0.24, 0.84),
			PALETTE.GoldText,
			Enum.TextXAlignment.Right,
			Enum.Font.GothamBold,
			16
		)
		table.insert(rows, {
			Root = row,
			NameLbl = nameLbl,
			PriceLbl = priceLbl,
		})
	end

	local moreLbl = createTextLabel(
		orderView,
		"MoreItems",
		UDim2.fromScale(0.04, 0.88),
		UDim2.fromScale(0.92, 0.12),
		PALETTE.Muted,
		Enum.TextXAlignment.Right,
		Enum.Font.GothamSemibold,
		11
	)
	moreLbl.Visible = false

	-- Bottom Summary Footer
	local footer = Instance.new("Frame")
	footer.Name = "FooterBar"
	footer.Position = UDim2.fromScale(0, 0.78)
	footer.Size = UDim2.fromScale(1, 0.22)
	footer.BackgroundColor3 = PALETTE.PanelCard
	footer.BorderSizePixel = 0
	footer.Parent = root

	local footerRule = Instance.new("Frame")
	footerRule.Name = "Rule"
	footerRule.Size = UDim2.fromScale(1, 0.06)
	footerRule.BackgroundColor3 = PALETTE.Yellow711
	footerRule.BorderSizePixel = 0
	footerRule.Parent = footer

	local footerLeft = createTextLabel(
		footer,
		"FooterLeft",
		UDim2.fromScale(0.04, 0.14),
		UDim2.fromScale(0.46, 0.76),
		PALETTE.Muted,
		Enum.TextXAlignment.Left,
		Enum.Font.GothamBold,
		16
	)

	local footerTotal = createTextLabel(
		footer,
		"FooterTotal",
		UDim2.fromScale(0.50, 0.10),
		UDim2.fromScale(0.46, 0.82),
		PALETTE.GoldText,
		Enum.TextXAlignment.Right,
		Enum.Font.GothamBlack,
		22
	)

	-- Offline overlay for blackout
	local offOverlay = Instance.new("Frame")
	offOverlay.Name = "OfflineOverlay"
	offOverlay.Size = UDim2.fromScale(1, 1)
	offOverlay.BackgroundColor3 = PALETTE.BgBlackout
	offOverlay.BorderSizePixel = 0
	offOverlay.Visible = false
	offOverlay.ZIndex = 10
	offOverlay.Parent = root

	local offLbl = createTextLabel(
		offOverlay,
		"OfflineLbl",
		UDim2.fromScale(0.1, 0.35),
		UDim2.fromScale(0.8, 0.3),
		Color3.fromRGB(90, 42, 46),
		Enum.TextXAlignment.Center,
		Enum.Font.GothamBold,
		18
	)

	return {
		Gui = gui,
		Root = root,
		StatusPill = statusPill,
		StatusLbl = statusLbl,
		IdleView = idleView,
		RevenueCaption = revCap,
		RevenueAmount = revAmt,
		IdleSubLbl = idleSub,
		OrderView = orderView,
		Rows = rows,
		MoreLbl = moreLbl,
		FooterBar = footer,
		FooterLeft = footerLeft,
		FooterTotal = footerTotal,
		OfflineOverlay = offOverlay,
		OfflineLbl = offLbl,
	}
end

local function groupOrderItems(rawItems: { PosItemEntry }): { GroupedItem }
	local groups: { GroupedItem } = {}
	local indexByKey: { [string]: number } = {}
	for _, entry in ipairs(rawItems) do
		local key = entry.ProductNameKey
		local existingIdx = indexByKey[key]
		if existingIdx then
			local g = groups[existingIdx]
			g.Qty += 1
			g.LineTotal += entry.PriceBaht
		else
			local localized = i18n.Translate(key)
			table.insert(groups, {
				Name = localized,
				Qty = 1,
				LineTotal = entry.PriceBaht,
			})
			indexByKey[key] = #groups
		end
	end
	return groups
end

local function renderScreen(
	scr: ScreenRefs?,
	laneIdx: number,
	isClerk: boolean,
	laneState: PosLaneSnapshot,
	revenueBaht: number,
	servedCount: number,
	powerOut: boolean
)
	if not scr then
		return
	end
	if powerOut then
		scr.OfflineOverlay.Visible = true
		scr.OfflineLbl.Text = i18n.Translate("pos.status_offline")
		return
	end
	scr.OfflineOverlay.Visible = false

	local mode = laneState.Mode
	local expectedScan = tonumber(laneState.ScanExpectedCount) or 0
	local hasScanPending = mode == "Active" and expectedScan > 0
	local hasOrder = mode == "Change" or hasScanPending or ((mode == "Active" or mode == "Hold" or mode == "Paid") and #laneState.Items > 0)

	if mode == "Paid" then
		scr.StatusPill.BackgroundColor3 = PALETTE.EmeraldPill
		scr.StatusLbl.Text = if isClerk then i18n.Translate("pos.status_paid") else i18n.Translate("pos.cust_thanks")
		scr.StatusLbl.TextColor3 = PALETTE.Emerald
	elseif mode == "Change" then
		scr.StatusPill.BackgroundColor3 = PALETTE.HoldPill
		scr.StatusLbl.Text = if isClerk then i18n.Translate("pos.status_change") else i18n.Translate("pos.cust_change")
		scr.StatusLbl.TextColor3 = PALETTE.HoldOrange
	elseif mode == "Hold" then
		scr.StatusPill.BackgroundColor3 = PALETTE.HoldPill
		scr.StatusLbl.Text = if isClerk then i18n.Translate("pos.status_hold") else i18n.Translate("pos.cust_hold")
		scr.StatusLbl.TextColor3 = PALETTE.HoldOrange
	elseif mode == "Active" and hasOrder then
		scr.StatusPill.BackgroundColor3 = PALETTE.AmberPill
		if expectedScan > 0 then
			local scanTxt = i18n.Translate("pos.scan_progress", {
				done = tostring(#laneState.Items),
				total = tostring(expectedScan),
			})
			scr.StatusLbl.Text = if isClerk then scanTxt else i18n.Translate("pos.cust_scanning")
		else
			scr.StatusLbl.Text = if isClerk then i18n.Translate("pos.status_cart") else i18n.Translate("pos.cust_scanning")
		end
		scr.StatusLbl.TextColor3 = PALETTE.GoldText
	else
		scr.StatusPill.BackgroundColor3 = PALETTE.IdlePill
		scr.StatusLbl.Text = if isClerk then i18n.Translate("pos.status_idle") else i18n.Translate("pos.cust_welcome")
		scr.StatusLbl.TextColor3 = PALETTE.IdleBlue
	end

	if mode == "Change" then
		scr.IdleView.Visible = false
		scr.OrderView.Visible = true
		local received = tonumber(laneState.ReceivedBaht) or 0
		local changeDue = tonumber(laneState.ChangeDueBaht) or math.max(0, received - laneState.TotalPrice)
		local hideDue = laneState.HideChangeDue == true
		local given = tonumber(laneState.ChangeGivenBaht) or 0

		local rowData = {
			{
				Label = i18n.Translate("pos.total_label"),
				Value = formatBaht(laneState.TotalPrice),
				Color = PALETTE.GoldText,
			},
			{
				Label = i18n.Translate("pos.received_label"),
				Value = formatBaht(received),
				Color = PALETTE.Ink,
			},
			{
				Label = i18n.Translate("pos.change_due_label"),
				Value = if hideDue then i18n.Translate("pos.change_hidden_label") else formatBaht(changeDue),
				Color = if hideDue then PALETTE.HoldOrange else PALETTE.Emerald,
			},
		}
		for idx, row in ipairs(scr.Rows) do
			local info = rowData[idx]
			if info then
				row.Root.Visible = true
				row.NameLbl.Text = info.Label
				row.PriceLbl.Text = info.Value
				row.PriceLbl.TextColor3 = info.Color
			else
				row.Root.Visible = false
			end
		end
		scr.MoreLbl.Visible = false
		scr.FooterLeft.Text = i18n.Translate("pos.change_given_label")
		scr.FooterTotal.Text = formatBaht(given)
		scr.FooterTotal.TextColor3 = if not hideDue and given == changeDue then PALETTE.Emerald else PALETTE.GoldText
	elseif hasOrder then
		scr.IdleView.Visible = false
		scr.OrderView.Visible = true

		local grouped = groupOrderItems(laneState.Items)
		if #grouped == 0 and expectedScan > 0 then
			local firstRow = scr.Rows[1]
			if firstRow then
				firstRow.Root.Visible = true
				firstRow.NameLbl.Text = i18n.Translate("pos.scan_waiting", { count = tostring(expectedScan) })
				firstRow.PriceLbl.Text = `0/{expectedScan}`
				firstRow.PriceLbl.TextColor3 = PALETTE.Muted
			end
			for idx = 2, #scr.Rows do
				scr.Rows[idx].Root.Visible = false
			end
		else
			for idx, row in ipairs(scr.Rows) do
				local g = grouped[idx]
				if g then
					row.Root.Visible = true
					row.NameLbl.Text = `{g.Qty}x {g.Name}`
					row.PriceLbl.Text = `฿{g.LineTotal}`
					row.PriceLbl.TextColor3 = PALETTE.GoldText
				else
					row.Root.Visible = false
				end
			end
		end
		local extra = #grouped - MAX_VISIBLE_ROWS
		if extra > 0 then
			scr.MoreLbl.Visible = true
			scr.MoreLbl.Text = i18n.Translate("pos.more_items", { count = tostring(extra) })
		else
			scr.MoreLbl.Visible = false
		end

		scr.FooterLeft.Text = i18n.Translate("pos.total_label")
		scr.FooterTotal.Text = formatBaht(laneState.TotalPrice)
		scr.FooterTotal.TextColor3 = if mode == "Paid" then PALETTE.Emerald else PALETTE.GoldText
	else
		scr.IdleView.Visible = true
		scr.OrderView.Visible = false

		scr.RevenueCaption.Text = i18n.Translate("pos.revenue_label")
		scr.RevenueAmount.Text = formatBaht(revenueBaht)
		scr.RevenueAmount.TextColor3 = if revenueBaht > 0 then PALETTE.Emerald else PALETTE.GoldText

		if isClerk then
			local servedTxt = i18n.Translate("pos.served_count", { count = tostring(servedCount) })
			local readyTxt = i18n.Translate("pos.ready_hint")
			scr.IdleSubLbl.Text = `{servedTxt} · {readyTxt}`
			scr.FooterLeft.Text = `MOON MART #04 · POS #{laneIdx}`
			scr.FooterTotal.Text = formatBaht(revenueBaht)
			scr.FooterTotal.TextColor3 = PALETTE.Muted
		else
			scr.IdleSubLbl.Text = i18n.Translate("pos.cust_welcome")
			scr.FooterLeft.Text = "MOON MART #04"
			scr.FooterTotal.Text = formatBaht(revenueBaht)
			scr.FooterTotal.TextColor3 = PALETTE.Muted
		end
	end
end

local function animateDrawerPop(rig: LaneRig)
	local val = rig.TrayOffsetVal
	if not val or not rig.TrayModel or not rig.TrayModel.Parent then
		return
	end

	rig.AnimToken += 1
	local myToken = rig.AnimToken
	if rig.ActiveTween then
		rig.ActiveTween:Cancel()
		rig.ActiveTween = nil
	end

	local trayPos = if rig.TrayClosedCF then rig.TrayClosedCF.Position else nil
	if atmosphereController and atmosphereController.PlaySfx and trayPos then
		atmosphereController:PlaySfx("SfxSwitchClick", trayPos, 0.72, nil, 0.48)
	end

	rig.PersistentDrawerOpen = false

	task.spawn(function()
		-- If the tray was held open from Change Mode, pause briefly on Paid then slide shut smoothly.
		if val.Value > 0.55 then
			local holdMax = TweenService:Create(val, TweenInfo.new(0.10, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Value = DRAWER_OPEN_STUDS,
			})
			rig.ActiveTween = holdMax
			holdMax:Play()
			holdMax.Completed:Wait()
			if rig.AnimToken ~= myToken then
				return
			end
			task.wait(DRAWER_HOLD_SECONDS)
			if rig.AnimToken ~= myToken then
				return
			end
			if atmosphereController and atmosphereController.PlaySfx and trayPos then
				atmosphereController:PlaySfx("SfxSwitchClick", trayPos, 0.58, nil, 0.28)
			end
			local slideBack = TweenService:Create(val, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), {
				Value = 0,
			})
			rig.ActiveTween = slideBack
			slideBack:Play()
			return
		end

		-- If an earlier checkout left the drawer partially extended, slam closed cleanly before popping back open.
		if val.Value > 0.08 then
			local slam = TweenService:Create(val, TweenInfo.new(0.06, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Value = 0,
			})
			rig.ActiveTween = slam
			slam:Play()
			slam.Completed:Wait()
			if rig.AnimToken ~= myToken then
				return
			end
		end

		local popOut = TweenService:Create(val, TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Value = DRAWER_OPEN_STUDS,
		})
		rig.ActiveTween = popOut
		popOut:Play()
		popOut.Completed:Wait()
		if rig.AnimToken ~= myToken then
			return
		end

		task.wait(DRAWER_HOLD_SECONDS)
		if rig.AnimToken ~= myToken then
			return
		end

		if atmosphereController and atmosphereController.PlaySfx and trayPos then
			atmosphereController:PlaySfx("SfxSwitchClick", trayPos, 0.58, nil, 0.28)
		end
		local slideBack = TweenService:Create(val, TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), {
			Value = 0,
		})
		rig.ActiveTween = slideBack
		slideBack:Play()
	end)
end

local function setPersistentDrawerOpen(rig: LaneRig, isOpen: boolean)
	local val = rig.TrayOffsetVal
	if not val or not rig.TrayModel or not rig.TrayModel.Parent then
		return
	end
	if rig.PersistentDrawerOpen == isOpen then
		return
	end
	rig.PersistentDrawerOpen = isOpen
	rig.AnimToken += 1
	if rig.ActiveTween then
		rig.ActiveTween:Cancel()
		rig.ActiveTween = nil
	end

	local trayPos = if rig.TrayClosedCF then rig.TrayClosedCF.Position else nil
	if atmosphereController and atmosphereController.PlaySfx and trayPos then
		atmosphereController:PlaySfx("SfxSwitchClick", trayPos, if isOpen then 0.72 else 0.58, nil, if isOpen then 0.45 else 0.28)
	end
	local tween = TweenService:Create(
		val,
		TweenInfo.new(if isOpen then 0.20 else 0.24, if isOpen then Enum.EasingStyle.Back else Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Value = if isOpen then DRAWER_OPEN_STUDS else 0 }
	)
	rig.ActiveTween = tween
	tween:Play()
end

local function renderLaneRig(rig: LaneRig)
	local powerOut = lastSnapshot.PowerOut == true or Workspace:GetAttribute("StorePowerOut") == true
	local rev = tonumber(lastSnapshot.RevenueBaht) or 0
	local served = tonumber(lastSnapshot.CustomersServed) or 0
	local laneState: PosLaneSnapshot = (if lastSnapshot.Lanes and lastSnapshot.Lanes[rig.LaneIdx]
		then lastSnapshot.Lanes[rig.LaneIdx]
		else {
			Mode = "Idle",
			Items = {},
			TotalPrice = 0,
			DrawerPulseSeq = 0,
		})

	renderScreen(rig.Clerk, rig.LaneIdx, true, laneState, rev, served, powerOut)
	renderScreen(rig.Cust, rig.LaneIdx, false, laneState, rev, served, powerOut)

	local seq = tonumber(laneState.DrawerPulseSeq) or 0
	if seq > rig.LastDrawerSeq then
		rig.LastDrawerSeq = seq
		if not powerOut then
			animateDrawerPop(rig)
		end
	elseif laneState.DrawerOpen == true and not powerOut then
		setPersistentDrawerOpen(rig, true)
	elseif rig.PersistentDrawerOpen and laneState.DrawerOpen ~= true then
		setPersistentDrawerOpen(rig, false)
	end
end

local function attachPosModel(posModel: Model, laneIdx: number)
	local existing = laneRigs[laneIdx]
	if existing and existing.Model == posModel and existing.Model.Parent ~= nil then
		renderLaneRig(existing)
		return
	end
	if existing then
		if existing.ActiveTween then
			existing.ActiveTween:Cancel()
			existing.ActiveTween = nil
		end
		laneRigs[laneIdx] = nil
	end

	local clerkInst = posModel:WaitForChild("ClerkLCD", 5)
	local custInst = posModel:WaitForChild("CustLCD", 5)
	local trayInst = posModel:WaitForChild("CashDrawerTray", 5)
	if not posModel.Parent then
		return
	end

	local currentSeq = (if lastSnapshot.Lanes and lastSnapshot.Lanes[laneIdx] then lastSnapshot.Lanes[laneIdx].DrawerPulseSeq else 0)
	local rig: LaneRig = {
		LaneIdx = laneIdx,
		Model = posModel,
		Clerk = if clerkInst and clerkInst:IsA("BasePart") then buildScreenUI(clerkInst, laneIdx, true) else nil,
		Cust = if custInst and custInst:IsA("BasePart") then buildScreenUI(custInst, laneIdx, false) else nil,
		TrayModel = if trayInst and trayInst:IsA("Model") then trayInst else nil,
		TrayClosedCF = nil,
		TrayOffsetVal = nil,
		ActiveTween = nil,
		AnimToken = 0,
		LastDrawerSeq = currentSeq,
		PersistentDrawerOpen = false,
	}

	if rig.TrayModel then
		for _, desc in ipairs(rig.TrayModel:GetDescendants()) do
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
		local trayFloor = rig.TrayModel.PrimaryPart or rig.TrayModel:WaitForChild("TrayFloor", 5)
		if trayFloor and trayFloor:IsA("BasePart") and rig.TrayModel.Parent then
			rig.TrayModel.PrimaryPart = trayFloor
			local closedCF = rig.TrayModel:GetPivot()
			rig.TrayClosedCF = closedCF
			local oldVal = posModel:FindFirstChild(`DrawerOffset_Lane{laneIdx}`)
			if oldVal then
				oldVal:Destroy()
			end
			local numVal = Instance.new("NumberValue")
			numVal.Name = `DrawerOffset_Lane{laneIdx}`
			numVal.Value = 0
			numVal.Parent = posModel
			numVal.Changed:Connect(function(offset: number)
				if rig.TrayModel and rig.TrayModel.Parent and rig.TrayClosedCF then
					rig.TrayModel:PivotTo(rig.TrayClosedCF * CFrame.new(0, 0, offset))
				end
			end)
			rig.TrayOffsetVal = numVal
		end
	end

	laneRigs[laneIdx] = rig

	-- Detach cleanly when Roblox StreamingEnabled unloads this model, so re-streaming builds fresh UI/rest CF.
	posModel.AncestryChanged:Connect(function(_, newParent)
		if newParent == nil and laneRigs[laneIdx] and laneRigs[laneIdx].Model == posModel then
			if rig.ActiveTween then
				rig.ActiveTween:Cancel()
				rig.ActiveTween = nil
			end
			laneRigs[laneIdx] = nil
		end
	end)

	renderLaneRig(rig)
end

local function applySnapshot(payload: PosSyncPayload)
	lastSnapshot = payload
	for laneIdx = 1, 2 do
		local rig = laneRigs[laneIdx]
		if rig and rig.Model.Parent ~= nil then
			renderLaneRig(rig)
		end
	end
end

function CashierPosController:Init(registry: ServiceRegistry)
	atmosphereController = registry.AtmosphereAudioController
end

function CashierPosController:Start()
	task.spawn(function()
		local map = Workspace:WaitForChild("MoonMartGreybox")
		local props = map:WaitForChild("InteriorProps")
		local station = props:WaitForChild("CashierCounter_Station")

		local function tryAttach(child: Instance)
			if not child:IsA("Model") then
				return
			end
			if child.Name == "POS_Dual_Left" then
				task.spawn(attachPosModel, child, 1)
			elseif child.Name == "POS_Dual_Right" then
				task.spawn(attachPosModel, child, 2)
			end
		end

		for _, child in ipairs(station:GetChildren()) do
			tryAttach(child)
		end
		station.ChildAdded:Connect(tryAttach)
	end)

	Remotes.GetEvent("Shift", "CashierPosSync").OnClientEvent:Connect(function(payload: PosSyncPayload)
		if type(payload) == "table" then
			applySnapshot(payload)
		end
	end)

	i18n.OnLocaleChanged(function()
		applySnapshot(lastSnapshot)
	end)

	Workspace:GetAttributeChangedSignal("StorePowerOut"):Connect(function()
		lastSnapshot.PowerOut = Workspace:GetAttribute("StorePowerOut") == true
		applySnapshot(lastSnapshot)
	end)
end

return CashierPosController
