--!strict
--[[
	Moon Mart — Unified PC + Mobile Input Controller
	Consumes InputActions.luau to bind PC KeyCodes (including ToggleGlasses [V],
	Flashlight [F], DropItem [G], Rulebook [R/Tab]) and builds clean, contextual
	mobile touch controls (Group A minimal core + Group B held-item contextual bar).
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local InputActions = require(Shared.Input.InputActions)
local Remotes = require(Shared.Network.Remotes)
local HudLayoutStore = require(Shared.UI.HudLayoutStore)
local SettingsPanel = require(Shared.UI.SettingsPanel)
local Theme = require(Shared.UI.Theme)
local TouchTap = require(Shared.UI.TouchTap) -- docs/24 H
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type ControlHoldMode = Types.ControlHoldMode
type InputActionId = Types.InputActionId
type ServiceRegistry = Types.ServiceRegistry

local HIDING_ATTR = "HidingInSpot" -- Player attribute StoreDutyService sets while the player is in a hide spot

local InputController = {
	Name = "InputController",
}

local localPlayer = Players.LocalPlayer
local cameraController: any = nil
local cctvController: any = nil
local rulebookController: any = nil
local todoPaperController: any = nil
local interactableController: any = nil
local atmosphereController: any = nil
local titleMenuController: any = nil
local cutsceneController: any = nil
local freeTimeShopController: any = nil

local keyLookup: { [Enum.KeyCode]: InputActionId } = {}
local lastScrollClock = 0
local rulesUnlocked = false
local isCrouchingVisual = false
local isSprintingVisual = false
local heldSprintKeys: { [Enum.KeyCode]: boolean } = {}
local heldCrouchKeys: { [Enum.KeyCode]: boolean } = {}
local touchHudRefreshCallback: (() -> ())? = nil

local initSettings = SettingsPanel.GetState()
local sprintMode: ControlHoldMode = if initSettings.SprintMode == "Toggle" then "Toggle" else "Hold"
local crouchMode: ControlHoldMode = if initSettings.CrouchMode == "Hold" then "Hold" else "Toggle"

local function getViewportSize(gui: ScreenGui?): Vector2
	if gui then
		local abs = gui.AbsoluteSize
		if abs.X > 0 and abs.Y > 0 then
			return abs
		end
	end
	local cam = workspace.CurrentCamera
	return if cam then cam.ViewportSize else Vector2.new(1280, 720)
end

local function getActiveHeldItem(): string
	local held = localPlayer:GetAttribute("ActiveHeldItem")
	if type(held) == "string" and held ~= "" then
		return held
	end
	local equip = localPlayer:GetAttribute("ActiveEquipment")
	if type(equip) == "string" then
		return equip
	end
	return ""
end

local function getBasketItemCount(): number
	local raw = localPlayer:GetAttribute(Constants.Attributes.BasketItemsJson)
	if type(raw) ~= "string" or raw == "" or raw == "[]" then
		return 0
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	if ok and type(decoded) == "table" then
		return #decoded
	end
	return 0
end

local function isRulebookUnlocked(): boolean
	if rulesUnlocked then
		return true
	end
	if rulebookController and rulebookController.IsUnlocked and rulebookController:IsUnlocked() == true then
		return true
	end
	return localPlayer:GetAttribute("RulebookUnlocked") == true
end

local function isCounterCheckoutOpen(pg: PlayerGui?): boolean
	if not pg then
		return false
	end
	local checkoutGui = pg:FindFirstChild("CounterCheckoutGui")
	return checkoutGui ~= nil and checkoutGui:IsA("ScreenGui") and checkoutGui.Enabled == true
end

local function isHudEditorOpen(pg: PlayerGui?): boolean
	if not pg then
		return false
	end
	local editorGui = pg:FindFirstChild("MoonMartHudLayoutEditorGui")
	return editorGui ~= nil and editorGui:IsA("ScreenGui") and editorGui.Enabled == true
end

local function isFreeTimeShopOpen(pg: PlayerGui?): boolean
	if freeTimeShopController and freeTimeShopController.IsOpen and freeTimeShopController:IsOpen() == true then
		return true
	end
	if not pg then
		return false
	end
	local shopGui = pg:FindFirstChild("MoonMartFreeTimeShopGui")
	return shopGui ~= nil and shopGui:IsA("ScreenGui") and shopGui.Enabled == true
end

local function isCrouchingActive(): boolean
	if cameraController and cameraController.IsCrouching then
		return cameraController:IsCrouching() == true
	end
	return isCrouchingVisual
end

local function isSprintingActive(): boolean
	if cameraController and cameraController.IsSprinting then
		return cameraController:IsSprinting() == true
	end
	return isSprintingVisual
end

local function requestTouchHudRefresh()
	if touchHudRefreshCallback then
		touchHudRefreshCallback()
	end
end

local function setSprintingState(active: boolean)
	local nextActive = active == true
	if cameraController and cameraController.SetSprinting then
		cameraController:SetSprinting(nextActive)
	end
	isSprintingVisual = if cameraController and cameraController.IsSprinting
		then cameraController:IsSprinting() == true
		else nextActive
	requestTouchHudRefresh()
end

local function setCrouchingState(active: boolean)
	local nextActive = active == true
	isCrouchingVisual = nextActive
	if cameraController and cameraController.SetCrouching then
		cameraController:SetCrouching(nextActive)
	elseif cameraController and cameraController.ToggleCrouch then
		local cur = if cameraController.IsCrouching then cameraController:IsCrouching() == true else false
		if cur ~= nextActive then
			cameraController:ToggleCrouch()
		end
	end
	requestTouchHudRefresh()
end

function InputController:Init(registry: ServiceRegistry)
	cameraController = registry.CameraAndMovementController
	cctvController = registry.CctvSpectatorController
	rulebookController = registry.RulebookUIController
	todoPaperController = registry.TodoPaperUIController
	interactableController = registry.InteractableUIController
	atmosphereController = registry.AtmosphereAudioController
	titleMenuController = registry.TitleMenuController
	cutsceneController = registry.CutsceneController
	freeTimeShopController = registry.FreeTimeShopController

	for actionId, binding in pairs(InputActions) do
		for _, keyCode in ipairs(binding.KeyCodes) do
			keyLookup[keyCode] = actionId :: InputActionId
		end
	end
end

function InputController:Start()
	SettingsPanel.OnChanged(function(s: SettingsPanel.SettingsState)
		local nextSprintMode: ControlHoldMode = if s.SprintMode == "Toggle" then "Toggle" else "Hold"
		local nextCrouchMode: ControlHoldMode = if s.CrouchMode == "Hold" then "Hold" else "Toggle"
		if nextSprintMode ~= sprintMode then
			sprintMode = nextSprintMode
			table.clear(heldSprintKeys)
			if sprintMode == "Hold" then
				setSprintingState(false)
			end
		end
		if nextCrouchMode ~= crouchMode then
			crouchMode = nextCrouchMode
			table.clear(heldCrouchKeys)
			if crouchMode == "Hold" then
				setCrouchingState(false)
			end
		end
	end)

	Remotes.GetEvent("Shift", "DocUnlockSync").OnClientEvent:Connect(function(data: { [string]: any })
		if type(data) ~= "table" then
			return
		end
		rulesUnlocked = data.RulesUnlocked == true
		requestTouchHudRefresh()
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		if type(state) == "table" and (state.Phase == "TitleMenu" or state.Phase == "WaitingForPlayers" or state.Phase == "ShiftEnded") then
			if state.Phase == "TitleMenu" then
				rulesUnlocked = false
			end
			table.clear(heldSprintKeys)
			table.clear(heldCrouchKeys)
			setSprintingState(false)
			setCrouchingState(false)
		end
	end)

	localPlayer.CharacterAdded:Connect(function()
		table.clear(heldSprintKeys)
		table.clear(heldCrouchKeys)
		isCrouchingVisual = false
		isSprintingVisual = false
		requestTouchHudRefresh()
	end)

	UserInputService.WindowFocusReleased:Connect(function()
		if next(heldSprintKeys) ~= nil then
			table.clear(heldSprintKeys)
			if sprintMode == "Hold" then
				setSprintingState(false)
			end
		end
		if next(heldCrouchKeys) ~= nil then
			table.clear(heldCrouchKeys)
			if crouchMode == "Hold" then
				setCrouchingState(false)
			end
		end
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
		local actionId = keyLookup[input.KeyCode]
		if actionId == "FreeMouse" then
			if not isFreeTimeShopOpen(pg) and not UserInputService:GetFocusedTextBox() then
				self:HandleActionBegan(actionId)
			end
			return
		end
		if gameProcessed then
			return
		end
		if isHudEditorOpen(pg) or isFreeTimeShopOpen(pg) then
			return
		end
		-- Key [3] selects the 3rd hand equipment slot when unlocked (Pocket consumables use [4] & [5])
		if input.KeyCode == Enum.KeyCode.Three then
			local maxSlots = tonumber(localPlayer:GetAttribute("MaxEquipSlots"))
				or (if localPlayer:GetAttribute("HasExtraSlot") == true or localPlayer:GetAttribute("HasPocketSlotPass") == true then 3 else Constants.MaxEquipmentSlots)
			if maxSlots >= 3 then
				if (titleMenuController and titleMenuController:IsMenuActive())
					or (cutsceneController and cutsceneController:IsOverlayOpen())
					or (cameraController and cameraController:IsInDialogue())
					or (cctvController and cctvController:IsViewingCctv())
				then
					return
				end
				task.spawn(function()
					Remotes.GetFunction("Shift", "InventoryAction"):InvokeServer("SelectSlot", 3)
				end)
			end
			return
		end
		if actionId then
			if actionId == "Sprint" then
				heldSprintKeys[input.KeyCode] = true
			elseif actionId == "Crouch" then
				heldCrouchKeys[input.KeyCode] = true
			end
			self:HandleActionBegan(actionId)
		end
	end)

	UserInputService.InputEnded:Connect(function(input: InputObject)
		local actionId = keyLookup[input.KeyCode]
		if actionId == "Sprint" then
			if heldSprintKeys[input.KeyCode] then
				heldSprintKeys[input.KeyCode] = nil
				if next(heldSprintKeys) == nil then
					self:HandleActionEnded("Sprint")
				end
			end
		elseif actionId == "Crouch" then
			if heldCrouchKeys[input.KeyCode] then
				heldCrouchKeys[input.KeyCode] = nil
				if next(heldCrouchKeys) == nil then
					self:HandleActionEnded("Crouch")
				end
			end
		elseif actionId then
			self:HandleActionEnded(actionId)
		end
	end)

	UserInputService.InputChanged:Connect(function(input: InputObject, gameProcessed: boolean)
		if gameProcessed or input.UserInputType ~= Enum.UserInputType.MouseWheel then
			return
		end
		local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
		if isHudEditorOpen(pg) or isFreeTimeShopOpen(pg) then
			return
		end
		if cameraController and cameraController:IsInDialogue() then
			return
		end
		if titleMenuController and titleMenuController:IsMenuActive() then
			return
		end
		if cutsceneController and cutsceneController:IsOverlayOpen() then
			return
		end
		if cctvController and cctvController:IsViewingCctv() then
			return
		end
		local now = os.clock()
		if (now - lastScrollClock) < 0.08 then
			return
		end
		lastScrollClock = now
		local delta = if input.Position.Z >= 0 then 1 else -1
		task.spawn(function()
			Remotes.GetFunction("Shift", "InventoryAction"):InvokeServer("CycleSlot", delta)
		end)
	end)

	if UserInputService.TouchEnabled then
		task.spawn(function()
			self:BuildMobileTouchHud()
		end)
	end
	task.spawn(function()
		self:BuildHideExitButton()
	end)
end

-- On-screen exit while hidden ("ออก"; touch players' way out, a hint with [E] on keyboard)
function InputController:BuildHideExitButton()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartHideExitHud"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5
	gui.Enabled = false
	gui.Parent = pg

	local btn = Instance.new("TextButton")
	btn.Name = "HideExitButton"
	btn.AnchorPoint = Vector2.new(0.5, 1)
	btn.Position = UDim2.new(0.5, 0, 1, -142)
	btn.Size = UDim2.fromOffset(136, 54)
	btn.BackgroundColor3 = Theme.Color.DutyPaper
	btn.BackgroundTransparency = Theme.Alpha.Paper
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.Font = Theme.Font.Printed
	btn.TextSize = Theme.TextSize.Label
	btn.TextColor3 = Theme.Color.Ballpoint
	btn.Parent = gui
	Theme.Corner(btn, 3)
	Theme.Stroke(btn, Theme.Color.Ballpoint, 1.2, 0.28)
	Theme.SketchBorder(btn, Theme.Color.Ballpoint, 0.24, 2, 0)
	btn.MouseEnter:Connect(function()
		btn.BackgroundColor3 = Theme.Color.PaperShade
	end)
	btn.MouseLeave:Connect(function()
		btn.BackgroundColor3 = Theme.Color.DutyPaper
	end)

	local function layoutHideExit()
		if not gui.Parent then
			return
		end
		local vp = getViewportSize(gui)
		local isCompact = vp.Y <= 420 or vp.X <= 760
		local defaultAnchor = Vector2.new(0.5, 1)
		local defaultPos = if isCompact then UDim2.new(0.5, 0, 1, -104) else UDim2.new(0.5, 0, 1, -142)
		local defaultSize = if isCompact then UDim2.fromOffset(126, 48) else UDim2.fromOffset(136, 54)
		HudLayoutStore.ApplyGuiTransform(btn, "HideExitButton", defaultAnchor, defaultPos, defaultSize)
	end

	local function relabel()
		local label = i18n.Translate("hide.exit")
		btn.Text = if UserInputService.KeyboardEnabled and not UserInputService.TouchEnabled then `{label} [E]` else label
	end
	local function refresh()
		gui.Enabled = localPlayer:GetAttribute(HIDING_ATTR) == true and not isHudEditorOpen(pg)
		layoutHideExit()
		relabel()
	end
	TouchTap.Bind(btn, function()
		if localPlayer:GetAttribute(HIDING_ATTR) == true then
			Remotes.GetEvent("Shift", "HideExit"):FireServer()
		end
	end)
	localPlayer:GetAttributeChangedSignal(HIDING_ATTR):Connect(refresh)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutHideExit)
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutHideExit)
	end
	local unsubHideLayout = HudLayoutStore.OnChanged(layoutHideExit)
	gui.Destroying:Connect(unsubHideLayout)
	i18n.OnLocaleChanged(relabel)
	refresh()
end

function InputController:HandleActionBegan(actionId: InputActionId, forceToggle: boolean?)
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if isHudEditorOpen(pg) or isFreeTimeShopOpen(pg) then
		return
	end
	if actionId == "ToggleMute" and atmosphereController and atmosphereController.ToggleMute then
		atmosphereController:ToggleMute()
		return
	end

	if titleMenuController and titleMenuController:IsMenuActive() then
		return
	end
	if cutsceneController and cutsceneController:IsOverlayOpen() then
		return
	end

	-- Hidden in a hide spot: E always leaves it, even when the spot's own prompt is blocked
	if actionId == "Interact" and localPlayer:GetAttribute(HIDING_ATTR) == true then
		Remotes.GetEvent("Shift", "HideExit"):FireServer()
		return
	end

	if cameraController and cameraController:IsInDialogue() then
		if actionId == "CctvExit" and interactableController then
			interactableController:CloseCustomerDialog(true)
		end
		return
	end

	local inCctv = cctvController ~= nil and cctvController:IsViewingCctv()

	if inCctv then
		if actionId == "CctvPrev" then
			cctvController:CycleCamera(-1)
		elseif actionId == "CctvNext" then
			cctvController:CycleCamera(1)
		elseif actionId == "CctvExit" then
			cctvController:ExitCctvIfAlive()
		elseif actionId == "QuickPing" and rulebookController then
			rulebookController:SendQuickPing("ping.ghost_counter")
		elseif actionId == "Rulebook" and rulebookController then
			rulebookController:ToggleRulebook()
		elseif actionId == "ToggleTodo" and todoPaperController then
			todoPaperController:ToggleTodoPaper()
		end
		return
	end

	if actionId == "Sprint" and cameraController then
		if forceToggle or sprintMode == "Toggle" then
			setSprintingState(not isSprintingActive())
		else
			setSprintingState(true)
		end
	elseif actionId == "Crouch" and cameraController then
		if forceToggle or crouchMode == "Toggle" then
			setCrouchingState(not isCrouchingActive())
		else
			setCrouchingState(true)
		end
	elseif actionId == "Rulebook" and rulebookController then
		rulebookController:ToggleRulebook()
	elseif actionId == "ToggleTodo" and todoPaperController then
		todoPaperController:ToggleTodoPaper()
	elseif actionId == "QuickPing" and rulebookController then
		rulebookController:ToggleQuickPingWheel()
	elseif actionId == "Flashlight" then
		task.spawn(function()
			Remotes.GetFunction("Shift", "InventoryAction"):InvokeServer("ToggleFlashlight")
		end)
	elseif actionId == "ToggleGlasses" then
		Remotes.GetEvent("Shift", "GlassesToggle"):FireServer()
	elseif actionId == "DropItem" then
		task.spawn(function()
			Remotes.GetFunction("Shift", "InventoryAction"):InvokeServer("DropHeavy")
		end)
	elseif actionId == "FreeMouse" and cameraController and cameraController.ToggleFreeMouse then
		cameraController:ToggleFreeMouse()
	elseif actionId == "Slot1" then
		task.spawn(function()
			Remotes.GetFunction("Shift", "InventoryAction"):InvokeServer("SelectSlot", 1)
		end)
	elseif actionId == "Slot2" then
		task.spawn(function()
			Remotes.GetFunction("Shift", "InventoryAction"):InvokeServer("SelectSlot", 2)
		end)
	end
end

function InputController:HandleActionEnded(actionId: InputActionId)
	if actionId == "Sprint" and cameraController then
		if sprintMode == "Hold" then
			setSprintingState(false)
		end
	elseif actionId == "Crouch" and cameraController then
		if crouchMode == "Hold" then
			setCrouchingState(false)
		end
	end
end

function InputController:BuildMobileTouchHud()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartTouchHud")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartTouchHud"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 4
	gui.Parent = pg

	-- Style helper for soft translucent warm paper circular & pill touch buttons
	local function applyButtonStyle(
		btn: TextButton,
		stroke: UIStroke,
		mode: "Idle" | "Active" | "Hot" | "Danger"
	)
		if mode == "Active" then
			btn.BackgroundColor3 = Theme.Color.Cream
			btn.BackgroundTransparency = 0.14
			btn.TextColor3 = Theme.Color.Ballpoint
			stroke.Color = Theme.Color.SignAmber
			stroke.Thickness = 2
			stroke.Transparency = 0.08
		elseif mode == "Hot" then
			btn.BackgroundColor3 = Theme.Color.Cream
			btn.BackgroundTransparency = 0.22
			btn.TextColor3 = Theme.Color.Ballpoint
			stroke.Color = Theme.Color.SignAmber
			stroke.Thickness = 1.5
			stroke.Transparency = 0.15
		elseif mode == "Danger" then
			btn.BackgroundColor3 = Theme.Color.Cream
			btn.BackgroundTransparency = 0.22
			btn.TextColor3 = Theme.Color.DriedBlood
			stroke.Color = Theme.Color.DriedBlood
			stroke.Thickness = 1.5
			stroke.Transparency = 0.2
		else
			btn.BackgroundColor3 = Theme.Color.Cream
			btn.BackgroundTransparency = 0.36
			btn.TextColor3 = Theme.Color.Ballpoint
			stroke.Color = Theme.Color.Ballpoint
			stroke.Thickness = 1
			stroke.Transparency = 0.45
		end
	end

	-- Group A: Minimal Core Controls (left of Roblox Jump button, above BottomInventoryDock)
	local coreCluster = Instance.new("Frame")
	coreCluster.Name = "CoreTouchCluster"
	coreCluster.AnchorPoint = Vector2.new(1, 1)
	coreCluster.Position = UDim2.new(1, -170, 1, -90)
	coreCluster.AutomaticSize = Enum.AutomaticSize.XY
	coreCluster.Size = UDim2.fromOffset(0, 0)
	coreCluster.BackgroundTransparency = 1
	coreCluster.BorderSizePixel = 0
	coreCluster.Parent = gui

	local coreList = Instance.new("UIListLayout")
	coreList.FillDirection = Enum.FillDirection.Vertical
	coreList.HorizontalAlignment = Enum.HorizontalAlignment.Right
	coreList.VerticalAlignment = Enum.VerticalAlignment.Bottom
	coreList.SortOrder = Enum.SortOrder.LayoutOrder
	coreList.Padding = UDim.new(0, 6)
	coreList.Parent = coreCluster

	-- Top utility row (Rulebook when unlocked, QuickPing in Multiplayer) — collapses cleanly when empty
	local utilityRow = Instance.new("Frame")
	utilityRow.Name = "UtilityRow"
	utilityRow.LayoutOrder = 1
	utilityRow.AutomaticSize = Enum.AutomaticSize.X
	utilityRow.Size = UDim2.fromOffset(0, 48)
	utilityRow.BackgroundTransparency = 1
	utilityRow.BorderSizePixel = 0
	utilityRow.Visible = false
	utilityRow.Parent = coreCluster

	local utilityList = Instance.new("UIListLayout")
	utilityList.FillDirection = Enum.FillDirection.Horizontal
	utilityList.HorizontalAlignment = Enum.HorizontalAlignment.Right
	utilityList.VerticalAlignment = Enum.VerticalAlignment.Center
	utilityList.SortOrder = Enum.SortOrder.LayoutOrder
	utilityList.Padding = UDim.new(0, 6)
	utilityList.Parent = utilityRow

	-- Bottom movement row (Crouch + Sprint) — anchored in fixed muscle-memory positions
	local movementRow = Instance.new("Frame")
	movementRow.Name = "MovementRow"
	movementRow.LayoutOrder = 2
	movementRow.AutomaticSize = Enum.AutomaticSize.X
	movementRow.Size = UDim2.fromOffset(0, 48)
	movementRow.BackgroundTransparency = 1
	movementRow.BorderSizePixel = 0
	movementRow.Parent = coreCluster

	local movementList = Instance.new("UIListLayout")
	movementList.FillDirection = Enum.FillDirection.Horizontal
	movementList.HorizontalAlignment = Enum.HorizontalAlignment.Right
	movementList.VerticalAlignment = Enum.VerticalAlignment.Center
	movementList.SortOrder = Enum.SortOrder.LayoutOrder
	movementList.Padding = UDim.new(0, 6)
	movementList.Parent = movementRow

	local function createCoreButton(parent: Frame, name: string, layoutOrder: number, hot: boolean): (TextButton, UIStroke)
		local btn = Instance.new("TextButton")
		btn.Name = `Touch_{name}`
		btn.LayoutOrder = layoutOrder
		btn.Size = UDim2.fromOffset(58, 48)
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = false
		btn.Font = Theme.Font.Printed
		btn.TextScaled = true
		btn.Parent = parent
		Theme.Round(btn)
		local stroke = Theme.Stroke(btn, Theme.Color.Ballpoint, 1, 0.45)
		applyButtonStyle(btn, stroke, if hot then "Hot" else "Idle")

		local sizeCap = Instance.new("UITextSizeConstraint")
		sizeCap.MaxTextSize = Theme.TextSize.Label
		sizeCap.MinTextSize = 9
		sizeCap.Parent = btn

		local inner = Instance.new("UIPadding")
		inner.PaddingLeft = UDim.new(0, 3)
		inner.PaddingRight = UDim.new(0, 3)
		inner.Parent = btn
		return btn, stroke
	end

	local rulebookBtn, rulebookStroke = createCoreButton(utilityRow, "Rulebook", 1, false)
	local pingBtn, pingStroke = createCoreButton(utilityRow, "QuickPing", 2, true)
	local crouchBtn, crouchStroke = createCoreButton(movementRow, "Crouch", 1, false)
	local sprintBtn, sprintStroke = createCoreButton(movementRow, "Sprint", 2, false)

	-- Group B: Contextual Held-Item Action Bar (horizontal dynamic row; hidden buttons collapse cleanly)
	local contextBar = Instance.new("Frame")
	contextBar.Name = "ContextualActionBar"
	contextBar.AnchorPoint = Vector2.new(1, 1)
	contextBar.Position = UDim2.new(1, -14, 1, -172)
	contextBar.AutomaticSize = Enum.AutomaticSize.X
	contextBar.Size = UDim2.fromOffset(0, 48)
	contextBar.BackgroundTransparency = 1
	contextBar.BorderSizePixel = 0
	contextBar.Visible = false
	contextBar.Parent = gui

	local contextList = Instance.new("UIListLayout")
	contextList.FillDirection = Enum.FillDirection.Horizontal
	contextList.HorizontalAlignment = Enum.HorizontalAlignment.Right
	contextList.VerticalAlignment = Enum.VerticalAlignment.Center
	contextList.SortOrder = Enum.SortOrder.LayoutOrder
	contextList.Padding = UDim.new(0, 6)
	contextList.Parent = contextBar

	local function createContextButton(name: string, layoutOrder: number): (TextButton, UIStroke, UISizeConstraint)
		local btn = Instance.new("TextButton")
		btn.Name = `Touch_{name}`
		btn.LayoutOrder = layoutOrder
		btn.AutomaticSize = Enum.AutomaticSize.X
		btn.Size = UDim2.fromOffset(0, 48)
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = false
		btn.Font = Theme.Font.Printed
		btn.TextSize = Theme.TextSize.Body
		btn.Visible = false
		btn.Parent = contextBar
		Theme.Round(btn)
		local stroke = Theme.Stroke(btn, Theme.Color.Ballpoint, 1, 0.45)
		applyButtonStyle(btn, stroke, "Idle")

		local sizeConstraint = Instance.new("UISizeConstraint")
		sizeConstraint.MinSize = Vector2.new(68, 48)
		sizeConstraint.MaxSize = Vector2.new(140, 56)
		sizeConstraint.Parent = btn

		local inner = Instance.new("UIPadding")
		inner.PaddingLeft = UDim.new(0, 12)
		inner.PaddingRight = UDim.new(0, 12)
		inner.Parent = btn
		return btn, stroke, sizeConstraint
	end

	local flashlightBtn, flashlightStroke, flashlightConstraint = createContextButton("Flashlight", 1)
	local glassesBtn, glassesStroke, glassesConstraint = createContextButton("Glasses", 2)
	local putBackBtn, putBackStroke, putBackConstraint = createContextButton("PutBack", 3)
	local dropBtn, dropStroke, dropConstraint = createContextButton("Drop", 4)

	-- Tap buttons with subtle press feedback (touch crouch & sprint are always tap-to-toggle)
	local function bindTapFeedback(btn: TextButton, getRestStyle: () -> ("Idle" | "Active" | "Hot" | "Danger"), stroke: UIStroke, onClick: () -> ())
		btn.MouseButton1Down:Connect(function()
			btn.BackgroundColor3 = Theme.Color.PaperShade
			btn.BackgroundTransparency = 0.14
		end)
		btn.MouseButton1Up:Connect(function()
			applyButtonStyle(btn, stroke, getRestStyle())
		end)
		btn.MouseLeave:Connect(function()
			applyButtonStyle(btn, stroke, getRestStyle())
		end)
		TouchTap.Bind(btn, onClick) -- docs/24 H: on touch, fires on lift-off and a drag cancels
	end

	bindTapFeedback(sprintBtn, function()
		return if isSprintingActive() then "Active" else "Idle"
	end, sprintStroke, function()
		self:HandleActionBegan("Sprint", true)
		applyButtonStyle(sprintBtn, sprintStroke, if isSprintingActive() then "Active" else "Idle")
	end)

	bindTapFeedback(crouchBtn, function()
		return if isCrouchingActive() then "Active" else "Idle"
	end, crouchStroke, function()
		self:HandleActionBegan("Crouch", true)
		applyButtonStyle(crouchBtn, crouchStroke, if isCrouchingActive() then "Active" else "Idle")
	end)

	bindTapFeedback(rulebookBtn, function()
		return "Idle"
	end, rulebookStroke, function()
		self:HandleActionBegan("Rulebook")
	end)

	bindTapFeedback(pingBtn, function()
		return "Hot"
	end, pingStroke, function()
		self:HandleActionBegan("QuickPing")
	end)

	bindTapFeedback(flashlightBtn, function()
		return if localPlayer:GetAttribute("FlashlightOn") == true then "Active" else "Idle"
	end, flashlightStroke, function()
		self:HandleActionBegan("Flashlight")
	end)

	bindTapFeedback(glassesBtn, function()
		return if localPlayer:GetAttribute("GlassesOn") == true then "Active" else "Idle"
	end, glassesStroke, function()
		self:HandleActionBegan("ToggleGlasses")
	end)

	bindTapFeedback(putBackBtn, function()
		return "Hot"
	end, putBackStroke, function()
		if (titleMenuController and titleMenuController:IsMenuActive())
			or (cutsceneController and cutsceneController:IsOverlayOpen())
			or (cameraController and cameraController:IsInDialogue())
			or (cctvController and cctvController:IsViewingCctv())
			or isCounterCheckoutOpen(pg)
			or isFreeTimeShopOpen(pg)
		then
			return
		end
		task.spawn(function()
			Remotes.GetFunction("Shift", "InventoryAction"):InvokeServer("PopBasketItem")
		end)
	end)

	bindTapFeedback(dropBtn, function()
		return "Danger"
	end, dropStroke, function()
		self:HandleActionBegan("DropItem")
	end)

	local touchLayoutSpecs: {
		{
			TargetId: string,
			Button: TextButton,
			DefaultParent: Frame,
			LayoutOrder: number,
			IsCore: boolean,
		}
	} = {
		{ TargetId = "Touch_Rulebook", Button = rulebookBtn, DefaultParent = utilityRow, LayoutOrder = 1, IsCore = true },
		{ TargetId = "Touch_QuickPing", Button = pingBtn, DefaultParent = utilityRow, LayoutOrder = 2, IsCore = true },
		{ TargetId = "Touch_Crouch", Button = crouchBtn, DefaultParent = movementRow, LayoutOrder = 1, IsCore = true },
		{ TargetId = "Touch_Sprint", Button = sprintBtn, DefaultParent = movementRow, LayoutOrder = 2, IsCore = true },
		{ TargetId = "Touch_Flashlight", Button = flashlightBtn, DefaultParent = contextBar, LayoutOrder = 1, IsCore = false },
		{ TargetId = "Touch_Glasses", Button = glassesBtn, DefaultParent = contextBar, LayoutOrder = 2, IsCore = false },
		{ TargetId = "Touch_PutBack", Button = putBackBtn, DefaultParent = contextBar, LayoutOrder = 3, IsCore = false },
		{ TargetId = "Touch_Drop", Button = dropBtn, DefaultParent = contextBar, LayoutOrder = 4, IsCore = false },
	}

	local function refreshTouchHud()
		if not gui.Parent then
			return
		end

		local hideAll = (titleMenuController ~= nil and titleMenuController:IsMenuActive() == true)
			or (cctvController ~= nil and cctvController:IsViewingCctv() == true)
			or (cameraController ~= nil and cameraController:IsInDialogue() == true)
			or (cutsceneController ~= nil and cutsceneController:IsOverlayOpen() == true)
			or isCounterCheckoutOpen(pg)
			or isHudEditorOpen(pg)
			or isFreeTimeShopOpen(pg)
			or (localPlayer:GetAttribute(HIDING_ATTR) == true)

		if hideAll then
			gui.Enabled = false
			coreCluster.Visible = false
			contextBar.Visible = false
			if isSprintingActive() and next(heldSprintKeys) == nil then
				setSprintingState(false)
			end
			return
		end

		gui.Enabled = true

		-- Group A visibility & labels
		local showRulebook = isRulebookUnlocked()
		local showPing = #Players:GetPlayers() > 1
		rulebookBtn.Visible = showRulebook
		pingBtn.Visible = showPing

		rulebookBtn.Text = i18n.Translate("touch.manual")
		pingBtn.Text = i18n.Translate("touch.ping")
		crouchBtn.Text = i18n.Translate("touch.crouch")
		sprintBtn.Text = i18n.Translate("touch.sprint")

		applyButtonStyle(crouchBtn, crouchStroke, if isCrouchingActive() then "Active" else "Idle")
		applyButtonStyle(sprintBtn, sprintStroke, if isSprintingActive() then "Active" else "Idle")
		applyButtonStyle(rulebookBtn, rulebookStroke, "Idle")
		applyButtonStyle(pingBtn, pingStroke, "Hot")

		-- Group B contextual visibility & labels
		local activeItem = getActiveHeldItem()
		local flashlightOn = localPlayer:GetAttribute("FlashlightOn") == true
		local glassesOn = localPlayer:GetAttribute("GlassesOn") == true
		local carryingBodyBag = localPlayer:GetAttribute("CarryingBodyBag") == true

		local showFlashlight = (activeItem == "Flashlight") or (activeItem == "Flashlight_Pro")
		local showGlasses = (activeItem == "AnomalyGlasses") or glassesOn
		local showPutBack = (activeItem == "ShoppingBasket") and (getBasketItemCount() > 0)
		local showDrop = (activeItem ~= "") or carryingBodyBag

		flashlightBtn.Visible = showFlashlight
		if showFlashlight then
			flashlightBtn.Text = i18n.Translate(if flashlightOn then "touch.light_off" else "touch.light_on")
			applyButtonStyle(flashlightBtn, flashlightStroke, if flashlightOn then "Active" else "Idle")
		end

		glassesBtn.Visible = showGlasses
		if showGlasses then
			glassesBtn.Text = i18n.Translate(if glassesOn then "touch.glasses_off" else "touch.glasses_wear")
			applyButtonStyle(glassesBtn, glassesStroke, if glassesOn then "Active" else "Idle")
		end

		putBackBtn.Visible = showPutBack
		if showPutBack then
			putBackBtn.Text = i18n.Translate("touch.put_back")
			applyButtonStyle(putBackBtn, putBackStroke, "Hot")
		end

		dropBtn.Visible = showDrop
		if showDrop then
			dropBtn.Text = i18n.Translate("touch.drop")
			applyButtonStyle(dropBtn, dropStroke, "Danger")
		end

		-- Responsive viewport sizing & safe clearance from BottomInventoryDock, Thumbstick (150px left), and Jump (165px right)
		local vp = getViewportSize(gui)
		local isCompact = vp.Y <= 420 or vp.X <= 760
		local coreSize = if isCompact then 48 else 54
		local coreBtnWidth = if isCompact then 58 else 66
		local coreGap = if isCompact then 6 else 8
		local ctxHeight = if isCompact then 48 else 50
		local ctxGap = if isCompact then 6 else 8
		local jumpClearX = if isCompact then 170 else 176
		local dockClearY = if isCompact then 90 else 106

		coreList.Padding = UDim.new(0, coreGap)
		utilityList.Padding = UDim.new(0, coreGap)
		movementList.Padding = UDim.new(0, coreGap)
		contextList.Padding = UDim.new(0, ctxGap)

		utilityRow.Size = UDim2.fromOffset(0, coreSize)
		movementRow.Size = UDim2.fromOffset(0, coreSize)
		local coreBtnSize = UDim2.fromOffset(coreBtnWidth, coreSize)

		contextBar.Size = UDim2.fromOffset(0, ctxHeight)
		local ctxBtnSize = UDim2.fromOffset(0, ctxHeight)
		local ctxMin = Vector2.new(if isCompact then 66 else 74, ctxHeight)
		local ctxMax = Vector2.new(140, ctxHeight)
		local ctxTextSize = if isCompact then Theme.TextSize.Body else Theme.TextSize.Label
		for _, pair in ipairs({
			{ Btn = flashlightBtn, Constraint = flashlightConstraint },
			{ Btn = glassesBtn, Constraint = glassesConstraint },
			{ Btn = putBackBtn, Constraint = putBackConstraint },
			{ Btn = dropBtn, Constraint = dropConstraint },
		}) do
			pair.Btn.TextSize = ctxTextSize
			pair.Constraint.MinSize = ctxMin
			pair.Constraint.MaxSize = ctxMax
		end

		-- Apply custom HUD layout transforms (detach customized buttons onto touchGui; restore reset buttons to UIListLayout rows)
		for _, spec in ipairs(touchLayoutSpecs) do
			local baseSize = if spec.IsCore then coreBtnSize else ctxBtnSize
			if HudLayoutStore.GetTargetTransform(spec.TargetId) ~= nil then
				if spec.Button.Parent ~= gui then
					spec.Button.Parent = gui
				end
				HudLayoutStore.ApplyGuiTransform(spec.Button, spec.TargetId, Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5), baseSize)
			else
				if spec.Button.Parent ~= spec.DefaultParent then
					spec.Button.Parent = spec.DefaultParent
				end
				spec.Button.LayoutOrder = spec.LayoutOrder
				HudLayoutStore.ApplyGuiTransform(spec.Button, spec.TargetId, Vector2.zero, UDim2.new(), baseSize)
			end
		end

		utilityRow.Visible = (showRulebook and rulebookBtn.Parent == utilityRow) or (showPing and pingBtn.Parent == utilityRow)
		movementRow.Visible = (crouchBtn.Parent == movementRow) or (sprintBtn.Parent == movementRow)
		coreCluster.Visible = utilityRow.Visible or movementRow.Visible
		contextBar.Visible = (showFlashlight and flashlightBtn.Parent == contextBar)
			or (showGlasses and glassesBtn.Parent == contextBar)
			or (showPutBack and putBackBtn.Parent == contextBar)
			or (showDrop and dropBtn.Parent == contextBar)

		coreCluster.Position = UDim2.new(1, -jumpClearX, 1, -dockClearY)
		local groupAHeight = 0
		if utilityRow.Visible then
			groupAHeight += coreSize
		end
		if movementRow.Visible then
			if groupAHeight > 0 then
				groupAHeight += coreGap
			end
			groupAHeight += coreSize
		end
		local ctxBottomOffset = if groupAHeight > 0 then math.max(172, dockClearY + groupAHeight + 8) else dockClearY
		contextBar.Position = UDim2.new(1, -14, 1, -ctxBottomOffset)
	end

	touchHudRefreshCallback = refreshTouchHud

	-- Reactive attribute & roster listeners for zero-latency contextual updates
	local watchedAttrs = {
		"ActiveHeldItem",
		"ActiveEquipment",
		"FlashlightOn",
		"GlassesOn",
		"CarryingBodyBag",
		Constants.Attributes.BasketItemsJson,
		HIDING_ATTR,
		"RulebookUnlocked",
	}
	for _, attrName in ipairs(watchedAttrs) do
		localPlayer:GetAttributeChangedSignal(attrName):Connect(refreshTouchHud)
	end
	Players.PlayerAdded:Connect(refreshTouchHud)
	Players.PlayerRemoving:Connect(refreshTouchHud)
	i18n.OnLocaleChanged(refreshTouchHud)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshTouchHud)
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(refreshTouchHud)
	end
	local unsubTouchLayout = HudLayoutStore.OnChanged(refreshTouchHud)
	local checkoutWatchConns: { RBXScriptConnection } = {}
	local function bindCheckoutGuiWatcher(inst: Instance)
		if inst.Name == "CounterCheckoutGui" and inst:IsA("ScreenGui") then
			table.insert(checkoutWatchConns, inst:GetPropertyChangedSignal("Enabled"):Connect(refreshTouchHud))
			refreshTouchHud()
		end
	end
	local existingCheckout = pg:FindFirstChild("CounterCheckoutGui")
	if existingCheckout then
		bindCheckoutGuiWatcher(existingCheckout)
	end
	local pgCheckoutConn = pg.ChildAdded:Connect(bindCheckoutGuiWatcher)
	gui.Destroying:Connect(function()
		unsubTouchLayout()
		pgCheckoutConn:Disconnect()
		for _, c in ipairs(checkoutWatchConns) do
			c:Disconnect()
		end
		table.clear(checkoutWatchConns)
	end)

	refreshTouchHud()

	-- Lightweight poll for modal states (TitleMenu, CCTV, Dialogue, Cutscene, CounterCheckoutGui)
	task.spawn(function()
		while gui.Parent do
			refreshTouchHud()
			task.wait(0.15)
		end
	end)
end

return InputController
