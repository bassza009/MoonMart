--!strict
--[[
	Moon Mart — Central Remote Registry
	Creates (server) and retrieves (client) RemoteEvents/RemoteFunctions under ReplicatedStorage.MoonMartRemotes.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local ROOT_FOLDER_NAME = "MoonMartRemotes"

local REMOTE_SPECS: { [string]: { [string]: "RemoteEvent" | "RemoteFunction" } } = {
	Shared = {
		ProfileSync = "RemoteEvent",
		SetLocale = "RemoteEvent",
		SaveSettings = "RemoteEvent",
	},
	Lobby = {
		RoomAction = "RemoteFunction",
		RoomStateUpdated = "RemoteEvent",
		ShopAction = "RemoteFunction",
		ReplayTutorial = "RemoteEvent",
	},
	Shift = {
		ShiftStateChanged = "RemoteEvent",
		ShiftContinueVote = "RemoteEvent",
		StrikeUpdated = "RemoteEvent",
		RuleAlert = "RemoteEvent",
		LookAtReport = "RemoteEvent",
		InteractDuty = "RemoteFunction",
		CctvControl = "RemoteEvent",
		QuickPing = "RemoteEvent",
		CutsceneCommand = "RemoteEvent",
		InventoryAction = "RemoteFunction",
		PocketAction = "RemoteFunction", -- docs/17: keys 3/4/5 use a pocket item
		IndexSeen = "RemoteEvent", -- docs/17 C3: the client saw an Index subject (validated by IndexService)
		IndexUpdate = "RemoteEvent", -- docs/17 C6: a new seen/survived entry (red dot on the Index tab)
		NpcTellSync = "RemoteEvent",
		DirectorEventSync = "RemoteEvent",
		HudSync = "RemoteEvent",
		NpcPromptAction = "RemoteEvent",
		GlassesToggle = "RemoteEvent",
		CameraFacingReport = "RemoteEvent",
		AudioCue = "RemoteEvent",
		EquipmentSync = "RemoteEvent",
		ActionAnim = "RemoteEvent",
		MenuAction = "RemoteFunction",
		EquipmentStandSync = "RemoteEvent",
		ShiftSummary = "RemoteEvent",
		RandomEventFx = "RemoteEvent",
		ShiftClientReady = "RemoteEvent",
		DocUnlockSync = "RemoteEvent",
		HideExit = "RemoteEvent",
		HideSpotAnim = "RemoteEvent", -- server -> all: a hide spot's enter/exit/yank animation (docs/12 B)
		WindowWatcherApproach = "RemoteEvent", -- client -> server: this player came within reach of the window Haunter (docs/16 B)
		CashierPosSync = "RemoteEvent", -- server -> all: dual POS screens + cash drawer pulse state
		RuleViolationFx = "RemoteEvent", -- server -> client: NPC stare / rule voice / zone or store light flicker
		CounterCheckoutAction = "RemoteEvent", -- bidirectional: barcode scan session & cash change UI
		ManualState = "RemoteEvent", -- client -> server: { Open: boolean } while player reads the duty manual
		StoryAction = "RemoteEvent", -- client -> server: story cutscene progress and choices (docs/23 Day 0)
		FreeTimeShopAction = "RemoteFunction", -- GetState, BuyMoonCoins, EquipStarterTool, SetPocketSlots, BuyRobux
		FreeTimeShopSync = "RemoteEvent", -- push live Coins, OwnedItems, Consumables, EquippedLoadout, PocketSlots, ExtraSlotOwned
		RadioAction = "RemoteFunction", -- Play / Stop / SetVolume custom Audio ID on the counter Store Radio
	},
}

local Remotes = {}
local initialized = false
local rootFolder: Folder? = nil

local function ensureRootFolder(): Folder
	if rootFolder ~= nil then
		return rootFolder
	end

	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild(ROOT_FOLDER_NAME)
		local folder: Folder
		if existing and existing:IsA("Folder") then
			folder = existing
		else
			folder = Instance.new("Folder")
			folder.Name = ROOT_FOLDER_NAME
			folder.Parent = ReplicatedStorage
		end

		for groupName, items in pairs(REMOTE_SPECS) do
			local groupFolder = folder:FindFirstChild(groupName) :: Folder?
			if not groupFolder then
				groupFolder = Instance.new("Folder")
				assert(groupFolder, "Failed to allocate group folder")
				groupFolder.Name = groupName
				groupFolder.Parent = folder
			end

			for remoteName, className in pairs(items) do
				if not groupFolder:FindFirstChild(remoteName) then
					local remote = Instance.new(className)
					remote.Name = remoteName
					remote.Parent = groupFolder
				end
			end
		end

		rootFolder = folder
		initialized = true
		return folder
	else
		local folder = ReplicatedStorage:WaitForChild(ROOT_FOLDER_NAME, 15) :: Folder
		assert(folder, "[Remotes] Timed out waiting for MoonMartRemotes on Client")
		rootFolder = folder
		initialized = true
		return folder
	end
end

function Remotes.Init(): Folder
	return ensureRootFolder()
end

function Remotes.GetEvent(groupName: string, remoteName: string): RemoteEvent
	if not initialized then
		ensureRootFolder()
	end
	local folder = ensureRootFolder()
	local groupFolder = folder:WaitForChild(groupName, 10) :: Folder
	local remote = groupFolder:WaitForChild(remoteName, 10)
	assert(remote and remote:IsA("RemoteEvent"), `[Remotes] Missing RemoteEvent {groupName}.{remoteName}`)
	return remote
end

function Remotes.GetFunction(groupName: string, remoteName: string): RemoteFunction
	if not initialized then
		ensureRootFolder()
	end
	local folder = ensureRootFolder()
	local groupFolder = folder:WaitForChild(groupName, 10) :: Folder
	local remote = groupFolder:WaitForChild(remoteName, 10)
	assert(remote and remote:IsA("RemoteFunction"), `[Remotes] Missing RemoteFunction {groupName}.{remoteName}`)
	return remote
end

return Remotes
