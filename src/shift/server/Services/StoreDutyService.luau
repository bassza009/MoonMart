--!strict
--[[
	Moon Mart — Unified Store Duties Service
	- Dual independent Cashier stations (CashierLane 1 & 2)
	- Dual independent Microwave units locked until a customer orders a heated item
	- Signless per-shift shuffled retail shelf categories & randomized single-category variants
	- 1-time per-player claimable equipment stands (Flashlight & UV Glasses)
	- Rule 2/3/4/5/8/12 stations + 3 new interactive random events (ShelfPoltergeistDrop, PhantomPhoneRing, FreezerDoorSurge)
	- Red-light hunt status for the HUD + its hiding rule (docs/19: the 10.2 stock-crate ritual was removed)
	- Per-shift performance telemetry for End-of-Shift Summary & Rewards + ResetForNewShift()
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.Shared
local CharacterDialogueConfig = require(Shared.Config.CharacterDialogueConfig)
local ProductsConfig = require(Shared.Config.ProductsConfig)
local StoreDutiesConfig = require(Shared.Config.StoreDutiesConfig)
local StoreNavigationGraph = require(Shared.Config.StoreNavigationGraph)
local EquipmentConfig = require(Shared.Config.EquipmentConfig)
local Constants = require(Shared.Constants)
local PromptMeta = require(Shared.Network.PromptMeta)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local StorePower = require(script.Parent.StorePower)
local NightPacing = require(script.Parent.NightPacing)
local GhostScares = require(script.Parent.GhostScares)
local HaunterEncounter = require(script.Parent.ShiftHaunterEncounter)
local NpcCastModels = require(script.Parent.NpcCastModels)
local DeliveryTruckRun = require(script.Parent.DeliveryTruckRun)

type ServiceRegistry = Types.ServiceRegistry
type StoreDutyId = Types.StoreDutyId
type ProductZoneDef = ProductsConfig.ProductZoneDef

-- Physical meal order lifecycle:
-- Cold (in clerk inventory as "ColdMeal") -> Heating (inside a microwave) -> Ready (waiting in microwave)
-- -> Hot (in clerk inventory as "HotMeal") -> delivered to the waiting customer via counter dialogue
local TweenService = game:GetService("TweenService")

export type MicrowaveOrder = {
	RuntimeId: string,
	ItemsText: string,
	TotalPrice: number,
	TemplateName: string,
	Stage: "Cold" | "Heating" | "Ready" | "Hot",
	Holder: Player?,
}

type MicrowaveUnitState = {
	UnitIndex: number,
	Model: Instance,
	Prompt: ProximityPrompt?,
	Busy: boolean,
	CurrentOrder: MicrowaveOrder?,
	ReadyOrder: MicrowaveOrder?,
	CookEndsAt: number?,
	Operator: Player?,
}

type SlotAnchor = {
	BottomPos: Vector3,
	Yaw: number,
}

local StoreDutyService = {
	Name = "StoreDutyService",
}

local strikeService: any = nil
local ruleEngineService: any = nil
local inventoryService: any = nil
local profileStoreService: any = nil
local shiftStateService: any = nil
local eventDirectorService: any = nil
local uniformService: any = nil
local npcDirectorService: any = nil
local doorService: any = nil

local completedDutiesCount = 0
local lastInteractClock: { [Player]: number } = {}
local activeChoreBusyUntil: { [Player]: number } = {}

-- Per-shift summary telemetry
local shiftStats = {
	CustomersServed = 0,
	OrdersMicrowaved = 0,
	ShelvesRestocked = 0,
	SpillsCleaned = 0,
	AnomaliesBagged = 0,
	RandomEventsHandled = 0,
	RevenueBaht = 0,
	CashGradePenalty = 0,
}

-- Dual Microwave state
local microwaveUnits: { [Instance]: MicrowaveUnitState } = {}
local mealOrders: { MicrowaveOrder } = {}
local microwaveSeqTokens: { [Instance]: number } = {}

local dumpDone0300 = false
local deliveryDone0300 = false
local lastObservedHour = 0

-- Shared Team Relic Inventory (03:00 delivery -> refused to Ghost, handed to Monk/Manager)
local sharedRelicCount = 0
local relicPurifiedThisShift = false
local unlockedTodo: { [Player]: boolean } = {}
local unlockedRules: { [Player]: boolean } = {}
local activeDeliveryTruck: Model? = nil
local activeDeliveryDriverModel: Model? = nil
local activeDeliveryRun: DeliveryTruckRun.Run? = nil -- the real 03:00 truck while it is here (DeliveryTruckRun.luau)
local cashierPromptsByLane: { [number]: ProximityPrompt } = {}
local cashierReadyByLane: { [number]: boolean } = {}
local staffMiniFridgePrompts: { [Instance]: ProximityPrompt } = {}
local lastFridgeTriggerClock: { [Player]: number } = {}
local freeTimeFridgeCallback: ((Player) -> ())? = nil

export type PosItemEntry = {
	ProductNameKey: string,
	PriceBaht: number,
}

export type PosLaneMode = "Idle" | "Active" | "Hold" | "Change" | "Paid"

export type PosLaneState = {
	Mode: PosLaneMode,
	Items: { PosItemEntry },
	TotalPrice: number,
	DrawerPulseSeq: number,
	ScanExpectedCount: number?,
	DrawerOpen: boolean?,
	ReceivedBaht: number?,
	ChangeDueBaht: number?,
	HideChangeDue: boolean?,
	ChangeGivenBaht: number?,
}

local function createEmptyPosLaneState(): PosLaneState
	return {
		Mode = "Idle",
		Items = {},
		TotalPrice = 0,
		DrawerPulseSeq = 0,
		ScanExpectedCount = nil,
		DrawerOpen = false,
		ReceivedBaht = nil,
		ChangeDueBaht = nil,
		HideChangeDue = false,
		ChangeGivenBaht = nil,
	}
end

local posLaneStates: { [number]: PosLaneState } = {
	[1] = createEmptyPosLaneState(),
	[2] = createEmptyPosLaneState(),
}
local posLaneStateTokens: { [number]: number } = { [1] = 0, [2] = 0 }

-- Shelf stock state (Rule 8) & Dynamic Randomized Slots
local shelfInsts: { Instance } = {}
local shelfStock: { [Instance]: number } = {}
local shelfEmptyTimer: { [Instance]: number } = {}
local shelfSlots: { [Instance]: { Model } } = {}
local shelfPrompts: { [Instance]: { ProximityPrompt } } = {}
local cachedSlotAnchors: { [Instance]: { SlotAnchor } } = {}
local fixtureByName: { [string]: Instance } = {}
local fixtureZoneMap: { [string]: ProductZoneDef } = {}
local decayAccumulator = 0
local randomizeVersion = 0

-- Spill, Persistent Store Trash & Anomaly state (Rule 2) + Walkable random store floor rects
local DYNAMIC_HAZARDS_FOLDER = "DynamicStoreHazards"
local PERSISTENT_TRASH_FOLDER = "PersistentStoreTrash"
local WALKABLE_STORE_RECTS: { { MinX: number, MaxX: number, MinZ: number, MaxZ: number } } = {
	{ MinX = -14.5, MaxX = 24.5, MinZ = 25.5, MaxZ = 33.0 },   -- South Promenade
	{ MinX = -14.5, MaxX = 24.5, MinZ = -14.2, MaxZ = -11.2 }, -- North Freezer Promenade
	{ MinX = -14.5, MaxX = 24.5, MinZ = 2.8, MaxZ = 6.2 },     -- Mid Cross-Aisle
	{ MinX = -14.5, MaxX = -10.2, MinZ = -13.0, MaxZ = 30.0 }, -- West Aisle A0
	{ MinX = -4.8, MaxX = -0.2, MinZ = -13.0, MaxZ = 30.0 },   -- Aisle A1
	{ MinX = 6.2, MaxX = 11.8, MinZ = -13.0, MaxZ = 30.0 },    -- Aisle A2
	{ MinX = 17.2, MaxX = 24.5, MinZ = -13.0, MaxZ = 30.0 },   -- East Aisle A3
}
local spillSpots: { Instance } = {}
local activeSpillDeadlines: { [Instance]: number } = {}
local activeStoreTrash: { [Instance]: boolean } = {}
local trashSpawnAccum = 0
local trashOverloadSeconds = 0
local anomalySpots: { Instance } = {}
local activeAnomalyProps: { [Instance]: { Deadline: number, Invisible: boolean, VisualPart: Instance? } } = {}
local dynamicHazardSpots: { [Instance]: boolean } = {}

-- Backdoor delivery state (Rule 5)
local activeDeliveryWindow: {
	Active: boolean,
	IsReal: boolean,
	ExpiresAt: number,
	DriverReady: boolean,
	DoorOpened: boolean,
} = {
	Active = false,
	IsReal = false,
	ExpiresAt = 0,
	DriverReady = false,
	DoorOpened = false,
}
local activeDeliveryPrompt: ProximityPrompt? = nil
local activeDeliveryDialogToken = 0
local activeDeliveryRuntimeId = ""
local activeDeliveryDialogPlayer: Player? = nil

-- New Random Event state (PhantomPhoneRing ??? & FreezerDoorSurge)
local storePhoneInst: Instance? = nil
local storePhonePrompt: ProximityPrompt? = nil
local phoneRingActive = false
local phoneRingToken = 0
local phoneCallCategory: "RealManager" | "SpoofManagerGhost" | "UnknownGhost" | "ObviousNonManager" = "RealManager"
local phoneCallerKey = "prompt.phone_caller_manager"
local activePhoneRuntimeId = ""
local activePhonePlayer: Player? = nil

local function stopStorePhoneRingLoop()
	workspace:SetAttribute("StorePhoneRinging", false)
	workspace:SetAttribute("StorePhoneCallerKey", "")
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		StopLoopKey = "StorePhoneRing",
		FadeOut = 0.08,
	})
end

type FreezerPanelDoor = {
	Model: Model,
	ClosedPivot: CFrame,
	SwingAngle: number,
	DoorPart: BasePart,
	Prompt: ProximityPrompt?,
	AlphaVal: NumberValue,
}
type FreezerOpenState = {
	UnitModel: Instance,
	Panel: FreezerPanelDoor,
	Mist: ParticleEmitter?,
	ActiveTween: Tween?,
}
local freezerDoors: { { Model: Instance, Panels: { FreezerPanelDoor } } } = {}
local openFreezerEntry: FreezerOpenState? = nil

local function getTargetPartAndPos(inst: Instance): (BasePart?, Vector3?)
	if inst:IsA("BasePart") then
		return inst, inst.Position
	elseif inst:IsA("Model") then
		local primary = inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart")
		if primary then
			return primary, primary.Position
		end
	end
	return nil, nil
end

local function distanceToInstanceSurface(point: Vector3, inst: Instance): number
	if inst:IsA("Model") then
		local cf, sz = inst:GetBoundingBox()
		local localPt = cf:PointToObjectSpace(point)
		local half = sz * 0.5
		local clamped = Vector3.new(
			math.clamp(localPt.X, -half.X, half.X),
			math.clamp(localPt.Y, -half.Y, half.Y),
			math.clamp(localPt.Z, -half.Z, half.Z)
		)
		return (cf:PointToWorldSpace(clamped) - point).Magnitude
	elseif inst:IsA("BasePart") then
		local cf = inst.CFrame
		local half = inst.Size * 0.5
		local localPt = cf:PointToObjectSpace(point)
		local clamped = Vector3.new(
			math.clamp(localPt.X, -half.X, half.X),
			math.clamp(localPt.Y, -half.Y, half.Y),
			math.clamp(localPt.Z, -half.Z, half.Z)
		)
		return (cf:PointToWorldSpace(clamped) - point).Magnitude
	end
	return math.huge
end

local function computeStructureWorldAABB(inst: Instance): (Vector3, Vector3)
	local minV = Vector3.new(math.huge, math.huge, math.huge)
	local maxV = Vector3.new(-math.huge, -math.huge, -math.huge)
	local found = false
	local prodFolder = inst:FindFirstChild("ShelfProducts")
	for _, d in ipairs(inst:GetDescendants()) do
		if d:IsA("BasePart") and d.Transparency < 0.99 and (not prodFolder or not d:IsDescendantOf(prodFolder)) then
			found = true
			local cf = d.CFrame
			local hs = d.Size * 0.5
			local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
			local ext = Vector3.new(
				math.abs(r.X) * hs.X + math.abs(u.X) * hs.Y + math.abs(l.X) * hs.Z,
				math.abs(r.Y) * hs.X + math.abs(u.Y) * hs.Y + math.abs(l.Y) * hs.Z,
				math.abs(r.Z) * hs.X + math.abs(u.Z) * hs.Y + math.abs(l.Z) * hs.Z
			)
			minV = minV:Min(cf.Position - ext)
			maxV = maxV:Max(cf.Position + ext)
		end
	end
	if not found then
		if inst:IsA("Model") then
			local cf, sz = inst:GetBoundingBox()
			return cf.Position - sz * 0.5, cf.Position + sz * 0.5
		elseif inst:IsA("BasePart") then
			return inst.Position - inst.Size * 0.5, inst.Position + inst.Size * 0.5
		end
		return Vector3.zero, Vector3.zero
	end
	return minV, maxV
end

local function getPromptAnchorPart(inst: Instance): BasePart?
	if inst:IsA("BasePart") then
		return inst
	elseif inst:IsA("Model") then
		return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart")
	end
	return nil
end

type PromptPointSpec = {
	Name: string,
	Pos: Vector3,
}

local function ensurePerimeterPrompts(
	inst: Instance,
	points: { PromptPointSpec },
	actionText: string,
	objectText: string,
	maxDist: number
): { ProximityPrompt }
	local expectedNames: { [string]: boolean } = {}
	for _, pt in ipairs(points) do
		expectedNames[pt.Name] = true
	end

	-- Remove stale center/single prompts that can sit inside opaque geometry
	for _, desc in ipairs(inst:GetDescendants()) do
		if desc:IsA("Attachment") and (desc.Name == Constants.Attachments.PromptPoint or (string.sub(desc.Name, 1, 12) == "PromptPoint_" and not expectedNames[desc.Name])) then
			desc:Destroy()
		elseif desc:IsA("ProximityPrompt") then
			local par = desc.Parent
			if not (par and par:IsA("Attachment") and expectedNames[par.Name]) then
				desc:Destroy()
			end
		end
	end

	local anchor = getPromptAnchorPart(inst)
	if not anchor then
		return {}
	end

	local created: { ProximityPrompt } = {}
	for _, pt in ipairs(points) do
		local att = anchor:FindFirstChild(pt.Name) :: Attachment?
		if not (att and att:IsA("Attachment")) then
			local newAtt = Instance.new("Attachment")
			newAtt.Name = pt.Name
			newAtt.Parent = anchor
			att = newAtt
		end
		assert(att, "Failed to allocate perimeter attachment")
		att.WorldPosition = pt.Pos

		local prompt = att:FindFirstChildOfClass("ProximityPrompt")
		if not prompt then
			local newPrompt = Instance.new("ProximityPrompt")
			newPrompt.Name = pt.Name
			newPrompt.Parent = att
			prompt = newPrompt
		end
		assert(prompt, "Failed to allocate perimeter prompt")
		prompt.RequiresLineOfSight = true
		prompt.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
		PromptMeta.Apply(prompt, actionText, objectText)
		prompt.MaxActivationDistance = maxDist
		prompt.HoldDuration = 0
		prompt.Enabled = true
		table.insert(created, prompt)
	end
	return created
end

local function updateShelfPromptTexts(shelf: Instance)
	local pct = math.floor(shelfStock[shelf] or 100)
	local zoneId = tostring(shelf:GetAttribute(Constants.Attributes.ProductZoneId) or "")
	local zoneDef = if zoneId ~= "" then ProductsConfig.ByZoneId[zoneId] else nil
	local objKey = if zoneDef then "obj.shelf_zone" else "obj.shelf"
	local objArgs: { [string]: string | number }? = if zoneDef then { zone = "@" .. zoneDef.ZoneNameKey } else nil
	local list = shelfPrompts[shelf]
	if list then
		for _, prompt in ipairs(list) do
			if prompt and prompt.Parent then
				PromptMeta.Apply(prompt, "prompt.restock_shelf", objKey, { pct = pct }, objArgs)
			end
		end
	end
	local fallback = shelf:FindFirstChildWhichIsA("ProximityPrompt", true)
	if fallback then
		PromptMeta.Apply(fallback, "prompt.restock_shelf", objKey, { pct = pct }, objArgs)
	end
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

-- docs/24 I: a floor anomaly is one of these four models at random (ServerStorage.AssetTemplates.Anomalies),
-- lying where the old glowing ball was. Any that are missing are skipped; with none left it falls back to the ball.
local ANOMALY_MODELS = { "item_cursed_doll", "item_raw_meat_unlabeled", "item_wet_mystery_box", "item_trash_bag_bloody" }
local function pickAnomalyTemplate(): Model?
	local templates = ServerStorage:FindFirstChild("AssetTemplates")
	local folder = if templates then templates:FindFirstChild("Anomalies") else nil
	if not folder then
		return nil
	end
	local found: { Model } = {}
	for _, name in ipairs(ANOMALY_MODELS) do
		local tpl = folder:FindFirstChild(name)
		if tpl and tpl:IsA("Model") then
			table.insert(found, tpl)
		end
	end
	return if #found > 0 then found[math.random(1, #found)] else nil
end

local function setProductSlotVisible(slotModel: Model, visible: boolean)
	slotModel:SetAttribute("SlotTaken", not visible)
	for _, d in ipairs(slotModel:GetDescendants()) do
		if d:IsA("BasePart") then
			local orig = tonumber(d:GetAttribute("OrigTransparency")) or 0
			d.Transparency = if visible then orig else 1
		elseif d:IsA("Decal") or d:IsA("Texture") then
			d.Transparency = if visible then 0 else 1
		elseif d:IsA("SurfaceGui") then
			d.Enabled = visible
		end
	end
end

local function ensurePrompt(inst: Instance, actionText: string, objectText: string, maxDist: number?, enabled: boolean?): ProximityPrompt?
	local promptParent: Instance? = inst:FindFirstChild(Constants.Attachments.PromptPoint, true)
	if not promptParent then
		if inst:IsA("BasePart") then
			promptParent = inst
		elseif inst:IsA("Model") then
			promptParent = inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart")
		end
	end
	if not promptParent then
		return nil
	end

	local prompt = promptParent:FindFirstChildOfClass("ProximityPrompt")
	if not prompt then
		prompt = Instance.new("ProximityPrompt")
		assert(prompt, "Failed to create ProximityPrompt")
		prompt.Parent = promptParent
	end
	prompt.RequiresLineOfSight = true
	prompt.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
	PromptMeta.Apply(prompt, actionText, objectText)
	prompt.MaxActivationDistance = maxDist or 10
	prompt.HoldDuration = 0
	if enabled ~= nil then
		prompt.Enabled = enabled
	end
	return prompt
end

local function countColdMealsHeld(): number
	local n = 0
	for _, order in ipairs(mealOrders) do
		if order.Stage == "Cold" then
			n += 1
		end
	end
	return n
end

local function findMealOrder(runtimeId: string): (MicrowaveOrder?, number?)
	for idx, order in ipairs(mealOrders) do
		if order.RuntimeId == runtimeId then
			return order, idx
		end
	end
	return nil, nil
end

local function findHeldMealOrder(player: Player, stage: string): MicrowaveOrder?
	for _, order in ipairs(mealOrders) do
		if order.Holder == player and order.Stage == stage then
			return order
		end
	end
	return nil
end

local function refreshMicrowavePrompts()
	local coldCount = countColdMealsHeld()
	for _, unit in pairs(microwaveUnits) do
		local prompt = unit.Prompt
		if prompt then
			local objArgs = { unit = unit.UnitIndex }
			if StorePower.IsOut() then
				prompt.Enabled = true
				PromptMeta.Apply(prompt, "microwave.unit_prompt_idle", "obj.microwave", objArgs, objArgs)
			elseif unit.Busy then
				prompt.Enabled = false
				PromptMeta.Apply(prompt, "prompt.microwave_heating", "obj.microwave", nil, objArgs)
			elseif unit.ReadyOrder then
				prompt.Enabled = true
				PromptMeta.Apply(prompt, "prompt.microwave_collect", "obj.microwave", { items = unit.ReadyOrder.ItemsText }, objArgs)
			elseif coldCount > 0 then
				prompt.Enabled = true
				PromptMeta.Apply(prompt, "prompt.microwave_put", "obj.microwave", nil, objArgs)
			else
				prompt.Enabled = true
				PromptMeta.Apply(prompt, "prompt.microwave_wait", "obj.microwave", nil, objArgs)
			end
		end
	end
end

local function tintProductVariant(clone: Model, variantColor: Color3)
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("BasePart") then
			local origT = d.Transparency
			d:SetAttribute("OrigTransparency", origT)
			if origT < 0.1 and d.Material ~= Enum.Material.Metal then
				local _, s, v = d.Color:ToHSV()
				-- Recolor saturated primary body/wrapper parts while preserving white caps, dark seals & decals
				if s >= 0.18 and v >= 0.18 and not string.find(string.lower(d.Name), "cap") then
					d.Color = variantColor
				end
			end
		end
	end
end

local function isInActiveMoonMartStore(inst: Instance): boolean
	local greybox = workspace:FindFirstChild("MoonMartGreybox")
	return greybox ~= nil and inst:IsDescendantOf(greybox)
end

local function refreshMiniFridgePrompts(phaseOverride: string?)
	local phase = phaseOverride or (if shiftStateService then shiftStateService:GetPhase() else "TitleMenu")
	local enabled = phase == "PreShift"
	for fridgeInst, prompt in pairs(staffMiniFridgePrompts) do
		if fridgeInst.Parent and prompt.Parent then
			prompt.Enabled = enabled
		else
			staffMiniFridgePrompts[fridgeInst] = nil
		end
	end
end

local function bindStaffMiniFridge(fridge: Instance)
	if staffMiniFridgePrompts[fridge] or not isInActiveMoonMartStore(fridge) then
		return
	end
	if not CollectionService:HasTag(fridge, Constants.Tags.StaffMiniFridge) then
		CollectionService:AddTag(fridge, Constants.Tags.StaffMiniFridge)
	end

	local promptHost: Instance? = fridge:FindFirstChild(Constants.Attachments.PromptPoint, true)
	if not promptHost then
		local anchor: BasePart? = if fridge:IsA("BasePart")
			then fridge
			elseif fridge:IsA("Model") then (fridge.PrimaryPart or fridge:FindFirstChildWhichIsA("BasePart", true))
			else nil
		if not anchor then
			return
		end
		local minV, maxV: Vector3
		if fridge:IsA("Model") then
			minV, maxV = computeModelWorldAABB(fridge)
		else
			minV = anchor.Position - anchor.Size * 0.5
			maxV = anchor.Position + anchor.Size * 0.5
		end
		local att = Instance.new("Attachment")
		att.Name = Constants.Attachments.PromptPoint
		att.Parent = anchor
		att.WorldPosition = Vector3.new((minV.X + maxV.X) * 0.5, maxV.Y + 0.25, maxV.Z + 0.15)
		promptHost = att
	end
	if not promptHost then
		return
	end

	local prompt = promptHost:FindFirstChildOfClass("ProximityPrompt")
	if not prompt then
		prompt = Instance.new("ProximityPrompt")
		assert(prompt, "Failed to create StaffMiniFridge ProximityPrompt")
		prompt.Name = "FreeTimeFridgePrompt"
		prompt.Parent = promptHost
	end
	prompt.RequiresLineOfSight = true
	prompt.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
	prompt.MaxActivationDistance = 8
	prompt.HoldDuration = 0
	PromptMeta.Apply(prompt, "prompt.freetime_fridge", "obj.freetime_fridge")
	prompt.Enabled = shiftStateService ~= nil and shiftStateService:GetPhase() == "PreShift"
	staffMiniFridgePrompts[fridge] = prompt

	if not prompt:GetAttribute("BoundFreeTimeFridge") then
		prompt:SetAttribute("BoundFreeTimeFridge", true)
		prompt.Triggered:Connect(function(player: Player)
			if not shiftStateService or shiftStateService:GetPhase() ~= "PreShift" then
				refreshMiniFridgePrompts()
				return
			end
			if shiftStateService.IsParticipant and not shiftStateService:IsParticipant(player) then
				return
			end
			if strikeService and not strikeService:IsAlive(player) then
				return
			end
			local now = os.clock()
			if lastFridgeTriggerClock[player] and (now - lastFridgeTriggerClock[player]) < 0.35 then
				return
			end
			lastFridgeTriggerClock[player] = now
			if freeTimeFridgeCallback then
				freeTimeFridgeCallback(player)
			end
		end)
	end
end

function StoreDutyService:SetFreeTimeFridgeCallback(cb: ((Player) -> ())?)
	freeTimeFridgeCallback = cb
end

function StoreDutyService:OnShiftPhaseChanged(phase: string)
	refreshMiniFridgePrompts(phase)
end

function StoreDutyService:Init(registry: ServiceRegistry)
	strikeService = registry.StrikeService
	ruleEngineService = registry.RuleEngineService
	inventoryService = registry.InventoryService
	profileStoreService = registry.ProfileStoreService
	shiftStateService = registry.ShiftStateService
	eventDirectorService = registry.EventDirectorService
	uniformService = registry.UniformService
	npcDirectorService = registry.NpcDirectorService
	doorService = registry.DoorService

	for _, zone in ipairs(ProductsConfig.Zones) do
		fixtureZoneMap[zone.FixtureName] = zone
	end
end

function StoreDutyService:Start()
	-- docs/13 D: clients need the product models to show what's in a basket (ServerStorage doesn't replicate)
	local productsSrc = ServerStorage:FindFirstChild("AssetTemplates")
	productsSrc = if productsSrc then productsSrc:FindFirstChild("Products") else nil
	if productsSrc and not ReplicatedStorage:FindFirstChild("ProductTemplates") then
		local pub = Instance.new("Folder")
		pub.Name = "ProductTemplates"
		for _, tpl in ipairs(productsSrc:GetChildren()) do
			local copy = tpl:Clone()
			for _, d in ipairs(copy:GetDescendants()) do
				if d:IsA("LuaSourceContainer") or d:IsA("ProximityPrompt") then
					d:Destroy()
				end
			end
			copy.Parent = pub
		end
		pub.Parent = ReplicatedStorage
	end

	local interactRemote = Remotes.GetFunction("Shift", "InteractDuty")
	interactRemote.OnServerInvoke = function(player: Player, dutyId: unknown, targetInstance: unknown, actionArg: unknown)
		return self:HandleInteractDuty(player, dutyId, targetInstance, actionArg)
	end

	for dutyId, config in pairs(StoreDutiesConfig) do
		for _, inst in ipairs(CollectionService:GetTagged(config.TagName)) do
			self:BindStationInstance(dutyId :: StoreDutyId, inst)
		end
		CollectionService:GetInstanceAddedSignal(config.TagName):Connect(function(inst: Instance)
			self:BindStationInstance(dutyId :: StoreDutyId, inst)
		end)
	end

	self:SetupStoreLighting()
	for _, tagName in ipairs({ Constants.Tags.HideSpot, Constants.Tags.LightSwitch }) do
		for _, inst in ipairs(CollectionService:GetTagged(tagName)) do
			self:BindUtilityTag(tagName, inst)
		end
		CollectionService:GetInstanceAddedSignal(tagName):Connect(function(inst: Instance)
			self:BindUtilityTag(tagName, inst)
		end)
	end

	for _, src in ipairs(CollectionService:GetTagged(Constants.Tags.StockCrateSource)) do
		self:BindStockSource(src)
	end
	for _, spill in ipairs(CollectionService:GetTagged(Constants.Tags.CleanSpillPoint)) do
		self:BindSpillSpot(spill)
	end
	for _, anom in ipairs(CollectionService:GetTagged(Constants.Tags.AnomalousTrashSpawn)) do
		self:BindAnomalySpot(anom)
	end
	for _, dump in ipairs(CollectionService:GetTagged(Constants.Tags.DisposalDumpster)) do
		self:BindDumpster(dump)
	end
	for _, peep in ipairs(CollectionService:GetTagged(Constants.Tags.BackdoorPeephole)) do
		self:BindBackdoor(peep)
	end
	for _, freezer in ipairs(CollectionService:GetTagged(Constants.Tags.FreezerDoor)) do
		self:BindFreezerUnit(freezer)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.FreezerDoor):Connect(function(inst: Instance)
		self:BindFreezerUnit(inst)
	end)
	for _, phone in ipairs(CollectionService:GetTagged(Constants.Tags.StorePhone)) do
		self:BindStorePhone(phone)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.StorePhone):Connect(function(inst: Instance)
		self:BindStorePhone(inst)
	end)
	for _, eqStand in ipairs(CollectionService:GetTagged(Constants.Tags.EquipmentStation)) do
		self:BindEquipmentStation(eqStand)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.EquipmentStation):Connect(function(inst: Instance)
		self:BindEquipmentStation(inst)
	end)
	for _, basketInst in ipairs(CollectionService:GetTagged(Constants.Tags.ShoppingBasket)) do
		self:BindShoppingBasketWorld(basketInst)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.ShoppingBasket):Connect(function(inst: Instance)
		self:BindShoppingBasketWorld(inst)
	end)
	for _, bp in ipairs(CollectionService:GetTagged(Constants.Tags.BreakerPanel)) do
		self:BindStationInstance("SecurityUtilities", bp)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.BreakerPanel):Connect(function(inst: Instance)
		self:BindStationInstance("SecurityUtilities", inst)
	end)

	local watchedGreybox: Instance? = nil
	local function bindGreyboxFridges(greybox: Instance)
		if watchedGreybox == greybox then
			return
		end
		watchedGreybox = greybox
		for _, desc in ipairs(greybox:GetDescendants()) do
			if desc.Name == "StaffMiniFridge" or CollectionService:HasTag(desc, Constants.Tags.StaffMiniFridge) then
				bindStaffMiniFridge(desc)
			elseif desc.Name == "StockroomRedLightVent" then
				self:BindStockroomVent(desc)
			end
		end
		greybox.DescendantAdded:Connect(function(desc: Instance)
			if desc.Name == "StaffMiniFridge" or CollectionService:HasTag(desc, Constants.Tags.StaffMiniFridge) then
				task.defer(bindStaffMiniFridge, desc)
			elseif desc.Name == "StockroomRedLightVent" then
				task.defer(self.BindStockroomVent, self, desc)
			end
		end)
	end
	local existingGreybox = workspace:FindFirstChild("MoonMartGreybox")
	if existingGreybox then
		bindGreyboxFridges(existingGreybox)
	end
	workspace.ChildAdded:Connect(function(child: Instance)
		if child.Name == "MoonMartGreybox" then
			bindGreyboxFridges(child)
		end
	end)
	for _, taggedFridge in ipairs(CollectionService:GetTagged(Constants.Tags.StaffMiniFridge)) do
		bindStaffMiniFridge(taggedFridge)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.StaffMiniFridge):Connect(function(inst: Instance)
		bindStaffMiniFridge(inst)
	end)

	local function syncDocUnlocks(player: Player)
		Remotes.GetEvent("Shift", "DocUnlockSync"):FireClient(player, {
			TodoUnlocked = unlockedTodo[player] == true,
			RulesUnlocked = unlockedRules[player] == true,
		})
	end

	local function bindDocPickup(tagName: string, kind: "Todo" | "Rules", inst: Instance)
		local prompt = ensurePrompt(
			inst,
			if kind == "Todo" then "prompt.pick_todo" else "prompt.pick_rules",
			if kind == "Todo" then "obj.todo_sheet" else "obj.rules_manual",
			9,
			true
		)
		if prompt and not prompt:GetAttribute("BoundDocPickup") then
			prompt:SetAttribute("BoundDocPickup", true)
			prompt.Triggered:Connect(function(player: Player)
				if strikeService and not strikeService:IsAlive(player) then
					return
				end
				if kind == "Todo" then
					unlockedTodo[player] = true
				else
					unlockedRules[player] = true
				end
				syncDocUnlocks(player)
				Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
					CueId = "SfxPageFlip",
					Pitch = 1.08,
				})
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = if kind == "Todo" then "doc.todo_unlocked" else "doc.rules_unlocked",
					Severity = "Info",
				})
			end)
		end
	end

	for _, tp in ipairs(CollectionService:GetTagged(Constants.Tags.TodoPickup)) do
		bindDocPickup(Constants.Tags.TodoPickup, "Todo", tp)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.TodoPickup):Connect(function(inst: Instance)
		bindDocPickup(Constants.Tags.TodoPickup, "Todo", inst)
	end)
	for _, rp in ipairs(CollectionService:GetTagged(Constants.Tags.RulesPickup)) do
		bindDocPickup(Constants.Tags.RulesPickup, "Rules", rp)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.RulesPickup):Connect(function(inst: Instance)
		bindDocPickup(Constants.Tags.RulesPickup, "Rules", inst)
	end)

	Players.PlayerAdded:Connect(function(player: Player)
		task.defer(syncDocUnlocks, player)
	end)

	-- Clear any held microwave meal orders when a clerk disconnects mid-order
	Players.PlayerRemoving:Connect(function(leavingPlayer: Player)
		unlockedTodo[leavingPlayer] = nil
		unlockedRules[leavingPlayer] = nil
		self:ReleasePlayer(leavingPlayer)
	end)

	-- Hidden players can always leave with E / the on-screen exit button, even when the spot's prompt is blocked
	Remotes.GetEvent("Shift", "HideExit").OnServerEvent:Connect(function(player: Player)
		self:ExitHideSpot(player)
	end)
	task.spawn(function()
		while true do
			task.wait(0.5)
			self:SweepHideOccupants()
			self:EnforceRedLightHiding()
		end
	end)

	-- Periodic background tick for Shelf decay, Spill deadlines & Anomaly deadlines
	task.spawn(function()
		local elapsed = 0
		while true do
			local dt = task.wait(1)
			elapsed += dt
			self:TickDuties(dt, elapsed)
		end
	end)
end

function StoreDutyService:CacheFixtureSlots(inst: Instance)
	fixtureByName[inst.Name] = inst
	local folder = inst:FindFirstChild("ShelfProducts")
	local slots: { Model } = {}
	if folder then
		for _, child in ipairs(folder:GetChildren()) do
			if child:IsA("Model") and string.sub(child.Name, 1, 11) == "ProductSlot" then
				for _, d in ipairs(child:GetDescendants()) do
					if d:IsA("BasePart") then
						d.CanCollide = false
						d.CanQuery = false
					end
				end
				setProductSlotVisible(child, true)
				table.insert(slots, child)
			end
		end
	end
	table.sort(slots, function(a: Model, b: Model)
		local na = tonumber(string.match(a.Name, "%d+")) or 0
		local nb = tonumber(string.match(b.Name, "%d+")) or 0
		return na < nb
	end)
	shelfSlots[inst] = slots

	-- Capture initial exact shelf placement anchors ONCE before any per-shift randomization
	if not cachedSlotAnchors[inst] and #slots > 0 then
		local anchors: { SlotAnchor } = {}
		for _, s in ipairs(slots) do
			local cf, sz = s:GetBoundingBox()
			local _, yaw, _ = s:GetPivot():ToOrientation()
			table.insert(anchors, {
				BottomPos = Vector3.new(cf.Position.X, cf.Position.Y - sz.Y * 0.5, cf.Position.Z),
				Yaw = yaw,
			})
		end
		cachedSlotAnchors[inst] = anchors
	end
end

function StoreDutyService:GetActiveZoneForFixture(fixtureName: string): ProductZoneDef?
	return fixtureZoneMap[fixtureName] or ProductsConfig.ByFixtureName[fixtureName]
end

function StoreDutyService:GetFixtureForZone(zoneId: string): string?
	for fname, zoneDef in pairs(fixtureZoneMap) do
		if zoneDef.ZoneId == zoneId then
			return fname
		end
	end
	local def = ProductsConfig.ByZoneId[zoneId]
	return if def then def.FixtureName else nil
end

local SHELF_SIGN_PALETTE: { [string]: Color3 } = {
	Snacks = Color3.fromRGB(196, 106, 30),
	InstantNoodles = Color3.fromRGB(186, 54, 48),
	BottledWater = Color3.fromRGB(40, 118, 176),
	DailyEssentials = Color3.fromRGB(48, 128, 116),
	Bakery = Color3.fromRGB(158, 114, 48),
	ReadyMeals = Color3.fromRGB(174, 62, 38),
}

local SHELF_SIGN_SHORT_EN: { [string]: string } = {
	Snacks = "SNACKS",
	InstantNoodles = "NOODLES",
	BottledWater = "WATER",
	DailyEssentials = "ESSENTIALS",
	Bakery = "BAKERY",
	ReadyMeals = "HOT FOOD",
}

local SHELF_SIGN_SHORT_TH: { [string]: string } = {
	Snacks = "ขนมขบเคี้ยว",
	InstantNoodles = "บะหมี่กึ่งฯ",
	BottledWater = "น้ำดื่ม",
	DailyEssentials = "ของใช้ประจำวัน",
	Bakery = "เบเกอรี่",
	ReadyMeals = "อาหารพร้อมทาน",
}

local function getShortShelfSignEn(zoneDef: ProductsConfig.ProductZoneDef): string
	return SHELF_SIGN_SHORT_EN[zoneDef.ZoneId] or zoneDef.ZoneSignShortEn
end

local function getShortShelfSignTh(zoneDef: ProductsConfig.ProductZoneDef): string
	return SHELF_SIGN_SHORT_TH[zoneDef.ZoneId] or i18n.Translate(zoneDef.ZoneNameKey)
end

local function updateFlagshipSignPart(signPart: BasePart, bgCol: Color3?, titleText: string, subText: string?, subCol: Color3?)
	local resolvedBg = bgCol or signPart.Color
	signPart.Color = resolvedBg
	-- Determine ink polarity from background luminance (modern acrylic black-on-white vs white-on-black)
	local luma = resolvedBg.R * 0.299 + resolvedBg.G * 0.587 + resolvedBg.B * 0.114
	local isLightPlate = luma > 0.55
	local inkCol = if isLightPlate then Color3.fromRGB(20, 22, 26) else Color3.fromRGB(246, 246, 244)
	local shadowCol = if isLightPlate then Color3.fromRGB(168, 170, 174) else Color3.fromRGB(8, 9, 12)
	local rimCol = if isLightPlate then Color3.fromRGB(206, 206, 204) else Color3.fromRGB(58, 60, 66)

	-- Collect existing SurfaceGui face/style definitions, then recreate each SurfaceGui fresh
	-- so Roblox's client GPU SurfaceGui texture cache always re-rasterizes the new text cleanly!
	type GuiSpec = {
		name: string,
		face: Enum.NormalId,
		pps: number,
		lightInf: number,
		pxOffset: number,
	}
	local s = signPart.Size
	local specs: { GuiSpec } = {}
	local oldGuis: { SurfaceGui } = {}
	for _, gui in ipairs(signPart:GetChildren()) do
		if gui:IsA("SurfaceGui") then
			local face = gui.Face
			local faceH = if face == Enum.NormalId.Top or face == Enum.NormalId.Bottom then s.Z else s.Y
			local pps = math.clamp(math.floor(210 / math.max(faceH, 0.25)), 48, 220)
			local pxOffset = math.max(2, math.floor(pps * faceH * 0.015 + 0.5))
			table.insert(specs, {
				name = gui.Name,
				face = face,
				pps = pps,
				lightInf = gui.LightInfluence,
				pxOffset = pxOffset,
			})
			table.insert(oldGuis, gui)
		end
	end
	for _, oldGui in ipairs(oldGuis) do
		oldGui:Destroy()
	end
	for _, sp in ipairs(specs) do
		local gui = Instance.new("SurfaceGui")
		gui.Name = sp.name
		gui.Face = sp.face
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = sp.pps
		gui.LightInfluence = sp.lightInf
		gui.ClipsDescendants = true
		gui.AutoLocalize = false

		local frame = Instance.new("Frame")
		frame.Name = "SignFrame"
		frame.Size = UDim2.fromScale(1, 1)
		frame.BackgroundColor3 = resolvedBg
		frame.BorderSizePixel = 0
		frame.ClipsDescendants = true
		frame.Parent = gui

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.06, 0)
		corner.Parent = frame

		local stroke = Instance.new("UIStroke")
		stroke.Color = rimCol
		stroke.Thickness = 2
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Parent = frame

		local hasSub = subText ~= nil and subText ~= ""

		local function addRaisedText(name: string, text: string, pos: UDim2, size: UDim2, font: Enum.Font, col: Color3)
			local sh = Instance.new("TextLabel")
			sh.Name = name .. "Shadow"
			sh.Size = size
			sh.Position = pos + UDim2.fromOffset(sp.pxOffset, sp.pxOffset + 1)
			sh.BackgroundTransparency = 1
			sh.Font = font
			sh.TextWrapped = true
			sh.TextScaled = true
			sh.TextColor3 = shadowCol
			sh.TextTransparency = 0.25
			sh.AutoLocalize = false
			sh.ZIndex = 1
			sh.Text = text
			sh.Parent = frame

			local lbl = Instance.new("TextLabel")
			lbl.Name = name
			lbl.Size = size
			lbl.Position = pos
			lbl.BackgroundTransparency = 1
			lbl.Font = font
			lbl.TextWrapped = true
			lbl.TextScaled = true
			lbl.TextColor3 = col
			lbl.AutoLocalize = false
			lbl.ZIndex = 2
			lbl.Text = text
			lbl.Parent = frame
		end

		if hasSub then
			addRaisedText("TitleLabel", titleText, UDim2.fromScale(0.04, 0.05), UDim2.fromScale(0.92, 0.41), Enum.Font.GothamBold, inkCol)

			-- Horizontal divider line (matches 3D acrylic divider bar!)
			local divShadow = Instance.new("Frame")
			divShadow.Name = "DividerShadow"
			divShadow.AnchorPoint = Vector2.new(0.5, 0.5)
			divShadow.Position = UDim2.new(0.5, 1, 0.495, 2)
			divShadow.Size = UDim2.new(0.88, 0, 0.042, 0)
			divShadow.BackgroundColor3 = shadowCol
			divShadow.BackgroundTransparency = 0.25
			divShadow.BorderSizePixel = 0
			divShadow.ZIndex = 1
			divShadow.Parent = frame

			local divBar = Instance.new("Frame")
			divBar.Name = "DividerBar"
			divBar.AnchorPoint = Vector2.new(0.5, 0.5)
			divBar.Position = UDim2.fromScale(0.5, 0.495)
			divBar.Size = UDim2.new(0.88, 0, 0.042, 0)
			divBar.BackgroundColor3 = inkCol
			divBar.BorderSizePixel = 0
			divBar.ZIndex = 2
			divBar.Parent = frame

			addRaisedText("SubLabel", subText :: string, UDim2.fromScale(0.04, 0.53), UDim2.fromScale(0.92, 0.41), Enum.Font.GothamBold, subCol or inkCol)
		else
			addRaisedText("TitleLabel", titleText, UDim2.fromScale(0.04, 0.08), UDim2.fromScale(0.92, 0.84), Enum.Font.GothamBold, inkCol)
		end

		gui.Parent = signPart
	end
end

local function syncMainStoreShelfSignage()
	local map = workspace:FindFirstChild("MoonMartGreybox")
	local design = map and map:FindFirstChild("MainStoreDesign")
	if not design then
		return
	end

	-- 1. Sync per-shelf PromoTopper_S headers with each shelf's randomized ProductZoneId (minimal English)
	local trimsFolder = design:FindFirstChild("ShelfEndCapTrims")
	if trimsFolder then
		for _, trimModel in ipairs(trimsFolder:GetChildren()) do
			local fixtureNameAttr = trimModel:GetAttribute("TargetFixtureName")
			local fixtureName = if type(fixtureNameAttr) == "string"
				then fixtureNameAttr
				else (function(): string?
					local num = string.match(trimModel.Name, "(%d+)$")
					return if num then `RetailShelf_{num}` else nil
				end)()
			if fixtureName then
				local zoneDef = fixtureZoneMap[fixtureName]
				if not zoneDef then
					local inst = fixtureByName[fixtureName]
					local zid = inst and inst:GetAttribute(Constants.Attributes.ProductZoneId)
					if type(zid) == "string" then
						zoneDef = ProductsConfig.ByZoneId[zid]
					end
				end
				local topper = trimModel:FindFirstChild("PromoTopper_S", true)
				if zoneDef and topper and topper:IsA("BasePart") then
					local signCol = SHELF_SIGN_PALETTE[zoneDef.ZoneId] or zoneDef.AccentColor
					updateFlagshipSignPart(topper, signCol, getShortShelfSignEn(zoneDef), nil, nil)
				end
			end
		end
	end

	-- 2. Sync overhead HangingSign_Aisle1..3 with the 2 randomized shelves in each aisle column (short English)
	local ceilFolder = design:FindFirstChild("CeilingArchitecture")
	if ceilFolder then
		local defaultAislePairs: { [string]: { string } } = {
			HangingSign_Aisle1 = { "RetailShelf_1", "RetailShelf_4" },
			HangingSign_Aisle2 = { "RetailShelf_2", "RetailShelf_5" },
			HangingSign_Aisle3 = { "RetailShelf_3", "RetailShelf_6" },
		}
		for _, signModel in ipairs(ceilFolder:GetChildren()) do
			local southAttr = signModel:GetAttribute("ShelfSouth")
			local northAttr = signModel:GetAttribute("ShelfNorth")
			local pair = defaultAislePairs[signModel.Name]
			local southFix = if type(southAttr) == "string" then southAttr elseif pair then pair[1] else nil
			local northFix = if type(northAttr) == "string" then northAttr elseif pair then pair[2] else nil
			if southFix and northFix then
				local sDef = fixtureZoneMap[southFix]
				local nDef = fixtureZoneMap[northFix]
				if sDef and nDef then
					local accentBar = signModel:FindFirstChild("AccentBar")
					if accentBar and accentBar:IsA("BasePart") then
						accentBar.Color = Color3.fromRGB(24, 26, 30)
					end
					local blade = signModel:FindFirstChild("SignBlade")
					if blade and blade:IsA("BasePart") then
						local combinedEn = `{getShortShelfSignEn(sDef)} • {getShortShelfSignEn(nDef)}`
						local combinedTh = `{getShortShelfSignTh(sDef)} • {getShortShelfSignTh(nDef)}`
						updateFlagshipSignPart(blade, Color3.fromRGB(244, 243, 240), combinedEn, combinedTh, Color3.fromRGB(20, 22, 26))
					end
				end
			end
		end
	end
end

function StoreDutyService:RandomizeRetailShelves()
	randomizeVersion += 1
	local versionNow = randomizeVersion

	-- Shuffle the 6 shelf product categories cleanly across RetailShelf_1..6
	local zonePool = table.clone(ProductsConfig.RetailShelfZoneIds)
	for i = #zonePool, 2, -1 do
		local j = math.random(1, i)
		zonePool[i], zonePool[j] = zonePool[j], zonePool[i]
	end

	-- Pass 1: Assign all 6 randomized ProductZoneIds atomically & sync MainStoreDesign signage immediately
	local assignedByShelf: { { inst: Instance, zoneDef: ProductsConfig.ProductZoneDef } } = {}
	for idx, shelfName in ipairs(ProductsConfig.RetailShelfFixtureNames) do
		local inst = fixtureByName[shelfName]
		local assignedZoneId = zonePool[idx]
		local zoneDef = if assignedZoneId then ProductsConfig.ByZoneId[assignedZoneId] else nil
		if inst and zoneDef then
			fixtureZoneMap[shelfName] = zoneDef
			inst:SetAttribute(Constants.Attributes.ProductZoneId, zoneDef.ZoneId)
			shelfStock[inst] = 100
			inst:SetAttribute("ShelfStockPct", 100)
			shelfEmptyTimer[inst] = 0

			-- Strip any legacy hardcoded signage on the shelf model itself & refresh prompt
			for _, desc in ipairs(inst:GetDescendants()) do
				if desc.Name == "EndPromoTag" or desc.Name == "ZoneSignGui" or desc.Name == "ZoneSignBacking" then
					desc:Destroy()
				end
			end
			updateShelfPromptTexts(inst)
			table.insert(assignedByShelf, { inst = inst, zoneDef = zoneDef })
		end
	end

	-- Keep all MainStoreDesign shelf promo toppers & hanging aisle signs synced to this shift's shuffle!
	syncMainStoreShelfSignage()

	-- Pass 2: Populate physical 3D product slots on each shelf
	for _, entry in ipairs(assignedByShelf) do
		local inst = entry.inst
		local zoneDef = entry.zoneDef
		do

			local anchors = cachedSlotAnchors[inst]
			local folder = inst:FindFirstChild("ShelfProducts")
			if anchors and folder and #anchors > 0 then
				for _, oldSlot in ipairs(folder:GetChildren()) do
					oldSlot:Destroy()
				end

				local colors = zoneDef.VariantColors
				local variants = zoneDef.Variants
				local newSlots: { Model } = {}
				for sIdx, anchor in ipairs(anchors) do
					if randomizeVersion ~= versionNow then
						return
					end
					local tplName = if variants and #variants > 0
						then variants[math.random(1, #variants)].TemplateName
						else zoneDef.TemplateName
					local tpl = getProductTemplate(tplName)
					if tpl then
						local clone = tpl:Clone()
						clone.Name = `ProductSlot_{sIdx}`
						local origRot = tpl:GetPivot().Rotation
						local jitterYaw = math.rad(math.random(-7, 7))
						clone:PivotTo(CFrame.new(anchor.BottomPos) * CFrame.Angles(0, anchor.Yaw + jitterYaw, 0) * origRot)

						local minV, maxV = computeModelWorldAABB(clone)
						local curSz = maxV - minV
						local maxDim = math.max(curSz.X, curSz.Y, curSz.Z)
						if maxDim > 0.05 then
							local targetScale = 0.84 / maxDim
							clone:ScaleTo(math.max(0.05, clone:GetScale() * targetScale))
							minV, maxV = computeModelWorldAABB(clone)
						end
						local cx = (minV.X + maxV.X) * 0.5
						local cz = (minV.Z + maxV.Z) * 0.5
						clone:PivotTo(clone:GetPivot() + Vector3.new(anchor.BottomPos.X - cx, anchor.BottomPos.Y - minV.Y, anchor.BottomPos.Z - cz))

						if colors and #colors > 0 then
							tintProductVariant(clone, colors[math.random(1, #colors)])
						end
						for _, d in ipairs(clone:GetDescendants()) do
							if d:IsA("BasePart") then
								if d:GetAttribute("OrigTransparency") == nil then
									d:SetAttribute("OrigTransparency", d.Transparency)
								end
								d.Anchored = true
								d.CanCollide = false
								d.CanQuery = false
								d.CastShadow = false
							end
						end
						clone:SetAttribute("SlotTaken", false)
						clone.Parent = folder
						table.insert(newSlots, clone)
					end
				end
				shelfSlots[inst] = newSlots
				task.wait()
			end
		end
	end
end

function StoreDutyService:SyncShelfVisuals(shelf: Instance)
	local pct = shelfStock[shelf] or 100
	shelf:SetAttribute("ShelfStockPct", math.floor(pct))
	if CollectionService:HasTag(shelf, Constants.Tags.ShelfRestock) then
		updateShelfPromptTexts(shelf)
	end
	local slots = shelfSlots[shelf]
	if not slots or #slots == 0 then
		return
	end
	local targetVisible = if pct <= 0 then 0 else math.clamp(math.ceil((pct / 100) * #slots), 1, #slots)
	local currentVisible: { Model } = {}
	local currentHidden: { Model } = {}
	for _, slot in ipairs(slots) do
		if slot:GetAttribute("SlotTaken") == true then
			table.insert(currentHidden, slot)
		else
			table.insert(currentVisible, slot)
		end
	end
	while #currentVisible > targetVisible and #currentVisible > 0 do
		local idx = math.random(1, #currentVisible)
		local rem = table.remove(currentVisible, idx)
		if rem then
			setProductSlotVisible(rem, false)
		end
	end
	while #currentVisible < targetVisible and #currentHidden > 0 do
		local rest = table.remove(currentHidden, 1)
		if rest then
			setProductSlotVisible(rest, true)
			table.insert(currentVisible, rest)
		end
	end
end

function StoreDutyService:ConsumeShelfProduct(fixtureName: string, nearPos: Vector3?): boolean
	local inst = fixtureByName[fixtureName]
	if not inst then
		return false
	end
	local slots = shelfSlots[inst]
	if not slots or #slots == 0 then
		return false
	end

	local chosen: Model? = nil
	local bestDist = math.huge
	for _, slot in ipairs(slots) do
		if slot:GetAttribute("SlotTaken") ~= true then
			if not nearPos then
				chosen = slot
				break
			end
			local slotPos = slot:GetPivot().Position
			local d = (slotPos - nearPos).Magnitude
			if d < bestDist then
				bestDist = d
				chosen = slot
			end
		end
	end
	if not chosen then
		return false
	end

	setProductSlotVisible(chosen, false)

	if #slots >= 80 then
		for _, neighbor in ipairs(slots) do
			if neighbor ~= chosen and neighbor:GetAttribute("SlotTaken") ~= true then
				if (neighbor:GetPivot().Position - chosen:GetPivot().Position).Magnitude <= 1.35 then
					setProductSlotVisible(neighbor, false)
					break
				end
			end
		end
	end

	local zone = self:GetActiveZoneForFixture(fixtureName)
	if zone and zone.FixtureType == "RetailShelf" then
		local stepPct = if #slots >= 80 then 10 else math.max(8, math.round(100 / math.max(1, #slots)) + 6)
		local cur = math.max(0, (shelfStock[inst] or 100) - stepPct)
		shelfStock[inst] = cur
		updateShelfPromptTexts(inst)
		if cur <= 0 then
			self:SyncShelfVisuals(inst)
		end
	elseif zone and zone.FixtureType == "Freezer" then
		local capturedSlot = chosen
		task.delay(45, function()
			if capturedSlot and capturedSlot.Parent then
				setProductSlotVisible(capturedSlot, true)
			end
		end)
	end
	return true
end

-- docs/13 D: within `reach` studs (horizontally) of the shelf/fixture's footprint?
function StoreDutyService:IsNearFixture(fixtureName: string, pos: Vector3, reach: number): boolean
	local inst = fixtureByName[fixtureName]
	if not inst then
		return false
	end
	local minV, maxV = computeStructureWorldAABB(inst)
	if minV.X == math.huge then
		return false
	end
	local dx = math.max(minV.X - pos.X, 0, pos.X - maxV.X)
	local dz = math.max(minV.Z - pos.Z, 0, pos.Z - maxV.Z)
	return math.sqrt(dx * dx + dz * dz) <= reach and pos.Y > minV.Y - 4 and pos.Y < maxV.Y + 6
end

-- docs/13 D: an item put back from a basket goes back on its shelf (the opposite of ConsumeShelfProduct)
function StoreDutyService:RestoreShelfProduct(fixtureName: string): boolean
	local inst = fixtureByName[fixtureName]
	if not inst then
		return false
	end
	local slots = shelfSlots[inst]
	if slots then
		for _, slot in ipairs(slots) do
			if slot:GetAttribute("SlotTaken") == true then
				setProductSlotVisible(slot, true)
				break
			end
		end
	end
	local zone = self:GetActiveZoneForFixture(fixtureName)
	if zone and zone.FixtureType == "RetailShelf" then
		local n = if slots then #slots else 0
		local stepPct = if n >= 80 then 10 else math.max(8, math.round(100 / math.max(1, n)) + 6)
		shelfStock[inst] = math.min(100, (shelfStock[inst] or 100) + stepPct)
		updateShelfPromptTexts(inst)
		self:SyncShelfVisuals(inst)
	end
	return true
end

function StoreDutyService:GetAvailableShoppingFixtures(): { string }
	local available: { string } = {}
	for _, zone in ipairs(ProductsConfig.Zones) do
		local fname = if zone.FixtureType == "RetailShelf"
			then (self:GetFixtureForZone(zone.ZoneId) or zone.FixtureName)
			else zone.FixtureName
		local inst = fixtureByName[fname]
		local slots = if inst then shelfSlots[inst] else nil
		if slots then
			for _, slot in ipairs(slots) do
				if slot:GetAttribute("SlotTaken") ~= true then
					table.insert(available, fname)
					break
				end
			end
		end
	end
	if #available == 0 then
		for _, zone in ipairs(ProductsConfig.Zones) do
			table.insert(available, zone.FixtureName)
		end
	end
	return available
end

function StoreDutyService:BindFreezerUnit(inst: Instance)
	self:CacheFixtureSlots(inst)
	local minV, maxV = computeStructureWorldAABB(inst)
	local centerX = (minV.X + maxV.X) * 0.5
	if not inst:GetAttribute("BasketBound") then
		inst:SetAttribute("BasketBound", true)
		local cabinetBase: BasePart? = (inst:FindFirstChild("CabinetBody") :: BasePart?)
			or (inst:FindFirstChild("FrameBase") :: BasePart?)
			or getPromptAnchorPart(inst)
		if cabinetBase then
			for _, ch in ipairs(cabinetBase:GetChildren()) do
				if ch:IsA("ProximityPrompt") and ch.Name == "FreezerBasketPrompt" then
					ch:Destroy()
				end
			end
			local bAtt = cabinetBase:FindFirstChild("BasketPromptPoint") :: Attachment?
			if not (bAtt and bAtt:IsA("Attachment")) then
				local newAtt = Instance.new("Attachment")
				newAtt.Name = "BasketPromptPoint"
				newAtt.Parent = cabinetBase
				bAtt = newAtt
			end
			assert(bAtt, "Failed to create BasketPromptPoint")
			bAtt.WorldPosition = Vector3.new(centerX, 3.90, maxV.Z + 0.30)

			local bPrompt = bAtt:FindFirstChild("FreezerBasketPrompt") :: ProximityPrompt?
			if not bPrompt then
				bPrompt = Instance.new("ProximityPrompt")
				assert(bPrompt, "Failed to create FreezerBasketPrompt")
				bPrompt.Name = "FreezerBasketPrompt"
				bPrompt.MaxActivationDistance = 10
				bPrompt.HoldDuration = 0
				bPrompt.Parent = bAtt
			end
			PromptMeta.Apply(bPrompt, "prompt.take_drink_basket", "obj.cooler")
			bPrompt.RequiresLineOfSight = true
			bPrompt.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
			if not bPrompt:GetAttribute("BoundMoonMart") then
				bPrompt:SetAttribute("BoundMoonMart", true)
				bPrompt.Triggered:Connect(function(player: Player)
					self:TryPickFixtureProductToBasket(player, inst)
				end)
			end
		end
	end
	for _, existing in ipairs(freezerDoors) do
		if existing.Model == inst then
			return
		end
	end

	local panels: { FreezerPanelDoor } = {}
	for _, ch in ipairs(inst:GetChildren()) do
		if ch:IsA("Model") and string.sub(ch.Name, 1, 16) == "FreezerGlassDoor" then
			local pivot = ch:FindFirstChild("HingePivot")
			local pane = ch:FindFirstChild("DoorGlassPane") or ch:FindFirstChildWhichIsA("BasePart")
			if pivot and pivot:IsA("BasePart") and pane and pane:IsA("BasePart") then
				ch.PrimaryPart = pivot
				local closedPivot = ch:GetPivot()
				local swingDeg = tonumber(ch:GetAttribute(Constants.Attributes.SwingAngle)) or -68
				local alphaVal = ch:FindFirstChild("DoorAlpha") :: NumberValue?
				if not alphaVal then
					local nv = Instance.new("NumberValue")
					nv.Name = "DoorAlpha"
					nv.Value = 0
					nv.Parent = ch
					alphaVal = nv
				end
				assert(alphaVal, "DoorAlpha missing")
				alphaVal.Changed:Connect(function(alpha: number)
					ch:PivotTo(closedPivot * CFrame.Angles(0, math.rad(swingDeg * alpha), 0))
				end)

				for _, d in ipairs(pane:GetChildren()) do
					if d:IsA("ProximityPrompt") then
						d:Destroy()
					end
				end
				if math.abs(alphaVal.Value) < 0.05 then
					local pMin, pMax = computeStructureWorldAABB(ch)
					local dAtt = pane:FindFirstChild(Constants.Attachments.PromptPoint) :: Attachment?
					if not (dAtt and dAtt:IsA("Attachment")) then
						local newAtt = Instance.new("Attachment")
						newAtt.Name = Constants.Attachments.PromptPoint
						newAtt.Parent = pane
						dAtt = newAtt
					end
					assert(dAtt, "Door PromptPoint missing")
					dAtt.WorldPosition = Vector3.new((pMin.X + pMax.X) * 0.5, 3.90, pMax.Z + 0.28)
				end

				local prompt = ensurePrompt(pane, "event.freezer_surge.prompt", "obj.cooler_door", 10, false)
				if prompt and not prompt:GetAttribute("BoundMoonMart") then
					prompt:SetAttribute("BoundMoonMart", true)
					prompt.Triggered:Connect(function(player: Player)
						if strikeService and strikeService:IsAlive(player) then
							self:StopFreezerDoorSurge(true, player)
						end
					end)
				end

				table.insert(panels, {
					Model = ch,
					ClosedPivot = closedPivot,
					SwingAngle = swingDeg,
					DoorPart = pane,
					Prompt = prompt,
					AlphaVal = alphaVal,
				})
			end
		end
	end

	if #panels > 0 then
		table.insert(freezerDoors, {
			Model = inst,
			Panels = panels,
		})
		return
	end

	-- Fallback for any un-upgraded FreezerDoor_Main
	local door = inst:FindFirstChild("FreezerDoor_Main", true)
	if door and door:IsA("BasePart") then
		local wrap = Instance.new("Model")
		local nv = Instance.new("NumberValue")
		nv.Name = "DoorAlpha"
		nv.Value = 0
		nv.Parent = door
		local closedCF = door.CFrame
		nv.Changed:Connect(function(alpha: number)
			local hingeOffset = Vector3.new(-door.Size.X * 0.5, 0, 0)
			local hingeWorld = closedCF:PointToWorldSpace(hingeOffset)
			local relCF = closedCF - hingeWorld
			door.CFrame = CFrame.new(hingeWorld) * CFrame.Angles(0, math.rad(48 * alpha), 0) * relCF
		end)
		local prompt = ensurePrompt(door, "event.freezer_surge.prompt", "obj.cooler_door", 10, false)
		if prompt and not prompt:GetAttribute("BoundMoonMart") then
			prompt:SetAttribute("BoundMoonMart", true)
			prompt.Triggered:Connect(function(player: Player)
				if strikeService and strikeService:IsAlive(player) then
					self:StopFreezerDoorSurge(true, player)
				end
			end)
		end
		table.insert(freezerDoors, {
			Model = inst,
			Panels = {
				{
					Model = wrap,
					ClosedPivot = closedCF,
					SwingAngle = 48,
					DoorPart = door,
					Prompt = prompt,
					AlphaVal = nv,
				},
			},
		})
	end
end

function StoreDutyService:BindStorePhone(inst: Instance)
	storePhoneInst = inst
	local prompt = ensurePrompt(inst, "event.phantom_phone.prompt", "obj.phone", 9, false)
	storePhonePrompt = prompt
	if prompt and not prompt:GetAttribute("BoundMoonMart") then
		prompt:SetAttribute("BoundMoonMart", true)
		prompt.Triggered:Connect(function(player: Player)
			if workspace:GetAttribute("ShiftClosing") == true or not phoneRingActive or not strikeService or not strikeService:IsAlive(player) then
				return
			end
			phoneRingActive = false
			if storePhonePrompt then
				storePhonePrompt.Enabled = false
			end
			phoneRingToken += 1
			stopStorePhoneRingLoop()

			if phoneCallCategory == "ObviousNonManager" then
				Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
					CueId = "SfxHorrorStinger",
					Pitch = 0.9,
					MaxDuration = 2.0,
				})
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "alert.phone_not_manager_picked",
					Severity = "Warning",
				})
				if ruleEngineService then
					ruleEngineService:ReportViolation("RULE_06", player)
				end
				if eventDirectorService then
					eventDirectorService:EndEvent("PhantomPhoneRing")
				end
				return
			end

			if eventDirectorService and eventDirectorService.ExtendEvent then
				eventDirectorService:ExtendEvent("PhantomPhoneRing", 20)
			end

			activePhonePlayer = player
			local rtId = `PHONE_{phoneRingToken}`
			activePhoneRuntimeId = rtId
			local isRealCall = (phoneCallCategory == "RealManager")
			local idx = math.random(1, 3)
			local dialogueKey = if isRealCall then `prompt.phone_real_{idx}` else `prompt.phone_ghost_{idx}`
			local replyChoice = { Id = "PhoneReply", LabelKey = "prompt.phone_reply", Tone = "Neutral" }
			local hangupChoice = { Id = "PhoneHangup", LabelKey = "prompt.phone_hangup", Tone = "Neutral" }
			local choices = if math.random() < 0.5 then { hangupChoice, replyChoice } else { replyChoice, hangupChoice }

			Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
				CueId = if isRealCall then "SfxSwitchClick" else "SfxStockroomVoice",
				Pitch = if isRealCall then 1.05 else 0.82,
				MaxDuration = 2.4,
			})
			Remotes.GetEvent("Shift", "NpcPromptAction"):FireClient(player, {
				Action = "OpenDialog",
				RuntimeId = rtId,
				EncounterType = "PhoneCall",
				BypassCounterCheck = true,
				CameraFocusModel = inst,
				CustomerNameKey = phoneCallerKey,
				DialogueKey = dialogueKey,
				TargetName = player.DisplayName,
				Choices = choices,
			})
		end)
	end
end

function StoreDutyService:HandlePhoneDialogueChoice(player: Player, runtimeId: string, choice: string)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	if runtimeId ~= activePhoneRuntimeId or player ~= activePhonePlayer then
		return
	end
	activePhoneRuntimeId = ""
	activePhonePlayer = nil

	local isRealCall = (phoneCallCategory == "RealManager")
	local isOk = if isRealCall
		then (choice == "PhoneReply")
		else (choice == "PhoneHangup" or choice == "Close")

	if isOk then
		self:RecordEventHandled()
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = if isRealCall then "alert.phone_real_ok" else "alert.phone_ghost_ok",
			Severity = "Info",
		})
	else
		Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
			CueId = "SfxHorrorStinger",
			Pitch = 0.9,
			MaxDuration = 2.0,
		})
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.phone_wrong_choice",
			Severity = "Warning",
		})
		if ruleEngineService then
			ruleEngineService:ReportViolation("RULE_06", player)
		end
	end

	if eventDirectorService then
		eventDirectorService:EndEvent("PhantomPhoneRing")
	end
end

function StoreDutyService:BindShoppingBasketWorld(inst: Instance)
	local prompt = ensurePrompt(inst, "prompt.pick_basket", "obj.basket", 9, true)
	if prompt and not prompt:GetAttribute("BoundMoonMart") then
		prompt:SetAttribute("BoundMoonMart", true)
		prompt.Triggered:Connect(function(player: Player)
			if not strikeService or not strikeService:IsAlive(player) or not inventoryService then
				return
			end
			local ok, reason = inventoryService:TryAddEquipment(player, "ShoppingBasket")
			if ok then
				if inst and inst.Parent then
					inst:Destroy()
				end
			elseif reason == "SlotsFull" then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "equip.slots_full",
					Severity = "Warning",
				})
			elseif reason == "AlreadyHolding" then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "equip.already_holding",
					item = "ตะกร้า",
					Severity = "Info",
				})
			end
		end)
	end
end

function StoreDutyService:TryPickFixtureProductToBasket(player: Player, fixtureInst: Instance): (boolean, string)
	if not strikeService or not strikeService:IsAlive(player) or not inventoryService then
		return false, "PlayerNotAlive"
	end
	if not inventoryService:HasEquipment(player, "ShoppingBasket") then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.need_basket_for_request",
			Severity = "Warning",
		})
		return false, "NeedBasket"
	end
	local zone = self:GetActiveZoneForFixture(fixtureInst.Name)
	if not zone then
		return false, "UnknownZone"
	end
	local picked: ProductsConfig.PickedProductItem? = nil
	if zone.Variants and #zone.Variants > 0 and npcDirectorService and npcDirectorService.FindRequestedProductForZone then
		local reqMatch = npcDirectorService:FindRequestedProductForZone(zone.ZoneId, inventoryService:GetBasketItems(player))
		if reqMatch then
			picked = {
				ZoneId = zone.ZoneId,
				FixtureName = fixtureInst.Name,
				ProductId = reqMatch.ProductId,
				ProductNameKey = reqMatch.ProductNameKey,
				TemplateName = reqMatch.TemplateName,
				PriceBaht = reqMatch.PriceBaht,
				NeedsMicrowave = reqMatch.NeedsMicrowave,
			}
		end
	end
	local chosenProduct = picked or ProductsConfig.PickZoneProduct(zone, fixtureInst.Name)
	local ok, reason = inventoryService:AddProductToBasket(player, {
		ProductId = chosenProduct.ProductId,
		ProductNameKey = chosenProduct.ProductNameKey,
		TemplateName = chosenProduct.TemplateName,
		PriceBaht = chosenProduct.PriceBaht,
		SourceFixture = fixtureInst.Name, -- docs/13 D: it can only go back on this shelf
	})
	if not ok then
		if reason == "BasketFull" then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "equip.basket_full",
				count = tostring(Constants.MaxBasketItems),
				Severity = "Warning",
			})
		end
		return false, reason
	end
	self:ConsumeShelfProduct(fixtureInst.Name)
	local countNow = #inventoryService:GetBasketItems(player)
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
		CueId = "SfxPageFlip",
		Pitch = 1.4,
		MaxDuration = 0.35,
	})
	Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
		MessageKey = "equip.basket_added",
		item = i18n.Translate(chosenProduct.ProductNameKey),
		count = tostring(countNow),
		Severity = "Info",
	})
	return true, "AddedToBasket"
end

function StoreDutyService:WarnIfPowerOut(player: Player): boolean
	if not StorePower.IsOut() then
		return false
	end
	Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
		MessageKey = "alert.device_without_power",
		Severity = "Warning",
	})
	return true
end

local function setMicrowaveGlass(inst: Instance, heating: boolean)
	for _, part in ipairs(inst:GetDescendants()) do
		if part:IsA("BasePart") and (part.Name == "MW_Glass_1" or part.Name == "MW_Glass_2") then
			part.Material = if heating then Enum.Material.Neon else Enum.Material.Glass
			part.Color = if heating then Color3.fromRGB(255, 175, 65) else Color3.fromRGB(28, 34, 42)
			part.Transparency = if heating then 0.15 else 0.25
		end
	end
end

function StoreDutyService:OnStorePowerChanged(out: boolean)
	for lane, prompt in pairs(cashierPromptsByLane) do
		prompt.Enabled = out or cashierReadyByLane[lane] == true
	end
	if out then
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({ MicrowaveHum = false })
	end
	for inst, unit in pairs(microwaveUnits) do
		if unit.Busy and unit.CookEndsAt then
			setMicrowaveGlass(inst, not out)
			if out then
				if unit.Operator and ruleEngineService then
					ruleEngineService:StopBackTurnPrep(unit.Operator)
				end
			else
				local _, pos = getTargetPartAndPos(inst)
				Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
					MicrowaveHum = true, Duration = math.max(0, unit.CookEndsAt - StorePower.Now()), Position = pos,
				})
			end
		end
	end
	refreshMicrowavePrompts()
	-- Ceiling tubes, freezer LEDs, screens and the canopy go dark with the breaker (and come back, keeping switched-off zones off)
	self:RefreshStorePowerLighting()
	self:BroadcastPosSync()
end

function StoreDutyService:SetCashierLaneReady(laneIdx: number, ready: boolean)
	cashierReadyByLane[laneIdx] = ready
	local prompt = cashierPromptsByLane[laneIdx]
	if prompt then
		prompt.Enabled = ready or StorePower.IsOut()
	end
end

function StoreDutyService:BindStationInstance(dutyId: StoreDutyId, inst: Instance)
	if not inst:IsA("BasePart") and not inst:IsA("Model") then
		return
	end
	inst:SetAttribute(Constants.Attributes.DutyId, dutyId)

	if dutyId == "RestockStockroom" and CollectionService:HasTag(inst, Constants.Tags.ShelfRestock) then
		if not table.find(shelfInsts, inst) then
			table.insert(shelfInsts, inst)
			shelfStock[inst] = 100
			inst:SetAttribute("ShelfStockPct", 100)
			shelfEmptyTimer[inst] = 0
		end
		self:CacheFixtureSlots(inst)
		local minV, maxV = computeStructureWorldAABB(inst)
		local cx = (minV.X + maxV.X) * 0.5
		local cz = (minV.Z + maxV.Z) * 0.5
		local lenZ = maxV.Z - minV.Z
		local pts: { PromptPointSpec } = {}
		if lenZ > 11 then
			table.insert(pts, { Name = "PromptPoint_E1", Pos = Vector3.new(maxV.X + 0.30, 3.55, cz - lenZ * 0.25) })
			table.insert(pts, { Name = "PromptPoint_E2", Pos = Vector3.new(maxV.X + 0.30, 3.55, cz + lenZ * 0.25) })
			table.insert(pts, { Name = "PromptPoint_W1", Pos = Vector3.new(minV.X - 0.30, 3.55, cz - lenZ * 0.25) })
			table.insert(pts, { Name = "PromptPoint_W2", Pos = Vector3.new(minV.X - 0.30, 3.55, cz + lenZ * 0.25) })
		else
			table.insert(pts, { Name = "PromptPoint_E", Pos = Vector3.new(maxV.X + 0.30, 3.55, cz) })
			table.insert(pts, { Name = "PromptPoint_W", Pos = Vector3.new(minV.X - 0.30, 3.55, cz) })
		end
		table.insert(pts, { Name = "PromptPoint_N", Pos = Vector3.new(cx, 3.55, minV.Z - 0.30) })
		table.insert(pts, { Name = "PromptPoint_S", Pos = Vector3.new(cx, 3.55, maxV.Z + 0.30) })

		local prompts = ensurePerimeterPrompts(inst, pts, "prompt.restock_shelf", "obj.shelf", 10)
		shelfPrompts[inst] = prompts
		updateShelfPromptTexts(inst)
		for _, prompt in ipairs(prompts) do
			if not prompt:GetAttribute("BoundMoonMart") then
				prompt:SetAttribute("BoundMoonMart", true)
				prompt.Triggered:Connect(function(player: Player)
					if inventoryService and inventoryService:GetActiveItem(player) == "ShoppingBasket" then
						self:TryPickFixtureProductToBasket(player, inst)
						return
					elseif inventoryService and inventoryService:HasEquipment(player, "StockCrate") then
						self:HandleInteractDuty(player, "RestockStockroom", inst, "RestockShelf")
						return
					elseif inventoryService and inventoryService:HasEquipment(player, "ShoppingBasket") then
						self:TryPickFixtureProductToBasket(player, inst)
						return
					end
					self:HandleInteractDuty(player, "RestockStockroom", inst, "RestockShelf")
				end)
			end
		end
	elseif CollectionService:HasTag(inst, Constants.Tags.FreezerDoor) then
		self:BindFreezerUnit(inst)
	elseif dutyId == "MicrowaveDrinks" then
		local unitIdx = tonumber(inst:GetAttribute(Constants.Attributes.UnitIndex))
			or (if string.find(inst.Name, "2") then 2 else 1)
		for _, d in ipairs(inst:GetDescendants()) do
			if d:IsA("BasePart") and not d.CanCollide then
				d.CanQuery = false
			end
		end
		local minV, maxV = computeStructureWorldAABB(inst)
		ensurePerimeterPrompts(inst, {
			{ Name = Constants.Attachments.PromptPoint, Pos = Vector3.new((minV.X + maxV.X) * 0.5, 3.78, minV.Z - 0.25) },
		}, "prompt.microwave_wait", "obj.microwave", 9)
		local prompt = ensurePrompt(inst, "prompt.microwave_wait", "obj.microwave", 9, true)
		microwaveUnits[inst] = {
			UnitIndex = unitIdx,
			Model = inst,
			Prompt = prompt,
			Busy = false,
			CurrentOrder = nil,
			ReadyOrder = nil,
		}
		if prompt and not prompt:GetAttribute("BoundMoonMart") then
			prompt:SetAttribute("BoundMoonMart", true)
			prompt.Triggered:Connect(function(player: Player)
				self:HandleInteractDuty(player, "MicrowaveDrinks", inst, "PrepOrder")
			end)
		end
		refreshMicrowavePrompts()
	elseif dutyId == "Cashier" then
		local laneIdx = tonumber(inst:GetAttribute(Constants.Attributes.CashierLane)) or 1
		local laneKey = if laneIdx == 2 then "cashier.lane_2" else "cashier.lane_1"
		local prompt = ensurePrompt(inst, laneKey, "obj.cashier", 10, false)
		if prompt then
			PromptMeta.Apply(prompt, laneKey, "obj.cashier", nil, { lane = laneIdx })
			cashierPromptsByLane[laneIdx] = prompt
			if not prompt:GetAttribute("BoundMoonMart") then
				prompt:SetAttribute("BoundMoonMart", true)
				prompt.Triggered:Connect(function(player: Player)
					self:HandleInteractDuty(player, "Cashier", inst, "Serve")
				end)
			end
		end
	elseif CollectionService:HasTag(inst, Constants.Tags.BreakerPanel) then
		local prompt = ensurePrompt(inst, "prompt.reset_breaker", "obj.breaker", 9, true)
		if prompt and not prompt:GetAttribute("BoundMoonMart") then
			prompt:SetAttribute("BoundMoonMart", true)
			prompt.Triggered:Connect(function(player: Player)
				self:HandleInteractDuty(player, "SecurityUtilities", inst, "ResetBreaker")
			end)
		end
	elseif CollectionService:HasTag(inst, Constants.Tags.CctvTerminal) then
		ensurePrompt(inst, "prompt.open_cctv", "obj.cctv", 10, true)
	end
end

function StoreDutyService:BindUtilityTag(tagName: string, inst: Instance)
	if tagName == Constants.Tags.HideSpot then
		local prompt = ensurePrompt(inst, "prompt.hide_toggle", PromptMeta.HideObjectKey(inst.Name), 8, true)
		if prompt and not prompt:GetAttribute("BoundMoonMart") then
			prompt:SetAttribute("BoundMoonMart", true)
			prompt.Triggered:Connect(function(player: Player)
				self:ToggleHidePlayer(player, inst)
			end)
		end
	elseif tagName == Constants.Tags.LightSwitch then
		local map = workspace:FindFirstChild("MoonMartGreybox")
		if not map or not inst:IsDescendantOf(map) then
			return
		end
		if inst:IsA("BasePart") then
			inst.CanCollide = false
			inst.CanQuery = false
		end
		for _, d in ipairs(inst:GetDescendants()) do
			if d:IsA("BasePart") then
				d.CanCollide = false
				d.CanQuery = false
			end
		end
		local anchor = getPromptAnchorPart(inst)
		if anchor then
			local att = inst:FindFirstChild(Constants.Attachments.PromptPoint, true)
			if not (att and att:IsA("Attachment")) then
				local newAtt = Instance.new("Attachment")
				newAtt.Name = Constants.Attachments.PromptPoint
				newAtt.Parent = anchor
				local normalX = if anchor.Position.X > -19.5 then 0.28 else -0.28
				newAtt.WorldPosition = anchor.Position + Vector3.new(normalX, 0, 0)
			end
		end
		local prompt = ensurePrompt(inst, "prompt.toggle_light", PromptMeta.SwitchObjectKey(inst.Name), 8, true)
		if prompt and not prompt:GetAttribute("BoundMoonMart") then
			prompt:SetAttribute("BoundMoonMart", true)
			prompt.Triggered:Connect(function(player: Player)
				self:HandleInteractDuty(player, "SecurityUtilities", inst, "ToggleSwitch")
			end)
		end
	end
end

function StoreDutyService:BindStockSource(inst: Instance)
	local minV, maxV = computeStructureWorldAABB(inst)
	local cx = (minV.X + maxV.X) * 0.5
	local cz = (minV.Z + maxV.Z) * 0.5
	local pts: { PromptPointSpec } = {}
	if maxV.X > 24.5 then
		table.insert(pts, { Name = "PromptPoint_W", Pos = Vector3.new(minV.X - 0.30, 3.60, cz) })
	elseif minV.Z < -47.5 then
		table.insert(pts, { Name = "PromptPoint_S", Pos = Vector3.new(cx, 3.60, maxV.Z + 0.30) })
	else
		table.insert(pts, { Name = "PromptPoint_S", Pos = Vector3.new(cx, 3.60, maxV.Z + 0.30) })
		table.insert(pts, { Name = "PromptPoint_N", Pos = Vector3.new(cx, 3.60, minV.Z - 0.30) })
	end

	local zoneId = tostring(inst:GetAttribute(Constants.Attributes.ProductZoneId) or "")
	local zoneDef = if zoneId ~= "" then ProductsConfig.ByZoneId[zoneId] else nil
	local rackObjKey = if zoneDef then "obj.stock_rack_zone" else "obj.stock_rack"
	local rackObjArgs: { [string]: string | number }? = if zoneDef then { zone = "@" .. zoneDef.ZoneNameKey } else nil

	local prompts = ensurePerimeterPrompts(inst, pts, "prompt.take_crate", rackObjKey, 10)
	for _, prompt in ipairs(prompts) do
		if rackObjArgs then
			PromptMeta.Apply(prompt, "prompt.take_crate", rackObjKey, nil, rackObjArgs)
		end
		-- docs/13 C: at most 3 crates out for the whole team; the prompt shows "(n/3)"
		if inventoryService and inventoryService.RegisterTeamCapSource then
			inventoryService:RegisterTeamCapSource(prompt, "StockCrate", "prompt.take_crate_cap")
		end
		if not prompt:GetAttribute("BoundMoonMart") then
			prompt:SetAttribute("BoundMoonMart", true)
			prompt.Triggered:Connect(function(player: Player)
				if strikeService and not strikeService:IsAlive(player) then
					return
				end
				if inventoryService then
					local rackZone = tostring(inst:GetAttribute(Constants.Attributes.ProductZoneId) or "")
					local ok, reason = inventoryService:TryTakeNewFromSource(
						player,
						"StockCrate",
						if rackZone ~= "" then rackZone else nil
					)
					if not ok then
						if reason == "SlotsFull" then
							Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
								MessageKey = "equip.slots_full",
								Severity = "Warning",
							})
						elseif reason == "AlreadyHolding" then
							Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
								MessageKey = "equip.already_holding",
								item = "StockCrate",
								Severity = "Info",
							})
						end
					end
				end
			end)
		end
	end
end

function StoreDutyService:BindEquipmentStation(inst: Instance)
	local equipId = tostring(inst:GetAttribute(Constants.Attributes.EquipmentId) or "")
	local def = EquipmentConfig.Get(equipId)
	if not def then
		return
	end
	if inst:IsA("Model") and not inst:FindFirstChild(Constants.Attachments.PromptPoint, true) then
		local anchor = inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart")
		if anchor then
			local minV, maxV = computeModelWorldAABB(inst)
			local promptPoint = Instance.new("Attachment")
			promptPoint.Name = Constants.Attachments.PromptPoint
			promptPoint.Parent = anchor
			promptPoint.WorldPosition = Vector3.new((minV.X + maxV.X) * 0.5, maxV.Y + 0.35, (minV.Z + maxV.Z) * 0.5)
		end
	end
	local prompt = ensurePrompt(inst, "prompt.pick_equip", "obj.gear_stand", 9, true)
	if prompt then
		PromptMeta.Apply(prompt, "prompt.pick_equip", "obj.gear_stand", { item = "@" .. def.DisplayNameKey })
	end
	-- docs/13 C: the bag stand hands out at most 3 bags for the whole team; its prompt shows "(n/3)"
	if prompt and inventoryService and inventoryService.GetTeamCapKind and inventoryService:GetTeamCapKind(def.Id) then
		inventoryService:RegisterTeamCapSource(prompt, inventoryService:GetTeamCapKind(def.Id), "prompt.take_bag_cap")
	end
	if prompt and not prompt:GetAttribute("BoundMoonMart") then
		prompt:SetAttribute("BoundMoonMart", true)
		prompt.Triggered:Connect(function(player: Player)
			if strikeService and not strikeService:IsAlive(player) then
				return
			end
			if not inventoryService then
				return
			end
			local ok, reason
			if Constants.SharedStoreToolIds[def.Id] then
				if inventoryService.IsStoreToolHeldBy and inventoryService:IsStoreToolHeldBy(player, def.Id) then
					ok, reason = inventoryService:TryReturnToStand(player, def.Id)
				else
					ok, reason = inventoryService:TryClaimFromStand(player, def.Id)
				end
			else
				ok, reason = inventoryService:TryTakeNewFromSource(player, def.Id)
			end
			if not ok then
				if reason == "SlotsFull" then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "equip.slots_full",
						Severity = "Warning",
					})
				elseif reason == "AlreadyHolding" then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "equip.already_holding",
						item = def.Id,
						Severity = "Info",
					})
				end
			end
		end)
	end
end

function StoreDutyService:BindSpillSpot(inst: Instance)
	if not table.find(spillSpots, inst) then
		table.insert(spillSpots, inst)
	end
	local part = getTargetPartAndPos(inst)
	if part then
		part.Color = Color3.fromRGB(36, 44, 52)
		part.Material = Enum.Material.Glass
		part.Transparency = 1
		part.CanCollide = false
	end
	local prompt = ensurePrompt(inst, "prompt.mop_spill", "obj.floor_spill", 9, false)
	if prompt and not prompt:GetAttribute("BoundMoonMart") then
		prompt:SetAttribute("BoundMoonMart", true)
		prompt.Triggered:Connect(function(player: Player)
			self:HandleInteractDuty(player, "CleaningMaintenance", inst, "CleanSpill")
		end)
	end
end

function StoreDutyService:BindAnomalySpot(inst: Instance)
	if not table.find(anomalySpots, inst) then
		table.insert(anomalySpots, inst)
	end
	local part = getTargetPartAndPos(inst)
	if part then
		part.Transparency = 1
		part.CanCollide = false
		part.CanQuery = false
	end
	local prompt = ensurePrompt(inst, "prompt.bag_anomaly", "obj.anomaly", 9, false)
	if prompt then
		prompt.RequiresLineOfSight = false
		if prompt.Parent and prompt.Parent:IsA("Attachment") and prompt.Parent.Position.Y < 1.0 then
			prompt.Parent.Position = Vector3.new(prompt.Parent.Position.X, 1.2, prompt.Parent.Position.Z)
		end
	end
	if prompt and not prompt:GetAttribute("BoundMoonMart") then
		prompt:SetAttribute("BoundMoonMart", true)
		prompt.Triggered:Connect(function(player: Player)
			self:HandleInteractDuty(player, "AnomalousDisposal", inst, "BagAnomaly")
		end)
	end
end

function StoreDutyService:BindDumpster(inst: Instance)
	local prompt = ensurePrompt(inst, "prompt.dump_trash", "obj.dumpster", 11, true)
	if prompt and not prompt:GetAttribute("BoundMoonMart") then
		prompt:SetAttribute("BoundMoonMart", true)
		prompt.Triggered:Connect(function(player: Player)
			-- docs/14 §5: a carried body bag goes in at any hour (BodyBagGhost); otherwise the 03:00 trash
			if player:GetAttribute("CarryingBodyBag") == true then
				local ok, bodyBag = pcall(require, script.Parent:FindFirstChild("BodyBagGhost") :: ModuleScript)
				if ok and bodyBag.Dump(player, inst) then
					return
				end
			end
			self:HandleInteractDuty(player, "AnomalousDisposal", inst, "DumpTrash")
		end)
	end
end

-- docs/14 §2: [Z] on the inside of the back door looks through the peephole. Purely visual (client PeepholeView),
-- so peeking is never a breach; only opening the door to the false knocker is.
local function ensurePeepholePrompt(door: Instance)
	local inside = door:FindFirstChild("PromptPoint_SideB", true)
	if not inside then
		-- DoorService adds the side prompt points when it binds the door, which can be after this runs
		task.spawn(function()
			local deadline = os.clock() + 20
			while os.clock() < deadline and not door:FindFirstChild("PromptPoint_SideB", true) do
				task.wait(0.25)
			end
			if door:FindFirstChild("PromptPoint_SideB", true) then
				ensurePeepholePrompt(door)
			end
		end)
		return
	end
	if not inside:IsA("Attachment") or inside:FindFirstChild("PeepholePrompt") then
		return
	end
	local p = Instance.new("ProximityPrompt")
	p.Name = "PeepholePrompt"
	PromptMeta.Apply(p, "prompt.peephole", "obj.backdoor")
	p.KeyboardKeyCode = Enum.KeyCode.Z
	p.GamepadKeyCode = Enum.KeyCode.ButtonY
	p.HoldDuration = 0
	p.MaxActivationDistance = 6
	p.RequiresLineOfSight = false
	p.UIOffset = Vector2.new(0, 56) -- under the door's own "open" prompt
	p.Parent = inside
end

function StoreDutyService:BindBackdoor(inst: Instance)
	if CollectionService:HasTag(inst, Constants.Tags.HingedDoor) then
		ensurePeepholePrompt(inst)
		return
	end
	local prompt = ensurePrompt(inst, "prompt.backdoor_receive", "obj.backdoor", 10, true)
	if prompt and not prompt:GetAttribute("BoundMoonMart") then
		prompt:SetAttribute("BoundMoonMart", true)
		prompt.Triggered:Connect(function(player: Player)
			self:HandleInteractDuty(player, "BackdoorDelivery", inst, "BackdoorCheck")
		end)
	end
end

local function closeDeliveryDialog()
	if activeDeliveryRuntimeId ~= "" then
		Remotes.GetEvent("Shift", "NpcPromptAction"):FireAllClients({
			Action = "ForceClose",
			RuntimeId = activeDeliveryRuntimeId,
		})
	end
	activeDeliveryRuntimeId = ""
	activeDeliveryDialogPlayer = nil
end

local function setDeliveryDriverPromptEnabled(enabled: boolean)
	if activeDeliveryPrompt and activeDeliveryPrompt.Parent then
		activeDeliveryPrompt.Enabled = enabled
	end
end

local function isBackdoorCurrentlyOpen(): boolean
	if doorService and doorService.FindHingedDoor and doorService.IsHingedDoorOpen then
		local backdoor = doorService:FindHingedDoor("Door_Backdoor")
		if backdoor then
			return doorService:IsHingedDoorOpen(backdoor) == true
		end
	end
	return false
end

local BACKDOOR_KNOCK_POS = Vector3.new(-38.5, 4.2, 43.0)

local function isPlayerNearBackdoorOrDriver(player: Player): boolean
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not root then
		return false
	end
	local pos = root.Position
	if activeDeliveryDriverModel and activeDeliveryDriverModel.Parent then
		if (activeDeliveryDriverModel:GetPivot().Position - pos).Magnitude <= 18 then
			return true
		end
	end
	if doorService and doorService.FindHingedDoor and doorService.GetHingedDoorPosition then
		local backdoor = doorService:FindHingedDoor("Door_Backdoor")
		local doorPos = if backdoor then doorService:GetHingedDoorPosition(backdoor) else nil
		if doorPos and (doorPos - pos).Magnitude <= 18 then
			return true
		end
	end
	return (BACKDOOR_KNOCK_POS - pos).Magnitude <= 18
end

function StoreDutyService:OnBackdoorDoorClosed()
	if activeDeliveryWindow.Active then
		activeDeliveryWindow.DoorOpened = false
	end
	setDeliveryDriverPromptEnabled(false)
	closeDeliveryDialog()
end

local function clearDeliveryProps()
	closeDeliveryDialog()
	if activeDeliveryPrompt and activeDeliveryPrompt.Parent then
		activeDeliveryPrompt:Destroy()
	end
	activeDeliveryPrompt = nil
	-- any truck still here or driving off goes at once
	activeDeliveryRun = nil
	DeliveryTruckRun.CancelAll()
	if activeDeliveryDriverModel and activeDeliveryDriverModel.Parent then
		activeDeliveryDriverModel:Destroy()
	end
	activeDeliveryDriverModel = nil
	if activeDeliveryTruck and activeDeliveryTruck.Parent then
		activeDeliveryTruck:Destroy()
	end
	activeDeliveryTruck = nil
end

-- The real delivery is over (taken or missed): the driver walks back and the truck drives off, instead of the props
-- vanishing. False when there is no truck run (the props are then cleared the old way).
local function sendDeliveryAway(): boolean
	closeDeliveryDialog()
	if activeDeliveryPrompt and activeDeliveryPrompt.Parent then
		activeDeliveryPrompt:Destroy()
	end
	activeDeliveryPrompt = nil
	local run = activeDeliveryRun
	if not run then
		return false
	end
	activeDeliveryRun = nil
	activeDeliveryTruck = nil
	activeDeliveryDriverModel = nil
	DeliveryTruckRun.Leave(run)
	return true
end

local function grant0300DeliveryRelic()
	sharedRelicCount += 1
	deliveryDone0300 = true
	Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
		MessageKey = "alert.relic_received_0300",
		Severity = "Info",
	})
	if activeDeliveryDriverModel then
		local heldRelic = activeDeliveryDriverModel:FindFirstChild("DriverRelicProp")
		if heldRelic then
			heldRelic:Destroy()
		end
	end
	if npcDirectorService and npcDirectorService.NotifyRelicObtained then
		npcDirectorService:NotifyRelicObtained()
	end
	local fulfilledWindow = activeDeliveryWindow
	if sendDeliveryAway() then
		return
	end
	task.delay(3.5, function()
		if activeDeliveryWindow == fulfilledWindow then
			clearDeliveryProps()
		end
	end)
end

local function openDeliveryDriverDialog(player: Player)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	if strikeService and not strikeService:IsAlive(player) then
		return
	end
	if not activeDeliveryWindow.Active or not activeDeliveryWindow.IsReal or deliveryDone0300 then
		return
	end
	local drv = activeDeliveryDriverModel
	if not drv or not drv.Parent then
		return
	end
	if not isBackdoorCurrentlyOpen() then
		if activeDeliveryWindow.Active then
			activeDeliveryWindow.DoorOpened = false
		end
		setDeliveryDriverPromptEnabled(false)
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.backdoor_must_open",
			Severity = "Warning",
		})
		return
	end
	if not isPlayerNearBackdoorOrDriver(player) then
		return
	end
	if activeDeliveryDialogPlayer ~= nil and activeDeliveryDialogPlayer ~= player then
		return
	end
	activeDeliveryDialogToken += 1
	local rtId = `DELIVERY_{activeDeliveryDialogToken}`
	activeDeliveryRuntimeId = rtId
	activeDeliveryDialogPlayer = player

	local dialogueKey = CharacterDialogueConfig.PickLine("Special_DeliveryDriver", "DeliveryHandover")
		or "prompt.delivery_driver_body"

	Remotes.GetEvent("Shift", "NpcPromptAction"):FireClient(player, {
		Action = "OpenDialog",
		RuntimeId = rtId,
		EncounterType = "DeliveryDriver",
		BypassCounterCheck = true,
		NpcModel = drv,
		CustomerNameKey = "npc.special_delivery_driver.name",
		DialogueKey = dialogueKey,
		TargetName = player.DisplayName,
		PickedItems = {},
		TotalPrice = 0,
		Choices = {
			{ Id = "AcceptDeliveryRelic", LabelKey = "prompt.delivery_accept_relic", Tone = "Safe" },
			{ Id = "Close", LabelKey = "prompt.delivery_wait", Tone = "Neutral" },
		},
	})
end

function StoreDutyService:HandleDeliveryDialogueChoice(player: Player, runtimeId: string, choice: string)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	if runtimeId ~= activeDeliveryRuntimeId or player ~= activeDeliveryDialogPlayer then
		return
	end
	activeDeliveryRuntimeId = ""
	activeDeliveryDialogPlayer = nil

	if choice == "Close" then
		return
	end
	if choice ~= "AcceptDeliveryRelic" then
		return
	end
	if not activeDeliveryWindow.Active or not activeDeliveryWindow.IsReal or deliveryDone0300 then
		return
	end
	if not isBackdoorCurrentlyOpen() then
		activeDeliveryWindow.DoorOpened = false
		setDeliveryDriverPromptEnabled(false)
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.backdoor_must_open",
			Severity = "Warning",
		})
		return
	end
	if not isPlayerNearBackdoorOrDriver(player) then
		return
	end
	activeDeliveryWindow.Active = false
	setDeliveryDriverPromptEnabled(false)

	local soundPos = if activeDeliveryDriverModel and activeDeliveryDriverModel.Parent
		then activeDeliveryDriverModel:GetPivot().Position
		else Vector3.new(-42.5, 4.0, 43.0)
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = "SfxRelicReceive",
		Position = soundPos,
	})

	grant0300DeliveryRelic()
	self:RecordEventHandled()
	if eventDirectorService and eventDirectorService.EndEvent then
		eventDirectorService:EndEvent("BackdoorDelivery")
	end
end

function StoreDutyService:OnBackdoorDoorOpened(player: Player)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	if activeDeliveryWindow.Active then
		local wasReal = activeDeliveryWindow.IsReal
		if not wasReal then
			activeDeliveryWindow.Active = false
			clearDeliveryProps()
			-- docs/14 §2: opening up to the false knocker - it lunges in (its true face, even in Nightmare)
			GhostScares.Scare(player, "ghost_backdoor_knocker", "Lunge")
			if ruleEngineService then
				ruleEngineService:ReportViolation("RULE_05", player)
			end
			return
		end
		-- Real 03:00 delivery: enable the Delivery Driver's ProximityPrompt instead of auto-awarding the Relic
		local openNow = isBackdoorCurrentlyOpen()
		activeDeliveryWindow.DoorOpened = openNow
		setDeliveryDriverPromptEnabled(openNow and activeDeliveryWindow.DriverReady)
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.delivery_driver_waiting",
			Severity = "Info",
		})
		return
	end
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	-- Allow players outside in the back alley to open the backdoor to re-enter without triggering Rule 5.
	if root and root.Position.X < -38.5 then
		return
	end
	-- docs/14 §5: taking the body bag out to the dumpster is not a rule 5 breach
	if player:GetAttribute("CarryingBodyBag") == true then
		return
	end
	local hour = if shiftStateService then shiftStateService:GetCurrentHour() else 0
	local mode = if shiftStateService then shiftStateService:GetMode() else "shift"
	if hour ~= Constants.DeliveryAndTrashHour and mode ~= "tutorial" then
		if ruleEngineService then
			ruleEngineService:ReportViolation("RULE_05", player)
		end
	end
end

-- Hide spots: the player is anchored at HideAnchor while hidden. Leaving always goes through ExitHideSpot, from the
-- spot's own prompt or from the HideExit remote (E / on-screen button), so a prompt hidden by the locker can't trap anyone.
-- Package 2 (docs/12 B): every client animates the spot from HideSpotAnim (the locker door swings open and shut; the
-- hider's own HideViewController walks the camera in, or crouches and slides it under the counter), so the server
-- moves the character in/out a moment later, once the door is open.
local HIDING_ATTR = "HidingInSpot" -- replicated Player attribute; the client shows the exit button while it's true
local HIDE_TOGGLE_COOLDOWN = 1.1 -- covers the enter/exit animations; E can fire both the prompt and HideExit
local HIDE_ENTER_STEP = { Locker = 0.45, UnderCounter = 0.5 } -- seconds before the character is moved inside
local HIDE_EXIT_STEP = { Locker = 0.3, UnderCounter = 0.35 } -- seconds before the character is moved out
local hideToggleClock: { [Player]: number } = {}
local hideCharacters: { [Player]: Model } = {}
local hideEnteredClock: { [Player]: number } = {}

-- "Locker" or "UnderCounter": the spot's HideKind attribute, else from its name
local function hideSpotKind(hideSpot: Instance): string
	local kind = hideSpot:GetAttribute("HideKind")
	if kind == "Locker" or kind == "UnderCounter" then
		return kind
	end
	return if string.find(hideSpot.Name, "Counter", 1, true) then "UnderCounter" else "Locker"
end

-- The locker door that swings for this spot: the Door part nearest the HideAnchor (first one on a tie)
local function hideSpotDoor(hideSpot: Instance): BasePart?
	local anchor = hideSpot:FindFirstChild(Constants.Attachments.HideAnchor, true)
	local ref = if anchor and anchor:IsA("Attachment") then anchor.WorldPosition else nil
	local best: BasePart? = nil
	local bestDist = math.huge
	for _, d in ipairs(hideSpot:GetDescendants()) do
		if d:IsA("BasePart") and d.Name == "Door" then
			local dist = if ref then ((d.Position - ref) * Vector3.new(1, 0, 1)).Magnitude else 0
			if dist < bestDist - 1e-3 then
				best = d
				bestDist = dist
			end
		end
	end
	return best
end

local function fireHideAnim(hideSpot: Instance, player: Player, action: string)
	local kind = hideSpotKind(hideSpot)
	Remotes.GetEvent("Shift", "HideSpotAnim"):FireAllClients({
		Spot = hideSpot,
		Door = if kind == "Locker" then hideSpotDoor(hideSpot) else nil,
		Kind = kind,
		Action = action, -- "Enter" | "Exit" | "Yank"
		UserId = player.UserId,
	})
end

local function findHideSpotOf(userId: number): Instance?
	for _, hs in ipairs(CollectionService:GetTagged(Constants.Tags.HideSpot)) do
		if hs:GetAttribute(Constants.Attributes.OccupantUserId) == userId then
			return hs
		end
	end
	return nil
end

local function setHidePromptOccupied(hideSpot: Instance?, occupied: boolean)
	if not hideSpot then
		return
	end
	local prompt = hideSpot:FindFirstChildWhichIsA("ProximityPrompt", true)
	if prompt then
		PromptMeta.Apply(
			prompt,
			if occupied then "prompt.hide_occupied" else "prompt.hide_toggle",
			PromptMeta.HideObjectKey(hideSpot.Name)
		)
	end
end

local function releaseHideState(player: Player, hideSpot: Instance?)
	if hideSpot and hideSpot:GetAttribute(Constants.Attributes.OccupantUserId) == player.UserId then
		hideSpot:SetAttribute(Constants.Attributes.OccupantUserId, nil)
		setHidePromptOccupied(hideSpot, false)
	end
	hideCharacters[player] = nil
	hideEnteredClock[player] = nil
	if player:GetAttribute(HIDING_ATTR) ~= nil then
		player:SetAttribute(HIDING_ATTR, nil)
	end
end

-- True when a standing character centred on `pos` overlaps no collidable part.
local function isStandSpotClear(pos: Vector3, ignore: { Instance }): boolean
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	params.MaxParts = 1
	return #workspace:GetPartBoundsInBox(CFrame.new(pos), Vector3.new(1.8, 4, 1.8), params) == 0
end

-- ExitAnchor when it's clear; otherwise 3 studs out from the spot, front first, then the other sides.
local function pickHideExitCFrame(hideSpot: Instance, char: Model): CFrame
	local ignore: { Instance } = { char }
	local exitAnchor = hideSpot:FindFirstChild(Constants.Attachments.ExitAnchor, true)
	local exitPos: Vector3? = nil
	if exitAnchor and exitAnchor:IsA("Attachment") then
		exitPos = exitAnchor.WorldPosition
		-- Under-counter exits sit at crouch height; stand the character up on the floor below
		local standPos = exitAnchor.WorldPosition
		local floorHit = workspace:Raycast(standPos + Vector3.new(0, 2, 0), Vector3.new(0, -8, 0), (function()
			local rp = RaycastParams.new()
			rp.FilterType = Enum.RaycastFilterType.Exclude
			rp.FilterDescendantsInstances = { char, hideSpot }
			return rp
		end)())
		if floorHit and standPos.Y < floorHit.Position.Y + 2.9 then
			standPos = Vector3.new(standPos.X, floorHit.Position.Y + 3, standPos.Z)
		end
		if isStandSpotClear(standPos, ignore) then
			return CFrame.new(standPos) * exitAnchor.WorldCFrame.Rotation
		end
	end
	local minV, maxV = computeStructureWorldAABB(hideSpot)
	local center = (minV + maxV) * 0.5
	local half = (maxV - minV) * 0.5
	-- Front: toward the (blocked) ExitAnchor, else the way the hidden player faces, else the spot's pivot
	local look = Vector3.zAxis
	local hideAnchor = hideSpot:FindFirstChild(Constants.Attachments.HideAnchor, true)
	if exitPos then
		look = Vector3.new(exitPos.X - center.X, 0, exitPos.Z - center.Z)
	elseif hideAnchor and hideAnchor:IsA("Attachment") then
		look = hideAnchor.WorldCFrame.LookVector
	elseif hideSpot:IsA("Model") or hideSpot:IsA("BasePart") then
		look = (hideSpot :: any):GetPivot().LookVector
	end
	local flat = Vector3.new(look.X, 0, look.Z)
	local front = if flat.Magnitude > 0.05 then flat.Unit else Vector3.zAxis
	local right = front:Cross(Vector3.yAxis)
	local firstCF: CFrame? = nil
	for _, dir in ipairs({ front, -front, right, -right }) do
		local reach = math.abs(dir.X) * half.X + math.abs(dir.Z) * half.Z + 3
		local pos = Vector3.new(center.X + dir.X * reach, minV.Y + 3, center.Z + dir.Z * reach)
		local cf = CFrame.lookAt(pos, pos + dir)
		if isStandSpotClear(pos, ignore) then
			return cf
		end
		firstCF = firstCF or cf
	end
	return firstCF or CFrame.new(center + Vector3.new(0, 3, 0))
end

function StoreDutyService:ToggleHidePlayer(player: Player, hideSpot: Instance)
	local occupant = hideSpot:GetAttribute(Constants.Attributes.OccupantUserId)
	if occupant == player.UserId then
		self:ExitHideSpot(player)
		return
	end
	if occupant ~= nil then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.hidespot_occupied",
			Severity = "Warning",
		})
		Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
			CueId = "SfxErrorThud",
			Pitch = 0.9,
			Volume = 0.4,
		})
		return
	end
	if not strikeService or not strikeService:IsAlive(player) then
		return
	end
	if findHideSpotOf(player.UserId) ~= nil then
		return
	end
	local now = os.clock()
	if hideToggleClock[player] and (now - hideToggleClock[player]) < HIDE_TOGGLE_COOLDOWN then
		return
	end
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not char or not root then
		return
	end
	hideToggleClock[player] = now
	hideSpot:SetAttribute(Constants.Attributes.OccupantUserId, player.UserId)
	setHidePromptOccupied(hideSpot, true)
	hideCharacters[player] = char
	hideEnteredClock[player] = now
	player:SetAttribute(HIDING_ATTR, true)
	-- Freeze where they stand while the door opens / they crouch, then move them inside
	root.Anchored = true
	root.AssemblyLinearVelocity = Vector3.zero
	fireHideAnim(hideSpot, player, "Enter")
	task.delay(HIDE_ENTER_STEP[hideSpotKind(hideSpot)] or 0.45, function()
		if hideSpot:GetAttribute(Constants.Attributes.OccupantUserId) ~= player.UserId or hideCharacters[player] ~= char then
			return
		end
		local hideAnchor = hideSpot:FindFirstChild(Constants.Attachments.HideAnchor, true)
		if hideAnchor and hideAnchor:IsA("Attachment") and root.Parent then
			root.CFrame = hideAnchor.WorldCFrame
		end
	end)
end

-- Leave the hide spot this player occupies (prompt or HideExit remote). Only the occupant can leave it.
function StoreDutyService:ExitHideSpot(player: Player): boolean
	local hideSpot = findHideSpotOf(player.UserId)
	if not hideSpot then
		releaseHideState(player, nil)
		return false
	end
	local now = os.clock()
	if hideToggleClock[player] and (now - hideToggleClock[player]) < HIDE_TOGGLE_COOLDOWN then
		return false
	end
	hideToggleClock[player] = now
	local hidChar = hideCharacters[player]
	releaseHideState(player, hideSpot)
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	-- A struck-out player is parked (anchored) by StrikeService; a respawned character was never anchored here
	if not char or not root or (hidChar ~= nil and hidChar ~= char) then
		return true
	end
	if strikeService and not strikeService:IsAlive(player) then
		return true
	end
	fireHideAnim(hideSpot, player, "Exit")
	-- Step out once the door is open (or they've slid out from under the counter)
	task.delay(HIDE_EXIT_STEP[hideSpotKind(hideSpot)] or 0.3, function()
		if player.Character ~= char or not root.Parent or findHideSpotOf(player.UserId) ~= nil then
			return
		end
		if strikeService and not strikeService:IsAlive(player) then
			return
		end
		local exitCF = pickHideExitCFrame(hideSpot, char)
		root.Anchored = false
		root.AssemblyLinearVelocity = Vector3.zero
		char:PivotTo(exitCF)
	end)
	return true
end

-- The spot this player is hiding in and when they got in (os.clock), or nil. For the red-light hunt (package 4):
-- the Shift Haunter pulls a player out when it was chasing them and could still see them when they hid.
function StoreDutyService:GetHideInfo(player: Player): (Instance?, number?)
	local spot = findHideSpotOf(player.UserId)
	return spot, if spot then hideEnteredClock[player] else nil
end

-- Yank a hidden player out of their spot and have them eaten (instant death, any strike count): the door is torn
-- open, they're dropped outside and StrikeService runs the bite. Returns false when they weren't hiding.
-- instant: straight into the bite, no stare (the red-light hunt caught them)
function StoreDutyService:PullOutOfHideSpot(player: Player, ruleId: string, instant: boolean?): boolean
	if workspace:GetAttribute("ShiftClosing") == true then
		return false
	end
	local hideSpot = findHideSpotOf(player.UserId)
	if not hideSpot then
		return false
	end
	local hidChar = hideCharacters[player]
	releaseHideState(player, hideSpot)
	hideToggleClock[player] = os.clock()
	fireHideAnim(hideSpot, player, "Yank")
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if char and root and (hidChar == nil or hidChar == char) then
		local exitCF = pickHideExitCFrame(hideSpot, char)
		root.Anchored = false
		root.AssemblyLinearVelocity = Vector3.zero
		char:PivotTo(exitCF)
	end
	if strikeService and strikeService.Eliminate then
		strikeService:Eliminate(player, ruleId, nil, instant)
	end
	return true
end

-- docs/12 B/C: hiding under the counter breaks the counter rule (RULE_09) — pulled out and eaten — during the
-- red-light Haunter hunt (docs/19: every red light is the hunt now). RedLightHunt turns this on and off with
-- SetRedLightHuntActive.
local redLightHuntActive = false
-- While the hunt runs, the HUD's red-light row/card (RedRitual* fields) shows its relic task:
-- { Deadline = os.clock() deadline, Placed = 0/1, Total = 1 }
local redLightHuntStatus: { Deadline: number, Placed: number, Total: number }? = nil

-- One-way emergency air vent under the Ice Cream poster (Stockroom -> Main Store, active only during Red Light)
local stockroomVentInst: Instance? = nil
local stockroomVentPrompt: ProximityPrompt? = nil
local ventCrawlingUsers: { [number]: boolean } = {}

local function setStockroomVentOpen(open: boolean)
	if not stockroomVentInst or not stockroomVentInst.Parent or not stockroomVentPrompt or not stockroomVentPrompt.Parent then
		local gm = workspace:FindFirstChild("MoonMartGreybox")
		local ip = gm and gm:FindFirstChild("InteriorProps")
		local found = ip and ip:FindFirstChild("StockroomRedLightVent")
		if found then
			stockroomVentInst = found
			stockroomVentPrompt = found:FindFirstChildWhichIsA("ProximityPrompt", true)
		end
	end
	if stockroomVentPrompt and stockroomVentPrompt.Parent then
		stockroomVentPrompt.Enabled = open
	end
	local vent = stockroomVentInst
	if not vent or not vent.Parent then
		return
	end
	local grille = vent:FindFirstChild("StocksideGrille")
	if grille then
		local basePivot: CFrame? = grille:GetAttribute("ClosedPivot")
		if basePivot == nil then
			if grille:IsA("Model") then
				basePivot = grille:GetPivot()
				grille:SetAttribute("ClosedPivot", basePivot)
			elseif grille:IsA("BasePart") then
				basePivot = grille.CFrame
				grille:SetAttribute("ClosedPivot", basePivot)
			end
		end
		if basePivot then
			local targetCF = if open
				then (basePivot :: CFrame) * CFrame.Angles(math.rad(-78), 0, 0)
				else (basePivot :: CFrame)
			if grille:IsA("Model") then
				grille:PivotTo(targetCF)
			elseif grille:IsA("BasePart") then
				grille.CFrame = targetCF
			end
		end
	end
	local glow = vent:FindFirstChild("VentRedGlow", true)
	if glow and glow:IsA("PointLight") then
		glow.Enabled = open
	end
end

function StoreDutyService:BindStockroomVent(inst: Instance)
	stockroomVentInst = inst
	local prompt = ensurePrompt(inst, "prompt.vent_crawl", "obj.stockroom_vent", 7, redLightHuntActive)
	stockroomVentPrompt = prompt
	setStockroomVentOpen(redLightHuntActive)
	if prompt and not prompt:GetAttribute("BoundMoonMart") then
		prompt:SetAttribute("BoundMoonMart", true)
		prompt.Triggered:Connect(function(player: Player)
			if workspace:GetAttribute("ShiftClosing") == true
				or not redLightHuntActive
				or not ruleEngineService
				or ruleEngineService:GetLightMode() ~= "Red"
				or not strikeService
				or not strikeService:IsAlive(player)
				or player:GetAttribute("HidingInSpot") == true
				or ventCrawlingUsers[player.UserId]
			then
				return
			end
			local char = player.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
			if not hrp then
				return
			end
			-- Strictly one-way: must be on the Stockroom side (Z < -20.0)
			if hrp.Position.Z >= -20.0 then
				return
			end

			ventCrawlingUsers[player.UserId] = true
			hrp.Anchored = true
			hrp.AssemblyLinearVelocity = Vector3.zero

			local crawlDuration = 0.95
			Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
				CueId = "SfxDumpsterSlam",
				Position = Vector3.new(24.7, 2.2, -20.4),
				Pitch = 1.45,
				Volume = 0.45,
				MaxDuration = 0.65,
			})
			Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
				AnimId = "VentCrawl",
				Duration = crawlDuration,
			})

			task.spawn(function()
				local started = os.clock()
				local pStart = Vector3.new(24.7, 2.6, -21.5)
				local pMid = Vector3.new(24.7, 2.2, -20.0)
				local pEnd = Vector3.new(24.7, 3.0, -17.6)
				while os.clock() - started < crawlDuration do
					if not player.Parent
						or not hrp.Parent
						or not strikeService
						or not strikeService:IsAlive(player)
						or workspace:GetAttribute("ShiftClosing") == true
					then
						break
					end
					local alpha = math.clamp((os.clock() - started) / crawlDuration, 0, 1)
					local pos = if alpha < 0.5
						then pStart:Lerp(pMid, alpha * 2)
						else pMid:Lerp(pEnd, (alpha - 0.5) * 2)
					hrp.CFrame = CFrame.lookAt(pos, pos + Vector3.new(0, 0, 1))
					task.wait(0.025)
				end
				if hrp.Parent then
					if player.Parent and strikeService and strikeService:IsAlive(player) and workspace:GetAttribute("ShiftClosing") ~= true then
						hrp.CFrame = CFrame.lookAt(pEnd, pEnd + Vector3.new(0, 0, 1))
						Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
							CueId = "SfxSwitchClick",
							Position = Vector3.new(24.7, 2.2, -19.2),
							Pitch = 0.72,
							Volume = 0.6,
						})
					end
					hrp.AssemblyLinearVelocity = Vector3.zero
					hrp.Anchored = false
				end
				ventCrawlingUsers[player.UserId] = nil
			end)
		end)
	end
end

function StoreDutyService:SetRedLightHuntActive(active: boolean)
	redLightHuntActive = active == true
	if not redLightHuntActive then
		redLightHuntStatus = nil
	end
	setStockroomVentOpen(redLightHuntActive)
end

function StoreDutyService:SetRedLightHuntStatus(status: { Deadline: number, Placed: number, Total: number }?)
	redLightHuntStatus = status
end

function StoreDutyService:EnforceRedLightHiding()
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	if not redLightHuntActive then
		return
	end
	if not shiftStateService or shiftStateService:GetPhase() ~= "ActiveShift" then
		return
	end
	if not ruleEngineService or ruleEngineService:GetLightMode() ~= "Red" then
		return
	end
	for _, hs in ipairs(CollectionService:GetTagged(Constants.Tags.HideSpot)) do
		local userId = hs:GetAttribute(Constants.Attributes.OccupantUserId)
		if type(userId) == "number" and hideSpotKind(hs) == "UnderCounter" then
			local occupant = Players:GetPlayerByUserId(userId)
			if occupant then
				self:PullOutOfHideSpot(occupant, "RULE_09")
			end
		end
	end
end

-- Frees the player's hide spot without moving them (leaving the game or the shift).
function StoreDutyService:ReleaseHidePlayer(player: Player)
	releaseHideState(player, findHideSpotOf(player.UserId))
	hideToggleClock[player] = nil
end

-- Frees spots whose occupant left, died, struck out or respawned, so no spot stays taken by nobody.
function StoreDutyService:SweepHideOccupants()
	for _, hs in ipairs(CollectionService:GetTagged(Constants.Tags.HideSpot)) do
		local userId = hs:GetAttribute(Constants.Attributes.OccupantUserId)
		if userId ~= nil then
			local occupant = if type(userId) == "number" then Players:GetPlayerByUserId(userId) else nil
			if not occupant then
				hs:SetAttribute(Constants.Attributes.OccupantUserId, nil)
				setHidePromptOccupied(hs, false)
			else
				local char = occupant.Character
				local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
				local hidChar = hideCharacters[occupant]
				if (strikeService ~= nil and not strikeService:IsAlive(occupant))
					or not char
					or not hum
					or hum.Health <= 0
					or (hidChar ~= nil and hidChar ~= char)
				then
					releaseHideState(occupant, hs)
				end
			end
		end
	end
end

-- Zone light switches. A switch holds an explicit zone state (ZoneLightsOn) and sets every StoreLight of its zone to
-- it. The lights carry the same replicated attribute: AtmosphereAudioController turns their Light objects on/off
-- from it (also when restoring after an outage or red light); the server dims the zone's Neon tubes here.
-- Only the gameplay store (workspace.MoonMartGreybox) is switched, never the TitleBackdropStore copy.
local ZONE_LIGHTS_ON_ATTR = "ZoneLightsOn"
local ZONE_OFF_TUBE_TINT = Color3.fromRGB(34, 36, 40)
-- Map folders on store power. In a blackout their glowing (Neon) parts go dark and their Light objects that are not
-- StoreLights (freezer LEDs, desk lamp, canopy downlights) switch off; StoreLight Light objects are handled by
-- AtmosphereAudioController. Emergency lights and portable items (flashlights) keep working.
local STORE_POWERED_FOLDERS = { "InteriorProps", "LightingAndCctv", "Roof" }
-- Every glowing part dimmed by a switch or the blackout, with its original look
local dimmedNeonOriginals: { [BasePart]: { Material: Enum.Material, Color: Color3 } } = {}
-- Appliance Light objects switched off by the blackout (restored when the power returns)
local outageLightsOff: { [Light]: boolean } = {}

local function isInGameplayStore(inst: Instance): boolean
	local map = workspace:FindFirstChild("MoonMartGreybox")
	return map ~= nil and inst:IsDescendantOf(map)
end

-- The attribute a switch is matched on: its ZoneId (the whole room), else its LightId. Nil when it has neither, so
-- an unassigned switch matches nothing (rather than every light that also lacks the attribute).
local function getSwitchZoneKey(switchInst: Instance): (string?, any)
	for _, attrName in ipairs({ Constants.Attributes.ZoneId, Constants.Attributes.LightId }) do
		local value = switchInst:GetAttribute(attrName)
		if value ~= nil and value ~= "" then
			return attrName, value
		end
	end
	return nil, nil
end

local function setGlowLit(part: BasePart, lit: boolean)
	local orig = dimmedNeonOriginals[part]
	if not lit and not orig and part.Material == Enum.Material.Neon and part.Transparency < 0.99 then
		dimmedNeonOriginals[part] = { Material = part.Material, Color = part.Color }
		part.Material = Enum.Material.SmoothPlastic
		part.Color = part.Color:Lerp(ZONE_OFF_TUBE_TINT, 0.65)
	elseif lit and orig then
		dimmedNeonOriginals[part] = nil
		part.Material = orig.Material
		part.Color = orig.Color
	end
end

local function findTaggedAncestor(inst: Instance, tag: string, stop: Instance): Instance?
	local a: Instance? = inst
	while a and a ~= stop do
		if CollectionService:HasTag(a, tag) then
			return a
		end
		a = a.Parent
	end
	return nil
end

local function isPortableLight(inst: Instance, stop: Instance): boolean
	local a: Instance? = inst
	while a and a ~= stop do
		if a:IsA("Tool") or string.find(a.Name, "Flashlight", 1, true) then
			return true
		end
		a = a.Parent
	end
	return false
end

local function setFixtureLightEnabled(light: Light, powered: boolean)
	local authored = light:GetAttribute("StoreLightDefaultEnabled")
	if typeof(authored) ~= "boolean" then
		authored = light.Enabled
		light:SetAttribute("StoreLightDefaultEnabled", authored)
	end
	light.Enabled = powered and authored == true
end

-- Keep the emitter and visible tube on the same circuit.
local function refreshStoreLightGlow(lightInst: Instance)
	local lit = lightInst:GetAttribute(ZONE_LIGHTS_ON_ATTR) ~= false and not StorePower.IsOut()
	local parts: { Instance } = lightInst:GetDescendants()
	table.insert(parts, lightInst)
	for _, d in ipairs(parts) do
		if d:IsA("BasePart") then
			setGlowLit(d, lit)
		elseif d:IsA("Light") then
			setFixtureLightEnabled(d, lit)
		end
	end
end

local function setZoneLightsOn(zoneAttr: string, zoneKey: any, on: boolean)
	local map = workspace:FindFirstChild("MoonMartGreybox")
	if not map then
		return
	end
	map:SetAttribute("LightsOn_" .. zoneKey, on)
	for _, sw in ipairs(CollectionService:GetTagged(Constants.Tags.LightSwitch)) do
		if sw:GetAttribute(zoneAttr) == zoneKey and isInGameplayStore(sw) then
			sw:SetAttribute(ZONE_LIGHTS_ON_ATTR, on)
		end
	end
	for _, lightInst in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
		if lightInst:GetAttribute(zoneAttr) == zoneKey and isInGameplayStore(lightInst) then
			lightInst:SetAttribute(ZONE_LIGHTS_ON_ATTR, on)
			refreshStoreLightGlow(lightInst)
		end
	end
end

function StoreDutyService:SetupStoreLighting()
	local map = workspace:FindFirstChild("MoonMartGreybox")
	local props = map and map:FindFirstChild("InteriorProps")
	if not map or not props then
		return
	end
	-- Built-in furniture lights belong to the same circuits as the ceiling fixtures.
	for _, prop in ipairs(props:GetChildren()) do
		local zone = if prop.Name:match("^FreezerUnit_") then "FreezerWall"
			elseif prop.Name:match("^WindowSeat_") then "Aisles1To3"
			elseif prop.Name == "ManagerDesk" then "ManagerOffice"
			elseif prop.Name == "CashierCounter_Station" then "CounterArea"
			elseif prop.Name == "HotFoodHutch_Upgrade" then "MicrowaveCorner" else nil
		if zone then
			for _, lamp in ipairs(prop:GetDescendants()) do
				if lamp:IsA("BasePart") and (lamp.Name == "LEDTube" or lamp.Name == "HeaderFace"
					or lamp.Name == "UnderBarLED" or lamp.Name == "LampGlow" or lamp.Name == "CanopyLightbox"
					or lamp.Name:match("^MainCoveLED_")) then
					lamp:SetAttribute(Constants.Attributes.ZoneId, zone)
					lamp:AddTag(Constants.Tags.StoreLight)
				end
			end
		end
	end

	local hasSwitch: { [string]: boolean } = {}
	for _, switch in ipairs(CollectionService:GetTagged(Constants.Tags.LightSwitch)) do
		local zone = switch:GetAttribute(Constants.Attributes.ZoneId)
		if switch:IsDescendantOf(map) and typeof(zone) == "string" then
			hasSwitch[zone] = true
		end
	end
	local template = props:FindFirstChild("LightSwitch_Aisles")
	if template and template:IsA("BasePart") then
		for _, spec in ipairs({
			{ Zone = "FreezerWall", Light = "Light_Freezer", Position = Vector3.new(-16.4, 4.6, -12.5), Yaw = 0 },
			{ Zone = "MicrowaveCorner", Light = "Light_Microwave", Position = Vector3.new(7, 4.6, 49.9), Yaw = 90 },
		}) do
			if not hasSwitch[spec.Zone] then
				local switch = template:Clone()
				switch.Name = "LightSwitch_" .. spec.Zone
				switch:SetAttribute(Constants.Attributes.ZoneId, spec.Zone)
				switch:SetAttribute(Constants.Attributes.LightId, spec.Light)
				local pose = CFrame.new(spec.Position) * CFrame.Angles(0, math.rad(spec.Yaw), 0) * template.CFrame.Rotation
				local delta = pose * template.CFrame:Inverse()
				for _, child in ipairs(switch:GetDescendants()) do
					if child:IsA("BasePart") then
						child.CFrame = delta * child.CFrame
					elseif child:IsA("ProximityPrompt") then
						child:Destroy()
					end
				end
				switch.CFrame = pose
				switch.Parent = props
			end
		end
	end

	local function bindCircuit(inst: Instance)
		local _, key = getSwitchZoneKey(inst)
		if not key or not inst:IsDescendantOf(map) then
			return
		end
		local attribute = "LightsOn_" .. key
		if map:GetAttribute(attribute) == nil then
			map:SetAttribute(attribute, true)
		end
		inst:SetAttribute(ZONE_LIGHTS_ON_ATTR, map:GetAttribute(attribute))
		if inst:HasTag(Constants.Tags.StoreLight) then
			refreshStoreLightGlow(inst)
		end
	end
	for _, tag in ipairs({ Constants.Tags.StoreLight, Constants.Tags.LightSwitch }) do
		CollectionService:GetInstanceAddedSignal(tag):Connect(bindCircuit)
		for _, inst in ipairs(CollectionService:GetTagged(tag)) do
			bindCircuit(inst)
		end
	end
end

-- Blackout look for everything on store power (see STORE_POWERED_FOLDERS). Called when the power changes.
function StoreDutyService:RefreshStorePowerLighting()
	local map = workspace:FindFirstChild("MoonMartGreybox")
	if not map then
		return
	end
	local out = StorePower.IsOut()
	for _, folderName in ipairs(STORE_POWERED_FOLDERS) do
		local folder = map:FindFirstChild(folderName)
		if not folder then
			continue
		end
		for _, d in ipairs(folder:GetDescendants()) do
			local isPart = d:IsA("BasePart")
			if not (isPart or d:IsA("Light")) then
				continue
			end
			if findTaggedAncestor(d, Constants.Tags.EmergencyLight, map) or isPortableLight(d, map) then
				continue
			end
			local storeLight = findTaggedAncestor(d, Constants.Tags.StoreLight, map)
			if isPart then
				-- Microwave windows are driven by the cooking state (setMicrowaveGlass)
				if d.Name ~= "MW_Glass_1" and d.Name ~= "MW_Glass_2" then
					local zoneOff = storeLight ~= nil and storeLight:GetAttribute(ZONE_LIGHTS_ON_ATTR) == false
					setGlowLit(d :: BasePart, not (out or zoneOff))
				end
			elseif storeLight then
				setFixtureLightEnabled(d :: Light, not out and storeLight:GetAttribute(ZONE_LIGHTS_ON_ATTR) ~= false)
			else
				local light = d :: Light
				if out and light.Enabled then
					outageLightsOff[light] = true
					light.Enabled = false
				elseif not out and outageLightsOff[light] then
					outageLightsOff[light] = nil
					light.Enabled = true
				end
			end
		end
	end
end

local function resetAllZoneLights()
	local map = workspace:FindFirstChild("MoonMartGreybox")
	if map then
		for attribute in pairs(map:GetAttributes()) do
			if attribute:match("^LightsOn_") then
				map:SetAttribute(attribute, true)
			end
		end
	end
	for _, tagName in ipairs({ Constants.Tags.LightSwitch, Constants.Tags.StoreLight }) do
		for _, inst in ipairs(CollectionService:GetTagged(tagName)) do
			if isInGameplayStore(inst) and inst:GetAttribute(ZONE_LIGHTS_ON_ATTR) == false then
				inst:SetAttribute(ZONE_LIGHTS_ON_ATTR, true)
				if tagName == Constants.Tags.StoreLight then
					refreshStoreLightGlow(inst)
				end
			end
		end
	end
	for part, orig in pairs(dimmedNeonOriginals) do
		if part.Parent then
			part.Material = orig.Material
			part.Color = orig.Color
		end
	end
	table.clear(dimmedNeonOriginals)
	for light in pairs(outageLightsOff) do
		if light.Parent then
			light.Enabled = true
		end
	end
	table.clear(outageLightsOff)
end

local function getDynamicHazardsFolder(): Folder
	local existing = Workspace:FindFirstChild(DYNAMIC_HAZARDS_FOLDER)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = DYNAMIC_HAZARDS_FOLDER
	folder.Parent = Workspace
	return folder
end

local function getPersistentTrashFolder(): Folder
	local existing = Workspace:FindFirstChild(PERSISTENT_TRASH_FOLDER)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = PERSISTENT_TRASH_FOLDER
	folder.Parent = Workspace
	return folder
end

local function isFarFromActiveHazards(pos: Vector3): boolean
	for spot in pairs(activeSpillDeadlines) do
		local _, spos = getTargetPartAndPos(spot)
		if spos and Vector2.new(pos.X - spos.X, pos.Z - spos.Z).Magnitude < 4.5 then
			return false
		end
	end
	for spot in pairs(activeAnomalyProps) do
		local _, apos = getTargetPartAndPos(spot)
		if apos and Vector2.new(pos.X - apos.X, pos.Z - apos.Z).Magnitude < 4.5 then
			return false
		end
	end
	for trash in pairs(activeStoreTrash) do
		local _, tpos = getTargetPartAndPos(trash)
		if tpos and Vector2.new(pos.X - tpos.X, pos.Z - tpos.Z).Magnitude < 4.0 then
			return false
		end
	end
	return true
end

local function isPositionClearOfObstacles(pos: Vector3): boolean
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.RespectCanCollide = true
	overlap.MaxParts = 1
	local excl: { Instance } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then
			table.insert(excl, p.Character)
		end
	end
	local gb = Workspace:FindFirstChild("MoonMartGreybox")
	local shell = if gb then gb:FindFirstChild("BuildingShell") else nil
	if shell then
		for _, ch in ipairs(shell:GetChildren()) do
			if ch:IsA("BasePart") and (string.find(ch.Name, "Floor", 1, true) or string.find(ch.Name, "Tile", 1, true) or string.find(ch.Name, "Mat", 1, true)) then
				table.insert(excl, ch)
			end
		end
	end
	overlap.FilterDescendantsInstances = excl
	return #Workspace:GetPartBoundsInBox(CFrame.new(pos.X, 1.4, pos.Z), Vector3.new(1.5, 2.0, 1.5), overlap) == 0
end

local function pickRandomWalkableStorePos(): Vector3
	local best = Vector3.new(3.5, 0, 12.0)
	local foundClear = false
	for _ = 1, 20 do
		local rect = WALKABLE_STORE_RECTS[math.random(1, #WALKABLE_STORE_RECTS)]
		local rx = rect.MinX + math.random() * (rect.MaxX - rect.MinX)
		local rz = rect.MinZ + math.random() * (rect.MaxZ - rect.MinZ)
		local candidate = Vector3.new(rx, 0, rz)
		if isPositionClearOfObstacles(candidate) then
			if not foundClear then
				best = candidate
				foundClear = true
			end
			if isFarFromActiveHazards(candidate) then
				return candidate
			end
		end
	end
	return best
end

local function computeVisibleMinY(model: Instance): number?
	local minY = math.huge
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") and d.Transparency < 0.95 and d.Size.Magnitude > 0.03 then
			local cf = d.CFrame
			local hs = d.Size * 0.5
			local ey = math.abs(cf.RightVector.Y) * hs.X + math.abs(cf.UpVector.Y) * hs.Y + math.abs(cf.LookVector.Y) * hs.Z
			minY = math.min(minY, cf.Position.Y - ey)
		end
	end
	if minY == math.huge then
		return nil
	end
	return minY
end

local function resolveHazardFloorY(pos: Vector3, extraIgnore: Instance?): number
	local excl: { Instance } = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character then
			table.insert(excl, plr.Character)
		end
	end
	for _, name in ipairs({ DYNAMIC_HAZARDS_FOLDER, PERSISTENT_TRASH_FOLDER, "DroppedEquipment" }) do
		local f = Workspace:FindFirstChild(name)
		if f then
			table.insert(excl, f)
		end
	end
	if extraIgnore then
		table.insert(excl, extraIgnore)
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true

	local curY = 1.6
	for _ = 1, 5 do
		rayParams.FilterDescendantsInstances = excl
		local hit = Workspace:Raycast(Vector3.new(pos.X, curY, pos.Z), Vector3.new(0, -4, 0), rayParams)
		if not hit or not hit.Instance then
			break
		end
		local part = hit.Instance
		if part.Transparency < 0.95 and part.CanCollide and hit.Position.Y <= 0.8 then
			return hit.Position.Y
		end
		table.insert(excl, part)
		curY = hit.Position.Y - 0.02
	end
	return 0.04
end

function StoreDutyService:SpawnSpill()
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	local activeCount = 0
	for _ in pairs(activeSpillDeadlines) do
		activeCount += 1
	end
	if activeCount >= 5 then
		return
	end

	local pos = pickRandomWalkableStorePos()
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local hazards = if assets then assets:FindFirstChild("Hazards") else nil
	local tpl = if hazards then hazards:FindFirstChild(`SpillPuddle_{math.random(1, 3)}`) else nil

	local spotModel: Model
	local promptParent: BasePart
	if tpl and tpl:IsA("Model") then
		spotModel = tpl:Clone()
		spotModel.Name = `DynamicSpill_{math.floor(os.clock() * 100)}_{math.random(10, 99)}`
		for _, d in ipairs(spotModel:GetDescendants()) do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CanCollide = false
				d.CanQuery = false
				d.CastShadow = false
			end
		end
		local prim = spotModel.PrimaryPart or spotModel:FindFirstChildWhichIsA("BasePart")
		if not prim then
			local p = Instance.new("Part")
			p.Size = Vector3.new(2, 0.05, 2)
			p.Anchored = true
			p.CanCollide = false
			p.Transparency = 1
			p.Parent = spotModel
			prim = p
		end
		spotModel.PrimaryPart = prim
		promptParent = prim :: BasePart
		-- Keep the template's rest rotation (its thin cylinders are turned 90° on Z to lie flat); add a random world yaw
		local restRotation = spotModel:GetPivot().Rotation
		local floorY = resolveHazardFloorY(pos, spotModel)
		spotModel:PivotTo(CFrame.new(pos.X, floorY + 0.5, pos.Z) * CFrame.Angles(0, math.random() * math.pi * 2, 0) * restRotation)
		local visMinY = computeVisibleMinY(spotModel)
		if visMinY then
			spotModel:PivotTo(spotModel:GetPivot() + Vector3.new(0, (floorY + 0.014) - visMinY, 0))
		end
	else
		spotModel = Instance.new("Model")
		spotModel.Name = `DynamicSpill_{math.floor(os.clock() * 100)}_{math.random(10, 99)}`
		local puddle = Instance.new("Part")
		puddle.Name = "SpillPuddle"
		puddle.Size = Vector3.new(math.random(34, 48) / 10, 0.06, math.random(34, 48) / 10)
		puddle.CFrame = CFrame.new(pos.X, 0.03, pos.Z) * CFrame.Angles(0, math.random() * math.pi * 2, 0)
		puddle.Anchored = true
		puddle.CanCollide = false
		puddle.CanQuery = false
		puddle.CastShadow = false
		puddle.Material = Enum.Material.Glass
		puddle.Color = Color3.fromRGB(36, 46, 52)
		puddle.Transparency = 0.16
		puddle.Parent = spotModel
		spotModel.PrimaryPart = puddle
		promptParent = puddle
	end

	local promptPoint = Instance.new("Attachment")
	promptPoint.Name = Constants.Attachments.PromptPoint
	promptPoint.Parent = promptParent
	promptPoint.WorldPosition = Vector3.new(pos.X, 0.7, pos.Z)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "CleanSpillPrompt"
	PromptMeta.Apply(prompt, "prompt.mop_spill", "obj.floor_spill")
	prompt.MaxActivationDistance = 9
	prompt.HoldDuration = 0
	prompt.RequiresLineOfSight = true
	prompt.Enabled = true
	prompt.Parent = promptPoint

	spotModel.Parent = getDynamicHazardsFolder()
	dynamicHazardSpots[spotModel] = true

	local dur = if shiftStateService and shiftStateService:GetDifficulty() == "Nightmare" then 45 else Constants.SpillTimeoutSeconds
	activeSpillDeadlines[spotModel] = os.clock() + dur

	prompt.Triggered:Connect(function(player: Player)
		self:HandleInteractDuty(player, "CleaningMaintenance", spotModel, "CleanSpill")
	end)
end

function StoreDutyService:BindStoreTrashModel(trashModel: Model)
	if activeStoreTrash[trashModel] then
		return
	end
	activeStoreTrash[trashModel] = true
	CollectionService:AddTag(trashModel, Constants.Tags.StoreTrash)
	local prim = trashModel.PrimaryPart or trashModel:FindFirstChildWhichIsA("BasePart")
	if prim then
		local promptPoint = prim:FindFirstChild(Constants.Attachments.PromptPoint) :: Attachment?
		if not promptPoint then
			local att = Instance.new("Attachment")
			att.Name = Constants.Attachments.PromptPoint
			att.Position = Vector3.new(0, 1.0, 0)
			att.Parent = prim
			promptPoint = att
		elseif promptPoint.Position.Y < 0.85 then
			promptPoint.Position = Vector3.new(promptPoint.Position.X, 1.0, promptPoint.Position.Z)
		end
		local existingPrompt = (prim:FindFirstChildOfClass("ProximityPrompt") or (promptPoint and promptPoint:FindFirstChildOfClass("ProximityPrompt")))
		local prompt = existingPrompt or Instance.new("ProximityPrompt")
		prompt.Name = "SweepTrashPrompt"
		PromptMeta.Apply(prompt, "prompt.sweep_trash", "obj.store_trash")
		prompt.MaxActivationDistance = 9
		prompt.HoldDuration = 0
		prompt.RequiresLineOfSight = false
		prompt.Enabled = true
		prompt.Parent = promptPoint or prim
		if not prompt:GetAttribute("BoundMoonMart") then
			prompt:SetAttribute("BoundMoonMart", true)
			prompt.Triggered:Connect(function(player: Player)
				self:HandleInteractDuty(player, "CleaningMaintenance", trashModel, "SweepTrash")
			end)
		end
	end
end

function StoreDutyService:SpawnStoreTrash(customPos: Vector3?): Model?
	if workspace:GetAttribute("ShiftClosing") == true then
		return nil
	end
	local activeCount = 0
	for m in pairs(activeStoreTrash) do
		if m and m.Parent then
			activeCount += 1
		else
			activeStoreTrash[m] = nil
		end
	end
	if activeCount >= 10 then
		return nil
	end

	local pos = customPos or pickRandomWalkableStorePos()
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local hazards = if assets then assets:FindFirstChild("Hazards") else nil
	local tpl = if hazards then hazards:FindFirstChild(`StoreTrash_{math.random(1, 3)}`) else nil

	local trashModel: Model
	if tpl and tpl:IsA("Model") then
		trashModel = tpl:Clone()
	else
		trashModel = Instance.new("Model")
		local p = Instance.new("Part")
		p.Name = "TrashAnchor"
		p.Size = Vector3.new(1.8, 0.7, 1.8)
		p.Color = Color3.fromRGB(190, 175, 148)
		p.Parent = trashModel
		trashModel.PrimaryPart = p
	end
	trashModel.Name = `StoreTrash_{math.floor(os.clock() * 100)}_{math.random(10, 99)}`
	for _, d in ipairs(trashModel:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CastShadow = false
		end
	end
	local floorY = resolveHazardFloorY(pos, trashModel)
	trashModel:PivotTo(CFrame.new(pos.X, floorY + 0.5, pos.Z) * CFrame.Angles(0, math.random() * math.pi * 2, 0))
	local visMinY = computeVisibleMinY(trashModel)
	if visMinY then
		trashModel:PivotTo(trashModel:GetPivot() + Vector3.new(0, (floorY + 0.015) - visMinY, 0))
	end
	trashModel.Parent = getPersistentTrashFolder()
	self:BindStoreTrashModel(trashModel)
	return trashModel
end

function StoreDutyService:SpawnAnomaly(invisible: boolean, customPos: Vector3?, droppedTemplateName: string?)
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	local pos = if customPos and isPositionClearOfObstacles(customPos) then customPos else pickRandomWalkableStorePos()
	local spotModel = Instance.new("Model")
	spotModel.Name = `DynamicAnomaly_{math.floor(os.clock() * 100)}_{math.random(10, 99)}`

	local anchor = Instance.new("Part")
	anchor.Name = "Anchor"
	anchor.Size = Vector3.new(1.3, 0.9, 1.3)
	anchor.Position = Vector3.new(pos.X, 0.45, pos.Z)
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor.Parent = spotModel
	spotModel.PrimaryPart = anchor

	local vis: Instance? = nil
	local isDroppedStock = droppedTemplateName ~= nil and droppedTemplateName ~= ""
	-- docs/24 I: dropped stock keeps its product model; any other anomaly is a random cursed item model
	local tplSrc: Model? = if isDroppedStock then getProductTemplate(droppedTemplateName :: string) else pickAnomalyTemplate()
	do
		local tpl = tplSrc
		if tpl then
			local clone = tpl:Clone()
			clone.Name = if isDroppedStock then "FallenProductAnomaly" else "CursedItemAnomaly"
			local minV, maxV = computeModelWorldAABB(clone)
			local curSz = maxV - minV
			local maxDim = math.max(curSz.X, curSz.Y, curSz.Z)
			-- products shrink to ~1 stud; cursed items keep their size, but none smaller than ~1.1 studs long
			local targetDim = if isDroppedStock then 0.95 else math.max(maxDim, 1.1)
			if maxDim > 0.05 and math.abs(targetDim - maxDim) > 1e-3 then
				clone:ScaleTo(math.max(0.05, clone:GetScale() * (targetDim / maxDim)))
			end
			-- how far the pivot sits above the model's lowest visible point when upright (measured before the
			-- glasses-only parts are hidden; a yaw turn doesn't change it)
			local floorLift = 0
			if not isDroppedStock then
				clone:PivotTo(CFrame.new(0, 100, 0))
				local lo = computeModelWorldAABB(clone)
				floorLift = 100 - lo.Y
			end
			for _, d in ipairs(clone:GetDescendants()) do
				if d:IsA("BasePart") then
					d:SetAttribute("OrigTransparency", d.Transparency)
					d:SetAttribute(Constants.Attributes.IsHiddenInNakedEye, invisible)
					d.Anchored = true
					d.CanCollide = false
					d.CanQuery = false
					d.CastShadow = false
					if invisible then
						d.Transparency = 1
					end
				elseif d:IsA("Decal") or d:IsA("Texture") then
					d:SetAttribute("OrigTransparency", d.Transparency)
					if invisible then
						d.Transparency = 1
					end
				elseif d:IsA("SurfaceGui") then
					if invisible then
						d.Enabled = false
					end
				end
			end
			clone:SetAttribute(Constants.Attributes.IsHiddenInNakedEye, invisible)
			if isDroppedStock then
				clone:PivotTo(
					CFrame.new(pos.X, 0.25, pos.Z)
						* CFrame.Angles(math.rad(math.random(65, 85)), math.random() * math.pi * 2, math.rad(math.random(-20, 20)))
				)
			else
				-- upright, turned at random, resting on the floor (y = 0)
				clone:PivotTo(CFrame.new(pos.X, floorLift + 0.02, pos.Z) * CFrame.Angles(0, math.random() * math.pi * 2, 0))
			end
			clone.Parent = spotModel
			vis = clone
		end
	end

	spotModel:SetAttribute(Constants.Attributes.IsHiddenInNakedEye, invisible)
	-- the client's smoke aura breathes faster as this nears (AnomalyAura.luau)
	local lifetime = 65
	spotModel:SetAttribute("AnomalyExpiresAt", workspace:GetServerTimeNow() + lifetime)

	if not vis then
		local p = Instance.new("Part")
		p.Name = "ActiveAnomalyOrb"
		p.Shape = Enum.PartType.Ball
		p.Size = Vector3.new(1.5, 1.5, 1.5)
		p.Position = Vector3.new(pos.X, 0.95, pos.Z)
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.Neon
		p.Color = if invisible then Color3.fromRGB(165, 95, 255) else Color3.fromRGB(95, 25, 35)
		p.Transparency = if invisible then 1 else 0.15
		p:SetAttribute(Constants.Attributes.IsHiddenInNakedEye, invisible)
		p.Parent = spotModel
		vis = p
	end

	local promptPoint = Instance.new("Attachment")
	promptPoint.Name = Constants.Attachments.PromptPoint
	promptPoint.Position = Vector3.new(0, 0.90, 0)
	promptPoint.Parent = anchor

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "BagAnomalyPrompt"
	PromptMeta.Apply(
		prompt,
		if invisible then "prompt.bag_anomaly_uv" else "prompt.bag_anomaly",
		if droppedTemplateName then "obj.dropped_stock" else "obj.anomaly"
	)
	prompt.MaxActivationDistance = 9
	prompt.HoldDuration = 0
	prompt.RequiresLineOfSight = false
	prompt.Enabled = true
	prompt.Parent = promptPoint

	spotModel.Parent = getDynamicHazardsFolder()
	dynamicHazardSpots[spotModel] = true

	activeAnomalyProps[spotModel] = {
		Deadline = os.clock() + lifetime,
		Invisible = invisible,
		VisualPart = vis,
	}

	prompt.Triggered:Connect(function(player: Player)
		self:HandleInteractDuty(player, "AnomalousDisposal", spotModel, "BagAnomaly")
	end)
end

-- Returns true when the real truck is arriving (DeliveryTruckRun): `onAtDoor` then runs once the driver reaches the
-- back door. Otherwise the knocker/driver is already standing at the door.
local function spawn0300DeliveryTruckAndDriver(isReal: boolean, onAtDoor: () -> ()): boolean
	clearDeliveryProps()
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local propsFolder = if assets then assets:FindFirstChild("Props") else nil
	local itemsFolder = if assets then assets:FindFirstChild("Items") else nil

	local truckTpl = if propsFolder then propsFolder:FindFirstChild("DeliveryTruck") else nil
	local trk: Model? = nil
	if isReal and truckTpl and truckTpl:IsA("Model") then
		trk = truckTpl:Clone()
	end

	-- Both real and false deliveries use their authored cast, including the cap/crate.
	-- docs/14 §2, Nightmare: the false knocker copies the driver (his model and a box), so only the knock gives it away.
	local driverCopy = not isReal
		and shiftStateService ~= nil
		and shiftStateService:GetDifficulty() == "Nightmare"
	local baseCF = CFrame.lookAt(Vector3.new(-42.5, 3.0, 43.0), Vector3.new(-38.5, 3.0, 43.0))
	local drv = NpcCastModels.Clone(if isReal or driverCopy then "Special_DeliveryDriver" else "Ghost_BackdoorKnocker",
		if isReal then "Active0300DeliveryDriver" else "ActiveFalseDeliveryKnocker", baseCF)
	if not drv then
		if trk then
			trk:Destroy()
		end
		return false
	end
	if not isReal and not driverCopy then
		-- docs/14 §2: through the peephole the knocker is too tall, its head bowed
		local scale = 1.18
		drv:ScaleTo(drv:GetScale() * scale)
		drv:PivotTo(CFrame.new(baseCF.Position.X, baseCF.Position.Y * scale, baseCF.Position.Z) * baseCF.Rotation)
		local neck = drv:FindFirstChild("Neck", true)
		if neck and neck:IsA("Motor6D") then
			neck.C0 = CFrame.new(neck.C0.Position) * CFrame.Angles(math.rad(-38), 0, 0) * neck.C0.Rotation
		end
	end

	local relicTpl = if itemsFolder then itemsFolder:FindFirstChild("DeliveryRelic") else nil
	if (isReal or driverCopy) and relicTpl and relicTpl:IsA("Model") then
		local r = relicTpl:Clone()
		r.Name = "DriverRelicProp"
		for _, d in ipairs(r:GetDescendants()) do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CanCollide = false
				d.CanQuery = false
			end
		end
		r:PivotTo(baseCF * CFrame.new(0, 0.25, -1.35))
		r.Parent = drv
	end

	-- Real 03:00 delivery: attach a disabled ProximityPrompt to the driver (enabled once Door_Backdoor is open)
	if isReal then
		local hostPart: BasePart? = (drv:FindFirstChild("Torso") or drv:FindFirstChild("HumanoidRootPart") or drv.PrimaryPart or drv:FindFirstChildWhichIsA("BasePart")) :: BasePart?
		if hostPart and hostPart:IsA("BasePart") then
			local att = Instance.new("Attachment")
			att.Name = "DeliveryDriverPromptPoint"
			att.Position = Vector3.new(0, 0.6, -0.8)
			att.Parent = hostPart

			local prompt = Instance.new("ProximityPrompt")
			prompt.Name = "DeliveryDriverPrompt"
			PromptMeta.Apply(prompt, "prompt.talk_delivery_driver", "npc.special_delivery_driver.name")
			prompt.MaxActivationDistance = 10
			prompt.HoldDuration = 0
			prompt.RequiresLineOfSight = true
			prompt.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
			prompt.Enabled = false
			prompt.Parent = att
			prompt.Triggered:Connect(function(player: Player)
				openDeliveryDriverDialog(player)
			end)
			activeDeliveryPrompt = prompt
		end
	end

	activeDeliveryDriverModel = drv
	if trk then
		-- package 5 (docs/12 G): the truck backs down the alley, the driver climbs out and walks to the door
		trk.Name = "Active0300DeliveryTruck"
		activeDeliveryTruck = trk
		activeDeliveryRun = DeliveryTruckRun.Arrive(trk, drv, getDynamicHazardsFolder(), onAtDoor)
		return true
	end
	drv.Parent = getDynamicHazardsFolder()
	return false
end

function StoreDutyService:CancelDeliveryWindow(): boolean
	if not activeDeliveryWindow.Active then
		return false
	end
	local wasPendingReal = activeDeliveryWindow.IsReal == true and not deliveryDone0300
	activeDeliveryWindow = { Active = false, IsReal = false, ExpiresAt = 0, DriverReady = false, DoorOpened = false }
	setDeliveryDriverPromptEnabled(false)
	clearDeliveryProps()
	return wasPendingReal
end

function StoreDutyService:StartDeliveryWindow(isReal: boolean, durationSeconds: number)
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	local window = {
		Active = true,
		IsReal = isReal,
		ExpiresAt = os.clock() + durationSeconds,
		DriverReady = false,
		DoorOpened = isBackdoorCurrentlyOpen(),
	}
	activeDeliveryWindow = window
	local pattern = if isReal then "RealKnock212" else "MimicKnock"
	local function knock()
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			Pattern = pattern,
			Position = BACKDOOR_KNOCK_POS,
		})
	end
	local function startKnocking()
		knock()
		task.delay(math.max(6, durationSeconds * 0.45), function()
			if activeDeliveryWindow == window and window.Active and not workspace:GetAttribute("ShiftClosing") then
				knock()
			end
		end)
	end
	local function onDriverAtDoor()
		if activeDeliveryWindow == window and window.Active and not workspace:GetAttribute("ShiftClosing") then
			window.DriverReady = true
			window.ExpiresAt = os.clock() + durationSeconds
			local openNow = isBackdoorCurrentlyOpen()
			window.DoorOpened = openNow
			if isReal then
				setDeliveryDriverPromptEnabled(openNow)
			end
			startKnocking()
		end
	end
	local arriving = spawn0300DeliveryTruckAndDriver(isReal, onDriverAtDoor)
	if arriving then
		window.ExpiresAt = os.clock() + durationSeconds + 40 -- reset when he reaches the door
	else
		onDriverAtDoor()
	end
end

-- === New Random Event Handlers ===

function StoreDutyService:TriggerShelfPoltergeistDrop()
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	if #shelfInsts == 0 then
		return
	end
	local shelf = shelfInsts[math.random(1, #shelfInsts)]
	local cur = math.max(15, (shelfStock[shelf] or 100) - 25)
	shelfStock[shelf] = cur
	self:SyncShelfVisuals(shelf)
	updateShelfPromptTexts(shelf)
	local _, pos = getTargetPartAndPos(shelf)
	local shelfPos = pos or Vector3.new(3.5, 0, 10)

	local zone = self:GetActiveZoneForFixture(shelf.Name)
	local dropTplName: string? = if zone then zone.TemplateName else nil
	if zone and zone.Variants and #zone.Variants > 0 then
		dropTplName = zone.Variants[math.random(1, #zone.Variants)].TemplateName
	end
	local dropCount = math.random(1, 2)
	for i = 1, dropCount do
		local sideSign = if i % 2 == 1 then 1 else -1
		local chosenPos: Vector3? = nil
		for _ = 1, 6 do
			local dropX = math.clamp(shelfPos.X + sideSign * (3.0 + math.random() * 1.1), -14.2, 24.0)
			local dropZ = math.clamp(shelfPos.Z + (math.random() - 0.5) * 6.5, -13.0, 29.0)
			local cand = Vector3.new(dropX, 0, dropZ)
			if isPositionClearOfObstacles(cand) and isFarFromActiveHazards(cand) then
				chosenPos = cand
				break
			end
		end
		local makeInvisible = math.random() < 0.5
		self:SpawnAnomaly(makeInvisible, chosenPos or pickRandomWalkableStorePos(), dropTplName)
	end

	Remotes.GetEvent("Shift", "RandomEventFx"):FireAllClients({
		Type = "ShelfPoltergeistDrop",
		Position = shelfPos,
		ShelfName = shelf.Name,
	})
	Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
		MessageKey = "event.shelf_poltergeist.alert",
		Severity = "Warning",
	})
end

function StoreDutyService:StartPhantomPhoneRing(durationSeconds: number)
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	phoneRingActive = true
	phoneRingToken += 1

	local roll = math.random()
	if roll < 0.40 then
		phoneCallCategory = "RealManager"
		phoneCallerKey = "prompt.phone_caller_manager"
	elseif roll < 0.65 then
		phoneCallCategory = "SpoofManagerGhost"
		phoneCallerKey = "prompt.phone_caller_manager"
	elseif roll < 0.80 then
		phoneCallCategory = "UnknownGhost"
		phoneCallerKey = "prompt.phone_caller_unknown"
	else
		phoneCallCategory = "ObviousNonManager"
		local otherIdx = math.random(1, 3)
		phoneCallerKey = `prompt.phone_caller_other_{otherIdx}`
	end

	activePhoneRuntimeId = ""
	activePhonePlayer = nil
	if not storePhonePrompt or not storePhonePrompt.Parent or not storePhoneInst or not storePhoneInst.Parent then
		local taggedPhone = CollectionService:GetTagged(Constants.Tags.StorePhone)[1]
		if taggedPhone then
			self:BindStorePhone(taggedPhone)
		end
	end
	if storePhonePrompt then
		PromptMeta.Apply(storePhonePrompt, "event.phantom_phone.prompt", phoneCallerKey)
		storePhonePrompt.Enabled = true
	end
	workspace:SetAttribute("StorePhoneCallerKey", phoneCallerKey)
	workspace:SetAttribute("StorePhoneRinging", true)

	local targetPart: BasePart? = nil
	local phonePos = Vector3.new(25.5, 3.3, 45.7)
	if storePhoneInst then
		targetPart, phonePos = getTargetPartAndPos(storePhoneInst)
	end
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = "SfxPhoneRing",
		AttachTo = targetPart or storePhoneInst,
		Position = phonePos,
		LoopKey = "StorePhoneRing",
	})
end

function StoreDutyService:StopPhantomPhoneRing()
	phoneRingActive = false
	phoneRingToken += 1
	stopStorePhoneRingLoop()
	if storePhonePrompt then
		storePhonePrompt.Enabled = false
		PromptMeta.Apply(storePhonePrompt, "event.phantom_phone.prompt", "obj.phone")
	end
	if activePhoneRuntimeId ~= "" then
		local oldId = activePhoneRuntimeId
		activePhoneRuntimeId = ""
		activePhonePlayer = nil
		Remotes.GetEvent("Shift", "NpcPromptAction"):FireAllClients({
			Action = "ForceClose",
			RuntimeId = oldId,
		})
	end
end

function StoreDutyService:StartFreezerDoorSurge(durationSeconds: number)
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	self:StopFreezerDoorSurge(false)
	if #freezerDoors == 0 then
		return
	end
	local pickedUnit = freezerDoors[math.random(1, #freezerDoors)]
	if not pickedUnit.Panels or #pickedUnit.Panels == 0 then
		return
	end
	local panel = pickedUnit.Panels[math.random(1, #pickedUnit.Panels)]
	local door = panel.DoorPart

	local mist = Instance.new("ParticleEmitter")
	mist.Name = "FreezerColdMist"
	mist.Rate = 24
	mist.Lifetime = NumberRange.new(1.2, 2.2)
	mist.Speed = NumberRange.new(1.5, 3.2)
	mist.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.8),
		NumberSequenceKeypoint.new(1, 2.8),
	})
	mist.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	mist.Color = ColorSequence.new(Color3.fromRGB(205, 232, 255))
	mist.Parent = door

	local openTween = TweenService:Create(panel.AlphaVal, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Value = 1,
	})
	openTween:Play()

	if panel.Prompt then
		panel.Prompt.Enabled = true
	end
	openFreezerEntry = {
		UnitModel = pickedUnit.Model,
		Panel = panel,
		Mist = mist,
		ActiveTween = openTween,
	}
	-- docs/12 E: 20 s to close it (Nightmare 15). Too late = every player gets the freezer wraith's frost scare
	-- and 1 strike each; then the door slams shut by itself.
	local entry = openFreezerEntry
	local isNightmare = shiftStateService ~= nil and shiftStateService:GetDifficulty() == "Nightmare"
	local closeWithin = if isNightmare
		then Constants.GhostScares.FreezerCloseSecondsNightmare
		else Constants.GhostScares.FreezerCloseSeconds
	task.delay(closeWithin, function()
		if workspace:GetAttribute("ShiftClosing") == true or openFreezerEntry ~= entry then
			return -- closed in time (or the event already ended)
		end
		GhostScares.ScareAll("sghost_freezer_wraith", "Frost")
		if strikeService and strikeService.TriggerStoreWideBreach then
			strikeService:TriggerStoreWideBreach("FreezerDoorSurge")
		end
		self:StopFreezerDoorSurge(false)
		if eventDirectorService then
			eventDirectorService:EndEvent("FreezerDoorSurge")
		end
	end)
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = "SfxDumpsterSlam",
		Position = door.Position,
		Pitch = 0.72,
	})
	Remotes.GetEvent("Shift", "RuleAlert"):FireAllClients({
		MessageKey = "event.freezer_surge.alert",
		Severity = "Warning",
	})
	Remotes.GetEvent("Shift", "RandomEventFx"):FireAllClients({
		Type = "FreezerDoorSurge",
		Active = true,
		Duration = durationSeconds,
	})
end

function StoreDutyService:StopFreezerDoorSurge(closedByPlayer: boolean, player: Player?)
	local cur = openFreezerEntry
	openFreezerEntry = nil
	if cur then
		if cur.ActiveTween then
			cur.ActiveTween:Cancel()
		end
		if cur.Panel and cur.Panel.AlphaVal and cur.Panel.AlphaVal.Parent then
			TweenService:Create(cur.Panel.AlphaVal, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Value = 0,
			}):Play()
		end
		if cur.Mist and cur.Mist.Parent then
			cur.Mist:Destroy()
		end
		if cur.Panel and cur.Panel.Prompt then
			cur.Panel.Prompt.Enabled = false
		end
		if closedByPlayer then
			self:RecordEventHandled()
			Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
				CueId = "SfxDumpsterSlam",
				Position = cur.Panel.DoorPart.Position,
				Pitch = 1.05,
			})
			if player then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "event.freezer_surge.closed",
					Severity = "Info",
				})
			end
			if eventDirectorService then
				eventDirectorService:EndEvent("FreezerDoorSurge")
			end
		end
	end
	Remotes.GetEvent("Shift", "RandomEventFx"):FireAllClients({
		Type = "FreezerDoorSurge",
		Active = false,
	})
end

-- Drops any microwave meal order a player is holding (they left the game or left the shift mid-order),
-- so the customer's order can be picked up again instead of stalling forever.
function StoreDutyService:ReleasePlayer(player: Player)
	lastFridgeTriggerClock[player] = nil
	local removedAny = false
	for idx = #mealOrders, 1, -1 do
		local order = mealOrders[idx]
		if order.Holder == player and (order.Stage == "Cold" or order.Stage == "Hot") then
			table.remove(mealOrders, idx)
			removedAny = true
		end
	end
	if removedAny then
		refreshMicrowavePrompts()
	end
	if activeDeliveryDialogPlayer == player then
		activeDeliveryRuntimeId = ""
		activeDeliveryDialogPlayer = nil
	end
	ventCrawlingUsers[player.UserId] = nil
	self:ReleaseHidePlayer(player)
end

local function restoreWorldBasketIfMissing()
	local ip = Workspace:FindFirstChild("MoonMartGreybox") and Workspace.MoonMartGreybox:FindFirstChild("InteriorProps")
	if not ip then
		return
	end
	for _, m in ipairs(CollectionService:GetTagged(Constants.Tags.ShoppingBasket)) do
		if m and m:IsDescendantOf(ip) then
			return
		end
	end
	local assets = ServerStorage:FindFirstChild("AssetTemplates")
	local items = if assets then assets:FindFirstChild("Items") else nil
	local tpl = if items then items:FindFirstChild("ShoppingBasket") else nil
	if tpl and tpl:IsA("Model") then
		local wb = tpl:Clone()
		wb.Name = "StoreShoppingBasket"
		wb:SetAttribute(Constants.Attributes.EquipmentId, "ShoppingBasket")
		wb:PivotTo(CFrame.new(1.85, 0.04, 38.05) * CFrame.Angles(0, math.rad(14), 0))
		for _, d in ipairs(wb:GetDescendants()) do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CanCollide = false
				d.CanQuery = false
			end
		end
		local base = wb.PrimaryPart or wb:FindFirstChildWhichIsA("BasePart")
		if base then
			local pAtt = Instance.new("Attachment")
			pAtt.Name = Constants.Attachments.PromptPoint
			pAtt.Position = Vector3.new(0, 0.85, 0)
			pAtt.Parent = base
		end
		CollectionService:AddTag(wb, Constants.Tags.ShoppingBasket)
		wb.Parent = ip
	end
end

local function clearDynamicHazards()
	-- Clear spills & anomalies (including dynamic floor hazards)
	for spot in pairs(activeSpillDeadlines) do
		activeSpillDeadlines[spot] = nil
		if dynamicHazardSpots[spot] then
			dynamicHazardSpots[spot] = nil
			spot:Destroy()
		else
			local p = getTargetPartAndPos(spot)
			if p then p.Transparency = 1 end
			local pr = spot:FindFirstChildWhichIsA("ProximityPrompt", true)
			if pr then pr.Enabled = false end
		end
	end
	for spot, info in pairs(activeAnomalyProps) do
		if info.VisualPart then info.VisualPart:Destroy() end
		activeAnomalyProps[spot] = nil
		if dynamicHazardSpots[spot] then
			dynamicHazardSpots[spot] = nil
			spot:Destroy()
		else
			local pr = spot:FindFirstChildWhichIsA("ProximityPrompt", true)
			if pr then pr.Enabled = false end
		end
	end
	local dynFolder = Workspace:FindFirstChild(DYNAMIC_HAZARDS_FOLDER)
	if dynFolder then
		for _, ch in ipairs(dynFolder:GetChildren()) do
			ch:Destroy()
		end
	end
	table.clear(dynamicHazardSpots)
end

function StoreDutyService:BeginClosing()
	clearDeliveryProps()
	activeDeliveryWindow = { Active = false, IsReal = false, ExpiresAt = 0, DriverReady = false, DoorOpened = false }
	clearDynamicHazards()
	if phoneRingActive or activePhoneRuntimeId ~= "" then
		self:StopPhantomPhoneRing()
	end
	if openFreezerEntry then
		self:StopFreezerDoorSurge(false)
	end
	decayAccumulator = 0
	trashSpawnAccum = 0
	trashOverloadSeconds = 0
	table.clear(shelfEmptyTimer)
	GhostScares.Reset()
	HaunterEncounter.ClearSightings()
	if ruleEngineService then
		ruleEngineService:BeginClosing()
	end
	-- Restoring power resumes the existing checkout and microwave timers.
	if StorePower.IsOut() then
		StorePower.SetOutage(false)
		if strikeService then
			strikeService:SetCctvPower(false)
		end
		self:OnStorePowerChanged(false)
	end
end

function StoreDutyService:OnEndlessNewNight()
	dumpDone0300 = false
	deliveryDone0300 = false
	relicPurifiedThisShift = false
	lastObservedHour = 0
	trashOverloadSeconds = 0
	clearDeliveryProps()
	self:RandomizeRetailShelves()
end

function StoreDutyService:ResetForNewShift(isContinuation: boolean?)
	table.clear(lastInteractClock)
	table.clear(lastFridgeTriggerClock)
	table.clear(activeChoreBusyUntil)
	refreshMiniFridgePrompts()
	shiftStats = {
		CustomersServed = 0,
		OrdersMicrowaved = 0,
		ShelvesRestocked = 0,
		SpillsCleaned = 0,
		AnomaliesBagged = 0,
		RandomEventsHandled = 0,
		RevenueBaht = 0,
		CashGradePenalty = 0,
	}
	completedDutiesCount = 0
	dumpDone0300 = false
	deliveryDone0300 = false
	table.clear(ventCrawlingUsers)
	setStockroomVentOpen(false)
	lastObservedHour = 0
	decayAccumulator = 0
	trashSpawnAccum = 0
	trashOverloadSeconds = 0
	relicPurifiedThisShift = false
	sharedRelicCount = 0
	table.clear(unlockedTodo)
	table.clear(unlockedRules)
	local docEvt = Remotes.GetEvent("Shift", "DocUnlockSync")
	for _, p in ipairs(Players:GetPlayers()) do
		docEvt:FireClient(p, {
			TodoUnlocked = unlockedTodo[p] == true,
			RulesUnlocked = unlockedRules[p] == true,
		})
	end
	clearDeliveryProps()

	table.clear(cashierReadyByLane)
	for _, pr in pairs(cashierPromptsByLane) do
		pr.Enabled = false
	end
	for lane = 1, 2 do
		posLaneStateTokens[lane] = (posLaneStateTokens[lane] or 0) + 1
		local seq = if posLaneStates[lane] then posLaneStates[lane].DrawerPulseSeq else 0
		posLaneStates[lane] = createEmptyPosLaneState()
		posLaneStates[lane].DrawerPulseSeq = seq
	end
	self:BroadcastPosSync()

	-- Reset both microwaves to locked/idle
	table.clear(mealOrders)
	for inst, unit in pairs(microwaveUnits) do
		microwaveSeqTokens[inst] = (microwaveSeqTokens[inst] or 0) + 1
		unit.Busy = false
		unit.CurrentOrder = nil
		unit.ReadyOrder = nil
		unit.CookEndsAt = nil
		unit.Operator = nil
		setMicrowaveGlass(inst, false)
	end
	refreshMicrowavePrompts()

	clearDynamicHazards()

	-- Persistent Store Trash: carries over across surviving shifts (isContinuation = true), wiped only on full reset!
	local trashFolder = Workspace:FindFirstChild(PERSISTENT_TRASH_FOLDER)
	if not isContinuation then
		table.clear(activeStoreTrash)
		if trashFolder then
			for _, ch in ipairs(trashFolder:GetChildren()) do
				ch:Destroy()
			end
		end
	elseif trashFolder then
		for _, ch in ipairs(trashFolder:GetChildren()) do
			if ch:IsA("Model") then
				self:BindStoreTrashModel(ch)
			end
		end
	end
	restoreWorldBasketIfMissing()

	activeDeliveryWindow = { Active = false, IsReal = false, ExpiresAt = 0, DriverReady = false, DoorOpened = false }
	self:StopPhantomPhoneRing()
	self:StopFreezerDoorSurge(false)
	for _, fd in ipairs(freezerDoors) do
		for _, panel in ipairs(fd.Panels) do
			panel.AlphaVal.Value = 0
		end
	end

	-- Reset hide spots occupant
	for _, hs in ipairs(CollectionService:GetTagged(Constants.Tags.HideSpot)) do
		hs:SetAttribute(Constants.Attributes.OccupantUserId, nil)
		setHidePromptOccupied(hs, false)
	end
	for _, p in ipairs(Players:GetPlayers()) do
		releaseHideState(p, nil)
	end
	table.clear(hideToggleClock)

	-- Every zone's lights start the shift switched on
	resetAllZoneLights()

	-- Shuffle & rebuild shelf products cleanly per shift
	self:RandomizeRetailShelves()
end

function StoreDutyService:TickDuties(dt: number, _elapsed: number)
	if workspace:GetAttribute("ShiftClosing") == true then
		return
	end
	if not shiftStateService or shiftStateService:GetPhase() ~= "ActiveShift" then
		return
	end

	local now = os.clock()
	local isNightmare = shiftStateService:GetDifficulty() == "Nightmare"
	local curHour = shiftStateService:GetCurrentHour()
	if curHour == Constants.ShiftStartHour and lastObservedHour > Constants.ShiftStartHour then
		dumpDone0300 = false
		deliveryDone0300 = false
	end
	lastObservedHour = curHour

	if shiftStateService:GetMode() == "shift" and #shelfInsts > 0 then
		decayAccumulator += dt
		if decayAccumulator >= 15 then
			decayAccumulator = 0
			local idx = math.random(1, #shelfInsts)
			local targetShelf = shelfInsts[idx]
			local decay = 1
			local cur = shelfStock[targetShelf] or 100
			cur = math.max(0, cur - decay)
			shelfStock[targetShelf] = cur

			self:SyncShelfVisuals(targetShelf)
			updateShelfPromptTexts(targetShelf)
		end

		local emptyGrace = if isNightmare then 12 else Constants.ShelfEmptyGraceSeconds
		for _, shelf in ipairs(shelfInsts) do
			if (shelfStock[shelf] or 100) <= 0 then
				shelfEmptyTimer[shelf] = (shelfEmptyTimer[shelf] or 0) + dt
				if shelfEmptyTimer[shelf] >= emptyGrace then
					shelfEmptyTimer[shelf] = 0
					shelfStock[shelf] = 15
					self:SyncShelfVisuals(shelf)
					if ruleEngineService then
						local targetP = if shiftStateService and shiftStateService.GetParticipants
							then shiftStateService:GetParticipants()[1]
							else Players:GetPlayers()[1]
						ruleEngineService:ReportViolation("RULE_08", targetP)
					end
				end
			else
				shelfEmptyTimer[shelf] = 0
			end
		end
	end

	for spot, deadline in pairs(activeSpillDeadlines) do
		if now >= deadline then
			activeSpillDeadlines[spot] = nil
			if dynamicHazardSpots[spot] then
				dynamicHazardSpots[spot] = nil
				spot:Destroy()
			else
				local part = getTargetPartAndPos(spot)
				if part then
					part.Transparency = 1
				end
				local prompt = spot:FindFirstChildWhichIsA("ProximityPrompt", true)
				if prompt then
					prompt.Enabled = false
				end
			end
			if ruleEngineService then
				local targetP = if shiftStateService and shiftStateService.GetParticipants
					then shiftStateService:GetParticipants()[1]
					else Players:GetPlayers()[1]
				ruleEngineService:ReportViolation("RULE_02", targetP)
			end
		end
	end

	for spot, info in pairs(activeAnomalyProps) do
		if now >= info.Deadline then
			if info.VisualPart then
				info.VisualPart:Destroy()
			end
			activeAnomalyProps[spot] = nil
			if dynamicHazardSpots[spot] then
				dynamicHazardSpots[spot] = nil
				-- the client's smoke flares red (AnomalyAura.luau); the removal waits a moment so the attribute
				-- reaches clients first (set-then-Destroy in one frame loses it)
				spot:SetAttribute("AnomalyEnd", "Expired")
				local endPrompt = spot:FindFirstChildWhichIsA("ProximityPrompt", true)
				if endPrompt then
					endPrompt.Enabled = false
				end
				task.delay(0.2, function()
					spot:Destroy()
				end)
			else
				local prompt = spot:FindFirstChildWhichIsA("ProximityPrompt", true)
				if prompt then
					prompt.Enabled = false
				end
			end
			if ruleEngineService then
				local targetP = if shiftStateService and shiftStateService.GetParticipants
					then shiftStateService:GetParticipants()[1]
					else Players:GetPlayers()[1]
				ruleEngineService:ReportViolation("RULE_02", targetP)
			end
		end
	end

	-- Ambient regular StoreTrash spawning + overflow Rule 2 check
	if shiftStateService:GetMode() == "shift" then
		trashSpawnAccum += dt
		-- Same knob as the director's events: a quieter night (lower EventChance) means rarer trash
		local trashInterval = (if isNightmare then Constants.StoreTrashSpawnIntervalNightmareSec else Constants.StoreTrashSpawnIntervalSec)
			/ math.max(NightPacing.Get("EventChance"), 0.05)
		if trashSpawnAccum >= trashInterval then
			trashSpawnAccum = 0
			self:SpawnStoreTrash()
		end
		local activeTrashCount = 0
		for trashInst in pairs(activeStoreTrash) do
			if trashInst and trashInst.Parent then
				activeTrashCount += 1
			else
				activeStoreTrash[trashInst] = nil
			end
		end
		if activeTrashCount >= Constants.MaxStoreTrashBeforeStrike then
			trashOverloadSeconds += dt
			if trashOverloadSeconds >= 25 then
				trashOverloadSeconds = 10
				if ruleEngineService then
					local targetP = if shiftStateService and shiftStateService.GetParticipants
						then shiftStateService:GetParticipants()[1]
						else Players:GetPlayers()[1]
					ruleEngineService:ReportViolation("RULE_02", targetP)
				end
			end
		else
			trashOverloadSeconds = 0
		end
	end

	if activeDeliveryWindow.Active and now >= activeDeliveryWindow.ExpiresAt then
		local wasReal = activeDeliveryWindow.IsReal
		activeDeliveryWindow.Active = false
		-- a missed real delivery: the driver gives up, walks back and the truck drives off
		if not (wasReal and sendDeliveryAway()) then
			clearDeliveryProps()
		end
		if wasReal then
			if ruleEngineService then
				ruleEngineService:ReportViolation("RULE_05")
			end
		end
	end
end

function StoreDutyService:HandleInteractDuty(
	player: Player,
	dutyId: unknown,
	targetInstance: unknown,
	actionArg: unknown
): (boolean, string)
	if not strikeService or not strikeService:IsAlive(player) then
		return false, "PlayerNotAlive"
	end
	if type(dutyId) ~= "string" or StoreDutiesConfig[dutyId :: StoreDutyId] == nil then
		return false, "UnknownDuty"
	end
	if typeof(targetInstance) ~= "Instance" then
		return false, "InvalidTarget"
	end

	local now = os.clock()
	if activeChoreBusyUntil[player] and now < activeChoreBusyUntil[player] then
		return false, "ChoreBusy"
	end
	if lastInteractClock[player] and (now - lastInteractClock[player]) < 0.35 then
		return false, "RateLimited"
	end
	lastInteractClock[player] = now

	local targetInst = targetInstance :: Instance
	local _, targetPos = getTargetPartAndPos(targetInst)
	if not targetPos and targetInst:IsA("Model") then
		targetPos = targetInst:GetBoundingBox().Position
	end
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not root or not targetPos then
		return false, "InvalidPosition"
	end
	if distanceToInstanceSurface(root.Position, targetInst) > Constants.InteractionMaxDistance then
		return false, "TooFar"
	end

	if (dutyId == "Cashier" or dutyId == "MicrowaveDrinks") and self:WarnIfPowerOut(player) then
		return false, "PowerOutage"
	end

	if dutyId == "RestockStockroom" and actionArg == "RestockShelf" then
		local shelfZoneId = tostring(targetInst:GetAttribute(Constants.Attributes.ProductZoneId) or "")
		local shelfZoneDef = if shelfZoneId ~= "" then ProductsConfig.ByZoneId[shelfZoneId] else nil
		if not inventoryService or not inventoryService:HasEquipment(player, "StockCrate") then
			if shelfZoneDef then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "equip.need_crate_zone",
					zone = "@" .. shelfZoneDef.ZoneNameKey,
					Severity = "Warning",
				})
			else
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "equip.need_crate",
					Severity = "Warning",
				})
			end
			return false, "NeedStockCrate"
		end
		local heldZoneId = if inventoryService.GetStockCrateZoneId then inventoryService:GetStockCrateZoneId(player) else nil
		if shelfZoneDef and heldZoneId and heldZoneId ~= "" and heldZoneId ~= shelfZoneId then
			local heldZoneDef = ProductsConfig.ByZoneId[heldZoneId]
			Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
				CueId = "SfxErrorThud",
				Pitch = 0.95,
				Volume = 0.42,
			})
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "equip.wrong_crate_zone",
				have = if heldZoneDef then "@" .. heldZoneDef.ZoneNameKey else heldZoneId,
				need = "@" .. shelfZoneDef.ZoneNameKey,
				Severity = "Warning",
			})
			return false, "WrongCrateZone"
		end
		inventoryService:SelectEquipment(player, "StockCrate")
		activeChoreBusyUntil[player] = os.clock() + 1.4
		Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
			AnimId = "RestockShelf",
			Duration = 1.4,
			ItemId = "StockCrate",
		})
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxCrateSlide",
			Position = targetPos,
			Pitch = 0.96,
		})
		task.wait(1.25)
		if not strikeService or not strikeService:IsAlive(player) then
			return false, "Interrupted"
		end
		if not inventoryService:HasEquipment(player, "StockCrate") then
			return false, "NeedStockCrate"
		end
		inventoryService:RemoveEquipment(player, "StockCrate")
		shelfStock[targetInst] = 100
		shelfEmptyTimer[targetInst] = 0
		shiftStats.ShelvesRestocked += 1
		self:SyncShelfVisuals(targetInst)
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxShelfRestock",
			Position = targetPos,
			Pitch = 1.0,
		})
		updateShelfPromptTexts(targetInst)
	elseif dutyId == "CleaningMaintenance" then
		if actionArg == "CleanSpill" and activeSpillDeadlines[targetInst] ~= nil then
			if not inventoryService or not inventoryService:HasEquipment(player, "Mop") then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "equip.need_mop",
					Severity = "Warning",
				})
				return false, "NeedMop"
			end
			inventoryService:SelectEquipment(player, "Mop")
			activeChoreBusyUntil[player] = os.clock() + 1.8
			Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
				AnimId = "MopClean",
				Duration = 1.8,
				ItemId = "Mop",
			})
			Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
				CueId = "SfxSprayWater",
				Position = targetPos,
				MaxDuration = 0.9,
			})
			task.delay(0.35, function()
				Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
					CueId = "SfxMopScrub",
					Position = targetPos,
					Pitch = 0.85,
					MaxDuration = 0.7,
				})
			end)
			task.delay(1.0, function()
				Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
					CueId = "SfxMopScrub",
					Position = targetPos,
					Pitch = 0.95,
					MaxDuration = 0.7,
				})
			end)
			task.wait(1.55)
			if not strikeService or not strikeService:IsAlive(player) or activeSpillDeadlines[targetInst] == nil then
				return false, "Interrupted"
			end
			activeSpillDeadlines[targetInst] = nil
			shiftStats.SpillsCleaned += 1
			shiftStats.RandomEventsHandled += 1
			if dynamicHazardSpots[targetInst] then
				dynamicHazardSpots[targetInst] = nil
				targetInst:Destroy()
			else
				local part = getTargetPartAndPos(targetInst)
				if part then
					part.Transparency = 1
				end
				local prompt = targetInst:FindFirstChildWhichIsA("ProximityPrompt", true)
				if prompt then
					prompt.Enabled = false
				end
			end
		elseif actionArg == "SweepTrash" then
			if activeStoreTrash[targetInst] then
				if not inventoryService or not inventoryService:HasBroomAndTrashBag(player) then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "equip.need_broom_and_bag",
						Severity = "Warning",
					})
					return false, "NeedBroomAndTrashBag"
				end
				local canStore, _ = inventoryService:CanStoreTrashItem(player)
				if not canStore then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "equip.trash_bag_full",
						count = tostring(inventoryService:GetTrashBagCount(player)),
						max = tostring(Constants.MaxTrashBagItems),
						Severity = "Warning",
					})
					return false, "TrashBagFull"
				end
				inventoryService:SelectEquipment(player, "Broom")
				activeChoreBusyUntil[player] = os.clock() + 1.25
				Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
					AnimId = "BroomSweep",
					Duration = 1.25,
					ItemId = "Broom",
				})
				Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
					CueId = "SfxTrashRustle",
					Position = targetPos,
					Pitch = 1.15,
					MaxDuration = 1.1,
				})
				task.wait(1.05)
				if not strikeService or not strikeService:IsAlive(player) or not activeStoreTrash[targetInst] then
					return false, "Interrupted"
				end
				activeStoreTrash[targetInst] = nil
				targetInst:Destroy()
				shiftStats.SpillsCleaned += 1
				shiftStats.RandomEventsHandled += 1
				local _, nextBagCount = inventoryService:TryStoreTrashItem(player)
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "equip.trash_bag_progress",
					count = tostring(nextBagCount),
					max = tostring(Constants.MaxTrashBagItems),
					Severity = "Info",
				})
			end
		end
	elseif dutyId == "AnomalousDisposal" and actionArg == "BagAnomaly" then
		local info = activeAnomalyProps[targetInst]
		if info then
			if info.Invisible and ruleEngineService and not ruleEngineService:IsPlayerWearingGlasses(player) then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "alert.need_glasses",
					Severity = "Warning",
				})
				return false, "NeedAnomalyGlasses"
			end
			if not inventoryService then
				return false, "NeedTrashBag"
			end
			local canStore, storeReason = inventoryService:CanStoreTrashItem(player)
			if not canStore then
				if storeReason == "TrashBagFull" then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "equip.trash_bag_full",
						count = tostring(inventoryService:GetTrashBagCount(player)),
						max = tostring(Constants.MaxTrashBagItems),
						Severity = "Warning",
					})
					return false, "TrashBagFull"
				end
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "equip.need_trash_bag",
					Severity = "Warning",
				})
				return false, "NeedTrashBag"
			end
			local hasEmpty = inventoryService:HasEquipment(player, "TrashBag")
			local hasFilled = inventoryService:HasEquipment(player, "FilledTrashBag")
			local activeItem = inventoryService:GetActiveItem(player)
			local heldBagId = if activeItem == "TrashBag" or activeItem == "FilledTrashBag"
				then activeItem
				elseif hasEmpty then "TrashBag"
				elseif hasFilled then "FilledTrashBag"
				else "TrashBag"
			inventoryService:SelectEquipment(player, heldBagId)
			activeChoreBusyUntil[player] = os.clock() + 1.3
			Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
				AnimId = "BagAnomaly",
				Duration = 1.3,
				ItemId = heldBagId,
			})
			Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
				CueId = "SfxTrashRustle",
				Position = targetPos,
				MaxDuration = 1.25,
			})
			task.wait(1.15)
			if not strikeService or not strikeService:IsAlive(player) or activeAnomalyProps[targetInst] == nil then
				return false, "Interrupted"
			end
			if info.VisualPart then
				info.VisualPart:Destroy()
			end
			activeAnomalyProps[targetInst] = nil
			shiftStats.AnomaliesBagged += 1
			shiftStats.RandomEventsHandled += 1
			if dynamicHazardSpots[targetInst] then
				dynamicHazardSpots[targetInst] = nil
				-- the client's smoke gets sucked in (AnomalyAura.luau); the removal waits a moment so the attribute
				-- reaches clients first (set-then-Destroy in one frame loses it)
				targetInst:SetAttribute("AnomalyEnd", "Bagged")
				local endPrompt = targetInst:FindFirstChildWhichIsA("ProximityPrompt", true)
				if endPrompt then
					endPrompt.Enabled = false
				end
				local bagged = targetInst
				task.delay(0.2, function()
					bagged:Destroy()
				end)
			else
				local prompt = targetInst:FindFirstChildWhichIsA("ProximityPrompt", true)
				if prompt then
					prompt.Enabled = false
				end
			end

			local _, nextBagCount = inventoryService:TryStoreTrashItem(player)
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "equip.trash_bag_progress",
				count = tostring(nextBagCount),
				max = tostring(Constants.MaxTrashBagItems),
				Severity = "Info",
			})
		end
	elseif dutyId == "AnomalousDisposal" and actionArg == "DumpTrash" then
		if not inventoryService or not inventoryService:HasEquipment(player, "FilledTrashBag") then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "equip.need_trash_bag",
				Severity = "Warning",
			})
			return false, "NeedFilledTrashBag"
		end
		local hour = if shiftStateService then shiftStateService:GetCurrentHour() else 0
		local mode = if shiftStateService then shiftStateService:GetMode() else "shift"
		if hour ~= Constants.DeliveryAndTrashHour and mode ~= "tutorial" then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "alert.trash_need_0300",
				Severity = "Warning",
			})
			if ruleEngineService then
				ruleEngineService:ReportViolation("RULE_04", player)
			end
			return false, "WrongDumpHour"
		end
		inventoryService:SelectEquipment(player, "FilledTrashBag")
		Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
			AnimId = "InteractPush",
			Duration = 0.6,
			ItemId = "FilledTrashBag",
		})
		inventoryService:RemoveAllFilledTrashBags(player)
		dumpDone0300 = true
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxDumpsterSlam",
			Position = targetPos,
		})
		if ruleEngineService then
			ruleEngineService:StartDumpsterNoLookBack(player)
		end
	elseif dutyId == "BackdoorDelivery" and actionArg == "BackdoorCheck" then
		if activeDeliveryWindow.Active then
			local wasReal = activeDeliveryWindow.IsReal
			if not wasReal then
				activeDeliveryWindow.Active = false
				clearDeliveryProps()
				GhostScares.Scare(player, "ghost_backdoor_knocker", "Lunge")
				if ruleEngineService then
					ruleEngineService:ReportViolation("RULE_05", player)
				end
				return false, "MimicKnockBreach"
			end
			local hasHingedBackdoor = doorService ~= nil
				and doorService.FindHingedDoor ~= nil
				and doorService:FindHingedDoor("Door_Backdoor") ~= nil
			if hasHingedBackdoor then
				local openNow = isBackdoorCurrentlyOpen()
				activeDeliveryWindow.DoorOpened = openNow
				setDeliveryDriverPromptEnabled(openNow and activeDeliveryWindow.DriverReady)
				if not openNow then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "alert.backdoor_must_open",
						Severity = "Warning",
					})
					return false, "BackdoorClosed"
				end
			else
				activeDeliveryWindow.DoorOpened = true
				if activeDeliveryWindow.DriverReady then
					setDeliveryDriverPromptEnabled(true)
				end
			end
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "alert.delivery_driver_waiting",
				Severity = "Info",
			})
		else
			local hour = if shiftStateService then shiftStateService:GetCurrentHour() else 0
			if hour ~= Constants.DeliveryAndTrashHour then
				if ruleEngineService then
					ruleEngineService:ReportViolation("RULE_05", player)
				end
				return false, "Outside0300Delivery"
			end
		end
	elseif dutyId == "Cashier" and actionArg == "Serve" then
		local pos = root.Position
		local b = Constants.CounterBounds
		if pos.X < b.MinX or pos.X > b.MaxX or pos.Z < b.MinZ or pos.Z > b.MaxZ then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "alert.must_be_at_counter",
				Severity = "Warning",
			})
			return false, "MustBeAtCounter"
		end
		if uniformService and not uniformService:IsWearingUniform(player) then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "alert.uniform_reminder",
				Severity = "Warning",
			})
		end
		local laneIdx = tonumber(targetInst:GetAttribute(Constants.Attributes.CashierLane))
		if npcDirectorService then
			local opened = npcDirectorService:TryOpenCounterDialogue(player, laneIdx)
			if not opened then
				if laneIdx then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "cashier.lane_empty",
						lane = tostring(laneIdx),
						Severity = "Info",
					})
				else
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "alert.no_customer_at_counter",
						Severity = "Info",
					})
				end
			end
		end
	elseif dutyId == "MicrowaveDrinks" and actionArg == "PrepOrder" then
		local unit = microwaveUnits[targetInst]
		if not unit then
			return false, "UnknownMicrowaveUnit"
		end
		if unit.Busy then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "microwave.busy",
				unit = tostring(unit.UnitIndex),
				Severity = "Warning",
			})
			return false, "MicrowaveBusy"
		end
		if not inventoryService then
			return false, "NoInventory"
		end

		-- (A) Heated meal waiting inside -> press E to collect it into inventory as "HotMeal"
		local readyOrder = unit.ReadyOrder
		if readyOrder then
			local okAdd, addReason = inventoryService:TryAddEquipment(player, "HotMeal")
			if not okAdd then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = if addReason == "AlreadyHolding" then "meal.already_holding_hot" else "meal.slots_full",
					Severity = "Warning",
				})
				return false, addReason
			end
			unit.ReadyOrder = nil
			readyOrder.Stage = "Hot"
			readyOrder.Holder = player
			if readyOrder.TemplateName and readyOrder.TemplateName ~= "" then
				inventoryService:SetMealTemplate(player, readyOrder.TemplateName)
			end
			refreshMicrowavePrompts()
			Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
				AnimId = "InteractPush",
				Duration = 0.5,
				ItemId = "HotMeal",
			})
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "meal.picked_hot",
				items = readyOrder.ItemsText,
				Severity = "Info",
			})
			return true, "MealCollected"
		end

		-- (B) Clerk must be carrying the customer's unheated meal ("ColdMeal") to start heating
		local order = findHeldMealOrder(player, "Cold")
		if not order or not inventoryService:HasEquipment(player, "ColdMeal") then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = if countColdMealsHeld() > 0 then "meal.need_cold_meal_in_hand" else "microwave.locked_no_order",
				Severity = "Warning",
			})
			return false, "NoColdMeal"
		end

		inventoryService:SelectEquipment(player, "ColdMeal")
		inventoryService:RemoveEquipment(player, "ColdMeal")
		order.Stage = "Heating"
		order.Holder = nil
		unit.Busy = true
		unit.CurrentOrder = order
		microwaveSeqTokens[targetInst] = (microwaveSeqTokens[targetInst] or 0) + 1
		local myToken = microwaveSeqTokens[targetInst]
		refreshMicrowavePrompts()

		local dur = if shiftStateService and shiftStateService:GetDifficulty() == "Nightmare" then 7 else Constants.BackTurnPrepSeconds
		unit.CookEndsAt = StorePower.Now() + dur
		unit.Operator = player
		Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
			AnimId = "InteractPush",
			Duration = 0.7,
		})
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxMicrowaveBeep",
			Position = targetPos,
		})
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			MicrowaveHum = true,
			Duration = dur,
			Position = targetPos,
		})
		if ruleEngineService then
			ruleEngineService:StartBackTurnPrep(player, dur)
		end

		setMicrowaveGlass(targetInst, true)

		StorePower.Delay(dur, function()
			if microwaveSeqTokens[targetInst] ~= myToken then
				return
			end
			setMicrowaveGlass(targetInst, false)
			unit.Busy = false
			unit.CookEndsAt = nil
			unit.Operator = nil
			local finishedOrder = unit.CurrentOrder
			unit.CurrentOrder = nil
			-- Order stays inside this microwave until a clerk presses E to collect it
			if finishedOrder and finishedOrder.Stage == "Heating" then
				finishedOrder.Stage = "Ready"
				unit.ReadyOrder = finishedOrder
				shiftStats.OrdersMicrowaved += 1
				if player.Parent then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "meal.heat_done",
						unit = tostring(unit.UnitIndex),
						items = finishedOrder.ItemsText,
						Severity = "Info",
					})
				end
			end
			refreshMicrowavePrompts()

			Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
				CueId = "SfxMicrowaveBeep",
				Position = targetPos,
				Pitch = 1.22,
			})
		end)
	elseif dutyId == "SecurityUtilities" and actionArg == "ResetBreaker" then
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxSwitchClick",
			Position = targetPos,
		})
		if StorePower.IsOut() then
			self:RecordEventHandled()
			if eventDirectorService then
				eventDirectorService:EndEvent("PowerOutage")
			end
		end
	elseif dutyId == "SecurityUtilities" and actionArg == "ToggleSwitch" then
		local map = workspace:FindFirstChild("MoonMartGreybox")
		local zoneAttr, zoneKey = getSwitchZoneKey(targetInst)
		if not map or not zoneAttr or not targetInst:IsDescendantOf(map) or not targetInst:HasTag(Constants.Tags.LightSwitch) then
			return false, "InvalidTarget"
		end
		setZoneLightsOn(zoneAttr, zoneKey, map:GetAttribute("LightsOn_" .. zoneKey) == false)
		Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
			CueId = "SfxSwitchClick",
			Position = targetPos,
		})
	end

	completedDutiesCount += 1
	if profileStoreService then
		local profile = profileStoreService:GetProfile(player)
		if profile then
			profile.Stats.DutiesCompleted += 1
		end
	end

	return true, "DutyProcessed"
end

-- Customer accepted heating: hand the clerk the unheated meal as a physical inventory item.
function StoreDutyService:GiveColdMealForOrder(
	player: Player,
	runtimeId: string,
	itemsText: string,
	totalPrice: number,
	templateName: string?
): (boolean, string)
	if not inventoryService then
		return false, "NoInventory"
	end
	if findMealOrder(runtimeId) then
		return false, "AlreadyOrdered"
	end
	local ok, reason = inventoryService:TryAddEquipment(player, "ColdMeal")
	if not ok then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = if reason == "AlreadyHolding" then "meal.finish_current_first" else "meal.slots_full",
			Severity = "Warning",
		})
		return false, reason
	end
	local resolvedTpl = if templateName and templateName ~= "" then templateName else "prod_bento_meal"
	inventoryService:SetMealTemplate(player, resolvedTpl)
	table.insert(mealOrders, {
		RuntimeId = runtimeId,
		ItemsText = itemsText,
		TotalPrice = totalPrice,
		TemplateName = resolvedTpl,
		Stage = "Cold",
		Holder = player,
	})
	refreshMicrowavePrompts()
	return true, "ColdMealGiven"
end

function StoreDutyService:GetMealOrderStage(runtimeId: string): string?
	local order = findMealOrder(runtimeId)
	return if order then order.Stage else nil
end

-- Clerk hands the heated meal to the waiting customer from the counter dialogue.
function StoreDutyService:TryDeliverHotMeal(player: Player, runtimeId: string): (boolean, string)
	local order, idx = findMealOrder(runtimeId)
	local holdsHot = inventoryService ~= nil and inventoryService:HasEquipment(player, "HotMeal")
	if not order or not idx or order.Stage ~= "Hot" or order.Holder ~= player or not holdsHot then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = if holdsHot then "meal.wrong_customer" else "meal.not_ready",
			Severity = "Warning",
		})
		return false, "NoHotMealForCustomer"
	end
	inventoryService:RemoveEquipment(player, "HotMeal")
	table.remove(mealOrders, idx)
	refreshMicrowavePrompts()
	return true, "MealDelivered"
end

function StoreDutyService:ClearCustomerMicrowaveOrder(runtimeId: string)
	local changed = false
	for idx = #mealOrders, 1, -1 do
		local order = mealOrders[idx]
		if order.RuntimeId == runtimeId then
			local holder = order.Holder
			if holder and inventoryService then
				if order.Stage == "Cold" then
					inventoryService:RemoveEquipment(holder, "ColdMeal")
				elseif order.Stage == "Hot" then
					inventoryService:RemoveEquipment(holder, "HotMeal")
				end
			end
			table.remove(mealOrders, idx)
			changed = true
		end
	end
	for _, unit in pairs(microwaveUnits) do
		if unit.CurrentOrder and unit.CurrentOrder.RuntimeId == runtimeId then
			unit.CurrentOrder = nil
			unit.Busy = false
			unit.CookEndsAt = nil
			unit.Operator = nil
			microwaveSeqTokens[unit.Model] = (microwaveSeqTokens[unit.Model] or 0) + 1
			setMicrowaveGlass(unit.Model, false)
			changed = true
		end
		if unit.ReadyOrder and unit.ReadyOrder.RuntimeId == runtimeId then
			unit.ReadyOrder = nil
			changed = true
		end
	end
	if changed then
		refreshMicrowavePrompts()
	end
end

function StoreDutyService:OnMealDropped(player: Player, equipId: string): string?
	local expectedStage = if equipId == "ColdMeal" then "Cold" else "Hot"
	for _, order in ipairs(mealOrders) do
		if order.Holder == player and order.Stage == expectedStage then
			order.Holder = nil
			refreshMicrowavePrompts()
			return order.RuntimeId
		end
	end
	return nil
end

function StoreDutyService:OnMealReclaimed(player: Player, runtimeId: string)
	local order = findMealOrder(runtimeId)
	if order and (order.Stage == "Cold" or order.Stage == "Hot") then
		order.Holder = player
		refreshMicrowavePrompts()
	end
end

function StoreDutyService:OnDroppedMealDisposed(runtimeId: string)
	if runtimeId == "" then
		return
	end
	local _, idx = findMealOrder(runtimeId)
	if idx then
		table.remove(mealOrders, idx)
		refreshMicrowavePrompts()
	end
end

function StoreDutyService:RecordCustomerServed(revenueBaht: number)
	shiftStats.CustomersServed += 1
	shiftStats.RevenueBaht += math.max(0, math.floor(revenueBaht))
end

function StoreDutyService:RecordCashMistake(penaltyPoints: number)
	shiftStats.CashGradePenalty += math.max(1, math.floor(penaltyPoints))
end

local function normalizePosItems(rawItems: { any }?): ({ PosItemEntry }, number)
	local out: { PosItemEntry } = {}
	local total = 0
	if type(rawItems) == "table" then
		for _, entry in ipairs(rawItems) do
			if type(entry) == "table" and type(entry.ProductNameKey) == "string" then
				local price = math.max(0, math.floor(tonumber(entry.PriceBaht) or 0))
				table.insert(out, {
					ProductNameKey = entry.ProductNameKey,
					PriceBaht = price,
				})
				total += price
			end
		end
	end
	return out, total
end

local function clonePosLaneState(state: PosLaneState): PosLaneState
	local itemsCopy: { PosItemEntry } = {}
	for _, item in ipairs(state.Items) do
		table.insert(itemsCopy, {
			ProductNameKey = item.ProductNameKey,
			PriceBaht = item.PriceBaht,
		})
	end
	return {
		Mode = state.Mode,
		Items = itemsCopy,
		TotalPrice = state.TotalPrice,
		DrawerPulseSeq = state.DrawerPulseSeq,
		ScanExpectedCount = state.ScanExpectedCount,
		DrawerOpen = state.DrawerOpen == true,
		ReceivedBaht = state.ReceivedBaht,
		ChangeDueBaht = state.ChangeDueBaht,
		HideChangeDue = state.HideChangeDue == true,
		ChangeGivenBaht = state.ChangeGivenBaht,
	}
end

function StoreDutyService:BroadcastPosSync(targetPlayer: Player?)
	local lanesPayload: { [number]: PosLaneState } = {}
	for lane = 1, 2 do
		local st = posLaneStates[lane]
		if st then
			lanesPayload[lane] = clonePosLaneState(st)
		end
	end
	local payload = {
		RevenueBaht = shiftStats.RevenueBaht,
		CustomersServed = shiftStats.CustomersServed,
		PowerOut = StorePower.IsOut(),
		Lanes = lanesPayload,
	}
	local evt = Remotes.GetEvent("Shift", "CashierPosSync")
	if targetPlayer then
		evt:FireClient(targetPlayer, payload)
	else
		evt:FireAllClients(payload)
	end
end

function StoreDutyService:SetPosLaneOrder(laneIdx: number?, rawItems: { any }?, isHold: boolean?)
	if laneIdx ~= 1 and laneIdx ~= 2 then
		return
	end
	local lane: number = laneIdx
	local items, total = normalizePosItems(rawItems)
	if #items == 0 then
		return
	end
	posLaneStateTokens[lane] = (posLaneStateTokens[lane] or 0) + 1
	local state = posLaneStates[lane]
	state.Mode = if isHold then "Hold" else "Active"
	state.Items = items
	state.TotalPrice = total
	state.ScanExpectedCount = #items
	state.DrawerOpen = false
	state.ReceivedBaht = nil
	state.ChangeDueBaht = nil
	state.HideChangeDue = false
	state.ChangeGivenBaht = nil
	self:BroadcastPosSync()
end

function StoreDutyService:SetPosLaneScanProgress(laneIdx: number?, rawScannedItems: { any }?, totalExpectedCount: number?)
	if laneIdx ~= 1 and laneIdx ~= 2 then
		return
	end
	local lane: number = laneIdx
	local items, total = normalizePosItems(rawScannedItems)
	posLaneStateTokens[lane] = (posLaneStateTokens[lane] or 0) + 1
	local state = posLaneStates[lane]
	state.Mode = "Active"
	state.Items = items
	state.TotalPrice = total
	state.ScanExpectedCount = if type(totalExpectedCount) == "number" then math.max(1, math.floor(totalExpectedCount)) else #items
	state.DrawerOpen = false
	state.ReceivedBaht = nil
	state.ChangeDueBaht = nil
	state.HideChangeDue = false
	state.ChangeGivenBaht = nil
	self:BroadcastPosSync()
end

local function emitCashDrawerAudio(lane: number, wasOpen: boolean, nowOpen: boolean)
	if wasOpen == nowOpen then
		return
	end
	local laneDef = StoreNavigationGraph.CashierLanes[lane] or StoreNavigationGraph.CashierLanes[1]
	Remotes.GetEvent("Shift", "AudioCue"):FireAllClients({
		CueId = if nowOpen then "SfxCashDrawerOpen" else "SfxCashDrawerClose",
		Position = laneDef.ScannerPos,
	})
end

function StoreDutyService:SetPosLaneChangeState(
	laneIdx: number?,
	rawItems: { any }?,
	explicitTotal: number?,
	receivedBaht: number,
	changeGivenBaht: number,
	hideChangeDue: boolean?,
	drawerOpen: boolean?
)
	if laneIdx ~= 1 and laneIdx ~= 2 then
		return
	end
	local lane: number = laneIdx
	local items, computedTotal = normalizePosItems(rawItems)
	local finalTotal = if type(explicitTotal) == "number" then math.max(0, math.floor(explicitTotal)) else computedTotal
	local received = math.max(0, math.floor(receivedBaht))
	posLaneStateTokens[lane] = (posLaneStateTokens[lane] or 0) + 1
	local state = posLaneStates[lane]
	local wasOpen = state.DrawerOpen == true
	local nowOpen = if drawerOpen == nil then true else drawerOpen == true
	state.Mode = "Change"
	state.Items = items
	state.TotalPrice = finalTotal
	state.ScanExpectedCount = #items
	state.DrawerOpen = nowOpen
	state.ReceivedBaht = received
	state.ChangeDueBaht = if hideChangeDue then nil else math.max(0, received - finalTotal)
	state.HideChangeDue = hideChangeDue == true
	state.ChangeGivenBaht = math.max(0, math.floor(changeGivenBaht))
	emitCashDrawerAudio(lane, wasOpen, nowOpen)
	self:BroadcastPosSync()
end

function StoreDutyService:ClearPosLaneOrder(laneIdx: number?)
	if laneIdx ~= 1 and laneIdx ~= 2 then
		return
	end
	local lane: number = laneIdx
	posLaneStateTokens[lane] = (posLaneStateTokens[lane] or 0) + 1
	local state = posLaneStates[lane]
	local wasOpen = state.DrawerOpen == true
	state.Mode = "Idle"
	state.Items = {}
	state.TotalPrice = 0
	state.ScanExpectedCount = nil
	state.DrawerOpen = false
	state.ReceivedBaht = nil
	state.ChangeDueBaht = nil
	state.HideChangeDue = false
	state.ChangeGivenBaht = nil
	emitCashDrawerAudio(lane, wasOpen, false)
	self:BroadcastPosSync()
end

function StoreDutyService:TriggerPosCheckoutSuccess(laneIdx: number?, rawItems: { any }?, explicitTotal: number?)
	if laneIdx ~= 1 and laneIdx ~= 2 then
		self:BroadcastPosSync()
		return
	end
	local lane: number = laneIdx
	local items, computedTotal = normalizePosItems(rawItems)
	local finalTotal = if type(explicitTotal) == "number" then math.max(0, math.floor(explicitTotal)) else computedTotal

	posLaneStateTokens[lane] = (posLaneStateTokens[lane] or 0) + 1
	local myToken = posLaneStateTokens[lane]

	local state = posLaneStates[lane]
	local wasOpen = state.DrawerOpen == true
	state.Mode = "Paid"
	state.Items = items
	state.TotalPrice = finalTotal
	state.ScanExpectedCount = nil
	state.DrawerOpen = false
	state.ReceivedBaht = nil
	state.ChangeDueBaht = nil
	state.HideChangeDue = false
	state.ChangeGivenBaht = nil
	state.DrawerPulseSeq += 1
	emitCashDrawerAudio(lane, wasOpen, false)
	self:BroadcastPosSync()

	-- Briefly keep the Paid receipt on screen, then return to Idle store revenue unless a newer customer updates this lane.
	task.delay(2.2, function()
		if posLaneStateTokens[lane] == myToken and posLaneStates[lane] then
			posLaneStates[lane].Mode = "Idle"
			posLaneStates[lane].Items = {}
			posLaneStates[lane].TotalPrice = 0
			self:BroadcastPosSync()
		end
	end)
end

function StoreDutyService:RecordEventHandled()
	shiftStats.RandomEventsHandled += 1
end

function StoreDutyService:GetShiftStats(): { [string]: number }
	return table.clone(shiftStats)
end

function StoreDutyService:GetSharedRelicCount(): number
	return sharedRelicCount
end

function StoreDutyService:AddSharedRelic(amount: number?)
	sharedRelicCount = math.max(0, sharedRelicCount + (amount or 1))
end

function StoreDutyService:ConsumeSharedRelic(): boolean
	if sharedRelicCount <= 0 then
		return false
	end
	sharedRelicCount -= 1
	return true
end

function StoreDutyService:MarkRelicPurified()
	relicPurifiedThisShift = true
end

function StoreDutyService:IsRelicPurifiedThisShift(): boolean
	return relicPurifiedThisShift
end

function StoreDutyService:GetStatusSnapshot(): { [string]: any }
	local spillCount = 0
	for _ in pairs(activeSpillDeadlines) do
		spillCount += 1
	end
	local trashCount = 0
	for inst in pairs(activeStoreTrash) do
		if inst and inst.Parent then
			trashCount += 1
		else
			activeStoreTrash[inst] = nil
		end
	end
	local anomCount = 0
	for _ in pairs(activeAnomalyProps) do
		anomCount += 1
	end
	local minShelf = 100
	for _, s in ipairs(shelfInsts) do
		minShelf = math.min(minShelf, shelfStock[s] or 100)
	end
	local cleanPct = math.max(0, 100 - spillCount * 20 - anomCount * 18 - trashCount * 10)
	-- docs/19: the red light is always the hunt, so the RedRitual* HUD fields carry its relic task (0 = no hunt)
	local hunt = redLightHuntStatus
	local ritualRem = if hunt then math.ceil(math.max(0, hunt.Deadline - os.clock())) else 0
	local ritualPlaced = if hunt then hunt.Placed else 0
	local ritualTotal = if hunt then hunt.Total else 0

	return {
		CleanlinessPct = cleanPct,
		MinShelfPct = minShelf,
		ActiveSpills = spillCount,
		ActiveStoreTrash = trashCount,
		ActiveAnomalies = anomCount,
		SharedRelicCount = sharedRelicCount,
		RelicPurified = relicPurifiedThisShift,
		RedRitualRemaining = ritualRem,
		RedRitualPlaced = ritualPlaced,
		RedRitualTotal = ritualTotal,
		RedHunt = hunt ~= nil,
		DumpDone0300 = dumpDone0300,
		DeliveryDone0300 = deliveryDone0300,
	}
end

function StoreDutyService:GetCompletedDutiesCount(): number
	return completedDutiesCount
end

return StoreDutyService
