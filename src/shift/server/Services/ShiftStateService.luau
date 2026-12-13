--!strict
--[[
	Moon Mart — Master Shift State Machine & 00:00-06:00 Clock Service
	Coordinates TitleMenu -> IntroOrTutorial -> ActiveShift -> ShiftEnded -> TitleMenu.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local ClosingPolicy = require(Shared.ShiftClosingPolicy)

type DifficultyMode = Types.DifficultyMode
type ServiceRegistry = Types.ServiceRegistry
type ShiftMode = Types.ShiftMode
type ShiftPhase = Types.ShiftPhase
type TeleportPayload = Types.TeleportPayload

local ShiftStateService = {
	Name = "ShiftStateService",
}

local tutorialService: any = nil
local endingService: any = nil
local eventDirectorService: any = nil
local ruleEngineService: any = nil
local storeDutyService: any = nil
local inventoryService: any = nil
local strikeService: any = nil
local npcDirectorService: any = nil
local profileStoreService: any = nil
local pocketService: any = nil -- docs/17: Endless nights re-arm the yantra
local NightPacing = require(script.Parent.NightPacing)

local PlayersService = game:GetService("Players")

local currentPayload: TeleportPayload? = nil
local currentPhase: ShiftPhase = "TitleMenu"
local currentHour: number = Constants.ShiftStartHour
local hourElapsedSeconds: number = 0
local clockRunning = false
local introToken = 0
local preShiftRemaining: number = 0
local readyUserIds: { [number]: boolean } = {}
local expectedUserIds: { number } = {}
local unanchorCallback: (({ Player }) -> ())? = nil
local returnToMenuCallback: (() -> ())? = nil
local shiftStartedClock: number = 0
local shiftEndedClock: number = 0
local onlineRoomService: any = nil
local activeParticipantIds: { [number]: boolean } = {}
local lastNotifiedPhase: ShiftPhase? = nil
local lastNotifiedHour: number = -1
local closing = false
local closingCapNotified = false
local sessionRunNight: number = 1

local function resetClosing()
	closing = false
	closingCapNotified = false
	workspace:SetAttribute("ShiftClosing", false)
	workspace:SetAttribute("NpcSpawningClosed", false)
end

local function getReadyCounts(): (number, number)
	local waitForAllExpected = (currentPayload ~= nil) and (currentPayload.IsDevMock ~= true)
	local total = 0
	local ready = 0
	for _, uid in ipairs(expectedUserIds) do
		if waitForAllExpected or PlayersService:GetPlayerByUserId(uid) then
			total += 1
			if readyUserIds[uid] then
				ready += 1
			end
		end
	end
	if total == 0 then
		total = 1
		ready = if next(readyUserIds) ~= nil then 1 else 0
	end
	return ready, total
end

local function isUserParticipant(userId: number): boolean
	if currentPhase == "TitleMenu" or currentPhase == "ReturningToLobby" then
		return true
	end
	if next(activeParticipantIds) == nil then
		return true
	end
	return activeParticipantIds[userId] == true
end

local function isPhaseActive(phase: ShiftPhase): boolean
	return phase == "WaitingForPlayers"
		or phase == "PreShift"
		or phase == "IntroOrTutorial"
		or phase == "ActiveShift"
		or phase == "ShiftEnded"
end

local function buildStatePayload(forParticipant: boolean)
	local payload = currentPayload
	local shiftActive = isPhaseActive(currentPhase)
	local effectivePhase: ShiftPhase = if (shiftActive and not forParticipant) then "TitleMenu" else currentPhase
	local readyCnt, totalCnt = getReadyCounts()
	return {
		Phase = effectivePhase,
		Closing = closing and forParticipant,
		Hour = currentHour,
		HourProgress = math.clamp(hourElapsedSeconds / Constants.RealSecondsPerHour, 0, 1),
		PreShiftRemaining = math.max(0, math.ceil(preShiftRemaining)),
		ReadyCount = readyCnt,
		TotalCount = totalCnt,
		Mode = if payload and forParticipant then payload.Mode else "shift",
		Difficulty = if payload then payload.Difficulty else "Normal",
		PartySize = if payload then payload.PartySize else 1,
		IsDevMock = if payload then payload.IsDevMock == true else false,
		ShiftInProgress = shiftActive,
	}
end

local function broadcastState()
	local evt = Remotes.GetEvent("Shift", "ShiftStateChanged")
	for _, player in ipairs(PlayersService:GetPlayers()) do
		evt:FireClient(player, buildStatePayload(isUserParticipant(player.UserId)))
	end
	if onlineRoomService and (lastNotifiedPhase ~= currentPhase or lastNotifiedHour ~= currentHour) then
		lastNotifiedPhase = currentPhase
		lastNotifiedHour = currentHour
		onlineRoomService:BroadcastState()
	end
end

function ShiftStateService:SetOnlineRoomService(svc: any)
	onlineRoomService = svc
end

function ShiftStateService:SetUnanchorCallback(cb: ({ Player }) -> ())
	unanchorCallback = cb
end

function ShiftStateService:SetReturnToMenuCallback(cb: (() -> ())?)
	returnToMenuCallback = cb
end

function ShiftStateService:IsPlayerReady(player: Player): boolean
	return readyUserIds[player.UserId] == true
end

function ShiftStateService:GetPreShiftRemaining(): number
	return if currentPhase == "PreShift" then math.max(0, math.ceil(preShiftRemaining)) else 0
end

local function beginPreShiftFreeTime(myToken: number)
	if introToken ~= myToken then
		return
	end
	if unanchorCallback then
		unanchorCallback(ShiftStateService:GetParticipants())
	end
	preShiftRemaining = Constants.PreShiftDurationSeconds
	ShiftStateService:TransitionTo("PreShift")

	task.spawn(function()
		while introToken == myToken and currentPhase == "PreShift" do
			task.wait(1)
			if introToken ~= myToken or currentPhase ~= "PreShift" then
				return
			end
			preShiftRemaining = math.max(0, preShiftRemaining - 1)
			broadcastState()
			if preShiftRemaining <= 0 then
				currentHour = Constants.ShiftStartHour
				hourElapsedSeconds = 0
				shiftStartedClock = os.clock()
				shiftEndedClock = 0
				clockRunning = true
				-- Night pacing: fresh runs from Lobby or after defeat start at Night 1; Continue advances 1 -> 2 -> 3...
				local difficulty = ShiftStateService:GetDifficulty()
				NightPacing.Begin(sessionRunNight, difficulty)
				ShiftStateService:TransitionTo("ActiveShift")
				if pocketService and pocketService.OnActiveShiftStart then
					pocketService:OnActiveShiftStart()
				end
				if ruleEngineService then
					ruleEngineService:OnHourChanged(currentHour)
				end
				if eventDirectorService then
					eventDirectorService:OnHourChanged(currentHour)
				end
				local alertEvt = Remotes.GetEvent("Shift", "RuleAlert")
				for _, p in ipairs(ShiftStateService:GetParticipants()) do
					alertEvt:FireClient(p, {
						MessageKey = "preshift.started",
						Severity = "Info",
					})
				end
				return
			end
		end
	end)
end

function ShiftStateService:IsShiftActive(): boolean
	return isPhaseActive(currentPhase)
end

function ShiftStateService:IsParticipant(player: Player): boolean
	return isUserParticipant(player.UserId)
end

--[[
	Takes one player out of the running shift (they chose Return to Menu) and sends them the title-menu view.
	Returns how many participants are still in the server. When that is 0 the caller must do a full return to
	the title menu: an EMPTY participant set means "everyone participates" (isUserParticipant), so the shift
	can't be left running with nobody in it.
]]
function ShiftStateService:RemoveParticipant(player: Player): number
	if not isPhaseActive(currentPhase) then
		return 0
	end
	activeParticipantIds[player.UserId] = nil
	readyUserIds[player.UserId] = nil
	local expectedIdx = table.find(expectedUserIds, player.UserId)
	if expectedIdx then
		table.remove(expectedUserIds, expectedIdx)
	end
	local remaining = 0
	for _, p in ipairs(PlayersService:GetPlayers()) do
		if activeParticipantIds[p.UserId] == true then
			remaining += 1
		end
	end
	if remaining > 0 then
		Remotes.GetEvent("Shift", "ShiftStateChanged"):FireClient(player, buildStatePayload(false))
	end
	return remaining
end

function ShiftStateService:GetParticipants(): { Player }
	local out: { Player } = {}
	for _, p in ipairs(PlayersService:GetPlayers()) do
		if isUserParticipant(p.UserId) then
			table.insert(out, p)
		end
	end
	return out
end

function ShiftStateService:Init(registry: ServiceRegistry)
	resetClosing()
	strikeService = registry.StrikeService
	tutorialService = registry.TutorialService
	endingService = registry.EndingService
	eventDirectorService = registry.EventDirectorService
	ruleEngineService = registry.RuleEngineService
	storeDutyService = registry.StoreDutyService
	inventoryService = registry.InventoryService
	npcDirectorService = registry.NpcDirectorService
	profileStoreService = registry.ProfileStoreService
	pocketService = registry.PocketService
end

function ShiftStateService:Start()
	Remotes.GetEvent("Shift", "ShiftClientReady").OnServerEvent:Connect(function(player: Player)
		if storeDutyService and (storeDutyService :: any).BroadcastPosSync then
			(storeDutyService :: any):BroadcastPosSync(player)
		end
		if not isUserParticipant(player.UserId) then
			return
		end
		readyUserIds[player.UserId] = true
		if currentPhase == "WaitingForPlayers" then
			broadcastState()
		end
	end)

	task.spawn(function()
		while true do
			local dt = task.wait(1)
			self:AdvanceClock(dt)
		end
	end)
end

function ShiftStateService:IsClosing(): boolean
	return closing
end

function ShiftStateService:BeginClosing()
	if closing then return end
	closing = true
	workspace:SetAttribute("NpcSpawningClosed", true)
	workspace:SetAttribute("ShiftClosing", true)
	-- Stop events before cleaning NPCs; retain the work that was already accepted.
	if eventDirectorService then eventDirectorService:ResetForNewShift() end
	if npcDirectorService then npcDirectorService:BeginClosing() end
	if storeDutyService then storeDutyService:BeginClosing() end
	broadcastState()
end

function ShiftStateService:AdvanceClock(dt: number)
	if not clockRunning or currentPhase ~= "ActiveShift" or dt <= 0 or dt ~= dt or dt == math.huge then return end
	hourElapsedSeconds += dt
	while currentHour < Constants.ShiftEndHour and hourElapsedSeconds >= Constants.RealSecondsPerHour do
		hourElapsedSeconds -= Constants.RealSecondsPerHour
		currentHour += 1
		if currentHour < Constants.ShiftEndHour then
			if ruleEngineService then ruleEngineService:OnHourChanged(currentHour) end
			if eventDirectorService then eventDirectorService:OnHourChanged(currentHour) end
			broadcastState()
		end
	end
	workspace:SetAttribute("NpcSpawningClosed", not ClosingPolicy.CanSpawn(currentHour, self:GetHourProgress()))
	if currentHour < Constants.ShiftEndHour then return end
	local capElapsedSeconds = (ClosingPolicy.CapMinutes - ClosingPolicy.DawnMinutes) / 60 * Constants.RealSecondsPerHour
	hourElapsedSeconds = math.min(hourElapsedSeconds, capElapsedSeconds)
	self:BeginClosing()
	if not closingCapNotified and hourElapsedSeconds >= capElapsedSeconds - 1e-4 then
		closingCapNotified = true
		if npcDirectorService and npcDirectorService.NotifyClosingCapReached then
			npcDirectorService:NotifyClosingCapReached()
		end
	end
	local pending = if npcDirectorService then npcDirectorService:GetPendingCheckoutCount() else 0
	local pendingBite = strikeService and strikeService:HasPendingBites()
	local walkoutInProgress = if npcDirectorService and npcDirectorService.HasClosingWalkoutInProgress
		then npcDirectorService:HasClosingWalkoutInProgress()
		else false
	if pending > 0 or pendingBite or walkoutInProgress then
		broadcastState()
		return
	end
	if self:GetDifficulty() ~= "Endless" then
		self:FinishByDawn()
		return
	end
	-- Each Endless night earns its rollover only after the final delivery/payment.
	-- docs/24 L: everyone still alive lived through this night
	if profileStoreService and profileStoreService.AddNightSurvived and strikeService then
		for _, p in ipairs(self:GetParticipants()) do
			if strikeService:IsAlive(p) then
				profileStoreService:AddNightSurvived(p)
			end
		end
	end
	currentHour = Constants.ShiftStartHour
	hourElapsedSeconds = 0
	resetClosing()
	NightPacing.Begin(NightPacing.GetNight() + 1, "Endless") -- docs/23 G: every Endless night rolls its pacing again
	if eventDirectorService then
		eventDirectorService:ResetForNewShift()
		eventDirectorService:OnHourChanged(currentHour)
	end
	if npcDirectorService then npcDirectorService:OnEndlessNewNight() end
	if storeDutyService then storeDutyService:OnEndlessNewNight() end
	if inventoryService then inventoryService:ResetForNewShift(true) end
	if pocketService then pocketService:OnEndlessNewNight() end -- docs/17: the yantra re-arms each night
	if ruleEngineService then ruleEngineService:OnHourChanged(currentHour) end
	broadcastState()
end

function ShiftStateService:HasPayload(): boolean
	return currentPayload ~= nil
end

function ShiftStateService:StartNewSession(payload: TeleportPayload, isContinuation: boolean?)
	resetClosing()
	introToken += 1
	table.clear(activeParticipantIds)
	table.clear(readyUserIds)
	table.clear(expectedUserIds)
	if payload and payload.PartyUserIds then
		for _, uid in ipairs(payload.PartyUserIds) do
			activeParticipantIds[uid] = true
			table.insert(expectedUserIds, uid)
		end
	end
	if isContinuation == true and payload and payload.Mode == "shift" then
		sessionRunNight = NightPacing.GetNight() + 1
	else
		sessionRunNight = 1
	end
	NightPacing.Begin(sessionRunNight, if payload then payload.Difficulty else "Normal")
	preShiftRemaining = 0
	lastNotifiedPhase = nil
	lastNotifiedHour = -1
	currentPayload = payload
	currentHour = Constants.ShiftStartHour
	hourElapsedSeconds = 0
	clockRunning = false
	shiftStartedClock = os.clock()
	shiftEndedClock = 0
	self:BeginIntroFlow()
end

function ShiftStateService:SetPayload(payload: TeleportPayload)
	if currentPayload ~= nil and currentPhase ~= "TitleMenu" and currentPhase ~= "ShiftEnded" then
		return
	end
	self:StartNewSession(payload)
end

function ShiftStateService:ReturnToTitleMenu()
	resetClosing()
	introToken += 1
	preShiftRemaining = 0
	table.clear(readyUserIds)
	table.clear(expectedUserIds)
	clockRunning = false
	shiftStartedClock = 0
	shiftEndedClock = 0
	table.clear(activeParticipantIds)
	lastNotifiedPhase = nil
	lastNotifiedHour = -1
	currentHour = Constants.ShiftStartHour
	hourElapsedSeconds = 0
	if returnToMenuCallback then
		returnToMenuCallback()
	end
	sessionRunNight = 1
	NightPacing.Begin(1, "Normal")
	self:TransitionTo("TitleMenu")
end

function ShiftStateService:BeginReturningToLobby()
	resetClosing()
	introToken += 1
	preShiftRemaining = 0
	table.clear(readyUserIds)
	table.clear(expectedUserIds)
	clockRunning = false
	shiftStartedClock = 0
	shiftEndedClock = 0
	table.clear(activeParticipantIds)
	lastNotifiedPhase = nil
	lastNotifiedHour = -1
	currentHour = Constants.ShiftStartHour
	hourElapsedSeconds = 0
	self:TransitionTo("ReturningToLobby")
end

function ShiftStateService:GetPayload(): TeleportPayload?
	return currentPayload
end

function ShiftStateService:GetPhase(): ShiftPhase
	return currentPhase
end

function ShiftStateService:GetCurrentHour(): number
	return currentHour
end

function ShiftStateService:GetHourProgress(): number
	return math.clamp(hourElapsedSeconds / Constants.RealSecondsPerHour, 0, 1)
end

-- docs/23 C8: the tutorial's clock is frozen; after its POS "03:00" card it jumps straight to that hour
function ShiftStateService:SetDisplayHour(hour: number)
	if self:GetMode() ~= "tutorial" then
		return
	end
	currentHour = math.clamp(math.floor(hour), Constants.ShiftStartHour, Constants.ShiftEndHour - 1)
	hourElapsedSeconds = 0
	broadcastState()
end

function ShiftStateService:GetElapsedSeconds(): number
	if shiftStartedClock <= 0 then
		return 0
	end
	local endClock = if shiftEndedClock > 0 then shiftEndedClock else os.clock()
	return math.max(0, endClock - shiftStartedClock)
end

function ShiftStateService:GetFormattedClock(): string
	if currentPhase == "PreShift" then
		local totalDur = math.max(1, Constants.PreShiftDurationSeconds)
		local prog = math.clamp(1 - (preShiftRemaining / totalDur), 0, 0.999)
		return string.format("11:%02d", 45 + math.clamp(math.floor(prog * 15 + 0.0001), 0, 14))
	end
	return ClosingPolicy.FormatClock(currentHour, self:GetHourProgress())
end

function ShiftStateService:GetDifficulty(): DifficultyMode
	return if currentPayload then currentPayload.Difficulty else "Normal"
end

function ShiftStateService:GetMode(): ShiftMode
	return if currentPayload then currentPayload.Mode else "shift"
end

function ShiftStateService:GetPartySize(): number
	return if currentPayload then currentPayload.PartySize else 1
end

function ShiftStateService:TransitionTo(nextPhase: ShiftPhase)
	currentPhase = nextPhase
	if storeDutyService and storeDutyService.OnShiftPhaseChanged then
		storeDutyService:OnShiftPhaseChanged(nextPhase)
	end
	broadcastState()
end

function ShiftStateService:BeginIntroFlow()
	local myToken = introToken
	local mode = self:GetMode()
	if mode == "tutorial" then
		self:TransitionTo("IntroOrTutorial")
		clockRunning = false
		if unanchorCallback then
			unanchorCallback(self:GetParticipants())
		end
		if tutorialService then
			tutorialService:RunSoloTutorial()
		end
		return
	end

	-- Wait for all shift participants to load in EmployeeRoom, then run PreShift Free Time
	self:TransitionTo("WaitingForPlayers")
	task.spawn(function()
		local waitDeadline = os.clock() + 5.5
		-- Brief minimum grace so loading screen is visible while clients sync scene/audio
		task.wait(0.8)
		while introToken == myToken and currentPhase == "WaitingForPlayers" do
			local readyCnt, totalCnt = getReadyCounts()
			if readyCnt >= totalCnt or os.clock() >= waitDeadline then
				beginPreShiftFreeTime(myToken)
				return
			end
			task.wait(0.2)
		end
	end)
end

function ShiftStateService:OnPlayerJoined(player: Player)
	Remotes.GetEvent("Shift", "ShiftStateChanged"):FireClient(
		player,
		buildStatePayload(isUserParticipant(player.UserId))
	)
end

function ShiftStateService:FinishByDawn()
	clockRunning = false
	if shiftEndedClock == 0 and shiftStartedClock > 0 then
		shiftEndedClock = os.clock()
	end
	self:TransitionTo("ShiftEnded")
	if endingService then
		local function resolveDawnOrEliminated()
			if strikeService and strikeService:GetLivingPlayerCount() <= 0 then
				endingService:EvaluateAndFinish("AllEliminated")
			else
				endingService:EvaluateAndFinish("DawnReached")
			end
		end
		if strikeService and strikeService:HasPendingBites() then
			local session = introToken
			task.spawn(function()
				while session == introToken and strikeService:HasPendingBites() do task.wait(0.1) end
				if session == introToken and currentPhase == "ShiftEnded" then
					resolveDawnOrEliminated()
				end
			end)
		else
			resolveDawnOrEliminated()
		end
	end
end

function ShiftStateService:StopClock()
	clockRunning = false
	if shiftEndedClock == 0 and shiftStartedClock > 0 then
		shiftEndedClock = os.clock()
	end
end

return ShiftStateService
