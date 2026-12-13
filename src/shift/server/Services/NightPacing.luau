--!strict
-- Night-by-night pacing (2026-11-26). Night 1 is quiet; every later night brings more director events (ghosts,
-- dropped shelf items, spills, outages...), more store trash and more Shift Haunter sightings, up to the last entry
-- of each curve in Constants.NightPacing (the full pacing the game had before).
-- docs/23 (2026-12-05): the night is also the "Day N" the HUD shows.
--   Normal: the team's day is the lowest profile NormalDay (starts at Day 1 independently of the tutorial).
--   Nightmare: as before, the fewest ShiftsCleared among the participants, plus one.
--   Endless: always starts at Day 6 (after the 5-day campaign); every new loop adds one more day.
-- Random pacing (docs/23 G): Normal from Day 6 and every Endless night roll each curve on its own: each key of
-- Constants.NightPacing takes the value of a random night 1..#curve, rolled once per night.
local Constants = require(game:GetService("ReplicatedStorage").Shared.Constants)

local NightPacing = {}
local night = 1
local rolledIndex: { [string]: number }? = nil -- per-curve night index while this night is randomised

NightPacing.CampaignDays = 5 -- the manager's talk after a cleared Normal Day 5; random pacing after it
NightPacing.EndlessFirstDay = 1

function NightPacing.GetNight(): number
	return night
end

function NightPacing.SetNight(n: number)
	night = math.max(1, math.floor(n))
	workspace:SetAttribute("ShiftNight", night)
end

-- Rolls each curve's night on its own for the current night (docs/23 G)
function NightPacing.RollRandom()
	local rolls: { [string]: number } = {}
	for key, curve in pairs(Constants.NightPacing :: any) do
		if type(curve) == "table" and #curve > 0 then
			rolls[key] = math.random(1, #curve)
		end
	end
	rolledIndex = rolls
end

function NightPacing.ClearRandom()
	rolledIndex = nil
end

function NightPacing.IsRandom(): boolean
	return rolledIndex ~= nil
end

-- Whether a night of this difficulty uses random pacing
function NightPacing.UsesRandom(difficulty: string, n: number): boolean
	if difficulty == "Endless" then
		return true
	end
	return difficulty == "Normal" and n > NightPacing.CampaignDays
end

-- Sets the night and picks fixed or random pacing for it (shift start and every Endless loop)
function NightPacing.Begin(n: number, difficulty: string)
	NightPacing.SetNight(n)
	if NightPacing.UsesRandom(difficulty, night) then
		NightPacing.RollRandom()
	else
		NightPacing.ClearRandom()
	end
end

-- Value of a per-night curve (a key of Constants.NightPacing); nights past the end of the curve use its last value.
-- A randomised night uses the night rolled for that curve.
function NightPacing.Get(key: string): number
	local curve: { number } = (Constants.NightPacing :: any)[key]
	local idx = if rolledIndex and rolledIndex[key] then rolledIndex[key] else night
	return curve[math.clamp(idx, 1, #curve)]
end

-- Night for a shift with these players and this difficulty (see the header)
function NightPacing.FromParticipants(players: { Player }, profileStoreService: any, difficulty: string?): number
	if difficulty == "Endless" then
		return NightPacing.EndlessFirstDay
	end
	local useNormalDay = difficulty == "Normal"
	local fewest: number? = nil
	for _, p in ipairs(players) do
		local profile = if profileStoreService then profileStoreService:GetProfile(p) else nil
		local value: number? = nil
		if profile and useNormalDay and type(profile.NormalDay) == "number" then
			value = profile.NormalDay
		elseif profile and profile.Stats and type(profile.Stats.ShiftsCleared) == "number" then
			value = profile.Stats.ShiftsCleared + 1
		end
		if value then
			fewest = if fewest then math.min(fewest, value) else value
		end
	end
	return fewest or 1
end

return NightPacing
