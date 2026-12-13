--!strict
--[[
	Moon Mart — the former manager (docs/14 §6, ghost package 4)
	  * Once a night, at a random moment in the 05:00 hour, he stands outside under the street lamp nearest the
	    front door, facing the store, and slowly beckons. He casts no shadow.
	  * The front door slides open by itself and stays open while he is there (DoorService:SetFrontDoorHeldOpen).
	  * Anyone who steps out past the front glass before 06:00 is grabbed: his lunge (GhostScares) plus a rule 1
	    strike. Then he is gone and the door closes.
	  * On CCTV his head is gone: only the empty uniform shows (IsHiddenInCctv on the head and hair).
	It watches the shift clock itself (ShiftStateService); EventCast.ClearAll clears it on a shift reset.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Constants = require(ReplicatedStorage.Shared.Constants)
local NpcCastModels = require(script.Parent.NpcCastModels)
local CastWalk = require(script.Parent.CastWalk)
local GhostScares = require(script.Parent.GhostScares)

local FormerManager = {}

local NPC_ID = "SpecialGhost_FormerManager"
local SCARE_TEMPLATE = "sghost_former_manager"
local HOUR = 5
local DOOR_POINT = Vector3.new(27, 3, 30) -- the sliding front door
local FRONT_LINE_X = 28.2 -- the front glass stands at x 27; past this you are out the front
local FRONT_Z = { -21, 51 } -- the length of the store front
local FALLBACK_SPOT = Vector3.new(58.5, 3, 47.5)
local CCTV_HIDDEN = { Head = true, Acc_Hair = true, Acc_HairSide = true }

type State = {
	Model: Model,
	Walker: CastWalk.Walker,
	Conn: RBXScriptConnection?,
}

local current: State? = nil
local doneThisShift = false
local pendingToken = 0

-- Lazy: services that are loaded through the same require chain as EventCast
local function service(name: string): any
	local ok, mod = pcall(function()
		return require(script.Parent:FindFirstChild(name) :: ModuleScript)
	end)
	return if ok then mod else nil
end

-- At the foot of the street lamp nearest the front door, on the store side, standing on the ground.
local function lampSpot(model: Model): CFrame
	local best: Vector3? = nil
	local bestDist = math.huge
	local exterior = workspace:FindFirstChild("MoonMartGreybox")
	exterior = exterior and exterior:FindFirstChild("Exterior")
	if exterior then
		for _, m in ipairs(exterior:GetChildren()) do
			if m:IsA("Model") and string.find(m.Name, "StreetLamp", 1, true) then
				local cf = m:GetBoundingBox()
				local d = Vector3.new(cf.X - DOOR_POINT.X, 0, cf.Z - DOOR_POINT.Z).Magnitude
				if cf.X > 30 and d < bestDist then
					best, bestDist = cf.Position, d
				end
			end
		end
	end
	local base = best or FALLBACK_SPOT
	local toDoor = Vector3.new(DOOR_POINT.X - base.X, 0, DOOR_POINT.Z - base.Z)
	toDoor = if toDoor.Magnitude > 0.01 then toDoor.Unit else Vector3.new(-1, 0, 0)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = { model }
	local doors = workspace:FindFirstChild("MoonMartGreybox")
	doors = doors and doors:FindFirstChild("InteractiveDoors")
	local frontDoor = doors and doors:FindFirstChild("FrontDoor_Sliding")
	if frontDoor then
		table.insert(ignore, frontDoor) -- it is about to slide open for him
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character then
			table.insert(ignore, plr.Character)
		end
	end
	params.FilterDescendantsInstances = ignore
	-- around the lamp's foot, store side first: the first spot someone at the front door can see him from
	-- (the sign pillar next to the lamp hides some of them)
	local eye = Vector3.new(DOOR_POINT.X - 1.5, 5, DOOR_POINT.Z)
	local fallback: CFrame? = nil
	for _, deg in ipairs({ 0, 35, -35, 70, -70, 105, -105 }) do
		local dir = CFrame.Angles(0, math.rad(deg), 0):VectorToWorldSpace(toDoor)
		local spot = Vector3.new(base.X, 0, base.Z) + dir * 3
		local down = workspace:Raycast(spot + Vector3.new(0, 30, 0), Vector3.new(0, -60, 0), params)
		local groundY = if down then down.Position.Y else 0
		local stand = Vector3.new(spot.X, groundY + 3, spot.Z)
		local cf = CFrame.lookAt(stand, Vector3.new(DOOR_POINT.X, stand.Y, DOOR_POINT.Z))
		fallback = fallback or cf
		local head = stand + Vector3.new(0, 1.6, 0)
		local torso = stand + Vector3.new(0, 0.2, 0)
		if not workspace:Raycast(eye, (head - eye) * 0.98, params) and not workspace:Raycast(eye, (torso - eye) * 0.98, params) then
			return cf
		end
	end
	return fallback :: CFrame
end

local function setDoorHeld(held: boolean)
	local doors = service("DoorService")
	if doors and doors.SetFrontDoorHeldOpen then
		doors:SetFrontDoorHeldOpen(held)
	end
end

function FormerManager.Clear()
	pendingToken += 1
	local s = current
	current = nil
	if s then
		s.Walker.Cancelled = true
		if s.Conn then
			s.Conn:Disconnect()
		end
		if s.Model.Parent then
			s.Model:Destroy()
		end
		setDoorHeld(false)
	end
end

local function isOutFront(pos: Vector3): boolean
	return pos.X > FRONT_LINE_X and pos.Z > FRONT_Z[1] and pos.Z < FRONT_Z[2]
end

local function grab(player: Player)
	GhostScares.Scare(player, SCARE_TEMPLATE, "Lunge")
	local rules = service("RuleEngineService")
	if rules and rules.ReportViolation then
		rules:ReportViolation("RULE_01", player)
	end
	FormerManager.Clear() -- he has what he came for
end

function FormerManager.Show()
	if workspace:GetAttribute("NpcSpawningClosed") == true or workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	FormerManager.Clear()
	local model = NpcCastModels.Clone(NPC_ID, "EventCast_FormerManager", CFrame.new(0, -200, 0))
	if not model then
		return
	end
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.CastShadow = false -- he throws no shadow under the lamp
			if CCTV_HIDDEN[d.Name] then
				d:SetAttribute(Constants.Attributes.IsHiddenInCctv, true) -- CCTV: just the uniform
			end
		end
	end
	model:PivotTo(lampSpot(model))
	model:SetAttribute("DirectorEventId", "FormerManager")
	model.Parent = workspace
	local s: State = { Model = model, Walker = CastWalk.new(model, 0), Conn = nil }
	current = s
	setDoorHeld(true)

	local t = 0
	local checkAcc = 0
	s.Conn = RunService.Heartbeat:Connect(function(dt: number)
		if not CastWalk.Alive(s.Walker) then
			return
		end
		t += dt
		-- the slow beckon: right arm out, the hand curling in and out; head a little on one side
		CastWalk.SetJoint(s.Walker, "RightShoulder", CFrame.Angles(math.rad(88 + 16 * math.sin(t * 2.2)), 0, math.rad(-8)))
		CastWalk.SetJoint(s.Walker, "Neck", CFrame.Angles(0, 0, math.rad(9)))
		checkAcc += dt
		if checkAcc < 0.1 then
			return
		end
		checkAcc = 0
		local strikes = service("StrikeService")
		local shift = service("ShiftStateService")
		for _, plr in ipairs(Players:GetPlayers()) do
			local root = plr.Character and plr.Character:FindFirstChild("HumanoidRootPart")
			local alive = strikes == nil or strikes.IsAlive == nil or strikes:IsAlive(plr)
			local playing = shift == nil or shift.IsParticipant == nil or shift:IsParticipant(plr)
			if root and root:IsA("BasePart") and alive and playing and isOutFront(root.Position) then
				grab(plr)
				return
			end
		end
	end)
end

-- Watch the shift clock: once per shift, at a random moment in the 05:00 hour.
task.spawn(function()
	while true do
		task.wait(1)
		local shift = service("ShiftStateService")
		if not shift or not shift.GetPhase then
			continue
		end
		local phase = shift:GetPhase()
		local hour = if shift.GetCurrentHour then shift:GetCurrentHour() else 0
		local mode = if shift.GetMode then shift:GetMode() else "shift"
		if phase ~= "ActiveShift" or hour < HOUR then
			if current and phase ~= "ActiveShift" then
				FormerManager.Clear()
			end
			if hour < HOUR or phase ~= "ActiveShift" then
				doneThisShift = false
			end
		elseif hour == HOUR and not doneThisShift and mode == "shift" then
			doneThisShift = true
			pendingToken += 1
			local token = pendingToken
			local delaySec = Constants.RealSecondsPerHour * (0.08 + math.random() * 0.32)
			task.delay(delaySec, function()
				if token == pendingToken and shift:GetPhase() == "ActiveShift" then
					FormerManager.Show()
				end
			end)
		end
	end
end)

return FormerManager
