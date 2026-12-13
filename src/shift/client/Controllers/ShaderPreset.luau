--!strict
--[[
	Moon Mart — Client Horror Shader Preset Engine (Off / Medium / High)
	Delivers the cool neon-lit convenience store horror aesthetic: cool cyan-white overhead halation,
	deep shadows & contrast, glossy marble floor reflections, darker charcoal ceiling Contrast,
	subtle edge vignette, and optional distance DoF on High — while gracefully yielding to
	Day0Cutscene dusk lighting, CCTV, glasses, outage, Red/Blue hunts, Low Detail, and Bright Mode.
]]

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Types = require(Shared.Types)
local Theme = require(Shared.UI.Theme)

type LightMode = Types.LightMode
type ShaderQuality = Types.ShaderQuality

export type ShaderApplyContext = {
	Quality: ShaderQuality,
	LightMode: LightMode,
	LowDetail: boolean,
	BrightMode: boolean,
	ShadowsEnabled: boolean,
	GlassesActive: boolean,
	CctvActive: boolean,
	StrikeLevel: number,
	CutscenePaused: boolean,
}

type LightingSnapshot = {
	Ambient: Color3,
	OutdoorAmbient: Color3,
	Brightness: number,
	ExposureCompensation: number,
	FogEnd: number,
	FogColor: Color3,
	GlobalShadows: boolean,
	EnvironmentSpecularScale: number,
	EnvironmentDiffuseScale: number,
	ShadowSoftness: number,
	ColorShift_Top: Color3,
	ColorShift_Bottom: Color3,
}

type BloomSnapshot = {
	Intensity: number,
	Size: number,
	Threshold: number,
	Enabled: boolean,
}

type DofSnapshot = {
	Enabled: boolean,
	FarIntensity: number,
	FocusDistance: number,
	InFocusRadius: number,
	NearIntensity: number,
}

type AtmosphereSnapshot = {
	Density: number,
	Offset: number,
	Haze: number,
	Glare: number,
	Color: Color3,
	Decay: Color3,
}

type SunRaysSnapshot = {
	Intensity: number,
	Spread: number,
}

type SurfaceSnapshot = {
	Color: Color3,
	Reflectance: number,
}

local STORE_MODEL_NAMES = { "MoonMartGreybox", "TitleBackdropStore" }
local SURFACE_PART_NAMES: { [string]: boolean } = {
	SalesFloor_WhiteTile = true,
	CorridorFloorMat = true,
	Decor_RestroomWetTile = true,
	StoreCeiling = true,
}

local MAX_SHADOW_FACES = 36 -- Each PointLight uses 6 cube faces; Spot/SurfaceLight uses 1
local MAX_SHADOW_DISTANCE = 60
local SHADOW_EVAL_INTERVAL_SEC = 0.25
local SHADOW_CAM_MOVE_THRESHOLD = 2.5

local MEDIUM_MARBLE_COLOR = Color3.fromRGB(146, 154, 164)
local HIGH_MARBLE_COLOR = Color3.fromRGB(132, 142, 154)
local COOL_CORRIDOR_COLOR = Color3.fromRGB(168, 178, 190)
local MEDIUM_CEILING_COLOR = Color3.fromRGB(26, 30, 36)
local HIGH_CEILING_COLOR = Color3.fromRGB(20, 24, 30)

local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)

local ShaderPreset = {}

local localPlayer = Players.LocalPlayer
local initialized = false
local lightingSnapshot: LightingSnapshot? = nil
local bloomSnapshots: { [BloomEffect]: BloomSnapshot } = {}
local dofSnapshots: { [DepthOfFieldEffect]: DofSnapshot } = {}
local atmosphereSnapshots: { [Atmosphere]: AtmosphereSnapshot } = {}
local sunRaysSnapshots: { [SunRaysEffect]: SunRaysSnapshot } = {}
local blurSnapshots: { [BlurEffect]: number } = {}
local surfaceSnapshots: { [BasePart]: SurfaceSnapshot } = {}
local lightShadowSnapshots: { [Light]: boolean } = {}
local watchedLights: { [Light]: boolean } = {}

local lastContext: ShaderApplyContext? = nil
local watchedStores: { [Instance]: boolean } = {}
local workspaceWatchBound = false
local shadowHeartbeatConn: RBXScriptConnection? = nil
local lastShadowEvalClock = 0
local lastShadowCamPos: Vector3? = nil
local lastAllowShadows: boolean? = nil
local shadowForceRefresh = true
local surfaceSyncQueued = false

local shaderCC: ColorCorrectionEffect? = nil
local vignetteGui: ScreenGui? = nil
local vignetteImage: ImageLabel? = nil

local function snapshotLighting()
	if lightingSnapshot then
		return
	end
	lightingSnapshot = {
		Ambient = Lighting.Ambient,
		OutdoorAmbient = Lighting.OutdoorAmbient,
		Brightness = Lighting.Brightness,
		ExposureCompensation = Lighting.ExposureCompensation,
		FogEnd = Lighting.FogEnd,
		FogColor = Lighting.FogColor,
		GlobalShadows = Lighting.GlobalShadows,
		EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
		EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale,
		ShadowSoftness = Lighting.ShadowSoftness,
		ColorShift_Top = Lighting.ColorShift_Top,
		ColorShift_Bottom = Lighting.ColorShift_Bottom,
	}
end

local function snapshotExistingEffects()
	for _, child in ipairs(Lighting:GetChildren()) do
		if child:IsA("BloomEffect") and not bloomSnapshots[child] then
			bloomSnapshots[child] = {
				Intensity = child.Intensity,
				Size = child.Size,
				Threshold = child.Threshold,
				Enabled = child.Enabled,
			}
		elseif child:IsA("DepthOfFieldEffect") and not dofSnapshots[child] then
			dofSnapshots[child] = {
				Enabled = child.Enabled,
				FarIntensity = child.FarIntensity,
				FocusDistance = child.FocusDistance,
				InFocusRadius = child.InFocusRadius,
				NearIntensity = child.NearIntensity,
			}
		elseif child:IsA("Atmosphere") and not atmosphereSnapshots[child] then
			atmosphereSnapshots[child] = {
				Density = child.Density,
				Offset = child.Offset,
				Haze = child.Haze,
				Glare = child.Glare,
				Color = child.Color,
				Decay = child.Decay,
			}
		elseif child:IsA("SunRaysEffect") and not sunRaysSnapshots[child] then
			sunRaysSnapshots[child] = {
				Intensity = child.Intensity,
				Spread = child.Spread,
			}
		elseif child:IsA("BlurEffect") and child.Name ~= "MoonMartStrainBlur" and blurSnapshots[child] == nil then
			blurSnapshots[child] = child.Size
		end
	end
end

local function ensureShaderCC(): ColorCorrectionEffect
	if shaderCC and shaderCC.Parent == Lighting then
		return shaderCC
	end
	local existing = Lighting:FindFirstChild("MoonMartShaderCC")
	if existing and existing:IsA("ColorCorrectionEffect") then
		shaderCC = existing
		return existing
	end
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Name = "MoonMartShaderCC"
	cc.Enabled = false
	cc.Parent = Lighting
	shaderCC = cc
	return cc
end

local function ensureVignetteGui(): (ScreenGui?, ImageLabel?)
	if vignetteGui and vignetteGui.Parent and vignetteImage and vignetteImage.Parent then
		return vignetteGui, vignetteImage
	end
	if not localPlayer then
		return nil, nil
	end
	local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil, nil
	end

	local old = pg:FindFirstChild("MoonMartShaderVignette")
	if old and old:IsA("ScreenGui") then
		local existingImg = old:FindFirstChild("VignetteImage")
		if existingImg and existingImg:IsA("ImageLabel") then
			vignetteGui = old
			vignetteImage = existingImg
			return old, existingImg
		end
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartShaderVignette"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 1
	gui.Enabled = false
	gui.Parent = pg

	local img = Instance.new("ImageLabel")
	img.Name = "VignetteImage"
	img.Size = UDim2.fromScale(1, 1)
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Image = Theme.Asset.IsleTunnelVignette
	img.ImageColor3 = BLACK
	img.ImageTransparency = 1
	img.ScaleType = Enum.ScaleType.Stretch
	img.ZIndex = 1
	img.Parent = gui

	vignetteGui = gui
	vignetteImage = img
	return gui, img
end

local function snapshotSurface(part: BasePart): SurfaceSnapshot
	local snap = surfaceSnapshots[part]
	if not snap then
		snap = {
			Color = part.Color,
			Reflectance = part.Reflectance,
		}
		surfaceSnapshots[part] = snap
	end
	return snap
end

local function applySurfaceSet(quality: ShaderQuality, lowDetail: boolean)
	-- Prune streamed-out / destroyed surfaces if a backdrop/store instance is rebuilt
	for part in pairs(surfaceSnapshots) do
		if not part:IsDescendantOf(workspace) then
			surfaceSnapshots[part] = nil
		end
	end

	if quality == "Off" then
		for part, snap in pairs(surfaceSnapshots) do
			if part:IsDescendantOf(workspace) then
				part.Color = snap.Color
				part.Reflectance = snap.Reflectance
			end
		end
		return
	end

	local isHigh = quality == "High"
	for _, storeName in ipairs(STORE_MODEL_NAMES) do
		local store = workspace:FindFirstChild(storeName)
		if not store then
			continue
		end

		local shell = store:FindFirstChild("BuildingShell")
		if shell then
			local marble = shell:FindFirstChild("SalesFloor_WhiteTile")
			if marble and marble:IsA("BasePart") then
				local snap = snapshotSurface(marble)
				marble.Color = if isHigh
					then snap.Color:Lerp(HIGH_MARBLE_COLOR, 0.66)
					else snap.Color:Lerp(MEDIUM_MARBLE_COLOR, 0.58)
				marble.Reflectance = if lowDetail
					then (if isHigh then 0.05 else 0.04)
					elseif isHigh then 0.11
					else 0.08
			end

			local corridor = shell:FindFirstChild("CorridorFloorMat")
			if corridor and corridor:IsA("BasePart") then
				local snap = snapshotSurface(corridor)
				corridor.Color = snap.Color:Lerp(COOL_CORRIDOR_COLOR, if isHigh then 0.26 else 0.20)
				corridor.Reflectance = if lowDetail
					then (if isHigh then 0.05 else 0.04)
					elseif isHigh then 0.10
					else 0.07
			end

			local wetTile = shell:FindFirstChild("Decor_RestroomWetTile")
			if wetTile and wetTile:IsA("BasePart") then
				snapshotSurface(wetTile)
				wetTile.Reflectance = if lowDetail
					then (if isHigh then 0.08 else 0.06)
					elseif isHigh then 0.14
					else 0.10
			end
		end

		local roof = store:FindFirstChild("Roof")
		if roof then
			local ceiling = roof:FindFirstChild("StoreCeiling")
			if ceiling and ceiling:IsA("BasePart") then
				local snap = snapshotSurface(ceiling)
				ceiling.Color = if isHigh
					then snap.Color:Lerp(HIGH_CEILING_COLOR, 0.88)
					else snap.Color:Lerp(MEDIUM_CEILING_COLOR, 0.72)
			end
		end
	end
end

local function getLightPosition(light: Light): Vector3?
	local parent = light.Parent
	if not parent then
		return nil
	end
	if parent:IsA("BasePart") then
		return parent.Position
	elseif parent:IsA("Attachment") then
		return parent.WorldPosition
	end
	return nil
end

local function recordLightSnapshot(light: Light)
	if lightShadowSnapshots[light] == nil then
		lightShadowSnapshots[light] = light.Shadows
	end
	if lightShadowSnapshots[light] and not watchedLights[light] then
		watchedLights[light] = true
		light:GetPropertyChangedSignal("Enabled"):Connect(function()
			shadowForceRefresh = true
		end)
	end
end

local function snapshotLocalLights()
	for light in pairs(lightShadowSnapshots) do
		if not light:IsDescendantOf(workspace) then
			lightShadowSnapshots[light] = nil
			watchedLights[light] = nil
		end
	end
	for _, storeName in ipairs(STORE_MODEL_NAMES) do
		local store = workspace:FindFirstChild(storeName)
		if not store then
			continue
		end
		for _, d in ipairs(store:GetDescendants()) do
			if d:IsA("Light") then
				recordLightSnapshot(d)
			end
		end
	end
end

local function isLightVisibleFromCamera(camPos: Vector3, lightPos: Vector3, lightContainer: Instance?): boolean
	local delta = lightPos - camPos
	local dist = delta.Magnitude
	if dist <= 1.2 then
		return true
	end

	local rayVec = delta.Unit * (dist - 0.7)
	local exclude: { Instance } = {}
	local char = if localPlayer then localPlayer.Character else nil
	if char then
		table.insert(exclude, char)
	end
	if lightContainer then
		table.insert(exclude, lightContainer)
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.RespectCanCollide = true
	rayParams.IgnoreWater = true
	rayParams.FilterDescendantsInstances = exclude

	for _ = 1, 4 do
		local result = workspace:Raycast(camPos, rayVec, rayParams)
		if not result then
			return true
		end
		if result.Instance.Transparency >= 0.3 then
			table.insert(exclude, result.Instance)
			rayParams.FilterDescendantsInstances = exclude
		else
			return false
		end
	end

	return false
end

local function updateLocalLightShadows(allowShadows: boolean, force: boolean)
	if Lighting.GlobalShadows ~= allowShadows then
		Lighting.GlobalShadows = allowShadows
	end

	snapshotLocalLights()

	if not allowShadows then
		if force or lastAllowShadows ~= false or shadowForceRefresh then
			for light in pairs(lightShadowSnapshots) do
				if light.Parent and light.Shadows ~= false then
					light.Shadows = false
				end
			end
		end
		lastAllowShadows = false
		shadowForceRefresh = false
		return
	end

	local cam = workspace.CurrentCamera
	local camPos = if cam then cam.CFrame.Position else Vector3.zero

	type LightCandidate = {
		Light: Light,
		Score: number,
		Dist: number,
		Faces: number,
	}
	local activeCandidates: { LightCandidate } = {}
	local fallbackCandidates: { LightCandidate } = {}

	for light, orig in pairs(lightShadowSnapshots) do
		if not light.Parent or not orig or not light.Enabled then
			continue
		end
		local pos = getLightPosition(light)
		if not pos then
			continue
		end
		local dist = (pos - camPos).Magnitude
		if dist > MAX_SHADOW_DISTANCE then
			continue
		end
		local score = dist
		if light:IsA("SpotLight") then
			score -= 4
		end
		local range = if light:IsA("PointLight") or light:IsA("SpotLight") then light.Range else 0
		if range > 0 and dist <= range then
			score -= 3
		end
		local faces = if light:IsA("PointLight") then 6 else 1
		local isVisible = isLightVisibleFromCamera(camPos, pos, light.Parent)
		local canBleedThroughWall = (not isVisible) and range > 0 and dist <= (range + 4)
		if canBleedThroughWall then
			score -= 6
			if light.Brightness >= 0.45 then
				score -= 4
			end
		end
		local cand: LightCandidate = {
			Light = light,
			Score = score,
			Dist = dist,
			Faces = faces,
		}
		if isVisible or canBleedThroughWall then
			table.insert(activeCandidates, cand)
		else
			table.insert(fallbackCandidates, cand)
		end
	end

	local candidates = if #activeCandidates > 0 then activeCandidates else fallbackCandidates

	table.sort(candidates, function(a, b)
		if math.abs(a.Score - b.Score) > 1e-4 then
			return a.Score < b.Score
		end
		return a.Dist < b.Dist
	end)

	local selected: { [Light]: boolean } = {}
	local usedFaces = 0
	for i, cand in ipairs(candidates) do
		if i == 1 or (usedFaces + cand.Faces) <= MAX_SHADOW_FACES then
			selected[cand.Light] = true
			usedFaces += cand.Faces
		end
	end

	for light in pairs(lightShadowSnapshots) do
		if light.Parent then
			local desired = selected[light] == true
			if light.Shadows ~= desired then
				light.Shadows = desired
			end
		end
	end

	lastShadowCamPos = camPos
	lastAllowShadows = true
	shadowForceRefresh = false
end

local function queueSurfaceResync()
	if surfaceSyncQueued then
		return
	end
	surfaceSyncQueued = true
	task.defer(function()
		surfaceSyncQueued = false
		local ctx = lastContext
		if ctx and not ctx.CutscenePaused then
			applySurfaceSet(ctx.Quality, ctx.LowDetail)
		end
	end)
end

local function watchStoreInstance(store: Instance)
	if watchedStores[store] then
		return
	end
	watchedStores[store] = true

	store.AncestryChanged:Connect(function(_, newParent)
		if newParent ~= workspace then
			watchedStores[store] = nil
			shadowForceRefresh = true
		end
	end)

	store.DescendantAdded:Connect(function(d: Instance)
		if d:IsA("Light") then
			recordLightSnapshot(d)
			shadowForceRefresh = true
		elseif d:IsA("BasePart") and SURFACE_PART_NAMES[d.Name] then
			queueSurfaceResync()
		end
	end)
end

local function ensureStoreWatchers()
	for inst in pairs(watchedStores) do
		if inst.Parent ~= workspace then
			watchedStores[inst] = nil
		end
	end
	for _, storeName in ipairs(STORE_MODEL_NAMES) do
		local store = workspace:FindFirstChild(storeName)
		if store then
			watchStoreInstance(store)
		end
	end
	if not workspaceWatchBound then
		workspaceWatchBound = true
		workspace.ChildAdded:Connect(function(child: Instance)
			if table.find(STORE_MODEL_NAMES, child.Name) then
				watchStoreInstance(child)
				snapshotLocalLights()
				shadowForceRefresh = true
				queueSurfaceResync()
			end
		end)
	end
	if not shadowHeartbeatConn then
		shadowHeartbeatConn = RunService.Heartbeat:Connect(function()
			local ctx = lastContext
			if not ctx or ctx.CutscenePaused then
				return
			end
			local now = os.clock()
			if (now - lastShadowEvalClock) < SHADOW_EVAL_INTERVAL_SEC then
				return
			end
			lastShadowEvalClock = now

			local allowShadows = (not ctx.LowDetail) and ctx.ShadowsEnabled
			local cam = workspace.CurrentCamera
			local camPos = if cam then cam.CFrame.Position else Vector3.zero
			local movedFar = (not lastShadowCamPos) or ((camPos - (lastShadowCamPos :: Vector3)).Magnitude >= SHADOW_CAM_MOVE_THRESHOLD)
			if shadowForceRefresh or (allowShadows and movedFar) or (lastAllowShadows ~= allowShadows) then
				updateLocalLightShadows(allowShadows, false)
			end
		end)
	end
end

local function disableDofEffects()
	snapshotExistingEffects()
	for dof, snap in pairs(dofSnapshots) do
		if dof.Parent == Lighting then
			if dof.Enabled ~= snap.Enabled then
				dof.Enabled = snap.Enabled
			end
			dof.FarIntensity = snap.FarIntensity
			dof.FocusDistance = snap.FocusDistance
			dof.InFocusRadius = snap.InFocusRadius
			dof.NearIntensity = snap.NearIntensity
		end
	end
end

local function restorePostEffects(lowDetail: boolean)
	snapshotExistingEffects()
	for bloom, orig in pairs(bloomSnapshots) do
		if bloom.Parent == Lighting then
			if bloom.Enabled ~= orig.Enabled then
				bloom.Enabled = orig.Enabled
			end
			bloom.Intensity = if lowDetail then orig.Intensity * 0.35 else orig.Intensity
			bloom.Size = if lowDetail then orig.Size * 0.6 else orig.Size
			bloom.Threshold = orig.Threshold
		end
	end
	for blur, origSize in pairs(blurSnapshots) do
		if blur.Parent == Lighting then
			blur.Size = if lowDetail then origSize * 0.4 else origSize
		end
	end
	for atmo, orig in pairs(atmosphereSnapshots) do
		if atmo.Parent == Lighting then
			atmo.Density = if lowDetail then orig.Density * 0.65 else orig.Density
			atmo.Haze = if lowDetail then orig.Haze * 0.5 else orig.Haze
			atmo.Glare = if lowDetail then orig.Glare * 0.4 else orig.Glare
			atmo.Offset = orig.Offset
			atmo.Color = orig.Color
			atmo.Decay = orig.Decay
		end
	end
	for sun, orig in pairs(sunRaysSnapshots) do
		if sun.Parent == Lighting then
			sun.Intensity = orig.Intensity
			sun.Spread = orig.Spread
		end
	end
	disableDofEffects()
end

local function applyOutageBaseLighting(brightMode: boolean)
	Lighting.Ambient = Color3.fromRGB(5, 6, 10)
	Lighting.OutdoorAmbient = Color3.fromRGB(3, 4, 8)
	Lighting.Brightness = 0.06
	Lighting.ExposureCompensation = -0.75 + (if brightMode then 0.55 else 0)
	Lighting.FogEnd = 60
	Lighting.FogColor = Color3.fromRGB(4, 6, 10)
end

function ShaderPreset.Init()
	if not initialized then
		initialized = true
		snapshotLighting()
		snapshotExistingEffects()
		snapshotLocalLights()
		ensureShaderCC()
		ensureVignetteGui()
		ensureStoreWatchers()
	else
		snapshotExistingEffects()
		snapshotLocalLights()
		ensureStoreWatchers()
	end
end

function ShaderPreset.Apply(ctx: ShaderApplyContext)
	ShaderPreset.Init()
	lastContext = ctx
	local base = lightingSnapshot :: LightingSnapshot
	local cc = ensureShaderCC()
	local vGui, vImg = ensureVignetteGui()

	if ctx.CutscenePaused then
		cc.Enabled = false
		if vGui then
			vGui.Enabled = false
		end
		disableDofEffects()
		return
	end

	local allowShadows = (not ctx.LowDetail) and ctx.ShadowsEnabled
	updateLocalLightShadows(allowShadows, true)

	if ctx.Quality == "Off" then
		applySurfaceSet("Off", ctx.LowDetail)
		Lighting.EnvironmentSpecularScale = base.EnvironmentSpecularScale
		Lighting.EnvironmentDiffuseScale = base.EnvironmentDiffuseScale
		Lighting.ShadowSoftness = base.ShadowSoftness
		Lighting.ColorShift_Top = base.ColorShift_Top
		Lighting.ColorShift_Bottom = base.ColorShift_Bottom

		if ctx.LightMode == "Outage" then
			applyOutageBaseLighting(ctx.BrightMode)
		else
			Lighting.Ambient = base.Ambient
			Lighting.OutdoorAmbient = base.OutdoorAmbient
			Lighting.Brightness = base.Brightness
			Lighting.ExposureCompensation = base.ExposureCompensation + (if ctx.BrightMode then 0.55 else 0)
			Lighting.FogEnd = base.FogEnd
			Lighting.FogColor = base.FogColor
		end

		restorePostEffects(ctx.LowDetail)
		cc.Enabled = false
		if vGui then
			vGui.Enabled = false
		end
		return
	end

	local isHigh = ctx.Quality == "High"
	applySurfaceSet(ctx.Quality, ctx.LowDetail)

	if ctx.LightMode == "Outage" then
		applyOutageBaseLighting(ctx.BrightMode)
		Lighting.EnvironmentSpecularScale = if ctx.LowDetail then 0.35 else base.EnvironmentSpecularScale
		Lighting.EnvironmentDiffuseScale = base.EnvironmentDiffuseScale
		Lighting.ShadowSoftness = base.ShadowSoftness
		Lighting.ColorShift_Top = BLACK
		Lighting.ColorShift_Bottom = BLACK

		restorePostEffects(ctx.LowDetail)
		for bloom in pairs(bloomSnapshots) do
			if bloom.Parent == Lighting then
				bloom.Enabled = true
				bloom.Intensity = if ctx.LowDetail then 0.25 * 0.45 else 0.25
				bloom.Size = 18
				bloom.Threshold = 1.15
			end
		end

		cc.Enabled = true
		cc.TintColor = Color3.fromRGB(236, 244, 255)
		cc.Contrast = 0.06
		cc.Saturation = 0
		cc.Brightness = 0.02
	else
		local isNormal = ctx.LightMode == "Normal"
		Lighting.Brightness = base.Brightness
		Lighting.FogEnd = base.FogEnd
		Lighting.FogColor = base.FogColor

		if isHigh then
			Lighting.EnvironmentSpecularScale = if ctx.LowDetail then 0.45 else 0.92
			Lighting.EnvironmentDiffuseScale = if ctx.LowDetail then 0.15 else 0.12
			Lighting.ShadowSoftness = 0.08
			Lighting.Ambient = if isNormal then Color3.fromRGB(4, 8, 15) else base.Ambient
			Lighting.OutdoorAmbient = if isNormal then Color3.fromRGB(3, 6, 12) else base.OutdoorAmbient
			Lighting.ColorShift_Top = if isNormal then Color3.fromRGB(62, 124, 168) else BLACK
			Lighting.ColorShift_Bottom = BLACK
			Lighting.ExposureCompensation = base.ExposureCompensation + 0.10 + (if ctx.BrightMode then 0.55 else 0)
		else
			Lighting.EnvironmentSpecularScale = if ctx.LowDetail then 0.42 else 0.72
			Lighting.EnvironmentDiffuseScale = if ctx.LowDetail then 0.16 else 0.14
			Lighting.ShadowSoftness = 0.12
			Lighting.Ambient = if isNormal then Color3.fromRGB(6, 11, 18) else base.Ambient
			Lighting.OutdoorAmbient = if isNormal then Color3.fromRGB(4, 8, 14) else base.OutdoorAmbient
			Lighting.ColorShift_Top = if isNormal then Color3.fromRGB(72, 128, 165) else BLACK
			Lighting.ColorShift_Bottom = BLACK
			Lighting.ExposureCompensation = base.ExposureCompensation + 0.06 + (if ctx.BrightMode then 0.55 else 0)
		end

		snapshotExistingEffects()
		for bloom in pairs(bloomSnapshots) do
			if bloom.Parent == Lighting then
				if not bloom.Enabled then
					bloom.Enabled = true
				end
				if isHigh then
					bloom.Intensity = if ctx.LowDetail then 0.24 else 0.65
					bloom.Size = if ctx.LowDetail then 18 else 28
					bloom.Threshold = 0.72
				else
					bloom.Intensity = if ctx.LowDetail then 0.20 else 0.45
					bloom.Size = if ctx.LowDetail then 16 else 22
					bloom.Threshold = 0.80
				end
			end
		end
		for blur, origSize in pairs(blurSnapshots) do
			if blur.Parent == Lighting then
				blur.Size = if ctx.LowDetail then origSize * 0.4 else origSize
			end
		end
		for atmo in pairs(atmosphereSnapshots) do
			if atmo.Parent == Lighting then
				if isHigh then
					atmo.Density = if ctx.LowDetail then 0.18 else 0.22
					atmo.Haze = if ctx.LowDetail then 0.16 else 0.22
					atmo.Glare = if ctx.LowDetail then 0.05 else 0.14
					atmo.Color = Color3.fromRGB(5, 11, 20)
					atmo.Decay = Color3.fromRGB(2, 5, 11)
				else
					atmo.Density = if ctx.LowDetail then 0.20 else 0.26
					atmo.Haze = if ctx.LowDetail then 0.22 else 0.35
					atmo.Glare = if ctx.LowDetail then 0.03 else 0.08
					atmo.Color = Color3.fromRGB(6, 12, 22)
					atmo.Decay = Color3.fromRGB(3, 6, 12)
				end
			end
		end

		disableDofEffects()

		cc.Enabled = true
		local baseTint: Color3
		if isNormal then
			if isHigh then
				cc.Brightness = -0.01
				cc.Contrast = 0.24
				cc.Saturation = 0.12
				baseTint = Color3.fromRGB(206, 236, 255)
			else
				cc.Brightness = 0
				cc.Contrast = 0.18
				cc.Saturation = 0.08
				baseTint = Color3.fromRGB(218, 240, 255)
			end
		else
			cc.Brightness = 0
			cc.Contrast = if isHigh then 0.10 else 0.08
			cc.Saturation = if isHigh then 0.03 else 0.02
			baseTint = WHITE
		end
		if ctx.GlassesActive then
			baseTint = baseTint:Lerp(WHITE, 0.5)
		end
		cc.TintColor = baseTint
	end

	if vGui and vImg then
		if ctx.CctvActive then
			vGui.Enabled = false
		else
			vGui.Enabled = true
			if ctx.StrikeLevel >= 1 then
				vImg.ImageTransparency = if isHigh then 0.78 else 0.84
			else
				vImg.ImageTransparency = if isHigh then 0.50 else 0.64
			end
		end
	end
end

return ShaderPreset
