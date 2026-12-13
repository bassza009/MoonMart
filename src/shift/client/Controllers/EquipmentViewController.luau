--!strict
--[[
	Moon Mart — First-Person Equipment Viewmodel, GRAVESHIFT Chore Animator & 2-Slot Hotbar
	- Displays the 2 equipment slots at bottom-center as shelf price tags (docs/ui-redesign-preview.html §1).
	- Renders camera-attached 3D first-person arms + physical tool viewmodel from ReplicatedStorage.EquipmentModels.
	- Drives idle breath sway, walk/sprint/crouch bob, mouse-look inertia lag, swap transitions,
	  and timed vulnerable chore animations (MopClean, RestockShelf, BagAnomaly, GlassesToggle, InteractPush).
]]

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Haunter = require(Shared.ShiftHaunter)
local BasketContents = require(Shared.BasketContents)
local StockCrateSticker = require(Shared.StockCrateSticker)
local BodyBagRig = require(Shared.BodyBagRig)
local EquipmentConfig = require(Shared.Config.EquipmentConfig)
local ProductsConfig = require(Shared.Config.ProductsConfig)
local PromptMeta = require(Shared.Network.PromptMeta)
local Remotes = require(Shared.Network.Remotes)
local HudLayoutStore = require(Shared.UI.HudLayoutStore)
local Theme = require(Shared.UI.Theme)
local TouchTap = require(Shared.UI.TouchTap) -- docs/24 H
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type ServiceRegistry = Types.ServiceRegistry

local EquipmentViewController = {
	Name = "EquipmentViewController",
}

local localPlayer = Players.LocalPlayer
local cameraController: any = nil
local cctvController: any = nil
local atmosphereController: any = nil
local rulebookController: any = nil
local freeTimeShopController: any = nil
local claimedStandIds: { [string]: boolean } = {}
local hookedDropFolders: { [Instance]: boolean } = {}
local hookedDropModels: { [Instance]: boolean } = {}
local activeWindowWatcherModel: Model? = nil
local windowWatcherToken = 0

local hotbarGui: ScreenGui? = nil
local hotbarContainer: Frame? = nil
local hotbarDockScale: UIScale? = nil
local relicSlotWrap: Frame? = nil
local relicNoteCard: Frame? = nil
local relicPopScale: UIScale? = nil
local relicTitleLabel: TextLabel? = nil
local relicSubtitleLabel: TextLabel? = nil
local relicCountLabel: TextLabel? = nil
local handSlotsSection: Frame? = nil
local handSlotsRow: Frame? = nil
local pocketMountFrame: Frame? = nil
local slotFrames: { Frame } = {}
local slotTitleLabels: { TextLabel } = {}
local slotSubLabels: { TextLabel } = {}
local slotStrokes: { UIStroke } = {}
local slotSketchBorders: { ImageLabel } = {}
local slotRails: { Frame } = {}
local slotKeyLabels: { TextLabel } = {}
local slotNotches: { Frame } = {}
local dropHintLabel: TextLabel? = nil

local MAX_POSSIBLE_SLOTS = 3
local maxEquipSlots = Constants.MaxEquipmentSlots
local sharedRelicCount = 0
local currentSlots: { string } = {}
local currentActiveSlot = 1
local flashlightOn = false
local hasProFlashlight = false
local glassesOn = false
local trashBagCount = 0
local slotBagCounts: { number } = { 0, 0, 0 }
local energyDrinkCharges = 0
local basketItems: { { ProductId: string?, ProductNameKey: string?, TemplateName: string?, PriceBaht: number? } } = {}
local currentMealTemplate: string? = nil
local currentCrateZoneId: string? = nil
local isTemporarilyHidden = false
local isAlive = true

-- First-person Viewmodel state
local vmModel: Model? = nil
local vmRoot: BasePart? = nil
local vmRightHand: BasePart? = nil
local vmHeldTool: Model? = nil
local vmFlashlightEmitter: BasePart? = nil
local vmFlashlightBeam: SpotLight? = nil
local vmFlashlightFill: PointLight? = nil
local currentToolId: string? = nil

-- First-person arms are the player's own avatar arms (2026-11-26, the user's request): their arm parts, Shirt and
-- BodyColors cloned into a camera-local model with a Humanoid (so the shirt still renders), scaled dynamically and
-- posed from each item's ViewmodelGrip using preserved RigAttachment joints + 2-bone elbow IK.
local ARM_SCALE = 0.45
local RIGHT_SHOULDER = Vector3.new(0.95, -1.42, 0.08) -- camera space
local LEFT_SHOULDER = Vector3.new(-0.95, -1.42, 0.08)

type ArmRigSide = {
	Parts: { BasePart },
	R6Arm: BasePart?,
	R6GripLocal: CFrame?,
	Hand: BasePart?,
	LowerArm: BasePart?,
	UpperArm: BasePart?,
	HandGripLocal: CFrame,
	HandWristLocal: Vector3,
	LowerWristLocal: Vector3,
	LowerElbowLocal: Vector3,
	UpperElbowLocal: Vector3,
	UpperShoulderLocal: Vector3,
	UpperLength: number,
	LowerLength: number,
}

local vmArms: Model? = nil
local vmArmRigs: { Right: ArmRigSide?, Left: ArmRigSide? } = { Right = nil, Left = nil }
local vmArmsR6 = false
local armsDirty = true
-- How the held item sits in the hand (from its ViewmodelGrip attachment, set by rebuildHeldViewmodelTool)
local heldGripRel: CFrame? = nil -- grip frame relative to the held model's pivot
local heldPose = "Grip" -- "Grip" | "Tray" | "Cargo"
local heldBoxMin = Vector3.zero -- held model's bounds in its grip frame
local heldBoxMax = Vector3.zero

-- docs/14 §5: carrying the body bag over the right shoulder (BodyBagGhost). The real bag would sit in the camera,
-- so the carrier sees it hidden and this smaller copy instead: at the top right, the right arm up holding the legs
-- (the user's sketch, 2026-11-28).
local VM_BAG_SCALE = 0.45
-- Tuned in Play (2026-11-28) so the bag fills only the top-right corner and the arm reaches up to it from below
local VM_BAG_POS = Vector3.new(1.2, 0.95, -1.05) -- camera space, the bag's middle joint
local VM_BAG_ROT = CFrame.Angles(math.rad(30), 0, 0) -- tipped back so the front half doesn't hang down the screen
	* CFrame.fromMatrix(Vector3.zero, Vector3.zAxis, Vector3.yAxis) -- head end back, feet forward
local VM_BAG_HAND = CFrame.new(0, 0, 0.6 * VM_BAG_SCALE) -- on the near side of the front-hanging segment
local vmBodyBag: BodyBagRig.Rig? = nil
local hiddenWorldBag: Model? = nil

-- Procedural motion & inertia state
local drawProgress = 1
local inertiaX = 0
local inertiaY = 0
local bobTimer = 0
local breathTimer = 0

local activeAnim: { Id: string, StartClock: number, Duration: number }? = nil

-- Unified bottom inventory dock (design px; user sketch layout: [Relic pinned note]  [1st][2nd]([3rd])  [item][item])
local TAG_WIDTH = 166
local TAG_HEIGHT = 60
local TAG_GAP = 10
local TAG_RAIL = 4
local TAG_NOTCH = 14
local TAG_TOP = 28 -- room for the drop hint pill above the hand tags
local DOCK_GAP = 12
local RELIC_WRAP_W = 110 -- 98 px pinned note + natural breather gap before 1st slot
local RELIC_CARD_W = 98
local RELIC_CARD_H = 96
local RELIC_ROT_DEG = -1.5
local POCKET_EST_W = 140 -- 2 compact 66 px square pocket cards + 8 px gap

local function translateOr(key: string, fallback: string, params: { [string]: any }?): string
	local text = i18n.Translate(key, params)
	return if text == key then fallback else text
end

local function resolveMaxEquipSlots(override: number?): number
	if type(override) == "number" and override >= 2 then
		return math.clamp(math.floor(override), 2, MAX_POSSIBLE_SLOTS)
	end
	local attr = tonumber(localPlayer:GetAttribute("MaxEquipSlots"))
	if attr and attr >= 2 then
		return math.clamp(math.floor(attr), 2, MAX_POSSIBLE_SLOTS)
	end
	if localPlayer:GetAttribute("HasExtraSlot") == true or localPlayer:GetAttribute("HasPocketSlotPass") == true then
		return 3
	end
	return math.clamp(Constants.MaxEquipmentSlots, 2, MAX_POSSIBLE_SLOTS)
end

local function isTouchOnlyDevice(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

local function refreshDockScale()
	local scaleObj = hotbarDockScale
	local gui = hotbarGui
	local dock = hotbarContainer
	if not scaleObj or not gui then
		return
	end
	local vpSize = gui.AbsoluteSize
	local vpW = vpSize.X
	local vpH = vpSize.Y
	if vpW <= 0 or vpH <= 0 then
		local cam = Workspace.CurrentCamera
		if cam then
			vpW = cam.ViewportSize.X
			vpH = cam.ViewportSize.Y
		else
			vpW = 1280
			vpH = 720
		end
	end

	local isTouch = UserInputService.TouchEnabled
	local isCompact = isTouch or vpW <= 960 or vpH <= 480

	-- Reserve bottom-left thumbstick (~150px) and bottom-right Jump button (~165px) on touch devices
	-- Slight -7px X bias centers the dock inside [150, vpW - 165] for maximum breathing room
	local isCustomized = false
	if dock then
		local xOffset = if isTouch then -7 else 0
		local bottomOffset = if isCompact then -10 else -16
		local defaultAnchor = Vector2.new(0.5, 1)
		local defaultPos = UDim2.new(0.5, xOffset, 1, bottomOffset)
		isCustomized = HudLayoutStore.ApplyGuiTransform(dock, "EquipmentDock", defaultAnchor, defaultPos)
	end

	local customScale = 1
	if dock and isCustomized then
		local customInst = dock:FindFirstChild("CustomHudScale")
		if customInst and customInst:IsA("UIScale") then
			customScale = math.max(0.1, customInst.Scale)
		end
	end
	local effectiveScale = math.max(0.1, scaleObj.Scale * customScale)

	local handW = maxEquipSlots * TAG_WIDTH + (maxEquipSlots - 1) * TAG_GAP
	local pocketW = if pocketMountFrame and pocketMountFrame.Visible and pocketMountFrame.AbsoluteSize.X > 0
		then pocketMountFrame.AbsoluteSize.X / effectiveScale
		else POCKET_EST_W
	local relicW = if sharedRelicCount > 0 then (RELIC_WRAP_W + DOCK_GAP) else 0
	local totalW = relicW + handW + DOCK_GAP + pocketW

	local availW: number
	if isTouch then
		availW = math.max(260, vpW - 316)
	elseif isCompact then
		availW = math.max(300, vpW - 48)
	else
		availW = math.max(320, vpW - 32)
	end

	-- Cap dock height on short landscape phones (375–412px tall) so contextual touch controls fit cleanly above
	local maxHeightScale = if vpH <= 480 then math.clamp(vpH / 500, 0.65, 0.84) else 1
	local minScale = if isTouch then 0.45 else 0.56
	local fitW = availW / math.max(1, totalW)
	scaleObj.Scale = math.clamp(math.min(fitW, maxHeightScale), minScale, 1)
end

local function refreshRelicCardUi(playPop: boolean?)
	local wrap = relicSlotWrap
	if not wrap then
		return
	end
	local showRelic = sharedRelicCount > 0
	local wasVisible = wrap.Visible
	wrap.Visible = showRelic

	if relicTitleLabel then
		local fallbackTitle = translateOr("obj.relic", "Relic")
		relicTitleLabel.Text = translateOr("hud.relic_card_title", fallbackTitle)
	end
	if relicSubtitleLabel then
		relicSubtitleLabel.Text = translateOr("hud.relic_card_subtitle", "03:00")
	end
	if relicCountLabel then
		relicCountLabel.Text = translateOr("hud.relic_card_count", `×{sharedRelicCount}`, { count = tostring(sharedRelicCount) })
	end

	if showRelic and (playPop == true or not wasVisible) and relicPopScale then
		relicPopScale.Scale = 0.58
		TweenService:Create(relicPopScale, TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Scale = 1,
		}):Play()
	end
	refreshDockScale()
end

local function buildRelicPinnedNote(parent: Frame)
	-- Unrotated outer wrap keeps UIListLayout alignment crisp while the paper inside tilts -1.5°
	local wrap = Instance.new("Frame")
	wrap.Name = "RelicSlotWrap"
	wrap.LayoutOrder = 1
	wrap.Size = UDim2.fromOffset(RELIC_WRAP_W, RELIC_CARD_H + 6)
	wrap.BackgroundTransparency = 1
	wrap.BorderSizePixel = 0
	wrap.Visible = false
	wrap.ZIndex = 4
	wrap.Parent = parent
	relicSlotWrap = wrap

	local popScale = Instance.new("UIScale")
	popScale.Name = "RelicPopScale"
	popScale.Scale = 1
	popScale.Parent = wrap
	relicPopScale = popScale

	-- Soft drop shadow beneath the cream note
	local shadow = Instance.new("Frame")
	shadow.Name = "RelicShadow"
	shadow.AnchorPoint = Vector2.new(0, 1)
	shadow.Position = UDim2.new(0, 4, 1, 2)
	shadow.Size = UDim2.fromOffset(RELIC_CARD_W, RELIC_CARD_H)
	shadow.Rotation = RELIC_ROT_DEG
	shadow.BackgroundColor3 = Theme.Color.Soot
	shadow.BackgroundTransparency = 0.52
	shadow.BorderSizePixel = 0
	shadow.ZIndex = 4
	shadow.Parent = wrap
	Theme.Corner(shadow, 2)

	-- Pinned DutyPaper cream note card
	local note = Instance.new("Frame")
	note.Name = "RelicPaperNote"
	note.AnchorPoint = Vector2.new(0, 1)
	note.Position = UDim2.new(0, 0, 1, -2)
	note.Size = UDim2.fromOffset(RELIC_CARD_W, RELIC_CARD_H)
	note.Rotation = RELIC_ROT_DEG
	note.BackgroundColor3 = Theme.Color.DutyPaper
	note.BackgroundTransparency = Theme.Alpha.Paper
	note.BorderSizePixel = 0
	note.ZIndex = 5
	note.Parent = wrap
	Theme.Corner(note, 2)
	Theme.Stroke(note, Theme.Color.Ballpoint, 1, 0.72)
	Theme.SketchBorder(note, Theme.Color.Ballpoint, 0.16, 7, 0)
	relicNoteCard = note

	-- Subtle dried-blood vertical notebook margin line
	local margin = Instance.new("Frame")
	margin.Name = "MarginLine"
	margin.Position = UDim2.fromOffset(12, 4)
	margin.Size = UDim2.new(0, 1, 1, -8)
	margin.BackgroundColor3 = Theme.Color.DriedBlood
	margin.BackgroundTransparency = Theme.Alpha.MarginLine
	margin.BorderSizePixel = 0
	margin.ZIndex = 6
	margin.Parent = note

	-- Faint ruled lines across the paper note
	for idx, lineY in ipairs({ 28, 52, 74 }) do
		local rule = Instance.new("Frame")
		rule.Name = `Rule_{idx}`
		rule.Position = UDim2.fromOffset(6, lineY)
		rule.Size = UDim2.new(1, -12, 0, 1)
		rule.BackgroundColor3 = Theme.Color.Ballpoint
		rule.BackgroundTransparency = Theme.Alpha.RuledLine
		rule.BorderSizePixel = 0
		rule.ZIndex = 6
		rule.Parent = note
	end

	-- Top-left small subtitle ("03:00 Parcel" / "ของรอบ 03:00"), scaled to stay clear of the thumbtack
	local sub = Instance.new("TextLabel")
	sub.Name = "RelicSubtitle"
	sub.Position = UDim2.fromOffset(16, 6)
	sub.Size = UDim2.new(1, -38, 0, 18)
	sub.BackgroundTransparency = 1
	sub.Font = Theme.Font.Printed
	sub.TextScaled = true
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.TextTruncate = Enum.TextTruncate.AtEnd
	sub.TextColor3 = Theme.Color.PaperInkMuted
	sub.Text = "03:00"
	sub.ZIndex = 7
	sub.Parent = note
	local subCap = Instance.new("UITextSizeConstraint")
	subCap.MaxTextSize = 12
	subCap.MinTextSize = 9
	subCap.Parent = sub
	relicSubtitleLabel = sub

	-- Crimson count badge ("×1")
	local countLbl = Instance.new("TextLabel")
	countLbl.Name = "RelicCount"
	countLbl.Position = UDim2.fromOffset(16, 30)
	countLbl.Size = UDim2.new(1, -22, 0, 22)
	countLbl.BackgroundTransparency = 1
	countLbl.Font = Theme.Font.Machine
	countLbl.TextSize = Theme.TextSize.Lead
	countLbl.TextXAlignment = Enum.TextXAlignment.Left
	countLbl.TextColor3 = Theme.Color.DriedBlood
	countLbl.Text = "×1"
	countLbl.ZIndex = 7
	countLbl.Parent = note
	relicCountLabel = countLbl

	-- Handwritten "Relic" title near bottom (matching user sketch)
	local title = Instance.new("TextLabel")
	title.Name = "RelicTitle"
	title.Position = UDim2.fromOffset(16, 56)
	title.Size = UDim2.new(1, -22, 0, 28)
	title.BackgroundTransparency = 1
	title.FontFace = Theme.FontFace.HandBold
	title.TextScaled = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Theme.Color.Ballpoint
	title.Text = "Relic"
	title.ZIndex = 7
	title.Parent = note
	local titleCap = Instance.new("UITextSizeConstraint")
	titleCap.MaxTextSize = Theme.TextSize.Lead
	titleCap.MinTextSize = 13
	titleCap.Parent = title
	relicTitleLabel = title

	-- Drawn thumbtack / pushpin stuck into the top-right corner of the note (matching user sketch)
	local pinHolder = Instance.new("Frame")
	pinHolder.Name = "ThumbtackPin"
	pinHolder.AnchorPoint = Vector2.new(0.5, 0.5)
	pinHolder.Position = UDim2.new(1, -12, 0, 12)
	pinHolder.Size = UDim2.fromOffset(26, 26)
	pinHolder.BackgroundTransparency = 1
	pinHolder.ZIndex = 9
	pinHolder.Parent = note

	local pinShadow = Instance.new("Frame")
	pinShadow.Name = "PinShadow"
	pinShadow.AnchorPoint = Vector2.new(0.5, 0.5)
	pinShadow.Position = UDim2.new(0.5, -5, 0.5, 6)
	pinShadow.Size = UDim2.fromOffset(12, 6)
	pinShadow.Rotation = -35
	pinShadow.BackgroundColor3 = Theme.Color.Soot
	pinShadow.BackgroundTransparency = 0.55
	pinShadow.BorderSizePixel = 0
	pinShadow.ZIndex = 8
	pinShadow.Parent = pinHolder
	Theme.Round(pinShadow)

	-- Steel pin needle entering the paper at an angle
	local needle = Instance.new("Frame")
	needle.Name = "PinNeedle"
	needle.AnchorPoint = Vector2.new(0.5, 0.5)
	needle.Position = UDim2.new(0.5, -5, 0.5, 5)
	needle.Size = UDim2.fromOffset(2, 11)
	needle.Rotation = 42
	needle.BackgroundColor3 = Theme.Color.PencilDust
	needle.BorderSizePixel = 0
	needle.ZIndex = 9
	needle.Parent = pinHolder
	Theme.Stroke(needle, Theme.Color.Ballpoint, 0.8, 0.25)

	-- Pin collar cylinder
	local collar = Instance.new("Frame")
	collar.Name = "PinCollar"
	collar.AnchorPoint = Vector2.new(0.5, 0.5)
	collar.Position = UDim2.new(0.5, -1, 0.5, 1)
	collar.Size = UDim2.fromOffset(9, 9)
	collar.BackgroundColor3 = Theme.Color.DriedBlood
	collar.BorderSizePixel = 0
	collar.ZIndex = 10
	collar.Parent = pinHolder
	Theme.Round(collar)
	Theme.Stroke(collar, Theme.Color.Ballpoint, 1, 0.15)

	-- Round crimson/brass thumbtack head
	local head = Instance.new("Frame")
	head.Name = "PinHead"
	head.AnchorPoint = Vector2.new(0.5, 0.5)
	head.Position = UDim2.new(0.5, 3, 0.5, -3)
	head.Size = UDim2.fromOffset(15, 15)
	head.BackgroundColor3 = Theme.Color.DriedBlood
	head.BorderSizePixel = 0
	head.ZIndex = 11
	head.Parent = pinHolder
	Theme.Round(head)
	Theme.Stroke(head, Theme.Color.Ballpoint, 1.4, 0.08)

	local rim = Instance.new("Frame")
	rim.Name = "PinInnerRim"
	rim.AnchorPoint = Vector2.new(0.5, 0.5)
	rim.Position = UDim2.fromScale(0.5, 0.5)
	rim.Size = UDim2.fromOffset(9, 9)
	rim.BackgroundTransparency = 1
	rim.ZIndex = 12
	rim.Parent = head
	Theme.Round(rim)
	Theme.Stroke(rim, Theme.Color.BrassLight, 1, 0.45)

	local glint = Instance.new("Frame")
	glint.Name = "PinGlint"
	glint.Position = UDim2.fromOffset(3, 3)
	glint.Size = UDim2.fromOffset(3, 3)
	glint.BackgroundColor3 = Theme.Color.TubeLight
	glint.BackgroundTransparency = 0.2
	glint.BorderSizePixel = 0
	glint.ZIndex = 13
	glint.Parent = head
	Theme.Round(glint)
end

local refreshHotbarUi: () -> ()

local function buildHotbarUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartEquipmentBar")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartEquipmentBar"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 12
	gui.Parent = pg
	hotbarGui = gui

	-- Unified bottom-center dock: [Relic pinned note]  [Hand slots 1..3]  [2 Pocket squares]
	local dock = Instance.new("Frame")
	dock.Name = "BottomInventoryDock"
	dock.AnchorPoint = Vector2.new(0.5, 1)
	dock.Position = UDim2.new(0.5, 0, 1, -16)
	dock.AutomaticSize = Enum.AutomaticSize.XY
	dock.Size = UDim2.fromOffset(0, 0)
	dock.BackgroundTransparency = 1
	dock.BorderSizePixel = 0
	dock.Parent = gui
	hotbarContainer = dock

	-- Inner wrapper holds DockScale so CustomHudScale on BottomInventoryDock never collides as a sibling UIScale
	local dockContent = Instance.new("Frame")
	dockContent.Name = "DockContent"
	dockContent.AutomaticSize = Enum.AutomaticSize.X
	dockContent.Size = UDim2.fromOffset(0, RELIC_CARD_H + 8)
	dockContent.BackgroundTransparency = 1
	dockContent.BorderSizePixel = 0
	dockContent.Parent = dock

	local dockScale = Instance.new("UIScale")
	dockScale.Name = "DockScale"
	dockScale.Scale = 1
	dockScale.Parent = dockContent
	hotbarDockScale = dockScale

	local dockLayout = Instance.new("UIListLayout")
	dockLayout.FillDirection = Enum.FillDirection.Horizontal
	dockLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	dockLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	dockLayout.SortOrder = Enum.SortOrder.LayoutOrder
	dockLayout.Padding = UDim.new(0, DOCK_GAP)
	dockLayout.Parent = dockContent

	-- 1. Far-left: Pinned Relic paper note (hidden when TeamRelics <= 0)
	buildRelicPinnedNote(dockContent)

	-- 2. Center: Hand equipment shelf-tag slots ([1], [2], and dynamically [3]) + centered drop hint above
	local handSection = Instance.new("Frame")
	handSection.Name = "HandSlotsSection"
	handSection.LayoutOrder = 2
	handSection.AutomaticSize = Enum.AutomaticSize.X
	handSection.Size = UDim2.fromOffset(0, TAG_TOP + TAG_HEIGHT)
	handSection.BackgroundTransparency = 1
	handSection.BorderSizePixel = 0
	handSection.Parent = dockContent
	handSlotsSection = handSection

	local hintWrap = Instance.new("Frame")
	hintWrap.Name = "DropHintWrap"
	hintWrap.Size = UDim2.new(1, 0, 0, 22)
	hintWrap.Position = UDim2.fromOffset(0, 0)
	hintWrap.BackgroundTransparency = 1
	hintWrap.BorderSizePixel = 0
	hintWrap.ZIndex = 5
	hintWrap.Parent = handSection

	local hint = Instance.new("TextLabel")
	hint.Name = "DropHint"
	hint.AnchorPoint = Vector2.new(0.5, 0)
	hint.Position = UDim2.new(0.5, 0, 0, 0)
	hint.AutomaticSize = Enum.AutomaticSize.X
	hint.Size = UDim2.fromOffset(0, 22)
	hint.BackgroundColor3 = Theme.Color.StripPaper
	hint.BackgroundTransparency = 0.06
	hint.BorderSizePixel = 0
	hint.Font = Theme.Font.Printed
	hint.TextSize = Theme.TextSize.Body
	hint.TextColor3 = Theme.Color.Ballpoint
	hint.Text = ""
	hint.Visible = false
	hint.ZIndex = 6
	hint.Parent = hintWrap
	local hintPad = Instance.new("UIPadding")
	hintPad.PaddingLeft = UDim.new(0, 10)
	hintPad.PaddingRight = UDim.new(0, 10)
	hintPad.Parent = hint
	Theme.Corner(hint, 3)
	Theme.Stroke(hint, Theme.Color.Ballpoint, 1, 0.65)
	dropHintLabel = hint

	local slotsRow = Instance.new("Frame")
	slotsRow.Name = "HandSlotsRow"
	slotsRow.Position = UDim2.fromOffset(0, TAG_TOP)
	slotsRow.AutomaticSize = Enum.AutomaticSize.X
	slotsRow.Size = UDim2.fromOffset(0, TAG_HEIGHT)
	slotsRow.BackgroundTransparency = 1
	slotsRow.BorderSizePixel = 0
	slotsRow.Parent = handSection
	handSlotsRow = slotsRow

	local slotsLayout = Instance.new("UIListLayout")
	slotsLayout.FillDirection = Enum.FillDirection.Horizontal
	slotsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	slotsLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	slotsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	slotsLayout.Padding = UDim.new(0, TAG_GAP)
	slotsLayout.Parent = slotsRow

	slotFrames = {}
	slotTitleLabels = {}
	slotSubLabels = {}
	slotStrokes = {}
	slotSketchBorders = {}
	slotRails = {}
	slotKeyLabels = {}
	slotNotches = {}

	for idx = 1, MAX_POSSIBLE_SLOTS do
		-- Cream/DutyPaper shelf price tag; ClipsDescendants trims the rotated corner mark into a cut corner
		local card = Instance.new("Frame")
		card.Name = "EquipSlot_" .. idx
		card.LayoutOrder = idx
		card.Size = UDim2.fromOffset(TAG_WIDTH, TAG_HEIGHT)
		card.BackgroundColor3 = Theme.Color.DutyPaper
		card.BackgroundTransparency = Theme.Alpha.Paper
		card.BorderSizePixel = 0
		card.ClipsDescendants = true
		card.Visible = (idx <= maxEquipSlots)
		card.ZIndex = 4
		card.Parent = slotsRow
		Theme.Corner(card, 2)

		-- Hand-sketched graphite frame border (tints to SignAmber when active)
		local stroke = Theme.Stroke(card, Theme.Color.Ballpoint, 1, 0.72)
		local sketch = Theme.SketchBorder(card, Theme.Color.Ballpoint, 0.14, 7, 0)

		local rail = Instance.new("Frame")
		rail.Name = "BrassRail"
		rail.Size = UDim2.new(1, 0, 0, TAG_RAIL)
		rail.BackgroundColor3 = Theme.Color.SignAmber
		rail.BorderSizePixel = 0
		rail.ZIndex = 5
		rail.Parent = card

		local notch = Instance.new("Frame")
		notch.Name = "CutCorner"
		notch.AnchorPoint = Vector2.new(0.5, 0.5)
		notch.Position = UDim2.new(0, 0, 1, 0)
		notch.Size = UDim2.fromOffset(TAG_NOTCH, TAG_NOTCH)
		notch.Rotation = 45
		notch.BackgroundColor3 = Theme.Color.Ballpoint
		notch.BackgroundTransparency = 0.75
		notch.BorderSizePixel = 0
		notch.ZIndex = 6
		notch.Parent = card

		local keyTag = Instance.new("TextLabel")
		keyTag.Name = "SlotKey"
		keyTag.AnchorPoint = Vector2.new(1, 0)
		keyTag.Size = UDim2.new(0, 30, 0, 22)
		keyTag.Position = UDim2.new(1, -8, 0, TAG_RAIL + 4)
		keyTag.BackgroundTransparency = 1
		keyTag.Font = Theme.Font.Machine
		keyTag.TextSize = Theme.TextSize.Caption
		keyTag.TextXAlignment = Enum.TextXAlignment.Right
		keyTag.TextColor3 = Theme.Color.PaperInkMuted
		keyTag.Text = `[{idx}]`
		keyTag.ZIndex = 5
		keyTag.Parent = card

		local title = Instance.new("TextLabel")
		title.Name = "SlotTitle"
		title.Size = UDim2.new(1, -50, 0, 24)
		title.Position = UDim2.new(0, 10, 0, TAG_RAIL + 4)
		title.BackgroundTransparency = 1
		title.FontFace = Theme.FontFace.HandBold
		title.TextSize = Theme.TextSize.Lead
		title.TextXAlignment = Enum.TextXAlignment.Left
		title.TextColor3 = Theme.Color.Ballpoint
		title.TextTruncate = Enum.TextTruncate.AtEnd
		title.Text = i18n.Translate("equip.empty_slot")
		title.ZIndex = 5
		title.Parent = card

		local sub = Instance.new("TextLabel")
		sub.Name = "SlotState"
		sub.Size = UDim2.new(1, -18, 0, 20)
		sub.Position = UDim2.new(0, 10, 0, TAG_RAIL + 30)
		sub.BackgroundTransparency = 1
		sub.Font = Theme.Font.Machine
		sub.TextSize = Theme.TextSize.Body
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.TextColor3 = Theme.Color.PaperInkMuted
		sub.TextTruncate = Enum.TextTruncate.AtEnd
		sub.Text = ""
		sub.ZIndex = 5
		sub.Parent = card

		-- Click / tap slot selection support (free-mouse & mobile)
		local hitBtn = Instance.new("TextButton")
		hitBtn.Name = "SelectSlotBtn"
		hitBtn.Size = UDim2.fromScale(1, 1)
		hitBtn.BackgroundTransparency = 1
		hitBtn.Text = ""
		hitBtn.ZIndex = 8
		hitBtn.Parent = card
		local slotIdx = idx
		TouchTap.Bind(hitBtn, function()
			if slotIdx <= maxEquipSlots and isAlive and not isTemporarilyHidden then
				task.spawn(function()
					Remotes.GetFunction("Shift", "InventoryAction"):InvokeServer("SelectSlot", slotIdx)
				end)
			end
		end)

		table.insert(slotFrames, card)
		table.insert(slotTitleLabels, title)
		table.insert(slotSubLabels, sub)
		table.insert(slotStrokes, stroke)
		table.insert(slotSketchBorders, sketch)
		table.insert(slotRails, rail)
		table.insert(slotKeyLabels, keyTag)
		table.insert(slotNotches, notch)
	end

	-- 3. Far-right: Pocket mount container (PocketController mounts its 2 square consumable cards here)
	local pocketMount = Instance.new("Frame")
	pocketMount.Name = "PocketMount"
	pocketMount.LayoutOrder = 3
	pocketMount.AutomaticSize = Enum.AutomaticSize.X
	pocketMount.Size = UDim2.fromOffset(0, 68)
	pocketMount.BackgroundTransparency = 1
	pocketMount.BorderSizePixel = 0
	pocketMount.Parent = dockContent
	pocketMountFrame = pocketMount

	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshDockScale)
	local cam = Workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(refreshDockScale)
	end
	local unsubDockLayout = HudLayoutStore.OnChanged(function()
		refreshDockScale()
	end)
	gui.Destroying:Connect(unsubDockLayout)
	UserInputService.LastInputTypeChanged:Connect(function()
		refreshHotbarUi()
	end)
	refreshRelicCardUi(false)
	refreshDockScale()
end

refreshHotbarUi = function()
	if not hotbarContainer then
		return
	end
	local bookOpen = rulebookController ~= nil and rulebookController.IsRulebookOpen ~= nil and rulebookController:IsRulebookOpen() == true
	local freeTimeOpen = freeTimeShopController ~= nil and freeTimeShopController.IsOpen ~= nil and freeTimeShopController:IsOpen() == true
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	local editorGui = if pg then pg:FindFirstChild("MoonMartHudLayoutEditorGui") else nil
	local editorOpen = editorGui ~= nil and editorGui:IsA("ScreenGui") and editorGui.Enabled == true
	local showBar = isAlive
		and not isTemporarilyHidden
		and not bookOpen
		and not freeTimeOpen
		and not editorOpen
		and not (cctvController and cctvController:IsViewingCctv())
	hotbarContainer.Visible = showBar

	local activeId = currentSlots[currentActiveSlot]
	local touchOnly = isTouchOnlyDevice()
	if handSlotsSection and handSlotsRow then
		local topPad = if touchOnly then 0 else TAG_TOP
		handSlotsSection.Size = UDim2.fromOffset(0, topPad + TAG_HEIGHT)
		handSlotsRow.Position = UDim2.fromOffset(0, topPad)
	end
	if dropHintLabel then
		if touchOnly then
			dropHintLabel.Visible = false
			dropHintLabel.Text = ""
		elseif activeId == "ShoppingBasket" and #basketItems > 0 then
			dropHintLabel.Visible = true
			dropHintLabel.Text = translateOr("equip.basket_put_back_hint", "[F] Put back item · [G] Drop basket")
		elseif activeId and EquipmentConfig.Get(activeId) then
			dropHintLabel.Visible = true
			dropHintLabel.Text = i18n.Translate("prompt.drop_equip_hint")
		else
			dropHintLabel.Visible = false
			dropHintLabel.Text = ""
		end
	end

	for idx = 1, MAX_POSSIBLE_SLOTS do
		local visible = idx <= maxEquipSlots
		if slotFrames[idx] then
			slotFrames[idx].Visible = visible
		end
		if not visible then
			continue
		end
		local id = currentSlots[idx]
		local def = EquipmentConfig.Get(id)
		local hasItem = def ~= nil
		local isSelected = (idx == currentActiveSlot) and hasItem
		local textFade = if isSelected then 0 elseif hasItem then 0.16 else 0.28

		if slotStrokes[idx] then
			slotStrokes[idx].Color = if isSelected then Theme.Color.SignAmber else Theme.Color.Ballpoint
			slotStrokes[idx].Thickness = if isSelected then 1.8 else 1
			slotStrokes[idx].Transparency = if isSelected then 0.1 elseif hasItem then 0.65 else 0.78
		end
		if slotSketchBorders[idx] then
			slotSketchBorders[idx].ImageColor3 = if isSelected then Theme.Color.SignAmber else Theme.Color.Ballpoint
			slotSketchBorders[idx].ImageTransparency = if isSelected then 0.04 elseif hasItem then 0.34 else 0.56
		end
		if slotFrames[idx] then
			slotFrames[idx].BackgroundColor3 = if isSelected then Theme.Color.Cream else Theme.Color.PaperShade
			slotFrames[idx].BackgroundTransparency = if isSelected then Theme.Alpha.Paper elseif hasItem then 0.06 else 0.16
		end
		if slotRails[idx] then
			slotRails[idx].BackgroundTransparency = if isSelected then 0 elseif hasItem then 0.28 else 0.62
			local crateZoneDef = if def and def.Id == "StockCrate" and currentCrateZoneId
				then ProductsConfig.ByZoneId[currentCrateZoneId]
				else nil
			slotRails[idx].BackgroundColor3 = if crateZoneDef then crateZoneDef.AccentColor else Theme.Color.SignAmber
		end
		if slotNotches[idx] then
			slotNotches[idx].BackgroundTransparency = if isSelected then 0.65 elseif hasItem then 0.75 else 0.85
		end
		if slotKeyLabels[idx] then
			slotKeyLabels[idx].Visible = not touchOnly
			slotKeyLabels[idx].TextTransparency = textFade
		end
		if slotTitleLabels[idx] then
			slotTitleLabels[idx].Size = UDim2.new(1, if touchOnly then -20 else -50, 0, 24)
			slotTitleLabels[idx].TextTransparency = textFade
			if def then
				local crateZoneDef = if def.Id == "StockCrate" and currentCrateZoneId
					then ProductsConfig.ByZoneId[currentCrateZoneId]
					else nil
				if crateZoneDef then
					slotTitleLabels[idx].Text = i18n.Translate("equip.crate_typed", {
						zone = i18n.Translate(crateZoneDef.ZoneNameKey),
					})
				else
					slotTitleLabels[idx].Text = i18n.Translate(def.DisplayNameKey)
				end
				slotTitleLabels[idx].TextColor3 = Theme.Color.Ballpoint
			else
				slotTitleLabels[idx].Text = i18n.Translate("equip.empty_slot")
				slotTitleLabels[idx].TextColor3 = Theme.Color.PaperInkMuted
			end
		end
		if slotSubLabels[idx] then
			slotSubLabels[idx].TextTransparency = textFade
			slotSubLabels[idx].TextColor3 = Theme.Color.PaperInkMuted
			if def then
				local stateSuffix = ""
				if def.Id == "Flashlight" then
					stateSuffix = " " .. i18n.Translate(if flashlightOn then "equip.state_on" else "equip.state_off")
				elseif def.Id == "AnomalyGlasses" then
					stateSuffix = if glassesOn then " " .. i18n.Translate("equip.state_worn") else ""
				elseif def.Id == "FilledTrashBag" or def.Id == "TrashBag" then
					local slotCount = slotBagCounts[idx] or (if idx == currentActiveSlot then trashBagCount else 0)
					if def.Id == "FilledTrashBag" or slotCount > 0 then
						stateSuffix = ` [{slotCount}/{Constants.MaxTrashBagItems}]`
					end
				elseif def.Id == "EnergyDrink" and energyDrinkCharges > 1 then
					stateSuffix = ` (x{energyDrinkCharges})`
				end
				local descText = if def.Id == "ShoppingBasket"
					then i18n.Translate(def.CapabilityDescKey, { count = tostring(#basketItems) })
					else i18n.Translate(def.CapabilityDescKey)
				slotSubLabels[idx].Text = descText .. stateSuffix
			else
				slotSubLabels[idx].Text = ""
			end
		end
	end
	refreshDockScale()
end

local function createVmPart(parent: Instance, name: string, size: Vector3, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = parent
	return p
end

local function ensureViewmodelRig()
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end
	if vmModel and vmModel.Parent == cam and vmRoot and vmRightHand then
		return
	end
	if vmModel then
		vmModel:Destroy()
	end

	local m = Instance.new("Model")
	m.Name = "MoonMartViewmodel"
	m.Archivable = false

	local root = createVmPart(m, "VmRoot", Vector3.new(0.2, 0.2, 0.2), Color3.new(1, 1, 1), Enum.Material.SmoothPlastic)
	root.Transparency = 1

	-- Invisible anchor for the right hand; the visible arms are the player's own (see rebuildAvatarArms)
	local rightHand = createVmPart(m, "RightHandAnchor", Vector3.new(0.28, 0.28, 0.28), Color3.new(1, 1, 1), Enum.Material.SmoothPlastic)
	rightHand.Transparency = 1

	local emitter = createVmPart(m, "VmFlashlightEmitter", Vector3.new(0.1, 0.1, 0.1), Color3.new(1, 1, 1), Enum.Material.SmoothPlastic)
	emitter.Transparency = 1
	local vmBeam = Instance.new("SpotLight")
	vmBeam.Name = "VmFlashlightBeam"
	vmBeam.Face = Enum.NormalId.Front
	vmBeam.Angle = 58
	vmBeam.Brightness = 5.2
	vmBeam.Range = 54
	vmBeam.Color = Color3.fromRGB(255, 246, 224)
	vmBeam.Shadows = true
	vmBeam.Enabled = false
	vmBeam.Parent = emitter

	local vmFill = Instance.new("PointLight")
	vmFill.Name = "VmFlashlightFill"
	vmFill.Brightness = 0.85
	vmFill.Range = 11
	vmFill.Color = Color3.fromRGB(255, 244, 220)
	vmFill.Shadows = true
	vmFill.Enabled = false
	vmFill.Parent = emitter

	m.PrimaryPart = root
	m.Parent = cam

	vmModel = m
	vmRoot = root
	vmRightHand = rightHand
	vmFlashlightEmitter = emitter
	vmFlashlightBeam = vmBeam
	vmFlashlightFill = vmFill
end

local function orthogonalize(v: Vector3, axis: Vector3, fallback: Vector3): Vector3
	local unitAxis = if axis.Magnitude > 1e-4 then axis.Unit else Vector3.yAxis
	local proj = v - unitAxis * v:Dot(unitAxis)
	if proj.Magnitude > 1e-4 then
		return proj.Unit
	end
	local fbProj = fallback - unitAxis * fallback:Dot(unitAxis)
	if fbProj.Magnitude > 1e-4 then
		return fbProj.Unit
	end
	local alt = if math.abs(unitAxis:Dot(Vector3.xAxis)) < 0.9 then Vector3.xAxis else Vector3.zAxis
	return (alt - unitAxis * alt:Dot(unitAxis)).Unit
end

local function scaledAttCF(src: BasePart, attName: string, scale: number, fallback: CFrame): CFrame
	local att = src:FindFirstChild(attName)
	if att and att:IsA("Attachment") then
		return CFrame.new(att.CFrame.Position * scale) * att.CFrame.Rotation
	end
	return fallback
end

local function cloneArmPart(src: BasePart, scale: number, parent: Instance): BasePart
	local wasArchivable = src.Archivable
	src.Archivable = true
	local p = src:Clone() :: BasePart
	src.Archivable = wasArchivable
	for _, d in ipairs(p:GetChildren()) do
		if d:IsA("SpecialMesh") then
			d.Scale *= scale
			d.Offset *= scale
		elseif not (d:IsA("SurfaceAppearance") or d:IsA("Decal")) then
			d:Destroy()
		end
	end
	p.Size = src.Size * scale
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Massless = true
	p.Transparency = 0
	p.LocalTransparencyModifier = 1
	p.Parent = parent
	return p
end

-- Clone the local character's arms (with their Shirt, BodyColors, and RigAttachments) into a camera-local model
local function rebuildAvatarArms()
	armsDirty = false
	if vmArms then
		vmArms:Destroy()
		vmArms = nil
	end
	vmArmRigs = { Right = nil, Left = nil }
	local cam = Workspace.CurrentCamera
	local char = localPlayer.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not cam or not char or not hum then
		return
	end
	local m = Instance.new("Model")
	m.Name = "MoonMartViewmodelArms"
	m.Archivable = false
	local vh = Instance.new("Humanoid")
	vh.RigType = hum.RigType
	vh.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	vh.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	vh.RequiresNeck = false
	vh.BreakJointsOnDeath = false
	vh.Parent = m
	for _, c in ipairs(char:GetChildren()) do
		if c:IsA("Shirt") or c:IsA("BodyColors") or c:IsA("CharacterMesh") then
			local ok, copy = pcall(function()
				return c:Clone()
			end)
			if ok and copy then
				copy.Parent = m
			end
		end
	end
	vmArmsR6 = hum.RigType == Enum.HumanoidRigType.R6

	local armScale = ARM_SCALE
	if not vmArmsR6 then
		local rUpper = char:FindFirstChild("RightUpperArm")
		local rLower = char:FindFirstChild("RightLowerArm")
		if rUpper and rUpper:IsA("BasePart") and rLower and rLower:IsA("BasePart") then
			local uSh = rUpper:FindFirstChild("RightShoulderRigAttachment")
			local uEl = rUpper:FindFirstChild("RightElbowRigAttachment")
			local lEl = rLower:FindFirstChild("RightElbowRigAttachment")
			local lWr = rLower:FindFirstChild("RightWristRigAttachment")
			local uLen = if uSh and uSh:IsA("Attachment") and uEl and uEl:IsA("Attachment")
				then math.abs(uSh.Position.Y - uEl.Position.Y)
				else rUpper.Size.Y * 0.65
			local lLen = if lEl and lEl:IsA("Attachment") and lWr and lWr:IsA("Attachment")
				then math.abs(lEl.Position.Y - lWr.Position.Y)
				else rLower.Size.Y * 0.72
			local rawReach = uLen + lLen
			if rawReach > 0.25 then
				armScale = math.clamp(1.12 / rawReach, 0.38, 0.58)
			end
		end
	end

	for _, side in ipairs({ "Right", "Left" }) do
		if vmArmsR6 then
			local src = char:FindFirstChild(`{side} Arm`)
			if src and src:IsA("BasePart") then
				local p = cloneArmPart(src, armScale, m)
				local gripCF = scaledAttCF(
					src,
					`{side}GripAttachment`,
					armScale,
					CFrame.new(0, -p.Size.Y * 0.36, 0) * CFrame.Angles(math.rad(-90), 0, 0)
				)
				local rigSide: ArmRigSide = {
					Parts = { p },
					R6Arm = p,
					R6GripLocal = gripCF,
					Hand = nil,
					LowerArm = nil,
					UpperArm = nil,
					HandGripLocal = CFrame.identity,
					HandWristLocal = Vector3.zero,
					LowerWristLocal = Vector3.zero,
					LowerElbowLocal = Vector3.zero,
					UpperElbowLocal = Vector3.zero,
					UpperShoulderLocal = Vector3.zero,
					UpperLength = 0.45,
					LowerLength = 0.45,
				}
				(vmArmRigs :: any)[side] = rigSide
			end
		else
			local handSrc = char:FindFirstChild(`{side}Hand`)
			local lowerSrc = char:FindFirstChild(`{side}LowerArm`)
			local upperSrc = char:FindFirstChild(`{side}UpperArm`)
			if
				handSrc
				and handSrc:IsA("BasePart")
				and lowerSrc
				and lowerSrc:IsA("BasePart")
				and upperSrc
				and upperSrc:IsA("BasePart")
			then
				local handPart = cloneArmPart(handSrc, armScale, m)
				local lowerPart = cloneArmPart(lowerSrc, armScale, m)
				local upperPart = cloneArmPart(upperSrc, armScale, m)

				local handGrip = scaledAttCF(
					handSrc,
					`{side}GripAttachment`,
					armScale,
					CFrame.new(0, -handPart.Size.Y * 0.42, 0) * CFrame.Angles(math.rad(-90), 0, 0)
				)
				local handWrist = scaledAttCF(
					handSrc,
					`{side}WristRigAttachment`,
					armScale,
					CFrame.new(0, handPart.Size.Y * 0.42, 0)
				).Position
				local lowerWrist = scaledAttCF(
					lowerSrc,
					`{side}WristRigAttachment`,
					armScale,
					CFrame.new(0, -lowerPart.Size.Y * 0.47, 0)
				).Position
				local lowerElbow = scaledAttCF(
					lowerSrc,
					`{side}ElbowRigAttachment`,
					armScale,
					CFrame.new(0, lowerPart.Size.Y * 0.25, 0)
				).Position
				local upperElbow = scaledAttCF(
					upperSrc,
					`{side}ElbowRigAttachment`,
					armScale,
					CFrame.new(0, -upperPart.Size.Y * 0.29, 0)
				).Position
				local rawShoulderPos = scaledAttCF(
					upperSrc,
					`{side}ShoulderRigAttachment`,
					armScale,
					CFrame.new(0, upperPart.Size.Y * 0.34, 0)
				).Position
				-- Keep humerus bone axis aligned along the arm shaft rather than skewed into the torso socket
				local upperShoulder = Vector3.new(upperElbow.X, rawShoulderPos.Y, upperElbow.Z)

				local rigSide: ArmRigSide = {
					Parts = { handPart, lowerPart, upperPart },
					R6Arm = nil,
					R6GripLocal = nil,
					Hand = handPart,
					LowerArm = lowerPart,
					UpperArm = upperPart,
					HandGripLocal = handGrip,
					HandWristLocal = handWrist,
					LowerWristLocal = lowerWrist,
					LowerElbowLocal = lowerElbow,
					UpperElbowLocal = upperElbow,
					UpperShoulderLocal = upperShoulder,
					UpperLength = math.max(0.08, (upperShoulder - upperElbow).Magnitude),
					LowerLength = math.max(0.08, (lowerElbow - lowerWrist).Magnitude),
				}
				(vmArmRigs :: any)[side] = rigSide
			end
		end
	end
	m.Parent = cam
	vmArms = m
end

local function alignPartByBone(
	part: BasePart,
	localA: Vector3,
	localB: Vector3,
	worldA: Vector3,
	worldB: Vector3,
	preferredBack: Vector3
)
	local uL = localA - localB
	uL = if uL.Magnitude > 1e-4 then uL.Unit else Vector3.yAxis
	local zL = orthogonalize(Vector3.zAxis, uL, Vector3.xAxis)
	local xL = uL:Cross(zL).Unit
	local localBasis = CFrame.fromMatrix(Vector3.zero, xL, uL, zL)

	local uW = worldA - worldB
	uW = if uW.Magnitude > 1e-4 then uW.Unit else Vector3.yAxis
	local zW = orthogonalize(preferredBack, uW, Vector3.zAxis)
	local xW = uW:Cross(zW).Unit
	local worldBasis = CFrame.fromMatrix(Vector3.zero, xW, uW, zW)

	local rot = worldBasis * localBasis:Inverse()
	part.CFrame = CFrame.new(worldB - rot:VectorToWorldSpace(localB)) * rot
end

local function solveElbowPosition(
	shoulderPos: Vector3,
	wristPos: Vector3,
	L1: number,
	L2: number,
	poleDir: Vector3
): (Vector3, Vector3)
	local toWrist = wristPos - shoulderPos
	local dir = if toWrist.Magnitude > 1e-4 then toWrist.Unit else Vector3.new(0, 0, -1)
	local minDist = math.abs(L1 - L2) + 0.04
	local maxDist = math.max(minDist + 0.02, (L1 + L2) * 0.96)
	local dist = math.clamp(toWrist.Magnitude, minDist, maxDist)
	local effShoulder = wristPos - dir * dist

	local a = math.clamp((L1 * L1 - L2 * L2 + dist * dist) / (2 * dist), -L1, L1)
	local h = math.sqrt(math.max(0, L1 * L1 - a * a))
	local bend = orthogonalize(poleDir, dir, Vector3.new(0, -1, 0))
	local elbowPos = effShoulder + dir * a + bend * h
	return effShoulder, elbowPos
end

local function computeGripTargetCF(
	toolId: string?,
	pose: string,
	gripFrame: CFrame,
	handPos: Vector3,
	shoulderPos: Vector3,
	camCF: CFrame
): CFrame
	if toolId == "Broom" or toolId == "Mop" or toolId == "EnergyDrink" then
		local axisUp = if gripFrame.ZVector:Dot(camCF.UpVector) >= 0 then gripFrame.ZVector else -gripFrame.ZVector
		local wristBack = orthogonalize(shoulderPos - handPos, axisUp, camCF.ZVector)
		local backOfHand = axisUp:Cross(wristBack).Unit
		local palmOffset = if toolId == "EnergyDrink" then 0.055 else 0.035
		local baseCF = CFrame.fromMatrix(handPos + backOfHand * palmOffset, backOfHand, axisUp, wristBack)
		return baseCF * CFrame.Angles(0, math.rad(14), 0)
	elseif pose == "Tray" then
		local backOfHand = -gripFrame.UpVector
		local wristBack = orthogonalize(shoulderPos - handPos, backOfHand, camCF.ZVector)
		local thumbDir = wristBack:Cross(backOfHand).Unit
		return CFrame.fromMatrix(handPos, backOfHand, thumbDir, wristBack)
	elseif pose == "Cargo" then
		local wristBack = (shoulderPos - handPos)
		wristBack = if wristBack.Magnitude > 1e-4 then wristBack.Unit else camCF.ZVector
		local thumbUp = orthogonalize(gripFrame.UpVector, wristBack, camCF.UpVector)
		local xAxis = thumbUp:Cross(wristBack).Unit
		return CFrame.fromMatrix(handPos, xAxis, thumbUp, wristBack)
	elseif toolId == "ShoppingBasket" or toolId == "FilledTrashBag" then
		local wristBack = (shoulderPos - handPos)
		wristBack = if wristBack.Magnitude > 1e-4 then wristBack.Unit else camCF.ZVector
		local thumbUp = orthogonalize(camCF.UpVector, wristBack, gripFrame.UpVector)
		local backOfHand = thumbUp:Cross(wristBack).Unit
		return CFrame.fromMatrix(handPos + backOfHand * 0.03, backOfHand, thumbUp, wristBack)
	else
		local thumbUp = gripFrame.UpVector
		local wristBack = orthogonalize(shoulderPos - handPos, thumbUp, gripFrame.ZVector)
		local backOfHand = thumbUp:Cross(wristBack).Unit
		return CFrame.fromMatrix(handPos + backOfHand * 0.04, backOfHand, thumbUp, wristBack)
	end
end

local function poseArmRig(rig: ArmRigSide?, gripTargetCF: CFrame, shoulderPos: Vector3, camCF: CFrame, sideSign: number)
	if not rig then
		return
	end
	if vmArmsR6 and rig.R6Arm then
		local r6Grip = rig.R6GripLocal or (CFrame.new(0, -rig.R6Arm.Size.Y * 0.36, 0) * CFrame.Angles(math.rad(-90), 0, 0))
		local topLocal = Vector3.new(0, rig.R6Arm.Size.Y * 0.5, 0)
		local botLocal = r6Grip.Position
		local preferredBack = (gripTargetCF * r6Grip:Inverse()).ZVector
		alignPartByBone(rig.R6Arm, topLocal, botLocal, shoulderPos, gripTargetCF.Position, preferredBack)
		return
	end
	if not (rig.Hand and rig.LowerArm and rig.UpperArm) then
		return
	end

	local handCF = gripTargetCF * rig.HandGripLocal:Inverse()
	rig.Hand.CFrame = handCF
	local wristPos = handCF:PointToWorldSpace(rig.HandWristLocal)

	local poleDir = camCF:VectorToWorldSpace(Vector3.new(0.55 * sideSign, -1.0, 0.25)).Unit
	local effShoulder, elbowPos = solveElbowPosition(shoulderPos, wristPos, rig.UpperLength, rig.LowerLength, poleDir)

	alignPartByBone(rig.LowerArm, rig.LowerElbowLocal, rig.LowerWristLocal, elbowPos, wristPos, handCF.ZVector)
	local upperBack = orthogonalize(
		elbowPos - (effShoulder + wristPos) * 0.5,
		effShoulder - elbowPos,
		handCF.ZVector
	)
	alignPartByBone(rig.UpperArm, rig.UpperShoulderLocal, rig.UpperElbowLocal, effShoulder, elbowPos, upperBack)
end

local function setArmRigVisible(rig: ArmRigSide?, visible: boolean)
	if not rig then
		return
	end
	for _, p in ipairs(rig.Parts) do
		p.LocalTransparencyModifier = if visible then 0 else 1
	end
end

local function rebuildHeldViewmodelTool(equipId: string?)
	ensureViewmodelRig()
	if not vmModel then
		return
	end
	if vmHeldTool then
		vmHeldTool:Destroy()
		vmHeldTool = nil
	end
	currentToolId = equipId
	drawProgress = 0

	local def = EquipmentConfig.Get(equipId)
	if not def then
		return
	end

	local eqModels = ReplicatedStorage:FindFirstChild("EquipmentModels")
	local resolvedTplName = if (equipId == "ColdMeal" or equipId == "HotMeal") and currentMealTemplate and currentMealTemplate ~= ""
		then currentMealTemplate
		else def.TemplateName
	local tpl: Instance? = if eqModels then eqModels:FindFirstChild(resolvedTplName) else nil
	if not tpl and resolvedTplName ~= def.TemplateName and eqModels then
		tpl = eqModels:FindFirstChild(def.TemplateName)
	end
	if not tpl then
		return
	end

	local clone: Model
	if tpl:IsA("Model") then
		clone = tpl:Clone()
	elseif tpl:IsA("BasePart") then
		local wrap = Instance.new("Model")
		wrap.Name = tpl.Name
		local p = tpl:Clone()
		p.Parent = wrap
		wrap.PrimaryPart = p
		clone = wrap
	else
		return
	end

	clone.Name = "HeldTool"
	local baseScale = clone:GetScale()
	clone:ScaleTo(math.max(0.04, baseScale * def.ViewmodelScale))

	local primary = clone.PrimaryPart or clone:FindFirstChildWhichIsA("BasePart", true)
	if not primary then
		clone:Destroy()
		return
	end
	clone.PrimaryPart = primary

	for _, desc in ipairs(clone:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = true
			desc.CanCollide = false
			desc.CanQuery = false
			desc.CanTouch = false
			desc.CastShadow = false
		elseif desc:IsA("Light") or desc:IsA("Beam") then
			desc.Enabled = false
		end
	end

	-- Where the hand holds it: the template's ViewmodelGrip attachment (-Z = the way the item points)
	heldGripRel = nil
	heldPose = "Grip"
	local gripAtt = clone:FindFirstChild("ViewmodelGrip", true)
	if gripAtt and gripAtt:IsA("Attachment") then
		local gripWorld = gripAtt.WorldCFrame
		heldGripRel = clone:GetPivot():ToObjectSpace(gripWorld)
		local pose = gripAtt:GetAttribute("Pose")
		heldPose = if pose == "Tray" or pose == "Cargo" then pose else "Grip"
		-- Bounds in the grip frame: two-handed carries put the hands on the sides, the beam starts at the lens
		local mn = Vector3.new(math.huge, math.huge, math.huge)
		local mx = -mn
		for _, d in ipairs(clone:GetDescendants()) do
			if d:IsA("BasePart") and d.Transparency < 0.95 then
				local half = d.Size * 0.5
				for _, sx in ipairs({ -1, 1 }) do
					for _, sy in ipairs({ -1, 1 }) do
						for _, sz in ipairs({ -1, 1 }) do
							local w = gripWorld:PointToObjectSpace(d.CFrame:PointToWorldSpace(Vector3.new(half.X * sx, half.Y * sy, half.Z * sz)))
							mn = mn:Min(w)
							mx = mx:Max(w)
						end
					end
				end
			end
		end
		heldBoxMin, heldBoxMax = mn, mx
	end

	if equipId == "HotMeal" then
		local steam = Instance.new("ParticleEmitter")
		steam.Name = "WarmMealSteam"
		steam.Color = ColorSequence.new(Color3.fromRGB(238, 240, 244))
		steam.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.45),
			NumberSequenceKeypoint.new(1, 1),
		})
		steam.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.12),
			NumberSequenceKeypoint.new(1, 0.30),
		})
		steam.Lifetime = NumberRange.new(0.65, 1.0)
		steam.Speed = NumberRange.new(0.45, 0.85)
		steam.Rate = 7
		steam.EmissionDirection = Enum.NormalId.Top
		steam.Parent = primary
	end

	clone.Parent = vmModel
	vmHeldTool = clone

	if equipId == "ShoppingBasket" and #basketItems > 0 then
		-- docs/13 D: the real product models (ReplicatedStorage.ProductTemplates, published by StoreDutyService)
		BasketContents.Fill(clone, basketItems, ReplicatedStorage:FindFirstChild("ProductTemplates"), nil)
	elseif equipId == "StockCrate" and currentCrateZoneId and currentCrateZoneId ~= "" then
		StockCrateSticker.ApplyToCrateModel(clone, currentCrateZoneId)
	end
end

-- The body bag on the carrier's own shoulder: hidden for them only (the copy below is what they see)
local function setWorldBodyBagHidden(hide: boolean)
	local bag = Workspace:FindFirstChild("EventCast_BodyBag")
	if hide and bag and bag:IsA("Model") then
		if hiddenWorldBag and hiddenWorldBag ~= bag then
			setWorldBodyBagHidden(false)
		end
		for _, d in ipairs(bag:GetDescendants()) do
			if d:IsA("BasePart") then
				d.LocalTransparencyModifier = 1
			end
		end
		hiddenWorldBag = bag
	elseif hiddenWorldBag then
		for _, d in ipairs(hiddenWorldBag:GetDescendants()) do
			if d:IsA("BasePart") then
				d.LocalTransparencyModifier = 0
			end
		end
		hiddenWorldBag = nil
	end
end

local function hideBodyBagView()
	if vmBodyBag then
		vmBodyBag.Model:Destroy()
		vmBodyBag = nil
	end
end

-- First-person: the bag over the right shoulder at the top right, the right arm up holding it
local function drawBodyBagView(cam: Camera, dt: number)
	if not vmBodyBag or vmBodyBag.Model.Parent ~= cam then
		hideBodyBagView()
		local rig = BodyBagRig.Build(VM_BAG_SCALE, "MoonMartViewmodelBodyBag")
		rig.Model.Archivable = false
		for _, r in ipairs(rig.Records) do
			r.Part.CastShadow = false
		end
		rig.Model.Parent = cam
		vmBodyBag = rig
	end
	local rig = vmBodyBag :: BodyBagRig.Rig
	-- a heavy, slow sway as you walk
	breathTimer += dt
	local char = localPlayer.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local speedNorm = 0
	if root then
		local v = root.AssemblyLinearVelocity
		speedNorm = math.clamp(Vector3.new(v.X, 0, v.Z).Magnitude / 16, 0, 1.2)
	end
	if speedNorm > 0.05 then
		bobTimer += dt * (4.2 + speedNorm * 3)
	end
	local sway = Vector3.new(
		math.cos(bobTimer * 0.5) * 0.03 * speedNorm,
		-math.abs(math.sin(bobTimer)) * 0.04 * speedNorm + math.sin(breathTimer * 1.1) * 0.012,
		0
	)
	local camCF = cam.CFrame
	local base = camCF * CFrame.new(VM_BAG_POS + sway) * VM_BAG_ROT
	BodyBagRig.Pose(rig, base, BodyBagRig.Carry)
	local frames = BodyBagRig.Frames(BodyBagRig.Carry, VM_BAG_SCALE)
	local handPos = (base * frames[2] * VM_BAG_HAND).Position
	local rightShoulder = (camCF * CFrame.new(RIGHT_SHOULDER)).Position
	local wristBack = (rightShoulder - handPos)
	wristBack = if wristBack.Magnitude > 1e-4 then wristBack.Unit else camCF.ZVector
	local backOfHand = orthogonalize(camCF.RightVector, wristBack, camCF.UpVector)
	local thumbUp = wristBack:Cross(backOfHand).Unit
	local bagGripTarget = CFrame.fromMatrix(handPos, backOfHand, thumbUp, wristBack)
	poseArmRig(vmArmRigs.Right, bagGripTarget, rightShoulder, camCF, 1)
	setArmRigVisible(vmArmRigs.Right, true)
	setArmRigVisible(vmArmRigs.Left, false)
end

local function setLocalThirdPersonHidden(hidden: boolean)
	local char = localPlayer.Character
	if not char then
		return
	end
	local prop = char:FindFirstChild("ThirdPersonHeldProp")
	if not prop then
		return
	end
	for _, desc in ipairs(prop:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.LocalTransparencyModifier = if hidden then 1 else 0
		elseif desc:IsA("SurfaceGui") or desc:IsA("BillboardGui") or desc:IsA("ParticleEmitter") then
			desc.Enabled = not hidden
		elseif desc:IsA("Light") or desc:IsA("Beam") then
			if desc.Name == "HeldFlashlightBeam" then
				desc.Enabled = (not hidden) and (currentToolId == "Flashlight") and flashlightOn
			else
				desc.Enabled = false
			end
		end
	end
end

local function computeChoreOffset(anim: { Id: string, StartClock: number, Duration: number }): (CFrame, CFrame?)
	local elapsed = os.clock() - anim.StartClock
	local p = math.clamp(elapsed / math.max(0.05, anim.Duration), 0, 1)
	local ease = math.sin(p * math.pi) -- Smooth 0 -> 1 -> 0 envelope

	if anim.Id == "MopClean" then
		-- Smooth figure-8 floor push-pull mopping sweep across aisle
		local sweepX = math.sin(p * math.pi * 2) * 0.48 * ease
		local pushZ = math.cos(p * math.pi * 4) * 0.28 * ease
		local tiltX = math.rad(-26) * ease
		local yawY = math.sin(p * math.pi * 2) * math.rad(22) * ease
		local rollZ = -sweepX * 0.45
		return CFrame.new(sweepX, -0.26 * ease, -0.34 * ease + pushZ) * CFrame.Angles(tiltX, yawY, rollZ),
			nil
	elseif anim.Id == "BroomSweep" then
		-- Brisk rhythmic straw-broom strokes across the tile floor
		local strokeX = math.sin(p * math.pi * 4) * 0.56 * ease
		local pushZ = -math.abs(math.cos(p * math.pi * 4)) * 0.24 * ease
		local pitchX = math.rad(-18) * ease
		local yawY = math.sin(p * math.pi * 4) * math.rad(16) * ease
		return CFrame.new(strokeX, -0.20 * ease, -0.30 * ease + pushZ) * CFrame.Angles(pitchX, yawY, -strokeX * 0.35),
			nil
	elseif anim.Id == "RestockShelf" then
		-- Two-handed crate heave forward onto shelf
		local push = ease
		return CFrame.new(0, 0.24 * push, -0.44 * push) * CFrame.Angles(math.rad(14) * push, 0, 0),
			CFrame.new(0.1, 0.24 * push, -0.44 * push) * CFrame.Angles(math.rad(14) * push, 0, 0)
	elseif anim.Id == "BagAnomaly" then
		-- Scoop down toward floor anomaly and cinch bag shut
		local dip = math.sin(p * math.pi)
		local twist = math.sin(p * math.pi * 2) * math.rad(28)
		return CFrame.new(0, -0.32 * dip, -0.28 * dip) * CFrame.Angles(math.rad(-26) * dip, twist, 0),
			CFrame.new(0, -0.25 * dip, -0.28 * dip)
	elseif anim.Id == "GlassesToggle" then
		-- Lift UV glasses directly up toward eyes/temples
		return CFrame.new(-0.34 * ease, 0.44 * ease, 0.22 * ease) * CFrame.Angles(math.rad(18) * ease, math.rad(45) * ease, 0),
			nil
	elseif anim.Id == "InteractPush" then
		return CFrame.new(0, 0.05 * ease, -0.28 * ease) * CFrame.Angles(math.rad(10) * ease, 0, 0), nil
	end

	return CFrame.new(), nil
end

function EquipmentViewController:Init(registry: ServiceRegistry)
	cameraController = registry.CameraAndMovementController
	cctvController = registry.CctvSpectatorController
	atmosphereController = registry.AtmosphereAudioController
	rulebookController = registry.RulebookUIController
	freeTimeShopController = registry.FreeTimeShopController
end

local function refreshStandVisibilityForLocalPlayer()
	for _, stand in ipairs(CollectionService:GetTagged(Constants.Tags.EquipmentStation)) do
		local eqId = tostring(stand:GetAttribute(Constants.Attributes.EquipmentId) or "")
		if Constants.SharedStoreToolIds[eqId] then
			local globalClaimed = claimedStandIds[eqId] == true
			local displayProp = stand:FindFirstChild("DisplayProp")
			if displayProp then
				if eqId == "Mop" then
					local broom = displayProp:FindFirstChild("Broom", true)
					if broom then
						for _, d in ipairs(broom:GetDescendants()) do
							if d:IsA("BasePart") then
								d.LocalTransparencyModifier = if globalClaimed then 1 else 0
							end
						end
					end
				else
					if displayProp:IsA("BasePart") then
						displayProp.LocalTransparencyModifier = if globalClaimed then 1 else 0
					end
					for _, d in ipairs(displayProp:GetDescendants()) do
						if d:IsA("BasePart") then
							d.LocalTransparencyModifier = if globalClaimed then 1 else 0
						end
					end
				end
			end
			local prompt = stand:FindFirstChildWhichIsA("ProximityPrompt", true)
			if prompt then
				local def = EquipmentConfig.Get(eqId)
				local holdsEq = table.find(currentSlots, eqId) ~= nil
				local holdsStoreCopy = holdsEq and not (eqId == "Flashlight" and hasProFlashlight)
				if holdsStoreCopy then
					prompt.Enabled = true
					if def then
						PromptMeta.Apply(prompt, "prompt.putback_item", "obj.gear_stand", { item = "@" .. def.DisplayNameKey })
					end
				elseif eqId == "Flashlight" and hasProFlashlight then
					prompt.Enabled = false
					if def then
						PromptMeta.Apply(prompt, "prompt.pick_equip", "obj.gear_stand", { item = "@" .. def.DisplayNameKey })
					end
				else
					prompt.Enabled = not globalClaimed
					if def then
						PromptMeta.Apply(prompt, "prompt.pick_equip", "obj.gear_stand", { item = "@" .. def.DisplayNameKey })
					end
				end
			end
		end
	end
end

local function localizeDropOwnerTag(dropModel: Instance)
	if not dropModel:IsA("Model") and not dropModel:IsA("BasePart") then
		return
	end
	local ownerName = dropModel:GetAttribute(Constants.Attributes.OwnerDisplayName)
	local isPersonal = dropModel:GetAttribute(Constants.Attributes.DroppedShopPersonal) == true
		or dropModel:GetAttribute(Constants.Attributes.OwnerUserId) ~= nil
	if type(ownerName) ~= "string" or ownerName == "" or not isPersonal then
		return
	end
	local ownerTag = dropModel:FindFirstChild("OwnerTagGui", true)
	if ownerTag and ownerTag:IsA("BillboardGui") then
		local lbl = ownerTag:FindFirstChildWhichIsA("TextLabel", true)
		if lbl then
			lbl.Text = i18n.Translate("equip.owner_world_tag", { owner = ownerName })
		end
	end
end

local function watchDropModel(dropModel: Instance)
	if hookedDropModels[dropModel] then
		localizeDropOwnerTag(dropModel)
		return
	end
	hookedDropModels[dropModel] = true
	local conns: { RBXScriptConnection } = {}
	local function refreshDrop()
		localizeDropOwnerTag(dropModel)
	end
	table.insert(conns, dropModel.DescendantAdded:Connect(function(desc: Instance)
		if desc.Name == "OwnerTagGui" or desc:IsA("BillboardGui") or desc:IsA("TextLabel") then
			task.defer(refreshDrop)
		end
	end))
	table.insert(conns, dropModel:GetAttributeChangedSignal(Constants.Attributes.OwnerDisplayName):Connect(refreshDrop))
	table.insert(conns, dropModel:GetAttributeChangedSignal(Constants.Attributes.DroppedShopPersonal):Connect(refreshDrop))
	table.insert(conns, dropModel:GetAttributeChangedSignal(Constants.Attributes.OwnerUserId):Connect(refreshDrop))
	table.insert(conns, dropModel.AncestryChanged:Connect(function(_, parent)
		if not parent then
			hookedDropModels[dropModel] = nil
			for _, c in ipairs(conns) do
				c:Disconnect()
			end
			table.clear(conns)
		end
	end))
	refreshDrop()
end

local function hookDroppedEquipmentFolder(folder: Instance)
	if hookedDropFolders[folder] then
		return
	end
	hookedDropFolders[folder] = true
	for _, child in ipairs(folder:GetChildren()) do
		watchDropModel(child)
	end
	local childConn = folder.ChildAdded:Connect(watchDropModel)
	folder.AncestryChanged:Connect(function(_, parent)
		if not parent then
			hookedDropFolders[folder] = nil
			childConn:Disconnect()
		end
	end)
end

local function localizeAllDroppedOwnerTags()
	local folder = Workspace:FindFirstChild("DroppedEquipment")
	if folder then
		for _, child in ipairs(folder:GetChildren()) do
			localizeDropOwnerTag(child)
		end
	end
end

local function spawnPoltergeistDebris(pos: Vector3)
	for i = 1, 6 do
		local box = Instance.new("Part")
		box.Name = "PoltergeistProductDebris"
		box.Size = Vector3.new(0.55, 0.72, 0.38)
		box.Color = Color3.fromRGB(math.random(120, 235), math.random(50, 200), math.random(40, 180))
		box.Material = Enum.Material.SmoothPlastic
		box.Position = pos + Vector3.new(math.random(-3, 3), math.random(3, 6), math.random(-5, 5))
		box.Anchored = false
		box.CanCollide = true
		box.Parent = Workspace
		box.AssemblyLinearVelocity = Vector3.new(math.random(-14, 14), math.random(6, 14), math.random(-14, 14))
		Debris:AddItem(box, 4.5)
	end
	if atmosphereController then
		atmosphereController:PlaySfx("SfxDumpsterSlam", pos, 1.32, 0.7)
	end
end

local function clearWindowWatcher()
	windowWatcherToken += 1
	if activeWindowWatcherModel and activeWindowWatcherModel.Parent then
		activeWindowWatcherModel:Destroy()
	end
	activeWindowWatcherModel = nil
end

local function spawnWindowWatcher(duration: number)
	clearWindowWatcher()
	local myToken = windowWatcherToken

	-- docs/12 D: the Shift Haunter itself knocks on the shop window from outside (replaces the old shadow figure).
	-- It stands on the pavement just outside FrontGlass_PaneSouth, facing in.
	local base = Vector3.new(29.3, 1.0, 41.2)
	local outward = Vector3.new(1, 0, 0)
	local pane = Workspace:FindFirstChild("FrontGlass_PaneSouth", true)
	local floorTile = Workspace:FindFirstChild("SalesFloor_WhiteTile", true)
	if pane and pane:IsA("BasePart") then
		local size = pane.Size
		local n = if size.X < size.Z then pane.CFrame.RightVector else pane.CFrame.LookVector
		n = Vector3.new(n.X, 0, n.Z).Unit
		if floorTile and floorTile:IsA("BasePart") then
			local p = floorTile.CFrame:PointToObjectSpace(pane.Position + n * 4)
			if math.abs(p.X) <= floorTile.Size.X / 2 and math.abs(p.Z) <= floorTile.Size.Z / 2 then
				n = -n
			end
		end
		outward = n
		base = Vector3.new(pane.Position.X, pane.Position.Y - size.Y * 0.5, pane.Position.Z) + n * 2.3
	end
	local ray = RaycastParams.new()
	ray.RespectCanCollide = true
	local floorHit = Workspace:Raycast(base + Vector3.new(0, 4, 0), Vector3.new(0, -12, 0), ray)
	if floorHit then
		base = floorHit.Position
	end
	local anchor = CFrame.lookAt(base, base - outward)

	local rig = Haunter.Create("MoonMartWindowWatcher")
	local watcher = rig.model
	Haunter.Pose(rig, "IdleStanding", 0, anchor, false, 0)
	watcher.Parent = Workspace
	activeWindowWatcherModel = watcher
	local startedAt = os.clock()

	local function facePosition(): Vector3
		return Haunter.LandmarkPosition(rig, "Face") or (anchor * CFrame.new(0, Haunter.Scale * 0.9, 0)).Position
	end
	if atmosphereController then
		local knockAt = (anchor * CFrame.new(0, 5.6, -2.0)).Position
		for i = 0, 2 do
			task.delay(0.2 + i * 0.4, function()
				if activeWindowWatcherModel == watcher and windowWatcherToken == myToken then
					atmosphereController:PlaySfx("SfxBackdoorKnock", knockAt, 1.25, 0.45, 0.85)
				end
			end)
		end
		task.delay(1.5, function()
			if activeWindowWatcherModel == watcher and windowWatcherToken == myToken then
				atmosphereController:PlaySfx("SfxHaunterChuckle", facePosition(), nil, 3.5)
			end
		end)
	end

	task.spawn(function()
		local cfg = Constants.WindowWatcher
		local staredTime = 0
		local approachSent = false
		local endAt = os.clock() + duration
		while activeWindowWatcherModel == watcher and windowWatcherToken == myToken and os.clock() < endAt do
			Haunter.Pose(rig, "IdleStanding", os.clock() - startedAt, anchor, false, 0)
			local cam = Workspace.CurrentCamera
			if cam then
				local camPos = cam.CFrame.Position
				-- docs/16 B: only a stare from behind the counter (the cashier walkway) drives it away
				local behindCounter = camPos.X >= cfg.CounterMin.X and camPos.X <= cfg.CounterMax.X
					and camPos.Y >= cfg.CounterMin.Y and camPos.Y <= cfg.CounterMax.Y
					and camPos.Z >= cfg.CounterMin.Z and camPos.Z <= cfg.CounterMax.Z
				local toHead = facePosition() - camPos
				if behindCounter and toHead.Magnitude < cfg.StareMaxStuds and cam.CFrame.LookVector:Dot(toHead.Unit) >= 0.93 then
					staredTime += 0.05
					if staredTime >= cfg.StareSeconds then
						-- Caught staring: the sting, and it's gone
						if atmosphereController then
							atmosphereController:PlaySfx("SfxHaunterSting", nil, nil, 1.6)
						end
						clearWindowWatcher()
						return
					end
				end
			end
			-- docs/16 B: walking up to it (either side of the glass) gets this player the mouth scare. The server
			-- checks the distance, plays it for us only and ends the event for everyone.
			if not approachSent and isAlive then
				local char = localPlayer.Character
				local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
				if root and root:IsA("BasePart") then
					local flat = Vector3.new(root.Position.X - base.X, 0, root.Position.Z - base.Z)
					if flat.Magnitude <= cfg.ApproachStuds then
						approachSent = true
						Remotes.GetEvent("Shift", "WindowWatcherApproach"):FireServer()
					end
				end
			end
			task.wait(0.05)
		end
		if activeWindowWatcherModel == watcher and windowWatcherToken == myToken then
			clearWindowWatcher()
		end
	end)
end

function EquipmentViewController:SetTemporarilyHidden(hidden: boolean)
	isTemporarilyHidden = hidden
	refreshHotbarUi()
end

function EquipmentViewController:GetPocketMount(): Frame?
	return pocketMountFrame
end

function EquipmentViewController:RefreshDockScale()
	refreshDockScale()
end

function EquipmentViewController:RefreshHotbarVisibility()
	refreshHotbarUi()
end

function EquipmentViewController:PlayActionAnim(animId: string, duration: number, itemId: string?)
	activeAnim = {
		Id = animId,
		StartClock = os.clock(),
		Duration = math.max(0.15, duration),
	}
	if itemId and itemId ~= currentToolId then
		rebuildHeldViewmodelTool(itemId)
	end
	if cameraController and cameraController.SetChoreBusy and duration >= 0.9 then
		cameraController:SetChoreBusy(true, duration)
	end
end

function EquipmentViewController:Start()
	maxEquipSlots = resolveMaxEquipSlots()
	buildHotbarUi()
	ensureViewmodelRig()

	-- Seed from player attributes in case EquipmentSync already fired early
	local s1 = tostring(localPlayer:GetAttribute("EquipSlot1") or "")
	local s2 = tostring(localPlayer:GetAttribute("EquipSlot2") or "")
	local s3 = tostring(localPlayer:GetAttribute("EquipSlot3") or "")
	currentSlots = {}
	if s1 ~= "" then table.insert(currentSlots, s1) end
	if s2 ~= "" then table.insert(currentSlots, s2) end
	if maxEquipSlots >= 3 and s3 ~= "" then table.insert(currentSlots, s3) end
	currentActiveSlot = tonumber(localPlayer:GetAttribute("ActiveEquipSlot")) or 1
	local function syncBasketFromAttribute()
		local raw = tostring(localPlayer:GetAttribute(Constants.Attributes.BasketItemsJson) or "")
		local decoded: { any } = {}
		if raw ~= "" and raw ~= "[]" then
			local ok, res = pcall(function()
				return HttpService:JSONDecode(raw)
			end)
			if ok and type(res) == "table" then
				decoded = res :: { any }
			end
		end
		basketItems = decoded :: any
		if currentToolId == "ShoppingBasket" then
			rebuildHeldViewmodelTool("ShoppingBasket")
		end
		refreshHotbarUi()
	end

	flashlightOn = localPlayer:GetAttribute("FlashlightOn") == true
	hasProFlashlight = localPlayer:GetAttribute("HasProFlashlight") == true
	glassesOn = localPlayer:GetAttribute("GlassesOn") == true
	trashBagCount = math.max(0, tonumber(localPlayer:GetAttribute(Constants.Attributes.TrashBagCount)) or 0)
	slotBagCounts = {
		math.max(0, tonumber(localPlayer:GetAttribute(Constants.Attributes.TrashBagCountSlot1)) or 0),
		math.max(0, tonumber(localPlayer:GetAttribute(Constants.Attributes.TrashBagCountSlot2)) or 0),
		math.max(0, tonumber(localPlayer:GetAttribute("TrashBagCountSlot3")) or 0),
	}
	energyDrinkCharges = math.max(0, tonumber(localPlayer:GetAttribute(Constants.Attributes.EnergyDrinkCharges)) or 0)
	syncBasketFromAttribute()
	local initMealTpl = tostring(localPlayer:GetAttribute(Constants.Attributes.MealTemplateName) or "")
	currentMealTemplate = if initMealTpl ~= "" then initMealTpl else nil
	local initCrateZone = tostring(localPlayer:GetAttribute(Constants.Attributes.StockCrateZoneId) or "")
	currentCrateZoneId = if initCrateZone ~= "" then initCrateZone else nil
	local initRelic = tonumber(localPlayer:GetAttribute(Constants.Attributes.SharedRelicCount))
		or tonumber(Workspace:GetAttribute(Constants.Attributes.SharedRelicCount))
		or 0
	sharedRelicCount = math.max(0, math.floor(initRelic))
	rebuildHeldViewmodelTool(currentSlots[currentActiveSlot])
	refreshRelicCardUi(false)
	refreshHotbarUi()

	local function syncMaxSlotsFromAttributes()
		local nextMax = resolveMaxEquipSlots()
		if nextMax ~= maxEquipSlots then
			maxEquipSlots = nextMax
			refreshHotbarUi()
		end
	end
	localPlayer:GetAttributeChangedSignal("MaxEquipSlots"):Connect(syncMaxSlotsFromAttributes)
	localPlayer:GetAttributeChangedSignal("HasExtraSlot"):Connect(syncMaxSlotsFromAttributes)
	localPlayer:GetAttributeChangedSignal("HasPocketSlotPass"):Connect(syncMaxSlotsFromAttributes)

	local function setRelicCount(nextCount: number)
		local clamped = math.max(0, math.floor(nextCount))
		if clamped ~= sharedRelicCount then
			local increased = clamped > sharedRelicCount
			sharedRelicCount = clamped
			refreshRelicCardUi(increased)
		end
	end
	localPlayer:GetAttributeChangedSignal(Constants.Attributes.SharedRelicCount):Connect(function()
		setRelicCount(tonumber(localPlayer:GetAttribute(Constants.Attributes.SharedRelicCount)) or 0)
	end)
	Workspace:GetAttributeChangedSignal(Constants.Attributes.SharedRelicCount):Connect(function()
		setRelicCount(tonumber(Workspace:GetAttribute(Constants.Attributes.SharedRelicCount)) or 0)
	end)
	Remotes.GetEvent("Shift", "HudSync").OnClientEvent:Connect(function(hud: { [string]: any })
		if type(hud) == "table" and hud.SharedRelicCount ~= nil then
			setRelicCount(tonumber(hud.SharedRelicCount) or 0)
		end
	end)

	localPlayer:GetAttributeChangedSignal(Constants.Attributes.BasketItemsJson):Connect(syncBasketFromAttribute)
	localPlayer:GetAttributeChangedSignal(Constants.Attributes.StockCrateZoneId):Connect(function()
		local raw = tostring(localPlayer:GetAttribute(Constants.Attributes.StockCrateZoneId) or "")
		local nextZone = if raw ~= "" then raw else nil
		if nextZone ~= currentCrateZoneId then
			currentCrateZoneId = nextZone
			if currentToolId == "StockCrate" then
				rebuildHeldViewmodelTool("StockCrate")
			end
			refreshHotbarUi()
		end
	end)
	localPlayer:GetAttributeChangedSignal(Constants.Attributes.EnergyDrinkCharges):Connect(function()
		energyDrinkCharges = math.max(0, tonumber(localPlayer:GetAttribute(Constants.Attributes.EnergyDrinkCharges)) or 0)
		refreshHotbarUi()
	end)
	localPlayer:GetAttributeChangedSignal("HasProFlashlight"):Connect(function()
		hasProFlashlight = localPlayer:GetAttribute("HasProFlashlight") == true
		refreshStandVisibilityForLocalPlayer()
	end)
	CollectionService:GetInstanceAddedSignal(Constants.Tags.EquipmentStation):Connect(refreshStandVisibilityForLocalPlayer)
	local existingDroppedFolder = Workspace:FindFirstChild("DroppedEquipment")
	if existingDroppedFolder then
		hookDroppedEquipmentFolder(existingDroppedFolder)
	end
	Workspace.ChildAdded:Connect(function(child: Instance)
		if child.Name == "DroppedEquipment" then
			hookDroppedEquipmentFolder(child)
		end
	end)
	i18n.OnLocaleChanged(function()
		refreshRelicCardUi(false)
		refreshHotbarUi()
		refreshStandVisibilityForLocalPlayer()
		localizeAllDroppedOwnerTags()
	end)

	Remotes.GetEvent("Shift", "EquipmentSync").OnClientEvent:Connect(function(payload: { [string]: any })
		local prevMealTpl = currentMealTemplate
		local prevCrateZone = currentCrateZoneId
		if payload.MaxSlots ~= nil then
			maxEquipSlots = resolveMaxEquipSlots(tonumber(payload.MaxSlots))
		else
			maxEquipSlots = resolveMaxEquipSlots()
		end
		currentSlots = if type(payload.Slots) == "table" then payload.Slots else {}
		currentActiveSlot = tonumber(payload.ActiveSlot) or 1
		flashlightOn = payload.FlashlightOn == true
		if payload.HasProFlashlight ~= nil then
			hasProFlashlight = payload.HasProFlashlight == true
		end
		glassesOn = payload.GlassesOn == true
		if payload.TrashBagCount ~= nil then
			trashBagCount = math.max(0, tonumber(payload.TrashBagCount) or 0)
		end
		if type(payload.SlotBagCounts) == "table" then
			slotBagCounts = {
				math.max(0, tonumber(payload.SlotBagCounts[1]) or 0),
				math.max(0, tonumber(payload.SlotBagCounts[2]) or 0),
				math.max(0, tonumber(payload.SlotBagCounts[3]) or 0),
			}
		end
		if payload.EnergyDrinkCharges ~= nil then
			energyDrinkCharges = math.max(0, tonumber(payload.EnergyDrinkCharges) or 0)
		end
		currentMealTemplate = if type(payload.MealTemplateName) == "string" and payload.MealTemplateName ~= ""
			then payload.MealTemplateName
			else nil
		currentCrateZoneId = if type(payload.StockCrateZoneId) == "string" and payload.StockCrateZoneId ~= ""
			then payload.StockCrateZoneId
			else nil

		local nextTool = currentSlots[currentActiveSlot]
		if
			nextTool ~= currentToolId
			or ((nextTool == "ColdMeal" or nextTool == "HotMeal") and currentMealTemplate ~= prevMealTpl)
			or (nextTool == "StockCrate" and currentCrateZoneId ~= prevCrateZone)
		then
			rebuildHeldViewmodelTool(nextTool)
		end
		refreshHotbarUi()
		refreshStandVisibilityForLocalPlayer()
	end)

	Remotes.GetEvent("Shift", "ActionAnim").OnClientEvent:Connect(function(payload: { [string]: any })
		local animId = tostring(payload.AnimId or "InteractPush")
		local duration = tonumber(payload.Duration) or 0.6
		local itemId = if type(payload.ItemId) == "string" then payload.ItemId else nil
		self:PlayActionAnim(animId, duration, itemId)
	end)

	Remotes.GetEvent("Shift", "StrikeUpdated").OnClientEvent:Connect(function(snap: { [string]: any })
		if snap.UserId == localPlayer.UserId then
			isAlive = snap.IsAlive ~= false
			refreshHotbarUi()
		end
	end)

	Remotes.GetEvent("Shift", "CctvControl").OnClientEvent:Connect(function()
		task.defer(refreshHotbarUi)
	end)

	Remotes.GetEvent("Shift", "EquipmentStandSync").OnClientEvent:Connect(function(payload: { [string]: any })
		claimedStandIds = if type(payload.ClaimedIds) == "table" then payload.ClaimedIds else {}
		refreshStandVisibilityForLocalPlayer()
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		if state.Phase == "TitleMenu" or state.Phase == "IntroOrTutorial" or state.Phase == "PreShift" then
			isAlive = true
			clearWindowWatcher()
			if sharedRelicCount ~= 0 then
				sharedRelicCount = 0
				refreshRelicCardUi(false)
			end
			if state.Phase == "TitleMenu" then
				table.clear(claimedStandIds)
				refreshStandVisibilityForLocalPlayer()
			end
		end
		refreshHotbarUi()
	end)

	Remotes.GetEvent("Shift", "RandomEventFx").OnClientEvent:Connect(function(payload: { [string]: any })
		local evType = tostring(payload.Type or "")
		if evType == "ShelfPoltergeistDrop" and typeof(payload.Position) == "Vector3" then
			spawnPoltergeistDebris(payload.Position :: Vector3)
		elseif evType == "WindowWatcher" then
			if payload.Active == true then
				spawnWindowWatcher(tonumber(payload.Duration) or 14)
			else
				clearWindowWatcher()
			end
		end
	end)

	refreshStandVisibilityForLocalPlayer()

	RunService:BindToRenderStep("MoonMartEquipmentViewmodel", Enum.RenderPriority.Camera.Value + 2, function(dt: number)
		local cam = Workspace.CurrentCamera
		if not cam then
			return
		end

		local inDialogue = cameraController and cameraController.IsInDialogue and cameraController:IsInDialogue()
		local inCctv = cctvController and cctvController.IsViewingCctv and cctvController:IsViewingCctv()
		local freeTimeOpen = freeTimeShopController ~= nil and freeTimeShopController.IsOpen ~= nil and freeTimeShopController:IsOpen() == true
		local shouldShowVM = isAlive and not isTemporarilyHidden and not freeTimeOpen and not inDialogue and not inCctv and (cam.CameraType == Enum.CameraType.Custom)

		ensureViewmodelRig()
		if not vmModel or not vmRoot or not vmRightHand then
			return
		end
		if armsDirty or (vmArms ~= nil and vmArms.Parent ~= cam) then
			rebuildAvatarArms()
		end

		local activeDef = EquipmentConfig.Get(currentToolId)
		local hasTool = activeDef ~= nil
		-- docs/14 §5: while the body bag is on your shoulder your right hand holds it, not the item
		local carryingBag = localPlayer:GetAttribute("CarryingBodyBag") == true
		setWorldBodyBagHidden(carryingBag and not inCctv)
		local isVisible = shouldShowVM and hasTool and not carryingBag
		local beamOn = isVisible and (currentToolId == "Flashlight") and flashlightOn

		if vmFlashlightBeam then
			vmFlashlightBeam.Enabled = beamOn
		end
		if vmFlashlightFill then
			vmFlashlightFill.Enabled = beamOn
		end

		setLocalThirdPersonHidden(shouldShowVM)

		for _, desc in ipairs(vmModel:GetDescendants()) do
			if desc:IsA("BasePart") then
				if desc.Name == "VmRoot" or desc.Name == "RightHandAnchor" or desc.Name == "VmFlashlightEmitter" then
					desc.Transparency = 1
				elseif vmHeldTool and desc:IsDescendantOf(vmHeldTool) then
					-- Preserve tool's own transparency (e.g., neon UV lenses & basket products) unless hidden
					local origT = desc:GetAttribute("OrigVmTransparency")
					if origT == nil then
						desc:SetAttribute("OrigVmTransparency", desc.Transparency)
						origT = desc.Transparency
					end
					desc.Transparency = if isVisible then (tonumber(origT) or 0) else 1
				else
					desc.Transparency = if isVisible then 0 else 1
				end
			elseif desc:IsA("SurfaceGui") or desc:IsA("BillboardGui") or desc:IsA("ParticleEmitter") then
				desc.Enabled = isVisible
			end
		end

		if carryingBag and shouldShowVM then
			drawBodyBagView(cam, dt)
			return
		end
		hideBodyBagView()
		if not isVisible or not activeDef then
			setArmRigVisible(vmArmRigs.Right, false)
			setArmRigVisible(vmArmRigs.Left, false)
			return
		end

		-- Procedural idle breath & velocity walk/sprint/crouch bob
		breathTimer += dt
		local char = localPlayer.Character
		local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		local horizSpeed = 0
		if root then
			local v = root.AssemblyLinearVelocity
			horizSpeed = Vector3.new(v.X, 0, v.Z).Magnitude
		end
		local speedNorm = math.clamp(horizSpeed / 16, 0, 1.2)
		if speedNorm > 0.05 then
			bobTimer += dt * (6.2 + speedNorm * 5.2)
		end

		local bobX = math.cos(bobTimer * 0.5) * 0.032 * speedNorm
		local bobY = math.abs(math.sin(bobTimer)) * -0.028 * speedNorm
		local idleX = math.sin(breathTimer * 1.3) * 0.008
		local idleY = math.cos(breathTimer * 1.9) * 0.009

		-- Mouse look inertia lag
		local delta = UserInputService:GetMouseDelta()
		inertiaX = inertiaX + (math.clamp(-delta.X * 0.0022, -0.09, 0.09) - inertiaX) * math.min(1, dt * 11)
		inertiaY = inertiaY + (math.clamp(-delta.Y * 0.0022, -0.09, 0.09) - inertiaY) * math.min(1, dt * 11)

		-- Equip draw-up easing
		drawProgress = math.min(1, drawProgress + dt * 4.5)
		local drawLift = (1 - drawProgress) * (1 - drawProgress)
		local drawCF = CFrame.new(0, -0.42 * drawLift, 0.25 * drawLift) * CFrame.Angles(math.rad(-25) * drawLift, 0, 0)

		-- Active chore animation offset
		local choreCF = CFrame.new()
		local leftChoreCF: CFrame? = nil
		if activeAnim then
			if (os.clock() - activeAnim.StartClock) >= activeAnim.Duration then
				activeAnim = nil
			else
				choreCF, leftChoreCF = computeChoreOffset(activeAnim)
			end
		end

		local camCF = cam.CFrame
		vmRoot.CFrame = camCF
		local sway = Vector3.new(bobX + idleX + inertiaX, bobY + idleY + inertiaY, 0)

		-- The item's grip frame in camera space; draw / chore motion pivots about the hand like before
		local gripFrame: CFrame
		if heldGripRel and activeDef.ViewmodelFrame then
			local frame = activeDef.ViewmodelFrame :: CFrame
			gripFrame = camCF * CFrame.new(frame.Position + sway) * drawCF * choreCF * frame.Rotation
		else
			gripFrame = camCF * CFrame.new(Vector3.new(0.66, -0.58, -1.08) + sway) * drawCF * choreCF
		end
		vmRightHand.CFrame = gripFrame

		if vmHeldTool and vmHeldTool.PrimaryPart then
			if heldGripRel and activeDef.ViewmodelFrame then
				vmHeldTool:PivotTo(gripFrame * (heldGripRel :: CFrame):Inverse())
			else
				vmHeldTool:PivotTo(gripFrame * activeDef.ViewmodelOffset)
			end
		end

		-- The player's own arms: right hand on the grip (under a tray, on the side of a carried box)
		local rightShoulder = (camCF * CFrame.new(RIGHT_SHOULDER)).Position
		local twoHanded = heldGripRel ~= nil and heldPose == "Cargo"
		local rightHandPos: Vector3
		if twoHanded then
			local midY = (heldBoxMin.Y + heldBoxMax.Y) * 0.5 - 0.04
			rightHandPos = (gripFrame * CFrame.new(heldBoxMax.X + 0.04, midY, heldBoxMin.Z + 0.32)).Position
			local leftShoulder = (camCF * CFrame.new(LEFT_SHOULDER)).Position
			local leftChore = leftChoreCF or CFrame.new()
			local leftHandPos = (gripFrame * leftChore * CFrame.new(heldBoxMin.X - 0.04, midY, heldBoxMin.Z + 0.32)).Position
			local leftGripTarget = computeGripTargetCF(currentToolId, heldPose, gripFrame * leftChore, leftHandPos, leftShoulder, camCF)
			poseArmRig(vmArmRigs.Left, leftGripTarget, leftShoulder, camCF, -1)
		elseif heldGripRel and heldPose == "Tray" then
			rightHandPos = (gripFrame * CFrame.new(0, -0.025, 0.05)).Position
		else
			rightHandPos = gripFrame.Position
		end
		local rightGripTarget = computeGripTargetCF(currentToolId, heldPose, gripFrame, rightHandPos, rightShoulder, camCF)
		poseArmRig(vmArmRigs.Right, rightGripTarget, rightShoulder, camCF, 1)
		setArmRigVisible(vmArmRigs.Right, true)
		setArmRigVisible(vmArmRigs.Left, twoHanded)

		if beamOn and vmFlashlightEmitter and vmFlashlightBeam then
			vmFlashlightBeam.Brightness = if hasProFlashlight then 7.2 else 5.2
			vmFlashlightBeam.Range = if hasProFlashlight then 76 else 54
			vmFlashlightBeam.Angle = if hasProFlashlight then 64 else 58
			-- From the lens: the front of the item along the grip's -Z
			local lensDist = if heldGripRel then math.max(0.2, -heldBoxMin.Z) else 0.78
			vmFlashlightEmitter.CFrame = gripFrame * CFrame.new(0, 0, -lensDist)
		end
	end)

	-- Rebuild the first-person arms when the character (or its shirt / colours) changes
	local function watchCharacter(char: Model)
		armsDirty = true
		char.ChildAdded:Connect(function(c: Instance)
			if c:IsA("Shirt") or c:IsA("BodyColors") or c:IsA("CharacterMesh") then
				armsDirty = true
			end
		end)
		char.ChildRemoved:Connect(function(c: Instance)
			if c:IsA("Shirt") or c:IsA("BodyColors") or c:IsA("CharacterMesh") then
				armsDirty = true
			end
		end)
	end
	localPlayer.CharacterAdded:Connect(watchCharacter)
	if localPlayer.Character then
		watchCharacter(localPlayer.Character)
	end
	localPlayer.CharacterAppearanceLoaded:Connect(function()
		armsDirty = true
	end)

	-- Suppress nearby ShelfRestock [E] prompts when standing near an active floor anomaly, store trash, or dropped item
	-- (unless the player holds StockCrate or actively equips ShoppingBasket), so OnePerButton doesn't hijack [E].
	local suppressedShelfPrompts: { [ProximityPrompt]: boolean } = {}
	local function restoreSuppressedShelfPrompts()
		for pr in pairs(suppressedShelfPrompts) do
			suppressedShelfPrompts[pr] = nil
			if pr and pr.Parent then
				pr.Enabled = true
			end
		end
	end
	local function promptWorldPosition(pr: ProximityPrompt): Vector3?
		local p = pr.Parent
		if p and p:IsA("Attachment") then
			return p.WorldPosition
		elseif p and p:IsA("BasePart") then
			return p.Position
		elseif p and p:IsA("Model") then
			return p:GetPivot().Position
		end
		return nil
	end
	local function hasNearbyFloorPickup(rootPos: Vector3): boolean
		-- docs/14 §5: the body bag lying on the floor (a shelf's [E] took the key in a test, 2026-11-28)
		local bodyBag = Workspace:FindFirstChild("EventCast_BodyBag")
		local bagPrompt = if bodyBag then bodyBag:FindFirstChild("BodyBagPrompt", true) else nil
		if bagPrompt and bagPrompt:IsA("ProximityPrompt") and bagPrompt.Enabled then
			local pPos = promptWorldPosition(bagPrompt)
			if pPos and (pPos - rootPos).Magnitude <= 8.5 then
				return true
			end
		end
		local floorFolders = {
			Workspace:FindFirstChild("DynamicStoreHazards"),
			Workspace:FindFirstChild("PersistentStoreTrash"),
			Workspace:FindFirstChild("DroppedEquipment"),
		}
		for _, folder in ipairs(floorFolders) do
			if folder then
				for _, desc in ipairs(folder:GetDescendants()) do
					if desc:IsA("ProximityPrompt") and desc.Enabled then
						local n = desc.Name
						if n == "BagAnomalyPrompt" or n == "SweepTrashPrompt" or n == "PickupDropPrompt" then
							local pPos = promptWorldPosition(desc)
							if pPos and (pPos - rootPos).Magnitude <= 8.5 then
								return true
							end
						end
					end
				end
			end
		end
		for _, spot in ipairs(CollectionService:GetTagged(Constants.Tags.AnomalousTrashSpawn)) do
			for _, desc in ipairs(spot:GetDescendants()) do
				if desc:IsA("ProximityPrompt") and desc.Enabled then
					local pPos = promptWorldPosition(desc)
					if pPos and (pPos - rootPos).Magnitude <= 8.5 then
						return true
					end
				end
			end
		end
		return false
	end

	task.spawn(function()
		while true do
			task.wait(0.15)
			-- Keep BottomInventoryDock cleanly synced with Rulebook open state, HUD Editor, and CCTV view
			if hotbarContainer then
				local bookOpen = rulebookController ~= nil and rulebookController.IsRulebookOpen ~= nil and rulebookController:IsRulebookOpen() == true
				local freeTimeOpen = freeTimeShopController ~= nil and freeTimeShopController.IsOpen ~= nil and freeTimeShopController:IsOpen() == true
				local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
				local editorGui = if pg then pg:FindFirstChild("MoonMartHudLayoutEditorGui") else nil
				local editorOpen = editorGui ~= nil and editorGui:IsA("ScreenGui") and editorGui.Enabled == true
				local wantShow = isAlive
					and not isTemporarilyHidden
					and not bookOpen
					and not freeTimeOpen
					and not editorOpen
					and not (cctvController and cctvController:IsViewingCctv())
				if hotbarContainer.Visible ~= wantShow then
					hotbarContainer.Visible = wantShow
				end
			end
			local activeId = currentSlots[currentActiveSlot]
			local holdingCrate = table.find(currentSlots, "StockCrate") ~= nil
			local usingBasket = activeId == "ShoppingBasket"
			local char = localPlayer.Character
			local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
			if not isAlive or not root or holdingCrate or usingBasket or not hasNearbyFloorPickup(root.Position) then
				restoreSuppressedShelfPrompts()
			else
				local rootPos = root.Position
				local stillNear: { [ProximityPrompt]: boolean } = {}
				for _, shelf in ipairs(CollectionService:GetTagged(Constants.Tags.ShelfRestock)) do
					for _, desc in ipairs(shelf:GetDescendants()) do
						if desc:IsA("ProximityPrompt") then
							local pPos = promptWorldPosition(desc)
							if pPos and (pPos - rootPos).Magnitude <= 11.5 then
								if desc.Enabled or suppressedShelfPrompts[desc] then
									stillNear[desc] = true
									if desc.Enabled then
										desc.Enabled = false
									end
									suppressedShelfPrompts[desc] = true
								end
							end
						end
					end
				end
				for pr in pairs(suppressedShelfPrompts) do
					if not stillNear[pr] then
						suppressedShelfPrompts[pr] = nil
						if pr and pr.Parent then
							pr.Enabled = true
						end
					end
				end
			end
		end
	end)
end

return EquipmentViewController
