--!strict
--[[
	Moon Mart — Custom HUD Layout State & Transform Store
	Holds per-device ("Touch" | "Desktop") normalized screen overrides for editable HUD widgets.
	Consumers apply transforms non-destructively via ApplyGuiTransform using normalized center coordinates
	and a dedicated "CustomHudScale" UIScale child so existing layouts stay clean when reset.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Types = require(Shared.Types)

export type HudLayoutDeviceProfile = Types.HudLayoutDeviceProfile
export type HudSlotTransform = Types.HudSlotTransform
export type CustomHudLayoutMap = Types.CustomHudLayoutMap

export type HudTargetMeta = {
	Id: string,
	LabelKey: string,
	FallbackLabel: string,
	Category: "Touch" | "Shared",
	DefaultX: number,
	DefaultY: number,
	PreviewSize: Vector2,
	RoundShape: boolean,
}

local HudLayoutStore = {}

HudLayoutStore.BOUNDS = table.freeze({
	XMin = 0.04,
	XMax = 0.96,
	YMin = 0.08,
	YMax = 0.94,
	ScaleMin = 0.70,
	ScaleMax = 1.40,
})

local TARGETS_LIST: { HudTargetMeta } = {
	{
		Id = "Touch_Crouch",
		LabelKey = "layout.target.Touch_Crouch",
		FallbackLabel = "Crouch",
		Category = "Touch",
		DefaultX = 0.74,
		DefaultY = 0.80,
		PreviewSize = Vector2.new(66, 50),
		RoundShape = true,
	},
	{
		Id = "Touch_Sprint",
		LabelKey = "layout.target.Touch_Sprint",
		FallbackLabel = "Sprint",
		Category = "Touch",
		DefaultX = 0.82,
		DefaultY = 0.80,
		PreviewSize = Vector2.new(66, 50),
		RoundShape = true,
	},
	{
		Id = "Touch_Rulebook",
		LabelKey = "layout.target.Touch_Rulebook",
		FallbackLabel = "Manual",
		Category = "Touch",
		DefaultX = 0.74,
		DefaultY = 0.69,
		PreviewSize = Vector2.new(66, 50),
		RoundShape = true,
	},
	{
		Id = "Touch_QuickPing",
		LabelKey = "layout.target.Touch_QuickPing",
		FallbackLabel = "Ping",
		Category = "Touch",
		DefaultX = 0.82,
		DefaultY = 0.69,
		PreviewSize = Vector2.new(66, 50),
		RoundShape = true,
	},
	{
		Id = "Touch_Flashlight",
		LabelKey = "layout.target.Touch_Flashlight",
		FallbackLabel = "Flashlight",
		Category = "Touch",
		DefaultX = 0.62,
		DefaultY = 0.56,
		PreviewSize = Vector2.new(88, 46),
		RoundShape = true,
	},
	{
		Id = "Touch_Glasses",
		LabelKey = "layout.target.Touch_Glasses",
		FallbackLabel = "Glasses",
		Category = "Touch",
		DefaultX = 0.72,
		DefaultY = 0.56,
		PreviewSize = Vector2.new(88, 46),
		RoundShape = true,
	},
	{
		Id = "Touch_PutBack",
		LabelKey = "layout.target.Touch_PutBack",
		FallbackLabel = "Put Back",
		Category = "Touch",
		DefaultX = 0.82,
		DefaultY = 0.56,
		PreviewSize = Vector2.new(88, 46),
		RoundShape = true,
	},
	{
		Id = "Touch_Drop",
		LabelKey = "layout.target.Touch_Drop",
		FallbackLabel = "Drop",
		Category = "Touch",
		DefaultX = 0.92,
		DefaultY = 0.56,
		PreviewSize = Vector2.new(78, 46),
		RoundShape = true,
	},
	{
		Id = "HideExitButton",
		LabelKey = "layout.target.HideExitButton",
		FallbackLabel = "Exit Hide",
		Category = "Shared",
		DefaultX = 0.50,
		DefaultY = 0.66,
		PreviewSize = Vector2.new(132, 50),
		RoundShape = false,
	},
	{
		Id = "TodoCollapsedTab",
		LabelKey = "layout.target.TodoCollapsedTab",
		FallbackLabel = "To-Do Tab",
		Category = "Shared",
		DefaultX = 0.93,
		DefaultY = 0.44,
		PreviewSize = Vector2.new(112, 46),
		RoundShape = false,
	},
	{
		Id = "TaskNote", -- docs/23 D: the pinned current-task note, middle left
		LabelKey = "layout.target.TaskNote",
		FallbackLabel = "Task Note",
		Category = "Shared",
		DefaultX = 0.13,
		DefaultY = 0.47,
		PreviewSize = Vector2.new(270, 96),
		RoundShape = false,
	},
	{
		Id = "EquipmentDock",
		LabelKey = "layout.target.EquipmentDock",
		FallbackLabel = "Inventory Bar",
		Category = "Shared",
		DefaultX = 0.50,
		DefaultY = 0.90,
		PreviewSize = Vector2.new(310, 58),
		RoundShape = false,
	},
	{
		Id = "AudioMuteBtn",
		LabelKey = "layout.target.AudioMuteBtn",
		FallbackLabel = "Mute Icon",
		Category = "Shared",
		DefaultX = 0.95,
		DefaultY = 0.10,
		PreviewSize = Vector2.new(48, 48),
		RoundShape = true,
	},
}

local TARGET_BY_ID: { [string]: HudTargetMeta } = {}
for _, meta in ipairs(TARGETS_LIST) do
	table.freeze(meta)
	TARGET_BY_ID[meta.Id] = meta
end

HudLayoutStore.TARGETS = table.freeze(TARGETS_LIST)
HudLayoutStore.TARGET_BY_ID = table.freeze(TARGET_BY_ID)

local currentMap: CustomHudLayoutMap = {
	Touch = {},
	Desktop = {},
}

local listeners: { (CustomHudLayoutMap) -> () } = {}

local function isFiniteNumber(v: unknown): boolean
	return type(v) == "number" and v == v and math.abs(v) < math.huge
end

local function roundDecimal(val: number, decimals: number): number
	local factor = 10 ^ decimals
	return math.round(val * factor) / factor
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

local function mapsEqual(a: CustomHudLayoutMap, b: CustomHudLayoutMap): boolean
	for _, profileName in ipairs({ "Touch", "Desktop" }) do
		local bucketA = (a :: any)[profileName] :: { [string]: HudSlotTransform }
		local bucketB = (b :: any)[profileName] :: { [string]: HudSlotTransform }
		for k, va in pairs(bucketA) do
			local vb = bucketB[k]
			if not vb then
				return false
			end
			if math.abs(va.XScale - vb.XScale) > 1e-4 or math.abs(va.YScale - vb.YScale) > 1e-4 or math.abs(va.Scale - vb.Scale) > 1e-3 then
				return false
			end
		end
		for k in pairs(bucketB) do
			if bucketA[k] == nil then
				return false
			end
		end
	end
	return true
end

local function notifyChanged()
	local snapshot = cloneMap(currentMap)
	for _, cb in ipairs(table.clone(listeners)) do
		task.spawn(cb, snapshot)
	end
end

function HudLayoutStore.IsValidTarget(targetId: string): boolean
	return TARGET_BY_ID[targetId] ~= nil
end

function HudLayoutStore.GetTargetMeta(targetId: string): HudTargetMeta?
	return TARGET_BY_ID[targetId]
end

function HudLayoutStore.SanitizeTransform(raw: unknown): HudSlotTransform?
	if type(raw) ~= "table" then
		return nil
	end
	local tbl = raw :: { [string]: any }
	if not (isFiniteNumber(tbl.XScale) and isFiniteNumber(tbl.YScale) and isFiniteNumber(tbl.Scale)) then
		return nil
	end
	return {
		XScale = roundDecimal(math.clamp(tbl.XScale :: number, HudLayoutStore.BOUNDS.XMin, HudLayoutStore.BOUNDS.XMax), 4),
		YScale = roundDecimal(math.clamp(tbl.YScale :: number, HudLayoutStore.BOUNDS.YMin, HudLayoutStore.BOUNDS.YMax), 4),
		Scale = roundDecimal(math.clamp(tbl.Scale :: number, HudLayoutStore.BOUNDS.ScaleMin, HudLayoutStore.BOUNDS.ScaleMax), 2),
	}
end

function HudLayoutStore.SanitizeMap(raw: unknown): CustomHudLayoutMap
	local out: CustomHudLayoutMap = {
		Touch = {},
		Desktop = {},
	}
	if type(raw) ~= "table" then
		return out
	end
	local tbl = raw :: { [string]: any }
	for _, profileName in ipairs({ "Touch", "Desktop" }) do
		local bucket = tbl[profileName]
		if type(bucket) == "table" then
			local targetBucket = (out :: any)[profileName] :: { [string]: HudSlotTransform }
			for targetId, slotRaw in pairs(bucket :: { [any]: any }) do
				if type(targetId) == "string" and TARGET_BY_ID[targetId] ~= nil then
					local clean = HudLayoutStore.SanitizeTransform(slotRaw)
					if clean then
						targetBucket[targetId] = clean
					end
				end
			end
		end
	end
	return out
end

function HudLayoutStore.GetActiveDeviceProfile(): HudLayoutDeviceProfile
	return if UserInputService.TouchEnabled then "Touch" else "Desktop"
end

function HudLayoutStore.GetAll(): CustomHudLayoutMap
	return cloneMap(currentMap)
end

function HudLayoutStore.HydrateFromRaw(raw: unknown)
	local sanitized = HudLayoutStore.SanitizeMap(raw)
	if not mapsEqual(currentMap, sanitized) then
		currentMap = sanitized
		notifyChanged()
	end
end

function HudLayoutStore.SetMap(nextMap: CustomHudLayoutMap, persistFn: ((CustomHudLayoutMap) -> ())?)
	local sanitized = HudLayoutStore.SanitizeMap(nextMap)
	local changed = not mapsEqual(currentMap, sanitized)
	if changed then
		currentMap = sanitized
		notifyChanged()
	end
	if type(persistFn) == "function" then
		persistFn(cloneMap(currentMap))
	end
end

function HudLayoutStore.GetTargetTransform(targetId: string, profileOverride: HudLayoutDeviceProfile?): HudSlotTransform?
	local profile: HudLayoutDeviceProfile = if profileOverride == "Touch" or profileOverride == "Desktop"
		then profileOverride
		else HudLayoutStore.GetActiveDeviceProfile()
	local bucket = (currentMap :: any)[profile] :: { [string]: HudSlotTransform }
	local slot = bucket[targetId]
	return if slot then cloneTransform(slot) else nil
end

function HudLayoutStore.ResetProfile(deviceProfile: HudLayoutDeviceProfile?)
	local profile: HudLayoutDeviceProfile = if deviceProfile == "Touch" or deviceProfile == "Desktop"
		then deviceProfile
		else HudLayoutStore.GetActiveDeviceProfile()
	local bucket = (currentMap :: any)[profile] :: { [string]: HudSlotTransform }
	if next(bucket) ~= nil then
		(currentMap :: any)[profile] = {}
		notifyChanged()
	end
end

function HudLayoutStore.OnChanged(cb: (CustomHudLayoutMap) -> ()): () -> ()
	table.insert(listeners, cb)
	local active = true
	return function()
		if not active then
			return
		end
		active = false
		local idx = table.find(listeners, cb)
		if idx then
			table.remove(listeners, idx)
		end
	end
end

function HudLayoutStore.ApplyGuiTransform(
	guiObj: GuiObject,
	targetId: string,
	defaultAnchor: Vector2,
	defaultPos: UDim2,
	baseSize: UDim2?
): boolean
	if not guiObj then
		return false
	end
	local transform = HudLayoutStore.GetTargetTransform(targetId)
	local existingScale = guiObj:FindFirstChild("CustomHudScale")
	if not transform then
		guiObj.AnchorPoint = defaultAnchor
		guiObj.Position = defaultPos
		if baseSize ~= nil then
			guiObj.Size = baseSize
		end
		if existingScale and existingScale:IsA("UIScale") then
			existingScale:Destroy()
		end
		return false
	end

	local x = math.clamp(transform.XScale, HudLayoutStore.BOUNDS.XMin, HudLayoutStore.BOUNDS.XMax)
	local y = math.clamp(transform.YScale, HudLayoutStore.BOUNDS.YMin, HudLayoutStore.BOUNDS.YMax)
	local s = math.clamp(transform.Scale, HudLayoutStore.BOUNDS.ScaleMin, HudLayoutStore.BOUNDS.ScaleMax)

	guiObj.AnchorPoint = Vector2.new(0.5, 0.5)
	guiObj.Position = UDim2.fromScale(x, y)
	if baseSize ~= nil then
		guiObj.Size = baseSize
	end

	local scaleObj: UIScale
	if existingScale and existingScale:IsA("UIScale") then
		scaleObj = existingScale
	else
		local newScale = Instance.new("UIScale")
		newScale.Name = "CustomHudScale"
		newScale.Parent = guiObj
		scaleObj = newScale
	end
	scaleObj.Scale = s
	return true
end

return HudLayoutStore
