--!strict
--[[
	Moon Mart — the anomaly aura (2026-11-27 VFX interview with the user; settings in Constants.AnomalyAura)
	  * Low dark smoke creeps ~3 studs out across the floor around every DynamicAnomaly_* model
	    (StoreDutyService:SpawnAnomaly). It glows red close to the anomaly and turns black further out.
	  * It breathes: every BreathSeconds the smoke pushes out with the red swelling, then is drawn back in from the
	    rim. In the last PanicSeconds before the anomaly expires (attribute AnomalyExpiresAt, server time) the
	    breath speeds up to PanicBreathSeconds and the red grows.
	  * Hidden anomalies (IsHiddenInNakedEye): to the naked eye only a faint grey wisp, no red; the full smoke
	    through the glasses. On anomalies it replaces the purple glasses Highlight
	    (AtmosphereAudioController:SetGlassesVision).
	  * The end (attribute AnomalyEnd, set by the server just before it removes the model): "Bagged" = the smoke is
	    sucked in within ~0.5 s; "Expired" (the RULE_02 strike) = one bright red flare blasts outward and the smoke
	    thins away; anything else = it just stops and fades.
	Smoke is our puff sheet (Constants.AnomalyAura.SmokeTexture, model/props/fx/make_smoke_puff.py); the implode and shock
	textures are Roblox built-ins. Particles live on client-only invisible parts in Workspace.MoonMartAnomalyAuraFx.
	A flattened Sphere emitter (Surface, Outward/Inward) spreads particles flat along the floor. Started from
	CutsceneController:Start.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Constants = require(ReplicatedStorage.Shared.Constants)

local AnomalyAura = {}

local CFG = Constants.AnomalyAura
local HAZARDS = "DynamicStoreHazards"
local PREFIX = "DynamicAnomaly_"
local FX_FOLDER = "MoonMartAnomalyAuraFx"

local RED = Color3.fromRGB(255, 34, 30)
local DEEP_RED = Color3.fromRGB(120, 10, 12)
local SOOT = Color3.fromRGB(10, 7, 9)

type Aura = {
	Parts: { BasePart },
	Out: ParticleEmitter, -- dark smoke pushed out along the floor
	In: ParticleEmitter, -- dark smoke drawn back in from the rim
	Glow: ParticleEmitter, -- red glowing smoke close to the anomaly
	Hint: ParticleEmitter, -- faint grey wisp: hidden anomaly, no glasses
	Centre: Vector3, -- on the floor, under the anomaly
	ExpiresAt: number?,
	Phase: number, -- breath, 0..1 (0..0.5 out, 0.5..1 in)
	Mode: string, -- "Full" / "Hint" / "Off"
}

local atmosphere: any = nil
local auras: { [Model]: Aura } = {}
local building: { [Model]: boolean } = {}
local started = false
local lastStep = os.clock()

local function isAnomalyModel(inst: Instance): boolean
	return inst:IsA("Model") and string.sub(inst.Name, 1, #PREFIX) == PREFIX
end
AnomalyAura.IsAnomalyModel = isAnomalyModel

-- True when the aura replaces the glasses Highlight on anomalies.
function AnomalyAura.Enabled(): boolean
	return CFG.Enabled ~= false
end

local function seq(points: { { number } }): NumberSequence
	local kps = {}
	for _, p in ipairs(points) do
		table.insert(kps, NumberSequenceKeypoint.new(p[1], p[2]))
	end
	return NumberSequence.new(kps)
end

local function colours(points: { { any } }): ColorSequence
	local kps = {}
	for _, p in ipairs(points) do
		table.insert(kps, ColorSequenceKeypoint.new(p[1], p[2]))
	end
	return ColorSequence.new(kps)
end

local function fxFolder(): Instance
	local f = workspace:FindFirstChild(FX_FOLDER)
	if not f then
		f = Instance.new("Folder")
		f.Name = FX_FOLDER
		f.Parent = workspace
	end
	return f :: Instance
end

-- An invisible client-only part; its size is the emitter's shape.
local function holder(name: string, at: Vector3, size: Vector3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = size
	p.CFrame = CFrame.new(at)
	p.Parent = fxFolder()
	return p
end

-- Smoke that fans out (or in) flat along the floor from a flattened sphere.
local function floorEmitter(parent: BasePart, inOut: Enum.ParticleEmitterShapeInOut): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = CFG.SmokeTexture
	e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2 -- 4 puffs; Random = they churn as they drift
	e.FlipbookMode = Enum.ParticleFlipbookMode.Random
	e.Shape = Enum.ParticleEmitterShape.Sphere
	e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
	e.ShapeInOut = inOut
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-25, 25)
	e.Rate = 0
	e.Parent = parent
	return e
end

local function build(model: Model)
	if auras[model] or building[model] then
		return
	end
	building[model] = true
	local anchor = model:WaitForChild("Anchor", 5)
	building[model] = nil
	if not (anchor and anchor:IsA("BasePart")) or not model.Parent or auras[model] then
		return
	end

	local R = CFG.Radius
	local floorY = anchor.Position.Y - anchor.Size.Y * 0.5
	local centre = Vector3.new(anchor.Position.X, floorY, anchor.Position.Z)
	local parts: { BasePart } = {}

	-- breathing out: dark smoke from close in, drifting out to ~R, red-black at first then soot
	local outPart = holder("Out", centre + Vector3.new(0, 0.5, 0), Vector3.new(1.4, 0.1, 1.4))
	local out = floorEmitter(outPart, Enum.ParticleEmitterShapeInOut.Outward)
	out.Speed = NumberRange.new(1.5, 2.1)
	out.Drag = 0.9
	out.Lifetime = NumberRange.new(2.0, 2.7)
	out.Acceleration = Vector3.new(0, 0.06, 0)
	out.Size = seq({ { 0, 0.9 }, { 0.5, 1.9 }, { 1, 2.4 } })
	out.Transparency = seq({ { 0, 1 }, { 0.1, 0.08 }, { 0.6, 0.3 }, { 1, 1 } })
	out.Color = colours({ { 0, DEEP_RED }, { 0.3, Color3.fromRGB(30, 6, 8) }, { 1, SOOT } })
	out.LightInfluence = 0 -- stays soot-dark under the bright store lights
	table.insert(parts, outPart)

	-- breathing in: soot drawn back from the rim, warming to deep red as it reaches the anomaly
	local inPart = holder("In", centre + Vector3.new(0, 0.5, 0), Vector3.new(R * 2, 0.1, R * 2))
	local inn = floorEmitter(inPart, Enum.ParticleEmitterShapeInOut.Inward)
	inn.Speed = NumberRange.new(2.0, 2.6)
	inn.Lifetime = NumberRange.new(0.9, 1.1)
	inn.Size = seq({ { 0, 2.0 }, { 1, 0.8 } })
	inn.Transparency = seq({ { 0, 1 }, { 0.25, 0.2 }, { 0.8, 0.15 }, { 1, 1 } })
	inn.Color = colours({ { 0, SOOT }, { 0.6, Color3.fromRGB(28, 6, 8) }, { 1, DEEP_RED } })
	inn.LightInfluence = 0
	table.insert(parts, inPart)

	-- the red glow soaking the smoke near the anomaly
	local glowPart = holder("Glow", centre + Vector3.new(0, 0.45, 0), Vector3.new(1.8, 0.1, 1.8))
	local glow = floorEmitter(glowPart, Enum.ParticleEmitterShapeInOut.Outward)
	glow.Speed = NumberRange.new(0.4, 0.8)
	glow.Drag = 0.6
	glow.Lifetime = NumberRange.new(1.0, 1.5)
	glow.Size = seq({ { 0, 0.9 }, { 1, 1.7 } })
	glow.Transparency = seq({ { 0, 1 }, { 0.2, 0.15 }, { 0.7, 0.4 }, { 1, 1 } })
	glow.Color = colours({ { 0, RED }, { 1, DEEP_RED } })
	glow.LightEmission = 0.15 -- mostly tinted smoke: an additive glow washes out to white on the bright floor
	glow.LightInfluence = 0
	table.insert(parts, glowPart)

	-- the naked-eye hint on hidden anomalies: a thin grey wisp curling up, no red
	local hintPart = holder("Hint", centre + Vector3.new(0, 0.3, 0), Vector3.new(0.6, 0.1, 0.6))
	local hint = Instance.new("ParticleEmitter")
	hint.Texture = CFG.SmokeTexture
	hint.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2
	hint.FlipbookMode = Enum.ParticleFlipbookMode.Random
	hint.EmissionDirection = Enum.NormalId.Top
	hint.Speed = NumberRange.new(0.35, 0.6)
	hint.SpreadAngle = Vector2.new(20, 20)
	hint.Lifetime = NumberRange.new(2.2, 3.0)
	hint.Size = seq({ { 0, 0.5 }, { 1, 1.5 } })
	hint.Transparency = seq({ { 0, 1 }, { 0.2, 0.42 }, { 0.7, 0.62 }, { 1, 1 } })
	hint.Color = ColorSequence.new(Color3.fromRGB(60, 60, 66)) -- dark enough to show on the white floor
	hint.LightInfluence = 0
	hint.Rotation = NumberRange.new(0, 360)
	hint.RotSpeed = NumberRange.new(-15, 15)
	hint.Rate = 0
	hint.Parent = hintPart
	table.insert(parts, hintPart)

	local expires = model:GetAttribute("AnomalyExpiresAt")
	auras[model] = {
		Parts = parts,
		Out = out,
		In = inn,
		Glow = glow,
		Hint = hint,
		Centre = centre,
		ExpiresAt = if typeof(expires) == "number" then expires else nil,
		Phase = math.random(),
		Mode = "Off",
	}
end

local function stopAll(a: Aura)
	a.Out.Rate, a.In.Rate, a.Glow.Rate, a.Hint.Rate = 0, 0, 0, 0
end

-- A one-shot burst on its own short-lived part.
local function burst(at: Vector3, size: Vector3, setup: (ParticleEmitter) -> (), count: number, lifeSeconds: number)
	local p = holder("Burst", at, size)
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	setup(e)
	e.Parent = p
	e:Emit(count)
	task.delay(lifeSeconds, function()
		p:Destroy()
	end)
end

local function finish(model: Model, a: Aura)
	stopAll(a)
	local reason = model:GetAttribute("AnomalyEnd")
	if reason == nil and a.ExpiresAt and a.ExpiresAt - workspace:GetServerTimeNow() < 1.5 then
		reason = "Expired"
	end
	local shown = a.Mode == "Full"
	local R = CFG.Radius
	if shown and reason == "Bagged" then
		-- sucked in: the floating smoke snaps away and a quick rush of soot pours into the middle
		a.Out:Clear()
		a.Glow:Clear()
		a.In:Clear()
		burst(a.Centre + Vector3.new(0, 0.45, 0), Vector3.new(R * 1.8, 0.1, R * 1.8), function(e)
			e.Texture = CFG.SmokeTexture
			e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2
			e.FlipbookMode = Enum.ParticleFlipbookMode.Random
			e.Shape = Enum.ParticleEmitterShape.Sphere
			e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
			e.ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward
			e.Speed = NumberRange.new(5.5, 7)
			e.Lifetime = NumberRange.new(0.4, 0.5)
			e.Size = seq({ { 0, 1.8 }, { 1, 0.3 } })
			e.Transparency = seq({ { 0, 0.7 }, { 0.3, 0.45 }, { 1, 1 } })
			e.Color = colours({ { 0, SOOT }, { 1, DEEP_RED } })
			e.LightInfluence = 0.25
			e.Rotation = NumberRange.new(0, 360)
		end, 40, 1.2)
		burst(a.Centre + Vector3.new(0, 0.6, 0), Vector3.new(0.2, 0.2, 0.2), function(e)
			e.Texture = CFG.ImplodeTexture
			e.Speed = NumberRange.new(0)
			e.Lifetime = NumberRange.new(0.45)
			e.Size = seq({ { 0, 3.2 }, { 1, 0.2 } })
			e.Transparency = seq({ { 0, 0.4 }, { 1, 1 } })
			e.Color = ColorSequence.new(RED)
			e.LightEmission = 0.8
			e.LightInfluence = 0
		end, 1, 1.0)
	elseif shown and reason == "Expired" then
		-- the strike: a bright red flare and a flat shock ring blast outward, the smoke thins away
		burst(a.Centre + Vector3.new(0, 0.4, 0), Vector3.new(0.8, 0.1, 0.8), function(e)
			e.Texture = CFG.SmokeTexture
			e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2
			e.FlipbookMode = Enum.ParticleFlipbookMode.Random
			e.Shape = Enum.ParticleEmitterShape.Sphere
			e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
			e.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
			e.Speed = NumberRange.new(8, 11)
			e.Drag = 3
			e.Lifetime = NumberRange.new(0.5, 0.7)
			e.Size = seq({ { 0, 1.2 }, { 1, 2.6 } })
			e.Transparency = seq({ { 0, 0.15 }, { 0.5, 0.5 }, { 1, 1 } })
			e.Color = colours({ { 0, Color3.fromRGB(255, 90, 80) }, { 0.4, RED }, { 1, DEEP_RED } })
			e.LightEmission = 1
			e.LightInfluence = 0
			e.Rotation = NumberRange.new(0, 360)
		end, 45, 1.2)
		burst(a.Centre + Vector3.new(0, 0.12, 0), Vector3.new(0.2, 0.2, 0.2), function(e)
			e.Texture = CFG.ShockTexture
			e.EmissionDirection = Enum.NormalId.Top
			e.Orientation = Enum.ParticleOrientation.VelocityPerpendicular -- lies flat on the floor
			e.Speed = NumberRange.new(0.01)
			e.Lifetime = NumberRange.new(0.6)
			e.Size = seq({ { 0, 1 }, { 1, R * 3 } })
			e.Transparency = seq({ { 0, 0.1 }, { 1, 1 } })
			e.Color = ColorSequence.new(RED)
			e.LightEmission = 1
			e.LightInfluence = 0
		end, 1, 1.0)
		burst(a.Centre + Vector3.new(0, 0.4, 0), Vector3.new(1.2, 0.1, 1.2), function(e)
			e.Texture = CFG.SmokeTexture
			e.FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2
			e.FlipbookMode = Enum.ParticleFlipbookMode.Random
			e.Shape = Enum.ParticleEmitterShape.Sphere
			e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
			e.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
			e.Speed = NumberRange.new(4, 6)
			e.Drag = 2
			e.Lifetime = NumberRange.new(1.2, 1.6)
			e.Size = seq({ { 0, 1.5 }, { 1, 3 } })
			e.Transparency = seq({ { 0, 0.5 }, { 1, 1 } })
			e.Color = colours({ { 0, DEEP_RED }, { 0.3, SOOT }, { 1, SOOT } })
			e.LightInfluence = 0.25
			e.Rotation = NumberRange.new(0, 360)
		end, 30, 2.0)
	end
	-- let whatever smoke is still in the air fade before the parts go
	task.delay(3.2, function()
		for _, p in ipairs(a.Parts) do
			p:Destroy()
		end
	end)
end

local function drop(model: Model)
	local a = auras[model]
	auras[model] = nil
	if a then
		finish(model, a)
	end
end

local function consider(inst: Instance)
	if isAnomalyModel(inst) then
		task.spawn(build, inst :: Model)
	end
end

local function watchFolder(folder: Instance)
	for _, child in ipairs(folder:GetChildren()) do
		consider(child)
	end
	folder.ChildAdded:Connect(consider)
	folder.ChildRemoved:Connect(function(child: Instance)
		if child:IsA("Model") and auras[child] then
			drop(child)
		end
	end)
end

local function glassesOn(): boolean
	return atmosphere ~= nil and atmosphere.IsGlassesActive ~= nil and atmosphere:IsGlassesActive() == true
end

local function step()
	local now = os.clock()
	local dt = math.min(0.1, now - lastStep)
	lastStep = now
	if next(auras) == nil then
		return
	end
	local glasses = glassesOn()
	local serverNow = workspace:GetServerTimeNow()
	for model, a in pairs(auras) do
		if not model.Parent then
			drop(model)
			continue
		end
		local hidden = model:GetAttribute(Constants.Attributes.IsHiddenInNakedEye) == true
		-- lit incense nearby (PocketController, docs/17) shows a hidden anomaly like the glasses do
		local mode = if hidden and not glasses and model:GetAttribute("IncenseRevealed") ~= true then "Hint" else "Full"
		if mode ~= a.Mode then
			if mode == "Hint" then
				-- glasses came off: the red smoke vanishes at once, leaving only the wisp
				a.Out:Clear()
				a.In:Clear()
				a.Glow:Clear()
			else
				a.Hint:Clear()
			end
			a.Mode = mode
		end
		if mode == "Hint" then
			a.Out.Rate, a.In.Rate, a.Glow.Rate = 0, 0, 0
			a.Hint.Rate = 4
			continue
		end
		a.Hint.Rate = 0

		-- panic: 0 until the last PanicSeconds, then up to 1 as the anomaly expires
		local panic = 0
		if a.ExpiresAt then
			panic = math.clamp(1 - (a.ExpiresAt - serverNow) / CFG.PanicSeconds, 0, 1)
		end
		local period = CFG.BreathSeconds + (CFG.PanicBreathSeconds - CFG.BreathSeconds) * panic
		a.Phase = (a.Phase + dt / period) % 1

		-- out for the first half of a breath, in for the second; smooth bumps so the rates swell and ebb
		local outW = if a.Phase < 0.5 then math.sin(a.Phase / 0.5 * math.pi) else 0
		local inW = if a.Phase >= 0.5 then math.sin((a.Phase - 0.5) / 0.5 * math.pi) else 0
		local speedUp = 3 / period -- faster breaths need more smoke per second to look as thick
		a.Out.Rate = (3 + 22 * outW) * speedUp
		a.In.Rate = (1 + 18 * inW) * speedUp
		a.Glow.Rate = (5 + 12 * outW) * (1 + 0.8 * panic) * speedUp
		a.Glow.Brightness = (1 + 0.9 * outW) * (1 + 1.5 * panic)
	end
end

function AnomalyAura.Start(atmosphereController: any)
	if started then
		return
	end
	started = true
	atmosphere = atmosphereController
	if not AnomalyAura.Enabled() then
		return
	end
	local folder = workspace:FindFirstChild(HAZARDS)
	if folder then
		watchFolder(folder)
	end
	workspace.ChildAdded:Connect(function(child: Instance)
		if child.Name == HAZARDS then
			watchFolder(child)
		end
	end)
	RunService.Heartbeat:Connect(step)
end

return AnomalyAura
