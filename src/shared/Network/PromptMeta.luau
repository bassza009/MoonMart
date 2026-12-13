--!strict
--[[
	Moon Mart — Shared ProximityPrompt Localization & Metadata Contract
	Server stamps i18n keys + JSON args onto ProximityPrompt attributes so every client
	renders the prompt in its own live TH/EN locale via PromptUIController.
]]

local HttpService = game:GetService("HttpService")

local i18n = require(script.Parent.Parent.i18n)

local PromptMeta = {}

PromptMeta.Attr = table.freeze({
	ActionKey = "PromptActionKey",
	ObjectKey = "PromptObjectKey",
	ActionArgs = "PromptActionArgs",
	ObjectArgs = "PromptObjectArgs",
})

local DOOR_OBJECT_KEYS: { [string]: string } = {
	Door_StaffHall = "obj.door_staff_hall",
	Door_EmployeeRoom = "obj.door_employee_room",
	Door_ManagerOffice = "obj.door_manager_office",
	Door_Stockroom = "obj.door_stockroom",
	Door_Restroom = "obj.door_restroom",
	Door_RestroomStall = "obj.door_restroom_stall",
	Door_Backdoor = "obj.door_backdoor",
	Door_FrontEntrance = "obj.door_front",
}

local SWITCH_OBJECT_KEYS: { [string]: string } = {
	LightSwitch_Counter = "obj.switch_counter",
	LightSwitch_Aisles = "obj.switch_aisles",
	LightSwitch_Employee = "obj.switch_employee",
	LightSwitch_Manager = "obj.switch_manager",
	LightSwitch_Stockroom = "obj.switch_stockroom",
	LightSwitch_Restroom = "obj.switch_restroom",
	LightSwitch_Backdoor = "obj.switch_backdoor",
}

local HIDE_OBJECT_KEYS: { [string]: string } = {
	HideSpot_EmployeeLocker = "obj.hide_locker",
	HideSpot_StockroomLocker = "obj.hide_locker",
	HideSpot_UnderCounter = "obj.hide_counter",
	HideSpot_UnderCounterWest = "obj.hide_counter",
}

function PromptMeta.DoorObjectKey(instName: string): string
	return DOOR_OBJECT_KEYS[instName] or "obj.door_generic"
end

function PromptMeta.SwitchObjectKey(instName: string): string
	return SWITCH_OBJECT_KEYS[instName] or "obj.switch_generic"
end

function PromptMeta.HideObjectKey(instName: string): string
	return HIDE_OBJECT_KEYS[instName] or "obj.hide_generic"
end

local function encodeArgs(args: { [string]: string | number }?): string
	if not args then
		return ""
	end
	local hasAny = false
	for _ in pairs(args) do
		hasAny = true
		break
	end
	if not hasAny then
		return ""
	end
	local ok, encoded = pcall(HttpService.JSONEncode, HttpService, args)
	return if ok then encoded else ""
end

local function decodeAndResolveArgs(rawJson: any): { [string]: string | number }?
	if type(rawJson) ~= "string" or rawJson == "" then
		return nil
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, rawJson)
	if not ok or type(decoded) ~= "table" then
		return nil
	end
	local resolved: { [string]: string | number } = {}
	for k, v in pairs(decoded) do
		if type(v) == "string" and string.sub(v, 1, 1) == "@" then
			local nestedKey = string.sub(v, 2)
			resolved[tostring(k)] = i18n.Translate(nestedKey)
		elseif type(v) == "string" or type(v) == "number" then
			resolved[tostring(k)] = v
		else
			resolved[tostring(k)] = tostring(v)
		end
	end
	return resolved
end

local function cleanTrailingKeyHint(text: string): string
	local stripped = string.gsub(text, "%s*%[[A-Z]%]$", "")
	return stripped
end

local function translateWithArgs(key: string, args: { [string]: string | number }?): string
	if key == "" then
		return ""
	end
	if not i18n.HasKey(key) then
		return key
	end
	local resolvedArgs: { [string]: string | number }? = nil
	if args then
		resolvedArgs = {}
		for k, v in pairs(args) do
			if type(v) == "string" and string.sub(v, 1, 1) == "@" then
				(resolvedArgs :: { [string]: string | number })[k] = i18n.Translate(string.sub(v, 2))
			else
				(resolvedArgs :: { [string]: string | number })[k] = v
			end
		end
	end
	return i18n.Translate(key, resolvedArgs)
end

-- Server calls this whenever creating or updating a ProximityPrompt.
function PromptMeta.Apply(
	prompt: ProximityPrompt,
	actionKey: string,
	objectKey: string?,
	actionArgs: { [string]: string | number }?,
	objectArgs: { [string]: string | number }?
)
	prompt.Style = Enum.ProximityPromptStyle.Custom
	prompt:SetAttribute(PromptMeta.Attr.ActionKey, actionKey)
	prompt:SetAttribute(PromptMeta.Attr.ActionArgs, encodeArgs(actionArgs))
	if objectKey ~= nil then
		prompt:SetAttribute(PromptMeta.Attr.ObjectKey, objectKey)
		prompt:SetAttribute(PromptMeta.Attr.ObjectArgs, encodeArgs(objectArgs))
	end

	-- Keep readable fallback text in Studio Inspector & non-custom contexts
	prompt.ActionText = cleanTrailingKeyHint(translateWithArgs(actionKey, actionArgs))
	if objectKey ~= nil then
		prompt.ObjectText = translateWithArgs(objectKey, objectArgs)
	end
end

-- Client calls this inside PromptUIController to render in the player's active TH/EN locale.
function PromptMeta.Resolve(prompt: ProximityPrompt): (string, string)
	local actionKey = prompt:GetAttribute(PromptMeta.Attr.ActionKey)
	local objectKey = prompt:GetAttribute(PromptMeta.Attr.ObjectKey)

	local actionText: string
	if type(actionKey) == "string" and actionKey ~= "" then
		local args = decodeAndResolveArgs(prompt:GetAttribute(PromptMeta.Attr.ActionArgs))
		actionText = if i18n.HasKey(actionKey) then i18n.Translate(actionKey, args) else actionKey
	else
		actionText = prompt.ActionText
	end

	local objectText: string
	if type(objectKey) == "string" and objectKey ~= "" then
		local oArgs = decodeAndResolveArgs(prompt:GetAttribute(PromptMeta.Attr.ObjectArgs))
		objectText = if i18n.HasKey(objectKey) then i18n.Translate(objectKey, oArgs) else objectKey
	else
		objectText = prompt.ObjectText
	end

	return cleanTrailingKeyHint(actionText), objectText
end

return PromptMeta
