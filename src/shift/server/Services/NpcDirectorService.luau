--!strict
--[[
	Moon Mart — Roaming Customer Shopping, 2-Lane Queueing & Horror Ghost Director Service
	- Fixes post-checkout exit so paid customers ALWAYS beep, take their items, and walk cleanly out of the store
	- Supports 2 independent Cashier lanes (Lane 1 X=14.60, Lane 2 X=21.00) with ordered Q1->Q2->Q3 queue advancement
	- Dynamically queries StoreDutyService for shuffled per-shift shelf product zones
	- Supports full cleanup via ResetForNewShift()
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.Shared
local CharacterDialogueConfig = require(Shared.Config.CharacterDialogueConfig)
local NpcsConfig = require(Shared.Config.NpcsConfig)
local ProductsConfig = require(Shared.Config.ProductsConfig)
local StoreNavigationGraph = require(Shared.Config.StoreNavigationGraph)
local Constants = require(Shared.Constants)
local ShiftClosingPolicy = require(Shared.ShiftClosingPolicy)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local StorePower = require(script.Parent.StorePower)
local CounterSurface = require(script.Parent.CounterSurface)
local GhostScares = require(script.Parent.GhostScares)
local NightPacing = require(script.Parent.NightPacing)

type NpcDefinition = Types.NpcDefinition
type ServiceRegistry = Types.ServiceRegistry
type TellChannel = Types.TellChannel
type ProductZoneDef = ProductsConfig.ProductZoneDef
type PickedProductItem = ProductsConfig.PickedProductItem
type CashierLaneDef = StoreNavigationGraph.CashierLaneDef

export type R6JointSet = {
	RootJoint: Motor6D,
	LeftShoulder: Motor6D,
	RightShoulder: Motor6D,
	LeftHip: Motor6D,
	RightHip: Motor6D,
}

export type ActiveNpcRecord = {
	RuntimeId: string,
	Definition: NpcDefinition,
	Model: Model?,
	Joints: R6JointSet?,
	ActiveTells: { TellChannel },
	State: "Approaching"
		| "Entering"
		| "WalkingToShelf"
		| "Browsing"
		| "PickingUp"
		| "WalkingToCounter"
		| "Queuing"
		| "Acting"
		| "WaitingMicrowave"
		| "WalkingToRestroom"
		| "InRestroom"
		| "Leaving"
		| "BreachChase",
	EncounterType: string?,
	DialogueKey: string?,
	TargetPlayer: Player?,
	DialogueOpenBy: Player?,
	RelicGhostStage: ("Ignoring" | "Farewell")?,
	RelicFakeOf: string?, -- docs/22 C2: this relic ghost wears the real visitor's shape (Special_Monk / Special_Manager)
	IgnorePlayer: Player?,
	RelicOutcomeReported: boolean?,
	Resolved: boolean?,
	CheckoutCompleted: boolean?,
	Path: { Vector3 },
	PathIndex: number,
	LastNodeId: string,
	WalkSpeed: number,
	WalkPhase: number,
	HoldingItem: boolean,
	HeldPropModel: Model?,
	CounterProps: { Model },
	PickedProducts: { PickedProductItem },
	CashierLane: number?,
	QueuePos: number?,
	ArrivalCallback: (() -> ())?,
	FaceLookAt: Vector3?,
	RequestedProductIds: { string }?,
	PendingStreetIn: { Vector3 }?,
	-- Counter scan + cash payment / change state (normal checkout)
	ScannedIndices: { [number]: boolean }?,
	ScanCompleted: boolean?,
	PaymentStage: ("Scanning" | "PostScanDialog" | "GrannyPreChange" | "CashPending" | "CashChange" | "CashUnderpaid")?,
	OrderTotalBaht: number?,
	CashReceivedBaht: number?,
	CashChangeDueBaht: number?,
	CashMistakesCount: number?,
	CashPropModel: Model?,
	WasWarmed: boolean?,
	RequireMicrowave: boolean?,
	-- Thai Prankster Ghost checkout twist state
	PrankKind: ("GrannyCoin" | "TrickKid" | "ColdMealLady")?,
	CursedItemIndex: number?,
	-- Rule-violation horror stare state (5s freeze + red eyes + tilted neck tracking)
	StareUntil: number?,
	RedLightFrozen: boolean?,
	StareTargetPlayer: Player?,
	StareTiltSign: number?,
	NeckJoint: Motor6D?,
	NeckBaseC0: CFrame?,
	NeckYaw: number?,
	NeckPitch: number?,
	NeckRoll: number?,
	NeckRecoverUntil: number?,
	RedEyeParts: { BasePart }?,
	RedEyeLight: PointLight?,
	RedEyeUiFrames: { { Frame: Frame, OrigColor: Color3 } }?,
	-- Pauseable wait timers & post-06:20 closing cap tracking
	WaitKind: ("NormalCheckout" | "ProductRequest" | "WaitingMicrowave" | "NameCall" | "RestroomRequest" | "RelicGhost" | "RelicCollector" | "RelicFarewell")?,
	WaitDeadline: number?,
	WaitSeqToken: number?,
	MealHolderPlayer: Player?,
	ClosingCapDeadline: number?,
	ClosingWalkoutPenalized: boolean?,
	ClosingWalkoutGraceUntil: number?,
}

local NpcDirectorService = {
	Name = "NpcDirectorService",
}

local ruleEngineService: any = nil
local shiftStateService: any = nil
local storeDutyService: any = nil
local profileStoreService: any = nil
local inventoryService: any = nil
local strikeService: any = nil
local ghostScareRegistry: ServiceRegistry? = nil
local activeNpcs: { [string]: ActiveNpcRecord } = {}
local laneQueues: { [number]: { ActiveNpcRecord } } = {
	[1] = {},
	[2] = {},
}

local relicSequenceToken = 0
local relicSequenceActive = false
local relicSequenceCompleted = false
local relicFirstSide: ("Ghost" | "Human")? = nil
local relicWave1Spawned = false
local relicWave2Spawned = false
local relicWave1At = 0
local relicWave2At = 0
local lastPrankGhostClock = 0

local CLOSING_CAP_WAIT_SECONDS = 10.0
local CLOSING_WALKOUT_GRACE_SECONDS = 3.2

local manualOpenByPlayer: { [Player]: boolean } = {}
local manualStateConnected = false
local closingCapReached = false
local redLightFrozen = false

type NpcWaitKind = "NormalCheckout" | "ProductRequest" | "WaitingMicrowave" | "NameCall" | "RestroomRequest" | "RelicGhost" | "RelicCollector" | "RelicFarewell"

local function isAliveParticipant(player: Player): boolean
	if not player.Parent then
		return false
	end
	if shiftStateService and shiftStateService.IsParticipant and not shiftStateService:IsParticipant(player) then
		return false
	end
	if strikeService and not strikeService:IsAlive(player) then
		return false
	end
	return true
end

local function clearRecordWait(rec: ActiveNpcRecord)
	rec.WaitKind = nil
	rec.WaitDeadline = nil
	rec.WaitSeqToken = nil
end

local function setRecordWait(rec: ActiveNpcRecord, kind: NpcWaitKind, seconds: number, seqToken: number?)
	rec.WaitKind = kind
	rec.WaitDeadline = os.clock() + seconds
	rec.WaitSeqToken = seqToken
end

local function computeManualPauseContext(): (boolean, boolean)
	local phase = if shiftStateService and shiftStateService.GetPhase then shiftStateService:GetPhase() else "ActiveShift"
	if phase ~= "ActiveShift" and phase ~= "PreShift" then
		table.clear(manualOpenByPlayer)
		return false, true
	end

	local anyManualOpen = false
	for plr in pairs(manualOpenByPlayer) do
		if not isAliveParticipant(plr) then
			manualOpenByPlayer[plr] = nil
		else
			anyManualOpen = true
		end
	end
	if not anyManualOpen then
		return false, true
	end

	local participants = if shiftStateService and shiftStateService.GetParticipants
		then shiftStateService:GetParticipants()
		else Players:GetPlayers()
	local hasAliveNonManualTeammate = false
	for _, plr in ipairs(participants) do
		if isAliveParticipant(plr) and not manualOpenByPlayer[plr] then
			hasAliveNonManualTeammate = true
			break
		end
	end
	return true, hasAliveNonManualTeammate
end

local function isRecordFrozenByManual(
	rec: ActiveNpcRecord,
	anyManualOpen: boolean,
	hasAliveNonManualTeammate: boolean
): boolean
	if not anyManualOpen then
		return false
	end
	if rec.DialogueOpenBy and manualOpenByPlayer[rec.DialogueOpenBy] == true then
		return true
	end
	if rec.TargetPlayer and manualOpenByPlayer[rec.TargetPlayer] == true then
		return true
	end
	if rec.IgnorePlayer and manualOpenByPlayer[rec.IgnorePlayer] == true then
		return true
	end
	if rec.MealHolderPlayer and manualOpenByPlayer[rec.MealHolderPlayer] == true then
		return true
	end
	if not hasAliveNonManualTeammate then
		return true
	end
	return false
end

local function pickCharDialogue(npcId: string, category: string, fallbackKey: string): string
	return CharacterDialogueConfig.PickLine(npcId, category) or fallbackKey
end

local function isClosing(): boolean
	return workspace:GetAttribute("ShiftClosing") == true
end

local function isNpcSpawningClosed(): boolean
	return workspace:GetAttribute("NpcSpawningClosed") == true or isClosing()
end

local function remainingShiftSeconds(): number
	if not shiftStateService then
		return 270
	end
	if shiftStateService.GetDifficulty and shiftStateService:GetDifficulty() == "Endless" then
		return 270
	end
	local hr = if shiftStateService.GetCurrentHour then shiftStateService:GetCurrentHour() else 3
	local prog = if shiftStateService.GetHourProgress then shiftStateService:GetHourProgress() else 0
	local hoursLeft = math.max(0, (Constants.ShiftEndHour - hr) - prog)
	return hoursLeft * Constants.RealSecondsPerHour
end

local DOOR_CHIME_POS = Vector3.new(27.0, 6.5, 30.0)

-- Street routes (docs/07 §10, 2026-11-27). Front-door NPCs walk out of the black edge fade along one of 3 roads,
-- cross the lot to OutsideSpawn and, when done, leave by an independently random road:
-- main road south, main road north (X 60..80), or the T-junction side road east (X 80..110, Z -12..12).
-- Route ends sit behind the solid black curtain (Z ±80, X 120), so NPCs appear from / vanish into the dark.
-- Leaving uses the west lane (X 63.5) and Z 4 on the side road; arriving uses X 66.5 and Z 7. Both stay clear
-- of the utility pole at (59.5, 26).
local LEAVE_STREET_ROUTES: { { Vector3 } } = {
	{ Vector3.new(46.0, 3.0, 31.0), Vector3.new(63.5, 3.0, 33.0), Vector3.new(63.5, 3.0, 88.0) },
	{ Vector3.new(46.0, 3.0, 31.0), Vector3.new(63.5, 3.0, 33.0), Vector3.new(71.0, 3.0, 4.0), Vector3.new(124.0, 3.0, 4.0) },
	{ Vector3.new(46.0, 3.0, 31.0), Vector3.new(63.5, 3.0, 33.0), Vector3.new(63.5, 3.0, -88.0) },
}
-- Arrival routes start in the dark; OutsideSpawn is appended at runtime (see SpawnNpc / SetRecordPath).
local ARRIVE_STREET_ROUTES: { { Vector3 } } = {
	{ Vector3.new(66.5, 3.0, 88.0), Vector3.new(66.5, 3.0, 35.0), Vector3.new(46.0, 3.0, 31.0) },
	{ Vector3.new(124.0, 3.0, 7.0), Vector3.new(66.5, 3.0, 7.0), Vector3.new(66.5, 3.0, 33.0), Vector3.new(46.0, 3.0, 31.0) },
	{ Vector3.new(66.5, 3.0, -88.0), Vector3.new(66.5, 3.0, 33.0), Vector3.new(46.0, 3.0, 31.0) },
}

local NPC_PALETTES: { [string]: { Skin: Color3, Shirt: Color3, Pants: Color3 } } = {
	Normal_OfficeWorker = {
		Skin = Color3.fromRGB(228, 190, 158),
		Shirt = Color3.fromRGB(224, 228, 236),
		Pants = Color3.fromRGB(36, 44, 62),
	},
	Normal_CollegeStudent = {
		Skin = Color3.fromRGB(220, 180, 148),
		Shirt = Color3.fromRGB(64, 122, 114),
		Pants = Color3.fromRGB(44, 46, 54),
	},
	Normal_TaxiDriver = {
		Skin = Color3.fromRGB(205, 165, 132),
		Shirt = Color3.fromRGB(212, 164, 54),
		Pants = Color3.fromRGB(38, 40, 46),
	},
	Normal_NightTeen = {
		Skin = Color3.fromRGB(232, 194, 162),
		Shirt = Color3.fromRGB(136, 48, 60),
		Pants = Color3.fromRGB(32, 34, 40),
	},
	Normal_Auntie = {
		Skin = Color3.fromRGB(212, 174, 142),
		Shirt = Color3.fromRGB(162, 118, 172),
		Pants = Color3.fromRGB(68, 56, 50),
	},
	Normal_DeliveryRider = {
		Skin = Color3.fromRGB(218, 178, 146),
		Shirt = Color3.fromRGB(44, 152, 88),
		Pants = Color3.fromRGB(34, 38, 42),
	},
	Special_Monk = {
		Skin = Color3.fromRGB(218, 178, 144),
		Shirt = Color3.fromRGB(214, 128, 30),
		Pants = Color3.fromRGB(192, 108, 22),
	},
	Special_Manager = {
		Skin = Color3.fromRGB(224, 188, 156),
		Shirt = Color3.fromRGB(42, 48, 62),
		Pants = Color3.fromRGB(30, 34, 44),
	},
	Ghost_RelicSeeker = {
		Skin = Color3.fromRGB(145, 152, 168),
		Shirt = Color3.fromRGB(24, 24, 30),
		Pants = Color3.fromRGB(18, 18, 24),
	},
	PrankGhost_GrannyCoin = {
		Skin = Color3.fromRGB(172, 176, 182),
		Shirt = Color3.fromRGB(152, 146, 134),
		Pants = Color3.fromRGB(48, 34, 36),
	},
	PrankGhost_TrickKid = {
		Skin = Color3.fromRGB(178, 184, 192),
		Shirt = Color3.fromRGB(186, 184, 174),
		Pants = Color3.fromRGB(36, 40, 52),
	},
	PrankGhost_ColdMealLady = {
		Skin = Color3.fromRGB(168, 176, 188),
		Shirt = Color3.fromRGB(168, 142, 82),
		Pants = Color3.fromRGB(44, 62, 66),
	},
}

local ROOT_BASE_C0 = CFrame.new(0, 0, 0)
local L_SHOULDER_BASE_C0 = CFrame.new(-1.5, 0.5, 0)
local R_SHOULDER_BASE_C0 = CFrame.new(1.5, 0.5, 0)
local L_HIP_BASE_C0 = CFrame.new(-0.5, -1.0, 0)
local R_HIP_BASE_C0 = CFrame.new(0.5, -1.0, 0)

local function isInsideCounter(player: Player): boolean
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not root then
		return false
	end
	local pos = root.Position
	local b = Constants.CounterBounds
	return pos.X >= b.MinX and pos.X <= b.MaxX and pos.Z >= b.MinZ and pos.Z <= b.MaxZ
end

local function anyPlayerAtCounter(): boolean
	for _, p in ipairs(Players:GetPlayers()) do
		if isInsideCounter(p) then
			return true
		end
	end
	return false
end

local function makeMotor6D(name: string, part0: BasePart, part1: BasePart, c0: CFrame, c1: CFrame, parent: Instance): Motor6D
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = c0
	m.C1 = c1
	m.Parent = parent
	return m
end

local function createFallbackR6Model(def: NpcDefinition, runtimeId: string): (Model, R6JointSet)
	local mdl = Instance.new("Model")
	mdl.Name = `{def.Id}_{string.sub(runtimeId, 1, 6)}`

	local isGhost = def.Archetype == "NormalGhost" or def.Archetype == "SpecialGhost"
	local palette = NPC_PALETTES[def.Id]
	local skinColor = if isGhost
		then Color3.fromRGB(165, 175, 190)
		elseif palette then palette.Skin
		else Color3.fromRGB(224, 185, 152)
	local shirtColor = if isGhost
		then Color3.fromRGB(35, 38, 45)
		elseif palette then palette.Shirt
		else Color3.fromRGB(55, 85, 130)
	local pantsColor = if isGhost
		then Color3.fromRGB(26, 28, 34)
		elseif palette then palette.Pants
		else Color3.fromRGB(38, 42, 50)

	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(2, 2, 1)
	hrp.Transparency = 1
	hrp.Anchored = true
	hrp.CanCollide = false
	hrp.Parent = mdl

	local torso = Instance.new("Part")
	torso.Name = "Torso"
	torso.Size = Vector3.new(2, 2, 1)
	torso.Color = shirtColor
	torso.Anchored = false
	torso.CanCollide = false
	torso.Massless = true
	torso.Parent = mdl

	local function attachTorsoAccent(accName: string, sz: Vector3, col: Color3, offsetCF: CFrame, mat: Enum.Material?)
		local acc = Instance.new("Part")
		acc.Name = accName
		acc.Size = sz
		acc.Color = col
		acc.Material = mat or Enum.Material.Fabric
		acc.Anchored = false
		acc.CanCollide = false
		acc.Massless = true
		acc.Parent = mdl
		local w = Instance.new("Weld")
		w.Part0 = torso
		w.Part1 = acc
		w.C0 = offsetCF
		w.Parent = torso
	end
	if def.Id == "Special_Monk" then
		attachTorsoAccent("MonkSash", Vector3.new(2.08, 1.35, 1.08), Color3.fromRGB(232, 146, 36), CFrame.new(0, 0.25, 0) * CFrame.Angles(0, 0, math.rad(-14)), Enum.Material.Fabric)
	elseif def.Id == "Special_Manager" then
		attachTorsoAccent("ManagerTie", Vector3.new(0.24, 1.12, 0.08), Color3.fromRGB(168, 36, 42), CFrame.new(0, 0.2, -0.53), Enum.Material.Fabric)
	elseif def.Id == "Ghost_RelicSeeker" then
		attachTorsoAccent("ShroudCollar", Vector3.new(2.14, 0.45, 1.14), Color3.fromRGB(16, 16, 22), CFrame.new(0, 0.78, 0), Enum.Material.Fabric)
	end

	local head = Instance.new("Part")
	head.Name = "Head"
	head.Size = Vector3.new(1.2, 1.2, 1.2)
	head.Color = skinColor
	head.Anchored = false
	head.CanCollide = false
	head.Massless = true
	head.Parent = mdl

	local faceGui = Instance.new("SurfaceGui")
	faceGui.Name = "CustomerFaceGui"
	faceGui.Face = Enum.NormalId.Front
	faceGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	faceGui.PixelsPerStud = 100
	faceGui.Parent = head

	local inkCol = if isGhost then Color3.fromRGB(22, 18, 28) else Color3.fromRGB(28, 30, 36)
	for _, eyeX in ipairs({ 0.28, 0.72 }) do
		local eye = Instance.new("Frame")
		eye.AnchorPoint = Vector2.new(0.5, 0.5)
		eye.Position = UDim2.fromScale(eyeX, 0.4)
		eye.Size = if isGhost then UDim2.fromScale(0.16, 0.22) else UDim2.fromScale(0.12, 0.16)
		eye.BackgroundColor3 = inkCol
		eye.BorderSizePixel = 0
		eye.Parent = faceGui
		local ec = Instance.new("UICorner")
		ec.CornerRadius = UDim.new(1, 0)
		ec.Parent = eye
		if isGhost then
			local pupil = Instance.new("Frame")
			pupil.AnchorPoint = Vector2.new(0.5, 0.5)
			pupil.Position = UDim2.fromScale(0.5, 0.5)
			pupil.Size = UDim2.fromScale(0.28, 0.28)
			pupil.BackgroundColor3 = Color3.fromRGB(235, 240, 255)
			pupil.BorderSizePixel = 0
			pupil.Parent = eye
			local pc = Instance.new("UICorner")
			pc.CornerRadius = UDim.new(1, 0)
			pc.Parent = pupil
		end
	end

	local mouth = Instance.new("TextLabel")
	mouth.AnchorPoint = Vector2.new(0.5, 0.5)
	mouth.Position = UDim2.fromScale(0.5, 0.72)
	mouth.Size = UDim2.fromScale(0.45, 0.25)
	mouth.BackgroundTransparency = 1
	mouth.Font = Enum.Font.GothamBold
	mouth.TextScaled = true
	mouth.TextColor3 = inkCol
	mouth.Text = if isGhost then "◡" else "︶"
	mouth.Rotation = if isGhost then 0 else 180
	mouth.Parent = faceGui

	local lookAtt = Instance.new("Attachment")
	lookAtt.Name = Constants.Attachments.LookTarget
	lookAtt.Parent = head

	local function makeLimb(name: string, col: Color3): Part
		local limb = Instance.new("Part")
		limb.Name = name
		limb.Size = Vector3.new(1, 2, 1)
		limb.Color = col
		limb.Anchored = false
		limb.CanCollide = false
		limb.Massless = true
		limb.Parent = mdl
		return limb
	end

	local leftArm = makeLimb("Left Arm", skinColor)
	local rightArm = makeLimb("Right Arm", skinColor)
	local leftLeg = makeLimb("Left Leg", pantsColor)
	local rightLeg = makeLimb("Right Leg", pantsColor)

	local gripAtt = Instance.new("Attachment")
	gripAtt.Name = Constants.Attachments.RightGripAttachment
	gripAtt.Position = Vector3.new(0, -1.0, -0.35)
	gripAtt.Parent = rightArm

	local rootJoint = makeMotor6D("RootJoint", hrp, torso, ROOT_BASE_C0, CFrame.new(), hrp)
	makeMotor6D("Neck", torso, head, CFrame.new(0, 1.0, 0), CFrame.new(0, -0.6, 0), torso)
	local leftShoulder = makeMotor6D("LeftShoulder", torso, leftArm, L_SHOULDER_BASE_C0, CFrame.new(0, 0.5, 0), torso)
	local rightShoulder = makeMotor6D("RightShoulder", torso, rightArm, R_SHOULDER_BASE_C0, CFrame.new(0, 0.5, 0), torso)
	local leftHip = makeMotor6D("LeftHip", torso, leftLeg, L_HIP_BASE_C0, CFrame.new(0, 1.0, 0), torso)
	local rightHip = makeMotor6D("RightHip", torso, rightLeg, R_HIP_BASE_C0, CFrame.new(0, 1.0, 0), torso)

	mdl.PrimaryPart = hrp
	local joints: R6JointSet = {
		RootJoint = rootJoint,
		LeftShoulder = leftShoulder,
		RightShoulder = rightShoulder,
		LeftHip = leftHip,
		RightHip = rightHip,
	}
	return mdl, joints
end

local function computeModelWorldAABB(model: Model): (Vector3, Vector3)
	local minV = Vector3.new(math.huge, math.huge, math.huge)
	local maxV = Vector3.new(-math.huge, -math.huge, -math.huge)
	local found = false
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") and d.Size.Magnitude > 0.04 and d.Transparency < 0.99 then
			found = true
			local cf = d.CFrame
			local hs = d.Size * 0.5
			local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
			local ex = math.abs(r.X) * hs.X + math.abs(u.X) * hs.Y + math.abs(l.X) * hs.Z
			local ey = math.abs(r.Y) * hs.X + math.abs(u.Y) * hs.Y + math.abs(l.Y) * hs.Z
			local ez = math.abs(r.Z) * hs.X + math.abs(u.Z) * hs.Y + math.abs(l.Z) * hs.Z
			local ext = Vector3.new(ex, ey, ez)
			minV = minV:Min(cf.Position - ext)
			maxV = maxV:Max(cf.Position + ext)
		end
	end
	if not found then
		local cf, sz = model:GetBoundingBox()
		return cf.Position - sz * 0.5, cf.Position + sz * 0.5
	end
	return minV, maxV
end

local function getProductTemplate(templateName: string): Model?
	local templates = ServerStorage:FindFirstChild("AssetTemplates")
	local products = if templates then templates:FindFirstChild("Products") else nil
	local tpl = if products then products:FindFirstChild(templateName) else nil
	return if tpl and tpl:IsA("Model") then tpl else nil
end

local function attachProductToHand(npcModel: Model?, templateName: string): Model?
	if not npcModel then
		return nil
	end
	local rightArm = npcModel:FindFirstChild("Right Arm")
	if not rightArm or not rightArm:IsA("BasePart") then
		return nil
	end
	local tpl = getProductTemplate(templateName)
	if not tpl then
		return nil
	end

	local clone = tpl:Clone()
	clone.Name = "HeldProductProp"
	local origRot = tpl:GetPivot().Rotation
	clone:PivotTo(CFrame.new(0, 0, 0) * origRot)
	local minV, maxV = computeModelWorldAABB(clone)
	local sz = maxV - minV
	local maxAxis = math.max(sz.X, sz.Y, sz.Z)
	if maxAxis > 0.85 then
		clone:ScaleTo(clone:GetScale() * (0.85 / maxAxis))
	end

	local parts: { BasePart } = {}
	local rootPart: BasePart? = nil
	local bestVol = -1
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.Massless = true
			d.CastShadow = false
			table.insert(parts, d)
			local vol = d.Size.X * d.Size.Y * d.Size.Z
			if vol > bestVol then
				bestVol = vol
				rootPart = d
			end
		end
	end
	if not rootPart then
		clone:Destroy()
		return nil
	end
	clone.PrimaryPart = clone.PrimaryPart or rootPart

	for _, p in ipairs(parts) do
		if p ~= rootPart then
			local w = Instance.new("WeldConstraint")
			w.Part0 = rootPart
			w.Part1 = p
			w.Parent = rootPart
		end
	end

	-- Held in front of the hand, upright and facing the way the NPC faces. (Centring it on the grip point buried half
	-- of it inside the arm block, which showed as a black square on the arm, 2026-11-26.)
	local npcRoot = npcModel.PrimaryPart
	local facing = if npcRoot then npcRoot.CFrame.Rotation else rightArm.CFrame.Rotation
	local boxMin, boxMax = computeModelWorldAABB(clone) -- still at the origin with origRot
	local centreOffset = (boxMin + boxMax) * 0.5
	local ext = boxMax - boxMin
	local halfDepth = math.max(ext.X, ext.Z) * 0.5
	local handPos = rightArm.Position - facing.UpVector * 0.72
	local centre = handPos + facing.LookVector * (0.5 + halfDepth - 0.12)
	clone:PivotTo(CFrame.new(centre - facing:VectorToWorldSpace(centreOffset)) * facing * origRot)

	local handWeld = Instance.new("WeldConstraint")
	handWeld.Part0 = rightArm
	handWeld.Part1 = rootPart
	handWeld.Parent = rootPart

	clone.Parent = npcModel
	return clone
end

local function placeProductOnCounter(templateName: string, dropPos: Vector3): Model?
	local tpl = getProductTemplate(templateName)
	if not tpl then
		return nil
	end
	local store = workspace:FindFirstChild("MoonMartGreybox")
	local props = store and store:FindFirstChild("InteriorProps")
	dropPos = CounterSurface.Resolve(props and props:FindFirstChild("CashierCounter_Station"), dropPos)
	local clone = tpl:Clone()
	clone.Name = `CounterProduct_{templateName}`
	local origRot = tpl:GetPivot().Rotation
	local yaw = math.rad(math.random(-18, 18))
	clone:PivotTo(CFrame.new(dropPos) * CFrame.Angles(0, yaw, 0) * origRot)

	local minV, maxV = computeModelWorldAABB(clone)
	local sz = maxV - minV
	local maxAxis = math.max(sz.X, sz.Y, sz.Z)
	if maxAxis > 0.95 then
		clone:ScaleTo(clone:GetScale() * (0.95 / maxAxis))
		minV, maxV = computeModelWorldAABB(clone)
	end

	local centerX = (minV.X + maxV.X) * 0.5
	local centerZ = (minV.Z + maxV.Z) * 0.5
	local offset = Vector3.new(dropPos.X - centerX, dropPos.Y - minV.Y, dropPos.Z - centerZ)
	clone:PivotTo(clone:GetPivot() + offset)

	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = true
			d.CastShadow = true
		end
	end
	clone.Parent = workspace
	return clone
end

local VALID_CASH_DENOMS: { [number]: boolean } = {
	[1] = true,
	[2] = true,
	[5] = true,
	[10] = true,
	[20] = true,
	[50] = true,
	[100] = true,
	[500] = true,
	[1000] = true,
}

local function isNightmareMode(): boolean
	if workspace:GetAttribute("ForceNightmareCashMode") == true then
		return true
	end
	return shiftStateService ~= nil and shiftStateService.GetDifficulty ~= nil and shiftStateService:GetDifficulty() == "Nightmare"
end

local function isChangeModeEnabled(): boolean
	if workspace:GetAttribute("ForceCashChangeMode") == true then
		return true
	end
	if isNightmareMode() then
		return true
	end
	if shiftStateService then
		if shiftStateService.GetPartySize and shiftStateService:GetPartySize() > 1 then
			return true
		end
		if shiftStateService.GetParticipants and #shiftStateService:GetParticipants() > 1 then
			return true
		end
	end
	return #Players:GetPlayers() > 1
end

local function roundUpMultiple(value: number, step: number): number
	return math.ceil((value + 0.001) / step) * step
end

local function pickOverpaidCashAmount(totalBaht: number): number
	local candidates: { number } = {}
	if totalBaht < 20 then
		candidates = { 20, 50, 100 }
	elseif totalBaht < 50 then
		candidates = { 50, 100 }
	elseif totalBaht < 100 then
		candidates = { roundUpMultiple(totalBaht, 50), 100, 100, 500 }
	elseif totalBaht < 500 then
		candidates = { roundUpMultiple(totalBaht, 100), 500, 1000 }
	else
		candidates = { roundUpMultiple(totalBaht, 100), roundUpMultiple(totalBaht, 500), 1000, totalBaht + 100 }
	end
	local valid: { number } = {}
	for _, c in ipairs(candidates) do
		if c > totalBaht then
			table.insert(valid, c)
		end
	end
	if #valid == 0 then
		return totalBaht + 20
	end
	return valid[math.random(1, #valid)]
end

-- PrankGhost_GrannyCoin ALWAYS guarantees 1 <= (Received - Total) <= 20 so giving ฿1 coins is fun, never tedious.
local function pickGrannyOverpaidAmount(totalBaht: number): number
	local niceCandidates: { number } = {}
	for _, step in ipairs({ 5, 10, 20, 50, 100 }) do
		local up = roundUpMultiple(totalBaht, step)
		local diff = up - totalBaht
		if diff >= 1 and diff <= 20 then
			table.insert(niceCandidates, up)
		end
	end
	if #niceCandidates > 0 and math.random() < 0.65 then
		return niceCandidates[math.random(1, #niceCandidates)]
	end
	return totalBaht + math.random(3, 18)
end

local function generateCustomerCashOffer(totalBaht: number): number
	if totalBaht <= 0 then
		return 0
	end
	local forced = workspace:GetAttribute("DebugCashOfferKind")
	if forced == "Exact" then
		return totalBaht
	elseif forced == "Overpaid" then
		return pickOverpaidCashAmount(totalBaht)
	elseif forced == "Underpaid" and totalBaht >= 15 then
		local shorts = { 5, 10, 20 }
		return math.max(5, totalBaht - shorts[math.random(1, #shorts)])
	end

	local r = math.random()
	if r < 0.35 then
		return totalBaht
	elseif r < 0.82 or totalBaht < 15 then
		return pickOverpaidCashAmount(totalBaht)
	else
		local shorts = { 5, 10, 20 }
		return math.max(5, totalBaht - shorts[math.random(1, #shorts)])
	end
end

local function placeCustomerCashOnCounter(laneDef: any, amountBaht: number): Model?
	if amountBaht <= 0 then
		return nil
	end
	local dropPos = laneDef.DropPos + Vector3.new(0, 0, -0.58)
	local store = workspace:FindFirstChild("MoonMartGreybox")
	local props = store and store:FindFirstChild("InteriorProps")
	dropPos = CounterSurface.Resolve(props and props:FindFirstChild("CashierCounter_Station"), dropPos)

	local m = Instance.new("Model")
	m.Name = "CustomerCashOffer"

	local noteColor = if amountBaht >= 1000
		then Color3.fromRGB(178, 158, 126)
		elseif amountBaht >= 500 then Color3.fromRGB(138, 76, 174)
		elseif amountBaht >= 100 then Color3.fromRGB(198, 56, 62)
		elseif amountBaht >= 50 then Color3.fromRGB(58, 134, 212)
		elseif amountBaht >= 20 then Color3.fromRGB(64, 162, 86)
		else Color3.fromRGB(214, 186, 98)

	local billCount = if amountBaht >= 20 then math.clamp(math.ceil(amountBaht / 200), 1, 3) else 0
	for i = 1, billCount do
		local bill = Instance.new("Part")
		bill.Name = `CustomerNote_{i}`
		bill.Size = Vector3.new(0.46, 0.014, 0.24)
		bill.Color = noteColor
		bill.Material = Enum.Material.SmoothPlastic
		bill.Anchored = true
		bill.CanCollide = false
		bill.CanQuery = false
		bill.CFrame = CFrame.new(dropPos + Vector3.new(0, 0.008 + (i - 1) * 0.015, 0))
			* CFrame.Angles(0, math.rad(-14 + i * 7), 0)
		bill.Parent = m
	end
	if billCount == 0 or (amountBaht % 20) > 0 then
		local coin = Instance.new("Part")
		coin.Name = "CustomerCoin"
		coin.Shape = Enum.PartType.Cylinder
		coin.Size = Vector3.new(0.022, 0.14, 0.14)
		coin.Color = Color3.fromRGB(222, 198, 118)
		coin.Material = Enum.Material.Metal
		coin.Anchored = true
		coin.CanCollide = false
		coin.CanQuery = false
		coin.CFrame = CFrame.new(dropPos + Vector3.new(0.22, 0.012, 0.04)) * CFrame.Angles(0, 0, math.rad(90))
		coin.Parent = m
	end
	m.Parent = workspace
	return m
end

local function getCounterItemOffset(index: number, count: number): Vector3
	if count <= 1 then
		return Vector3.new(0, 0, 0)
	elseif count == 2 then
		return if index == 1 then Vector3.new(-0.48, 0, -0.06) else Vector3.new(0.48, 0, 0.06)
	else
		if index == 1 then
			return Vector3.new(-0.58, 0, 0.20)
		elseif index == 2 then
			return Vector3.new(0.0, 0, -0.24)
		else
			return Vector3.new(0.58, 0, 0.20)
		end
	end
end

local function buildScannedItemsList(rec: ActiveNpcRecord): { PickedProductItem }
	local out: { PickedProductItem } = {}
	local map = rec.ScannedIndices
	if not map then
		return out
	end
	for i, item in ipairs(rec.PickedProducts) do
		if map[i] then
			table.insert(out, item)
		end
	end
	return out
end

local function clearRecordProps(rec: ActiveNpcRecord)
	if rec.HeldPropModel then
		rec.HeldPropModel:Destroy()
		rec.HeldPropModel = nil
	end
	rec.HoldingItem = false
	for _, prop in ipairs(rec.CounterProps) do
		if prop and prop.Parent then
			prop:Destroy()
		end
	end
	table.clear(rec.CounterProps)
	if rec.CashPropModel then
		rec.CashPropModel:Destroy()
		rec.CashPropModel = nil
	end
end

local function buildChoicesForEncounter(
	encounterType: string?,
	hasMicrowave: boolean?,
	waitingMeal: boolean?
): ({ { Id: string, LabelKey: string, Tone: string } }, string)
	if waitingMeal then
		return {
			{ Id = "GiveHotMeal", LabelKey = "prompt.give_hot_meal", Tone = "Safe" },
			{ Id = "Close", LabelKey = "prompt.meal_wait_close", Tone = "Neutral" },
		}, "prompt.meal_waiting_body"
	end
	if encounterType == "NameCall" then
		local replyChoice = { Id = "Reply", LabelKey = "prompt.reply", Tone = "Neutral" }
		local ignoreChoice = { Id = "Ignore", LabelKey = "prompt.ignore", Tone = "Neutral" }
		if math.random() < 0.5 then
			return { ignoreChoice, replyChoice }, "prompt.name_call_body"
		end
		return { replyChoice, ignoreChoice }, "prompt.name_call_body"
	elseif encounterType == "RestroomRequest" then
		return {
			{ Id = "Allow", LabelKey = "prompt.allow", Tone = "Safe" },
			{ Id = "Refuse", LabelKey = "prompt.refuse", Tone = "Danger" },
		}, "prompt.restroom_body"
	elseif encounterType == "ProductRequest" then
		local choices = {
			{ Id = "DeliverBasket", LabelKey = "prompt.deliver_basket", Tone = "Safe" },
		}
		if not isClosing() then
			table.insert(choices, { Id = "RefuseRequest", LabelKey = "prompt.refuse_request", Tone = "Danger" })
		end
		return choices, "prompt.product_request_body"
	elseif encounterType == "RelicGhost" then
		local giveChoice = { Id = "GiveRelic", LabelKey = "prompt.relic_give", Tone = "Neutral" }
		local refuseChoice = { Id = "RefuseRelic", LabelKey = "prompt.relic_refuse", Tone = "Neutral" }
		if math.random() < 0.5 then
			return { refuseChoice, giveChoice }, "prompt.relic_ghost_body"
		end
		return { giveChoice, refuseChoice }, "prompt.relic_ghost_body"
	elseif encounterType == "RelicCollector" then
		return {
			{ Id = "HandoverRelic", LabelKey = "prompt.relic_handover_holy", Tone = "Safe" },
			{ Id = "KeepRelic", LabelKey = "prompt.relic_keep", Tone = "Neutral" },
		}, "prompt.relic_monk_body"
	elseif hasMicrowave then
		return {
			{ Id = "AcceptHeat", LabelKey = "prompt.heat_microwave", Tone = "Safe" },
			{ Id = "Checkout", LabelKey = "prompt.checkout_no_heat", Tone = "Neutral" },
		}, "prompt.checkout_microwave"
	end
	return {
		{ Id = "Checkout", LabelKey = "prompt.checkout_scan", Tone = "Safe" },
		{ Id = "Polite", LabelKey = "prompt.checkout_polite", Tone = "Neutral" },
	}, "prompt.checkout_body_1"
end

local function alertPlayersWaitingAtCounter()
	for _, p in ipairs(Players:GetPlayers()) do
		if not isInsideCounter(p) then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(p, {
				MessageKey = "alert.customer_waiting_counter",
				Severity = "Info",
			})
		end
	end
end

local function poseJoints(rec: ActiveNpcRecord, swing: number, bob: number, reachForward: boolean)
	local joints = rec.Joints
	if not joints then
		return
	end
	joints.RootJoint.C0 = ROOT_BASE_C0 * CFrame.new(0, bob, 0)
	joints.LeftHip.C0 = L_HIP_BASE_C0 * CFrame.Angles(swing, 0, 0)
	joints.RightHip.C0 = R_HIP_BASE_C0 * CFrame.Angles(-swing, 0, 0)
	joints.LeftShoulder.C0 = L_SHOULDER_BASE_C0 * CFrame.Angles(-swing * 0.65, 0, 0)
	local rightPitch = if reachForward
		then math.rad(85)
		elseif rec.HoldingItem then math.rad(65)
		else (swing * 0.65)
	joints.RightShoulder.C0 = R_SHOULDER_BASE_C0 * CFrame.Angles(rightPitch, 0, 0)
end

local function syncCashierPromptForLane(laneIdx: number?)
	if not storeDutyService or not storeDutyService.SetCashierLaneReady or (laneIdx ~= 1 and laneIdx ~= 2) then
		return
	end
	local q = laneQueues[laneIdx]
	local head = if q then q[1] else nil
	local ready = head ~= nil
		and activeNpcs[head.RuntimeId] ~= nil
		and not head.Resolved
		and head.RelicGhostStage == nil
		and (head.State == "Acting" or head.State == "WaitingMicrowave")
	storeDutyService:SetCashierLaneReady(laneIdx, ready)
end

local STORE_INTERIOR_CENTER = Vector3.new(6, 3, 18)

local function isHumanCustomerRecord(rec: ActiveNpcRecord): boolean
	local arch = rec.Definition and rec.Definition.Archetype
	return arch == "NormalPerson" or arch == "SpecialPerson"
end

local function ensureNeckAndRedEyes(rec: ActiveNpcRecord)
	local mdl = rec.Model
	if not mdl or not mdl.Parent then
		return
	end
	if not rec.NeckJoint or not rec.NeckJoint.Parent then
		local neck = mdl:FindFirstChild("Neck", true)
		if neck and neck:IsA("Motor6D") then
			rec.NeckJoint = neck
			rec.NeckBaseC0 = neck.C0
			rec.NeckYaw = 0
			rec.NeckPitch = 0
			rec.NeckRoll = 0
		end
	end
	if rec.RedEyeParts then
		return
	end
	local head = mdl:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return
	end

	local eyeParts: { BasePart } = {}
	local eyeLight: PointLight? = nil
	for _, spec in ipairs({
		{ Name = "ViolationRedEye_L", Side = -1 },
		{ Name = "ViolationRedEye_R", Side = 1 },
	}) do
		local eye = Instance.new("Part")
		eye.Name = spec.Name
		eye.Shape = Enum.PartType.Block
		eye.Size = Vector3.new(0.145, 0.068, 0.13)
		eye.Color = Color3.fromRGB(220, 14, 20)
		eye.Material = Enum.Material.Neon
		eye.Transparency = 1
		eye.CanCollide = false
		eye.CanTouch = false
		eye.CanQuery = false
		eye.Massless = true
		eye.CastShadow = false
		-- Match sculpted R6 eye sockets (-Z front, ±0.195 lateral, +0.08 vertical) and protrude slightly for side profile
		eye.CFrame = head.CFrame
			* CFrame.new(spec.Side * 0.195, 0.08, -0.535)
			* CFrame.Angles(0, math.rad(-spec.Side * 10), math.rad(spec.Side * 12))
		eye.Parent = head
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = head
		weld.Part1 = eye
		weld.Parent = eye
		table.insert(eyeParts, eye)

		if spec.Side == -1 then
			local pl = Instance.new("PointLight")
			pl.Name = "ViolationEyeGlow"
			pl.Color = Color3.fromRGB(225, 18, 24)
			pl.Brightness = 0.85
			pl.Range = 3.6
			pl.Enabled = false
			pl.Parent = eye
			eyeLight = pl
		end
	end
	rec.RedEyeParts = eyeParts
	rec.RedEyeLight = eyeLight

	local uiFrames: { { Frame: Frame, OrigColor: Color3 } } = {}
	local faceGui = head:FindFirstChild("CustomerFaceGui")
	if faceGui then
		for _, ch in ipairs(faceGui:GetChildren()) do
			if ch:IsA("Frame") then
				table.insert(uiFrames, { Frame = ch, OrigColor = ch.BackgroundColor3 })
			end
		end
	end
	rec.RedEyeUiFrames = uiFrames
end

local function setRedEyesEnabled(rec: ActiveNpcRecord, enabled: boolean)
	if enabled then
		ensureNeckAndRedEyes(rec)
	end
	if rec.RedEyeParts then
		for _, p in ipairs(rec.RedEyeParts) do
			if p.Parent then
				p.Transparency = if enabled then 0 else 1
			end
		end
	end
	if rec.RedEyeLight and rec.RedEyeLight.Parent then
		rec.RedEyeLight.Enabled = enabled
	end
	if rec.RedEyeUiFrames then
		for _, entry in ipairs(rec.RedEyeUiFrames) do
			if entry.Frame.Parent then
				entry.Frame.BackgroundColor3 = if enabled then Color3.fromRGB(220, 14, 20) else entry.OrigColor
			end
		end
	end
end

local function findStareTargetHead(rec: ActiveNpcRecord, fromPos: Vector3): Vector3?
	local explicit = rec.StareTargetPlayer
	if explicit and explicit.Parent then
		local alive = not strikeService or strikeService:IsAlive(explicit)
		local char = explicit.Character
		local head = if char then char:FindFirstChild("Head") else nil
		if head and head:IsA("BasePart") and (alive or not strikeService) then
			return head.Position
		end
	end
	local bestPos: Vector3? = nil
	local bestDist = 110
	local list = if shiftStateService and shiftStateService.GetParticipants
		then shiftStateService:GetParticipants()
		else Players:GetPlayers()
	for _, plr in ipairs(list) do
		local alive = not strikeService or strikeService:IsAlive(plr)
		local char = plr.Character
		local head = if char then char:FindFirstChild("Head") else nil
		if alive and head and head:IsA("BasePart") then
			local d = (head.Position - fromPos).Magnitude
			if d < bestDist then
				bestDist = d
				bestPos = head.Position
			end
		end
	end
	return bestPos
end

local function decorateCursedCounterProp(prop: Model)
	prop:SetAttribute("PrankCursedItem", true)
	local cf, sz = prop:GetBoundingBox()
	-- Subtle red-barcode sticker strip on the front face + faint crimson outline so observant clerks spot it
	local barcode = Instance.new("Part")
	barcode.Name = "CursedRedBarcode"
	barcode.Size = Vector3.new(math.clamp(sz.X * 0.58, 0.14, 0.34), math.clamp(sz.Y * 0.22, 0.08, 0.16), 0.025)
	barcode.Color = Color3.fromRGB(224, 24, 34)
	barcode.Material = Enum.Material.Neon
	barcode.Anchored = true
	barcode.CanCollide = false
	barcode.CanTouch = false
	barcode.CanQuery = true
	barcode.CastShadow = false
	barcode.CFrame = cf * CFrame.new(0, 0.02, -(sz.Z * 0.5 + 0.015))
	barcode.Parent = prop

	local hl = Instance.new("Highlight")
	hl.Name = "CursedItemSubtleGlow"
	hl.FillColor = Color3.fromRGB(186, 18, 28)
	hl.FillTransparency = 0.86
	hl.OutlineColor = Color3.fromRGB(232, 34, 42)
	hl.OutlineTransparency = 0.32
	hl.DepthMode = Enum.HighlightDepthMode.Occluded
	hl.Parent = prop
end

local function isTrickKidAllCleanScanned(rec: ActiveNpcRecord): boolean
	if rec.PrankKind ~= "TrickKid" then
		return false
	end
	local map = rec.ScannedIndices
	if not map then
		return false
	end
	local cleanCount = 0
	for i = 1, #rec.PickedProducts do
		if i == rec.CursedItemIndex then
			if map[i] then
				return false
			end
		else
			cleanCount += 1
			if not map[i] then
				return false
			end
		end
	end
	return cleanCount > 0
end

local function placePickedProductsOnCounter(rec: ActiveNpcRecord, laneDef: CashierLaneDef): number
	for _, prop in ipairs(rec.CounterProps) do
		if prop and prop.Parent then
			prop:Destroy()
		end
	end
	table.clear(rec.CounterProps)

	local count = #rec.PickedProducts
	local orderTotal = 0
	for i, z in ipairs(rec.PickedProducts) do
		if i ~= rec.CursedItemIndex then
			orderTotal += z.PriceBaht
		end
		local offset = getCounterItemOffset(i, count)
		local prop = placeProductOnCounter(z.TemplateName, laneDef.DropPos + offset)
		if prop then
			prop:SetAttribute("CheckoutRuntimeId", rec.RuntimeId)
			prop:SetAttribute("CheckoutItemIndex", i)
			prop:SetAttribute("CheckoutLane", rec.CashierLane)
			prop:SetAttribute("CheckoutScanned", false)
			if rec.PrankKind == "TrickKid" and i == rec.CursedItemIndex then
				decorateCursedCounterProp(prop)
			end
			table.insert(rec.CounterProps, prop)
		end
	end

	rec.ScannedIndices = {}
	rec.ScanCompleted = count == 0
	rec.PaymentStage = if count == 0 then "CashPending" else "Scanning"
	rec.OrderTotalBaht = orderTotal
	rec.CashReceivedBaht = nil
	rec.CashChangeDueBaht = nil
	rec.CashMistakesCount = 0
	rec.WasWarmed = false
	return orderTotal
end

local function isCounterCheckoutFlow(rec: ActiveNpcRecord): boolean
	return rec.EncounterType == "NormalCheckout"
		or (rec.EncounterType == "ProductRequest" and rec.PaymentStage ~= nil)
end

local function promoteToCounterHead(selfObj: any, rec: ActiveNpcRecord, laneDef: CashierLaneDef)
	if not activeNpcs[rec.RuntimeId] then
		return
	end
	if rec.HeldPropModel then
		rec.HeldPropModel:Destroy()
		rec.HeldPropModel = nil
	end
	rec.HoldingItem = false

	if rec.EncounterType == "NormalCheckout" then
		local count = #rec.PickedProducts
		placePickedProductsOnCounter(rec, laneDef)

		local hasMicrowave = false
		for _, z in ipairs(rec.PickedProducts) do
			if z.NeedsMicrowave then
				hasMicrowave = true
				break
			end
		end
		rec.DialogueKey = pickCharDialogue(
			rec.Definition.Id,
			if hasMicrowave then "Microwave" else "Checkout",
			if hasMicrowave
				then "prompt.checkout_microwave"
				elseif math.random() < 0.5 then "prompt.checkout_item_1"
				else "prompt.checkout_item_2"
		)
		rec.State = "Acting"
		syncCashierPromptForLane(rec.CashierLane)
		if rec.PrankKind ~= nil then
			local gigglePitch = if rec.PrankKind == "TrickKid" then 1.24 elseif rec.PrankKind == "GrannyCoin" then 0.86 else 0.74
			Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
				CueId = "SfxPrankGhostGiggle",
				Position = laneDef.DropPos,
				Pitch = gigglePitch,
				Volume = 0.48,
			})
		end
		local expectedScanCount = if rec.PrankKind == "TrickKid" and rec.CursedItemIndex ~= nil
			then math.max(1, count - 1)
			else count
		if storeDutyService and storeDutyService.SetPosLaneScanProgress then
			storeDutyService:SetPosLaneScanProgress(rec.CashierLane, {}, expectedScanCount)
		elseif storeDutyService and storeDutyService.SetPosLaneOrder then
			storeDutyService:SetPosLaneOrder(rec.CashierLane, rec.PickedProducts, false)
		end

		if not anyPlayerAtCounter() then
			alertPlayersWaitingAtCounter()
		end

		setRecordWait(rec, "NormalCheckout", 60)
	elseif rec.EncounterType == "ProductRequest" then
		rec.DialogueKey = pickCharDialogue(rec.Definition.Id, "ProductRequest", "prompt.product_request_body")
		rec.State = "Acting"
		syncCashierPromptForLane(rec.CashierLane)
		if storeDutyService and storeDutyService.SetPosLaneOrder then
			storeDutyService:SetPosLaneOrder(rec.CashierLane, rec.PickedProducts, false)
		end

		if not anyPlayerAtCounter() then
			alertPlayersWaitingAtCounter()
		end

		setRecordWait(rec, "ProductRequest", 80)
	else
		rec.State = "Acting"
		syncCashierPromptForLane(rec.CashierLane)
		if rec.EncounterType == "NameCall" then
			setRecordWait(rec, "NameCall", 28)
		elseif rec.EncounterType == "RestroomRequest" then
			setRecordWait(rec, "RestroomRequest", 34)
		elseif rec.EncounterType == "RelicGhost" and rec.RelicGhostStage == nil then
			setRecordWait(rec, "RelicGhost", 65, relicSequenceToken)
		elseif rec.EncounterType == "RelicCollector" then
			setRecordWait(rec, "RelicCollector", 55, relicSequenceToken)
		end
		local busyWithOther = false
		if rec.TargetPlayer then
			for _, other in pairs(activeNpcs) do
				if other ~= rec and other.DialogueOpenBy == rec.TargetPlayer then
					busyWithOther = true
					break
				end
			end
		end
		if not busyWithOther and rec.TargetPlayer and rec.TargetPlayer.Parent and isInsideCounter(rec.TargetPlayer) then
			selfObj:OpenDialogueForPlayer(rec.TargetPlayer, rec)
		elseif not anyPlayerAtCounter() then
			alertPlayersWaitingAtCounter()
		end
	end
end

function NpcDirectorService:RemoveFromLaneQueue(rec: ActiveNpcRecord)
	local laneIdx = rec.CashierLane
	if not laneIdx then
		return
	end
	rec.CashierLane = nil
	rec.QueuePos = nil
	local q = laneQueues[laneIdx]
	if not q then
		syncCashierPromptForLane(laneIdx)
		return
	end
	local idx = table.find(q, rec)
	if not idx then
		syncCashierPromptForLane(laneIdx)
		return
	end
	table.remove(q, idx)
	syncCashierPromptForLane(laneIdx)

	local laneDef = StoreNavigationGraph.CashierLanes[laneIdx]
	if not laneDef then
		return
	end
	for newPos = idx, #q do
		local waitingRec = q[newPos]
		waitingRec.QueuePos = newPos
		local slot = laneDef.QueueSlots[math.clamp(newPos, 1, #laneDef.QueueSlots)]
		if activeNpcs[waitingRec.RuntimeId] and waitingRec.Model then
			local curPos = waitingRec.Model:GetPivot().Position
			local stepPath = StoreNavigationGraph.BuildPathToPosition(curPos, waitingRec.LastNodeId, slot.NodeId, slot.StandPos)
			waitingRec.LastNodeId = slot.NodeId
			waitingRec.State = "WalkingToCounter"
			self:SetRecordPath(waitingRec, stepPath, slot.LookAtPos, function()
				if not activeNpcs[waitingRec.RuntimeId] or waitingRec.CashierLane ~= laneIdx or waitingRec.State == "Leaving" or waitingRec.Resolved then
					return
				end
				if newPos == 1 then
					promoteToCounterHead(self, waitingRec, laneDef)
				else
					waitingRec.State = "Queuing"
				end
			end)
		end
	end
end

function NpcDirectorService:EnqueueRecordAtLane(rec: ActiveNpcRecord, preferredLane: number?): (CashierLaneDef, number)
	local c1 = #laneQueues[1]
	local c2 = #laneQueues[2]
	local chosenLane: number
	if preferredLane == 1 or preferredLane == 2 then
		chosenLane = preferredLane
	elseif c1 < c2 then
		chosenLane = 1
	elseif c2 < c1 then
		chosenLane = 2
	else
		chosenLane = if math.random() < 0.5 then 1 else 2
	end

	local q = laneQueues[chosenLane]
	table.insert(q, rec)
	local qPos = #q
	rec.CashierLane = chosenLane
	rec.QueuePos = qPos
	local laneDef = StoreNavigationGraph.CashierLanes[chosenLane]
	return laneDef, qPos
end

function NpcDirectorService:Init(registry: ServiceRegistry)
	ruleEngineService = registry.RuleEngineService
	shiftStateService = registry.ShiftStateService
	storeDutyService = registry.StoreDutyService
	profileStoreService = registry.ProfileStoreService
	inventoryService = registry.InventoryService
	strikeService = registry.StrikeService
	ghostScareRegistry = registry
end

function NpcDirectorService:Start()
	-- Special-ghost scares (docs/12 E): crying stockroom ghost, stockroom-door rule, scare dispatch
	if ghostScareRegistry then
		GhostScares.Start(ghostScareRegistry.ShiftStateService, ghostScareRegistry.RuleEngineService, ghostScareRegistry.StrikeService)
	end

	Remotes.GetEvent("Shift", "NpcPromptAction").OnServerEvent:Connect(function(player: Player, payload: unknown)
		if type(payload) ~= "table" then
			return
		end
		local data = payload :: { [string]: any }
		local runtimeId = tostring(data.RuntimeId or "")
		local choice = tostring(data.Choice or "")
		if string.sub(runtimeId, 1, 6) == "PHONE_" then
			if storeDutyService and storeDutyService.HandlePhoneDialogueChoice then
				storeDutyService:HandlePhoneDialogueChoice(player, runtimeId, choice)
			end
			return
		end
		if string.sub(runtimeId, 1, 9) == "DELIVERY_" then
			if storeDutyService and storeDutyService.HandleDeliveryDialogueChoice then
				storeDutyService:HandleDeliveryDialogueChoice(player, runtimeId, choice)
			end
			return
		end
		self:HandlePlayerChoice(player, runtimeId, choice)
	end)

	Remotes.GetEvent("Shift", "CounterCheckoutAction").OnServerEvent:Connect(function(player: Player, payload: unknown)
		if type(payload) ~= "table" then
			return
		end
		local data = payload :: { [string]: any }
		local action = tostring(data.Action or "")
		local runtimeId = tostring(data.RuntimeId or "")
		self:HandleCounterCheckoutAction(player, runtimeId, action, data)
	end)

	local function connectManualState(evt: RemoteEvent)
		if manualStateConnected then
			return
		end
		manualStateConnected = true
		evt.OnServerEvent:Connect(function(player: Player, payload: unknown)
			local openVal: boolean? = nil
			if type(payload) == "table" then
				local raw = (payload :: { [string]: any }).Open
				if type(raw) == "boolean" then
					openVal = raw
				end
			elseif type(payload) == "boolean" then
				openVal = payload
			end
			if openVal == nil then
				return
			end
			if openVal and isAliveParticipant(player) then
				manualOpenByPlayer[player] = true
			else
				manualOpenByPlayer[player] = nil
			end
		end)
	end

	local function watchManualStateRemote()
		local function tryBindInShift(shiftFolder: Instance)
			local existing = shiftFolder:FindFirstChild("ManualState")
			if existing and existing:IsA("RemoteEvent") then
				connectManualState(existing)
				return
			end
			local conn: RBXScriptConnection? = nil
			conn = shiftFolder.ChildAdded:Connect(function(child: Instance)
				if child.Name == "ManualState" and child:IsA("RemoteEvent") then
					if conn then
						conn:Disconnect()
						conn = nil
					end
					connectManualState(child)
				end
			end)
		end

		local root = ReplicatedStorage:FindFirstChild("MoonMartRemotes")
		local shiftFolder = if root then root:FindFirstChild("Shift") else nil
		if shiftFolder then
			tryBindInShift(shiftFolder)
			return
		end
		task.spawn(function()
			local ok, evt = pcall(function()
				return Remotes.GetEvent("Shift", "ManualState")
			end)
			if ok and evt and evt:IsA("RemoteEvent") then
				connectManualState(evt)
			end
		end)
	end

	watchManualStateRemote()

	Players.PlayerRemoving:Connect(function(player: Player)
		manualOpenByPlayer[player] = nil
		self:ReleasePlayer(player)
	end)

	RunService.Heartbeat:Connect(function(dt: number)
		self:StepActiveNpcs(math.min(dt, 0.1))
	end)

	-- Roaming customer spawner during active shift (00.00-03.00 ~0.2x calmer, 03.00+ ~0.5x)
	task.spawn(function()
		local lastSpawnTime = 0
		local shiftActiveStarted = false
		while true do
			if shiftStateService and shiftStateService:GetPhase() == "ActiveShift" and shiftStateService:GetMode() == "shift"
				and not isNpcSpawningClosed() and not redLightFrozen then
				local now = os.clock()
				if not shiftActiveStarted then
					shiftActiveStarted = true
					lastSpawnTime = now - 41
				end
				local curHour = if shiftStateService.GetCurrentHour then shiftStateService:GetCurrentHour() else 0

				-- Coupled random-delay Relic Ghost / Monk-or-Manager sequence after team obtains the Relic
				if not relicSequenceActive and not relicSequenceCompleted and storeDutyService and storeDutyService.GetSharedRelicCount and storeDutyService:GetSharedRelicCount() > 0 then
					self:NotifyRelicObtained()
				end
				if relicSequenceActive and not relicSequenceCompleted then
					if not relicWave1Spawned and relicWave1At > 0 and now >= relicWave1At then
						relicWave1Spawned = true
						if relicFirstSide == "Human" then
							self:SpawnRelicCollectorEncounter()
						else
							self:SpawnRelicGhostEncounter()
						end
					elseif relicWave1Spawned and not relicWave2Spawned and relicWave2At > 0 and now >= relicWave2At then
						relicWave2Spawned = true
						if storeDutyService and storeDutyService.GetSharedRelicCount and storeDutyService:GetSharedRelicCount() > 0 then
							if relicFirstSide == "Ghost" then
								self:SpawnRelicCollectorEncounter()
							else
								self:SpawnRelicGhostEncounter()
							end
						else
							relicSequenceCompleted = true
						end
					end
				end

				local spawnInterval = if curHour < 3 then 55 else 26
				local maxCheckout = if curHour < 3 then 2 else 3
				local checkoutCount = 0
				local totalCount = 0
				for _, rec in pairs(activeNpcs) do
					totalCount += 1
					if rec.EncounterType == "NormalCheckout" and rec.State ~= "Leaving" then
						checkoutCount += 1
					end
				end
				if checkoutCount < maxCheckout and totalCount < 5 and (now - lastSpawnTime) >= spawnInterval then
					lastSpawnTime = now
					self:SpawnCustomerVisit()
				end
			else
				shiftActiveStarted = false
				lastSpawnTime = 0
			end
			task.wait(3)
		end
	end)
end

function NpcDirectorService:SetRedLightFreeze(active: boolean)
	redLightFrozen = (active == true)
	local now = os.clock()
	if redLightFrozen then
		for _, rec in pairs(activeNpcs) do
			if rec.Model and rec.Model.Parent then
				if rec.DialogueOpenBy then
					local openP = rec.DialogueOpenBy
					rec.DialogueOpenBy = nil
					Remotes.GetEvent("Shift", "NpcPromptAction"):FireClient(openP, {
						Action = "ForceClose",
						RuntimeId = rec.RuntimeId,
					})
					Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(openP, {
						Action = "CloseCounter",
						RuntimeId = rec.RuntimeId,
					})
				end
				ensureNeckAndRedEyes(rec)
				rec.RedLightFrozen = true
				rec.StareUntil = math.huge
				rec.NeckRecoverUntil = nil
				rec.StareTargetPlayer = nil
				rec.StareTiltSign = if math.random() < 0.5 then -1 else 1
				setRedEyesEnabled(rec, true)
			end
		end
	else
		for _, rec in pairs(activeNpcs) do
			if rec.RedLightFrozen then
				rec.RedLightFrozen = nil
				rec.StareUntil = nil
				rec.StareTargetPlayer = nil
				rec.NeckRecoverUntil = now + 0.35
				setRedEyesEnabled(rec, false)
			end
		end
	end
end

function NpcDirectorService:TriggerViolationStare(offendingPlayer: Player?, durationSeconds: number?)
	if redLightFrozen then
		return
	end
	local duration = math.clamp(durationSeconds or 5.0, 1.0, 8.0)
	local now = os.clock()
	for _, rec in pairs(activeNpcs) do
		if isHumanCustomerRecord(rec) and rec.Model and rec.Model.Parent then
			local pos = rec.Model:GetPivot().Position
			-- React on all human customers in/near the store building or parking walkway
			if (pos - STORE_INTERIOR_CENTER).Magnitude <= 105 then
				ensureNeckAndRedEyes(rec)
				rec.StareUntil = now + duration
				rec.NeckRecoverUntil = nil
				rec.StareTargetPlayer = offendingPlayer
				rec.StareTiltSign = if math.random() < 0.5 then -1 else 1
				setRedEyesEnabled(rec, true)
			end
		end
	end
end

local onRelicVisitorOutcome: (selfObj: any, rec: ActiveNpcRecord, side: "Ghost" | "Human", gaveRelic: boolean) -> ()

function NpcDirectorService:StepActiveNpcs(dt: number)
	if dt <= 0 or dt ~= dt or dt == math.huge then
		return
	end
	local now = os.clock()
	local closing = isClosing()
	local storePowerOut = StorePower.IsOut()
	local anyManualOpen, hasAliveNonManualTeammate = computeManualPauseContext()

	local deadModelIds: { string } = {}
	local forceLeaveRecs: { ActiveNpcRecord } = {}
	local expiredCapRecs: { ActiveNpcRecord } = {}
	local expiredWaitRecs: { ActiveNpcRecord } = {}

	for runtimeId, rec in pairs(activeNpcs) do
		local mdl = rec.Model
		if not mdl or not mdl.Parent then
			table.insert(deadModelIds, runtimeId)
			continue
		end

		if rec.DialogueOpenBy ~= nil and not isAliveParticipant(rec.DialogueOpenBy) then
			rec.DialogueOpenBy = nil
		end
		if rec.MealHolderPlayer ~= nil and not isAliveParticipant(rec.MealHolderPlayer) then
			rec.MealHolderPlayer = nil
		end

		local frozenByManual = isRecordFrozenByManual(rec, anyManualOpen, hasAliveNonManualTeammate)
		local isStaring = rec.StareUntil ~= nil and now < (rec.StareUntil :: number)

		if closingCapReached and not rec.RedLightFrozen then
			if ShiftClosingPolicy.IsPendingCustomer(rec) then
				if rec.Resolved then
					table.insert(forceLeaveRecs, rec)
				else
					if rec.ClosingCapDeadline == nil then
						rec.ClosingCapDeadline = now + CLOSING_CAP_WAIT_SECONDS
					end
					if frozenByManual or isStaring then
						rec.ClosingCapDeadline = (rec.ClosingCapDeadline :: number) + dt
					elseif now >= (rec.ClosingCapDeadline :: number) then
						table.insert(expiredCapRecs, rec)
					end
				end
			else
				rec.ClosingCapDeadline = nil
				if rec.EncounterType ~= "NormalCheckout" and rec.EncounterType ~= "ProductRequest" then
					table.insert(deadModelIds, runtimeId)
					continue
				end
			end
		end

		if rec.WaitDeadline ~= nil and rec.WaitKind ~= nil then
			local kind = rec.WaitKind
			if rec.Resolved or rec.State == "Leaving" then
				clearRecordWait(rec)
			elseif (kind == "NormalCheckout" or kind == "ProductRequest" or kind == "WaitingMicrowave") and closing then
				clearRecordWait(rec)
			elseif kind == "ProductRequest" and rec.PaymentStage ~= nil then
				setRecordWait(rec, "NormalCheckout", 60)
			elseif kind == "NormalCheckout" and rec.State ~= "Acting" then
				clearRecordWait(rec)
			elseif kind == "WaitingMicrowave" and (rec.CheckoutCompleted or rec.State ~= "WaitingMicrowave") then
				clearRecordWait(rec)
			elseif kind == "RestroomRequest" and rec.State ~= "Acting" then
				if rec.State == "Queuing" then
					rec.WaitDeadline = (rec.WaitDeadline :: number) + dt
				else
					clearRecordWait(rec)
				end
			elseif kind == "RelicGhost" and rec.RelicGhostStage ~= nil then
				clearRecordWait(rec)
			else
				local pauseWait = frozenByManual or isStaring
				if kind ~= "RelicFarewell" and storePowerOut then
					pauseWait = true
				end
				if (kind == "NormalCheckout" or kind == "ProductRequest" or kind == "WaitingMicrowave" or kind == "RelicGhost" or kind == "RelicCollector")
					and rec.DialogueOpenBy ~= nil then
					pauseWait = true
				end
				if (kind == "RelicGhost" or kind == "RelicCollector") and rec.State == "Queuing" then
					pauseWait = true
				end
				if pauseWait then
					rec.WaitDeadline = (rec.WaitDeadline :: number) + dt
				elseif now >= (rec.WaitDeadline :: number) then
					table.insert(expiredWaitRecs, rec)
				end
			end
		end

		local primary = mdl.PrimaryPart
		if mdl and primary then
			if rec.StareUntil then
				if now < rec.StareUntil then
					poseJoints(rec, 0, 0, false)
					local neck = rec.NeckJoint
					local baseC0 = rec.NeckBaseC0
					local torso = mdl:FindFirstChild("Torso")
					if neck and baseC0 and torso and torso:IsA("BasePart") then
						local neckWorldPos = torso.CFrame * Vector3.new(0, 1.2, 0)
						local targetHeadPos = findStareTargetHead(rec, neckWorldPos)
						local wantYaw, wantPitch = 0, 0
						if targetHeadPos then
							local v = torso.CFrame:VectorToObjectSpace(targetHeadPos - neckWorldPos)
							local flat = math.sqrt(v.X * v.X + v.Z * v.Z)
							wantYaw = math.clamp(math.atan2(-v.X, -v.Z), -math.rad(95), math.rad(95))
							wantPitch = math.clamp(math.atan2(v.Y, math.max(flat, 0.01)), -math.rad(38), math.rad(38))
						end
						local wantRoll = (rec.StareTiltSign or 1) * math.rad(25)
						local maxStep = math.rad(360) * dt
						local curYaw = rec.NeckYaw or 0
						local curPitch = rec.NeckPitch or 0
						local curRoll = rec.NeckRoll or 0
						curYaw += math.clamp(wantYaw - curYaw, -maxStep, maxStep)
						curPitch += math.clamp(wantPitch - curPitch, -maxStep, maxStep)
						curRoll += math.clamp(wantRoll - curRoll, -maxStep, maxStep)
						rec.NeckYaw, rec.NeckPitch, rec.NeckRoll = curYaw, curPitch, curRoll
						neck.C0 = baseC0 * CFrame.Angles(0, curYaw, 0) * CFrame.Angles(curPitch, 0, curRoll)
					end
					continue
				else
					rec.StareUntil = nil
					rec.StareTargetPlayer = nil
					rec.NeckRecoverUntil = now + 0.35
					setRedEyesEnabled(rec, false)
				end
			end

			if rec.NeckRecoverUntil then
				local neck = rec.NeckJoint
				local baseC0 = rec.NeckBaseC0
				if now < rec.NeckRecoverUntil and neck and baseC0 then
					local alpha = math.clamp(dt * 12, 0, 1)
					local curYaw = (rec.NeckYaw or 0) * (1 - alpha)
					local curPitch = (rec.NeckPitch or 0) * (1 - alpha)
					local curRoll = (rec.NeckRoll or 0) * (1 - alpha)
					rec.NeckYaw, rec.NeckPitch, rec.NeckRoll = curYaw, curPitch, curRoll
					neck.C0 = baseC0 * CFrame.Angles(0, curYaw, 0) * CFrame.Angles(curPitch, 0, curRoll)
				else
					rec.NeckRecoverUntil = nil
					rec.NeckYaw, rec.NeckPitch, rec.NeckRoll = 0, 0, 0
					if neck and baseC0 then
						neck.C0 = baseC0
					end
				end
			end

			local curCF = mdl:GetPivot()
			local pos = curCF.Position
			if rec.PathIndex <= #rec.Path then
				local target = rec.Path[rec.PathIndex]
				local toTarget = Vector3.new(target.X - pos.X, 0, target.Z - pos.Z)
				local dist = toTarget.Magnitude
				local step = rec.WalkSpeed * dt

				local nextPos: Vector3
				local desiredCF = curCF
				if dist <= math.max(0.28, step) then
					nextPos = Vector3.new(target.X, 3.0, target.Z)
					rec.PathIndex += 1
					if dist > 0.05 then
						desiredCF = CFrame.lookAt(nextPos, nextPos + toTarget.Unit)
					else
						desiredCF = CFrame.new(nextPos) * curCF.Rotation
					end
				else
					local dir = toTarget.Unit
					nextPos = Vector3.new(pos.X + dir.X * step, 3.0, pos.Z + dir.Z * step)
					local targetLookCF = CFrame.lookAt(nextPos, nextPos + dir)
					desiredCF = (CFrame.new(nextPos) * curCF.Rotation):Lerp(targetLookCF, math.clamp(dt * 11, 0, 1))
				end

				mdl:PivotTo(desiredCF)
				rec.WalkPhase += dt * rec.WalkSpeed * 0.85
				local swing = math.sin(rec.WalkPhase) * 0.65
				local bob = math.abs(math.cos(rec.WalkPhase)) * 0.08
				poseJoints(rec, swing, bob, rec.State == "PickingUp")

				if rec.PathIndex > #rec.Path and rec.ArrivalCallback then
					local cb = rec.ArrivalCallback
					rec.ArrivalCallback = nil
					task.spawn(cb)
				end
			else
				if rec.FaceLookAt then
					local flatTarget = Vector3.new(rec.FaceLookAt.X, pos.Y, rec.FaceLookAt.Z)
					if (flatTarget - pos).Magnitude > 0.1 then
						local lookCF = CFrame.lookAt(pos, flatTarget)
						mdl:PivotTo(curCF:Lerp(lookCF, math.clamp(dt * 8, 0, 1)))
					end
				end
				poseJoints(rec, 0, 0, rec.State == "PickingUp")
			end
		end
	end

	for _, rid in ipairs(deadModelIds) do
		self:DespawnNpc(rid)
	end

	for _, rec in ipairs(forceLeaveRecs) do
		if activeNpcs[rec.RuntimeId] and rec.State ~= "Leaving" then
			self:StartLeaveStore(rec)
		end
	end

	for _, rec in ipairs(expiredCapRecs) do
		if activeNpcs[rec.RuntimeId] and ShiftClosingPolicy.IsPendingCustomer(rec) and not rec.Resolved and not rec.CheckoutCompleted then
			rec.ClosingCapDeadline = nil
			clearRecordWait(rec)
			if not rec.ClosingWalkoutPenalized then
				rec.ClosingWalkoutPenalized = true
				if storeDutyService and storeDutyService.RecordCashMistake then
					storeDutyService:RecordCashMistake(16)
				end
			end
			rec.ClosingWalkoutGraceUntil = os.clock() + CLOSING_WALKOUT_GRACE_SECONDS
			rec.DialogueOpenBy = nil
			Remotes.GetEvent("Shift", "NpcPromptAction"):FireAllClients({
				Action = "ForceClose",
				RuntimeId = rec.RuntimeId,
			})
			Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireAllClients({
				Action = "ForceClose",
				RuntimeId = rec.RuntimeId,
			})
			self:StartLeaveStore(rec)
		end
	end

	for _, rec in ipairs(expiredWaitRecs) do
		if activeNpcs[rec.RuntimeId] and not rec.Resolved and rec.State ~= "Leaving" then
			local kind = rec.WaitKind
			local waitSeq = rec.WaitSeqToken -- docs/22 C1: read before clearRecordWait wipes it (the relic checks below)
			clearRecordWait(rec)
			if kind == "NormalCheckout" then
				if not isClosing() and not rec.CheckoutCompleted and rec.DialogueOpenBy == nil and rec.State == "Acting"
					and os.clock() >= (rec.StareUntil or 0) then
					local lastProd = rec.PickedProducts[#rec.PickedProducts]
					if lastProd then
						rec.HeldPropModel = attachProductToHand(rec.Model, lastProd.TemplateName)
						rec.HoldingItem = rec.HeldPropModel ~= nil
					end
					self:StartLeaveStore(rec)
				end
			elseif kind == "ProductRequest" then
				if not isClosing() and rec.PaymentStage == nil and rec.State == "Acting" then
					rec.Resolved = true
					if ruleEngineService then
						local tp = rec.TargetPlayer or Players:GetPlayers()[1]
						if tp then
							ruleEngineService:ReportViolation("RULE_03", tp, rec.Model)
						end
					end
					Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
						MessageKey = "alert.product_request_failed",
						Severity = "Warning",
					})
					self:StartLeaveStore(rec)
				end
			elseif kind == "WaitingMicrowave" then
				if not isClosing() and not rec.CheckoutCompleted and rec.State == "WaitingMicrowave" then
					rec.Resolved = true
					if storeDutyService and storeDutyService.ClearCustomerMicrowaveOrder then
						storeDutyService:ClearCustomerMicrowaveOrder(rec.RuntimeId)
					end
					Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
						MessageKey = "meal.customer_gave_up",
						Severity = "Warning",
					})
					self:StartLeaveStore(rec)
				end
			elseif kind == "NameCall" then
				self:StartLeaveStore(rec)
			elseif kind == "RestroomRequest" then
				if rec.State == "Acting" then
					if ruleEngineService and rec.TargetPlayer and rec.TargetPlayer.Parent then
						ruleEngineService:ReportViolation("RULE_07", rec.TargetPlayer, rec.Model)
					end
					self:StartLeaveStore(rec)
				end
			elseif kind == "RelicGhost" then
				if rec.RelicGhostStage == nil and rec.DialogueOpenBy == nil and (waitSeq == nil or waitSeq == relicSequenceToken) then
					rec.Resolved = true
					onRelicVisitorOutcome(self, rec, "Ghost", false)
					self:StartLeaveStore(rec)
				end
			elseif kind == "RelicCollector" then
				if rec.DialogueOpenBy == nil and (waitSeq == nil or waitSeq == relicSequenceToken) then
					rec.Resolved = true
					onRelicVisitorOutcome(self, rec, "Human", false)
					self:StartLeaveStore(rec)
				end
			elseif kind == "RelicFarewell" then
				if waitSeq == relicSequenceToken then
					rec.Resolved = true
					local targetP = rec.DialogueOpenBy or rec.TargetPlayer
					rec.DialogueOpenBy = nil
					if targetP then
						Remotes.GetEvent("Shift", "NpcPromptAction"):FireClient(targetP, {
							Action = "ForceClose",
							RuntimeId = rec.RuntimeId,
						})
					end
					if storeDutyService and storeDutyService.RecordEventHandled then
						storeDutyService:RecordEventHandled()
					end
					onRelicVisitorOutcome(self, rec, "Ghost", false)
					self:StartLeaveStore(rec)
				end
			end
		end
	end
end

function NpcDirectorService:SetRecordPath(
	rec: ActiveNpcRecord,
	waypoints: { Vector3 },
	faceLookAt: Vector3?,
	arrivalCallback: (() -> ())?
)
	if rec.PendingStreetIn then
		local full = table.clone(rec.PendingStreetIn)
		rec.PendingStreetIn = nil
		for _, w in ipairs(waypoints) do
			table.insert(full, w)
		end
		waypoints = full
	end
	rec.Path = waypoints
	rec.PathIndex = 1
	rec.FaceLookAt = faceLookAt
	rec.ArrivalCallback = arrivalCallback
	if #waypoints == 0 and arrivalCallback then
		rec.ArrivalCallback = nil
		task.spawn(arrivalCallback)
	end
end

function NpcDirectorService:StartLeaveStore(rec: ActiveNpcRecord)
	if not activeNpcs[rec.RuntimeId] or rec.State == "Leaving" then
		return
	end
	rec.State = "Leaving"
	rec.Resolved = true
	rec.DialogueOpenBy = nil
	rec.MealHolderPlayer = nil
	rec.ClosingCapDeadline = nil
	if rec.Model then
		game:GetService("CollectionService"):RemoveTag(rec.Model, "MoonMartFetchRequest") -- docs/23 D
	end
	clearRecordWait(rec)
	rec.PendingStreetIn = nil

	-- Advance remaining queue in this NPC's cashier lane before leaving
	local leavingLane = rec.CashierLane
	local shouldClearPos = not rec.CheckoutCompleted
		and (rec.EncounterType == "NormalCheckout" or rec.EncounterType == "ProductRequest")
	self:RemoveFromLaneQueue(rec)
	if shouldClearPos and leavingLane and storeDutyService and storeDutyService.ClearPosLaneOrder then
		storeDutyService:ClearPosLaneOrder(leavingLane)
	end

	if storeDutyService and storeDutyService.ClearCustomerMicrowaveOrder then
		storeDutyService:ClearCustomerMicrowaveOrder(rec.RuntimeId)
	end

	for _, prop in ipairs(rec.CounterProps) do
		if prop and prop.Parent then
			prop:Destroy()
		end
	end
	table.clear(rec.CounterProps)
	if rec.CashPropModel then
		rec.CashPropModel:Destroy()
		rec.CashPropModel = nil
	end
	Remotes.GetEvent("Shift", "NpcPromptAction"):FireAllClients({
		Action = "ForceClose",
		RuntimeId = rec.RuntimeId,
	})
	if isCounterCheckoutFlow(rec) then
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireAllClients({
			Action = "ForceClose",
			RuntimeId = rec.RuntimeId,
		})
	end

	local curPos = if rec.Model then rec.Model:GetPivot().Position else StoreNavigationGraph.Nodes.FrontDoor
	if rec.LastNodeId == "OutsideSpawn" and curPos.X >= StoreNavigationGraph.Nodes.FrontDoor.X then
		rec.LastNodeId = "FrontDoor"
		local streetPath = { StoreNavigationGraph.Nodes.OutsideSpawn }
		for _, waypoint in ipairs(LEAVE_STREET_ROUTES[math.random(1, #LEAVE_STREET_ROUTES)]) do
			table.insert(streetPath, waypoint)
		end
		self:SetRecordPath(rec, streetPath, nil, function()
			self:DespawnNpc(rec.RuntimeId)
		end)
		return
	end
	local toDoorPath = StoreNavigationGraph.BuildPathToPosition(curPos, rec.LastNodeId, "FrontDoor", nil)
	self:SetRecordPath(rec, toDoorPath, StoreNavigationGraph.Nodes.OutsideSpawn, function()
		if not activeNpcs[rec.RuntimeId] then
			return
		end
		rec.LastNodeId = "FrontDoor"
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDoorChime",
			Position = DOOR_CHIME_POS,
			Pitch = 0.94,
		})
		-- Walk out along the street until out of sight (~60+ studs past the door), then despawn
		local streetPath = { StoreNavigationGraph.Nodes.OutsideSpawn }
		for _, waypoint in ipairs(LEAVE_STREET_ROUTES[math.random(1, #LEAVE_STREET_ROUTES)]) do
			table.insert(streetPath, waypoint)
		end
		self:SetRecordPath(rec, streetPath, nil, function()
			self:DespawnNpc(rec.RuntimeId)
		end)
	end)
end

function NpcDirectorService:SpawnNpc(npcId: string, spawnCFrame: CFrame): ActiveNpcRecord?
	if isNpcSpawningClosed() then
		return nil
	end
	local def = NpcsConfig[npcId]
	if not def then
		warn(`[NpcDirectorService] Unknown NpcId '{npcId}'`)
		return nil
	end

	local runtimeId = HttpService:GenerateGUID(false)
	local spawnedModel: Model
	local joints: R6JointSet? = nil

	local assetTemplates = ServerStorage:FindFirstChild("AssetTemplates")
	local npcFolder = if assetTemplates then assetTemplates:FindFirstChild("Npcs") else nil
	local template = if npcFolder then npcFolder:FindFirstChild(def.ModelTemplateName) else nil

	if template and template:IsA("Model") then
		spawnedModel = template:Clone()
		-- Sculpted R6 templates (skinned, see model/_pipeline/characters/r6skin.py) carry the same named
		-- Motor6Ds as the fallback rig, so the procedural walk/reach animation can drive them too.
		local function findMotor(name: string): Motor6D?
			local joint = spawnedModel:FindFirstChild(name, true)
			return if joint and joint:IsA("Motor6D") then joint else nil
		end
		local rootJoint = findMotor("RootJoint")
		local leftShoulder = findMotor("LeftShoulder")
		local rightShoulder = findMotor("RightShoulder")
		local leftHip = findMotor("LeftHip")
		local rightHip = findMotor("RightHip")
		if rootJoint and leftShoulder and rightShoulder and leftHip and rightHip then
			joints = {
				RootJoint = rootJoint,
				LeftShoulder = leftShoulder,
				RightShoulder = rightShoulder,
				LeftHip = leftHip,
				RightHip = rightHip,
			}
		else
			warn(`[NpcDirector] Template '{def.ModelTemplateName}' is missing R6 Motor6Ds; it will spawn without walk animation`)
		end
	else
		spawnedModel, joints = createFallbackR6Model(def, runtimeId)
	end

	spawnedModel:SetAttribute(Constants.Attributes.NpcId, def.Id)
	spawnedModel:SetAttribute(Constants.Attributes.Archetype, def.Archetype)
	spawnedModel:SetAttribute(Constants.Attributes.RigType, def.RigType)
	if def.Archetype == "SpecialGhost" then
		spawnedModel:SetAttribute("EyeContactHazard", true)
	end
	-- Front-door arrivals walk in from one of the dark road ends instead of popping in at OutsideSpawn;
	-- the walk is prepended to the first path the encounter sets (SetRecordPath).
	local streetIn: { Vector3 }? = nil
	if (spawnCFrame.Position - StoreNavigationGraph.Nodes.OutsideSpawn).Magnitude < 0.5 then
		local route = ARRIVE_STREET_ROUTES[math.random(1, #ARRIVE_STREET_ROUTES)]
		local walkIn: { Vector3 } = {}
		for i = 2, #route do
			table.insert(walkIn, route[i])
		end
		table.insert(walkIn, StoreNavigationGraph.Nodes.OutsideSpawn)
		streetIn = walkIn
		spawnCFrame = CFrame.lookAt(route[1], route[2])
	end
	spawnedModel:PivotTo(spawnCFrame)
	spawnedModel.Parent = workspace

	local record: ActiveNpcRecord = {
		RuntimeId = runtimeId,
		Definition = def,
		Model = spawnedModel,
		Joints = joints,
		ActiveTells = table.clone(def.DefaultTellChannels),
		State = "Entering",
		Path = {},
		PathIndex = 1,
		LastNodeId = "OutsideSpawn",
		WalkSpeed = def.WalkSpeed,
		WalkPhase = 0,
		HoldingItem = false,
		HeldPropModel = nil,
		CounterProps = {},
		PickedProducts = {},
		PendingStreetIn = streetIn,
	}
	activeNpcs[runtimeId] = record

	Remotes.GetEvent("Shift", "NpcTellSync"):FireAllClients({
		RuntimeId = runtimeId,
		NpcId = def.Id,
		Archetype = def.Archetype,
		ActiveTells = record.ActiveTells,
		Model = spawnedModel,
	})

	return record
end

function NpcDirectorService:InterruptCounterDialogs()
	for _, rec in pairs(activeNpcs) do
		if rec.DialogueOpenBy then
			rec.DialogueOpenBy = nil
			Remotes.GetEvent("Shift", "NpcPromptAction"):FireAllClients({
				Action = "ForceClose", RuntimeId = rec.RuntimeId, ReasonKey = "alert.device_without_power",
			})
			Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireAllClients({
				Action = "ForceClose", RuntimeId = rec.RuntimeId, ReasonKey = "alert.device_without_power",
			})
		end
	end
end

-- Smart-match helper for multi-variant shelves (e.g. ReadyMeals): returns the first still-needed
-- requested PickedProductItem in `zoneId` from an active un-delivered ProductRequest customer,
-- prioritizing customers already acting at the counter.
function NpcDirectorService:FindRequestedProductForZone(
	zoneId: string,
	heldBasketItems: { { ProductId: string } }?
): PickedProductItem?
	local heldCounts: { [string]: number } = {}
	if type(heldBasketItems) == "table" then
		for _, item in ipairs(heldBasketItems) do
			if type(item) == "table" and type(item.ProductId) == "string" then
				heldCounts[item.ProductId] = (heldCounts[item.ProductId] or 0) + 1
			end
		end
	end
	local ordered: { ActiveNpcRecord } = {}
	for _, rec in pairs(activeNpcs) do
		if rec.EncounterType == "ProductRequest" and rec.PaymentStage == nil and not rec.Resolved and rec.State ~= "Leaving" then
			if rec.State == "Acting" then
				table.insert(ordered, 1, rec)
			else
				table.insert(ordered, rec)
			end
		end
	end
	for _, rec in ipairs(ordered) do
		local countsCopy = table.clone(heldCounts)
		for _, pItem in ipairs(rec.PickedProducts) do
			if pItem.ZoneId == zoneId then
				local have = countsCopy[pItem.ProductId] or 0
				if have > 0 then
					countsCopy[pItem.ProductId] = have - 1
				else
					return pItem
				end
			end
		end
	end
	return nil
end

local function buildScannedIndexArray(rec: ActiveNpcRecord): { number }
	local out: { number } = {}
	if not rec.ScannedIndices then
		return out
	end
	for i = 1, #rec.PickedProducts do
		if rec.ScannedIndices[i] then
			table.insert(out, i)
		end
	end
	return out
end

function NpcDirectorService:OpenDialogueForPlayer(player: Player, rec: ActiveNpcRecord): boolean
	if StorePower.IsOut() or (isClosing() and not ShiftClosingPolicy.IsPendingCustomer(rec)) then
		return false
	end
	if not isInsideCounter(player) then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.must_be_at_counter",
			Severity = "Warning",
		})
		return false
	end

	local pickedItems: { { ProductNameKey: string, PriceBaht: number } } = {}
	local totalPrice = 0
	local hasMicrowave = false
	for i, z in ipairs(rec.PickedProducts) do
		if i ~= rec.CursedItemIndex then
			table.insert(pickedItems, {
				ProductNameKey = z.ProductNameKey,
				PriceBaht = z.PriceBaht,
			})
			totalPrice += z.PriceBaht
			if z.NeedsMicrowave then
				hasMicrowave = true
			end
		end
	end
	rec.OrderTotalBaht = totalPrice

	local waitingMeal = rec.State == "WaitingMicrowave"
	local laneIdx = rec.CashierLane or 1

	if isCounterCheckoutFlow(rec) and not waitingMeal then
		if (rec.PaymentStage == "Scanning" or not rec.ScanCompleted) and #rec.PickedProducts > 0 then
			rec.PaymentStage = "Scanning"
			rec.DialogueOpenBy = player
			local expectedCount = if rec.PrankKind == "TrickKid" and rec.CursedItemIndex ~= nil
				then math.max(1, #rec.PickedProducts - 1)
				else #rec.PickedProducts
			if storeDutyService and storeDutyService.SetPosLaneScanProgress then
				storeDutyService:SetPosLaneScanProgress(laneIdx, buildScannedItemsList(rec), expectedCount)
			end
			Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
				Action = "OpenScan",
				RuntimeId = rec.RuntimeId,
				LaneIndex = laneIdx,
				CustomerNameKey = rec.Definition.NameKey,
				ExpectedCount = expectedCount,
				ScannedIndices = buildScannedIndexArray(rec),
				PrankKind = rec.PrankKind,
				PrankHintKey = if rec.PrankKind == "TrickKid" then "checkout.prank_kid_hint" else nil,
				CanFinishClean = isTrickKidAllCleanScanned(rec),
			})
			return true
		elseif rec.PaymentStage == "CashChange" and rec.CashReceivedBaht and rec.CashChangeDueBaht then
			rec.DialogueOpenBy = player
			if storeDutyService and storeDutyService.SetPosLaneChangeState then
				storeDutyService:SetPosLaneChangeState(
					laneIdx,
					rec.PickedProducts,
					totalPrice,
					rec.CashReceivedBaht,
					0,
					isNightmareMode()
				)
			end
			Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
				Action = "OpenChange",
				RuntimeId = rec.RuntimeId,
				LaneIndex = laneIdx,
				CustomerNameKey = rec.Definition.NameKey,
				TotalBaht = totalPrice,
				ReceivedBaht = rec.CashReceivedBaht,
				ChangeDueBaht = rec.CashChangeDueBaht,
				HideChangeDue = isNightmareMode(),
				PrankKind = rec.PrankKind,
				PrankBannerKey = if rec.PrankKind == "GrannyCoin" then "checkout.prank_granny_banner" else nil,
				PrankHintKey = if rec.PrankKind == "GrannyCoin" then "checkout.prank_granny_hint" else nil,
			})
			return true
		end
	end

	local choices: { { Id: string, LabelKey: string, Tone: string, LabelArgs: { [string]: string }? } }
	local defaultBodyKey: string
	local dialogueKey: string
	local dialogueArgs: { [string]: string }? = nil

	if isCounterCheckoutFlow(rec) and not waitingMeal and rec.PaymentStage == "GrannyPreChange" then
		dialogueKey = pickCharDialogue("PrankGhost_GrannyCoin", "ScannedDone", "prompt.prank_granny_change_body")
		dialogueArgs = {
			count = tostring(#pickedItems),
			price = tostring(totalPrice),
		}
		choices = {
			{ Id = "OpenGrannyChange", LabelKey = "prompt.prank_granny_give_change", Tone = "Safe" },
		}
	elseif isCounterCheckoutFlow(rec) and not waitingMeal and rec.PaymentStage == "PostScanDialog" and rec.PrankKind == "ColdMealLady" then
		dialogueKey = pickCharDialogue("PrankGhost_ColdMealLady", "Microwave", "dlg.prank_cold_lady.microwave_1")
		choices = {
			{ Id = "AcceptHeat", LabelKey = "prompt.heat_microwave", Tone = "Neutral" },
			{ Id = "Checkout", LabelKey = "prompt.prank_cold_meal_serve_cold", Tone = "Safe" },
		}
	elseif isCounterCheckoutFlow(rec) and not waitingMeal and rec.PaymentStage == "PostScanDialog" and hasMicrowave then
		dialogueKey = pickCharDialogue(rec.Definition.Id, "Microwave", "prompt.checkout_microwave")
		if rec.RequireMicrowave then
			choices = {
				{ Id = "AcceptHeat", LabelKey = "prompt.heat_microwave", Tone = "Safe" },
			}
		else
			choices = {
				{ Id = "AcceptHeat", LabelKey = "prompt.heat_microwave", Tone = "Safe" },
				{ Id = "Checkout", LabelKey = "prompt.checkout_no_heat", Tone = "Neutral" },
			}
		end
	elseif isCounterCheckoutFlow(rec) and not waitingMeal and rec.PaymentStage == "CashUnderpaid" and rec.CashReceivedBaht then
		local short = math.max(0, totalPrice - rec.CashReceivedBaht)
		dialogueKey = pickCharDialogue(rec.Definition.Id, "Underpaid", "prompt.underpaid_body")
		dialogueArgs = {
			received = tostring(rec.CashReceivedBaht),
			total = tostring(totalPrice),
			short = tostring(short),
		}
		choices = {
			{
				Id = "AskFullPayment",
				LabelKey = "prompt.underpaid_collect",
				Tone = "Safe",
				LabelArgs = { short = tostring(short) },
			},
			{ Id = "LetGoShort", LabelKey = "prompt.underpaid_let_go", Tone = "Neutral" },
		}
	elseif isCounterCheckoutFlow(rec) and not waitingMeal and rec.PaymentStage == "CashPending"
		and isChangeModeEnabled() and rec.CashReceivedBaht and rec.CashReceivedBaht == totalPrice then
		dialogueKey = pickCharDialogue(rec.Definition.Id, "ExactCash", "prompt.pay_exact_body")
		dialogueArgs = { price = tostring(rec.CashReceivedBaht) }
		choices = {
			{ Id = "FinishPaidCheckout", LabelKey = "prompt.pay_exact_confirm", Tone = "Safe" },
		}
	else
		local effectiveEnc = if isCounterCheckoutFlow(rec) then "NormalCheckout" else rec.EncounterType
		choices, defaultBodyKey = buildChoicesForEncounter(effectiveEnc, hasMicrowave, waitingMeal)
		if rec.RelicFakeOf ~= nil then
			-- docs/22 C4: a fake shows the real visitor's buttons; both strike (HandlePlayerChoice), only X is safe
			choices = (buildChoicesForEncounter("RelicCollector", false, false))
		end
		dialogueKey = if waitingMeal then defaultBodyKey else (rec.DialogueKey or defaultBodyKey)
		if isCounterCheckoutFlow(rec) and not waitingMeal and rec.PaymentStage == "CashPending" then
			-- Solo Normal/Endless finish wrap-up after scanning all items
			dialogueKey = pickCharDialogue(rec.Definition.Id, "ScannedDone", "prompt.checkout_scanned_done")
			dialogueArgs = {
				count = tostring(#pickedItems),
				price = tostring(totalPrice),
			}
			choices = {
				{ Id = "FinishPaidCheckout", LabelKey = "prompt.checkout_finish_bag", Tone = "Safe" },
				{ Id = "Polite", LabelKey = "prompt.checkout_polite", Tone = "Neutral" },
			}
		end
	end

	rec.DialogueOpenBy = player

	if storeDutyService and storeDutyService.SetPosLaneOrder and #rec.PickedProducts > 0
		and (rec.EncounterType ~= "ProductRequest" or rec.PaymentStage ~= nil) then
		storeDutyService:SetPosLaneOrder(rec.CashierLane, rec.PickedProducts, waitingMeal)
	end

	-- docs/23 D: a heard fetch request goes on everyone's current-task note (TaskNoteController) until it's
	-- delivered (FetchState = "Done") or the customer leaves (StartLeaveStore drops the tag)
	if rec.EncounterType == "ProductRequest" and rec.PaymentStage == nil and rec.Model and #rec.PickedProducts > 0 then
		local fetchKeys: { string } = {}
		for _, pItem in ipairs(rec.PickedProducts) do
			table.insert(fetchKeys, pItem.ProductNameKey)
		end
		rec.Model:SetAttribute("FetchRuntimeId", rec.RuntimeId)
		rec.Model:SetAttribute("FetchItems", table.concat(fetchKeys, "|"))
		game:GetService("CollectionService"):AddTag(rec.Model, "MoonMartFetchRequest")
	end

	Remotes.GetEvent("Shift", "NpcPromptAction"):FireClient(player, {
		Action = "OpenDialog",
		RuntimeId = rec.RuntimeId,
		-- docs/22 C3: a fake relic visitor reads as the real one on screen too (no ghost-red title)
		EncounterType = if rec.RelicFakeOf ~= nil
			then "RelicCollector"
			elseif isCounterCheckoutFlow(rec) then "NormalCheckout"
			else (rec.EncounterType or "NormalCheckout"),
		NpcModel = rec.Model,
		CustomerNameKey = rec.Definition.NameKey,
		DialogueKey = dialogueKey,
		DialogueArgs = dialogueArgs,
		TargetName = player.DisplayName,
		PickedItems = pickedItems,
		TotalPrice = totalPrice,
		ReceivedBaht = rec.CashReceivedBaht,
		Choices = choices,
	})
	return true
end

function NpcDirectorService:TryOpenCounterDialogue(player: Player, laneIndex: number?): boolean
	if not isInsideCounter(player) then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.must_be_at_counter",
			Severity = "Warning",
		})
		return false
	end

	local function pickServeReady(candidates: { ActiveNpcRecord }): ActiveNpcRecord?
		local bestRec: ActiveNpcRecord? = nil
		local bestPriority = 0
		for _, rec in ipairs(candidates) do
			if not rec.Resolved and rec.RelicGhostStage == nil and (rec.State == "Acting" or rec.State == "WaitingMicrowave") and rec.Model then
				local priority = if rec.EncounterType == "RestroomRequest" or rec.EncounterType == "RelicGhost" or rec.EncounterType == "RelicCollector"
					then 3
					elseif rec.EncounterType == "NameCall" or rec.EncounterType == "ProductRequest" then 2
					elseif isCounterCheckoutFlow(rec) then 1
					else 0
				if priority > bestPriority then
					bestPriority = priority
					bestRec = rec
				end
			end
		end
		return bestRec
	end

	local bestRec: ActiveNpcRecord? = nil
	if laneIndex == 1 or laneIndex == 2 then
		local head = laneQueues[laneIndex][1]
		if head and not head.Resolved and head.RelicGhostStage == nil and (head.State == "Acting" or head.State == "WaitingMicrowave") and head.Model then
			bestRec = head
		end
	else
		local allHeads: { ActiveNpcRecord } = {}
		for lIdx = 1, 2 do
			local h = laneQueues[lIdx][1]
			if h then
				table.insert(allHeads, h)
			end
		end
		bestRec = pickServeReady(allHeads)
	end

	if not bestRec then
		return false
	end
	return self:OpenDialogueForPlayer(player, bestRec)
end

local PRANK_KIND_TO_NPC: { [string]: string } = {
	GrannyCoin = "PrankGhost_GrannyCoin",
	TrickKid = "PrankGhost_TrickKid",
	ColdMealLady = "PrankGhost_ColdMealLady",
}
local PRANK_KINDS: { "GrannyCoin" | "TrickKid" | "ColdMealLady" } = {
	"GrannyCoin",
	"TrickKid",
	"ColdMealLady",
}
local CURSED_PROP_TEMPLATES: { string } = {
	"prod_snack_chip_bag",
	"prod_cup_noodles",
	"prod_bakery_pack",
	"prod_milk_carton",
}

local function hasActivePranksterGhost(): boolean
	for _, rec in pairs(activeNpcs) do
		if rec.PrankKind ~= nil and rec.State ~= "Leaving" then
			return true
		end
	end
	return false
end

function NpcDirectorService:SpawnPranksterGhostVisit(forcedKind: ("GrannyCoin" | "TrickKid" | "ColdMealLady")?): ActiveNpcRecord?
	if redLightFrozen then
		return nil
	end
	local kind: "GrannyCoin" | "TrickKid" | "ColdMealLady" = if forcedKind and PRANK_KIND_TO_NPC[forcedKind]
		then forcedKind
		else PRANK_KINDS[math.random(1, #PRANK_KINDS)]
	local npcId = PRANK_KIND_TO_NPC[kind]
	local spawnCF = CFrame.lookAt(StoreNavigationGraph.Nodes.OutsideSpawn, StoreNavigationGraph.Nodes.FrontDoor)
	local rec = self:SpawnNpc(npcId, spawnCF)
	if not rec then
		return nil
	end
	lastPrankGhostClock = os.clock()
	rec.PrankKind = kind
	rec.EncounterType = "NormalCheckout"

	local availableFixtures = if storeDutyService
		then storeDutyService:GetAvailableShoppingFixtures()
		else { "RetailShelf_1", "RetailShelf_2", "RetailShelf_3" }

	local function getZoneForFixture(fname: string): ProductZoneDef?
		if storeDutyService and storeDutyService.GetActiveZoneForFixture then
			return storeDutyService:GetActiveZoneForFixture(fname)
		end
		return ProductsConfig.ByFixtureName[fname]
	end

	local chosenEntries: { { FixtureName: string, Zone: ProductZoneDef } } = {}
	local usedFixture: { [string]: boolean } = {}

	if kind == "ColdMealLady" then
		-- Cold Meal Lady ALWAYS picks a ready meal (NeedsMicrowave = true)
		local hotFixture = if storeDutyService and storeDutyService.GetFixtureForZone
			then storeDutyService:GetFixtureForZone("ReadyMeals")
			else "RetailShelf_6"
		local hz = if hotFixture then getZoneForFixture(hotFixture) else nil
		if hotFixture and hz then
			usedFixture[hotFixture] = true
			table.insert(chosenEntries, { FixtureName = hotFixture, Zone = hz })
		else
			for _, z in ipairs(ProductsConfig.Zones) do
				if z.NeedsMicrowave then
					table.insert(chosenEntries, { FixtureName = z.FixtureName, Zone = z })
					break
				end
			end
		end
	else
		-- GrannyCoin & TrickKid pick 1-2 non-microwave items so their prank mechanics stay front-and-center
		local wantZones = math.random(1, 2)
		while #chosenEntries < wantZones do
			local candidates: { { FixtureName: string, Zone: ProductZoneDef } } = {}
			for _, fname in ipairs(availableFixtures) do
				if not usedFixture[fname] then
					local z = getZoneForFixture(fname)
					if z and not z.NeedsMicrowave then
						table.insert(candidates, { FixtureName = fname, Zone = z })
					end
				end
			end
			if #candidates == 0 then
				break
			end
			local chosen = candidates[math.random(1, #candidates)]
			usedFixture[chosen.FixtureName] = true
			table.insert(chosenEntries, chosen)
		end
		if #chosenEntries == 0 then
			table.insert(chosenEntries, { FixtureName = "RetailShelf_1", Zone = ProductsConfig.Zones[1] })
		end
	end

	local function proceedToCounter()
		if not activeNpcs[rec.RuntimeId] or not rec.Model or rec.Resolved or rec.State == "Leaving" then
			return
		end
		if #rec.PickedProducts == 0 then
			-- Ensure prankster always carries at least 1 valid item if shelves were momentarily empty
			local fallbackEntry = chosenEntries[1]
			if fallbackEntry then
				table.insert(rec.PickedProducts, ProductsConfig.PickZoneProduct(fallbackEntry.Zone, fallbackEntry.FixtureName))
			end
		end
		if #rec.PickedProducts == 0 then
			self:StartLeaveStore(rec)
			return
		end

		-- Trick Kid slips 1 fake red-barcode cursed item onto the counter at a randomized slot
		if kind == "TrickKid" then
			local fakeTemplate = CURSED_PROP_TEMPLATES[math.random(1, #CURSED_PROP_TEMPLATES)]
			local cursedItem: PickedProductItem = {
				ZoneId = "PrankCursed",
				FixtureName = "",
				ProductId = "PrankCursedItem",
				ProductNameKey = "product.snack_chips",
				TemplateName = fakeTemplate,
				PriceBaht = 0,
				NeedsMicrowave = false,
			}
			local insertIdx = math.random(1, #rec.PickedProducts + 1)
			table.insert(rec.PickedProducts, insertIdx, cursedItem)
			rec.CursedItemIndex = insertIdx
		end

		local laneDef, qPos = self:EnqueueRecordAtLane(rec)
		local slot = laneDef.QueueSlots[math.clamp(qPos, 1, #laneDef.QueueSlots)]
		local curPos = rec.Model:GetPivot().Position
		local pathToCounter = StoreNavigationGraph.BuildPathToPosition(curPos, rec.LastNodeId, slot.NodeId, slot.StandPos)
		rec.LastNodeId = slot.NodeId
		rec.State = "WalkingToCounter"

		self:SetRecordPath(rec, pathToCounter, slot.LookAtPos, function()
			if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
				return
			end
			local actualPos = rec.QueuePos or 1
			if actualPos == 1 then
				promoteToCounterHead(self, rec, laneDef)
			else
				rec.State = "Queuing"
			end
		end)
	end

	local function visitZoneStep(stepIdx: number)
		if not activeNpcs[rec.RuntimeId] or not rec.Model or rec.Resolved or rec.State == "Leaving" then
			return
		end
		if stepIdx > #chosenEntries then
			proceedToCounter()
			return
		end

		local entry = chosenEntries[stepIdx]
		local fname = entry.FixtureName
		local zone = entry.Zone
		local spots = ProductsConfig.BrowsingSpotsByFixture[fname] or zone.BrowsingSpots
		local spot = spots[math.random(1, #spots)]
		local curPos = rec.Model:GetPivot().Position
		local path = StoreNavigationGraph.BuildPathToPosition(curPos, rec.LastNodeId, spot.EntryNode, spot.StandPos)
		rec.LastNodeId = spot.EntryNode
		rec.State = "WalkingToShelf"

		self:SetRecordPath(rec, path, spot.LookAtPos, function()
			if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
				return
			end
			rec.State = "Browsing"
			local browseSec = math.random(14, 22) / 10
			task.delay(browseSec, function()
				if not activeNpcs[rec.RuntimeId] or rec.State ~= "Browsing" or rec.Resolved then
					return
				end
				rec.State = "PickingUp"
				task.delay(0.35, function()
					if not activeNpcs[rec.RuntimeId] or rec.State ~= "PickingUp" or rec.Resolved then
						return
					end
					if storeDutyService then
						storeDutyService:ConsumeShelfProduct(fname, spot.StandPos)
					end
					local pickedItem = ProductsConfig.PickZoneProduct(zone, fname)
					table.insert(rec.PickedProducts, pickedItem)
					if rec.HeldPropModel then
						rec.HeldPropModel:Destroy()
					end
					rec.HeldPropModel = attachProductToHand(rec.Model, pickedItem.TemplateName)
					rec.HoldingItem = rec.HeldPropModel ~= nil
					Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
						CueId = "SfxPageFlip",
						Position = spot.StandPos,
						Pitch = 1.45,
						MaxDuration = 0.35,
					})
					task.delay(0.35, function()
						if not activeNpcs[rec.RuntimeId] or rec.State ~= "PickingUp" or rec.Resolved then
							return
						end
						visitZoneStep(stepIdx + 1)
					end)
				end)
			end)
		end)
	end

	rec.State = "Entering"
	self:SetRecordPath(rec, { StoreNavigationGraph.Nodes.FrontDoor }, StoreNavigationGraph.Nodes.A3_S, function()
		if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
			return
		end
		rec.LastNodeId = "FrontDoor"
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDoorChime",
			Position = DOOR_CHIME_POS,
			Pitch = 0.90,
		})
		visitZoneStep(1)
	end)
	return rec
end

-- docs/23 C5-C6 (the tutorial): opts pin the visit (who, which kind, how many items) and skip the prank and hot-meal
-- rolls. Returns the customer's record (nil for a prank visit or a failed spawn).
export type CustomerVisitOpts = {
	NpcId: string?,
	Kind: ("NormalCheckout" | "ProductRequest")?,
	RequestCount: number?,
	ZoneCount: number?,
	ForceReadyMeal: boolean?,
	RequireMicrowave: boolean?,
}

function NpcDirectorService:SpawnCustomerVisit(forceReadyMeal: boolean?, opts: CustomerVisitOpts?): any
	if redLightFrozen and not opts then
		return nil
	end
	-- Occasional Thai Prankster Ghost visitor during ActiveShift (scaled by NightPacing, never blocks shift flow)
	local debugPrank = workspace:GetAttribute("DebugSpawnPrankGhost")
	if not opts and type(debugPrank) == "string" and PRANK_KIND_TO_NPC[debugPrank] then
		workspace:SetAttribute("DebugSpawnPrankGhost", nil)
		self:SpawnPranksterGhostVisit(debugPrank :: any)
		return nil
	end
	if not forceReadyMeal
		and not opts
		and not hasActivePranksterGhost()
		and (os.clock() - lastPrankGhostClock) >= 65
	then
		local prankChance = math.clamp(0.24 * NightPacing.Get("EventChance"), 0.08, 0.28)
		if math.random() < prankChance then
			self:SpawnPranksterGhostVisit(nil)
			return nil
		end
	end

	local ids = {
		"Normal_OfficeWorker",
		"Normal_CollegeStudent",
		"Normal_TaxiDriver",
		"Normal_NightTeen",
		"Normal_Auntie",
		"Normal_DeliveryRider",
	}
	-- Authored human visitors share the existing browsing and checkout route.
	table.insert(ids, "Special_Inspector")
	local hour = if shiftStateService then shiftStateService:GetCurrentHour() else 0
	if hour >= 2 and hour <= 4 then
		table.insert(ids, "Special_PatrolOfficer")
	end
	local pick = if opts and opts.NpcId then opts.NpcId else ids[math.random(1, #ids)]
	local spawnCF = CFrame.lookAt(StoreNavigationGraph.Nodes.OutsideSpawn, StoreNavigationGraph.Nodes.FrontDoor)
	local rec = self:SpawnNpc(pick, spawnCF)
	if not rec then
		return nil
	end
	rec.RequireMicrowave = opts ~= nil and opts.RequireMicrowave == true

	local availableFixtures = if storeDutyService
		then storeDutyService:GetAvailableShoppingFixtures()
		else { "RetailShelf_1", "RetailShelf_2", "RetailShelf_3" }

	local function getZoneForFixture(fname: string): ProductZoneDef?
		if storeDutyService and storeDutyService.GetActiveZoneForFixture then
			return storeDutyService:GetActiveZoneForFixture(fname)
		end
		return ProductsConfig.ByFixtureName[fname]
	end

	-- ~30% of normal customers directly queue at the counter and request 1-3 non-microwave items to be fetched in the Shopping Basket (Rule 3)
	local wantRequest = if opts then opts.Kind == "ProductRequest" else (not forceReadyMeal and math.random() < 0.30)
	if wantRequest then
		local reqCandidates: { { FixtureName: string, Zone: ProductZoneDef } } = {}
		local wantReadyMealReq = opts ~= nil and opts.ForceReadyMeal == true
		for _, fname in ipairs(availableFixtures) do
			local z = getZoneForFixture(fname)
			if wantReadyMealReq then
				if z and z.NeedsMicrowave then
					table.insert(reqCandidates, { FixtureName = fname, Zone = z })
				end
			elseif z and not z.NeedsMicrowave and not z.Variants then
				table.insert(reqCandidates, { FixtureName = fname, Zone = z })
			end
		end
		if wantReadyMealReq and #reqCandidates == 0 then
			local hotFixture = if storeDutyService and storeDutyService.GetFixtureForZone
				then storeDutyService:GetFixtureForZone("ReadyMeals")
				else "RetailShelf_6"
			local hz = (if hotFixture then getZoneForFixture(hotFixture) else nil) or ProductsConfig.ByZoneId.ReadyMeals
			if hz then
				table.insert(reqCandidates, { FixtureName = hotFixture or hz.FixtureName, Zone = hz })
			end
		end
		if #reqCandidates > 0 then
			for i = #reqCandidates, 2, -1 do
				local j = math.random(1, i)
				reqCandidates[i], reqCandidates[j] = reqCandidates[j], reqCandidates[i]
			end
			local reqCount = if opts and opts.RequestCount
				then math.clamp(math.floor(opts.RequestCount), 1, math.min(3, #reqCandidates))
				else math.random(1, math.min(3, #reqCandidates))
			local reqIds: { string } = {}
			for i = 1, reqCount do
				local pickedItem = ProductsConfig.PickZoneProduct(reqCandidates[i].Zone, reqCandidates[i].FixtureName)
				table.insert(rec.PickedProducts, pickedItem)
				table.insert(reqIds, pickedItem.ProductId)
			end
			rec.EncounterType = "ProductRequest"
			rec.DialogueKey = pickCharDialogue(rec.Definition.Id, "ProductRequest", "prompt.product_request_body")
			rec.RequestedProductIds = reqIds
			rec.State = "Entering"

			local laneDef, qPos = self:EnqueueRecordAtLane(rec)
			local slot = laneDef.QueueSlots[math.clamp(qPos, 1, #laneDef.QueueSlots)]
			self:SetRecordPath(rec, { StoreNavigationGraph.Nodes.FrontDoor }, StoreNavigationGraph.Nodes.A3_S, function()
				if not activeNpcs[rec.RuntimeId] then
					return
				end
				rec.LastNodeId = "FrontDoor"
				Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
					CueId = "SfxDoorChime",
					Position = DOOR_CHIME_POS,
				})
				rec.State = "WalkingToCounter"
				local curPos = if rec.Model then rec.Model:GetPivot().Position else StoreNavigationGraph.Nodes.FrontDoor
				local pathToCounter = StoreNavigationGraph.BuildPathToPosition(curPos, "FrontDoor", slot.NodeId, slot.StandPos)
				rec.LastNodeId = slot.NodeId
				self:SetRecordPath(rec, pathToCounter, slot.LookAtPos, function()
					if not activeNpcs[rec.RuntimeId] then
						return
					end
					if (rec.QueuePos or 1) == 1 then
						promoteToCounterHead(self, rec, laneDef)
					else
						rec.State = "Queuing"
					end
				end)
			end)
			return rec
		end
	end

	rec.EncounterType = "NormalCheckout"

	local countRoll = math.random()
	local wantZones = if opts and opts.ZoneCount
		then math.clamp(math.floor(opts.ZoneCount), 1, 3)
		elseif countRoll < 0.25 then 1
		elseif countRoll < 0.70 then 2
		else 3
	local chosenEntries: { { FixtureName: string, Zone: ProductZoneDef } } = {}
	local usedFixture: { [string]: boolean } = {}

	-- Prioritize ReadyMeals shelf dynamically (35% or forced in tests)
	local hotFixture = if storeDutyService and storeDutyService.GetFixtureForZone
		then storeDutyService:GetFixtureForZone("ReadyMeals")
		else "RetailShelf_6"
	if hotFixture and table.find(availableFixtures, hotFixture) and (forceReadyMeal or (not opts and math.random() < 0.35)) then
		local hz = getZoneForFixture(hotFixture)
		if hz then
			usedFixture[hotFixture] = true
			table.insert(chosenEntries, { FixtureName = hotFixture, Zone = hz })
		end
	end

	while #chosenEntries < wantZones do
		local candidates: { { FixtureName: string, Zone: ProductZoneDef } } = {}
		for _, fname in ipairs(availableFixtures) do
			if not usedFixture[fname] then
				local z = getZoneForFixture(fname)
				if z then
					table.insert(candidates, { FixtureName = fname, Zone = z })
				end
			end
		end
		if #candidates == 0 then
			break
		end
		local chosen = candidates[math.random(1, #candidates)]
		usedFixture[chosen.FixtureName] = true
		table.insert(chosenEntries, chosen)
	end
	if #chosenEntries == 0 then
		table.insert(chosenEntries, { FixtureName = "RetailShelf_1", Zone = ProductsConfig.Zones[1] })
	end

	local function proceedToCounter()
		if not activeNpcs[rec.RuntimeId] or not rec.Model or rec.Resolved or rec.State == "Leaving" then
			return
		end
		if #rec.PickedProducts == 0 then
			self:StartLeaveStore(rec)
			return
		end

		local laneDef, qPos = self:EnqueueRecordAtLane(rec)
		local slot = laneDef.QueueSlots[math.clamp(qPos, 1, #laneDef.QueueSlots)]
		local curPos = rec.Model:GetPivot().Position
		local pathToCounter = StoreNavigationGraph.BuildPathToPosition(curPos, rec.LastNodeId, slot.NodeId, slot.StandPos)
		rec.LastNodeId = slot.NodeId
		rec.State = "WalkingToCounter"

		self:SetRecordPath(rec, pathToCounter, slot.LookAtPos, function()
			if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
				return
			end
			local actualPos = rec.QueuePos or 1
			if actualPos == 1 then
				promoteToCounterHead(self, rec, laneDef)
			else
				rec.State = "Queuing"
			end
		end)
	end

	local function visitZoneStep(stepIdx: number)
		if not activeNpcs[rec.RuntimeId] or not rec.Model or rec.Resolved or rec.State == "Leaving" then
			return
		end
		if stepIdx > #chosenEntries then
			proceedToCounter()
			return
		end

		local entry = chosenEntries[stepIdx]
		local fname = entry.FixtureName
		local zone = entry.Zone
		local spots = ProductsConfig.BrowsingSpotsByFixture[fname] or zone.BrowsingSpots
		local spot = spots[math.random(1, #spots)]
		local curPos = rec.Model:GetPivot().Position
		local path = StoreNavigationGraph.BuildPathToPosition(curPos, rec.LastNodeId, spot.EntryNode, spot.StandPos)
		rec.LastNodeId = spot.EntryNode
		rec.State = "WalkingToShelf"

		self:SetRecordPath(rec, path, spot.LookAtPos, function()
			if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
				return
			end
			rec.State = "Browsing"
			local browseSec = math.random(16, 26) / 10
			task.delay(browseSec, function()
				if not activeNpcs[rec.RuntimeId] or rec.State ~= "Browsing" or rec.Resolved then
					return
				end
				rec.State = "PickingUp"
				task.delay(0.35, function()
					if not activeNpcs[rec.RuntimeId] or rec.State ~= "PickingUp" or rec.Resolved then
						return
					end
					local pickedOk = if storeDutyService
						then storeDutyService:ConsumeShelfProduct(fname, spot.StandPos)
						else true
					if pickedOk then
						local pickedItem = ProductsConfig.PickZoneProduct(zone, fname)
						table.insert(rec.PickedProducts, pickedItem)
						if rec.HeldPropModel then
							rec.HeldPropModel:Destroy()
						end
						rec.HeldPropModel = attachProductToHand(rec.Model, pickedItem.TemplateName)
						rec.HoldingItem = rec.HeldPropModel ~= nil
						Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
							CueId = "SfxPageFlip",
							Position = spot.StandPos,
							Pitch = 1.45,
							MaxDuration = 0.35,
						})
					end
					task.delay(0.35, function()
						if not activeNpcs[rec.RuntimeId] or rec.State ~= "PickingUp" or rec.Resolved then
							return
						end
						visitZoneStep(stepIdx + 1)
					end)
				end)
			end)
		end)
	end

	rec.State = "Entering"
	self:SetRecordPath(rec, { StoreNavigationGraph.Nodes.FrontDoor }, StoreNavigationGraph.Nodes.A3_S, function()
		if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
			return
		end
		rec.LastNodeId = "FrontDoor"
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDoorChime",
			Position = DOOR_CHIME_POS,
		})
		visitZoneStep(1)
	end)
	return rec
end

function NpcDirectorService:SpawnNameCallerEncounter()
	if redLightFrozen then
		return
	end
	local players = if shiftStateService and shiftStateService.GetParticipants
		then shiftStateService:GetParticipants()
		else Players:GetPlayers()
	if #players == 0 then
		return
	end
	local target = players[math.random(1, #players)]
	local spawnCF = CFrame.lookAt(StoreNavigationGraph.Nodes.OutsideSpawn, StoreNavigationGraph.Nodes.FrontDoor)
	local rec = self:SpawnNpc("Ghost_MimicCustomer", spawnCF)
	if not rec then
		return
	end
	rec.EncounterType = "NameCall"
	rec.DialogueKey = "prompt.name_call_body"
	rec.TargetPlayer = target
	rec.State = "Entering"

	local laneDef, qPos = self:EnqueueRecordAtLane(rec)
	local slot = laneDef.QueueSlots[math.clamp(qPos, 1, #laneDef.QueueSlots)]
	self:SetRecordPath(rec, { StoreNavigationGraph.Nodes.FrontDoor }, StoreNavigationGraph.Nodes.A3_S, function()
		if not activeNpcs[rec.RuntimeId] then
			return
		end
		rec.LastNodeId = "FrontDoor"
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDoorChime",
			Position = DOOR_CHIME_POS,
			Pitch = 0.88,
		})
		rec.State = "WalkingToCounter"
		local curPos = if rec.Model then rec.Model:GetPivot().Position else StoreNavigationGraph.Nodes.FrontDoor
		local path = StoreNavigationGraph.BuildPathToPosition(curPos, "FrontDoor", slot.NodeId, slot.StandPos)
		rec.LastNodeId = slot.NodeId
		self:SetRecordPath(rec, path, slot.LookAtPos, function()
			if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
				return
			end
			if (rec.QueuePos or 1) == 1 then
				rec.State = "Acting"
				syncCashierPromptForLane(rec.CashierLane)
				setRecordWait(rec, "NameCall", 28)
				if target.Parent and isInsideCounter(target) then
					self:OpenDialogueForPlayer(target, rec)
				elseif target.Parent then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(target, {
						MessageKey = "alert.customer_waiting_counter",
						Severity = "Info",
					})
				end
			else
				rec.State = "Queuing"
			end
		end)
	end)
end

function NpcDirectorService:SpawnRestroomRequestEncounter()
	if redLightFrozen then
		return
	end
	local players = if shiftStateService and shiftStateService.GetParticipants
		then shiftStateService:GetParticipants()
		else Players:GetPlayers()
	if #players == 0 then
		return
	end
	local target = players[math.random(1, #players)]
	local spawnCF = CFrame.lookAt(StoreNavigationGraph.Nodes.OutsideSpawn, StoreNavigationGraph.Nodes.FrontDoor)
	local rec = self:SpawnNpc("Normal_NightTeen", spawnCF)
	if not rec then
		return
	end
	rec.EncounterType = "RestroomRequest"
	rec.DialogueKey = "prompt.restroom_body"
	rec.TargetPlayer = target
	rec.State = "Entering"

	local laneDef, qPos = self:EnqueueRecordAtLane(rec)
	local slot = laneDef.QueueSlots[math.clamp(qPos, 1, #laneDef.QueueSlots)]
	self:SetRecordPath(rec, { StoreNavigationGraph.Nodes.FrontDoor }, StoreNavigationGraph.Nodes.A3_S, function()
		if not activeNpcs[rec.RuntimeId] then
			return
		end
		rec.LastNodeId = "FrontDoor"
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDoorChime",
			Position = DOOR_CHIME_POS,
		})
		rec.State = "WalkingToCounter"
		local curPos = if rec.Model then rec.Model:GetPivot().Position else StoreNavigationGraph.Nodes.FrontDoor
		local path = StoreNavigationGraph.BuildPathToPosition(curPos, "FrontDoor", slot.NodeId, slot.StandPos)
		rec.LastNodeId = slot.NodeId
		self:SetRecordPath(rec, path, slot.LookAtPos, function()
			if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
				return
			end
			if (rec.QueuePos or 1) == 1 then
				rec.State = "Acting"
				syncCashierPromptForLane(rec.CashierLane)
				setRecordWait(rec, "RestroomRequest", 34)
				if target.Parent and isInsideCounter(target) then
					self:OpenDialogueForPlayer(target, rec)
				elseif target.Parent then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(target, {
						MessageKey = "alert.customer_waiting_counter",
						Severity = "Info",
					})
				end
			else
				rec.State = "Queuing"
			end
		end)
	end)
end

onRelicVisitorOutcome = function(selfObj: any, rec: ActiveNpcRecord, _side: "Ghost" | "Human", gaveRelic: boolean)
	if rec.RelicOutcomeReported then
		return
	end
	rec.RelicOutcomeReported = true
	if gaveRelic then
		relicSequenceCompleted = true
		relicWave2Spawned = true
		relicWave2At = 0
		return
	end
	if not relicSequenceCompleted and not relicWave2Spawned and relicWave2At == 0 then
		local maxSafe = math.max(6, remainingShiftSeconds() - 48)
		local delaySec = math.clamp(math.random(18, 40), 6, maxSafe)
		relicWave2At = os.clock() + delaySec
	end
end

function NpcDirectorService:NotifyRelicObtained()
	if isNpcSpawningClosed() or relicSequenceActive or relicSequenceCompleted then
		return
	end
	if shiftStateService and (shiftStateService:GetPhase() ~= "ActiveShift" or shiftStateService:GetMode() ~= "shift") then
		return
	end
	relicSequenceActive = true
	relicSequenceCompleted = false
	relicFirstSide = if math.random() < 0.5 then "Ghost" else "Human"
	relicWave1Spawned = false
	relicWave2Spawned = false
	relicWave2At = 0
	local maxSafe1 = math.max(6, remainingShiftSeconds() - 125)
	local delay1 = math.clamp(math.random(18, 45), 6, maxSafe1)
	relicWave1At = os.clock() + delay1
end

local function computeOrderTotal(rec: ActiveNpcRecord): number
	local totalPrice = 0
	for i, item in ipairs(rec.PickedProducts) do
		if i ~= rec.CursedItemIndex then
			totalPrice += item.PriceBaht
		end
	end
	rec.OrderTotalBaht = totalPrice
	return totalPrice
end

local function triggerPrankGhostPunish(
	selfObj: any,
	player: Player,
	rec: ActiveNpcRecord,
	alertKey: string,
	ruleId: string
)
	if not activeNpcs[rec.RuntimeId] or rec.Resolved then
		return
	end
	rec.Resolved = true
	rec.DialogueOpenBy = nil
	rec.MealHolderPlayer = nil
	rec.ClosingCapDeadline = nil
	clearRecordWait(rec)

	Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
		Action = "ForceClose",
		RuntimeId = rec.RuntimeId,
	})
	Remotes.GetEvent("Shift", "NpcPromptAction"):FireClient(player, {
		Action = "ForceClose",
		RuntimeId = rec.RuntimeId,
	})
	Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
		MessageKey = alertKey,
		Severity = "Warning",
	})

	GhostScares.Scare(player, rec.Definition.ModelTemplateName, "Lunge")
	if ruleEngineService and ruleEngineService.ReportViolation then
		ruleEngineService:ReportViolation(ruleId, player, rec.Model)
	elseif strikeService and strikeService.AddStrike then
		strikeService:AddStrike(player, ruleId, rec.Model)
	end

	selfObj:StartLeaveStore(rec)
end

local function completeNormalCheckout(
	selfObj: any,
	rec: ActiveNpcRecord,
	checkoutPlayer: Player,
	wasWarmed: boolean,
	overrideRevenueBaht: number?
)
	if not activeNpcs[rec.RuntimeId] or rec.CheckoutCompleted then
		return
	end
	rec.CheckoutCompleted = true
	rec.Resolved = true
	rec.DialogueOpenBy = nil
	rec.MealHolderPlayer = nil
	rec.ClosingCapDeadline = nil
	clearRecordWait(rec)

	local laneIdx = rec.CashierLane or 1
	syncCashierPromptForLane(laneIdx)
	local laneDef = StoreNavigationGraph.CashierLanes[laneIdx] or StoreNavigationGraph.CashierLanes[1]
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = "SfxPosBeep",
		Position = laneDef.ScannerPos,
	})

	local itemLabels: { string } = {}
	local cleanItems: { PickedProductItem } = {}
	local totalPrice = 0
	for i, item in ipairs(rec.PickedProducts) do
		if i ~= rec.CursedItemIndex then
			table.insert(cleanItems, item)
			table.insert(itemLabels, i18n.Translate(item.ProductNameKey))
			totalPrice += item.PriceBaht
		end
	end
	local actualRevenue = if overrideRevenueBaht ~= nil
		then math.max(0, math.floor(overrideRevenueBaht))
		else totalPrice

	if storeDutyService and storeDutyService.RecordCustomerServed then
		storeDutyService:RecordCustomerServed(actualRevenue)
	end
	if storeDutyService and storeDutyService.TriggerPosCheckoutSuccess then
		storeDutyService:TriggerPosCheckoutSuccess(laneIdx, cleanItems, actualRevenue)
	end

	if rec.PrankKind ~= nil then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(checkoutPlayer, {
			MessageKey = "alert.prank_ghost_satisfied",
			Severity = "Info",
		})
	elseif overrideRevenueBaht ~= nil and overrideRevenueBaht < totalPrice then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(checkoutPlayer, {
			MessageKey = "alert.shortchanged_grade_penalty",
			short = tostring(totalPrice - actualRevenue),
			received = tostring(actualRevenue),
			Severity = "Info",
		})
	elseif #itemLabels > 0 then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(checkoutPlayer, {
			MessageKey = if wasWarmed then "alert.microwave_order_done" else "alert.checkout_complete_items",
			items = table.concat(itemLabels, " + "),
			price = tostring(actualRevenue),
			Severity = "Info",
		})
	else
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(checkoutPlayer, {
			MessageKey = "alert.checkout_complete",
			Severity = "Info",
		})
	end

	if profileStoreService then
		local profile = profileStoreService:GetProfile(checkoutPlayer)
		if profile then
			profile.Stats.DutiesCompleted += 1
		end
	end

	-- Clear items + cash prop from counter, attach final product in hand, and walk cleanly out of store
	for _, prop in ipairs(rec.CounterProps) do
		if prop and prop.Parent then
			prop:Destroy()
		end
	end
	table.clear(rec.CounterProps)
	if rec.CashPropModel then
		rec.CashPropModel:Destroy()
		rec.CashPropModel = nil
	end

	local lastItem = cleanItems[#cleanItems] or rec.PickedProducts[#rec.PickedProducts]
	if lastItem then
		rec.HeldPropModel = attachProductToHand(rec.Model, lastItem.TemplateName)
		rec.HoldingItem = rec.HeldPropModel ~= nil
	end
	task.delay(0.45, function()
		if activeNpcs[rec.RuntimeId] then
			selfObj:StartLeaveStore(rec)
		end
	end)
end

local function beginCashPaymentOrFinish(
	selfObj: any,
	player: Player,
	rec: ActiveNpcRecord,
	wasWarmed: boolean
)
	if not activeNpcs[rec.RuntimeId] or rec.CheckoutCompleted then
		return
	end
	rec.State = "Acting"
	rec.WasWarmed = wasWarmed
	rec.MealHolderPlayer = nil
	setRecordWait(rec, "NormalCheckout", 60)
	local totalPrice = computeOrderTotal(rec)
	local laneIdx = rec.CashierLane or 1
	local laneDef = StoreNavigationGraph.CashierLanes[laneIdx] or StoreNavigationGraph.CashierLanes[1]

	-- PrankGhost_GrannyCoin ALWAYS forces Change Mode (even in Solo Normal) with 1 <= change <= 20!
	if rec.PrankKind == "GrannyCoin" then
		if not rec.CashReceivedBaht or (rec.CashReceivedBaht - totalPrice) < 1 or (rec.CashReceivedBaht - totalPrice) > 20 then
			rec.CashReceivedBaht = pickGrannyOverpaidAmount(totalPrice)
		end
		local received = rec.CashReceivedBaht :: number
		rec.CashChangeDueBaht = received - totalPrice
		if rec.CashPropModel then
			rec.CashPropModel:Destroy()
			rec.CashPropModel = nil
		end
		rec.CashPropModel = placeCustomerCashOnCounter(laneDef, received)
		rec.PaymentStage = "GrannyPreChange"
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
			Action = "CloseCounter",
			RuntimeId = rec.RuntimeId,
			Handoff = true, -- docs/22 E: the next line takes the camera over directly
		})
		selfObj:OpenDialogueForPlayer(player, rec)
		return
	end

	if not isChangeModeEnabled() then
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
			Action = "CloseCounter",
			RuntimeId = rec.RuntimeId,
			Handoff = not wasWarmed, -- docs/22 E: a dialogue follows unless the sale ends here
		})
		if wasWarmed then
			completeNormalCheckout(selfObj, rec, player, true, nil)
		else
			rec.PaymentStage = "CashPending"
			selfObj:OpenDialogueForPlayer(player, rec)
		end
		return
	end

	if not rec.CashReceivedBaht then
		rec.CashReceivedBaht = generateCustomerCashOffer(totalPrice)
	end
	local received = rec.CashReceivedBaht :: number
	if rec.CashPropModel then
		rec.CashPropModel:Destroy()
		rec.CashPropModel = nil
	end
	rec.CashPropModel = placeCustomerCashOnCounter(laneDef, received)

	local diff = received - totalPrice
	if diff == 0 then
		rec.PaymentStage = "CashPending"
		rec.CashChangeDueBaht = 0
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
			Action = "CloseCounter",
			RuntimeId = rec.RuntimeId,
			Handoff = true, -- docs/22 E: the next line takes the camera over directly
		})
		selfObj:OpenDialogueForPlayer(player, rec)
	elseif diff > 0 then
		rec.PaymentStage = "CashChange"
		rec.CashChangeDueBaht = diff
		rec.DialogueOpenBy = player
		if storeDutyService and storeDutyService.SetPosLaneChangeState then
			storeDutyService:SetPosLaneChangeState(
				laneIdx,
				rec.PickedProducts,
				totalPrice,
				received,
				0,
				isNightmareMode()
			)
		end
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
			Action = "OpenChange",
			RuntimeId = rec.RuntimeId,
			LaneIndex = laneIdx,
			CustomerNameKey = rec.Definition.NameKey,
			TotalBaht = totalPrice,
			ReceivedBaht = received,
			ChangeDueBaht = diff,
			HideChangeDue = isNightmareMode(),
		})
	else
		rec.PaymentStage = "CashUnderpaid"
		rec.CashChangeDueBaht = 0
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
			Action = "CloseCounter",
			RuntimeId = rec.RuntimeId,
			Handoff = true, -- docs/22 E: the next line takes the camera over directly
		})
		selfObj:OpenDialogueForPlayer(player, rec)
	end
end

function NpcDirectorService:HandleCounterCheckoutAction(
	player: Player,
	runtimeId: string,
	action: string,
	data: { [string]: any }
)
	local rec = activeNpcs[runtimeId]
	if action == "AbortCounter" then
		if rec and rec.DialogueOpenBy == player then
			rec.DialogueOpenBy = nil
			if rec.PaymentStage == "CashChange" and rec.CashReceivedBaht and rec.CashierLane
				and storeDutyService and storeDutyService.SetPosLaneChangeState then
				storeDutyService:SetPosLaneChangeState(
					rec.CashierLane,
					rec.PickedProducts,
					computeOrderTotal(rec),
					rec.CashReceivedBaht,
					0,
					isNightmareMode(),
					false
				)
			end
		end
		return
	end

	if not rec or rec.Resolved or rec.CheckoutCompleted or (isClosing() and not ShiftClosingPolicy.IsPendingCustomer(rec)) then
		return
	end
	if not isCounterCheckoutFlow(rec) or rec.State ~= "Acting" then
		return
	end
	if storeDutyService and storeDutyService:WarnIfPowerOut(player) then
		return
	end
	if not isInsideCounter(player) then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.must_be_at_counter",
			Severity = "Warning",
		})
		return
	end
	if rec.DialogueOpenBy ~= nil and rec.DialogueOpenBy ~= player then
		return
	end

	local laneIdx = rec.CashierLane or 1
	local laneDef = StoreNavigationGraph.CashierLanes[laneIdx] or StoreNavigationGraph.CashierLanes[1]

	if action == "ScanItem" then
		local itemIndex = tonumber(data.ItemIndex)
		if not itemIndex or itemIndex ~= math.floor(itemIndex) then
			return
		end
		if itemIndex < 1 or itemIndex > #rec.PickedProducts then
			return
		end
		-- PrankGhost_TrickKid: scanning the fake red-barcode cursed item -> immediate ForceClose + Jumpscare + Strike + leaves!
		if rec.PrankKind == "TrickKid" and itemIndex == rec.CursedItemIndex then
			triggerPrankGhostPunish(self, player, rec, "alert.prank_kid_cursed_scanned", "RULE_03")
			return
		end
		rec.ScannedIndices = rec.ScannedIndices or {}
		if (rec.ScannedIndices :: { [number]: boolean })[itemIndex] then
			return
		end
		(rec.ScannedIndices :: { [number]: boolean })[itemIndex] = true
		rec.DialogueOpenBy = player

		local prop = rec.CounterProps[itemIndex]
		if prop and prop.Parent then
			prop:SetAttribute("CheckoutScanned", true)
			prop:PivotTo(prop:GetPivot() + Vector3.new(0, 0, 0.34))
		end

		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxPosBeep",
			Position = laneDef.ScannerPos,
		})

		local expectedCount = if rec.PrankKind == "TrickKid" and rec.CursedItemIndex ~= nil
			then math.max(1, #rec.PickedProducts - 1)
			else #rec.PickedProducts
		if storeDutyService and storeDutyService.SetPosLaneScanProgress then
			storeDutyService:SetPosLaneScanProgress(laneIdx, buildScannedItemsList(rec), expectedCount)
		end

		local scannedArr = buildScannedIndexArray(rec)
		local canFinishClean = isTrickKidAllCleanScanned(rec)
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
			Action = "ScanProgress",
			RuntimeId = runtimeId,
			ItemIndex = itemIndex,
			ScannedIndices = scannedArr,
			ExpectedCount = expectedCount,
			CanFinishClean = canFinishClean,
		})

		-- For TrickKid, once all clean items are scanned, the clerk can click "Finish (Leave Weird Item)" to complete cleanly
		-- (leaving the cursed item unscanned on the counter!). For all other customers, scanning all items advances immediately.
		if rec.PrankKind ~= "TrickKid" and #scannedArr >= #rec.PickedProducts then
			rec.ScanCompleted = true
			local hasMicrowave = false
			for _, z in ipairs(rec.PickedProducts) do
				if z.NeedsMicrowave then
					hasMicrowave = true
					break
				end
			end
			if hasMicrowave then
				rec.PaymentStage = "PostScanDialog"
				Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
					Action = "CloseCounter",
					RuntimeId = runtimeId,
					Handoff = true, -- docs/22 E
				})
				self:OpenDialogueForPlayer(player, rec)
			else
				beginCashPaymentOrFinish(self, player, rec, false)
			end
		end
	elseif action == "FinishCleanScan" then
		if rec.PrankKind ~= "TrickKid" or rec.PaymentStage ~= "Scanning" then
			return
		end
		if not isTrickKidAllCleanScanned(rec) then
			return
		end
		rec.ScanCompleted = true
		Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
			Action = "CloseCounter",
			RuntimeId = runtimeId,
		})
		completeNormalCheckout(self, rec, player, false, nil)
	elseif action == "SyncChangePreview" then
		if rec.PaymentStage ~= "CashChange" or not rec.CashReceivedBaht then
			return
		end
		local givenBaht = math.clamp(math.floor(tonumber(data.GivenBaht) or 0), 0, 100000)
		local total = computeOrderTotal(rec)
		if storeDutyService and storeDutyService.SetPosLaneChangeState then
			storeDutyService:SetPosLaneChangeState(
				laneIdx,
				rec.PickedProducts,
				total,
				rec.CashReceivedBaht,
				givenBaht,
				isNightmareMode()
			)
		end
	elseif action == "ConfirmChange" then
		if rec.PaymentStage ~= "CashChange" or not rec.CashChangeDueBaht then
			return
		end
		local denoms = data.Denominations
		if type(denoms) ~= "table" then
			return
		end
		local givenSum = 0
		local allOneBahtCoins = true
		for i, rawVal in ipairs(denoms) do
			if i > 40 then
				return
			end
			local val = tonumber(rawVal)
			if not val or not VALID_CASH_DENOMS[val] then
				return
			end
			if val ~= 1 then
				allOneBahtCoins = false
			end
			givenSum += val
		end
		local due = rec.CashChangeDueBaht :: number
		if rec.PrankKind == "GrannyCoin" then
			-- GrannyCoin requires EVERY coin to be ฿1 AND exact sum == due!
			if allOneBahtCoins and givenSum == due and #denoms == due then
				Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
					Action = "CloseCounter",
					RuntimeId = runtimeId,
				})
				completeNormalCheckout(self, rec, player, rec.WasWarmed == true, nil)
			else
				triggerPrankGhostPunish(self, player, rec, "alert.prank_granny_wrong_coin", "RULE_03")
			end
			return
		end
		if givenSum == due then
			Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
				Action = "CloseCounter",
				RuntimeId = runtimeId,
			})
			completeNormalCheckout(self, rec, player, rec.WasWarmed == true, nil)
		else
			rec.CashMistakesCount = (rec.CashMistakesCount or 0) + 1
			if storeDutyService and storeDutyService.RecordCashMistake then
				storeDutyService:RecordCashMistake(8)
			end
			local tooLow = givenSum < due
			local rejectKey = pickCharDialogue(
				rec.Definition.Id,
				if tooLow then "WrongChangeLow" else "WrongChangeHigh",
				if tooLow then "alert.wrong_change_short" else "alert.wrong_change_over"
			)
			Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
				Action = "ChangeRejected",
				RuntimeId = runtimeId,
				GivenBaht = givenSum,
				DueBaht = due,
				TooLow = tooLow,
				DialogueKey = rejectKey,
			})
		end
	end
end

function NpcDirectorService:HandlePlayerChoice(player: Player, runtimeId: string, choice: string)
	local rec = activeNpcs[runtimeId]
	if not rec or rec.Resolved or (isClosing() and not ShiftClosingPolicy.IsPendingCustomer(rec)) then
		return
	end

	if choice == "Close" then
		if StorePower.IsOut() then
			rec.DialogueOpenBy = nil
			return
		end
		rec.DialogueOpenBy = nil
		if rec.EncounterType == "NameCall" then
			self:StartLeaveStore(rec)
		elseif rec.EncounterType == "RelicGhost" then
			if rec.RelicGhostStage == "Farewell" then
				rec.Resolved = true
				if storeDutyService and storeDutyService.RecordEventHandled then
					storeDutyService:RecordEventHandled()
				end
				onRelicVisitorOutcome(self, rec, "Ghost", false)
				self:StartLeaveStore(rec)
			elseif rec.RelicGhostStage == nil then
				rec.RelicGhostStage = "Ignoring"
				rec.IgnorePlayer = player
				syncCashierPromptForLane(rec.CashierLane)
				local seqTok = relicSequenceToken
				local rid = rec.RuntimeId
				task.delay(10, function()
					if relicSequenceToken ~= seqTok or not activeNpcs[rid] or rec.Resolved then
						return
					end
					rec.RelicGhostStage = "Farewell"
					local targetP = rec.IgnorePlayer
					local sSvc = if ghostScareRegistry then ghostScareRegistry.StrikeService else nil
					if not targetP or not targetP.Parent or (sSvc and not sSvc:IsAlive(targetP)) then
						local parts = if shiftStateService and shiftStateService.GetParticipants then shiftStateService:GetParticipants() else Players:GetPlayers()
						targetP = nil
						for _, p in ipairs(parts) do
							if p.Parent and (not sSvc or sSvc:IsAlive(p)) then
								targetP = p
								break
							end
						end
					end
					if targetP and targetP.Parent then
						rec.DialogueOpenBy = targetP
						rec.TargetPlayer = targetP
						Remotes.GetEvent("Shift", "NpcPromptAction"):FireClient(targetP, {
							Action = "OpenDialog",
							RuntimeId = rid,
							EncounterType = "RelicGhost",
							NpcModel = rec.Model,
							CustomerNameKey = rec.Definition.NameKey,
							DialogueKey = "prompt.relic_ghost_farewell",
							TargetName = targetP.DisplayName,
							PickedItems = {},
							TotalPrice = 0,
							BypassCounterCheck = true,
							OnlyZoomIfAtCounter = true,
							HideCloseButton = true,
							Choices = {
								{ Id = "RelicGhostFarewellDots", LabelKey = "prompt.relic_ghost_dots", Tone = "Neutral" },
							},
						})
						setRecordWait(rec, "RelicFarewell", 8, seqTok)
					else
						rec.Resolved = true
						onRelicVisitorOutcome(self, rec, "Ghost", false)
						self:StartLeaveStore(rec)
					end
				end)
			end
		end
		return
	end

	if rec.EncounterType == "RelicGhost" and choice == "RelicGhostFarewellDots" then
		rec.DialogueOpenBy = nil
		rec.Resolved = true
		if storeDutyService and storeDutyService.RecordEventHandled then
			storeDutyService:RecordEventHandled()
		end
		onRelicVisitorOutcome(self, rec, "Ghost", false)
		self:StartLeaveStore(rec)
		return
	end

	if storeDutyService and storeDutyService:WarnIfPowerOut(player) then
		return
	end
	if not isInsideCounter(player) then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.must_be_at_counter",
			Severity = "Warning",
		})
		return
	end

	rec.DialogueOpenBy = nil

	if rec.EncounterType == "NameCall" then
		rec.Resolved = true
		if choice == "Reply" and ruleEngineService then
			-- docs/12 E: answering the mimic = its face twists into a jump scare + 1 strike, for this player only
			GhostScares.Scare(player, "ghost_mimic_customer", "FaceTwist")
			ruleEngineService:ReportViolation("RULE_06", player, rec.Model)
		elseif choice == "Ignore" and storeDutyService and storeDutyService.RecordEventHandled then
			storeDutyService:RecordEventHandled()
		end
		self:StartLeaveStore(rec)
	elseif rec.EncounterType == "RestroomRequest" then
		rec.Resolved = true
		if choice == "Refuse" then
			if ruleEngineService then
				ruleEngineService:ReportViolation("RULE_07", player, rec.Model)
			end
			self:StartLeaveStore(rec)
		elseif choice == "Allow" then
			if storeDutyService and storeDutyService.RecordEventHandled then
				storeDutyService:RecordEventHandled()
			end
			local useSec = if shiftStateService and shiftStateService:GetDifficulty() == "Nightmare"
				then 35
				else Constants.RestroomUseSeconds
			if ruleEngineService then
				ruleEngineService:SetRestroomOccupied(useSec)
			end
			self:RemoveFromLaneQueue(rec)
			rec.State = "WalkingToRestroom"
			local curPos = if rec.Model then rec.Model:GetPivot().Position else StoreNavigationGraph.Nodes.C1_Q1
			local toRestroom = StoreNavigationGraph.BuildPathToPosition(curPos, rec.LastNodeId, "RestroomInside", nil)
			rec.LastNodeId = "RestroomInside"
			self:SetRecordPath(rec, toRestroom, Vector3.new(-30.0, 3.0, 24.0), function()
				if not activeNpcs[rec.RuntimeId] then
					return
				end
				rec.State = "InRestroom"
				task.delay(useSec, function()
					if activeNpcs[rec.RuntimeId] then
						self:StartLeaveStore(rec)
					end
				end)
			end)
		end
	elseif isCounterCheckoutFlow(rec) then
		-- Waiting for a heated meal: the only valid action is handing over the HotMeal item
		if rec.State == "WaitingMicrowave" then
			if choice ~= "GiveHotMeal" then
				return
			end
			if storeDutyService and storeDutyService.TryDeliverHotMeal then
				local delivered = storeDutyService:TryDeliverHotMeal(player, rec.RuntimeId)
				if delivered then
					beginCashPaymentOrFinish(self, player, rec, true)
				end
			end
			return
		end

		if rec.PaymentStage == "CashUnderpaid" then
			local totalPrice = computeOrderTotal(rec)
			if choice == "LetGoShort" then
				if storeDutyService and storeDutyService.RecordCashMistake then
					storeDutyService:RecordCashMistake(16)
				end
				completeNormalCheckout(self, rec, player, rec.WasWarmed == true, rec.CashReceivedBaht or totalPrice)
				return
			elseif choice == "AskFullPayment" then
				local laneIdx = rec.CashierLane or 1
				local laneDef = StoreNavigationGraph.CashierLanes[laneIdx] or StoreNavigationGraph.CashierLanes[1]
				local forceOver = workspace:GetAttribute("DebugCashOfferKind") == "Overpaid"
				if not forceOver and math.random() < 0.5 then
					rec.CashReceivedBaht = totalPrice
					if rec.CashPropModel then
						rec.CashPropModel:Destroy()
					end
					rec.CashPropModel = placeCustomerCashOnCounter(laneDef, totalPrice)
					rec.PaymentStage = "CashPending"
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "alert.underpaid_added_exact",
						total = tostring(totalPrice),
						Severity = "Info",
					})
					self:OpenDialogueForPlayer(player, rec)
				else
					local biggerBill = pickOverpaidCashAmount(totalPrice)
					rec.CashReceivedBaht = biggerBill
					rec.CashChangeDueBaht = biggerBill - totalPrice
					if rec.CashPropModel then
						rec.CashPropModel:Destroy()
					end
					rec.CashPropModel = placeCustomerCashOnCounter(laneDef, biggerBill)
					rec.PaymentStage = "CashChange"
					rec.DialogueOpenBy = player
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "alert.underpaid_added_over",
						received = tostring(biggerBill),
						Severity = "Info",
					})
					if storeDutyService and storeDutyService.SetPosLaneChangeState then
						storeDutyService:SetPosLaneChangeState(
							laneIdx,
							rec.PickedProducts,
							totalPrice,
							biggerBill,
							0,
							isNightmareMode()
						)
					end
					Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
						Action = "OpenChange",
						RuntimeId = rec.RuntimeId,
						LaneIndex = laneIdx,
						CustomerNameKey = rec.Definition.NameKey,
						TotalBaht = totalPrice,
						ReceivedBaht = biggerBill,
						ChangeDueBaht = biggerBill - totalPrice,
						HideChangeDue = isNightmareMode(),
					})
				end
				return
			end
		end

		if rec.PaymentStage == "GrannyPreChange" and choice == "OpenGrannyChange" then
			local totalPrice = computeOrderTotal(rec)
			local laneIdx = rec.CashierLane or 1
			local received = rec.CashReceivedBaht or pickGrannyOverpaidAmount(totalPrice)
			local diff = math.clamp(received - totalPrice, 1, 20)
			rec.CashReceivedBaht = totalPrice + diff
			rec.CashChangeDueBaht = diff
			rec.PaymentStage = "CashChange"
			rec.DialogueOpenBy = player
			if storeDutyService and storeDutyService.SetPosLaneChangeState then
				storeDutyService:SetPosLaneChangeState(
					laneIdx,
					rec.PickedProducts,
					totalPrice,
					rec.CashReceivedBaht,
					0,
					isNightmareMode()
				)
			end
			Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
				Action = "OpenChange",
				RuntimeId = rec.RuntimeId,
				LaneIndex = laneIdx,
				CustomerNameKey = rec.Definition.NameKey,
				TotalBaht = totalPrice,
				ReceivedBaht = rec.CashReceivedBaht,
				ChangeDueBaht = diff,
				HideChangeDue = isNightmareMode(),
				PrankKind = "GrannyCoin",
				PrankBannerKey = "checkout.prank_granny_banner",
				PrankHintKey = "checkout.prank_granny_hint",
			})
			return
		end

		if choice == "FinishPaidCheckout" then
			completeNormalCheckout(self, rec, player, rec.WasWarmed == true, nil)
			return
		end

		if choice == "AcceptHeat" then
			-- PrankGhost_ColdMealLady explicitly forbade heating -> immediate Jumpscare + Strike + leaves!
			if rec.PrankKind == "ColdMealLady" then
				triggerPrankGhostPunish(self, player, rec, "alert.prank_cold_meal_heated", "RULE_12")
				return
			end
			local itemKeys: { string } = {}
			local itemLabels: { string } = {}
			local totalPrice = 0
			local mealTemplateName: string? = nil
			for _, item in ipairs(rec.PickedProducts) do
				table.insert(itemKeys, item.ProductNameKey)
				table.insert(itemLabels, i18n.Translate(item.ProductNameKey))
				totalPrice += item.PriceBaht
				if not mealTemplateName and item.NeedsMicrowave and item.TemplateName and item.TemplateName ~= "" then
					mealTemplateName = item.TemplateName
				end
			end
			local itemsText = table.concat(itemLabels, " + ")

			if not (storeDutyService and storeDutyService.GiveColdMealForOrder) then
				beginCashPaymentOrFinish(self, player, rec, false)
				return
			end
			-- Meal becomes a physical inventory item; refuse (customer keeps waiting at counter) if hands are full
			local given = storeDutyService:GiveColdMealForOrder(player, rec.RuntimeId, itemsText, totalPrice, mealTemplateName)
			if not given then
				return
			end

			rec.Resolved = false
			rec.State = "WaitingMicrowave"
			rec.MealHolderPlayer = player
			if storeDutyService and storeDutyService.SetPosLaneOrder then
				storeDutyService:SetPosLaneOrder(rec.CashierLane, rec.PickedProducts, true)
			end
			for _, prop in ipairs(rec.CounterProps) do
				if prop and prop.Parent then
					prop:Destroy()
				end
			end
			table.clear(rec.CounterProps)
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "alert.go_heat_microwave",
				items = itemsText,
				itemKeys = itemKeys,
				itemKeySep = " + ",
				Severity = "Info",
			})

			-- Customer gives up after waiting too long
			setRecordWait(rec, "WaitingMicrowave", 150)
		elseif choice == "Checkout" then
			if rec.RequireMicrowave and not rec.WasWarmed then
				return
			end
			if rec.PrankKind == "ColdMealLady" then
				completeNormalCheckout(self, rec, player, false, nil)
			elseif not isChangeModeEnabled() then
				completeNormalCheckout(self, rec, player, false, nil)
			else
				beginCashPaymentOrFinish(self, player, rec, false)
			end
		else
			completeNormalCheckout(self, rec, player, rec.WasWarmed == true, nil)
		end
	elseif rec.EncounterType == "ProductRequest" and rec.PaymentStage == nil then
		if choice == "RefuseRequest" then
			if isClosing() then
				return
			end
			rec.Resolved = true
			if ruleEngineService then
				ruleEngineService:ReportViolation("RULE_03", player, rec.Model)
			end
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "alert.product_request_failed",
				Severity = "Warning",
			})
			self:StartLeaveStore(rec)
		elseif choice == "DeliverBasket" then
			if not inventoryService or not inventoryService.ConsumeMatchingBasketItems then
				return
			end
			local reqIds = rec.RequestedProductIds or {}
			local ok, missingIds = inventoryService:ConsumeMatchingBasketItems(player, reqIds)
			if not ok then
				local nameByProdId: { [string]: string } = {}
				for _, pItem in ipairs(rec.PickedProducts) do
					nameByProdId[pItem.ProductId] = pItem.ProductNameKey
				end
				local missingKeys: { string } = {}
				local missingNames: { string } = {}
				for _, mId in ipairs(missingIds) do
					local nk = nameByProdId[mId]
					if nk then
						table.insert(missingKeys, nk)
						table.insert(missingNames, i18n.Translate(nk))
					else
						table.insert(missingKeys, mId)
						table.insert(missingNames, mId)
					end
				end
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "alert.basket_missing_items",
					items = table.concat(missingNames, ", "),
					itemKeys = missingKeys,
					itemKeySep = ", ",
					Severity = "Warning",
				})
				return
			end

			-- Place fetched items on counter and continue through barcode scanning & cash/change checkout
			local laneIdx = rec.CashierLane or 1
			local laneDef = StoreNavigationGraph.CashierLanes[laneIdx] or StoreNavigationGraph.CashierLanes[1]
			placePickedProductsOnCounter(rec, laneDef)
			syncCashierPromptForLane(laneIdx)
			local hasMicrowave = false
			for _, z in ipairs(rec.PickedProducts) do
				if z.NeedsMicrowave then
					hasMicrowave = true
					break
				end
			end
			rec.DialogueKey = pickCharDialogue(
				rec.Definition.Id,
				if hasMicrowave then "Microwave" else "Checkout",
				if hasMicrowave then "prompt.checkout_microwave" else "prompt.checkout_scanned_done"
			)
			if rec.Model then
				rec.Model:SetAttribute("FetchState", "Done") -- docs/23 D: struck through on the task note
			end

			if #rec.PickedProducts > 0 then
				rec.DialogueOpenBy = player
				rec.PaymentStage = "Scanning"
				setRecordWait(rec, "NormalCheckout", 60)
				if storeDutyService and storeDutyService.SetPosLaneScanProgress then
					storeDutyService:SetPosLaneScanProgress(laneIdx, {}, #rec.PickedProducts)
				end
				Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireClient(player, {
					Action = "OpenScan",
					RuntimeId = rec.RuntimeId,
					LaneIndex = laneIdx,
					CustomerNameKey = rec.Definition.NameKey,
					ExpectedCount = #rec.PickedProducts,
					ScannedIndices = {},
				})
			else
				beginCashPaymentOrFinish(self, player, rec, false)
			end
		end
	elseif rec.EncounterType == "RelicGhost" then
		rec.Resolved = true
		if choice == "GiveRelic" or choice == "HandoverRelic" then -- HandoverRelic: a fake's "ส่งมอบ Relic" (docs/22 C4)
			if storeDutyService and storeDutyService.ConsumeSharedRelic then
				storeDutyService:ConsumeSharedRelic()
			end
			Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
				MessageKey = "alert.relic_ghost_breach",
				Severity = "Critical",
			})
			if ruleEngineService then
				ruleEngineService:ReportViolation("RULE_05", player, rec.Model)
			end
			onRelicVisitorOutcome(self, rec, "Ghost", true)
		else
			if ruleEngineService then
				ruleEngineService:ReportViolation("RULE_05", player, rec.Model)
			end
			onRelicVisitorOutcome(self, rec, "Ghost", false)
		end
		self:StartLeaveStore(rec)
	elseif rec.EncounterType == "RelicCollector" then
		if choice == "HandoverRelic" and storeDutyService and storeDutyService.ConsumeSharedRelic and storeDutyService:ConsumeSharedRelic() then
			rec.Resolved = true
			if storeDutyService.MarkRelicPurified then
				storeDutyService:MarkRelicPurified()
			end
			if storeDutyService.RecordEventHandled then
				storeDutyService:RecordEventHandled()
			end
			Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
				MessageKey = "alert.relic_purified_bonus",
				Severity = "Info",
			})
			onRelicVisitorOutcome(self, rec, "Human", true)
			self:StartLeaveStore(rec)
		else
			rec.Resolved = true
			onRelicVisitorOutcome(self, rec, "Human", false)
			self:StartLeaveStore(rec)
		end
	end
end

-- docs/22 C2/C3: the relic ghost's visit takes one of three shapes, 1/3 each: the black-clad ghost, or a fake of the
-- real monk / manager (SpawnRelicCollectorEncounter) with the same model and the same line. Its only tells are the
-- low door chime (below) and pale grey skin. workspace attribute DebugRelicGhostShape = "Ghost" | "FakeMonk" |
-- "FakeManager" forces a shape for testing.
local RELIC_GHOST_SHAPES: { { Shape: string, NpcId: string, DialogueKey: string, FakeOf: string? } } = {
	{ Shape = "Ghost", NpcId = "Ghost_RelicSeeker", DialogueKey = "prompt.relic_ghost_body" },
	{ Shape = "FakeMonk", NpcId = "Special_Monk", DialogueKey = "prompt.relic_monk_body", FakeOf = "Special_Monk" },
	{ Shape = "FakeManager", NpcId = "Special_Manager", DialogueKey = "prompt.relic_manager_body", FakeOf = "Special_Manager" },
}
local RELIC_FAKE_SKIN_TINT = Color3.new(0.78, 0.84, 0.9) -- multiplies the skin texture: drains the warmth to ashen grey
local RELIC_FAKE_SKIN_PARTS = { Head = true, Torso = true, ["Left Arm"] = true, ["Right Arm"] = true }

local function tintRelicFakeSkin(model: Model)
	for _, part in ipairs(model:GetChildren()) do
		if part:IsA("BasePart") and RELIC_FAKE_SKIN_PARTS[part.Name] then
			local sa = part:FindFirstChildOfClass("SurfaceAppearance")
			if sa then
				sa.Color = RELIC_FAKE_SKIN_TINT
			else -- fallback block rig: plain colours
				part.Color = part.Color:Lerp(Color3.fromRGB(168, 172, 176), 0.65)
			end
		end
	end
end

function NpcDirectorService:SpawnRelicGhostEncounter()
	if redLightFrozen then
		return
	end
	local spawnCF = CFrame.lookAt(StoreNavigationGraph.Nodes.OutsideSpawn, StoreNavigationGraph.Nodes.FrontDoor)
	local shape = RELIC_GHOST_SHAPES[math.random(1, #RELIC_GHOST_SHAPES)]
	local forced = workspace:GetAttribute("DebugRelicGhostShape")
	for _, s in ipairs(RELIC_GHOST_SHAPES) do
		if s.Shape == forced then
			shape = s
		end
	end
	local rec = self:SpawnNpc(shape.NpcId, spawnCF)
	if not rec then
		return
	end
	rec.EncounterType = "RelicGhost"
	rec.DialogueKey = shape.DialogueKey
	rec.RelicFakeOf = shape.FakeOf
	if rec.Model then
		-- docs/22 C1: the relic ghost talks at the counter and is no eye-contact ghost; looking at it while it asks for
		-- the Relic used to strike (RULE_10, from the SpecialGhost archetype) whatever the player pressed
		rec.Model:SetAttribute("EyeContactHazard", nil)
		if shape.FakeOf then
			tintRelicFakeSkin(rec.Model)
		end
	end
	rec.State = "Entering"

	local laneDef, qPos = self:EnqueueRecordAtLane(rec)
	local slot = laneDef.QueueSlots[math.clamp(qPos, 1, #laneDef.QueueSlots)]
	self:SetRecordPath(rec, { StoreNavigationGraph.Nodes.FrontDoor }, StoreNavigationGraph.Nodes.A3_S, function()
		if not activeNpcs[rec.RuntimeId] then
			return
		end
		rec.LastNodeId = "FrontDoor"
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDoorChime",
			Position = DOOR_CHIME_POS,
			Pitch = 0.72,
		})
		rec.State = "WalkingToCounter"
		local curPos = if rec.Model then rec.Model:GetPivot().Position else StoreNavigationGraph.Nodes.FrontDoor
		local path = StoreNavigationGraph.BuildPathToPosition(curPos, "FrontDoor", slot.NodeId, slot.StandPos)
		rec.LastNodeId = slot.NodeId
		self:SetRecordPath(rec, path, slot.LookAtPos, function()
			if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
				return
			end
			if (rec.QueuePos or 1) == 1 then
				promoteToCounterHead(self, rec, laneDef)
			else
				rec.State = "Queuing"
			end
		end)
	end)
end

function NpcDirectorService:SpawnRelicCollectorEncounter()
	if redLightFrozen then
		return
	end
	local pickId = if math.random() < 0.5 then "Special_Monk" else "Special_Manager"
	local spawnCF = CFrame.lookAt(StoreNavigationGraph.Nodes.OutsideSpawn, StoreNavigationGraph.Nodes.FrontDoor)
	local rec = self:SpawnNpc(pickId, spawnCF)
	if not rec then
		return
	end
	rec.EncounterType = "RelicCollector"
	rec.DialogueKey = if pickId == "Special_Monk" then "prompt.relic_monk_body" else "prompt.relic_manager_body"
	rec.State = "Entering"

	local laneDef, qPos = self:EnqueueRecordAtLane(rec)
	local slot = laneDef.QueueSlots[math.clamp(qPos, 1, #laneDef.QueueSlots)]
	self:SetRecordPath(rec, { StoreNavigationGraph.Nodes.FrontDoor }, StoreNavigationGraph.Nodes.A3_S, function()
		if not activeNpcs[rec.RuntimeId] then
			return
		end
		rec.LastNodeId = "FrontDoor"
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDoorChime",
			Position = DOOR_CHIME_POS,
			Pitch = 1.05,
		})
		rec.State = "WalkingToCounter"
		local curPos = if rec.Model then rec.Model:GetPivot().Position else StoreNavigationGraph.Nodes.FrontDoor
		local path = StoreNavigationGraph.BuildPathToPosition(curPos, "FrontDoor", slot.NodeId, slot.StandPos)
		rec.LastNodeId = slot.NodeId
		self:SetRecordPath(rec, path, slot.LookAtPos, function()
			if not activeNpcs[rec.RuntimeId] or rec.Resolved or rec.State == "Leaving" then
				return
			end
			if (rec.QueuePos or 1) == 1 then
				promoteToCounterHead(self, rec, laneDef)
			else
				rec.State = "Queuing"
			end
		end)
	end)
end

function NpcDirectorService:DespawnNpc(runtimeId: string)
	local record = activeNpcs[runtimeId]
	if not record then
		return
	end
	local leavingLane = record.CashierLane
	local shouldClearPos = not record.CheckoutCompleted
		and (record.EncounterType == "NormalCheckout" or record.EncounterType == "ProductRequest")
	self:RemoveFromLaneQueue(record)
	if shouldClearPos and leavingLane and storeDutyService and storeDutyService.ClearPosLaneOrder then
		storeDutyService:ClearPosLaneOrder(leavingLane)
	end
	activeNpcs[runtimeId] = nil
	if storeDutyService and storeDutyService.ClearCustomerMicrowaveOrder then
		storeDutyService:ClearCustomerMicrowaveOrder(runtimeId)
	end
	clearRecordProps(record)
	Remotes.GetEvent("Shift", "NpcPromptAction"):FireAllClients({
		Action = "ForceClose",
		RuntimeId = runtimeId,
	})
	Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireAllClients({
		Action = "ForceClose",
		RuntimeId = runtimeId,
	})
	if record.Model then
		record.Model:Destroy()
		record.Model = nil
	end
end

function NpcDirectorService:GetPendingCheckoutCount(): number
	local count = 0
	for _, record in pairs(activeNpcs) do
		if ShiftClosingPolicy.IsPendingCustomer(record) then
			count += 1
		end
	end
	return count
end

function NpcDirectorService:HasClosingWalkoutInProgress(): boolean
	local now = os.clock()
	local doorX = StoreNavigationGraph.Nodes.FrontDoor.X
	local outsideX = StoreNavigationGraph.Nodes.OutsideSpawn.X
	local exitClearX = math.min(outsideX - 2.0, doorX + 6.0)
	for _, rec in pairs(activeNpcs) do
		local graceUntil = rec.ClosingWalkoutGraceUntil
		if graceUntil then
			if now >= graceUntil or rec.State ~= "Leaving" then
				rec.ClosingWalkoutGraceUntil = nil
			else
				local mdl = rec.Model
				if not mdl or not mdl.Parent then
					rec.ClosingWalkoutGraceUntil = nil
				else
					local pos = mdl:GetPivot().Position
					if rec.LastNodeId ~= "FrontDoor" or pos.X < exitClearX then
						return true
					end
					rec.ClosingWalkoutGraceUntil = nil
				end
			end
		end
	end
	return false
end

function NpcDirectorService:NotifyClosingCapReached()
	if closingCapReached then
		return
	end
	closingCapReached = true

	local now = os.clock()
	local nonPendingIds: { string } = {}
	local forceLeaveRecs: { ActiveNpcRecord } = {}

	for runtimeId, rec in pairs(activeNpcs) do
		if ShiftClosingPolicy.IsPendingCustomer(rec) then
			if rec.Resolved then
				table.insert(forceLeaveRecs, rec)
			elseif rec.ClosingCapDeadline == nil then
				rec.ClosingCapDeadline = now + CLOSING_CAP_WAIT_SECONDS
			end
		elseif rec.EncounterType ~= "NormalCheckout" and rec.EncounterType ~= "ProductRequest" then
			table.insert(nonPendingIds, runtimeId)
		end
	end

	for _, rid in ipairs(nonPendingIds) do
		self:DespawnNpc(rid)
	end
	for _, rec in ipairs(forceLeaveRecs) do
		self:StartLeaveStore(rec)
	end
end

function NpcDirectorService:BeginClosing()
	relicSequenceToken += 1
	relicSequenceActive = false
	relicSequenceCompleted = true

	-- Despawning invalidates arrival and encounter callbacks and releases occupied cashier slots.
	local encounterIds = {}
	for runtimeId, record in pairs(activeNpcs) do
		if record.EncounterType ~= "NormalCheckout" and record.EncounterType ~= "ProductRequest" then
			table.insert(encounterIds, runtimeId)
		end
	end
	for _, runtimeId in ipairs(encounterIds) do
		self:DespawnNpc(runtimeId)
	end
end

function NpcDirectorService:ResetForNewShift()
	closingCapReached = false
	redLightFrozen = false
	table.clear(manualOpenByPlayer)
	relicSequenceToken += 1
	relicSequenceActive = false
	relicSequenceCompleted = false
	relicFirstSide = nil
	relicWave1Spawned = false
	relicWave2Spawned = false
	relicWave1At = 0
	relicWave2At = 0
	lastPrankGhostClock = 0
	local ids = {}
	for runtimeId in pairs(activeNpcs) do
		table.insert(ids, runtimeId)
	end
	for _, runtimeId in ipairs(ids) do
		self:DespawnNpc(runtimeId)
	end
	table.clear(laneQueues[1])
	table.clear(laneQueues[2])
	if storeDutyService and storeDutyService.SetCashierLaneReady then
		storeDutyService:SetCashierLaneReady(1, false)
		storeDutyService:SetCashierLaneReady(2, false)
	end
	Remotes.GetEvent("Shift", "NpcPromptAction"):FireAllClients({
		Action = "ForceClose",
	})
	Remotes.GetEvent("Shift", "CounterCheckoutAction"):FireAllClients({
		Action = "ForceClose",
	})
end

function NpcDirectorService:OnEndlessNewNight()
	closingCapReached = false
	relicSequenceToken += 1
	relicSequenceActive = false
	relicSequenceCompleted = false
	relicFirstSide = nil
	relicWave1Spawned = false
	relicWave2Spawned = false
	relicWave1At = 0
	relicWave2At = 0
	lastPrankGhostClock = 0
end

-- Frees any customer dialogue a player still holds open (they left the game or left the shift), so the
-- NPC's walk-out timer and other clerks are no longer blocked by DialogueOpenBy.
function NpcDirectorService:ReleasePlayer(player: Player)
	manualOpenByPlayer[player] = nil
	for _, rec in pairs(activeNpcs) do
		if rec.DialogueOpenBy == player then
			rec.DialogueOpenBy = nil
		end
		if rec.MealHolderPlayer == player then
			rec.MealHolderPlayer = nil
		end
	end
end

function NpcDirectorService:GetActiveNpcs(): { [string]: ActiveNpcRecord }
	return activeNpcs
end

return NpcDirectorService
