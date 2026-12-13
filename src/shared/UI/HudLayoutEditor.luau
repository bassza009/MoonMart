--!strict
--[[
	Moon Mart — Custom HUD Layout Editor Overlay
	Full-screen paper/ink overlay ("MoonMartHudLayoutEditorGui", DisplayOrder = 42) allowing
	players to drag and resize editable HUD widgets on both Touch and Desktop device profiles.
	Theme rules: uses Theme tokens, SketchBorder only on padding-free containers, >= 44px hit targets,
	and a visible Modal button so first-person gameplay unlocks the cursor cleanly.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Remotes = require(Shared.Network.Remotes)
local HudLayoutStore = require(Shared.UI.HudLayoutStore)
local Theme = require(Shared.UI.Theme)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type HudLayoutDeviceProfile = Types.HudLayoutDeviceProfile
type HudSlotTransform = Types.HudSlotTransform
type CustomHudLayoutMap = Types.CustomHudLayoutMap

local HudLayoutEditor = {}

local localPlayer = Players.LocalPlayer
local HAND_BOLD = Theme.FontFace.HandBold

local editorGui: ScreenGui? = nil
local isOpen = false
local activeClosedCallback: (() -> ())? = nil
local activeConnections: { RBXScriptConnection } = {}
local activeUnsubscribes: { () -> () } = {}

local function translateOr(key: string, fallback: string, params: { [string]: string | number }?): string
	if i18n.HasKey(key) then
		return i18n.Translate(key, params)
	end
	if params then
		local out = fallback
		for k, v in pairs(params) do
			out = string.gsub(out, `\{{k}\}`, tostring(v))
		end
		return out
	end
	return fallback
end

local function cloneTransform(t: HudSlotTransform): HudSlotTransform
	return {
		XScale = t.XScale,
		YScale = t.YScale,
		Scale = t.Scale,
	}
end

local function cloneMap(map: CustomHudLayoutMap): CustomHudLayoutMap
	local copy: CustomHudLayoutMap = {
		Touch = {},
		Desktop = {},
	}
	for k, v in pairs(map.Touch) do
		copy.Touch[k] = cloneTransform(v)
	end
	for k, v in pairs(map.Desktop) do
		copy.Desktop[k] = cloneTransform(v)
	end
	return copy
end

local function cleanupSession()
	for _, conn in ipairs(activeConnections) do
		conn:Disconnect()
	end
	table.clear(activeConnections)
	for _, unsub in ipairs(activeUnsubscribes) do
		unsub()
	end
	table.clear(activeUnsubscribes)
	if editorGui then
		editorGui:Destroy()
		editorGui = nil
	end
end

function HudLayoutEditor.IsOpen(): boolean
	return isOpen
end

function HudLayoutEditor.Close()
	if not isOpen and not editorGui then
		return
	end
	isOpen = false
	cleanupSession()
	local cb = activeClosedCallback
	activeClosedCallback = nil
	if cb then
		task.spawn(cb)
	end
end

function HudLayoutEditor.Open(onClosed: (() -> ())?)
	if isOpen then
		cleanupSession()
	end

	local pg = localPlayer:WaitForChild("PlayerGui", 5) :: PlayerGui?
	if not pg then
		if onClosed then
			task.spawn(onClosed)
		end
		return
	end

	local existing = pg:FindFirstChild("MoonMartHudLayoutEditorGui")
	if existing then
		existing:Destroy()
	end

	isOpen = true
	activeClosedCallback = onClosed

	local draftMap = cloneMap(HudLayoutStore.GetAll())
	local activeProfile: HudLayoutDeviceProfile = HudLayoutStore.GetActiveDeviceProfile()
	local selectedTargetId: string? = nil

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartHudLayoutEditorGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 42
	gui.Parent = pg
	editorGui = gui

	-- Translucent Soot backdrop with subtle ruled graph paper lines
	local backdrop = Instance.new("Frame")
	backdrop.Name = "EditorBackdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Theme.Color.Soot
	backdrop.BackgroundTransparency = 0.28
	backdrop.BorderSizePixel = 0
	backdrop.Active = true
	backdrop.ZIndex = 1
	backdrop.Parent = gui

	-- Invisible Modal button unlocks the mouse during first-person shifts
	local modalUnlock = Instance.new("TextButton")
	modalUnlock.Name = "EditorCursorModal"
	modalUnlock.Size = UDim2.fromOffset(1, 1)
	modalUnlock.BackgroundTransparency = 1
	modalUnlock.Text = ""
	modalUnlock.AutoButtonColor = false
	modalUnlock.Active = false
	modalUnlock.Modal = true
	modalUnlock.ZIndex = 1
	modalUnlock.Parent = backdrop

	for step = 1, 9 do
		local frac = step * 0.1
		local isCenter = step == 5

		local vLine = Instance.new("Frame")
		vLine.Name = `GridV_{step}`
		vLine.AnchorPoint = Vector2.new(0.5, 0)
		vLine.Position = UDim2.fromScale(frac, 0)
		vLine.Size = UDim2.new(0, 1, 1, 0)
		vLine.BackgroundColor3 = if isCenter then Theme.Color.SignAmber else Theme.Color.TubeLight
		vLine.BackgroundTransparency = if isCenter then 0.78 else 0.90
		vLine.BorderSizePixel = 0
		vLine.ZIndex = 2
		vLine.Parent = backdrop

		local hLine = Instance.new("Frame")
		hLine.Name = `GridH_{step}`
		hLine.AnchorPoint = Vector2.new(0, 0.5)
		hLine.Position = UDim2.fromScale(0, frac)
		hLine.Size = UDim2.new(1, 0, 0, 1)
		hLine.BackgroundColor3 = if isCenter then Theme.Color.SignAmber else Theme.Color.TubeLight
		hLine.BackgroundTransparency = if isCenter then 0.78 else 0.90
		hLine.BorderSizePixel = 0
		hLine.ZIndex = 2
		hLine.Parent = backdrop
	end

	-- Interactive draggable stage
	local stage = Instance.new("Frame")
	stage.Name = "LayoutStage"
	stage.Size = UDim2.fromScale(1, 1)
	stage.BackgroundTransparency = 1
	stage.BorderSizePixel = 0
	stage.ZIndex = 10
	stage.Parent = gui

	-- Top DutyPaper header card (no UIPadding on SketchBorder container!)
	local HEADER_W = 560
	local HEADER_H = 62
	local headerCard = Instance.new("Frame")
	headerCard.Name = "HeaderCard"
	headerCard.AnchorPoint = Vector2.new(0.5, 0)
	headerCard.Position = UDim2.new(0.5, 0, 0, 8)
	headerCard.Size = UDim2.fromOffset(HEADER_W, HEADER_H)
	headerCard.BackgroundColor3 = Theme.Color.DutyPaper
	headerCard.BackgroundTransparency = Theme.Alpha.Paper
	headerCard.BorderSizePixel = 0
	headerCard.ZIndex = 24
	headerCard.Parent = gui
	Theme.Corner(headerCard, 2)
	Theme.SketchBorder(headerCard, Theme.Color.Ballpoint, 0.2, 26, 0)

	local headerScale = Instance.new("UIScale")
	headerScale.Name = "ResponsiveScale"
	headerScale.Parent = headerCard

	local headerTape = Instance.new("Frame")
	headerTape.Name = "HeaderTape"
	headerTape.AnchorPoint = Vector2.new(0.5, 0.5)
	headerTape.Position = UDim2.fromOffset(30, 1)
	headerTape.Size = UDim2.fromOffset(44, 12)
	headerTape.Rotation = -8
	headerTape.BackgroundColor3 = Theme.Color.Tape
	headerTape.BackgroundTransparency = Theme.Alpha.Tape
	headerTape.BorderSizePixel = 0
	headerTape.ZIndex = 27
	headerTape.Parent = headerCard

	local headerTitle = Instance.new("TextLabel")
	headerTitle.Name = "HeaderTitle"
	headerTitle.Position = UDim2.fromOffset(16, 6)
	headerTitle.Size = UDim2.new(1, -210, 0, 26)
	headerTitle.BackgroundTransparency = 1
	headerTitle.FontFace = HAND_BOLD
	headerTitle.TextSize = Theme.TextSize.Lead
	headerTitle.TextXAlignment = Enum.TextXAlignment.Left
	headerTitle.TextTruncate = Enum.TextTruncate.AtEnd
	headerTitle.TextColor3 = Theme.Color.Ballpoint
	headerTitle.ZIndex = 25
	headerTitle.Parent = headerCard

	local headerHint = Instance.new("TextLabel")
	headerHint.Name = "HeaderHint"
	headerHint.Position = UDim2.fromOffset(16, 33)
	headerHint.Size = UDim2.new(1, -210, 0, 22)
	headerHint.BackgroundTransparency = 1
	headerHint.Font = Theme.Font.Hand
	headerHint.TextSize = Theme.TextSize.Body
	headerHint.TextXAlignment = Enum.TextXAlignment.Left
	headerHint.TextTruncate = Enum.TextTruncate.AtEnd
	headerHint.TextColor3 = Theme.Color.PaperInkMuted
	headerHint.ZIndex = 25
	headerHint.Parent = headerCard

	local modeSwitchBtn = Instance.new("TextButton")
	modeSwitchBtn.Name = "DeviceModeSwitchBtn"
	modeSwitchBtn.AnchorPoint = Vector2.new(1, 0.5)
	modeSwitchBtn.Position = UDim2.new(1, -14, 0.5, 0)
	modeSwitchBtn.Size = UDim2.fromOffset(176, Theme.MinTouchTarget)
	modeSwitchBtn.FontFace = HAND_BOLD
	modeSwitchBtn.TextSize = Theme.TextSize.Body
	modeSwitchBtn.TextXAlignment = Enum.TextXAlignment.Right
	modeSwitchBtn.TextTruncate = Enum.TextTruncate.AtEnd
	modeSwitchBtn.ZIndex = 25
	modeSwitchBtn.Parent = headerCard
	Theme.TextLink(modeSwitchBtn, Theme.Color.DriedBlood)

	-- Bottom DutyPaper control bar (no UIPadding on bar container itself!)
	local BAR_W = 620
	local BAR_H = 58
	local bottomBar = Instance.new("Frame")
	bottomBar.Name = "BottomControlBar"
	bottomBar.AnchorPoint = Vector2.new(0.5, 1)
	bottomBar.Position = UDim2.new(0.5, 0, 1, -10)
	bottomBar.Size = UDim2.fromOffset(BAR_W, BAR_H)
	bottomBar.BackgroundColor3 = Theme.Color.DutyPaper
	bottomBar.BackgroundTransparency = Theme.Alpha.Paper
	bottomBar.BorderSizePixel = 0
	bottomBar.ZIndex = 24
	bottomBar.Parent = gui
	Theme.Corner(bottomBar, 3)
	Theme.SketchBorder(bottomBar, Theme.Color.Ballpoint, 0.16, 27, 0)

	local barScale = Instance.new("UIScale")
	barScale.Name = "ResponsiveScale"
	barScale.Parent = bottomBar

	local barContent = Instance.new("Frame")
	barContent.Name = "BarContent"
	barContent.Size = UDim2.fromScale(1, 1)
	barContent.BackgroundTransparency = 1
	barContent.BorderSizePixel = 0
	barContent.ZIndex = 25
	barContent.Parent = bottomBar

	local barPad = Instance.new("UIPadding")
	barPad.PaddingLeft = UDim.new(0, 12)
	barPad.PaddingRight = UDim.new(0, 12)
	barPad.Parent = barContent

	local barLayout = Instance.new("UIListLayout")
	barLayout.FillDirection = Enum.FillDirection.Horizontal
	barLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	barLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	barLayout.SortOrder = Enum.SortOrder.LayoutOrder
	barLayout.Padding = UDim.new(0, 8)
	barLayout.Parent = barContent

	local selectedLabel = Instance.new("TextLabel")
	selectedLabel.Name = "SelectedTargetLabel"
	selectedLabel.LayoutOrder = 1
	selectedLabel.Size = UDim2.fromOffset(116, Theme.MinTouchTarget)
	selectedLabel.BackgroundTransparency = 1
	selectedLabel.FontFace = HAND_BOLD
	selectedLabel.TextSize = Theme.TextSize.Body
	selectedLabel.TextXAlignment = Enum.TextXAlignment.Left
	selectedLabel.TextTruncate = Enum.TextTruncate.AtEnd
	selectedLabel.TextColor3 = Theme.Color.Ballpoint
	selectedLabel.ZIndex = 26
	selectedLabel.Parent = barContent

	local function makeBarButton(name: string, order: number, w: number, text: string, accent: Color3?, isLink: boolean?): TextButton
		local btn = Instance.new("TextButton")
		btn.Name = name
		btn.LayoutOrder = order
		btn.Size = UDim2.fromOffset(w, Theme.MinTouchTarget)
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = false
		btn.FontFace = HAND_BOLD
		btn.TextSize = Theme.TextSize.Body
		btn.TextTruncate = Enum.TextTruncate.AtEnd
		btn.ZIndex = 26
		btn.Text = text
		btn.Parent = barContent
		if isLink then
			Theme.TextLink(btn, accent or Theme.Color.Ballpoint)
		else
			btn.BackgroundColor3 = Theme.Color.StripPaper
			btn.BackgroundTransparency = 0
			btn.TextColor3 = accent or Theme.Color.Ballpoint
			Theme.Corner(btn, 4)
			Theme.Stroke(btn, accent or Theme.Color.Ballpoint, 1.3, 0.35)
		end
		return btn
	end

	local scaleMinusBtn = makeBarButton("ScaleMinusBtn", 2, Theme.MinTouchTarget, "-", Theme.Color.Ballpoint, false)
	scaleMinusBtn.TextSize = Theme.TextSize.Heading

	local scaleValueBox = Instance.new("Frame")
	scaleValueBox.Name = "ScaleReadoutBox"
	scaleValueBox.LayoutOrder = 3
	scaleValueBox.Size = UDim2.fromOffset(96, Theme.MinTouchTarget)
	scaleValueBox.BackgroundColor3 = Theme.Color.ThermalPaper
	scaleValueBox.BorderSizePixel = 0
	scaleValueBox.ZIndex = 26
	scaleValueBox.Parent = barContent
	Theme.Corner(scaleValueBox, 3)
	Theme.Stroke(scaleValueBox, Theme.Color.Ballpoint, 1, 0.65)

	local scaleValueLbl = Instance.new("TextLabel")
	scaleValueLbl.Name = "ScaleReadoutLabel"
	scaleValueLbl.Size = UDim2.fromScale(1, 1)
	scaleValueLbl.BackgroundTransparency = 1
	scaleValueLbl.Font = Theme.Font.Machine
	scaleValueLbl.TextSize = Theme.TextSize.Body
	scaleValueLbl.TextColor3 = Theme.Color.Ballpoint
	scaleValueLbl.ZIndex = 27
	scaleValueLbl.Parent = scaleValueBox

	local scalePlusBtn = makeBarButton("ScalePlusBtn", 4, Theme.MinTouchTarget, "+", Theme.Color.Ballpoint, false)
	scalePlusBtn.TextSize = Theme.TextSize.Heading

	local resetBtn = makeBarButton("ResetLayoutBtn", 5, 76, translateOr("layout.reset", "Reset"), Theme.Color.Ballpoint, true)
	local cancelBtn = makeBarButton("CancelLayoutBtn", 6, 76, translateOr("layout.cancel", "Cancel"), Theme.Color.PaperInkMuted, true)
	local saveBtn = makeBarButton("SaveLayoutBtn", 7, 92, translateOr("layout.save", "Save"), Theme.Color.DriedBlood, false)

	local function refreshResponsiveBars()
		local abs = gui.AbsoluteSize
		local vpW = if abs.X > 0 then abs.X else 1280
		headerScale.Scale = math.clamp((vpW - 16) / HEADER_W, 0.56, 1)
		barScale.Scale = math.clamp((vpW - 16) / BAR_W, 0.56, 1)
	end

	type TileEntry = {
		Meta: HudLayoutStore.HudTargetMeta,
		Tile: Frame,
		Border: ImageLabel,
		PinDot: Frame,
		TileScale: UIScale,
		Label: TextLabel,
	}
	local tiles: { [string]: TileEntry } = {}

	local function isTargetVisibleInProfile(meta: HudLayoutStore.HudTargetMeta, profile: HudLayoutDeviceProfile): boolean
		return profile == "Touch" or meta.Category == "Shared"
	end

	local function getEffectiveTransform(targetId: string): HudSlotTransform
		local meta = HudLayoutStore.GetTargetMeta(targetId)
		local bucket = (draftMap :: any)[activeProfile] :: { [string]: HudSlotTransform }
		local saved = bucket[targetId]
		if saved then
			return saved
		end
		return {
			XScale = if meta then meta.DefaultX else 0.5,
			YScale = if meta then meta.DefaultY else 0.5,
			Scale = 1.0,
		}
	end

	local function ensureDefaultSelected()
		if selectedTargetId then
			local meta = HudLayoutStore.GetTargetMeta(selectedTargetId)
			if meta and isTargetVisibleInProfile(meta, activeProfile) then
				return
			end
		end
		selectedTargetId = nil
		for _, meta in ipairs(HudLayoutStore.TARGETS) do
			if isTargetVisibleInProfile(meta, activeProfile) then
				selectedTargetId = meta.Id
				break
			end
		end
	end

	local function refreshUiState()
		ensureDefaultSelected()

		local modeName = if activeProfile == "Touch"
			then translateOr("layout.mode_touch", "Mobile / Touch")
			else translateOr("layout.mode_desktop", "PC / Desktop")
		headerTitle.Text = translateOr("layout.title", "Customize HUD Layout ({mode})", { mode = modeName })
		headerHint.Text = translateOr("layout.hint", "Drag buttons on screen or adjust size below")

		local otherModeName = if activeProfile == "Touch"
			then translateOr("layout.mode_desktop", "PC / Desktop")
			else translateOr("layout.mode_touch", "Mobile / Touch")
		modeSwitchBtn.Text = otherModeName

		resetBtn.Text = translateOr("layout.reset", "Reset")
		cancelBtn.Text = translateOr("layout.cancel", "Cancel")
		saveBtn.Text = translateOr("layout.save", "Save")

		local bucket = (draftMap :: any)[activeProfile] :: { [string]: HudSlotTransform }
		for id, entry in pairs(tiles) do
			local show = isTargetVisibleInProfile(entry.Meta, activeProfile)
			entry.Tile.Visible = show
			if show then
				local tr = getEffectiveTransform(id)
				local isSel = (id == selectedTargetId)
				local isModified = bucket[id] ~= nil
				entry.Tile.Position = UDim2.fromScale(tr.XScale, tr.YScale)
				entry.Tile.BackgroundColor3 = if isSel then Theme.Color.Cream else Theme.Color.StripPaper
				entry.Tile.ZIndex = if isSel then 18 else 12
				entry.TileScale.Scale = tr.Scale
				entry.Border.ImageColor3 = if isSel then Theme.Color.DriedBlood else Theme.Color.Ballpoint
				entry.Border.ImageTransparency = if isSel then 0.06 else 0.28
				entry.Border.ZIndex = entry.Tile.ZIndex + 2
				entry.Label.ZIndex = entry.Tile.ZIndex + 1
				entry.Label.Text = translateOr(entry.Meta.LabelKey, entry.Meta.FallbackLabel)
				entry.Label.TextColor3 = if isSel then Theme.Color.DriedBlood else Theme.Color.Ballpoint
				entry.PinDot.Visible = isModified
				entry.PinDot.ZIndex = entry.Tile.ZIndex + 3
			end
		end

		if selectedTargetId then
			local meta = HudLayoutStore.GetTargetMeta(selectedTargetId)
			local tr = getEffectiveTransform(selectedTargetId)
			selectedLabel.Text = if meta then translateOr(meta.LabelKey, meta.FallbackLabel) else selectedTargetId
			local pct = math.round(tr.Scale * 100)
			scaleValueLbl.Text = translateOr("layout.scale_label", "Size: {pct}%", { pct = pct })
			scaleMinusBtn.TextColor3 = if tr.Scale <= HudLayoutStore.BOUNDS.ScaleMin + 1e-3
				then Theme.Color.PaperInkMuted
				else Theme.Color.Ballpoint
			scalePlusBtn.TextColor3 = if tr.Scale >= HudLayoutStore.BOUNDS.ScaleMax - 1e-3
				then Theme.Color.PaperInkMuted
				else Theme.Color.Ballpoint
		else
			selectedLabel.Text = ""
			scaleValueLbl.Text = ""
		end
	end

	-- Active drag tracking
	local activeDrag: {
		TargetId: string,
		Input: InputObject,
		StartMouse: Vector2,
		StartX: number,
		StartY: number,
		Scale: number,
	}? = nil

	for idx, meta in ipairs(HudLayoutStore.TARGETS) do
		local tileW = math.max(Theme.MinTouchTarget, meta.PreviewSize.X)
		local tileH = math.max(Theme.MinTouchTarget, meta.PreviewSize.Y)

		-- Outer draggable tile holds SketchBorder (zero UIPadding on this container!)
		local tile = Instance.new("Frame")
		tile.Name = `PreviewTile_{meta.Id}`
		tile.AnchorPoint = Vector2.new(0.5, 0.5)
		tile.Position = UDim2.fromScale(meta.DefaultX, meta.DefaultY)
		tile.Size = UDim2.fromOffset(tileW, tileH)
		tile.BackgroundColor3 = Theme.Color.StripPaper
		tile.BackgroundTransparency = 0
		tile.BorderSizePixel = 0
		tile.Active = true
		tile.ZIndex = 12
		tile.Parent = stage
		Theme.Corner(tile, if meta.RoundShape then 14 else 3)
		local border = Theme.SketchBorder(tile, Theme.Color.Ballpoint, 0.28, 14, 0)

		if not meta.RoundShape then
			local tape = Instance.new("Frame")
			tape.Name = "StripTape"
			tape.AnchorPoint = Vector2.new(0.5, 0.5)
			tape.Position = UDim2.fromOffset(18, 1)
			tape.Size = UDim2.fromOffset(28, 9)
			tape.Rotation = if (idx % 2 == 0) then 8 else -10
			tape.BackgroundColor3 = Theme.Color.Tape
			tape.BackgroundTransparency = Theme.Alpha.Tape
			tape.BorderSizePixel = 0
			tape.ZIndex = 15
			tape.Parent = tile
		end

		local tileScale = Instance.new("UIScale")
		tileScale.Name = "PreviewScale"
		tileScale.Scale = 1
		tileScale.Parent = tile

		local pinDot = Instance.new("Frame")
		pinDot.Name = "ModifiedPinDot"
		pinDot.AnchorPoint = Vector2.new(0.5, 0.5)
		pinDot.Position = UDim2.new(1, -6, 0, 6)
		pinDot.Size = UDim2.fromOffset(8, 8)
		pinDot.BackgroundColor3 = Theme.Color.SignAmber
		pinDot.BorderSizePixel = 0
		pinDot.Visible = false
		pinDot.ZIndex = 15
		pinDot.Parent = tile
		Theme.Round(pinDot)

		-- Inner TextLabel holds UIPadding safely (separate from SketchBorder parent)
		local label = Instance.new("TextLabel")
		label.Name = "TileLabel"
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.FontFace = HAND_BOLD
		label.TextScaled = true
		label.TextWrapped = true
		label.TextColor3 = Theme.Color.Ballpoint
		label.Text = translateOr(meta.LabelKey, meta.FallbackLabel)
		label.ZIndex = 13
		label.Parent = tile

		local textCap = Instance.new("UITextSizeConstraint")
		textCap.MinTextSize = 10
		textCap.MaxTextSize = 16
		textCap.Parent = label

		local labelPad = Instance.new("UIPadding")
		labelPad.PaddingLeft = UDim.new(0, 6)
		labelPad.PaddingRight = UDim.new(0, 6)
		labelPad.PaddingTop = UDim.new(0, 4)
		labelPad.PaddingBottom = UDim.new(0, 4)
		labelPad.Parent = label

		tiles[meta.Id] = {
			Meta = meta,
			Tile = tile,
			Border = border,
			PinDot = pinDot,
			TileScale = tileScale,
			Label = label,
		}

		table.insert(activeConnections, tile.InputBegan:Connect(function(input: InputObject)
			local t = input.UserInputType
			if t ~= Enum.UserInputType.MouseButton1 and t ~= Enum.UserInputType.Touch then
				return
			end
			selectedTargetId = meta.Id
			local cur = getEffectiveTransform(meta.Id)
			activeDrag = {
				TargetId = meta.Id,
				Input = input,
				StartMouse = Vector2.new(input.Position.X, input.Position.Y),
				StartX = cur.XScale,
				StartY = cur.YScale,
				Scale = cur.Scale,
			}
			refreshUiState()
		end))
	end

	table.insert(activeConnections, UserInputService.InputChanged:Connect(function(input: InputObject)
		if not activeDrag then
			return
		end
		local t = input.UserInputType
		if t ~= Enum.UserInputType.MouseMovement and t ~= Enum.UserInputType.Touch then
			return
		end
		if t == Enum.UserInputType.Touch and input ~= activeDrag.Input then
			return
		end
		local stageAbs = stage.AbsoluteSize
		local w = math.max(1, stageAbs.X)
		local h = math.max(1, stageAbs.Y)
		local dx = (input.Position.X - activeDrag.StartMouse.X) / w
		local dy = (input.Position.Y - activeDrag.StartMouse.Y) / h

		local nextX = math.round(math.clamp(activeDrag.StartX + dx, HudLayoutStore.BOUNDS.XMin, HudLayoutStore.BOUNDS.XMax) * 10000) / 10000
		local nextY = math.round(math.clamp(activeDrag.StartY + dy, HudLayoutStore.BOUNDS.YMin, HudLayoutStore.BOUNDS.YMax) * 10000) / 10000
		local bucket = (draftMap :: any)[activeProfile] :: { [string]: HudSlotTransform }
		bucket[activeDrag.TargetId] = {
			XScale = nextX,
			YScale = nextY,
			Scale = activeDrag.Scale,
		}
		refreshUiState()
	end))

	table.insert(activeConnections, UserInputService.InputEnded:Connect(function(input: InputObject)
		if not activeDrag then
			return
		end
		local t = input.UserInputType
		if input == activeDrag.Input or t == Enum.UserInputType.MouseButton1 then
			activeDrag = nil
		end
	end))

	local function adjustSelectedScale(delta: number)
		if not selectedTargetId then
			return
		end
		local cur = getEffectiveTransform(selectedTargetId)
		local nextScale = math.round(math.clamp(cur.Scale + delta, HudLayoutStore.BOUNDS.ScaleMin, HudLayoutStore.BOUNDS.ScaleMax) * 20) / 20
		nextScale = math.clamp(nextScale, HudLayoutStore.BOUNDS.ScaleMin, HudLayoutStore.BOUNDS.ScaleMax)
		local bucket = (draftMap :: any)[activeProfile] :: { [string]: HudSlotTransform }
		bucket[selectedTargetId] = {
			XScale = cur.XScale,
			YScale = cur.YScale,
			Scale = nextScale,
		}
		refreshUiState()
	end

	table.insert(activeConnections, scaleMinusBtn.Activated:Connect(function()
		adjustSelectedScale(-0.05)
	end))

	table.insert(activeConnections, scalePlusBtn.Activated:Connect(function()
		adjustSelectedScale(0.05)
	end))

	table.insert(activeConnections, modeSwitchBtn.Activated:Connect(function()
		activeDrag = nil
		activeProfile = if activeProfile == "Touch" then "Desktop" else "Touch"
		refreshUiState()
	end))

	table.insert(activeConnections, resetBtn.Activated:Connect(function()
		activeDrag = nil
		(draftMap :: any)[activeProfile] = {}
		refreshUiState()
	end))

	table.insert(activeConnections, cancelBtn.Activated:Connect(function()
		HudLayoutEditor.Close()
	end))

	table.insert(activeConnections, saveBtn.Activated:Connect(function()
		HudLayoutStore.SetMap(draftMap, function(savedMap: CustomHudLayoutMap)
			local mod = Shared.UI:FindFirstChild("SettingsPanel")
			if mod and mod:IsA("ModuleScript") then
				local ok, panel = pcall(require, mod :: any)
				if ok and type(panel) == "table" and type((panel :: any).Update) == "function" then
					(panel :: any).Update({ CustomHudLayout = savedMap })
				end
			end
		end)
		HudLayoutEditor.Close()
	end))

	table.insert(activeConnections, gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshResponsiveBars))
	table.insert(activeUnsubscribes, i18n.OnLocaleChanged(refreshUiState))

	-- Auto-close cleanly if the shift transitions into loading / cutscene
	task.spawn(function()
		local ok, ev = pcall(function()
			return Remotes.GetEvent("Shift", "ShiftStateChanged")
		end)
		if ok and ev and isOpen and editorGui == gui then
			table.insert(activeConnections, ev.OnClientEvent:Connect(function(st: { [string]: any })
				if type(st) == "table" and (st.Phase == "WaitingForPlayers" or st.Phase == "ShiftEnded") then
					HudLayoutEditor.Close()
				end
			end))
		end
	end)

	refreshResponsiveBars()
	refreshUiState()
end

return HudLayoutEditor
