--!strict
-- Moon Mart doesn't use Roblox Tools: equipment is cloned from ReplicatedStorage.EquipmentModels as plain Models.
-- Some free-model props arrived as Tools (the flashlight on the equipment stand, the Boba cups), and Roblox picks a
-- Tool up when a character walks into its Handle. Their parts are anchored, so the picked-up tool froze the player
-- (stuck at the counter; floating after leaving a hide spot, 2026-11-26). This turns every Tool in the store and in
-- the templates into a Model with the same children, and unanchors any Tool that still ends up in a character.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local PropToolGuard = {}

local function toModel(tool: Tool)
	local model = Instance.new("Model")
	model.Name = tool.Name
	for name, value in pairs(tool:GetAttributes()) do
		model:SetAttribute(name, value)
	end
	for _, tag in ipairs(tool:GetTags()) do
		model:AddTag(tag)
	end
	model:SetAttribute("WasPropTool", true)
	local handle = tool:FindFirstChild("Handle")
	for _, child in ipairs(tool:GetChildren()) do
		child.Parent = model
	end
	if handle and handle:IsA("BasePart") then
		model.PrimaryPart = handle
	end
	model.Parent = tool.Parent
	tool:Destroy()
end

local function isInCharacter(inst: Instance): boolean
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character and inst:IsDescendantOf(p.Character) then
			return true
		end
	end
	return false
end

local function sweep(root: Instance?)
	if not root then
		return
	end
	local tools: { Tool } = {}
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("Tool") and not isInCharacter(d) then
			table.insert(tools, d)
		end
	end
	for _, tool in ipairs(tools) do
		toModel(tool)
	end
end

-- A Tool that still reaches a character: unanchor it so it can't pin the player in place
local function guardCharacter(char: Model)
	char.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Tool") then
			for _, d in ipairs(child:GetDescendants()) do
				if d:IsA("BasePart") then
					d.Anchored = false
					d.Massless = true
					d.CanCollide = false
				end
			end
		end
	end)
end

function PropToolGuard.Start()
	sweep(workspace)
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	sweep(assets)
	sweep(ReplicatedStorage:FindFirstChild("EquipmentModels"))
	-- Props cloned into the store later (shelf restocks, equipment stand displays)
	workspace.DescendantAdded:Connect(function(d: Instance)
		if d:IsA("Tool") then
			task.defer(function()
				if d.Parent and not isInCharacter(d) and d:IsDescendantOf(workspace) then
					toModel(d)
				end
			end)
		end
	end)
	local function onPlayer(p: Player)
		p.CharacterAdded:Connect(guardCharacter)
		if p.Character then
			guardCharacter(p.Character)
		end
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, p in ipairs(Players:GetPlayers()) do
		onPlayer(p)
	end
end

return PropToolGuard
