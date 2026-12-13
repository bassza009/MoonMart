--!strict
--[[
	Moon Mart — the body bag's shape (docs/14 §5): a chain of segments that bends along its length, built from parts
	(no uploads). The server's BodyBagGhost uses it for the bag on the floor (writhing) and over a carrier's shoulder;
	the client's EquipmentViewController uses a smaller copy for the carrier's own first-person view.

	Shape: feet at -X, head at +X, zip on top (+Y). A pose is one bend angle per joint, in degrees, feet → head:
	positive bends both sides up (a valley), negative arches the middle up. Poses are laid out from the middle joint,
	which is the model's root (its pivot).
]]

local BodyBagRig = {}

BodyBagRig.SEGMENTS = 6
BodyBagRig.SEG_LENGTH = 1.1
BodyBagRig.HALF_HEIGHT = 0.46
BodyBagRig.CAP_HALF = 0.85 -- the rounded ends reach this far past the end segments

local N = BodyBagRig.SEGMENTS
local MID = N // 2 -- the middle joint: between segment MID and MID + 1

-- The user's writhe sketch (2026-11-28), in order: flat → a wave runs through it → it arches → the wave again →
-- flat → the head end curls up → both ends up; then round again.
BodyBagRig.Writhe = {
	{ 0, 0, 0, 0, 0 },
	{ -20, -14, 24, 14, 2 },
	{ -10, -20, -26, -20, -10 },
	{ -20, -14, 24, 14, 2 },
	{ 0, 0, 0, 0, 0 },
	{ 0, 4, 12, 22, 26 },
	{ 12, 22, 26, 22, 12 },
}
BodyBagRig.Flat = { 0, 0, 0, 0, 0 }
-- Over a shoulder: both halves hang down
BodyBagRig.Carry = { -10, -34, -52, -34, -10 }

export type Record = { Part: BasePart, Anchor: number, Offset: CFrame }
export type Rig = { Model: Model, Root: BasePart, Records: { Record }, Scale: number }

-- Anchor codes: 1..N segments, 100 + j joints, 201 the feet end, 202 the head end
local FEET_END = 201
local HEAD_END = 202

local BAG_COLOR = Color3.fromRGB(24, 25, 28)
local STRAP_COLOR = Color3.fromRGB(40, 41, 44)
local METAL = Color3.fromRGB(118, 120, 124)
local TAG_COLOR = Color3.fromRGB(226, 220, 200)

local function makePart(model: Model, name: string, size: Vector3, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	p.Reflectance = if material == Enum.Material.SmoothPlastic and color == BAG_COLOR then 0.05 else 0
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.Massless = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = model
	return p
end

local function sphereMesh(p: Part)
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = p
end

function BodyBagRig.Build(scale: number, name: string?): Rig
	local s = scale
	local L = BodyBagRig.SEG_LENGTH
	local model = Instance.new("Model")
	model.Name = name or "BodyBag"
	local records: { Record } = {}
	local function add(p: BasePart, anchor: number, offset: CFrame)
		table.insert(records, { Part = p, Anchor = anchor, Offset = offset })
	end
	local function at(x: number, y: number, z: number): CFrame
		return CFrame.new(x * s, y * s, z * s)
	end

	local root = makePart(model, "Root", Vector3.new(0.3, 0.3, 0.3) * s, BAG_COLOR, Enum.Material.SmoothPlastic)
	root.Transparency = 1
	add(root, 100 + MID, CFrame.identity)

	for i = 1, N do
		-- a rounded slab: a block with a cylinder along each long edge
		add(makePart(model, "Seg", Vector3.new(L + 0.06, 0.92, 1.3) * s, BAG_COLOR, Enum.Material.SmoothPlastic), i, CFrame.identity)
		for _, z in ipairs({ -0.65, 0.65 }) do
			local side = makePart(model, "SegSide", Vector3.new(L + 0.06, 0.92, 0.92) * s, BAG_COLOR, Enum.Material.SmoothPlastic)
			side.Shape = Enum.PartType.Cylinder
			add(side, i, at(0, 0, z))
		end
		add(makePart(model, "Zipper", Vector3.new(L + 0.04, 0.05, 0.07) * s, METAL, Enum.Material.Metal), i, at(0, 0.475, 0))
	end
	-- the bends: a rounded filler at every joint covers the gap on the outside of the curve
	for j = 1, N - 1 do
		local filler = makePart(model, "Joint", Vector3.new(1.0, 0.92, 2.22) * s, BAG_COLOR, Enum.Material.SmoothPlastic)
		sphereMesh(filler)
		add(filler, 100 + j, CFrame.identity)
	end
	-- rounded ends
	for _, e in ipairs({ FEET_END, HEAD_END }) do
		local cap = makePart(model, "EndCap", Vector3.new(1.7, 0.92, 2.22) * s, BAG_COLOR, Enum.Material.SmoothPlastic)
		sphereMesh(cap)
		add(cap, e, CFrame.identity)
	end
	-- the body inside: chest, head and feet push up through the plastic
	local chest = makePart(model, "ChestBulge", Vector3.new(2.3, 0.56, 1.5) * s, BAG_COLOR, Enum.Material.SmoothPlastic)
	sphereMesh(chest)
	add(chest, 100 + (N - 2), at(0, 0.3, 0))
	local head = makePart(model, "HeadBulge", Vector3.new(1.1, 1.1, 1.1) * s, BAG_COLOR, Enum.Material.SmoothPlastic)
	head.Shape = Enum.PartType.Ball
	add(head, HEAD_END, at(-0.05, 0.16, 0))
	for _, z in ipairs({ -0.32, 0.32 }) do
		local foot = makePart(model, "FootBulge", Vector3.new(0.62, 0.62, 0.62) * s, BAG_COLOR, Enum.Material.SmoothPlastic)
		foot.Shape = Enum.PartType.Ball
		add(foot, FEET_END, at(0.0, 0.32, z))
	end
	-- the zip's pull, the carry straps and a toe tag on a string
	add(makePart(model, "ZipPull", Vector3.new(0.3, 0.05, 0.14) * s, METAL, Enum.Material.Metal), N, at(0.2, 0.5, 0.06))
	for _, i in ipairs({ 2, N - 1 }) do
		for _, z in ipairs({ -1.12, 1.12 }) do
			add(makePart(model, "Strap", Vector3.new(0.55, 0.14, 0.07) * s, STRAP_COLOR, Enum.Material.Fabric), i, at(0, 0.02, z))
		end
	end
	add(makePart(model, "TagString", Vector3.new(0.5, 0.03, 0.03) * s, Color3.fromRGB(205, 200, 186), Enum.Material.Fabric),
		FEET_END, at(-0.75, 0.12, 0.25))
	add(makePart(model, "ToeTag", Vector3.new(0.4, 0.025, 0.24) * s, TAG_COLOR, Enum.Material.SmoothPlastic),
		FEET_END, at(-1.1, 0.05, 0.3) * CFrame.Angles(0, math.rad(18), 0))

	model.PrimaryPart = root
	return { Model = model, Root = root, Records = records, Scale = s }
end

-- Frames of every anchor relative to the middle joint, for a pose
function BodyBagRig.Frames(angles: { number }, scale: number): { [number]: CFrame }
	local L = BodyBagRig.SEG_LENGTH * scale
	local f: { [number]: CFrame } = {}
	local function rad(j: number): number
		return math.rad(angles[j] or 0)
	end
	f[100 + MID] = CFrame.identity
	-- toward the head
	local cur = CFrame.Angles(0, 0, rad(MID) / 2)
	for i = MID + 1, N do
		f[i] = cur * CFrame.new(L / 2, 0, 0)
		local j = cur * CFrame.new(L, 0, 0)
		if i < N then
			f[100 + i] = j * CFrame.Angles(0, 0, rad(i) / 2)
			cur = j * CFrame.Angles(0, 0, rad(i))
		else
			f[HEAD_END] = j
		end
	end
	-- toward the feet
	cur = CFrame.Angles(0, 0, -rad(MID) / 2)
	for i = MID, 1, -1 do
		f[i] = cur * CFrame.new(-L / 2, 0, 0)
		local j = cur * CFrame.new(-L, 0, 0)
		if i > 1 then
			f[100 + i - 1] = j * CFrame.Angles(0, 0, -rad(i - 1) / 2)
			cur = j * CFrame.Angles(0, 0, -rad(i - 1))
		else
			f[FEET_END] = j
		end
	end
	return f
end

-- How far below the middle joint the lowest point of a pose is (positive number), lying with +Y up
function BodyBagRig.Depth(angles: { number }, scale: number): number
	local f = BodyBagRig.Frames(angles, scale)
	local h = BodyBagRig.HALF_HEIGHT * scale
	local lowest = 0
	for anchor, cf in pairs(f) do
		local reach = if anchor == FEET_END or anchor == HEAD_END then BodyBagRig.CAP_HALF * scale
			elseif anchor < 100 then BodyBagRig.SEG_LENGTH * scale / 2
			else 0
		local bottom = cf.Y - h * math.abs(cf.YVector.Y) - reach * math.abs(cf.XVector.Y)
		lowest = math.min(lowest, bottom)
	end
	return -lowest
end

-- Puts every part where the pose says, with the middle joint at `base`
function BodyBagRig.Pose(rig: Rig, base: CFrame, angles: { number })
	local f = BodyBagRig.Frames(angles, rig.Scale)
	for _, r in ipairs(rig.Records) do
		local frame = f[r.Anchor]
		if frame then
			r.Part.CFrame = base * frame * r.Offset
		end
	end
end

-- The writhe sequence at time t (seconds): `keySeconds` per keyframe, eased, looping; `amp` scales the bend
function BodyBagRig.Sample(keys: { { number } }, t: number, keySeconds: number, amp: number): { number }
	local n = #keys
	local x = t / keySeconds
	local i = math.floor(x)
	local a = x - i
	a = a * a * (3 - 2 * a)
	local k0 = keys[(i % n) + 1]
	local k1 = keys[((i + 1) % n) + 1]
	local out = table.create(#k0)
	for j = 1, #k0 do
		out[j] = (k0[j] + (k1[j] - k0[j]) * a) * amp
	end
	return out
end

return BodyBagRig
