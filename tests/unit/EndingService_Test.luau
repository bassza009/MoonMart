-- Contract tests for ServerScriptService.ShiftServer.Services.EndingService.
return function(t)
	local ServerScriptService = game:GetService("ServerScriptService")
	local EndingService = require(ServerScriptService.ShiftServer.Services.EndingService)
	local expect = t.expect

	local function setupStubs()
		local transitions = {}
		local phase = "ActiveShift"
		EndingService:Init({
			ShiftStateService = {
				GetDifficulty = function() return "Normal" end,
				GetCurrentHour = function() return 6 end,
				GetParticipants = function() return {} end,
				GetElapsedSeconds = function() return 540 end,
				GetFormattedClock = function() return "06:00" end,
				TransitionTo = function(_, nextPhase)
					phase = nextPhase
					table.insert(transitions, nextPhase)
				end,
			},
			StrikeService = {
				GetTotalTeamStrikes = function() return 0 end,
			},
			StoreDutyService = {
				GetShiftStats = function()
					return {
						CustomersServed = 4,
						OrdersMicrowaved = 2,
						ShelvesRestocked = 2,
						SpillsCleaned = 1,
						AnomaliesBagged = 1,
						RandomEventsHandled = 1,
						RevenueBaht = 240,
					}
				end,
				IsRelicPurifiedThisShift = function() return false end,
			},
			ProfileStoreService = nil,
		})
		EndingService:ResetForNewShift(false)
		return transitions, function() return phase end
	end

	-- EvaluateAndFinish transitions once to ShiftEnded and ignores duplicate invocations until reset.
	t.test("EvaluateAndFinish records reason and enforces single-trigger guard", function()
		local transitions, getPhase = setupStubs()
		expect.equal(EndingService:GetLastReason(), nil)

		EndingService:EvaluateAndFinish("DawnReached")
		expect.equal(EndingService:GetLastReason(), "DawnReached")
		expect.equal(getPhase(), "ShiftEnded")
		expect.equal(#transitions, 1)

		-- Duplicate trigger before ResetForNewShift must be ignored
		EndingService:EvaluateAndFinish("AllEliminated")
		expect.equal(EndingService:GetLastReason(), "DawnReached")
		expect.equal(#transitions, 1)
	end)

	-- ResetForNewShift(true) keeps lastEndingReason for continuation; ResetForNewShift(false) clears it.
	t.test("ResetForNewShift respects continuation flag for lastEndingReason", function()
		local transitions = setupStubs()
		EndingService:EvaluateAndFinish("DawnReached")
		EndingService:ResetForNewShift(true)
		expect.equal(EndingService:GetLastReason(), "DawnReached")

		EndingService:EvaluateAndFinish("AllEliminated")
		expect.equal(EndingService:GetLastReason(), "AllEliminated")
		expect.equal(#transitions, 2)

		EndingService:ResetForNewShift(false)
		expect.equal(EndingService:GetLastReason(), nil)
	end)
end
