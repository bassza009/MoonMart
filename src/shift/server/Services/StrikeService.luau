--!strict
--[[
	Moon Mart — Hybrid 3-Strike & Dead-Player CCTV Support Service
	Tracks personal 0..3 strikes (Strike 1/2 horror escalation, Strike 3 Jumpscare -> DeadCctvSpectator)
	and handles catastrophic Store-Wide Breaches + all-dead wipe detection.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local HaunterEncounter = require(script.Parent.ShiftHaunterEncounter)
local StorePower = require(script.Parent.StorePower)
local CctvAim = require(script.Parent.CctvAim)

type ServiceRegistry = Types.ServiceRegistry
type StrikeSnapshot = Types.StrikeSnapshot

local StrikeService = {
	Name = "StrikeService",
}

local profileStoreService: any = nil
local endingService: any = nil
local shiftStateService: any = nil
local ruleEngineService: any = nil -- only read by the Shift Haunter sightings (skip the red light)
local pocketService: any = nil -- docs/17: the revive yantra, and losing the pocket on elimination
local indexService: any = nil -- docs/17 C3: a strike from an Index subject means not survived
local npcDirectorService: any = nil
local inventoryService: any = nil

local playerStates: { [Player]: StrikeSnapshot } = {}
local pendingBites: { [Player]: StrikeSnapshot } = {}
-- Set by Eliminate(..., instant): the next death of that player skips the stare (red-light hunt catches)
local instantDeath: { [Player]: boolean } = {}
local storeWideBreachCount = 0
local totalTeamStrikes = 0

-- Dead-player CCTV support role: which camera each viewer is on, and Quick-Ping rate limiting
local CCTV_ACTIONS: { [string]: boolean } = { Enter = true, Switch = true, Exit = true, Aim = true }
local PING_KEYS: { [string]: boolean } = {
	["ping.ghost_counter"] = true,
	["ping.freezer_alert"] = true,
	["ping.backdoor_danger"] = true,
	["ping.breaker_help"] = true,
	["ping.rule_violation"] = true,
}
local PING_COOLDOWN_SECONDS = 1.5
local cctvViewers: { [Player]: number } = {}
local lastPingClock: { [Player]: number } = {}

-- Strikes only count during a live shift (not the tutorial, title menu, intro or after dawn), and only for
-- shift participants. Late NPC timers, door opens or look reports after ShiftEnded must not strike anyone.
local function isEnforcing(player: Player?): boolean
	if workspace:GetAttribute("ShiftClosing") == true then
		return false
	end
	if not shiftStateService then
		return true
	end
	if shiftStateService:GetPhase() ~= "ActiveShift" or shiftStateService:GetMode() ~= "shift" then
		return false
	end
	if player ~= nil and not shiftStateService:IsParticipant(player) then
		return false
	end
	return true
end

local function syncPlayerState(player: Player)
	local snap = playerStates[player]
	if not snap then
		return
	end
	if snap.Strikes >= 1 and workspace:GetAttribute("StoreRadioPlaying") == true then
		workspace:SetAttribute("StoreRadioPlaying", false)
	end
	Remotes.GetEvent("Shift", "StrikeUpdated"):FireAllClients(snap)
end

function StrikeService:Init(registry: ServiceRegistry)
	profileStoreService = registry.ProfileStoreService
	endingService = registry.EndingService
	shiftStateService = registry.ShiftStateService
	ruleEngineService = registry.RuleEngineService
	pocketService = registry.PocketService
	indexService = registry.IndexService
	npcDirectorService = registry.NpcDirectorService
	inventoryService = registry.InventoryService
end

function StrikeService:Start()
	HaunterEncounter.Start(shiftStateService, self, ruleEngineService)
	-- The client reports entering/switching/exiting CCTV. Echoing it back makes the client refresh its CCTV
	-- bar and hotbar, which is how the bar appears for dead spectators and hides after an [X] exit.
	local cctvRemote = Remotes.GetEvent("Shift", "CctvControl")
	cctvRemote.OnServerEvent:Connect(function(player: Player, action: unknown, camIndex: unknown, yawDeg: unknown, pitchDeg: unknown)
		if type(action) ~= "string" or not CCTV_ACTIONS[action] then
			return
		end
		-- the operator aiming the camera (CctvAim.luau); never echoed back
		if action == "Aim" then
			CctvAim.Set(player, camIndex, yawDeg, pitchDeg)
			return
		end
		-- a new feed or leaving the CCTV hands the camera they were aiming back to its auto-pan
		CctvAim.Release(player)
		if action == "Exit" then
			cctvViewers[player] = nil
		elseif StorePower.IsOut() then
			cctvViewers[player] = nil
			cctvRemote:FireClient(player, { Action = "Offline" })
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "alert.device_without_power", Severity = "Warning",
			})
			return
		else
			if type(camIndex) ~= "number" or camIndex ~= camIndex then
				return
			end
			cctvViewers[player] = math.clamp(math.floor(camIndex), 1, 64)
		end
		cctvRemote:FireClient(player, {
			Action = action,
			CamIndex = cctvViewers[player],
		})
	end)

	-- Quick-Ping: relay a whitelisted warning to every participant (sender included, as confirmation),
	-- tagged with the sender's CCTV camera so living teammates know where the danger is.
	local pingRemote = Remotes.GetEvent("Shift", "QuickPing")
	pingRemote.OnServerEvent:Connect(function(player: Player, data: unknown)
		if type(data) ~= "table" then
			return
		end
		local pingKey = (data :: { [string]: any }).PingKey
		if type(pingKey) ~= "string" or not PING_KEYS[pingKey] then
			return
		end
		local state = playerStates[player]
		if StorePower.IsOut() and state and state.IsCctvSpectator then
			return
		end
		if not shiftStateService
			or shiftStateService:GetPhase() ~= "ActiveShift"
			or not shiftStateService:IsParticipant(player)
		then
			return
		end
		local now = os.clock()
		local last = lastPingClock[player]
		if last and (now - last) < PING_COOLDOWN_SECONDS then
			return
		end
		lastPingClock[player] = now

		local payload = {
			PingKey = pingKey,
			FromName = player.DisplayName,
			CameraIndex = cctvViewers[player],
		}
		for _, recipient in ipairs(shiftStateService:GetParticipants()) do
			pingRemote:FireClient(recipient, payload)
		end
	end)
end

-- Who is watching which CCTV feed right now (camera index, the client's numbering). Read-only for callers
-- (LensPhantom, docs/14 §4).
function StrikeService:GetCctvViewers(): { [Player]: number }
	return cctvViewers
end

function StrikeService:SetCctvPower(out: boolean)
	if out then
		for player in pairs(cctvViewers) do
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "alert.device_without_power", Severity = "Warning",
			})
		end
		table.clear(cctvViewers)
	end
	Remotes.GetEvent("Shift", "CctvControl"):FireAllClients({ Action = "Power", Out = out })
end

-- Called when a participant leaves a running shift via Return to Menu (they stay in the server).
function StrikeService:OnParticipantLeft(player: Player)
	pendingBites[player] = nil
	HaunterEncounter.ClearPlayer(player)
	cctvViewers[player] = nil
	lastPingClock[player] = nil
	self:CheckPartyEliminated()
end

function StrikeService:RegisterPlayer(player: Player)
	playerStates[player] = {
		UserId = player.UserId,
		Strikes = 0,
		MaxStrikes = Constants.MaxStrikes,
		IsAlive = true,
		IsCctvSpectator = false,
		LastRuleId = nil,
		ViolatedRules = {},
		EliminatedAtSec = nil,
		EliminatedClock = nil,
	}
	syncPlayerState(player)
end

function StrikeService:UnregisterPlayer(player: Player)
	pendingBites[player] = nil
	HaunterEncounter.ClearPlayer(player)
	playerStates[player] = nil
	cctvViewers[player] = nil
	lastPingClock[player] = nil
	self:CheckPartyEliminated()
end

function StrikeService:GetSnapshot(player: Player): StrikeSnapshot?
	return playerStates[player]
end

function StrikeService:IsAlive(player: Player): boolean
	local snap = playerStates[player]
	return snap ~= nil and snap.IsAlive
end

function StrikeService:GetLivingPlayerCount(): number
	local count = 0
	for player, snap in pairs(playerStates) do
		if snap.IsAlive
			and (not shiftStateService or not shiftStateService.IsParticipant or shiftStateService:IsParticipant(player))
		then
			count += 1
		end
	end
	return count
end

function StrikeService:GetStoreWideBreachCount(): number
	return storeWideBreachCount
end

function StrikeService:GetTotalTeamStrikes(): number
	return totalTeamStrikes
end

local function resolveViolationZone(pos: Vector3?): string?
	if not pos then
		return nil
	end
	if pos.X >= 6 and pos.X <= 27 and pos.Z >= 41 and pos.Z <= 50 then
		return "MicrowaveCorner"
	elseif pos.X >= -8 and pos.X <= 27 and pos.Z >= 34 and pos.Z <= 50 then
		return "CounterArea"
	elseif pos.X >= -38 and pos.X <= -23 and pos.Z >= 20 and pos.Z <= 36 then
		return "StaffRestroom"
	elseif pos.X >= -38 and pos.X <= -23 and pos.Z >= -50 and pos.Z <= -18 then
		return "ManagerOffice"
	elseif pos.X >= -17 and pos.X <= 27 and pos.Z >= -50 and pos.Z <= -20 then
		return "Stockroom"
	elseif pos.X >= -38 and pos.X <= -17 and pos.Z >= -18 and pos.Z <= 50 then
		return if pos.Z >= 36 then "BackdoorAlley" else "EmployeeRoom"
	elseif pos.X >= -16 and pos.X <= 24 and pos.Z >= -20 and pos.Z <= -12 then
		return "FreezerWall"
	elseif pos.X >= -16 and pos.X <= 26 and pos.Z >= -12 and pos.Z <= 34 then
		return "Aisles1To3"
	end
	return nil
end

local function emitPersonalViolationFx(player: Player, newStrikes: number)
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local offenderPos: Vector3? = if root and root:IsA("BasePart") then root.Position else nil
	local zoneId = resolveViolationZone(offenderPos)
	if npcDirectorService and npcDirectorService.TriggerViolationStare then
		npcDirectorService:TriggerViolationStare(player, 5.0)
	end
	local fxEvent = Remotes.GetEvent("Shift", "RuleViolationFx")
	fxEvent:FireClient(player, {
		Mode = "Personal",
		OffenderUserId = player.UserId,
		OffenderPos = offenderPos,
		ZoneId = zoneId,
		SoundStrike = newStrikes,
		Duration = 5.0,
	})
	for _, other in ipairs(Players:GetPlayers()) do
		if other ~= player then
			fxEvent:FireClient(other, {
				Mode = "Personal",
				OffenderUserId = player.UserId,
				OffenderPos = offenderPos,
				ZoneId = zoneId,
				Duration = 5.0,
			})
		end
	end
end

function StrikeService:AddStrike(player: Player, ruleId: string, sourceNpcModel: Model?, suppressViolationFx: boolean?): number?
	local snap = playerStates[player]
	if not snap or not snap.IsAlive then
		return nil
	end
	if not isEnforcing(player) then
		return nil
	end

	snap.Strikes = math.min(Constants.MaxStrikes, snap.Strikes + 1)
	snap.LastRuleId = ruleId
	if indexService then
		indexService:OnStrike(player, ruleId)
	end
	if not snap.ViolatedRules then
		snap.ViolatedRules = {}
	end
	table.insert(snap.ViolatedRules :: { string }, ruleId)
	totalTeamStrikes += 1

	if not suppressViolationFx then
		emitPersonalViolationFx(player, snap.Strikes)
	end

	if profileStoreService then
		local profile = profileStoreService:GetProfile(player)
		if profile then
			profile.Stats.TotalStrikes += 1
		end
		profileStoreService:UnlockCodexRule(player, ruleId)
	end

	if snap.Strikes >= Constants.MaxStrikes then
		-- docs/17: a revive yantra in the pocket stops one elimination a night (3rd strike or an instant kill)
		if pocketService and pocketService:TryYantraSave(player) then
			snap.Strikes = math.min(Constants.MaxStrikes - 1, pocketService:GetStrikesAfterRevive())
			instantDeath[player] = nil
			syncPlayerState(player)
			return snap.Strikes
		end
		if pocketService then
			pocketService:LosePocket(player)
		end
		snap.IsAlive = false
		if inventoryService and inventoryService.OnPlayerEliminated then
			inventoryService:OnPlayerEliminated(player)
		end
		snap.AwaitingBite = true
		snap.IsCctvSpectator = false
		snap.EliminatedAtSec = if shiftStateService and shiftStateService.GetElapsedSeconds
			then shiftStateService:GetElapsedSeconds()
			else 0
		local curHour = if shiftStateService then shiftStateService:GetCurrentHour() else 0
		snap.EliminatedClock = if shiftStateService and shiftStateService.GetFormattedClock
			then shiftStateService:GetFormattedClock()
			else string.format("%02d:00", curHour)
		syncPlayerState(player)

		pendingBites[player] = snap
		if self:GetLivingPlayerCount() == 0 and shiftStateService then
			shiftStateService:StopClock()
		end
		-- Caught by the hunting Haunter (red light): straight into the bite, no stare and no "กฎ..ก็ต้องเป็นกฎสิ"
		local instant = instantDeath[player] == true
		instantDeath[player] = nil
		if not instant then
			HaunterEncounter.BeginStare(player)
		end
		task.delay(if instant then 0 else 3, function()
			if pendingBites[player] ~= snap then return end
			-- The stare's Haunter lunges from where it sat (CutsceneController starts the bite's rush there)
			local stareAnchor = HaunterEncounter.GetAnchor(player)
			HaunterEncounter.ClearPlayer(player)
			snap.AwaitingBite = nil
			syncPlayerState(player)
			local livingLeft = self:GetLivingPlayerCount()
			Remotes.GetEvent("Shift", "CutsceneCommand"):FireClient(player, {
				Type = "Jumpscare",
				RuleId = ruleId,
				SourceNpcModel = sourceNpcModel,
				AllEliminated = livingLeft == 0,
				LivingCount = livingLeft,
				Hour = curHour,
				NoVoice = instant,
				HaunterAnchor = stareAnchor,
			})
			task.delay(0.15, function()
				if pendingBites[player] ~= snap then return end
				local char = player.Character
				if char and player.Parent then
					local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
					if hrp then
						hrp.Anchored = true
						hrp.AssemblyLinearVelocity = Vector3.zero
						hrp.AssemblyAngularVelocity = Vector3.zero
					end
					char:PivotTo(CFrame.new(0, -250, 0))
				end
			end)
			task.delay(2.3, function()
				if pendingBites[player] ~= snap then return end
				pendingBites[player] = nil
				self:CheckPartyEliminated()
			end)
		end)
	else
		syncPlayerState(player)
	end
	return snap.Strikes
end

-- Instant death whatever the strike count (pulled out of a hiding spot, caught in the red light): the same stare +
-- bite as a 3rd strike. The amulet can't save anyone from this.
-- instant: skip the 3-second stare and the voice line and go straight to the bite (caught by the red-light hunt)
function StrikeService:Eliminate(player: Player, ruleId: string, sourceNpcModel: Model?, instant: boolean?)
	local snap = playerStates[player]
	if not snap or not snap.IsAlive or not isEnforcing(player) then
		return
	end
	if instant then
		instantDeath[player] = true
	end
	snap.Strikes = Constants.MaxStrikes - 1
	self:AddStrike(player, ruleId, sourceNpcModel)
end

function StrikeService:EnterDeadCctvSpectate(player: Player)
	local snap = playerStates[player]
	if not snap or snap.IsAlive or snap.AwaitingBite then
		return
	end
	snap.IsCctvSpectator = true
	syncPlayerState(player)
end

function StrikeService:ResetForNewShift()
	table.clear(pendingBites)
	table.clear(instantDeath) -- docs/24 F: a red-light catch never carries into the next shift
	HaunterEncounter.Reset()
	table.clear(cctvViewers)
	table.clear(lastPingClock)
	storeWideBreachCount = 0
	totalTeamStrikes = 0
	for _, player in ipairs(Players:GetPlayers()) do
		self:RegisterPlayer(player)
	end
end

function StrikeService:TriggerStoreWideBreach(ruleId: string)
	if not isEnforcing(nil) then
		return
	end
	storeWideBreachCount += 1

	Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
		RuleId = ruleId,
		MessageKey = "strike.store_breach",
		Severity = "StoreWideBreach",
	})

	local anyStruck = false
	local strikeByPlayer: { [Player]: number } = {}
	for _, player in ipairs(Players:GetPlayers()) do
		if self:IsAlive(player)
			and (not shiftStateService or not shiftStateService.IsParticipant or shiftStateService:IsParticipant(player))
		then
			local newStrike = self:AddStrike(player, ruleId, nil, true)
			if newStrike then
				anyStruck = true
				strikeByPlayer[player] = newStrike
			end
		end
	end

	if anyStruck then
		if npcDirectorService and npcDirectorService.TriggerViolationStare then
			npcDirectorService:TriggerViolationStare(nil, 5.0)
		end
		local fxEvent = Remotes.GetEvent("Shift", "RuleViolationFx")
		for _, p in ipairs(Players:GetPlayers()) do
			fxEvent:FireClient(p, {
				Mode = "StoreWide",
				SoundStrike = strikeByPlayer[p],
				Duration = 5.0,
			})
		end
	end
end

function StrikeService:HasPendingBites(): boolean
	return next(pendingBites) ~= nil
end

function StrikeService:CheckPartyEliminated()
	if shiftStateService and shiftStateService:GetMode() == "tutorial" then
		return
	end
	if shiftStateService and shiftStateService:GetPhase() ~= "ActiveShift" then
		return
	end
	local activeCount = if shiftStateService and shiftStateService.GetParticipants
		then #shiftStateService:GetParticipants()
		else #Players:GetPlayers()
	if activeCount > 0 and self:GetLivingPlayerCount() == 0 then
		if shiftStateService then
			shiftStateService:StopClock()
		end
		if self:HasPendingBites() then return end
		if shiftStateService then shiftStateService:TransitionTo("ShiftEnded") end
		if endingService then
			endingService:EvaluateAndFinish("AllEliminated")
		end
	end
end

return StrikeService
