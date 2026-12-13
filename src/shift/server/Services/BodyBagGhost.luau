--!strict
--[[
	Moon Mart — the body bag (docs/14 §5, ghost package 5)
	SpecialGhostIncursion (EventsConfig, 03:00 onwards) is now this event:
	  * A zipped black body bag (with a toe tag) appears on a clear patch of the shop floor, out of everyone's sight
	    when there is such a spot.
	  * [E] picks it up over your right shoulder (the user's sketches, 2026-11-28): the feet hang down in front, the head
	    down your back, your right arm raised over it for everyone else; your own view shows it at the top right with
	    your arm up holding it (EquipmentViewController). Slow, no sprinting (the CarryingBodyBag player attribute, read
	    by CameraAndMovementController; Constants.BodyBagWalkSpeedMultiplier). [G] puts it down (InventoryService's
	    drop key). If the carrier dies, hides or leaves, it drops where they were.
	  * The back dumpster's own prompt throws it in, at any hour (StoreDutyService.BindDumpster). Carrying it out the
	    back door is not a rule 5 breach (StoreDutyService:OnBackdoorDoorOpened).
	  * If it lies on the floor untouched for 15 s (Constants.BodyBagDropAwakenSeconds), or isn't in the dumpster
	    when the time runs out (60 s, Nightmare 40 s), the corpse tears out and chases the nearest player for 12 s.
	    A catch gives its lunge (GhostScares) plus a rule 2 strike, not death. Then it collapses and is gone.
	  * Lying there it writhes now and then, bending through the user's sketch (flat, a wave, an arch, the wave, flat,
	    the head end curling up, both ends up), and writhes non-stop and faster in the last 5 s before it wakes.
	    The bag is a chain of bending segments: ReplicatedStorage.Shared.BodyBagRig.
	EventCast.Show starts it, EventCast.Clear (the director's timer) runs the deadline, EventCast.ClearAll removes it.
]]

local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Constants = require(ReplicatedStorage.Shared.Constants)
local Remotes = require(ReplicatedStorage.Shared.Network.Remotes)
local NpcCastModels = require(script.Parent.NpcCastModels)
local CastWalk = require(script.Parent.CastWalk)
local GhostScares = require(script.Parent.GhostScares)
local BodyBagRig = require(ReplicatedStorage.Shared.BodyBagRig)

local BodyBagGhost = {}

local NPC_ID = "SpecialGhost_AnomalousCorpse"
local SCARE_TEMPLATE = "sghost_anomalous_corpse"
local EVENT_ID = "SpecialGhostIncursion"
local DEADLINE = 60
local NIGHTMARE_DEADLINE = 40 -- EventDirectorService:TriggerEvent gives the event card the same time
local CHASE_SECONDS = 12
local CHASE_SPEED = 15 -- faster than walking (12), slower than sprinting (18)
local CATCH_RANGE = 3
local THRASH_SECONDS = 5 -- it thrashes for the last 5 s before it wakes
local CARRY_ATTR = "CarryingBodyBag"
local HIDING_ATTR = "HidingInSpot" -- StoreDutyService's hide spots
local DUMP_TEXT = "ทิ้งถุงใส่ศพ"
local PICK_TEXT = "แบกถุงใส่ศพ"
local OBJECT_TEXT = "ถุงใส่ศพ"

local BAG_HALF_HEIGHT = BodyBagRig.HALF_HEIGHT -- lying flat, the bag's middle joint is this far above the floor
local BAG_LENGTH = 6.8
local BAG_COLOR = Color3.fromRGB(24, 25, 28)
-- Over the carrier's right shoulder (HumanoidRootPart space), a fireman's carry: the bag's head end (+X) points
-- backward, so the feet hang down in front and the head down the back
local CARRY_BASE = CFrame.new(1.45, 1.5, 0.1) * CFrame.fromMatrix(Vector3.zero, Vector3.zAxis, Vector3.yAxis)
local ARM_RAISE = 70 -- degrees forward: the carrier's right arm wraps over the legs in front
local WRITHE_KEY = 0.55 -- seconds per keyframe of an occasional writhe
local THRASH_KEY = 0.3 -- and while it thrashes before waking

type Phase = "Done" | "Lying" | "Carried" | "Waking" | "Chase"

local rng = Random.new()
local token = 0
local phase: Phase = "Done"
local bag: Model? = nil
local bagRig: BodyBagRig.Rig? = nil
local bagCore: BasePart? = nil -- the rig's root, at its middle joint
local restCF = CFrame.identity -- the bag's pivot while it lies on the floor
local prompt: ProximityPrompt? = nil
local carrier: Player? = nil
local lastCarrierCF: CFrame? = nil
local carrierInvalidSince: number? = nil
local untouchedSince = 0
local deadlineAt = 0
local nextTwitch = 0 -- when the next writhe starts
local writheStart = -1 -- os.clock() when the writhe playing now started; -1 while it lies still
local armHold: { Target: Instance, Base: CFrame }? = nil -- a shoulder Motor6D (C0) or rig Attachment (CFrame)
local thrashCueSent = false
local corpse: Model? = nil
local heartbeat: RBXScriptConnection? = nil
local doorModifiers: { Instance } = {}
local dumpPromptText: { [ProximityPrompt]: string } = {}

-- Lazy: services loaded through the same require chain as EventCast
local function service(name: string): any
	local ok, mod = pcall(function()
		return require(script.Parent:FindFirstChild(name) :: ModuleScript)
	end)
	return if ok then mod else nil
end

local function rootOf(player: Player): BasePart?
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

-- A living participant standing in the world (not hidden in a locker)
local function canAct(player: Player): boolean
	local strikes = service("StrikeService")
	local shift = service("ShiftStateService")
	if strikes and strikes.IsAlive and not strikes:IsAlive(player) then
		return false
	end
	if shift and shift.IsParticipant and not shift:IsParticipant(player) then
		return false
	end
	if player:GetAttribute(HIDING_ATTR) then
		return false
	end
	local root = rootOf(player)
	return root ~= nil and root.Position.Y > -50
end

local function alert(player: Player?, key: string, severity: string, extra: { [string]: any }?)
	local payload: { [string]: any } = { MessageKey = key, Severity = severity }
	if extra then
		for k, v in pairs(extra) do
			payload[k] = v
		end
	end
	local ev = Remotes.GetEvent("Shift", "RuleAlert")
	if player then
		ev:FireClient(player, payload)
	else
		ev:FireAllClients(payload)
	end
end

local function cue(id: string, at: Vector3, pitch: number?, maxDuration: number?)
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = id,
		Position = at,
		Pitch = pitch,
		MaxDuration = maxDuration,
	})
end

-- A cue that rides on a part, so it follows the corpse as it runs (clients play it at `part`'s position instead
-- if the part hasn't streamed in for them)
local function cueOn(id: string, part: BasePart, pitch: number?, maxDuration: number?)
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = id,
		AttachTo = part,
		Position = part.Position,
		Pitch = pitch,
		MaxDuration = maxDuration,
	})
end

-- The corpse sounds like a zombie (user, 2026-11-28): groans while it chases, a roar as it gets up
local GROANS = { "SfxCorpseGroan_1", "SfxCorpseGroan_2", "SfxCorpseGroan_3" }

local function headOf(model: Model): BasePart?
	local h = model:FindFirstChild("Head", true)
	return if h and h:IsA("BasePart") then h else nil
end

local function excludeList(): { Instance }
	local list: { Instance } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	if bag then
		table.insert(list, bag)
	end
	if corpse then
		table.insert(list, corpse)
	end
	return list
end

local function floorBelow(pos: Vector3): Vector3?
	local params = RaycastParams.new()
	params.RespectCanCollide = true
	params.FilterDescendantsInstances = excludeList()
	local hit = workspace:Raycast(pos + Vector3.new(0, 1, 0), Vector3.new(0, -9, 0), params)
	return if hit and hit.Normal.Y > 0.7 then hit.Position else nil
end

-- ------------------------------------------------------------------ the bag
local function buildBag(): Model
	local rig = BodyBagRig.Build(1, "EventCast_BodyBag")
	bagRig = rig
	return rig.Model
end

-- Lies on the floor under restCF, bent into `angles` (its lowest point stays on the floor)
local function poseLying(angles: { number })
	local rig = bagRig
	if not rig then
		return
	end
	local floorY = restCF.Y - BAG_HALF_HEIGHT
	local base = CFrame.new(restCF.X, floorY + BodyBagRig.Depth(angles, 1), restCF.Z) * restCF.Rotation
	BodyBagRig.Pose(rig, base, angles)
end

local function setBagAnchored(anchored: boolean)
	if not bag then
		return
	end
	for _, d in ipairs(bag:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = anchored
			d.Massless = true
		end
	end
end

local function removeGrip()
	if bag then
		for _, d in ipairs(bag:GetDescendants()) do
			if d:IsA("WeldConstraint") then
				d:Destroy() -- the grip on the carrier and the welds holding the carry pose
			end
		end
	end
end

-- The bag splits along the zip and sags flat: the corpse is out
local function tearBag()
	local model = bag
	if not model then
		return
	end
	poseLying(BodyBagRig.Flat)
	-- it never gets carried again: drop any welds so each piece can be resized and moved on its own
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("WeldConstraint") then
			d:Destroy()
		end
	end
	for _, d in ipairs(model:GetChildren()) do
		if d:IsA("BasePart") then
			if d.Name == "Zipper" or d.Name == "ZipPull" or d.Name == "HeadBulge" or d.Name == "FootBulge" or d.Name == "ChestBulge" then
				d:Destroy()
			else
				local rel = restCF:ToObjectSpace(d.CFrame)
				-- squash along whichever of the part's axes points up out of the floor
				local up = rel:VectorToObjectSpace(Vector3.yAxis)
				local ax, ay, az = math.abs(up.X), math.abs(up.Y), math.abs(up.Z)
				local s = d.Size
				local k = 0.3
				d.Size = if ax >= ay and ax >= az then Vector3.new(s.X * k, s.Y, s.Z)
					elseif ay >= az then Vector3.new(s.X, s.Y * k, s.Z)
					else Vector3.new(s.X, s.Y, s.Z * k)
				local y = -BAG_HALF_HEIGHT + (rel.Y + BAG_HALF_HEIGHT) * k
				d.CFrame = restCF * (CFrame.new(rel.X, y, rel.Z) * rel.Rotation)
			end
		end
	end
	-- the torn flaps of plastic, folded open
	for _, side in ipairs({ -1, 1 }) do
		local flap = Instance.new("Part")
		flap.Name = "TornFlap"
		flap.Size = Vector3.new(4.3, 0.05, 0.95)
		flap.Color = BAG_COLOR
		flap.Material = Enum.Material.SmoothPlastic
		flap.Anchored = true
		flap.CanCollide = false
		flap.CanTouch = false
		flap.CanQuery = false
		flap.Parent = model
		flap.CFrame = restCF * CFrame.new(-0.2, -BAG_HALF_HEIGHT + 0.42, side * 0.95) * CFrame.Angles(math.rad(-side * 38), 0, 0)
	end
end

-- ------------------------------------------------------------------ the dumpster's prompt
local function setDumpPromptText(carrying: boolean)
	for _, d in ipairs(CollectionService:GetTagged(Constants.Tags.DisposalDumpster)) do
		local p = d:FindFirstChildWhichIsA("ProximityPrompt", true)
		if p then
			if carrying then
				if dumpPromptText[p] == nil then
					dumpPromptText[p] = p.ActionText
				end
				p.ActionText = DUMP_TEXT
			elseif dumpPromptText[p] ~= nil then
				p.ActionText = dumpPromptText[p]
				dumpPromptText[p] = nil
			end
		end
	end
end

-- ------------------------------------------------------------------ carrying
local function setCarrier(player: Player?)
	if carrier and carrier ~= player then
		carrier:SetAttribute(CARRY_ATTR, nil)
	end
	carrier = player
	carrierInvalidSince = nil
	if player then
		player:SetAttribute(CARRY_ATTR, true)
	end
	setDumpPromptText(player ~= nil)
end

-- Lays the bag flat on the floor at `at`, its head end along `forward`
local function layBag(at: Vector3, forward: Vector3)
	if not bag then
		return
	end
	local flatFwd = Vector3.new(forward.X, 0, forward.Z)
	flatFwd = if flatFwd.Magnitude > 0.01 then flatFwd.Unit else Vector3.xAxis
	restCF = CFrame.fromMatrix(at + Vector3.new(0, BAG_HALF_HEIGHT, 0), flatFwd, Vector3.yAxis)
	poseLying(BodyBagRig.Flat)
end

-- The carrier's right arm, raised over the bag where everyone else sees it (server-set C0 replicates); nil puts the
-- last one back
local function holdArm(player: Player?)
	local held = armHold
	armHold = nil
	if held and held.Target.Parent then
		if held.Target:IsA("Motor6D") then
			held.Target.C0 = held.Base
		elseif held.Target:IsA("Attachment") then
			held.Target.CFrame = held.Base
		end
	end
	local char = if player then player.Character else nil
	if not char then
		return
	end
	local raise = math.rad(ARM_RAISE)
	-- R6: Torso["Right Shoulder"], which swings about its Z axis (the classic DesiredAngle)
	local torso = char:FindFirstChild("Torso")
	local r6 = if torso then torso:FindFirstChild("Right Shoulder") else nil
	if r6 and r6:IsA("Motor6D") then
		armHold = { Target = r6, Base = r6.C0 }
		r6.C0 = r6.C0 * CFrame.Angles(0, 0, raise)
		return
	end
	-- R15: a RightShoulder Motor6D, or (Roblox's avatar joint upgrade) a RightShoulder AnimationConstraint, which
	-- turns the arm about its torso-side rig attachment; R15 joints raise the arm forward about X
	for _, d in ipairs(char:GetDescendants()) do
		if d.Name == "RightShoulder" then
			if d:IsA("Motor6D") then
				armHold = { Target = d, Base = d.C0 }
				d.C0 = d.C0 * CFrame.Angles(raise, 0, 0)
				return
			elseif d:IsA("AnimationConstraint") then
				local a0, a1 = d.Attachment0, d.Attachment1
				local torsoSide = if a0 and a0.Parent and a0.Parent.Name ~= "RightUpperArm" then a0 else a1
				if torsoSide then
					armHold = { Target = torsoSide, Base = torsoSide.CFrame }
					torsoSide.CFrame = torsoSide.CFrame * CFrame.Angles(raise, 0, 0)
				end
				return
			end
		end
	end
end

local function putDown()
	local base = lastCarrierCF
	setCarrier(nil)
	if not bag then
		return
	end
	setBagAnchored(true)
	removeGrip()
	holdArm(nil)
	if base then
		-- down off the shoulder, just in front and to the right, unless a wall is in the way
		local behind = (base * CFrame.new(1.2, 0, -2.2)).Position
		local params = RaycastParams.new()
		params.RespectCanCollide = true
		params.FilterDescendantsInstances = excludeList()
		local blocked = workspace:Raycast(base.Position, behind - base.Position, params)
		local at = floorBelow(if blocked then base.Position else behind)
			or floorBelow(base.Position)
			or (base.Position - Vector3.new(0, 3, 0))
		layBag(at, base.RightVector) -- lying across in front of them
	else
		layBag(restCF.Position - Vector3.new(0, BAG_HALF_HEIGHT, 0), restCF.XVector)
	end
	phase = "Lying"
	untouchedSince = os.clock()
	nextTwitch = untouchedSince + rng:NextNumber(2.5, 4)
	writheStart = -1
	thrashCueSent = false
	if prompt then
		prompt.Enabled = true
	end
	cue("SfxTrashRustle", restCF.Position, 0.62, 0.8)
end

local function pickUp(player: Player)
	local rig = bagRig
	if phase ~= "Lying" or carrier or not bag or not rig then
		return
	end
	if workspace:GetAttribute("ShiftClosing") == true or not canAct(player) then
		return
	end
	local root = rootOf(player)
	if not root then
		return
	end
	-- over the right shoulder: pose it there, weld every piece to the rig's root and the root to the carrier
	setBagAnchored(true)
	BodyBagRig.Pose(rig, root.CFrame * CARRY_BASE, BodyBagRig.Carry)
	for _, r in ipairs(rig.Records) do
		if r.Part ~= rig.Root then
			local w = Instance.new("WeldConstraint")
			w.Name = "BagWeld"
			w.Part0, w.Part1 = rig.Root, r.Part
			w.Parent = r.Part
		end
	end
	setBagAnchored(false)
	local grip = Instance.new("WeldConstraint")
	grip.Name = "BodyBagGrip"
	grip.Part0, grip.Part1 = root, rig.Root
	grip.Parent = rig.Root
	holdArm(player)
	lastCarrierCF = root.CFrame
	setCarrier(player)
	phase = "Carried"
	if prompt then
		prompt.Enabled = false
	end
	alert(player, "bodybag.carrying", "Info")
	cue("SfxTrashRustle", root.Position, 0.55, 0.9)
end

-- ------------------------------------------------------------------ where it appears
local function seenByAnyone(at: Vector3): boolean
	local params = RaycastParams.new()
	params.RespectCanCollide = true
	params.FilterDescendantsInstances = excludeList()
	local target = at + Vector3.new(0, 0.6, 0)
	for _, p in ipairs(Players:GetPlayers()) do
		local root = rootOf(p)
		if root and canAct(p) then
			local eye = root.Position + Vector3.new(0, 1.5, 0)
			local to = target - eye
			local flatTo = Vector3.new(to.X, 0, to.Z)
			local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
			if flatTo.Magnitude < 10 then
				return true -- right next to someone
			end
			if look.Magnitude > 0.01 and flatTo.Unit:Dot(look.Unit) > 0.34 and not workspace:Raycast(eye, to * 0.98, params) then
				return true
			end
		end
	end
	return false
end

local function pickSpot(): (Vector3?, number)
	local m = workspace:FindFirstChild("MoonMartGreybox")
	local shell = if m then m:FindFirstChild("BuildingShell") else nil
	local area = if shell then shell:FindFirstChild("SalesFloor_WhiteTile") else nil
	if not area or not area:IsA("BasePart") then
		return nil, 0
	end
	local ray = RaycastParams.new()
	ray.RespectCanCollide = true
	ray.FilterDescendantsInstances = excludeList()
	local overlap = OverlapParams.new()
	overlap.RespectCanCollide = true
	overlap.MaxParts = 1
	overlap.FilterDescendantsInstances = excludeList()
	local cb = Constants.CounterBounds
	local fallback: Vector3? = nil
	local fallbackYaw = 0
	for _ = 1, 80 do
		local lx = rng:NextNumber(-0.5, 0.5) * math.max(0, area.Size.X - 6)
		local lz = rng:NextNumber(-0.5, 0.5) * math.max(0, area.Size.Z - 6)
		local p = area.CFrame:PointToWorldSpace(Vector3.new(lx, 0, lz))
		local nearCounter = p.X > cb.MinX - 3 and p.X < cb.MaxX + 3 and p.Z > cb.MinZ - 3 and p.Z < cb.MaxZ + 3
		local inDoorway = p.X > 17 and math.abs(p.Z - 30) < 9
		if not nearCounter and not inDoorway then
			local hit = workspace:Raycast(Vector3.new(p.X, 7, p.Z), Vector3.new(0, -12, 0), ray)
			if hit and hit.Normal.Y > 0.9 and hit.Position.Y < 1.5 then
				local yaw = rng:NextNumber(0, math.pi * 2)
				local box = CFrame.new(hit.Position + Vector3.new(0, 1.25, 0)) * CFrame.Angles(0, yaw, 0)
				if #workspace:GetPartBoundsInBox(box, Vector3.new(BAG_LENGTH + 0.8, 2, 3), overlap) == 0 then
					if not seenByAnyone(hit.Position) then
						return hit.Position, yaw
					end
					if not fallback then
						fallback, fallbackYaw = hit.Position, yaw
					end
				end
			end
		end
	end
	return fallback, fallbackYaw
end

-- ------------------------------------------------------------------ the chase
local function addDoorModifiers()
	local doors = service("DoorService")
	if not doors or not doors.GetPassableDoorPanels then
		return
	end
	for _, panel in ipairs(doors:GetPassableDoorPanels()) do
		local mod = Instance.new("PathfindingModifier")
		mod.Name = "BodyBagDoorPass"
		mod.Label = "BagDoor"
		mod.PassThrough = true
		mod.Parent = panel
		table.insert(doorModifiers, mod)
	end
end

-- Every door panel that can stand in its way: the hinged doors (locked ones too) and the sliding front door
local function allDoorPanels(): { Instance }
	local list: { Instance } = {}
	local seen: { [Instance]: boolean } = {}
	local doors = service("DoorService")
	if doors and doors.GetPassableDoorPanels then
		for _, p in ipairs(doors:GetPassableDoorPanels()) do
			seen[p] = true
			table.insert(list, p)
		end
	end
	local map = workspace:FindFirstChild("MoonMartGreybox")
	local folder = if map then map:FindFirstChild("InteractiveDoors") else nil
	if folder then
		for _, d in ipairs(folder:GetDescendants()) do
			if d:IsA("BasePart") and d.Name == "DoorPanel" and not seen[d] then
				seen[d] = true
				table.insert(list, d)
			end
		end
	end
	return list
end

local function clearDoorModifiers()
	for _, m in ipairs(doorModifiers) do
		m:Destroy()
	end
	table.clear(doorModifiers)
end

local function nearestTarget(from: Vector3): Player?
	local best: Player? = nil
	local bestD = math.huge
	for _, p in ipairs(Players:GetPlayers()) do
		local root = rootOf(p)
		if root and canAct(p) then
			local d = Vector3.new(root.Position.X - from.X, 0, root.Position.Z - from.Z).Magnitude
			if d < bestD then
				best, bestD = p, d
			end
		end
	end
	return best
end

-- Floor points from `from` to `to` (nil when no path)
local function computePath(from: Vector3, to: Vector3): { Vector3 }?
	local path = PathfindingService:CreatePath({
		AgentRadius = 1.3,
		AgentHeight = 5.2,
		AgentCanJump = false,
		AgentCanClimb = false,
		WaypointSpacing = 3,
		Costs = { BagDoor = 1 },
	})
	local ok = pcall(function()
		path:ComputeAsync(from, to)
	end)
	if not ok or path.Status ~= Enum.PathStatus.Success then
		return nil
	end
	local pts: { Vector3 } = {}
	for _, w in ipairs(path:GetWaypoints()) do
		table.insert(pts, w.Position)
	end
	return pts
end

local function endEvent()
	local director = service("EventDirectorService")
	if director and director.EndEvent then
		director:EndEvent(EVENT_ID)
	end
end

local function fadeAndDestroy(model: Model, seconds: number)
	local parts: { [BasePart]: number } = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			parts[d] = d.Transparency
		end
	end
	local t = 0
	while t < seconds and model.Parent do
		t += RunService.Heartbeat:Wait()
		local a = math.clamp(t / seconds, 0, 1)
		for p, base in pairs(parts) do
			p.Transparency = base + (1 - base) * a
		end
	end
	model:Destroy()
end

-- The end of it: caught = straight out of the world (the lunge plays for the victim); otherwise it slumps and fades
local function finish(myToken: number, caught: boolean)
	if token ~= myToken then
		return
	end
	phase = "Done"
	if heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	clearDoorModifiers()
	local c = corpse
	corpse = nil
	local b = bag
	bag, bagCore, bagRig = nil, nil, nil
	if caught then
		if c then
			c:Destroy()
		end
		if b then
			b:Destroy()
		end
	else
		task.spawn(function()
			if c and c.Parent then
				local start = c:GetPivot()
				local fwd = Vector3.new(start.LookVector.X, 0, start.LookVector.Z)
				fwd = if fwd.Magnitude > 0.01 then fwd.Unit else Vector3.zAxis
				-- falls on its face; on its back if a wall or a shut door is in front (it often stops at one), and
				-- straight down if both ways are blocked, so the body never ends up through a door or wall
				local clear = RaycastParams.new()
				clear.RespectCanCollide = true
				local skip = excludeList()
				table.insert(skip, c)
				clear.FilterDescendantsInstances = skip
				local function room(dir: Vector3): boolean
					return workspace:Raycast(start.Position, dir * 4.6, clear) == nil
				end
				local floorAt = start.Position - Vector3.new(0, 2.45, 0)
				local down = if room(fwd)
					then CFrame.fromMatrix(floorAt + fwd * 2.2, start.RightVector, fwd)
					elseif room(-fwd) then CFrame.fromMatrix(floorAt - fwd * 2.2, start.RightVector, -fwd)
					else CFrame.fromMatrix(floorAt, start.RightVector, fwd)
				local t = 0
				while t < 0.45 and c.Parent do
					t += RunService.Heartbeat:Wait()
					local a = math.clamp(t / 0.45, 0, 1)
					c:PivotTo(start:Lerp(down, a * a))
				end
				cue("SfxMetalGroan", down.Position, 0.5, 1.2)
				task.wait(1.2)
				fadeAndDestroy(c, 0.9)
			end
			if b and b.Parent then
				fadeAndDestroy(b, 0.6)
			end
		end)
	end
	endEvent()
end

local function chase(myToken: number)
	local model = corpse
	if not model then
		return
	end
	phase = "Chase"
	addDoorModifiers()
	local walker = CastWalk.new(model, CHASE_SPEED)
	CastWalk.SetJoint(walker, "Neck", CFrame.Angles(math.rad(-14), 0, math.rad(17))) -- the head lolls
	local floorY = model:GetPivot().Position.Y - 3
	local pathPts: { Vector3 } = {}
	local pathIdx = 1
	local target: Player? = nil
	-- docs/17: a ghost rice bowl within reach pulls it off the chase: it walks over, eats, then comes back
	local pocketSvc = service("PocketService")
	local lureId: string? = nil
	local lurePos: Vector3? = nil
	local eatUntil = 0
	local function releaseLure()
		if lureId and pocketSvc then
			if eatUntil > 0 then
				pocketSvc:FinishBowl(lureId)
			else
				pocketSvc:ReleaseBowl(lureId)
			end
		end
		lureId, lurePos, eatUntil = nil, nil, 0
	end

	-- re-aim and re-path a few times a second (ComputeAsync yields, so not on the walking frame)
	task.spawn(function()
		while token == myToken and phase == "Chase" and model.Parent do
			local here = model:GetPivot().Position
			if not lureId and pocketSvc then
				local id, pos = pocketSvc:ClaimBowl(here)
				if id and pos then
					lureId, lurePos = id, pos
				end
			end
			local bowlAt = lurePos
			if bowlAt then
				target = nil
				if eatUntil == 0 then
					local pts = computePath(Vector3.new(here.X, floorY + 2.6, here.Z), bowlAt + Vector3.new(0, 2.6, 0))
					if token ~= myToken then
						return
					end
					if pts and #pts > 0 then
						pathPts, pathIdx = pts, math.min(2, #pts)
					end
				end
			else
				target = nearestTarget(here)
				local root = if target then rootOf(target) else nil
				if root then
					local pts = computePath(Vector3.new(here.X, floorY + 2.6, here.Z), root.Position)
					if token ~= myToken then
						return
					end
					if pts and #pts > 0 then
						pathPts, pathIdx = pts, math.min(2, #pts)
					end
					-- no path: keep the last one rather than heading straight at them through walls
				end
			end
			task.wait(0.35)
		end
	end)

	local los = RaycastParams.new()
	los.RespectCanCollide = true
	-- A closed door stops it (user, 2026-11-28): its path may lead through a doorway, but it never walks through a
	-- door panel and can't reach anyone through one. At a shut door it pounds on it until its time runs out.
	local panels = allDoorPanels()
	local doorRay = RaycastParams.new()
	doorRay.FilterType = Enum.RaycastFilterType.Include
	doorRay.FilterDescendantsInstances = panels
	doorRay.RespectCanCollide = true
	local doorOverlap = OverlapParams.new()
	doorOverlap.FilterType = Enum.RaycastFilterType.Include
	doorOverlap.FilterDescendantsInstances = panels
	doorOverlap.RespectCanCollide = true
	-- its body: a box round the chest; a step is refused if that box would touch a door panel it isn't already
	-- touching, or move deeper into one (so coming at a door at an angle can't squeeze it through)
	local BODY = Vector3.new(1.5, 3, 1.5)
	local function thinDepth(p: BasePart, at: Vector3): number
		local lp = p.CFrame:PointToObjectSpace(at)
		local s = p.Size
		if s.X <= s.Y and s.X <= s.Z then
			return math.abs(lp.X)
		elseif s.Z <= s.Y then
			return math.abs(lp.Z)
		end
		return math.abs(lp.Y)
	end
	local function doorInTheWay(from: Vector3, to: Vector3): BasePart?
		local now: { [Instance]: boolean } = {}
		for _, p in ipairs(workspace:GetPartBoundsInBox(CFrame.new(from), BODY, doorOverlap)) do
			now[p] = true
		end
		for _, p in ipairs(workspace:GetPartBoundsInBox(CFrame.new(to), BODY, doorOverlap)) do
			if p:IsA("BasePart") and (not now[p] or thinDepth(p, to) < thinDepth(p, from)) then
				return p
			end
		end
		return nil
	end
	local endsAt = os.clock() + CHASE_SECONDS
	local anim = 0
	local floorCheck = 0
	local pound = 0
	local nextPoundSound = 0
	local head = headOf(model)
	local nextGroan = os.clock() + 0.9 -- the roar from getting up is still ringing
	while os.clock() < endsAt do
		local dt = RunService.Heartbeat:Wait()
		if token ~= myToken or not model.Parent then
			releaseLure()
			return
		end
		if head and os.clock() >= nextGroan then
			nextGroan = os.clock() + rng:NextNumber(1.3, 2.6)
			cueOn(GROANS[rng:NextInteger(1, #GROANS)], head, rng:NextNumber(0.82, 0.96), 2.4)
		end
		local cur = model:GetPivot()
		-- at the rice bowl: hunched over it, eating; the chase clock waits until it has finished
		local bowlAt = lurePos
		if
			bowlAt
			and (
				eatUntil > 0
				or (
					Vector3.new(bowlAt.X - cur.X, 0, bowlAt.Z - cur.Z).Magnitude < 2.2
					-- a shut door still stops it: no eating through a door panel (docs/14 Ghost 5)
					and not workspace:Raycast(cur.Position, bowlAt + Vector3.new(0, 1, 0) - cur.Position, doorRay)
				)
			)
		then
			if eatUntil == 0 then
				eatUntil = os.clock() + (if pocketSvc then pocketSvc:GetBowlEatSeconds() else 8)
			end
			endsAt += dt
			local face = Vector3.new(bowlAt.X, cur.Y, bowlAt.Z)
			if (face - cur.Position).Magnitude > 0.05 then
				model:PivotTo((CFrame.new(cur.Position) * cur.Rotation):Lerp(CFrame.lookAt(cur.Position, face), math.clamp(dt * 6, 0, 1)))
			end
			CastWalk.Pose(walker, 0, 0, math.rad(40) + math.abs(math.sin(os.clock() * 7)) * math.rad(-25))
			if os.clock() >= eatUntil then
				if pocketSvc then
					pocketSvc:FinishBowl(lureId)
				end
				lureId, lurePos, eatUntil = nil, nil, 0
				pathPts, pathIdx = {}, 1
			end
			continue
		end
		-- catch whoever it reaches (not while it heads for a rice bowl)
		for _, p in ipairs(if lurePos then {} else Players:GetPlayers()) do
			local root = rootOf(p)
			if root and canAct(p) then
				local flat = Vector3.new(root.Position.X - cur.X, 0, root.Position.Z - cur.Z).Magnitude
				if
					flat <= CATCH_RANGE
					and math.abs(root.Position.Y - cur.Y) < 4.5
					and not workspace:Raycast(cur.Position, root.Position - cur.Position, doorRay)
				then
					GhostScares.Scare(p, SCARE_TEMPLATE, "Lunge")
					local rules = service("RuleEngineService")
					if rules and rules.ReportViolation then
						rules:ReportViolation("RULE_02", p)
					end
					finish(myToken, true)
					return
				end
			end
		end
		-- where to step: straight at the target when it can see them close by, else along the path
		local goal: Vector3? = nil
		local troot = if target then rootOf(target) else nil
		if troot then
			local d = Vector3.new(troot.Position.X - cur.X, 0, troot.Position.Z - cur.Z).Magnitude
			if d < 9 then
				los.FilterDescendantsInstances = excludeList()
				if not workspace:Raycast(cur.Position, troot.Position - cur.Position, los) then
					goal = troot.Position
				end
			end
		end
		if not goal and bowlAt and Vector3.new(bowlAt.X - cur.X, 0, bowlAt.Z - cur.Z).Magnitude < 9 then
			goal = bowlAt
		end
		if not goal then
			while pathIdx <= #pathPts do
				local wp = pathPts[pathIdx]
				if Vector3.new(wp.X - cur.X, 0, wp.Z - cur.Z).Magnitude > 0.6 then
					goal = wp
					break
				end
				pathIdx += 1
			end
		end
		floorCheck -= dt
		if floorCheck <= 0 then
			floorCheck = 0.2
			local f = floorBelow(Vector3.new(cur.X, floorY + 2, cur.Z))
			if f and math.abs(f.Y - floorY) < 2.5 then
				floorY = f.Y
			end
		end
		local blocked = false
		if goal then
			local flat = Vector3.new(goal.X - cur.X, 0, goal.Z - cur.Z)
			local dist = flat.Magnitude
			if dist > 0.05 then
				local dir = flat.Unit
				local step = math.min(dist, CHASE_SPEED * dt)
				local chest = Vector3.new(cur.X, floorY + 3, cur.Z)
				local doorHit = doorInTheWay(chest, chest + dir * step)
				if doorHit then
					-- a shut door: stand at it facing it, and pound
					blocked = true
					model:PivotTo((CFrame.new(cur.Position) * cur.Rotation):Lerp(CFrame.lookAt(cur.Position, cur.Position + dir), math.clamp(dt * 9, 0, 1)))
					if os.clock() >= nextPoundSound then
						nextPoundSound = os.clock() + rng:NextNumber(0.55, 0.9)
						cue("SfxBackdoorKnock", doorHit.Position, rng:NextNumber(0.7, 0.8), 0.45)
					end
				else
					local nextPos = Vector3.new(cur.X + dir.X * step, floorY + 3, cur.Z + dir.Z * step)
					model:PivotTo((CFrame.new(nextPos) * cur.Rotation):Lerp(CFrame.lookAt(nextPos, nextPos + dir), math.clamp(dt * 9, 0, 1)))
					anim += dt * CHASE_SPEED * 0.62
				end
			end
		end
		if blocked then
			-- both fists beating on the door
			pound += dt
			CastWalk.Pose(walker, 0, 0, math.rad(95) + math.abs(math.sin(pound * 11)) * math.rad(-40))
		else
			-- a lurching run, arms out in front of it
			CastWalk.Pose(walker, math.sin(anim) * 0.85, math.abs(math.cos(anim)) * 0.12, math.rad(78) + math.sin(anim * 2) * 0.12)
		end
	end
	releaseLure()
	finish(myToken, false)
end

-- ------------------------------------------------------------------ waking
local function wake()
	if phase ~= "Lying" and phase ~= "Carried" then
		return
	end
	if carrier then
		putDown()
	end
	phase = "Waking"
	if prompt then
		prompt.Enabled = false
	end
	setDumpPromptText(false)
	local myToken = token
	task.spawn(function()
		local rest = restCF
		cue("SfxTrashRustle", rest.Position, 0.45, 1.4)
		local t = 0
		while t < 1.1 do
			t += RunService.Heartbeat:Wait()
			if token ~= myToken or not bag then
				return
			end
			poseLying(BodyBagRig.Sample(BodyBagRig.Writhe, t, 0.16, 1.15)) -- one last violent writhe
		end
		tearBag()

		local floor = rest.Position - Vector3.new(0, BAG_HALF_HEIGHT, 0)
		local lying = CFrame.fromMatrix(floor + Vector3.new(0, 0.55, 0) + rest.XVector * 0.45, -rest.ZVector, rest.XVector)
		local model = NpcCastModels.Clone(NPC_ID, "EventCast_BodyBagCorpse", lying)
		if not model or token ~= myToken then
			if model then
				model:Destroy()
			end
			finish(myToken, true)
			return
		end
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("BasePart") then
				d.CanQuery = false
			end
		end
		model:SetAttribute("DirectorEventId", EVENT_ID)
		model.Parent = workspace
		corpse = model
		local standPos = floor + Vector3.new(0, 3, 0)
		local who = nearestTarget(standPos)
		local whoRoot = if who then rootOf(who) else nil
		local faceTo = if whoRoot then whoRoot.Position else standPos + rest.XVector
		local standing = CFrame.lookAt(standPos, Vector3.new(faceTo.X, standPos.Y, faceTo.Z))
		local head = headOf(model)
		if head then
			cueOn("SfxCorpseRoar", head, 0.92, 2.2)
		else
			cue("SfxCorpseRoar", standPos, 0.92, 2.2)
		end
		alert(nil, "bodybag.awake", "Warning")
		-- it sits up out of the bag and gets to its feet
		t = 0
		while t < 0.9 do
			t += RunService.Heartbeat:Wait()
			if token ~= myToken or not model.Parent then
				return
			end
			local a = math.clamp(t / 0.9, 0, 1)
			model:PivotTo(lying:Lerp(standing, 1 - (1 - a) * (1 - a)))
		end
		chase(myToken)
	end)
end

-- ------------------------------------------------------------------ the per-frame watch
local function onHeartbeat(_dt: number)
	if workspace:GetAttribute("ShiftClosing") == true then
		BodyBagGhost.Clear()
		return
	end
	local now = os.clock()
	if phase == "Carried" then
		local c = carrier
		local root = if c then rootOf(c) else nil
		if not c or c.Parent == nil or not root then
			putDown() -- left the game or lost their character: it drops right away
		elseif not canAct(c) then
			-- died or hid: drop it, after a short grace so one odd frame can't knock it off (seen once, 2026-11-28)
			carrierInvalidSince = carrierInvalidSince or now
			if now - carrierInvalidSince > 0.4 then
				putDown()
			end
		else
			carrierInvalidSince = nil
			lastCarrierCF = root.CFrame
		end
	end
	if phase ~= "Lying" and phase ~= "Carried" then
		return
	end
	if now >= deadlineAt then
		wake()
		return
	end
	if phase ~= "Lying" or not bag then
		return
	end
	local untouched = now - untouchedSince
	if untouched >= Constants.BodyBagDropAwakenSeconds then
		wake()
		return
	end
	-- writhing (the user's sketch): now and then at first, non-stop and faster near the end of either clock
	local left = math.min(Constants.BodyBagDropAwakenSeconds - untouched, deadlineAt - now)
	if left <= THRASH_SECONDS then
		if not thrashCueSent then
			thrashCueSent = true
			cue("SfxTrashRustle", restCF.Position, 0.5, THRASH_SECONDS)
		end
		if writheStart < 0 then
			writheStart = now
		end
		local amp = 0.75 + 0.35 * (1 - math.max(left, 0) / THRASH_SECONDS)
		poseLying(BodyBagRig.Sample(BodyBagRig.Writhe, now - writheStart, THRASH_KEY, amp))
	elseif writheStart >= 0 then
		local t = now - writheStart
		if t >= WRITHE_KEY * #BodyBagRig.Writhe then
			writheStart = -1
			poseLying(BodyBagRig.Flat)
			nextTwitch = now + rng:NextNumber(1.8, 3.5)
		else
			poseLying(BodyBagRig.Sample(BodyBagRig.Writhe, t, WRITHE_KEY, 0.6))
		end
	elseif now >= nextTwitch then
		writheStart = now
		cue("SfxTrashRustle", restCF.Position, 0.7, 1.2)
	end
end

-- ------------------------------------------------------------------ API
function BodyBagGhost.Show()
	if workspace:GetAttribute("NpcSpawningClosed") == true or workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	BodyBagGhost.Clear()
	local spot, yaw = pickSpot()
	if not spot then
		warn("[BodyBagGhost] no clear spot on the shop floor")
		return
	end
	local model = buildBag()
	bag = model
	bagCore = model.PrimaryPart
	layBag(spot, CFrame.Angles(0, yaw, 0).LookVector)
	model:SetAttribute("DirectorEventId", EVENT_ID)
	model.Parent = workspace
	local host = Instance.new("Attachment")
	host.Name = "PromptHost"
	host.Position = Vector3.new(0, 0.7, 0)
	host.Parent = bagCore
	local pr = Instance.new("ProximityPrompt")
	pr.Name = "BodyBagPrompt"
	pr.ActionText = PICK_TEXT
	pr.ObjectText = OBJECT_TEXT
	pr.HoldDuration = 0
	pr.MaxActivationDistance = 7
	pr.RequiresLineOfSight = false
	pr.KeyboardKeyCode = Enum.KeyCode.E
	pr.Parent = host
	pr.Triggered:Connect(pickUp)
	prompt = pr

	local shift = service("ShiftStateService")
	local nightmare = shift ~= nil and shift.GetDifficulty ~= nil and shift:GetDifficulty() == "Nightmare"
	local seconds = if nightmare then NIGHTMARE_DEADLINE else DEADLINE
	phase = "Lying"
	untouchedSince = os.clock()
	deadlineAt = untouchedSince + seconds
	nextTwitch = untouchedSince + rng:NextNumber(2.5, 4)
	writheStart = -1
	thrashCueSent = false
	heartbeat = RunService.Heartbeat:Connect(onHeartbeat)
	alert(nil, "bodybag.appeared", "Warning", {
		sec = tostring(seconds),
		wake = tostring(Constants.BodyBagDropAwakenSeconds),
	})
end

-- [G] from the carrier (InventoryService); true when it was theirs to put down
function BodyBagGhost.PutDown(player: Player): boolean
	if phase ~= "Carried" or carrier ~= player then
		return false
	end
	local root = rootOf(player)
	if root then
		lastCarrierCF = root.CFrame
	end
	putDown()
	return true
end

-- The dumpster's prompt (StoreDutyService); true when this player threw the bag in
function BodyBagGhost.Dump(player: Player, dumpster: Instance): boolean
	if phase ~= "Carried" or carrier ~= player or not bag then
		return false
	end
	local root = rootOf(player)
	local cf: CFrame, size: Vector3
	if dumpster:IsA("Model") then
		cf, size = dumpster:GetBoundingBox()
	elseif dumpster:IsA("BasePart") then
		cf, size = dumpster.CFrame, dumpster.Size
	else
		return false
	end
	if root and Vector3.new(root.Position.X - cf.X, 0, root.Position.Z - cf.Z).Magnitude > 16 then
		return false
	end
	phase = "Done"
	if heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	setCarrier(nil)
	setBagAnchored(true)
	removeGrip()
	holdArm(nil)
	if prompt then
		prompt.Enabled = false
	end
	local b = bag :: Model
	bag, bagCore, bagRig = nil, nil, nil
	-- up and over the rim, then down inside
	task.spawn(function()
		local start = b:GetPivot()
		local yawOnly = CFrame.fromMatrix(Vector3.zero, Vector3.new(start.XVector.X, 0, start.XVector.Z).Unit, Vector3.yAxis)
		local over = CFrame.new(cf.Position + Vector3.new(0, size.Y / 2 + 1.4, 0)) * yawOnly
		local inside = over - Vector3.new(0, size.Y * 0.6 + 1.4, 0)
		local t = 0
		while t < 0.45 and b.Parent do
			t += RunService.Heartbeat:Wait()
			local a = math.clamp(t / 0.45, 0, 1)
			b:PivotTo(start:Lerp(over, 1 - (1 - a) * (1 - a)) + Vector3.new(0, math.sin(a * math.pi) * 1.2, 0))
		end
		t = 0
		while t < 0.2 and b.Parent do
			t += RunService.Heartbeat:Wait()
			b:PivotTo(over:Lerp(inside, math.clamp(t / 0.2, 0, 1)))
		end
		cue("SfxDumpsterSlam", cf.Position, 0.82, 1.2)
		b:Destroy()
	end)
	alert(nil, "bodybag.dumped", "Info")
	local duty = service("StoreDutyService")
	if duty and duty.RecordEventHandled then
		duty:RecordEventHandled()
	end
	endEvent()
	return true
end

-- The event's time is up (EventCast.Clear from the director): a bag still out wakes now
function BodyBagGhost.Deadline()
	if phase == "Lying" or phase == "Carried" then
		deadlineAt = os.clock()
		wake()
	end
end

function BodyBagGhost.Clear()
	token += 1
	phase = "Done"
	if heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	setCarrier(nil)
	holdArm(nil)
	clearDoorModifiers()
	if bag then
		bag:Destroy()
	end
	if corpse then
		corpse:Destroy()
	end
	bag, bagCore, bagRig, corpse, prompt, lastCarrierCF = nil, nil, nil, nil, nil, nil
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute(CARRY_ATTR) ~= nil then
			p:SetAttribute(CARRY_ATTR, nil)
		end
	end
end

function BodyBagGhost.IsActive(): boolean
	return phase ~= "Done"
end

return BodyBagGhost
