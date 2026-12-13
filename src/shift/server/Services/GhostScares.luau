--!strict
--[[
	Moon Mart — special-ghost jump scares (docs/12 E, package 3)
	A scare is a ~1.2 s lunge of the ghost's own R6 cast model at the camera with a scream and a screen shake
	(CutsceneController "GhostScare"); gameplay carries on afterwards, no death card. The Shift Haunter's bite
	stays reserved for deaths.
	  * Stockroom ghost (Ghost_StockroomStalker): periodically spawns crying in an empty stockroom (visible on
	    Stockroom CCTV, triggers subtle Stockroom ceiling light flicker). Entering Constants.StockroomBounds while
	    it is active triggers a jumpscare + RULE_13 strike.
	  * Freezer wraith: StoreDutyService calls ScareAll when the freezer door was left open too long.
	  * Mimic: answering the name-calling customer = scare + RULE_06 strike (NpcDirectorService).
	  * Thai Prankster Ghosts: GrannyCoin, TrickKid, ColdMealLady counter scares + strikes (NpcDirectorService).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage.Shared
local AudioConfig = require(Shared.Config.AudioConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local NightPacing = require(script.Parent.NightPacing)

local GhostScares = {}

-- Cast templates the client needs for the lunge (ServerStorage doesn't replicate)
local SCARE_MODELS = {
	"ghost_stockroom_stalker",
	"sghost_freezer_wraith",
	"ghost_mimic_customer",
	-- docs/14: the five ghosts that used to only stand still
	"ghost_backdoor_knocker",
	"ghost_unblinking_stare",
	"sghost_lens_phantom",
	"sghost_anomalous_corpse",
	"sghost_former_manager",
	-- 3 Thai Prankster Ghosts
	"prank_ghost_granny_coin",
	"prank_ghost_trick_kid",
	"prank_ghost_cold_meal_lady",
}
local rng = Random.new()
local shift: any = nil
local rules: any = nil
local strikes: any = nil
local cryingGhost: Model? = nil
local cryingUntil = 0
local savedStockroomFlicker: { [Instance]: any } = {}
local FLICKER_NONE_SENTINEL = "__NONE__"
local STOCKROOM_BASE_CHANCE = 0.22

local function isActive(): boolean
	return shift ~= nil and shift:GetPhase() == "ActiveShift" and shift:GetMode() == "shift"
end

local function participants(): { Player }
	return if shift and shift.GetParticipants then shift:GetParticipants() else Players:GetPlayers()
end

local function isAlive(p: Player): boolean
	return strikes == nil or strikes:IsAlive(p)
end

local function publishScareModels()
	local folder = ReplicatedStorage:FindFirstChild("GhostScareModels")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "GhostScareModels"
	end
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local npcs = if assets then assets:FindFirstChild("Npcs") else nil
	local fallbackTpl = if npcs then (npcs:FindFirstChild("ghost_mimic_customer") or npcs:FindFirstChild("ghost_unblinking_stare")) else nil
	for _, name in ipairs(SCARE_MODELS) do
		local tpl = if npcs then npcs:FindFirstChild(name) else nil
		local source = tpl or fallbackTpl
		if source and not (folder :: Folder):FindFirstChild(name) then
			local copy = source:Clone()
			copy.Name = name
			for _, d in ipairs(copy:GetDescendants()) do
				if d:IsA("LuaSourceContainer") or d:IsA("ProximityPrompt") then
					d:Destroy()
				end
			end
			copy.Parent = folder
		end
	end
	(folder :: Folder).Parent = ReplicatedStorage
end

-- The cue's sound id: a Studio override in SoundService.MoonMartAudio wins over AudioConfig
local function soundIdFor(cueId: string): string?
	local bank = SoundService:FindFirstChild("MoonMartAudio")
	local override = if bank then bank:FindFirstChild(cueId) else nil
	if override and override:IsA("Sound") then
		return override.SoundId
	end
	local cfg = AudioConfig[cueId]
	return if cfg then cfg.AssetId else nil
end

function GhostScares.Scare(player: Player, template: string, variant: string?)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	if not player.Parent then
		return
	end
	-- docs/17 C3: the jump scare shows that ghost to this player
	local okIndex, index = pcall(require, script.Parent:FindFirstChild("IndexService") :: ModuleScript)
	if okIndex and index and index.OnGhostScare then
		index:OnGhostScare(player, template)
	end
	if string.sub(template, 1, 12) == "prank_ghost_" then
		Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
			CueId = "SfxThaiJumpscare",
		})
	end
	Remotes.GetEvent("Shift", "CutsceneCommand"):FireClient(player, {
		Type = "GhostScare",
		Template = template,
		Variant = variant or "Lunge",
	})
end

function GhostScares.ScareAll(template: string, variant: string?)
	for _, p in ipairs(participants()) do
		if isAlive(p) then
			GhostScares.Scare(p, template, variant)
		end
	end
end

-- ---------------------------------------------------------------- the crying stockroom ghost
local function setStockroomFlicker(active: boolean)
	local map = workspace:FindFirstChild("MoonMartGreybox")
	if active then
		if not map then
			return
		end
		for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
			if inst:IsDescendantOf(map) and inst:GetAttribute(Constants.Attributes.ZoneId) == "Stockroom" then
				if savedStockroomFlicker[inst] == nil then
					local prev = inst:GetAttribute("AmbientFlicker")
					savedStockroomFlicker[inst] = if prev == nil then FLICKER_NONE_SENTINEL else prev
				end
				inst:SetAttribute("AmbientFlicker", "BallastSputter")
			end
		end
		-- One subtle initial Stockroom ceiling flicker pulse (no strike voice) so CCTV/corridor notices immediately
		Remotes.GetEvent("Shift", "RuleViolationFx"):FireAllClients({
			Mode = "Personal",
			ZoneId = "Stockroom",
			Duration = 2.0,
		})
	else
		for inst, prev in pairs(savedStockroomFlicker) do
			if inst and inst.Parent then
				inst:SetAttribute("AmbientFlicker", if prev == FLICKER_NONE_SENTINEL then nil else prev)
			end
		end
		table.clear(savedStockroomFlicker)
	end
end

local function isPosInStockroom(pos: Vector3, pad: number): boolean
	local b = Constants.StockroomBounds
	return pos.X >= (b.MinX - pad)
		and pos.X <= (b.MaxX + pad)
		and pos.Z >= (b.MinZ - pad)
		and pos.Z <= (b.MaxZ + pad)
		and pos.Y > -5
		and pos.Y < 16
end

local function anyLivingPlayerInStockroom(pad: number): boolean
	for _, p in ipairs(participants()) do
		if isAlive(p) then
			local root = if p.Character then p.Character:FindFirstChild("HumanoidRootPart") else nil
			if root and root:IsA("BasePart") and isPosInStockroom(root.Position, pad) then
				return true
			end
		end
	end
	return false
end

local function clearCryingGhost()
	if cryingGhost then
		cryingGhost:Destroy()
	end
	cryingGhost = nil
	setStockroomFlicker(false)
end

function GhostScares.IsStockroomGhostActive(): boolean
	return cryingGhost ~= nil and cryingGhost.Parent ~= nil
end

local function motor(model: Model, name: string): Motor6D?
	local m = model:FindFirstChild(name, true)
	return if m and m:IsA("Motor6D") then m else nil
end

-- Sitting on the floor, knees up, arms round them, head bowed (R6 joints, base C0s have no rotation)
local function poseSeated(model: Model)
	for _, name in ipairs({ "LeftHip", "RightHip" }) do
		local m = motor(model, name)
		if m then
			m.C0 = m.C0 * CFrame.Angles(math.rad(90), 0, 0)
		end
	end
	for _, name in ipairs({ "LeftShoulder", "RightShoulder" }) do
		local m = motor(model, name)
		if m then
			m.C0 = m.C0 * CFrame.Angles(math.rad(72), 0, 0)
		end
	end
	local neck = motor(model, "Neck")
	if neck then
		neck.C0 = neck.C0 * CFrame.Angles(math.rad(-32), 0, 0)
	end
end

local function findStockroomSpot(): CFrame?
	local b = Constants.StockroomBounds
	local ray = RaycastParams.new()
	ray.RespectCanCollide = true
	local overlap = OverlapParams.new()
	overlap.RespectCanCollide = true
	overlap.MaxParts = 1
	for _ = 1, 40 do
		local x = rng:NextNumber(b.MinX + 2.5, b.MaxX - 2.5)
		local z = rng:NextNumber(b.MinZ + 2.5, b.MaxZ - 2.5)
		local hit = workspace:Raycast(Vector3.new(x, 9, z), Vector3.new(0, -14, 0), ray)
		-- On the floor itself, never on a shelf or a crate
		if hit and hit.Normal.Y > 0.9 and hit.Position.Y < 1.2 then
			local cf = CFrame.new(x, hit.Position.Y, z) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
			if #workspace:GetPartBoundsInBox(cf + Vector3.new(0, 2.2, 0), Vector3.new(2.8, 3.6, 3.4), overlap) == 0 then
				return cf
			end
		end
	end
	return nil
end

local function spawnCryingGhost(): boolean
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return false
	end
	-- Never spawn while anyone is already inside (or stepping through the doorway of) the stockroom
	if anyLivingPlayerInStockroom(1.5) then
		return false
	end
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local npcs = if assets then assets:FindFirstChild("Npcs") else nil
	local tpl = if npcs then npcs:FindFirstChild("ghost_stockroom_stalker") else nil
	local spot = findStockroomSpot()
	if not tpl or not tpl:IsA("Model") or not spot then
		return false
	end
	local ghost = tpl:Clone()
	ghost.Name = "CryingStockroomGhost"
	ghost:SetAttribute("GhostScare", "StockroomCrying")
	ghost:SetAttribute(Constants.Attributes.NpcId, "Ghost_StockroomStalker")
	ghost:SetAttribute(Constants.Attributes.Archetype, "NormalGhost")
	poseSeated(ghost)
	-- Torso centre ~1.55 studs off the floor once the hips sit on it
	ghost:PivotTo(spot + Vector3.new(0, 1.55, 0))
	local head = ghost:FindFirstChild("Head", true)
	local soundId = soundIdFor("SfxGhostCrying")
	if head and head:IsA("BasePart") and soundId then
		local cry = Instance.new("Sound")
		cry.Name = "Crying"
		cry.SoundId = soundId
		cry.Looped = true
		cry.Volume = 0.72
		cry.RollOffMode = Enum.RollOffMode.LinearSquare
		cry.RollOffMinDistance = 5
		cry.RollOffMaxDistance = 38
		cry.Parent = head
		cry:Play()
	end
	ghost.Parent = workspace
	cryingGhost = ghost
	cryingUntil = os.clock() + Constants.GhostScares.StockroomLifetimeSeconds
	setStockroomFlicker(true)
	return true
end

local function redLightOn(): boolean
	return rules ~= nil and rules.GetLightMode ~= nil and rules:GetLightMode() == "Red"
end

-- Legacy door hook kept as a safe no-op: StockroomLureVoice is removed; entering Constants.StockroomBounds
-- while Ghost_StockroomStalker is active inside now triggers the jumpscare + RULE_13 strike directly.
function GhostScares.OnStockroomDoorOpened(_player: Player)
	return
end

function GhostScares.Reset()
	clearCryingGhost()
end

function GhostScares.Start(shiftStateService: any, ruleEngineService: any, strikeService: any)
	shift = shiftStateService
	rules = ruleEngineService
	strikes = strikeService
	publishScareModels()

	-- Spawn / expire the crying stockroom ghost (only when the stockroom is empty)
	task.spawn(function()
		while true do
			task.wait(Constants.GhostScares.StockroomCheckSeconds)
			if not isActive() then
				clearCryingGhost()
			elseif cryingGhost then
				if os.clock() > cryingUntil or redLightOn() then
					clearCryingGhost()
				end
			elseif not redLightOn()
				and not anyLivingPlayerInStockroom(1.5)
				and rng:NextNumber() < math.max(Constants.GhostScares.StockroomChance, STOCKROOM_BASE_CHANCE) * NightPacing.Get("EventChance")
			then
				spawnCryingGhost()
			end
		end
	end)

	-- Any living player entering Constants.StockroomBounds while the crying Stockroom Ghost is active -> Jumpscare + Strike
	task.spawn(function()
		while true do
			task.wait(0.2)
			local ghost = cryingGhost
			if ghost and ghost.Parent and isActive() and workspace:GetAttribute("ShiftClosing") ~= true then
				for _, p in ipairs(participants()) do
					local root = if p.Character then p.Character:FindFirstChild("HumanoidRootPart") else nil
					if root and root:IsA("BasePart") and isAlive(p) and isPosInStockroom(root.Position, 0) then
						clearCryingGhost()
						GhostScares.Scare(p, "ghost_stockroom_stalker", "Lunge")
						if rules and rules.ReportViolation then
							rules:ReportViolation("RULE_13", p)
						elseif strikes and strikes.AddStrike then
							strikes:AddStrike(p, "RULE_13")
						end
						break
					end
				end
			end
		end
	end)
end

return GhostScares
