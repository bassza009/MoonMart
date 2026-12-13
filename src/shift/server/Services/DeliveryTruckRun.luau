--!strict
--[[
	Moon Mart — the 03:00 delivery truck (docs/12 G, package 5; used by StoreDutyService)
	  * The truck backs down the back alley out of the dark north end (headlights on, red tail lights, a white
	    reversing light) and stops with its rear near the back door. The alley is walled at the south end, so it
	    reverses in and later drives out forward the way it came.
	  * The driver climbs out of the cab on the store side (right-hand drive) holding the box, walks to the back door
	    and faces it; only then does the delivery window really start (onAtDoor: the knock).
	  * Leave(): the driver walks back and climbs in, and the truck drives off north into the dark and is removed.
	    Asked for while it is still arriving, he still comes to the door first, then turns straight back.
	Anchored models moved with PivotTo on Heartbeat; the driver's R6 joints swing like NpcDirectorService's walk.
	Sound (2026-11-28): a diesel engine loop on the truck (revving while it moves, idling while parked) and a
	reversing beeper while it backs in, played by every client on parts of the truck (AudioCue AttachTo/LoopKey).
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Remotes = require(ReplicatedStorage.Shared.Network.Remotes)

local DeliveryTruckRun = {}

local LANE_X = -60 -- truck centre line down the alley (the dumpster and the bay curb stay clear)
local PIVOT_Y = 0.37 -- the template's pivot height with its wheels on the pavement
local PARK_REAR_Z = 43.2 -- the rear bumper stops here; the street lamp's pole starts at z 44.5
local START_Z = -82 -- out of sight beyond the dark north fade (z -64)
local GONE_Z = -112
local REVERSE_SPEED = 9 -- average studs/s backing in (slowing to a stop)
local DRIVE_SPEED = 13 -- average studs/s driving off (pulling away slowly)
local WALK_SPEED = 6
local DRIVER_Y = 3.0 -- cast models stand with their pivot here
local DOOR_STAND = Vector3.new(-42.5, DRIVER_Y, 43.0) -- where he waits (as before this package)
local DOOR_FACE = Vector3.new(-38.5, DRIVER_Y, 43.0)
local KERB_POINT = Vector3.new(-53, DRIVER_Y, 36) -- between the truck and the door

type Joint = { Motor: Motor6D, Base: CFrame }

export type Run = {
	Truck: Model,
	Driver: Model,
	Joints: { [string]: Joint },
	Rot: CFrame, -- truck rotation facing north
	ParkZ: number,
	CabDoor: Vector3,
	ReverseLight: PointLight?,
	LeaveRequested: boolean,
	Cancelled: boolean,
	SoundKey: string, -- unique per run, for the looping engine and beeper
	Engine: BasePart, -- where the engine sound sits (front of the truck)
	Beeper: BasePart?, -- where the reversing beep sits (the reversing light)
}

local runs: { [Run]: boolean } = {}
local runCount = 0

-- Engine pitch: backing in, idling parked, pulling away
local ENGINE_REVERSE = 1.12
local ENGINE_IDLE = 0.86
local ENGINE_DRIVE = 1.32

local function audio(payload: { [string]: any })
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients(payload)
end

local function engineAt(run: Run, pitch: number)
	audio({
		CueId = "SfxTruckEngine",
		AttachTo = run.Engine,
		Position = run.Engine.Position,
		LoopKey = run.SoundKey .. "_engine",
		Pitch = pitch,
	})
end

local function beeper(run: Run, on: boolean)
	if on and run.Beeper then
		audio({
			CueId = "SfxTruckReverseBeep",
			AttachTo = run.Beeper,
			Position = run.Beeper.Position,
			LoopKey = run.SoundKey .. "_beep",
		})
	elseif not on then
		audio({ StopLoopKey = run.SoundKey .. "_beep" })
	end
end

local function yaw(v: Vector3): number
	return math.atan2(-v.X, -v.Z)
end

-- The template is authored at an angle; its front is where the headlights are.
local function measureTruck(truck: Model): (Vector3, number, number, number)
	local pivot = truck:GetPivot()
	local sum, n, lightY = Vector3.zero, 0, 2.0
	for _, c in ipairs(truck:GetChildren()) do
		if c.Name == "Headlight" and c:IsA("BasePart") then
			local p = pivot:PointToObjectSpace(c.Position)
			sum += p
			lightY = p.Y
			n += 1
		end
	end
	local front = if n > 0 then sum / n else Vector3.new(0, 0, -10)
	local flat = Vector3.new(front.X, 0, front.Z)
	local dir = if flat.Magnitude > 0.01 then flat.Unit else Vector3.new(0, 0, -1)
	-- half width: the widest part measured across the truck
	local right = Vector3.new(-dir.Z, 0, dir.X)
	local halfWid = 3
	for _, c in ipairs(truck:GetDescendants()) do
		if c:IsA("BasePart") and c.Size.Magnitude > 4 then
			local lp = pivot:PointToObjectSpace(c.Position)
			local across = math.abs(lp:Dot(right))
			local rel = pivot:ToObjectSpace(c.CFrame)
			local ext = math.abs(rel.RightVector:Dot(right)) * c.Size.X * 0.5
				+ math.abs(rel.UpVector:Dot(right)) * c.Size.Y * 0.5
				+ math.abs(rel.LookVector:Dot(right)) * c.Size.Z * 0.5
			halfWid = math.max(halfWid, across + ext)
		end
	end
	return dir, flat.Magnitude + 0.3, math.min(halfWid, 4.5), lightY
end

local function lamp(truck: Model, name: string, at: CFrame, color: Color3, lightRange: number?, brightness: number?): (Part, PointLight?)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = Vector3.new(0.45, 0.45, 0.2)
	p.CFrame = at
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Parent = truck
	local light: PointLight? = nil
	if lightRange then
		local l = Instance.new("PointLight")
		l.Color = color
		l.Range = lightRange
		l.Brightness = brightness or 1
		l.Shadows = false
		l.Parent = p
		light = l
	end
	return p, light
end

local function findJoints(driver: Model): { [string]: Joint }
	local joints: { [string]: Joint } = {}
	for _, d in ipairs(driver:GetDescendants()) do
		if d:IsA("Motor6D") then
			joints[d.Name] = { Motor = d, Base = d.C0 }
		end
	end
	return joints
end

local function pose(run: Run, swing: number, bob: number)
	local j = run.Joints
	local holding = run.Driver:FindFirstChild("DriverRelicProp") ~= nil
	local function set(name: string, c: CFrame)
		local jt = j[name]
		if jt then
			jt.Motor.C0 = jt.Base * c
		end
	end
	set("RootJoint", CFrame.new(0, bob, 0))
	set("LeftHip", CFrame.Angles(swing, 0, 0))
	set("RightHip", CFrame.Angles(-swing, 0, 0))
	-- carrying the box: both arms out in front; otherwise they swing against the legs
	set("LeftShoulder", CFrame.Angles(if holding then math.rad(70) else -swing * 0.65, 0, 0))
	set("RightShoulder", CFrame.Angles(if holding then math.rad(70) else swing * 0.65, 0, 0))
end

-- Slides the truck along the lane from z0 to z1 at `speed` on average. ease: "Out" slows to a stop, "In" pulls away.
local function slideTruck(run: Run, z0: number, z1: number, speed: number, ease: string): boolean
	local duration = math.abs(z1 - z0) / speed
	local t = 0
	while t < duration do
		if run.Cancelled or not run.Truck.Parent then
			return false
		end
		t += RunService.Heartbeat:Wait()
		local a = math.clamp(t / duration, 0, 1)
		local e = if ease == "Out" then 1 - (1 - a) ^ 2 elseif ease == "In" then a * a else a
		run.Truck:PivotTo(CFrame.new(LANE_X, PIVOT_Y, z0 + (z1 - z0) * e) * run.Rot)
	end
	return true
end

local function walk(run: Run, points: { Vector3 }): boolean
	local drv = run.Driver
	local phase = 0
	for _, target in ipairs(points) do
		while true do
			if run.Cancelled or not drv.Parent then
				return false
			end
			local dt = RunService.Heartbeat:Wait()
			local cur = drv:GetPivot()
			local flat = Vector3.new(target.X - cur.X, 0, target.Z - cur.Z)
			local dist = flat.Magnitude
			local step = WALK_SPEED * dt
			if dist <= step then
				local at = Vector3.new(target.X, DRIVER_Y, target.Z)
				drv:PivotTo(if dist > 0.01 then CFrame.lookAt(at, at + flat.Unit) else CFrame.new(at) * cur.Rotation)
				break
			end
			local dir = flat.Unit
			local nextPos = Vector3.new(cur.X + dir.X * step, DRIVER_Y, cur.Z + dir.Z * step)
			drv:PivotTo((CFrame.new(nextPos) * cur.Rotation):Lerp(CFrame.lookAt(nextPos, nextPos + dir), math.clamp(dt * 10, 0, 1)))
			phase += dt * WALK_SPEED * 0.85
			pose(run, math.sin(phase) * 0.65, math.abs(math.cos(phase)) * 0.08)
		end
	end
	pose(run, 0, 0)
	return true
end

local function turnTo(run: Run, lookAt: Vector3)
	local drv = run.Driver
	local start = drv:GetPivot()
	local goal = CFrame.lookAt(start.Position, Vector3.new(lookAt.X, start.Position.Y, lookAt.Z))
	local t = 0
	while t < 0.35 do
		if run.Cancelled or not drv.Parent then
			return
		end
		t += RunService.Heartbeat:Wait()
		drv:PivotTo(start:Lerp(goal, math.clamp(t / 0.35, 0, 1)))
	end
end

local function finish(run: Run)
	runs[run] = nil
	audio({ StopLoopKey = run.SoundKey .. "_engine" })
	audio({ StopLoopKey = run.SoundKey .. "_beep" })
	if run.Driver.Parent then
		run.Driver:Destroy()
	end
	if run.Truck.Parent then
		run.Truck:Destroy()
	end
end

local function leave(run: Run)
	-- back to the cab, climb in, drive off north
	if run.Driver.Parent then
		turnTo(run, KERB_POINT)
		if not walk(run, { KERB_POINT, run.CabDoor }) then
			return finish(run)
		end
		task.wait(0.4)
		run.Driver:Destroy()
	end
	task.wait(0.9)
	if run.Cancelled then
		return finish(run)
	end
	engineAt(run, ENGINE_DRIVE)
	slideTruck(run, run.ParkZ, GONE_Z, DRIVE_SPEED, "In")
	finish(run)
end

--[[
	Starts the arrival. `truck` and `driver` are fresh, unparented clones (the driver may carry DriverRelicProp);
	both are parented to `folder` when they come into view. `onAtDoor` runs once the driver stands at the back door,
	unless Leave() was asked for first.
]]
function DeliveryTruckRun.Arrive(truck: Model, driver: Model, folder: Instance, onAtDoor: () -> ()): Run
	local front, halfLen, halfWid, lightY = measureTruck(truck)
	local north = Vector3.new(0, 0, -1)
	local rot = CFrame.Angles(0, yaw(north) - yaw(front), 0)
	local parkZ = PARK_REAR_Z - halfLen

	-- red tail lights and a white reversing light on the back (placed while the truck is at its template pivot)
	local pivot = truck:GetPivot()
	local right = Vector3.new(-front.Z, 0, front.X)
	local rear = -front * (halfLen - 0.25)
	for _, side in ipairs({ -1, 1 }) do
		lamp(truck, "TailLight", pivot * CFrame.new(rear + right * side * (halfWid - 0.7) + Vector3.new(0, lightY, 0)),
			Color3.fromRGB(255, 30, 25), if side == 1 then 9 else nil, 1.4)
	end
	local reverseBulb, reverseLight = lamp(truck, "ReverseLight", pivot * CFrame.new(rear + Vector3.new(0, lightY - 0.6, 0)),
		Color3.fromRGB(255, 250, 235), 12, 1.2)
	-- an invisible spot over the engine for its sound
	local engine = Instance.new("Part")
	engine.Name = "EngineSound"
	engine.Size = Vector3.new(0.4, 0.4, 0.4)
	engine.CFrame = pivot * CFrame.new(front * (halfLen - 1.5) + Vector3.new(0, lightY, 0))
	engine.Transparency = 1
	engine.Anchored = true
	engine.CanCollide = false
	engine.CanQuery = false
	engine.CanTouch = false
	engine.CastShadow = false
	engine.Parent = truck
	runCount += 1

	local cabZ = parkZ - halfLen + 3.5
	local run: Run = {
		Truck = truck,
		Driver = driver,
		Joints = findJoints(driver),
		Rot = rot,
		ParkZ = parkZ,
		CabDoor = Vector3.new(LANE_X + halfWid + 1.3, DRIVER_Y, cabZ),
		ReverseLight = reverseLight,
		LeaveRequested = false,
		Cancelled = false,
		SoundKey = "DeliveryTruck" .. runCount,
		Engine = engine,
		Beeper = reverseBulb,
	}
	runs[run] = true

	truck:PivotTo(CFrame.new(LANE_X, PIVOT_Y, START_Z) * rot)
	truck.Parent = folder
	engineAt(run, ENGINE_REVERSE)
	beeper(run, true)
	-- once more a moment later, for clients the truck's parts hadn't reached yet (a repeat only re-sets the pitch)
	task.delay(0.7, function()
		if runs[run] and not run.Cancelled and run.Truck.Parent then
			engineAt(run, ENGINE_REVERSE)
			beeper(run, true)
		end
	end)

	task.spawn(function()
		if not slideTruck(run, START_Z, parkZ, REVERSE_SPEED, "Out") then
			return finish(run)
		end
		beeper(run, false)
		engineAt(run, ENGINE_IDLE)
		if run.ReverseLight then
			run.ReverseLight.Enabled = false
			local bulb = run.ReverseLight.Parent
			if bulb and bulb:IsA("BasePart") then
				bulb.Color = Color3.fromRGB(70, 70, 70)
			end
		end
		task.wait(1.0) -- the cab door opens
		if run.Cancelled then
			return finish(run)
		end
		driver:PivotTo(CFrame.lookAt(run.CabDoor, run.CabDoor + Vector3.new(1, 0, 0)))
		pose(run, 0, 0)
		driver.Parent = folder
		if not walk(run, { KERB_POINT, DOOR_STAND }) then
			return finish(run)
		end
		turnTo(run, DOOR_FACE)
		if not run.LeaveRequested then
			onAtDoor()
		end
		while not run.LeaveRequested and not run.Cancelled do
			task.wait(0.15)
		end
		if run.Cancelled then
			return finish(run)
		end
		task.wait(0.8) -- a beat at the door before he goes
		leave(run)
	end)
	return run
end

-- The delivery is over (taken or missed): he goes back to the truck and it drives off.
function DeliveryTruckRun.Leave(run: Run)
	run.LeaveRequested = true
end

-- Gone at once (shift closing, a new delivery replacing it).
function DeliveryTruckRun.Cancel(run: Run)
	run.Cancelled = true
	finish(run)
end

function DeliveryTruckRun.CancelAll()
	for run in pairs(runs) do
		DeliveryTruckRun.Cancel(run)
	end
end

return DeliveryTruckRun
