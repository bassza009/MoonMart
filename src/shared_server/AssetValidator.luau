--!strict
--[[
	Moon Mart — Runtime Asset & Model Contract Validator
	Inspects Workspace Store Map tags and R6/Custom NPC models against AssetContract.luau
	so artists and engineers get clear diagnostics in Roblox Studio Output.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local AssetContract = require(Shared.Config.AssetContract)
local Constants = require(Shared.Constants)
local Types = require(Shared.Types)

type RigType = Types.RigType

export type ValidationResult = {
	IsValid: boolean,
	MissingItems: { string },
	Warnings: { string },
}

local AssetValidator = {}

function AssetValidator.ValidateStoreMap(): ValidationResult
	local missingItems: { string } = {}
	local warnings: { string } = {}

	for _, spec in ipairs(AssetContract.RequiredMapTags) do
		local tagged = CollectionService:GetTagged(spec.Tag)
		if #tagged < spec.MinCount then
			local msg = `Missing tag '{spec.Tag}' (found {#tagged}, need >= {spec.MinCount}) — {spec.Description}`
			table.insert(missingItems, msg)
			warn(`[AssetValidator][WARN] {msg}`)
		end
	end

	-- Validate ZoneId coverage across StoreZone instances
	local discoveredZones: { [string]: boolean } = {}
	for _, zoneInst in ipairs(CollectionService:GetTagged(Constants.Tags.StoreZone)) do
		local zoneId = zoneInst:GetAttribute(Constants.Attributes.ZoneId)
		if type(zoneId) == "string" and zoneId ~= "" then
			discoveredZones[zoneId] = true
		else
			local warnMsg = `StoreZone '{zoneInst:GetFullName()}' is missing string attribute '{Constants.Attributes.ZoneId}'`
			table.insert(warnings, warnMsg)
			warn(`[AssetValidator][WARN] {warnMsg}`)
		end
	end

	for _, requiredZone in ipairs(AssetContract.RequiredZones) do
		if not discoveredZones[requiredZone] then
			local warnMsg = `Missing StoreZone with ZoneId = '{requiredZone}'`
			table.insert(warnings, warnMsg)
			warn(`[AssetValidator][WARN] {warnMsg}`)
		end
	end

	-- Validate HideSpot anchors
	for _, hideSpot in ipairs(CollectionService:GetTagged(Constants.Tags.HideSpot)) do
		local hasHide = hideSpot:FindFirstChild(Constants.Attachments.HideAnchor, true)
		local hasExit = hideSpot:FindFirstChild(Constants.Attachments.ExitAnchor, true)
		if not hasHide or not hasExit then
			local warnMsg = `HideSpot '{hideSpot:GetFullName()}' requires HideAnchor and ExitAnchor attachments`
			table.insert(warnings, warnMsg)
			warn(`[AssetValidator][WARN] {warnMsg}`)
		end
	end

	local isValid = #missingItems == 0 and #warnings == 0
	if isValid then
		print("[AssetValidator] Store map validated OK — all required tags, zones, and anchors found.")
	else
		warn(`[AssetValidator] Store map validation finished with {#missingItems} missing tags and {#warnings} warnings.`)
	end

	return {
		IsValid = isValid,
		MissingItems = missingItems,
		Warnings = warnings,
	}
end

function AssetValidator.ValidateEntityModel(model: Model, rigType: RigType): ValidationResult
	local missingItems: { string } = {}
	local warnings: { string } = {}
	local req = AssetContract.RigRequirements[rigType]

	if not model.PrimaryPart or model.PrimaryPart.Name ~= "HumanoidRootPart" then
		table.insert(missingItems, `{model.Name}: PrimaryPart must be 'HumanoidRootPart'`)
	end

	for _, partName in ipairs(req.RequiredParts) do
		if not model:FindFirstChild(partName) then
			table.insert(missingItems, `{model.Name}: Missing required part '{partName}' for {rigType}`)
		end
	end

	for _, attachmentName in ipairs(req.RequiredAttachments) do
		if not model:FindFirstChild(attachmentName, true) then
			table.insert(warnings, `{model.Name}: Missing attachment '{attachmentName}'`)
		end
	end

	local hasAnimator = model:FindFirstChildOfClass("Animator") ~= nil
		or (model:FindFirstChildOfClass("Humanoid") ~= nil)
		or (model:FindFirstChildOfClass("AnimationController") ~= nil)

	if not hasAnimator then
		table.insert(missingItems, `{model.Name}: Needs Humanoid or AnimationController + Animator`)
	end

	return {
		IsValid = #missingItems == 0,
		MissingItems = missingItems,
		Warnings = warnings,
	}
end

return AssetValidator
