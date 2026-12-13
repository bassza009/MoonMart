--!strict
--[[
	Moon Mart — Localization Engine (th / en)
	Supports SetLocale, GetLocale, system locale detection, and {param} formatting.
]]

local LocalizationService = game:GetService("LocalizationService")

local Types = require(script.Parent.Types)
local th = require(script.th)
local en = require(script.en)

type LocaleCode = Types.LocaleCode

local DICTIONARIES: { [LocaleCode]: { [string]: string } } = {
	th = th,
	en = en,
}

local activeLocale: LocaleCode = "th"
local localeListeners: { (LocaleCode) -> () } = {}

local i18n = {}

function i18n.DetectLocale(): LocaleCode
	local ok, robloxLocale = pcall(function()
		return LocalizationService.RobloxLocaleId
	end)
	if ok and type(robloxLocale) == "string" then
		local lower = string.lower(robloxLocale)
		if string.sub(lower, 1, 2) == "th" then
			return "th"
		elseif string.sub(lower, 1, 2) == "en" then
			return "en"
		end
	end
	return "th"
end

function i18n.SetLocale(locale: LocaleCode)
	if DICTIONARIES[locale] ~= nil then
		local changed = (activeLocale ~= locale)
		activeLocale = locale
		if changed then
			local snapshot = table.clone(localeListeners)
			for _, cb in ipairs(snapshot) do
				task.spawn(cb, locale)
			end
		end
	end
end

function i18n.OnLocaleChanged(callback: (LocaleCode) -> ()): () -> ()
	table.insert(localeListeners, callback)
	local active = true
	return function()
		if not active then
			return
		end
		active = false
		local idx = table.find(localeListeners, callback)
		if idx then
			table.remove(localeListeners, idx)
		end
	end
end

function i18n.GetLocale(): LocaleCode
	return activeLocale
end

function i18n.HasKey(key: string): boolean
	return DICTIONARIES.en[key] ~= nil or DICTIONARIES.th[key] ~= nil
end

function i18n.Translate(key: string, params: { [string]: string | number }?): string
	local dict = DICTIONARIES[activeLocale]
	local template = dict[key] or DICTIONARIES.en[key] or key

	if params == nil then
		return template
	end

	local formatted = template
	for paramKey, paramVal in pairs(params) do
		local token = `\{{paramKey}\}`
		formatted = string.gsub(formatted, token, tostring(paramVal))
	end
	return formatted
end

function i18n.GetSupportedLocales(): { LocaleCode }
	return { "th", "en" }
end

return i18n
