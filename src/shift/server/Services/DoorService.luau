--!strict
--[[
	Moon Mart — Interactive Store & Interior Doors Service
	- FrontDoor_Sliding: Dual glass leaves auto-slide open/closed for any approaching player or NPC.
	- HingedDoors (Door_Backdoor, Door_ManagerOffice, Door_EmployeeRoom, Door_Restroom, Door_Stockroom, Door_StaffHall):
	  [E] toggle open/close with smooth hinge swing animation + automatic NPC passage + Backdoor rule hook.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local PromptMeta = require(Shared.Network.PromptMeta)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type ServiceRegistry = Types.ServiceRegistry

type SlidingLeafData = {
	Model: Model,
	ClosedPivot: CFrame,
	OpenOffset: Vector3,
	Panels: { BasePart },
}

type SlidingDoorState = {
	Model: Model,
	CenterPos: Vector3,
	Leaves: { SlidingLeafData },
	IsOpen: boolean,
	AlphaVal: NumberValue,
	ActiveTween: Tween?,
	LastNearClock: number,
}

type HingedLeafData = {
	Model: Model,
	ClosedPivot: CFrame,
	SwingAngle: number,
	Panels: { BasePart },
}

type HingedDoorState = {
	Model: Model,
	IsBackdoor: boolean,
	IsStallDoor: boolean,
	CenterPos: Vector3,
	Leaves: { HingedLeafData },
	Prompts: { ProximityPrompt },
	IsOpen: boolean,
	OpenProgress: NumberValue,
	ActiveTween: Tween?,
	NpcLastNearClock: number,
	LastTriggerClock: number,
}

local DoorService = {
	Name = "DoorService",
}

local storeDutyService: any = nil
local npcDirectorService: any = nil
local strikeService: any = nil

local slidingDoors: { [Model]: SlidingDoorState } = {}
local frontHeldOpen = false -- the former manager's lure (FormerManager.luau): the front door opens by itself
local hingedDoors: { [Model]: HingedDoorState } = {}

-- Locked doors never open for players, NPCs or the Shift Haunter. A door is locked when its model has the boolean
-- attribute Locked = true; the names below get it at bind time, and Studio can lock any other door the same way.
local LOCKED_ATTR = "Locked"
local LOCKED_DOOR_NAMES: { [string]: boolean } = {
	Door_ManagerOffice = true, -- manager's office (west wing, X -38..-23, Z -50..-18): locked all shift
}
local rattlingDoors: { [Model]: boolean } = {}

local function isDoorLocked(door: Instance): boolean
	return door:GetAttribute(LOCKED_ATTR) == true
end

-- Locked feedback: the leaf jiggles a few degrees against the latch and back, with two low latch clicks
local function playLockedRattle(state: HingedDoorState)
	for idx, pitch in ipairs({ 0.55, 0.62 }) do
		task.delay((idx - 1) * 0.16, function()
			Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
				CueId = "SfxSwitchClick",
				Position = state.CenterPos,
				Pitch = pitch,
				Volume = 0.5,
			})
		end)
	end
	if rattlingDoors[state.Model] or state.IsOpen then
		return
	end
	rattlingDoors[state.Model] = true
	task.spawn(function()
		local swing = math.max(1, math.abs(state.Leaves[1].SwingAngle))
		local step = 2.5 / swing -- ~2.5 degrees of OpenProgress
		for _, alpha in ipairs({ step, -step * 0.5, step * 0.8, -step * 0.4, step * 0.4, 0 }) do
			if state.IsOpen then
				break
			end
			state.OpenProgress.Value = alpha
			task.wait(0.05)
		end
		if not state.IsOpen then
			state.OpenProgress.Value = 0
		end
		rattlingDoors[state.Model] = nil
	end)
end

-- docs/12 C: the red-light hunt's Shift Haunter swings doors open as it passes, like an NPC (locked doors stay shut)
local haunterPosition: Vector3? = nil

local function getActorPositions(): ({ Vector3 }, { Vector3 })
	local playerPositions: { Vector3 } = {}
	local npcPositions: { Vector3 } = {}
	if haunterPosition then
		table.insert(npcPositions, haunterPosition)
	end

	for _, player in ipairs(Players:GetPlayers()) do
		if not strikeService or strikeService:IsAlive(player) then
			local char = player.Character
			local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
			if root and root.Position.Y > -50 then
				table.insert(playerPositions, root.Position)
			end
		end
	end

	if npcDirectorService and npcDirectorService.GetActiveNpcs then
		for _, rec in pairs(npcDirectorService:GetActiveNpcs()) do
			local mdl = rec.Model
			if mdl and mdl.Parent then
				table.insert(npcPositions, mdl:GetPivot().Position)
			end
		end
	end

	return playerPositions, npcPositions
end

local function isAnyWithinXZ(pos: Vector3, actors: { Vector3 }, radius: number): boolean
	for _, aPos in ipairs(actors) do
		local dx = aPos.X - pos.X
		local dz = aPos.Z - pos.Z
		if (dx * dx + dz * dz) <= radius * radius and math.abs(aPos.Y - pos.Y) <= 9 then
			return true
		end
	end
	return false
end

local function setSlidingOpen(state: SlidingDoorState, open: boolean)
	if state.IsOpen == open then
		return
	end
	state.IsOpen = open
	if state.ActiveTween then
		state.ActiveTween:Cancel()
		state.ActiveTween = nil
	end

	for _, leaf in ipairs(state.Leaves) do
		for _, p in ipairs(leaf.Panels) do
			p.CanCollide = not open
		end
	end

	local tw = TweenService:Create(state.AlphaVal, TweenInfo.new(0.42, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Value = if open then 1 else 0,
	})
	state.ActiveTween = tw
	tw:Play()

	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = "SfxCrateSlide",
		Position = state.CenterPos,
		Pitch = if open then 1.35 else 1.15,
		Volume = 0.25,
	})
end

local function setHingedOpen(state: HingedDoorState, open: boolean, silent: boolean?)
	if state.IsOpen == open then
		return
	end
	state.IsOpen = open
	if state.ActiveTween then
		state.ActiveTween:Cancel()
		state.ActiveTween = nil
	end

	for _, pr in ipairs(state.Prompts) do
		PromptMeta.Apply(pr, if open then "door.close" else "door.open")
	end

	-- Disable panel collision while open/opening so players & NPCs never get clipped by swinging leaves
	for _, leaf in ipairs(state.Leaves) do
		for _, p in ipairs(leaf.Panels) do
			p.CanCollide = not open
		end
	end

	local tw = TweenService:Create(state.OpenProgress, TweenInfo.new(0.40, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Value = if open then 1 else 0,
	})
	state.ActiveTween = tw
	tw:Play()

	if not silent then
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDoorToggle",
			Position = state.CenterPos,
			Pitch = if open then 1.04 else 0.92,
			Volume = if open then 0.65 else 0.72,
		})
	end

	if state.IsBackdoor and not open and storeDutyService and storeDutyService.OnBackdoorDoorClosed then
		storeDutyService:OnBackdoorDoorClosed()
	end
end

function DoorService:BindAutoSlidingDoor(inst: Instance)
	if not inst:IsA("Model") or slidingDoors[inst] then
		return
	end
	local leaves: { SlidingLeafData } = {}
	for _, ch in ipairs(inst:GetChildren()) do
		if ch:IsA("Model") and string.sub(ch.Name, 1, 9) == "SlideLeaf" then
			local offZ = if string.find(ch.Name, "_N") then -3.45 else 3.45
			local panels: { BasePart } = {}
			for _, d in ipairs(ch:GetDescendants()) do
				if d:IsA("BasePart") then
					d.Anchored = true
					table.insert(panels, d)
				end
			end
			table.insert(leaves, {
				Model = ch,
				ClosedPivot = ch:GetPivot(),
				OpenOffset = Vector3.new(0, 0, offZ),
				Panels = panels,
			})
		end
	end
	if #leaves == 0 then
		return
	end

	local val = Instance.new("NumberValue")
	val.Name = "SlideAlpha"
	val.Value = 0
	val.Parent = inst

	val.Changed:Connect(function(alpha: number)
		for _, leaf in ipairs(leaves) do
			leaf.Model:PivotTo(leaf.ClosedPivot + leaf.OpenOffset * alpha)
		end
	end)

	local bcf = inst:GetBoundingBox()
	slidingDoors[inst] = {
		Model = inst,
		CenterPos = bcf.Position,
		Leaves = leaves,
		IsOpen = false,
		AlphaVal = val,
		ActiveTween = nil,
		LastNearClock = 0,
	}
end

function DoorService:BindHingedDoor(inst: Instance)
	if not inst:IsA("Model") or hingedDoors[inst] then
		return
	end

	for _, d in ipairs(inst:GetDescendants()) do
		if d:IsA("BasePart") and not d.CanCollide then
			d.CanQuery = false
		end
	end

	local leaves: { HingedLeafData } = {}
	local leafModels: { Model } = {}
	for _, ch in ipairs(inst:GetChildren()) do
		if ch:IsA("Model") and ch:FindFirstChild("HingePivot") then
			table.insert(leafModels, ch)
		end
	end
	for _, lm in ipairs(leafModels) do
		local pivot = lm:FindFirstChild("HingePivot") :: BasePart
		lm.PrimaryPart = pivot
		local deg = tonumber(lm:GetAttribute(Constants.Attributes.SwingAngle))
			or tonumber(inst:GetAttribute(Constants.Attributes.SwingAngle))
			or 88
		local panels: { BasePart } = {}
		for _, d in ipairs(lm:GetDescendants()) do
			if d:IsA("BasePart") and d.Name ~= "HingePivot" then
				d.Anchored = true
				if d.Name == "DoorPanel" then
					table.insert(panels, d)
				end
			end
		end
		table.insert(leaves, {
			Model = lm,
			ClosedPivot = lm:GetPivot(),
			SwingAngle = deg,
			Panels = panels,
		})
	end
	if #leaves == 0 then
		return
	end
	if LOCKED_DOOR_NAMES[inst.Name] and inst:GetAttribute(LOCKED_ATTR) == nil then
		inst:SetAttribute(LOCKED_ATTR, true)
	end

	-- Remove buried/legacy prompts & side attachments before creating surface-offset SideA/SideB prompts
	for _, d in ipairs(inst:GetDescendants()) do
		if d:IsA("ProximityPrompt") or (d:IsA("Attachment") and (d.Name == "PromptPoint_SideA" or d.Name == "PromptPoint_SideB")) then
			d:Destroy()
		end
	end

	local promptHosts: { Attachment } = {}
	if #leafModels == 1 then
		local doorPanel: BasePart? = if #leaves[1].Panels > 0 then leaves[1].Panels[1] else nil
		if not doorPanel then
			local found = leafModels[1]:FindFirstChild("DoorPanel") or inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
			if found and found:IsA("BasePart") then
				doorPanel = found
			end
		end
		if doorPanel then
			local attA = Instance.new("Attachment")
			attA.Name = "PromptPoint_SideA"
			attA.Parent = doorPanel
			local attB = Instance.new("Attachment")
			attB.Name = "PromptPoint_SideB"
			attB.Parent = doorPanel
			if doorPanel.Size.X < doorPanel.Size.Z then
				local off = doorPanel.Size.X * 0.5 + 0.46
				attA.Position = Vector3.new(off, -0.15, 0)
				attB.Position = Vector3.new(-off, -0.15, 0)
			else
				local off = doorPanel.Size.Z * 0.5 + 0.46
				attA.Position = Vector3.new(0, -0.15, off)
				attB.Position = Vector3.new(0, -0.15, -off)
			end
			promptHosts = { attA, attB }
		end
	else
		local anchorInst: Instance? = inst:FindFirstChild("DoorCenterAnchor", true) or inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
		if anchorInst and anchorInst:IsA("BasePart") then
			local anchorPart = anchorInst :: BasePart
			anchorPart.CanQuery = false
			local refPanel: BasePart? = if #leaves[1].Panels > 0 then leaves[1].Panels[1] else nil
			local offsetVec = Vector3.new(0.60, -0.15, 0)
			if refPanel then
				local rv = refPanel.CFrame.RightVector
				local lv = refPanel.CFrame.LookVector
				local spanX = math.abs(rv.X) * refPanel.Size.X + math.abs(lv.X) * refPanel.Size.Z
				local spanZ = math.abs(rv.Z) * refPanel.Size.X + math.abs(lv.Z) * refPanel.Size.Z
				offsetVec = if spanX < spanZ
					then Vector3.new(spanX * 0.5 + 0.46, -0.15, 0)
					else Vector3.new(0, -0.15, spanZ * 0.5 + 0.46)
			end
			local attA = Instance.new("Attachment")
			attA.Name = "PromptPoint_SideA"
			attA.Parent = anchorPart
			attA.WorldPosition = anchorPart.Position + offsetVec

			local attB = Instance.new("Attachment")
			attB.Name = "PromptPoint_SideB"
			attB.Parent = anchorPart
			attB.WorldPosition = anchorPart.Position + Vector3.new(-offsetVec.X, offsetVec.Y, -offsetVec.Z)
			promptHosts = { attA, attB }
		end
	end

	local prompts: { ProximityPrompt } = {}
	for idx, host in ipairs(promptHosts) do
		local pr = Instance.new("ProximityPrompt")
		pr.Name = if idx == 1 then "DoorInteractPrompt_A" else "DoorInteractPrompt_B"
		pr.RequiresLineOfSight = true
		pr.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
		pr.MaxActivationDistance = 9
		pr.HoldDuration = 0
		PromptMeta.Apply(pr, "door.open", PromptMeta.DoorObjectKey(inst.Name))
		pr.Enabled = true
		pr.Parent = host
		table.insert(prompts, pr)
	end

	local val = Instance.new("NumberValue")
	val.Name = "HingeOpenAlpha"
	val.Value = 0
	val.Parent = inst

	val.Changed:Connect(function(alpha: number)
		for _, leaf in ipairs(leaves) do
			leaf.Model:PivotTo(leaf.ClosedPivot * CFrame.Angles(0, math.rad(leaf.SwingAngle * alpha), 0))
		end
	end)

	local bcf = inst:GetBoundingBox()
	local isBackdoor = inst.Name == "Door_Backdoor" or CollectionService:HasTag(inst, Constants.Tags.BackdoorPeephole)
	local isStallDoor = inst:GetAttribute("StallDoor") == true or inst.Name == "Door_RestroomStall"
	local state: HingedDoorState = {
		Model = inst,
		IsBackdoor = isBackdoor,
		IsStallDoor = isStallDoor,
		CenterPos = bcf.Position,
		Leaves = leaves,
		Prompts = prompts,
		IsOpen = false,
		OpenProgress = val,
		ActiveTween = nil,
		NpcLastNearClock = 0,
		LastTriggerClock = 0,
	}
	hingedDoors[inst] = state

	for _, pr in ipairs(prompts) do
		pr.Triggered:Connect(function(player: Player)
			if strikeService and not strikeService:IsAlive(player) then
				return
			end
			local now = os.clock()
			if (now - state.LastTriggerClock) < 0.30 then
				return
			end
			state.LastTriggerClock = now
			-- A locked door never opens (it can still be closed if it was locked while open)
			if isDoorLocked(inst) and not state.IsOpen then
				playLockedRattle(state)
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "door.locked",
					Severity = "Info",
				})
				return
			end
			local nextOpen = not state.IsOpen
			setHingedOpen(state, nextOpen)
			if state.IsBackdoor and nextOpen and storeDutyService and storeDutyService.OnBackdoorDoorOpened then
				storeDutyService:OnBackdoorDoorOpened(player)
			end
		end)
	end
end

-- Holds the sliding front door open with nobody near it (the former manager, docs/14 §6); false lets the
-- proximity sensor close it again.
function DoorService:SetFrontDoorHeldOpen(held: boolean)
	frontHeldOpen = held
	if held then
		for _, sd in pairs(slidingDoors) do
			sd.LastNearClock = os.clock()
			setSlidingOpen(sd, true)
		end
	end
end

function DoorService:ResetForNewShift()
	frontHeldOpen = false
	for _, sd in pairs(slidingDoors) do
		setSlidingOpen(sd, false)
	end
	for _, hd in pairs(hingedDoors) do
		setHingedOpen(hd, false, true)
	end
end

-- The hunting Shift Haunter's feet (nil when it's gone). Doors within reach open for it on the next sensor tick.
function DoorService:SetHaunterPosition(position: Vector3?)
	haunterPosition = position
end

function DoorService:FindHingedDoor(nameOrModel: string | Model): Model?
	if typeof(nameOrModel) == "Instance" and nameOrModel:IsA("Model") then
		return if hingedDoors[nameOrModel] then nameOrModel else nil
	end
	if type(nameOrModel) == "string" then
		for model in pairs(hingedDoors) do
			if model.Name == nameOrModel then
				return model
			end
		end
	end
	return nil
end

function DoorService:IsHingedDoorOpen(doorInst: Instance?): boolean
	if not doorInst or not doorInst:IsA("Model") then
		return true
	end
	local state = hingedDoors[doorInst]
	return if state then state.IsOpen else true
end

function DoorService:SetHingedDoorOpen(doorInst: Instance?, open: boolean, silent: boolean?): boolean
	if not doorInst or not doorInst:IsA("Model") then
		return false
	end
	local state = hingedDoors[doorInst]
	if not state or (not state.IsOpen and isDoorLocked(doorInst) and open) then
		return false
	end
	setHingedOpen(state, open, silent)
	return true
end

function DoorService:GetHingedDoorPosition(doorInst: Instance?): Vector3?
	if not doorInst or not doorInst:IsA("Model") then
		return nil
	end
	local state = hingedDoors[doorInst]
	return if state then state.CenterPos else nil
end

-- The door panels a pathfinding agent may walk through (unlocked hinged doors + the sliding front door); frames
-- and the locked manager's office are left out.
function DoorService:GetPassableDoorPanels(): { BasePart }
	local out: { BasePart } = {}
	for model, state in pairs(hingedDoors) do
		if not isDoorLocked(model) then
			for _, leaf in ipairs(state.Leaves) do
				for _, p in ipairs(leaf.Panels) do
					table.insert(out, p)
				end
			end
		end
	end
	for _, state in pairs(slidingDoors) do
		for _, leaf in ipairs(state.Leaves) do
			for _, p in ipairs(leaf.Panels) do
				table.insert(out, p)
			end
		end
	end
	return out
end

function DoorService:Init(registry: ServiceRegistry)
	storeDutyService = registry.StoreDutyService
	npcDirectorService = registry.NpcDirectorService
	strikeService = registry.StrikeService
end

function DoorService:Start()
	for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.AutoSlidingDoor)) do
		self:BindAutoSlidingDoor(inst)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.AutoSlidingDoor):Connect(function(inst: Instance)
		self:BindAutoSlidingDoor(inst)
	end)

	for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.HingedDoor)) do
		self:BindHingedDoor(inst)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.HingedDoor):Connect(function(inst: Instance)
		self:BindHingedDoor(inst)
	end)

	-- Proximity sensor loop for Auto-Sliding Front Door & NPC passage through interior Hinged Doors
	task.spawn(function()
		while true do
			task.wait(0.14)
			local playerPositions, npcPositions = getActorPositions()
			local allActors = table.clone(playerPositions)
			for _, np in ipairs(npcPositions) do
				table.insert(allActors, np)
			end
			local now = os.clock()

			for _, sd in pairs(slidingDoors) do
				if frontHeldOpen or isAnyWithinXZ(sd.CenterPos, allActors, 10.5) then
					sd.LastNearClock = now
					if not sd.IsOpen then
						setSlidingOpen(sd, true)
					end
				elseif sd.IsOpen and (now - sd.LastNearClock) >= 1.8 then
					setSlidingOpen(sd, false)
				end
			end

			for _, hd in pairs(hingedDoors) do
				-- Stall doors stay closed until manually toggled or opened explicitly by the chasing Shift Haunter
				if not hd.IsBackdoor and not hd.IsStallDoor and #npcPositions > 0 and not isDoorLocked(hd.Model) then
					if isAnyWithinXZ(hd.CenterPos, npcPositions, 7.0) then
						hd.NpcLastNearClock = now
						if not hd.IsOpen then
							setHingedOpen(hd, true)
						end
					elseif hd.IsOpen and hd.NpcLastNearClock > 0 and (now - hd.NpcLastNearClock) >= 2.0 then
						hd.NpcLastNearClock = 0
						setHingedOpen(hd, false)
					end
				end
			end
		end
	end)
end

return DoorService