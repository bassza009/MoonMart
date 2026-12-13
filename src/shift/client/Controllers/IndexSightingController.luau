--!strict
--[[
	Moon Mart — Index sightings (docs/17 C3: "seen" means the player actually saw it)
	A few times a second it checks the ghosts and customers in the world (models with an NpcId), the Shift Haunter's
	sightings tagged for this player and the red-light hunt: if one sits on screen, near enough, with nothing
	solid in the way, for a short moment, it tells the server once per shift (Shift.IndexSeen). It works from
	whatever the camera shows, so CCTV feeds and the peephole count. The server checks the subject is really there
	(IndexService); events and jump scares are recorded by the server itself.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local IndexConfig = require(Shared.Config.IndexConfig)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry

local IndexSightingController = {
	Name = "IndexSightingController",
}

local localPlayer = Players.LocalPlayer
local HAUNTER_TAG = "MoonMartShiftHaunter" -- Shared.ShiftHaunter Tag
local TICK = 0.25
local NEED_SECONDS = 0.35 -- in view this long counts as seen
local MAX_DISTANCE = 90

local reported: { [string]: boolean } = {}
local watching: { [string]: number } = {} -- id -> seconds in view
local subjects: { [Model]: string } = {}

local function track(inst: Instance)
	if inst:IsA("Model") then
		local id = inst:GetAttribute(Constants.Attributes.NpcId)
		if type(id) == "string" and IndexConfig.Get(id) then
			subjects[inst] = id
		end
	end
end

-- A point to look at on the subject: its head if it has one, else the middle of its box
local function aimPoint(model: Model): Vector3?
	local head = model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head.Position
	end
	local ok, cf = pcall(function()
		return (model:GetBoundingBox())
	end)
	if ok and typeof(cf) == "CFrame" then
		return cf.Position
	end
	return nil
end

local function inView(cam: Camera, point: Vector3, ignore: { Instance }): boolean
	local toPoint = point - cam.CFrame.Position
	if toPoint.Magnitude > MAX_DISTANCE then
		return false
	end
	local screen, onScreen = cam:WorldToViewportPoint(point)
	if not onScreen or screen.Z <= 0 then
		return false
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = false
	local hit = workspace:Raycast(cam.CFrame.Position, toPoint, params)
	-- nothing in the way, or only see-through things (glass panes count as clear)
	return hit == nil or hit.Instance.Transparency >= 0.45
end

local function step()
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local char = localPlayer.Character
	local visible: { [string]: boolean } = {}

	for model, id in pairs(subjects) do
		if not model.Parent then
			subjects[model] = nil
		elseif not reported[id] then
			local point = aimPoint(model)
			local ignore: { Instance } = { model }
			if char then
				table.insert(ignore, char)
			end
			if point and inView(cam, point, ignore) then
				visible[id] = true
			end
		end
	end

	if not reported.ShiftHaunter then
		-- private sightings (only this player's) and the red-light hunt
		for _, m in ipairs(CollectionService:GetTagged(HAUNTER_TAG)) do
			if m:IsA("Model") and m:GetAttribute("TargetUserId") == localPlayer.UserId then
				local anchor = m:GetAttribute("HaunterAnchor")
				local point = if typeof(anchor) == "CFrame" then anchor.Position + Vector3.new(0, 6, 0) else aimPoint(m)
				local ignore: { Instance } = { m }
				if char then
					table.insert(ignore, char)
				end
				if point and inView(cam, point, ignore) then
					visible.ShiftHaunter = true
				end
			end
		end
		local hunt = workspace:FindFirstChild("RedLightHunt")
		if hunt and hunt:GetAttribute("Active") == true then
			for _, d in ipairs(hunt:GetChildren()) do
				local anchor = if d:IsA("Model") then d:GetAttribute("HuntAnchor") else nil
				if typeof(anchor) == "CFrame" then
					local ignore: { Instance } = { hunt }
					if char then
						table.insert(ignore, char)
					end
					if inView(cam, anchor.Position + Vector3.new(0, 6.5, 0), ignore) then
						visible.ShiftHaunter = true
					end
				end
			end
		end
	end

	for id in pairs(watching) do
		if not visible[id] then
			watching[id] = nil
		end
	end
	local sent = 0
	for id in pairs(visible) do
		local t = (watching[id] or 0) + TICK
		watching[id] = t
		if t >= NEED_SECONDS and not reported[id] and sent < 2 then -- the rest go next tick (server budget)
			sent += 1
			reported[id] = true
			watching[id] = nil
			Remotes.GetEvent("Shift", "IndexSeen"):FireServer(id)
		end
	end
end

function IndexSightingController:Init(_registry: ServiceRegistry) end

function IndexSightingController:Start()
	for _, d in ipairs(workspace:GetDescendants()) do
		track(d)
	end
	workspace.DescendantAdded:Connect(function(d: Instance)
		-- cast models get their NpcId before they're parented; a frame later catches late attributes too
		track(d)
		if d:IsA("Model") and not subjects[d] then
			task.delay(0.5, function()
				if d.Parent then
					track(d)
				end
			end)
		end
	end)
	-- a new shift: everything can be seen again
	local lastPhase = ""
	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		local phase = if type(state) == "table" and state.Phase then tostring(state.Phase) else lastPhase
		if phase ~= lastPhase and (phase == "PreShift" or phase == "WaitingForPlayers" or phase == "IntroOrTutorial" or phase == "TitleMenu") then
			table.clear(reported)
			table.clear(watching)
		end
		lastPhase = phase
	end)
	task.spawn(function()
		while true do
			task.wait(TICK)
			local ok, err = pcall(step)
			if not ok then
				warn("[IndexSightingController] " .. tostring(err))
			end
		end
	end)
end

return IndexSightingController
