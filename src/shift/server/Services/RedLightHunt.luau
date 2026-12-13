--!strict
--[[
	Moon Mart — red-light Shift Haunter hunt (docs/12 C, package 4)
	Every red light is this hunt (docs/19: the stock ritual is gone; EventDirectorService schedules it):
	  * The Shift Haunter walks the building (not the locked manager's office) and hunts.
	      Curious: a glimpse from afar (part of the body). It stops and stares; moving makes it chase,
	               keeping still makes it lose interest and walk on.
	      Chase:   near, or most of the body in view. It runs (15) and eats whoever it catches.
	      Hiding is safe unless it was chasing you and saw you get in: then it pulls you out.
	  * Temporary rules: no more than 10 s at the counter (RULE_09 pauses), no more than 1 s outside the building,
	    don't move while it stares, and put the relic on the circle before the red light ends.
	    Any rule breach = it comes for the breaker (death).
	  * One relic somewhere at the back of the store, one yantra circle on the sales floor (no highlight).
	    Placing the relic doesn't end the red light: the Haunter walks to the circle and stands there 10 s.
	    Not placed by the end = every player gets 1 strike.
	Clients render the Haunter from the attributes on its model (RedHuntView.luau). State for the HUD lives on
	workspace.RedLightHunt (attributes Active / EndsAt / RelicPlaced).
]]

local CollectionService = game:GetService("CollectionService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local PromptMeta = require(Shared.Network.PromptMeta)
local Remotes = require(Shared.Network.Remotes)
local Haunter = require(Shared.ShiftHaunter)
local Placement = require(script.Parent.ShiftHaunterPlacement)

local RedLightHunt = {}
RedLightHunt.Tag = "MoonMartRedHunter"

type HuntState = "Patrol" | "Curious" | "Chase" | "Search" | "Ritual" | "Eat"

local CFG = Constants.RedLightHunt
local TICK = 0.1
local EYE_HEIGHT = 7.4 -- hunched, ~8 studs tall while hunting
local STALL_DOOR_NAME = "Door_RestroomStall"
local STALL_BOUNDS = { MinX = -38.1, MaxX = -32.85, MinZ = 20.4, MaxZ = 25.55 }
local STALL_OUTSIDE_POS = Vector3.new(-35.45, 0.05, 27.6)
local STALL_INSIDE_POS = Vector3.new(-35.45, 0.05, 23.85)
local STALL_SIGHT_WINDOW_SEC = 1.15 -- Haunter saw you go in/close door within this window -> comes to open it
local PATROL_ROOMS = { "SalesFloor", "SalesFloor", "Stockroom", "Corridor", "EmployeeRoom", "StaffRestroom" }
local RELIC_ROOMS = { "Stockroom", "EmployeeRoom", "StaffRestroom", "Corridor", "RearExit" }
local VISION_PARTS = {
	"Head", "UpperTorso", "LowerTorso", "LeftUpperArm", "RightUpperArm", "LeftLowerLeg", "RightLowerLeg",
	"Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg",
}

local registry: any = nil
local rng = Random.new()

local active = false
local token = 0
local endsAt = 0 -- os.clock()
local startedAt = 0
local folder: Folder? = nil
local rig: Haunter.Rig? = nil
local anchor = CFrame.identity
local state: HuntState = "Patrol"
local target: Player? = nil
local path: { Vector3 } = {}
local pathIndex = 1
local pathGoal: Vector3? = nil
local lastPathClock = 0
local clip = ""
local stateSince = 0
local curiousOrigin: Vector3? = nil
local curiousCooldown: { [Player]: number } = {}
local lastSeen: { [Player]: number } = {}
local lastSeenPos: { [Player]: Vector3 } = {}
local inStallState: { [Player]: boolean } = {}
local enteredClosedStallAt: { [Player]: number } = {}
local stallWasClosed = false
local counterAcc: { [Player]: number } = {}
local outsideAcc: { [Player]: number } = {}
local eaten: { [Player]: boolean } = {}
local relic: Model? = nil
local relicPrompt: ProximityPrompt? = nil
local carrier: Player? = nil
local relicPlaced = false
local circlePart: BasePart? = nil
local circlePrompt: ProximityPrompt? = nil
local doorModifiers: { Instance } = {}
-- docs/17: a ghost rice bowl pulls it off a chase: it runs to the bowl, eats, then goes back after the same player
local lureId: string? = nil
local lurePos: Vector3? = nil
local lureEatUntil = 0
local lureTarget: Player? = nil

local function svc(name: string): any
	return if registry then registry[name] else nil
end

local function map(): Instance?
	return workspace:FindFirstChild("MoonMartGreybox")
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function rootOf(player: Player): BasePart?
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

local function isHunted(player: Player): boolean
	local strikes = svc("StrikeService")
	local shift = svc("ShiftStateService")
	if eaten[player] then
		return false
	end
	if strikes and not strikes:IsAlive(player) then
		return false
	end
	if shift and shift.IsParticipant and not shift:IsParticipant(player) then
		return false
	end
	local root = rootOf(player)
	return root ~= nil and root.Position.Y > -50
end

local function huntedPlayers(): { Player }
	local out = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if isHunted(p) then
			table.insert(out, p)
		end
	end
	return out
end

local function insideBounds(pos: Vector3, b: { MinX: number, MaxX: number, MinZ: number, MaxZ: number }): boolean
	return pos.X >= b.MinX and pos.X <= b.MaxX and pos.Z >= b.MinZ and pos.Z <= b.MaxZ
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function getStallDoor(): Model?
	local doors = svc("DoorService")
	if doors and doors.FindHingedDoor then
		return doors:FindHingedDoor(STALL_DOOR_NAME)
	end
	return nil
end

local function isStallDoorClosed(): boolean
	local doors = svc("DoorService")
	local stallDoor = getStallDoor()
	if doors and doors.IsHingedDoorOpen and stallDoor then
		return not doors:IsHingedDoorOpen(stallDoor)
	end
	return false
end

local function isInsideStall(pos: Vector3): boolean
	return insideBounds(pos, STALL_BOUNDS)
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

-- ------------------------------------------------------------------ floor spots
local ROOM_AREA: { [string]: { string } } = {
	SalesFloor = { "BuildingShell", "SalesFloor_WhiteTile" },
	Stockroom = { "BuildingShell", "StockroomFloorMat" },
	Corridor = { "BuildingShell", "CorridorFloorMat" },
	EmployeeRoom = { "Zones", "Zone_EmployeeRoom" },
	StaffRestroom = { "Zones", "Zone_StaffRestroom" },
	RearExit = { "Zones", "Zone_BackdoorAlley" }, -- RoomAt calls the inside half of this volume "RearExit"
}

local function roomArea(room: string): BasePart?
	local m = map()
	local spec = ROOM_AREA[room]
	if not m or not spec then
		return nil
	end
	local group = m:FindFirstChild(spec[1])
	local part = if group then group:FindFirstChild(spec[2]) else nil
	return if part and part:IsA("BasePart") then part else nil
end

local function excludeList(): { Instance }
	local list: { Instance } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	if folder then
		table.insert(list, folder)
	end
	return list
end

-- A clear floor point in `room` with `clearance` (studs, X/Y/Z box above the floor) free of furniture
local function randomFloorSpot(room: string, clearance: Vector3, avoid: ((Vector3) -> boolean)?): Vector3?
	local area = roomArea(room)
	local m = map()
	if not area or not m then
		return nil
	end
	local ray = RaycastParams.new()
	ray.RespectCanCollide = true
	ray.FilterDescendantsInstances = excludeList()
	local overlap = OverlapParams.new()
	overlap.RespectCanCollide = true
	overlap.MaxParts = 1
	overlap.FilterDescendantsInstances = excludeList()
	for _ = 1, 50 do
		local lx = rng:NextNumber(-0.5, 0.5) * math.max(0, area.Size.X - 3)
		local lz = rng:NextNumber(-0.5, 0.5) * math.max(0, area.Size.Z - 3)
		local p = area.CFrame:PointToWorldSpace(Vector3.new(lx, 0, lz))
		local hit = workspace:Raycast(Vector3.new(p.X, 7, p.Z), Vector3.new(0, -12, 0), ray)
		if hit and hit.Normal.Y > 0.9 and hit.Position.Y < 1.5 and Placement.RoomAt(m, hit.Position) == room then
			local floor = hit.Position
			if not avoid or not avoid(floor) then
				local box = CFrame.new(floor + Vector3.new(0, clearance.Y / 2 + 0.2, 0))
				if #workspace:GetPartBoundsInBox(box, clearance, overlap) == 0 then
					return floor
				end
			end
		end
	end
	return nil
end

-- ------------------------------------------------------------------ the Haunter's model + pose replication
local function setClip(name: string)
	if clip ~= name and rig then
		clip = name
		rig.model:SetAttribute("HuntClip", name)
		rig.model:SetAttribute("HuntClipStart", serverNow())
	end
end

local STOCKROOM_DOOR_POS = Vector3.new(-17.0, 0, -34.0)
local stuckAnchorPos = Vector3.zero
local stuckCheckAt = 0

local function setState(s: HuntState, who: Player?)
	state = s
	target = who
	stateSince = os.clock()
	stuckAnchorPos = anchor.Position
	stuckCheckAt = stateSince
	if rig then
		rig.model:SetAttribute("HuntState", s)
		rig.model:SetAttribute("HuntTargetUserId", if who then who.UserId else 0)
	end
end

local function publishAnchor()
	if rig then
		rig.model:SetAttribute("HuntAnchor", anchor)
	end
	local doors = svc("DoorService")
	if doors and doors.SetHaunterPosition then
		doors:SetHaunterPosition(if rig and rig.model:GetAttribute("HuntVisible") ~= false then anchor.Position else nil)
	end
end

local function setVisible(visible: boolean)
	if rig then
		rig.model:SetAttribute("HuntVisible", visible)
	end
end

local function faceTowards(point: Vector3, turnRate: number)
	local dir = flat(point - anchor.Position)
	if dir.Magnitude < 0.05 then
		return
	end
	local want = CFrame.lookAt(anchor.Position, anchor.Position + dir)
	anchor = anchor:Lerp(want, math.clamp(turnRate, 0, 1))
end

-- docs/18 decision 8: it stops and screams once when a patrol, search or curious stare turns into a chase
-- (not when it picks a chase back up after a rice-bowl lure)
local SCREAM_SECONDS = 1.2
local screamUntil = 0
local function startChase(who: Player)
	setState("Chase", who)
	screamUntil = os.clock() + SCREAM_SECONDS
	setClip("Scream")
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(who, { CueId = "SfxHorrorStinger", MaxDuration = 1.6 })
	path = {}
end

-- ------------------------------------------------------------------ pathing
local function computePath(goal: Vector3): boolean
	local myToken = token
	local p = PathfindingService:CreatePath({
		AgentRadius = 1.15,
		AgentHeight = 5.5,
		AgentCanJump = false,
		AgentCanClimb = false,
		WaypointSpacing = 3,
		Costs = { HuntDoor = 1 },
	})
	local ok = pcall(function()
		p:ComputeAsync(anchor.Position + Vector3.new(0, 1.5, 0), goal + Vector3.new(0, 1.5, 0))
	end)
	if token ~= myToken then
		return false
	end
	lastPathClock = os.clock()
	if not ok or p.Status ~= Enum.PathStatus.Success then
		path, pathIndex, pathGoal = {}, 1, nil
		return false
	end
	path = {}
	-- Waypoints float ~1 stud above the navmesh floor; put its feet back on the tiles
	local floorRay = RaycastParams.new()
	floorRay.RespectCanCollide = true
	floorRay.FilterDescendantsInstances = excludeList()
	for _, w in ipairs(p:GetWaypoints()) do
		local hit = workspace:Raycast(w.Position + Vector3.new(0, 2, 0), Vector3.new(0, -6, 0), floorRay)
		table.insert(path, if hit then hit.Position else w.Position - Vector3.new(0, 1, 0))
	end
	pathIndex = math.min(2, #path)
	pathGoal = goal
	return #path > 0
end

-- Walks the current path; returns true once it's at the end
local function nudgeClearOfStockroomDoor(goalPos: Vector3?)
	local targetX = if goalPos and goalPos.X > STOCKROOM_DOOR_POS.X then -13.5 else -20.5
	local targetPos = Vector3.new(targetX, anchor.Position.Y, STOCKROOM_DOOR_POS.Z)
	anchor = CFrame.new(targetPos) * anchor.Rotation
	stuckAnchorPos = anchor.Position
	stuckCheckAt = os.clock()
	path = {}
	pathIndex = 1
end

local function followPath(speed: number, dt: number): boolean
	if #path == 0 or pathIndex > #path then
		return true
	end
	local now = os.clock()
	if (now - stuckCheckAt) >= 1.2 then
		local moved = flat(anchor.Position - stuckAnchorPos).Magnitude
		stuckAnchorPos = anchor.Position
		stuckCheckAt = now
		if moved < 0.8 then
			if flat(anchor.Position - STOCKROOM_DOOR_POS).Magnitude <= 10 then
				nudgeClearOfStockroomDoor(pathGoal)
			else
				path = {}
				pathIndex = 1
			end
			return false
		end
	end
	local budget = speed * dt
	while budget > 0 and pathIndex <= #path do
		local wp = path[pathIndex]
		local here = anchor.Position
		local to = Vector3.new(wp.X, wp.Y, wp.Z) - here
		local d = flat(to).Magnitude
		if d <= budget then
			anchor = CFrame.new(Vector3.new(wp.X, wp.Y, wp.Z)) * anchor.Rotation
			budget -= d
			pathIndex += 1
		else
			local step = flat(to).Unit * budget
			local y = here.Y + (wp.Y - here.Y) * math.clamp(budget / math.max(d, 0.01), 0, 1)
			anchor = CFrame.new(Vector3.new(here.X + step.X, y, here.Z + step.Z)) * anchor.Rotation
			budget = 0
		end
		faceTowards(wp, 0.35)
	end
	return pathIndex > #path
end

-- Path to the goal, or straight at it when no path is found (inside a locker, a gap the navmesh misses)
local function goTo(goal: Vector3)
	local myToken = token
	if not computePath(goal) and token == myToken then
		path, pathIndex, pathGoal = { goal }, 1, goal
	end
end

local nextPatrolTry = 0
local function newPatrolGoal(): boolean
	if os.clock() < nextPatrolTry then
		return false
	end
	nextPatrolTry = os.clock() + 1.0
	local myToken = token
	for _ = 1, 4 do
		if token ~= myToken then
			return false
		end
		local room = PATROL_ROOMS[rng:NextInteger(1, #PATROL_ROOMS)]
		local spot = randomFloorSpot(room, Vector3.new(3, 4, 3))
		if spot and (flat(spot - anchor.Position)).Magnitude > 12 and computePath(spot) then
			return true
		end
	end
	if flat(anchor.Position - STOCKROOM_DOOR_POS).Magnitude <= 10 then
		nudgeClearOfStockroomDoor(Vector3.new(-20.5, anchor.Position.Y, STOCKROOM_DOOR_POS.Z))
		nextPatrolTry = os.clock()
	end
	return false
end

-- ------------------------------------------------------------------ vision
-- Share of the player's body the Haunter can see (0..1) and the distance. Glass and see-through parts don't block.
local function sight(player: Player): (number, number)
	local root = rootOf(player)
	local char = player.Character
	if not root or not char or not rig then
		return 0, math.huge
	end
	if player:GetAttribute("HidingInSpot") ~= nil and player:GetAttribute("HidingInSpot") ~= false and player:GetAttribute("HidingInSpot") ~= "" then
		return 0, math.huge
	end
	if isInsideStall(root.Position) and isStallDoorClosed() then
		return 0, math.huge
	end
	local stallDoor = getStallDoor()
	local stallOpen = not isStallDoorClosed()
	local eye = anchor.Position + Vector3.new(0, EYE_HEIGHT, 0) + anchor.LookVector * 0.8
	local toRoot = root.Position - eye
	local dist = toRoot.Magnitude
	if dist > CFG.SightRange then
		return 0, dist
	end
	local dirFlat = flat(toRoot)
	if dirFlat.Magnitude > 0.1 and flat(anchor.LookVector).Unit:Dot(dirFlat.Unit) < CFG.FovDot then
		return 0, dist
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local seen, total = 0, 0
	for _, name in ipairs(VISION_PARTS) do
		local part = char:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			total += 1
			local ignore: { Instance } = { rig.model }
			for _ = 1, 5 do
				params.FilterDescendantsInstances = ignore
				local hit = workspace:Raycast(eye, part.Position - eye, params)
				if not hit or hit.Instance:IsDescendantOf(char) then
					seen += 1
					break
				end
				if hit.Instance.Transparency < 0.45 and not (stallOpen and stallDoor and hit.Instance:IsDescendantOf(stallDoor)) then
					break
				end
				table.insert(ignore, hit.Instance)
			end
		end
	end
	if total == 0 then
		return 0, dist
	end
	return seen / total, dist
end

-- ------------------------------------------------------------------ eating
-- caught = it ran them down: straight into the bite (user, 2026-11-27). A rule breach keeps the normal stare and
-- "กฎ..ก็ต้องเป็นกฎสิ" before the bite.
local function clearLure()
	local pocket = svc("PocketService")
	if lureId and pocket then
		if lureEatUntil > 0 then
			pocket:FinishBowl(lureId)
		else
			pocket:ReleaseBowl(lureId)
		end
	end
	lureId, lurePos, lureEatUntil, lureTarget = nil, nil, 0, nil
end

-- One frame of the lure: run to the bowl, stand over it eating, then pick the chase back up
local function stepLure(dt: number, myToken: number, now: number)
	local bowlAt = lurePos :: Vector3
	if lureEatUntil > 0 then
		setClip("IdleStanding")
		faceTowards(bowlAt, 0.3)
		if now >= lureEatUntil then
			local pocket = svc("PocketService")
			if pocket then
				pocket:FinishBowl(lureId)
			end
			local who = lureTarget
			lureId, lurePos, lureEatUntil, lureTarget = nil, nil, 0, nil
			path = {}
			if who and isHunted(who) then
				lastSeen[who] = now -- it remembers who it was after
				setState("Chase", who)
			else
				setState("Search", nil)
			end
		end
		return
	end
	if flat(bowlAt - anchor.Position).Magnitude <= 3.2 then
		local pocket = svc("PocketService")
		lureEatUntil = now + (if pocket then pocket:GetBowlEatSeconds() else 8)
		setClip("IdleStanding")
		return
	end
	setClip("Run")
	local goal = Vector3.new(bowlAt.X, anchor.Position.Y, bowlAt.Z)
	if not pathGoal or flat(pathGoal - goal).Magnitude > 2 or now - lastPathClock > 1.5 then
		goTo(goal)
	end
	if token ~= myToken then
		return
	end
	followPath(CFG.RunSpeed, dt)
end

local function eat(victim: Player, ruleId: string, caught: boolean?)
	if workspace:GetAttribute("ShiftClosing") or eaten[victim] or not active then
		return
	end
	eaten[victim] = true
	local strikes = svc("StrikeService")
	local root = rootOf(victim)
	-- It "teleports" to the victim: hidden while the death stare + bite cutscene play (StrikeService), then it
	-- resumes from where the victim was.
	if rig and root then
		setVisible(false)
		anchor = CFrame.new(Vector3.new(root.Position.X, anchor.Position.Y, root.Position.Z)) * anchor.Rotation
		publishAnchor()
		screamUntil = 0
		setState("Eat", victim)
		setClip("IdleStanding")
	end
	if strikes and strikes.Eliminate then
		strikes:Eliminate(victim, ruleId, nil, caught == true)
	end
	local myToken = token
	task.delay(if caught then 2.6 else 3.8, function()
		if token ~= myToken or not active then
			return
		end
		path, pathIndex = {}, 1
		setVisible(true)
		setState("Patrol", nil)
	end)
end

-- Rule breach during the hunt (temp rules here, plus any personal breach the RuleEngine reports)
function RedLightHunt.Breach(player: Player, ruleId: string)
	if workspace:GetAttribute("ShiftClosing") or not active or eaten[player] then
		return
	end
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, { CueId = "SfxHorrorStinger", MaxDuration = 2.0 })
	eat(player, ruleId)
end

-- ------------------------------------------------------------------ relic + circle
local function handOf(player: Player): BasePart?
	local char = player.Character
	local hand = if char then (char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm")) else nil
	return if hand and hand:IsA("BasePart") then hand else nil
end

local function setRelicAnchored(model: Model, anchored: boolean)
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = anchored
			d.CanCollide = false
			d.CanTouch = false
			d.Massless = true
		end
	end
end

local function clearRelicWelds()
	if relic then
		for _, d in ipairs(relic:GetDescendants()) do
			if d.Name == "HuntRelicGrip" then
				d:Destroy()
			end
		end
	end
end

local function placeRelicOnFloor(at: Vector3)
	if not relic then
		return
	end
	clearRelicWelds()
	setRelicAnchored(relic, true)
	local _, size = relic:GetBoundingBox()
	relic:PivotTo(CFrame.new(at + Vector3.new(0, size.Y / 2 + 0.05, 0)) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0))
end

local function setCarrier(player: Player?)
	if carrier and carrier ~= player then
		carrier:SetAttribute("CarryingRelic", nil)
	end
	carrier = player
	if player then
		player:SetAttribute("CarryingRelic", true)
	end
	if relicPrompt then
		relicPrompt.Enabled = player == nil and not relicPlaced
	end
	if circlePrompt then
		circlePrompt.Enabled = player ~= nil and not relicPlaced
	end
end

local function dropRelic()
	local who = carrier
	local root = if who then rootOf(who) else nil
	local at = if root and root.Position.Y > -50 then root.Position else nil
	setCarrier(nil)
	if at then
		local hit = workspace:Raycast(at, Vector3.new(0, -8, 0))
		placeRelicOnFloor(if hit then hit.Position else at - Vector3.new(0, 3, 0))
	end
end

local function pickUpRelic(player: Player)
	if workspace:GetAttribute("ShiftClosing") then
		return
	end
	-- Why a pickup was refused, on the relic model (debugging aid; cheap)
	local reason = if not active then "inactive"
		elseif relicPlaced then "placed"
		elseif carrier then "carried"
		elseif not relic then "norelic"
		elseif eaten[player] then "eaten"
		elseif not isHunted(player) then "nothunted"
		else nil
	if reason then
		if relic then
			relic:SetAttribute("LastPickupRefused", reason)
		end
		return
	end
	local hand = handOf(player)
	if not hand then
		if relic then
			relic:SetAttribute("LastPickupRefused", "nohand")
		end
		return
	end
	setRelicAnchored(relic, false)
	local main = relic.PrimaryPart or relic:FindFirstChildWhichIsA("BasePart", true)
	if not main or not main:IsA("BasePart") then
		return
	end
	relic:PivotTo(hand.CFrame * CFrame.new(0, -hand.Size.Y / 2 - 0.25, -0.35))
	for _, d in ipairs(relic:GetDescendants()) do
		if d:IsA("BasePart") and d ~= main then
			local w = Instance.new("WeldConstraint")
			w.Name = "HuntRelicGrip"
			w.Part0, w.Part1 = main, d
			w.Parent = main
		end
	end
	local grip = Instance.new("WeldConstraint")
	grip.Name = "HuntRelicGrip"
	grip.Part0, grip.Part1 = hand, main
	grip.Parent = main
	setCarrier(player)
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({ CueId = "SfxPageFlip", Position = main.Position, Pitch = 0.7 })
end

local function placeRelic(player: Player)
	if workspace:GetAttribute("ShiftClosing") or not active or relicPlaced then
		return
	end
	if carrier ~= player then
		alert(player, "redhunt.need_relic", "Info")
		return
	end
	relicPlaced = true
	setCarrier(nil)
	if circlePart then
		placeRelicOnFloor(circlePart.Position - Vector3.new(0, circlePart.Size.Y / 2, 0))
	end
	if folder then
		folder:SetAttribute("RelicPlaced", true)
	end
	local duty = svc("StoreDutyService")
	if duty and duty.SetRedLightHuntStatus then
		duty:SetRedLightHuntStatus({ Deadline = endsAt, Placed = 1, Total = 1 })
	end
	alert(nil, "redhunt.placed", "Info")
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({ CueId = "SfxDoorChime", Pitch = 0.55 })
	-- It walks to the circle and stands there (RitualStandSeconds), whatever it was doing
	if state ~= "Eat" and circlePart then
		setState("Ritual", nil)
		goTo(circlePart.Position - Vector3.new(0, circlePart.Size.Y / 2, 0))
	end
end

local function makePrompt(parent: Instance, actionKey: string, objectKey: string, hold: number, range: number): ProximityPrompt
	local pr = Instance.new("ProximityPrompt")
	pr.Name = "RedHuntPrompt"
	PromptMeta.Apply(pr, actionKey, objectKey)
	pr.HoldDuration = hold
	pr.MaxActivationDistance = range
	pr.RequiresLineOfSight = false
	pr.KeyboardKeyCode = Enum.KeyCode.E
	pr.Parent = parent
	return pr
end

local function spawnRelicAndCircle(): boolean
	local f = folder
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local items = if assets then assets:FindFirstChild("Items") else nil
	local tpl = if items then items:FindFirstChild("DeliveryRelic") else nil
	if not f or not tpl or not tpl:IsA("Model") then
		warn("[RedLightHunt] no relic template (ServerStorage.AssetTemplates.Items.DeliveryRelic)")
		return false
	end
	local relicAt: Vector3? = nil
	local order = table.clone(RELIC_ROOMS)
	for i = #order, 2, -1 do
		local j = rng:NextInteger(1, i)
		order[i], order[j] = order[j], order[i]
	end
	for _, room in ipairs(order) do
		relicAt = randomFloorSpot(room, Vector3.new(1.6, 2, 1.6))
		if relicAt then
			break
		end
	end
	-- The circle: a clear patch of sales floor, away from the counter (temp rule 1) and the doorway
	local cb = Constants.CounterBounds
	local circleAt = randomFloorSpot("SalesFloor", Vector3.new(CFG.CircleSize - 1, 3, CFG.CircleSize - 1), function(p: Vector3)
		return p.X > cb.MinX - 4 and p.X < cb.MaxX + 4 and p.Z > cb.MinZ - 4 and p.Z < cb.MaxZ + 4
	end) or randomFloorSpot("SalesFloor", Vector3.new(4, 3, 4))
	if not relicAt or not circleAt then
		warn("[RedLightHunt] no room for the relic or the circle")
		return false
	end

	local model = tpl:Clone()
	model.Name = "HuntRelic"
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("ProximityPrompt") or d:IsA("LuaSourceContainer") then
			d:Destroy()
		end
	end
	model.Parent = f
	relic = model
	placeRelicOnFloor(relicAt)
	local main = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	if main then
		-- Instant like every other prompt in the game (docs/13 A1: the hold prompt never triggered)
		relicPrompt = makePrompt(main, "prompt.relic_take", "obj.relic", 0, 7)
		relicPrompt.Triggered:Connect(pickUpRelic)
	end

	local size = CFG.CircleSize
	local circle = Instance.new("Part")
	circle.Name = "HuntYantra"
	circle.Anchored = true
	circle.CanCollide = false
	circle.CanQuery = false
	circle.CanTouch = false
	circle.Transparency = 1
	circle.Size = Vector3.new(size, 0.06, size)
	circle.CFrame = CFrame.new(circleAt + Vector3.new(0, 0.04, 0)) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	local decal = Instance.new("Decal")
	decal.Name = "Yantra"
	decal.Face = Enum.NormalId.Top
	decal.Texture = CFG.YantraTexture
	decal.Transparency = 0.12
	decal.Parent = circle
	circle.Parent = f
	circlePart = circle
	local promptHost = Instance.new("Attachment")
	promptHost.Name = "PromptHost"
	promptHost.Position = Vector3.new(0, 1.4, 0)
	promptHost.Parent = circle
	circlePrompt = makePrompt(promptHost, "prompt.relic_place", "obj.ritual_circle", 0, 5)
	circlePrompt.Enabled = false
	circlePrompt.Triggered:Connect(placeRelic)
	return true
end

-- ------------------------------------------------------------------ doors on the Haunter's paths
local function addDoorModifiers()
	local seenParts: { [BasePart]: boolean } = {}
	local function attachPassMod(part: BasePart)
		if seenParts[part] or part:FindFirstChild("HuntDoorPass") then
			return
		end
		seenParts[part] = true
		local mod = Instance.new("PathfindingModifier")
		mod.Name = "HuntDoorPass"
		mod.Label = "HuntDoor"
		mod.PassThrough = true
		mod.Parent = part
		table.insert(doorModifiers, mod)
	end

	local doors = svc("DoorService")
	if doors and doors.GetPassableDoorPanels then
		for _, panel in ipairs(doors:GetPassableDoorPanels()) do
			attachPassMod(panel)
		end
	end

	local greybox = workspace:FindFirstChild("MoonMartGreybox")
	local interactiveDoors = greybox and greybox:FindFirstChild("InteractiveDoors")
	if interactiveDoors then
		for _, doorName in ipairs({ "Door_Stockroom", "Door_StaffHall", "Door_EmployeeRoom", "Door_ManagerOffice", "Door_Restroom" }) do
			local doorModel = interactiveDoors:FindFirstChild(doorName)
			if doorModel then
				for _, desc in ipairs(doorModel:GetDescendants()) do
					if desc:IsA("BasePart") and desc.CanCollide then
						attachPassMod(desc)
					end
				end
			end
		end
	end
end

local function clearDoorModifiers()
	for _, m in ipairs(doorModifiers) do
		m:Destroy()
	end
	table.clear(doorModifiers)
end

-- ------------------------------------------------------------------ the AI tick
-- Somewhere no player can see it appear, as far from everyone as it can find
local function pickSpawn(): Vector3?
	local players = huntedPlayers()
	local best: Vector3? = nil
	local bestScore = -math.huge
	local los = RaycastParams.new()
	los.FilterType = Enum.RaycastFilterType.Exclude
	if folder then
		los.FilterDescendantsInstances = { folder }
	end
	for _ = 1, 14 do
		local room = PATROL_ROOMS[rng:NextInteger(1, #PATROL_ROOMS)]
		local spot = randomFloorSpot(room, Vector3.new(3, 8, 3))
		if spot then
			local nearest = math.huge
			local seen = false
			for _, p in ipairs(players) do
				local r = rootOf(p)
				local char = p.Character
				local head = if char then char:FindFirstChild("Head") else nil
				if r then
					nearest = math.min(nearest, (r.Position - spot).Magnitude)
				end
				if head and head:IsA("BasePart") then
					local eye = spot + Vector3.new(0, EYE_HEIGHT, 0)
					local hit = workspace:Raycast(eye, head.Position - eye, los)
					if not hit or (char and hit.Instance:IsDescendantOf(char)) then
						seen = true
					end
				end
			end
			local score = math.min(nearest, 60) + rng:NextNumber(0, 8) - (if seen then 200 else 0)
			if score > bestScore then
				best, bestScore = spot, score
			end
		end
	end
	return best
end

local function checkTempRules(dt: number)
	local cb = Constants.CounterBounds
	local inGrace = os.clock() - startedAt < CFG.OutsideGraceSeconds
	for _, p in ipairs(huntedPlayers()) do
		local root = rootOf(p)
		if root and p:GetAttribute("HidingInSpot") == nil then
			local pos = root.Position
			-- 1: no more than 10 s at the counter
			if insideBounds(pos, cb) then
				counterAcc[p] = (counterAcc[p] or 0) + dt
				if counterAcc[p] > CFG.CounterMaxSeconds then
					counterAcc[p] = 0
					RedLightHunt.Breach(p, "REDHUNT_COUNTER")
				end
			else
				counterAcc[p] = 0
			end
			-- 2: no more than 1 s outside the building
			if not insideBounds(pos, CFG.BuildingBounds) and not inGrace then
				outsideAcc[p] = (outsideAcc[p] or 0) + dt
				if outsideAcc[p] > CFG.OutsideMaxSeconds then
					outsideAcc[p] = 0
					RedLightHunt.Breach(p, "REDHUNT_OUTSIDE")
				end
			else
				outsideAcc[p] = 0
			end
		end
	end
	-- The relic falls where its carrier dies or leaves
	if carrier and not isHunted(carrier) then
		dropRelic()
	end
end

local function step(dt: number)
	local myToken = token
	local now = os.clock()
	checkTempRules(dt)
	if state == "Eat" or not rig then
		return
	end
	-- It has just appeared: it stands still a moment while the players read the new rules
	if now - startedAt < CFG.StartGraceSeconds then
		setClip("IdleStanding")
		return
	end
	if lurePos then
		stepLure(dt, myToken, now)
		return
	end

	-- Track when players enter or shut the restroom stall door behind them
	local stallClosedNow = isStallDoorClosed()
	local stallJustClosed = stallClosedNow and not stallWasClosed
	stallWasClosed = stallClosedNow
	for _, p in ipairs(huntedPlayers()) do
		local root = rootOf(p)
		local inside = root ~= nil and isInsideStall(root.Position)
		local prevInside = inStallState[p] == true
		if inside and (not prevInside or stallJustClosed) then
			enteredClosedStallAt[p] = now
		elseif not inside and not stallClosedNow then
			enteredClosedStallAt[p] = nil
		end
		inStallState[p] = inside
	end

	-- Who can it see right now?
	local seenFull: Player? = nil
	local seenFullDist = math.huge
	local seenPart: Player? = nil
	local seenPartDist = math.huge
	local fraction: { [Player]: number } = {}
	if state ~= "Ritual" then
		for _, p in ipairs(huntedPlayers()) do
			local f, d = sight(p)
			fraction[p] = f
			if f > 0 then
				lastSeen[p] = now
				local root = rootOf(p)
				if root then
					lastSeenPos[p] = root.Position
				end
				if f >= CFG.FullViewFraction or d <= CFG.NearDistance then
					if d < seenFullDist then
						seenFull, seenFullDist = p, d
					end
				elseif (curiousCooldown[p] or 0) < now and d < seenPartDist then
					seenPart, seenPartDist = p, d
				end
			end
		end
	end

	if state == "Patrol" or state == "Search" then
		if seenFull then
			startChase(seenFull)
		elseif seenPart then
			local root = rootOf(seenPart)
			setState("Curious", seenPart)
			curiousOrigin = if root then root.Position else nil
			path = {}
		else
			setClip("Walk")
			if #path == 0 or pathIndex > #path then
				if state == "Search" then
					setState("Patrol", nil)
				end
				if not newPatrolGoal() and token == myToken then
					setClip("IdleStanding")
				end
			else
				followPath(CFG.WalkSpeed, dt)
			end
		end
	elseif state == "Curious" then
		local who = target
		local root = if who then rootOf(who) else nil
		setClip("IdleStanding")
		if not who or not root or not isHunted(who) then
			setState("Patrol", nil)
		else
			faceTowards(root.Position, 0.3)
			local moved = if curiousOrigin then flat(root.Position - curiousOrigin).Magnitude else 0
			if seenFull == who or (moved > CFG.MoveWhileStaredStuds and now - stateSince > 0.35) then
				startChase(who)
			elseif now - (lastSeen[who] or 0) > 1.5 or now - stateSince > CFG.CuriousLoseInterestSeconds then
				curiousCooldown[who] = now + CFG.CuriousCooldownSeconds
				setState("Patrol", nil)
				path = {}
			end
		end
	elseif state == "Chase" then
		local who = target
		local root = if who then rootOf(who) else nil
		if not who or not root or not isHunted(who) then
			setState("Patrol", nil)
			path = {}
			return
		end
		if os.clock() < screamUntil then
			setClip("Scream")
			faceTowards(root.Position, 0.3)
			return
		end
		-- docs/17: a rice bowl within reach wins over the chase
		local pocket = svc("PocketService")
		if pocket then
			local id, pos = pocket:ClaimBowl(anchor.Position)
			if id and pos then
				lureId, lurePos, lureEatUntil, lureTarget = id, pos, 0, who
				path = {}
				return
			end
		end
		setClip("Run")
		local duty = svc("StoreDutyService")
		-- Hid while it watched? It goes to the hiding spot and pulls them out.
		local spot, enteredClock = nil, nil
		if duty and duty.GetHideInfo then
			spot, enteredClock = duty:GetHideInfo(who)
		end
		if spot then
			if enteredClock and (lastSeen[who] or 0) >= enteredClock - 0.25 then
				local spotPos = if spot:IsA("Model") then spot:GetPivot().Position elseif spot:IsA("BasePart") then spot.Position else root.Position
				if flat(spotPos - anchor.Position).Magnitude <= 4.5 then
					if duty.PullOutOfHideSpot then
						eaten[who] = true
						setVisible(false)
						setState("Eat", who)
						duty:PullOutOfHideSpot(who, "REDHUNT_CAUGHT", true)
						local myToken = token
						task.delay(2.6, function()
							if token == myToken and active then
								setVisible(true)
								setState("Patrol", nil)
								path = {}
							end
						end)
					end
					return
				end
				if not pathGoal or flat(pathGoal - spotPos).Magnitude > 2 or now - lastPathClock > 1.5 then
					goTo(spotPos)
				end
				if token ~= myToken then return end
				followPath(CFG.RunSpeed, dt)
			else
				-- It didn't see them get in: they're gone. It searches where it last saw them.
				setState("Search", nil)
				goTo(lastSeenPos[who] or root.Position)
			end
			return
		end
		-- Closed restroom stall door behaves like other hiding spots: safe unless the Haunter saw them go in / shut it
		if isInsideStall(root.Position) and isStallDoorClosed() then
			local sawAt = enteredClosedStallAt[who]
			if sawAt and (lastSeen[who] or 0) >= sawAt - STALL_SIGHT_WINDOW_SEC then
				local doors = svc("DoorService")
				local stallDoor = getStallDoor()
				local doorPos = if doors and doors.GetHingedDoorPosition and stallDoor
					then (doors:GetHingedDoorPosition(stallDoor) or STALL_OUTSIDE_POS)
					else STALL_OUTSIDE_POS
				if flat(doorPos - anchor.Position).Magnitude <= 6.2 then
					if doors and doors.SetHingedDoorOpen and stallDoor then
						doors:SetHingedDoorOpen(stallDoor, true)
					end
					lastSeen[who] = now
					lastSeenPos[who] = STALL_INSIDE_POS
					goTo(STALL_INSIDE_POS)
				else
					local standSpot = Vector3.new(STALL_OUTSIDE_POS.X, anchor.Position.Y, STALL_OUTSIDE_POS.Z)
					if not pathGoal or flat(pathGoal - standSpot).Magnitude > 2 or now - lastPathClock > 1.2 then
						goTo(standSpot)
					end
				end
				if token ~= myToken then return end
				followPath(CFG.RunSpeed, dt)
			else
				setState("Search", nil)
				goTo(lastSeenPos[who] or root.Position)
			end
			return
		end
		-- Caught?
		local gap = flat(root.Position - anchor.Position).Magnitude
		if gap <= CFG.CatchDistance and math.abs(root.Position.Y - anchor.Position.Y - 3) < 5 then
			eat(who, "REDHUNT_CAUGHT", true)
			return
		end
		if now - (lastSeen[who] or 0) > CFG.ChaseLoseSeconds then
			setState("Search", nil)
			goTo(lastSeenPos[who] or root.Position)
			return
		end
		-- Straight at them when the way is clear, otherwise a fresh path every 0.6 s
		local direct = gap < 14 and (fraction[who] or 0) > 0
		if direct then
			path, pathIndex = { Vector3.new(root.Position.X, anchor.Position.Y, root.Position.Z) }, 1
			followPath(CFG.RunSpeed, dt)
		else
			if now - lastPathClock > 0.6 or #path == 0 or pathIndex > #path then
				goTo(lastSeenPos[who] or root.Position)
			end
			if token ~= myToken then return end
			followPath(CFG.RunSpeed, dt)
		end
	elseif state == "Ritual" then
		local c = circlePart
		if not c then
			setState("Patrol", nil)
			return
		end
		local center = c.Position - Vector3.new(0, c.Size.Y / 2, 0)
		if flat(center - anchor.Position).Magnitude > 3.2 and now - stateSince < 30 then
			setClip("Walk")
			if #path == 0 or pathIndex > #path then
				local hasPath = computePath(center)
				if token ~= myToken then return end
				if not hasPath then
					path, pathIndex = { center }, 1
				end
			end
			followPath(CFG.WalkSpeed, dt)
			rig.model:SetAttribute("RitualStandUntil", 0)
		else
			setClip("IdleStanding")
			faceTowards(center, 0.2)
			local standUntil = rig.model:GetAttribute("RitualStandUntil")
			if type(standUntil) ~= "number" or standUntil == 0 then
				rig.model:SetAttribute("RitualStandUntil", now + CFG.RitualStandSeconds)
			elseif now >= standUntil then
				rig.model:SetAttribute("RitualStandUntil", nil)
				setState("Patrol", nil)
				path = {}
			end
		end
	end
end

-- ------------------------------------------------------------------ lifecycle
function RedLightHunt.Init(reg: any)
	registry = reg
end

function RedLightHunt.IsActive(): boolean
	return active
end

function RedLightHunt.Start(durationSeconds: number): boolean
	if active or workspace:GetAttribute("NpcSpawningClosed") then
		return false
	end
	local m = map()
	if not m then
		return false
	end
	token += 1
	local myToken = token
	active = true
	startedAt = os.clock()
	endsAt = startedAt + durationSeconds
	relicPlaced = false
	carrier = nil
	clearLure()
	table.clear(curiousCooldown)
	table.clear(lastSeen)
	table.clear(lastSeenPos)
	table.clear(inStallState)
	table.clear(enteredClosedStallAt)
	stallWasClosed = false
	table.clear(counterAcc)
	table.clear(outsideAcc)
	table.clear(eaten)

	local f = Instance.new("Folder")
	f.Name = "RedLightHunt"
	f:SetAttribute("Active", true)
	f:SetAttribute("EndsAt", serverNow() + durationSeconds)
	f:SetAttribute("Duration", durationSeconds)
	f:SetAttribute("RelicPlaced", false)
	f.Parent = workspace
	folder = f

	if not spawnRelicAndCircle() then
		RedLightHunt.Stop(true)
		return false
	end
	local spawnAt = pickSpawn()
	if not spawnAt then
		RedLightHunt.Stop(true)
		return false
	end
	addDoorModifiers()

	local r = Haunter.Create("RedLightHunter")
	rig = r
	anchor = CFrame.new(spawnAt) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
	Haunter.Pose(r, "IdleStanding", 0, anchor)
	r.model:SetAttribute("HuntVisible", true)
	clip = ""
	screamUntil = 0
	setClip("IdleStanding")
	setState("Patrol", nil)
	path, pathIndex, pathGoal = {}, 1, nil
	publishAnchor()
	r.model:AddTag(RedLightHunt.Tag)
	r.model.Parent = f

	local duty = svc("StoreDutyService")
	if duty then
		if duty.SetRedLightHuntActive then
			duty:SetRedLightHuntActive(true)
		end
		if duty.SetRedLightHuntStatus then
			duty:SetRedLightHuntStatus({ Deadline = endsAt, Placed = 0, Total = 1 })
		end
	end
	local rules = svc("RuleEngineService")
	if rules and rules.SetHuntBreachHandler then
		rules:SetHuntBreachHandler(function(player: Player, ruleId: string)
			RedLightHunt.Breach(player, ruleId)
		end)
	end
	-- (The red "กฎร้านเปลี่ยนแล้ว" banner and the rule swap are client-side, keyed on the folder's Active attribute.)

	task.spawn(function()
		local last = os.clock()
		local shift = svc("ShiftStateService")
		while active and token == myToken do
			task.wait(TICK)
			if not active or token ~= myToken then
				break
			end
			if workspace:GetAttribute("ShiftClosing") or (shift and shift:GetPhase() ~= "ActiveShift") then
				RedLightHunt.Stop(true)
				break
			end
			local now = os.clock()
			local dt = math.min(0.25, now - last)
			last = now
			local ok, err = pcall(step, dt)
			if not ok then
				warn("[RedLightHunt] step failed: " .. tostring(err))
			end
			if token == myToken then
				publishAnchor()
			end
		end
	end)
	return true
end

-- silent: the shift ended (no relic penalty)
function RedLightHunt.Stop(silent: boolean?)
	if not active then
		return
	end
	active = false
	token += 1
	clearLure()
	if not silent and not relicPlaced and not workspace:GetAttribute("ShiftClosing") then
		local strikes = svc("StrikeService")
		if strikes and strikes.TriggerStoreWideBreach then
			Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({ CueId = "SfxHorrorStinger", Pitch = 0.9, MaxDuration = 2.4 })
			strikes:TriggerStoreWideBreach("REDHUNT_RELIC")
		end
	end
	setCarrier(nil)
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("CarryingRelic") ~= nil then
			p:SetAttribute("CarryingRelic", nil)
		end
	end
	clearDoorModifiers()
	local doors = svc("DoorService")
	if doors and doors.SetHaunterPosition then
		doors:SetHaunterPosition(nil)
	end
	local rules = svc("RuleEngineService")
	if rules and rules.SetHuntBreachHandler then
		rules:SetHuntBreachHandler(nil)
	end
	local duty = svc("StoreDutyService")
	if duty and duty.SetRedLightHuntActive then
		duty:SetRedLightHuntActive(false)
	end
	if folder then
		folder:SetAttribute("Active", false)
		local f = folder
		if workspace:GetAttribute("ShiftClosing") then
			f:Destroy()
		else
			-- Give clients a moment to fade the Haunter out before the folder goes
			task.delay(1.5, function()
				f:Destroy()
			end)
		end
	end
	folder = nil
	rig = nil
	relic = nil
	relicPrompt = nil
	circlePart = nil
	circlePrompt = nil
	path = {}
end

return RedLightHunt
