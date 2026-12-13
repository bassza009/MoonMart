--!strict
--[[
	Moon Mart — The pocket (docs/17 A): consumables a player brings into a shift
	* BeginNight: a fresh run moves the chosen PocketLoadout out of Consumables into the pocket. Profile.InPocket
	  mirrors the live pocket, so a server crash gives the items back (ProfileStoreService migration).
	* Keys 3/4/5 (PocketController) -> Shift.PocketAction "Use": energy drink, incense, ghost rice bowl.
	  The lucky cat (spent at the start of the night) and the yantra (stops one elimination a night) work by themselves.
	* Keep/lose: alive at dawn -> the pocket rides into the next night of a continuing run, or its leftovers go back
	  to stock when the run ends; eliminated, or leaving mid-shift -> everything still in it is lost.
	* Chasing ghosts (BodyBagGhost, RedLightHunt) ask ClaimBowl for a rice bowl within reach, eat it, then resume.
	The owner sees the pocket through the player attribute "Pocket" (JSON).
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local ConsumablesConfig = require(Shared.Config.ConsumablesConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry
type PocketSlot = Types.PocketSlot

type PocketStatus = "Night" | "Dawn"
type Pocket = {
	Slots: { PocketSlot },
	Status: PocketStatus,
	CatActive: boolean,
	YantraFiredTonight: boolean,
	YantraFiredThisRun: boolean,
	NextUseAt: number,
}

type Bowl = {
	Id: string,
	Model: Model,
	Position: Vector3,
	ExpiresAt: number, -- os.clock(); only while unclaimed
	Claimed: boolean,
}

local POCKET_ATTR = "Pocket"
local HIDING_ATTR = "HidingInSpot"
local EFFECTS_FOLDER = "PocketEffects"
local USE_COOLDOWN = 0.7 -- the 0.6 s hand flourish, plus a little

local PocketService = {
	Name = "PocketService",
}

local profileStoreService: any = nil
local shiftStateService: any = nil
local strikeService: any = nil
local inventoryService: any = nil

local pockets: { [Player]: Pocket } = {}
local bowls: { [string]: Bowl } = {}
local shuttingDown = false

local function def(id: string): ConsumablesConfig.ConsumableDef
	return ConsumablesConfig.Get(id) :: ConsumablesConfig.ConsumableDef
end

local function findSlot(pocket: Pocket, id: string): PocketSlot?
	for _, slot in ipairs(pocket.Slots) do
		if slot.Id == id then
			return slot
		end
	end
	return nil
end

local function alert(player: Player, key: string, severity: string?)
	Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
		MessageKey = key,
		Severity = severity or "Info",
	})
end

local function cue(player: Player, id: string, pitch: number?, maxDuration: number?)
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
		CueId = id,
		Pitch = pitch,
		MaxDuration = maxDuration,
	})
end

local function effectsFolder(): Folder
	local f = workspace:FindFirstChild(EFFECTS_FOLDER)
	if f and f:IsA("Folder") then
		return f
	end
	local folder = Instance.new("Folder")
	folder.Name = EFFECTS_FOLDER
	folder.Parent = workspace
	return folder
end

function PocketService:GetSlotCount(_player: Player): number
	-- Item #12 redesign: Pocket consumables stay fixed at 2 slots; the 3rd-slot GamePass grants a 3rd Hand Equipment Slot in InventoryService.
	return ConsumablesConfig.Pocket.BaseSlots
end

-- The owner's HUD reads this; State tells the auto items apart (cat active tonight, yantra ready/used)
local function syncClient(player: Player)
	player:SetAttribute("MaxPocketSlots", ConsumablesConfig.Pocket.BaseSlots)
	local pocket = pockets[player]
	if not pocket then
		player:SetAttribute(POCKET_ATTR, nil)
		return
	end
	local out = {}
	for _, slot in ipairs(pocket.Slots) do
		local state = ""
		if slot.Id == "LuckyCat" then
			state = if pocket.CatActive then "Active" else ""
		elseif slot.Id == "ThaiAmulet" then
			state = if pocket.YantraFiredTonight then "Spent" else "Armed"
		end
		table.insert(out, { Id = slot.Id, Count = slot.Count, State = state })
	end
	player:SetAttribute(POCKET_ATTR, HttpService:JSONEncode(out))
end

-- Profile.InPocket = what a crash should give back: unused items, never a yantra that already fired this run
local function writeInPocket(player: Player)
	local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
	if not profile then
		return
	end
	local pocket = pockets[player]
	local mirror: { PocketSlot } = {}
	if pocket then
		for _, slot in ipairs(pocket.Slots) do
			if slot.Count > 0 and not (slot.Id == "ThaiAmulet" and pocket.YantraFiredThisRun) then
				table.insert(mirror, { Id = slot.Id, Count = slot.Count })
			end
		end
	end
	profile.InPocket = mirror
end

local function addStock(player: Player, id: string, count: number)
	local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
	if not profile or count <= 0 then
		return
	end
	profile.Consumables[id] = (profile.Consumables[id] or 0) + count
end

-- The lucky cat is spent the moment the night starts; it pays off only if its owner is alive at dawn
local function consumeCat(player: Player, pocket: Pocket)
	local cat = findSlot(pocket, "LuckyCat")
	if cat and cat.Count > 0 and not pocket.CatActive then
		cat.Count -= 1
		pocket.CatActive = true
		alert(player, "pocket.cat_active")
	end
end

-- Drops entries that are used up (and a cat whose night is over) before a new night
local function prune(pocket: Pocket)
	local kept: { PocketSlot } = {}
	for _, slot in ipairs(pocket.Slots) do
		if slot.Count > 0 then
			table.insert(kept, slot)
		end
	end
	pocket.Slots = kept
end

local function buildFromLoadout(player: Player): Pocket?
	local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
	if not profile then
		return nil
	end
	local maxSlots = PocketService:GetSlotCount(player)
	local slots: { PocketSlot } = {}
	local seen: { [string]: boolean } = {}
	for _, want in ipairs(profile.PocketLoadout) do
		if #slots >= maxSlots then
			break
		end
		local d = ConsumablesConfig.Get(want.Id)
		if d and not seen[d.Id] then
			local have = profile.Consumables[d.Id] or 0
			local n = math.min(math.floor(tonumber(want.Count) or 0), d.MaxPerSlot, have)
			if n > 0 then
				seen[d.Id] = true
				profile.Consumables[d.Id] = if have - n > 0 then have - n else nil
				table.insert(slots, { Id = d.Id, Count = n })
			end
		end
	end
	if #slots == 0 then
		return nil
	end
	return {
		Slots = slots,
		Status = "Night",
		CatActive = false,
		YantraFiredTonight = false,
		YantraFiredThisRun = false,
		NextUseAt = 0,
	}
end

-- Everything still in the pocket is gone (eliminated, or walked out of a running shift)
function PocketService:LosePocket(player: Player)
	if not pockets[player] then
		return
	end
	pockets[player] = nil
	writeInPocket(player)
	syncClient(player)
	if profileStoreService then
		profileStoreService:SyncToClient(player)
	end
end

-- The run is over and the player made it: leftovers go back to stock (a yantra that fired this run is spent)
function PocketService:ReturnPocket(player: Player)
	local pocket = pockets[player]
	if not pocket then
		return
	end
	for _, slot in ipairs(pocket.Slots) do
		if not (slot.Id == "ThaiAmulet" and pocket.YantraFiredThisRun) then
			addStock(player, slot.Id, slot.Count)
		end
	end
	pockets[player] = nil
	writeInPocket(player)
	syncClient(player)
	if profileStoreService then
		profileStoreService:SyncToClient(player)
	end
end

-- Called right after resetAllShiftServices for a "shift" session (never the tutorial)
function PocketService:BeginNight(participants: { Player }, isContinuation: boolean, delayCatConsume: boolean?)
	local shouldConsumeCatNow = if delayCatConsume ~= nil
		then not delayCatConsume
		else (shiftStateService ~= nil and shiftStateService:GetPhase() == "ActiveShift")

	for _, player in ipairs(participants) do
		if isContinuation then
			local pocket = pockets[player]
			if pocket and pocket.Status == "Dawn" then
				prune(pocket)
				pocket.Status = "Night"
				pocket.CatActive = false
				pocket.YantraFiredTonight = false -- the yantra re-arms every night of a run
				if shouldConsumeCatNow then
					consumeCat(player, pocket)
				end
				if #pocket.Slots == 0 and not pocket.CatActive then
					pockets[player] = nil
				end
				writeInPocket(player)
				syncClient(player)
			end
		else
			local pocket = buildFromLoadout(player)
			pockets[player] = pocket
			if pocket and shouldConsumeCatNow then
				consumeCat(player, pocket)
			end
			writeInPocket(player)
			syncClient(player)
			if profileStoreService then
				profileStoreService:SyncToClient(player)
			end
		end
	end
end

function PocketService:OnActiveShiftStart()
	for player, pocket in pairs(pockets) do
		if player.Parent == Players and pocket.Status == "Night" then
			consumeCat(player, pocket)
			writeInPocket(player)
			syncClient(player)
		end
	end
end

function PocketService:GetLiveSlotsSnapshot(player: Player): { PocketSlot }
	local pocket = pockets[player]
	if not pocket then
		return {}
	end
	local out: { PocketSlot } = {}
	for _, slot in ipairs(pocket.Slots) do
		if slot.Count > 0 then
			table.insert(out, { Id = slot.Id, Count = slot.Count })
		end
	end
	return out
end

function PocketService:SetFreeTimeLoadout(player: Player, desiredSlots: unknown): (boolean, string)
	if not shiftStateService or shiftStateService:GetPhase() ~= "PreShift" then
		return false, "NotPreShift"
	end
	if not profileStoreService then
		return false, "NoProfileStore"
	end

	local existingPocket = pockets[player]
	local currentSlots: { PocketSlot } = {}
	if existingPocket then
		for _, slot in ipairs(existingPocket.Slots) do
			if slot.Count > 0 then
				table.insert(currentSlots, { Id = slot.Id, Count = slot.Count })
			end
		end
	end
	local existingYantra = if existingPocket then findSlot(existingPocket, "ThaiAmulet") else nil
	local hadReArmedYantra = existingPocket ~= nil
		and existingPocket.YantraFiredThisRun == true
		and existingYantra ~= nil
		and existingYantra.Count > 0

	local ok, reason, cleanSlots = profileStoreService:ApplyFreeTimePocketSelection(
		player,
		currentSlots,
		desiredSlots,
		self:GetSlotCount(player)
	)
	if not ok then
		return false, reason
	end

	local desiredHasYantra = false
	for _, slot in ipairs(cleanSlots) do
		if slot.Id == "ThaiAmulet" and slot.Count > 0 then
			desiredHasYantra = true
			break
		end
	end

	if hadReArmedYantra and not desiredHasYantra then
		-- An amulet that already fired in an earlier night of this run was spent from stock; removing it must not refund one.
		local profile = profileStoreService:GetProfile(player)
		if profile and profile.Consumables then
			local curCount = math.max(0, math.floor(tonumber(profile.Consumables.ThaiAmulet) or 0))
			profile.Consumables.ThaiAmulet = if curCount > 1 then curCount - 1 else nil
			profileStoreService:SyncToClient(player)
		end
	end

	if #cleanSlots == 0 then
		pockets[player] = nil
	else
		pockets[player] = {
			Slots = cleanSlots,
			Status = "Night",
			CatActive = false,
			YantraFiredTonight = false,
			YantraFiredThisRun = hadReArmedYantra and desiredHasYantra,
			NextUseAt = if existingPocket then existingPocket.NextUseAt else 0,
		}
	end

	writeInPocket(player)
	syncClient(player)
	return true, reason
end

-- Endless rolls straight into the next night inside one session: re-arm the yantra
function PocketService:OnEndlessNewNight()
	for player, pocket in pairs(pockets) do
		if pocket.Status == "Night" then
			pocket.YantraFiredTonight = false
			syncClient(player)
		end
	end
end

-- EndingService: the shift is over. Alive at dawn keeps the pocket; everyone else loses it.
function PocketService:OnShiftEnded(reason: string)
	for player, pocket in pairs(pockets) do
		if pocket.Status == "Night" then
			local alive = strikeService == nil or strikeService:IsAlive(player)
			if reason == "DawnReached" and alive and player.Parent then
				pocket.Status = "Dawn"
				syncClient(player)
			else
				self:LosePocket(player)
			end
		end
	end
end

function PocketService:GetPayoutMultiplier(player: Player): number
	local pocket = pockets[player]
	if pocket and pocket.Status == "Dawn" and pocket.CatActive then
		return def("LuckyCat").Params.PayoutMultiplier
	end
	return 1
end

-- Leaving a shift (Return to Menu, disconnect, profile release): mid-night = lost, after dawn = back to stock.
-- A server shutting down isn't the player's fault, so it gives the items back too.
function PocketService:OnLeaveShift(player: Player)
	local pocket = pockets[player]
	if not pocket then
		return
	end
	if pocket.Status == "Night" and not shuttingDown then
		self:LosePocket(player)
	else
		self:ReturnPocket(player)
	end
end

local function clearBowls()
	for id, bowl in pairs(bowls) do
		if bowl.Model.Parent then
			bowl.Model:Destroy()
		end
		bowls[id] = nil
	end
end

function PocketService:ResetForNewShift(isContinuation: boolean?)
	clearBowls()
	local folder = workspace:FindFirstChild(EFFECTS_FOLDER)
	if folder then
		folder:ClearAllChildren()
	end
	for player, pocket in pairs(pockets) do
		if pocket.Status == "Dawn" then
			if not isContinuation then
				self:ReturnPocket(player)
			end
		else
			-- still "Night" when the session is torn down: the shift was abandoned mid-night
			self:LosePocket(player)
		end
	end
end

-- ------------------------------------------------------------------ the yantra

local function teleportToSpawn(player: Player)
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not hrp then
		return
	end
	local pads: { BasePart } = {}
	for _, inst in ipairs(CollectionService:GetTagged(Constants.Tags.PlayerSpawn)) do
		if inst:IsA("BasePart") then
			table.insert(pads, inst)
		end
	end
	table.sort(pads, function(a, b)
		return a.Name < b.Name
	end)
	local pad = pads[math.random(1, math.max(1, #pads))]
	hrp.Anchored = false
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.AssemblyAngularVelocity = Vector3.zero
	hrp.CFrame = if pad then pad.CFrame * CFrame.new(0, 3.2, 0) else CFrame.new(6, 3.5, 42)
end

-- StrikeService, at the moment a player would be eliminated (3rd strike or an instant kill). True = saved:
-- the caller sets their strikes to Params.StrikesAfterRevive and stops there.
function PocketService:TryYantraSave(player: Player): boolean
	local pocket = pockets[player]
	if not pocket or pocket.Status ~= "Night" or pocket.YantraFiredTonight then
		return false
	end
	local yantra = findSlot(pocket, "ThaiAmulet")
	if not yantra or yantra.Count <= 0 then
		return false
	end
	pocket.YantraFiredTonight = true
	pocket.YantraFiredThisRun = true
	writeInPocket(player)
	syncClient(player)
	Remotes.GetEvent("Shift", "CutsceneCommand"):FireClient(player, { Type = "YantraRevive" })
	cue(player, "SfxDoorChime", 0.62, 2)
	alert(player, "pocket.amulet_saved", "Warning")
	-- the screen is black by then: wake up at a spawn pad, away from whatever caught them
	task.delay(0.45, function()
		if player.Parent then
			teleportToSpawn(player)
		end
	end)
	return true
end

function PocketService:TryAmuletSave(player: Player): boolean
	return self:TryYantraSave(player)
end

function PocketService:GetStrikesAfterRevive(): number
	return def("ThaiAmulet").Params.StrikesAfterRevive
end

-- ------------------------------------------------------------------ placed items

local function floorUnder(player: Player): CFrame?
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not hrp then
		return nil
	end
	local params = RaycastParams.new()
	local exclude: { Instance } = { effectsFolder() }
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then
			table.insert(exclude, p.Character)
		end
	end
	params.FilterDescendantsInstances = exclude
	params.RespectCanCollide = true
	local look = hrp.CFrame.LookVector
	local forward = Vector3.new(look.X, 0, look.Z)
	forward = if forward.Magnitude > 0.01 then forward.Unit else Vector3.new(0, 0, -1)
	-- set it down a little in front of the feet
	local origin = hrp.Position + forward * 1.6
	local hit = workspace:Raycast(origin, Vector3.new(0, -12, 0), params)
	local y = if hit then hit.Position.Y else hrp.Position.Y - 3
	local at = Vector3.new(origin.X, y, origin.Z)
	return CFrame.lookAt(at, at + forward)
end

local function part(name: string, size: Vector3, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	if shape then
		p.Shape = shape
	end
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

-- Stand-in models until the Blender ones (docs/17 E1, package 5)
local function buildIncense(at: CFrame): Model
	local m = Instance.new("Model")
	m.Name = "Incense"
	local stick = part("Stick", Vector3.new(0.07, 1.3, 0.07), Color3.fromRGB(120, 62, 40), Enum.Material.Wood)
	stick.CFrame = at * CFrame.new(0, 0.65, 0)
	stick.Parent = m
	local base = part("Holder", Vector3.new(0.5, 0.18, 0.5), Color3.fromRGB(176, 150, 96), Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
	base.CFrame = at * CFrame.new(0, 0.09, 0) * CFrame.Angles(0, 0, math.rad(90))
	base.Parent = m
	local tip = part("Ember", Vector3.new(0.12, 0.12, 0.12), Color3.fromRGB(255, 120, 40), Enum.Material.Neon, Enum.PartType.Ball)
	tip.CFrame = at * CFrame.new(0, 1.32, 0)
	tip.Parent = m
	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(255, 150, 80)
	glow.Range = 7
	glow.Brightness = 1.2
	glow.Parent = tip
	local smoke = Instance.new("ParticleEmitter")
	smoke.Name = "IncenseSmoke"
	smoke.Color = ColorSequence.new(Color3.fromRGB(210, 210, 214))
	smoke.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	smoke.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.08),
		NumberSequenceKeypoint.new(1, 0.9),
	})
	smoke.Lifetime = NumberRange.new(2.2, 3.2)
	smoke.Speed = NumberRange.new(0.6, 1.1)
	smoke.SpreadAngle = Vector2.new(10, 10)
	smoke.Rate = 9
	smoke.EmissionDirection = Enum.NormalId.Top
	smoke.Parent = tip
	m.PrimaryPart = stick
	return m
end

local function buildBowl(at: CFrame): Model
	local m = Instance.new("Model")
	m.Name = "GhostRiceBowl"
	local bowl = part("Bowl", Vector3.new(0.45, 1.1, 1.1), Color3.fromRGB(236, 232, 222), Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
	bowl.CFrame = at * CFrame.new(0, 0.22, 0) * CFrame.Angles(0, 0, math.rad(90))
	bowl.Parent = m
	local rim = part("BlueRim", Vector3.new(0.06, 1.14, 1.14), Color3.fromRGB(52, 86, 150), Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
	rim.CFrame = at * CFrame.new(0, 0.42, 0) * CFrame.Angles(0, 0, math.rad(90))
	rim.Parent = m
	local rice = part("Rice", Vector3.new(0.95, 0.95, 0.95), Color3.fromRGB(250, 249, 244), Enum.Material.Sand, Enum.PartType.Ball)
	rice.CFrame = at * CFrame.new(0, 0.45, 0)
	rice.Parent = m
	-- an offering bowl has its chopsticks stood upright in the rice
	for i, x in ipairs({ -0.07, 0.07 }) do
		local stick = part(`Chopstick{i}`, Vector3.new(0.05, 1.1, 0.05), Color3.fromRGB(150, 104, 62), Enum.Material.Wood)
		stick.CFrame = at * CFrame.new(x, 0.95, 0)
		stick.Parent = m
	end
	m.PrimaryPart = bowl
	return m
end

local function lightIncense(player: Player, d: ConsumablesConfig.ConsumableDef): boolean
	local at = floorUnder(player)
	if not at then
		return false
	end
	local model = buildIncense(at)
	local seconds = d.Params.DurationSeconds
	model:SetAttribute("PocketEffect", "Incense")
	model:SetAttribute("RevealRadius", d.Params.RadiusStuds)
	model:SetAttribute("ExpiresAt", workspace:GetServerTimeNow() + seconds)
	model:SetAttribute("OwnerUserId", player.UserId)
	model.Parent = effectsFolder()
	task.delay(seconds, function()
		if model.Parent then
			model:Destroy()
		end
	end)
	cue(player, "SfxIncenseLight", 1.0, 0.45)
	alert(player, "pocket.incense_lit")
	return true
end

local function setBowl(player: Player, d: ConsumablesConfig.ConsumableDef): boolean
	local at = floorUnder(player)
	if not at then
		return false
	end
	local model = buildBowl(at)
	model:SetAttribute("PocketEffect", "GhostRiceBowl")
	model:SetAttribute("OwnerUserId", player.UserId)
	model.Parent = effectsFolder()
	local id = HttpService:GenerateGUID(false)
	local bowl: Bowl = {
		Id = id,
		Model = model,
		Position = at.Position,
		ExpiresAt = os.clock() + d.Params.WaitSeconds,
		Claimed = false,
	}
	bowls[id] = bowl
	-- nobody chased within the wait: it's cleared away untouched
	task.delay(d.Params.WaitSeconds, function()
		local b = bowls[id]
		if b and not b.Claimed then
			bowls[id] = nil
			if b.Model.Parent then
				b.Model:Destroy()
			end
		end
	end)
	cue(player, "SfxPlasticDrop", 1.2, 0.5)
	alert(player, "pocket.bowl_placed")
	return true
end

-- A chasing ghost at `from` asks for the nearest free bowl within reach. Returns its id and where it sits.
function PocketService:ClaimBowl(from: Vector3): (string?, Vector3?)
	local reach = def("GhostRiceBowl").Params.LureRadiusStuds
	local best: Bowl? = nil
	local bestDist = math.huge
	local now = os.clock()
	for _, bowl in pairs(bowls) do
		if not bowl.Claimed and now < bowl.ExpiresAt and bowl.Model.Parent then
			local d = Vector3.new(bowl.Position.X - from.X, 0, bowl.Position.Z - from.Z).Magnitude
			if d <= reach and d < bestDist then
				best, bestDist = bowl, d
			end
		end
	end
	if not best then
		return nil, nil
	end
	best.Claimed = true
	return best.Id, best.Position
end

function PocketService:GetBowlEatSeconds(): number
	return def("GhostRiceBowl").Params.EatSeconds
end

-- The ghost ate it: the bowl is gone
function PocketService:FinishBowl(id: string?)
	if not id then
		return
	end
	local bowl = bowls[id]
	bowls[id] = nil
	if bowl and bowl.Model.Parent then
		bowl.Model:Destroy()
	end
end

-- The chase stopped before it got there: the bowl is free again (until its wait runs out)
function PocketService:ReleaseBowl(id: string?)
	if not id then
		return
	end
	local bowl = bowls[id]
	if not bowl then
		return
	end
	bowl.Claimed = false
	if os.clock() >= bowl.ExpiresAt then
		self:FinishBowl(id)
	end
end

-- ------------------------------------------------------------------ using an item

local function getShiftParticipants(): { Player }
	if shiftStateService and shiftStateService.GetParticipants then
		return shiftStateService:GetParticipants()
	end
	return Players:GetPlayers()
end

local function findAlivePrankTarget(user: Player, targetArg: unknown): Player?
	if type(targetArg) ~= "number" or targetArg ~= targetArg then
		return nil
	end
	local targetId = math.floor(targetArg)
	for _, p in ipairs(getShiftParticipants()) do
		if p ~= user and p.Parent == Players and p.UserId == targetId then
			if not strikeService or strikeService:IsAlive(p) then
				return p
			end
		end
	end
	return nil
end

local function getOtherParticipants(user: Player): { Player }
	local others: { Player } = {}
	for _, p in ipairs(getShiftParticipants()) do
		if p ~= user and p.Parent == Players then
			table.insert(others, p)
		end
	end
	return others
end

function PocketService:UseSlot(player: Player, slotIndex: number, targetArg: unknown?): (boolean, string)
	local pocket = pockets[player]
	if not pocket or pocket.Status ~= "Night" then
		return false, "NoPocket"
	end
	if not shiftStateService or shiftStateService:GetPhase() ~= "ActiveShift" then
		return false, "NotNow"
	end
	if strikeService and not strikeService:IsAlive(player) then
		return false, "NotAlive"
	end
	if player:GetAttribute(HIDING_ATTR) == true then
		return false, "NotNow"
	end
	local now = os.clock()
	if now < pocket.NextUseAt then
		return false, "Cooldown"
	end
	local slot = pocket.Slots[math.floor(slotIndex)]
	local d = if slot then ConsumablesConfig.Get(slot.Id) else nil
	if not slot or not d then
		return false, "EmptySlot"
	end
	if d.Use ~= "Press" then
		return false, "Automatic"
	end
	if slot.Count <= 0 then
		return false, "UsedUp"
	end

	local ok = false
	if d.Id == "EnergyDrink" then
		if inventoryService and inventoryService.ApplyEnergyBoost then
			inventoryService:ApplyEnergyBoost(player, d.Params.DurationSeconds)
			cue(player, "SfxSprayWater", 1.35, 0.55)
			alert(player, "equip.energy_boost_active")
			ok = true
		end
	elseif d.Id == "Incense" then
		ok = lightIncense(player, d)
	elseif d.Id == "GhostRiceBowl" then
		ok = setBowl(player, d)
	elseif d.Id == "KwaiThanu" then
		local target = findAlivePrankTarget(player, targetArg)
		if not target then
			alert(player, "pocket.prank_no_target", "Warning")
			return false, "NoTarget"
		end
		Remotes.GetEvent("Shift", "CutsceneCommand"):FireClient(target, {
			Type = "PrankItemScare",
			ItemId = "KwaiThanu",
			SenderName = player.DisplayName,
		})
		cue(player, "SfxPrankGhostGiggle", 1.15, 0.9)
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "pocket.prank_sent",
			Severity = "Info",
			name = target.DisplayName,
		})
		ok = true
	elseif d.Id == "BlessedBuffaloHide" then
		local others = getOtherParticipants(player)
		if #others == 0 then
			alert(player, "pocket.prank_no_target", "Warning")
			return false, "NoTarget"
		end
		local cutsceneEvent = Remotes.GetEvent("Shift", "CutsceneCommand")
		for _, other in ipairs(others) do
			cutsceneEvent:FireClient(other, {
				Type = "PrankItemScare",
				ItemId = "BlessedBuffaloHide",
				SenderName = player.DisplayName,
			})
		end
		cue(player, "SfxPrankGhostGiggle", 0.95, 1.0)
		alert(player, "pocket.prank_all_sent", "Info")
		ok = true
	end
	if not ok then
		return false, "Failed"
	end

	pocket.NextUseAt = now + USE_COOLDOWN
	slot.Count -= 1
	writeInPocket(player)
	syncClient(player)
	return true, d.Id
end

-- ------------------------------------------------------------------ lifecycle

function PocketService:Init(registry: ServiceRegistry)
	profileStoreService = registry.ProfileStoreService
	shiftStateService = registry.ShiftStateService
	strikeService = registry.StrikeService
	inventoryService = registry.InventoryService
end

function PocketService:Start()
	Remotes.GetFunction("Shift", "PocketAction").OnServerInvoke = function(player: Player, action: unknown, arg: unknown, targetArg: unknown)
		if action == "Use" and type(arg) == "number" then
			return self:UseSlot(player, arg, targetArg)
		end
		return false, "InvalidPocketAction"
	end
	-- Settle the pocket before ProfileStore saves the profile for the last time (whichever PlayerRemoving runs first)
	if profileStoreService and profileStoreService.OnBeforeRelease then
		profileStoreService:OnBeforeRelease(function(player: Player)
			self:OnLeaveShift(player)
		end)
	end
	Players.PlayerAdded:Connect(function(player: Player)
		player:SetAttribute("MaxPocketSlots", ConsumablesConfig.Pocket.BaseSlots)
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		player:SetAttribute("MaxPocketSlots", ConsumablesConfig.Pocket.BaseSlots)
	end
	game:BindToClose(function()
		shuttingDown = true
	end)
end

return PocketService
