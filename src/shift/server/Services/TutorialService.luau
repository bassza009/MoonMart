--!strict
--[[
	Moon Mart — Forced / On-Demand Tutorial & Handover Service
	Runs in mode == "tutorial": first the Day 0 opening (docs/23 B), then the tutorial overview, then persists
	HasCompletedTutorial = true and returns cleanly to the in-game Title Menu.

	Day 0 (docs/23 B): this service spawns ฝน at the counter and the manager behind the staff-hall door, puts the
	player at the dusk start on the main road and sends CutsceneCommand { Type = "Day0Start" }. The client
	(Day0Cutscene) runs every shot, moves the two actors locally and answers on StoryAction:
	  Day0Speech { Particle }  -- the ครับ/ค่ะ pick, saved as SpeechParticle
	  Day0Cue { Cue = "ManagerWalk" } -- opens the staff-hall door for the manager
	  Day0Black   -- the screen is black: the player goes to the staff room, the actors go away (then "Day0Placed")
	  Day0Done    -- the client is back in the game view
	  Day0Alive   -- every few seconds while the scene runs; silence for DAY0_SILENCE_TIMEOUT = give up (Day0Abort)

	Day 1 (docs/23 C, steps 1-11): the tutorial with พี่แอน (Special_TrainerAnne). This service runs the steps and moves
	the actors (CastWalk); the client (Day1Tutorial) shows what it is told on CutsceneCommand { Type = "Tut", Op = ... }:
	  Begin / Say { Lines, Choices?, Letterbox?, AutoAdvance? } / Note { NoteOp, Id, Key, Args } /
	  Highlight { Key, Target?, Path? } / WatchRules / Card { Text } / Reveal / Black / End /
	  EndingC { AnneName, AnneAt, PlayerAt, HaunterAt }
	and answers each request that carries a Seq on StoryAction { Op = "TutReply", Token, Seq, Choice? }.
	After step 11 comes ending C (docs/23 E, package 6), played on the client (TutorialEndingC); it answers on black and
	the tutorial completes. The manager talk after it is package 7.
	Test switches, set on the Play server only: workspace DebugTutorialSkipDay0 (Day 1 at once), DebugTutorialEnding
	(straight to ending C).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local ProductsConfig = require(Shared.Config.ProductsConfig)
local CastWalk = require(script.Parent.CastWalk)
local NpcCastModels = require(script.Parent.NpcCastModels)

type ServiceRegistry = Types.ServiceRegistry

local TutorialService = {
	Name = "TutorialService",
}

-- Day 0 staging (docs/23 B). The client's shot list uses the same spots (Day0Cutscene).
-- On the main road south of the store (MainRoad_NS, west lane), facing north up it; the client walks the player up the
-- road past the store, stops them short of the soi to look at the Now Hiring poster, then walks them in (user's sketch)
local DAY0_ENABLED = false -- Enable when the opening is ready to ship.
local DAY0_PLAYER_START = CFrame.lookAt(Vector3.new(62.5, 3.3, 51), Vector3.new(62.5, 3.3, 40))
local DAY0_FON_PIVOT = CFrame.lookAt(Vector3.new(14.6, 3, 41.3), Vector3.new(14.6, 3, 34.6)) -- lane 1 till
local DAY0_MANAGER_PIVOT = CFrame.lookAt(Vector3.new(-21.5, 3, 30), Vector3.new(-10, 3, 30)) -- behind Door_StaffHall
local DAY0_FON_NAME = "Day0_Fon"
local DAY0_MANAGER_NAME = "Day0_Manager"
local DAY0_STAFF_DOOR = "Door_StaffHall"
-- The client sends Day0Alive every few seconds while the scene runs (a player may sit at a line for minutes).
-- Silent for this long = a stuck or broken client: give up so it still gets the tutorial.
local DAY0_SILENCE_TIMEOUT = 45
local DAY0_MAX_SECONDS = 1800
local DAY0_REVEAL_TIMEOUT = 25

type Day0Run = {
	Player: Player,
	Token: number,
	Black: boolean,
	Done: boolean,
	LastHeard: number,
}

local profileStoreService: any = nil
local shiftStateService: any = nil
local doorService: any = nil
local tutorialCompleted = false
local tutorialToken = 0
local day0Token = 0
local activeDay0: Day0Run? = nil
local day0Actors: { Model } = {}

-- Day 1 staging (docs/23 C). The store faces +x; the counter front runs along z 36-38 from x 3 to 26, and its swing
-- gate is at the west end (x ~2), so the way behind it is round that end.
local ANNE_NAME = "Tut_Anne"
local FAKE_MANAGER_NAME = "Tut_FakeManager"
local ANNE_STAFFROOM = CFrame.lookAt(Vector3.new(-26.2, 3, 7.6), Vector3.new(-30.5, 3, 4.8)) -- by the room's door
local ANNE_COUNTER = CFrame.lookAt(Vector3.new(6.8, 3, 42.0), Vector3.new(11.6, 3, 39.6)) -- beside lane 1's till
local ANNE_TO_COUNTER: { Vector3 } = {
	Vector3.new(-24.6, 3, 4.2),
	Vector3.new(-20.4, 3, 4.2), -- out through Door_EmployeeRoom
	Vector3.new(-20.2, 3, 29.6),
	Vector3.new(-17, 3, 30), -- through Door_StaffHall
	Vector3.new(-12.5, 3, 30.4),
	Vector3.new(1.9, 3, 33.4),
	Vector3.new(2.1, 3, 39.2), -- through the counter's swing gate
	ANNE_COUNTER.Position,
}
local ANNE_HANDOVER = Vector3.new(9.4, 3, 38.9) -- leaning over the counter to the fake manager
local PLAYER_COUNTER = CFrame.lookAt(Vector3.new(11.6, 3, 40.6), Vector3.new(11.6, 3, 34)) -- lane 1, after 03:00
-- docs/23 E, ending C: she stands with her back to the counter facing the player; the Haunter comes up on the
-- customer side behind her (the client stages all of it from these spots)
local ANNE_END = Vector3.new(10.4, 3, 38.9)
local PLAYER_END = CFrame.lookAt(Vector3.new(10.6, 3, 42.9), Vector3.new(10.4, 3, 38.9))
local HAUNTER_END = CFrame.lookAt(Vector3.new(10.4, 0.07, 35.3), Vector3.new(10.4, 0.07, 40)) -- its floor, facing her
local FAKE_MANAGER_START = CFrame.lookAt(Vector3.new(35.5, 3, 30), Vector3.new(27, 3, 30)) -- outside the front door
local FAKE_MANAGER_IN: { Vector3 } = { Vector3.new(27, 3, 30), Vector3.new(19.5, 3, 30.8), Vector3.new(11.2, 3, 34.3) }
local FAKE_MANAGER_OUT: { Vector3 } = { Vector3.new(19.5, 3, 30.8), Vector3.new(27, 3, 30), Vector3.new(36, 3, 30) }
local DOOR_CHIME_POS = Vector3.new(27, 6.5, 30)
local FAKE_CHIME_PITCH = 0.72 -- docs/22: the fakes' low door chime
local FAKE_SKIN_TINT = Color3.new(0.78, 0.84, 0.9) -- docs/22: the fakes' ashen skin (as NpcDirectorService's)
local FAKE_SKIN_PARTS = { Head = true, Torso = true, ["Left Arm"] = true, ["Right Arm"] = true }
local TUT_TRASH_POS = Vector3.new(9, 0, 26) -- aisle 2's south end, in sight of the counter
local TUT_LOW_SHELF = "RetailShelf_2" -- the shelf nearest the counter (its zone is dealt out per shift)
local TUT_LOW_SHELF_PCT = 35
local COUNTER_BACK_MIN_Z = 38.3 -- behind the counter front (Constants.CounterBounds also takes in the gate walkway)
local NUDGE_IDLE_SECONDS = 22
local REPLY_TIMEOUT = 900
local TUT_CUSTOMER_1 = "Normal_OfficeWorker"
local TUT_CUSTOMER_2 = "Normal_CollegeStudent"

type Day1Run = {
	Player: Player,
	Token: number,
	Seq: number,
	Replies: { [number]: { [string]: any } },
}

local storeDutyService: any = nil
local npcDirectorService: any = nil
local inventoryService: any = nil
local day1Token = 0
local activeDay1: Day1Run? = nil
local day1Actors: { Model } = {}
local anneWalker: CastWalk.Walker? = nil
local anneBusy = false -- walking or turning on cue: the idle look-at-the-player loop keeps off her
local cashFlagsSet = false
local frontDoorHeld = false
local pickedDocs: { [Player]: { [string]: boolean } } = {}

local function setCashFlags(on: boolean)
	-- docs/23 C5: change mode for the first customer only, and that customer overpays
	if on then
		cashFlagsSet = true
		workspace:SetAttribute("ForceCashChangeMode", true)
		workspace:SetAttribute("DebugCashOfferKind", "Overpaid")
	elseif cashFlagsSet then
		cashFlagsSet = false
		workspace:SetAttribute("ForceCashChangeMode", nil)
		workspace:SetAttribute("DebugCashOfferKind", nil)
	end
end

local function holdFrontDoor(held: boolean)
	if held == frontDoorHeld then
		return
	end
	frontDoorHeld = held
	if doorService and doorService.SetFrontDoorHeldOpen then
		doorService:SetFrontDoorHeldOpen(held)
	end
end

local function clearDay1Actors()
	for _, m in ipairs(day1Actors) do
		m:Destroy()
	end
	table.clear(day1Actors)
	anneWalker = nil
	anneBusy = false
	setCashFlags(false)
	holdFrontDoor(false)
end

local function clearDay0Actors()
	for _, m in ipairs(day0Actors) do
		m:Destroy()
	end
	table.clear(day0Actors)
end

local function setStaffDoorOpen(open: boolean)
	if not doorService then
		return
	end
	local door = doorService:FindHingedDoor(DAY0_STAFF_DOOR)
	if door then
		doorService:SetHingedDoorOpen(door, open)
	end
end

local function spawnDay0Actor(npcId: string, name: string, pivot: CFrame): Model?
	local old = workspace:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local model = NpcCastModels.Clone(npcId, name, pivot)
	if not model then
		return nil
	end
	-- The client moves the actors itself, so they must reach it wherever the player stands (streaming is on)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model:SetAttribute("Day0Actor", true)
	model.Parent = workspace
	table.insert(day0Actors, model)
	return model
end

local function staffRoomSpawnCFrame(): CFrame
	local spawns: { BasePart } = {}
	for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.PlayerSpawn)) do
		if inst:IsA("BasePart") then
			table.insert(spawns, inst)
		end
	end
	table.sort(spawns, function(a: BasePart, b: BasePart)
		return a.Name < b.Name
	end)
	local pad = spawns[1]
	return if pad then pad.CFrame * CFrame.new(0, 3.2, 0) else CFrame.new(-30.5, 3, 4.8)
end

local function placeCharacter(player: Player, cf: CFrame)
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not char or not root then
		return
	end
	root.Anchored = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	char:PivotTo(cf)
end

local function firstParticipant(): Player?
	if shiftStateService and shiftStateService.GetParticipants then
		for _, p in ipairs(shiftStateService:GetParticipants()) do
			if p.Parent == Players then
				return p
			end
		end
	end
	return Players:GetPlayers()[1]
end

function TutorialService:Init(registry: ServiceRegistry)
	profileStoreService = registry.ProfileStoreService
	shiftStateService = registry.ShiftStateService
	doorService = (registry :: any).DoorService
	storeDutyService = (registry :: any).StoreDutyService
	npcDirectorService = (registry :: any).NpcDirectorService
	inventoryService = (registry :: any).InventoryService
end

-- The tagged pickup (to-do list / rulebook) that a triggered prompt belongs to, if any
local function docKindOfPrompt(prompt: ProximityPrompt): string?
	local inst: Instance? = prompt.Parent
	for _ = 1, 5 do
		if not inst then
			return nil
		end
		if CollectionService:HasTag(inst, Constants.Tags.TodoPickup) then
			return "Todo"
		elseif CollectionService:HasTag(inst, Constants.Tags.RulesPickup) then
			return "Rules"
		end
		inst = inst.Parent
	end
	return nil
end

function TutorialService:Start()
	-- Day 1 step 1: StoreDutyService keeps who picked up which paper to itself; watch the same prompts
	ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt, player: Player)
		local run = activeDay1
		if not run or run.Player ~= player then
			return
		end
		local kind = docKindOfPrompt(prompt)
		if kind then
			local picked = pickedDocs[player] or {}
			picked[kind] = true
			pickedDocs[player] = picked
		end
	end)

	Remotes.GetEvent("Shift", "StoryAction").OnServerEvent:Connect(function(player: Player, payload: any)
		if type(payload) == "table" and payload.Op == "TutReply" then
			local day1 = activeDay1
			local seq = tonumber(payload.Seq)
			if day1 and day1.Player == player and payload.Token == day1.Token and seq then
				day1.Replies[seq] = payload
			end
			return
		end
		local run = activeDay0
		if type(payload) ~= "table" or not run or run.Player ~= player or payload.Token ~= run.Token then
			return
		end
		run.LastHeard = os.clock()
		local op = payload.Op
		if op == "Day0Speech" then
			if profileStoreService and (payload.Particle == "krub" or payload.Particle == "ka") then
				profileStoreService:SetSpeechParticle(player, payload.Particle)
			end
		elseif op == "Day0Cue" then
			if payload.Cue == "ManagerWalk" then
				setStaffDoorOpen(true)
			elseif payload.Cue == "ManagerArrived" then
				setStaffDoorOpen(false)
			end
		elseif op == "Day0Black" then
			run.Black = true
		elseif op == "Day0Done" then
			run.Done = true
		end
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		if activeDay0 and activeDay0.Player == player then
			activeDay0 = nil
		end
		if activeDay1 and activeDay1.Player == player then
			activeDay1 = nil
		end
		pickedDocs[player] = nil
	end)
end

function TutorialService:ResetForNewShift()
	clearDay0Actors()
	clearDay1Actors()
	activeDay0 = nil
	activeDay1 = nil
	table.clear(pickedDocs)
	tutorialToken += 1
	tutorialCompleted = false
end

-- Waits until the run's flag is set, the tutorial was reset, the client went quiet or the timeout passed. True when
-- the flag is set.
local function waitForDay0(run: Day0Run, flag: "Black" | "Done", timeout: number, myToken: number): boolean
	local deadline = os.clock() + timeout
	while os.clock() < deadline and os.clock() - run.LastHeard < DAY0_SILENCE_TIMEOUT do
		if tutorialToken ~= myToken or activeDay0 ~= run or run.Player.Parent ~= Players then
			return false
		end
		if (flag == "Black" and run.Black) or (flag == "Done" and run.Done) then
			return true
		end
		task.wait(0.1)
	end
	return (flag == "Black" and run.Black) or (flag == "Done" and run.Done)
end

-- docs/23 B: the Day 0 opening for one player. Yields until the player is back in the game view (or timeouts).
function TutorialService:RunDay0(player: Player, myToken: number)
	-- startShiftSession loads and places the character right after this flow starts: wait for it, then a moment
	-- more so positionPlayersAtSpawns doesn't undo the Day 0 start.
	local deadline = os.clock() + 15
	local root: BasePart? = nil
	while os.clock() < deadline and tutorialToken == myToken and player.Parent == Players do
		local char = player.Character
		root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if root then
			break
		end
		task.wait(0.1)
	end
	if not root or tutorialToken ~= myToken then
		return
	end
	task.wait(0.6)
	if tutorialToken ~= myToken or player.Parent ~= Players then
		return
	end

	clearDay0Actors()
	setStaffDoorOpen(false)
	local fon = spawnDay0Actor("Special_EveningClerk", DAY0_FON_NAME, DAY0_FON_PIVOT)
	local manager = spawnDay0Actor("Special_Manager", DAY0_MANAGER_NAME, DAY0_MANAGER_PIVOT)
	placeCharacter(player, DAY0_PLAYER_START)

	day0Token += 1
	local run: Day0Run = { Player = player, Token = day0Token, Black = false, Done = false, LastHeard = os.clock() }
	activeDay0 = run
	local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
	local cutsceneRemote = Remotes.GetEvent("Shift", "CutsceneCommand")
	cutsceneRemote:FireClient(player, {
		Type = "Day0Start",
		Token = run.Token,
		-- B2: no skipping the first time; anyone who finished a tutorial before may hold to skip
		Skippable = profile ~= nil and profile.HasCompletedTutorial == true,
		FonName = if fon then fon.Name else nil,
		ManagerName = if manager then manager.Name else nil,
		StartCFrame = DAY0_PLAYER_START,
	})

	local reachedBlack = waitForDay0(run, "Black", DAY0_MAX_SECONDS, myToken)
	if tutorialToken ~= myToken or player.Parent ~= Players then
		return
	end
	if not reachedBlack then
		-- The client went quiet mid-scene: tell it to give the game back, then go on to the tutorial anyway
		cutsceneRemote:FireClient(player, { Type = "Day0Abort", Token = run.Token })
	end
	-- Black screen: off to the staff room for Day 1, the Day 0 cast leaves
	clearDay0Actors()
	setStaffDoorOpen(false)
	placeCharacter(player, staffRoomSpawnCFrame())
	cutsceneRemote:FireClient(player, { Type = "Day0Placed", Token = run.Token })
	waitForDay0(run, "Done", DAY0_REVEAL_TIMEOUT, myToken)
	if activeDay0 == run then
		activeDay0 = nil
	end
end

------------------------------------------------------------------------------------------------------------------------
-- Day 1 (docs/23 C): the tutorial with พี่แอน

local function day1Alive(run: Day1Run, myToken: number): boolean
	return tutorialToken == myToken and activeDay1 == run and run.Player.Parent == Players
end

local function tut(run: Day1Run, op: string, extra: { [string]: any }?)
	local payload: { [string]: any } = { Type = "Tut", Op = op, Token = run.Token }
	if extra then
		for k, v in pairs(extra) do
			payload[k] = v
		end
	end
	Remotes.GetEvent("Shift", "CutsceneCommand"):FireClient(run.Player, payload)
end

-- Sends an op that the client answers when it is done (a line read, a choice picked, the screen black). Yields.
local function request(run: Day1Run, myToken: number, op: string, extra: { [string]: any }?, timeout: number?): { [string]: any }?
	run.Seq += 1
	local seq = run.Seq
	local payload: { [string]: any } = extra or {}
	payload.Seq = seq
	tut(run, op, payload)
	local deadline = os.clock() + (timeout or REPLY_TIMEOUT)
	while os.clock() < deadline and day1Alive(run, myToken) do
		local reply = run.Replies[seq]
		if reply then
			run.Replies[seq] = nil
			return reply
		end
		task.wait(0.1)
	end
	return nil
end

type Line = { Speaker: string, Key: string, Args: { [string]: any }? }

local function anne(key: string, args: { [string]: any }?): Line
	return { Speaker = "Anne", Key = key, Args = args }
end

-- Lines in the story dialogue box; with Choices, the picked choice's Id. Yields until the player is through.
local function say(run: Day1Run, myToken: number, lines: { Line }, opts: { [string]: any }?): string?
	local payload: { [string]: any } = { Lines = lines }
	if opts then
		for k, v in pairs(opts) do
			payload[k] = v
		end
	end
	local reply = request(run, myToken, "Say", payload)
	return if reply and type(reply.Choice) == "string" then reply.Choice else nil
end

-- A reminder that goes away by itself (no answer, nothing waits on it)
local function nudge(run: Day1Run, key: string, args: { [string]: any }?)
	tut(run, "Say", { Lines = { anne(key, args) }, AutoAdvance = 4.5, Letterbox = false })
end

local function note(run: Day1Run, noteOp: "Set" | "Done" | "Remove", id: string, key: string?, args: { [string]: any }?)
	tut(run, "Note", { NoteOp = noteOp, Id = id, Key = key, Args = args })
end

local function highlight(run: Day1Run, key: string, target: Instance?)
	tut(run, "Highlight", { Key = key, Target = target, Path = if target then target:GetFullName() else nil })
end

local function instancePosition(inst: Instance): Vector3?
	if inst:IsA("Model") then
		return inst:GetPivot().Position
	elseif inst:IsA("BasePart") then
		return inst.Position
	end
	return nil
end

-- The store's own copy (the map also has a copy far out at x +800)
local function inMainStore(inst: Instance): boolean
	local pos = instancePosition(inst)
	return inst:IsDescendantOf(workspace) and pos ~= nil and pos.X < 400
end

local function findTagged(tag: string, pred: ((Instance) -> boolean)?): Instance?
	for _, inst in ipairs(CollectionService:GetTagged(tag)) do
		if inMainStore(inst) and (not pred or pred(inst)) then
			return inst
		end
	end
	return nil
end

local function findNamed(name: string): Instance?
	local root = workspace:FindFirstChild("MoonMartGreybox") or workspace
	for _, d in ipairs(root:GetDescendants()) do
		if d.Name == name and (d:IsA("Model") or d:IsA("BasePart")) and inMainStore(d) then
			return d
		end
	end
	return nil
end

local function characterRoot(player: Player): BasePart?
	local char = player.Character
	return if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
end

local function isBehindCounter(player: Player): boolean
	local root = characterRoot(player)
	if not root then
		return false
	end
	local b = Constants.CounterBounds
	local p = root.Position
	return p.X >= b.MinX and p.X <= b.MaxX and p.Z >= COUNTER_BACK_MIN_Z and p.Z <= b.MaxZ
end

local function setHingedOpen(name: string, open: boolean)
	if not doorService then
		return
	end
	local door = doorService:FindHingedDoor(name)
	if door then
		doorService:SetHingedDoorOpen(door, open)
	end
end

local function spawnDay1Actor(npcId: string, name: string, pivot: CFrame): Model?
	local old = workspace:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local model = NpcCastModels.Clone(npcId, name, pivot)
	if not model then
		return nil
	end
	-- Moved by the server wherever the player stands (streaming is on)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model:SetAttribute("TutorialActor", true)
	model.Parent = workspace
	table.insert(day1Actors, model)
	return model
end

local function tintFakeSkin(model: Model)
	for _, part in ipairs(model:GetChildren()) do
		if part:IsA("BasePart") and FAKE_SKIN_PARTS[part.Name] then
			local sa = part:FindFirstChildOfClass("SurfaceAppearance")
			if sa then
				sa.Color = FAKE_SKIN_TINT
			else
				part.Color = part.Color:Lerp(Color3.fromRGB(168, 172, 176), 0.65)
			end
		end
	end
end

-- While she stands about, พี่แอน turns to keep the player in front of her
local function startAnneLook(run: Day1Run, myToken: number)
	task.spawn(function()
		while day1Alive(run, myToken) do
			local w = anneWalker
			local root = characterRoot(run.Player)
			if w and CastWalk.Alive(w) and not anneBusy and root then
				local cur = w.Model:GetPivot()
				local to = Vector3.new(root.Position.X, cur.Y, root.Position.Z)
				local dist = (to - cur.Position).Magnitude
				if dist > 0.8 and dist < 24 then
					local goal = CFrame.lookAt(cur.Position, to)
					if cur.LookVector:Dot(goal.LookVector) < 0.996 then
						w.Model:PivotTo(cur:Lerp(goal, 0.16))
					end
				end
			end
			task.wait(0.05)
		end
	end)
end

local function anneWalk(points: { Vector3 }): boolean
	local w = anneWalker
	if not w then
		return false
	end
	anneBusy = true
	local ok = CastWalk.WalkTo(w, points)
	anneBusy = false
	return ok
end

local function anneTurnTo(point: Vector3, seconds: number?)
	local w = anneWalker
	if not w then
		return
	end
	anneBusy = true
	CastWalk.TurnTo(w, point, seconds)
end

local function waitUntil(run: Day1Run, myToken: number, pred: () -> boolean, onTick: (() -> ())?): boolean
	while day1Alive(run, myToken) do
		if pred() then
			return true
		end
		if onTick then
			onTick()
		end
		task.wait(0.2)
	end
	return false
end

-- Step 1: uniform, rulebook and to-do list, in any order; she reminds the player of what is left now and then
local function stepStaffRoom(run: Day1Run, myToken: number): boolean
	local player = run.Player
	local function picked(kind: string): boolean
		local p = pickedDocs[player]
		return p ~= nil and p[kind] == true
	end
	local items = {
		{
			Id = "tut_uniform",
			Key = "tut.task_uniform",
			ItemKey = "tut.item_uniform",
			Target = findTagged(Constants.Tags.UniformLocker),
			Done = function(): boolean
				return player:GetAttribute(Constants.Attributes.WearingUniform) == true
			end,
		},
		{
			Id = "tut_rules",
			Key = "tut.task_pick_rules",
			ItemKey = "tut.item_rules",
			Target = findTagged(Constants.Tags.RulesPickup),
			Done = function(): boolean
				return picked("Rules")
			end,
		},
		{
			Id = "tut_todo",
			Key = "tut.task_pick_todo",
			ItemKey = "tut.item_todo",
			Target = findTagged(Constants.Tags.TodoPickup),
			Done = function(): boolean
				return picked("Todo")
			end,
		},
	}
	local finished: { [string]: boolean } = {}
	for _, it in ipairs(items) do
		note(run, "Set", it.Id, it.Key)
		highlight(run, it.Id, it.Target)
	end
	local lastProgress = os.clock()
	return waitUntil(run, myToken, function(): boolean
		local left = 0
		for _, it in ipairs(items) do
			if not finished[it.Id] and it.Done() then
				finished[it.Id] = true
				lastProgress = os.clock()
				note(run, "Done", it.Id)
				highlight(run, it.Id, nil)
			end
			if not finished[it.Id] then
				left += 1
			end
		end
		return left == 0
	end, function()
		if os.clock() - lastProgress < NUDGE_IDLE_SECONDS then
			return
		end
		lastProgress = os.clock()
		local missing: { string } = {}
		for _, it in ipairs(items) do
			if not finished[it.Id] then
				table.insert(missing, it.ItemKey)
			end
		end
		nudge(run, "tut.anne_nudge", { item = missing })
	end)
end

-- Steps 5-6: one customer through to a finished sale. Patience is kept topped up (no one walks out on a trainee); a
-- customer who leaves anyway is replaced. onSpawn runs for each new customer record.
local function serveCustomer(run: Day1Run, myToken: number, opts: { [string]: any }, onSpawn: ((any) -> ())?): boolean
	if not npcDirectorService or not npcDirectorService.SpawnCustomerVisit then
		return false
	end
	local rec: any = nil
	while day1Alive(run, myToken) do
		if rec == nil then
			rec = npcDirectorService:SpawnCustomerVisit(false, opts)
			if rec == nil then
				task.wait(2)
				continue
			end
			if onSpawn then
				onSpawn(rec)
			end
		end
		if rec.CheckoutCompleted then
			return true
		end
		local active = npcDirectorService:GetActiveNpcs()[rec.RuntimeId] ~= nil
		if not active or rec.State == "Leaving" then
			-- gone without a sale: another one comes in
			rec = nil
			task.wait(3)
			continue
		end
		if rec.WaitDeadline ~= nil and rec.WaitDeadline - os.clock() < 30 then
			rec.WaitDeadline = os.clock() + 60
		end
		task.wait(0.25)
	end
	return false
end

-- Step 7: a spill at a random walkable spot; StoreDutyService doesn't hand the model back, so find the new one
local function spawnTutorialSpill(): Instance?
	if not storeDutyService then
		return nil
	end
	local folder = workspace:FindFirstChild("DynamicStoreHazards")
	local before: { [Instance]: boolean } = {}
	local function scan(): { Instance }
		local found: { Instance } = {}
		for _, d in ipairs((folder or workspace):GetDescendants()) do
			if d:IsA("Model") and string.sub(d.Name, 1, 13) == "DynamicSpill_" then
				table.insert(found, d)
			end
		end
		return found
	end
	for _, m in ipairs(scan()) do
		before[m] = true
	end
	storeDutyService:SpawnSpill()
	if not folder then
		folder = workspace:FindFirstChild("DynamicStoreHazards")
	end
	for _, m in ipairs(scan()) do
		if not before[m] then
			return m
		end
	end
	return nil
end

-- Step 7: takes products off one shelf until it is low (the restock prompt shows its %)
local function lowerTutorialShelf(): Instance?
	if not storeDutyService then
		return nil
	end
	local shelf = findTagged(Constants.Tags.ShelfRestock, function(inst: Instance): boolean
		return inst.Name == TUT_LOW_SHELF
	end) or findTagged(Constants.Tags.ShelfRestock)
	if not shelf then
		return nil
	end
	for _ = 1, 40 do
		local pct = tonumber(shelf:GetAttribute("ShelfStockPct")) or 100
		if pct <= TUT_LOW_SHELF_PCT then
			break
		end
		if not storeDutyService:ConsumeShelfProduct(shelf.Name) then
			break
		end
		storeDutyService:SyncShelfVisuals(shelf)
	end
	storeDutyService:SyncShelfVisuals(shelf)
	return shelf
end

local function stepChores(run: Day1Run, myToken: number): boolean
	local trash: Instance? = if storeDutyService then storeDutyService:SpawnStoreTrash(TUT_TRASH_POS) else nil
	local spill = spawnTutorialSpill()
	local shelf = lowerTutorialShelf()
	local zoneId = if shelf then tostring(shelf:GetAttribute(Constants.Attributes.ProductZoneId) or "") else ""
	local zoneDef = ProductsConfig.ByZoneId[zoneId]
	local function equipStand(equipId: string): Instance?
		return findTagged(Constants.Tags.EquipmentStation, function(inst: Instance): boolean
			return inst:GetAttribute(Constants.Attributes.EquipmentId) == equipId
		end)
	end
	local rack = if zoneId ~= ""
		then findTagged(Constants.Tags.StockCrateSource, function(inst: Instance): boolean
			return inst:GetAttribute(Constants.Attributes.ProductZoneId) == zoneId
		end)
		else nil

	local chores = {
		{
			Id = "tut_sweep",
			Key = "tut.task_sweep",
			Marks = { tut_sweep = trash, tut_broom = equipStand("Broom"), tut_bag = equipStand("TrashBag") },
			Done = function(): boolean
				return trash == nil or trash.Parent == nil
			end,
		},
		{
			Id = "tut_mop",
			Key = "tut.task_mop",
			Marks = { tut_mop = spill, tut_mopstand = equipStand("Mop") },
			Done = function(): boolean
				return spill == nil or spill.Parent == nil
			end,
		},
		{
			Id = "tut_restock",
			Key = "tut.task_restock",
			Args = { zone = if zoneDef then "@" .. zoneDef.ZoneNameKey else "" },
			Marks = { tut_restock = shelf, tut_rack = rack },
			Done = function(): boolean
				return shelf == nil or (tonumber(shelf:GetAttribute("ShelfStockPct")) or 100) >= 100
			end,
		},
	}
	local finished: { [string]: boolean } = {}
	for _, c in ipairs(chores) do
		note(run, "Set", c.Id, c.Key, c.Args)
		for key, target in pairs(c.Marks) do
			highlight(run, key, target)
		end
	end
	return waitUntil(run, myToken, function(): boolean
		local left = 0
		for _, c in ipairs(chores) do
			if not finished[c.Id] and c.Done() then
				finished[c.Id] = true
				note(run, "Done", c.Id)
				for key in pairs(c.Marks) do
					highlight(run, key, nil)
				end
			end
			if not finished[c.Id] then
				left += 1
			end
		end
		return left == 0
	end)
end

-- Steps 9-10: trash out back, then the 2-1-2 delivery and its Relic
local function stepTrashAndRelic(run: Day1Run, myToken: number): boolean
	local dumpster = findTagged(Constants.Tags.DisposalDumpster)
	local backdoor = findNamed("Door_Backdoor")
	local function dumpDone(): boolean
		return storeDutyService == nil or storeDutyService:GetStatusSnapshot().DumpDone0300 == true
	end
	if not dumpDone() then
		note(run, "Set", "tut_dump", "tut.task_dump")
		highlight(run, "tut_dumpster", dumpster)
		highlight(run, "tut_backdoor", backdoor)
		-- (a bag emptied during the chores counts: the tutorial's dumpster takes it at any hour)
		if not waitUntil(run, myToken, dumpDone) then
			return false
		end
		note(run, "Done", "tut_dump")
		highlight(run, "tut_dumpster", nil)
	end

	if storeDutyService and storeDutyService:GetSharedRelicCount() <= 0 then
		storeDutyService:StartDeliveryWindow(true, 120)
		note(run, "Set", "tut_relic", "tut.task_relic")
		highlight(run, "tut_backdoor", backdoor)
		if not waitUntil(run, myToken, function(): boolean
			return storeDutyService:GetSharedRelicCount() > 0
		end) then
			return false
		end
		note(run, "Done", "tut_relic")
	end
	highlight(run, "tut_backdoor", nil)
	return true
end

-- Step 11: the fake manager walks in for the Relic and พี่แอน hands it over
local function stepFakeManager(run: Day1Run, myToken: number): boolean
	local fake = spawnDay1Actor("Special_Manager", FAKE_MANAGER_NAME, FAKE_MANAGER_START)
	if not fake then
		return day1Alive(run, myToken)
	end
	tintFakeSkin(fake)
	local mw = CastWalk.new(fake, 6.5)
	holdFrontDoor(true)
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = "SfxDoorChime",
		Position = DOOR_CHIME_POS,
		Pitch = FAKE_CHIME_PITCH,
	})
	CastWalk.WalkTo(mw, { FAKE_MANAGER_IN[1] })
	holdFrontDoor(false)
	CastWalk.WalkTo(mw, { FAKE_MANAGER_IN[2], FAKE_MANAGER_IN[3] })
	if not day1Alive(run, myToken) then
		return false
	end
	CastWalk.TurnTo(mw, ANNE_HANDOVER, 0.4)
	anneTurnTo(fake:GetPivot().Position, 0.45)

	say(run, myToken, { anne("tut.anne_mistake") }, { Letterbox = true })
	if not day1Alive(run, myToken) then
		return false
	end
	-- She leans over and hands it across before anyone can stop her
	if anneWalker then
		anneWalk({ ANNE_HANDOVER })
		anneTurnTo(fake:GetPivot().Position, 0.25)
		CastWalk.Pose(anneWalker, 0, 0, 1.2)
	end
	task.wait(0.5)
	CastWalk.SetJoint(mw, "RightShoulder", CFrame.Angles(1.2, 0, 0))
	task.wait(0.9)
	CastWalk.Pose(mw, 0, 0, nil)
	if anneWalker then
		CastWalk.Pose(anneWalker, 0, 0, nil)
	end
	task.wait(0.4)

	-- docs/23 E1: he smiles, turns and walks out; low chime
	anneBusy = true
	CastWalk.WalkTo(mw, { FAKE_MANAGER_OUT[1] })
	holdFrontDoor(true)
	CastWalk.WalkTo(mw, { FAKE_MANAGER_OUT[2] })
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = "SfxDoorChime",
		Position = DOOR_CHIME_POS,
		Pitch = FAKE_CHIME_PITCH,
	})
	CastWalk.WalkTo(mw, { FAKE_MANAGER_OUT[3] })
	holdFrontDoor(false)
	fake:Destroy()
	anneBusy = false
	return day1Alive(run, myToken)
end

-- Step 12, docs/23 E: ending C, "face to face". The client plays it (its own Haunter rig; พี่แอน moved and posed
-- locally) and answers once the screen is black; the actors go with CompleteTutorial.
local function stepEnding(run: Day1Run, myToken: number)
	if anneWalker then
		anneWalk({ ANNE_END })
		anneTurnTo(FAKE_MANAGER_OUT[3], 0.3) -- still looking after him; this also keeps the look-at-the-player loop off
	end
	anneBusy = true
	request(run, myToken, "EndingC", {
		AnneName = ANNE_NAME,
		AnneAt = ANNE_END,
		PlayerAt = PLAYER_END,
		HaunterAt = HAUNTER_END,
	})
end

-- docs/23 C: the Day 1 tutorial for one player. Yields until it ends (or the player leaves, or a reset).
function TutorialService:RunDay1(player: Player, myToken: number, directStart: boolean)
	if tutorialToken ~= myToken or player.Parent ~= Players then
		return
	end
	clearDay1Actors()
	pickedDocs[player] = nil
	day1Token += 1
	local run: Day1Run = { Player = player, Token = day1Token, Seq = 0, Replies = {} }
	activeDay1 = run

	local anneModel = spawnDay1Actor("Special_TrainerAnne", ANNE_NAME, ANNE_STAFFROOM)
	anneWalker = if anneModel then CastWalk.new(anneModel, 7) else nil
	startAnneLook(run, myToken)
	tut(run, "Begin", { AnneName = if anneModel then anneModel.Name else nil })
	if directStart then
		request(run, myToken, "Card", { Opening = true }, 12)
		if not day1Alive(run, myToken) then
			return
		end
		tut(run, "Reveal")
	end
	task.wait(0.8)

	-- Test switch (set on the Play server only): straight to the ending, as after step 11
	if workspace:GetAttribute("DebugTutorialEnding") == true then
		placeCharacter(player, PLAYER_COUNTER)
		if anneWalker then
			anneWalker.Model:PivotTo(CFrame.lookAt(ANNE_HANDOVER, FAKE_MANAGER_OUT[3]))
		end
		task.wait(8) -- the store lights come up after the session starts
		stepEnding(run, myToken)
		return
	end

	-- 1. Staff room: uniform, rulebook, to-do list (any order)
	say(run, myToken, { anne("tut.anne_intro") })
	if not day1Alive(run, myToken) or not stepStaffRoom(run, myToken) then
		return
	end

	-- 2. "Follow me": she walks to the counter; done once the player is behind it
	say(run, myToken, { anne("tut.anne_follow") })
	if not day1Alive(run, myToken) then
		return
	end
	local counter = findNamed("CashierCounter_Station")
	note(run, "Set", "tut_follow", "tut.task_follow")
	highlight(run, "tut_counter", counter)
	task.spawn(function()
		setHingedOpen("Door_EmployeeRoom", true)
		setHingedOpen("Door_StaffHall", true)
		anneWalk(ANNE_TO_COUNTER)
		if anneWalker then
			anneTurnTo(ANNE_COUNTER.Position + ANNE_COUNTER.LookVector, 0.3)
			anneBusy = false
		end
		task.delay(4, function()
			setHingedOpen("Door_EmployeeRoom", false)
			setHingedOpen("Door_StaffHall", false)
		end)
	end)
	if not waitUntil(run, myToken, function(): boolean
		return isBehindCounter(player)
	end) then
		return
	end
	note(run, "Done", "tut_follow")
	highlight(run, "tut_counter", nil)
	-- give her a moment to get there if the player was quicker
	local arriveBy = os.clock() + 12
	waitUntil(run, myToken, function(): boolean
		return not anneBusy or os.clock() > arriveBy
	end)

	-- 3. Read the rules: through to the last rule, then close the book
	say(run, myToken, { anne("tut.anne_read_rules") })
	note(run, "Set", "tut_read", "tut.task_read_rules")
	request(run, myToken, "WatchRules")
	if not day1Alive(run, myToken) then
		return
	end
	note(run, "Done", "tut_read")

	-- 4. Talk: two optional questions, then go on
	local asked: { [string]: boolean } = {}
	local promptKey = "tut.anne_any_questions"
	while day1Alive(run, myToken) do
		local choices: { { Id: string, Key: string } } = {}
		if not asked.fun then
			table.insert(choices, { Id = "fun", Key = "tut.q_fun" })
		end
		if not asked.rules then
			table.insert(choices, { Id = "rules", Key = "tut.q_rules" })
		end
		table.insert(choices, { Id = "go", Key = "tut.continue" })
		local pick = say(run, myToken, { anne(promptKey) }, { Choices = choices, Letterbox = true })
		promptKey = "tut.anne_more_questions"
		if pick == "fun" then
			asked.fun = true
			say(run, myToken, { anne("tut.a_fun") }, { Letterbox = true })
		elseif pick == "rules" then
			asked.rules = true
			say(run, myToken, { anne("tut.a_rules") }, { Letterbox = true })
		else
			break
		end
	end
	if not day1Alive(run, myToken) then
		return
	end

	-- 5. Customer 1: ring up, the customer overpays, give change
	say(run, myToken, { anne("tut.anne_customer1") })
	setCashFlags(true)
	note(run, "Set", "tut_customer1", "tut.task_ring_up")
	local served = serveCustomer(run, myToken, { NpcId = TUT_CUSTOMER_1, Kind = "NormalCheckout", ZoneCount = 1 }, function(rec: any)
		highlight(run, "tut_customer", rec.Model)
	end)
	setCashFlags(false)
	highlight(run, "tut_customer", nil)
	if not served then
		return
	end
	note(run, "Done", "tut_customer1")
	task.wait(1.2)
	say(run, myToken, { anne("tut.anne_change") })

	-- 6. Customer 2 asks for a ReadyMeal item: basket -> pick meal -> scan -> microwave (don't turn back) -> serve
	local fetchRec: any = nil
	local served2 = false
	task.spawn(function()
		task.wait(0.3)
		if day1Alive(run, myToken) then
			say(run, myToken, { anne("tut.anne_customer2") })
		end
	end)
	note(run, "Set", "tut_customer2", "tut.task_ask_customer")
	local watching = true
	task.spawn(function()
		local player = run.Player
		local stage = 0 -- 0=asking, 1=need basket, 2=need pick meal, 3=need return & scan, 4=need microwave, 5=serve hot meal
		local mealFixtureName: string? = nil
		local function hasRequestedMealInBasket(rec: any): boolean
			if not inventoryService then
				return false
			end
			local items = inventoryService:GetBasketItems(player)
			local reqIds = rec.RequestedProductIds
			local reqId = if type(reqIds) == "table" then reqIds[1] else nil
			if not reqId then
				return #items > 0
			end
			for _, entry in ipairs(items) do
				if entry.ProductId == reqId then
					return true
				end
			end
			return false
		end
		while watching and day1Alive(run, myToken) do
			local rec = fetchRec
			if rec then
				if stage == 0 and rec.Model and CollectionService:HasTag(rec.Model, "MoonMartFetchRequest") and rec.DialogueOpenBy == nil then
					local item = rec.PickedProducts and rec.PickedProducts[1]
					mealFixtureName = if item then item.FixtureName else nil
					note(run, "Done", "tut_customer2")
					highlight(run, "tut_customer", nil)
					if rec.PaymentStage ~= nil then
						stage = 3
					else
						stage = 1
						note(run, "Set", "tut_basket", "tut.task_grab_basket")
						highlight(run, "tut_basket", findTagged(Constants.Tags.ShoppingBasket))
						task.spawn(function()
							task.wait(0.25)
							while watching and day1Alive(run, myToken) and rec.DialogueOpenBy ~= nil do
								task.wait(0.15)
							end
							if watching and day1Alive(run, myToken) and rec.PaymentStage == nil and stage < 4 then
								say(run, myToken, { anne("tut.anne_fetch_basket") })
							end
						end)
					end
				end
				if stage == 1 and inventoryService and inventoryService:HasEquipment(player, "ShoppingBasket") then
					stage = 2
					note(run, "Done", "tut_basket")
					highlight(run, "tut_basket", nil)
					note(run, "Set", "tut_pick_meal", "tut.task_pick_meal")
					if mealFixtureName then
						highlight(run, "tut_fetch_shelf", findNamed(mealFixtureName))
					end
				end
				if stage == 2 and hasRequestedMealInBasket(rec) then
					stage = 3
					note(run, "Done", "tut_pick_meal")
					highlight(run, "tut_fetch_shelf", nil)
					note(run, "Set", "tut_return_basket", "tut.task_return_basket")
					if rec.Model then
						highlight(run, "tut_customer", rec.Model)
					end
				end
				if stage < 4 and rec.State == "WaitingMicrowave" and rec.DialogueOpenBy == nil then
					stage = 4
					note(run, "Done", "tut_customer2")
					note(run, "Done", "tut_basket")
					note(run, "Done", "tut_pick_meal")
					note(run, "Done", "tut_return_basket")
					highlight(run, "tut_customer", nil)
					highlight(run, "tut_basket", nil)
					highlight(run, "tut_fetch_shelf", nil)
					note(run, "Set", "tut_heat_meal", "tut.task_heat_meal")
					highlight(run, "tut_microwave", findTagged(Constants.Tags.MicrowaveStation))
					task.spawn(function()
						task.wait(0.25)
						while watching and day1Alive(run, myToken) and rec.DialogueOpenBy ~= nil do
							task.wait(0.15)
						end
						if watching and day1Alive(run, myToken) and rec.State == "WaitingMicrowave" then
							say(run, myToken, { anne("tut.anne_heat_meal") })
						end
					end)
				end
				if stage == 4 and inventoryService and inventoryService:HasEquipment(player, "HotMeal") then
					stage = 5
					highlight(run, "tut_microwave", nil)
					if rec.Model then
						highlight(run, "tut_customer", rec.Model)
					end
				end
			end
			task.wait(0.2)
		end
	end)
	served2 = serveCustomer(run, myToken, { NpcId = TUT_CUSTOMER_2, Kind = "ProductRequest", RequestCount = 1, ForceReadyMeal = true, RequireMicrowave = true }, function(rec: any)
		fetchRec = rec
		highlight(run, "tut_customer", rec.Model)
	end)
	watching = false
	for _, noteId in ipairs({ "tut_customer2", "tut_basket", "tut_pick_meal", "tut_return_basket", "tut_heat_meal" }) do
		note(run, "Remove", noteId)
	end
	highlight(run, "tut_customer", nil)
	highlight(run, "tut_fetch_shelf", nil)
	highlight(run, "tut_basket", nil)
	highlight(run, "tut_microwave", nil)
	if not served2 then
		return
	end
	task.wait(0.8)
	say(run, myToken, { anne("tut.anne_heat_done") })
	task.wait(0.8)

	-- 7. Chores: sweep, mop, restock (any order)
	say(run, myToken, { anne("tut.anne_chores") })
	if not day1Alive(run, myToken) or not stepChores(run, myToken) then
		return
	end
	task.wait(1.0)

	-- 8. The POS card "03:00" on black; back at the counter with the clock at 03:00
	request(run, myToken, "Card", { Text = "03:00" })
	if not day1Alive(run, myToken) then
		return
	end
	if shiftStateService and shiftStateService.SetDisplayHour then
		shiftStateService:SetDisplayHour(Constants.DeliveryAndTrashHour)
	end
	placeCharacter(player, PLAYER_COUNTER)
	if anneWalker then
		anneWalker.Model:PivotTo(ANNE_COUNTER)
	end
	task.wait(0.4)
	tut(run, "Reveal")
	task.wait(1.2)

	-- 9. Trash out back first, then the delivery driver knocks 2-1-2 with the Relic; peek first
	say(run, myToken, { anne("tut.anne_0300"), anne("tut.anne_peek") })
	if not day1Alive(run, myToken) or not stepTrashAndRelic(run, myToken) then
		return
	end

	-- 10. Back at the counter she asks for the Relic
	note(run, "Set", "tut_back", "tut.task_back_counter")
	highlight(run, "tut_anne", anneModel)
	if not waitUntil(run, myToken, function(): boolean
		return isBehindCounter(player)
	end) then
		return
	end
	note(run, "Done", "tut_back")
	highlight(run, "tut_anne", nil)
	say(run, myToken, { anne("tut.anne_hold_relic") }, {
		Choices = { { Id = "give", Key = "tut.give_anne" } },
	})
	if not day1Alive(run, myToken) then
		return
	end
	if storeDutyService then
		storeDutyService:ConsumeSharedRelic()
	end
	task.wait(2.5)

	-- 11. The fake manager comes for it
	if not stepFakeManager(run, myToken) then
		return
	end

	-- 12. Ending C (her "tut.anne_done" line is part of it); then the tutorial completes (manager talk: package 7)
	stepEnding(run, myToken)
end

function TutorialService:RunSoloTutorial()
	if tutorialCompleted then
		return
	end
	tutorialToken += 1
	local myToken = tutorialToken
	clearDay0Actors()
	clearDay1Actors()

	task.spawn(function()
		local player = firstParticipant()
		if player then
			local directStart = not DAY0_ENABLED or workspace:GetAttribute("DebugTutorialSkipDay0") == true
			if directStart then
				local deadline = os.clock() + 15
				while os.clock() < deadline and tutorialToken == myToken and player.Parent == Players
					and not characterRoot(player) do
					task.wait(0.1)
				end
				if tutorialToken ~= myToken or player.Parent ~= Players or not characterRoot(player) then
					return
				end
				-- Let session spawn placement finish before staging the player for Anne.
				task.wait(0.6)
				if tutorialToken ~= myToken or player.Parent ~= Players then
					return
				end
				setStaffDoorOpen(false)
				placeCharacter(player, staffRoomSpawnCFrame())
			else
				self:RunDay0(player, myToken)
			end
			if tutorialToken ~= myToken then
				return
			end
			if player.Parent == Players then
				self:RunDay1(player, myToken, directStart)
			end
		end
		if tutorialToken == myToken then
			self:CompleteTutorial()
		end
	end)
end

function TutorialService:CompleteTutorial()
	clearDay0Actors()
	clearDay1Actors()
	activeDay1 = nil
	if tutorialCompleted then
		return
	end
	tutorialCompleted = true
	local myToken = tutorialToken

	local players = Players:GetPlayers()
	for _, player in ipairs(players) do
		if profileStoreService then
			profileStoreService:MarkTutorialCompleted(player)
		end
	end

	Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
		MessageKey = "tutorial.completed",
		Severity = "Info",
	})

	task.delay(2.5, function()
		if tutorialToken == myToken and shiftStateService then
			shiftStateService:ReturnToTitleMenu()
		end
	end)
end

return TutorialService
