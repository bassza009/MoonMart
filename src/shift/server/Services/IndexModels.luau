--!strict
--[[
	Moon Mart — Models for the Index photos (docs/17 C4)
	The Index shows a 3D photo of each ghost and customer, but their templates live in
	ServerStorage.AssetTemplates.Npcs, which clients can't see. At server start this copies them to
	ReplicatedStorage.IndexModels, one model per NpcsConfig id (named by the id), with scripts, prompts and sounds
	stripped and every part anchored and non-colliding. The Shift Haunter's photo is built on the client from
	Shared.ShiftHaunterMesh, so it isn't copied here.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local NpcsConfig = require(ReplicatedStorage.Shared.Config.NpcsConfig)

local IndexModels = {}

local FOLDER_NAME = "IndexModels"

function IndexModels.Publish()
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if not folder then
		local f = Instance.new("Folder")
		f.Name = FOLDER_NAME
		folder = f
	end
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local npcs = if assets then assets:FindFirstChild("Npcs") else nil
	if not npcs then
		warn("[IndexModels] ServerStorage.AssetTemplates.Npcs not found; the Index shows no 3D photos")
		return
	end
	local copied = 0
	for id, def in pairs(NpcsConfig :: { [string]: any }) do
		if type(def) == "table" and type(def.ModelTemplateName) == "string" and not (folder :: Folder):FindFirstChild(id) then
			local template = npcs:FindFirstChild(def.ModelTemplateName)
			if template and template:IsA("Model") then
				local copy = template:Clone()
				copy.Name = id
				for _, d in ipairs(copy:GetDescendants()) do
					if d:IsA("LuaSourceContainer") or d:IsA("ProximityPrompt") or d:IsA("Sound") then
						d:Destroy()
					elseif d:IsA("BasePart") then
						d.Anchored = true
						d.CanCollide = false
						d.CanTouch = false
						d.CanQuery = false
					end
				end
				copy.Parent = folder
				copied += 1
			end
		end
	end
	(folder :: Folder).Parent = ReplicatedStorage
	print(`[IndexModels] {copied} photo models published`)
end

return IndexModels
