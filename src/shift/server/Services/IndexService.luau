--!strict
--[[
	Moon Mart — Index tracking (docs/17 C3, C5, C6)
	* Seen: an event counts as seen for every living participant when it starts. Ghosts and customers count when
	  the player actually saw them: the client reports what was on its screen (IndexSightingController: own eyes,
	  CCTV feeds, the peephole) and the server checks the subject is really out there; a jump scare counts too.
	* Survived: when the encounter ends with the player alive and without a strike from it. An event's encounter
	  ends with the event (and so does its linked ghost's); everything else ends at dawn. A related strike or an
	  elimination since it was seen means not survived this time.
	* Rewards, paid straight into the profile: +20 coins the first time an entry is seen, +50 the first time it is
	  survived; a free title for surviving a whole category (endings: reaching all five). The shift summary lists
	  them (EndingService -> IndexReport); no pop-ups during the shift.
	The tutorial counts too (the evening clerk only appears there); its sightings resolve when it ends.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local IndexConfig = require(Shared.Config.IndexConfig)
local NpcsConfig = require(Shared.Config.NpcsConfig)
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry

local SEEN_COINS = 20
local SURVIVED_COINS = 50
local HAUNTER_TAG = "MoonMartShiftHaunter" -- Shared.ShiftHaunter Tag

-- A ghost whose encounter is one of these events resolves when that event ends
local LINKED_GHOSTS: { [string]: { string } } = {
	BlueLightAnomaly = { "Ghost_UnblinkingStare" },
	BackdoorDelivery = { "Ghost_BackdoorKnocker" },
	CctvMandatoryPhantom = { "SpecialGhost_LensPhantom" },
	SpecialGhostIncursion = { "SpecialGhost_AnomalousCorpse" },
	NameCallerCustomer = { "Ghost_MimicCustomer" },
	StockroomLureVoice = { "Ghost_StockroomStalker" },
	FreezerDoorSurge = { "SpecialGhost_FreezerWraith" },
	RedLightStockRitual = { "ShiftHaunter" },
}

-- Strike reasons that aren't a rule number, per entry
local EXTRA_REASONS: { [string]: { string } } = {
	SpecialGhost_LensPhantom = { "CctvLensStare" },
	CctvMandatoryPhantom = { "CctvLensStare" },
	SpecialGhost_FreezerWraith = { "FreezerDoorSurge" },
	FreezerDoorSurge = { "FreezerDoorSurge" },
	ShiftHaunter = { "REDHUNT_CAUGHT", "REDHUNT_COUNTER", "REDHUNT_OUTSIDE", "REDHUNT_RELIC" },
	RedLightStockRitual = { "REDHUNT_CAUGHT", "REDHUNT_COUNTER", "REDHUNT_OUTSIDE", "REDHUNT_RELIC" },
}

-- Titles for a whole category (ShopAndCodexConfig.ShopItems, UnlockOnly)
local CATEGORY_TITLES: { [string]: string } = {
	Ghosts = "Title_IndexGhosts",
	Events = "Title_IndexEvents",
	Customers = "Title_IndexCustomers",
	Endings = "Title_IndexEndings",
}

type Sighting = { At: number, Resolved: boolean }
type Report = { Seen: { string }, Survived: { string }, Titles: { string }, Coins: number }

local IndexService = {
	Name = "IndexService",
}

local profileStoreService: any = nil
local shiftStateService: any = nil
local strikeService: any = nil

local sightings: { [Player]: { [string]: Sighting } } = {}
local strikeLog: { [Player]: { { Reason: string, At: number } } } = {}
local reports: { [Player]: Report } = {}
local eventStartedAt: { [string]: number } = {}
local templateToId: { [string]: string } = {}
local npcModels: { [Model]: string } = {} -- models in the world with an NpcId (cast, ghosts), for sighting checks

local function reportFor(player: Player): Report
	local r = reports[player]
	if not r then
		r = { Seen = {}, Survived = {}, Titles = {}, Coins = 0 }
		reports[player] = r
	end
	return r
end

local function reasonsFor(id: string): { [string]: boolean }
	local set: { [string]: boolean } = {}
	local entry = IndexConfig.Get(id)
	if entry then
		for _, slot in ipairs(entry.RuleSlots) do
			set[string.format("RULE_%02d", slot)] = true
		end
	end
	for _, extra in ipairs(EXTRA_REASONS[id] or {}) do
		set[extra] = true
	end
	return set
end

local function isLivingParticipant(player: Player): boolean
	if not player.Parent then
		return false
	end
	if strikeService and not strikeService:IsAlive(player) then
		return false
	end
	if shiftStateService and shiftStateService.IsParticipant and not shiftStateService:IsParticipant(player) then
		return false
	end
	return true
end

local function inPlay(): boolean
	if not shiftStateService then
		return false
	end
	local phase = shiftStateService:GetPhase()
	return phase == "ActiveShift" or phase == "IntroOrTutorial" or phase == "PreShift"
end

local function notify(player: Player, id: string, kind: string)
	-- the in-shift book shows a red dot on its Index tab (no pop-up)
	Remotes.GetEvent("Shift", "IndexUpdate"):FireClient(player, { Id = id, Kind = kind })
end

local function checkTitles(player: Player)
	local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
	if not profile then
		return
	end
	for _, cat in ipairs(IndexConfig.Categories) do
		local titleId = CATEGORY_TITLES[cat.Id]
		if titleId and not profile.OwnedItems[titleId] and ShopAndCodexConfig.ShopItems[titleId] then
			local total, done = 0, 0
			for _, e in ipairs(IndexConfig.Entries) do
				if e.Category == cat.Id and e.Enabled then
					total += 1
					local ok = if cat.Id == "Endings"
						then profile.EndingsUnlocked[e.Id] == true
						else (profile.Index.Survived[e.Id] or 0) > 0
					if ok then
						done += 1
					end
				end
			end
			if total > 0 and done == total then
				profile.OwnedItems[titleId] = true
				table.insert(reportFor(player).Titles, titleId)
			end
		end
	end
end

-- Records one encounter. newEncounter: an event that started again counts again (its survival is re-judged).
function IndexService:MarkSeen(player: Player, id: string, newEncounter: boolean?)
	local entry = IndexConfig.Get(id)
	if not entry or not entry.Enabled or entry.Category == "Endings" then
		return
	end
	if not inPlay() or not isLivingParticipant(player) then
		return
	end
	local mine = sightings[player]
	if not mine then
		mine = {}
		sightings[player] = mine
	end
	local existing = mine[id]
	if existing and not (newEncounter and existing.Resolved) then
		return -- already counted this shift (customers and ghosts count once a shift)
	end
	mine[id] = { At = os.clock(), Resolved = false }
	local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
	if not profile then
		return
	end
	local before = profile.Index.Seen[id] or 0
	profile.Index.Seen[id] = before + 1
	if before == 0 and not profile.IndexRewardsPaid[id .. ":seen"] then
		profile.IndexRewardsPaid[id .. ":seen"] = true
		profileStoreService:AddMoonCoins(player, SEEN_COINS) -- also syncs the profile
		local r = reportFor(player)
		table.insert(r.Seen, id)
		r.Coins += SEEN_COINS
	else
		profileStoreService:SyncToClient(player)
	end
	notify(player, id, "Seen")
end

-- Judges one encounter: alive, and no strike from it since it was seen
function IndexService:Resolve(player: Player, id: string)
	local mine = sightings[player]
	local s = if mine then mine[id] else nil
	if not s or s.Resolved then
		return
	end
	s.Resolved = true
	if not player.Parent or (strikeService and not strikeService:IsAlive(player)) then
		return
	end
	local related = reasonsFor(id)
	for _, strike in ipairs(strikeLog[player] or {}) do
		if strike.At >= s.At - 0.5 and related[strike.Reason] then
			return -- a strike from it: not survived this time
		end
	end
	local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
	if not profile then
		return
	end
	local before = profile.Index.Survived[id] or 0
	profile.Index.Survived[id] = before + 1
	if before == 0 and not profile.IndexRewardsPaid[id .. ":survived"] then
		profile.IndexRewardsPaid[id .. ":survived"] = true
		profileStoreService:AddMoonCoins(player, SURVIVED_COINS)
		local r = reportFor(player)
		table.insert(r.Survived, id)
		r.Coins += SURVIVED_COINS
		checkTitles(player)
	else
		profileStoreService:SyncToClient(player)
	end
	notify(player, id, "Survived")
end

local function resolveAll(player: Player)
	local mine = sightings[player]
	if not mine then
		return
	end
	for id, s in pairs(mine) do
		if not s.Resolved then
			IndexService:Resolve(player, id)
		end
	end
end

local function participants(): { Player }
	return if shiftStateService and shiftStateService.GetParticipants then shiftStateService:GetParticipants() else Players:GetPlayers()
end

-- ------------------------------------------------------------------ hooks from other services

function IndexService:OnEventStarted(eventId: string)
	eventStartedAt[eventId] = os.clock()
	for _, player in ipairs(participants()) do
		self:MarkSeen(player, eventId, true)
	end
end

function IndexService:OnEventEnded(eventId: string)
	local started = eventStartedAt[eventId]
	eventStartedAt[eventId] = nil
	for _, player in ipairs(participants()) do
		self:Resolve(player, eventId)
		local mine = sightings[player]
		for _, ghostId in ipairs(LINKED_GHOSTS[eventId] or {}) do
			local s = if mine then mine[ghostId] else nil
			if s and not s.Resolved and started and s.At >= started - 1 then
				self:Resolve(player, ghostId)
			end
		end
	end
end

-- StrikeService, whenever a strike really lands (after the amulet)
function IndexService:OnStrike(player: Player, reason: string)
	local log = strikeLog[player]
	if not log then
		log = {}
		strikeLog[player] = log
	end
	table.insert(log, { Reason = reason, At = os.clock() })
end

-- GhostScares: a jump scare shows the ghost to that player
function IndexService:OnGhostScare(player: Player, template: string)
	local id = templateToId[template]
	if id then
		self:MarkSeen(player, id)
	end
end

-- EndingService, before the payout: dawn ends every open encounter (everyone dead -> nothing survives)
function IndexService:OnShiftEnded(reason: string)
	for _, player in ipairs(participants()) do
		if reason == "DawnReached" then
			resolveAll(player)
		end
	end
end

-- EndingService, after it unlocked tonight's ending: what this player gained, for the summary (then cleared)
function IndexService:TakeReport(player: Player): Report?
	checkTitles(player) -- tonight's ending may have finished the Endings page
	local r = reports[player]
	reports[player] = nil
	if r and (#r.Seen > 0 or #r.Survived > 0 or #r.Titles > 0) then
		return r
	end
	return nil
end

-- Called first in resetAllShiftServices, while GetMode() is still the session that is closing
function IndexService:ResetForNewShift()
	-- the tutorial has no dawn: what was met there counts as survived when it closes
	local closingMode = if shiftStateService and shiftStateService.GetMode then shiftStateService:GetMode() else "shift"
	if closingMode == "tutorial" then
		for player in pairs(sightings) do
			if player.Parent then
				resolveAll(player)
			end
		end
	end
	table.clear(sightings)
	table.clear(strikeLog)
	table.clear(eventStartedAt)
end

-- ------------------------------------------------------------------ client sightings

-- Is `id` really out there for this player right now?
local function subjectPresent(player: Player, id: string): boolean
	if id == "ShiftHaunter" then
		for _, m in ipairs(CollectionService:GetTagged(HAUNTER_TAG)) do
			if m:GetAttribute("TargetUserId") == player.UserId then
				return true
			end
		end
		local hunt = workspace:FindFirstChild("RedLightHunt")
		return hunt ~= nil and hunt:GetAttribute("Active") == true
	end
	if not NpcsConfig[id] then
		return false
	end
	for model, npcId in pairs(npcModels) do
		if not model:IsDescendantOf(workspace) then
			npcModels[model] = nil
		elseif npcId == id then
			return true
		end
	end
	return false
end

local function trackNpc(inst: Instance)
	if inst:IsA("Model") then
		local id = inst:GetAttribute(Constants.Attributes.NpcId)
		if type(id) == "string" then
			npcModels[inst] = id
		end
	end
end

function IndexService:Init(registry: ServiceRegistry)
	profileStoreService = registry.ProfileStoreService
	shiftStateService = registry.ShiftStateService
	strikeService = registry.StrikeService
	for id, def in pairs(NpcsConfig :: { [string]: any }) do
		if type(def) == "table" and type(def.ModelTemplateName) == "string" then
			templateToId[def.ModelTemplateName] = id
		end
	end
end

function IndexService:Start()
	for _, d in ipairs(workspace:GetDescendants()) do
		trackNpc(d)
	end
	workspace.DescendantAdded:Connect(function(d: Instance)
		trackNpc(d)
		if d:IsA("Model") and not npcModels[d] then
			task.delay(0.5, function() -- an NpcId set just after parenting
				if d.Parent then
					trackNpc(d)
				end
			end)
		end
	end)

	-- a small budget per player: a burst of 6 reports, then 4 a second (the client sends 2 a tick at most)
	local budget: { [Player]: { Tokens: number, At: number } } = {}
	Remotes.GetEvent("Shift", "IndexSeen").OnServerEvent:Connect(function(player: Player, id: unknown)
		if type(id) ~= "string" or #id > 64 then
			return
		end
		local now = os.clock()
		local b = budget[player]
		if not b then
			b = { Tokens = 6, At = now }
			budget[player] = b
		end
		b.Tokens = math.min(6, b.Tokens + (now - b.At) * 4)
		b.At = now
		if b.Tokens < 1 then
			return
		end
		b.Tokens -= 1
		local entry = IndexConfig.Get(id)
		if not entry or (entry.Photo ~= "Model" and entry.Photo ~= "Haunter") then
			return -- events and endings are never reported by clients
		end
		if subjectPresent(player, id) then
			self:MarkSeen(player, id)
		end
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		sightings[player] = nil
		strikeLog[player] = nil
		reports[player] = nil
		budget[player] = nil
	end)
end

return IndexService
