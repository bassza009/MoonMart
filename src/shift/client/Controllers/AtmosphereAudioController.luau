--!strict
--[[
	Moon Mart — Zone Lighting, DSP Acoustics, Spatial Ambience & Master Mix Controller
	- Configures 3 SoundGroups (MoonMartAmbience, MoonMartSfx, MoonMartHorror) with full DSP chains
	  (EQ, Muffle, Room Reverb, Limiter/Compressor, Horror Reverb & Dynamic Distortion).
	- Provides unified Mute ([M] key + top-right 44x44 UI toggle), horror stinger/dialogue ducking,
	  grounded tile footsteps, dialogue typewriter ticks, microwave hum, CCTV static, and subtle creaks.
]]

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local AudioConfig = require(Shared.Config.AudioConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local HudLayoutStore = require(Shared.UI.HudLayoutStore)
local SettingsPanel = require(Shared.UI.SettingsPanel)
local Theme = require(Shared.UI.Theme)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local AnomalyAura = require(script.Parent.AnomalyAura)
local ShaderPreset = require(script.Parent.ShaderPreset)

type LightMode = Types.LightMode
type ServiceRegistry = Types.ServiceRegistry

local AtmosphereAudioController = {
	Name = "AtmosphereAudioController",
}

local localPlayer = Players.LocalPlayer

local BASE_GROUP_VOLS = {
	Ambience = 0.72,
	Sfx = 0.92,
	Horror = 0.95,
	Bgm = 0.30,
}

local CREAK_CORNERS: { Vector3 } = {
	Vector3.new(5, 4, -35),
	Vector3.new(-40, 4, -5),
	Vector3.new(-30, 4, 28),
	Vector3.new(3, 8, -16),
	Vector3.new(-12, 11, 5),
	Vector3.new(20, 10, 12),
}

local currentStrikeLevel = 0
local currentLightMode: LightMode = "Normal"
local currentShiftHour = 0
local currentShiftPhase = "TitleMenu"
local storyMusicOverride = false -- docs/23: a story cutscene (Day 0) plays its own music; the shift/lobby BGM stays silent
local isGlassesActive = false
local isCctvActive = false
local isMuted = false
local settingsMasterVol = 1.0
local settingsAmbienceVol = BASE_GROUP_VOLS.Ambience
local settingsSfxVol = BASE_GROUP_VOLS.Sfx
local lowDetailEnabled = false
local shaderQuality: Types.ShaderQuality = "Medium"
local reduceFlashingEnabled = false -- docs/19 #8: SettingsPanel ReduceFlashing (photosensitivity)
local brightModeEnabled = false
local shadowsEnabled = true
local isDialogueDucked = false
local isStingerDucked = false
local glassesStrainRatio = 0
local strikeHemorrhageBoost = 0
local muffleShockUntil = 0
local hemorrhageTaskToken = 0

local originalLightColors: { [Light]: { Color: Color3, Brightness: number, Enabled: boolean } } = {}
local glassesHighlights: { Highlight } = {}
local moodCC: ColorCorrectionEffect? = nil
local strainBlur: BlurEffect? = nil

-- SoundGroups & DSP Effects
local audioGroups: { [string]: SoundGroup } = {}
local ambienceMuffleEffect: EqualizerSoundEffect? = nil
local horrorDistortionEffect: DistortionSoundEffect? = nil

-- Spatial & 2D Audio references
local clientAudioFolder: Folder? = nil
local emitterHumAisles: Sound? = nil
local emitterHumCounter: Sound? = nil
local emitterFreezer: Sound? = nil
local emitterStockVoice: Sound? = nil
local emitterStockEcho: Sound? = nil
local emitterMicrowaveHum: Sound? = nil
local loopTension: Sound? = nil
local loopHeartbeat: Sound? = nil
local loopGlassesStatic: Sound? = nil
local loopCctvStatic: Sound? = nil
local loopBgmLobby: Sound? = nil
local loopBgmShift: Sound? = nil
local emitterAcUnits: { Sound } = {}
local emitterStoreRadio: Sound? = nil
local radioLoadToken = 0

local humOrigVol = 0.13
local freezerOrigVol = 0.18
local stockVoiceOrigVol = 0.82
local stockEchoOrigVol = 0.58
local stockVoiceTween: Tween? = nil
local stockEchoTween: Tween? = nil
local tensionTween: Tween? = nil
local bgmTweens: { [string]: Tween? } = {}
local taskHighlights: { [Instance]: { Highlight: Highlight, Token: number } } = {}
local taskHighlightSeq = 0
local lastShelfPct: { [Instance]: number } = {}
local microwaveStopToken = 0
local stingerDuckToken = 0
local lastDialogTickClock = 0
local ruleFlickerToken = 0
local ruleVoiceToken = 0
-- Reduce Flashing rule-break dim: the level the dimmed lights are at now (1 = normal) and the lights/tubes of a dim
-- still running, so a dim that replaces it carries them on and restores them too
local ruleDimLevel = 1.0
local ruleDimTargets: { Lights: { Light }, Tubes: { BasePart } }? = nil

local RULE_CLIP_START_SEC = 0.64
local RULE_SYLLABLE_LEN_SEC = 0.28
local RULE_SECOND_GAP_SEC = 0.36
local RULE_FLICKER_RADIUS_XZ = 26
-- docs/19 #8 Reduce Flashing: the rule-break flicker becomes one slow dim to this level, ramped over RULE_DIM_RAMP_SEC
local RULE_DIM_LEVEL = 0.35
local RULE_DIM_RAMP_SEC = 0.6
local RULE_DIM_TUBE_COLOR = Color3.fromRGB(56, 60, 66)

-- Mute button UI refs
local muteBtn: TextButton? = nil
local muteBtnStroke: UIStroke? = nil
local DEFAULT_MUTE_ANCHOR = Vector2.new(1, 0)
local DEFAULT_MUTE_POS = UDim2.new(1, -12, 0, 12)
local DEFAULT_MUTE_SIZE = UDim2.fromOffset(Theme.MinTouchTarget, Theme.MinTouchTarget)

local function applyMuteButtonLayout()
	if muteBtn and muteBtn.Parent then
		HudLayoutStore.ApplyGuiTransform(muteBtn, "AudioMuteBtn", DEFAULT_MUTE_ANCHOR, DEFAULT_MUTE_POS, DEFAULT_MUTE_SIZE)
	end
end

local function getOrCreateSoundEffect<T>(parent: SoundGroup, className: string, name: string): T
	local existing = parent:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return (existing :: any) :: T
	end
	local eff = Instance.new(className) :: any
	eff.Name = name
	eff.Parent = parent
	return eff :: T
end

local function ensureLightingEffects()
	if not moodCC or not moodCC.Parent then
		local existing = Lighting:FindFirstChild("MoonMartMoodCC")
		if existing and existing:IsA("ColorCorrectionEffect") then
			moodCC = existing
		else
			local cc = Instance.new("ColorCorrectionEffect")
			cc.Name = "MoonMartMoodCC"
			cc.Parent = Lighting
			moodCC = cc
		end
	end
	if not strainBlur or not strainBlur.Parent then
		local existingBlur = Lighting:FindFirstChild("MoonMartStrainBlur")
		if existingBlur and existingBlur:IsA("BlurEffect") then
			strainBlur = existingBlur
		else
			local b = Instance.new("BlurEffect")
			b.Name = "MoonMartStrainBlur"
			b.Size = 0
			b.Parent = Lighting
			strainBlur = b
		end
	end
end

local function ensureSoundGroupsAndDsp()
	local specs: { { Name: string, GroupKey: string, Vol: number } } = {
		{ Name = "MoonMartAmbience", GroupKey = "Ambience", Vol = BASE_GROUP_VOLS.Ambience },
		{ Name = "MoonMartSfx", GroupKey = "Sfx", Vol = BASE_GROUP_VOLS.Sfx },
		{ Name = "MoonMartHorror", GroupKey = "Horror", Vol = BASE_GROUP_VOLS.Horror },
		{ Name = "MoonMartBgm", GroupKey = "Bgm", Vol = BASE_GROUP_VOLS.Bgm },
	}
	for _, spec in ipairs(specs) do
		local existing = SoundService:FindFirstChild(spec.Name)
		if existing and existing:IsA("SoundGroup") then
			audioGroups[spec.GroupKey] = existing
		else
			local g = Instance.new("SoundGroup")
			g.Name = spec.Name
			g.Volume = spec.Vol
			g.Parent = SoundService
			audioGroups[spec.GroupKey] = g
		end
	end

	-- Ambience DSP chain
	local ambGrp = audioGroups.Ambience
	if ambGrp then
		local ambEq = getOrCreateSoundEffect(ambGrp, "EqualizerSoundEffect", "AmbienceEQ") :: EqualizerSoundEffect
		ambEq.LowGain = 1.5
		ambEq.MidGain = -2.5
		ambEq.HighGain = -4.5

		local muffle = getOrCreateSoundEffect(ambGrp, "EqualizerSoundEffect", "AmbienceMuffle") :: EqualizerSoundEffect
		muffle.LowGain = 0
		muffle.MidGain = 0
		muffle.HighGain = 0
		ambienceMuffleEffect = muffle
	end

	-- Store SFX DSP chain
	local sfxGrp = audioGroups.Sfx
	if sfxGrp then
		local rev = getOrCreateSoundEffect(sfxGrp, "ReverbSoundEffect", "SfxRoomReverb") :: ReverbSoundEffect
		rev.DecayTime = 0.85
		rev.Density = 0.68
		rev.Diffusion = 0.82
		rev.WetLevel = -16
		rev.DryLevel = 0

		local comp = getOrCreateSoundEffect(sfxGrp, "CompressorSoundEffect", "SfxLimiter") :: CompressorSoundEffect
		comp.Threshold = -8
		comp.Ratio = 3.5
		comp.Attack = 0.008
		comp.Release = 0.14
	end

	-- Horror DSP chain
	local horGrp = audioGroups.Horror
	if horGrp then
		local hRev = getOrCreateSoundEffect(horGrp, "ReverbSoundEffect", "HorrorReverb") :: ReverbSoundEffect
		hRev.DecayTime = 2.8
		hRev.Density = 0.85
		hRev.Diffusion = 0.92
		hRev.WetLevel = -9
		hRev.DryLevel = 0

		local hEq = getOrCreateSoundEffect(horGrp, "EqualizerSoundEffect", "HorrorEQ") :: EqualizerSoundEffect
		hEq.LowGain = 3.5
		hEq.MidGain = 0
		hEq.HighGain = -2.0

		local hDist = getOrCreateSoundEffect(horGrp, "DistortionSoundEffect", "HorrorDistortion") :: DistortionSoundEffect
		hDist.Level = 0
		horrorDistortionEffect = hDist
	end
end

local function applyMixVolumes()
	local masterMult = (if isMuted then 0 else 1) * settingsMasterVol
	local ambDuck = (if isDialogueDucked then 0.65 else 1.0) * (if isStingerDucked then 0.45 else 1.0)
	local ambRatio = if BASE_GROUP_VOLS.Ambience > 0 then (settingsAmbienceVol / BASE_GROUP_VOLS.Ambience) else 1
	local sfxRatio = if BASE_GROUP_VOLS.Sfx > 0 then (settingsSfxVol / BASE_GROUP_VOLS.Sfx) else 1

	if audioGroups.Ambience then
		audioGroups.Ambience.Volume = settingsAmbienceVol * ambDuck * masterMult
	end
	if audioGroups.Sfx then
		audioGroups.Sfx.Volume = settingsSfxVol * masterMult
	end
	if audioGroups.Horror then
		audioGroups.Horror.Volume = BASE_GROUP_VOLS.Horror * sfxRatio * masterMult
	end
	if audioGroups.Bgm then
		audioGroups.Bgm.Volume = BASE_GROUP_VOLS.Bgm * ambRatio * ambDuck * masterMult
	end
end

local function applyGraphicsSettings()
	ShaderPreset.Apply({
		Quality = shaderQuality,
		LightMode = currentLightMode,
		LowDetail = lowDetailEnabled,
		BrightMode = brightModeEnabled,
		ShadowsEnabled = shadowsEnabled,
		GlassesActive = isGlassesActive,
		CctvActive = isCctvActive,
		StrikeLevel = currentStrikeLevel,
		CutscenePaused = storyMusicOverride,
	})
end

local function refreshMuffleAndDistortion()
	if ambienceMuffleEffect then
		if isGlassesActive then
			TweenService:Create(ambienceMuffleEffect, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				LowGain = 3.0,
				MidGain = -5.0,
				HighGain = -16.0,
			}):Play()
		elseif isCctvActive then
			TweenService:Create(ambienceMuffleEffect, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				LowGain = 1.5,
				MidGain = -3.0,
				HighGain = -10.0,
			}):Play()
		elseif os.clock() < muffleShockUntil then
			TweenService:Create(ambienceMuffleEffect, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				LowGain = 3.5,
				MidGain = -6.0,
				HighGain = -14.0,
			}):Play()
		else
			TweenService:Create(ambienceMuffleEffect, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				LowGain = 0,
				MidGain = 0,
				HighGain = 0,
			}):Play()
		end
	end

	if horrorDistortionEffect then
		local targetDist = 0
		if currentStrikeLevel >= 2 or currentLightMode == "Red" then
			targetDist = 0.16
		elseif currentStrikeLevel == 1 or currentLightMode == "Blue" then
			targetDist = 0.06
		end
		horrorDistortionEffect.Level = targetDist
	end
end

-- Drawn speaker icon parts (no text, per user design 2026-11-24): waves show when on, a strike line when muted
local muteIconParts: { GuiObject } = {}
local muteIconWaves: { GuiObject } = {}
local muteIconStrike: Frame? = nil

local function refreshMuteUi()
	local ink = if isMuted then Theme.Color.TubeMuted else Theme.Color.TubeLight
	for _, part in muteIconParts do
		if part:IsA("TextLabel") then
			part.TextColor3 = ink
		else
			part.BackgroundColor3 = ink
		end
	end
	for _, wave in muteIconWaves do
		wave.Visible = not isMuted
	end
	if muteIconStrike then
		muteIconStrike.Visible = isMuted
	end
	if muteBtn then
		-- Screen readers / hover tooltips still get a name even though nothing is printed
		muteBtn:SetAttribute("Label", i18n.Translate(if isMuted then "audio.off_short" else "audio.on_short"))
	end
	localPlayer:SetAttribute("AudioMuted", isMuted)
end

-- Round soot key matching the touch keypad (docs/ui-redesign-preview.html section 7). It is 44 px tall
-- and at least 44 px wide; it grows into a pill when a Thai label at Body size needs the room.
local function buildMuteButtonUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartAudioMuteGui")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartAudioMuteGui"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 18
	gui.Parent = pg

	-- Invisible 44 px hit area; the speaker is drawn inside it with plain frames (no text, no backing)
	local btn = Instance.new("TextButton")
	btn.Name = "MuteToggleButton"
	btn.AnchorPoint = Vector2.new(1, 0)
	btn.Position = UDim2.new(1, -12, 0, 12)
	btn.Size = UDim2.fromOffset(Theme.MinTouchTarget, Theme.MinTouchTarget)
	btn.BackgroundTransparency = 1
	btn.BorderSizePixel = 0
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.ZIndex = 10
	btn.Parent = gui
	muteBtn = btn
	muteBtnStroke = nil
	applyMuteButtonLayout()

	local icon = Instance.new("Frame")
	icon.Name = "SpeakerIcon"
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.fromScale(0.5, 0.5)
	icon.Size = UDim2.fromOffset(28, 22)
	icon.BackgroundTransparency = 1
	icon.ZIndex = 10
	icon.Parent = btn

	table.clear(muteIconParts)
	table.clear(muteIconWaves)

	local function shadow(obj: GuiObject)
		-- thin soot outline keeps the light icon readable over bright store lights
		Theme.Stroke(obj, Theme.Color.Soot, 1, 0.45)
	end

	-- Magnet box
	local body = Instance.new("Frame")
	body.Name = "Body"
	body.AnchorPoint = Vector2.new(0, 0.5)
	body.Position = UDim2.new(0, 0, 0.5, 0)
	body.Size = UDim2.fromOffset(6, 9)
	body.BorderSizePixel = 0
	body.ZIndex = 12
	body.Parent = icon
	shadow(body)
	table.insert(muteIconParts, body)

	-- Cone: the left half of a diamond, tip tucked behind the box, wide edge facing right
	local coneClip = Instance.new("Frame")
	coneClip.Name = "ConeClip"
	coneClip.AnchorPoint = Vector2.new(0, 0.5)
	coneClip.Position = UDim2.new(0, 3, 0.5, 0)
	coneClip.Size = UDim2.fromOffset(9, 20)
	coneClip.BackgroundTransparency = 1
	coneClip.ClipsDescendants = true
	coneClip.ZIndex = 11
	coneClip.Parent = icon
	local cone = Instance.new("Frame")
	cone.Name = "Cone"
	cone.AnchorPoint = Vector2.new(0.5, 0.5)
	cone.Position = UDim2.new(1, 0, 0.5, 0)
	cone.Size = UDim2.fromOffset(13, 13)
	cone.Rotation = 45
	cone.BorderSizePixel = 0
	cone.ZIndex = 11
	cone.Parent = coneClip
	table.insert(muteIconParts, cone)

	-- Sound waves: two arcs drawn as parentheses in the printed face
	for i, sizePx in { 15, 22 } do
		local wave = Instance.new("TextLabel")
		wave.Name = `Wave{i}`
		wave.AnchorPoint = Vector2.new(0, 0.5)
		wave.Position = UDim2.new(0, 12 + (i - 1) * 5, 0.5, -1)
		wave.Size = UDim2.fromOffset(8, 22)
		wave.BackgroundTransparency = 1
		wave.Font = Theme.Font.Printed
		wave.TextSize = sizePx
		wave.Text = ")"
		wave.TextStrokeColor3 = Theme.Color.Soot
		wave.TextStrokeTransparency = 0.55
		wave.ZIndex = 12
		wave.Parent = icon
		table.insert(muteIconParts, wave)
		table.insert(muteIconWaves, wave)
	end

	-- Muted: a strike line across the speaker
	local strike = Instance.new("Frame")
	strike.Name = "MutedStrike"
	strike.AnchorPoint = Vector2.new(0.5, 0.5)
	strike.Position = UDim2.fromScale(0.45, 0.5)
	strike.Size = UDim2.fromOffset(28, 2)
	strike.Rotation = -40
	strike.BackgroundColor3 = Theme.Color.BloodBright
	strike.BorderSizePixel = 0
	strike.Visible = false
	strike.ZIndex = 13
	strike.Parent = icon
	shadow(strike)
	muteIconStrike = strike

	local iconScale = Instance.new("UIScale")
	iconScale.Parent = icon
	btn.MouseEnter:Connect(function()
		iconScale.Scale = 1.12
	end)
	btn.MouseLeave:Connect(function()
		iconScale.Scale = 1
	end)
	btn.MouseButton1Click:Connect(function()
		local nowMuted = AtmosphereAudioController:ToggleMute()
		if not nowMuted then
			AtmosphereAudioController:PlayUiClick()
		end
	end)

	refreshMuteUi()

	-- The language toggle lives on the title menu and has no change signal; poll cheaply to relabel
	task.spawn(function()
		local lastLocale = i18n.GetLocale()
		while gui.Parent do
			task.wait(0.5)
			local locale = i18n.GetLocale()
			if locale ~= lastLocale then
				lastLocale = locale
				refreshMuteUi()
			end
		end
	end)
end

local function applyCueDsp(sound: Sound, cfg: AudioConfig.AudioCueDefinition?)
	if not cfg then
		return
	end
	if cfg.TimePosition and cfg.TimePosition > 0 then
		sound.TimePosition = cfg.TimePosition
	end
	if cfg.PitchOctave and math.abs(cfg.PitchOctave - 1.0) > 0.005 then
		local pShift = Instance.new("PitchShiftSoundEffect")
		pShift.Name = "CuePitchShift"
		pShift.Octave = cfg.PitchOctave
		pShift.Priority = 3
		pShift.Parent = sound
	end
	if cfg.EqLow ~= nil or cfg.EqMid ~= nil or cfg.EqHigh ~= nil then
		local eq = Instance.new("EqualizerSoundEffect")
		eq.Name = "CueEQ"
		eq.LowGain = cfg.EqLow or 0
		eq.MidGain = cfg.EqMid or 0
		eq.HighGain = cfg.EqHigh or 0
		eq.Priority = 2
		eq.Parent = sound
	end
	if cfg.Id == "SfxRelicReceive" then
		local rev = Instance.new("ReverbSoundEffect")
		rev.Name = "RelicChimeReverb"
		rev.DecayTime = 2.4
		rev.Density = 0.78
		rev.Diffusion = 0.90
		rev.DryLevel = 0
		rev.WetLevel = -10
		rev.Priority = 1
		rev.Parent = sound
	elseif cfg.Id == "SfxPrankGhostGiggle" then
		local rev = Instance.new("ReverbSoundEffect")
		rev.Name = "PrankGhostReverb"
		rev.DecayTime = 2.6
		rev.Density = 0.85
		rev.Diffusion = 0.88
		rev.DryLevel = 0
		rev.WetLevel = -8
		rev.Priority = 1
		rev.Parent = sound
	end
end

local function createConfiguredSound(cueId: string, parent: Instance): Sound?
	local bankFolder = SoundService:FindFirstChild("MoonMartAudio")
	local template = if bankFolder then bankFolder:FindFirstChild(cueId) else nil
	local cfg = AudioConfig[cueId]
	if template and template:IsA("Sound") then
		local clone = template:Clone()
		if cfg then
			if cfg.RollOffMode then
				clone.RollOffMode = cfg.RollOffMode
			end
			if audioGroups[cfg.Group] then
				clone.SoundGroup = audioGroups[cfg.Group]
			end
		end
		clone.Parent = parent
		return clone
	end

	if not cfg then
		return nil
	end
	local s = Instance.new("Sound")
	s.Name = cueId
	s.SoundId = cfg.AssetId
	s.Volume = cfg.Volume
	s.Looped = cfg.Looped
	s.PlaybackSpeed = cfg.PlaybackSpeed
	s.RollOffMinDistance = cfg.RollOffMin
	s.RollOffMaxDistance = cfg.RollOffMax
	if cfg.RollOffMode then
		s.RollOffMode = cfg.RollOffMode
	end
	if audioGroups[cfg.Group] then
		s.SoundGroup = audioGroups[cfg.Group]
	end
	applyCueDsp(s, cfg)
	s.Parent = parent
	return s
end

local function createSpatialEmitter(name: string, pos: Vector3, cueId: string, autoPlay: boolean): Sound?
	if not clientAudioFolder then
		return nil
	end
	local part = Instance.new("Part")
	part.Name = name
	part.Size = Vector3.new(1, 1, 1)
	part.Position = pos
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Parent = clientAudioFolder

	local sound = createConfiguredSound(cueId, part)
	if sound and autoPlay then
		sound:Play()
	end
	return sound
end

local function computeEffectiveTensionTarget(): (number, number)
	if currentLightMode == "Outage" then
		return 0, 1.0
	elseif currentLightMode == "Red" then
		return 0.42, 1.15
	elseif currentLightMode == "Blue" then
		return 0.32, 0.82
	end
	-- Escalating eerie bed across 00:00..05:00, peaking around 03:00
	if currentShiftHour == 3 then
		return 0.22, 0.94
	elseif currentShiftHour >= 4 then
		return 0.16, 0.98
	elseif currentShiftHour >= 1 then
		return 0.09, 0.96
	end
	return 0, 1.0
end

local function fadeTensionLoop(targetVol: number, targetSpeed: number)
	if not loopTension then
		return
	end
	if tensionTween then
		tensionTween:Cancel()
		tensionTween = nil
	end
	loopTension.PlaybackSpeed = targetSpeed
	if targetVol > 0 and not loopTension.IsPlaying then
		loopTension.Volume = 0
		loopTension:Play()
	end
	local tw = TweenService:Create(loopTension, TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		Volume = targetVol,
	})
	tensionTween = tw
	if targetVol <= 0 then
		tw.Completed:Connect(function(playbackState)
			if playbackState == Enum.PlaybackState.Completed and loopTension and loopTension.Volume <= 0.01 then
				loopTension:Stop()
			end
		end)
	end
	tw:Play()
end

local function fadeBgmSound(snd: Sound?, targetVol: number, targetSpeed: number, slotKey: string)
	if not snd then
		return
	end
	if bgmTweens[slotKey] then
		bgmTweens[slotKey]:Cancel()
		bgmTweens[slotKey] = nil
	end
	snd.PlaybackSpeed = targetSpeed
	if targetVol > 0 and not snd.IsPlaying then
		snd.Volume = 0
		snd:Play()
	end
	local tw = TweenService:Create(snd, TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		Volume = targetVol,
	})
	bgmTweens[slotKey] = tw
	if targetVol <= 0 then
		tw.Completed:Connect(function(playbackState)
			if playbackState == Enum.PlaybackState.Completed and snd.Volume <= 0.01 then
				snd:Stop()
			end
		end)
	end
	tw:Play()
end

local function setAcEmittersTarget(targetVol: number, targetSpeed: number)
	local powerOut = currentLightMode == "Outage" or workspace:GetAttribute("StorePowerOut") == true
	for i, snd in ipairs(emitterAcUnits) do
		fadeBgmSound(snd, if powerOut then 0 else targetVol, targetSpeed, "AcUnit_" .. tostring(i))
	end
	for _, acModel in ipairs(CollectionService:GetTagged("StoreAC")) do
		local led = acModel:FindFirstChild("AcPowerLed", true)
		if led and led:IsA("BasePart") then
			if powerOut or targetVol <= 0 then
				led.Material = Enum.Material.SmoothPlastic
				led.Color = Color3.fromRGB(38, 42, 40)
			else
				led.Material = Enum.Material.Neon
				led.Color = Color3.fromRGB(85, 255, 145)
			end
		end
	end
end

local syncStoreRadioState: () -> ()

local function updateBgmState()
	if storyMusicOverride then
		fadeBgmSound(loopBgmLobby, 0, 1.0, "Lobby")
		fadeBgmSound(loopBgmShift, 0, 1.0, "Shift")
		setAcEmittersTarget(0, 0.78)
		syncStoreRadioState()
		return
	end
	local isShiftPhase = currentShiftPhase == "PreShift"
		or currentShiftPhase == "ActiveShift"
		or currentShiftPhase == "IntroOrTutorial"
	if isShiftPhase then
		local shiftVol = if currentLightMode == "Outage"
			then 0.18
			elseif currentShiftHour >= 3 then 0.34
			else 0.24
		local shiftSpd = if currentShiftHour >= 3 then 0.96 else 1.0
		fadeBgmSound(loopBgmLobby, 0, 1.0, "Lobby")
		if currentStrikeLevel >= 1 then
			-- Horror shift BGM rises after the first rule violation; AC hum steps back.
			fadeBgmSound(loopBgmShift, shiftVol, shiftSpd, "Shift")
			setAcEmittersTarget(0, 0.78)
		else
			fadeBgmSound(loopBgmShift, 0, 1.0, "Shift")
			local acVol = if currentLightMode == "Outage" then 0 else 0.34
			setAcEmittersTarget(acVol, 0.78)
		end
	else
		fadeBgmSound(loopBgmShift, 0, 1.0, "Shift")
		setAcEmittersTarget(0, 0.78)
		fadeBgmSound(loopBgmLobby, 0.36, 1.0, "Lobby")
	end
	syncStoreRadioState()
end

syncStoreRadioState = function()
	if not emitterStoreRadio then
		return
	end
	local isShiftPhase = currentShiftPhase == "PreShift"
		or currentShiftPhase == "ActiveShift"
		or currentShiftPhase == "IntroOrTutorial"
	local playing = workspace:GetAttribute("StoreRadioPlaying") == true
	local assetId = tostring(workspace:GetAttribute("StoreRadioAssetId") or "")
	local rawVol = tonumber(workspace:GetAttribute("StoreRadioVolume")) or 0.5
	local powerOut = currentLightMode == "Outage" or workspace:GetAttribute("StorePowerOut") == true

	if not isShiftPhase or storyMusicOverride or not playing or assetId == "" or currentStrikeLevel >= 1 or powerOut then
		radioLoadToken += 1
		if emitterStoreRadio.IsPlaying then
			emitterStoreRadio:Stop()
		end
		emitterStoreRadio.Volume = 0
		return
	end

	local targetVol = math.clamp(rawVol, 0, 1) * 0.72
	if emitterStoreRadio.SoundId ~= assetId then
		radioLoadToken += 1
		local myToken = radioLoadToken
		emitterStoreRadio:Stop()
		emitterStoreRadio.SoundId = assetId
		emitterStoreRadio.Volume = targetVol
		emitterStoreRadio:SetAttribute("LoadStatus", "Loading")
		task.spawn(function()
			local deadline = os.clock() + 5.0
			while radioLoadToken == myToken and not emitterStoreRadio.IsLoaded and os.clock() < deadline do
				task.wait(0.1)
			end
			if radioLoadToken ~= myToken or not emitterStoreRadio.Parent then
				return
			end
			if emitterStoreRadio.IsLoaded and emitterStoreRadio.TimeLength > 0 then
				emitterStoreRadio:SetAttribute("LoadStatus", "Ready")
				emitterStoreRadio:Play()
			else
				emitterStoreRadio:SetAttribute("LoadStatus", "Failed")
			end
		end)
	else
		emitterStoreRadio.Volume = targetVol
		if not emitterStoreRadio.IsPlaying and emitterStoreRadio:GetAttribute("LoadStatus") ~= "Failed" then
			emitterStoreRadio:Play()
		end
	end
end

local function updateHeartbeatState(playStrike3Stinger: boolean?)
	if not loopHeartbeat then
		return
	end
	if currentStrikeLevel >= 3 then
		if loopHeartbeat.IsPlaying then
			loopHeartbeat:Stop()
		end
		if playStrike3Stinger then
			AtmosphereAudioController:PlaySfx("SfxHorrorStinger", nil, 1.0, 2.8)
		end
	elseif currentStrikeLevel == 2 then
		loopHeartbeat.Volume = 0.92 + 0.46 * strikeHemorrhageBoost
		loopHeartbeat.PlaybackSpeed = 1.18 + 0.20 * strikeHemorrhageBoost
		if not loopHeartbeat.IsPlaying then
			loopHeartbeat:Play()
		end
	elseif currentStrikeLevel == 1 then
		loopHeartbeat.Volume = 0.52 + 0.53 * strikeHemorrhageBoost
		loopHeartbeat.PlaybackSpeed = 0.88 + 0.20 * strikeHemorrhageBoost
		if not loopHeartbeat.IsPlaying then
			loopHeartbeat:Play()
		end
	elseif currentLightMode == "Red" or currentLightMode == "Outage" then
		loopHeartbeat.Volume = 0.55
		loopHeartbeat.PlaybackSpeed = 1.02
		if not loopHeartbeat.IsPlaying then
			loopHeartbeat:Play()
		end
	else
		if loopHeartbeat.IsPlaying then
			loopHeartbeat:Stop()
		end
	end
end

local function isHiddenInNakedEye(inst: Instance): boolean
	local cur: Instance? = inst
	while cur and cur ~= workspace do
		if cur:GetAttribute(Constants.Attributes.IsHiddenInNakedEye) == true then
			return true
		end
		cur = cur.Parent
	end
	for _, desc in ipairs(inst:GetDescendants()) do
		if desc:GetAttribute(Constants.Attributes.IsHiddenInNakedEye) == true then
			return true
		end
	end
	return false
end

local function clearTaskHighlight(target: Instance)
	local entry = taskHighlights[target]
	if entry then
		entry.Token = -1
		if entry.Highlight and entry.Highlight.Parent then
			entry.Highlight:Destroy()
		end
		taskHighlights[target] = nil
	end
	local orphan = target:FindFirstChild("MoonMartTaskGuideHighlight")
	if orphan and orphan:IsA("Highlight") then
		orphan:Destroy()
	end
end

local function clearTagHighlights(tagName: string)
	for _, inst in ipairs(CollectionService:GetTagged(tagName)) do
		clearTaskHighlight(inst)
	end
end

local function clearAllTaskHighlights()
	for target, entry in pairs(taskHighlights) do
		entry.Token = -1
		if entry.Highlight and entry.Highlight.Parent then
			entry.Highlight:Destroy()
		end
		taskHighlights[target] = nil
	end
end

local function flashTaskHighlight(target: Instance, color: Color3, durationSec: number?)
	if not target.Parent or isHiddenInNakedEye(target) then
		return
	end
	clearTaskHighlight(target)
	taskHighlightSeq += 1
	local myToken = taskHighlightSeq
	local dur = durationSec or 12

	local hl = Instance.new("Highlight")
	hl.Name = "MoonMartTaskGuideHighlight"
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.FillColor = color
	hl.OutlineColor = color:Lerp(Color3.new(1, 1, 1), 0.35)
	hl.FillTransparency = 0.65
	hl.OutlineTransparency = 0.12
	hl.Parent = target
	taskHighlights[target] = {
		Highlight = hl,
		Token = myToken,
	}

	task.spawn(function()
		local elapsed = 0
		while elapsed < dur do
			local rec = taskHighlights[target]
			if not rec or rec.Token ~= myToken or not target.Parent or not hl.Parent or isHiddenInNakedEye(target) then
				break
			end
			local wave = 0.5 + 0.5 * math.sin(elapsed * 5.2)
			hl.FillTransparency = 0.60 + wave * 0.26
			hl.OutlineTransparency = 0.08 + wave * 0.38
			local step = task.wait(0.08)
			elapsed += step
		end
		local rec = taskHighlights[target]
		if rec and rec.Token == myToken then
			clearTaskHighlight(target)
		elseif hl.Parent then
			hl:Destroy()
		end
	end)
end

local function setupAudioRig()
	ensureSoundGroupsAndDsp()
	applyMixVolumes()

	local oldFolder = workspace:FindFirstChild("MoonMartClientAudio")
	if oldFolder then
		oldFolder:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "MoonMartClientAudio"
	folder.Parent = workspace
	clientAudioFolder = folder

	emitterHumAisles = createSpatialEmitter("Emitter_FluorescentHum_Aisles", Vector3.new(3.5, 11.5, 8.0), "AmbFluorescentHum", true)
	emitterHumCounter = createSpatialEmitter("Emitter_FluorescentHum_Counter", Vector3.new(10.0, 11.5, 40.0), "AmbFluorescentHum", true)
	if emitterHumAisles then
		humOrigVol = emitterHumAisles.Volume
	end
	emitterFreezer = createSpatialEmitter("Emitter_FreezerDrone", Vector3.new(3.3, 4.5, -16.5), "AmbFreezerDrone", true)
	if emitterFreezer then
		freezerOrigVol = emitterFreezer.Volume
	end
	createSpatialEmitter("Emitter_NightCrickets_FrontDoor", Vector3.new(34.0, 5.0, 30.0), "AmbNightCrickets", true)
	createSpatialEmitter("Emitter_NightCrickets_BackAlley", Vector3.new(-42.0, 5.0, -5.0), "AmbNightCrickets", true)
	-- StockroomLureVoice (Rule 13): eerie overlapping whispers right behind Door_Stockroom + hollow concrete echo deep inside
	emitterStockVoice = createSpatialEmitter("Emitter_StockroomVoice", Vector3.new(-13.5, 4.6, -34.0), "SfxStockroomVoice", false)
	if emitterStockVoice then
		stockVoiceOrigVol = emitterStockVoice.Volume
		local eq = Instance.new("EqualizerSoundEffect")
		eq.Name = "BehindDoorMuffleEQ"
		eq.LowGain = 2.0
		eq.MidGain = 1.5
		eq.HighGain = -4.5
		eq.Parent = emitterStockVoice
		local rev = Instance.new("ReverbSoundEffect")
		rev.Name = "StockroomConcreteReverb"
		rev.DecayTime = 2.4
		rev.Density = 0.85
		rev.Diffusion = 0.85
		rev.DryLevel = 0
		rev.WetLevel = -7
		rev.Parent = emitterStockVoice
	end
	emitterStockEcho = createSpatialEmitter("Emitter_StockroomEcho", Vector3.new(3.5, 5.5, -36.0), "SfxStockroomEcho", false)
	if emitterStockEcho then
		stockEchoOrigVol = emitterStockEcho.Volume
		local eq = Instance.new("EqualizerSoundEffect")
		eq.Name = "DeepStockroomEQ"
		eq.LowGain = 3.0
		eq.MidGain = 0.5
		eq.HighGain = -6.0
		eq.Parent = emitterStockEcho
		local rev = Instance.new("ReverbSoundEffect")
		rev.Name = "DeepStockroomReverb"
		rev.DecayTime = 3.0
		rev.Density = 0.9
		rev.Diffusion = 0.9
		rev.DryLevel = -2
		rev.WetLevel = -5
		rev.Parent = emitterStockEcho
	end
	emitterMicrowaveHum = createSpatialEmitter("Emitter_MicrowaveHum", Vector3.new(13.8, 4.1, 48.0), "SfxMicrowaveHum", false)

	-- 2D dynamic loops explicitly routed into MoonMartHorror / MoonMartBgm SoundGroups
	for _, oldName in ipairs({ "ClientTensionLoop", "ClientHeartbeatLoop", "ClientGlassesStaticLoop", "ClientCctvStaticLoop", "ClientBgmLobbyLoop", "ClientBgmShiftLoop", "ClientStoreAcHumLoop" }) do
		local old = SoundService:FindFirstChild(oldName)
		if old then
			old:Destroy()
		end
	end

	local horrorGroup = audioGroups.Horror
	local bgmGroup = audioGroups.Bgm
	local ambGroup = audioGroups.Ambience

	loopBgmLobby = createConfiguredSound("BgmLobby", SoundService)
	if loopBgmLobby then
		loopBgmLobby.Name = "ClientBgmLobbyLoop"
		loopBgmLobby.Looped = true
		loopBgmLobby.Volume = 0
		if bgmGroup then
			loopBgmLobby.SoundGroup = bgmGroup
		end
	end

	loopBgmShift = createConfiguredSound("BgmShift", SoundService)
	if loopBgmShift then
		loopBgmShift.Name = "ClientBgmShiftLoop"
		loopBgmShift.Looped = true
		loopBgmShift.Volume = 0
		if bgmGroup then
			loopBgmShift.SoundGroup = bgmGroup
		end
	end

	table.clear(emitterAcUnits)
	local acPositions: { Vector3 } = {}
	for _, acModel in ipairs(CollectionService:GetTagged("StoreAC")) do
		local attrPos = acModel:GetAttribute("WorldPos")
		if typeof(attrPos) == "Vector3" then
			table.insert(acPositions, attrPos)
		else
			local cf = if acModel:IsA("Model") then acModel:GetPivot() elseif acModel:IsA("BasePart") then acModel.CFrame else nil
			if cf and cf.Position.Magnitude > 0.5 then
				table.insert(acPositions, cf.Position)
			end
		end
	end
	if #acPositions < 2 then
		acPositions = { Vector3.new(-16.12, 11.55, -5.8), Vector3.new(-16.12, 11.55, 41.2) }
	end
	for idx, pos in ipairs(acPositions) do
		local em = createSpatialEmitter("Emitter_StoreAC_" .. tostring(idx), pos, "AmbStoreAcHum", false)
		if em then
			em.Volume = 0
			table.insert(emitterAcUnits, em)
		end
	end

	local radioAnchor = Instance.new("Part")
	radioAnchor.Name = "Emitter_StoreRadio"
	radioAnchor.Anchored = true
	radioAnchor.CanCollide = false
	radioAnchor.CanQuery = false
	radioAnchor.CanTouch = false
	radioAnchor.Transparency = 1
	radioAnchor.Size = Vector3.new(0.4, 0.4, 0.4)
	radioAnchor.Position = Vector3.new(25.35, 3.9, 43.15)
	radioAnchor.Parent = folder
	local radioSound = Instance.new("Sound")
	radioSound.Name = "StoreRadioSound"
	radioSound.Looped = true
	radioSound.Volume = 0
	radioSound.RollOffMinDistance = 12
	radioSound.RollOffMaxDistance = 85
	radioSound.RollOffMode = Enum.RollOffMode.InverseTapered
	if bgmGroup then
		radioSound.SoundGroup = bgmGroup
	end
	radioSound.Parent = radioAnchor
	emitterStoreRadio = radioSound

	loopTension = createConfiguredSound("AmbHorrorTension", SoundService)
	if loopTension then
		loopTension.Name = "ClientTensionLoop"
		loopTension.Volume = 0
		if horrorGroup then
			loopTension.SoundGroup = horrorGroup
		end
	end

	loopHeartbeat = createConfiguredSound("AmbHeartbeat", SoundService)
	if loopHeartbeat then
		loopHeartbeat.Name = "ClientHeartbeatLoop"
		loopHeartbeat.Volume = 0
		if horrorGroup then
			loopHeartbeat.SoundGroup = horrorGroup
		end
	end

	loopGlassesStatic = createConfiguredSound("SfxCctvStatic", SoundService)
	if loopGlassesStatic then
		loopGlassesStatic.Name = "ClientGlassesStaticLoop"
		loopGlassesStatic.Volume = 0
		if horrorGroup then
			loopGlassesStatic.SoundGroup = horrorGroup
		end
	end

	loopCctvStatic = createConfiguredSound("SfxCctvStatic", SoundService)
	if loopCctvStatic then
		loopCctvStatic.Name = "ClientCctvStaticLoop"
		loopCctvStatic.Volume = 0
		if horrorGroup then
			loopCctvStatic.SoundGroup = horrorGroup
		end
	end
end

local function refreshColorGrading()
	ensureLightingEffects()
	local cc = moodCC
	local blur = strainBlur
	if not cc or not blur then
		return
	end

	local tint = Color3.fromRGB(246, 248, 255)
	local saturation = -0.06
	local contrast = 0.06
	local brightness = 0

	if currentLightMode == "Blue" then
		tint = Color3.fromRGB(130, 185, 255)
		contrast = 0.12
		brightness = -0.05
	elseif currentLightMode == "Red" then
		tint = Color3.fromRGB(255, 110, 115)
		contrast = 0.18
		brightness = -0.06
	elseif currentLightMode == "Outage" then
		brightness = -0.08
		contrast = 0.18
		saturation = -0.35
		tint = Color3.fromRGB(172, 184, 208)
	end

	if isGlassesActive then
		tint = tint:Lerp(Color3.fromRGB(175, 135, 255), 0.55)
		contrast += 0.12
		saturation += 0.25
	end

	if currentStrikeLevel >= 1 then
		local desatPenalty: number
		local contrastBoost: number
		if currentStrikeLevel == 1 then
			desatPenalty = 0.12 + 0.12 * strikeHemorrhageBoost
			contrastBoost = 0.06 + 0.04 * strikeHemorrhageBoost
		elseif currentStrikeLevel == 2 then
			desatPenalty = 0.28 + 0.16 * strikeHemorrhageBoost
			contrastBoost = 0.12 + 0.05 * strikeHemorrhageBoost
		else
			desatPenalty = 0.68
			contrastBoost = 0.22
		end
		if currentLightMode == "Blue" or currentLightMode == "Red" or isGlassesActive then
			local maxCap = if currentStrikeLevel >= 3 then 0.26 elseif currentStrikeLevel == 2 then 0.18 else 0.12
			desatPenalty = math.min(desatPenalty, maxCap)
		end
		saturation -= desatPenalty
		contrast += contrastBoost
	end

	cc.TintColor = tint
	cc.Saturation = saturation
	cc.Contrast = contrast
	cc.Brightness = brightness
	local rawBlur = if isGlassesActive and glassesStrainRatio > 0.65 then (glassesStrainRatio - 0.65) * 28 else 0
	blur.Size = if lowDetailEnabled then rawBlur * 0.45 else rawBlur
end

local function cacheLightInstance(lightObj: Light)
	if originalLightColors[lightObj] == nil then
		local authoredEnabled = lightObj:GetAttribute("StoreLightDefaultEnabled")
		originalLightColors[lightObj] = {
			Color = lightObj.Color,
			Brightness = lightObj.Brightness,
			Enabled = if typeof(authoredEnabled) == "boolean" then authoredEnabled else lightObj.Enabled,
		}
	end
end

local ZONE_LIGHTS_ON_ATTR = "ZoneLightsOn" -- set by StoreDutyService's zone light switches (false = switched off)

-- Applies the light mode to one StoreLight. Normal mode keeps the zone's switch state, so restoring after an
-- outage or red light no longer turns a switched-off zone back on.
local function applyStoreLightMode(lightContainer: Instance, mode: LightMode)
	local zoneOn = lightContainer:GetAttribute(ZONE_LIGHTS_ON_ATTR) ~= false
	for _, child in ipairs(lightContainer:GetDescendants()) do
		if child:IsA("Light") then
			cacheLightInstance(child)
			local orig = originalLightColors[child]
			if mode == "Outage" then
				child.Enabled = false
			elseif mode == "Blue" then
				child.Enabled = orig.Enabled and zoneOn
				child.Color = Color3.fromRGB(70, 155, 255)
				child.Brightness = orig.Brightness * 1.15
			elseif mode == "Red" then
				child.Enabled = orig.Enabled and zoneOn
				child.Color = Color3.fromRGB(255, 55, 60)
				child.Brightness = orig.Brightness * 1.15
			else
				child.Enabled = orig.Enabled and zoneOn
				child.Color = orig.Color
				child.Brightness = orig.Brightness
			end
		end
	end
end

function AtmosphereAudioController:Init(_registry: ServiceRegistry)
end

function AtmosphereAudioController:Start()
	ensureLightingEffects()
	ShaderPreset.Init()
	setupAudioRig()
	buildMuteButtonUi()

	local function applySettingsState(s: SettingsPanel.SettingsState)
		local prevLowDetail = lowDetailEnabled
		settingsMasterVol = s.MasterVolume
		settingsAmbienceVol = s.AmbienceVolume
		settingsSfxVol = s.SfxVolume
		isMuted = s.Muted
		shaderQuality = s.ShaderQuality
		lowDetailEnabled = s.LowDetail
		reduceFlashingEnabled = s.ReduceFlashing == true
		brightModeEnabled = s.BrightMode
		shadowsEnabled = s.ShadowsEnabled ~= false
		applyMixVolumes()
		refreshMuteUi()
		applyGraphicsSettings()
		if prevLowDetail ~= lowDetailEnabled then
			refreshColorGrading()
		end
	end
	applySettingsState(SettingsPanel.GetState())
	SettingsPanel.OnChanged(applySettingsState)
	HudLayoutStore.OnChanged(function()
		applyMuteButtonLayout()
	end)

	for _, lightContainer in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
		for _, child in ipairs(lightContainer:GetDescendants()) do
			if child:IsA("Light") then
				cacheLightInstance(child)
			end
		end
	end

	-- Zone light switches: re-apply the current mode to a StoreLight whenever its zone is switched on/off
	local function bindZoneSwitchState(lightContainer: Instance)
		if lightContainer:GetAttribute("BoundZoneLightsClient") then
			return
		end
		lightContainer:SetAttribute("BoundZoneLightsClient", true)
		lightContainer:GetAttributeChangedSignal(ZONE_LIGHTS_ON_ATTR):Connect(function()
			applyStoreLightMode(lightContainer, currentLightMode)
		end)
		if lightContainer:GetAttribute(ZONE_LIGHTS_ON_ATTR) == false then
			applyStoreLightMode(lightContainer, currentLightMode)
		end
	end
	for _, lightContainer in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
		bindZoneSwitchState(lightContainer)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.StoreLight):Connect(bindZoneSwitchState)

	-- Ambient intermittent dying-ballast fluorescent sputter for any StoreLight tagged AmbientFlicker = "BallastSputter"
	-- (e.g., East Stockroom warehouse lamp + its cage bulb). Automatically pauses during Outage/Red/Blue or when switched off.
	local function setBallastGroupLevel(containers: { Instance }, level: number)
		for _, container in ipairs(containers) do
			if container.Parent and container:GetAttribute(ZONE_LIGHTS_ON_ATTR) ~= false and currentLightMode == "Normal" then
				for _, child in ipairs(container:GetDescendants()) do
					if child:IsA("Light") then
						cacheLightInstance(child)
						local orig = originalLightColors[child]
						if level <= 0.01 then
							child.Enabled = false
						else
							child.Enabled = orig.Enabled
							child.Color = orig.Color
							child.Brightness = orig.Brightness * level
						end
					end
				end
				if container:IsA("BasePart") and container:GetAttribute("FlickerTube") == true then
					local litCol = container:GetAttribute("FlickerLitColor")
					if typeof(litCol) ~= "Color3" then
						litCol = container.Color
						container:SetAttribute("FlickerLitColor", litCol)
					end
					if level <= 0.05 then
						container.Material = Enum.Material.SmoothPlastic
						container.Color = Color3.fromRGB(58, 62, 66)
					elseif level < 0.7 then
						container.Material = Enum.Material.Neon
						container.Color = (litCol :: Color3):Lerp(Color3.fromRGB(70, 76, 80), 0.55)
					else
						container.Material = Enum.Material.Neon
						container.Color = litCol :: Color3
					end
				end
			end
		end
	end

	task.spawn(function()
		local rng = Random.new()
		while true do
			task.wait(rng:NextNumber(4.2, 9.6))
			-- Reduce Flashing (docs/19 #8): no sputter at all, the lamps stay steadily lit
			if currentLightMode ~= "Normal" or reduceFlashingEnabled then
				continue
			end
			local targets: { Instance } = {}
			for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
				if inst:GetAttribute("AmbientFlicker") == "BallastSputter"
					and inst:GetAttribute(ZONE_LIGHTS_ON_ATTR) ~= false then
					table.insert(targets, inst)
				end
			end
			if #targets == 0 then
				continue
			end
			-- 2 to 4 rapid ballast sputters
			local sputters = rng:NextInteger(2, 4)
			-- (switching Reduce Flashing on mid-sputter breaks out; the final restore below relights the lamps)
			for _ = 1, sputters do
				if currentLightMode ~= "Normal" or reduceFlashingEnabled then break end
				setBallastGroupLevel(targets, if rng:NextNumber() < 0.65 then 0 else 0.22)
				task.wait(rng:NextNumber(0.04, 0.09))
				if currentLightMode ~= "Normal" or reduceFlashingEnabled then break end
				setBallastGroupLevel(targets, rng:NextNumber(0.65, 1.0))
				task.wait(rng:NextNumber(0.05, 0.12))
			end
			-- ~65% chance of an eerie dark pause before snapping back on
			if currentLightMode == "Normal" and not reduceFlashingEnabled and rng:NextNumber() < 0.65 then
				setBallastGroupLevel(targets, 0)
				task.wait(rng:NextNumber(0.55, 1.45))
				if currentLightMode == "Normal" and not reduceFlashingEnabled then
					setBallastGroupLevel(targets, 0.35)
					task.wait(0.06)
					setBallastGroupLevel(targets, 0)
					task.wait(0.07)
				end
			end
			if currentLightMode == "Normal" then
				setBallastGroupLevel(targets, 1.0)
			end
		end
	end)

	workspace.DescendantAdded:Connect(function(desc: Instance)
		if desc.Name == "DynamicStoreHazards" or (desc.Parent and desc.Parent.Name == "DynamicStoreHazards") then
			task.defer(function()
				if desc.Parent and self.SetGlassesVision then
					self:SetGlassesVision(isGlassesActive)
				end
			end)
		end
		if (desc:IsA("Model") or desc:IsA("BasePart"))
			and desc.Parent
			and (desc.Parent.Name == "DynamicStoreHazards" or desc.Parent.Name == "PersistentStoreTrash")
		then
			desc:GetAttributeChangedSignal(Constants.Attributes.IsHiddenInNakedEye):Connect(function()
				if isHiddenInNakedEye(desc) then
					clearTaskHighlight(desc)
				end
			end)
			task.spawn(function()
				task.wait(0.15)
				if not desc.Parent or currentShiftPhase ~= "ActiveShift" or isHiddenInNakedEye(desc) then
					return
				end
				-- cast actors (the delivery driver, the false knocker) and the truck aren't chores; outlining the
				-- knocker through the back door would give it away (docs/14 §2)
				if desc:GetAttribute(Constants.Attributes.NpcId) ~= nil or string.find(desc.Name, "Delivery", 1, true) then
					return
				end
				local hlCol = if desc.Parent.Name == "DynamicStoreHazards" and desc:GetAttribute(Constants.Attributes.DutyId) == "CleanSpill"
					then Color3.fromRGB(95, 210, 255)
					else Color3.fromRGB(255, 195, 85)
				flashTaskHighlight(desc, hlCol, 12)
			end)
		end
	end)

	local function bindShelfHighlight(shelf: Instance)
		if shelf:GetAttribute("BoundShelfHl") then
			return
		end
		shelf:SetAttribute("BoundShelfHl", true)
		lastShelfPct[shelf] = tonumber(shelf:GetAttribute("ShelfStockPct")) or 100
		shelf:GetAttributeChangedSignal("ShelfStockPct"):Connect(function()
			local prev = lastShelfPct[shelf] or 100
			local cur = tonumber(shelf:GetAttribute("ShelfStockPct")) or 100
			lastShelfPct[shelf] = cur
			if cur <= 35 and prev > 35 and currentShiftPhase == "ActiveShift" then
				flashTaskHighlight(shelf, Color3.fromRGB(255, 170, 70), 12)
			elseif cur > 35 then
				clearTaskHighlight(shelf)
			end
		end)
	end

	for _, shelf in ipairs(CollectionService:GetTagged(Constants.Tags.ShelfRestock)) do
		bindShelfHighlight(shelf)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.ShelfRestock):Connect(bindShelfHighlight)

	Remotes.GetEvent("Shift", "DocUnlockSync").OnClientEvent:Connect(function(data: { [string]: any })
		if type(data) ~= "table" then
			return
		end
		if data.TodoUnlocked == true then
			clearTagHighlights(Constants.Tags.TodoPickup)
		end
		if data.RulesUnlocked == true then
			clearTagHighlights(Constants.Tags.RulesPickup)
		end
	end)

	local function syncLocalUniformLockerPrompts()
		local worn = localPlayer:GetAttribute(Constants.Attributes.WearingUniform) == true
		for _, locker in ipairs(CollectionService:GetTagged(Constants.Tags.UniformLocker)) do
			for _, desc in ipairs(locker:GetDescendants()) do
				if desc:IsA("ProximityPrompt") then
					desc.Enabled = not worn
				end
			end
		end
	end

	local function bindUniformLockerClient(locker: Instance)
		if locker:GetAttribute("BoundUniformClient") then
			return
		end
		locker:SetAttribute("BoundUniformClient", true)
		locker.DescendantAdded:Connect(function(desc: Instance)
			if desc:IsA("ProximityPrompt") then
				desc.Enabled = localPlayer:GetAttribute(Constants.Attributes.WearingUniform) ~= true
			end
		end)
	end

	for _, lk in ipairs(CollectionService:GetTagged(Constants.Tags.UniformLocker)) do
		bindUniformLockerClient(lk)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.UniformLocker):Connect(function(lk: Instance)
		bindUniformLockerClient(lk)
		syncLocalUniformLockerPrompts()
	end)
	syncLocalUniformLockerPrompts()

	localPlayer:GetAttributeChangedSignal(Constants.Attributes.WearingUniform):Connect(function()
		if localPlayer:GetAttribute(Constants.Attributes.WearingUniform) == true then
			clearTagHighlights(Constants.Tags.UniformLocker)
		end
		syncLocalUniformLockerPrompts()
	end)

	Remotes.GetEvent("Shift", "DirectorEventSync").OnClientEvent:Connect(function(eventData: { [string]: any })
		local evId = eventData.EventId
		local active = eventData.IsActive == true
		if evId == "PowerOutage" then
			self:SetLightMode(if active then "Outage" else "Normal")
			if active then
				for _, bp in ipairs(CollectionService:GetTagged(Constants.Tags.BreakerPanel)) do
					flashTaskHighlight(bp, Color3.fromRGB(255, 185, 65), 12)
				end
			else
				clearTagHighlights(Constants.Tags.BreakerPanel)
			end
		elseif evId == "BlueLightAnomaly" then
			self:SetLightMode(if active then "Blue" else "Normal")
		elseif evId == "RedLightStockRitual" then
			-- docs/19 9.1: the event id stays, but every red light is now the Shift Haunter hunt (no crate pads)
			self:SetLightMode(if active then "Red" else "Normal")
		elseif evId == "FreezerDoorSurge" then
			if active then
				for _, fr in ipairs(CollectionService:GetTagged(Constants.Tags.FreezerDoor)) do
					flashTaskHighlight(fr, Color3.fromRGB(110, 220, 255), 12)
				end
			else
				clearTagHighlights(Constants.Tags.FreezerDoor)
			end
		elseif evId == "PhantomPhoneRing" then
			if active then
				for _, ph in ipairs(CollectionService:GetTagged(Constants.Tags.StorePhone)) do
					flashTaskHighlight(ph, Color3.fromRGB(255, 110, 90), 28)
				end
			else
				clearTagHighlights(Constants.Tags.StorePhone)
			end
		elseif evId == "StockroomLureVoice" then
			self:SetStockroomVoiceActive(active)
		end
	end)

	Remotes.GetEvent("Shift", "RuleViolationFx").OnClientEvent:Connect(function(payload: unknown)
		if type(payload) ~= "table" then
			return
		end
		local data = payload :: { [string]: any }
		local mode = if data.Mode == "StoreWide" then "StoreWide" else "Personal"
		local duration = tonumber(data.Duration) or 5.0
		local offenderPos = if typeof(data.OffenderPos) == "Vector3" then data.OffenderPos :: Vector3 else nil
		local zoneId = if type(data.ZoneId) == "string" then data.ZoneId else nil
		local soundStrike = tonumber(data.SoundStrike)

		self:TriggerRuleLightFlicker(mode, offenderPos, zoneId, duration)
		if soundStrike and soundStrike >= 1 and soundStrike <= 2 then
			self:PlayRuleStrikeVoice(soundStrike)
		end
	end)

	Remotes.GetEvent("Shift", "GlassesToggle").OnClientEvent:Connect(function(active: unknown)
		self:SetGlassesVision(active == true)
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		local prevPhase = currentShiftPhase
		if type(state.Phase) == "string" then
			currentShiftPhase = state.Phase
		end
		if type(state.Hour) == "number" then
			self:SetShiftHour(state.Hour)
		end
		updateBgmState()
		if currentShiftPhase ~= prevPhase then
			if currentShiftPhase == "PreShift" then
				for _, tp in ipairs(CollectionService:GetTagged(Constants.Tags.TodoPickup)) do
					flashTaskHighlight(tp, Color3.fromRGB(255, 214, 96), 12)
				end
				for _, rp in ipairs(CollectionService:GetTagged(Constants.Tags.RulesPickup)) do
					flashTaskHighlight(rp, Color3.fromRGB(255, 214, 96), 12)
				end
				for _, lk in ipairs(CollectionService:GetTagged(Constants.Tags.UniformLocker)) do
					flashTaskHighlight(lk, Color3.fromRGB(105, 195, 255), 12)
				end
			elseif currentShiftPhase == "TitleMenu" or currentShiftPhase == "ShiftEnded" then
				clearAllTaskHighlights()
				self:StopAttachedLoop("StorePhoneRing", 0.08)
			end
		end
	end)

	updateBgmState()
	syncStoreRadioState()
	workspace:GetAttributeChangedSignal("StoreRadioPlaying"):Connect(syncStoreRadioState)
	workspace:GetAttributeChangedSignal("StoreRadioAssetId"):Connect(syncStoreRadioState)
	workspace:GetAttributeChangedSignal("StoreRadioVolume"):Connect(syncStoreRadioState)
	workspace:GetAttributeChangedSignal("StorePowerOut"):Connect(syncStoreRadioState)

	local phoneLedBlinkToken = 0
	local function ensurePhoneLcdGui(lcdPart: BasePart): (TextLabel, TextLabel, Frame)
		local existing = lcdPart:FindFirstChild("PhoneLcdGui")
		if existing and existing:IsA("SurfaceGui") then
			local frame = existing:FindFirstChild("ScreenFrame")
			if frame and frame:IsA("Frame") then
				local statusLbl = frame:FindFirstChild("StatusLabel")
				local callerLbl = frame:FindFirstChild("CallerLabel")
				if statusLbl and statusLbl:IsA("TextLabel") and callerLbl and callerLbl:IsA("TextLabel") then
					return statusLbl, callerLbl, frame
				end
			end
			existing:Destroy()
		end

		local gui = Instance.new("SurfaceGui")
		gui.Name = "PhoneLcdGui"
		gui.Face = Enum.NormalId.Top
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 320
		gui.LightInfluence = 0.15
		gui.Brightness = 1.6
		gui.Parent = lcdPart

		local frame = Instance.new("Frame")
		frame.Name = "ScreenFrame"
		frame.Size = UDim2.fromScale(1, 1)
		frame.BackgroundColor3 = Color3.fromRGB(28, 46, 30)
		frame.BorderSizePixel = 0
		frame.Parent = gui

		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 6)
		pad.PaddingRight = UDim.new(0, 6)
		pad.PaddingTop = UDim.new(0, 4)
		pad.PaddingBottom = UDim.new(0, 4)
		pad.Parent = frame

		local statusLbl = Instance.new("TextLabel")
		statusLbl.Name = "StatusLabel"
		statusLbl.Size = UDim2.new(1, 0, 0.36, 0)
		statusLbl.Position = UDim2.fromScale(0, 0)
		statusLbl.BackgroundTransparency = 1
		statusLbl.Font = Enum.Font.Code
		statusLbl.TextScaled = true
		statusLbl.TextColor3 = Color3.fromRGB(165, 255, 165)
		statusLbl.Text = ""
		statusLbl.Parent = frame

		local callerLbl = Instance.new("TextLabel")
		callerLbl.Name = "CallerLabel"
		callerLbl.Size = UDim2.new(1, 0, 0.62, 0)
		callerLbl.Position = UDim2.fromScale(0, 0.38)
		callerLbl.BackgroundTransparency = 1
		callerLbl.Font = Enum.Font.GothamBold
		callerLbl.TextScaled = true
		callerLbl.TextWrapped = true
		callerLbl.TextColor3 = Color3.fromRGB(220, 255, 210)
		callerLbl.Text = ""
		callerLbl.Parent = frame

		return statusLbl, callerLbl, frame
	end

	local function syncStorePhoneLcdAndLed()
		phoneLedBlinkToken += 1
		local myToken = phoneLedBlinkToken
		local ringing = workspace:GetAttribute("StorePhoneRinging") == true
		local callerKey = tostring(workspace:GetAttribute("StorePhoneCallerKey") or "")

		local leds: { BasePart } = {}
		for _, phoneModel in ipairs(CollectionService:GetTagged(Constants.Tags.StorePhone)) do
			local lcd = phoneModel:FindFirstChild("PhoneLCD", true)
			if lcd and lcd:IsA("BasePart") then
				local statusLbl, callerLbl, screenFrame = ensurePhoneLcdGui(lcd)
				if ringing then
					screenFrame.BackgroundColor3 = Color3.fromRGB(36, 68, 36)
					statusLbl.TextColor3 = Color3.fromRGB(255, 218, 120)
					statusLbl.Text = i18n.Translate("prompt.phone_lcd_incoming")
					callerLbl.TextColor3 = Color3.fromRGB(235, 255, 220)
					callerLbl.Text = if callerKey ~= "" then i18n.Translate(callerKey) else i18n.Translate("prompt.phone_caller_unknown")
				else
					screenFrame.BackgroundColor3 = Color3.fromRGB(22, 36, 24)
					statusLbl.TextColor3 = Color3.fromRGB(128, 200, 128)
					statusLbl.Text = "MOON MART #04"
					callerLbl.TextColor3 = Color3.fromRGB(150, 215, 150)
					callerLbl.Text = i18n.Translate("prompt.phone_lcd_idle")
				end
			end

			local led = phoneModel:FindFirstChild("PhoneVoicemailLED", true)
			if led and led:IsA("BasePart") then
				table.insert(leds, led)
				if not ringing then
					led.Color = Color3.fromRGB(60, 18, 18)
				end
			end
		end

		if ringing and #leds > 0 then
			task.spawn(function()
				local bright = true
				while phoneLedBlinkToken == myToken and workspace:GetAttribute("StorePhoneRinging") == true do
					for _, led in ipairs(leds) do
						if led.Parent then
							led.Color = if bright then Color3.fromRGB(255, 45, 45) else Color3.fromRGB(65, 16, 16)
						end
					end
					bright = not bright
					task.wait(0.26)
				end
				for _, led in ipairs(leds) do
					if led.Parent then
						led.Color = Color3.fromRGB(60, 18, 18)
					end
				end
			end)
		end
	end

	local boundStorePhones: { [Instance]: boolean } = {}
	local function bindStorePhoneVisuals(phoneModel: Instance)
		if boundStorePhones[phoneModel] then
			return
		end
		boundStorePhones[phoneModel] = true
		phoneModel.DescendantAdded:Connect(function(desc: Instance)
			if desc.Name == "PhoneLCD" or desc.Name == "PhoneVoicemailLED" then
				syncStorePhoneLcdAndLed()
			end
		end)
	end

	for _, phoneModel in ipairs(CollectionService:GetTagged(Constants.Tags.StorePhone)) do
		bindStorePhoneVisuals(phoneModel)
	end
	syncStorePhoneLcdAndLed()
	workspace:GetAttributeChangedSignal("StorePhoneRinging"):Connect(syncStorePhoneLcdAndLed)
	workspace:GetAttributeChangedSignal("StorePhoneCallerKey"):Connect(syncStorePhoneLcdAndLed)
	i18n.OnLocaleChanged(syncStorePhoneLcdAndLed)
	CollectionService:GetInstanceAddedSignal(Constants.Tags.StorePhone):Connect(function(phoneModel: Instance)
		bindStorePhoneVisuals(phoneModel)
		syncStorePhoneLcdAndLed()
	end)

	Remotes.GetEvent("Shift", "HudSync").OnClientEvent:Connect(function(hud: { [string]: any })
		if hud.LightMode and hud.LightMode ~= currentLightMode then
			self:SetLightMode(hud.LightMode :: LightMode)
		end
		if type(hud.Hour) == "number" and hud.Hour ~= currentShiftHour then
			self:SetShiftHour(hud.Hour)
		end
		if type(hud.GlassesWearSec) == "number" and type(hud.GlassesMaxSec) == "number" and hud.GlassesMaxSec > 0 then
			glassesStrainRatio = math.clamp(hud.GlassesWearSec / hud.GlassesMaxSec, 0, 1)
			if isGlassesActive and loopGlassesStatic then
				loopGlassesStatic.Volume = 0.10 + glassesStrainRatio * 0.14
				loopGlassesStatic.PlaybackSpeed = 1.0 + glassesStrainRatio * 0.25
			end
			refreshColorGrading()
		end
	end)

	Remotes.GetEvent("Shift", "AudioCue").OnClientEvent:Connect(function(payload: { [string]: any })
		if type(payload) ~= "table" then
			return
		end
		local pos = if typeof(payload.Position) == "Vector3" then payload.Position :: Vector3 else nil
		if payload.MicrowaveHum == true then
			self:PlayMicrowaveHum(tonumber(payload.Duration) or 5, pos)
		elseif payload.MicrowaveHum == false and emitterMicrowaveHum then
			microwaveStopToken += 1
			emitterMicrowaveHum:Stop()
		elseif payload.Pattern == "RealKnock212" and pos then
			self:PlayBackdoorKnockPattern(true, pos)
		elseif payload.Pattern == "MimicKnock" and pos then
			self:PlayBackdoorKnockPattern(false, pos)
		elseif type(payload.StopLoopKey) == "string" then
			self:StopAttachedLoop(payload.StopLoopKey, tonumber(payload.FadeOut))
		elseif type(payload.CueId) == "string" then
			local pitch = if type(payload.Pitch) == "number" then payload.Pitch else nil
			local maxDur = if type(payload.MaxDuration) == "number" then payload.MaxDuration else nil
			local vol = if type(payload.Volume) == "number" then payload.Volume else nil
			local attach = payload.AttachTo
			local loopKey = if type(payload.LoopKey) == "string" then payload.LoopKey else nil
			local attachOk = typeof(attach) == "Instance" and (attach:IsA("BasePart") or attach:IsA("Attachment"))
			if attachOk or loopKey then
				self:PlayAttached(payload.CueId, if attachOk then attach else nil, pos, pitch, maxDur, vol, loopKey)
			else
				self:PlaySfx(payload.CueId, pos, pitch, maxDur, vol)
			end
		end
	end)

	Remotes.GetEvent("Shift", "ActionAnim").OnClientEvent:Connect(function(payload: unknown)
		if type(payload) ~= "table" or isMuted then
			return
		end
		local data = payload :: { [string]: any }
		local animId = tostring(data.AnimId or "")
		if animId == "BroomSweep" then
			task.delay(0.08, function()
				if not isMuted then
					self:PlaySfx("SfxBroomSweep", nil, 1.24, 0.42, 0.42)
				end
			end)
			task.delay(0.56, function()
				if not isMuted then
					self:PlaySfx("SfxBroomSweep", nil, 1.34, 0.42, 0.38)
				end
			end)
		elseif animId == "RestockShelf" then
			task.delay(0.48, function()
				if not isMuted then
					self:PlaySfx("SfxShelfRestock", nil, 0.90, 0.45, 0.50)
				end
			end)
		end
	end)

	-- Rare organic micro-horror acoustic creaks in distant corners
	task.spawn(function()
		while true do
			task.wait(math.random(28, 52))
			if not isMuted and currentLightMode ~= "Outage" then
				local corner = CREAK_CORNERS[math.random(1, #CREAK_CORNERS)]
				local cueId = if math.random() < 0.55 then "SfxAmbientCreak" else "SfxMetalGroan"
				local vol = 0.14 + math.random() * 0.08
				self:PlaySfx(cueId, corner, 0.85 + math.random() * 0.25, 4.5, vol)
			end
		end
	end)
end

function AtmosphereAudioController:ToggleMute(): boolean
	isMuted = not isMuted
	applyMixVolumes()
	refreshMuteUi()
	SettingsPanel.Update({ Muted = isMuted })
	return isMuted
end

function AtmosphereAudioController:IsMuted(): boolean
	return isMuted
end

function AtmosphereAudioController:DuckAmbience(mult: number, durationSeconds: number)
	stingerDuckToken += 1
	local myToken = stingerDuckToken
	isStingerDucked = mult < 0.99
	applyMixVolumes()
	if durationSeconds > 0 then
		task.delay(durationSeconds, function()
			if stingerDuckToken == myToken then
				isStingerDucked = false
				applyMixVolumes()
			end
		end)
	end
end

-- docs/23 Day 0: silences the lobby/shift BGM while a story cutscene plays its own music
function AtmosphereAudioController:SetStoryMusicOverride(active: boolean)
	if storyMusicOverride == active then
		return
	end
	storyMusicOverride = active
	updateBgmState()
	applyGraphicsSettings()
end

function AtmosphereAudioController:SetDialogueDuck(active: boolean)
	isDialogueDucked = active
	applyMixVolumes()
end

function AtmosphereAudioController:SetCctvStaticActive(active: boolean)
	local wasActive = isCctvActive
	isCctvActive = active
	if loopCctvStatic then
		if active then
			loopCctvStatic.Volume = 0.11
			loopCctvStatic.PlaybackSpeed = 1.02
			if not loopCctvStatic.IsPlaying then
				loopCctvStatic:Play()
			end
			if not wasActive then
				self:PlayCctvSwitchBurst()
			end
		elseif loopCctvStatic.IsPlaying then
			loopCctvStatic:Stop()
		end
	end
	refreshMuffleAndDistortion()
	applyGraphicsSettings()
end

-- docs/24 G: a feed jammed by the lens ghost is all static, so the hiss swells; back to normal on a clear feed
function AtmosphereAudioController:SetCctvJammed(jammed: boolean)
	if not loopCctvStatic or not isCctvActive then
		return
	end
	TweenService:Create(loopCctvStatic, TweenInfo.new(0.15), {
		Volume = if jammed then 0.34 else 0.11,
		PlaybackSpeed = if jammed then 1.12 else 1.02,
	}):Play()
end

function AtmosphereAudioController:PlayUiClick()
	if isMuted then
		return
	end
	self:PlaySfx("SfxUiClick", nil, 1.32 + math.random() * 0.08, 0.09, 0.18, true)
end

function AtmosphereAudioController:PlayUiHover()
	if isMuted then
		return
	end
	self:PlaySfx("SfxUiHover", nil, 1.62 + math.random() * 0.08, 0.06, 0.09, true)
end

function AtmosphereAudioController:PlayCctvSwitchBurst()
	if isMuted then
		return
	end
	self:PlaySfx("SfxCctvSwitchBurst", nil, 1.22 + math.random() * 0.14, 0.24, 0.32, true)
end

function AtmosphereAudioController:PlayThaiJumpscare()
	if isMuted then
		return
	end
	self:PlaySfx("SfxThaiJumpscare", nil, 1.22, 2.2, 0.96, true)
end

function AtmosphereAudioController:SetShiftHour(hour: number)
	currentShiftHour = hour
	updateBgmState()
	if currentLightMode == "Normal" then
		if emitterHumAisles then
			emitterHumAisles.PlaybackSpeed = if hour == 3 then 0.94 else 1.0
		end
		if emitterHumCounter then
			emitterHumCounter.PlaybackSpeed = if hour == 3 then 0.94 else 1.0
		end
		local targetVol, targetSpd = computeEffectiveTensionTarget()
		fadeTensionLoop(targetVol, targetSpd)
	end
end

function AtmosphereAudioController:PlayMicrowaveHum(durationSeconds: number, position: Vector3?)
	if not emitterMicrowaveHum then
		return
	end
	if position and emitterMicrowaveHum.Parent and emitterMicrowaveHum.Parent:IsA("BasePart") then
		emitterMicrowaveHum.Parent.Position = position
	end
	microwaveStopToken += 1
	local myToken = microwaveStopToken
	emitterMicrowaveHum:Play()
	task.delay(math.max(0.5, durationSeconds), function()
		if microwaveStopToken == myToken and emitterMicrowaveHum and emitterMicrowaveHum.IsPlaying then
			emitterMicrowaveHum:Stop()
		end
	end)
end

type FootstepSurface = "Tile" | "Concrete" | "Wood" | "Mat"

local FOOTSTEP_POOLS: { [FootstepSurface]: { Walk: { string }, Sprint: { string } } } = {
	Tile = {
		Walk = { "SfxFootstepTile_1", "SfxFootstepTile_2", "SfxFootstepTile_3" },
		Sprint = { "SfxFootstepSprint", "SfxFootstepTile_1", "SfxFootstepTile_2" },
	},
	Concrete = {
		Walk = { "SfxFootstepConcrete_1", "SfxFootstepConcrete_2" },
		Sprint = { "SfxFootstepConcrete_1", "SfxFootstepConcrete_2", "SfxFootstepSprint" },
	},
	Wood = {
		Walk = { "SfxFootstepWood_1", "SfxFootstepWood_2" },
		Sprint = { "SfxFootstepWood_1", "SfxFootstepWood_2" },
	},
	Mat = {
		Walk = { "SfxFootstepMat_1" },
		Sprint = { "SfxFootstepMat_1" },
	},
}

local FOOTSTEP_MIX: { [FootstepSurface]: { [string]: { Vol: number, Speed: number } } } = {
	Tile = {
		Crouch = { Vol = 0.11, Speed = 0.88 },
		Walk = { Vol = 0.30, Speed = 1.00 },
		Sprint = { Vol = 0.45, Speed = 1.05 },
	},
	Concrete = {
		Crouch = { Vol = 0.13, Speed = 0.86 },
		Walk = { Vol = 0.33, Speed = 0.96 },
		Sprint = { Vol = 0.48, Speed = 1.02 },
	},
	Wood = {
		Crouch = { Vol = 0.13, Speed = 0.88 },
		Walk = { Vol = 0.32, Speed = 0.98 },
		Sprint = { Vol = 0.46, Speed = 1.06 },
	},
	Mat = {
		Crouch = { Vol = 0.09, Speed = 0.88 },
		Walk = { Vol = 0.22, Speed = 0.95 },
		Sprint = { Vol = 0.32, Speed = 1.02 },
	},
}

local lastFootstepCueBySurface: { [string]: string } = {}
local footstepParityCounter = 0

local function resolveFootstepSurface(mat: Enum.Material?): FootstepSurface
	if not mat then
		return "Tile"
	end
	if mat == Enum.Material.Wood or mat == Enum.Material.WoodPlanks then
		return "Wood"
	end
	if
		mat == Enum.Material.Fabric
		or mat == Enum.Material.Rubber
		or mat == Enum.Material.Carpet
		or mat == Enum.Material.Grass
		or mat == Enum.Material.LeafyGrass
		or mat == Enum.Material.Mud
		or mat == Enum.Material.Snow
	then
		return "Mat"
	end
	if
		mat == Enum.Material.Concrete
		or mat == Enum.Material.Slate
		or mat == Enum.Material.Asphalt
		or mat == Enum.Material.Cobblestone
		or mat == Enum.Material.Brick
		or mat == Enum.Material.Metal
		or mat == Enum.Material.CorrodedMetal
		or mat == Enum.Material.DiamondPlate
		or mat == Enum.Material.Pavement
		or mat == Enum.Material.Rock
		or mat == Enum.Material.Basalt
		or mat == Enum.Material.Sandstone
	then
		return "Concrete"
	end
	return "Tile"
end

function AtmosphereAudioController:PlayFootstep(
	mode: "Walk" | "Sprint" | "Crouch",
	floorMaterial: Enum.Material?,
	stepIndex: number?
)
	if isMuted then
		return
	end
	local surface = resolveFootstepSurface(floorMaterial)
	local surfacePools = FOOTSTEP_POOLS[surface]
	local pool = if mode == "Sprint" then surfacePools.Sprint else surfacePools.Walk

	local parity = if stepIndex ~= nil then math.abs(stepIndex) else footstepParityCounter
	footstepParityCounter += 1
	local isRightFoot = (parity % 2) == 1

	local cueId = pool[1]
	if #pool == 2 then
		cueId = if isRightFoot then pool[2] else pool[1]
	elseif #pool >= 3 then
		local prevCue = lastFootstepCueBySurface[surface]
		local candidates: { string } = {}
		for _, id in ipairs(pool) do
			if id ~= prevCue then
				table.insert(candidates, id)
			end
		end
		if #candidates > 0 then
			cueId = candidates[math.random(1, #candidates)]
		end
	end
	lastFootstepCueBySurface[surface] = cueId

	local mix = FOOTSTEP_MIX[surface][mode] or FOOTSTEP_MIX.Tile.Walk
	local lrPitch = if isRightFoot then 1.02 else 0.985
	local lrVol = if isRightFoot then 0.96 else 1.03
	local speed = mix.Speed * lrPitch * (0.975 + math.random() * 0.05)
	local vol = mix.Vol * lrVol * (0.95 + math.random() * 0.10)

	local sound = createConfiguredSound(cueId, SoundService)
	if not sound then
		sound = createConfiguredSound("SfxFootstepWalk", SoundService)
	end
	if not sound then
		return
	end

	sound.Looped = false
	sound.PlaybackSpeed = speed
	sound.Volume = vol

	-- Subtle acoustic shaping per stance/surface (destroyed automatically with the one-shot Sound)
	if mode == "Crouch" or surface == "Mat" or surface == "Concrete" then
		local eq = Instance.new("EqualizerSoundEffect")
		if mode == "Crouch" then
			eq.LowGain = 0.5
			eq.MidGain = -2.5
			eq.HighGain = -6.5
		elseif surface == "Mat" then
			eq.LowGain = 1.5
			eq.MidGain = -1.5
			eq.HighGain = -7.0
		else -- Concrete
			eq.LowGain = 2.0
			eq.MidGain = 0.5
			eq.HighGain = -1.0
		end
		eq.Parent = sound
	end

	local cleaned = false
	local function cleanup()
		if cleaned then
			return
		end
		cleaned = true
		if sound.Parent then
			sound:Destroy()
		end
	end
	sound.Ended:Once(cleanup)
	sound:Play()
	Debris:AddItem(sound, 1.2)
end

function AtmosphereAudioController:PlayDialogTick()
	if isMuted then
		return
	end
	local now = os.clock()
	if (now - lastDialogTickClock) < 0.048 then
		return
	end
	lastDialogTickClock = now
	local pitch = 1.04 + math.random() * 0.16
	self:PlaySfx("SfxDialogTick", nil, pitch, 0.14, 0.11, true)
end

-- While a voice line speaks (PlayVoiceLine), stingers drop to 20% so the words aren't buried (the 3rd strike fires
-- its stingers right as the Haunter starts talking).
local voiceLineUntil = 0
local VOICE_STINGER_DUCK = 0.2

function AtmosphereAudioController:PlaySfx(
	cueId: string,
	position: Vector3?,
	pitch: number?,
	maxDuration: number?,
	volumeOverride: number?,
	exactPitch: boolean?
): Sound?
	local parent: Instance = SoundService
	local emitterPart: Part? = nil
	if position then
		local p = Instance.new("Part")
		p.Name = `OneShot_{cueId}`
		p.Size = Vector3.new(0.5, 0.5, 0.5)
		p.Position = position
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Transparency = 1
		p.Parent = clientAudioFolder or workspace
		emitterPart = p
		parent = p
	end

	local sound = createConfiguredSound(cueId, parent)
	if not sound then
		if emitterPart then
			emitterPart:Destroy()
		end
		return nil
	end

	local cfg = AudioConfig[cueId]
	local effectiveMaxDur = maxDuration or (if cfg then cfg.MaxDuration else nil)

	local baseSpeed = pitch or sound.PlaybackSpeed
	local baseVol = volumeOverride or sound.Volume
	if exactPitch then
		sound.PlaybackSpeed = baseSpeed
		sound.Volume = baseVol
	else
		sound.PlaybackSpeed = baseSpeed * (0.95 + math.random() * 0.10)
		sound.Volume = baseVol * (0.94 + math.random() * 0.12)
	end
	if cueId == "SfxHorrorStinger" and os.clock() < voiceLineUntil then
		sound.Volume *= VOICE_STINGER_DUCK
	end

	if effectiveMaxDur then
		sound.Looped = false
	end

	if cueId == "SfxHorrorStinger" or cueId == "SfxPowerOutage" or cueId == "SfxBackdoorKnock" then
		self:DuckAmbience(0.45, 2.0)
	elseif cueId == "SfxThaiJumpscare" then
		self:DuckAmbience(0.22, 2.5)
		task.delay(0.04, function()
			if not isMuted then
				local shriek = createConfiguredSound("SfxGhostScream", SoundService)
				if shriek then
					shriek.Looped = false
					shriek.PlaybackSpeed = 1.08
					shriek.Volume = 0.85
					shriek:Play()
					Debris:AddItem(shriek, 2.4)
				end
			end
		end)
	elseif cueId == "SfxPrankGhostGiggle" then
		self:DuckAmbience(0.70, 1.4)
	elseif cueId == "SfxCashDrawerOpen" then
		-- Layer a crisp metallic cash-register bell ping right behind the mechanical latch pop
		task.delay(0.02, function()
			if not isMuted then
				self:PlaySfx("SfxDoorChime", position, 1.72, 0.42, 0.16, true)
			end
		end)
	end

	local cleanupTarget: Instance = emitterPart or sound
	local cleaned = false
	local function cleanup()
		if cleaned then
			return
		end
		cleaned = true
		if cleanupTarget.Parent then
			cleanupTarget:Destroy()
		end
	end

	sound.Ended:Once(cleanup)
	sound:Play()
	if cfg and cfg.TimePosition and cfg.TimePosition > 0 then
		sound.TimePosition = cfg.TimePosition
	end

	if effectiveMaxDur then
		-- Short tile impacts end before the next gait beat; fade the tail to avoid a hard-cut click.
		if cueId == "SfxFootstepWalk" or cueId == "SfxFootstepSprint" then
			task.delay(math.max(0, effectiveMaxDur - 0.025), function()
				if sound.Parent then
					TweenService:Create(sound, TweenInfo.new(0.025), { Volume = 0 }):Play()
				end
			end)
		end
		task.delay(effectiveMaxDur, function()
			if sound.Parent then
				sound:Stop()
			end
			cleanup()
		end)
	else
		Debris:AddItem(cleanupTarget, 12)
	end
	return sound
end

-- Sounds that ride on a part (2026-11-28): the corpse's groans follow it as it runs, and the truck's engine and
-- reversing beeper move with the truck. A LoopKey keeps one looping sound per key: sending the same cue on the same
-- part again only changes its pitch/volume (the engine revving up), and StopLoopKey ends it. If the part hasn't
-- streamed in, a one-shot plays at the position the server sent instead, and a loop is skipped.
type AttachedLoop = { Sound: Sound, CueId: string }
local attachedLoops: { [string]: AttachedLoop } = {}

function AtmosphereAudioController:StopAttachedLoop(key: string, fadeOut: number?)
	local entry = attachedLoops[key]
	attachedLoops[key] = nil
	if not entry then
		return
	end
	local sound = entry.Sound
	if fadeOut and fadeOut > 0 and sound.Parent then
		local tween = TweenService:Create(sound, TweenInfo.new(fadeOut), { Volume = 0 })
		tween.Completed:Once(function()
			sound:Destroy()
		end)
		tween:Play()
	else
		sound:Destroy()
	end
end

function AtmosphereAudioController:PlayAttached(
	cueId: string,
	target: Instance?,
	fallbackPos: Vector3?,
	pitch: number?,
	maxDuration: number?,
	volumeOverride: number?,
	loopKey: string?
)
	local host: Instance? = nil
	if target and (target:IsA("BasePart") or target:IsA("Attachment")) and target:IsDescendantOf(workspace) then
		host = target
	end
	if loopKey then
		local entry = attachedLoops[loopKey]
		if entry and entry.Sound.Parent ~= nil and entry.Sound.Parent == host and entry.CueId == cueId then
			if pitch then
				TweenService:Create(entry.Sound, TweenInfo.new(0.8, Enum.EasingStyle.Sine), { PlaybackSpeed = pitch }):Play()
			end
			if volumeOverride then
				entry.Sound.Volume = volumeOverride
			end
			return
		end
		self:StopAttachedLoop(loopKey)
		if not host then
			return
		end
	elseif not host then
		if fallbackPos then
			self:PlaySfx(cueId, fallbackPos, pitch, maxDuration, volumeOverride)
		end
		return
	end
	local sound = createConfiguredSound(cueId, host :: Instance)
	if not sound then
		return
	end
	if pitch then
		sound.PlaybackSpeed = pitch
	end
	if volumeOverride then
		sound.Volume = volumeOverride
	end
	if loopKey then
		sound.Looped = true
		attachedLoops[loopKey] = { Sound = sound, CueId = cueId }
		sound:Play()
		return
	end
	sound.Looped = false
	sound.Ended:Once(function()
		sound:Destroy()
	end)
	sound:Play()
	task.delay(maxDuration or 10, function()
		if sound.Parent then
			sound:Stop()
			sound:Destroy()
		end
	end)
end

-- The user's recorded voice line (docs/12 D) made into a deep old man's voice: pitched down, low end lifted, and
-- a dark room reverb. The recording itself stays clean; all of this happens in-game.
-- skipIfPlayedWithin: don't repeat the line if it already played that many seconds ago or less (the death stare
-- says it first; the jump scare only says it as a fallback when there was no stare).
local lastVoiceLineAt: { [string]: number } = {}
-- atPosition (docs/24 E): play it in 3D from that spot (the 3rd-strike Haunter's face) instead of straight into the ears
function AtmosphereAudioController:PlayVoiceLine(cueId: string, skipIfPlayedWithin: number?, atPosition: Vector3?)
	local last = lastVoiceLineAt[cueId]
	if skipIfPlayedWithin and last and os.clock() - last <= skipIfPlayedWithin then
		return
	end
	local parent: Instance = SoundService
	if atPosition then
		local p = Instance.new("Part")
		p.Name = `Voice_{cueId}`
		p.Size = Vector3.new(0.5, 0.5, 0.5)
		p.Position = atPosition
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Transparency = 1
		p.Parent = clientAudioFolder or workspace
		Debris:AddItem(p, 9)
		parent = p
	end
	local sound = createConfiguredSound(cueId, parent)
	if not sound then
		return
	end
	if atPosition then
		-- Clear and loud close up, still easy to place from across the store
		sound.RollOffMode = Enum.RollOffMode.InverseTapered
		sound.RollOffMinDistance = 10
		sound.RollOffMaxDistance = 90
	end
	lastVoiceLineAt[cueId] = os.clock()
	sound.Looped = false
	-- Louder than the bank volume: it has to sit on top of the heartbeat and the stare's tension bed
	sound.Volume = math.min(10, sound.Volume * 2.07) -- 1.8x, then +15% (user, 2026-11-27)
	local pitch = Instance.new("PitchShiftSoundEffect")
	pitch.Octave = 0.74
	pitch.Priority = 3
	pitch.Parent = sound
	local eq = Instance.new("EqualizerSoundEffect")
	eq.LowGain = 3
	eq.MidGain = 1
	eq.HighGain = -3 -- keep the consonants so the words stay clear
	eq.Priority = 2
	eq.Parent = sound
	local reverb = Instance.new("ReverbSoundEffect")
	reverb.DecayTime = 2.2
	reverb.Density = 0.9
	reverb.Diffusion = 0.85
	reverb.DryLevel = 0
	reverb.WetLevel = -9
	reverb.Priority = 1
	reverb.Parent = sound
	self:DuckAmbience(0.25, 3.2)
	voiceLineUntil = os.clock() + (if sound.TimeLength > 0 then sound.TimeLength else 2.5) + 0.1
	-- Stingers already ringing (the strike-3 hit lands just before the line) drop under the voice too
	for _, other in ipairs(SoundService:GetChildren()) do
		if other:IsA("Sound") and other.Name == "SfxHorrorStinger" and other.IsPlaying then
			TweenService:Create(other, TweenInfo.new(0.25), { Volume = other.Volume * VOICE_STINGER_DUCK }):Play()
		end
	end
	sound:Play()
	Debris:AddItem(sound, 9)
end

-- Cut the opening "กฎ" syllable cleanly from the Shift Haunter voice line using identical deep formant DSP.
local function playClippedRuleSyllable(myToken: number)
	if isMuted then
		return
	end
	local sound = createConfiguredSound("VoiceRuleIsRule", SoundService)
	if not sound then
		return
	end
	sound.Looped = false
	sound.TimePosition = RULE_CLIP_START_SEC
	sound.Volume = math.min(10, sound.Volume * 2.2)

	local pitch = Instance.new("PitchShiftSoundEffect")
	pitch.Octave = 0.74
	pitch.Priority = 3
	pitch.Parent = sound

	local eq = Instance.new("EqualizerSoundEffect")
	eq.LowGain = 3.5
	eq.MidGain = 1.0
	eq.HighGain = -3.0
	eq.Priority = 2
	eq.Parent = sound

	local reverb = Instance.new("ReverbSoundEffect")
	reverb.DecayTime = 1.9
	reverb.Density = 0.88
	reverb.Diffusion = 0.85
	reverb.DryLevel = 0
	reverb.WetLevel = -9
	reverb.Priority = 1
	reverb.Parent = sound

	sound:Play()
	sound.TimePosition = RULE_CLIP_START_SEC
	local holdTime = math.max(0.14, RULE_SYLLABLE_LEN_SEC - 0.06)
	task.delay(holdTime, function()
		if not sound.Parent then
			return
		end
		local fade = TweenService:Create(sound, TweenInfo.new(0.06, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Volume = 0,
		})
		fade:Play()
		task.delay(0.08, function()
			if sound.Parent then
				sound:Stop()
				sound:Destroy()
			end
		end)
	end)
	Debris:AddItem(sound, 2.5)
	local _ = myToken
end

function AtmosphereAudioController:PlayRuleStrikeVoice(strikeNum: number)
	if strikeNum < 1 or strikeNum > 2 then
		return
	end
	ruleVoiceToken += 1
	local myToken = ruleVoiceToken
	if not isMuted then
		self:DuckAmbience(0.28, 2.2)
	end

	playClippedRuleSyllable(myToken)
	if strikeNum >= 2 then
		task.delay(RULE_SYLLABLE_LEN_SEC + RULE_SECOND_GAP_SEC, function()
			if ruleVoiceToken == myToken then
				playClippedRuleSyllable(myToken)
			end
		end)
	end
end

local function collectRuleFlickerTargets(mode: "Personal" | "StoreWide", offenderPos: Vector3?, zoneId: string?): ({ Light }, { BasePart })
	local lights: { Light } = {}
	local tubes: { BasePart } = {}
	local seenLight: { [Light]: boolean } = {}
	local seenTube: { [BasePart]: boolean } = {}

	local map = workspace:FindFirstChild("MoonMartGreybox")
	if not map then
		return lights, tubes
	end

	local function hasAncestorTag(inst: Instance, tag: string): Instance?
		local a: Instance? = inst
		while a and a ~= map do
			if CollectionService:HasTag(a, tag) then
				return a
			end
			a = a.Parent
		end
		return nil
	end

	local function isExcluded(inst: Instance): boolean
		if hasAncestorTag(inst, Constants.Tags.EmergencyLight) then
			return true
		end
		local a: Instance? = inst
		while a and a ~= map do
			if a:IsA("Tool") or a.Name:find("Flashlight", 1, true) or a.Name == "ManagerOfficeDesign" then
				return true
			end
			if a.Name == "MW_Glass_1" or a.Name == "MW_Glass_2" then
				return true
			end
			a = a.Parent
		end
		return false
	end

	local function matchesScope(inst: Instance, pos: Vector3): boolean
		if mode == "StoreWide" then
			return true
		end
		local storeLight = hasAncestorTag(inst, Constants.Tags.StoreLight)
		local lightZone = if storeLight then storeLight:GetAttribute(Constants.Attributes.ZoneId) else inst:GetAttribute(Constants.Attributes.ZoneId)
		if zoneId and typeof(lightZone) == "string" and lightZone == zoneId then
			return true
		end
		if offenderPos then
			local dx = pos.X - offenderPos.X
			local dz = pos.Z - offenderPos.Z
			if (dx * dx + dz * dz) <= (RULE_FLICKER_RADIUS_XZ * RULE_FLICKER_RADIUS_XZ) then
				return true
			end
		end
		return false
	end

	local function isZoneSwitchedOn(inst: Instance): boolean
		local storeLight = hasAncestorTag(inst, Constants.Tags.StoreLight)
		if storeLight and storeLight:GetAttribute(ZONE_LIGHTS_ON_ATTR) == false then
			return false
		end
		return true
	end

	for _, folderName in ipairs({ "LightingAndCctv", "InteriorProps", "MainStoreDesign", "RestroomDesign", "Roof", "Exterior" }) do
		local folder = map:FindFirstChild(folderName)
		if folder then
			for _, desc in ipairs(folder:GetDescendants()) do
				if isExcluded(desc) or not isZoneSwitchedOn(desc) then
					continue
				end
				if desc:IsA("Light") and not seenLight[desc] then
					local parentPart = if desc.Parent and desc.Parent:IsA("BasePart") then desc.Parent else nil
					if parentPart and matchesScope(desc, parentPart.Position) then
						cacheLightInstance(desc)
						seenLight[desc] = true
						table.insert(lights, desc)
					end
				elseif desc:IsA("BasePart") and not seenTube[desc] then
					local isTube = desc:GetAttribute("FlickerTube") == true
						or desc.Name == "LEDTube"
						or desc.Name == "LampGlow"
						or desc.Name == "CanopyLightbox"
						or desc.Name:match("^MainCoveLED_") ~= nil
					if isTube and (desc.Material == Enum.Material.Neon or typeof(desc:GetAttribute("FlickerLitColor")) == "Color3") then
						if matchesScope(desc, desc.Position) then
							if typeof(desc:GetAttribute("FlickerLitColor")) ~= "Color3" then
								desc:SetAttribute("FlickerLitColor", desc.Color)
							end
							seenTube[desc] = true
							table.insert(tubes, desc)
						end
					end
				end
			end
		end
	end

	return lights, tubes
end

local function restoreRuleFlickerTargets(lights: { Light }, tubes: { BasePart })
	ruleDimLevel = 1.0
	ruleDimTargets = nil
	for _, lightContainer in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
		applyStoreLightMode(lightContainer, currentLightMode)
	end
	for _, light in ipairs(lights) do
		if light.Parent then
			local orig = originalLightColors[light]
			if orig then
				if currentLightMode == "Outage" then
					light.Enabled = false
				elseif currentLightMode == "Blue" then
					light.Enabled = orig.Enabled
					light.Color = Color3.fromRGB(70, 155, 255)
					light.Brightness = orig.Brightness * 1.15
				elseif currentLightMode == "Red" then
					light.Enabled = orig.Enabled
					light.Color = Color3.fromRGB(255, 55, 60)
					light.Brightness = orig.Brightness * 1.15
				else
					light.Enabled = orig.Enabled
					light.Color = orig.Color
					light.Brightness = orig.Brightness
				end
			end
		end
	end
	for _, tube in ipairs(tubes) do
		if tube.Parent then
			local litCol = tube:GetAttribute("FlickerLitColor")
			local storeLight = CollectionService:HasTag(tube, Constants.Tags.StoreLight) and tube or nil
			local check: Instance? = tube
			while not storeLight and check and check.Parent do
				if CollectionService:HasTag(check, Constants.Tags.StoreLight) then
					storeLight = check
					break
				end
				check = check.Parent
			end
			local zoneOff = storeLight ~= nil and storeLight:GetAttribute(ZONE_LIGHTS_ON_ATTR) == false
			if currentLightMode == "Outage" or zoneOff then
				tube.Material = Enum.Material.SmoothPlastic
				tube.Color = Color3.fromRGB(34, 36, 40)
			elseif typeof(litCol) == "Color3" then
				tube.Material = Enum.Material.Neon
				tube.Color = litCol :: Color3
			end
		end
	end
end

-- docs/19 #8 Reduce Flashing: sets the rule-break lights/tubes to one dim level (1 = the light mode's normal
-- brightness). Only Brightness and the tube colour change, never Enabled, so a zone switched off stays off.
local function applyRuleDimLevel(lights: { Light }, tubes: { BasePart }, level: number)
	if currentLightMode == "Outage" then
		return
	end
	local modeMul = if currentLightMode == "Red" or currentLightMode == "Blue" then 1.15 else 1
	for _, light in ipairs(lights) do
		local orig = originalLightColors[light]
		if light.Parent and orig and orig.Enabled then
			light.Brightness = orig.Brightness * modeMul * level
		end
	end
	local tubeAlpha = math.clamp((1 - level) * 0.92, 0, 1)
	for _, tube in ipairs(tubes) do
		local litCol = tube:GetAttribute("FlickerLitColor")
		if tube.Parent and typeof(litCol) == "Color3" and tube.Material == Enum.Material.Neon then
			tube.Color = (litCol :: Color3):Lerp(RULE_DIM_TUBE_COLOR, tubeAlpha)
		end
	end
end

function AtmosphereAudioController:TriggerRuleLightFlicker(
	mode: "Personal" | "StoreWide",
	offenderPos: Vector3?,
	zoneId: string?,
	durationSec: number?
)
	ruleFlickerToken += 1
	local myToken = ruleFlickerToken
	local duration = math.clamp(durationSec or 5.0, 1.0, 8.0)

	local lights, tubes = collectRuleFlickerTargets(mode, offenderPos, zoneId)
	local prevDim = ruleDimTargets
	if prevDim then
		-- a Reduce Flashing dim is still running (the token bump above stops it): carry its lights/tubes on so they
		-- are brought back up and restored with these instead of staying dimmed
		local seenLight: { [Light]: boolean } = {}
		local seenTube: { [BasePart]: boolean } = {}
		for _, light in ipairs(lights) do
			seenLight[light] = true
		end
		for _, tube in ipairs(tubes) do
			seenTube[tube] = true
		end
		for _, light in ipairs(prevDim.Lights) do
			if not seenLight[light] then
				table.insert(lights, light)
			end
		end
		for _, tube in ipairs(prevDim.Tubes) do
			if not seenTube[tube] then
				table.insert(tubes, tube)
			end
		end
	end
	if #lights == 0 and #tubes == 0 then
		return
	end

	local soundAnchor: Vector3? = if mode == "StoreWide" then nil else offenderPos

	-- Reduce Flashing: one slow dim (ramp down, hold, ramp back up) instead of the rapid on/off flicker
	if reduceFlashingEnabled then
		ruleDimTargets = { Lights = lights, Tubes = tubes }
		self:PlaySfx("SfxSwitchClick", soundAnchor, 0.8, 0.14, 0.22, soundAnchor == nil)
		task.spawn(function()
			local function rampTo(target: number): boolean
				local from = ruleDimLevel
				local elapsed = 0
				while elapsed < RULE_DIM_RAMP_SEC do
					elapsed += task.wait()
					if ruleFlickerToken ~= myToken then
						return false
					end
					local a = math.clamp(elapsed / RULE_DIM_RAMP_SEC, 0, 1)
					ruleDimLevel = from + (target - from) * (0.5 - 0.5 * math.cos(a * math.pi))
					applyRuleDimLevel(lights, tubes, ruleDimLevel)
				end
				return true
			end

			if not rampTo(RULE_DIM_LEVEL) then
				return
			end
			local holdEndsAt = os.clock() + math.max(0, duration - RULE_DIM_RAMP_SEC * 2)
			while ruleFlickerToken == myToken and os.clock() < holdEndsAt do
				task.wait(0.1)
				-- re-apply, so a light-mode change mid-hold (red/blue light) eases back to the dim level at once
				if ruleFlickerToken == myToken then
					applyRuleDimLevel(lights, tubes, RULE_DIM_LEVEL)
				end
			end
			if ruleFlickerToken ~= myToken or not rampTo(1) then
				return
			end
			restoreRuleFlickerTargets(lights, tubes)
		end)
		return
	end

	task.spawn(function()
		local rng = Random.new()
		local endsAt = os.clock() + duration
		-- switching Reduce Flashing on mid-flicker stops it at once; the restore below relights everything
		while ruleFlickerToken == myToken and os.clock() < endsAt and not reduceFlashingEnabled do
			if currentLightMode == "Outage" then
				task.wait(0.2)
				continue
			end
			local level = if rng:NextNumber() < 0.58 then 0 else rng:NextNumber(0.18, 0.45)
			for _, light in ipairs(lights) do
				if light.Parent then
					local orig = originalLightColors[light]
					if orig and orig.Enabled then
						if level <= 0.02 then
							light.Enabled = false
						else
							light.Enabled = true
							light.Brightness = orig.Brightness * level
						end
					end
				end
			end
			for _, tube in ipairs(tubes) do
				if tube.Parent then
					local litCol = tube:GetAttribute("FlickerLitColor")
					if level <= 0.05 then
						tube.Material = Enum.Material.SmoothPlastic
						tube.Color = Color3.fromRGB(48, 52, 58)
					elseif typeof(litCol) == "Color3" then
						tube.Material = Enum.Material.Neon
						tube.Color = (litCol :: Color3):Lerp(Color3.fromRGB(64, 68, 76), 0.55)
					end
				end
			end
			if rng:NextNumber() < 0.35 then
				self:PlaySfx("SfxSwitchClick", soundAnchor, rng:NextNumber(0.68, 0.92), 0.14, 0.22, soundAnchor == nil)
			end
			task.wait(rng:NextNumber(0.05, 0.12))
			if ruleFlickerToken ~= myToken or os.clock() >= endsAt then
				break
			end
			local hi = rng:NextNumber(0.75, 1.08)
			for _, light in ipairs(lights) do
				if light.Parent then
					local orig = originalLightColors[light]
					if orig and orig.Enabled and currentLightMode ~= "Outage" then
						light.Enabled = true
						light.Brightness = orig.Brightness * hi
						light.Color = if currentLightMode == "Blue"
							then Color3.fromRGB(70, 155, 255)
							elseif currentLightMode == "Red" then Color3.fromRGB(255, 55, 60)
							else orig.Color
					end
				end
			end
			for _, tube in ipairs(tubes) do
				if tube.Parent then
					local litCol = tube:GetAttribute("FlickerLitColor")
					if typeof(litCol) == "Color3" and currentLightMode ~= "Outage" then
						tube.Material = Enum.Material.Neon
						tube.Color = litCol :: Color3
					end
				end
			end
			task.wait(rng:NextNumber(0.07, 0.24))
		end

		if ruleFlickerToken == myToken then
			restoreRuleFlickerTargets(lights, tubes)
		end
	end)
end

-- Deep old-man Shift Haunter jump scare voice: layered guttural shout + sustained elderly throat growl,
-- pitch-shifted into the same deep old-man formant as VoiceRuleIsRule with heavy chest EQ & dark room reverb.
-- docs/25: a scripted store-wide light level for a cutscene (the ending C neck snap). The caller sets a level each time
-- it wants a change: 1 = normal, 0 = out. With Reduce Flashing on it only dims (never below the rule dim level, Enabled is
-- never touched), so the caller should also ease its levels. EndScriptedLightLevel relights everything.
local scriptedLights: { Light }? = nil
local scriptedTubes: { BasePart }? = nil
function AtmosphereAudioController:SetScriptedLightLevel(level: number)
	if not scriptedLights or not scriptedTubes then
		ruleFlickerToken += 1 -- stops any rule flicker/dim still running
		scriptedLights, scriptedTubes = collectRuleFlickerTargets("StoreWide", nil, nil)
	end
	local lights, tubes = scriptedLights :: { Light }, scriptedTubes :: { BasePart }
	if currentLightMode == "Outage" then
		return
	end
	if reduceFlashingEnabled then
		applyRuleDimLevel(lights, tubes, math.clamp(level, RULE_DIM_LEVEL, 1))
		return
	end
	for _, light in ipairs(lights) do
		local orig = originalLightColors[light]
		if light.Parent and orig and orig.Enabled then
			if level <= 0.02 then
				light.Enabled = false
			else
				light.Enabled = true
				light.Brightness = orig.Brightness * level
			end
		end
	end
	for _, tube in ipairs(tubes) do
		local litCol = tube:GetAttribute("FlickerLitColor")
		if tube.Parent and typeof(litCol) == "Color3" then
			if level <= 0.05 then
				tube.Material = Enum.Material.SmoothPlastic
				tube.Color = Color3.fromRGB(48, 52, 58)
			else
				tube.Material = Enum.Material.Neon
				tube.Color = (litCol :: Color3):Lerp(Color3.fromRGB(64, 68, 76), 0.55 * (1 - level))
			end
		end
	end
end

function AtmosphereAudioController:EndScriptedLightLevel()
	local lights, tubes = scriptedLights, scriptedTubes
	scriptedLights, scriptedTubes = nil, nil
	if lights and tubes then
		restoreRuleFlickerTargets(lights, tubes)
	end
end

function AtmosphereAudioController:PlayHaunterJumpscare()
	if isMuted then
		return
	end
	self:DuckAmbience(0.22, 2.8)

	-- Layer 1: immediate deep old-man raspy lunge shout
	local shout = createConfiguredSound("SfxHaunterJumpscare", SoundService)
	if shout then
		shout.Looped = false
		shout.PlaybackSpeed = 0.84
		shout.Volume = 1.95
		local pShift = Instance.new("PitchShiftSoundEffect")
		pShift.Octave = 0.72
		pShift.Priority = 3
		pShift.Parent = shout
		local eq = Instance.new("EqualizerSoundEffect")
		eq.LowGain = 5.5
		eq.MidGain = 2.0
		eq.HighGain = -2.5
		eq.Priority = 2
		eq.Parent = shout
		local rev = Instance.new("ReverbSoundEffect")
		rev.DecayTime = 2.1
		rev.Density = 0.9
		rev.Diffusion = 0.85
		rev.DryLevel = 0
		rev.WetLevel = -8
		rev.Priority = 1
		rev.Parent = shout
		shout:Play()
		Debris:AddItem(shout, 4.5)
	end

	-- Layer 2: sustained deep elderly guttural growl carrying through the violent head-shake & bite
	task.delay(0.14, function()
		if isMuted then
			return
		end
		local growl = createConfiguredSound("SfxHaunterGrowl", SoundService)
		if growl then
			growl.Looped = false
			growl.PlaybackSpeed = 0.88
			growl.Volume = 1.45
			local pShift = Instance.new("PitchShiftSoundEffect")
			pShift.Octave = 0.82
			pShift.Priority = 3
			pShift.Parent = growl
			local eq = Instance.new("EqualizerSoundEffect")
			eq.LowGain = 4.5
			eq.MidGain = 1.0
			eq.HighGain = -3.5
			eq.Priority = 2
			eq.Parent = growl
			local rev = Instance.new("ReverbSoundEffect")
			rev.DecayTime = 2.0
			rev.Density = 0.88
			rev.Diffusion = 0.85
			rev.DryLevel = 0
			rev.WetLevel = -10
			rev.Priority = 1
			rev.Parent = growl
			growl:Play()
			Debris:AddItem(growl, 4.5)
		end
	end)
end

function AtmosphereAudioController:PlayBackdoorKnockPattern(isReal: boolean, position: Vector3)
	task.spawn(function()
		if isReal then
			-- Rhythmic 2-1-2 human courier knock (Rule 5) — single-hit sample lets each beat ring cleanly
			local delays = { 0, 0.25, 0.85, 1.45, 1.70 }
			for _, offset in ipairs(delays) do
				task.delay(offset, function()
					self:PlaySfx("SfxBackdoorKnock", position, 1.0, 0.62)
				end)
			end
		else
			-- Erratic unsettling mimic knock outside 03:00
			local delays = { 0, 0.14, 0.27, 0.44, 0.58, 0.88, 1.01 }
			for _, offset in ipairs(delays) do
				task.delay(offset, function()
					self:PlaySfx("SfxBackdoorKnock", position, 0.84, 0.50)
				end)
			end
		end
	end)
end

function AtmosphereAudioController:SetStockroomVoiceActive(active: boolean)
	local function fadeStockLayer(snd: Sound?, targetVol: number, prevTween: Tween?): Tween?
		if prevTween then
			prevTween:Cancel()
		end
		if not snd then
			return nil
		end
		if active then
			if not snd.IsPlaying then
				snd.Volume = 0
				snd:Play()
			end
			local tw = TweenService:Create(snd, TweenInfo.new(0.65, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				Volume = targetVol,
			})
			tw:Play()
			return tw
		else
			if not snd.IsPlaying then
				return nil
			end
			local tw = TweenService:Create(snd, TweenInfo.new(0.85, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
				Volume = 0,
			})
			tw.Completed:Connect(function(playbackState)
				if playbackState == Enum.PlaybackState.Completed and snd and snd.Volume <= 0.01 then
					snd:Stop()
				end
			end)
			tw:Play()
			return tw
		end
	end

	stockVoiceTween = fadeStockLayer(emitterStockVoice, stockVoiceOrigVol, stockVoiceTween)
	stockEchoTween = fadeStockLayer(emitterStockEcho, stockEchoOrigVol, stockEchoTween)
end

function AtmosphereAudioController:SetLightMode(mode: LightMode)
	local prevMode = currentLightMode
	currentLightMode = mode
	for _, lightContainer in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
		applyStoreLightMode(lightContainer, mode)
	end

	local function setHumState(vol: number, spd: number)
		for _, hum in ipairs({ emitterHumAisles, emitterHumCounter }) do
			if hum then
				hum.Volume = vol
				hum.PlaybackSpeed = spd
			end
		end
	end

	if mode == "Outage" then
		for _, em in ipairs(CollectionService:GetTagged(Constants.Tags.EmergencyLight)) do
			for _, desc in ipairs(em:GetDescendants()) do
				if desc:IsA("Light") then
					desc.Enabled = true
				end
			end
			if em:IsA("Light") then
				em.Enabled = true
			end
		end
	else
		for _, em in ipairs(CollectionService:GetTagged(Constants.Tags.EmergencyLight)) do
			for _, desc in ipairs(em:GetDescendants()) do
				if desc:IsA("Light") then
					desc.Enabled = false
				end
			end
			if em:IsA("Light") then
				em.Enabled = false
			end
		end
	end

	-- Sound reactivity to LightMode transitions
	if mode == "Outage" then
		setHumState(0, 1.0)
		if emitterFreezer then
			emitterFreezer.Volume = 0
		end
		fadeTensionLoop(0, 1.0)
		if prevMode ~= "Outage" then
			self:PlaySfx("SfxSwitchClick", nil, 0.88, 0.35)
			self:PlaySfx("SfxPowerOutage", nil, 0.92, 2.6)
		end
	elseif mode == "Blue" then
		setHumState(humOrigVol, 0.72)
		if emitterFreezer then
			emitterFreezer.Volume = freezerOrigVol
		end
		fadeTensionLoop(0.32, 0.82)
	elseif mode == "Red" then
		setHumState(humOrigVol * 1.15, 1.18)
		if emitterFreezer then
			emitterFreezer.Volume = freezerOrigVol
		end
		fadeTensionLoop(0.42, 1.15)
		if prevMode ~= "Red" then
			self:PlaySfx("SfxHorrorStinger", nil, 0.9, 2.2)
		end
	else
		setHumState(humOrigVol, if currentShiftHour == 3 then 0.94 else 1.0)
		if emitterFreezer then
			emitterFreezer.Volume = freezerOrigVol
		end
		local targetVol, targetSpd = computeEffectiveTensionTarget()
		fadeTensionLoop(targetVol, targetSpd)
		if prevMode == "Outage" then
			self:PlaySfx("SfxSwitchClick", nil, 1.0, 0.6)
		end
	end

	refreshMuffleAndDistortion()
	refreshColorGrading()
	applyGraphicsSettings()
	updateBgmState()
	updateHeartbeatState(false)
	syncStoreRadioState()
end

function AtmosphereAudioController:SetPowerOutage(active: boolean)
	self:SetLightMode(if active then "Outage" else "Normal")
end

function AtmosphereAudioController:GetLightMode(): LightMode
	return currentLightMode
end

function AtmosphereAudioController:SetZoneLightsEnabled(zoneId: string, enabled: boolean)
	if currentLightMode == "Outage" then
		return
	end
	for _, lightContainer in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
		if lightContainer:GetAttribute(Constants.Attributes.ZoneId) == zoneId then
			for _, child in ipairs(lightContainer:GetDescendants()) do
				if child:IsA("Light") then
					child.Enabled = enabled
				end
			end
		end
	end
end

function AtmosphereAudioController:SetGlassesVision(active: boolean)
	local prev = isGlassesActive
	isGlassesActive = active
	for _, h in ipairs(glassesHighlights) do
		if h and h.Parent then
			h:Destroy()
		end
	end
	table.clear(glassesHighlights)

	local function hasHiddenAncestor(inst: Instance): boolean
		local cur = inst.Parent
		while cur and cur ~= workspace do
			if cur:GetAttribute(Constants.Attributes.IsHiddenInNakedEye) == true then
				return true
			end
			cur = cur.Parent
		end
		return false
	end

	local function setPartHiddenVisibility(p: BasePart, show: boolean)
		if p:GetAttribute("OrigTransparency") == nil then
			p:SetAttribute("OrigTransparency", if p.Transparency < 0.99 then p.Transparency else 0.15)
		end
		if show then
			local origT = tonumber(p:GetAttribute("OrigTransparency")) or 0.15
			p.Transparency = math.clamp(origT, 0, 0.85)
		else
			p.Transparency = 1
		end
	end

	for _, inst in ipairs(workspace:GetDescendants()) do
		if inst:GetAttribute(Constants.Attributes.IsHiddenInNakedEye) == true then
			if inst:IsA("BasePart") then
				setPartHiddenVisibility(inst, active)
				for _, child in ipairs(inst:GetDescendants()) do
					if child:IsA("Decal") or child:IsA("Texture") then
						child.Transparency = if active then 0 else 1
					elseif child:IsA("SurfaceGui") or child:IsA("BillboardGui") then
						child.Enabled = active
					end
				end
				if active and not hasHiddenAncestor(inst) then
					local hl = Instance.new("Highlight")
					hl.FillColor = Color3.fromRGB(175, 95, 255)
					hl.OutlineColor = Color3.fromRGB(240, 200, 255)
					hl.FillTransparency = 0.45
					hl.Parent = inst
					table.insert(glassesHighlights, hl)
				end
			elseif inst:IsA("Model") then
				local anomaly = AnomalyAura.IsAnomalyModel(inst)
				for _, child in ipairs(inst:GetDescendants()) do
					if child:IsA("BasePart") then
						-- an anomaly's Anchor is an always-invisible prompt holder, not part of what the glasses reveal
						if not (anomaly and child.Name == "Anchor") then
							setPartHiddenVisibility(child, active)
						end
					elseif child:IsA("Decal") or child:IsA("Texture") then
						child.Transparency = if active then 0 else 1
					elseif child:IsA("SurfaceGui") or child:IsA("BillboardGui") then
						child.Enabled = active
					end
				end
				-- anomalies get the red flame aura instead (AnomalyAura.luau)
				if active and not hasHiddenAncestor(inst) and not (AnomalyAura.Enabled() and AnomalyAura.IsAnomalyModel(inst)) then
					local hl = Instance.new("Highlight")
					hl.FillColor = Color3.fromRGB(175, 95, 255)
					hl.OutlineColor = Color3.fromRGB(240, 200, 255)
					hl.FillTransparency = 0.45
					hl.Parent = inst
					table.insert(glassesHighlights, hl)
				end
			end
		end
	end

	if prev ~= active then
		self:PlaySfx("SfxSwitchClick", nil, if active then 1.25 else 0.95, 0.25, 0.35, true)
	end

	if loopGlassesStatic then
		if active then
			loopGlassesStatic.Volume = 0.12
			loopGlassesStatic.PlaybackSpeed = 1.05
			if not loopGlassesStatic.IsPlaying then
				loopGlassesStatic:Play()
			end
		else
			loopGlassesStatic:Stop()
		end
	end

	refreshMuffleAndDistortion()
	refreshColorGrading()
	applyGraphicsSettings()
end

function AtmosphereAudioController:IsGlassesActive(): boolean
	return isGlassesActive
end

function AtmosphereAudioController:ApplyStrikeIntensity(strikes: number)
	local prevStrikes = currentStrikeLevel
	currentStrikeLevel = strikes
	hemorrhageTaskToken += 1
	local myToken = hemorrhageTaskToken

	if strikes <= 0 or strikes >= 3 then
		strikeHemorrhageBoost = 0
		muffleShockUntil = 0
		updateHeartbeatState(strikes > prevStrikes and strikes >= 3)
		updateBgmState()
		syncStoreRadioState()
		refreshMuffleAndDistortion()
		refreshColorGrading()
		applyGraphicsSettings()
		return
	end

	if strikes > prevStrikes then
		strikeHemorrhageBoost = 1
		local muffleDur = if strikes >= 2 then 3.4 else 2.6
		muffleShockUntil = os.clock() + muffleDur
		local muffleCleared = false
		updateHeartbeatState(false)
		updateBgmState()
		syncStoreRadioState()
		refreshMuffleAndDistortion()
		refreshColorGrading()
		applyGraphicsSettings()

		task.spawn(function()
			local started = os.clock()
			while hemorrhageTaskToken == myToken and currentStrikeLevel == strikes do
				local elapsed = os.clock() - started
				strikeHemorrhageBoost = math.clamp(1 - (elapsed / 7.0), 0, 1) ^ 1.25
				updateHeartbeatState(false)
				refreshColorGrading()
				if not muffleCleared and os.clock() >= muffleShockUntil then
					muffleCleared = true
					refreshMuffleAndDistortion()
				end
				if elapsed >= 7.0 and muffleCleared then
					strikeHemorrhageBoost = 0
					updateHeartbeatState(false)
					refreshColorGrading()
					break
				end
				task.wait(0.12)
			end
		end)
	else
		updateHeartbeatState(false)
		updateBgmState()
		syncStoreRadioState()
		refreshMuffleAndDistortion()
		refreshColorGrading()
		applyGraphicsSettings()
	end
end

return AtmosphereAudioController
