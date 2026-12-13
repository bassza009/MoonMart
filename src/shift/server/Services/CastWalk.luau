--!strict
--[[
	Moon Mart — walking for the cast actors (docs/14 ghosts): anchored R6 cast models (NpcCastModels) moved with
	PivotTo on Heartbeat, legs and arms swung on their Motor6D C0s like NpcDirectorService's customers.
	Every call that yields returns false once the walker is cancelled or its model is gone.
]]

local RunService = game:GetService("RunService")

local CastWalk = {}

type Joint = { Motor: Motor6D, Base: CFrame }

export type Walker = {
	Model: Model,
	Joints: { [string]: Joint },
	Y: number, -- pivot height while walking (cast models stand with their pivot 3 studs up)
	Speed: number,
	Cancelled: boolean,
}

function CastWalk.new(model: Model, speed: number): Walker
	local joints: { [string]: Joint } = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("Motor6D") then
			joints[d.Name] = { Motor = d, Base = d.C0 }
		end
	end
	return {
		Model = model,
		Joints = joints,
		Y = model:GetPivot().Position.Y,
		Speed = speed,
		Cancelled = false,
	}
end

function CastWalk.Alive(w: Walker): boolean
	return not w.Cancelled and w.Model.Parent ~= nil
end

-- Sets a joint's C0 relative to the pose it had when the walker was made.
function CastWalk.SetJoint(w: Walker, name: string, rotation: CFrame)
	local j = w.Joints[name]
	if j then
		j.Motor.C0 = j.Base * rotation
	end
end

function CastWalk.Pose(w: Walker, swing: number, bob: number, armsForward: number?)
	CastWalk.SetJoint(w, "RootJoint", CFrame.new(0, bob, 0))
	CastWalk.SetJoint(w, "LeftHip", CFrame.Angles(swing, 0, 0))
	CastWalk.SetJoint(w, "RightHip", CFrame.Angles(-swing, 0, 0))
	CastWalk.SetJoint(w, "LeftShoulder", CFrame.Angles(armsForward or -swing * 0.65, 0, 0))
	CastWalk.SetJoint(w, "RightShoulder", CFrame.Angles(armsForward or swing * 0.65, 0, 0))
end

-- Walks through the points in turn (heights ignored). Yields; false if cancelled on the way.
function CastWalk.WalkTo(w: Walker, points: { Vector3 }, armsForward: number?): boolean
	local model = w.Model
	local phase = 0
	for _, target in ipairs(points) do
		while true do
			if not CastWalk.Alive(w) then
				return false
			end
			local dt = RunService.Heartbeat:Wait()
			local cur = model:GetPivot()
			local flat = Vector3.new(target.X - cur.X, 0, target.Z - cur.Z)
			local dist = flat.Magnitude
			local step = w.Speed * dt
			if dist <= step then
				local at = Vector3.new(target.X, w.Y, target.Z)
				model:PivotTo(if dist > 0.01 then CFrame.lookAt(at, at + flat.Unit) else CFrame.new(at) * cur.Rotation)
				break
			end
			local dir = flat.Unit
			local nextPos = Vector3.new(cur.X + dir.X * step, w.Y, cur.Z + dir.Z * step)
			model:PivotTo((CFrame.new(nextPos) * cur.Rotation):Lerp(CFrame.lookAt(nextPos, nextPos + dir), math.clamp(dt * 10, 0, 1)))
			phase += dt * w.Speed * 0.85
			CastWalk.Pose(w, math.sin(phase) * 0.65, math.abs(math.cos(phase)) * 0.08, armsForward)
		end
	end
	CastWalk.Pose(w, 0, 0, armsForward)
	return true
end

-- Turns the whole body to face a point over `seconds`. Yields.
function CastWalk.TurnTo(w: Walker, lookAt: Vector3, seconds: number?): boolean
	local model = w.Model
	local start = model:GetPivot()
	local goal = CFrame.lookAt(start.Position, Vector3.new(lookAt.X, start.Position.Y, lookAt.Z))
	local duration = seconds or 0.35
	local t = 0
	while t < duration do
		if not CastWalk.Alive(w) then
			return false
		end
		t += RunService.Heartbeat:Wait()
		model:PivotTo(start:Lerp(goal, math.clamp(t / duration, 0, 1)))
	end
	return true
end

return CastWalk
