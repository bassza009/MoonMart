--!strict
--[[
	Moon Mart — Pre-Shift FreeTime StaffMiniFridge Shop, Loadout & Floating Waypoint
	- Opens a responsive MoonMart paper/sketch modal during "PreShift" when triggered at StaffMiniFridge.
	- Tab 1 (Loadout): Starter Flashlight (Standard / Pro) & 2 Pocket Slots ([4] / [5]) with live stock sync.
	- Tab 2 (Shop & Robux): Flashlight_Pro (Coins & Robux), 3rd Hand Equipment Slot GamePass, & 7 Consumables.
	- Strictly NO Ready/Start Shift button (strict time-limited 45s FreeTime).
	- Floating screen-projected paper sign points toward active StaffMiniFridge ONLY during "PreShift"
	  while the player stands inside Constants.EmployeeRoomBounds.
]]

local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared.Constants)
local ConsumablesConfig = require(Shared.Config.ConsumablesConfig)
local MonetizationConfig = require(Shared.Config.MonetizationConfig)
local RobuxPriceResolver = require(Shared.Config.RobuxPriceResolver)
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local ShopPosterAssets = require(Shared.Config.ShopPosterAssets)
local Remotes = require(Shared.Network.Remotes)
local Theme = require(Shared.UI.Theme)
local TouchTap = require(Shared.UI.TouchTap)
local ViewportFit = require(Shared.UI.ViewportFit)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type ServiceRegistry = Types.ServiceRegistry
type PocketSlot = Types.PocketSlot
type FreeTimeShopState = Types.FreeTimeShopState

local FreeTimeShopController = {
	Name = "FreeTimeShopController",
}

local DESIGN_WIDTH = 690
local DESIGN_HEIGHT = 540
local WAYPOINT_HEIGHT_OFFSET = 1.8
local HOME_BAG_ICON_ASSET = "rbxassetid://134234918653738"
local HOME_SHOP_ICON_ASSET = "rbxassetid://135949693262739"

local localPlayer = Players.LocalPlayer
local rulebookController: any = nil
local cameraController: any = nil
local cctvController: any = nil
local cutsceneController: any = nil
local titleMenuController: any = nil
local atmosphereController: any = nil
local equipmentViewController: any = nil
local pocketController: any = nil

local currentPhase = "TitleMenu"
local isAlive = true
local isShopOpen = false
local activeTab: "Home" | "Loadout" | "Shop" = "Home"
local selectedPocketSlot = 1
local actionBusy = false
local preShiftRemaining = Constants.PreShiftDurationSeconds
local lastPreShiftSyncClock = os.clock()
local lastRenderedSec = -1

local shopState: FreeTimeShopState? = nil

-- Modal UI references
local modalGui: ScreenGui? = nil
local modalBackdrop: TextButton? = nil
local paperPanel: Frame? = nil
local paperShadow: Frame? = nil
local headerTitleLabel: TextLabel? = nil
local coinsBalanceLabel: TextLabel? = nil
local timerLabel: TextLabel? = nil
local closeBtnLabel: TextLabel? = nil
local subNavBar: Frame? = nil
local backHomeBtn: TextButton? = nil
local backHomeLabel: TextLabel? = nil
local loadoutTabBtn: TextButton? = nil
local loadoutTabLabel: TextLabel? = nil
local loadoutTabRail: Frame? = nil
local shopTabBtn: TextButton? = nil
local shopTabLabel: TextLabel? = nil
local shopTabRail: Frame? = nil
local homeContainer: Frame? = nil
local homeBagTitleLabel: TextLabel? = nil
local homeBagHintLabel: TextLabel? = nil
local homeShopTitleLabel: TextLabel? = nil
local homeShopHintLabel: TextLabel? = nil
local loadoutScroll: ScrollingFrame? = nil
local shopScroll: ScrollingFrame? = nil
local toastHolder: Frame? = nil
local toastAccent: Frame? = nil
local toastLabel: TextLabel? = nil
local toastToken = 0

-- Floating waypoint UI references
local waypointGui: ScreenGui? = nil
local waypointCard: Frame? = nil
local waypointHintLabel: TextLabel? = nil
local waypointDistLabel: TextLabel? = nil
local waypointArrow: TextLabel? = nil
local cachedFridge: Instance? = nil
local lastFridgeScanAt = 0
local lastWaypointSec = -1
local lastWaypointDist = -1
local waypointBobClock = 0

local function clonePocketSlots(slots: { PocketSlot }?): { PocketSlot }
	local out: { PocketSlot } = {}
	if type(slots) ~= "table" then
		return out
	end
	for _, entry in ipairs(slots) do
		if type(entry) == "table" and type(entry.Id) == "string" then
			local count = math.max(1, math.floor(tonumber(entry.Count) or 1))
			table.insert(out, { Id = entry.Id, Count = count })
		end
	end
	return out
end

local function normalizeState(raw: { [string]: any }): FreeTimeShopState
	local owned: { [string]: boolean } = {}
	if type(raw.OwnedItems) == "table" then
		for k, v in pairs(raw.OwnedItems) do
			if v == true then
				owned[tostring(k)] = true
			end
		end
	end
	local consumables: { [string]: number } = {}
	if type(raw.Consumables) == "table" then
		for k, v in pairs(raw.Consumables) do
			consumables[tostring(k)] = math.max(0, math.floor(tonumber(v) or 0))
		end
	end
	local eq = if type(raw.EquippedLoadout) == "table" then raw.EquippedLoadout else {}
	local starterTool = if type(eq.StarterTool) == "string" and eq.StarterTool ~= "" then eq.StarterTool else "Flashlight_Standard"
	local cosmeticTitle = if type(eq.CosmeticTitle) == "string" and eq.CosmeticTitle ~= "" then eq.CosmeticTitle else "Title_NightTrainee"
	local charmId = if type(eq.CharmId) == "string" and eq.CharmId ~= "" then eq.CharmId else nil
	local maxSlots = math.clamp(math.floor(tonumber(raw.MaxPocketSlots) or ConsumablesConfig.Pocket.BaseSlots), 1, ConsumablesConfig.Pocket.MaxSlots)
	local extraAttr = localPlayer:GetAttribute("HasExtraSlot") == true or localPlayer:GetAttribute("HasPocketSlotPass") == true

	return {
		MoonCoins = math.max(0, math.floor(tonumber(raw.MoonCoins) or 0)),
		OwnedItems = owned,
		Consumables = consumables,
		EquippedLoadout = {
			StarterTool = starterTool,
			CharmId = charmId,
			CosmeticTitle = cosmeticTitle,
		},
		PocketSlots = clonePocketSlots(raw.PocketSlots :: { PocketSlot }?),
		MaxPocketSlots = maxSlots,
		ExtraSlotOwned = (raw.ExtraSlotOwned == true) or extraAttr,
		PreShiftRemaining = if type(raw.PreShiftRemaining) == "number" then raw.PreShiftRemaining else nil,
		IsPreShift = if type(raw.IsPreShift) == "boolean" then raw.IsPreShift else nil,
	}
end

local function getLiveSecondsRemaining(): number
	if currentPhase ~= "PreShift" then
		return 0
	end
	local elapsed = math.max(0, os.clock() - lastPreShiftSyncClock)
	local remaining = math.max(0, preShiftRemaining - elapsed)
	return math.max(0, math.ceil(remaining))
end

local function formatTimerClock(secInt: number): string
	local clamped = math.max(0, math.floor(secInt))
	local mins = math.floor(clamped / 60)
	local secs = clamped % 60
	return string.format("%02d:%02d", mins, secs)
end

local function showInModalToast(text: string, isDanger: boolean?)
	local holder = toastHolder
	local lbl = toastLabel
	local accent = toastAccent
	if not holder or not lbl or not accent then
		return
	end
	toastToken += 1
	local myToken = toastToken
	local col = if isDanger then Theme.Color.DriedBlood else Theme.Color.SignAmber
	accent.BackgroundColor3 = col
	lbl.TextColor3 = if isDanger then Theme.Color.DriedBlood else Theme.Color.Ballpoint
	lbl.Text = text
	holder.Visible = true
	task.delay(3.5, function()
		if toastToken == myToken and holder then
			holder.Visible = false
		end
	end)
end

local function showWorldToast(text: string, isDanger: boolean?)
	if rulebookController and rulebookController.ShowToast then
		rulebookController:ShowToast(text, isDanger)
	end
end

local function playUiClick()
	if atmosphereController and atmosphereController.PlaySfx then
		atmosphereController:PlaySfx("SfxPageFlip", nil, 1.05, 0.25)
	end
end

local function attachButtonFeedback(
	btn: TextButton,
	baseBg: Color3,
	hoverBg: Color3,
	pressBg: Color3,
	isEnabledFn: (() -> boolean)?
)
	local hovered = false
	local pressed = false
	local function applyVisual()
		local enabled = if isEnabledFn then isEnabledFn() else true
		if not enabled then
			btn.BackgroundColor3 = Theme.Color.PaperShade
			return
		end
		if pressed then
			btn.BackgroundColor3 = pressBg
		elseif hovered then
			btn.BackgroundColor3 = hoverBg
		else
			btn.BackgroundColor3 = baseBg
		end
	end
	btn.MouseEnter:Connect(function()
		hovered = true
		applyVisual()
	end)
	btn.MouseLeave:Connect(function()
		hovered = false
		pressed = false
		applyVisual()
	end)
	btn.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			pressed = true
			applyVisual()
		end
	end)
	btn.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			pressed = false
			if input.UserInputType == Enum.UserInputType.Touch then
				hovered = false
			end
			applyVisual()
		end
	end)
	applyVisual()
end

-- Creates a framed paper card with SketchBorder on outer Frame and UIPadding strictly inside child Body Frame.
local function createPaperCard(parent: Instance, name: string, layoutOrder: number, size: UDim2, padPx: number?): (Frame, Frame)
	local card = Instance.new("Frame")
	card.Name = name
	card.LayoutOrder = layoutOrder
	card.Size = size
	card.BackgroundColor3 = Theme.Color.StripPaper
	card.BackgroundTransparency = Theme.Alpha.Paper
	card.BorderSizePixel = 0
	card.ZIndex = 10
	card.Parent = parent
	Theme.Corner(card, 2)
	Theme.Stroke(card, Theme.Color.Ballpoint, 1, 0.55)
	Theme.SketchBorder(card, Theme.Color.Ballpoint, 0.26, 13, 0)

	local body = Instance.new("Frame")
	body.Name = "CardBody"
	body.Size = UDim2.fromScale(1, 1)
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.ZIndex = 11
	body.Parent = card

	local p = padPx or 10
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, p)
	pad.PaddingRight = UDim.new(0, p)
	pad.PaddingTop = UDim.new(0, p)
	pad.PaddingBottom = UDim.new(0, p)
	pad.Parent = body

	return card, body
end

-- Creates a touch-safe paper-framed button (>= 44x44) color-coded by role with hover/press feedback.
local function createActionButton(
	parent: Instance,
	name: string,
	size: UDim2,
	text: string,
	variant: "Primary" | "Secondary" | "Robux" | "Danger" | "Stamp",
	onTap: (() -> ())?
): (TextButton, TextLabel)
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.Size = size
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.Text = ""
	btn.ZIndex = 12
	btn.Parent = parent
	Theme.Corner(btn, 2)

	local sizeGuard = Instance.new("UISizeConstraint")
	sizeGuard.MinSize = Vector2.new(Theme.MinTouchTarget, Theme.MinTouchTarget)
	sizeGuard.Parent = btn

	local baseBg = Theme.Color.StripPaper
	local hoverBg = Theme.Color.Cream
	local pressBg = Theme.Color.PaperShade
	local strokeCol = Theme.Color.Ballpoint
	local accentCol = Theme.Color.Ballpoint
	local textCol = Theme.Color.Ballpoint
	local bgAlpha = 0

	if variant == "Primary" then
		-- Moon Coins / Primary buy: warm honey paper + orange-amber frame
		baseBg = Color3.fromRGB(252, 243, 224)
		hoverBg = Color3.fromRGB(255, 248, 234)
		pressBg = Color3.fromRGB(236, 222, 194)
		strokeCol = Theme.Color.SignAmber
		accentCol = Theme.Color.SignAmber
		textCol = Theme.Color.Ballpoint
	elseif variant == "Robux" then
		-- Robux buy: soft mint paper + emerald Robux frame
		baseBg = Color3.fromRGB(236, 247, 239)
		hoverBg = Color3.fromRGB(244, 252, 246)
		pressBg = Color3.fromRGB(216, 234, 222)
		strokeCol = Color3.fromRGB(34, 148, 86)
		accentCol = Color3.fromRGB(34, 148, 86)
		textCol = Color3.fromRGB(20, 88, 50)
	elseif variant == "Danger" then
		-- Unequip / Danger: soft blush paper + dried-blood frame
		baseBg = Color3.fromRGB(252, 238, 236)
		hoverBg = Color3.fromRGB(255, 245, 244)
		pressBg = Color3.fromRGB(238, 214, 210)
		strokeCol = Theme.Color.DriedBlood
		accentCol = Theme.Color.DriedBlood
		textCol = Theme.Color.DriedBlood
	elseif variant == "Stamp" then
		baseBg = Theme.Color.PaperShade
		hoverBg = Theme.Color.PaperShade
		pressBg = Theme.Color.PaperShade
		strokeCol = Theme.Color.DriedBlood
		accentCol = Theme.Color.DriedBlood
		textCol = Theme.Color.DriedBlood
		bgAlpha = 0.45
		btn.Active = false
	end

	btn.BackgroundColor3 = baseBg
	btn.BackgroundTransparency = bgAlpha
	Theme.Stroke(btn, strokeCol, if variant == "Stamp" then 1.5 else 1.4, if variant == "Stamp" then Theme.Alpha.Stamp else 0.15)
	Theme.SketchBorder(btn, Theme.Color.Ballpoint, 0.28, 13, 0)

	local accentStrip = Instance.new("Frame")
	accentStrip.Name = "PaperColorAccent"
	accentStrip.Size = UDim2.new(0, 4, 1, 0)
	accentStrip.BackgroundColor3 = accentCol
	accentStrip.BackgroundTransparency = if variant == "Stamp" then 0.35 else 0.1
	accentStrip.BorderSizePixel = 0
	accentStrip.ZIndex = 13
	accentStrip.Parent = btn

	local padWrap = Instance.new("Frame")
	padWrap.Name = "LabelWrap"
	padWrap.Size = UDim2.fromScale(1, 1)
	padWrap.BackgroundTransparency = 1
	padWrap.ZIndex = 13
	padWrap.Parent = btn

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.Parent = padWrap

	local lbl = Instance.new("TextLabel")
	lbl.Name = "Label"
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.BackgroundTransparency = 1
	lbl.Font = Theme.Font.Printed
	lbl.TextScaled = true
	lbl.TextColor3 = textCol
	lbl.Text = text
	lbl.ZIndex = 13
	lbl.Parent = padWrap

	local cap = Instance.new("UITextSizeConstraint")
	cap.MinTextSize = 12
	cap.MaxTextSize = Theme.TextSize.Body
	cap.Parent = lbl

	if variant ~= "Stamp" then
		attachButtonFeedback(btn, baseBg, hoverBg, pressBg, nil)
		if onTap then
			TouchTap.Bind(btn, onTap)
		end
	end

	return btn, lbl
end

local function createPosterThumb(parent: Instance, itemId: string, pxSize: number, fallbackBadge: string?): Frame
	local posterInfo = ShopPosterAssets.Get(itemId)
	local imgId = if posterInfo then posterInfo.ImageId else ""
	local bgCol = if posterInfo then posterInfo.BgColor else Theme.Color.DutyPaper
	local accentCol = if posterInfo then posterInfo.AccentColor else Theme.Color.DriedBlood

	local frame = Instance.new("Frame")
	frame.Name = `Thumb_{itemId}`
	frame.Size = UDim2.fromOffset(pxSize, pxSize)
	frame.BackgroundColor3 = bgCol
	frame.BorderSizePixel = 0
	frame.ClipsDescendants = true
	frame.ZIndex = 12
	frame.Parent = parent
	Theme.Corner(frame, 2)
	Theme.Stroke(frame, Theme.Color.Ballpoint, 1.1, 0.35)

	if imgId ~= "" then
		local img = Instance.new("ImageLabel")
		img.Name = "PosterImage"
		img.Size = UDim2.fromScale(1, 1)
		img.BackgroundTransparency = 1
		img.Image = imgId
		img.ScaleType = Enum.ScaleType.Fit
		img.ZIndex = 13
		img.Parent = frame
	else
		local inner = Instance.new("Frame")
		inner.Position = UDim2.fromOffset(4, 4)
		inner.Size = UDim2.new(1, -8, 1, -8)
		inner.BackgroundTransparency = 1
		inner.ZIndex = 13
		inner.Parent = frame
		Theme.Stroke(inner, accentCol, 1.2, 0.3)

		local glyph = Instance.new("TextLabel")
		glyph.Size = UDim2.fromScale(1, 1)
		glyph.BackgroundTransparency = 1
		glyph.Font = Theme.Font.Machine
		glyph.TextScaled = true
		glyph.TextColor3 = accentCol
		glyph.Text = fallbackBadge or "?"
		glyph.ZIndex = 14
		glyph.Parent = frame
		local cap = Instance.new("UITextSizeConstraint")
		cap.MinTextSize = 14
		cap.MaxTextSize = 24
		cap.Parent = glyph
	end

	return frame
end

local renderModalContent: () -> ()

local function setShopOpen(open: boolean, immediate: boolean?)
	if isShopOpen == open then
		return
	end
	isShopOpen = open
	if modalBackdrop then
		modalBackdrop.Visible = open
	end
	if modalGui then
		modalGui.Enabled = open
	end
	if open then
		activeTab = "Home"
		lastRenderedSec = -1
		renderModalContent()
	elseif immediate and toastHolder then
		toastHolder.Visible = false
	end
	if equipmentViewController and equipmentViewController.RefreshHotbarVisibility then
		equipmentViewController:RefreshHotbarVisibility()
	end
	if pocketController and pocketController.RefreshVisibility then
		pocketController:RefreshVisibility()
	end
end

local function handleActionResult(ok: boolean, res: any, action: Types.FreeTimeShopActionKind)
	if ok then
		if type(res) == "table" then
			shopState = normalizeState(res)
			if type((res :: any).PreShiftRemaining) == "number" then
				preShiftRemaining = math.max(0, (res :: any).PreShiftRemaining)
				lastPreShiftSyncClock = os.clock()
			end
			if (res :: any).IsPreShift == false then
				setShopOpen(false, true)
				return
			end
		end
		playUiClick()
		renderModalContent()
		return
	end

	local errCode = tostring(res or "")
	if errCode == "NotConfigured" then
		showInModalToast(i18n.Translate("freetime.robux_not_configured"), false)
	elseif errCode == "AlreadyOwned" then
		showInModalToast(i18n.Translate("freetime.unlocked_badge"), false)
	elseif errCode == "NotPreShift" then
		setShopOpen(false, true)
		showWorldToast(i18n.Translate("freetime.ended_closed"), false)
	elseif errCode == "InsufficientCoins" then
		showInModalToast(i18n.Translate("menu.not_enough_coins"), true)
	elseif action == "BuyRobux" and errCode == "" then
		showInModalToast(i18n.Translate("freetime.robux_not_configured"), false)
	elseif errCode ~= "" then
		showInModalToast(errCode, true)
	end
end

local function invokeShopAction(action: Types.FreeTimeShopActionKind, payload: { [string]: any }?)
	if actionBusy then
		return
	end
	actionBusy = true
	task.spawn(function()
		local okCall, okServer, res = pcall(function()
			local fn = Remotes.GetFunction("Shift", "FreeTimeShopAction")
			return fn:InvokeServer(action, payload)
		end)
		actionBusy = false
		if not okCall then
			showInModalToast(tostring(okServer), true)
			return
		end
		handleActionResult(okServer == true, res, action)
	end)
end

local function clearScrollChildren(scroll: ScrollingFrame)
	for _, child in ipairs(scroll:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function restoreScrollY(scroll: ScrollingFrame, targetY: number)
	if targetY <= 0 then
		return
	end
	task.spawn(function()
		for _ = 1, 8 do
			RunService.Heartbeat:Wait()
			if not scroll.Parent then
				return
			end
			if scroll.AbsoluteCanvasSize.Y - scroll.AbsoluteWindowSize.Y >= targetY - 1 then
				break
			end
		end
		if scroll.Parent then
			scroll.CanvasPosition = Vector2.new(0, targetY)
		end
	end)
end

local function switchTab(tab: "Home" | "Loadout" | "Shop")
	if activeTab == tab then
		return
	end
	activeTab = tab
	playUiClick()
	renderModalContent()
end

local function renderHeader()
	local state = shopState
	local coins = if state then state.MoonCoins else 0
	local secInt = getLiveSecondsRemaining()
	lastRenderedSec = secInt

	if headerTitleLabel then
		headerTitleLabel.Text = i18n.Translate("freetime.title", { sec = tostring(secInt) })
	end
	if coinsBalanceLabel then
		coinsBalanceLabel.Text = i18n.Translate("freetime.coins_balance", { coins = tostring(coins) })
	end
	if timerLabel then
		timerLabel.Text = formatTimerClock(secInt)
		timerLabel.TextColor3 = if secInt <= 10 then Theme.Color.DriedBlood else Theme.Color.Ballpoint
	end
	if closeBtnLabel then
		closeBtnLabel.Text = "X"
	end
	if backHomeLabel then
		backHomeLabel.Text = i18n.Translate("freetime.back_home")
	end
	if homeBagTitleLabel then
		homeBagTitleLabel.Text = i18n.Translate("freetime.tab_loadout")
	end
	if homeBagHintLabel then
		homeBagHintLabel.Text = i18n.Translate("freetime.home_bag_hint")
	end
	if homeShopTitleLabel then
		homeShopTitleLabel.Text = i18n.Translate("freetime.tab_shop")
	end
	if homeShopHintLabel then
		homeShopHintLabel.Text = i18n.Translate("freetime.home_shop_hint")
	end
	if loadoutTabLabel then
		loadoutTabLabel.Text = i18n.Translate("freetime.tab_loadout")
	end
	if shopTabLabel then
		shopTabLabel.Text = i18n.Translate("freetime.tab_shop")
	end

	local isHome = (activeTab == "Home")
	local isLoadout = (activeTab == "Loadout")
	local isShop = (activeTab == "Shop")

	if homeContainer then
		homeContainer.Visible = isHome
	end
	if subNavBar then
		subNavBar.Visible = not isHome
	end
	if loadoutTabBtn and loadoutTabLabel and loadoutTabRail then
		loadoutTabBtn.BackgroundColor3 = if isLoadout then Theme.Color.StripPaper else Theme.Color.PaperShade
		loadoutTabBtn.BackgroundTransparency = if isLoadout then 0 else 0.35
		loadoutTabLabel.TextColor3 = if isLoadout then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted
		loadoutTabRail.Visible = isLoadout
	end
	if shopTabBtn and shopTabLabel and shopTabRail then
		shopTabBtn.BackgroundColor3 = if isShop then Theme.Color.StripPaper else Theme.Color.PaperShade
		shopTabBtn.BackgroundTransparency = if isShop then 0 else 0.35
		shopTabLabel.TextColor3 = if isShop then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted
		shopTabRail.Visible = isShop
	end
	if loadoutScroll then
		loadoutScroll.Visible = isLoadout
	end
	if shopScroll then
		shopScroll.Visible = isShop
	end
end

local function makeSectionHeading(parent: Instance, layoutOrder: number, text: string)
	local lbl = Instance.new("TextLabel")
	lbl.Name = `Section_{layoutOrder}`
	lbl.LayoutOrder = layoutOrder
	lbl.Size = UDim2.new(1, 0, 0, 26)
	lbl.BackgroundTransparency = 1
	lbl.Font = Theme.Font.Printed
	lbl.TextSize = Theme.TextSize.Lead
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	lbl.TextColor3 = Theme.Color.DriedBlood
	lbl.Text = text
	lbl.ZIndex = 11
	lbl.Parent = parent
end

local function renderLoadoutTab(state: FreeTimeShopState)
	local scroll = loadoutScroll
	if not scroll then
		return
	end
	local keepY = scroll.CanvasPosition.Y
	clearScrollChildren(scroll)

	-- 1. Starter Flashlight Selection
	makeSectionHeading(scroll, 1, i18n.Translate("freetime.starter_flashlight"))

	local flashRow = Instance.new("Frame")
	flashRow.Name = "StarterFlashlightRow"
	flashRow.LayoutOrder = 2
	flashRow.Size = UDim2.new(1, 0, 0, 146)
	flashRow.BackgroundTransparency = 1
	flashRow.ZIndex = 10
	flashRow.Parent = scroll

	local flashIds = { "Flashlight_Standard", "Flashlight_Pro" }
	for idx, itemId in ipairs(flashIds) do
		local shopDef = ShopAndCodexConfig.ShopItems[itemId]
		if not shopDef then
			continue
		end
		local xScale = if idx == 1 then 0 else 0.5
		local xOffset = if idx == 1 then 0 else 5
		local card, body = createPaperCard(
			flashRow,
			`FlashCard_{itemId}`,
			idx,
			UDim2.new(0.5, -5, 1, 0),
			10
		)
		card.Position = UDim2.new(xScale, xOffset, 0, 0)

		local topInfo = Instance.new("Frame")
		topInfo.Size = UDim2.new(1, 0, 0, 68)
		topInfo.BackgroundTransparency = 1
		topInfo.ZIndex = 11
		topInfo.Parent = body

		local thumb = createPosterThumb(topInfo, itemId, 60, if itemId == "Flashlight_Pro" then "PRO" else "STD")
		thumb.Position = UDim2.fromOffset(0, 2)

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Position = UDim2.fromOffset(70, 0)
		nameLbl.Size = UDim2.new(1, -70, 0, 22)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = Theme.Font.Printed
		nameLbl.TextScaled = true
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.TextColor3 = Theme.Color.Ballpoint
		nameLbl.Text = i18n.Translate(shopDef.NameKey)
		nameLbl.ZIndex = 12
		nameLbl.Parent = topInfo
		local nCap = Instance.new("UITextSizeConstraint")
		nCap.MinTextSize = 13
		nCap.MaxTextSize = Theme.TextSize.Body
		nCap.Parent = nameLbl

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.fromOffset(70, 24)
		descLbl.Size = UDim2.new(1, -70, 0, 42)
		descLbl.BackgroundTransparency = 1
		descLbl.Font = Theme.Font.Hand
		descLbl.TextSize = 15
		descLbl.TextWrapped = true
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.TextColor3 = Theme.Color.PaperInkMuted
		descLbl.Text = i18n.Translate(shopDef.DescriptionKey)
		descLbl.ZIndex = 12
		descLbl.Parent = topInfo

		local owned = (itemId == "Flashlight_Standard") or (state.OwnedItems[itemId] == true)
		local equipped = state.EquippedLoadout.StarterTool == itemId
		if equipped then
			local stampBtn = createActionButton(
				body,
				"EquippedBtn",
				UDim2.new(1, 0, 0, 44),
				i18n.Translate("freetime.equipped_badge"),
				"Stamp",
				nil
			)
			stampBtn.Position = UDim2.new(0, 0, 1, -44)
		elseif owned then
			local equipBtn = createActionButton(
				body,
				"EquipBtn",
				UDim2.new(1, 0, 0, 44),
				i18n.Translate("freetime.equip_btn"),
				"Primary",
				function()
					invokeShopAction("EquipStarterTool", { ItemId = itemId })
				end
			)
			equipBtn.Position = UDim2.new(0, 0, 1, -44)
		else
			local buyBtn = createActionButton(
				body,
				"BuyCoinsBtn",
				UDim2.new(0.58, -3, 0, 44),
				i18n.Translate("freetime.buy_coins", { price = tostring(shopDef.PriceMoonCoins) }),
				"Primary",
				function()
					invokeShopAction("BuyMoonCoins", { ItemId = itemId })
				end
			)
			buyBtn.Position = UDim2.new(0, 0, 1, -44)

			local goShopBtn = createActionButton(
				body,
				"GoShopBtn",
				UDim2.new(0.42, -3, 0, 44),
				i18n.Translate("freetime.tab_shop"),
				"Secondary",
				function()
					switchTab("Shop")
				end
			)
			goShopBtn.Position = UDim2.new(0.58, 3, 1, -44)
		end
	end

	-- 2. Pocket Slots ([4] & [5])
	makeSectionHeading(scroll, 3, i18n.Translate("freetime.pocket_title"))

	local maxPocketSlots = math.clamp(state.MaxPocketSlots, 1, ConsumablesConfig.Pocket.MaxSlots)
	if selectedPocketSlot < 1 or selectedPocketSlot > maxPocketSlots then
		selectedPocketSlot = 1
	end

	local slotsRow = Instance.new("Frame")
	slotsRow.Name = "ActivePocketSlotsRow"
	slotsRow.LayoutOrder = 4
	slotsRow.Size = UDim2.new(1, 0, 0, 152)
	slotsRow.BackgroundTransparency = 1
	slotsRow.ZIndex = 10
	slotsRow.Parent = scroll

	local inPocketMap: { [string]: number } = {}
	for i, slotEntry in ipairs(state.PocketSlots) do
		inPocketMap[slotEntry.Id] = i
	end

	for slotIdx = 1, maxPocketSlots do
		local entry: PocketSlot? = state.PocketSlots[slotIdx]
		local def = if entry then ConsumablesConfig.Get(entry.Id) else nil
		local isSelectedTarget = (selectedPocketSlot == slotIdx)

		local card, body = createPaperCard(
			slotsRow,
			`PocketSlotCard_{slotIdx}`,
			slotIdx,
			UDim2.new(1 / maxPocketSlots, -5, 1, 0),
			10
		)
		card.Position = UDim2.new((slotIdx - 1) / maxPocketSlots, if slotIdx > 1 then 5 else 0, 0, 0)
		local borderImg = card:FindFirstChild("SketchBorder")
		if borderImg and borderImg:IsA("ImageLabel") then
			borderImg.ImageColor3 = if isSelectedTarget then Theme.Color.SignAmber else Theme.Color.Ballpoint
			borderImg.ImageTransparency = if isSelectedTarget then 0.08 else 0.28
		end

		local slotHeader = Instance.new("TextLabel")
		slotHeader.Size = UDim2.new(1, 0, 0, 20)
		slotHeader.BackgroundTransparency = 1
		slotHeader.Font = Theme.Font.Machine
		slotHeader.TextSize = Theme.TextSize.Caption
		slotHeader.TextXAlignment = Enum.TextXAlignment.Left
		slotHeader.TextColor3 = if isSelectedTarget then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted
		slotHeader.Text = `{i18n.Translate("freetime.slot_label", { n = tostring(slotIdx) })} [{slotIdx + 3}]`
		slotHeader.ZIndex = 12
		slotHeader.Parent = body

		if entry and def then
			local stockInBag = state.Consumables[def.Id] or 0

			local infoRow = Instance.new("Frame")
			infoRow.Position = UDim2.fromOffset(0, 24)
			infoRow.Size = UDim2.new(1, 0, 0, 52)
			infoRow.BackgroundTransparency = 1
			infoRow.ZIndex = 11
			infoRow.Parent = body

			local thumb = createPosterThumb(infoRow, def.Id, 46)
			thumb.Position = UDim2.fromOffset(0, 3)

			local itemNameLbl = Instance.new("TextLabel")
			itemNameLbl.Position = UDim2.fromOffset(54, 2)
			itemNameLbl.Size = UDim2.new(1, -54, 0, 22)
			itemNameLbl.BackgroundTransparency = 1
			itemNameLbl.Font = Theme.Font.Printed
			itemNameLbl.TextScaled = true
			itemNameLbl.TextXAlignment = Enum.TextXAlignment.Left
			itemNameLbl.TextTruncate = Enum.TextTruncate.AtEnd
			itemNameLbl.TextColor3 = Theme.Color.Ballpoint
			itemNameLbl.Text = i18n.Translate(def.NameKey)
			itemNameLbl.ZIndex = 12
			itemNameLbl.Parent = infoRow
			local iCap = Instance.new("UITextSizeConstraint")
			iCap.MinTextSize = 13
			iCap.MaxTextSize = Theme.TextSize.Body
			iCap.Parent = itemNameLbl

			local countLbl = Instance.new("TextLabel")
			countLbl.Position = UDim2.fromOffset(54, 26)
			countLbl.Size = UDim2.new(1, -54, 0, 22)
			countLbl.BackgroundTransparency = 1
			countLbl.Font = Theme.Font.Machine
			countLbl.TextSize = Theme.TextSize.Body
			countLbl.TextXAlignment = Enum.TextXAlignment.Left
			countLbl.TextColor3 = Theme.Color.DriedBlood
			countLbl.Text = `×{entry.Count}/{def.MaxPerSlot}  ({i18n.Translate("freetime.owned_count", { count = tostring(stockInBag) })})`
			countLbl.ZIndex = 12
			countLbl.Parent = infoRow

			local controls = Instance.new("Frame")
			controls.Position = UDim2.new(0, 0, 1, -44)
			controls.Size = UDim2.new(1, 0, 0, 44)
			controls.BackgroundTransparency = 1
			controls.ZIndex = 11
			controls.Parent = body

			local minusBtn = createActionButton(
				controls,
				"MinusBtn",
				UDim2.fromOffset(44, 44),
				"-",
				"Secondary",
				function()
					local desired = clonePocketSlots(state.PocketSlots)
					if desired[slotIdx] then
						if desired[slotIdx].Count > 1 then
							desired[slotIdx].Count -= 1
						else
							table.remove(desired, slotIdx)
						end
						invokeShopAction("SetPocketSlots", { Slots = desired })
					end
				end
			)
			minusBtn.Position = UDim2.fromOffset(0, 0)

			local canAddMore = entry.Count < def.MaxPerSlot and stockInBag > 0
			local plusBtn = createActionButton(
				controls,
				"PlusBtn",
				UDim2.fromOffset(44, 44),
				"+",
				if canAddMore then "Primary" else "Stamp",
				if canAddMore
					then function()
						local desired = clonePocketSlots(state.PocketSlots)
						if desired[slotIdx] then
							desired[slotIdx].Count += 1
							invokeShopAction("SetPocketSlots", { Slots = desired })
						end
					end
					else nil
			)
			plusBtn.Position = UDim2.fromOffset(50, 0)

			local removeBtn = createActionButton(
				controls,
				"RemoveBtn",
				UDim2.new(1, -100, 0, 44),
				i18n.Translate("freetime.unequip_btn"),
				"Danger",
				function()
					local desired = clonePocketSlots(state.PocketSlots)
					if slotIdx <= #desired then
						table.remove(desired, slotIdx)
						invokeShopAction("SetPocketSlots", { Slots = desired })
					end
				end
			)
			removeBtn.Position = UDim2.fromOffset(100, 0)
		else
			local emptyBtn = Instance.new("TextButton")
			emptyBtn.Name = "SelectEmptySlotBtn"
			emptyBtn.Position = UDim2.fromOffset(0, 26)
			emptyBtn.Size = UDim2.new(1, 0, 1, -26)
			emptyBtn.BackgroundColor3 = Theme.Color.Cream
			emptyBtn.BackgroundTransparency = 0.45
			emptyBtn.BorderSizePixel = 0
			emptyBtn.AutoButtonColor = false
			emptyBtn.Font = Theme.Font.Hand
			emptyBtn.TextSize = Theme.TextSize.Lead
			emptyBtn.TextColor3 = Theme.Color.PaperInkMuted
			emptyBtn.Text = i18n.Translate("freetime.pocket_empty")
			emptyBtn.ZIndex = 12
			emptyBtn.Parent = body
			Theme.Corner(emptyBtn, 3)
			Theme.Stroke(emptyBtn, if isSelectedTarget then Theme.Color.SignAmber else Theme.Color.PaperShade, 1.2, 0.25)

			local pickIdx = slotIdx
			attachButtonFeedback(emptyBtn, Theme.Color.Cream, Theme.Color.StripPaper, Theme.Color.PaperShade, nil)
			TouchTap.Bind(emptyBtn, function()
				selectedPocketSlot = pickIdx
				playUiClick()
				renderModalContent()
			end)
		end
	end

	-- 3. Consumables Stock Picker to fill/swap slots
	local listWrap = Instance.new("Frame")
	listWrap.Name = "PocketInventoryList"
	listWrap.LayoutOrder = 5
	listWrap.AutomaticSize = Enum.AutomaticSize.Y
	listWrap.Size = UDim2.new(1, 0, 0, 0)
	listWrap.BackgroundTransparency = 1
	listWrap.ZIndex = 10
	listWrap.Parent = scroll

	local listLayout = Instance.new("UIListLayout")
	listLayout.FillDirection = Enum.FillDirection.Vertical
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Padding = UDim.new(0, 8)
	listLayout.Parent = listWrap

	for idx, def in ipairs(ConsumablesConfig.List()) do
		local stock = state.Consumables[def.Id] or 0
		local equippedSlot = inPocketMap[def.Id]
		local card, body = createPaperCard(
			listWrap,
			`PocketPick_{def.Id}`,
			idx,
			UDim2.new(1, 0, 0, 68),
			8
		)
		card.BackgroundTransparency = if stock > 0 or equippedSlot ~= nil then 0 else 0.22

		local thumb = createPosterThumb(body, def.Id, 48)
		thumb.Position = UDim2.fromOffset(0, 2)

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Position = UDim2.fromOffset(58, 2)
		nameLbl.Size = UDim2.new(1, -206, 0, 24)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = Theme.Font.Printed
		nameLbl.TextScaled = true
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.TextColor3 = Theme.Color.Ballpoint
		nameLbl.Text = i18n.Translate(def.NameKey)
		nameLbl.ZIndex = 12
		nameLbl.Parent = body
		local nCap = Instance.new("UITextSizeConstraint")
		nCap.MinTextSize = 13
		nCap.MaxTextSize = Theme.TextSize.Body
		nCap.Parent = nameLbl

		local ownedLbl = Instance.new("TextLabel")
		ownedLbl.Position = UDim2.fromOffset(58, 28)
		ownedLbl.Size = UDim2.new(1, -206, 0, 20)
		ownedLbl.BackgroundTransparency = 1
		ownedLbl.Font = Theme.Font.Hand
		ownedLbl.TextSize = 15
		ownedLbl.TextXAlignment = Enum.TextXAlignment.Left
		ownedLbl.TextColor3 = if stock > 0 then Theme.Color.Ballpoint else Theme.Color.PaperInkMuted
		ownedLbl.Text = i18n.Translate("freetime.owned_count", { count = tostring(stock) })
		ownedLbl.ZIndex = 12
		ownedLbl.Parent = body

		if equippedSlot ~= nil then
			local stampBtn = createActionButton(
				body,
				"InSlotStamp",
				UDim2.fromOffset(138, 44),
				i18n.Translate("freetime.equipped_badge"),
				"Stamp",
				nil
			)
			stampBtn.AnchorPoint = Vector2.new(1, 0.5)
			stampBtn.Position = UDim2.new(1, 0, 0.5, 0)
		elseif stock > 0 then
			local addBtn = createActionButton(
				body,
				"AddPocketBtn",
				UDim2.fromOffset(138, 44),
				i18n.Translate("freetime.pocket_add"),
				"Primary",
				function()
					local desired = clonePocketSlots(state.PocketSlots)
					local pick: PocketSlot = { Id = def.Id, Count = 1 }
					if #desired < maxPocketSlots then
						table.insert(desired, pick)
					else
						local targetIdx = math.clamp(selectedPocketSlot, 1, maxPocketSlots)
						desired[targetIdx] = pick
					end
					invokeShopAction("SetPocketSlots", { Slots = desired })
				end
			)
			addBtn.AnchorPoint = Vector2.new(1, 0.5)
			addBtn.Position = UDim2.new(1, 0, 0.5, 0)
		else
			local shopJumpBtn = createActionButton(
				body,
				"BuyMoreBtn",
				UDim2.fromOffset(138, 44),
				i18n.Translate("freetime.tab_shop"),
				"Secondary",
				function()
					switchTab("Shop")
				end
			)
			shopJumpBtn.AnchorPoint = Vector2.new(1, 0.5)
			shopJumpBtn.Position = UDim2.new(1, 0, 0.5, 0)
		end
	end

	restoreScrollY(scroll, keepY)
end

local function renderShopTab(state: FreeTimeShopState)
	local scroll = shopScroll
	if not scroll then
		return
	end
	local keepY = scroll.CanvasPosition.Y
	clearScrollChildren(scroll)

	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end

	makeSectionHeading(scroll, nextOrder(), i18n.Translate("menu.shop_section_gear"))

	-- 1. Shop Flashlight_Pro (Coins + Robux)
	local proDef = ShopAndCodexConfig.ShopItems.Flashlight_Pro
	if proDef then
		local proCard, proBody = createPaperCard(scroll, "ShopCard_Flashlight_Pro", nextOrder(), UDim2.new(1, 0, 0, 114), 10)
		proCard.BackgroundColor3 = Theme.Color.StripPaper

		local thumb = createPosterThumb(proBody, "Flashlight_Pro", 86, "PRO")
		thumb.Position = UDim2.fromOffset(0, 4)

		local infoWrap = Instance.new("Frame")
		infoWrap.Position = UDim2.fromOffset(96, 2)
		infoWrap.Size = UDim2.new(1, -314, 1, -4)
		infoWrap.BackgroundTransparency = 1
		infoWrap.ZIndex = 11
		infoWrap.Parent = proBody

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Size = UDim2.new(1, 0, 0, 26)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = Theme.Font.Printed
		nameLbl.TextScaled = true
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.TextColor3 = Theme.Color.Ballpoint
		nameLbl.Text = i18n.Translate(proDef.NameKey)
		nameLbl.ZIndex = 12
		nameLbl.Parent = infoWrap
		local pCap = Instance.new("UITextSizeConstraint")
		pCap.MinTextSize = 14
		pCap.MaxTextSize = Theme.TextSize.Lead
		pCap.Parent = nameLbl

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.fromOffset(0, 28)
		descLbl.Size = UDim2.new(1, 0, 0, 38)
		descLbl.BackgroundTransparency = 1
		descLbl.Font = Theme.Font.Hand
		descLbl.TextSize = 16
		descLbl.TextWrapped = true
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.TextColor3 = Theme.Color.PaperInkMuted
		descLbl.Text = i18n.Translate(proDef.DescriptionKey)
		descLbl.ZIndex = 12
		descLbl.Parent = infoWrap

		local ownedPro = state.OwnedItems.Flashlight_Pro == true
		local equippedPro = state.EquippedLoadout.StarterTool == "Flashlight_Pro"
		local statusLbl = Instance.new("TextLabel")
		statusLbl.Position = UDim2.fromOffset(0, 70)
		statusLbl.Size = UDim2.new(1, 0, 0, 20)
		statusLbl.BackgroundTransparency = 1
		statusLbl.Font = Theme.Font.Printed
		statusLbl.TextSize = Theme.TextSize.Caption
		statusLbl.TextXAlignment = Enum.TextXAlignment.Left
		statusLbl.TextColor3 = if ownedPro then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted
		statusLbl.Text = if equippedPro
			then i18n.Translate("freetime.equipped_badge")
			elseif ownedPro then i18n.Translate("menu.owned")
			else i18n.Translate("shop.badge_gear")
		statusLbl.ZIndex = 12
		statusLbl.Parent = infoWrap

		local btnCol = Instance.new("Frame")
		btnCol.AnchorPoint = Vector2.new(1, 0.5)
		btnCol.Position = UDim2.new(1, 0, 0.5, 0)
		btnCol.Size = UDim2.fromOffset(208, 94)
		btnCol.BackgroundTransparency = 1
		btnCol.ZIndex = 11
		btnCol.Parent = proBody

		if equippedPro then
			local stamp = createActionButton(
				btnCol,
				"EquippedProStamp",
				UDim2.new(1, 0, 0, 48),
				i18n.Translate("freetime.equipped_badge"),
				"Stamp",
				nil
			)
			stamp.Position = UDim2.new(0, 0, 0.5, -24)
		elseif ownedPro then
			local equipBtn = createActionButton(
				btnCol,
				"EquipProBtn",
				UDim2.new(1, 0, 0, 48),
				i18n.Translate("freetime.equip_btn"),
				"Primary",
				function()
					invokeShopAction("EquipStarterTool", { ItemId = "Flashlight_Pro" })
				end
			)
			equipBtn.Position = UDim2.new(0, 0, 0.5, -24)
		else
			local coinsBtn = createActionButton(
				btnCol,
				"BuyProCoinsBtn",
				UDim2.new(1, 0, 0, 44),
				i18n.Translate("freetime.buy_coins", { price = tostring(proDef.PriceMoonCoins) }),
				"Primary",
				function()
					invokeShopAction("BuyMoonCoins", { ItemId = "Flashlight_Pro" })
				end
			)
			coinsBtn.Position = UDim2.fromOffset(0, 0)

			local proRobux = RobuxPriceResolver.GetDisplayPrice("Flashlight_Pro", MonetizationConfig.FlashlightProProduct.Robux)
			local robuxBtn = createActionButton(
				btnCol,
				"BuyProRobuxBtn",
				UDim2.new(1, 0, 0, 44),
				i18n.Translate("freetime.buy_gamepass", {
					robux = tostring(proRobux),
				}),
				"Robux",
				function()
					invokeShopAction("BuyRobux", { Kind = "Product", TargetId = "Flashlight_Pro" })
				end
			)
			robuxBtn.Position = UDim2.fromOffset(0, 50)
		end
	end

	-- 2. 3rd Hand Equipment Slot GamePass
	local extraCard, extraBody = createPaperCard(scroll, "ShopCard_ExtraEquipSlot", nextOrder(), UDim2.new(1, 0, 0, 102), 10)
	extraCard.BackgroundColor3 = Theme.Color.StripPaper

	local extraThumb = createPosterThumb(extraBody, "ExtraEquipSlot", 74, "[3]")
	extraThumb.Position = UDim2.fromOffset(0, 4)

	local extraTitle = Instance.new("TextLabel")
	extraTitle.Position = UDim2.fromOffset(86, 6)
	extraTitle.Size = UDim2.new(1, -304, 0, 26)
	extraTitle.BackgroundTransparency = 1
	extraTitle.Font = Theme.Font.Printed
	extraTitle.TextScaled = true
	extraTitle.TextXAlignment = Enum.TextXAlignment.Left
	extraTitle.TextTruncate = Enum.TextTruncate.AtEnd
	extraTitle.TextColor3 = Theme.Color.Ballpoint
	extraTitle.Text = i18n.Translate("freetime.extralot_title")
	extraTitle.ZIndex = 12
	extraTitle.Parent = extraBody
	local eCap = Instance.new("UITextSizeConstraint")
	eCap.MinTextSize = 14
	eCap.MaxTextSize = Theme.TextSize.Lead
	eCap.Parent = extraTitle

	local extraDesc = Instance.new("TextLabel")
	extraDesc.Position = UDim2.fromOffset(86, 34)
	extraDesc.Size = UDim2.new(1, -304, 0, 44)
	extraDesc.BackgroundTransparency = 1
	extraDesc.Font = Theme.Font.Hand
	extraDesc.TextSize = 16
	extraDesc.TextWrapped = true
	extraDesc.TextXAlignment = Enum.TextXAlignment.Left
	extraDesc.TextYAlignment = Enum.TextYAlignment.Top
	extraDesc.TextColor3 = Theme.Color.PaperInkMuted
	extraDesc.Text = i18n.Translate("freetime.extralot_desc")
	extraDesc.ZIndex = 12
	extraDesc.Parent = extraBody

	if state.ExtraSlotOwned then
		local unlockedStamp = createActionButton(
			extraBody,
			"ExtraSlotUnlocked",
			UDim2.fromOffset(208, 48),
			i18n.Translate("freetime.unlocked_badge"),
			"Stamp",
			nil
		)
		unlockedStamp.AnchorPoint = Vector2.new(1, 0.5)
		unlockedStamp.Position = UDim2.new(1, 0, 0.5, 0)
	else
		local extraRobux = RobuxPriceResolver.GetDisplayPrice("ExtraEquipSlot", MonetizationConfig.ExtraEquipSlotGamePass.Robux)
		local passBtn = createActionButton(
			extraBody,
			"BuyExtraSlotBtn",
			UDim2.fromOffset(208, 48),
			i18n.Translate("freetime.buy_gamepass", { robux = tostring(extraRobux) }),
			"Robux",
			function()
				invokeShopAction("BuyRobux", { Kind = "GamePass", TargetId = "ExtraEquipSlot" })
			end
		)
		passBtn.AnchorPoint = Vector2.new(1, 0.5)
		passBtn.Position = UDim2.new(1, 0, 0.5, 0)
	end

	-- 3. 7 Consumables (ConsumablesConfig.List() order)
	makeSectionHeading(scroll, nextOrder(), i18n.Translate("menu.shop_section_supplies"))

	for _, def in ipairs(ConsumablesConfig.List()) do
		local stock = state.Consumables[def.Id] or 0
		local _, body = createPaperCard(scroll, `ShopCard_{def.Id}`, nextOrder(), UDim2.new(1, 0, 0, 114), 10)

		local thumb = createPosterThumb(body, def.Id, 86)
		thumb.Position = UDim2.fromOffset(0, 4)

		local infoWrap = Instance.new("Frame")
		infoWrap.Position = UDim2.fromOffset(96, 0)
		infoWrap.Size = UDim2.new(1, -314, 1, 0)
		infoWrap.BackgroundTransparency = 1
		infoWrap.ZIndex = 11
		infoWrap.Parent = body

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Size = UDim2.new(1, 0, 0, 24)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = Theme.Font.Printed
		nameLbl.TextScaled = true
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.TextColor3 = Theme.Color.Ballpoint
		nameLbl.Text = i18n.Translate(def.NameKey)
		nameLbl.ZIndex = 12
		nameLbl.Parent = infoWrap
		local cCap = Instance.new("UITextSizeConstraint")
		cCap.MinTextSize = 14
		cCap.MaxTextSize = Theme.TextSize.Lead
		cCap.Parent = nameLbl

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.fromOffset(0, 26)
		descLbl.Size = UDim2.new(1, 0, 0, 44)
		descLbl.BackgroundTransparency = 1
		descLbl.Font = Theme.Font.Hand
		descLbl.TextSize = 15
		descLbl.TextWrapped = true
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.TextColor3 = Theme.Color.PaperInkMuted
		descLbl.Text = i18n.Translate(def.DescriptionKey)
		descLbl.ZIndex = 12
		descLbl.Parent = infoWrap

		local stockLbl = Instance.new("TextLabel")
		stockLbl.Position = UDim2.fromOffset(0, 72)
		stockLbl.Size = UDim2.new(1, 0, 0, 20)
		stockLbl.BackgroundTransparency = 1
		stockLbl.Font = Theme.Font.Printed
		stockLbl.TextSize = Theme.TextSize.Caption
		stockLbl.TextXAlignment = Enum.TextXAlignment.Left
		stockLbl.TextColor3 = if stock > 0 then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted
		stockLbl.Text = i18n.Translate("freetime.owned_count", { count = tostring(stock) })
		stockLbl.ZIndex = 12
		stockLbl.Parent = infoWrap

		local btnCol = Instance.new("Frame")
		btnCol.AnchorPoint = Vector2.new(1, 0.5)
		btnCol.Position = UDim2.new(1, 0, 0.5, 0)
		btnCol.Size = UDim2.fromOffset(208, 94)
		btnCol.BackgroundTransparency = 1
		btnCol.ZIndex = 11
		btnCol.Parent = body

		local buyCoinsBtn = createActionButton(
			btnCol,
			"BuyCoinsBtn",
			UDim2.new(1, 0, 0, 44),
			i18n.Translate("freetime.buy_coins", { price = tostring(def.PriceMoonCoins) }),
			"Primary",
			function()
				invokeShopAction("BuyMoonCoins", { ItemId = def.Id })
			end
		)
		buyCoinsBtn.Position = UDim2.fromOffset(0, 0)

		local bundleRobux = RobuxPriceResolver.GetDisplayPrice(def.Id, def.RobuxBundle.Robux)
		local robuxBundleBtn = createActionButton(
			btnCol,
			"BuyRobuxBtn",
			UDim2.new(1, 0, 0, 44),
			i18n.Translate("freetime.buy_robux_bundle", {
				count = tostring(def.RobuxBundle.Count),
				robux = tostring(bundleRobux),
			}),
			"Robux",
			function()
				invokeShopAction("BuyRobux", { Kind = "Product", TargetId = def.Id })
			end
		)
		robuxBundleBtn.Position = UDim2.fromOffset(0, 50)
	end

	restoreScrollY(scroll, keepY)
end

renderModalContent = function()
	renderHeader()
	local state = shopState
	if not state then
		return
	end
	if activeTab == "Loadout" then
		renderLoadoutTab(state)
	elseif activeTab == "Shop" then
		renderShopTab(state)
	end
end

local function buildModalUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 15) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartFreeTimeShopGui")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartFreeTimeShopGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 30
	gui.Enabled = false
	gui.Parent = pg
	modalGui = gui

	-- Full-screen backdrop unlocks cursor during LockFirstPerson and closes modal on outside click
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Theme.Color.Soot
	backdrop.BackgroundTransparency = 0.48
	backdrop.BorderSizePixel = 0
	backdrop.AutoButtonColor = false
	backdrop.Modal = true
	backdrop.Visible = false
	backdrop.Text = ""
	backdrop.ZIndex = 1
	backdrop.Parent = gui
	modalBackdrop = backdrop
	TouchTap.Bind(backdrop, function()
		setShopOpen(false)
	end)

	local shadow = Instance.new("Frame")
	shadow.Name = "PaperShadow"
	shadow.AnchorPoint = Vector2.new(0.5, 0.5)
	shadow.Position = UDim2.new(0.5, 6, 0.5, 8)
	shadow.Size = UDim2.fromOffset(DESIGN_WIDTH, DESIGN_HEIGHT)
	shadow.Rotation = -0.8
	shadow.BackgroundColor3 = Theme.Color.Soot
	shadow.BackgroundTransparency = 0.45
	shadow.BorderSizePixel = 0
	shadow.ZIndex = 3
	shadow.Parent = gui
	Theme.Corner(shadow, 4)
	ViewportFit.FitPanel(shadow, DESIGN_WIDTH, DESIGN_HEIGHT, 12)
	paperShadow = shadow

	local panel = Instance.new("Frame")
	panel.Name = "FreeTimePaperModal"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(DESIGN_WIDTH, DESIGN_HEIGHT)
	panel.BackgroundColor3 = Theme.Color.DutyPaper
	panel.BackgroundTransparency = Theme.Alpha.Paper
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.ZIndex = 5
	panel.Parent = gui
	Theme.Corner(panel, 2)
	Theme.Stroke(panel, Theme.Color.Ballpoint, 1.2, 0.38)
	Theme.SketchBorder(panel, Theme.Color.Ballpoint, 0.16, 15, 2)
	Theme.SketchCrosshatch(panel, "BottomRight", Theme.Color.PencilDust, 0.78, 6)
	ViewportFit.FitPanel(panel, DESIGN_WIDTH, DESIGN_HEIGHT, 12)
	paperPanel = panel

	local topTape = Instance.new("Frame")
	topTape.Name = "TopTape"
	topTape.AnchorPoint = Vector2.new(0.5, 0.5)
	topTape.Position = UDim2.new(0.5, 0, 0, 2)
	topTape.Size = UDim2.fromOffset(118, 22)
	topTape.Rotation = -2.2
	topTape.BackgroundColor3 = Theme.Color.Tape
	topTape.BackgroundTransparency = Theme.Alpha.Tape
	topTape.BorderSizePixel = 0
	topTape.ZIndex = 16
	topTape.Parent = panel

	local marginLine = Instance.new("Frame")
	marginLine.Name = "RedMarginLine"
	marginLine.Position = UDim2.fromOffset(24, 0)
	marginLine.Size = UDim2.new(0, 2, 1, 0)
	marginLine.BackgroundColor3 = Theme.Color.DriedBlood
	marginLine.BackgroundTransparency = Theme.Alpha.MarginLine
	marginLine.BorderSizePixel = 0
	marginLine.ZIndex = 6
	marginLine.Parent = panel

	-- ContentRoot wraps UIPadding separately from SketchBorder parent
	local contentRoot = Instance.new("Frame")
	contentRoot.Name = "ContentRoot"
	contentRoot.Size = UDim2.fromScale(1, 1)
	contentRoot.BackgroundTransparency = 1
	contentRoot.ZIndex = 7
	contentRoot.Parent = panel

	local rootPad = Instance.new("UIPadding")
	rootPad.PaddingLeft = UDim.new(0, 34)
	rootPad.PaddingRight = UDim.new(0, 22)
	rootPad.PaddingTop = UDim.new(0, 16)
	rootPad.PaddingBottom = UDim.new(0, 16)
	rootPad.Parent = contentRoot

	-- Header Bar
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, 60)
	header.BackgroundTransparency = 1
	header.ZIndex = 8
	header.Parent = contentRoot

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Name = "TitleLabel"
	titleLbl.Position = UDim2.fromOffset(0, 0)
	titleLbl.Size = UDim2.new(1, -246, 0, 32)
	titleLbl.BackgroundTransparency = 1
	titleLbl.FontFace = Theme.FontFace.HandBold
	titleLbl.TextScaled = true
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	titleLbl.TextColor3 = Theme.Color.Ballpoint
	titleLbl.Text = i18n.Translate("freetime.title", { sec = tostring(Constants.PreShiftDurationSeconds) })
	titleLbl.ZIndex = 9
	titleLbl.Parent = header
	local tCap = Instance.new("UITextSizeConstraint")
	tCap.MinTextSize = 16
	tCap.MaxTextSize = 26
	tCap.Parent = titleLbl
	headerTitleLabel = titleLbl

	local coinsLbl = Instance.new("TextLabel")
	coinsLbl.Name = "CoinsLabel"
	coinsLbl.Position = UDim2.fromOffset(0, 34)
	coinsLbl.Size = UDim2.new(1, -246, 0, 24)
	coinsLbl.BackgroundTransparency = 1
	coinsLbl.Font = Theme.Font.Printed
	coinsLbl.TextSize = Theme.TextSize.Body
	coinsLbl.TextXAlignment = Enum.TextXAlignment.Left
	coinsLbl.TextColor3 = Theme.Color.DriedBlood
	coinsLbl.Text = i18n.Translate("freetime.coins_balance", { coins = "0" })
	coinsLbl.ZIndex = 9
	coinsLbl.Parent = header
	coinsBalanceLabel = coinsLbl

	local headerRight = Instance.new("Frame")
	headerRight.Name = "HeaderRight"
	headerRight.AnchorPoint = Vector2.new(1, 0.5)
	headerRight.Position = UDim2.new(1, 0, 0.5, 0)
	headerRight.Size = UDim2.fromOffset(168, 46)
	headerRight.BackgroundTransparency = 1
	headerRight.ZIndex = 9
	headerRight.Parent = header

	local tLbl = Instance.new("TextLabel")
	tLbl.Name = "TimerText"
	tLbl.Position = UDim2.fromOffset(0, 1)
	tLbl.Size = UDim2.fromOffset(108, 44)
	tLbl.BackgroundTransparency = 1
	tLbl.Font = Theme.Font.Machine
	tLbl.TextSize = 24
	tLbl.TextXAlignment = Enum.TextXAlignment.Right
	tLbl.TextColor3 = Theme.Color.Ballpoint
	tLbl.Text = formatTimerClock(Constants.PreShiftDurationSeconds)
	tLbl.ZIndex = 11
	tLbl.Parent = headerRight
	timerLabel = tLbl

	-- Plain borderless "X" close button matching the wireframe ("ไม่เอากรอบ")
	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseBtn"
	closeBtn.Position = UDim2.fromOffset(120, 1)
	closeBtn.Size = UDim2.fromOffset(44, 44)
	closeBtn.BackgroundTransparency = 1
	closeBtn.BorderSizePixel = 0
	closeBtn.AutoButtonColor = false
	closeBtn.Text = ""
	closeBtn.ZIndex = 12
	closeBtn.Parent = headerRight

	local closeLbl = Instance.new("TextLabel")
	closeLbl.Name = "CloseText"
	closeLbl.Size = UDim2.fromScale(1, 1)
	closeLbl.BackgroundTransparency = 1
	closeLbl.Font = Theme.Font.Machine
	closeLbl.TextSize = 24
	closeLbl.TextColor3 = Theme.Color.Ballpoint
	closeLbl.Text = "X"
	closeLbl.ZIndex = 13
	closeLbl.Parent = closeBtn
	closeBtnLabel = closeLbl

	closeBtn.MouseEnter:Connect(function()
		closeLbl.TextColor3 = Theme.Color.DriedBlood
	end)
	closeBtn.MouseLeave:Connect(function()
		closeLbl.TextColor3 = Theme.Color.Ballpoint
	end)
	TouchTap.Bind(closeBtn, function()
		setShopOpen(false)
	end)

	-- Original hand-sketched ink rule under the header
	Theme.SketchRule(contentRoot, UDim2.fromOffset(0, 66), UDim2.new(1, 0, 0, 4), Theme.Color.Ballpoint, 0.3, 8, "HeaderRule")

	-- Home Hub: 2 rounded paper cards split by a subtle ink divider
	local homeWrap = Instance.new("Frame")
	homeWrap.Name = "HomeHub"
	homeWrap.Position = UDim2.fromOffset(0, 74)
	homeWrap.Size = UDim2.new(1, 0, 1, -76)
	homeWrap.BackgroundTransparency = 1
	homeWrap.Visible = true
	homeWrap.ZIndex = 9
	homeWrap.Parent = contentRoot
	homeContainer = homeWrap

	local verticalDivider = Instance.new("Frame")
	verticalDivider.Name = "VerticalInkRule"
	verticalDivider.AnchorPoint = Vector2.new(0.5, 0)
	verticalDivider.Position = UDim2.new(0.5, 0, 0, 6)
	verticalDivider.Size = UDim2.new(0, 2, 1, -24)
	verticalDivider.BackgroundColor3 = Theme.Color.Ballpoint
	verticalDivider.BackgroundTransparency = 0.72
	verticalDivider.BorderSizePixel = 0
	verticalDivider.ZIndex = 10
	verticalDivider.Parent = homeWrap

	local function makeHomeChoiceCard(
		name: string,
		xScale: number,
		xOffset: number,
		assetId: string,
		titleKey: string,
		hintKey: string,
		targetTab: "Loadout" | "Shop"
	): (TextLabel, TextLabel)
		local btn = Instance.new("TextButton")
		btn.Name = name
		btn.AnchorPoint = Vector2.new(0, 0.5)
		btn.Position = UDim2.new(xScale, xOffset, 0.5, -2)
		btn.Size = UDim2.new(0.5, -24, 0.84, 0)
		btn.BackgroundColor3 = Theme.Color.StripPaper
		btn.BackgroundTransparency = 0
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = false
		btn.Text = ""
		btn.ZIndex = 11
		btn.Parent = homeWrap
		Theme.Corner(btn, 4)
		Theme.Stroke(btn, Theme.Color.Ballpoint, 1.1, 0.48)
		Theme.SketchBorder(btn, Theme.Color.Ballpoint, 0.24, 13, 0)

		local artWrap = Instance.new("Frame")
		artWrap.Name = "ArtWrap"
		artWrap.AnchorPoint = Vector2.new(0.5, 0)
		artWrap.Position = UDim2.new(0.5, 0, 0, 20)
		artWrap.Size = UDim2.new(1, -40, 1, -108)
		artWrap.BackgroundColor3 = Theme.Color.StripPaper
		artWrap.BackgroundTransparency = 1
		artWrap.ZIndex = 12
		artWrap.Parent = btn

		local art = Instance.new("ImageLabel")
		art.Name = "CardArt"
		art.Size = UDim2.fromScale(1, 1)
		art.BackgroundTransparency = 1
		art.Image = assetId
		art.ScaleType = Enum.ScaleType.Fit
		art.ZIndex = 13
		art.Parent = artWrap

		local lbl = Instance.new("TextLabel")
		lbl.Name = "CardTitle"
		lbl.AnchorPoint = Vector2.new(0.5, 1)
		lbl.Position = UDim2.new(0.5, 0, 1, -36)
		lbl.Size = UDim2.new(1, -24, 0, 32)
		lbl.BackgroundTransparency = 1
		lbl.FontFace = Theme.FontFace.HandBold
		lbl.TextScaled = true
		lbl.TextColor3 = Theme.Color.Ballpoint
		lbl.Text = i18n.Translate(titleKey)
		lbl.ZIndex = 13
		lbl.Parent = btn
		local cCap = Instance.new("UITextSizeConstraint")
		cCap.MinTextSize = 16
		cCap.MaxTextSize = 26
		cCap.Parent = lbl

		local sub = Instance.new("TextLabel")
		sub.Name = "CardHint"
		sub.AnchorPoint = Vector2.new(0.5, 1)
		sub.Position = UDim2.new(0.5, 0, 1, -12)
		sub.Size = UDim2.new(1, -24, 0, 22)
		sub.BackgroundTransparency = 1
		sub.Font = Theme.Font.Hand
		sub.TextSize = 15
		sub.TextColor3 = Theme.Color.PaperInkMuted
		sub.Text = i18n.Translate(hintKey)
		sub.ZIndex = 13
		sub.Parent = btn

		attachButtonFeedback(btn, Theme.Color.StripPaper, Theme.Color.Cream, Theme.Color.PaperShade, nil)
		TouchTap.Bind(btn, function()
			switchTab(targetTab)
		end)
		return lbl, sub
	end

	homeBagTitleLabel, homeBagHintLabel = makeHomeChoiceCard(
		"HomeBagCard",
		0,
		10,
		HOME_BAG_ICON_ASSET,
		"freetime.tab_loadout",
		"freetime.home_bag_hint",
		"Loadout"
	)
	homeShopTitleLabel, homeShopHintLabel = makeHomeChoiceCard(
		"HomeShopCard",
		0.5,
		14,
		HOME_SHOP_ICON_ASSET,
		"freetime.tab_shop",
		"freetime.home_shop_hint",
		"Shop"
	)

	-- Sub-page Nav Bar (Back to Home + quick Bag/Shop switch tabs)
	local tabBar = Instance.new("Frame")
	tabBar.Name = "SubNavBar"
	tabBar.Position = UDim2.fromOffset(0, 78)
	tabBar.Size = UDim2.new(1, 0, 0, 44)
	tabBar.BackgroundTransparency = 1
	tabBar.Visible = false
	tabBar.ZIndex = 9
	tabBar.Parent = contentRoot
	subNavBar = tabBar

	local bBtn, bLbl = createActionButton(tabBar, "BackHomeBtn", UDim2.fromOffset(112, 44), i18n.Translate("freetime.back_home"), "Secondary", function()
		switchTab("Home")
	end)
	bBtn.Position = UDim2.fromOffset(0, 0)
	backHomeBtn = bBtn
	backHomeLabel = bLbl

	local function makeTabButton(name: string, xOffset: number, textKey: string, railColor: Color3, tabId: "Loadout" | "Shop"): (TextButton, TextLabel, Frame)
		local btn = Instance.new("TextButton")
		btn.Name = name
		btn.Position = UDim2.new(0, xOffset, 0, 0)
		btn.Size = UDim2.new(0.5, -66, 0, 44)
		btn.BackgroundColor3 = Theme.Color.StripPaper
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = false
		btn.Text = ""
		btn.ZIndex = 10
		btn.Parent = tabBar
		Theme.Corner(btn, 2)
		Theme.Stroke(btn, Theme.Color.Ballpoint, 1, 0.45)
		Theme.SketchBorder(btn, Theme.Color.Ballpoint, 0.25, 13, 0)

		local rail = Instance.new("Frame")
		rail.Name = "ActiveRail"
		rail.Size = UDim2.new(1, 0, 0, 4)
		rail.BackgroundColor3 = railColor
		rail.BorderSizePixel = 0
		rail.ZIndex = 12
		rail.Parent = btn

		local lbl = Instance.new("TextLabel")
		lbl.Name = "TabText"
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.BackgroundTransparency = 1
		lbl.Font = Theme.Font.Printed
		lbl.TextScaled = true
		lbl.TextColor3 = Theme.Color.Ballpoint
		lbl.Text = i18n.Translate(textKey)
		lbl.ZIndex = 12
		lbl.Parent = btn

		local tabCap = Instance.new("UITextSizeConstraint")
		tabCap.MinTextSize = 14
		tabCap.MaxTextSize = Theme.TextSize.Lead
		tabCap.Parent = lbl

		local hovered = false
		local pressed = false
		local function refreshTabVisual()
			if activeTab == tabId then
				btn.BackgroundTransparency = 0
			elseif pressed then
				btn.BackgroundColor3 = Theme.Color.PaperShade
				btn.BackgroundTransparency = 0.1
			elseif hovered then
				btn.BackgroundColor3 = Theme.Color.Cream
				btn.BackgroundTransparency = 0.12
			else
				btn.BackgroundColor3 = Theme.Color.PaperShade
				btn.BackgroundTransparency = 0.4
			end
		end
		btn.MouseEnter:Connect(function()
			hovered = true
			refreshTabVisual()
		end)
		btn.MouseLeave:Connect(function()
			hovered = false
			pressed = false
			refreshTabVisual()
		end)
		btn.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				pressed = true
				refreshTabVisual()
			end
		end)
		btn.InputEnded:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				pressed = false
				if input.UserInputType == Enum.UserInputType.Touch then
					hovered = false
				end
				refreshTabVisual()
			end
		end)
		TouchTap.Bind(btn, function()
			switchTab(tabId)
		end)
		return btn, lbl, rail
	end

	loadoutTabBtn, loadoutTabLabel, loadoutTabRail = makeTabButton("LoadoutTab", 122, "freetime.tab_loadout", Theme.Color.SignAmber, "Loadout")
	if loadoutTabBtn then
		loadoutTabBtn.Size = UDim2.new(0.5, -66, 0, 44)
	end
	shopTabBtn, shopTabLabel, shopTabRail = makeTabButton("ShopTab", 0, "freetime.tab_shop", Theme.Color.SignAmber, "Shop")
	if shopTabBtn then
		shopTabBtn.Position = UDim2.new(0.5, 66, 0, 0)
		shopTabBtn.Size = UDim2.new(0.5, -66, 0, 44)
	end

	-- Body ScrollFrames
	local bodyRectPos = UDim2.fromOffset(0, 130)
	local bodyRectSize = UDim2.new(1, 0, 1, -130)

	local function makeTabScroll(name: string, visible: boolean): ScrollingFrame
		local sc = Instance.new("ScrollingFrame")
		sc.Name = name
		sc.Position = bodyRectPos
		sc.Size = bodyRectSize
		sc.BackgroundTransparency = 1
		sc.BorderSizePixel = 0
		sc.CanvasSize = UDim2.new(0, 0, 0, 0)
		sc.AutomaticCanvasSize = Enum.AutomaticSize.Y
		sc.ScrollBarThickness = 6
		sc.ScrollBarImageColor3 = Theme.Color.PaperInkMuted
		sc.Visible = visible
		sc.ZIndex = 9
		sc.Parent = contentRoot

		local pad = Instance.new("UIPadding")
		pad.PaddingTop = UDim.new(0, 4)
		pad.PaddingBottom = UDim.new(0, 12)
		pad.PaddingLeft = UDim.new(0, 2)
		pad.PaddingRight = UDim.new(0, 10)
		pad.Parent = sc

		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Vertical
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Padding = UDim.new(0, 10)
		layout.Parent = sc

		return sc
	end

	loadoutScroll = makeTabScroll("LoadoutScroll", true)
	shopScroll = makeTabScroll("ShopScroll", false)

	-- In-UI RuleAlert/ToastSlip banner (renders crisply on top of the modal)
	local tHolder = Instance.new("Frame")
	tHolder.Name = "InModalToast"
	tHolder.AnchorPoint = Vector2.new(0.5, 1)
	tHolder.Position = UDim2.new(0.5, 0, 1, -6)
	tHolder.AutomaticSize = Enum.AutomaticSize.XY
	tHolder.Size = UDim2.fromOffset(0, 0)
	tHolder.BackgroundColor3 = Theme.Color.StripPaper
	tHolder.BackgroundTransparency = 0
	tHolder.BorderSizePixel = 0
	tHolder.Visible = false
	tHolder.ZIndex = 24
	tHolder.Parent = panel
	Theme.Corner(tHolder, 2)
	Theme.Stroke(tHolder, Theme.Color.Ballpoint, 1.2, 0.35)
	Theme.SketchBorder(tHolder, Theme.Color.Ballpoint, 0.2, 26, 0)
	toastHolder = tHolder

	local tAccent = Instance.new("Frame")
	tAccent.Name = "AccentBar"
	tAccent.Size = UDim2.new(0, 4, 1, 0)
	tAccent.BackgroundColor3 = Theme.Color.SignAmber
	tAccent.BorderSizePixel = 0
	tAccent.ZIndex = 25
	tAccent.Parent = tHolder
	toastAccent = tAccent

	local tInner = Instance.new("Frame")
	tInner.Name = "ToastContent"
	tInner.AutomaticSize = Enum.AutomaticSize.XY
	tInner.Size = UDim2.fromOffset(0, 0)
	tInner.BackgroundTransparency = 1
	tInner.ZIndex = 25
	tInner.Parent = tHolder

	local tPad = Instance.new("UIPadding")
	tPad.PaddingLeft = UDim.new(0, 14)
	tPad.PaddingRight = UDim.new(0, 14)
	tPad.PaddingTop = UDim.new(0, 8)
	tPad.PaddingBottom = UDim.new(0, 8)
	tPad.Parent = tInner

	local tText = Instance.new("TextLabel")
	tText.Name = "ToastText"
	tText.AutomaticSize = Enum.AutomaticSize.XY
	tText.Size = UDim2.fromOffset(0, 0)
	tText.BackgroundTransparency = 1
	tText.Font = Theme.Font.Printed
	tText.TextSize = Theme.TextSize.Body
	tText.TextColor3 = Theme.Color.Ballpoint
	tText.TextWrapped = true
	tText.Text = ""
	tText.ZIndex = 25
	tText.Parent = tInner
	local tMax = Instance.new("UISizeConstraint")
	tMax.MaxSize = Vector2.new(560, 80)
	tMax.Parent = tText
	toastLabel = tText
end

-- ------------------------------------------------------------------ Floating Screen-Projected Waypoint Sign

local function isInActiveStore(inst: Instance): boolean
	if not inst:IsDescendantOf(Workspace) then
		return false
	end
	local backdrop = Workspace:FindFirstChild("TitleBackdropStore")
	if backdrop and inst:IsDescendantOf(backdrop) then
		return false
	end
	local greybox = Workspace:FindFirstChild("MoonMartGreybox")
	return greybox ~= nil and inst:IsDescendantOf(greybox)
end

local function findActiveFridge(): Instance?
	if cachedFridge and cachedFridge.Parent and isInActiveStore(cachedFridge) then
		return cachedFridge
	end
	cachedFridge = nil
	for _, tagged in ipairs(CollectionService:GetTagged(Constants.Tags.StaffMiniFridge)) do
		if isInActiveStore(tagged) then
			cachedFridge = tagged
			return tagged
		end
	end
	local greybox = Workspace:FindFirstChild("MoonMartGreybox")
	if greybox then
		local found = greybox:FindFirstChild("StaffMiniFridge", true)
		if found and isInActiveStore(found) then
			cachedFridge = found
			return found
		end
	end
	return nil
end

local function getFridgeWorldCoords(fridge: Instance): (Vector3?, Vector3?)
	if fridge:IsA("Model") then
		local cf, size = fridge:GetBoundingBox()
		local topPos = cf.Position + Vector3.new(0, size.Y * 0.5, 0)
		return cf.Position, topPos
	elseif fridge:IsA("BasePart") then
		local topPos = fridge.Position + Vector3.new(0, fridge.Size.Y * 0.5, 0)
		return fridge.Position, topPos
	end
	return nil, nil
end

local function isInsideEmployeeRoom(pos: Vector3): boolean
	local b = Constants.EmployeeRoomBounds
	return pos.X >= b.MinX
		and pos.X <= b.MaxX
		and pos.Y >= b.MinY
		and pos.Y <= b.MaxY
		and pos.Z >= b.MinZ
		and pos.Z <= b.MaxZ
end

local function isWaypointBlockedByOtherUi(): boolean
	if titleMenuController and titleMenuController.IsMenuActive and titleMenuController:IsMenuActive() == true then
		return true
	end
	if cutsceneController and cutsceneController.IsOverlayOpen and cutsceneController:IsOverlayOpen() == true then
		return true
	end
	if cameraController and cameraController.IsInDialogue and cameraController:IsInDialogue() == true then
		return true
	end
	if cctvController and cctvController.IsViewingCctv and cctvController:IsViewingCctv() == true then
		return true
	end
	if rulebookController and rulebookController.IsRulebookOpen and rulebookController:IsRulebookOpen() == true then
		return true
	end
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if pg then
		local editor = pg:FindFirstChild("MoonMartHudLayoutEditorGui")
		if editor and editor:IsA("ScreenGui") and editor.Enabled == true then
			return true
		end
	end
	return false
end

local function buildWaypointUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 15) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartFreeTimeWaypointGui")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartFreeTimeWaypointGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 10
	gui.Enabled = true
	gui.Parent = pg
	waypointGui = gui

	local card = Instance.new("Frame")
	card.Name = "FridgeWaypointSign"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.AutomaticSize = Enum.AutomaticSize.X
	card.Size = UDim2.fromOffset(0, 40)
	card.BackgroundColor3 = Theme.Color.StripPaper
	card.BackgroundTransparency = Theme.Alpha.Paper
	card.BorderSizePixel = 0
	card.Active = false
	card.Visible = false
	card.ZIndex = 12
	card.Parent = gui
	Theme.Corner(card, 2)
	Theme.Stroke(card, Theme.Color.SignAmber, 1.5, 0.12)
	Theme.SketchBorder(card, Theme.Color.Ballpoint, 0.24, 15, 0)
	waypointCard = card

	local tape = Instance.new("Frame")
	tape.Name = "PinTape"
	tape.AnchorPoint = Vector2.new(0.5, 0.5)
	tape.Position = UDim2.new(0.5, 0, 0, 1)
	tape.Size = UDim2.fromOffset(30, 9)
	tape.Rotation = -4
	tape.BackgroundColor3 = Theme.Color.Tape
	tape.BackgroundTransparency = Theme.Alpha.Tape
	tape.BorderSizePixel = 0
	tape.Active = false
	tape.ZIndex = 16
	tape.Parent = card

	local accent = Instance.new("Frame")
	accent.Name = "LeftAccent"
	accent.Size = UDim2.new(0, 3, 1, 0)
	accent.BackgroundColor3 = Theme.Color.SignAmber
	accent.BorderSizePixel = 0
	accent.Active = false
	accent.ZIndex = 13
	accent.Parent = card

	-- Child container owns UIPadding so SketchBorder on card is never inset
	local content = Instance.new("Frame")
	content.Name = "WaypointContent"
	content.AutomaticSize = Enum.AutomaticSize.X
	content.Size = UDim2.new(0, 0, 1, 0)
	content.BackgroundTransparency = 1
	content.Active = false
	content.ZIndex = 13
	content.Parent = card

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.Parent = content

	local row = Instance.new("UIListLayout")
	row.FillDirection = Enum.FillDirection.Horizontal
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	row.SortOrder = Enum.SortOrder.LayoutOrder
	row.Padding = UDim.new(0, 8)
	row.Parent = content

	local hint = Instance.new("TextLabel")
	hint.Name = "HintText"
	hint.LayoutOrder = 1
	hint.AutomaticSize = Enum.AutomaticSize.X
	hint.Size = UDim2.fromOffset(0, 22)
	hint.BackgroundTransparency = 1
	hint.Font = Theme.Font.Printed
	hint.TextSize = Theme.TextSize.Body
	hint.TextColor3 = Theme.Color.Ballpoint
	hint.Text = i18n.Translate("freetime.floating_hint", { sec = tostring(Constants.PreShiftDurationSeconds) })
	hint.Active = false
	hint.ZIndex = 14
	hint.Parent = content
	waypointHintLabel = hint

	local dist = Instance.new("TextLabel")
	dist.Name = "DistanceText"
	dist.LayoutOrder = 2
	dist.AutomaticSize = Enum.AutomaticSize.X
	dist.Size = UDim2.fromOffset(0, 22)
	dist.BackgroundTransparency = 1
	dist.Font = Theme.Font.Machine
	dist.TextSize = Theme.TextSize.Body
	dist.TextColor3 = Theme.Color.DriedBlood
	dist.Text = "[0m]"
	dist.Active = false
	dist.ZIndex = 14
	dist.Parent = content
	waypointDistLabel = dist

	local arrow = Instance.new("TextLabel")
	arrow.Name = "DirectionArrow"
	arrow.AnchorPoint = Vector2.new(0.5, 0.5)
	arrow.Position = UDim2.new(0.5, 0, 1, 10)
	arrow.Size = UDim2.fromOffset(20, 20)
	arrow.BackgroundTransparency = 1
	arrow.Font = Theme.Font.Machine
	arrow.TextSize = 16
	arrow.TextColor3 = Theme.Color.SignAmber
	arrow.TextStrokeColor3 = Theme.Color.Ballpoint
	arrow.TextStrokeTransparency = 0.25
	arrow.Text = "▲"
	arrow.Rotation = 180
	arrow.Active = false
	arrow.ZIndex = 16
	arrow.Parent = card
	waypointArrow = arrow
end

local function updateWaypointSign(dt: number)
	local card = waypointCard
	if not card then
		return
	end
	if currentPhase ~= "PreShift" or isShopOpen or not isAlive or isWaypointBlockedByOtherUi() then
		card.Visible = false
		return
	end
	local char = localPlayer.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local cam = Workspace.CurrentCamera
	if not root or not cam or not isInsideEmployeeRoom(root.Position) then
		card.Visible = false
		return
	end

	local now = os.clock()
	local fridge = cachedFridge
	if not fridge or not fridge.Parent or not isInActiveStore(fridge) then
		if (now - lastFridgeScanAt) >= 0.4 then
			lastFridgeScanAt = now
			fridge = findActiveFridge()
		else
			fridge = nil
		end
	end
	if not fridge then
		card.Visible = false
		return
	end

	local centerPos, topPos = getFridgeWorldCoords(fridge)
	if not centerPos or not topPos then
		card.Visible = false
		return
	end

	waypointBobClock += dt
	local bobOffset = math.sin(waypointBobClock * 2.8) * 0.16
	local targetWorldPos = topPos + Vector3.new(0, WAYPOINT_HEIGHT_OFFSET + bobOffset, 0)

	local secInt = getLiveSecondsRemaining()
	local distMeters = math.max(0, math.round((centerPos - root.Position).Magnitude))
	if waypointHintLabel and secInt ~= lastWaypointSec then
		lastWaypointSec = secInt
		waypointHintLabel.Text = i18n.Translate("freetime.floating_hint", { sec = tostring(secInt) })
	end
	if waypointDistLabel and distMeters ~= lastWaypointDist then
		lastWaypointDist = distMeters
		waypointDistLabel.Text = `[{distMeters}m]`
	end

	local view = cam.ViewportSize
	if view.X <= 0 or view.Y <= 0 then
		card.Visible = false
		return
	end

	local cardW = math.max(150, card.AbsoluteSize.X)
	local cardH = math.max(40, card.AbsoluteSize.Y)
	local topInsetY = GuiService:GetGuiInset().Y
	local marginX = math.max(92, math.ceil(cardW * 0.5) + 18)
	local marginTop = math.max(topInsetY + 62, math.ceil(cardH * 0.5) + 56)
	local marginBottom = math.max(114, math.ceil(cardH * 0.5) + 32)

	local vp, _onScreen = cam:WorldToViewportPoint(targetWorldPos)
	local inFront = vp.Z >= 0.1
	local insideViewport = inFront
		and vp.X >= marginX
		and vp.X <= (view.X - marginX)
		and vp.Y >= marginTop
		and vp.Y <= (view.Y - marginBottom)

	if insideViewport then
		card.Position = UDim2.fromOffset(math.round(vp.X), math.round(vp.Y))
		if waypointArrow then
			waypointArrow.Position = UDim2.new(0.5, 0, 1, 10)
			waypointArrow.Rotation = 180
		end
	else
		local rel = cam.CFrame:PointToObjectSpace(targetWorldPos)
		local dir = Vector2.new(rel.X, -rel.Y)
		if dir.Magnitude < 1e-4 then
			dir = Vector2.new(0, 1)
		else
			dir = dir.Unit
		end

		local cx = view.X * 0.5
		local cy = view.Y * 0.5
		local maxRight = math.max(20, (view.X - marginX) - cx)
		local maxLeft = math.max(20, cx - marginX)
		local maxDown = math.max(20, (view.Y - marginBottom) - cy)
		local maxUp = math.max(20, cy - marginTop)

		local tx = if dir.X > 1e-5 then (maxRight / dir.X) elseif dir.X < -1e-5 then (maxLeft / -dir.X) else math.huge
		local ty = if dir.Y > 1e-5 then (maxDown / dir.Y) elseif dir.Y < -1e-5 then (maxUp / -dir.Y) else math.huge
		local t = math.min(tx, ty)

		local sx = math.clamp(cx + dir.X * t, marginX, math.max(marginX, view.X - marginX))
		local sy = math.clamp(cy + dir.Y * t, marginTop, math.max(marginTop, view.Y - marginBottom))
		card.Position = UDim2.fromOffset(math.round(sx), math.round(sy))

		if waypointArrow then
			local halfW = cardW * 0.5 + 12
			local halfH = cardH * 0.5 + 12
			local ax = if math.abs(dir.X) > 1e-4 then (halfW / math.abs(dir.X)) else math.huge
			local ay = if math.abs(dir.Y) > 1e-4 then (halfH / math.abs(dir.Y)) else math.huge
			local at = math.min(ax, ay)
			waypointArrow.Position = UDim2.new(0.5, math.round(dir.X * at), 0.5, math.round(dir.Y * at))
			waypointArrow.Rotation = math.deg(math.atan2(dir.Y, dir.X)) + 90
		end
	end

	card.Visible = true
end

-- ------------------------------------------------------------------ Lifecycle

function FreeTimeShopController:IsOpen(): boolean
	return isShopOpen
end

function FreeTimeShopController:Close(immediate: boolean?)
	setShopOpen(false, immediate)
end

function FreeTimeShopController:Init(registry: ServiceRegistry)
	rulebookController = registry.RulebookUIController
	cameraController = registry.CameraAndMovementController
	cctvController = registry.CctvSpectatorController
	cutsceneController = registry.CutsceneController
	titleMenuController = registry.TitleMenuController
	atmosphereController = registry.AtmosphereAudioController
	equipmentViewController = registry.EquipmentViewController
	pocketController = registry.PocketController
end

function FreeTimeShopController:Start()
	buildModalUi()
	buildWaypointUi()

	RobuxPriceResolver.OnPricesUpdated(function()
		if isShopOpen then
			renderModalContent()
		end
	end)
	RobuxPriceResolver.PrefetchAll()

	CollectionService:GetInstanceAddedSignal(Constants.Tags.StaffMiniFridge):Connect(function(inst: Instance)
		if isInActiveStore(inst) then
			cachedFridge = inst
		end
	end)
	Workspace.ChildAdded:Connect(function(child: Instance)
		if child.Name == "MoonMartGreybox" then
			cachedFridge = nil
			lastFridgeScanAt = 0
			findActiveFridge()
		end
	end)

	i18n.OnLocaleChanged(function()
		lastRenderedSec = -1
		lastWaypointSec = -1
		if isShopOpen then
			renderModalContent()
		end
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Escape and isShopOpen then
			setShopOpen(false)
		end
	end)

	local function onExtraSlotAttrChanged()
		if shopState then
			local attr = localPlayer:GetAttribute("HasExtraSlot") == true or localPlayer:GetAttribute("HasPocketSlotPass") == true
			if shopState.ExtraSlotOwned ~= attr then
				shopState.ExtraSlotOwned = attr
				if isShopOpen then
					renderModalContent()
				end
			end
		end
	end
	localPlayer:GetAttributeChangedSignal("HasExtraSlot"):Connect(onExtraSlotAttrChanged)
	localPlayer:GetAttributeChangedSignal("HasPocketSlotPass"):Connect(onExtraSlotAttrChanged)

	Remotes.GetEvent("Shift", "FreeTimeShopSync").OnClientEvent:Connect(function(payload: { [string]: any })
		if type(payload) ~= "table" then
			return
		end
		if type(payload.PreShiftRemaining) == "number" then
			preShiftRemaining = math.max(0, payload.PreShiftRemaining)
			lastPreShiftSyncClock = os.clock()
		end
		if payload.IsPreShift == true then
			currentPhase = "PreShift"
		elseif payload.IsPreShift == false then
			if type(payload.Phase) == "string" and payload.Phase ~= "" then
				currentPhase = payload.Phase
			elseif currentPhase == "PreShift" then
				currentPhase = "ActiveShift"
			end
		elseif type(payload.Phase) == "string" and payload.Phase ~= "" then
			currentPhase = payload.Phase
		end

		shopState = normalizeState(payload)

		if payload.IsPreShift == false or currentPhase ~= "PreShift" then
			if isShopOpen then
				setShopOpen(false, true)
			end
			return
		end

		if payload.OpenUI == true then
			setShopOpen(true)
		elseif isShopOpen then
			renderModalContent()
		end
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		if type(state) ~= "table" then
			return
		end
		local prevPhase = currentPhase
		if type(state.Phase) == "string" and state.Phase ~= "" then
			currentPhase = state.Phase
		end
		if type(state.PreShiftRemaining) == "number" then
			preShiftRemaining = math.max(0, state.PreShiftRemaining)
			lastPreShiftSyncClock = os.clock()
		elseif currentPhase == "PreShift" and prevPhase ~= "PreShift" then
			preShiftRemaining = Constants.PreShiftDurationSeconds
			lastPreShiftSyncClock = os.clock()
		end
		if currentPhase == "TitleMenu" or currentPhase == "PreShift" or currentPhase == "IntroOrTutorial" then
			isAlive = true
		end

		if currentPhase ~= "PreShift" then
			local wasOpen = isShopOpen
			if wasOpen then
				setShopOpen(false, true)
				if prevPhase == "PreShift" then
					showWorldToast(i18n.Translate("freetime.ended_closed"), false)
				end
			end
			if waypointCard then
				waypointCard.Visible = false
			end
		elseif prevPhase ~= "PreShift" and shopState == nil then
			task.spawn(function()
				local okCall, okRes, stateRes = pcall(function()
					return Remotes.GetFunction("Shift", "FreeTimeShopAction"):InvokeServer("GetState")
				end)
				if okCall and okRes == true and type(stateRes) == "table" then
					shopState = normalizeState(stateRes)
					if isShopOpen then
						renderModalContent()
					end
				end
			end)
		end
	end)

	Remotes.GetEvent("Shift", "HudSync").OnClientEvent:Connect(function(hud: { [string]: any })
		if type(hud) ~= "table" then
			return
		end
		if type(hud.PreShiftRemaining) == "number" then
			preShiftRemaining = math.max(0, hud.PreShiftRemaining)
			lastPreShiftSyncClock = os.clock()
		end
		if type(hud.Phase) == "string" and hud.Phase ~= "" then
			local prevPhase = currentPhase
			currentPhase = hud.Phase
			if currentPhase ~= "PreShift" and isShopOpen then
				setShopOpen(false, true)
				if prevPhase == "PreShift" then
					showWorldToast(i18n.Translate("freetime.ended_closed"), false)
				end
			end
		end
	end)

	Remotes.GetEvent("Shift", "StrikeUpdated").OnClientEvent:Connect(function(snap: { [string]: any })
		if type(snap) == "table" and snap.UserId == localPlayer.UserId then
			isAlive = snap.IsAlive ~= false
			if not isAlive and isShopOpen then
				setShopOpen(false, true)
			end
		end
	end)

	RunService.RenderStepped:Connect(function(dt: number)
		if isShopOpen and currentPhase == "PreShift" then
			local secInt = getLiveSecondsRemaining()
			if secInt ~= lastRenderedSec then
				lastRenderedSec = secInt
				if headerTitleLabel then
					headerTitleLabel.Text = i18n.Translate("freetime.title", { sec = tostring(secInt) })
				end
				if timerLabel then
					timerLabel.Text = formatTimerClock(secInt)
					timerLabel.TextColor3 = if secInt <= 10 then Theme.Color.BloodBright else Theme.Color.TubeLight
				end
			end
		end
		updateWaypointSign(dt)
	end)
end

return FreeTimeShopController
