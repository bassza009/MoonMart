--!strict
--[[
	Moon Mart — the unblinking stare (docs/14 §3, ghost package 2)
	  * When the blue light starts it walks in from the street through the front door and takes the back spot of a
	    counter queue lane (whichever is free), facing the counter.
	  * While it stands there its head slowly turns to follow the nearest player (yaw limited to ±80°, pitch ±35°).
	  * Looking at it for 1.5 s breaks rule 10 (RuleEngineService's blue-light look check, any cast actor with a
	    LookTarget) and it lunges at that player (GhostScares, hooked in RuleEngineService).
	  * When the blue light ends it walks back out and is removed.
	Driven by EventCast (Show at the event's start, Leave at its end, Cancel when the shift clears).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Nav = require(ReplicatedStorage.Shared.Config.StoreNavigationGraph)
local NpcCastModels = require(script.Parent.NpcCastModels)
local CastWalk = require(script.Parent.CastWalk)

local StareGhost = {}

local NPC_ID = "Ghost_UnblinkingStare"
local WALK_SPEED = 6.5 -- unhurried
local HEAD_TURN_SPEED = math.rad(70) -- per second: it turns slowly
local MAX_YAW = math.rad(80)
local MAX_PITCH = math.rad(35)
local TRACK_RANGE = 40

type State = {
	Walker: CastWalk.Walker,
	Leaving: boolean,
	Yaw: number,
	Pitch: number,
	Track: RBXScriptConnection?,
}

local current: State? = nil

-- The back spot of a queue lane nobody is standing on (lane 2 first: it is nearest the door).
local function pickSpot(): (Vector3, Vector3, { Vector3 }) -- spot, the point it faces, the path there
	local nodes = Nav.Nodes
	local options = {
		{ spot = nodes.C2_Q3, path = { nodes.FrontDoor, nodes.C2_Q3 }, face = Vector3.new(21.0, 3.0, 38.0) },
		{ spot = nodes.C1_Q3, path = { nodes.FrontDoor, nodes.A3_S, nodes.C1_Q3 }, face = Vector3.new(14.6, 3.0, 38.0) },
		{ spot = nodes.C2_Q2, path = { nodes.FrontDoor, nodes.C2_Q3, nodes.C2_Q2 }, face = Vector3.new(21.0, 3.0, 38.0) },
	}
	local function taken(pos: Vector3): boolean
		for _, m in ipairs(workspace:GetDescendants()) do
			if m:IsA("Model") and m:GetAttribute("NpcId") ~= nil and m.PrimaryPart then
				local p = m.PrimaryPart.Position
				if Vector3.new(p.X - pos.X, 0, p.Z - pos.Z).Magnitude < 1.6 then
					return true
				end
			end
		end
		for _, plr in ipairs(Players:GetPlayers()) do
			local r = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
			if r and r:IsA("BasePart") and Vector3.new(r.Position.X - pos.X, 0, r.Position.Z - pos.Z).Magnitude < 1.6 then
				return true
			end
		end
		return false
	end
	for _, o in ipairs(options) do
		if not taken(o.spot) then
			return o.spot, o.face, o.path
		end
	end
	local o = options[1]
	return o.spot, o.face, o.path
end

local function nearestHead(from: Vector3): Vector3?
	local best: Vector3? = nil
	local bestDist = TRACK_RANGE
	for _, plr in ipairs(Players:GetPlayers()) do
		local char = plr.Character
		local head = char and char:FindFirstChild("Head")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if head and head:IsA("BasePart") and (not hum or hum.Health > 0) then
			local d = (head.Position - from).Magnitude
			if d < bestDist then
				bestDist = d
				best = head.Position
			end
		end
	end
	return best
end

-- The head follows the nearest player, slowly, within what a neck can do.
local function startTracking(s: State)
	local w = s.Walker
	local torso = w.Model:FindFirstChild("Torso")
	if not (torso and torso:IsA("BasePart")) then
		return
	end
	local acc = 0
	s.Track = RunService.Heartbeat:Connect(function(dt: number)
		if not CastWalk.Alive(w) then
			return
		end
		acc += dt
		if acc < 1 / 20 then
			return
		end
		local step = acc
		acc = 0
		local neckPos = torso.CFrame * Vector3.new(0, 1.2, 0)
		local target = nearestHead(neckPos)
		local wantYaw, wantPitch = 0, 0
		if target then
			local v = torso.CFrame:VectorToObjectSpace(target - neckPos)
			local flat = math.sqrt(v.X * v.X + v.Z * v.Z)
			wantYaw = math.clamp(math.atan2(-v.X, -v.Z), -MAX_YAW, MAX_YAW)
			wantPitch = math.clamp(math.atan2(v.Y, math.max(flat, 0.01)), -MAX_PITCH, MAX_PITCH)
		end
		local maxStep = HEAD_TURN_SPEED * step
		s.Yaw += math.clamp(wantYaw - s.Yaw, -maxStep, maxStep)
		s.Pitch += math.clamp(wantPitch - s.Pitch, -maxStep, maxStep)
		CastWalk.SetJoint(w, "Neck", CFrame.Angles(0, s.Yaw, 0) * CFrame.Angles(s.Pitch, 0, 0))
	end)
end

local function stopTracking(s: State)
	if s.Track then
		s.Track:Disconnect()
		s.Track = nil
	end
	CastWalk.SetJoint(s.Walker, "Neck", CFrame.new())
end

function StareGhost.Cancel()
	local s = current
	current = nil
	if s then
		s.Walker.Cancelled = true
		stopTracking(s)
		if s.Walker.Model.Parent then
			s.Walker.Model:Destroy()
		end
	end
end

-- The blue light has started.
function StareGhost.Show()
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	StareGhost.Cancel()
	local nodes = Nav.Nodes
	local model = NpcCastModels.Clone(NPC_ID, "EventCast_BlueLightAnomaly", CFrame.lookAt(nodes.OutsideSpawn, nodes.FrontDoor))
	if not model then
		return
	end
	model:SetAttribute("DirectorEventId", "BlueLightAnomaly")
	model.Parent = workspace
	local s: State = {
		Walker = CastWalk.new(model, WALK_SPEED),
		Leaving = false,
		Yaw = 0,
		Pitch = 0,
		Track = nil,
	}
	current = s
	local _, face, path = pickSpot()
	local arrival = s.Walker
	task.spawn(function()
		if not CastWalk.WalkTo(arrival, path) then
			return
		end
		if not CastWalk.TurnTo(arrival, face, 0.6) then
			return
		end
		if CastWalk.Alive(arrival) and not s.Leaving then
			startTracking(s)
		end
	end)
end

-- The blue light has ended: it walks back out into the street and is gone.
function StareGhost.Leave()
	local s = current
	if not s or s.Leaving then
		return
	end
	s.Leaving = true
	stopTracking(s)
	-- stop an arrival still on its way, and walk out with a fresh walker sharing the same joints
	s.Walker.Cancelled = true
	local w = table.clone(s.Walker)
	w.Cancelled = false
	s.Walker = w
	local nodes = Nav.Nodes
	task.spawn(function()
		RunService.Heartbeat:Wait()
		local pos = w.Model:GetPivot().Position
		local route = { nodes.FrontDoor, nodes.OutsideSpawn, nodes.OutsideSpawn + Vector3.new(8, 0, 0) }
		if pos.X < nodes.A3_S.X - 1 then
			table.insert(route, 1, nodes.A3_S)
		end
		CastWalk.WalkTo(w, route)
		if current == s then
			current = nil
		end
		if w.Model.Parent then
			w.Model:Destroy()
		end
	end)
end

return StareGhost
