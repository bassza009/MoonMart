-- Studio Edit regression. A local environment runs the real StrikeService source against a
-- virtual clock; it never sends a remote, edits a live profile, or starts a shift.
return function(source: string)
	local player = {UserId = 901, Parent = true}
	local other = {UserId = 902, Parent = true}
	local players = { GetPlayers = function() return {player, other} end }
	local phase = "ActiveShift"
	local shift = {
		GetPhase = function() return phase end,
		GetMode = function() return "shift" end,
		IsParticipant = function() return true end,
		GetParticipants = players.GetPlayers,
		GetCurrentHour = function() return 2 end,
		StopClock = function() end,
		TransitionTo = function(_, value) phase = value end,
	}
	local now, alarms, bites, stares, endings = 0, {}, {}, {}, {}
	local function delay(seconds, fn)
		table.insert(alarms, {at = now + seconds, fn = fn})
	end
	local function advance(seconds)
		local finish = now + seconds
		while #alarms > 0 do
			table.sort(alarms, function(a,b) return a.at < b.at end)
			if alarms[1].at > finish then break end
			local alarm = table.remove(alarms, 1)
			now = alarm.at
			alarm.fn()
		end
		now = finish
	end
	local haunter = {
		BeginStare = function(p) table.insert(stares, p) end,
		ClearPlayer = function() end,
		Reset = function() end,
	}
	local remotes = { GetEvent = function(_, name)
		return {
			FireAllClients = function() end,
			FireClient = function(_, recipient, data)
				if name == "CutsceneCommand" then table.insert(bites, {recipient, data}) end
			end,
		}
	end }
	local shared = {Constants={MaxStrikes=3}, Network={Remotes=remotes}, Types={}}
	local env = setmetatable({
		game = {GetService = function(_, name) return if name == "Players" then players else {Shared=shared} end},
		task = {delay=delay}, require = function(module) return module end,
		script = {Parent={ShiftHaunterEncounter=haunter}},
	}, {__index=getfenv()})
	local chunk = assert(loadstring(source))
	setfenv(chunk, env)
	local strikes = chunk()
	strikes:Init({ShiftStateService=shift, EndingService={
		EvaluateAndFinish=function(_, reason) table.insert(endings, reason) end,
	}})
	strikes:RegisterPlayer(player)
	strikes:RegisterPlayer(other)
	for _ = 1, 2 do strikes:AddStrike(player, "RULE_01") end
	assert(#stares == 0 and #bites == 0, "only a third strike starts the fatal stare")
	strikes:AddStrike(player, "RULE_01")
	strikes:AddStrike(player, "RULE_01")
	assert(#stares == 1 and stares[1] == player and #bites == 0, "third strike must start exactly one world stare before the bite")
	advance(2.99)
	assert(#bites == 0, "seated stare ended before three seconds")
	advance(0.02)
	assert(#bites == 1 and bites[1][1] == player and not bites[1][2].AllEliminated, "target alone sees co-op bite")
	for _ = 1, 3 do strikes:AddStrike(other, "RULE_01") end
	strikes:CheckPartyEliminated()
	advance(3.1)
	assert(#bites == 2 and bites[2][1] == other and bites[2][2].AllEliminated, "last player sees party-ending bite")
	assert(#endings == 0, "summary interrupted the final bite")
	advance(2.3)
	assert(#endings == 1 and endings[1] == "AllEliminated", "party ended once both bites finished")
	phase = "ActiveShift"
	strikes:ResetForNewShift()
	for _ = 1, 3 do strikes:AddStrike(player, "RULE_01") end
	strikes:ResetForNewShift()
	advance(6)
	assert(#bites == 2 and strikes:IsAlive(player), "previous shift callback reached a new session")
end
