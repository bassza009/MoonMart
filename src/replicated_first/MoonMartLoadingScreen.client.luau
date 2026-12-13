--!strict
--[[
	Moon Mart — Initial Launch Loading Screen (ReplicatedFirst)
	Clean Theme.luau pitch-soot aesthetic: void soot backdrop (#09080A), centered Moon Mart
	hand-sketched logo with quiet breathing, understated Kalam caption, and crisp 3px crimson bar.

	Real 3-stage loading pipeline:
	1. Stage 1 (0% -> 12%): DataModel loaded + ReplicatedStorage.Shared & store map replication.
	2. Stage 2 (12% -> 90%): Chunked ContentProvider:PreloadAsync across Map & Textures,
	   Models & Equipment, and Audio & UI with live deduplicated callback progress.
	3. Stage 3 (90% -> 100%): Wait for ClientBooted attribute, fill to 100%, pause 0.18s, fade out.
	Includes slow-network Skip button after 10s and a 25s hard safety timeout.
]]

local ContentProvider = game:GetService("ContentProvider")
local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local GAME_LOGO_ASSET = "rbxassetid://106406994936247"
local SOOT = Color3.fromRGB(9, 8, 10)
local SOOT_RAISED = Color3.fromRGB(24, 22, 26)
local SOOT_TRACK = Color3.fromRGB(28, 25, 29)
local DRIED_BLOOD = Color3.fromRGB(184, 24, 34)
local TUBE_LIGHT = Color3.fromRGB(236, 234, 226)
local TUBE_MUTED = Color3.fromRGB(186, 182, 174)

local STAGE1_END = 0.12
local STAGE2_START = 0.12
local STAGE2_END = 0.90
local STAGE3_WAIT_CAP = 0.97

local MAP_WAIT_SECONDS = 4.0
local CHUNK_SIZE = 32
local SKIP_REVEAL_SECONDS = 10.0
local HARD_TIMEOUT_SECONDS = 25.0
local COMPLETE_PAUSE_SECONDS = 0.18

type PreloadTarget = Instance | string

type PreloadEntry = {
	Target: PreloadTarget,
	KeyCount: number,
}

type PreloadStage = {
	Caption: string,
	Entries: { PreloadEntry },
	TotalKeys: number,
}

local function detectIsThai(): boolean
	local ok, localeId = pcall(function()
		return LocalizationService.RobloxLocaleId
	end)
	if ok and type(localeId) == "string" then
		return string.sub(string.lower(localeId), 1, 2) == "th"
	end
	return false
end

local isThai = detectIsThai()

local COPY = if isThai
	then {
		Connecting = "กำลังเชื่อมต่อร้าน...",
		StoreLayout = "กำลังโหลดโครงสร้างร้าน...",
		MapAndTextures = "กำลังโหลดแผนที่และพื้นผิว...",
		ModelsAndEquipment = "กำลังโหลดโมเดลและอุปกรณ์...",
		AudioAndUi = "กำลังโหลดเสียงและหน้าจอ...",
		ClientBoot = "กำลังเปิดระบบกะดึก...",
		Ready = "พร้อมเข้ากะ...",
		Skip = "ข้าม",
	}
	else {
		Connecting = "Connecting to store...",
		StoreLayout = "Loading store layout...",
		MapAndTextures = "Loading store & textures...",
		ModelsAndEquipment = "Loading models & equipment...",
		AudioAndUi = "Loading audio & UI...",
		ClientBoot = "Starting shift systems...",
		Ready = "Ready...",
		Skip = "Skip",
	}

-- docs/19: health warning card, shown over the loading screen on every join (before the title menu).
-- Text follows the game language: Roblox locale first, then the saved setting once the client has booted.
local WARNING_UNLOCK_SECONDS = 3
local WARNING_COPY = {
	th = {
		Title = "คำเตือนด้านสุขภาพ",
		Body = "เกมนี้มีแสงกระพริบเร็ว ภาพตกใจ (jump scare) และเสียงดังกะทันหัน อาจกระตุ้นอาการชักในผู้ที่ไวต่อแสง และไม่เหมาะกับผู้ที่มีโรคหัวใจ หากเวียนศีรษะ ตาพร่า ใจสั่น หรือรู้สึกไม่สบาย ให้หยุดเล่นทันที เปิด 'ลดแสงกระพริบ' ได้ในการตั้งค่า",
		Accept = "เข้าใจแล้ว",
		Reduce = "เปิดลดแสงกระพริบ",
		ReduceOn = "ลดแสงกระพริบ: เปิดแล้ว",
	},
	en = {
		Title = "Health warning",
		Body = "This game contains rapid flashing lights, jump scares and sudden loud sounds. It may trigger seizures in people with photosensitive epilepsy and is not recommended for people with heart conditions. If you feel dizzy, have blurred vision or palpitations, or feel unwell, stop playing immediately. You can turn on Reduce Flashing in Settings.",
		Accept = "I understand",
		Reduce = "Turn on Reduce Flashing",
		ReduceOn = "Reduce Flashing: On",
	},
}

ReplicatedFirst:RemoveDefaultLoadingScreen()

local localPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()
local pg = localPlayer:WaitForChild("PlayerGui", 15) :: PlayerGui?
if not pg then
	return
end

local gui = Instance.new("ScreenGui")
gui.Name = "MoonMartLaunchLoadingGui"
gui.DisplayOrder = 120
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = pg

local bg = Instance.new("Frame")
bg.Name = "Backdrop"
bg.Size = UDim2.fromScale(1, 1)
bg.BackgroundColor3 = SOOT
bg.BorderSizePixel = 0
bg.Parent = gui

local loadCursorUnlock = Instance.new("TextButton")
loadCursorUnlock.Name = "LoadCursorUnlock"
loadCursorUnlock.Size = UDim2.fromOffset(1, 1)
loadCursorUnlock.BackgroundTransparency = 1
loadCursorUnlock.Text = ""
loadCursorUnlock.AutoButtonColor = false
loadCursorUnlock.Active = false
loadCursorUnlock.Modal = true
loadCursorUnlock.Parent = bg

UserInputService.MouseBehavior = Enum.MouseBehavior.Default
UserInputService.MouseIconEnabled = true

local Skin = require(ReplicatedFirst:WaitForChild("ShiftLoadingSkin") :: ModuleScript)
local skin = Skin.new(bg)
local logoImg = skin.Logo
local caption = COPY.Connecting
skin:Update(0,caption,isThai)
-- Slow-network Skip button (fades in after 10s, bottom-right above bar, >= 44px touch target)
local skipBtn = Instance.new("TextButton")
skipBtn.Name = "SkipButton"
skipBtn.AnchorPoint = Vector2.new(1, 1)
skipBtn.Position = UDim2.new(1, -24, 1, -18)
skipBtn.Size = UDim2.fromOffset(96, 44)
skipBtn.AutomaticSize = Enum.AutomaticSize.X
skipBtn.BackgroundColor3 = SOOT
skipBtn.BackgroundTransparency = 1
skipBtn.BorderSizePixel = 0
skipBtn.AutoButtonColor = false
skipBtn.Font = Enum.Font.Kalam
skipBtn.TextSize = 18
skipBtn.TextColor3 = TUBE_MUTED
skipBtn.TextTransparency = 1
skipBtn.Text = COPY.Skip
skipBtn.Visible = false
skipBtn.Active = false
skipBtn.ZIndex = 8
skipBtn.Parent = bg

local skipSizeConstraint = Instance.new("UISizeConstraint")
skipSizeConstraint.MinSize = Vector2.new(92, 44)
skipSizeConstraint.Parent = skipBtn

local skipPad = Instance.new("UIPadding")
skipPad.PaddingLeft = UDim.new(0, 18)
skipPad.PaddingRight = UDim.new(0, 18)
skipPad.Parent = skipBtn

local skipCorner = Instance.new("UICorner")
skipCorner.CornerRadius = UDim.new(0, 3)
skipCorner.Parent = skipBtn

local skipStroke = Instance.new("UIStroke")
skipStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
skipStroke.Color = TUBE_MUTED
skipStroke.Thickness = 1
skipStroke.Transparency = 1
skipStroke.Parent = skipBtn


-- =========================================================================
-- Health warning card (docs/19 decisions 6-8). Loading carries on behind it; the screen only fades out
-- once the player has pressed "I understand" (unlocked after WARNING_UNLOCK_SECONDS).
-- =========================================================================
local warningAccepted = false
local warningShownAt = os.clock()
local warningLocale = if isThai then "th" else "en"
local reduceRequested = false

local warnCard = Instance.new("Frame")
warnCard.Name = "HealthWarningCard"
warnCard.AnchorPoint = Vector2.new(0.5, 0.5)
warnCard.Position = UDim2.fromScale(0.5, 0.47)
warnCard.Size = UDim2.new(0.9, 0, 0, 0)
warnCard.AutomaticSize = Enum.AutomaticSize.Y
warnCard.BackgroundColor3 = SOOT_RAISED
warnCard.BorderSizePixel = 0
warnCard.ZIndex = 20
warnCard.Parent = bg

local warnLimit = Instance.new("UISizeConstraint")
warnLimit.MaxSize = Vector2.new(640, math.huge)
warnLimit.Parent = warnCard

local warnCorner = Instance.new("UICorner")
warnCorner.CornerRadius = UDim.new(0, 6)
warnCorner.Parent = warnCard

local warnStroke = Instance.new("UIStroke")
warnStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
warnStroke.Color = DRIED_BLOOD
warnStroke.Thickness = 2
warnStroke.Parent = warnCard

local warnPad = Instance.new("UIPadding")
warnPad.PaddingTop = UDim.new(0, 22)
warnPad.PaddingBottom = UDim.new(0, 22)
warnPad.PaddingLeft = UDim.new(0, 24)
warnPad.PaddingRight = UDim.new(0, 24)
warnPad.Parent = warnCard

local warnList = Instance.new("UIListLayout")
warnList.FillDirection = Enum.FillDirection.Vertical
warnList.HorizontalAlignment = Enum.HorizontalAlignment.Center
warnList.SortOrder = Enum.SortOrder.LayoutOrder
warnList.Padding = UDim.new(0, 14)
warnList.Parent = warnCard

local warnTitle = Instance.new("TextLabel")
warnTitle.Name = "Title"
warnTitle.LayoutOrder = 1
warnTitle.Size = UDim2.new(1, 0, 0, 34)
warnTitle.BackgroundTransparency = 1
warnTitle.Font = Enum.Font.BuilderSansBold
warnTitle.TextSize = 28
warnTitle.TextColor3 = DRIED_BLOOD
warnTitle.TextWrapped = true
warnTitle.ZIndex = 21
warnTitle.Parent = warnCard

local warnBody = Instance.new("TextLabel")
warnBody.Name = "Body"
warnBody.LayoutOrder = 2
warnBody.Size = UDim2.new(1, 0, 0, 0)
warnBody.AutomaticSize = Enum.AutomaticSize.Y
warnBody.BackgroundTransparency = 1
warnBody.Font = Enum.Font.BuilderSans
warnBody.TextSize = 19
warnBody.LineHeight = 1.15
warnBody.TextColor3 = TUBE_LIGHT
warnBody.TextWrapped = true
warnBody.TextXAlignment = Enum.TextXAlignment.Left
warnBody.ZIndex = 21
warnBody.Parent = warnCard

local warnButtons = Instance.new("Frame")
warnButtons.Name = "Buttons"
warnButtons.LayoutOrder = 3
warnButtons.Size = UDim2.new(1, 0, 0, 0)
warnButtons.AutomaticSize = Enum.AutomaticSize.Y
warnButtons.BackgroundTransparency = 1
warnButtons.ZIndex = 21
warnButtons.Parent = warnCard

local warnButtonList = Instance.new("UIListLayout")
warnButtonList.FillDirection = Enum.FillDirection.Horizontal
warnButtonList.HorizontalAlignment = Enum.HorizontalAlignment.Center
warnButtonList.VerticalAlignment = Enum.VerticalAlignment.Center
warnButtonList.SortOrder = Enum.SortOrder.LayoutOrder
warnButtonList.Padding = UDim.new(0, 12)
warnButtonList.Wraps = true
warnButtonList.Parent = warnButtons

local function makeWarnButton(name: string, order: number, filled: boolean): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.LayoutOrder = order
	btn.Size = UDim2.fromOffset(0, 46)
	btn.AutomaticSize = Enum.AutomaticSize.X
	btn.BackgroundColor3 = if filled then DRIED_BLOOD else SOOT
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = true
	btn.Font = Enum.Font.BuilderSansBold
	btn.TextSize = 19
	btn.TextColor3 = TUBE_LIGHT
	btn.ZIndex = 22
	btn.Parent = warnButtons
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 20)
	pad.PaddingRight = UDim.new(0, 20)
	pad.Parent = btn
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = btn
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = if filled then DRIED_BLOOD else TUBE_MUTED
	stroke.Thickness = 1
	stroke.Parent = btn
	return btn
end

local reduceBtn = makeWarnButton("ReduceFlashingButton", 1, false)
local acceptBtn = makeWarnButton("AcceptButton", 2, true)

-- The logo sits behind the card; hide it until the warning is accepted

local function refreshWarningText()
	local copy = WARNING_COPY[warningLocale] or WARNING_COPY.en
	warnTitle.Text = copy.Title
	warnBody.Text = copy.Body
	reduceBtn.Text = if reduceRequested then copy.ReduceOn else copy.Reduce
	local left = math.ceil(WARNING_UNLOCK_SECONDS - (os.clock() - warningShownAt))
	acceptBtn.Text = if left > 0 then `{copy.Accept} ({left})` else copy.Accept
	acceptBtn.Active = left <= 0
	acceptBtn.AutoButtonColor = left <= 0
	acceptBtn.BackgroundTransparency = if left > 0 then 0.55 else 0
	acceptBtn.TextTransparency = if left > 0 then 0.35 else 0
end
refreshWarningText()

-- Countdown on the accept button
task.spawn(function()
	while not warningAccepted and warnCard.Parent do
		refreshWarningText()
		if os.clock() - warningShownAt >= WARNING_UNLOCK_SECONDS then
			break
		end
		task.wait(0.1)
	end
	refreshWarningText()
end)

-- Once the client has booted, follow the game's own language (saved setting) instead of the Roblox locale
task.spawn(function()
	while localPlayer:GetAttribute("ClientBooted") ~= true and warnCard.Parent do
		task.wait(0.2)
	end
	if not warnCard.Parent then
		return
	end
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local mod = shared and shared:FindFirstChild("i18n")
	if not (mod and mod:IsA("ModuleScript")) then
		return
	end
	local ok, i18n = pcall(require, mod)
	if not ok or type(i18n) ~= "table" then
		return
	end
	local function follow()
		local loc = i18n.GetLocale()
		if WARNING_COPY[loc] and loc ~= warningLocale and warnCard.Parent then
			warningLocale = loc
			refreshWarningText()
		end
	end
	follow()
	local stop = i18n.OnLocaleChanged(function()
		follow()
	end)
	while warnCard.Parent do
		task.wait(0.5)
	end
	stop()
end)

-- "Turn on Reduce Flashing": applied through SettingsPanel once the client has booted (it is required by the
-- client controllers then). If the first profile load arrives afterwards and turns it back off, it is applied
-- once more so the saved profile ends up with it on.
local function applyReduceFlashing()
	local started = os.clock()
	while localPlayer:GetAttribute("ClientBooted") ~= true and os.clock() - started < 120 do
		task.wait(0.2)
	end
	local ui = ReplicatedStorage:FindFirstChild("Shared")
	ui = ui and ui:FindFirstChild("UI")
	local mod = ui and ui:FindFirstChild("SettingsPanel")
	if not (mod and mod:IsA("ModuleScript")) then
		return
	end
	local ok, SettingsPanel = pcall(require, mod)
	if not ok or type(SettingsPanel) ~= "table" then
		return
	end
	SettingsPanel.Update({ ReduceFlashing = true })
	local reapplied = false
	local stop: (() -> ())? = nil
	stop = SettingsPanel.OnChanged(function(s: any)
		if not reapplied and s.ReduceFlashing ~= true then
			reapplied = true
			task.defer(function()
				SettingsPanel.Update({ ReduceFlashing = true })
			end)
		end
	end)
	task.delay(60, function()
		if stop then
			stop()
		end
	end)
end

local warnConnections: { RBXScriptConnection } = {}

table.insert(
	warnConnections,
	reduceBtn.Activated:Connect(function()
		if reduceRequested then
			return
		end
		reduceRequested = true
		reduceBtn.AutoButtonColor = false
		refreshWarningText()
		task.spawn(applyReduceFlashing)
	end)
)

table.insert(
	warnConnections,
	acceptBtn.Activated:Connect(function()
		if warningAccepted or os.clock() - warningShownAt < WARNING_UNLOCK_SECONDS then
			return
		end
		warningAccepted = true
		for _, c in ipairs(warnConnections) do
			c:Disconnect()
		end
		local fade = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		for _, d in ipairs(warnCard:GetDescendants()) do
			if d:IsA("TextLabel") or d:IsA("TextButton") then
				TweenService:Create(d, fade, { TextTransparency = 1, BackgroundTransparency = 1 }):Play()
			elseif d:IsA("UIStroke") then
				TweenService:Create(d, fade, { Transparency = 1 }):Play()
			end
		end
		warnStroke.Transparency = 1
		local cardTween = TweenService:Create(warnCard, fade, { BackgroundTransparency = 1 })
		cardTween.Completed:Once(function()
			warnCard:Destroy()
		end)
		cardTween:Play()
	end)
)

local connections: { RBXScriptConnection } = {}
local finished = false
local skipped = false
local timedOut = false
local skipRevealed = false
local currentProgress = 0

local function shouldAbort(): boolean
	return finished or skipped or timedOut
end

local function updateResponsiveLayout()
	local portrait = gui.AbsoluteSize.X < gui.AbsoluteSize.Y * 1.17
	skipBtn.Position = if portrait then UDim2.new(1,-8,.81,0) else UDim2.new(1,-18,1,-16)
end
table.insert(connections,gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateResponsiveLayout))
updateResponsiveLayout()


local function setProgress(fraction: number, duration: number?)
	if finished then
		return
	end
	local clamped = math.clamp(fraction, 0, 1)
	if clamped <= currentProgress then
		return
	end
	currentProgress = clamped
	skin:Update(clamped,caption,warningLocale=="th")
end

local function setCaption(text: string)
	if finished then
		return
	end
	caption = text
	skin:Update(currentProgress,text,warningLocale=="th")
end

local function formatStageCaption(
	stageLabel: string,
	progressFraction: number,
	loadedCount: number,
	totalCount: number
): string
	local pct = math.clamp(math.floor(progressFraction * 100 + 0.5), 0, 100)
	return string.format("%s %d%% (%d/%d)", stageLabel, pct, loadedCount, totalCount)
end

local function revealSkipButton()
	if finished or skipRevealed then
		return
	end
	skipRevealed = true
	skipBtn.Visible = true
	skipBtn.Active = true
	local info = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(skipBtn, info, {
		BackgroundTransparency = 0.15,
		TextTransparency = 0,
	}):Play()
	TweenService:Create(skipStroke, info, {
		Transparency = 0.45,
	}):Play()
end

local function disconnectAll()
	for _, conn in ipairs(connections) do
		conn:Disconnect()
	end
	table.clear(connections)
end

local function finishAndFadeOut()
	if finished then
		return
	end
	finished = true
	skipBtn.Active = false

	skin:Update(1,if warningLocale=="th" then "พร้อมเข้ากะ" else "Ready for the night shift",warningLocale=="th")

	-- docs/19: the loading screen holds at 100% until the health warning is accepted
	while not warningAccepted do
		task.wait(0.05)
	end

	task.wait(COMPLETE_PAUSE_SECONDS)

	local fadeInfo = TweenInfo.new(0.30, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local bgTween = TweenService:Create(
		bg,
		TweenInfo.new(0.38, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{
			BackgroundTransparency = 1,
		}
	)
	skin:Fade(fadeInfo)
	if skipBtn.Visible then
		TweenService:Create(skipBtn, fadeInfo, {
			BackgroundTransparency = 1,
			TextTransparency = 1,
		}):Play()
		TweenService:Create(skipStroke, fadeInfo, { Transparency = 1 }):Play()
	end

	bgTween.Completed:Once(function()
		disconnectAll()
		if gui.Parent then
			gui:Destroy()
		end
	end)
	bgTween:Play()
end

table.insert(
	connections,
	skipBtn.MouseEnter:Connect(function()
		if finished or not skipBtn.Visible then
			return
		end
		skipBtn.BackgroundColor3 = SOOT_RAISED
		skipBtn.TextColor3 = TUBE_LIGHT
		skipStroke.Color = TUBE_LIGHT
	end)
)

table.insert(
	connections,
	skipBtn.MouseLeave:Connect(function()
		if finished then
			return
		end
		skipBtn.BackgroundColor3 = SOOT
		skipBtn.TextColor3 = TUBE_MUTED
		skipStroke.Color = TUBE_MUTED
	end)
)

table.insert(
	connections,
	skipBtn.Activated:Connect(function()
		if finished or not skipBtn.Visible then
			return
		end
		skipped = true
		task.spawn(finishAndFadeOut)
	end)
)

local function normalizeAssetId(raw: string): string?
	local trimmed = string.match(raw, "^%s*(.-)%s*$")
	if not trimmed or trimmed == "" then
		return nil
	end
	local lower = string.lower(trimmed)
	local numericId = string.match(lower, "rbxassetid://(%d+)")
		or string.match(lower, "[?&]id=(%d+)")
	if numericId then
		if numericId == "0" then
			return nil
		end
		return "id:" .. numericId
	end
	if string.find(lower, "://", 1, true) then
		return "raw:" .. lower
	end
	return nil
end

local function extractInstanceAssetIds(inst: Instance): { string }
	local found: { string } = {}
	if inst:IsA("MeshPart") then
		if inst.MeshId ~= "" then
			table.insert(found, inst.MeshId)
		end
		if inst.TextureID ~= "" then
			table.insert(found, inst.TextureID)
		end
	elseif inst:IsA("Decal") then
		-- Covers both Decal and Texture (Texture inherits from Decal)
		if inst.Texture ~= "" then
			table.insert(found, inst.Texture)
		end
	elseif inst:IsA("SurfaceAppearance") then
		local anyReadable = false
		for _, propName in ipairs({ "ColorMap", "MetalnessMap", "NormalMap", "RoughnessMap" }) do
			local okContent, contentVal = pcall(function()
				return (inst :: any)[propName .. "Content"]
			end)
			if okContent and typeof(contentVal) == "Content" then
				anyReadable = true
				local uri = contentVal.Uri
				if uri and uri ~= "" then
					table.insert(found, uri)
				end
			else
				local okStr, strVal = pcall(function()
					return (inst :: any)[propName]
				end)
				if okStr and type(strVal) == "string" then
					anyReadable = true
					if strVal ~= "" then
						table.insert(found, strVal)
					end
				end
			end
		end
		if not anyReadable then
			-- PreloadAsync accepts the SurfaceAppearance Instance directly without reading restricted map strings.
			table.insert(found, "sa://" .. inst:GetFullName())
		end
	elseif inst:IsA("ImageLabel") then
		if inst.Image ~= "" then
			table.insert(found, inst.Image)
		end
	elseif inst:IsA("ImageButton") then
		if inst.Image ~= "" then
			table.insert(found, inst.Image)
		end
	elseif inst:IsA("Sound") then
		if inst.SoundId ~= "" then
			table.insert(found, inst.SoundId)
		end
	elseif inst:IsA("SpecialMesh") then
		if inst.MeshId ~= "" then
			table.insert(found, inst.MeshId)
		end
		if inst.TextureId ~= "" then
			table.insert(found, inst.TextureId)
		end
	elseif inst:IsA("Shirt") then
		if inst.ShirtTemplate ~= "" then
			table.insert(found, inst.ShirtTemplate)
		end
	elseif inst:IsA("Pants") then
		if inst.PantsTemplate ~= "" then
			table.insert(found, inst.PantsTemplate)
		end
	elseif inst:IsA("ShirtGraphic") then
		if inst.Graphic ~= "" then
			table.insert(found, inst.Graphic)
		end
	elseif inst:IsA("Animation") then
		if inst.AnimationId ~= "" then
			table.insert(found, inst.AnimationId)
		end
	elseif inst:IsA("ParticleEmitter") then
		if inst.Texture ~= "" then
			table.insert(found, inst.Texture)
		end
	elseif inst:IsA("Beam") then
		if inst.Texture ~= "" then
			table.insert(found, inst.Texture)
		end
	elseif inst:IsA("Trail") then
		if inst.Texture ~= "" then
			table.insert(found, inst.Texture)
		end
	end
	return found
end

local function collectContainerIntoStage(
	root: Instance?,
	stage: PreloadStage,
	seenKeys: { [string]: boolean }
)
	if not root then
		return
	end
	local candidates = root:GetDescendants()
	table.insert(candidates, root)
	for _, inst in ipairs(candidates) do
		local rawIds = extractInstanceAssetIds(inst)
		if #rawIds > 0 then
			local newCount = 0
			for _, rawId in ipairs(rawIds) do
				local normKey = normalizeAssetId(rawId)
				if normKey and not seenKeys[normKey] then
					seenKeys[normKey] = true
					newCount += 1
				end
			end
			if newCount > 0 then
				table.insert(stage.Entries, {
					Target = inst,
					KeyCount = newCount,
				})
				stage.TotalKeys += newCount
			end
		end
	end
end

local function addAssetStringToStage(
	rawId: string,
	stage: PreloadStage,
	seenKeys: { [string]: boolean }
)
	local normKey = normalizeAssetId(rawId)
	if not normKey or seenKeys[normKey] then
		return
	end
	seenKeys[normKey] = true
	table.insert(stage.Entries, {
		Target = rawId,
		KeyCount = 1,
	})
	stage.TotalKeys += 1
end

local function addAudioIdToStage(
	rawId: string,
	stage: PreloadStage,
	seenKeys: { [string]: boolean },
	tempSounds: { Sound }
)
	local normKey = normalizeAssetId(rawId)
	if not normKey or seenKeys[normKey] then
		return
	end
	seenKeys[normKey] = true
	local tempSound = Instance.new("Sound")
	tempSound.SoundId = rawId
	table.insert(tempSounds, tempSound)
	table.insert(stage.Entries, {
		Target = tempSound,
		KeyCount = 1,
	})
	stage.TotalKeys += 1
end

local function safeRequireChild(parent: Instance?, childName: string): any?
	if not parent then
		return nil
	end
	local mod = parent:FindFirstChild(childName)
	if not mod or not mod:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, mod)
	if ok then
		return result
	end
	return nil
end

-- Immediately warm up the hero logo in parallel so it renders without blocking Stage 1
task.spawn(function()
	pcall(function()
		ContentProvider:PreloadAsync({ logoImg, skin.Photo })
	end)
end)

local startTime = os.clock()

-- Watchdog: reveals Skip after 10s and enforces 25s hard safety cap even if a preload chunk stalls
task.spawn(function()
	while not finished do
		local elapsed = os.clock() - startTime
		if not skipRevealed and elapsed >= SKIP_REVEAL_SECONDS then
			revealSkipButton()
		end
		if elapsed >= HARD_TIMEOUT_SECONDS then
			timedOut = true
			finishAndFadeOut()
			break
		end
		task.wait(0.15)
	end
end)

-- Main real 3-stage loading pipeline
task.spawn(function()
	-- =========================================================================
	-- STAGE 1 (0% -> 12%): Wait for DataModel & Store Map replication
	-- =========================================================================
	setProgress(0.02)
	setCaption(COPY.Connecting)

	local dmWaitStart = os.clock()
	while not game:IsLoaded() and not shouldAbort() do
		local dt = os.clock() - dmWaitStart
		setProgress(0.02 + 0.04 * (1 - math.exp(-dt * 0.7)))
		task.wait(0.05)
	end
	if shouldAbort() then
		return
	end

	setProgress(0.06)
	setCaption(COPY.StoreLayout)

	local mapWaitStart = os.clock()
	local mapWaitDeadline = mapWaitStart + MAP_WAIT_SECONDS
	local sharedFolder: Instance? = ReplicatedStorage:FindFirstChild("Shared")
	local greybox: Instance? = Workspace:FindFirstChild("MoonMartGreybox")
	local backdrop: Instance? = Workspace:FindFirstChild("TitleBackdropStore")
	local sharedFoundAt: number? = if sharedFolder then mapWaitStart else nil

	while os.clock() < mapWaitDeadline and not shouldAbort() do
		if not sharedFolder then
			sharedFolder = ReplicatedStorage:FindFirstChild("Shared")
			if sharedFolder then
				sharedFoundAt = os.clock()
			end
		end
		if not greybox then
			greybox = Workspace:FindFirstChild("MoonMartGreybox")
		end
		if not backdrop then
			backdrop = Workspace:FindFirstChild("TitleBackdropStore")
		end

		if sharedFolder and greybox and backdrop then
			break
		end
		if sharedFolder and (greybox or backdrop) and sharedFoundAt then
			if os.clock() - sharedFoundAt >= 0.5 then
				break
			end
		end

		local baseFrac = if sharedFolder then 0.08 else 0.06
		local dt = os.clock() - mapWaitStart
		setProgress(baseFrac + (STAGE1_END - baseFrac - 0.005) * (1 - math.exp(-dt * 0.8)))
		task.wait(0.05)
	end
	if shouldAbort() then
		return
	end

	sharedFolder = sharedFolder or ReplicatedStorage:FindFirstChild("Shared")
	greybox = greybox or Workspace:FindFirstChild("MoonMartGreybox")
	backdrop = backdrop or Workspace:FindFirstChild("TitleBackdropStore")
	setProgress(STAGE1_END)

	-- =========================================================================
	-- STAGE 2 (12% -> 90%): Real Asset Preloading via ContentProvider:PreloadAsync
	-- =========================================================================
	local seenKeys: { [string]: boolean } = {}
	local tempSounds: { Sound } = {}

	local mapStage: PreloadStage = {
		Caption = COPY.MapAndTextures,
		Entries = {},
		TotalKeys = 0,
	}
	collectContainerIntoStage(greybox, mapStage, seenKeys)
	collectContainerIntoStage(backdrop, mapStage, seenKeys)

	local modelsStage: PreloadStage = {
		Caption = COPY.ModelsAndEquipment,
		Entries = {},
		TotalKeys = 0,
	}
	collectContainerIntoStage(ReplicatedStorage:FindFirstChild("EquipmentModels"), modelsStage, seenKeys)
	collectContainerIntoStage(ReplicatedStorage:FindFirstChild("IndexPhotos"), modelsStage, seenKeys)
	collectContainerIntoStage(ReplicatedStorage:FindFirstChild("IndexModels"), modelsStage, seenKeys)
	collectContainerIntoStage(ReplicatedStorage:FindFirstChild("AssetTemplates"), modelsStage, seenKeys)

	local audioUiStage: PreloadStage = {
		Caption = COPY.AudioAndUi,
		Entries = {},
		TotalKeys = 0,
	}
	collectContainerIntoStage(SoundService:FindFirstChild("MoonMartAudio"), audioUiStage, seenKeys)

	local configFolder = if sharedFolder then sharedFolder:FindFirstChild("Config") else nil
	local audioConfig = safeRequireChild(configFolder, "AudioConfig")
	if type(audioConfig) == "table" then
		for _, def in pairs(audioConfig :: { [string]: any }) do
			if type(def) == "table" and type(def.AssetId) == "string" then
				addAudioIdToStage(def.AssetId, audioUiStage, seenKeys, tempSounds)
			end
		end
	end

	addAssetStringToStage(GAME_LOGO_ASSET, audioUiStage, seenKeys)

	local uiFolder = if sharedFolder then sharedFolder:FindFirstChild("UI") else nil
	local themeModule = safeRequireChild(uiFolder, "Theme")
	if type(themeModule) == "table" and type((themeModule :: { [string]: any }).Asset) == "table" then
		for _, assetId in pairs((themeModule :: { [string]: any }).Asset :: { [string]: any }) do
			if type(assetId) == "string" then
				addAssetStringToStage(assetId, audioUiStage, seenKeys)
			end
		end
	end

	local stages: { PreloadStage } = { mapStage, modelsStage, audioUiStage }
	local totalAssets = 0
	for _, stage in ipairs(stages) do
		totalAssets += stage.TotalKeys
	end

	local loadedAssets = 0
	if totalAssets > 0 then
		for _, stage in ipairs(stages) do
			if shouldAbort() then
				break
			end
			local entryCount = #stage.Entries
			if entryCount > 0 then
				setCaption(formatStageCaption(stage.Caption, currentProgress, loadedAssets, totalAssets))
				local idx = 1
				while idx <= entryCount and not shouldAbort() do
					local stopIdx = math.min(idx + CHUNK_SIZE - 1, entryCount)
					local chunkTargets: { PreloadTarget } = {}
					local chunkKeyCount = 0
					for j = idx, stopIdx do
						local entry = stage.Entries[j]
						table.insert(chunkTargets, entry.Target)
						chunkKeyCount += entry.KeyCount
					end

					local baseLoaded = loadedAssets
					local chunkDone = 0
					local chunkSeen: { [string]: boolean } = {}

					pcall(function()
						ContentProvider:PreloadAsync(
							chunkTargets :: { any },
							function(contentId: string, _status: Enum.AssetFetchStatus)
								if shouldAbort() then
									return
								end
								local normKey = normalizeAssetId(contentId) or contentId
								if not chunkSeen[normKey] and chunkDone < chunkKeyCount then
									chunkSeen[normKey] = true
									chunkDone += 1
									local nextLoaded = math.min(baseLoaded + chunkDone, totalAssets)
									if nextLoaded > loadedAssets then
										loadedAssets = nextLoaded
										local frac = STAGE2_START
											+ (STAGE2_END - STAGE2_START) * (loadedAssets / totalAssets)
										setProgress(frac)
										setCaption(
											formatStageCaption(
												stage.Caption,
												currentProgress,
												loadedAssets,
												totalAssets
											)
										)
									end
								end
							end
						)
					end)

					if shouldAbort() then
						break
					end

					local reconciled = math.min(baseLoaded + chunkKeyCount, totalAssets)
					if reconciled > loadedAssets then
						loadedAssets = reconciled
						local frac = STAGE2_START
							+ (STAGE2_END - STAGE2_START) * (loadedAssets / totalAssets)
						setProgress(frac)
						setCaption(
							formatStageCaption(stage.Caption, currentProgress, loadedAssets, totalAssets)
						)
					end

					idx = stopIdx + 1
				end
			end
		end
	end

	-- Release temporary Sound instances created for AudioConfig preloading
	for _, tempSound in ipairs(tempSounds) do
		tempSound:Destroy()
	end
	table.clear(tempSounds)

	if shouldAbort() then
		return
	end

	setProgress(STAGE2_END)

	-- =========================================================================
	-- STAGE 3 (90% -> 100%): Wait for ClientBooted & finish cleanly
	-- =========================================================================
	setCaption(COPY.ClientBoot)

	local bootWaitStart = os.clock()
	while localPlayer:GetAttribute("ClientBooted") ~= true and not shouldAbort() do
		local dt = os.clock() - bootWaitStart
		setProgress(STAGE2_END + (STAGE3_WAIT_CAP - STAGE2_END) * (1 - math.exp(-dt * 0.8)))
		task.wait(0.05)
	end
	if shouldAbort() then
		return
	end

	finishAndFadeOut()
end)
