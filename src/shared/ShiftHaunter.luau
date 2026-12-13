--!strict
-- The room apparition and the first-person bite sample the same authored skeleton.
local data: any = require(script.Parent.Config.ShiftHaunterRig)
-- The rig data is authored ~7.6 studs tall; `scale` sizes every position (bones, parts, clip roots,
-- landmarks) so it stands 9.5 studs in game. The skinned mesh follows via cloneSkin's span match.
local SCALE: number = if type(data.scale) == "number" then data.scale else 1
local Haunter = { Tag = "MoonMartShiftHaunter", Scale = SCALE }

local function vector(values: {number}): Vector3
	return Vector3.new(values[1], values[2], values[3])
end

-- Positions (not rotations) go through the runtime scale.
local function point(values: {number}): Vector3
	return vector(values) * SCALE
end

local boneIndices: {[string]: number} = {}
local pivots: {Vector3} = {}
local parents: {number} = {}
local offsets: {CFrame} = {}
for i, bone in ipairs(data.bones) do
	local parent = boneIndices[bone.parent] or 0
	boneIndices[bone.name] = i
	parents[i] = parent
	pivots[i] = point(bone.pos)
	offsets[i] = CFrame.new(pivots[i] - (pivots[parent] or Vector3.zero))
end

local rest: {CFrame} = {}
local sizes: {Vector3} = {}
local bindings: {number} = {}
for i, part in ipairs(data.parts) do
	local a, b = point(part.a), point(part.b)
	local axis = (b - a).Unit
	-- Project the rest X axis onto the cross-section plane, preserving face width/depth.
	local seed = if math.abs(axis.X) < 0.96 then Vector3.xAxis else Vector3.zAxis
	local right = (seed - axis * seed:Dot(axis)).Unit
	local bone = boneIndices[part.bone]
	rest[i] = CFrame.fromMatrix((a + b) / 2 - pivots[bone], right, axis)
	sizes[i] = Vector3.new(part.r[1] * 2 * SCALE, (b - a).Magnitude, part.r[2] * 2 * SCALE)
	bindings[i] = bone
end

-- Version 2 clips are delta-encoded: a frame lists only the bones whose angles (`rot`, degrees) or slides (`move`,
-- studs in the parent's frame, e.g. the unhinging jaw) changed since the previous frame; bones never listed stay at
-- rest. Version 1 frames list every bone's angles and have no slides.
local clips: {[string]: {any}} = {}
for name, frames in pairs(data.clips :: {[string]: {any}}) do
	local keys = {}
	local current: {[string]: {number}} = {}
	local currentMove: {[string]: {number}} = {}
	for _, frame in ipairs(frames) do
		for bone, values in pairs(frame.rot) do
			current[bone] = values
		end
		for bone, values in pairs(frame.move or {}) do
			currentMove[bone] = values
		end
		local rotations = {}
		local moves: {[number]: Vector3} = {}
		for i, bone in ipairs(data.bones) do
			local values = current[bone.name]
			if values then
				local rot = vector(values) * math.pi / 180
				rotations[i] = CFrame.Angles(rot.X, rot.Y, rot.Z)
			else
				rotations[i] = CFrame.identity
			end
			local slide = currentMove[bone.name]
			if slide and (slide[1] ~= 0 or slide[2] ~= 0 or slide[3] ~= 0) then
				moves[i] = point(slide)
			end
		end
		table.insert(keys, {time=frame.t, root=point(frame.root), rotations=rotations, moves=moves})
	end
	clips[name] = keys
end

-- Hair and loincloth chains are not keyed: each chain bone swings on a damped spring towards a mix of the
-- animated direction (rigid with its parent) and its rest direction in the world (hanging), so they trail
-- every jerk of the head and hips. Spring state lives on the rig.
type Spring = {stiffness: number, damping: number, hang: number, restDir: Vector3, length: number, back: boolean}
local springs: {[number]: Spring} = {}
for i, bone in ipairs(data.bones) do
	local hair = string.sub(bone.name, 1, 4) == "Hair"
	local cloth = string.sub(bone.name, 1, 5) == "Cloth"
	if hair or cloth then
		local child: number? = nil
		for j, other in ipairs(data.bones) do
			if other.parent == bone.name then child = j break end
		end
		local dir = if child then pivots[child] - pivots[i] else pivots[i] - pivots[parents[i]]
		if dir.Magnitude > 1e-4 then
			springs[i] = {
				stiffness = if hair then 55 else 80,
				damping = if hair then 7 else 10,
				hang = if hair then 0.8 else 0.55,
				restDir = dir.Unit,
				length = dir.Magnitude,
				-- which way a chain lies down when the floor stops it: back hair and side cloth fall behind it
				back = not (string.match(bone.name, "^HairF") or string.match(bone.name, "^ClothF")),
			}
		end
	end
end

export type Rig = {
	model: Model, parts: {BasePart}, transforms: {CFrame}, bones: {CFrame},
	skin: {{bone: Bone, index: number, parent: number, rest: CFrame}}?, skinPivot: CFrame?, lastAnchor: CFrame?,
	framedAnchor: CFrame?, -- anchor actually used by the last Pose (after landmark framing)
	springDirs: {[number]: Vector3}?, springVels: {[number]: Vector3}?, springClock: number?, springAnchor: Vector3?,
}

local function bodyFrame(pelvis: Vector3, head: Vector3, left: Vector3, right: Vector3): CFrame
	local x = (right - left).Unit
	local spine = head - pelvis
	local y = (spine - x * spine:Dot(x)).Unit
	return CFrame.fromMatrix(pelvis, x, y)
end

local function bindSkin(model: Model, pivot: CFrame): Rig
	local canonical = pivot * model:GetPivot():Inverse()
	local links = {}
	for _, bone in ipairs(model:GetDescendants()) do
		if bone:IsA("Bone") and boneIndices[bone.Name] then
			local parent = bone.Parent
			while parent and parent:IsA("Bone") and not boneIndices[parent.Name] do parent = parent.Parent end
			table.insert(links, {
				bone=bone, index=boneIndices[bone.Name],
				parent=if parent and parent:IsA("Bone") then boneIndices[parent.Name] else 0,
				rest=canonical * bone.WorldCFrame,
			})
		end
	end
	return {model=model, parts={}, transforms={}, bones={}, skin=links, skinPivot=pivot}
end

local function cloneSkin(template: Model, name: string): Rig?
	local model = template:Clone()
	local joints: {[string]: Bone} = {}
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("Bone") then joints[part.Name] = part end
		if part:IsA("BasePart") then
			part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
			part.Massless = true
		end
	end
	for bone in pairs(boneIndices) do
		if not joints[bone] then model:Destroy() return nil end
	end
	local root = joints.Pelvis:FindFirstAncestorWhichIsA("BasePart")
	if not root then model:Destroy() return nil end
	root.Anchored = true
	-- Import tools can rotate, translate or rescale the FBX. Match four rest landmarks
	-- before sampling the artist's rotations in the shared -Z-forward coordinate system.
	local referenceSpan = (pivots[boneIndices.ArmR] - pivots[boneIndices.ArmL]).Magnitude
	local span = (joints.ArmR.WorldPosition - joints.ArmL.WorldPosition).Magnitude
	if span < 0.0001 then model:Destroy() return nil end
	if math.abs(referenceSpan / span - 1) > 0.0001 then model:ScaleTo(model:GetScale() * referenceSpan / span) end
	local imported = bodyFrame(joints.Pelvis.WorldPosition, joints.Head.WorldPosition, joints.ArmL.WorldPosition, joints.ArmR.WorldPosition)
	local reference = bodyFrame(pivots[boneIndices.Pelvis], pivots[boneIndices.Head], pivots[boneIndices.ArmL], pivots[boneIndices.ArmR])
	local pivot = reference * imported:Inverse() * model:GetPivot()
	model:PivotTo(pivot)
	model.Name = name
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:SetAttribute("HaunterMeshPivot", pivot)
	for _, n in ipairs({"AnimSaves", "InitialPoses"}) do
		local editorData = model:FindFirstChild(n)
		if editorData then editorData:Destroy() end
	end
	return bindSkin(model, pivot)
end

function Haunter.Create(name: string, templateOverride: Model?): Rig
	local template = templateOverride or script.Parent:FindFirstChild("ShiftHaunterMesh")
	if template and template:IsA("Model") then
		local rig = cloneSkin(template, name)
		if rig then return rig end
	end
	local model = Instance.new("Model")
	model.Name = name
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	local parts: {BasePart} = {}
	for i, def in ipairs(data.parts) do
		local part = Instance.new("Part")
		part.Name = def.name
		part.Shape = Enum.PartType.Ball
		part.Size = sizes[i]
		part.Color = Color3.fromRGB(def.color[1], def.color[2], def.color[3])
		part.Material = Enum.Material.SmoothPlastic
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.Parent = model
		parts[i] = part
	end
	return {model=model, parts=parts, transforms={}, bones={}}
end

function Haunter.Bind(model: Model): Rig?
	local pivot = model:GetAttribute("HaunterMeshPivot")
	if typeof(pivot) == "CFrame" then return bindSkin(model, pivot) end
	local parts: {BasePart} = {}
	for i, def in ipairs(data.parts) do
		local part = model:FindFirstChild(def.name)
		if not part or not part:IsA("BasePart") then return nil end
		parts[i] = part
	end
	return {model=model, parts=parts, transforms={}, bones={}}
end

-- Length in seconds of a clip (nil if the rig data has no such clip).
function Haunter.ClipLength(clip: string): number?
	local keys = clips[clip]
	return if keys then keys[#keys].time else nil
end

-- Keep a chain bone's tip above the floor: tilt it towards level (lying back, or forward for front chains).
local function aboveFloor(dir: Vector3, base: Vector3, s: Spring, anchor: CFrame, floorY: number): Vector3
	local lowest = floorY + 0.12
	if base.Y + dir.Y * s.length >= lowest then return dir end
	local y = math.clamp((lowest - base.Y) / s.length, -1, 0)
	local flat = Vector3.new(dir.X, 0, dir.Z)
	if flat.Magnitude < 0.05 then
		flat = if s.back then -anchor.LookVector else anchor.LookVector
		flat = Vector3.new(flat.X, 0, flat.Z)
	end
	return flat.Unit * math.sqrt(1 - y * y) + Vector3.yAxis * y
end

-- Spring steps for chain bone i: `animated` is its keyed model-space CFrame; returns the swung one.
local function swing(rig: Rig, i: number, animated: CFrame, anchor: CFrame, dt: number, reset: boolean, floorY: number?, wind: Vector3): CFrame
	local s = springs[i]
	local dirs = rig.springDirs :: {[number]: Vector3}
	local vels = rig.springVels :: {[number]: Vector3}
	local world = anchor * animated
	local animDir = world:VectorToWorldSpace(s.restDir)
	local hangDir = anchor:VectorToWorldSpace(s.restDir)
	-- moving through the air (walk, run) streams the chains out behind it
	local target = animDir:Lerp(hangDir, s.hang) + wind * (if s.hang > 0.7 then 1 else 0.6)
	if target.Magnitude < 1e-4 then target = animDir end
	target = target.Unit
	if floorY then target = aboveFloor(target, world.Position, s, anchor, floorY) end
	local dir = dirs[i]
	if reset or not dir then
		dirs[i], vels[i] = target, Vector3.zero
		dir = target
	else
		-- semi-implicit Euler in <= 1/60 s substeps (apparitions pose at 24 Hz, cutscenes every frame)
		local vel = vels[i]
		local steps = math.max(1, math.ceil(dt * 60))
		local h = dt / steps
		for _ = 1, steps do
			vel += ((target - dir) * s.stiffness - vel * s.damping) * h
			local nextDir = dir + vel * h
			dir = if nextDir.Magnitude < 1e-4 then target else nextDir.Unit
		end
		if floorY then
			local held = aboveFloor(dir, world.Position, s, anchor, floorY)
			if held ~= dir and vel.Y < 0 then vel = Vector3.new(vel.X, 0, vel.Z) end
			dir = held
		end
		vels[i], dirs[i] = vel, dir
	end
	local axis = animDir:Cross(dir)
	local sine = axis.Magnitude
	if sine < 1e-5 then return animated end
	local angle = math.atan2(sine, animDir:Dot(dir))
	local turn = CFrame.fromAxisAngle(anchor:VectorToObjectSpace(axis / sine), angle)
	return CFrame.new(animated.Position) * turn * animated.Rotation
end

-- IdleStanding loops forever as two breaths then one IdleTwitch (neck cracks, jaw clacks); the twitch starts and
-- ends on the idle's first pose, so callers keep asking for "IdleStanding" with an ever-growing time.
local IDLE_LOOPS = 2
local function idleCycle(seconds: number): (string, number)
	local idle, twitch = Haunter.ClipLength("IdleStanding"), Haunter.ClipLength("IdleTwitch")
	if not idle or not twitch then return "IdleStanding", seconds end
	local t = seconds % (idle * IDLE_LOOPS + twitch)
	if t >= idle * IDLE_LOOPS then return "IdleTwitch", t - idle * IDLE_LOOPS end
	return "IdleStanding", t % idle
end

-- The two keys around `seconds` in a clip and how far between them
local function sampleKeys(clip: string, seconds: number)
	if clip == "IdleStanding" then clip, seconds = idleCycle(seconds) end
	local keys = clips[clip]
	local t = math.clamp(seconds, 0, keys[#keys].time)
	local j = 2
	while j < #keys and keys[j].time < t do j += 1 end
	local a, b = keys[j - 1], keys[j]
	return a, b, (t - a.time) / (b.time - a.time)
end

export type PoseBlend = { clip: string, seconds: number, weight: number }
-- boneRot (optional): extra rotation by bone name, applied in front of the bone's own keyed rotation (docs/25 neck snap)

-- frameFace: true centres the "Face" landmark on the anchor; a landmark name (e.g. "Skull") centres that one instead.
-- blend (optional): another clip's pose mixed in by `weight` (0 = none, 1 = all of it), to ease from one clip into the
-- next instead of popping.
function Haunter.Pose(rig: Rig, clip: string, seconds: number, anchor: CFrame, frameFace: (boolean | string)?, headYaw: number?, blend: PoseBlend?, boneRot: {[string]: CFrame}?)
	local a, b, mix = sampleKeys(clip, seconds)
	local rootAt = a.root:Lerp(b.root, mix)
	local ba: any, bb: any, bmix, bw = nil, nil, 0, 0
	if blend and blend.weight > 0 and clips[blend.clip] then
		ba, bb, bmix = sampleKeys(blend.clip, blend.seconds)
		bw = math.clamp(blend.weight, 0, 1)
		rootAt = rootAt:Lerp(ba.root:Lerp(bb.root, bmix), bw)
	end
	local origin = CFrame.new(rootAt)
	local now = os.clock()
	local dt = if rig.springClock then now - rig.springClock else math.huge
	local reset = dt > 0.25
	dt = math.min(dt, 0.1)
	rig.springClock = now
	rig.springDirs = rig.springDirs or {}
	rig.springVels = rig.springVels or {}
	-- In the world (not face-framed) the anchor stands on the floor, so chains drape on it instead of sinking.
	local floorY = if frameFace then nil else anchor.Position.Y
	local wind = Vector3.zero
	if not reset and rig.springAnchor and dt > 1e-3 then
		local velocity = (anchor.Position - rig.springAnchor) / dt
		wind = Vector3.new(-velocity.X, 0, -velocity.Z) * 0.045
		if wind.Magnitude > 0.9 then wind = wind.Unit * 0.9 end
	end
	rig.springAnchor = anchor.Position
	for i, parent in ipairs(parents) do
		local joint = a.rotations[i]:Lerp(b.rotations[i], mix)
		if ba and bb then
			joint = joint:Lerp(ba.rotations[i]:Lerp(bb.rotations[i], bmix), bw)
		end
		if i == boneIndices.Head and headYaw then
			joint = CFrame.Angles(0, headYaw, 0) * joint
		end
		if boneRot then
			local extra = boneRot[data.bones[i].name]
			if extra then
				joint = extra * joint
			end
		end
		local slideA, slideB = a.moves[i], b.moves[i]
		local blendA, blendB = if ba then ba.moves[i] else nil, if bb then bb.moves[i] else nil
		if slideA or slideB or blendA or blendB then
			local slide = (slideA or Vector3.zero):Lerp(slideB or Vector3.zero, mix)
			if ba then
				slide = slide:Lerp((blendA or Vector3.zero):Lerp(blendB or Vector3.zero, bmix), bw)
			end
			joint = CFrame.new(slide) * joint
		end
		local bone = (rig.bones[parent] or origin) * offsets[i] * joint
		if springs[i] then
			bone = swing(rig, i, bone, anchor, dt, reset, floorY, wind)
		end
		rig.bones[i] = bone
	end
	if frameFace then
		local face = data.landmarks[if type(frameFace) == "string" then frameFace else "Face"] or data.landmarks.Face
		local head = boneIndices[face.bone]
		local focus = rig.bones[head]:PointToWorldSpace(point(face.pos) - pivots[head])
		anchor *= CFrame.new(-focus)
	end
	rig.framedAnchor = anchor
	if rig.skin and rig.skinPivot then
		if rig.lastAnchor ~= anchor then
			rig.model:PivotTo(anchor * rig.skinPivot)
			rig.lastAnchor = anchor
		end
		for _, link in ipairs(rig.skin) do
			local childDelta = rig.bones[link.index] * CFrame.new(-pivots[link.index])
			local parent = link.parent
			local parentDelta = if parent > 0 then rig.bones[parent] * CFrame.new(-pivots[parent]) else CFrame.identity
			link.bone.Transform = link.rest:Inverse() * parentDelta:Inverse() * childDelta * link.rest
		end
		return
	end
	for i, bone in ipairs(bindings) do
		rig.transforms[i] = anchor * rig.bones[bone] * rest[i]
	end
	if rig.model:IsDescendantOf(workspace) then
		workspace:BulkMoveTo(rig.parts, rig.transforms, Enum.BulkMoveMode.FireCFrameChanged)
	else
		for i, part in ipairs(rig.parts) do part.CFrame = rig.transforms[i] end
	end
end

-- World position of a bone's pivot (e.g. "HandL" = left wrist) as of the last Pose call.
function Haunter.BonePosition(rig: Rig, bone: string): Vector3?
	local i = boneIndices[bone]
	if not i or not rig.bones[i] or not rig.framedAnchor then return nil end
	return (rig.framedAnchor * rig.bones[i]).Position
end

-- World position of a landmark ("Face", "Mouth", "Skull", "Throat") as of the last Pose call.
function Haunter.LandmarkPosition(rig: Rig, name: string): Vector3?
	local mark = data.landmarks[name]
	local i = mark and boneIndices[mark.bone]
	if not i or not rig.bones[i] or not rig.framedAnchor then return nil end
	return (rig.framedAnchor * rig.bones[i]):PointToWorldSpace(point(mark.pos) - pivots[i])
end

return Haunter
