--!strict
--[[
	Moon Mart — 13-Rule Engine Service
	Enforces all 13 Night Shift rules server-authoritatively:
	- Rule 1: Stay inside premises (back alley up to parking streetlamp line)
	- Rule 2/3/5/8: Enforced via StoreDutyService + reported violations
	- Rule 4: 03:00 dumpster disposal + 10s (14s Nightmare) no-look-back check
	- Rule 6/7: Enforced via NpcDirectorService + Restroom occupancy intrusion check
	- Rule 9: Cashier counter must not stay unattended > 180s (120s Nightmare)
	- Rule 10.1: Blue Light no-face-look check via LookAtReport
	- Rule 10.2: Red Light stock placement check via StoreDutyService
	- Rule 11: Anomaly Glasses max wear timer (12s / 8s Nightmare)
	- Rule 12: Back-turned microwave/drink prep no-turn-around check
	- Rule 13: Forbidden to enter Stockroom during StockroomLureVoice
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local RulesConfig = require(Shared.Config.RulesConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local GhostScares = require(script.Parent.GhostScares)

type LightMode = Types.LightMode
type RuleDefinition = Types.RuleDefinition
type ServiceRegistry = Types.ServiceRegistry

local RuleEngineService = {
	Name = "RuleEngineService",
}

local strikeService: any = nil
local shiftStateService: any = nil
local inventoryService: any = nil

local activeRuleIds: { [string]: boolean } = {}
local lookAtAccumulator: { [Player]: number } = {}
local lastLookReportTime: { [Player]: number } = {}
local lastFacingReportTime: { [Player]: number } = {}
local violationCooldowns: { [string]: number } = {}

-- Spatial & Rule state trackers
local outsideAccumulator: { [Player]: number } = {}
local outsideWarned: { [Player]: boolean } = {}
local glassesWearing: { [Player]: boolean } = {}
local glassesWearAccumulator: { [Player]: number } = {}
local dumpsterNoLookUntil: { [Player]: number } = {}
local dumpsterGraceStart: { [Player]: number } = {}
local backTurnPrepUntil: { [Player]: number } = {}
local backTurnGraceStart: { [Player]: number } = {}
-- RULE_13 forbids ENTERING the stockroom while the lure voice plays. Players already inside when it
-- starts (or who were just punished for this entry) are exempt until they step back out.
local stockroomLureExempt: { [Player]: boolean } = {}

local counterUnattendedSeconds = 0
local restroomOccupiedUntil = 0
local stockroomLureUntil = 0
-- docs/12 C: while the red-light hunt runs, RULE_09 (counter unattended) is paused and any personal rule breach is
-- handed to the hunt (the Shift Haunter teleports to the breaker and eats them) instead of becoming a strike.
local huntBreachHandler: ((player: Player, ruleId: string, sourceModel: Model?) -> ())? = nil
local currentLightMode: LightMode = "Normal"
local cachedDumpsterPart: BasePart? = nil

local function isNightmare(): boolean
	return shiftStateService ~= nil and shiftStateService:GetDifficulty() == "Nightmare"
end

-- Rules are only enforced during a live shift (not tutorial, menu, intro or after dawn) and only against
-- shift participants. StrikeService guards the same thing; checking here also suppresses stingers/alerts.
local function isEnforcing(player: Player?): boolean
	if workspace:GetAttribute("ShiftClosing") == true then
		return false
	end
	if not shiftStateService then
		return false
	end
	if shiftStateService:GetPhase() ~= "ActiveShift" or shiftStateService:GetMode() ~= "shift" then
		return false
	end
	if player ~= nil and not shiftStateService:IsParticipant(player) then
		return false
	end
	return true
end

local function isInBoundsXZ(pos: Vector3, bounds: { MinX: number, MaxX: number, MinZ: number, MaxZ: number }): boolean
	return pos.X >= bounds.MinX and pos.X <= bounds.MaxX and pos.Z >= bounds.MinZ and pos.Z <= bounds.MaxZ
end

local function getPlayerRoot(player: Player): BasePart?
	local char = player.Character
	return if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
end

local function getDumpsterPart(): BasePart?
	if cachedDumpsterPart and cachedDumpsterPart.Parent then
		return cachedDumpsterPart
	end
	for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.DisposalDumpster)) do
		if inst:IsA("BasePart") then
			cachedDumpsterPart = inst
			return inst
		elseif inst:IsA("Model") and inst.PrimaryPart then
			cachedDumpsterPart = inst.PrimaryPart
			return inst.PrimaryPart
		end
	end
	return nil
end

function RuleEngineService:Init(registry: ServiceRegistry)
	strikeService = registry.StrikeService
	shiftStateService = registry.ShiftStateService
	inventoryService = registry.InventoryService
end

function RuleEngineService:Start()
	Remotes.GetEvent("Shift", "LookAtReport").OnServerEvent:Connect(function(player: Player, targetModel: unknown, dtReport: unknown)
		self:HandleLookAtReport(player, targetModel, dtReport)
	end)

	Remotes.GetEvent("Shift", "CameraFacingReport").OnServerEvent:Connect(function(player: Player, lookVector: unknown)
		self:HandleCameraFacingReport(player, lookVector)
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		outsideAccumulator[player] = nil
		outsideWarned[player] = nil
		glassesWearing[player] = nil
		glassesWearAccumulator[player] = nil
		dumpsterNoLookUntil[player] = nil
		dumpsterGraceStart[player] = nil
		backTurnPrepUntil[player] = nil
		backTurnGraceStart[player] = nil
		lookAtAccumulator[player] = nil
		lastLookReportTime[player] = nil
		lastFacingReportTime[player] = nil
		stockroomLureExempt[player] = nil
	end)

	-- 0.5s Passive Spatial & State Loop
	task.spawn(function()
		while true do
			local dt = task.wait(0.5)
			self:TickPassiveRules(dt)
		end
	end)
end

function RuleEngineService:TickPassiveRules(dt: number)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	if not shiftStateService or shiftStateService:GetPhase() ~= "ActiveShift" then
		return
	end
	if not strikeService then
		return
	end

	local now = os.clock()
	local nightmare = isNightmare()
	local anyAliveInCounter = false
	local livingPlayers: { Player } = {}

	for _, player in ipairs(Players:GetPlayers()) do
		if (not shiftStateService or not shiftStateService.IsParticipant or shiftStateService:IsParticipant(player))
			and strikeService:IsAlive(player)
		then
			table.insert(livingPlayers, player)
			local root = getPlayerRoot(player)
			if root then
				local pos = root.Position

				-- Rule 1: Store premises bounds
				if not isInBoundsXZ(pos, Constants.PremisesBounds) then
					outsideAccumulator[player] = (outsideAccumulator[player] or 0) + dt
					if not outsideWarned[player] then
						outsideWarned[player] = true
						Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
							MessageKey = "alert.outside_warning",
							Severity = "Warning",
						})
					end
					local outsideLimit = if nightmare then 1.0 else 2.0
					if outsideAccumulator[player] >= outsideLimit then
						outsideAccumulator[player] = 0
						outsideWarned[player] = false
						self:ReportViolation("RULE_01", player)
					end
				else
					outsideAccumulator[player] = 0
					outsideWarned[player] = false
				end

				-- Rule 7: Forbidden to enter StaffRestroom while occupied
				if now < restroomOccupiedUntil and isInBoundsXZ(pos, Constants.RestroomBounds) then
					self:ReportViolation("RULE_07", player)
				end

				-- Rule 9: Check if inside CounterArea
				if isInBoundsXZ(pos, Constants.CounterBounds) then
					anyAliveInCounter = true
				end

				-- Rule 13 (docs/12 E): opening the stockroom door during StockroomLureVoice is the breach now, together
				-- with the stockroom ghost's scare (DoorService -> GhostScares.OnStockroomDoorOpened reports it).
			end

			-- Rule 11: Anomaly Glasses wear duration check
			if glassesWearing[player] then
				glassesWearAccumulator[player] = (glassesWearAccumulator[player] or 0) + dt
				local maxGlasses = if nightmare then 8 else Constants.GlassesMaxWearSeconds
				if glassesWearAccumulator[player] >= maxGlasses then
					glassesWearAccumulator[player] = 0
					glassesWearing[player] = false
					if inventoryService then
						inventoryService:ForceRemoveGlasses(player)
					end
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "alert.glasses_overuse",
						Severity = "Warning",
					})
					self:ReportViolation("RULE_11", player)
				end
			else
				glassesWearAccumulator[player] = math.max(0, (glassesWearAccumulator[player] or 0) - dt * 1.5)
			end
		end
	end

	-- Rule 9: Counter unattended timer (only runs in shift mode with living players)
	if #livingPlayers > 0 and shiftStateService:GetMode() == "shift" and huntBreachHandler == nil then
		if anyAliveInCounter then
			counterUnattendedSeconds = 0
		else
			counterUnattendedSeconds += dt
			local maxCounterAway = if nightmare then 40 else Constants.CounterMaxUnattendedSeconds
			if counterUnattendedSeconds >= maxCounterAway then
				counterUnattendedSeconds = math.max(0, maxCounterAway - 60)
				self:ReportViolation("RULE_09", livingPlayers[1])
			end
		end
	end

	-- Clear expired prep timers safely
	for p, untilClock in pairs(backTurnPrepUntil) do
		if now >= untilClock then
			backTurnPrepUntil[p] = nil
			Remotes.GetEvent("Shift", "AudioCue"):FireClient(p, {
				CueId = "SfxMicrowaveBeep",
				Pitch = 1.25,
			})
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(p, {
				MessageKey = "alert.prep_done",
				Severity = "Info",
			})
		end
	end
end

function RuleEngineService:OnHourChanged(hour: number)
	for _, rule in ipairs(RulesConfig) do
		if hour >= rule.ActiveFromHour then
			activeRuleIds[rule.Id] = true
		end
	end
end

function RuleEngineService:IsRuleActive(ruleId: string): boolean
	return activeRuleIds[ruleId] == true
end

function RuleEngineService:GetRuleDefinition(ruleId: string): RuleDefinition?
	for _, rule in ipairs(RulesConfig) do
		if rule.Id == ruleId then
			return rule
		end
	end
	return nil
end

function RuleEngineService:HandleLookAtReport(player: Player, targetModel: unknown, dtReport: unknown)
	if not strikeService or not strikeService:IsAlive(player) or not isEnforcing(player) then
		return
	end
	if typeof(targetModel) ~= "Instance" or not (targetModel :: Instance):IsA("Model") then
		return
	end
	if type(dtReport) ~= "number" or dtReport <= 0 or dtReport > 0.5 then
		return
	end

	local now = os.clock()
	if lastLookReportTime[player] and (now - lastLookReportTime[player]) < 0.08 then
		return
	end
	lastLookReportTime[player] = now

	local model = targetModel :: Model
	local playerRoot = getPlayerRoot(player)
	local targetRoot = model.PrimaryPart
	if not playerRoot or not targetRoot then
		return
	end

	if (playerRoot.Position - targetRoot.Position).Magnitude > Constants.LookAtMaxDistance then
		return
	end

	local isBlueLightHazard = currentLightMode == "Blue"
	local hasEyeHazard = model:GetAttribute("EyeContactHazard") == true
	if not isBlueLightHazard and not hasEyeHazard then
		lookAtAccumulator[player] = 0
		return
	end

	local maxTolerance = if isNightmare() then 1.0 else 1.5
	lookAtAccumulator[player] = (lookAtAccumulator[player] or 0) + dtReport
	if lookAtAccumulator[player] >= maxTolerance then
		lookAtAccumulator[player] = 0
		self:ReportViolation("RULE_10", player, model)
		if model:GetAttribute(Constants.Attributes.NpcId) == "Ghost_UnblinkingStare" then
			GhostScares.Scare(player, "ghost_unblinking_stare", "Lunge") -- docs/14 §3
		end
	end
end

function RuleEngineService:HandleCameraFacingReport(player: Player, lookVectorRaw: unknown)
	if not strikeService or not strikeService:IsAlive(player) or not isEnforcing(player) then
		return
	end
	if typeof(lookVectorRaw) ~= "Vector3" then
		return
	end
	local lookVec = (lookVectorRaw :: Vector3)
	if lookVec.Magnitude < 0.01 then
		return
	end
	lookVec = lookVec.Unit

	local now = os.clock()
	if lastFacingReportTime[player] and (now - lastFacingReportTime[player]) < 0.1 then
		return
	end
	lastFacingReportTime[player] = now

	-- Rule 4: Do NOT look at the dumpster right after the 03:00 disposal (hidden timer)
	local noLookUntil = dumpsterNoLookUntil[player]
	if noLookUntil and now < noLookUntil then
		-- dumpsterGraceStart holds the moment checking begins (dump time + turn-away grace)
		if now >= (dumpsterGraceStart[player] or 0) then
			local dumpsterPart = getDumpsterPart()
			local root = getPlayerRoot(player)
			if dumpsterPart and root then
				local toDumpster = Vector3.new(dumpsterPart.Position.X - root.Position.X, 0, dumpsterPart.Position.Z - root.Position.Z)
				local lookXZ = Vector3.new(lookVec.X, 0, lookVec.Z)
				if toDumpster.Magnitude > 1.5 and lookXZ.Magnitude > 0.1 then
					if toDumpster.Unit:Dot(lookXZ.Unit) >= 0.72 then
						dumpsterNoLookUntil[player] = nil
						self:ReportViolation("RULE_04", player)
					end
				end
			end
		end
	end

	-- Rule 12: Do NOT turn forward (North -Z toward customer side) while prepping food/drink
	local prepUntil = backTurnPrepUntil[player]
	if prepUntil and now < prepUntil then
		if (now - (backTurnGraceStart[player] or 0)) > 0.85 then
			if lookVec.Z < -0.35 then
				backTurnPrepUntil[player] = nil
				self:ReportViolation("RULE_12", player)
			end
		end
	end
end

function RuleEngineService:StartDumpsterNoLookBack(player: Player)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	local now = os.clock()
	local grace = if isNightmare() then Constants.DumpsterNoLookNightmareGraceSeconds else Constants.DumpsterNoLookGraceSeconds
	local window = if isNightmare() then Constants.DumpsterNoLookNightmareSeconds else Constants.DumpsterNoLookBackSeconds
	dumpsterGraceStart[player] = now + grace
	dumpsterNoLookUntil[player] = now + grace + window
end

function RuleEngineService:StartBackTurnPrep(player: Player, durationSeconds: number?)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	local now = os.clock()
	local dur = durationSeconds or (if isNightmare() then 7 else Constants.BackTurnPrepSeconds)
	backTurnGraceStart[player] = now
	backTurnPrepUntil[player] = now + dur
end

function RuleEngineService:StopBackTurnPrep(player: Player)
	backTurnPrepUntil[player] = nil
end

function RuleEngineService:SetRestroomOccupied(durationSeconds: number)
	restroomOccupiedUntil = os.clock() + durationSeconds
end

function RuleEngineService:IsRestroomOccupied(): boolean
	return os.clock() < restroomOccupiedUntil
end

function RuleEngineService:GetRestroomRemainingSeconds(): number
	return math.max(0, restroomOccupiedUntil - os.clock())
end

function RuleEngineService:SetLightMode(mode: LightMode)
	currentLightMode = mode
end

function RuleEngineService:GetLightMode(): LightMode
	return currentLightMode
end

function RuleEngineService:SetStockroomLureActive(active: boolean, durationSeconds: number?)
	table.clear(stockroomLureExempt)
	if active then
		stockroomLureUntil = os.clock() + (durationSeconds or 22)
		-- Whoever is already inside (e.g. fetching a StockCrate) did not "enter" during the voice.
		for _, player in ipairs(Players:GetPlayers()) do
			local root = getPlayerRoot(player)
			if root and isInBoundsXZ(root.Position, Constants.StockroomBounds) then
				stockroomLureExempt[player] = true
			end
		end
	else
		stockroomLureUntil = 0
	end
end

function RuleEngineService:IsStockroomLureActive(): boolean
	return os.clock() < stockroomLureUntil
end

function RuleEngineService:SetPlayerWearingGlasses(player: Player, wearing: boolean)
	glassesWearing[player] = wearing
end

function RuleEngineService:IsPlayerWearingGlasses(player: Player): boolean
	return glassesWearing[player] == true
end

function RuleEngineService:GetGlassesMaxWearSeconds(): number
	return if isNightmare() then 8 else Constants.GlassesMaxWearSeconds
end

function RuleEngineService:BeginClosing()
	table.clear(lookAtAccumulator)
	table.clear(outsideAccumulator)
	table.clear(outsideWarned)
	table.clear(glassesWearAccumulator)
	table.clear(dumpsterNoLookUntil)
	table.clear(dumpsterGraceStart)
	table.clear(backTurnPrepUntil)
	table.clear(backTurnGraceStart)
	counterUnattendedSeconds = 0
	restroomOccupiedUntil = 0
	self:SetStockroomLureActive(false)
	self:SetLightMode("Normal")
end

function RuleEngineService:ResetForNewShift()
	table.clear(activeRuleIds)
	table.clear(lookAtAccumulator)
	table.clear(lastLookReportTime)
	table.clear(lastFacingReportTime)
	table.clear(violationCooldowns)
	table.clear(outsideAccumulator)
	table.clear(outsideWarned)
	table.clear(glassesWearing)
	table.clear(glassesWearAccumulator)
	table.clear(dumpsterNoLookUntil)
	table.clear(dumpsterGraceStart)
	table.clear(backTurnPrepUntil)
	table.clear(backTurnGraceStart)
	table.clear(stockroomLureExempt)
	counterUnattendedSeconds = 0
	restroomOccupiedUntil = 0
	stockroomLureUntil = 0
	currentLightMode = "Normal"
	huntBreachHandler = nil
end

-- Red-light hunt (RedLightHunt.luau): nil turns it off again.
function RuleEngineService:SetHuntBreachHandler(handler: ((player: Player, ruleId: string, sourceModel: Model?) -> ())?)
	huntBreachHandler = handler
end

function RuleEngineService:IsHuntActive(): boolean
	return huntBreachHandler ~= nil
end

function RuleEngineService:GetPlayerHudExtras(player: Player): { [string]: any }
	local now = os.clock()
	return {
		CounterAwaySec = math.floor(counterUnattendedSeconds),
		CounterAwayMax = if isNightmare() then 40 else Constants.CounterMaxUnattendedSeconds,
		LightMode = currentLightMode,
		StockroomVoice = now < stockroomLureUntil,
		RestroomOccupiedSec = math.ceil(math.max(0, restroomOccupiedUntil - now)),
		DumpsterNoLookSec = 0, -- rule 4 timer is deliberately hidden from the player
		BackTurnPrepSec = math.ceil(math.max(0, (backTurnPrepUntil[player] or 0) - now)),
		GlassesOn = glassesWearing[player] == true,
		GlassesWearSec = math.floor((glassesWearAccumulator[player] or 0) * 10) / 10,
		GlassesMaxSec = self:GetGlassesMaxWearSeconds(),
	}
end

function RuleEngineService:ReportViolation(ruleId: string, offendingPlayer: Player?, sourceModel: Model?)
	local ruleDef = self:GetRuleDefinition(ruleId)
	if not ruleDef then
		return
	end
	if not isEnforcing(offendingPlayer) then
		return
	end

	-- Store-wide breaches already strike every living participant, so they share ONE cooldown per rule.
	-- Keying them per offender let N simultaneous offenders deal N strikes to the whole team at once.
	local isStoreWide = ruleDef.Severity == "StoreWideBreach"
	local key = if isStoreWide or offendingPlayer == nil
		then `STORE_{ruleId}`
		else `{offendingPlayer.UserId}_{ruleId}`
	local now = os.clock()
	if violationCooldowns[key] and (now - violationCooldowns[key]) < 6.0 then
		return
	end
	violationCooldowns[key] = now

	if isStoreWide then
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxHorrorStinger",
			Pitch = 0.92,
			MaxDuration = 2.6,
		})
		if strikeService then
			strikeService:TriggerStoreWideBreach(ruleId)
		end
	elseif offendingPlayer ~= nil and huntBreachHandler then
		-- docs/12 C: any rule breach during the red-light hunt = the Shift Haunter comes for that player (death)
		huntBreachHandler(offendingPlayer, ruleId, sourceModel)
	elseif offendingPlayer ~= nil and strikeService then
		Remotes.GetEvent("Shift", "AudioCue"):FireClient(offendingPlayer, {
			CueId = "SfxHorrorStinger",
			MaxDuration = 2.0,
		})
		strikeService:AddStrike(offendingPlayer, ruleId, sourceModel)
	end
end

return RuleEngineService
