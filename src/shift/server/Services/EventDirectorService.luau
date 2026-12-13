--!strict
--[[
	Moon Mart — AI Random Event Director
	Drives Rules 2, 3, 4, 5, 6, 7, 10.1, 10.2, 13 via Conflict Matrix scheduling,
	triggers guaranteed 03:00 delivery & trash disposal windows, and broadcasts HudSync.
	docs/19: the red light (10.2) is always the Shift Haunter hunt, planned once per shift (RollRedLightHunt), not rolled.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local EventsConfig = require(Shared.Config.EventsConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local StorePower = require(script.Parent.StorePower)
local NightPacing = require(script.Parent.NightPacing)
local RedLightHunt = require(script.Parent.RedLightHunt)
local EventCast = require(script.Parent.EventCast)

type DirectorEventDefinition = Types.DirectorEventDefinition
type ServiceRegistry = Types.ServiceRegistry

local EventDirectorService = {
	Name = "EventDirectorService",
}

local shiftStateService: any = nil
local ruleEngineService: any = nil
local storeDutyService: any = nil
local indexService: any = nil -- docs/17 C3: event starts/ends feed the Index
local npcDirectorService: any = nil
local strikeService: any = nil
local inventoryService: any = nil
local uniformService: any = nil

local activeEvents: { [string]: number } = {} -- [eventId]: expirationClock
local cooldownUntil: { [string]: number } = {}
local currentHour = 0
local lastEventTriggerClock = 0
local windowWatcherScared = false -- docs/16 B: one mouth scare per window event
local pending0300Delivery = false
-- docs/19 9.2–9.4: this shift's red-light hunt, rolled at shift start. Game-clock hours it starts at (2.75 = 02:45),
-- or nil: no hunt this shift, or it already ran / was given up (at most one per shift).
local redHuntStartAt: number? = nil

-- Where the window Haunter stands: on the pavement 2.3 studs outside FrontGlass_PaneSouth (the client's rule,
-- EquipmentViewController.spawnWindowWatcher).
local function windowWatcherBase(): Vector3?
	local pane = workspace:FindFirstChild("FrontGlass_PaneSouth", true)
	if not (pane and pane:IsA("BasePart")) then
		return nil
	end
	local size = pane.Size
	local n = if size.X < size.Z then pane.CFrame.RightVector else pane.CFrame.LookVector
	n = Vector3.new(n.X, 0, n.Z).Unit
	local floorTile = workspace:FindFirstChild("SalesFloor_WhiteTile", true)
	if floorTile and floorTile:IsA("BasePart") then
		local p = floorTile.CFrame:PointToObjectSpace(pane.Position + n * 4)
		if math.abs(p.X) <= floorTile.Size.X / 2 and math.abs(p.Z) <= floorTile.Size.Z / 2 then
			n = -n
		end
	end
	return Vector3.new(pane.Position.X, pane.Position.Y - size.Y * 0.5, pane.Position.Z) + n * 2.3
end

function EventDirectorService:Init(registry: ServiceRegistry)
	indexService = registry.IndexService
	shiftStateService = registry.ShiftStateService
	ruleEngineService = registry.RuleEngineService
	storeDutyService = registry.StoreDutyService
	npcDirectorService = registry.NpcDirectorService
	strikeService = registry.StrikeService
	inventoryService = registry.InventoryService
	uniformService = registry.UniformService
	RedLightHunt.Init(registry)
end

function EventDirectorService:Start()
	-- Event scheduler loop (every 4s; keeps existing spawn pacing)
	task.spawn(function()
		while true do
			task.wait(4)
			if shiftStateService
				and shiftStateService:GetPhase() == "ActiveShift"
				and shiftStateService:GetMode() == "shift"
			then
				self:TryStartPlannedRedLightHunt()
				self:TryScheduleNextEvent()
			end
		end
	end)

	-- 1s expiration check + HUD Sync loop so Event Status timers clear promptly at 0.00s
	task.spawn(function()
		while true do
			task.wait(1)
			local now = os.clock()
			local expiredIds: { string } = {}
			for eventId, expiresAt in pairs(activeEvents) do
				if expiresAt > 0 and now >= expiresAt then
					table.insert(expiredIds, eventId)
				end
			end
			for _, eventId in ipairs(expiredIds) do
				self:EndEvent(eventId)
			end
			self:BroadcastHudSync()
		end
	end)

	-- docs/16 B: a player walked up to the Haunter at the shop window
	Remotes.GetEvent("Shift", "WindowWatcherApproach").OnServerEvent:Connect(function(player: Player)
		self:HandleWindowWatcherApproach(player)
	end)
end

-- docs/16 B: a living participant came within reach of the window Haunter (either side of the glass). Only they
-- get the mouth scare, with no strike; then it's gone for everyone and the event card ends (EndEvent clears it on
-- every client).
function EventDirectorService:HandleWindowWatcherApproach(player: Player)
	if activeEvents.WindowWatcher == nil or windowWatcherScared then
		return
	end
	if shiftStateService and shiftStateService.IsParticipant and not shiftStateService:IsParticipant(player) then
		return
	end
	if strikeService and strikeService.IsAlive and not strikeService:IsAlive(player) then
		return
	end
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local base = windowWatcherBase()
	if not root or not base then
		return
	end
	local cfg = Constants.WindowWatcher
	local flat = Vector3.new(root.Position.X - base.X, 0, root.Position.Z - base.Z)
	if flat.Magnitude > cfg.ApproachStuds + cfg.ApproachServerSlackStuds then
		return
	end
	windowWatcherScared = true
	Remotes.GetEvent("Shift", "CutsceneCommand"):FireClient(player, { Type = "HaunterMouthScare" })
	self:EndEvent("WindowWatcher")
end

function EventDirectorService:BroadcastHudSync()
	if not shiftStateService then
		return
	end
	local now = os.clock()
	local activeEventsRemaining: { [string]: number } = {}
	for eventId, expiresAt in pairs(activeEvents) do
		if expiresAt == 0 then
			activeEventsRemaining[eventId] = 0
		elseif expiresAt > now then
			activeEventsRemaining[eventId] = math.max(0, expiresAt - now)
		end
	end

	local closing = workspace:GetAttribute("ShiftClosing") == true
	local pendingCustomers = if closing and npcDirectorService
		then npcDirectorService:GetPendingCheckoutCount()
		else 0
	local storeSnap = if storeDutyService then storeDutyService:GetStatusSnapshot() else {}
	local hudEvent = Remotes.GetEvent("Shift", "HudSync")
	local syncHour = if shiftStateService.GetCurrentHour then shiftStateService:GetCurrentHour() else currentHour
	local hourProg = if shiftStateService.GetHourProgress then shiftStateService:GetHourProgress() else 0
	local shiftPhase = if shiftStateService.GetPhase then shiftStateService:GetPhase() else "ActiveShift"

	for _, player in ipairs(Players:GetPlayers()) do
		if shiftStateService.IsParticipant and not shiftStateService:IsParticipant(player) then
			continue
		end
		local ruleExtras = if ruleEngineService then ruleEngineService:GetPlayerHudExtras(player) else {}
		local snap = if strikeService then strikeService:GetSnapshot(player) else nil
		local carried = if inventoryService
			then (inventoryService:GetActiveItem(player) or inventoryService:GetCarriedItem(player))
			else nil
		local wearingUniform = if uniformService then uniformService:IsWearingUniform(player) else false

		hudEvent:FireClient(player, {
			Phase = shiftPhase,
			Closing = closing,
			PendingCustomers = pendingCustomers,
			Hour = syncHour,
			HourProgress = hourProg,
			Is0300Window = (syncHour == Constants.DeliveryAndTrashHour),
			ActiveEvents = activeEventsRemaining,
			Strikes = if snap then snap.Strikes else 0,
			MaxStrikes = Constants.MaxStrikes,
			CarriedItem = carried,
			WearingUniform = wearingUniform,
			CleanlinessPct = storeSnap.CleanlinessPct or 100,
			MinShelfPct = storeSnap.MinShelfPct or 100,
			ActiveSpills = storeSnap.ActiveSpills or 0,
			ActiveStoreTrash = storeSnap.ActiveStoreTrash or 0,
			ActiveAnomalies = storeSnap.ActiveAnomalies or 0,
			SharedRelicCount = storeSnap.SharedRelicCount or 0,
			RelicPurified = storeSnap.RelicPurified == true,
			PreShiftRemaining = if shiftStateService and shiftStateService.GetPreShiftRemaining then shiftStateService:GetPreShiftRemaining() else 0,
			-- docs/19: the red light is always the hunt; these carry its relic task (seconds left, placed/total)
			RedRitualRemaining = storeSnap.RedRitualRemaining or 0,
			RedRitualPlaced = storeSnap.RedRitualPlaced or 0,
			RedRitualTotal = storeSnap.RedRitualTotal or 0,
			RedHunt = storeSnap.RedHunt == true,
			DumpDone0300 = storeSnap.DumpDone0300 == true,
			DeliveryDone0300 = storeSnap.DeliveryDone0300 == true,
			CounterAwaySec = ruleExtras.CounterAwaySec or 0,
			CounterAwayMax = ruleExtras.CounterAwayMax or Constants.CounterMaxUnattendedSeconds,
			LightMode = ruleExtras.LightMode or "Normal",
			StockroomVoice = false,
			RestroomOccupiedSec = ruleExtras.RestroomOccupiedSec or 0,
			DumpsterNoLookSec = ruleExtras.DumpsterNoLookSec or 0,
			BackTurnPrepSec = ruleExtras.BackTurnPrepSec or 0,
			GlassesOn = ruleExtras.GlassesOn == true,
			GlassesWearSec = ruleExtras.GlassesWearSec or 0,
			GlassesMaxSec = ruleExtras.GlassesMaxSec or Constants.GlassesMaxWearSeconds,
		})
	end
end

function EventDirectorService:OnHourChanged(hour: number)
	currentHour = hour
	if hour == Constants.ShiftStartHour then
		-- Shift start (ShiftStateService calls this after NightPacing.SetNight; Endless after each loop's new night)
		self:RollRedLightHunt()
	end
	if hour == Constants.DeliveryAndTrashHour and shiftStateService and shiftStateService:GetMode() == "shift" then
		-- Scheduled 03:00 delivery arrival; defer until Red Light finishes if a hunt is active
		local deliveryDef = EventsConfig.BackdoorDelivery
		if deliveryDef then
			if activeEvents["RedLightStockRitual"] ~= nil or RedLightHunt.IsActive() then
				pending0300Delivery = true
			else
				self:TriggerEvent(deliveryDef)
			end
		end
	end
end

-- docs/19 9.2/9.3: one roll at shift start for this shift's red-light hunt (Constants.RedLightHunt).
--   Normal: none before GuaranteedNight (5), always on it (a replay of night 5 gets it again), Chance (5%) after it.
--   Nightmare / Endless: Chance from night 1, no guarantee. Endless rolls again for every loop (each is a new night).
-- If it hunts, it starts at a random game-clock time between StartHourMin and StartHourMax (02:00–04:00).
function EventDirectorService:RollRedLightHunt()
	redHuntStartAt = nil
	if not shiftStateService or shiftStateService:GetMode() ~= "shift" then
		return
	end
	local cfg = Constants.RedLightHunt
	local night = NightPacing.GetNight()
	local hunts = false
	if shiftStateService:GetDifficulty() == "Normal" then
		if night == cfg.GuaranteedNight then
			hunts = true
		elseif night > cfg.GuaranteedNight then
			hunts = math.random() < cfg.Chance
		end
	else
		hunts = math.random() < cfg.Chance
	end
	if hunts then
		redHuntStartAt = cfg.StartHourMin + math.random() * (cfg.StartHourMax - cfg.StartHourMin)
	end
end

-- docs/19 9.4: starts the planned hunt once the game clock reaches its time (called every director tick). While a
-- blue light or an outage is on, or RedLightHunt.Start can't start (no room, already running), it waits and tries
-- again on later ticks; at GiveUpHour (04:30) the hunt is dropped so it never runs into closing. No ritual fallback.
function EventDirectorService:TryStartPlannedRedLightHunt()
	local startAt = redHuntStartAt
	if startAt == nil or not shiftStateService then
		return
	end
	local hour = if shiftStateService.GetCurrentHour then shiftStateService:GetCurrentHour() else currentHour
	local progress = if shiftStateService.GetHourProgress then shiftStateService:GetHourProgress() else 0
	local clock = hour + progress -- game clock in hours (02:45 = 2.75); RealSecondsPerHour real seconds per hour
	if clock < startAt then
		return
	end
	if clock >= Constants.RedLightHunt.GiveUpHour or workspace:GetAttribute("NpcSpawningClosed") == true then
		redHuntStartAt = nil
		return
	end
	local def = EventsConfig.RedLightStockRitual
	if not def or self:HasConflict(def) then
		return
	end
	if self:TriggerEvent(def) then
		redHuntStartAt = nil
		lastEventTriggerClock = os.clock()
	end
end

function EventDirectorService:HasConflict(candidate: DirectorEventDefinition): boolean
	local isNightmare = shiftStateService ~= nil and shiftStateService:GetDifficulty() == "Nightmare"
	if isNightmare and candidate.AllowConflictInNightmare then
		return false
	end

	if activeEvents[candidate.Id] ~= nil then
		return true
	end

	for _, conflictId in ipairs(candidate.ConflictsWith) do
		if activeEvents[conflictId] ~= nil then
			return true
		end
	end

	return false
end

-- docs/24 J: players still in the shift (1-4); falls back to the party size the shift started with
local function currentPartySize(): number
	local n = 1
	if shiftStateService then
		if shiftStateService.GetParticipants then
			n = #shiftStateService:GetParticipants()
		end
		if n < 1 then
			n = shiftStateService:GetPartySize()
		end
	end
	return math.clamp(n, 1, 4)
end

-- docs/24 J: how much more often events fire with more players (the gap shrinks and the roll grows by this)
local PARTY_EVENT_RATE = { 1.0, 1.6, 2.1, 2.5 }

function EventDirectorService:GetMaxConcurrentEvents(): number
	local isNightmare = shiftStateService ~= nil and shiftStateService:GetDifficulty() == "Nightmare"
	if not isNightmare then
		return 1
	end
	local partySize = currentPartySize()
	if currentHour < 3 or NightPacing.Get("TwoEventsFromNight") == 0 then
		return 1
	end
	-- docs/24 J: 1 solo, 2 for 2-3 players, 3 for 4 (Nightmare only)
	return if partySize >= 4 then 3 elseif partySize >= 2 then 2 else 1
end

function EventDirectorService:TryScheduleNextEvent(): string?
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return nil
	end
	if activeEvents["RedLightStockRitual"] ~= nil or RedLightHunt.IsActive() then
		return nil
	end
	local activeCount = 0
	for _ in pairs(activeEvents) do
		activeCount += 1
	end
	if activeCount >= self:GetMaxConcurrentEvents() then
		return nil
	end

	local now = os.clock()
	-- Reduced event phase pacing (~0.5x previous frequency)
	-- Night pacing: early nights wait longer between events and roll less often (Constants.NightPacing)
	-- docs/24 J: more players, more events (x1 / 1.6 / 2.1 / 2.5): a shorter gap and a likelier roll
	local partySize = currentPartySize()
	local partyRate = PARTY_EVENT_RATE[partySize] or 1.0
	local minGap = (if currentHour < 3 then 44 else 20) * NightPacing.Get("EventGapScale") / partyRate
	if (now - lastEventTriggerClock) < minGap then
		return nil
	end
	local triggerChance = math.min(1, (if currentHour < 3 then 0.30 else 0.42) * NightPacing.Get("EventChance") * partyRate)
	if math.random() > triggerChance then
		return nil
	end
	local totalWeight = 0
	local eligible: { { Def: DirectorEventDefinition, Weight: number } } = {}

	for _, def in pairs(EventsConfig) do
		if def.Id == "RedLightStockRitual" then
			continue -- docs/19: never rolled; planned per shift (RollRedLightHunt / TryStartPlannedRedLightHunt)
		end
		local weight = def.WeightByHour[currentHour] or 0
		local cooling = cooldownUntil[def.Id] ~= nil and now < cooldownUntil[def.Id]
		if currentHour >= def.MinHour and weight > 0 and not cooling and not self:HasConflict(def) then
			local scale = def.PlayerScaling[partySize] or 1.0
			local scaledWeight = weight * scale
			totalWeight += scaledWeight
			table.insert(eligible, { Def = def, Weight = scaledWeight })
		end
	end

	if totalWeight <= 0 or #eligible == 0 then
		return nil
	end

	local roll = math.random() * totalWeight
	local cumulative = 0
	for _, entry in ipairs(eligible) do
		cumulative += entry.Weight
		if roll <= cumulative then
			lastEventTriggerClock = now
			self:TriggerEvent(entry.Def)
			return entry.Def.Id
		end
	end

	return nil
end

function EventDirectorService:ExtendEvent(eventId: string, minRemainingSeconds: number)
	local currentEnd = activeEvents[eventId]
	if currentEnd == nil or currentEnd <= 0 then
		return
	end
	local minEnd = os.clock() + minRemainingSeconds
	if minEnd > currentEnd then
		activeEvents[eventId] = minEnd
	end
end

function EventDirectorService:EndEvent(eventId: string)
	if activeEvents[eventId] == nil then
		return
	end
	activeEvents[eventId] = nil
	if indexService then
		indexService:OnEventEnded(eventId) -- docs/17 C3: the encounter ends with the event
	end
	EventCast.Clear(eventId)

	if eventId == "PowerOutage" then
		StorePower.SetOutage(false)
		if strikeService then
			strikeService:SetCctvPower(false)
		end
		cooldownUntil[eventId] = os.clock() + math.round(EventsConfig.PowerOutage.CooldownSeconds * 1.5)
		if storeDutyService then
			storeDutyService:OnStorePowerChanged(false)
		end
	end
	if eventId == "BlueLightAnomaly" or eventId == "RedLightStockRitual" or eventId == "PowerOutage" then
		if ruleEngineService then
			ruleEngineService:SetLightMode("Normal")
		end
		if eventId == "RedLightStockRitual" and RedLightHunt.IsActive() then
			RedLightHunt.Stop(workspace:GetAttribute("ShiftClosing") == true)
		end
	elseif eventId == "PhantomPhoneRing" and storeDutyService and storeDutyService.StopPhantomPhoneRing then
		storeDutyService:StopPhantomPhoneRing()
	elseif eventId == "WindowWatcher" then
		Remotes.GetEvent("Shift", "RandomEventFx"):FireAllClients({
			Type = "WindowWatcher",
			Active = false,
		})
	elseif eventId == "FreezerDoorSurge" and storeDutyService and storeDutyService.StopFreezerDoorSurge then
		storeDutyService:StopFreezerDoorSurge(false)
	end

	Remotes.GetEvent("Shift", "DirectorEventSync"):FireAllClients({
		EventId = eventId,
		IsActive = false,
	})

	if eventId == "RedLightStockRitual" then
		if npcDirectorService and npcDirectorService.SetRedLightFreeze then
			npcDirectorService:SetRedLightFreeze(false)
		end
		if pending0300Delivery
			and workspace:GetAttribute("ShiftClosing") ~= true
			and workspace:GetAttribute("NpcSpawningClosed") ~= true
		then
			pending0300Delivery = false
			local deliveryDef = EventsConfig.BackdoorDelivery
			if deliveryDef then
				self:TriggerEvent(deliveryDef)
			end
		end
	end
end

function EventDirectorService:ResetForNewShift()
	pending0300Delivery = false
	if npcDirectorService and npcDirectorService.SetRedLightFreeze then
		npcDirectorService:SetRedLightFreeze(false)
	end
	EventCast.ClearAll()
	local ids = {}
	for eventId in pairs(activeEvents) do
		table.insert(ids, eventId)
	end
	for _, eventId in ipairs(ids) do
		self:EndEvent(eventId)
	end
	if workspace:GetAttribute("ShiftClosing") == true then
		RedLightHunt.Stop(true)
	end
	table.clear(activeEvents)
	table.clear(cooldownUntil)
	currentHour = 0
	lastEventTriggerClock = os.clock() - 6
	redHuntStartAt = nil -- docs/19: the next shift rolls its own (OnHourChanged at ShiftStartHour)
end

-- Returns false when the event didn't start (closing, power already out, or the red-light hunt couldn't start)
function EventDirectorService:TriggerEvent(def: DirectorEventDefinition): boolean
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return false
	end
	local now = os.clock()
	local duration = def.DurationSeconds
	local isNightmare = shiftStateService ~= nil and shiftStateService:GetDifficulty() == "Nightmare"
	if def.Id == "RedLightStockRitual" and isNightmare then
		duration = 30
	elseif def.Id == "SpecialGhostIncursion" and isNightmare then
		duration = 40 -- docs/14 §5: the body bag allows 40 s in Nightmare (BodyBagGhost.luau)
	end

	local variant: string? = nil
	if def.Id == "RedLightStockRitual" then
		-- docs/19 9.1: every red light is the Shift Haunter hunt, with no stock-ritual fallback. If the hunt can't
		-- start there is no red light at all; TryStartPlannedRedLightHunt tries again on a later tick.
		if not RedLightHunt.Start(duration) then
			return false
		end
		-- Clear any other active events silently when Red Light begins, and freeze NPCs/ghosts
		local otherIds: { string } = {}
		for otherId in pairs(activeEvents) do
			if otherId ~= "RedLightStockRitual" then
				table.insert(otherIds, otherId)
			end
		end
		for _, otherId in ipairs(otherIds) do
			activeEvents[otherId] = nil
			EventCast.Cancel(otherId)
			if otherId == "PowerOutage" then
				StorePower.SetOutage(false)
				if strikeService then
					strikeService:SetCctvPower(false)
				end
				if storeDutyService then
					storeDutyService:OnStorePowerChanged(false)
				end
			elseif otherId == "PhantomPhoneRing" and storeDutyService and storeDutyService.StopPhantomPhoneRing then
				storeDutyService:StopPhantomPhoneRing()
			elseif otherId == "WindowWatcher" then
				Remotes.GetEvent("Shift", "RandomEventFx"):FireAllClients({
					Type = "WindowWatcher",
					Active = false,
				})
			elseif otherId == "FreezerDoorSurge" and storeDutyService and storeDutyService.StopFreezerDoorSurge then
				storeDutyService:StopFreezerDoorSurge(false)
			elseif otherId == "BackdoorDelivery" and storeDutyService and storeDutyService.CancelDeliveryWindow then
				if storeDutyService:CancelDeliveryWindow() then
					pending0300Delivery = true
				end
			end
			Remotes.GetEvent("Shift", "DirectorEventSync"):FireAllClients({
				EventId = otherId,
				IsActive = false,
			})
		end
		if npcDirectorService and npcDirectorService.SetRedLightFreeze then
			npcDirectorService:SetRedLightFreeze(true)
		end
		variant = "Hunt"
	end
	if def.Id == "PowerOutage" then
		if StorePower.IsOut() then
			return false
		end
		activeEvents[def.Id] = 0
	else
		activeEvents[def.Id] = now + duration
		cooldownUntil[def.Id] = now + duration + math.round(def.CooldownSeconds * 1.5)
	end

	if def.Id == "BlueLightAnomaly" then
		if ruleEngineService then
			ruleEngineService:SetLightMode("Blue")
		end
	elseif def.Id == "RedLightStockRitual" then
		if ruleEngineService then
			ruleEngineService:SetLightMode("Red") -- the hunt itself started above
		end
	elseif def.Id == "PowerOutage" then
		StorePower.SetOutage(true)
		if storeDutyService then
			storeDutyService:OnStorePowerChanged(true)
		end
		if npcDirectorService then
			npcDirectorService:InterruptCounterDialogs()
		end
		if strikeService then
			strikeService:SetCctvPower(true)
		end
		if ruleEngineService then
			ruleEngineService:SetLightMode("Outage")
		end
	elseif def.Id == "SpillIncident" and storeDutyService then
		storeDutyService:SpawnSpill()
	elseif def.Id == "AnomalousTrashDrop" and storeDutyService then
		local makeInvisible = math.random() < 0.55
		storeDutyService:SpawnAnomaly(makeInvisible)
	elseif def.Id == "BackdoorDelivery" and storeDutyService then
		local isReal = (currentHour == Constants.DeliveryAndTrashHour)
		storeDutyService:StartDeliveryWindow(isReal, duration)
	elseif def.Id == "NameCallerCustomer" and npcDirectorService then
		npcDirectorService:SpawnNameCallerEncounter()
	elseif def.Id == "RestroomRequest" and npcDirectorService then
		npcDirectorService:SpawnRestroomRequestEncounter()
	elseif def.Id == "ShelfPoltergeistDrop" and storeDutyService and storeDutyService.TriggerShelfPoltergeistDrop then
		storeDutyService:TriggerShelfPoltergeistDrop()
	elseif def.Id == "PhantomPhoneRing" and storeDutyService and storeDutyService.StartPhantomPhoneRing then
		storeDutyService:StartPhantomPhoneRing(duration)
	elseif def.Id == "WindowWatcher" then
		windowWatcherScared = false
		Remotes.GetEvent("Shift", "RandomEventFx"):FireAllClients({
			Type = "WindowWatcher",
			Active = true,
			Duration = duration,
		})
	elseif def.Id == "FreezerDoorSurge" and storeDutyService and storeDutyService.StartFreezerDoorSurge then
		storeDutyService:StartFreezerDoorSurge(duration)
	end

	EventCast.Show(def.Id)
	if indexService then
		indexService:OnEventStarted(def.Id) -- docs/17 C3: everyone alive has seen it
	end
	Remotes.GetEvent("Shift", "DirectorEventSync"):FireAllClients({
		EventId = def.Id,
		TitleKey = def.TitleKey,
		IsActive = true,
		DurationSeconds = duration,
		Variant = variant,
	})
	return true
end

return EventDirectorService
