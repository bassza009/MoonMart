--!strict
-- Authored cast for static encounter actors; moving customers use NpcDirectorService.
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local NpcsConfig = require(ReplicatedStorage.Shared.Config.NpcsConfig)
local Constants = require(ReplicatedStorage.Shared.Constants)

local NpcCastModels = {}

function NpcCastModels.Clone(npcId: string, name: string, pivot: CFrame): Model?
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return nil
	end
	local definition = NpcsConfig[npcId]
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local folder = if assets then assets:FindFirstChild("Npcs") else nil
	local template = if folder and definition then folder:FindFirstChild(definition.ModelTemplateName) else nil
	if not template or not template:IsA("Model") then
		warn(`[NpcCastModels] Missing imported template for {npcId}`)
		return nil
	end
	local model = template:Clone()
	model.Name = name
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:SetAttribute(Constants.Attributes.NpcId, npcId)
	model:SetAttribute(Constants.Attributes.Archetype, definition.Archetype)
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.CanTouch = false
			part.Anchored = part == model.PrimaryPart
		elseif part:IsA("LuaSourceContainer") or part:IsA("ProximityPrompt") then
			part:Destroy()
		end
	end
	model:PivotTo(pivot)
	return model
end

return NpcCastModels
