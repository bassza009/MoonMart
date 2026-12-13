--!strict
--[[
	Moon Mart — The pocket on the HUD (docs/17 A7 + unified bottom inventory sketch)
	* Two compact square thermal-paper cards mounted on the bottom inventory row right next to the hand slots:
	  key badge ([4] / [5]), short item name, and count/state ("tonight" / "ready" / "used", or dim empty card).
	* Keys 4 / 5, or a tap on a card, use that item at once (Shift.PocketAction "Use"); the server says no while
	  hiding, dead, or outside the active shift.
	* Revive yantra: a short soot screen with one line of text while the server moves the player to a spawn pad.
	* Lit incense: hidden anomalies within its radius show for everyone, the way the anomaly glasses show them
	  (AnomalyAura reads the IncenseRevealed attribute set here for the red aura).
	The server publishes the pocket as the player attribute "Pocket" (JSON, PocketService).
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Theme = require(Shared.UI.Theme)
local TouchTap = require(Shared.UI.TouchTap) -- docs/24 H
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local AnomalyAura = require(script.Parent.AnomalyAura)

type ServiceRegistry = Types.ServiceRegistry
type PocketView = { Id: string, Count: number, State: string }

local PocketController = {
	Name = "PocketController",
}

local localPlayer = Players.LocalPlayer
local titleMenuController: any = nil
local cutsceneController: any = nil
local cameraController: any = nil
local cctvController: any = nil
local atmosphereController: any = nil
local rulebookController: any = nil
local equipmentViewController: any = nil
local freeTimeShopController: any = nil

local POCKET_ATTR = "Pocket"
local HIDING_ATTR = "HidingInSpot"
local INCENSE_REVEALED_ATTR = "IncenseRevealed"
local MAX_POCKET_SLOTS = 2
-- Non-colliding with hand slots [1]/[2]/[3] (3rd hand slot pass)
local KEYS: { [Enum.KeyCode]: number } = {
	[Enum.KeyCode.Four] = 1,
	[Enum.KeyCode.Five] = 2,
}
local KEY_LABELS: { string } = { "[4]", "[5]" }
local SHORT_NAME_KEYS: { [string]: string } = {
	EnergyDrink = "pocket.short.energy_drink",
	Incense = "pocket.short.incense",
	GhostRiceBowl = "pocket.short.rice_bowl",
	LuckyCat = "pocket.short.lucky_cat",
	ThaiAmulet = "pocket.short.amulet",
	KwaiThanu = "pocket.short.kwai_thanu",
	BlessedBuffaloHide = "pocket.short.buffalo_hide",
}

-- Compact square cards on the same bottom baseline right next to the hand slots (user sketch)
local CARD_W = 66
local CARD_H = 66
local CARD_GAP = 8
local CARD_RAIL = 3
local CARD_IDLE_ALPHA = 0.45

local pocketView: { PocketView } = {}
local bar: Frame? = nil
local mountedInDock = false
local tags: { Frame } = {}
local busy = false
local aliveByUserId: { [number]: boolean } = {}
local prankPickerGui: ScreenGui? = nil

local function translateOr(key: string, fallback: string): string
	local text = i18n.Translate(key)
	return if text == key then fallback else text
end

local function readPocket(): { PocketView }
	local raw = localPlayer:GetAttribute(POCKET_ATTR)
	if type(raw) ~= "string" or raw == "" then
		return {}
	end
	local ok, decoded = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if not ok or type(decoded) ~= "table" then
		return {}
	end
	local out: { PocketView } = {}
	for _, e in ipairs(decoded :: { any }) do
		if type(e) == "table" and type(e.Id) == "string" then
			table.insert(out, { Id = e.Id, Count = tonumber(e.Count) or 0, State = tostring(e.State or "") })
		end
	end
	return out
end

local function isFreeTimeShopOpen(): boolean
	if freeTimeShopController and freeTimeShopController.IsOpen and freeTimeShopController:IsOpen() == true then
		return true
	end
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	local ftGui = if pg then pg:FindFirstChild("MoonMartFreeTimeShopGui") else nil
	return ftGui ~= nil and ftGui:IsA("ScreenGui") and ftGui.Enabled == true
end

local function blocked(): boolean
	return (titleMenuController ~= nil and titleMenuController:IsMenuActive() == true)
		or (cctvController ~= nil and cctvController:IsViewingCctv() == true)
		or (cameraController ~= nil and cameraController:IsInDialogue() == true)
		or (cutsceneController ~= nil and cutsceneController:IsOverlayOpen() == true)
		or isFreeTimeShopOpen()
end

local function statusText(view: PocketView): string
	if view.Id == "LuckyCat" then
		return if view.State == "Active" then i18n.Translate("pocket.state_active") else `×{view.Count}`
	elseif view.Id == "ThaiAmulet" then
		return if view.State == "Spent" then i18n.Translate("pocket.state_spent") else i18n.Translate("pocket.state_armed")
	end
	return `×{view.Count}`
end

local function nudge(tag: Frame, ok: boolean)
	local home = tag.Position
	local lift = if ok then UDim2.fromOffset(0, -6) else UDim2.fromOffset(4, 0)
	local tw = TweenService:Create(tag, TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = home + lift,
	})
	tw:Play()
	tw.Completed:Wait()
	TweenService:Create(tag, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Position = home }):Play()
end

local function closeCoworkerPicker()
	if prankPickerGui then
		prankPickerGui:Destroy()
		prankPickerGui = nil
	end
end

local function getOtherAlivePlayers(): { Player }
	local list: { Player } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= localPlayer and p:GetAttribute("InTitleMenu") ~= true and aliveByUserId[p.UserId] ~= false then
			table.insert(list, p)
		end
	end
	table.sort(list, function(a, b)
		return a.DisplayName < b.DisplayName
	end)
	return list
end

local function invokeSlotUse(slotIndex: number, targetUserId: number?)
	if busy then
		return
	end
	busy = true
	task.spawn(function()
		local ok = false
		local success, res = pcall(function()
			if targetUserId ~= nil then
				return Remotes.GetFunction("Shift", "PocketAction"):InvokeServer("Use", slotIndex, targetUserId)
			end
			return Remotes.GetFunction("Shift", "PocketAction"):InvokeServer("Use", slotIndex)
		end)
		if success then
			ok = res == true
		end
		local tag = tags[slotIndex]
		if tag then
			nudge(tag, ok)
		end
		busy = false
	end)
end

local function openCoworkerPicker(slotIndex: number, targets: { Player })
	closeCoworkerPicker()
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartPrankPicker"
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 42
	gui.ResetOnSpawn = false
	gui.Parent = pg
	prankPickerGui = gui

	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Theme.Color.Soot
	backdrop.BackgroundTransparency = 0.52
	backdrop.BorderSizePixel = 0
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Modal = true
	backdrop.ZIndex = 1
	backdrop.Parent = gui
	TouchTap.Bind(backdrop, closeCoworkerPicker)

	local rowH = 44
	local rowGap = 8
	local cardW = 300
	local cardH = 62 + #targets * (rowH + rowGap) + 12

	local card = Instance.new("Frame")
	card.Name = "CoworkerPickerCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromOffset(cardW, cardH)
	card.BackgroundColor3 = Theme.Color.DutyPaper
	card.BackgroundTransparency = Theme.Alpha.Paper
	card.BorderSizePixel = 0
	card.ZIndex = 4
	card.Parent = gui
	Theme.Corner(card, 3)
	Theme.Stroke(card, Theme.Color.Ballpoint, 1.2, 0.35)
	Theme.SketchBorder(card, Theme.Color.Ballpoint, 0.16, 8, 0)

	local tape = Instance.new("Frame")
	tape.Name = "Tape"
	tape.AnchorPoint = Vector2.new(0.5, 0.5)
	tape.Position = UDim2.new(0.5, 0, 0, 2)
	tape.Size = UDim2.fromOffset(48, 12)
	tape.Rotation = -3
	tape.BackgroundColor3 = Theme.Color.Tape
	tape.BackgroundTransparency = Theme.Alpha.Tape
	tape.BorderSizePixel = 0
	tape.ZIndex = 9
	tape.Parent = card

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Position = UDim2.fromOffset(14, 12)
	title.Size = UDim2.new(1, -64, 0, 32)
	title.BackgroundTransparency = 1
	title.FontFace = Theme.FontFace.HandBold
	title.TextSize = Theme.TextSize.Lead
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.TextColor3 = Theme.Color.DriedBlood
	title.Text = i18n.Translate("pocket.prank_pick_title")
	title.ZIndex = 6
	title.Parent = card

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "ClosePicker"
	closeBtn.AnchorPoint = Vector2.new(1, 0)
	closeBtn.Position = UDim2.new(1, -6, 0, 6)
	closeBtn.Size = UDim2.fromOffset(44, 44)
	closeBtn.Font = Theme.Font.Printed
	closeBtn.TextSize = Theme.TextSize.Heading
	closeBtn.Text = "X"
	closeBtn.ZIndex = 7
	closeBtn.Parent = card
	Theme.TextLink(closeBtn, Theme.Color.Ballpoint)
	TouchTap.Bind(closeBtn, closeCoworkerPicker)

	Theme.SketchRule(card, UDim2.fromOffset(14, 48), UDim2.new(1, -28, 0, 4), Theme.Color.Ballpoint, 0.35, 6, "HeaderRule")

	for idx, target in ipairs(targets) do
		local btn = Instance.new("TextButton")
		btn.Name = `Target_{target.UserId}`
		btn.Position = UDim2.fromOffset(14, 58 + (idx - 1) * (rowH + rowGap))
		btn.Size = UDim2.new(1, -28, 0, rowH)
		btn.BackgroundColor3 = Theme.Color.Cream
		btn.BackgroundTransparency = 0
		btn.BorderSizePixel = 0
		btn.FontFace = Theme.FontFace.HandBold
		btn.TextSize = Theme.TextSize.Lead
		btn.TextXAlignment = Enum.TextXAlignment.Left
		btn.TextTruncate = Enum.TextTruncate.AtEnd
		btn.TextColor3 = Theme.Color.Ballpoint
		btn.Text = target.DisplayName
		btn.ZIndex = 6
		btn.Parent = card
		Theme.Corner(btn, 2)
		Theme.Stroke(btn, Theme.Color.Ballpoint, 1, 0.45)

		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 12)
		pad.PaddingRight = UDim.new(0, 12)
		pad.Parent = btn

		-- Touch-safe lift-off tap (drag cancels)
		TouchTap.Bind(btn, function()
			closeCoworkerPicker()
			invokeSlotUse(slotIndex, target.UserId)
		end)
	end
end

local function tryUse(slotIndex: number)
	if busy or blocked() or localPlayer:GetAttribute(HIDING_ATTR) == true then
		return
	end
	local view = pocketView[slotIndex]
	if not view then
		return
	end
	if view.Id == "KwaiThanu" then
		if view.Count <= 0 then
			return
		end
		local targets = getOtherAlivePlayers()
		if #targets == 0 then
			if rulebookController and rulebookController.ShowToast then
				rulebookController:ShowToast(i18n.Translate("pocket.prank_no_target"), true)
			else
				invokeSlotUse(slotIndex, nil)
			end
			local tag = tags[slotIndex]
			if tag then
				task.spawn(nudge, tag, false)
			end
			return
		end
		if prankPickerGui then
			closeCoworkerPicker()
			return
		end
		openCoworkerPicker(slotIndex, targets)
		return
	end
	invokeSlotUse(slotIndex, nil)
end

local function rebuildTags()
	local frame = bar
	if not frame then
		return
	end
	for _, t in ipairs(tags) do
		t:Destroy()
	end
	table.clear(tags)

	local totalW = MAX_POCKET_SLOTS * CARD_W + (MAX_POCKET_SLOTS - 1) * CARD_GAP
	frame.Size = UDim2.fromOffset(totalW, CARD_H)
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

	for idx = 1, MAX_POCKET_SLOTS do
		local view: PocketView? = pocketView[idx]
		local hasItem = view ~= nil
		local spent = if view
			then ((view.Count <= 0 and view.State ~= "Active" and view.State ~= "Armed") or view.State == "Spent")
			else true
		local active = hasItem and not spent
		local cardAlpha = if active then Theme.Alpha.Paper else CARD_IDLE_ALPHA

		local tag = Instance.new("Frame")
		tag.Name = `PocketSlot_{idx}`
		tag.Size = UDim2.fromOffset(CARD_W, CARD_H)
		tag.Position = UDim2.fromOffset((idx - 1) * (CARD_W + CARD_GAP), 0)
		tag.BackgroundColor3 = if active then Theme.Color.DutyPaper else Theme.Color.Cream
		tag.BackgroundTransparency = cardAlpha
		tag.BorderSizePixel = 0
		tag.ClipsDescendants = false
		tag.ZIndex = 4
		tag.Parent = frame
		Theme.Corner(tag, 2)
		Theme.Stroke(tag, Theme.Color.Ballpoint, 1, if active then 0.45 else 0.80)
		Theme.SketchBorder(tag, if active then Theme.Color.Ballpoint else Theme.Color.PencilDust, if active then 0.16 else 0.56, 7, 0)

		-- Warm paper top accent rail (matches DutyPaper cards)
		local rail = Instance.new("Frame")
		rail.Name = "BrassRail"
		rail.Size = UDim2.new(1, 0, 0, CARD_RAIL)
		rail.BackgroundColor3 = if active then Theme.Color.DriedBlood else Theme.Color.PaperShade
		rail.BackgroundTransparency = cardAlpha
		rail.BorderSizePixel = 0
		rail.ZIndex = 5
		rail.Parent = tag

		local key = Instance.new("TextLabel")
		key.Name = "Key"
		key.AnchorPoint = Vector2.new(1, 0)
		key.Position = UDim2.new(1, -5, 0, CARD_RAIL + 2)
		key.Size = UDim2.fromOffset(26, 14)
		key.BackgroundTransparency = 1
		key.Font = Theme.Font.Machine
		key.TextSize = 11
		key.TextXAlignment = Enum.TextXAlignment.Right
		key.TextColor3 = if active then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted
		key.TextTransparency = if active then 0 else cardAlpha
		key.Text = KEY_LABELS[idx] or `[{idx + 3}]`
		key.Visible = not touchOnly
		key.ZIndex = 5
		key.Parent = tag

		local name = Instance.new("TextLabel")
		name.Name = "ItemName"
		name.Position = UDim2.fromOffset(5, if touchOnly then CARD_RAIL + 10 else CARD_RAIL + 17)
		name.Size = UDim2.new(1, -10, 0, if touchOnly then 28 else 22)
		name.BackgroundTransparency = 1
		name.FontFace = if active then Theme.FontFace.HandBold else Theme.FontFace.Hand
		name.TextScaled = true
		name.TextWrapped = false
		name.TextXAlignment = Enum.TextXAlignment.Center
		name.TextColor3 = if active then Theme.Color.Ballpoint else Theme.Color.PaperInkMuted
		name.TextTransparency = if active then 0 else cardAlpha
		name.Text = if view
			then i18n.Translate(SHORT_NAME_KEYS[view.Id] or view.Id)
			else translateOr("hud.pocket_empty_short", "-")
		name.ZIndex = 5
		name.Parent = tag
		local cap = Instance.new("UITextSizeConstraint")
		cap.MaxTextSize = Theme.TextSize.Body
		cap.MinTextSize = 11
		cap.Parent = name

		local count = Instance.new("TextLabel")
		count.Name = "Status"
		count.AnchorPoint = Vector2.new(0.5, 1)
		count.Position = UDim2.new(0.5, 0, 1, -3)
		count.Size = UDim2.new(1, -10, 0, 16)
		count.BackgroundTransparency = 1
		count.Font = Theme.Font.Machine
		count.TextSize = Theme.TextSize.Caption
		count.TextXAlignment = Enum.TextXAlignment.Center
		count.TextColor3 = if active then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted
		count.TextTransparency = if active then 0 else cardAlpha
		count.Text = if view then statusText(view) else ""
		count.ZIndex = 5
		count.Parent = tag

		-- Touch / click button (mobile & free-mouse); subtle vertical hit pad keeps >= 44px effective target even when dock scales down
		local hit = Instance.new("TextButton")
		hit.Name = "Use"
		hit.AnchorPoint = Vector2.new(0.5, 0.5)
		hit.Position = UDim2.fromScale(0.5, 0.5)
		hit.Size = if UserInputService.TouchEnabled then UDim2.new(1, 6, 1, 14) else UDim2.fromScale(1, 1)
		hit.BackgroundTransparency = 1
		hit.Text = ""
		hit.ZIndex = 8
		hit.Parent = tag
		local slotIndex = idx
		-- Touch-safe lift-off tap (drag cancels)
		TouchTap.Bind(hit, function()
			tryUse(slotIndex)
		end)

		table.insert(tags, tag)
	end

	if equipmentViewController and equipmentViewController.RefreshDockScale then
		equipmentViewController:RefreshDockScale()
	end
end

local function buildBar()
	local mount: Frame? = if equipmentViewController and equipmentViewController.GetPocketMount
		then equipmentViewController:GetPocketMount()
		else nil

	if mount then
		mountedInDock = true
		local old = mount:FindFirstChild("PocketTags")
		if old then
			old:Destroy()
		end
		local frame = Instance.new("Frame")
		frame.Name = "PocketTags"
		frame.AnchorPoint = Vector2.new(0, 1)
		frame.Position = UDim2.new(0, 0, 1, 0)
		frame.BackgroundTransparency = 1
		frame.Visible = true
		frame.Parent = mount
		bar = frame
		return
	end

	-- Fallback standalone ScreenGui if EquipmentViewController mount is unavailable
	mountedInDock = false
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local oldGui = pg:FindFirstChild("MoonMartPocketBar")
	if oldGui then
		oldGui:Destroy()
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartPocketBar"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 12
	gui.Parent = pg

	local frame = Instance.new("Frame")
	frame.Name = "PocketTags"
	frame.AnchorPoint = Vector2.new(0.5, 1)
	frame.Position = UDim2.new(0.5, 250, 1, -16)
	frame.BackgroundTransparency = 1
	frame.Visible = false
	frame.Parent = gui
	bar = frame
end

-- ------------------------------------------------------------------ the yantra's black screen

local function playYantraRevive()
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartYantraRevive"
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 300
	gui.ResetOnSpawn = false
	gui.Parent = pg
	local black = Instance.new("Frame")
	black.Size = UDim2.fromScale(1, 1)
	black.BackgroundColor3 = Theme.Color.Soot
	black.BackgroundTransparency = 1
	black.BorderSizePixel = 0
	black.Parent = gui
	local line = Instance.new("TextLabel")
	line.AnchorPoint = Vector2.new(0.5, 0.5)
	line.Position = UDim2.fromScale(0.5, 0.5)
	line.Size = UDim2.new(0.8, 0, 0, 40)
	line.BackgroundTransparency = 1
	line.Font = Theme.Font.Hand
	line.TextSize = Theme.TextSize.Heading
	line.TextColor3 = Theme.Color.SignAmber
	line.TextTransparency = 1
	line.Text = i18n.Translate("pocket.yantra_screen")
	line.Parent = black
	TweenService:Create(black, TweenInfo.new(0.12), { BackgroundTransparency = 0 }):Play()
	TweenService:Create(line, TweenInfo.new(0.35), { TextTransparency = 0 }):Play()
	task.delay(1.2, function()
		TweenService:Create(black, TweenInfo.new(0.6), { BackgroundTransparency = 1 }):Play()
		TweenService:Create(line, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
		task.delay(0.7, function()
			gui:Destroy()
		end)
	end)
end

-- ------------------------------------------------------------------ incense reveal

local revealed: { [Instance]: Highlight | boolean } = {}
local candidates: { Instance } = {}
local lastScan = -math.huge
local lastGlasses = false

local function glassesActive(): boolean
	return atmosphereController ~= nil and atmosphereController.IsGlassesActive ~= nil and atmosphereController:IsGlassesActive() == true
end

local function hasHiddenAncestor(inst: Instance): boolean
	local cur = inst.Parent
	while cur and cur ~= workspace do
		if cur:GetAttribute(Constants.Attributes.IsHiddenInNakedEye) == true then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local function scanCandidates()
	table.clear(candidates)
	for _, inst in ipairs(workspace:GetDescendants()) do
		if
			(inst:IsA("BasePart") or inst:IsA("Model"))
			and inst:GetAttribute(Constants.Attributes.IsHiddenInNakedEye) == true
			and not hasHiddenAncestor(inst)
		then
			table.insert(candidates, inst)
		end
	end
	lastScan = os.clock()
end

local function positionOf(inst: Instance): Vector3?
	if inst:IsA("BasePart") then
		return inst.Position
	elseif inst:IsA("Model") then
		return inst:GetPivot().Position
	end
	return nil
end

-- Same as the glasses pass (AtmosphereAudioController:SetGlassesVision), for one instance
local function setShown(inst: Instance, show: boolean)
	local function partVis(p: BasePart)
		if p:GetAttribute("OrigTransparency") == nil then
			p:SetAttribute("OrigTransparency", if p.Transparency < 0.99 then p.Transparency else 0.15)
		end
		p.Transparency = if show then math.clamp(tonumber(p:GetAttribute("OrigTransparency")) or 0.15, 0, 0.85) else 1
	end
	local anomaly = inst:IsA("Model") and AnomalyAura.IsAnomalyModel(inst)
	if inst:IsA("BasePart") then
		partVis(inst)
	end
	for _, d in ipairs(inst:GetDescendants()) do
		if d:IsA("BasePart") then
			if not (anomaly and d.Name == "Anchor") then
				partVis(d)
			end
		elseif d:IsA("Decal") or d:IsA("Texture") then
			d.Transparency = if show then 0 else 1
		elseif d:IsA("SurfaceGui") or d:IsA("BillboardGui") then
			d.Enabled = show
		end
	end
end

local function reveal(inst: Instance)
	setShown(inst, true)
	inst:SetAttribute(INCENSE_REVEALED_ATTR, true)
	local anomaly = inst:IsA("Model") and AnomalyAura.Enabled() and AnomalyAura.IsAnomalyModel(inst)
	if anomaly then
		revealed[inst] = true -- the red aura shows it (AnomalyAura)
	else
		local hl = Instance.new("Highlight")
		hl.Name = "IncenseRevealHighlight"
		hl.FillColor = Theme.Color.SignAmber
		hl.OutlineColor = Theme.Color.BrassLight
		hl.FillTransparency = 0.5
		hl.Parent = inst
		revealed[inst] = hl
	end
end

local function unreveal(inst: Instance)
	local entry = revealed[inst]
	revealed[inst] = nil
	if typeof(entry) == "Instance" then
		(entry :: Highlight):Destroy()
	end
	if inst.Parent then
		inst:SetAttribute(INCENSE_REVEALED_ATTR, nil)
		if not glassesActive() then
			setShown(inst, false)
		end
	end
end

local function activeIncense(): { { Position: Vector3, Radius: number } }
	local out = {}
	local folder = workspace:FindFirstChild("PocketEffects")
	if not folder then
		return out
	end
	local now = workspace:GetServerTimeNow()
	for _, m in ipairs(folder:GetChildren()) do
		if m:IsA("Model") and m:GetAttribute("PocketEffect") == "Incense" then
			local expires = tonumber(m:GetAttribute("ExpiresAt")) or 0
			if expires > now then
				table.insert(out, {
					Position = m:GetPivot().Position,
					Radius = tonumber(m:GetAttribute("RevealRadius")) or 25,
				})
			end
		end
	end
	return out
end

local function stepIncense()
	local sticks = activeIncense()
	local glasses = glassesActive()
	if #sticks == 0 then
		if next(revealed) ~= nil then
			for inst in pairs(revealed) do
				unreveal(inst)
			end
		end
		lastGlasses = glasses
		return
	end
	if os.clock() - lastScan > 3 then
		scanCandidates()
	end
	local want: { [Instance]: boolean } = {}
	for _, inst in ipairs(candidates) do
		local pos = if inst.Parent then positionOf(inst) else nil
		if pos then
			for _, s in ipairs(sticks) do
				if (pos - s.Position).Magnitude <= s.Radius then
					want[inst] = true
					break
				end
			end
		end
	end
	for inst in pairs(revealed) do
		if not want[inst] or not inst.Parent then
			unreveal(inst)
		elseif lastGlasses and not glasses then
			-- the glasses just came off and hid everything: show what the incense still covers
			setShown(inst, true)
		end
	end
	for inst in pairs(want) do
		if revealed[inst] == nil then
			reveal(inst)
		end
	end
	lastGlasses = glasses
end

-- ------------------------------------------------------------------ lifecycle

local function syncBarVisibility()
	local frame = bar
	if not frame then
		return
	end
	local bookOpen = rulebookController ~= nil and rulebookController:IsRulebookOpen() == true
	local show = not blocked() and not bookOpen
	if not show and prankPickerGui then
		closeCoworkerPicker()
	end
	if frame.Visible ~= show then
		frame.Visible = show
		if mountedInDock and equipmentViewController and equipmentViewController.RefreshDockScale then
			equipmentViewController:RefreshDockScale()
		end
	end
end

function PocketController:RefreshVisibility()
	syncBarVisibility()
end

function PocketController:Init(registry: ServiceRegistry)
	titleMenuController = registry.TitleMenuController
	cutsceneController = registry.CutsceneController
	cameraController = registry.CameraAndMovementController
	cctvController = registry.CctvSpectatorController
	atmosphereController = registry.AtmosphereAudioController
	rulebookController = registry.RulebookUIController
	equipmentViewController = registry.EquipmentViewController
	freeTimeShopController = registry.FreeTimeShopController
end

function PocketController:Start()
	buildBar()
	local function refresh()
		pocketView = readPocket()
		rebuildTags()
	end
	refresh()
	localPlayer:GetAttributeChangedSignal(POCKET_ATTR):Connect(refresh)
	i18n.OnLocaleChanged(function()
		refresh()
	end)

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if input.KeyCode == Enum.KeyCode.Escape and prankPickerGui then
			closeCoworkerPicker()
			return
		end
		if gameProcessed then
			return
		end
		local idx = KEYS[input.KeyCode]
		if idx then
			tryUse(idx)
		end
	end)

	Remotes.GetEvent("Shift", "StrikeUpdated").OnClientEvent:Connect(function(snap: { [string]: any })
		if type(snap) == "table" and type(snap.UserId) == "number" then
			aliveByUserId[snap.UserId] = snap.IsAlive ~= false
		end
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		local phase = tostring(state.Phase or "")
		if phase ~= "ActiveShift" then
			closeCoworkerPicker()
		end
		if phase == "TitleMenu" or phase == "PreShift" then
			table.clear(aliveByUserId)
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		aliveByUserId[player.UserId] = nil
	end)

	Remotes.GetEvent("Shift", "CutsceneCommand").OnClientEvent:Connect(function(payload: { [string]: any })
		if type(payload) == "table" and payload.Type == "YantraRevive" then
			playYantraRevive()
		end
	end)

	-- show/hide with the rest of the HUD, and run the incense reveal
	task.spawn(function()
		while true do
			syncBarVisibility()
			local ok, err = pcall(stepIncense)
			if not ok then
				warn("[PocketController] incense reveal failed: " .. tostring(err))
			end
			task.wait(0.3)
		end
	end)
end

return PocketController
