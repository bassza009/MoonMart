--!strict
--[[
	Moon Mart — 2-Slot Capability-Gated Equipment & World Drop Service
	Players may hold up to Constants.MaxEquipmentSlots (2) distinct tools/cargo items.
	Each held equipment item unlocks its physical action in the store and replicates
	both to the client first-person viewmodel and third-person right-hand prop.
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local EquipmentConfig = require(Shared.Config.EquipmentConfig)
local ProductsConfig = require(Shared.Config.ProductsConfig)
local BasketContents = require(Shared.BasketContents)
local StockCrateSticker = require(Shared.StockCrateSticker)
local PromptMeta = require(Shared.Network.PromptMeta)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)

type PlayerProfile = Types.PlayerProfile
type ServiceRegistry = Types.ServiceRegistry

export type BasketProductEntry = {
	ProductId: string,
	ProductNameKey: string,
	TemplateName: string,
	PriceBaht: number,
	SourceFixture: string?, -- docs/13 D: the shelf it was taken from; it can only be put back there
}

export type PlayerInventoryState = {
	Slots: { string },
	SlotOrigins: { string },
	ActiveSlot: number,
	HasProFlashlight: boolean,
	BoughtFlashlightPro: boolean,
	BoughtEnergyDrink: boolean,
	FlashlightOn: boolean,
	GlassesOn: boolean,
	GlassesCooldownUntil: number,
	EnergyDrinkCharges: number,
	EnergyBoostUntil: number,
	ClaimedStands: { [string]: boolean },
	TrashBagCount: number,
	SlotBagCounts: { number },
	BasketItems: { BasketProductEntry },
	MealTemplateName: string?,
	StockCrateZoneId: string?,
}

type SharedPoolEntry = {
	Holder: Player?,
	DropModel: Model?,
}

local InventoryService = {
	Name = "InventoryService",
}

local strikeService: any = nil
local ruleEngineService: any = nil
local profileStoreService: any = nil
local storeDutyService: any = nil
local shiftStateService: any = nil
local inventories: { [Player]: PlayerInventoryState } = {}
local sharedPool: { [string]: SharedPoolEntry } = {}
local lastThirdPersonItem: { [Player]: string } = {}
local lastThirdPersonGlasses: { [Player]: boolean } = {}
local charConnections: { [Player]: RBXScriptConnection } = {}
local passConnections: { [Player]: { RBXScriptConnection } } = {}

local MAX_PASS_EQUIPMENT_SLOTS = 3

local function isSharedStoreTool(equipId: string?): boolean
	return equipId ~= nil and Constants.SharedStoreToolIds[equipId] == true
end

local function getSharedPoolEntry(equipId: string): SharedPoolEntry?
	local entry = sharedPool[equipId]
	if not entry then
		return nil
	end
	if entry.Holder ~= nil then
		if entry.Holder.Parent == nil then
			sharedPool[equipId] = nil
			return nil
		end
		return entry
	end
	if entry.DropModel ~= nil and entry.DropModel.Parent ~= nil then
		return entry
	end
	sharedPool[equipId] = nil
	return nil
end

local function buildGlobalStandClaimedIds(): { [string]: boolean }
	local out: { [string]: boolean } = {}
	for equipId, _ in pairs(Constants.SharedStoreToolIds) do
		local entry = getSharedPoolEntry(equipId)
		out[equipId] = entry ~= nil and (entry.Holder ~= nil or (entry.DropModel ~= nil and entry.DropModel.Parent ~= nil))
	end
	return out
end

local function hasPersonalShopFlashlightDrop(userId: number): boolean
	local dropped = Workspace:FindFirstChild("DroppedEquipment")
	if not dropped then
		return false
	end
	for _, ch in ipairs(dropped:GetChildren()) do
		if
			ch:GetAttribute(Constants.Attributes.EquipmentId) == "Flashlight"
			and tonumber(ch:GetAttribute(Constants.Attributes.OwnerUserId)) == userId
			and (
				ch:GetAttribute(Constants.Attributes.DroppedShopPersonal) == true
				or ch:GetAttribute(Constants.Attributes.DropOrigin) == "Shop"
			)
		then
			return true
		end
	end
	return false
end

local function destroyPersonalShopDrops(userId: number)
	local dropped = Workspace:FindFirstChild("DroppedEquipment")
	if not dropped then
		return
	end
	for _, ch in ipairs(dropped:GetChildren()) do
		if
			tonumber(ch:GetAttribute(Constants.Attributes.OwnerUserId)) == userId
			and (
				ch:GetAttribute(Constants.Attributes.DroppedShopPersonal) == true
				or ch:GetAttribute(Constants.Attributes.DropOrigin) == "Shop"
			)
		then
			ch:Destroy()
		end
	end
end

function InventoryService:GetMaxSlots(player: Player): number
	if player:GetAttribute("HasExtraSlot") == true or player:GetAttribute("HasPocketSlotPass") == true then
		return MAX_PASS_EQUIPMENT_SLOTS
	end
	return Constants.MaxEquipmentSlots
end

local function isTrashBagId(equipId: string?): boolean
	return equipId == "TrashBag" or equipId == "FilledTrashBag"
end

local function isInBoundsXZ(pos: Vector3, b: { MinX: number, MaxX: number, MinZ: number, MaxZ: number }): boolean
	return pos.X >= b.MinX and pos.X <= b.MaxX and pos.Z >= b.MinZ and pos.Z <= b.MaxZ
end

local function isSafeCleaningDrop(equipId: string, pos: Vector3): (boolean, string?)
	if isInBoundsXZ(pos, Constants.CleaningCornerBounds) then
		return true, "CleaningRoom"
	end
	if isTrashBagId(equipId) and isInBoundsXZ(pos, Constants.RestroomTrashCornerBounds) then
		return true, "RestroomTrashCorner"
	end
	return false, nil
end

local function syncTrashBagCountField(state: PlayerInventoryState)
	local activeId = state.Slots[state.ActiveSlot]
	if isTrashBagId(activeId) then
		state.TrashBagCount = state.SlotBagCounts[state.ActiveSlot] or 0
		return
	end
	for i, eqId in ipairs(state.Slots) do
		if eqId == "FilledTrashBag" then
			state.TrashBagCount = state.SlotBagCounts[i] or 0
			return
		end
	end
	for i, eqId in ipairs(state.Slots) do
		if eqId == "TrashBag" then
			state.TrashBagCount = state.SlotBagCounts[i] or 0
			return
		end
	end
	state.TrashBagCount = 0
end

-- docs/13 C: team-wide caps on crates and trash bags (glasses/flashlight stay per player). What counts as "out":
-- held by a living player, or lying in DroppedEquipment. A crate is freed when it restocks a shelf, a bag when it's
-- dumped; floor crates/empty bags expire after Constants.TeamItemCap.FloorExpireSeconds (filled bags don't).
local TEAM_CAP_KIND: { [string]: string } = {
	StockCrate = "StockCrate",
	TrashBag = "TrashBag",
	FilledTrashBag = "TrashBag",
}
local TEAM_CAP_SOURCE_TAG = "MoonMartTeamCapSource"
local CAP_DROP_EXPIRES_ATTR = "CapDropExpiresAt"

local function disableTemplateLights(inst: Instance)
	for _, desc in ipairs(inst:GetDescendants()) do
		if desc:IsA("Light") or desc:IsA("Beam") then
			desc.Enabled = false
		end
	end
end

local function getDroppedFolder(): Folder
	local existing = Workspace:FindFirstChild("DroppedEquipment")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "DroppedEquipment"
	folder.Parent = Workspace
	return folder
end

local function cloneEquipmentTemplate(templateName: string): Model?
	local eqModels = ReplicatedStorage:FindFirstChild("EquipmentModels")
	local tpl: Instance? = if eqModels then eqModels:FindFirstChild(templateName) else nil
	if not tpl then
		local assets = ServerStorage:FindFirstChild("AssetTemplates")
		local items = if assets then assets:FindFirstChild("Items") else nil
		tpl = if items then items:FindFirstChild(templateName) else nil
		if not tpl and assets then
			local products = assets:FindFirstChild("Products")
			tpl = if products then products:FindFirstChild(templateName) else nil
		end
	end
	if not tpl then
		return nil
	end

	local model: Model
	if tpl:IsA("Model") then
		model = tpl:Clone()
	elseif tpl:IsA("BasePart") then
		local wrap = Instance.new("Model")
		wrap.Name = tpl.Name
		local partClone = tpl:Clone()
		partClone.Parent = wrap
		wrap.PrimaryPart = partClone
		model = wrap
	else
		return nil
	end
	disableTemplateLights(model)
	return model
end

local function computeCarryWeight(slots: { string }): number
	local w = 0
	for _, id in ipairs(slots) do
		local def = EquipmentConfig.Get(id)
		if def and def.Category == "Cargo" then
			w += 1
		end
	end
	return w
end

local function prepareThirdPersonModel(propModel: Model, scaleMult: number): (BasePart?, { BasePart })
	disableTemplateLights(propModel)
	local currentScale = propModel:GetScale()
	propModel:ScaleTo(math.max(0.05, currentScale * scaleMult))

	local rootPart: BasePart? = propModel.PrimaryPart
	local parts: { BasePart } = {}
	for _, desc in ipairs(propModel:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = false
			desc.CanCollide = false
			desc.CanQuery = false
			desc.CanTouch = false
			desc.Massless = true
			desc.CastShadow = false
			table.insert(parts, desc)
			if not rootPart then
				rootPart = desc
			end
		end
	end
	if not rootPart then
		return nil, parts
	end
	propModel.PrimaryPart = rootPart
	for _, p in ipairs(parts) do
		if p ~= rootPart then
			local w = Instance.new("WeldConstraint")
			w.Part0 = rootPart
			w.Part1 = p
			w.Parent = p
		end
	end
	return rootPart, parts
end

local function pivotModelByGrip(propModel: Model, targetGripCF: CFrame, fallbackCF: CFrame)
	local gripAtt = propModel:FindFirstChild("ViewmodelGrip", true)
	if gripAtt and gripAtt:IsA("Attachment") then
		local gripRel = propModel:GetPivot():ToObjectSpace(gripAtt.WorldCFrame)
		propModel:PivotTo(targetGripCF * gripRel:Inverse())
	else
		propModel:PivotTo(fallbackCF)
	end
end

local function updateThirdPersonWornGlasses(player: Player, char: Model, shouldWear: boolean)
	local existing = char:FindFirstChild("ThirdPersonWornGlasses")
	if not shouldWear then
		if existing then
			existing:Destroy()
		end
		lastThirdPersonGlasses[player] = false
		return
	end
	if existing and lastThirdPersonGlasses[player] == true then
		return
	end
	if existing then
		existing:Destroy()
	end

	local head = char:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		lastThirdPersonGlasses[player] = false
		return
	end
	local def = EquipmentConfig.Get("AnomalyGlasses")
	if not def then
		return
	end
	local glassesModel = cloneEquipmentTemplate(def.TemplateName)
	if not glassesModel then
		return
	end
	glassesModel.Name = "ThirdPersonWornGlasses"
	local rootPart = prepareThirdPersonModel(glassesModel, 0.88)
	if not rootPart then
		glassesModel:Destroy()
		return
	end

	-- Seat cleanly across the bridge of the face, facing forward (-Z of Head)
	local targetFaceCF = head.CFrame * CFrame.new(0, 0.10, -0.56)
	pivotModelByGrip(glassesModel, targetFaceCF, targetFaceCF)

	local faceWeld = Instance.new("WeldConstraint")
	faceWeld.Name = "GlassesFaceWeld"
	faceWeld.Part0 = head
	faceWeld.Part1 = rootPart
	faceWeld.Parent = rootPart
	glassesModel.Parent = char
	lastThirdPersonGlasses[player] = true
end

local function resolveThirdPersonAttachment(
	char: Model,
	activeId: string,
	def: EquipmentConfig.EquipmentDef
): (BasePart?, CFrame, CFrame)
	local rightHand = char:FindFirstChild("RightHand")
	local isR15 = rightHand ~= nil and rightHand:IsA("BasePart")
	local hand: BasePart? = if isR15
		then (rightHand :: BasePart)
		else (char:FindFirstChild("Right Arm") :: BasePart?)
	local torso: BasePart? = (char:FindFirstChild("UpperTorso") :: BasePart?)
		or (char:FindFirstChild("Torso") :: BasePart?)

	-- Two-handed front cargo mounts centered on Torso so both arms cradle symmetrically without swinging
	if (activeId == "StockCrate" or activeId == "ShoppingBasket") and torso and torso:IsA("BasePart") then
		local torsoOffset = if activeId == "StockCrate"
			then CFrame.new(0, -0.18, -1.52)
			else CFrame.new(0, -0.30, -1.38)
		local targetCF = torso.CFrame * torsoOffset
		return torso, targetCF, targetCF
	end

	if not hand or not hand:IsA("BasePart") then
		return nil, CFrame.identity, CFrame.identity
	end

	-- Canonical palm grip origin: R6 Right Arm center is at the elbow, palm is -0.88 down; R15 RightHand center is near palm
	local palmOrigin = if isR15
		then hand.CFrame * CFrame.new(0, -0.16, 0)
		else hand.CFrame * CFrame.new(0, -0.88, 0)
	local fallbackCF = palmOrigin * def.ThirdPersonOffset

	if activeId == "Flashlight" then
		-- Counter-pitch arm raise (R6 +68 deg / R15 +72 deg) so flashlight barrel & beam point level straight ahead
		local counterPitch = if isR15 then math.rad(-72) else math.rad(-68)
		local targetCF = palmOrigin * CFrame.new(0, -0.02, -0.08) * CFrame.Angles(counterPitch, 0, 0)
		return hand, targetCF, targetCF * CFrame.Angles(0, math.rad(-90), 0)
	elseif activeId == "Mop" or activeId == "Broom" then
		-- Upright-angled carry: ViewmodelGrip -Z points toward mop/broom head (angled ~54 deg downward-forward)
		local counterPitch = if isR15 then math.rad(-114) else math.rad(-92)
		local targetCF = palmOrigin * CFrame.new(0.02, 0.04, -0.06) * CFrame.Angles(counterPitch, math.rad(6), math.rad(-8))
		return hand, targetCF, fallbackCF
	elseif activeId == "TrashBag" or activeId == "FilledTrashBag" then
		-- Natural weighted downward carry slightly clear of the right hip
		local counterPitch = if isR15 then math.rad(-18) else math.rad(-12)
		local counterRoll = if isR15 then math.rad(-14) else math.rad(14)
		local dropY = if activeId == "FilledTrashBag" then -0.26 else -0.20
		local targetCF = palmOrigin * CFrame.new(0.08, dropY, -0.04) * CFrame.Angles(counterPitch, 0, counterRoll)
		return hand, targetCF, fallbackCF
	elseif activeId == "ColdMeal" or activeId == "HotMeal" then
		-- Forearm bent forward: counter-pitch (R6 +56 deg / R15 +90 deg) keeps meal tray perfectly level in front
		local counterPitch = if isR15 then math.rad(-90) else math.rad(-56)
		local targetCF = palmOrigin * CFrame.new(-0.04, -0.06, -0.18) * CFrame.Angles(counterPitch, math.rad(-10), 0)
		return hand, targetCF, targetCF
	elseif activeId == "EnergyDrink" then
		local counterPitch = if isR15 then math.rad(-50) else math.rad(-36)
		local targetCF = palmOrigin * CFrame.new(0, 0, -0.08) * CFrame.Angles(counterPitch, 0, 0)
		return hand, targetCF, fallbackCF
	end

	return hand, fallbackCF, fallbackCF
end

local function updateThirdPersonProp(player: Player, state: PlayerInventoryState)
	local char = player.Character
	if not char then
		return
	end
	local activeId = state.Slots[state.ActiveSlot] or ""

	-- AnomalyGlasses are worn cleanly on the face (never awkwardly clutched sideways in hand)
	local showWornGlasses = state.GlassesOn or activeId == "AnomalyGlasses"
	updateThirdPersonWornGlasses(player, char, showWornGlasses)

	local effectiveHandId = if activeId == "AnomalyGlasses" then "" else activeId
	local mealTpl = if (effectiveHandId == "ColdMeal" or effectiveHandId == "HotMeal") and state.MealTemplateName and state.MealTemplateName ~= ""
		then state.MealTemplateName
		else ""
	local cacheKey = effectiveHandId .. ":" .. mealTpl
	if effectiveHandId == "ShoppingBasket" then
		-- Rebuild the held basket when its contents change (docs/13 D: the products show in it)
		for _, e in ipairs(state.BasketItems) do
			cacheKey ..= ":" .. tostring(e.TemplateName)
		end
	elseif effectiveHandId == "StockCrate" then
		cacheKey ..= ":" .. tostring(state.StockCrateZoneId or "")
	end
	local existingProp = char:FindFirstChild("ThirdPersonHeldProp")
	if existingProp and lastThirdPersonItem[player] == cacheKey and effectiveHandId ~= "" then
		local beam = existingProp:FindFirstChild("HeldFlashlightBeam", true)
		if beam and beam:IsA("SpotLight") then
			beam.Enabled = (effectiveHandId == "Flashlight") and state.FlashlightOn
		end
		return
	end
	if existingProp then
		existingProp:Destroy()
	end
	lastThirdPersonItem[player] = cacheKey

	local def = EquipmentConfig.Get(effectiveHandId)
	if not def then
		return
	end

	local mountPart, targetGripCF, fallbackCF = resolveThirdPersonAttachment(char, effectiveHandId, def)
	if not mountPart then
		return
	end

	local tplName = if mealTpl ~= "" then mealTpl else def.TemplateName
	local propModel = cloneEquipmentTemplate(tplName)
	if not propModel then
		return
	end
	propModel.Name = "ThirdPersonHeldProp"

	local scaleMult = if effectiveHandId == "StockCrate" or effectiveHandId == "ShoppingBasket"
		then math.min(0.88, def.ViewmodelScale * 1.28)
		else math.min(0.85, def.ViewmodelScale * 1.15)
	local rootPart = prepareThirdPersonModel(propModel, scaleMult)
	if not rootPart then
		propModel:Destroy()
		return
	end

	if effectiveHandId == "ShoppingBasket" and #state.BasketItems > 0 then
		local assets = ServerStorage:FindFirstChild("AssetTemplates")
		BasketContents.Fill(propModel, state.BasketItems, if assets then assets:FindFirstChild("Products") else nil, rootPart)
	elseif effectiveHandId == "StockCrate" and state.StockCrateZoneId and state.StockCrateZoneId ~= "" then
		StockCrateSticker.ApplyToCrateModel(propModel, state.StockCrateZoneId, rootPart)
	end

	pivotModelByGrip(propModel, targetGripCF, fallbackCF)

	if effectiveHandId == "Flashlight" then
		local gripAtt = propModel:FindFirstChild("ViewmodelGrip", true)
		local lightParent: Instance = rootPart
		local lightFace = Enum.NormalId.Left
		if gripAtt and gripAtt:IsA("Attachment") then
			local beamAtt = Instance.new("Attachment")
			beamAtt.Name = "FlashlightBeamAttachment"
			beamAtt.CFrame = rootPart.CFrame:ToObjectSpace(gripAtt.WorldCFrame * CFrame.new(0, 0, -0.45))
			beamAtt.Parent = rootPart
			lightParent = beamAtt
			lightFace = Enum.NormalId.Front
		end
		local light = Instance.new("SpotLight")
		light.Name = "HeldFlashlightBeam"
		light.Face = lightFace
		light.Brightness = if state.HasProFlashlight then 7.2 else 5.2
		light.Range = if state.HasProFlashlight then 76 else 54
		light.Angle = if state.HasProFlashlight then 64 else 58
		light.Color = Color3.fromRGB(255, 246, 224)
		light.Shadows = true
		light.Enabled = state.FlashlightOn
		light.Parent = lightParent
	elseif effectiveHandId == "HotMeal" then
		local steam = Instance.new("ParticleEmitter")
		steam.Name = "WarmMealSteam"
		steam.Color = ColorSequence.new(Color3.fromRGB(238, 240, 244))
		steam.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.5),
			NumberSequenceKeypoint.new(1, 1),
		})
		steam.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.14),
			NumberSequenceKeypoint.new(1, 0.36),
		})
		steam.Lifetime = NumberRange.new(0.7, 1.1)
		steam.Speed = NumberRange.new(0.5, 1.0)
		steam.Rate = 7
		steam.EmissionDirection = Enum.NormalId.Top
		steam.Parent = rootPart
	end

	local handWeld = Instance.new("WeldConstraint")
	handWeld.Name = "HandWeld"
	handWeld.Part0 = mountPart
	handWeld.Part1 = rootPart
	handWeld.Parent = rootPart

	propModel.Parent = char
end

local function syncPlayerAttributes(player: Player, state: PlayerInventoryState)
	syncTrashBagCountField(state)
	local maxSlots = InventoryService:GetMaxSlots(player)
	local activeItem = state.Slots[state.ActiveSlot] or ""
	if activeItem ~= "Flashlight" and state.FlashlightOn then
		state.FlashlightOn = false
	end
	local weight = computeCarryWeight(state.Slots)
	local boostActive = state.EnergyBoostUntil > os.clock()
	local basketJson = HttpService:JSONEncode(state.BasketItems)
	player:SetAttribute("MaxEquipSlots", maxSlots)
	player:SetAttribute("CarryWeight", weight)
	player:SetAttribute("CarriedItem", activeItem)
	player:SetAttribute("ActiveEquipment", activeItem)
	player:SetAttribute("ActiveHeldItem", activeItem)
	player:SetAttribute("ActiveEquipSlot", state.ActiveSlot)
	player:SetAttribute("EquipSlot1", state.Slots[1] or "")
	player:SetAttribute("EquipSlot2", state.Slots[2] or "")
	player:SetAttribute("EquipSlot3", state.Slots[3] or "")
	player:SetAttribute("GlassesOn", state.GlassesOn)
	player:SetAttribute("FlashlightOn", state.FlashlightOn)
	player:SetAttribute("HasProFlashlight", state.HasProFlashlight)
	player:SetAttribute(Constants.Attributes.TrashBagCount, state.TrashBagCount)
	player:SetAttribute(Constants.Attributes.TrashBagCountSlot1, state.SlotBagCounts[1] or 0)
	player:SetAttribute(Constants.Attributes.TrashBagCountSlot2, state.SlotBagCounts[2] or 0)
	player:SetAttribute("TrashBagCountSlot3", state.SlotBagCounts[3] or 0)
	player:SetAttribute(Constants.Attributes.EnergyDrinkCharges, state.EnergyDrinkCharges)
	player:SetAttribute(Constants.Attributes.BasketItemsJson, basketJson)
	player:SetAttribute("SpeedBoostActive", boostActive)
	player:SetAttribute(Constants.Attributes.MealTemplateName, state.MealTemplateName or "")
	player:SetAttribute(Constants.Attributes.StockCrateZoneId, state.StockCrateZoneId or "")

	updateThirdPersonProp(player, state)

	local syncEvent = Remotes.GetEvent("Shift", "EquipmentSync")
	syncEvent:FireClient(player, {
		Slots = table.clone(state.Slots),
		MaxSlots = maxSlots,
		ActiveSlot = state.ActiveSlot,
		ActiveItem = if activeItem ~= "" then activeItem else nil,
		FlashlightOn = state.FlashlightOn,
		HasProFlashlight = state.HasProFlashlight,
		GlassesOn = state.GlassesOn,
		TrashBagCount = state.TrashBagCount,
		SlotBagCounts = {
			state.SlotBagCounts[1] or 0,
			state.SlotBagCounts[2] or 0,
			state.SlotBagCounts[3] or 0,
		},
		EnergyDrinkCharges = state.EnergyDrinkCharges,
		BasketItems = table.clone(state.BasketItems),
		SpeedBoostActive = boostActive,
		MealTemplateName = state.MealTemplateName,
		StockCrateZoneId = state.StockCrateZoneId,
	})
end

function InventoryService:Init(registry: ServiceRegistry)
	strikeService = registry.StrikeService
	ruleEngineService = registry.RuleEngineService
	profileStoreService = registry.ProfileStoreService
	storeDutyService = registry.StoreDutyService
	shiftStateService = registry.ShiftStateService
end

local function syncClaimedStands(player: Player)
	Remotes.GetEvent("Shift", "EquipmentStandSync"):FireClient(player, {
		ClaimedIds = buildGlobalStandClaimedIds(),
	})
end

local function broadcastEquipmentStandSync()
	Remotes.GetEvent("Shift", "EquipmentStandSync"):FireAllClients({
		ClaimedIds = buildGlobalStandClaimedIds(),
	})
end

function InventoryService:Start()
	local invRemote = Remotes.GetFunction("Shift", "InventoryAction")
	invRemote.OnServerInvoke = function(player: Player, action: unknown, itemId: unknown)
		if not strikeService or not strikeService:IsAlive(player) then
			return false, "PlayerNotAlive"
		end
		if action == "DropHeavy" or action == "DropActive" then
			-- docs/14 §5: [G] puts a carried body bag down before anything else (BodyBagGhost)
			if player:GetAttribute("CarryingBodyBag") == true then
				local ok, bodyBag = pcall(require, script.Parent:FindFirstChild("BodyBagGhost") :: ModuleScript)
				if ok and bodyBag.PutDown(player) then
					return true, "BodyBagDown"
				end
			end
			return self:DropActiveItem(player)
		elseif action == "SelectSlot" and type(itemId) == "number" then
			return self:SelectSlot(player, itemId)
		elseif action == "CycleSlot" and type(itemId) == "number" then
			local state = inventories[player]
			if not state or #state.Slots == 0 then
				return false, "Empty"
			end
			local dir = if itemId >= 0 then 1 else -1
			local nextIdx = ((state.ActiveSlot - 1 + dir) % #state.Slots) + 1
			return self:SelectSlot(player, nextIdx)
		elseif action == "UseItem" and type(itemId) == "string" then
			return self:UseItem(player, itemId)
		elseif action == "ToggleFlashlight" then
			local state = inventories[player]
			local active = if state then state.Slots[state.ActiveSlot] else nil
			if active == "EnergyDrink" then
				return self:UseItem(player, "EnergyDrink")
			elseif active == "ShoppingBasket" then
				return self:PutBackBasketItem(player)
			end
			return self:ToggleFlashlight(player)
		elseif action == "PopBasketItem" then
			return self:PutBackBasketItem(player)
		end
		return false, "InvalidInventoryAction"
	end

	Remotes.GetEvent("Shift", "GlassesToggle").OnServerEvent:Connect(function(player: Player)
		self:ToggleGlasses(player)
	end)

	Players.PlayerAdded:Connect(function(player: Player)
		player:SetAttribute("MaxEquipSlots", self:GetMaxSlots(player))
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		player:SetAttribute("MaxEquipSlots", self:GetMaxSlots(player))
	end

	Players.PlayerRemoving:Connect(function(player: Player)
		self:CleanupPlayer(player)
	end)

	-- Team caps (docs/13 C): dead players lose their crates/bags, old floor crates/empty bags expire, and the
	-- rack / bag-stand prompts show how many are out ("(2/3)")
	task.spawn(function()
		while true do
			task.wait(0.5)
			local ok, err = pcall(function()
				self:SweepTeamCapItems()
			end)
			if not ok then
				warn("[InventoryService] team cap sweep failed: " .. tostring(err))
			end
		end
	end)

	-- Expire EnergyDrink speed boosts cleanly
	task.spawn(function()
		while true do
			task.wait(1)
			local now = os.clock()
			for player, state in pairs(inventories) do
				if state.EnergyBoostUntil > 0 and now >= state.EnergyBoostUntil then
					state.EnergyBoostUntil = 0
					syncPlayerAttributes(player, state)
				end
			end
		end
	end)
end

function InventoryService:GrantStarterLoadout(player: Player, profile: PlayerProfile?, preserveContinuation: boolean?)
	local starterTool = if profile then profile.EquippedLoadout.StarterTool else "Flashlight_Standard"
	local ownsPro = (starterTool == "Flashlight_Pro")
		and (profile ~= nil and profile.OwnedItems ~= nil and profile.OwnedItems.Flashlight_Pro == true)
	-- docs/17: the energy drink is a pocket consumable now (PocketService, keys 3/4/5), never a hand-slot item
	local ownsEnergy = false

	local existing = inventories[player]
	if preserveContinuation and existing then
		-- Preserve tools & purchased shop items across surviving multi-shift runs; strip transient meals, crates and
		-- trash bags (docs/13 C: every new shift starts at 0/3 crates and 0/3 bags)
		local keptSlots: { string } = {}
		local keptOrigins: { string } = {}
		for idx, eqId in ipairs(existing.Slots) do
			if eqId ~= "ColdMeal" and eqId ~= "HotMeal" and not TEAM_CAP_KIND[eqId] then
				table.insert(keptSlots, eqId)
				table.insert(keptOrigins, existing.SlotOrigins[idx] or "")
			end
		end
		existing.Slots = keptSlots
		existing.SlotOrigins = keptOrigins
		existing.SlotBagCounts = table.create(#keptSlots, 0)
		existing.TrashBagCount = 0
		existing.ActiveSlot = math.clamp(existing.ActiveSlot, 1, math.max(1, #keptSlots))
		existing.FlashlightOn = false
		existing.GlassesOn = false
		existing.GlassesCooldownUntil = 0
		existing.EnergyBoostUntil = 0
		existing.MealTemplateName = nil
		existing.StockCrateZoneId = nil
		lastThirdPersonItem[player] = nil
		lastThirdPersonGlasses[player] = nil
		syncPlayerAttributes(player, existing)
		syncClaimedStands(player)
		return
	end

	-- If resetting a single player's active inventory (e.g. leaving co-op to menu), return held Store tools first
	local returnedStoreTools = false
	if existing then
		for idx, eqId in ipairs(existing.Slots) do
			if isSharedStoreTool(eqId) and existing.SlotOrigins[idx] == "Store" then
				local entry = sharedPool[eqId]
				if entry and entry.Holder == player then
					sharedPool[eqId] = nil
					returnedStoreTools = true
				end
			end
		end
		destroyPersonalShopDrops(player.UserId)
	end

	local maxSlots = self:GetMaxSlots(player)
	local initialSlots: { string } = {}
	local initialOrigins: { string } = {}
	-- Shop Flashlight_Pro spawns personally for this player without claiming the shared Store Flashlight stand
	if ownsPro and #initialSlots < maxSlots then
		table.insert(initialSlots, "Flashlight")
		table.insert(initialOrigins, "Shop")
	end
	if ownsEnergy and #initialSlots < maxSlots then
		table.insert(initialSlots, "EnergyDrink")
		table.insert(initialOrigins, "Shop")
	end

	local charges = if ownsEnergy then 1 else 0
	lastThirdPersonItem[player] = nil
	lastThirdPersonGlasses[player] = nil
	local state: PlayerInventoryState = {
		Slots = initialSlots,
		SlotOrigins = initialOrigins,
		ActiveSlot = 1,
		HasProFlashlight = ownsPro,
		BoughtFlashlightPro = ownsPro,
		BoughtEnergyDrink = ownsEnergy,
		FlashlightOn = false,
		GlassesOn = false,
		GlassesCooldownUntil = 0,
		EnergyDrinkCharges = charges,
		EnergyBoostUntil = 0,
		ClaimedStands = {},
		TrashBagCount = 0,
		SlotBagCounts = table.create(#initialSlots, 0),
		BasketItems = {},
		MealTemplateName = nil,
		StockCrateZoneId = nil,
	}
	inventories[player] = state

	if charConnections[player] then
		charConnections[player]:Disconnect()
	end
	charConnections[player] = player.CharacterAdded:Connect(function()
		task.wait(0.25)
		local current = inventories[player]
		if current then
			lastThirdPersonItem[player] = nil
			lastThirdPersonGlasses[player] = nil
			syncPlayerAttributes(player, current)
			syncClaimedStands(player)
		end
	end)

	if passConnections[player] then
		for _, conn in ipairs(passConnections[player]) do
			conn:Disconnect()
		end
	end
	local function onPassAttrChanged()
		local current = inventories[player]
		if current then
			syncPlayerAttributes(player, current)
		else
			player:SetAttribute("MaxEquipSlots", self:GetMaxSlots(player))
		end
	end
	passConnections[player] = {
		player:GetAttributeChangedSignal("HasExtraSlot"):Connect(onPassAttrChanged),
		player:GetAttributeChangedSignal("HasPocketSlotPass"):Connect(onPassAttrChanged),
	}

	syncPlayerAttributes(player, state)
	if returnedStoreTools then
		broadcastEquipmentStandSync()
	else
		syncClaimedStands(player)
	end
end

function InventoryService:IsStoreToolHeldBy(player: Player, equipId: string): boolean
	if not isSharedStoreTool(equipId) then
		return false
	end
	local state = inventories[player]
	if not state then
		return false
	end
	for idx, slotId in ipairs(state.Slots) do
		if slotId == equipId and state.SlotOrigins[idx] == "Store" then
			return true
		end
	end
	return false
end

function InventoryService:TryClaimFromStand(player: Player, equipId: string): (boolean, string)
	local state = inventories[player]
	if not state or (strikeService and not strikeService:IsAlive(player)) then
		return false, "PlayerNotAlive"
	end
	if equipId == "Flashlight" and (state.HasProFlashlight or hasPersonalShopFlashlightDrop(player.UserId)) then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "equip.already_has_shop_flashlight",
			Severity = "Warning",
		})
		return false, "AlreadyHasShopFlashlight"
	end
	if isSharedStoreTool(equipId) then
		local entry = getSharedPoolEntry(equipId)
		if entry ~= nil then
			if entry.Holder == player then
				self:SelectEquipment(player, equipId)
				return false, "AlreadyHolding"
			end
			local def = EquipmentConfig.Get(equipId)
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "equip.stand_empty",
				item = if def then "@" .. def.DisplayNameKey else equipId,
				Severity = "Warning",
			})
			return false, "StandEmpty"
		end
		local ok, reason = self:TryAddEquipment(player, equipId, nil, nil, "Store")
		if ok then
			sharedPool[equipId] = { Holder = player, DropModel = nil }
			broadcastEquipmentStandSync()
		end
		return ok, reason
	end
	return self:TryAddEquipment(player, equipId)
end

function InventoryService:TryReturnToStand(player: Player, equipId: string): (boolean, string)
	if not isSharedStoreTool(equipId) then
		return false, "NotStoreTool"
	end
	local state = inventories[player]
	if not state then
		return false, "NoInventory"
	end
	local slotIdx: number? = nil
	for i, slotId in ipairs(state.Slots) do
		if slotId == equipId and state.SlotOrigins[i] == "Store" then
			slotIdx = i
			break
		end
	end
	if not slotIdx then
		return false, "NotHeldStoreTool"
	end
	self:RemoveEquipmentAtSlot(player, slotIdx)
	local entry = sharedPool[equipId]
	if entry and entry.Holder == player then
		sharedPool[equipId] = nil
	end
	broadcastEquipmentStandSync()
	return true, "ReturnedToStand"
end

function InventoryService:ApplyFreeTimeStarterTool(player: Player, starterTool: string): (boolean, string)
	local state = inventories[player]
	if not state then
		return false, "NoInventory"
	end
	local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
	if starterTool == "Flashlight_Pro" then
		local ownsPro = if profile
			then (profile.OwnedItems ~= nil and profile.OwnedItems.Flashlight_Pro == true)
			else true
		if not ownsPro then
			return false, "NotOwned"
		end
		if self:IsStoreToolHeldBy(player, "Flashlight") then
			self:TryReturnToStand(player, "Flashlight")
		end
		destroyPersonalShopDrops(player.UserId)
		state.HasProFlashlight = true
		state.BoughtFlashlightPro = true

		local existingIdx = table.find(state.Slots, "Flashlight")
		if existingIdx then
			state.SlotOrigins[existingIdx] = "Shop"
			lastThirdPersonItem[player] = nil
			syncPlayerAttributes(player, state)
			syncClaimedStands(player)
		else
			if #state.Slots >= self:GetMaxSlots(player) then
				local returned = false
				for i = #state.Slots, 1, -1 do
					if isSharedStoreTool(state.Slots[i]) and state.SlotOrigins[i] == "Store" then
						self:TryReturnToStand(player, state.Slots[i])
						returned = true
						break
					end
				end
				if not returned and #state.Slots >= self:GetMaxSlots(player) then
					self:DropActiveItem(player)
				end
			end
			local okAdd = self:TryAddEquipment(player, "Flashlight", nil, nil, "Shop")
			if not okAdd then
				syncPlayerAttributes(player, state)
			end
			syncClaimedStands(player)
		end
		return true, "Applied"
	end

	-- Switching to Flashlight_Standard: strip personal Shop Flashlight only (preserve any Store Flashlight)
	destroyPersonalShopDrops(player.UserId)
	for i = #state.Slots, 1, -1 do
		if state.Slots[i] == "Flashlight" and state.SlotOrigins[i] == "Shop" then
			self:RemoveEquipmentAtSlot(player, i)
		end
	end
	state.HasProFlashlight = false
	state.BoughtFlashlightPro = false
	lastThirdPersonItem[player] = nil
	syncPlayerAttributes(player, state)
	syncClaimedStands(player)
	return true, "Applied"
end

function InventoryService:OnPlayerEliminated(player: Player)
	local state = inventories[player]
	if not state then
		return
	end
	local changed = false
	for i = #state.Slots, 1, -1 do
		local eqId = state.Slots[i]
		if isSharedStoreTool(eqId) and state.SlotOrigins[i] == "Store" then
			self:RemoveEquipmentAtSlot(player, i)
			local entry = sharedPool[eqId]
			if entry and entry.Holder == player then
				sharedPool[eqId] = nil
			end
			changed = true
		end
	end
	if changed then
		broadcastEquipmentStandSync()
	end
end

function InventoryService:ResetForNewShift(isContinuation: boolean?)
	table.clear(sharedPool)
	local carryFilledBags: { number } = {}
	local dropped = Workspace:FindFirstChild("DroppedEquipment")
	if isContinuation then
		if dropped then
			for _, ch in ipairs(dropped:GetChildren()) do
				local eqId = ch:GetAttribute(Constants.Attributes.EquipmentId)
				local bagCount = tonumber(ch:GetAttribute(Constants.Attributes.TrashBagCount)) or 0
				if eqId == "FilledTrashBag" or (eqId == "TrashBag" and bagCount > 0) then
					table.insert(carryFilledBags, math.clamp(math.floor(if bagCount > 0 then bagCount else 1), 1, Constants.MaxTrashBagItems))
				end
			end
		end
		for player, state in pairs(inventories) do
			local snap = if strikeService then strikeService:GetSnapshot(player) else nil
			if player.Parent and not (snap and snap.IsAlive == false) then
				for idx, eqId in ipairs(state.Slots) do
					local cnt = state.SlotBagCounts[idx] or 0
					if eqId == "FilledTrashBag" or (eqId == "TrashBag" and cnt > 0) then
						table.insert(carryFilledBags, math.clamp(math.floor(if cnt > 0 then cnt else 1), 1, Constants.MaxTrashBagItems))
					end
				end
			end
		end
	end

	if dropped then
		for _, ch in ipairs(dropped:GetChildren()) do
			ch:Destroy()
		end
	end
	for _, player in ipairs(Players:GetPlayers()) do
		if ruleEngineService then
			ruleEngineService:SetPlayerWearingGlasses(player, false)
		end
		Remotes.GetEvent("Shift", "GlassesToggle"):FireClient(player, false)
		local profile = if profileStoreService then profileStoreService:GetProfile(player) else nil
		self:GrantStarterLoadout(player, profile, false)
	end

	if isContinuation then
		local maxBags = Constants.TeamItemCap.TrashBag or 4
		for i = 1, math.min(#carryFilledBags, maxBags) do
			self:SpawnFilledBagAtCleaningCorner(i, carryFilledBags[i])
		end
	end
	self:RefreshTeamCapPrompts()
	broadcastEquipmentStandSync()
end

function InventoryService:CleanupPlayer(player: Player)
	local standChanged = false
	local state = inventories[player]
	if state then
		for idx, eqId in ipairs(state.Slots) do
			if isSharedStoreTool(eqId) and state.SlotOrigins[idx] == "Store" then
				local entry = sharedPool[eqId]
				if entry and entry.Holder == player then
					sharedPool[eqId] = nil
					standChanged = true
				end
			end
		end
	end
	for eqId, entry in pairs(sharedPool) do
		if entry.Holder == player then
			sharedPool[eqId] = nil
			standChanged = true
		end
	end
	destroyPersonalShopDrops(player.UserId)

	inventories[player] = nil
	lastThirdPersonItem[player] = nil
	lastThirdPersonGlasses[player] = nil
	if charConnections[player] then
		charConnections[player]:Disconnect()
		charConnections[player] = nil
	end
	if passConnections[player] then
		for _, conn in ipairs(passConnections[player]) do
			conn:Disconnect()
		end
		passConnections[player] = nil
	end
	if standChanged then
		broadcastEquipmentStandSync()
	end
	self:RefreshTeamCapPrompts()
end

function InventoryService:GetSlots(player: Player): { string }
	local state = inventories[player]
	return if state then table.clone(state.Slots) else {}
end

function InventoryService:GetActiveItem(player: Player): string?
	local state = inventories[player]
	if not state then
		return nil
	end
	return state.Slots[state.ActiveSlot]
end

function InventoryService:GetCarriedItem(player: Player): string?
	return self:GetActiveItem(player)
end

function InventoryService:HasEquipment(player: Player, equipId: string): boolean
	local state = inventories[player]
	if not state then
		return false
	end
	return table.find(state.Slots, equipId) ~= nil
end

local function isHardPlasticTool(equipId: string): boolean
	return equipId == "ShoppingBasket" or equipId == "Broom" or equipId == "Mop"
end

local function firePlasticToolAudio(player: Player, equipId: string, action: "Pickup" | "Equip" | "Drop")
	local cue = if action == "Drop" then "SfxPlasticDrop" else "SfxPlasticGrab"
	local pitch = 1.0
	local vol = 0.56
	if equipId == "ShoppingBasket" then
		if action == "Pickup" then
			pitch, vol = 0.96, 0.64
		elseif action == "Equip" then
			pitch, vol = 1.02, 0.44
		else
			pitch, vol = 0.88, 0.62
		end
	elseif equipId == "Broom" then
		if action == "Pickup" then
			pitch, vol = 1.14, 0.56
		elseif action == "Equip" then
			pitch, vol = 1.18, 0.40
		else
			pitch, vol = 0.98, 0.54
		end
	elseif equipId == "Mop" then
		if action == "Pickup" then
			pitch, vol = 1.05, 0.58
		elseif action == "Equip" then
			pitch, vol = 1.09, 0.42
		else
			pitch, vol = 0.92, 0.56
		end
	end
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
		CueId = cue,
		Pitch = pitch,
		Volume = vol,
	})
end

local function fireItemAudio(player: Player, equipId: string, action: "Pickup" | "Equip" | "Drop")
	if isHardPlasticTool(equipId) then
		firePlasticToolAudio(player, equipId, action)
		return
	end
	local cue = "SfxHandheldEquip"
	local pitch = if action == "Drop" then 0.84 elseif action == "Pickup" then 1.05 else 1.0
	local vol: number? = if action == "Equip" then 0.26 else nil
	if equipId == "Flashlight" then
		cue = if action == "Drop" then "SfxFlashlightDrop" else "SfxFlashlightGrab"
		pitch = if action == "Drop" then 0.96 elseif action == "Pickup" then 1.04 else 1.12
		vol = if action == "Equip" then 0.30 else 0.44
	elseif equipId == "AnomalyGlasses" then
		cue = "SfxGlassesEquip"
		pitch = if action == "Drop" then 0.88 elseif action == "Pickup" then 1.02 else 1.08
		vol = if action == "Equip" then 0.28 else 0.36
	elseif equipId == "StockCrate" then
		cue = "SfxCrateSlide"
	elseif isTrashBagId(equipId) then
		cue = "SfxTrashRustle"
	elseif action == "Drop" then
		cue = "SfxPlasticDrop"
		pitch = 1.18
		vol = 0.36
	end
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
		CueId = cue,
		Pitch = pitch,
		Volume = vol,
	})
end

function InventoryService:SelectSlot(player: Player, slotIdx: number): (boolean, string)
	local state = inventories[player]
	if not state then
		return false, "NoInventory"
	end
	if slotIdx < 1 or slotIdx > self:GetMaxSlots(player) then
		return false, "InvalidSlot"
	end
	if not state.Slots[slotIdx] then
		return false, "EmptySlot"
	end
	local prevSlot = state.ActiveSlot
	state.ActiveSlot = slotIdx
	syncPlayerAttributes(player, state)
	local nextId = state.Slots[slotIdx]
	if prevSlot ~= slotIdx then
		fireItemAudio(player, nextId, "Equip")
	end
	return true, nextId
end

function InventoryService:SelectEquipment(player: Player, equipId: string): boolean
	local state = inventories[player]
	if not state then
		return false
	end
	if state.Slots[state.ActiveSlot] == equipId then
		return true
	end
	local idx = table.find(state.Slots, equipId)
	if not idx then
		return false
	end
	if state.ActiveSlot ~= idx then
		state.ActiveSlot = idx
		syncPlayerAttributes(player, state)
		fireItemAudio(player, equipId, "Equip")
	end
	return true
end

function InventoryService:GetStockCrateZoneId(player: Player): string?
	local state = inventories[player]
	return if state then state.StockCrateZoneId else nil
end

function InventoryService:SetStockCrateZoneId(player: Player, zoneId: string?)
	local state = inventories[player]
	if not state then
		return
	end
	state.StockCrateZoneId = if zoneId and zoneId ~= "" then zoneId else nil
	lastThirdPersonItem[player] = nil
	syncPlayerAttributes(player, state)
end

function InventoryService:TryAddEquipment(
	player: Player,
	equipId: string,
	initialBagCount: number?,
	crateZoneId: string?,
	origin: string?
): (boolean, string)
	local state = inventories[player]
	if not state or (strikeService and not strikeService:IsAlive(player)) then
		return false, "PlayerNotAlive"
	end
	if not EquipmentConfig.IsValid(equipId) then
		return false, "UnknownEquipment"
	end
	if not isTrashBagId(equipId) then
		local existingIdx = table.find(state.Slots, equipId)
		if existingIdx then
			-- Allow swapping a held StockCrate directly to a different product category at another stock rack
			if equipId == "StockCrate" and crateZoneId and crateZoneId ~= "" and state.StockCrateZoneId ~= crateZoneId then
				state.ActiveSlot = existingIdx
				state.StockCrateZoneId = crateZoneId
				lastThirdPersonItem[player] = nil
				syncPlayerAttributes(player, state)
				Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
					CueId = "SfxCrateSlide",
					Pitch = 1.08,
				})
				local zDef = ProductsConfig.ByZoneId[crateZoneId]
				if zDef then
					Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
						MessageKey = "equip.crate_swapped",
						zone = "@" .. zDef.ZoneNameKey,
						Severity = "Info",
					})
				end
				return true, "SwappedCrateZone"
			end
			local changed = state.ActiveSlot ~= existingIdx
			state.ActiveSlot = existingIdx
			syncPlayerAttributes(player, state)
			if changed then
				fireItemAudio(player, equipId, "Equip")
			end
			return false, "AlreadyHolding"
		end
	end
	if #state.Slots >= self:GetMaxSlots(player) then
		return false, "SlotsFull"
	end

	table.insert(state.Slots, equipId)
	table.insert(state.SlotOrigins, origin or "")
	local bagCount = if equipId == "FilledTrashBag"
		then math.clamp(math.floor(initialBagCount or 1), 1, Constants.MaxTrashBagItems)
		else 0
	table.insert(state.SlotBagCounts, bagCount)
	if equipId == "StockCrate" then
		state.StockCrateZoneId = if crateZoneId and crateZoneId ~= "" then crateZoneId else nil
		lastThirdPersonItem[player] = nil
	end
	state.ActiveSlot = #state.Slots
	syncPlayerAttributes(player, state)
	fireItemAudio(player, equipId, "Pickup")
	return true, "PickedUp"
end

-- ------------------------------------------------------------------ team caps (docs/13 C)
function InventoryService:GetTeamCapKind(equipId: string): string?
	return TEAM_CAP_KIND[equipId]
end

-- How many crates ("StockCrate") or bags ("TrashBag") are out right now: held by living players + on the floor
function InventoryService:CountTeamOut(kind: string): number
	local n = 0
	for player, state in pairs(inventories) do
		local snap = if strikeService then strikeService:GetSnapshot(player) else nil
		if player.Parent and not (snap and snap.IsAlive == false) then
			for _, id in ipairs(state.Slots) do
				if TEAM_CAP_KIND[id] == kind then
					n += 1
				end
			end
		end
	end
	local dropped = Workspace:FindFirstChild("DroppedEquipment")
	if dropped then
		for _, ch in ipairs(dropped:GetChildren()) do
			local id = ch:GetAttribute(Constants.Attributes.EquipmentId)
			if type(id) == "string" and TEAM_CAP_KIND[id] == kind then
				n += 1
			end
		end
	end
	return n
end

-- Taking a NEW crate from a stockroom rack or a NEW bag from the bag stand (picking a dropped one back up doesn't
-- go through here: it's already counted)
function InventoryService:TryTakeNewFromSource(player: Player, equipId: string, crateZoneId: string?): (boolean, string)
	local kind = TEAM_CAP_KIND[equipId]
	local state = inventories[player]
	if state then
		if not isTrashBagId(equipId) and table.find(state.Slots, equipId) then
			return self:TryAddEquipment(player, equipId, nil, crateZoneId)
		end
		if #state.Slots >= self:GetMaxSlots(player) then
			return false, "SlotsFull"
		end
	end
	if kind and state then
		local cap = Constants.TeamItemCap[kind]
		if cap and self:CountTeamOut(kind) >= cap then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = if kind == "StockCrate" then "equip.team_cap_crate" else "equip.team_cap_bag",
				cap = tostring(cap),
				Severity = "Warning",
			})
			return false, "TeamCapFull"
		end
	end
	local ok, reason = self:TryAddEquipment(player, equipId, nil, crateZoneId)
	if ok and kind then
		self:RefreshTeamCapPrompts()
	end
	return ok, reason
end

-- A rack / stand prompt that hands out capped items; its text gets "(n/cap)" appended
function InventoryService:RegisterTeamCapSource(prompt: ProximityPrompt, kind: string, baseKey: string)
	prompt:SetAttribute("TeamCapKind", kind)
	prompt:SetAttribute("TeamCapBaseKey", baseKey)
	CollectionService:AddTag(prompt, TEAM_CAP_SOURCE_TAG)
	self:RefreshTeamCapPrompts()
end

function InventoryService:RefreshTeamCapPrompts()
	local counts: { [string]: number } = {}
	for _, prompt in ipairs(CollectionService:GetTagged(TEAM_CAP_SOURCE_TAG)) do
		if prompt:IsA("ProximityPrompt") then
			local kind = prompt:GetAttribute("TeamCapKind")
			local baseKey = prompt:GetAttribute("TeamCapBaseKey")
			if type(kind) == "string" and type(baseKey) == "string" then
				counts[kind] = counts[kind] or self:CountTeamOut(kind)
				local cap = Constants.TeamItemCap[kind] or 0
				PromptMeta.Apply(prompt, baseKey, nil, { used = counts[kind], cap = cap })
			end
		end
	end
end

function InventoryService:SweepTeamCapItems()
	-- Dead players' crates and bags vanish and free their slots (only once they have a strike record, i.e. in a shift)
	if strikeService then
		for player, state in pairs(inventories) do
			local snap = strikeService:GetSnapshot(player)
			if snap and snap.IsAlive == false then
				for i = #state.Slots, 1, -1 do
					if TEAM_CAP_KIND[state.Slots[i]] then
						self:RemoveEquipmentAtSlot(player, i)
					end
				end
			end
		end
	end
	-- Floor crates and empty bags nobody touched for a while vanish; trash bags/brooms/mops left outside Cleaning Corner strike after 20s
	local standChanged = false
	for eqId, entry in pairs(sharedPool) do
		if entry.Holder ~= nil and entry.Holder.Parent == nil then
			sharedPool[eqId] = nil
			standChanged = true
		elseif entry.Holder == nil and (entry.DropModel == nil or entry.DropModel.Parent == nil) then
			sharedPool[eqId] = nil
			standChanged = true
		end
	end
	local dropped = Workspace:FindFirstChild("DroppedEquipment")
	if dropped then
		local now = os.clock()
		local enforceFloor = shiftStateService ~= nil
			and shiftStateService:GetPhase() == "ActiveShift"
			and shiftStateService:GetMode() == "shift"
		for _, ch in ipairs(dropped:GetChildren()) do
			local expires = ch:GetAttribute(CAP_DROP_EXPIRES_ATTR)
			if type(expires) == "number" and now >= expires then
				ch:Destroy()
				continue
			end
			local breachAt = ch:GetAttribute("FloorRuleBreachAt")
			if enforceFloor and type(breachAt) == "number" and now >= breachAt then
				ch:SetAttribute("FloorRuleBreachAt", nil)
				local dropperId = tonumber(ch:GetAttribute("DropperUserId")) or 0
				local dropper = if dropperId > 0 then Players:GetPlayerByUserId(dropperId) else nil
				local eqId = tostring(ch:GetAttribute(Constants.Attributes.EquipmentId) or "")
				if ruleEngineService then
					local targetP = dropper
					if not targetP or not targetP.Parent or (strikeService and not strikeService:IsAlive(targetP)) then
						for _, candidate in ipairs(Players:GetPlayers()) do
							if not strikeService or strikeService:IsAlive(candidate) then
								targetP = candidate
								break
							end
						end
					end
					if targetP then
						ruleEngineService:ReportViolation("RULE_02", targetP)
					end
				end
				if eqId == "Mop" or eqId == "Broom" then
					local poolEntry = sharedPool[eqId]
					if poolEntry and (poolEntry.DropModel == ch or poolEntry.Holder == nil) then
						sharedPool[eqId] = nil
						standChanged = true
					end
					ch:Destroy()
				elseif eqId == "TrashBag" then
					ch:Destroy()
				elseif eqId == "FilledTrashBag" and ch:IsA("Model") then
					self:RelocateFilledBagToCleaningCorner(ch)
				end
			end
		end
	end
	if standChanged then
		broadcastEquipmentStandSync()
	end
	self:RefreshTeamCapPrompts()
end

function InventoryService:RemoveEquipmentAtSlot(player: Player, slotIdx: number): boolean
	local state = inventories[player]
	if not state or slotIdx < 1 or slotIdx > #state.Slots then
		return false
	end
	local equipId = state.Slots[slotIdx]
	table.remove(state.Slots, slotIdx)
	table.remove(state.SlotOrigins, slotIdx)
	table.remove(state.SlotBagCounts, slotIdx)

	if equipId == "Flashlight" then
		state.FlashlightOn = false
	elseif equipId == "AnomalyGlasses" and state.GlassesOn then
		self:ForceRemoveGlasses(player)
	elseif equipId == "ShoppingBasket" then
		table.clear(state.BasketItems)
	elseif equipId == "ColdMeal" or equipId == "HotMeal" then
		state.MealTemplateName = nil
	elseif equipId == "StockCrate" then
		state.StockCrateZoneId = nil
	end
	lastThirdPersonItem[player] = nil

	if #state.Slots == 0 then
		state.ActiveSlot = 1
	else
		state.ActiveSlot = math.clamp(state.ActiveSlot, 1, #state.Slots)
	end
	syncPlayerAttributes(player, state)
	return true
end

function InventoryService:RemoveEquipment(player: Player, equipId: string): boolean
	local state = inventories[player]
	if not state then
		return false
	end
	local idx = if state.Slots[state.ActiveSlot] == equipId then state.ActiveSlot else table.find(state.Slots, equipId)
	if not idx then
		return false
	end
	return self:RemoveEquipmentAtSlot(player, idx)
end

function InventoryService:ReplaceEquipment(player: Player, oldId: string, newId: string): boolean
	local state = inventories[player]
	if not state or not EquipmentConfig.IsValid(newId) then
		return false
	end
	local idx = if state.Slots[state.ActiveSlot] == oldId then state.ActiveSlot else table.find(state.Slots, oldId)
	if idx then
		state.Slots[idx] = newId
		state.SlotOrigins[idx] = ""
		if not isTrashBagId(newId) then
			state.SlotBagCounts[idx] = 0
		elseif newId == "TrashBag" then
			state.SlotBagCounts[idx] = 0
		end
		state.ActiveSlot = idx
		lastThirdPersonItem[player] = nil
		syncPlayerAttributes(player, state)
		return true
	end
	local ok = self:TryAddEquipment(player, newId)
	return ok
end

function InventoryService:PickupCarryable(player: Player, itemId: string, _weight: number): boolean
	if itemId == "TrashBag" or itemId == "FilledTrashBag" then
		local targetId = if itemId == "FilledTrashBag" then "FilledTrashBag" else "TrashBag"
		local ok = self:TryAddEquipment(player, targetId)
		return ok
	end
	local ok = self:TryAddEquipment(player, itemId)
	return ok
end

function InventoryService:ClearCarriedItem(player: Player)
	local state = inventories[player]
	if not state or #state.Slots == 0 then
		return
	end
	if state.Slots[state.ActiveSlot] then
		self:RemoveEquipmentAtSlot(player, state.ActiveSlot)
	end
end

local function findTargetTrashSlotForRead(state: PlayerInventoryState): number?
	local activeId = state.Slots[state.ActiveSlot]
	if isTrashBagId(activeId) then
		return state.ActiveSlot
	end
	for i, eqId in ipairs(state.Slots) do
		if eqId == "FilledTrashBag" then
			return i
		end
	end
	for i, eqId in ipairs(state.Slots) do
		if eqId == "TrashBag" then
			return i
		end
	end
	return nil
end

local function findStorableTrashSlot(state: PlayerInventoryState): (number?, string)
	local activeId = state.Slots[state.ActiveSlot]
	if activeId == "TrashBag" then
		return state.ActiveSlot, "Empty"
	elseif activeId == "FilledTrashBag" and (state.SlotBagCounts[state.ActiveSlot] or 0) < Constants.MaxTrashBagItems then
		return state.ActiveSlot, "Partial"
	end
	local hasAnyBag = isTrashBagId(activeId)
	for i, eqId in ipairs(state.Slots) do
		if eqId == "FilledTrashBag" then
			hasAnyBag = true
			if (state.SlotBagCounts[i] or 0) < Constants.MaxTrashBagItems then
				return i, "Partial"
			end
		end
	end
	for i, eqId in ipairs(state.Slots) do
		if eqId == "TrashBag" then
			return i, "Empty"
		end
	end
	if hasAnyBag then
		return nil, "TrashBagFull"
	end
	return nil, "NeedTrashBag"
end

function InventoryService:CanStoreTrashItem(player: Player): (boolean, string)
	local state = inventories[player]
	if not state then
		return false, "NoInventory"
	end
	local slotIdx, reason = findStorableTrashSlot(state)
	return slotIdx ~= nil, reason
end

function InventoryService:TryStoreTrashItem(player: Player): (boolean, number, string)
	local state = inventories[player]
	if not state then
		return false, 0, "NoInventory"
	end
	local slotIdx, reason = findStorableTrashSlot(state)
	if not slotIdx then
		return false, self:GetTrashBagCount(player), reason
	end
	state.ActiveSlot = slotIdx
	if state.Slots[slotIdx] == "TrashBag" then
		state.Slots[slotIdx] = "FilledTrashBag"
		state.SlotBagCounts[slotIdx] = 1
	else
		state.SlotBagCounts[slotIdx] = math.clamp((state.SlotBagCounts[slotIdx] or 0) + 1, 1, Constants.MaxTrashBagItems)
	end
	lastThirdPersonItem[player] = nil
	syncPlayerAttributes(player, state)
	return true, state.SlotBagCounts[slotIdx], "Stored"
end

function InventoryService:RemoveAllFilledTrashBags(player: Player): number
	local state = inventories[player]
	if not state then
		return 0
	end
	local removed = 0
	for i = #state.Slots, 1, -1 do
		if state.Slots[i] == "FilledTrashBag" then
			if self:RemoveEquipmentAtSlot(player, i) then
				removed += 1
			end
		end
	end
	if removed > 0 then
		self:RefreshTeamCapPrompts()
	end
	return removed
end

function InventoryService:GetTrashBagCount(player: Player): number
	local state = inventories[player]
	if not state then
		return 0
	end
	local idx = findTargetTrashSlotForRead(state)
	return if idx then (state.SlotBagCounts[idx] or 0) else 0
end

function InventoryService:SetTrashBagCount(player: Player, count: number)
	local state = inventories[player]
	if not state then
		return
	end
	local idx = findTargetTrashSlotForRead(state)
	if idx then
		state.SlotBagCounts[idx] = math.clamp(math.floor(count), 0, Constants.MaxTrashBagItems)
	end
	syncPlayerAttributes(player, state)
end

function InventoryService:AddTrashBagItem(player: Player): number
	local _, count = self:TryStoreTrashItem(player)
	return count
end

function InventoryService:HasBroomAndTrashBag(player: Player): boolean
	return self:HasEquipment(player, "Broom")
		and (self:HasEquipment(player, "TrashBag") or self:HasEquipment(player, "FilledTrashBag"))
end

function InventoryService:GetBasketItems(player: Player): { BasketProductEntry }
	local state = inventories[player]
	return if state then table.clone(state.BasketItems) else {}
end

function InventoryService:SetBasketItems(player: Player, items: { BasketProductEntry })
	local state = inventories[player]
	if not state then
		return
	end
	table.clear(state.BasketItems)
	for i = 1, math.min(Constants.MaxBasketItems, #items) do
		table.insert(state.BasketItems, items[i])
	end
	syncPlayerAttributes(player, state)
end

function InventoryService:AddProductToBasket(player: Player, entry: BasketProductEntry): (boolean, string)
	local state = inventories[player]
	if not state or not self:HasEquipment(player, "ShoppingBasket") then
		return false, "NeedBasket"
	end
	if #state.BasketItems >= Constants.MaxBasketItems then
		return false, "BasketFull"
	end
	table.insert(state.BasketItems, {
		ProductId = entry.ProductId,
		ProductNameKey = entry.ProductNameKey,
		TemplateName = entry.TemplateName,
		PriceBaht = entry.PriceBaht,
		SourceFixture = entry.SourceFixture,
	})
	self:SelectEquipment(player, "ShoppingBasket")
	syncPlayerAttributes(player, state)
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
		CueId = "SfxBasketPick",
		Pitch = 1.0,
	})
	return true, "Added"
end

function InventoryService:PopLastBasketItem(player: Player): (boolean, string)
	local state = inventories[player]
	if not state or #state.BasketItems == 0 then
		return false, "BasketEmpty"
	end
	local removed = table.remove(state.BasketItems)
	syncPlayerAttributes(player, state)
	if removed then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "equip.basket_cleared",
			item = i18n.Translate(removed.ProductNameKey),
			Severity = "Info",
		})
	end
	return true, "Popped"
end

-- docs/13 D: F with the basket puts the newest item taken from the shelf you're standing at back on that shelf.
-- Anywhere else nothing comes out; a hint says to take it back to its own shelf.
function InventoryService:PutBackBasketItem(player: Player): (boolean, string)
	local state = inventories[player]
	if not state or #state.BasketItems == 0 then
		return false, "BasketEmpty"
	end
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if not root or not root:IsA("BasePart") then
		return false, "NoCharacter"
	end
	for i = #state.BasketItems, 1, -1 do
		local entry = state.BasketItems[i]
		local src = entry.SourceFixture
		if src and storeDutyService and storeDutyService.IsNearFixture and storeDutyService:IsNearFixture(src, root.Position, 5) then
			table.remove(state.BasketItems, i)
			if storeDutyService.RestoreShelfProduct then
				storeDutyService:RestoreShelfProduct(src)
			end
			syncPlayerAttributes(player, state)
			Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
				CueId = "SfxShelfRestock",
				Pitch = 1.14,
				MaxDuration = 0.36,
			})
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = "equip.basket_put_back",
				item = i18n.Translate(entry.ProductNameKey),
				Severity = "Info",
			})
			return true, "PutBack"
		end
	end
	local newest = state.BasketItems[#state.BasketItems]
	Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
		MessageKey = "equip.basket_put_back_where",
		item = i18n.Translate(newest.ProductNameKey),
		Severity = "Info",
	})
	return false, "NotAtSourceShelf"
end

function InventoryService:ConsumeMatchingBasketItems(player: Player, requiredProductIds: { string }): (boolean, { string })
	local state = inventories[player]
	if not state or not self:HasEquipment(player, "ShoppingBasket") then
		return false, requiredProductIds
	end
	local remainingIndices: { [number]: boolean } = {}
	local consumedIndices: { number } = {}
	local missingIds: { string } = {}
	for _, reqId in ipairs(requiredProductIds) do
		local foundIdx: number? = nil
		for i, entry in ipairs(state.BasketItems) do
			if not remainingIndices[i] and entry.ProductId == reqId then
				foundIdx = i
				remainingIndices[i] = true
				table.insert(consumedIndices, i)
				break
			end
		end
		if not foundIdx then
			table.insert(missingIds, reqId)
		end
	end
	if #missingIds > 0 then
		return false, missingIds
	end
	table.sort(consumedIndices, function(a, b) return a > b end)
	for _, idx in ipairs(consumedIndices) do
		table.remove(state.BasketItems, idx)
	end
	syncPlayerAttributes(player, state)
	return true, {}
end

function InventoryService:SetMealTemplate(player: Player, templateName: string?)
	local state = inventories[player]
	if not state then
		return
	end
	state.MealTemplateName = if templateName and templateName ~= "" then templateName else nil
	lastThirdPersonItem[player] = nil
	syncPlayerAttributes(player, state)
end

function InventoryService:GetMealTemplate(player: Player): string?
	local state = inventories[player]
	return if state then state.MealTemplateName else nil
end

local function computeModelWorldBounds(model: Model): (Vector3, Vector3)
	local minX, minY, minZ = math.huge, math.huge, math.huge
	local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			local cf = desc.CFrame
			local hx, hy, hz = desc.Size.X * 0.5, desc.Size.Y * 0.5, desc.Size.Z * 0.5
			for _, sx in ipairs({ -1, 1 }) do
				for _, sy in ipairs({ -1, 1 }) do
					for _, sz in ipairs({ -1, 1 }) do
						local p = cf:PointToWorldSpace(Vector3.new(hx * sx, hy * sy, hz * sz))
						minX = math.min(minX, p.X)
						minY = math.min(minY, p.Y)
						minZ = math.min(minZ, p.Z)
						maxX = math.max(maxX, p.X)
						maxY = math.max(maxY, p.Y)
						maxZ = math.max(maxZ, p.Z)
					end
				end
			end
		end
	end
	if minX == math.huge then
		return Vector3.zero, Vector3.zero
	end
	return Vector3.new(minX, minY, minZ), Vector3.new(maxX, maxY, maxZ)
end

local function isCountertopPart(part: BasePart): boolean
	return part:GetAttribute("CountertopSurface") == true
		or string.find(part.Name, "QuartzTop", 1, true) ~= nil
		or part.Name == "TrayBase"
end

local function shouldSkipDropSurfacePart(part: BasePart): boolean
	if part.Transparency >= 0.95 then
		return true
	end
	if string.find(part.Name, "Collider", 1, true) ~= nil and not isCountertopPart(part) then
		return true
	end
	if string.find(part.Name, "PromptPay", 1, true) ~= nil
		or string.find(part.Name, "Scanner", 1, true) ~= nil
		or string.find(part.Name, "NFC_", 1, true) ~= nil
		or string.find(part.Name, "QRFoot", 1, true) ~= nil
		or string.find(part.Name, "POSBody", 1, true) ~= nil
		or string.find(part.Name, "CashDrawer", 1, true) ~= nil
		or string.find(part.Name, "ClerkTouchScreen", 1, true) ~= nil
		or string.find(part.Name, "SneezeGuard", 1, true) ~= nil
	then
		return true
	end
	return false
end

local function raycastDropSpot(originPos: Vector3, flatDir: Vector3, maxDist: number, excludeList: { Instance }): (Vector3, number)
	-- Check full-height obstacles (walls, shelves, freezers, SneezeGuard) above counter level (~4.15)
	-- so waist-high counters/hutches allow placing items cleanly on top of them.
	local chestRay = RaycastParams.new()
	chestRay.FilterType = Enum.RaycastFilterType.Exclude
	chestRay.RespectCanCollide = true
	chestRay.FilterDescendantsInstances = excludeList
	local chestOrigin = Vector3.new(originPos.X, math.max(4.15, originPos.Y + 1.1), originPos.Z)
	local chestHit = Workspace:Raycast(chestOrigin, flatDir * maxDist, chestRay)
	local safeDist = if chestHit then math.max(0.45, chestHit.Distance - 0.75) else maxDist
	local targetXZ = originPos + flatDir * safeDist

	local downExcl = table.clone(excludeList)
	local downRay = RaycastParams.new()
	downRay.FilterType = Enum.RaycastFilterType.Exclude
	downRay.IgnoreWater = true

	-- Cast downward from just under overhead screens/door headers so countertops (3.55, 2.90) are always hit cleanly
	local startY = math.clamp(originPos.Y + 1.85, 4.45, 5.15)
	local curY = startY
	local hitSurfaceY: number? = nil
	for _ = 1, 8 do
		downRay.FilterDescendantsInstances = downExcl
		local downHit = Workspace:Raycast(Vector3.new(targetXZ.X, curY, targetXZ.Z), Vector3.new(0, -14, 0), downRay)
		if not downHit or not downHit.Instance then
			break
		end
		local part = downHit.Instance
		if not shouldSkipDropSurfacePart(part) and (part.CanCollide or isCountertopPart(part)) then
			hitSurfaceY = downHit.Position.Y
			break
		end
		table.insert(downExcl, part)
		curY = downHit.Position.Y - 0.02
	end

	-- Fallback: if standing far enough in front of a thick wall/shelf collider below chest height, keep waist safety offset
	if not hitSurfaceY then
		local waistHit = Workspace:Raycast(originPos, flatDir * safeDist, chestRay)
		if waistHit then
			local pulledDist = math.max(0.45, waistHit.Distance - 0.75)
			targetXZ = originPos + flatDir * pulledDist
			local pulledDown = Workspace:Raycast(Vector3.new(targetXZ.X, startY, targetXZ.Z), Vector3.new(0, -14, 0), chestRay)
			if pulledDown then
				hitSurfaceY = pulledDown.Position.Y
			end
		end
	end

	local floorY = hitSurfaceY or math.max(0.04, originPos.Y - 3.0)
	return Vector3.new(targetXZ.X, floorY, targetXZ.Z), floorY
end

local function configureWorldDropPrompt(
	container: Model,
	anchorPart: BasePart,
	equipId: string,
	def: EquipmentConfig.EquipmentDef,
	floorY: number,
	worldHeight: number,
	minV: Vector3,
	maxV: Vector3,
	isPersonalOwned: boolean,
	ownerDisplayName: string,
	savedTrashCount: number?,
	savedBasketItems: { BasketProductEntry }?,
	dropOrigin: string?
)
	local promptPoint = Instance.new("Attachment")
	promptPoint.Name = Constants.Attachments.PromptPoint
	promptPoint.Parent = anchorPart
	promptPoint.WorldPosition = Vector3.new(
		(minV.X + maxV.X) * 0.5,
		math.max(floorY + worldHeight + 0.45, floorY + 1.35),
		(minV.Z + maxV.Z) * 0.5
	)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "PickupDropPrompt"
	local itemRef = "@" .. def.DisplayNameKey
	local objKey = if isPersonalOwned then "obj.owned_by" else "obj.dropped_item"
	local objArgs: { [string]: string | number }? = if isPersonalOwned then { owner = ownerDisplayName } else nil
	local crateZoneId = if equipId == "StockCrate" then tostring(container:GetAttribute(Constants.Attributes.StockCrateZoneId) or "") else ""
	local crateZoneDef = if crateZoneId ~= "" then ProductsConfig.ByZoneId[crateZoneId] else nil
	if isPersonalOwned then
		PromptMeta.Apply(prompt, "prompt.take_owned", objKey, { item = itemRef, owner = ownerDisplayName }, objArgs)
	elseif dropOrigin == "Store" then
		PromptMeta.Apply(prompt, "prompt.pickup_item", objKey, { item = itemRef }, nil)
	elseif equipId == "StockCrate" and crateZoneDef then
		PromptMeta.Apply(prompt, "prompt.pick_crate_zone", objKey, { zone = "@" .. crateZoneDef.ZoneNameKey }, objArgs)
	elseif equipId == "FilledTrashBag" and savedTrashCount and savedTrashCount > 0 then
		PromptMeta.Apply(prompt, "prompt.take_bag_count", objKey, { count = savedTrashCount, max = Constants.MaxTrashBagItems }, objArgs)
	elseif equipId == "ShoppingBasket" and savedBasketItems and #savedBasketItems > 0 then
		PromptMeta.Apply(prompt, "prompt.take_basket_count", objKey, { count = #savedBasketItems, max = Constants.MaxBasketItems }, objArgs)
	elseif equipId == "ColdMeal" or equipId == "HotMeal" then
		PromptMeta.Apply(prompt, "prompt.dropped_meal", objKey, nil, objArgs)
	else
		PromptMeta.Apply(prompt, "prompt.pick_equip", objKey, { item = itemRef }, objArgs)
	end
	prompt.MaxActivationDistance = 10
	prompt.HoldDuration = 0
	prompt.RequiresLineOfSight = false
	prompt.Parent = promptPoint

	prompt.Triggered:Connect(function(pickPlayer: Player)
		if not container or not container.Parent then
			return
		end
		if strikeService and not strikeService:IsAlive(pickPlayer) then
			return
		end
		local ownerId = tonumber(container:GetAttribute(Constants.Attributes.OwnerUserId))
		if ownerId and pickPlayer.UserId ~= ownerId then
			local ownerName = tostring(container:GetAttribute(Constants.Attributes.OwnerDisplayName) or "")
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(pickPlayer, {
				MessageKey = "equip.not_owner",
				owner = ownerName,
				Severity = "Warning",
			})
			return
		end

		local attrOrigin = tostring(container:GetAttribute(Constants.Attributes.DropOrigin) or "")
		local isShopDrop = (attrOrigin == "Shop") or (container:GetAttribute(Constants.Attributes.DroppedShopPersonal) == true)
		local isStoreDrop = (not isShopDrop) and (attrOrigin == "Store" or isSharedStoreTool(equipId))
		if equipId == "Flashlight" and isStoreDrop then
			local pickerState = inventories[pickPlayer]
			if pickerState and (pickerState.HasProFlashlight or hasPersonalShopFlashlightDrop(pickPlayer.UserId)) then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(pickPlayer, {
					MessageKey = "equip.already_has_shop_flashlight",
					Severity = "Warning",
				})
				return
			end
		end

		-- Dropped microwave meal: if player is holding TrashBag / FilledTrashBag, bag it as trash!
		if equipId == "ColdMeal" or equipId == "HotMeal" then
			local hasAnyBag = InventoryService:HasEquipment(pickPlayer, "TrashBag")
				or InventoryService:HasEquipment(pickPlayer, "FilledTrashBag")
			if hasAnyBag then
				local canStore, storeReason = InventoryService:CanStoreTrashItem(pickPlayer)
				if not canStore then
					if storeReason == "TrashBagFull" then
						Remotes.GetEvent("Shift", "RuleAlert"):FireClient(pickPlayer, {
							MessageKey = "equip.trash_bag_full",
							count = tostring(InventoryService:GetTrashBagCount(pickPlayer)),
							max = tostring(Constants.MaxTrashBagItems),
							Severity = "Warning",
						})
					end
					return
				end
				local storedOk, nextCount = InventoryService:TryStoreTrashItem(pickPlayer)
				if not storedOk then
					return
				end
				local mealRid = tostring(container:GetAttribute(Constants.Attributes.MealRuntimeId) or "")
				if storeDutyService and storeDutyService.OnDroppedMealDisposed then
					storeDutyService:OnDroppedMealDisposed(mealRid)
				end
				Remotes.GetEvent("Shift", "AudioCue"):FireClient(pickPlayer, {
					CueId = "SfxTrashRustle",
					Pitch = 1.0,
				})
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(pickPlayer, {
					MessageKey = "meal.dropped_bagged",
					count = tostring(nextCount),
					max = tostring(Constants.MaxTrashBagItems),
					Severity = "Info",
				})
				if container and container.Parent then
					container:Destroy()
				end
				return
			end
		end

		local droppedCount = if equipId == "FilledTrashBag"
			then tonumber(container:GetAttribute(Constants.Attributes.TrashBagCount)) or 1
			else nil
		local droppedCrateZone = if equipId == "StockCrate"
			then tostring(container:GetAttribute(Constants.Attributes.StockCrateZoneId) or "")
			else nil
		local pickupOrigin: string? = if isShopDrop then "Shop" elseif isStoreDrop then "Store" else nil
		local ok, reason = InventoryService:TryAddEquipment(pickPlayer, equipId, droppedCount, droppedCrateZone, pickupOrigin)
		if ok then
			if isStoreDrop and isSharedStoreTool(equipId) then
				sharedPool[equipId] = { Holder = pickPlayer, DropModel = nil }
				broadcastEquipmentStandSync()
			end
			if equipId == "ShoppingBasket" then
				local rawJson = tostring(container:GetAttribute(Constants.Attributes.BasketItemsJson) or "")
				if rawJson ~= "" then
					local decOk, dec = pcall(function()
						return HttpService:JSONDecode(rawJson)
					end)
					if decOk and type(dec) == "table" then
						InventoryService:SetBasketItems(pickPlayer, dec :: { BasketProductEntry })
					end
				end
			elseif equipId == "ColdMeal" or equipId == "HotMeal" then
				local tplAttr = tostring(container:GetAttribute(Constants.Attributes.MealTemplateName) or "")
				if tplAttr ~= "" then
					InventoryService:SetMealTemplate(pickPlayer, tplAttr)
				end
				local mealRid = tostring(container:GetAttribute(Constants.Attributes.MealRuntimeId) or "")
				if storeDutyService and storeDutyService.OnMealReclaimed and mealRid ~= "" then
					storeDutyService:OnMealReclaimed(pickPlayer, mealRid)
				end
			end
			if container and container.Parent then
				container:Destroy()
			end
		elseif reason == "SlotsFull" then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(pickPlayer, {
				MessageKey = "equip.slots_full",
				Severity = "Warning",
			})
		elseif reason == "AlreadyHolding" then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(pickPlayer, {
				MessageKey = "equip.already_holding",
				item = equipId,
				Severity = "Info",
			})
		end
	end)
end

local cleaningCornerSlotCounter = 0

local function getCleaningCornerSpot(slotIdx: number?): (Vector3, number)
	local idx = slotIdx or ((cleaningCornerSlotCounter % 4) + 1)
	if not slotIdx then
		cleaningCornerSlotCounter += 1
	end
	local b = Constants.CleaningCornerBounds
	-- Stage bags neatly inside Cleaning Room's East trash staging bay (clear of mop sink and doorway)
	local x = math.clamp(-25.4 + ((idx - 1) % 2) * 1.15, b.MinX + 1.0, b.MaxX - 1.0)
	local z = math.clamp(45.2 + (math.floor((idx - 1) / 2) % 2) * 1.45, b.MinZ + 1.0, b.MaxZ - 1.0)
	local ray = RaycastParams.new()
	ray.FilterType = Enum.RaycastFilterType.Exclude
	ray.RespectCanCollide = true
	local dropped = Workspace:FindFirstChild("DroppedEquipment")
	if dropped then
		ray.FilterDescendantsInstances = { dropped }
	end
	local hit = Workspace:Raycast(Vector3.new(x, 6, z), Vector3.new(0, -12, 0), ray)
	local floorY = if hit then hit.Position.Y else 0.0
	return Vector3.new(x, floorY, z), floorY
end

function InventoryService:RelocateFilledBagToCleaningCorner(container: Model, slotIdx: number?)
	container:SetAttribute("FloorRuleBreachAt", nil)
	local spot, floorY = getCleaningCornerSpot(slotIdx)
	local basePos = Vector3.new(spot.X, floorY + 2.0, spot.Z)
	container:PivotTo(CFrame.new(basePos) * CFrame.Angles(0, math.random() * math.pi * 2, 0))
	local minV, maxV = computeModelWorldBounds(container)
	local worldHeight = maxV.Y - minV.Y
	container:PivotTo(container:GetPivot() + Vector3.new(0, (floorY + 0.03) - minV.Y, 0))
	local minAfter, maxAfter = computeModelWorldBounds(container)
	local promptPoint = container:FindFirstChild(Constants.Attachments.PromptPoint, true)
	if promptPoint and promptPoint:IsA("Attachment") then
		promptPoint.WorldPosition = Vector3.new(
			(minAfter.X + maxAfter.X) * 0.5,
			math.max(floorY + worldHeight + 0.45, floorY + 1.35),
			(minAfter.Z + maxAfter.Z) * 0.5
		)
	end
end

function InventoryService:SpawnFilledBagAtCleaningCorner(slotIdx: number, trashCount: number)
	local def = EquipmentConfig.Get("FilledTrashBag")
	if not def then
		return
	end
	local count = math.clamp(math.floor(trashCount), 1, Constants.MaxTrashBagItems)
	local spot, floorY = getCleaningCornerSpot(slotIdx)
	local container: Model = cloneEquipmentTemplate(def.TemplateName) or Instance.new("Model")
	container.Name = `Dropped_FilledTrashBag_{slotIdx}_{math.floor(os.clock() * 100)}`
	disableTemplateLights(container)

	local anchorPart: BasePart? = container.PrimaryPart or container:FindFirstChildWhichIsA("BasePart", true)
	if not anchorPart then
		local box = Instance.new("Part")
		box.Name = "Body"
		box.Size = def.DropSize
		box.Color = def.ColorAccent
		box.Material = Enum.Material.SmoothPlastic
		box.Parent = container
		anchorPart = box
		container.PrimaryPart = box
	end
	assert(anchorPart, "FilledTrashBag drop missing anchor part")

	for _, desc in ipairs(container:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = true
			desc.CanCollide = false
			desc.CanQuery = false
		end
	end
	container:SetAttribute(Constants.Attributes.EquipmentId, "FilledTrashBag")
	container:SetAttribute(Constants.Attributes.TrashBagCount, count)

	local basePos = Vector3.new(spot.X, floorY + 2.0, spot.Z)
	container:PivotTo(CFrame.new(basePos) * CFrame.Angles(0, math.random() * math.pi * 2, 0))
	local minV, maxV = computeModelWorldBounds(container)
	local worldHeight = maxV.Y - minV.Y
	container:PivotTo(container:GetPivot() + Vector3.new(0, (floorY + 0.03) - minV.Y, 0))
	container.Parent = getDroppedFolder()

	local minAfter, maxAfter = computeModelWorldBounds(container)
	configureWorldDropPrompt(container, anchorPart, "FilledTrashBag", def, floorY, worldHeight, minAfter, maxAfter, false, "", count, nil)
end

local function spawnWorldDrop(
	player: Player,
	equipId: string,
	savedTrashCount: number?,
	savedBasketItems: { BasketProductEntry }?,
	isPersistentShop: boolean?,
	savedMealTemplate: string?,
	savedMealRuntimeId: string?,
	savedCrateZoneId: string?,
	dropOrigin: string?
)
	local def = EquipmentConfig.Get(equipId)
	if not def then
		return
	end
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	if not root then
		return
	end

	local lookHoriz = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	local flatDir = if lookHoriz.Magnitude > 0.05 then lookHoriz.Unit else Vector3.new(0, 0, -1)
	local excl: { Instance } = { char }
	local existingDropped = Workspace:FindFirstChild("DroppedEquipment")
	if existingDropped then
		table.insert(excl, existingDropped)
	end
	local dropOriginPos = Vector3.new(root.Position.X, math.max(1.0, root.Position.Y), root.Position.Z)
	local dropFloorPos, floorY = raycastDropSpot(dropOriginPos, flatDir, 2.6, excl)

	local tplToUse = if (equipId == "ColdMeal" or equipId == "HotMeal") and savedMealTemplate and savedMealTemplate ~= ""
		then savedMealTemplate
		else def.TemplateName
	local container: Model = cloneEquipmentTemplate(tplToUse) or Instance.new("Model")
	container.Name = `Dropped_{equipId}_{math.floor(os.clock() * 100)}`
	disableTemplateLights(container)

	local anchorPart: BasePart? = container.PrimaryPart or container:FindFirstChildWhichIsA("BasePart", true)
	if not anchorPart then
		local box = Instance.new("Part")
		box.Name = "Body"
		box.Size = def.DropSize
		box.Color = def.ColorAccent
		box.Material = Enum.Material.SmoothPlastic
		box.Parent = container
		anchorPart = box
		container.PrimaryPart = box
	end
	assert(anchorPart, "World drop missing anchor part")

	for _, desc in ipairs(container:GetDescendants()) do
		if desc:IsA("BasePart") then
			desc.Anchored = true
			desc.CanCollide = false
			desc.CanQuery = false
		end
	end

	local isPersonalOwned = (dropOrigin == "Shop") or (equipId == "EnergyDrink")
	if isPersonalOwned then
		container:SetAttribute(Constants.Attributes.OwnerUserId, player.UserId)
		container:SetAttribute(Constants.Attributes.OwnerDisplayName, player.DisplayName)
	end
	if dropOrigin == "Store" or dropOrigin == "Shop" then
		container:SetAttribute(Constants.Attributes.DropOrigin, dropOrigin)
	end
	if dropOrigin == "Shop" then
		container:SetAttribute(Constants.Attributes.DroppedShopPersonal, true)
	end
	if isPersistentShop or equipId == "EnergyDrink" or equipId == "ShoppingBasket" then
		container:SetAttribute(Constants.Attributes.PersistentShopDrop, true)
	end
	if equipId == "FilledTrashBag" and savedTrashCount and savedTrashCount > 0 then
		container:SetAttribute(Constants.Attributes.TrashBagCount, savedTrashCount)
	end
	local basketJson = ""
	if equipId == "ShoppingBasket" and savedBasketItems and #savedBasketItems > 0 then
		basketJson = HttpService:JSONEncode(savedBasketItems)
		container:SetAttribute(Constants.Attributes.BasketItemsJson, basketJson)
	end
	if (equipId == "ColdMeal" or equipId == "HotMeal") then
		if savedMealTemplate and savedMealTemplate ~= "" then
			container:SetAttribute(Constants.Attributes.MealTemplateName, savedMealTemplate)
		end
		if savedMealRuntimeId and savedMealRuntimeId ~= "" then
			container:SetAttribute(Constants.Attributes.MealRuntimeId, savedMealRuntimeId)
		end
	end
	if equipId == "StockCrate" and savedCrateZoneId and savedCrateZoneId ~= "" then
		container:SetAttribute(Constants.Attributes.StockCrateZoneId, savedCrateZoneId)
	end
	container:SetAttribute(Constants.Attributes.EquipmentId, equipId)
	-- docs/13 C: a crate or an empty bag left on the floor expires (frees its team slot); filled bags stay
	if equipId == "StockCrate" or equipId == "TrashBag" then
		container:SetAttribute(CAP_DROP_EXPIRES_ATTR, os.clock() + Constants.TeamItemCap.FloorExpireSeconds)
	end
	-- Leaving trash bags, broom, or mop on the floor outside safe Cleaning/Restroom zones for >20s gives a Rule 2 strike
	if equipId == "TrashBag" or equipId == "FilledTrashBag" or equipId == "Broom" or equipId == "Mop" then
		container:SetAttribute("DropperUserId", player.UserId)
		local safeOk, safeZoneKind = isSafeCleaningDrop(equipId, dropFloorPos)
		local inActiveShift = shiftStateService ~= nil
			and shiftStateService:GetPhase() == "ActiveShift"
			and shiftStateService:GetMode() == "shift"
		if not safeOk then
			container:SetAttribute("FloorRuleBreachAt", os.clock() + Constants.CleaningToolFloorMaxSeconds)
			if inActiveShift then
				Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
					MessageKey = "equip.dropped_unsafe_timer",
					sec = tostring(Constants.CleaningToolFloorMaxSeconds),
					Severity = "Warning",
				})
			end
		elseif inActiveShift then
			Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
				MessageKey = if safeZoneKind == "RestroomTrashCorner"
					then "equip.dropped_safe_restroom_trash"
					else "equip.dropped_safe_cleaning",
				Severity = "Info",
			})
		end
	end

	-- Orient elongated tools horizontally & seat true world-AABB bottom cleanly above floorY (never sink)
	local yaw = math.random() * math.pi * 2
	local basePos = Vector3.new(dropFloorPos.X, floorY + 2.0, dropFloorPos.Z)
	container:PivotTo(CFrame.new(basePos) * CFrame.Angles(0, yaw, 0))
	if equipId == "Mop" or equipId == "Broom" then
		local candidates = {
			CFrame.Angles(0, yaw, 0),
			CFrame.Angles(0, yaw, 0) * CFrame.Angles(math.rad(90), 0, 0),
			CFrame.Angles(0, yaw, 0) * CFrame.Angles(0, 0, math.rad(90)),
		}
		local bestRot = candidates[1]
		local bestHeight = math.huge
		for _, rot in ipairs(candidates) do
			container:PivotTo(CFrame.new(basePos) * rot)
			local mn, mx = computeModelWorldBounds(container)
			local h = mx.Y - mn.Y
			if h < bestHeight then
				bestHeight = h
				bestRot = rot
			end
		end
		container:PivotTo(CFrame.new(basePos) * bestRot)
	end
	local minV, maxV = computeModelWorldBounds(container)
	local worldHeight = maxV.Y - minV.Y
	container:PivotTo(container:GetPivot() + Vector3.new(0, (floorY + 0.03) - minV.Y, 0))
	if equipId == "StockCrate" and savedCrateZoneId and savedCrateZoneId ~= "" then
		StockCrateSticker.ApplyToCrateModel(container, savedCrateZoneId)
	end

	if isPersonalOwned then
		local ownerTag = Instance.new("BillboardGui")
		ownerTag.Name = "OwnerTagGui"
		ownerTag.Size = UDim2.fromOffset(130, 26)
		ownerTag.StudsOffset = Vector3.new(0, 1.0, 0)
		ownerTag.MaxDistance = 16
		ownerTag.AlwaysOnTop = false
		ownerTag.Parent = anchorPart
		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.BackgroundColor3 = Color3.fromRGB(16, 14, 18)
		lbl.BackgroundTransparency = 0.25
		lbl.TextColor3 = Color3.fromRGB(240, 224, 182)
		lbl.Font = Enum.Font.SpecialElite
		lbl.TextSize = 13
		lbl.Text = i18n.Translate("equip.owner_world_tag", { owner = player.DisplayName })
		lbl.Parent = ownerTag
		local lc = Instance.new("UICorner")
		lc.CornerRadius = UDim.new(0, 4)
		lc.Parent = lbl
	end

	local minAfter, maxAfter = computeModelWorldBounds(container)
	configureWorldDropPrompt(
		container,
		anchorPart,
		equipId,
		def,
		floorY,
		worldHeight,
		minAfter,
		maxAfter,
		isPersonalOwned,
		player.DisplayName,
		savedTrashCount,
		savedBasketItems,
		dropOrigin
	)
	container.Parent = getDroppedFolder()
	if dropOrigin == "Store" and isSharedStoreTool(equipId) then
		sharedPool[equipId] = { Holder = nil, DropModel = container }
		broadcastEquipmentStandSync()
	end
end

function InventoryService:DropActiveItem(player: Player): (boolean, string)
	local state = inventories[player]
	if not state or #state.Slots == 0 then
		return false, "NotCarrying"
	end
	local activeIdx = state.ActiveSlot
	local activeId = state.Slots[activeIdx]
	if not activeId then
		return false, "NotCarrying"
	end
	local activeDef = EquipmentConfig.Get(activeId)
	if activeDef and not activeDef.Droppable then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "meal.cannot_drop",
			Severity = "Warning",
		})
		return false, "NotDroppable"
	end
	local char = player.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if not root or not root:IsA("BasePart") then
		return false, "NoCharacter"
	end
	local activeOrigin = state.SlotOrigins[activeIdx] or ""
	local isShopFlashlight = (activeId == "Flashlight") and (activeOrigin == "Shop" or state.HasProFlashlight)
	local isSharedStore = isSharedStoreTool(activeId) and not isShopFlashlight
	local dropOrigin: string? = if isShopFlashlight then "Shop" elseif isSharedStore then "Store" else nil

	local savedTrashCount = state.SlotBagCounts[activeIdx] or 0
	local savedBasketItems = table.clone(state.BasketItems)
	local savedMealTemplate = state.MealTemplateName
	local savedCrateZoneId = state.StockCrateZoneId
	local savedMealRuntimeId = if (activeId == "ColdMeal" or activeId == "HotMeal") and storeDutyService and storeDutyService.OnMealDropped
		then storeDutyService:OnMealDropped(player, activeId)
		else nil
	local isPersist = isShopFlashlight
		or (activeId == "EnergyDrink" and state.BoughtEnergyDrink)
	local removed = self:RemoveEquipmentAtSlot(player, activeIdx)
	if not removed then
		return false, "DropFailed"
	end
	spawnWorldDrop(player, activeId, savedTrashCount, savedBasketItems, isPersist, savedMealTemplate, savedMealRuntimeId, savedCrateZoneId, dropOrigin)
	fireItemAudio(player, activeId, "Drop")
	return true, "Dropped"
end

function InventoryService:DropHeavyItem(player: Player): (boolean, string)
	return self:DropActiveItem(player)
end

function InventoryService:ToggleFlashlight(player: Player): (boolean, string)
	local state = inventories[player]
	if not state then
		return false, "NoInventory"
	end
	if state.Slots[state.ActiveSlot] ~= "Flashlight" then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "equip.need_flashlight",
			Severity = "Warning",
		})
		return false, "NeedFlashlight"
	end
	state.FlashlightOn = not state.FlashlightOn
	syncPlayerAttributes(player, state)
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
		CueId = "SfxSwitchClick",
		Pitch = if state.FlashlightOn then 1.15 else 0.92,
	})
	return true, if state.FlashlightOn then "FlashlightOn" else "FlashlightOff"
end

function InventoryService:ToggleGlasses(player: Player): boolean
	local state = inventories[player]
	if not state or (strikeService and not strikeService:IsAlive(player)) then
		return false
	end
	if not self:HasEquipment(player, "AnomalyGlasses") then
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "equip.need_glasses",
			Severity = "Warning",
		})
		return false
	end
	if os.clock() < state.GlassesCooldownUntil then
		return false
	end
	state.GlassesOn = not state.GlassesOn
	syncPlayerAttributes(player, state)
	if ruleEngineService then
		ruleEngineService:SetPlayerWearingGlasses(player, state.GlassesOn)
	end
	Remotes.GetEvent("Shift", "GlassesToggle"):FireClient(player, state.GlassesOn)
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
		CueId = "SfxGlassesToggle",
		Pitch = if state.GlassesOn then 1.08 else 0.86,
	})
	Remotes.GetEvent("Shift", "ActionAnim"):FireClient(player, {
		AnimId = "GlassesToggle",
		Duration = 0.45,
		ItemId = "AnomalyGlasses",
	})
	return true
end

function InventoryService:ForceRemoveGlasses(player: Player)
	local state = inventories[player]
	if not state then
		return
	end
	state.GlassesOn = false
	state.GlassesCooldownUntil = os.clock() + 4.0
	syncPlayerAttributes(player, state)
	if ruleEngineService then
		ruleEngineService:SetPlayerWearingGlasses(player, false)
	end
	Remotes.GetEvent("Shift", "GlassesToggle"):FireClient(player, false)
end

-- docs/17: a pocket energy drink. Drinking again resets the timer; the boosts don't stack.
function InventoryService:ApplyEnergyBoost(player: Player, seconds: number)
	local state = inventories[player]
	if not state then
		return
	end
	state.EnergyBoostUntil = os.clock() + seconds
	syncPlayerAttributes(player, state)
end

function InventoryService:UseItem(player: Player, itemId: string): (boolean, string)
	local state = inventories[player]
	if not state then
		return false, "NoInventory"
	end
	if itemId == "Flashlight" or itemId == "Flashlight_Standard" or itemId == "Flashlight_Pro" then
		return self:ToggleFlashlight(player)
	elseif itemId == "AnomalyGlasses" then
		local ok = self:ToggleGlasses(player)
		return ok, if state.GlassesOn then "GlassesOn" else "GlassesOff"
	elseif itemId == "EnergyDrink" then
		if state.EnergyDrinkCharges <= 0 then
			return false, "NoCharges"
		end
		state.EnergyDrinkCharges -= 1
		state.EnergyBoostUntil = os.clock() + 20
		if state.EnergyDrinkCharges <= 0 then
			self:RemoveEquipment(player, "EnergyDrink")
		else
			syncPlayerAttributes(player, state)
		end
		Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
			CueId = "SfxSprayWater",
			Pitch = 1.35,
			MaxDuration = 0.55,
		})
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "equip.energy_boost_active",
			Severity = "Info",
		})
		return true, "EnergyUsed"
	end
	if not self:HasEquipment(player, itemId) then
		return false, "ItemNotEquipped"
	end
	self:SelectEquipment(player, itemId)
	return true, "Selected"
end

return InventoryService
