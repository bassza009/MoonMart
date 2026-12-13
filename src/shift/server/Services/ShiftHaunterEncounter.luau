--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Haunter = require(ReplicatedStorage.Shared.ShiftHaunter)
local Constants = require(ReplicatedStorage.Shared.Constants)
local Placement = require(script.Parent.ShiftHaunterPlacement)
local NightPacing = require(script.Parent.NightPacing)
local Encounter = {}
local rng = Random.new()
local active: {[Player]: Model} = {}
-- When each player's next sighting is due (os.clock). Tuning: Constants.ShiftHaunterApparition.
local nextSighting: {[Player]: number} = {}

function Encounter.ClearPlayer(player: Player)
	local ghost = active[player]
	if ghost then
		active[player] = nil
		ghost:Destroy()
	end
end

local function appear(player: Player, seated: boolean): Model?
	Encounter.ClearPlayer(player)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local map = workspace:FindFirstChild("MoonMartGreybox")
	if not map or not root or not root:IsA("BasePart") then return nil end
	local occupied: {Vector3} = {}
	for _, ghost in pairs(active) do
		local origin = ghost:GetAttribute("HaunterAnchor")
		if typeof(origin) == "CFrame" then table.insert(occupied, origin.Position + origin.LookVector) end
	end
	-- docs/12 D: a standing sighting is either far away in the store or knocking on the shop window from outside
	local variant = if seated then "Seated" else "Standing"
	local spot: CFrame? = nil
	if not seated and rng:NextNumber() < Constants.ShiftHaunterApparition.WindowChance then
		spot = Placement.FindWindowSpot(map, root.Position, rng, char)
		if spot then
			variant = "Window"
		end
	end
	spot = spot or Placement.FindSpot(map, root.CFrame, seated, rng, char, occupied)
	if not spot then return nil end
	local anchor = spot :: CFrame
	local clip = if seated then "IdleSeated" else "IdleStanding"
	local rig = Haunter.Create("Ghost_ShiftHaunter")
	Haunter.Pose(rig, clip, 0, anchor)
	rig.model:SetAttribute("HaunterVariant", variant)
	rig.model:SetAttribute("HaunterClip", clip)
	rig.model:SetAttribute("HaunterAnchor", anchor)
	rig.model:SetAttribute("HaunterStartTime", workspace:GetServerTimeNow())
	rig.model:SetAttribute("TargetUserId", player.UserId)
	rig.model:SetAttribute("Room", Placement.RoomAt(map, root.Position))
	rig.model:AddTag(Haunter.Tag)
	active[player] = rig.model
	rig.model.Parent = workspace
	return rig.model
end

function Encounter.BeginStare(player: Player)
	appear(player, true)
end

-- Where this player's Haunter sits (the 3rd-strike stare), so the bite can lunge from that spot
function Encounter.GetAnchor(player: Player): CFrame?
	local ghost = active[player]
	local anchor = ghost and ghost:GetAttribute("HaunterAnchor")
	return if typeof(anchor) == "CFrame" then anchor else nil
end

function Encounter.ClearSightings()
	table.clear(nextSighting)
	for player, ghost in pairs(active) do
		if ghost:GetAttribute("HaunterClip") == "IdleStanding" then
			Encounter.ClearPlayer(player)
		end
	end
end

function Encounter.Reset()
	table.clear(nextSighting)
	for player in pairs(active) do Encounter.ClearPlayer(player) end
end

-- Seconds until this player's next sighting: 2–4 min (Nightmare 1.5–3), half that for the first one of a shift.
local function sightingDelay(shift: any, first: boolean): number
	local cfg = Constants.ShiftHaunterApparition
	local nightmare = shift.GetDifficulty ~= nil and shift:GetDifficulty() == "Nightmare"
	local lo = if nightmare then cfg.NightmareIntervalMin else cfg.IntervalMin
	local hi = if nightmare then cfg.NightmareIntervalMax else cfg.IntervalMax
	local scale = (if first then cfg.FirstDelayScale else 1) * NightPacing.Get("HaunterIntervalScale")
	return rng:NextNumber(lo * scale, hi * scale)
end

-- rules (RuleEngineService, optional) lets sightings wait out the red light.
function Encounter.Start(shift: any, strikes: any, rules: any?)
	task.spawn(function()
		while true do
			task.wait(1)
			if shift:GetPhase() ~= "ActiveShift" or shift:GetMode() ~= "shift" or workspace:GetAttribute("ShiftClosing") == true then
				Encounter.ClearSightings()
				continue
			end
			if workspace:GetAttribute("NpcSpawningClosed") == true then
				continue
			end
			local now = os.clock()
			local redLight = rules ~= nil and rules.GetLightMode ~= nil and rules:GetLightMode() == "Red"
			for player in pairs(nextSighting) do
				if player.Parent == nil then nextSighting[player] = nil end
			end
			for _, player in ipairs(shift:GetParticipants()) do
				local due = nextSighting[player]
				if not strikes:IsAlive(player) then
					nextSighting[player] = nil
				elseif not due then
					nextSighting[player] = now + sightingDelay(shift, true)
				elseif now >= due and not active[player] then
					if redLight then
						-- Never during the red light: try again shortly after it ends
						nextSighting[player] = now + rng:NextNumber(10, 20)
					else
						nextSighting[player] = now + sightingDelay(shift, false)
						local ghost = appear(player, false)
						if ghost then
							local cfg = Constants.ShiftHaunterApparition
							task.delay(rng:NextNumber(cfg.VisibleMinSeconds, cfg.VisibleMaxSeconds), function()
								if active[player] == ghost then Encounter.ClearPlayer(player) end
							end)
						else
							-- No free spot in this room right now: try again a little later, not a whole interval later
							nextSighting[player] = now + rng:NextNumber(15, 30)
						end
					end
				end
			end
		end
	end)
end

return Encounter
