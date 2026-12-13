--!strict
-- Visual actors owned by existing director events. No new rules or damage paths.
-- Every ghost now has its own module (docs/14); `actors` stays for any future static actor.
local StareGhost = require(script.Parent.StareGhost)
local LensPhantom = require(script.Parent.LensPhantom)
local FormerManager = require(script.Parent.FormerManager) -- docs/14 §6: watches the shift clock itself (05:00)
local BodyBagGhost = require(script.Parent.BodyBagGhost)

local EventCast = {}
local actors: {[string]: Model} = {}

function EventCast.Clear(eventId: string)
	if eventId == "BlueLightAnomaly" then
		StareGhost.Leave() -- docs/14 §3: it walks back out
	elseif eventId == "CctvMandatoryPhantom" then
		LensPhantom.Clear()
	elseif eventId == "SpecialGhostIncursion" then
		BodyBagGhost.Deadline() -- docs/14 §5: time's up; a bag still out tears open (no-op once it's handled)
	end
	local actor = actors[eventId]
	if actor then actor:Destroy() end
	actors[eventId] = nil
end

-- Silent cancel for interrupting events (e.g. Red Light Hunt start) without triggering failure penalties
function EventCast.Cancel(eventId: string)
	if eventId == "BlueLightAnomaly" then
		StareGhost.Cancel()
	elseif eventId == "CctvMandatoryPhantom" then
		LensPhantom.Clear()
	elseif eventId == "SpecialGhostIncursion" then
		BodyBagGhost.Clear()
	end
	local actor = actors[eventId]
	if actor then actor:Destroy() end
	actors[eventId] = nil
end

function EventCast.Show(eventId: string)
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	if eventId == "BlueLightAnomaly" then
		StareGhost.Show() -- docs/14 §3: walks in, stands in the queue, its head follows you
		return
	elseif eventId == "CctvMandatoryPhantom" then
		LensPhantom.Show() -- docs/14 §4: on one feed; watch it 4 s and it bursts out; hops when you switch
		return
	elseif eventId == "SpecialGhostIncursion" then
		-- docs/14 §5: the body bag (BodyBagGhost.luau); the former manager has his own 05:00 appearance
		BodyBagGhost.Show()
		return
	end
end

function EventCast.ClearAll()
	StareGhost.Cancel()
	LensPhantom.Clear()
	FormerManager.Clear()
	BodyBagGhost.Clear()
	for eventId in pairs(actors) do EventCast.Clear(eventId) end
end

return EventCast
