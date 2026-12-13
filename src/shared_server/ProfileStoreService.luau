--!strict
--[[
	Moon Mart — ProfileStore Persistence Wrapper
	Wraps lm-loleris/profilestore with an in-memory Studio mock fallback
	so scripts run smoothly even before `wally install` has been executed.
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage.Shared
local ConsumablesConfig = require(Shared.Config.ConsumablesConfig)
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

type PlayerProfile = Types.PlayerProfile
type LocaleCode = Types.LocaleCode
type EndingId = Types.EndingId
type ServiceRegistry = Types.ServiceRegistry

local STORE_NAME = "MoonMart_PlayerData_v1"

local SCHEMA_VERSION = 4
local MAX_PROCESSED_RECEIPTS = 100

-- docs/24 L: ranked copies of the two leaderboard scores (key = UserId). Written at each shift end and on leave;
-- never lowered. No board reads them yet.
local LEADERBOARD_STORES = {
	NightsSurvived = "MoonMart_LB_NightsSurvived",
	CoinsEarned = "MoonMart_LB_CoinsEarned",
}

local DEFAULT_PROFILE: PlayerProfile = {
	SchemaVersion = SCHEMA_VERSION,
	HasCompletedTutorial = false,
	MoonCoins = 0,
	OwnedItems = {
		Flashlight_Standard = true,
		Title_NightTrainee = true,
	},
	EquippedLoadout = {
		StarterTool = "Flashlight_Standard",
		CharmId = nil,
		CosmeticTitle = "Title_NightTrainee",
	},
	Codex = {
		RulesDiscovered = {},
		NpcsEncountered = {},
		LoreNotes = {},
	},
	EndingsUnlocked = {},
	Consumables = {},
	PocketLoadout = {},
	InPocket = {},
	Index = {
		Seen = {},
		Survived = {},
	},
	IndexRewardsPaid = {},
	ProcessedReceipts = {},
	GiftedStarterPocket = false,
	NormalDay = 1,
	EndlessUnlocked = false,
	SpeechParticle = nil,
	SeenTutorialV2 = false,
	Stats = {
		ShiftsCleared = 0,
		ShiftsFailed = 0,
		TotalStrikes = 0,
		DutiesCompleted = 0,
		GhostsDetected = 0,
		NightsSurvived = 0,
		CoinsEarned = 0,
	},
	Settings = {
		Locale = "th",
		ShaderQuality = "Medium",
		LowDetail = false,
		BrightMode = false,
		ShadowsEnabled = true,
		CameraBob = true,
		ReduceFlashing = false,
		Fov = 70,
		MasterVolume = 1.0,
		AmbienceVolume = 0.72,
		SfxVolume = 0.92,
		Muted = false,
		Sensitivity = 1.0,
		InvertY = false,
		SprintMode = "Hold",
		CrouchMode = "Toggle",
		CrosshairEnabled = true,
		CustomHudLayout = {
			Touch = {},
			Desktop = {},
		},
	},
}

local VALID_HUD_TARGETS: { [string]: boolean } = {
	Touch_Crouch = true,
	Touch_Sprint = true,
	Touch_Rulebook = true,
	Touch_QuickPing = true,
	Touch_Flashlight = true,
	Touch_Glasses = true,
	Touch_PutBack = true,
	Touch_Drop = true,
	HideExitButton = true,
	TodoCollapsedTab = true,
	EquipmentDock = true,
	AudioMuteBtn = true,
}

local function isFiniteNumber(v: unknown): boolean
	return type(v) == "number" and v == v and math.abs(v) < math.huge
end

local function roundDecimal(val: number, decimals: number): number
	local factor = 10 ^ decimals
	return math.round(val * factor) / factor
end

local function sanitizeHudSlot(raw: unknown): Types.HudSlotTransform?
	if type(raw) ~= "table" then
		return nil
	end
	local tbl = raw :: { [string]: any }
	if not (isFiniteNumber(tbl.XScale) and isFiniteNumber(tbl.YScale) and isFiniteNumber(tbl.Scale)) then
		return nil
	end
	return {
		XScale = roundDecimal(math.clamp(tbl.XScale :: number, 0.04, 0.96), 4),
		YScale = roundDecimal(math.clamp(tbl.YScale :: number, 0.08, 0.94), 4),
		Scale = roundDecimal(math.clamp(tbl.Scale :: number, 0.70, 1.40), 2),
	}
end

local function sanitizeCustomHudLayout(raw: unknown): Types.CustomHudLayoutMap
	local out: Types.CustomHudLayoutMap = {
		Touch = {},
		Desktop = {},
	}
	if type(raw) ~= "table" then
		return out
	end
	local tbl = raw :: { [string]: any }
	for _, profileName in ipairs({ "Touch", "Desktop" }) do
		local bucket = tbl[profileName]
		if type(bucket) == "table" then
			local targetOut = (out :: any)[profileName] :: { [string]: Types.HudSlotTransform }
			for targetId, slotRaw in pairs(bucket :: { [any]: any }) do
				if type(targetId) == "string" and VALID_HUD_TARGETS[targetId] then
					local cleanSlot = sanitizeHudSlot(slotRaw)
					if cleanSlot then
						targetOut[targetId] = cleanSlot
					end
				end
			end
		end
	end
	return out
end

local function hudLayoutsEqual(a: Types.CustomHudLayoutMap, b: Types.CustomHudLayoutMap): boolean
	for _, profileName in ipairs({ "Touch", "Desktop" }) do
		local mapA = (a :: any)[profileName] :: { [string]: Types.HudSlotTransform }
		local mapB = (b :: any)[profileName] :: { [string]: Types.HudSlotTransform }
		for k, va in pairs(mapA) do
			local vb = mapB[k]
			if not vb or math.abs(va.XScale - vb.XScale) > 1e-4 or math.abs(va.YScale - vb.YScale) > 1e-4 or math.abs(va.Scale - vb.Scale) > 1e-3 then
				return false
			end
		end
		for k in pairs(mapB) do
			if mapA[k] == nil then
				return false
			end
		end
	end
	return true
end

local function deepCopy<T>(tbl: T): T
	if type(tbl) ~= "table" then
		return tbl
	end
	local copy: { [any]: any } = {}
	for k, v in pairs(tbl :: { [any]: any }) do
		copy[k] = deepCopy(v)
	end
	return (copy :: any) :: T
end

-- Brings any loaded profile up to SCHEMA_VERSION. Safe to run on every load.
local function migrateProfile(data: PlayerProfile)
	local raw = data :: any
	raw.OwnedItems = raw.OwnedItems or {}
	raw.EquippedLoadout = raw.EquippedLoadout or {}
	raw.Consumables = raw.Consumables or {}
	raw.PocketLoadout = raw.PocketLoadout or {}
	raw.InPocket = raw.InPocket or {}
	raw.Index = raw.Index or {}
	raw.Index.Seen = raw.Index.Seen or {}
	raw.Index.Survived = raw.Index.Survived or {}
	raw.IndexRewardsPaid = raw.IndexRewardsPaid or {}
	raw.ProcessedReceipts = raw.ProcessedReceipts or {}
	if raw.GiftedStarterPocket == nil then
		raw.GiftedStarterPocket = false
	end
	raw.Stats = raw.Stats or {}
	local cleared = math.max(0, math.floor(tonumber(raw.Stats.ShiftsCleared) or 0))

	-- docs/23: schema v3 adds the Normal campaign day and the Endless unlock. NormalDay starts at 1 independently
	-- of the tutorial; 5+ clears already unlock Endless.
	if (tonumber(raw.SchemaVersion) or 1) < 3 then
		raw.NormalDay = math.max(1, cleared + 1)
		raw.EndlessUnlocked = cleared >= 5
		raw.SeenTutorialV2 = false
	end
	if not isFiniteNumber(raw.NormalDay) or raw.NormalDay < 1 then
		raw.NormalDay = math.max(1, cleared + 1)
	end
	raw.NormalDay = math.floor(raw.NormalDay)
	if type(raw.EndlessUnlocked) ~= "boolean" then
		raw.EndlessUnlocked = cleared >= 5
	end
	if type(raw.SeenTutorialV2) ~= "boolean" then
		raw.SeenTutorialV2 = false
	end
	if raw.SpeechParticle ~= "krub" and raw.SpeechParticle ~= "ka" then
		raw.SpeechParticle = nil
	end

	-- docs/24 L: schema v4 adds the leaderboard scores. Earlier players start from what they already have (cleared
	-- shifts, the coins they hold) rather than 0. (Reconcile has already filled the new keys with 0, so this keys off
	-- the stored version.)
	for _, key in ipairs({ "NightsSurvived", "CoinsEarned" }) do
		if not isFiniteNumber(raw.Stats[key]) or raw.Stats[key] < 0 then
			raw.Stats[key] = 0
		end
		raw.Stats[key] = math.floor(raw.Stats[key])
	end
	if (tonumber(raw.SchemaVersion) or 1) < 4 then
		raw.Stats.NightsSurvived = math.max(raw.Stats.NightsSurvived, cleared)
		raw.Stats.CoinsEarned = math.max(raw.Stats.CoinsEarned, math.max(0, math.floor(tonumber(raw.MoonCoins) or 0)))
	end

	-- Backfill and normalize Settings without clobbering existing fields
	if type(raw.Settings) ~= "table" then
		raw.Settings = {}
	end
	local s = raw.Settings :: { [string]: any }
	local defS = DEFAULT_PROFILE.Settings
	if s.Locale ~= "th" and s.Locale ~= "en" then
		s.Locale = defS.Locale
	end
	for _, boolKey in ipairs({
		"LowDetail",
		"BrightMode",
		"ShadowsEnabled",
		"CameraBob",
		"ReduceFlashing",
		"Muted",
		"InvertY",
		"CrosshairEnabled",
	}) do
		if type(s[boolKey]) ~= "boolean" then
			s[boolKey] = (defS :: any)[boolKey]
		end
	end
	s.TranscriptionEnabled = nil
	if s.ShaderQuality ~= "Off" and s.ShaderQuality ~= "Medium" and s.ShaderQuality ~= "High" then
		s.ShaderQuality = defS.ShaderQuality
	end
	s.Fov = if isFiniteNumber(s.Fov) then math.clamp(math.round(s.Fov :: number), 65, 95) else defS.Fov
	s.MasterVolume = if isFiniteNumber(s.MasterVolume) then roundDecimal(math.clamp(s.MasterVolume :: number, 0, 1), 2) else defS.MasterVolume
	s.AmbienceVolume = if isFiniteNumber(s.AmbienceVolume) then roundDecimal(math.clamp(s.AmbienceVolume :: number, 0, 1), 2) else defS.AmbienceVolume
	s.SfxVolume = if isFiniteNumber(s.SfxVolume) then roundDecimal(math.clamp(s.SfxVolume :: number, 0, 1), 2) else defS.SfxVolume
	s.Sensitivity = if isFiniteNumber(s.Sensitivity) then roundDecimal(math.clamp(s.Sensitivity :: number, 0.5, 2.0), 2) else defS.Sensitivity
	if s.SprintMode ~= "Hold" and s.SprintMode ~= "Toggle" then
		s.SprintMode = defS.SprintMode
	end
	if s.CrouchMode ~= "Hold" and s.CrouchMode ~= "Toggle" then
		s.CrouchMode = defS.CrouchMode
	end
	s.CustomHudLayout = sanitizeCustomHudLayout(s.CustomHudLayout)

	if (tonumber(raw.SchemaVersion) or 1) < 2 then
		-- docs/17 A1: the permanent energy drink becomes a consumable; old owners get cans instead
		if data.OwnedItems.EnergyDrink then
			data.OwnedItems.EnergyDrink = nil
			data.Consumables.EnergyDrink = (data.Consumables.EnergyDrink or 0) + ConsumablesConfig.LegacyEnergyDrinkCans
		end
		if data.EquippedLoadout.StarterTool == "EnergyDrink" or data.EquippedLoadout.StarterTool == nil then
			data.EquippedLoadout.StarterTool = if data.OwnedItems.Flashlight_Pro then "Flashlight_Pro" else "Flashlight_Standard"
		end
		data.SchemaVersion = 2
	end

	-- Permanent ThaiAmulet becomes consumable ThaiAmulet (+2 charges); legacy ReviveYantra migrates -> ThaiAmulet
	if data.OwnedItems.ThaiAmulet then
		data.OwnedItems.ThaiAmulet = nil
		data.Consumables.ThaiAmulet = (data.Consumables.ThaiAmulet or 0) + 2
	end
	if data.EquippedLoadout.CharmId == "ThaiAmulet" then
		data.EquippedLoadout.CharmId = nil
	end
	if raw.Consumables.ReviveYantra ~= nil then
		local legacyYantra = math.max(0, math.floor(tonumber(raw.Consumables.ReviveYantra) or 0))
		raw.Consumables.ReviveYantra = nil
		if legacyYantra > 0 then
			data.Consumables.ThaiAmulet = (data.Consumables.ThaiAmulet or 0) + legacyYantra
		end
	end
	local function migrateYantraSlots(list: { Types.PocketSlot })
		local seenAmulet = false
		for i = #list, 1, -1 do
			local slot = list[i]
			if type(slot) == "table" and (slot.Id == "ReviveYantra" or slot.Id == "ThaiAmulet") then
				slot.Id = "ThaiAmulet"
				if seenAmulet then
					table.remove(list, i)
				else
					seenAmulet = true
				end
			end
		end
	end
	migrateYantraSlots(data.PocketLoadout)
	migrateYantraSlots(data.InPocket)

	-- docs/17: a pocket still marked in-shift at load means the server went down mid-shift (a normal leave clears
	-- it first), which isn't the player's fault: put the items back in stock
	if #data.InPocket > 0 then
		for _, slot in ipairs(data.InPocket) do
			local count = math.max(0, math.floor(tonumber(slot.Count) or 0))
			if ConsumablesConfig.Get(slot.Id) and count > 0 then
				data.Consumables[slot.Id] = (data.Consumables[slot.Id] or 0) + count
			end
		end
		data.InPocket = {}
	end

	-- Every step above has run, so the profile is current (the v2 and v3 blocks key off the stored version)
	if (tonumber(raw.SchemaVersion) or 1) < SCHEMA_VERSION then
		raw.SchemaVersion = SCHEMA_VERSION
	end
end

local ProfileStoreService = {
	Name = "ProfileStoreService",
}

local profileStoreHandle: any = nil
local profileStoreLib: any = nil -- the ProfileStore module itself (its DataStoreState tells whether saves reach Roblox)
local activeSessions: { [Player]: { Data: PlayerProfile, EndSession: ((any) -> ())? } } = {}
local usingMock = false

local function loadProfileStoreLibrary(): any?
	local serverPackages = ServerScriptService:FindFirstChild("ServerPackages")
	if not serverPackages then
		return nil
	end
	local pkg = serverPackages:FindFirstChild("ProfileStore")
	if not pkg or not pkg:IsA("ModuleScript") then
		return nil
	end
	local ok, mod = pcall(require, pkg)
	if ok then
		return mod
	end
	warn(`[ProfileStoreService] Failed to require ProfileStore: {mod}`)
	return nil
end

function ProfileStoreService:Init(_registry: ServiceRegistry)
	local ProfileStore = loadProfileStoreLibrary()
	if ProfileStore ~= nil then
		profileStoreLib = ProfileStore
		profileStoreHandle = ProfileStore.New(STORE_NAME, DEFAULT_PROFILE)
		usingMock = false
		print("[ProfileStoreService] Connected to Wally ProfileStore.")
	else
		usingMock = true
		warn("[ProfileStoreService] ServerPackages/ProfileStore not found — using in-memory Studio mock fallback.")
	end
end

function ProfileStoreService:Start()
	Players.PlayerRemoving:Connect(function(player: Player)
		self:ReleaseProfile(player)
	end)

	Remotes.GetEvent("Shared", "SaveSettings").OnServerEvent:Connect(function(player: Player, patch: unknown)
		if type(patch) == "table" then
			self:SaveSettings(player, patch :: { [string]: any })
		end
	end)
end

function ProfileStoreService:LoadProfile(player: Player): PlayerProfile?
	if activeSessions[player] ~= nil then
		return activeSessions[player].Data
	end

	if usingMock or profileStoreHandle == nil then
		if not RunService:IsStudio() then
			warn(`[ProfileStoreService] Mock profile active outside Studio for {player.Name}`)
		end
		local mockSession = {
			Data = deepCopy(DEFAULT_PROFILE),
		}
		migrateProfile(mockSession.Data)
		activeSessions[player] = mockSession
		if mockSession.Data.OwnedItems and mockSession.Data.OwnedItems.ExtraEquipSlot == true then
			player:SetAttribute("HasExtraSlot", true)
		end
		self:SyncToClient(player)
		return mockSession.Data
	end

	local profileKey = `MoonMart_Player_{player.UserId}`
	local profile = profileStoreHandle:StartSessionAsync(profileKey, {
		Cancel = function()
			return player.Parent ~= Players
		end,
	})

	if profile == nil then
		if player.Parent == Players then
			player:Kick("Unable to load your Moon Mart save data. Please rejoin.")
		end
		return nil
	end

	profile:AddUserId(player.UserId)
	profile:Reconcile()
	migrateProfile(profile.Data :: PlayerProfile)

	profile.OnSessionEnd:Connect(function()
		activeSessions[player] = nil
		if player.Parent == Players then
			player:Kick("Your save session ended on another server. Please rejoin.")
		end
	end)

	if player.Parent ~= Players then
		profile:EndSession()
		return nil
	end

	activeSessions[player] = profile
	if profile.Data and profile.Data.OwnedItems and profile.Data.OwnedItems.ExtraEquipSlot == true then
		player:SetAttribute("HasExtraSlot", true)
	end
	self:SyncToClient(player)
	return profile.Data :: PlayerProfile
end

function ProfileStoreService:GetProfile(player: Player): PlayerProfile?
	local session = activeSessions[player]
	return if session then session.Data else nil
end

-- Callbacks that must touch the profile before its last save (e.g. PocketService settling the pocket on leave)
local beforeRelease: { (Player) -> () } = {}

function ProfileStoreService:OnBeforeRelease(callback: (Player) -> ())
	table.insert(beforeRelease, callback)
end

function ProfileStoreService:ReleaseProfile(player: Player)
	if activeSessions[player] then
		for _, cb in ipairs(beforeRelease) do
			local ok, err = pcall(cb, player)
			if not ok then
				warn(`[ProfileStoreService] before-release hook failed: {err}`)
			end
		end
		self:PublishLeaderboard(player) -- docs/24 L: Endless nights rolled over since the last shift end
	end
	local session = activeSessions[player]
	activeSessions[player] = nil
	if session and session.EndSession then
		session:EndSession()
	end
end

function ProfileStoreService:SyncToClient(player: Player)
	local data = self:GetProfile(player)
	if not data then
		return
	end
	local remote = Remotes.GetEvent("Shared", "ProfileSync")
	remote:FireClient(player, data)
end

function ProfileStoreService:AddMoonCoins(player: Player, amount: number): number
	local data = self:GetProfile(player)
	if not data then
		return 0
	end
	data.MoonCoins = math.max(0, data.MoonCoins + math.floor(amount))
	-- docs/24 L: lifetime coins earned (spending goes straight to MoonCoins elsewhere, so it never lowers this)
	if amount > 0 then
		data.Stats.CoinsEarned = (data.Stats.CoinsEarned or 0) + math.floor(amount)
	end
	self:SyncToClient(player)
	return data.MoonCoins
end

-- docs/24 L: one more night lived through (a cleared shift, an Endless night rolled over, the first tutorial clear)
function ProfileStoreService:AddNightSurvived(player: Player)
	local data = self:GetProfile(player)
	if data then
		data.Stats.NightsSurvived = (data.Stats.NightsSurvived or 0) + 1
	end
end

-- docs/24 L: copy this player's two scores into the ranked stores. Never lowers a stored score. Skipped on the
-- in-memory mock (its fresh profile would only hold zeros); failures (Studio without API access) just warn once.
local leaderboardWarned = false
function ProfileStoreService:PublishLeaderboard(player: Player)
	if usingMock then
		return
	end
	-- Studio without API access: ProfileStore keeps profiles in memory, so the scores aren't real either
	local state = profileStoreLib and profileStoreLib.DataStoreState
	if state == "NoAccess" or state == "NoInternet" then
		return
	end
	local data = self:GetProfile(player)
	if not data then
		return
	end
	local scores = {
		NightsSurvived = math.max(0, math.floor(data.Stats.NightsSurvived or 0)),
		CoinsEarned = math.max(0, math.floor(data.Stats.CoinsEarned or 0)),
	}
	local key = tostring(player.UserId)
	task.spawn(function()
		for statKey, storeName in pairs(LEADERBOARD_STORES) do
			local value = scores[statKey]
			local ok, err = pcall(function()
				DataStoreService:GetOrderedDataStore(storeName):UpdateAsync(key, function(old: number?)
					if type(old) == "number" and old >= value then
						return nil -- keep the higher stored score
					end
					return value
				end)
			end)
			if not ok and not leaderboardWarned then
				leaderboardWarned = true
				warn(`[ProfileStoreService] Leaderboard write failed ({storeName}): {err}`)
			end
		end
	end)
end

function ProfileStoreService:MarkTutorialCompleted(player: Player)
	local data = self:GetProfile(player)
	if not data then
		return
	end
	-- Tutorial completion is tracked separately from NormalDay and shift clear stats, so Normal always begins at Day 1.
	data.NormalDay = math.max(data.NormalDay or 1, 1)
	data.HasCompletedTutorial = true
	-- docs/17 A8: the first tutorial clear gifts a starter pocket (as much as fits the base slots goes in the pocket;
	-- the rest waits in stock)
	if not data.GiftedStarterPocket then
		data.GiftedStarterPocket = true
		local slots: { Types.PocketSlot } = {}
		for _, itemDef in ipairs(ConsumablesConfig.List()) do
			local n = ConsumablesConfig.TutorialGift[itemDef.Id]
			if n and n > 0 then
				data.Consumables[itemDef.Id] = (data.Consumables[itemDef.Id] or 0) + n
				if #slots < ConsumablesConfig.Pocket.BaseSlots then
					table.insert(slots, { Id = itemDef.Id, Count = n })
				end
			end
		end
		if #data.PocketLoadout == 0 then
			data.PocketLoadout = slots
		end
	end
	self:SyncToClient(player)
end

-- docs/23: a cleared Normal shift moves each participant past the team's day (never backwards)
function ProfileStoreService:AdvanceNormalDay(player: Player, clearedDay: number)
	local data = self:GetProfile(player)
	if not data then
		return
	end
	local floored = math.floor(clearedDay)
	data.NormalDay = math.max(data.NormalDay or 1, floored + 1)
	if floored >= 5 then
		data.EndlessUnlocked = true
	end
	self:SyncToClient(player)
end

-- docs/23 A4: the Day-5 manager talk unlocks Endless (old players with 5+ clears are unlocked on load)
function ProfileStoreService:UnlockEndless(player: Player)
	local data = self:GetProfile(player)
	if not data or data.EndlessUnlocked then
		return
	end
	data.EndlessUnlocked = true
	self:SyncToClient(player)
end

function ProfileStoreService:IsEndlessUnlocked(player: Player): boolean
	local data = self:GetProfile(player)
	return data ~= nil and data.EndlessUnlocked == true
end

-- docs/23 B5: the ครับ/ค่ะ line the player picked in Day 0
function ProfileStoreService:SetSpeechParticle(player: Player, particle: unknown)
	local data = self:GetProfile(player)
	if not data or (particle ~= "krub" and particle ~= "ka") then
		return
	end
	data.SpeechParticle = particle :: any
	self:SyncToClient(player)
end

-- docs/23 A6: starting the new tutorial clears the "NEW" badge on the Tutorial button
function ProfileStoreService:MarkTutorialV2Seen(player: Player)
	local data = self:GetProfile(player)
	if not data or data.SeenTutorialV2 then
		return
	end
	data.SeenTutorialV2 = true
	self:SyncToClient(player)
end

-- docs/17 D3: the pocket chosen on the Shift page. Counts are what the player wants to bring; the night start takes
-- what the stock allows. maxSlots comes from the caller (2, or 3 with the game pass).
function ProfileStoreService:SetPocketLoadout(player: Player, raw: unknown, maxSlots: number): (boolean, string)
	local data = self:GetProfile(player)
	if not data then
		return false, "ProfileNotLoaded"
	end
	if type(raw) ~= "table" then
		return false, "InvalidLoadout"
	end
	local slots: { Types.PocketSlot } = {}
	local seen: { [string]: boolean } = {}
	for _, entry in ipairs(raw :: { any }) do
		if #slots >= maxSlots then
			break
		end
		if type(entry) == "table" then
			local itemDef = ConsumablesConfig.Get(entry.Id)
			local count = math.floor(tonumber(entry.Count) or 0)
			if itemDef and not seen[itemDef.Id] and count > 0 then
				seen[itemDef.Id] = true
				table.insert(slots, { Id = itemDef.Id, Count = math.min(count, itemDef.MaxPerSlot) })
			end
		end
	end
	data.PocketLoadout = slots
	self:SyncToClient(player)
	return true, "PocketSet"
end

function ProfileStoreService:UnlockCodexRule(player: Player, ruleId: string)
	local data = self:GetProfile(player)
	if not data then
		return
	end
	data.Codex.RulesDiscovered[ruleId] = true
	self:SyncToClient(player)
end

function ProfileStoreService:RecordNpcEncounter(player: Player, npcId: string)
	local data = self:GetProfile(player)
	if not data then
		return
	end
	data.Codex.NpcsEncountered[npcId] = (data.Codex.NpcsEncountered[npcId] or 0) + 1
	self:SyncToClient(player)
end

function ProfileStoreService:UnlockEnding(player: Player, endingId: EndingId)
	local data = self:GetProfile(player)
	if not data then
		return
	end
	data.EndingsUnlocked[endingId] = true
	self:SyncToClient(player)
end

function ProfileStoreService:SetLocale(player: Player, locale: LocaleCode)
	local data = self:GetProfile(player)
	if not data then
		return
	end
	if locale == "th" or locale == "en" then
		data.Settings.Locale = locale
		self:SyncToClient(player)
	end
end

function ProfileStoreService:SaveSettings(player: Player, patch: { [string]: any })
	local data = self:GetProfile(player)
	if not data or type(patch) ~= "table" then
		return
	end
	migrateProfile(data)
	local s = data.Settings :: { [string]: any }
	local changed = false

	if patch.Locale == "th" or patch.Locale == "en" then
		if s.Locale ~= patch.Locale then
			s.Locale = patch.Locale
			changed = true
		end
	end

	if patch.ShaderQuality == "Off" or patch.ShaderQuality == "Medium" or patch.ShaderQuality == "High" then
		if s.ShaderQuality ~= patch.ShaderQuality then
			s.ShaderQuality = patch.ShaderQuality
			changed = true
		end
	end

	for _, boolKey in ipairs({
		"LowDetail",
		"BrightMode",
		"ShadowsEnabled",
		"CameraBob",
		"ReduceFlashing",
		"Muted",
		"InvertY",
		"CrosshairEnabled",
	}) do
		local rawVal = patch[boolKey]
		if type(rawVal) == "boolean" and s[boolKey] ~= rawVal then
			s[boolKey] = rawVal
			changed = true
		end
	end

	local function applyNumber(key: string, minVal: number, maxVal: number, decimals: number)
		local rawVal = patch[key]
		if isFiniteNumber(rawVal) then
			local clamped = roundDecimal(math.clamp(rawVal :: number, minVal, maxVal), decimals)
			if math.abs((s[key] :: number) - clamped) > 1e-4 then
				s[key] = clamped
				changed = true
			end
		end
	end

	applyNumber("Fov", 65, 95, 0)
	applyNumber("MasterVolume", 0, 1, 2)
	applyNumber("AmbienceVolume", 0, 1, 2)
	applyNumber("SfxVolume", 0, 1, 2)
	applyNumber("Sensitivity", 0.5, 2.0, 2)

	if patch.SprintMode == "Hold" or patch.SprintMode == "Toggle" then
		if s.SprintMode ~= patch.SprintMode then
			s.SprintMode = patch.SprintMode
			changed = true
		end
	end

	if patch.CrouchMode == "Hold" or patch.CrouchMode == "Toggle" then
		if s.CrouchMode ~= patch.CrouchMode then
			s.CrouchMode = patch.CrouchMode
			changed = true
		end
	end

	if type(patch.CustomHudLayout) == "table" then
		local rawLayout = patch.CustomHudLayout :: { [string]: any }
		local currentLayout = s.CustomHudLayout :: Types.CustomHudLayoutMap
		local mergedRaw = {
			Touch = if type(rawLayout.Touch) == "table" then rawLayout.Touch else currentLayout.Touch,
			Desktop = if type(rawLayout.Desktop) == "table" then rawLayout.Desktop else currentLayout.Desktop,
		}
		local cleanLayout = sanitizeCustomHudLayout(mergedRaw)
		if not hudLayoutsEqual(currentLayout, cleanLayout) then
			s.CustomHudLayout = cleanLayout
			changed = true
		end
	end

	if changed then
		self:SyncToClient(player)
	end
end

function ProfileStoreService:EquipShopItem(player: Player, itemId: string): (boolean, string)
	local data = self:GetProfile(player)
	local def = ShopAndCodexConfig.ShopItems[itemId]
	if not data or not def then
		return false, "InvalidItem"
	end
	if not data.OwnedItems[itemId] then
		return false, "NotOwned"
	end
	if def.Category == "StarterTool" then
		data.EquippedLoadout.StarterTool = itemId
	elseif def.Category == "Charm" then
		if data.EquippedLoadout.CharmId == itemId then
			data.EquippedLoadout.CharmId = nil
		else
			data.EquippedLoadout.CharmId = itemId
		end
	elseif def.Category == "CosmeticTitle" then
		data.EquippedLoadout.CosmeticTitle = itemId
	end
	self:SyncToClient(player)
	return true, "Equipped"
end

-- docs/17 A4: one consumable for Moon Coins, added to the player's stock
function ProfileStoreService:BuyConsumable(player: Player, itemId: string): (boolean, string)
	local data = self:GetProfile(player)
	local def = ConsumablesConfig.Get(itemId)
	if not data or not def then
		return false, "InvalidItem"
	end
	if data.MoonCoins < def.PriceMoonCoins then
		return false, "InsufficientCoins"
	end
	data.MoonCoins -= def.PriceMoonCoins
	data.Consumables[itemId] = (data.Consumables[itemId] or 0) + 1
	self:SyncToClient(player)
	return true, "Purchased"
end

function ProfileStoreService:GetConsumableCount(player: Player, itemId: string): number
	local data = self:GetProfile(player)
	if not data then
		return 0
	end
	return data.Consumables[itemId] or 0
end

function ProfileStoreService:HasProcessedReceipt(player: Player, receiptId: string): boolean
	if type(receiptId) ~= "string" or receiptId == "" then
		return false
	end
	local data = self:GetProfile(player)
	if not data or type(data.ProcessedReceipts) ~= "table" then
		return false
	end
	return table.find(data.ProcessedReceipts, receiptId) ~= nil
end

function ProfileStoreService:RecordProcessedReceipt(player: Player, receiptId: string)
	if type(receiptId) ~= "string" or receiptId == "" then
		return
	end
	local data = self:GetProfile(player)
	if not data then
		return
	end
	if type(data.ProcessedReceipts) ~= "table" then
		data.ProcessedReceipts = {}
	end
	if table.find(data.ProcessedReceipts, receiptId) ~= nil then
		return
	end
	table.insert(data.ProcessedReceipts, receiptId)
	while #data.ProcessedReceipts > MAX_PROCESSED_RECEIPTS do
		table.remove(data.ProcessedReceipts, 1)
	end
end

function ProfileStoreService:GrantPermanentItem(player: Player, itemId: string): boolean
	local data = self:GetProfile(player)
	local def = ShopAndCodexConfig.ShopItems[itemId]
	if not data or (not def and itemId ~= "ExtraEquipSlot") then
		return false
	end
	data.OwnedItems[itemId] = true
	self:SyncToClient(player)
	return true
end

function ProfileStoreService:GrantConsumableCount(player: Player, itemId: string, count: number): boolean
	local data = self:GetProfile(player)
	local def = ConsumablesConfig.Get(itemId)
	if not data or not def or type(count) ~= "number" or count ~= count then
		return false
	end
	local add = math.floor(count)
	if add <= 0 then
		return false
	end
	data.Consumables[itemId] = (data.Consumables[itemId] or 0) + add
	self:SyncToClient(player)
	return true
end

function ProfileStoreService:GrantStarterPack(player: Player): boolean
	local data = self:GetProfile(player)
	if not data then
		return false
	end
	if data.OwnedItems.StarterPack then
		return true
	end
	data.OwnedItems.StarterPack = true

	local coinsGain = 500
	if data.OwnedItems.Flashlight_Pro then
		coinsGain += 180
	else
		data.OwnedItems.Flashlight_Pro = true
	end

	data.Consumables.EnergyDrink = (data.Consumables.EnergyDrink or 0) + 3
	data.Consumables.Incense = (data.Consumables.Incense or 0) + 3
	data.Consumables.GhostRiceBowl = (data.Consumables.GhostRiceBowl or 0) + 2

	self:AddMoonCoins(player, coinsGain)
	self:SyncToClient(player)
	return true
end

--[[
	Reconciles desired FreeTime pocket slots against `currentInPocket` and `profile.Consumables`.
	Removing/reducing an item refunds stock back to `profile.Consumables`; adding/increasing validates
	available stock and deducts the difference without double-deducting items already moved into `InPocket`.
]]
function ProfileStoreService:ApplyFreeTimePocketSelection(
	player: Player,
	currentInPocket: { Types.PocketSlot }?,
	desiredSlots: unknown,
	maxSlots: number?
): (boolean, string, { Types.PocketSlot })
	local data = self:GetProfile(player)
	local currentList: { Types.PocketSlot } = {}
	local currentCounts: { [string]: number } = {}
	if type(currentInPocket) == "table" then
		for _, slot in ipairs(currentInPocket) do
			if type(slot) == "table" and type(slot.Id) == "string" and ConsumablesConfig.Get(slot.Id) then
				local cnt = math.max(0, math.floor(tonumber(slot.Count) or 0))
				currentCounts[slot.Id] = (currentCounts[slot.Id] or 0) + cnt
				if cnt > 0 then
					table.insert(currentList, { Id = slot.Id, Count = cnt })
				end
			end
		end
	end

	if not data then
		return false, "ProfileNotLoaded", currentList
	end
	if type(desiredSlots) ~= "table" then
		return false, "InvalidLoadout", currentList
	end

	local raw = desiredSlots :: { [any]: any }
	local limit = math.max(0, math.floor(tonumber(maxSlots) or ConsumablesConfig.Pocket.BaseSlots))
	local scanMax = math.max(limit, #raw)
	for k in pairs(raw) do
		if type(k) == "number" and k > scanMax and k == math.floor(k) and k >= 1 and k <= 64 then
			scanMax = k
		end
	end

	local cleanDesired: { Types.PocketSlot } = {}
	local desiredCounts: { [string]: number } = {}
	for idx = 1, scanMax do
		local entry = raw[idx]
		if type(entry) == "table" and entry.Id ~= nil and entry.Id ~= "" then
			local itemDef = ConsumablesConfig.Get(entry.Id)
			if not itemDef then
				return false, "InvalidItem", currentList
			end
			local rawCount = math.floor(tonumber(entry.Count) or 0)
			if rawCount > 0 then
				if desiredCounts[itemDef.Id] ~= nil then
					return false, "DuplicateItem", currentList
				end
				if #cleanDesired >= limit then
					return false, "SlotLimitReached", currentList
				end
				local clampedCount = math.min(rawCount, itemDef.MaxPerSlot)
				local stock = math.max(0, math.floor(tonumber(data.Consumables[itemDef.Id]) or 0))
				local available = stock + (currentCounts[itemDef.Id] or 0)
				if clampedCount > available then
					return false, "InsufficientConsumables", currentList
				end
				desiredCounts[itemDef.Id] = clampedCount
				table.insert(cleanDesired, { Id = itemDef.Id, Count = clampedCount })
			end
		end
	end

	local touchedIds: { [string]: boolean } = {}
	for id in pairs(currentCounts) do
		touchedIds[id] = true
	end
	for id in pairs(desiredCounts) do
		touchedIds[id] = true
	end

	for id in pairs(touchedIds) do
		local diff = (desiredCounts[id] or 0) - (currentCounts[id] or 0)
		if diff ~= 0 then
			local stock = math.max(0, math.floor(tonumber(data.Consumables[id]) or 0))
			local nextStock = stock - diff
			data.Consumables[id] = if nextStock > 0 then nextStock else nil
		end
	end

	local loadoutCopy: { Types.PocketSlot } = {}
	for _, slot in ipairs(cleanDesired) do
		table.insert(loadoutCopy, { Id = slot.Id, Count = slot.Count })
	end
	data.PocketLoadout = loadoutCopy
	self:SyncToClient(player)
	return true, "PocketUpdated", cleanDesired
end

function ProfileStoreService:BuyShopItem(player: Player, itemId: string): (boolean, string)
	if ConsumablesConfig.Get(itemId) then
		return self:BuyConsumable(player, itemId)
	end
	local data = self:GetProfile(player)
	local def = ShopAndCodexConfig.ShopItems[itemId]
	if not data or not def then
		return false, "InvalidItem"
	end
	if data.OwnedItems[itemId] then
		return self:EquipShopItem(player, itemId)
	end
	if def.UnlockOnly then
		return false, "UnlockOnly" -- docs/17 C5: earned in the Index, never bought
	end
	if data.MoonCoins < def.PriceMoonCoins then
		return false, "InsufficientCoins"
	end
	data.MoonCoins -= def.PriceMoonCoins
	data.OwnedItems[itemId] = true
	self:EquipShopItem(player, itemId)
	return true, "Purchased"
end

return ProfileStoreService
