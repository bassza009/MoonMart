--!strict
--[[
	Moon Mart — Endings, Grade Rating, Moon Coins Rewards & Shift Summary Service
]]

local BadgeService = game:GetService("BadgeService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local NightPacing = require(script.Parent.NightPacing)

type EndingId = Types.EndingId
type ServiceRegistry = Types.ServiceRegistry

local EndingService = {
	Name = "EndingService",
}

local profileStoreService: any = nil
local shiftStateService: any = nil
local strikeService: any = nil
local storeDutyService: any = nil
local pocketService: any = nil -- docs/17: lucky cat payout, keep/lose the pocket at the end
local indexService: any = nil -- docs/17 C: dawn closes the Index encounters; the summary lists new entries

local endingTriggered = false
local lastEndingReason: ("DawnReached" | "AllEliminated")? = nil

local function computeShiftGrade(reason: "DawnReached" | "AllEliminated", totalStrikes: number, stats: { [string]: number }): (string, number)
	if reason == "AllEliminated" then
		return "F", 0
	end
	local cashPenalty = stats.CashGradePenalty or 0
	local score = (stats.CustomersServed or 0) * 12
		+ (stats.ShelvesRestocked or 0) * 10
		+ (stats.SpillsCleaned or 0) * 14
		+ (stats.AnomaliesBagged or 0) * 16
		+ (stats.RandomEventsHandled or 0) * 18
		- totalStrikes * 22
		- cashPenalty
	if totalStrikes == 0 and cashPenalty < 12 and score >= 40 then
		return "S", 90
	elseif totalStrikes <= 1 and cashPenalty < 28 and score >= 20 then
		return "A", 55
	elseif totalStrikes <= 2 and cashPenalty < 48 then
		return "B", 30
	end
	return "C", 10
end

function EndingService:Init(registry: ServiceRegistry)
	profileStoreService = registry.ProfileStoreService
	shiftStateService = registry.ShiftStateService
	strikeService = registry.StrikeService
	storeDutyService = registry.StoreDutyService
	pocketService = registry.PocketService
	indexService = registry.IndexService
end

function EndingService:Start()
end

function EndingService:ResetForNewShift(isContinuation: boolean?)
	endingTriggered = false
	if not isContinuation then
		lastEndingReason = nil
	end
end

function EndingService:GetLastReason(): ("DawnReached" | "AllEliminated")?
	return lastEndingReason
end

function EndingService:EvaluateAndFinish(reason: "DawnReached" | "AllEliminated")
	if endingTriggered then
		return
	end
	endingTriggered = true
	lastEndingReason = reason

	local difficulty = if shiftStateService then shiftStateService:GetDifficulty() else "Normal"
	local hourReached = if shiftStateService then shiftStateService:GetCurrentHour() else 0
	local totalTeamStrikes = if strikeService then strikeService:GetTotalTeamStrikes() else 0
	local stats = if storeDutyService and storeDutyService.GetShiftStats
		then storeDutyService:GetShiftStats()
		else {
			CustomersServed = 0,
			OrdersMicrowaved = 0,
			ShelvesRestocked = 0,
			SpillsCleaned = 0,
			AnomaliesBagged = 0,
			RandomEventsHandled = 0,
			RevenueBaht = 0,
		}

	local relicPurified = storeDutyService ~= nil and storeDutyService.IsRelicPurifiedThisShift and storeDutyService:IsRelicPurifiedThisShift() == true
	local endingId: EndingId
	if reason == "AllEliminated" then
		endingId = "BadAllEliminated"
	elseif relicPurified then
		endingId = "SecretRelicPurified"
	elseif difficulty == "Nightmare" and totalTeamStrikes == 0 then
		endingId = "SecretRule13Ending"
	elseif totalTeamStrikes == 0 then
		endingId = "TrueTruthUncovered"
	else
		endingId = "GoodShiftClear"
	end

	local endingDef = ShopAndCodexConfig.Endings[endingId]
	local grade, gradeBonus = computeShiftGrade(reason, totalTeamStrikes, stats)
	if reason == "DawnReached" and relicPurified then
		if grade == "S" then
			grade = "S+"
		elseif grade == "A" then
			grade = "S"
		elseif grade == "B" then
			grade = "A"
		else
			grade = "B"
		end
		gradeBonus += 150
	end
	local dutyBonus = math.min(
		140,
		(stats.CustomersServed or 0) * 6
			+ (stats.OrdersMicrowaved or 0) * 5
			+ (stats.ShelvesRestocked or 0) * 5
			+ (stats.SpillsCleaned or 0) * 8
			+ (stats.AnomaliesBagged or 0) * 10
			+ (stats.RandomEventsHandled or 0) * 12
	)
	local baseCoins = endingDef.BaseMoonCoins
	local mult = (Constants.DifficultyMultipliers :: { [string]: number })[difficulty] or 1.0
	local baseNightCoins = math.min(500, math.floor((baseCoins + dutyBonus + gradeBonus) * mult))
	local gradeABonus = if reason == "DawnReached" and (grade == "A" or grade == "S" or grade == "S+") then 250 else 0
	local totalCoins = baseNightCoins + gradeABonus

	workspace:SetAttribute("StoreRadioPlaying", false)
	if shiftStateService then
		shiftStateService:TransitionTo("ShiftEnded")
	end

	local shiftElapsedSec = if shiftStateService and shiftStateService.GetElapsedSeconds
		then shiftStateService:GetElapsedSeconds()
		else 0
	local shiftClockStr = if shiftStateService and shiftStateService.GetFormattedClock then shiftStateService:GetFormattedClock()
		else string.format("%02d:00", hourReached)

	local summaryEvent = Remotes.GetEvent("Shift", "ShiftSummary")
	local recipientPlayers = if shiftStateService and shiftStateService.GetParticipants
		then shiftStateService:GetParticipants()
		else Players:GetPlayers()

	local playerRecords: { Types.PlayerShiftRecord } = {}
	for _, p in ipairs(recipientPlayers) do
		local pSnap = if strikeService then strikeService:GetSnapshot(p) else nil
		local isAlive = if reason == "AllEliminated"
			then false
			elseif pSnap then pSnap.IsAlive == true
			else true
		local rulesList: { string } = {}
		if pSnap and type(pSnap.ViolatedRules) == "table" then
			for _, rId in ipairs(pSnap.ViolatedRules) do
				table.insert(rulesList, rId)
			end
		elseif pSnap and pSnap.LastRuleId then
			table.insert(rulesList, pSnap.LastRuleId)
		end
		local durSec = if (not isAlive) and pSnap and pSnap.EliminatedAtSec
			then pSnap.EliminatedAtSec
			else shiftElapsedSec
		local clkStr = if (not isAlive) and pSnap and pSnap.EliminatedClock
			then pSnap.EliminatedClock
			else shiftClockStr
		table.insert(playerRecords, {
			UserId = p.UserId,
			DisplayName = p.DisplayName,
			Username = p.Name,
			ViolatedRules = rulesList,
			Strikes = if pSnap then pSnap.Strikes else 0,
			MaxStrikes = if pSnap then pSnap.MaxStrikes else Constants.MaxStrikes,
			DurationSeconds = durSec,
			ClockReached = clkStr,
			IsAlive = isAlive,
		})
	end

	-- docs/17: alive at dawn keeps the pocket, everyone else loses it; then the lucky cat's ×1.5 per player
	if pocketService then
		pocketService:OnShiftEnded(reason)
	end
	if indexService then
		indexService:OnShiftEnded(reason)
	end

	-- docs/23: a cleared Normal shift moves the campaign on (the team played the lowest NormalDay among them)
	local clearedNormalDay: number? = nil
	if endingId ~= "BadAllEliminated" and difficulty == "Normal"
		and (shiftStateService == nil or shiftStateService.GetMode == nil or shiftStateService:GetMode() == "shift")
	then
		clearedNormalDay = NightPacing.GetNight()
	end

	for _, player in ipairs(recipientPlayers) do
		local snap = if strikeService then strikeService:GetSnapshot(player) else nil
		local catMult = if pocketService then pocketService:GetPayoutMultiplier(player) else 1
		local playerCoins = if catMult ~= 1 then math.floor(totalCoins * catMult) else totalCoins
		local newBalance = playerCoins
		local wasEndlessUnlocked = profileStoreService ~= nil and profileStoreService.IsEndlessUnlocked ~= nil and profileStoreService:IsEndlessUnlocked(player) == true
		if profileStoreService then
			newBalance = profileStoreService:AddMoonCoins(player, playerCoins)
			profileStoreService:UnlockEnding(player, endingId)
			local profile = profileStoreService:GetProfile(player)
			if profile then
				if endingId == "BadAllEliminated" then
					profile.Stats.ShiftsFailed += 1
				else
					profile.Stats.ShiftsCleared += 1
					-- docs/24 L: only those still alive at dawn lived through the night
					if snap == nil or snap.IsAlive == true then
						profileStoreService:AddNightSurvived(player)
					end
				end
			end
			if clearedNormalDay then
				if profileStoreService.AdvanceNormalDay then
					profileStoreService:AdvanceNormalDay(player, clearedNormalDay)
				end
				if clearedNormalDay >= NightPacing.CampaignDays and profileStoreService.UnlockEndless then
					profileStoreService:UnlockEndless(player)
				end
			end
			profileStoreService:PublishLeaderboard(player) -- docs/24 L
		end
		local isEndlessNow = profileStoreService ~= nil and profileStoreService.IsEndlessUnlocked ~= nil and profileStoreService:IsEndlessUnlocked(player) == true
		local endlessJustUnlocked = (not wasEndlessUnlocked) and isEndlessNow

		if endingDef.BadgeId > 0 then
			pcall(function()
				BadgeService:AwardBadge(player.UserId, endingDef.BadgeId)
			end)
		end

		summaryEvent:FireClient(player, {
			Reason = reason,
			EndingId = endingId,
			TitleKey = endingDef.TitleKey,
			DescriptionKey = endingDef.DescriptionKey,
			Grade = grade,
			RelicPurified = relicPurified,
			Difficulty = difficulty,
			HourReached = hourReached,
			DurationSeconds = shiftElapsedSec,
			LastRuleId = if snap then snap.LastRuleId else nil,
			TotalStrikes = totalTeamStrikes,
			Stats = stats,
			PlayerRecords = playerRecords,
			EndlessJustUnlocked = endlessJustUnlocked,
			ClearedDay = clearedNormalDay,
			ContinueVote = {
				Ready = 0,
				Total = math.max(1, #recipientPlayers),
			},
			Rewards = {
				BaseCoins = baseCoins,
				DutyBonus = dutyBonus,
				GradeBonus = gradeBonus,
				GradeABonus = gradeABonus,
				Multiplier = mult,
				LuckyCatMultiplier = catMult,
				TotalEarned = playerCoins,
				NewBalance = newBalance,
			},
			IndexReport = if indexService then indexService:TakeReport(player) else nil,
		})
	end
end

return EndingService
