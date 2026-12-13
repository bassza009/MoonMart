--!strict
--[[
	Moon Mart — Ruled-Paper Settings Renderer & Client Settings State
	Shared between the Title Notebook (InShift = false) and the in-shift Duty Book (InShift = true).
	Matches RulebookSections' staff duty notebook aesthetic (DutyPaper/StripPaper, Ballpoint ink,
	DriedBlood headings, >= 44px touch targets) and persists via Shared.SaveSettings / ProfileSync.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Remotes = require(Shared.Network.Remotes)
local HudLayoutEditor = require(Shared.UI.HudLayoutEditor)
local HudLayoutStore = require(Shared.UI.HudLayoutStore)
local Theme = require(Shared.UI.Theme)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type LocaleCode = Types.LocaleCode
type ControlHoldMode = Types.ControlHoldMode
type ShaderQuality = Types.ShaderQuality
type CustomHudLayoutMap = Types.CustomHudLayoutMap

export type SettingsState = {
	Locale: LocaleCode,
	ShaderQuality: ShaderQuality,
	LowDetail: boolean,
	BrightMode: boolean,
	ShadowsEnabled: boolean,
	CameraBob: boolean,
	ReduceFlashing: boolean,
	Fov: number,
	MasterVolume: number,
	AmbienceVolume: number,
	SfxVolume: number,
	Muted: boolean,
	Sensitivity: number,
	InvertY: boolean,
	SprintMode: ControlHoldMode,
	CrouchMode: ControlHoldMode,
	CrosshairEnabled: boolean,
	CustomHudLayout: CustomHudLayoutMap,
	UnstuckCooldownUntil: number,
}

export type RenderContext = {
	InShift: boolean,
	CloseBook: (() -> ())?,
}

export type Metrics = {
	LinePitch: number,
	NumberX: number,
	TextX: number,
	RightGutter: number,
	WritingWidth: number?,
	TitleSize: number,
	NoteSize: number,
	ZIndex: number,
}

local SettingsPanel = {}

local UNSTUCK_COOLDOWN_SEC = 30
local SAVE_DEBOUNCE_SEC = 0.35
local IN_FLIGHT_GRACE_SEC = 2.0
local CONTROL_HEIGHT = Theme.MinTouchTarget -- >= 44px touch target everywhere
local HAND_BOLD = Theme.FontFace.HandBold

local DEFAULT_METRICS: Metrics = table.freeze({
	LinePitch = 32,
	NumberX = 56,
	TextX = 94,
	RightGutter = 26,
	WritingWidth = 588,
	TitleSize = Theme.TextSize.Lead,
	NoteSize = Theme.TextSize.Label,
	ZIndex = 13,
})

local state: SettingsState = {
	Locale = i18n.GetLocale(),
	ShaderQuality = "Medium",
	LowDetail = false,
	BrightMode = false,
	ShadowsEnabled = true,
	CameraBob = true,
	ReduceFlashing = false,
	Fov = 70,
	MasterVolume = 1.0,
	AmbienceVolume = 0.72,
	SfxVolume = 0.92,
	Muted = false,
	Sensitivity = 1.0,
	InvertY = false,
	SprintMode = "Hold",
	CrouchMode = "Toggle",
	CrosshairEnabled = true,
	CustomHudLayout = {
		Touch = {},
		Desktop = {},
	},
	UnstuckCooldownUntil = 0,
}

local changeListeners: { (SettingsState) -> () } = {}
local activeScrollCleanups: { [ScrollingFrame]: () -> () } = {}

local hasHydratedFromServer = false
local isHydratingFromServer = false
local isSyncingFromHudStore = false
local lastServerSettings: { [string]: any } = {}
local pendingPatch: { [string]: any } = {}
local inFlightPatch: { [string]: { Value: any, SentAt: number } } = {}
local saveDebounceToken = 0

local function cloneHudMap(map: CustomHudLayoutMap): CustomHudLayoutMap
	return HudLayoutStore.SanitizeMap(map)
end

local function cloneState(): SettingsState
	return {
		Locale = state.Locale,
		ShaderQuality = state.ShaderQuality,
		LowDetail = state.LowDetail,
		BrightMode = state.BrightMode,
		ShadowsEnabled = state.ShadowsEnabled,
		CameraBob = state.CameraBob,
		ReduceFlashing = state.ReduceFlashing,
		Fov = state.Fov,
		MasterVolume = state.MasterVolume,
		AmbienceVolume = state.AmbienceVolume,
		SfxVolume = state.SfxVolume,
		Muted = state.Muted,
		Sensitivity = state.Sensitivity,
		InvertY = state.InvertY,
		SprintMode = state.SprintMode,
		CrouchMode = state.CrouchMode,
		CrosshairEnabled = state.CrosshairEnabled,
		CustomHudLayout = cloneHudMap(state.CustomHudLayout),
		UnstuckCooldownUntil = state.UnstuckCooldownUntil,
	}
end

local function deepCopyVal<T>(val: T): T
	if type(val) ~= "table" then
		return val
	end
	local copy: { [any]: any } = {}
	for k, v in pairs(val :: { [any]: any }) do
		copy[k] = deepCopyVal(v)
	end
	return (copy :: any) :: T
end

local function hudLayoutsEqual(a: CustomHudLayoutMap, b: CustomHudLayoutMap): boolean
	for _, profileName in ipairs({ "Touch", "Desktop" }) do
		local mapA = (a :: any)[profileName] :: { [string]: Types.HudSlotTransform }
		local mapB = (b :: any)[profileName] :: { [string]: Types.HudSlotTransform }
		for k, va in pairs(mapA) do
			local vb = mapB[k]
			if not vb then
				return false
			end
			if math.abs(va.XScale - vb.XScale) > 1e-4 or math.abs(va.YScale - vb.YScale) > 1e-4 or math.abs(va.Scale - vb.Scale) > 1e-3 then
				return false
			end
		end
		for k in pairs(mapB) do
			if mapA[k] == nil then
				return false
			end
		end
	end
	return true
end

local function settingValuesEqual(key: string, a: any, b: any): boolean
	if key == "CustomHudLayout" then
		if type(a) ~= "table" or type(b) ~= "table" then
			return false
		end
		return hudLayoutsEqual(HudLayoutStore.SanitizeMap(a), HudLayoutStore.SanitizeMap(b))
	end
	if type(a) == "number" and type(b) == "number" then
		return math.abs(a - b) <= 1e-4
	end
	return a == b
end

local function notifyListeners()
	local snapshot = cloneState()
	local listeners = table.clone(changeListeners)
	for _, cb in ipairs(listeners) do
		task.spawn(cb, snapshot)
	end
end

local function scheduleSavePatch()
	if not RunService:IsClient() then
		return
	end
	saveDebounceToken += 1
	local myToken = saveDebounceToken
	task.delay(SAVE_DEBOUNCE_SEC, function()
		if myToken ~= saveDebounceToken or next(pendingPatch) == nil then
			return
		end
		local toSend = pendingPatch
		pendingPatch = {}
		local now = os.clock()
		for k, v in pairs(toSend) do
			inFlightPatch[k] = {
				Value = deepCopyVal(v),
				SentAt = now,
			}
		end
		local ok, ev = pcall(function()
			return Remotes.GetEvent("Shared", "SaveSettings")
		end)
		if ok and ev then
			ev:FireServer(toSend)
		end
	end)
end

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

local function formatCooldownText(remSec: number): string
	local secs = math.max(1, math.ceil(remSec))
	if i18n.HasKey("settings.unstuck_cd") then
		local txt = i18n.Translate("settings.unstuck_cd", { sec = secs, seconds = secs, s = secs })
		if not string.find(txt, tostring(secs), 1, true) then
			return `{txt} ({secs}s)`
		end
		return txt
	end
	return `Unstuck ({secs}s)`
end

local function roundStep(val: number, step: number): number
	return math.round(val / step) * step
end

local function applyPatchInternal(patch: { [string]: any }, fromServer: boolean): boolean
	local changed = false
	local persistentDirty = false

	local function recordPersistent(field: string)
		if not fromServer then
			pendingPatch[field] = deepCopyVal((state :: any)[field])
			persistentDirty = true
		end
	end

	local function applyBool(field: string)
		local v = patch[field]
		if typeof(v) == "boolean" and (state :: any)[field] ~= v then
			(state :: any)[field] = v
			changed = true
			recordPersistent(field)
		end
	end

	local function applyNumber(field: string, minVal: number, maxVal: number, precision: number?)
		local raw = patch[field]
		if typeof(raw) == "number" and raw == raw and math.abs(raw) < math.huge then
			local clamped = math.clamp(raw, minVal, maxVal)
			if precision then
				clamped = roundStep(clamped, precision)
				clamped = math.clamp(clamped, minVal, maxVal)
			end
			local cur = (state :: any)[field] :: number
			if math.abs(cur - clamped) > 1e-4 then
				(state :: any)[field] = clamped
				changed = true
				recordPersistent(field)
			end
		end
	end

	if patch.Locale == "th" or patch.Locale == "en" then
		if state.Locale ~= patch.Locale then
			state.Locale = patch.Locale
			changed = true
			recordPersistent("Locale")
		end
		if i18n.GetLocale() ~= state.Locale then
			i18n.SetLocale(state.Locale)
		end
	end

	applyBool("LowDetail")
	applyBool("BrightMode")
	applyBool("ShadowsEnabled")
	applyBool("CameraBob")
	applyBool("ReduceFlashing")
	applyBool("Muted")
	applyBool("InvertY")
	applyBool("CrosshairEnabled")

	applyNumber("Fov", 65, 95, 1)
	applyNumber("MasterVolume", 0, 1, 0.01)
	applyNumber("AmbienceVolume", 0, 1, 0.01)
	applyNumber("SfxVolume", 0, 1, 0.01)
	applyNumber("Sensitivity", 0.5, 2.0, 0.05)

	if patch.ShaderQuality == "Off" or patch.ShaderQuality == "Medium" or patch.ShaderQuality == "High" then
		if state.ShaderQuality ~= patch.ShaderQuality then
			state.ShaderQuality = patch.ShaderQuality
			changed = true
			recordPersistent("ShaderQuality")
		end
	end

	if patch.SprintMode == "Hold" or patch.SprintMode == "Toggle" then
		if state.SprintMode ~= patch.SprintMode then
			state.SprintMode = patch.SprintMode
			changed = true
			recordPersistent("SprintMode")
		end
	end

	if patch.CrouchMode == "Hold" or patch.CrouchMode == "Toggle" then
		if state.CrouchMode ~= patch.CrouchMode then
			state.CrouchMode = patch.CrouchMode
			changed = true
			recordPersistent("CrouchMode")
		end
	end

	if type(patch.CustomHudLayout) == "table" then
		local cleanLayout = HudLayoutStore.SanitizeMap(patch.CustomHudLayout)
		if not hudLayoutsEqual(state.CustomHudLayout, cleanLayout) then
			state.CustomHudLayout = cleanLayout
			changed = true
			recordPersistent("CustomHudLayout")
		end
		if not isSyncingFromHudStore then
			isSyncingFromHudStore = true
			HudLayoutStore.HydrateFromRaw(cleanLayout)
			isSyncingFromHudStore = false
		end
	end

	-- Ephemeral cooldown state (never queued to SaveSettings)
	if typeof(patch.UnstuckCooldownUntil) == "number" then
		local nextCd = math.max(0, patch.UnstuckCooldownUntil)
		if math.abs(state.UnstuckCooldownUntil - nextCd) > 1e-4 then
			state.UnstuckCooldownUntil = nextCd
			changed = true
		end
	end

	if persistentDirty then
		scheduleSavePatch()
	end

	return changed
end

function SettingsPanel.GetState(): SettingsState
	return cloneState()
end

function SettingsPanel.Update(patch: { [string]: any })
	if type(patch) ~= "table" then
		return
	end
	if applyPatchInternal(patch, false) then
		notifyListeners()
	end
end

function SettingsPanel.HydrateFromProfile(profile: unknown)
	if type(profile) ~= "table" then
		return
	end
	local rawProfile = profile :: { [string]: any }
	if type(rawProfile.Settings) ~= "table" then
		return
	end
	local srv = rawProfile.Settings :: { [string]: any }
	local now = os.clock()
	local hydratePatch: { [string]: any } = {}

	local keys = {
		"Locale",
		"ShaderQuality",
		"LowDetail",
		"BrightMode",
		"ShadowsEnabled",
		"CameraBob",
		"ReduceFlashing",
		"Fov",
		"MasterVolume",
		"AmbienceVolume",
		"SfxVolume",
		"Muted",
		"Sensitivity",
		"InvertY",
		"SprintMode",
		"CrouchMode",
		"CrosshairEnabled",
		"CustomHudLayout",
	}

	for _, k in ipairs(keys) do
		local srvVal = srv[k]
		if srvVal ~= nil then
			-- Never overwrite unsent local edits
			if pendingPatch[k] ~= nil then
				continue
			end
			-- Check in-flight acknowledgement
			local flight = inFlightPatch[k]
			if flight then
				if settingValuesEqual(k, srvVal, flight.Value) then
					inFlightPatch[k] = nil
				elseif (now - flight.SentAt) < IN_FLIGHT_GRACE_SEC then
					continue
				else
					inFlightPatch[k] = nil
				end
			end

			-- Apply only on initial hydration or when server value differs from last server snapshot
			if not hasHydratedFromServer or not settingValuesEqual(k, srvVal, lastServerSettings[k]) then
				hydratePatch[k] = srvVal
			end
			lastServerSettings[k] = deepCopyVal(srvVal)
		end
	end

	hasHydratedFromServer = true

	if next(hydratePatch) ~= nil then
		isHydratingFromServer = true
		local changed = applyPatchInternal(hydratePatch, true)
		isHydratingFromServer = false
		if changed then
			notifyListeners()
		end
	end
end

function SettingsPanel.OnChanged(cb: (SettingsState) -> ()): () -> ()
	table.insert(changeListeners, cb)
	local active = true
	return function()
		if not active then
			return
		end
		active = false
		local idx = table.find(changeListeners, cb)
		if idx then
			table.remove(changeListeners, idx)
		end
	end
end

local function clearScroll(scroll: ScrollingFrame)
	local prevCleanup = activeScrollCleanups[scroll]
	if prevCleanup then
		activeScrollCleanups[scroll] = nil
		prevCleanup()
	end
	for _, ch in ipairs(scroll:GetChildren()) do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
end

function SettingsPanel.Clear(scroll: ScrollingFrame)
	clearScroll(scroll)
end

local function makePaperButton(
	parent: GuiObject,
	name: string,
	pos: UDim2,
	size: UDim2,
	text: string,
	z: number,
	accentColor: Color3?
): (TextButton, UIStroke)
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.Position = pos
	btn.Size = size
	btn.BackgroundColor3 = Theme.Color.StripPaper
	btn.BackgroundTransparency = 0
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.FontFace = HAND_BOLD
	btn.TextSize = Theme.TextSize.Body
	btn.TextColor3 = accentColor or Theme.Color.Ballpoint
	btn.TextTruncate = Enum.TextTruncate.AtEnd
	btn.Text = text
	btn.ZIndex = z
	btn.Parent = parent
	Theme.Corner(btn, 4)
	local stroke = Theme.Stroke(btn, accentColor or Theme.Color.Ballpoint, 1.2, 0.45)
	return btn, stroke
end

local function addRuledLine(row: Frame, yOffset: number, z: number)
	local line = Instance.new("Frame")
	line.Name = "RuledLine"
	line.Position = UDim2.new(0, 2, 0, yOffset)
	line.Size = UDim2.new(1, -4, 0, 1)
	line.BackgroundColor3 = Theme.Color.Ballpoint
	line.BackgroundTransparency = Theme.Alpha.RuledLine
	line.BorderSizePixel = 0
	line.ZIndex = z
	line.Parent = row
end

function SettingsPanel.Render(scroll: ScrollingFrame, ctx: RenderContext?, metrics: Metrics?)
	clearScroll(scroll)

	local m: Metrics = metrics or DEFAULT_METRICS
	local context: RenderContext = ctx or { InShift = false }
	local z = m.ZIndex or 13
	local writingW = m.WritingWidth
	if not writingW then
		local absW = scroll.AbsoluteSize.X
		writingW = math.max(200, (if absW > 0 then absW else 340) - m.TextX - m.RightGutter)
	end
	local isNarrow = (writingW :: number) < 380

	local alive = true
	local unsubChanged: (() -> ())? = nil
	local unsubLocale: (() -> ())? = nil
	local ancestryConn: RBXScriptConnection? = nil

	local function cleanup()
		if not alive then
			return
		end
		alive = false
		if unsubChanged then
			unsubChanged()
			unsubChanged = nil
		end
		if unsubLocale then
			unsubLocale()
			unsubLocale = nil
		end
		if ancestryConn then
			ancestryConn:Disconnect()
			ancestryConn = nil
		end
	end
	activeScrollCleanups[scroll] = cleanup

	local sentinel = Instance.new("Frame")
	sentinel.Name = "SettingsRenderSentinel"
	sentinel.Size = UDim2.fromOffset(0, 0)
	sentinel.BackgroundTransparency = 1
	sentinel.Visible = false
	sentinel.LayoutOrder = -1
	sentinel.Parent = scroll

	ancestryConn = sentinel.AncestryChanged:Connect(function(_, newParent)
		if newParent == nil then
			cleanup()
			if activeScrollCleanups[scroll] == cleanup then
				activeScrollCleanups[scroll] = nil
			end
		end
	end)

	local layoutOrder = 0
	local function nextOrder(): number
		layoutOrder += 1
		return layoutOrder
	end

	local function addSectionHeader(key: string, fallback: string)
		local rowH = math.max(36, m.LinePitch + 6)
		local row = Instance.new("Frame")
		row.Name = `Section_{key}`
		row.LayoutOrder = nextOrder()
		row.Size = UDim2.new(1, -8, 0, rowH)
		row.BackgroundTransparency = 1
		row.BorderSizePixel = 0
		row.ZIndex = z
		row.Parent = scroll

		addRuledLine(row, rowH - 1, z - 1)

		local heading = Instance.new("TextLabel")
		heading.Name = "Heading"
		heading.Position = UDim2.new(0, m.TextX, 0, 4)
		heading.Size = UDim2.new(1, -(m.TextX + 8), 0, rowH - 8)
		heading.BackgroundTransparency = 1
		heading.FontFace = HAND_BOLD
		heading.TextSize = math.max(Theme.TextSize.Lead, m.TitleSize)
		heading.TextColor3 = Theme.Color.DriedBlood
		heading.TextXAlignment = Enum.TextXAlignment.Left
		heading.TextYAlignment = Enum.TextYAlignment.Bottom
		heading.TextTruncate = Enum.TextTruncate.AtEnd
		heading.Text = translateOr(key, fallback)
		heading.ZIndex = z + 1
		heading.Parent = row
	end

	local function makeSettingRow(name: string): (Frame, Frame)
		local labelH = if isNarrow then math.max(26, m.LinePitch) else 0
		local controlAreaH = CONTROL_HEIGHT + 8 -- 52px
		local totalH = if isNarrow then (labelH + controlAreaH + 4) else (CONTROL_HEIGHT + 12)

		local row = Instance.new("Frame")
		row.Name = name
		row.LayoutOrder = nextOrder()
		row.Size = UDim2.new(1, -8, 0, totalH)
		row.BackgroundTransparency = 1
		row.BorderSizePixel = 0
		row.ZIndex = z
		row.Parent = scroll

		addRuledLine(row, totalH - 1, z - 1)

		local ctrlHolder = Instance.new("Frame")
		ctrlHolder.Name = "Controls"
		ctrlHolder.BackgroundTransparency = 1
		ctrlHolder.BorderSizePixel = 0
		ctrlHolder.ZIndex = z + 1
		ctrlHolder.Parent = row

		if isNarrow then
			ctrlHolder.Position = UDim2.new(0, m.TextX, 0, labelH + 2)
			ctrlHolder.Size = UDim2.new(1, -(m.TextX + 8), 0, CONTROL_HEIGHT)
		else
			local ctrlW = math.min(248, math.floor((writingW :: number) * 0.48))
			ctrlHolder.AnchorPoint = Vector2.new(1, 0.5)
			ctrlHolder.Position = UDim2.new(1, -8, 0.5, -1)
			ctrlHolder.Size = UDim2.fromOffset(ctrlW, CONTROL_HEIGHT)
		end

		return row, ctrlHolder
	end

	local function addSettingLabel(row: Frame, key: string, fallback: string)
		local lbl = Instance.new("TextLabel")
		lbl.Name = "Label"
		lbl.BackgroundTransparency = 1
		lbl.Font = Theme.Font.Hand
		lbl.TextSize = math.max(Theme.TextSize.Body, m.NoteSize)
		lbl.TextColor3 = Theme.Color.Ballpoint
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.TextTruncate = Enum.TextTruncate.AtEnd
		lbl.Text = translateOr(key, fallback)
		lbl.ZIndex = z + 1
		lbl.Parent = row
		if isNarrow then
			lbl.Position = UDim2.new(0, m.TextX, 0, 2)
			lbl.Size = UDim2.new(1, -(m.TextX + 8), 0, math.max(24, m.LinePitch - 2))
			lbl.TextYAlignment = Enum.TextYAlignment.Center
		else
			local ctrlW = math.min(248, math.floor((writingW :: number) * 0.48))
			lbl.Position = UDim2.new(0, m.TextX, 0, 0)
			lbl.Size = UDim2.new(1, -(m.TextX + ctrlW + 18), 1, -2)
			lbl.TextYAlignment = Enum.TextYAlignment.Center
		end
	end

	type Painter = (SettingsState) -> ()
	local painters: { Painter } = {}

	local function paintOptionButton(btn: TextButton, stroke: UIStroke, active: boolean)
		btn.BackgroundColor3 = if active then Theme.Color.Cream else Theme.Color.PaperShade
		btn.TextColor3 = if active then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted
		btn.FontFace = if active then HAND_BOLD else Font.fromEnum(Theme.Font.Hand)
		stroke.Color = if active then Theme.Color.DriedBlood else Theme.Color.Ballpoint
		stroke.Thickness = if active then 1.8 else 1
		stroke.Transparency = if active then 0.15 else 0.65
	end

	local function addMultiOptionRow<T>(
		name: string,
		labelKey: string,
		labelFallback: string,
		options: { { Name: string?, Value: T, Text: string } },
		getActiveValue: (SettingsState) -> T,
		onChoose: (T) -> ()
	)
		local row, holder = makeSettingRow(name)
		addSettingLabel(row, labelKey, labelFallback)

		local count = #options
		local gap = if count >= 3 then 6 else 8
		local availW = if isNarrow then math.min(248, writingW :: number) else math.min(248, math.floor((writingW :: number) * 0.48))
		local btnW = math.floor((availW - gap * math.max(0, count - 1)) / math.max(1, count))
		local entries: { { Btn: TextButton, Stroke: UIStroke, Value: T } } = {}

		for idx, opt in ipairs(options) do
			local btn, stroke = makePaperButton(
				holder,
				opt.Name or `Option_{idx}`,
				UDim2.fromOffset((idx - 1) * (btnW + gap), 0),
				UDim2.fromOffset(btnW, CONTROL_HEIGHT),
				opt.Text,
				z + 2
			)
			btn.Activated:Connect(function()
				onChoose(opt.Value)
			end)
			table.insert(entries, { Btn = btn, Stroke = stroke, Value = opt.Value })
		end

		table.insert(painters, function(s: SettingsState)
			local activeVal = getActiveValue(s)
			for _, entry in ipairs(entries) do
				paintOptionButton(entry.Btn, entry.Stroke, activeVal == entry.Value)
			end
		end)
	end

	local function addTwoOptionRow(
		name: string,
		labelKey: string,
		labelFallback: string,
		leftText: string,
		rightText: string,
		isLeftActive: (SettingsState) -> boolean,
		onChooseLeft: () -> (),
		onChooseRight: () -> ()
	)
		addMultiOptionRow(
			name,
			labelKey,
			labelFallback,
			{
				{ Name = "LeftOption", Value = true, Text = leftText },
				{ Name = "RightOption", Value = false, Text = rightText },
			},
			isLeftActive,
			function(isLeft: boolean)
				if isLeft then
					onChooseLeft()
				else
					onChooseRight()
				end
			end
		)
	end

	local function addToggleRow(name: string, labelKey: string, labelFallback: string, field: string)
		local onText = translateOr("settings.on", "On")
		local offText = translateOr("settings.off", "Off")
		addTwoOptionRow(
			name,
			labelKey,
			labelFallback,
			onText,
			offText,
			function(s: SettingsState)
				return (s :: any)[field] == true
			end,
			function()
				SettingsPanel.Update({ [field] = true })
			end,
			function()
				SettingsPanel.Update({ [field] = false })
			end
		)
	end

	local function addStepperRow(
		name: string,
		labelKey: string,
		labelFallback: string,
		field: string,
		minVal: number,
		maxVal: number,
		step: number,
		formatFn: (number) -> string
	)
		local row, holder = makeSettingRow(name)
		addSettingLabel(row, labelKey, labelFallback)

		local stepBtnW = Theme.MinTouchTarget -- 44px wide x 44px tall
		local valW = if isNarrow then math.min(92, (writingW :: number) - stepBtnW * 2 - 16) else 88

		local minusBtn = makePaperButton(
			holder,
			"MinusBtn",
			UDim2.fromOffset(0, 0),
			UDim2.fromOffset(stepBtnW, CONTROL_HEIGHT),
			"-",
			z + 2
		)
		minusBtn.TextSize = Theme.TextSize.Heading

		local valBox = Instance.new("Frame")
		valBox.Name = "ValueBox"
		valBox.Position = UDim2.fromOffset(stepBtnW + 6, 0)
		valBox.Size = UDim2.fromOffset(valW, CONTROL_HEIGHT)
		valBox.BackgroundColor3 = Theme.Color.DutyPaper
		valBox.BorderSizePixel = 0
		valBox.ZIndex = z + 2
		valBox.Parent = holder
		Theme.Corner(valBox, 4)
		Theme.Stroke(valBox, Theme.Color.Ballpoint, 1, 0.72)

		local valLbl = Instance.new("TextLabel")
		valLbl.Name = "ValueText"
		valLbl.Size = UDim2.fromScale(1, 1)
		valLbl.BackgroundTransparency = 1
		valLbl.Font = Theme.Font.Machine
		valLbl.TextSize = Theme.TextSize.Body
		valLbl.TextColor3 = Theme.Color.Ballpoint
		valLbl.Text = formatFn((state :: any)[field] :: number)
		valLbl.ZIndex = z + 3
		valLbl.Parent = valBox

		local plusBtn = makePaperButton(
			holder,
			"PlusBtn",
			UDim2.fromOffset(stepBtnW + 6 + valW + 6, 0),
			UDim2.fromOffset(stepBtnW, CONTROL_HEIGHT),
			"+",
			z + 2
		)
		plusBtn.TextSize = Theme.TextSize.Heading

		minusBtn.Activated:Connect(function()
			local cur = (state :: any)[field] :: number
			SettingsPanel.Update({ [field] = math.clamp(roundStep(cur - step, step), minVal, maxVal) })
		end)
		plusBtn.Activated:Connect(function()
			local cur = (state :: any)[field] :: number
			SettingsPanel.Update({ [field] = math.clamp(roundStep(cur + step, step), minVal, maxVal) })
		end)

		table.insert(painters, function(s: SettingsState)
			local v = (s :: any)[field] :: number
			valLbl.Text = formatFn(v)
			minusBtn.TextColor3 = if v <= minVal + 1e-4 then Theme.Color.PaperInkMuted else Theme.Color.Ballpoint
			plusBtn.TextColor3 = if v >= maxVal - 1e-4 then Theme.Color.PaperInkMuted else Theme.Color.Ballpoint
		end)
	end

	-- 1. Graphics
	addSectionHeader("settings.sec_graphic", "Graphics")
	addMultiOptionRow(
		"Row_Shader",
		"settings.shader",
		"Shader",
		{
			{ Name = "Option_Off", Value = "Off" :: ShaderQuality, Text = translateOr("settings.shader_off", "Off") },
			{ Name = "Option_Medium", Value = "Medium" :: ShaderQuality, Text = translateOr("settings.shader_medium", "Med") },
			{ Name = "Option_High", Value = "High" :: ShaderQuality, Text = translateOr("settings.shader_high", "High") },
		},
		function(s: SettingsState): ShaderQuality
			return s.ShaderQuality
		end,
		function(nextQuality: ShaderQuality)
			SettingsPanel.Update({ ShaderQuality = nextQuality })
		end
	)
	addToggleRow("Row_LowDetail", "settings.low_detail", "Low Detail", "LowDetail")
	addToggleRow("Row_Shadows", "settings.shadows", "Shadows", "ShadowsEnabled")
	addTwoOptionRow(
		"Row_Brightness",
		"settings.brightness",
		"Brightness",
		translateOr("settings.bright_normal", "Normal"),
		translateOr("settings.bright_high", "Bright"),
		function(s: SettingsState)
			return not s.BrightMode
		end,
		function()
			SettingsPanel.Update({ BrightMode = false })
		end,
		function()
			SettingsPanel.Update({ BrightMode = true })
		end
	)
	addToggleRow("Row_CameraBob", "settings.camera_bob", "Camera Bob", "CameraBob")
	addToggleRow("Row_ReduceFlashing", "settings.reduce_flashing", "Reduce Flashing", "ReduceFlashing")
	addStepperRow("Row_Fov", "settings.fov", "Field of View (FOV)", "Fov", 65, 95, 5, function(v: number)
		return `{math.round(v)}°`
	end)

	-- 2. Audio
	addSectionHeader("settings.sec_audio", "Audio")
	local function formatPct(v: number): string
		return `{math.round(v * 100)}%`
	end
	addStepperRow("Row_MasterVol", "settings.master_vol", "Master Volume", "MasterVolume", 0, 1, 0.1, formatPct)
	addStepperRow("Row_AmbienceVol", "settings.ambience_vol", "Ambience / BGM", "AmbienceVolume", 0, 1, 0.1, formatPct)
	addStepperRow("Row_SfxVol", "settings.sfx_vol", "SFX Volume", "SfxVolume", 0, 1, 0.1, formatPct)
	addToggleRow("Row_Mute", "settings.mute", "Mute All", "Muted")

	-- 3. Controls & Language
	addSectionHeader("settings.sec_controls", "Controls & Language")
	addTwoOptionRow(
		"Row_Language",
		"settings.language",
		"Language",
		"ไทย",
		"English",
		function()
			return i18n.GetLocale() == "th"
		end,
		function()
			i18n.SetLocale("th")
			Remotes.GetEvent("Shared", "SetLocale"):FireServer("th")
			SettingsPanel.Update({ Locale = "th" })
		end,
		function()
			i18n.SetLocale("en")
			Remotes.GetEvent("Shared", "SetLocale"):FireServer("en")
			SettingsPanel.Update({ Locale = "en" })
		end
	)
	addStepperRow("Row_Sensitivity", "settings.sensitivity", "Mouse Sensitivity", "Sensitivity", 0.5, 2.0, 0.25, function(v: number)
		local formatted = string.gsub(string.format("%.2f", v), "(%.%d)0$", "%1")
		return `{formatted}x`
	end)
	addToggleRow("Row_InvertY", "settings.invert_y", "Invert Y-Axis", "InvertY")

	local holdText = translateOr("settings.mode_hold", "Hold")
	local toggleText = translateOr("settings.mode_toggle", "Toggle")
	addTwoOptionRow(
		"Row_SprintMode",
		"settings.sprint_mode",
		"Sprint Mode",
		holdText,
		toggleText,
		function(s: SettingsState)
			return s.SprintMode == "Hold"
		end,
		function()
			SettingsPanel.Update({ SprintMode = "Hold" })
		end,
		function()
			SettingsPanel.Update({ SprintMode = "Toggle" })
		end
	)
	addTwoOptionRow(
		"Row_CrouchMode",
		"settings.crouch_mode",
		"Crouch Mode",
		holdText,
		toggleText,
		function(s: SettingsState)
			return s.CrouchMode == "Hold"
		end,
		function()
			SettingsPanel.Update({ CrouchMode = "Hold" })
		end,
		function()
			SettingsPanel.Update({ CrouchMode = "Toggle" })
		end
	)
	addToggleRow("Row_Crosshair", "settings.crosshair", "Center Crosshair", "CrosshairEnabled")

	do
		local row, holder = makeSettingRow("Row_CustomLayout")
		addSettingLabel(row, "settings.custom_layout", "Button Layout")

		local btnW = if isNarrow then math.min(244, writingW :: number) else 244
		local customBtn = makePaperButton(
			holder,
			"CustomizeHudBtn",
			UDim2.fromOffset(0, 0),
			UDim2.fromOffset(btnW, CONTROL_HEIGHT),
			translateOr("settings.custom_layout_btn", "Customize HUD"),
			z + 2,
			Theme.Color.Ballpoint
		)

		customBtn.Activated:Connect(function()
			local hostGui = scroll:FindFirstAncestorOfClass("ScreenGui")
			local rulebookModal = scroll:FindFirstAncestor("RulebookModal") :: GuiObject?
			local rulebookShadow = if hostGui and rulebookModal
				then hostGui:FindFirstChild("RulebookShadow") :: GuiObject?
				else nil
			local bookFitLayer = scroll:FindFirstAncestor("BookFitLayer") :: GuiObject?

			local hiddenItems: { { Obj: GuiObject, WasVisible: boolean } } = {}
			local function hideTemp(obj: GuiObject?)
				if obj and obj.Visible then
					table.insert(hiddenItems, { Obj = obj, WasVisible = obj.Visible })
					obj.Visible = false
				end
			end

			if context.InShift then
				hideTemp(rulebookModal)
				hideTemp(rulebookShadow)
			else
				hideTemp(bookFitLayer)
			end

			HudLayoutEditor.Open(function()
				if hostGui and hostGui.Parent and hostGui.Enabled then
					if context.InShift and Players.LocalPlayer:GetAttribute("InTitleMenu") == true then
						return
					end
					for _, rec in ipairs(hiddenItems) do
						if rec.Obj and rec.Obj.Parent then
							rec.Obj.Visible = rec.WasVisible
						end
					end
				end
			end)
		end)
	end

	-- 4. System (only during an active shift)
	if context.InShift then
		addSectionHeader("settings.sec_system", "System")

		local sysRow = Instance.new("Frame")
		sysRow.Name = "Row_SystemActions"
		sysRow.LayoutOrder = nextOrder()
		local btnW = if isNarrow then math.min(256, writingW :: number) else 220
		local sysHeight = if isNarrow then (CONTROL_HEIGHT * 2 + 34) else (CONTROL_HEIGHT + 34)
		sysRow.Size = UDim2.new(1, -8, 0, sysHeight)
		sysRow.BackgroundTransparency = 1
		sysRow.BorderSizePixel = 0
		sysRow.ZIndex = z
		sysRow.Parent = scroll

		local unstuckBtn, unstuckStroke = makePaperButton(
			sysRow,
			"UnstuckBtn",
			UDim2.new(0, m.TextX, 0, 4),
			UDim2.fromOffset(btnW, CONTROL_HEIGHT),
			translateOr("settings.unstuck", "Unstuck"),
			z + 2,
			Theme.Color.Ballpoint
		)

		local exitPos = if isNarrow
			then UDim2.new(0, m.TextX, 0, 4 + CONTROL_HEIGHT + 8)
			else UDim2.new(0, m.TextX + btnW + 14, 0, 4)
		local exitBtn = makePaperButton(
			sysRow,
			"ExitToLobbyBtn",
			exitPos,
			UDim2.fromOffset(btnW, CONTROL_HEIGHT),
			translateOr("settings.exit_lobby", "Exit to Lobby"),
			z + 2,
			Theme.Color.DriedBlood
		)

		local feedbackLbl = Instance.new("TextLabel")
		feedbackLbl.Name = "SystemFeedback"
		feedbackLbl.Position = UDim2.new(0, m.TextX, 0, if isNarrow then (CONTROL_HEIGHT * 2 + 14) else (CONTROL_HEIGHT + 10))
		feedbackLbl.Size = UDim2.new(1, -(m.TextX + 8), 0, 22)
		feedbackLbl.BackgroundTransparency = 1
		feedbackLbl.Font = Theme.Font.Hand
		feedbackLbl.TextSize = Theme.TextSize.Body
		feedbackLbl.TextColor3 = Theme.Color.DriedBlood
		feedbackLbl.TextXAlignment = Enum.TextXAlignment.Left
		feedbackLbl.TextTruncate = Enum.TextTruncate.AtEnd
		feedbackLbl.Text = ""
		feedbackLbl.ZIndex = z + 2
		feedbackLbl.Parent = sysRow

		local unstuckBusy = false
		local exitBusy = false
		local feedbackToken = 0

		local function showFeedback(text: string, isError: boolean)
			feedbackToken += 1
			local myToken = feedbackToken
			feedbackLbl.TextColor3 = if isError then Theme.Color.DriedBlood else Theme.Color.Ballpoint
			feedbackLbl.Text = text
			task.delay(4.0, function()
				if alive and feedbackToken == myToken then
					feedbackLbl.Text = ""
				end
			end)
		end

		local function refreshUnstuckButton()
			local rem = state.UnstuckCooldownUntil - os.clock()
			if rem > 0 then
				unstuckBtn.Text = formatCooldownText(rem)
				unstuckBtn.BackgroundColor3 = Theme.Color.PaperShade
				unstuckBtn.TextColor3 = Theme.Color.PaperInkMuted
				unstuckStroke.Transparency = 0.65
			else
				unstuckBtn.Text = translateOr("settings.unstuck", "Unstuck")
				unstuckBtn.BackgroundColor3 = Theme.Color.StripPaper
				unstuckBtn.TextColor3 = Theme.Color.Ballpoint
				unstuckStroke.Transparency = 0.45
			end
		end

		unstuckBtn.Activated:Connect(function()
			if unstuckBusy or os.clock() < state.UnstuckCooldownUntil then
				refreshUnstuckButton()
				return
			end
			unstuckBusy = true
			task.spawn(function()
				local callOk, resOk, resInfo, resExtra = pcall(function()
					return Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("Unstuck")
				end)
				unstuckBusy = false
				if not alive then
					return
				end
				if callOk and resOk == true then
					local cd = tonumber(resInfo) or UNSTUCK_COOLDOWN_SEC
					SettingsPanel.Update({ UnstuckCooldownUntil = os.clock() + cd })
					showFeedback(translateOr("settings.unstuck_done", "Returned to safe spot."), false)
				elseif callOk and resInfo == "Cooldown" then
					local rem = tonumber(resExtra) or UNSTUCK_COOLDOWN_SEC
					SettingsPanel.Update({ UnstuckCooldownUntil = os.clock() + rem })
					showFeedback(formatCooldownText(rem), true)
				else
					showFeedback(translateOr("settings.unstuck_blocked", "Cannot unstuck right now."), true)
				end
				refreshUnstuckButton()
			end)
		end)

		exitBtn.Activated:Connect(function()
			if exitBusy then
				return
			end
			exitBusy = true
			if context.CloseBook then
				context.CloseBook()
			end
			task.spawn(function()
				pcall(function()
					Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("ReturnToMenu")
				end)
				exitBusy = false
			end)
		end)

		table.insert(painters, function()
			refreshUnstuckButton()
		end)

		-- Live countdown loop so Unstuck cooldown updates in real time and survives reopening Settings
		task.spawn(function()
			while alive and scroll.Parent do
				refreshUnstuckButton()
				task.wait(0.25)
			end
		end)
	end

	local function paintAll(s: SettingsState)
		for _, painter in ipairs(painters) do
			painter(s)
		end
	end

	paintAll(cloneState())

	unsubChanged = SettingsPanel.OnChanged(function(nextState: SettingsState)
		if alive and scroll.Parent then
			paintAll(nextState)
		end
	end)

	unsubLocale = i18n.OnLocaleChanged(function()
		if alive and scroll.Parent then
			local savedY = scroll.CanvasPosition.Y
			SettingsPanel.Render(scroll, context, m)
			task.defer(function()
				if scroll.Parent then
					scroll.CanvasPosition = Vector2.new(0, savedY)
				end
			end)
		end
	end)
end

-- Keep SettingsState.CustomHudLayout synchronized with external HudLayoutStore mutations (e.g. SetMap/ResetProfile)
HudLayoutStore.OnChanged(function(nextMap: CustomHudLayoutMap)
	if isSyncingFromHudStore or isHydratingFromServer then
		return
	end
	isSyncingFromHudStore = true
	SettingsPanel.Update({ CustomHudLayout = nextMap })
	isSyncingFromHudStore = false
end)

-- Keep SettingsState.Locale aligned when external UI toggles i18n directly
i18n.OnLocaleChanged(function(nextLoc: LocaleCode)
	if isHydratingFromServer then
		return
	end
	if state.Locale ~= nextLoc then
		state.Locale = nextLoc
		notifyListeners()
	end
end)

if RunService:IsClient() then
	task.spawn(function()
		local ok, syncEv = pcall(function()
			return Remotes.GetEvent("Shared", "ProfileSync")
		end)
		if ok and syncEv then
			syncEv.OnClientEvent:Connect(function(profile: unknown)
				SettingsPanel.HydrateFromProfile(profile)
			end)
		end
	end)
end

return SettingsPanel
