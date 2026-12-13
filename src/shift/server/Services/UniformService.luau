--!strict
--[[
	Moon Mart — Player Avatar + Staff Uniform Locker Service
	Preserves each player's own Roblox avatar (Head, Face, Hair, Skin Tone, Accessories, Pants)
	while letting players change into Moon Mart's prepared uniform at the Employee Room locker.
	The uniform is the user's sculpted polo + name tag (ServerStorage.AssetTemplates.StaffUniform, built from
	model/items/shirt by model/_pipeline/characters/build_staff_uniform.py): each piece is welded to the R6 body part
	named by its WeldTo attribute at its RestOffset (R15: stretched over UpperTorso + LowerTorso and the upper arms),
	and the name card shows the player's DisplayName. The avatar's own shirt and layered tops come off meanwhile.
	Optional Roblox Shirt/Pants AssetIds (ServerStorage.AssetTemplates or Constants.Uniform) still apply; rigs the
	uniform can't fit fall back to the old box vest + nameplate.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)
local PromptMeta = require(Shared.Network.PromptMeta)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)

type ServiceRegistry = Types.ServiceRegistry

local UniformService = {
	Name = "UniformService",
}

type SavedAppearance = {
	HadShirt: boolean,
	ShirtTemplate: string,
	HadShirtGraphic: boolean,
	Graphic: string,
	HadPants: boolean,
	PantsTemplate: string,
	HiddenShirt: Shirt?, -- the avatar's own shirt, taken off while the sculpted (short-sleeved) polo is worn
	HiddenTops: { Accessory }?, -- R15 layered-clothing tops, taken off for the same reason (they'd poke through)
}

local LAYERED_TOP_TYPES: { [Enum.AccessoryType]: boolean } = {
	[Enum.AccessoryType.Shirt] = true,
	[Enum.AccessoryType.TShirt] = true,
	[Enum.AccessoryType.Jacket] = true,
	[Enum.AccessoryType.Sweater] = true,
}

local strikeService: any = nil
local wearingUniform: { [Player]: boolean } = {}
local savedAppearances: { [Model]: SavedAppearance } = {}
local lastLockerUseClock: { [Player]: number } = {}
local lockerPrompts: { [ProximityPrompt]: boolean } = {}

local function resolveUniformTemplates(): (string, string)
	local shirtId = Constants.Uniform.ShirtTemplate
	local pantsId = Constants.Uniform.PantsTemplate

	local templates = ServerStorage:FindFirstChild("AssetTemplates")
	if templates then
		local shirtObj = templates:FindFirstChild("MoonMartUniformShirt")
		if shirtObj and shirtObj:IsA("Shirt") and shirtObj.ShirtTemplate ~= "" then
			shirtId = shirtObj.ShirtTemplate
		end
		local pantsObj = templates:FindFirstChild("MoonMartUniformPants")
		if pantsObj and pantsObj:IsA("Pants") and pantsObj.PantsTemplate ~= "" then
			pantsId = pantsObj.PantsTemplate
		end
	end

	return shirtId, pantsId
end

local function makeVestPart(name: string, size: Vector3, color: Color3, material: Enum.Material, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = material
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Massless = true
	part.Anchored = false
	part.Parent = parent
	return part
end

local function weldParts(part0: BasePart, part1: BasePart)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = part0
	weld.Part1 = part1
	weld.Parent = part1
end

local SCULPTED_UNIFORM_NAME = "MoonMartStaffUniform"

local function removeVestFromCharacter(char: Model)
	for _, name in ipairs({ "MoonMartUniformVest", SCULPTED_UNIFORM_NAME }) do
		local existing = char:FindFirstChild(name)
		if existing then
			existing:Destroy()
		end
	end
end

local function getSculptedUniformTemplate(): Model?
	local templates = ServerStorage:FindFirstChild("AssetTemplates")
	local template = if templates then templates:FindFirstChild(Constants.Uniform.TemplateName) else nil
	return if template and template:IsA("Model") then template else nil
end

-- The template is sculpted for the standard R6 body: Torso 2x2x1, arms 1x2x1 (RestOffset is relative to these).
local R6_PART_SIZE: { [string]: Vector3 } = {
	Torso = Vector3.new(2, 2, 1),
	["Left Arm"] = Vector3.new(1, 2, 1),
	["Right Arm"] = Vector3.new(1, 2, 1),
}
local R15_UPPER_ARM: { [string]: string } = { ["Left Arm"] = "LeftUpperArm", ["Right Arm"] = "RightUpperArm" }
-- On R15 the sleeve (the top half of an R6 arm) covers this share of the upper arm, from the shoulder down
local R15_SLEEVE_SHARE = 0.9

type UniformFit = { Target: BasePart, Centre: Vector3, Size: Vector3 }

-- Where the R6 body part a piece was sculpted on sits on this rig: the part to weld to, plus the box (centre and
-- size, in that part's space) that stands in for the R6 part. R6: the part itself. R15: UpperTorso + LowerTorso for
-- the Torso; for an arm, a box whose top half is the upper arm, so the sleeve sits on it from the shoulder down.
local function resolveUniformFit(char: Model, weldTo: string): UniformFit?
	local direct = char:FindFirstChild(weldTo)
	if direct and direct:IsA("BasePart") then
		return { Target = direct, Centre = Vector3.zero, Size = direct.Size }
	end
	if weldTo == "Torso" then
		local upper = char:FindFirstChild("UpperTorso")
		if not (upper and upper:IsA("BasePart")) then
			return nil
		end
		-- Sizes plus the waist's vertical offset only: the animated waist twist must not widen the box
		local u = upper.Size
		local top, bottom = u.Y / 2, -u.Y / 2
		local width, depth = u.X, u.Z
		local lower = char:FindFirstChild("LowerTorso")
		if lower and lower:IsA("BasePart") then
			local l = lower.Size
			bottom = math.min(bottom, upper.CFrame:PointToObjectSpace(lower.Position).Y - l.Y / 2)
			width, depth = math.max(width, l.X), math.max(depth, l.Z)
		end
		return { Target = upper, Centre = Vector3.new(0, (top + bottom) / 2, 0), Size = Vector3.new(width, top - bottom, depth) }
	end
	local upperArmName = R15_UPPER_ARM[weldTo]
	local upperArm = if upperArmName then char:FindFirstChild(upperArmName) else nil
	if upperArm and upperArm:IsA("BasePart") then
		local s = upperArm.Size
		local armHeight = 2 * R15_SLEEVE_SHARE * s.Y
		return { Target = upperArm, Centre = Vector3.new(0, s.Y / 2 - armHeight / 2, 0), Size = Vector3.new(s.X, armHeight, s.Z) }
	end
	return nil
end

-- Welds the sculpted polo + name tag onto an R6 or R15 rig, stretched to its body part sizes (the name tag keeps its
-- proportions). Returns false (and adds nothing) when the template is missing or the rig lacks a body part a piece
-- needs, so the caller can fall back to the box vest.
local function attachSculptedUniform(char: Model, nameText: string): boolean
	local template = getSculptedUniformTemplate()
	if not template then
		return false
	end
	local plan: { { Piece: BasePart, Target: BasePart, Offset: CFrame, Size: Vector3 } } = {}
	-- The name tag pieces scale uniformly about the plate's centre, so the card and "M" stay on the plate
	local plate = template:FindFirstChild("NameTag_Plate")
	local plateOffset = if plate then plate:GetAttribute("RestOffset") else nil
	local tagCentre = if typeof(plateOffset) == "CFrame" then plateOffset.Position else Vector3.zero
	for _, piece in ipairs(template:GetChildren()) do
		if piece:IsA("BasePart") then
			local weldTo = piece:GetAttribute("WeldTo")
			local restOffset = piece:GetAttribute("RestOffset")
			local r6Size = if typeof(weldTo) == "string" then R6_PART_SIZE[weldTo] else nil
			local fit = if typeof(weldTo) == "string" and r6Size then resolveUniformFit(char, weldTo) else nil
			if not (fit and r6Size) then
				return false
			end
			local scale = fit.Size / r6Size
			local offset = if typeof(restOffset) == "CFrame" then restOffset else CFrame.identity
			local size = piece.Size * scale
			local position = fit.Centre + offset.Position * scale
			if piece.Name:sub(1, 7) == "NameTag" then
				local s = math.min(scale.X, scale.Y)
				size = piece.Size * s
				position = fit.Centre + tagCentre * scale + (offset.Position - tagCentre) * s
			end
			table.insert(plan, {
				Piece = piece,
				Target = fit.Target,
				Offset = CFrame.new(position) * offset.Rotation,
				Size = size,
			})
		end
	end
	if #plan == 0 then
		return false
	end

	removeVestFromCharacter(char)
	local holder = Instance.new("Model")
	holder.Name = SCULPTED_UNIFORM_NAME
	holder.Parent = char
	for _, entry in ipairs(plan) do
		local part = entry.Piece:Clone()
		part.Anchored = false
		part.Size = entry.Size
		part.CFrame = entry.Target.CFrame * entry.Offset
		part.Parent = holder
		weldParts(entry.Target, part)
	end
	local label = holder:FindFirstChild("NameText", true)
	if label and label:IsA("TextLabel") then
		label.Text = nameText
	end
	return true
end

local function attach3DStaffVest(char: Model, player: Player, addSleeves: boolean)
	removeVestFromCharacter(char)

	local upperTorso = char:FindFirstChild("UpperTorso")
	local r6Torso = char:FindFirstChild("Torso")
	local torso: BasePart? = if upperTorso and upperTorso:IsA("BasePart")
		then upperTorso
		elseif r6Torso and r6Torso:IsA("BasePart") then r6Torso
		else nil
	if not torso then
		return
	end

	local vestModel = Instance.new("Model")
	vestModel.Name = "MoonMartUniformVest"
	vestModel.Parent = char

	local tSize = torso.Size
	local tCF = torso.CFrame
	local vestColor = Constants.Uniform.VestColor
	local trimColor = Constants.Uniform.TrimColor

	-- Main navy staff vest/apron overlay dynamically fitted to R15 UpperTorso or R6 Torso
	local vestBody = makeVestPart(
		"VestBody",
		Vector3.new(tSize.X + 0.08, tSize.Y + 0.04, tSize.Z + 0.08),
		vestColor,
		Enum.Material.SmoothPlastic,
		vestModel
	)
	vestBody.CFrame = tCF
	weldParts(torso, vestBody)

	-- Golden chest trim bar across upper front (-Z is Front in Roblox part space)
	local trimStrip = makeVestPart(
		"GoldTrim",
		Vector3.new(tSize.X + 0.1, 0.12, 0.05),
		trimColor,
		Enum.Material.SmoothPlastic,
		vestModel
	)
	trimStrip.CFrame = tCF * CFrame.new(0, tSize.Y * 0.18, -(tSize.Z * 0.5 + 0.045))
	weldParts(torso, trimStrip)

	-- Staff chest pocket & printed Moon Mart nameplate
	local badge = makeVestPart("StaffBadge", Vector3.new(0.68, 0.34, 0.04), Color3.fromRGB(246, 242, 228), Enum.Material.SmoothPlastic, vestModel)
	badge.CFrame = tCF * CFrame.new(-tSize.X * 0.24, tSize.Y * 0.25, -(tSize.Z * 0.5 + 0.065))
	weldParts(torso, badge)

	local badgeBorder = makeVestPart("BadgeTrim", Vector3.new(0.72, 0.38, 0.02), trimColor, Enum.Material.SmoothPlastic, vestModel)
	badgeBorder.CFrame = tCF * CFrame.new(-tSize.X * 0.24, tSize.Y * 0.25, -(tSize.Z * 0.5 + 0.055))
	weldParts(torso, badgeBorder)

	local sg = Instance.new("SurfaceGui")
	sg.Name = "StaffNameplateGui"
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 120
	sg.Parent = badge

	local badgeLbl = Instance.new("TextLabel")
	badgeLbl.Size = UDim2.fromScale(1, 1)
	badgeLbl.BackgroundTransparency = 1
	badgeLbl.Font = Enum.Font.GothamBold
	badgeLbl.TextScaled = true
	badgeLbl.TextColor3 = vestColor
	badgeLbl.Text = `{Constants.Uniform.BadgeText}\n{player.DisplayName}`
	badgeLbl.Parent = sg

	-- Back label ("MOON MART")
	local backPatch = makeVestPart("BackPatch", Vector3.new(tSize.X * 0.78, 0.38, 0.03), vestColor, Enum.Material.SmoothPlastic, vestModel)
	backPatch.CFrame = tCF * CFrame.new(0, tSize.Y * 0.16, tSize.Z * 0.5 + 0.05)
	weldParts(torso, backPatch)

	local backSg = Instance.new("SurfaceGui")
	backSg.Name = "BackPrintGui"
	backSg.Face = Enum.NormalId.Back
	backSg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	backSg.PixelsPerStud = 90
	backSg.Parent = backPatch

	local backLbl = Instance.new("TextLabel")
	backLbl.Size = UDim2.fromScale(1, 1)
	backLbl.BackgroundTransparency = 1
	backLbl.Font = Enum.Font.GothamBold
	backLbl.TextScaled = true
	backLbl.TextColor3 = trimColor
	backLbl.Text = "MOON MART"
	backLbl.Parent = backSg

	-- Add crisp navy uniform short-sleeve bands if no custom Classic Shirt AssetId was provided
	if addSleeves then
		for _, armPair in ipairs({
			{ "LeftUpperArm", "Left Arm" },
			{ "RightUpperArm", "Right Arm" },
		}) do
			local armInst = char:FindFirstChild(armPair[1]) or char:FindFirstChild(armPair[2])
			if armInst and armInst:IsA("BasePart") then
				local aSize = armInst.Size
				local sleeve = makeVestPart(
					`Sleeve_{armInst.Name}`,
					Vector3.new(aSize.X + 0.07, aSize.Y * 0.56, aSize.Z + 0.07),
					vestColor,
					Enum.Material.SmoothPlastic,
					vestModel
				)
				sleeve.CFrame = armInst.CFrame * CFrame.new(0, aSize.Y * 0.2, 0)
				weldParts(armInst, sleeve)
			end
		end
	end
end

local function snapshotAppearance(char: Model)
	if savedAppearances[char] ~= nil then
		return
	end
	local shirt = char:FindFirstChildOfClass("Shirt")
	local graphic = char:FindFirstChildOfClass("ShirtGraphic")
	local pants = char:FindFirstChildOfClass("Pants")
	savedAppearances[char] = {
		HadShirt = shirt ~= nil,
		ShirtTemplate = if shirt then shirt.ShirtTemplate else "",
		HadShirtGraphic = graphic ~= nil,
		Graphic = if graphic then graphic.Graphic else "",
		HadPants = pants ~= nil,
		PantsTemplate = if pants then pants.PantsTemplate else "",
	}
	char.AncestryChanged:Connect(function(_, parent)
		if not parent then
			savedAppearances[char] = nil
		end
	end)
end

local function applyUniformToCharacter(player: Player, char: Model)
	snapshotAppearance(char)

	local shirtId, pantsId = resolveUniformTemplates()
	if shirtId ~= "" then
		local shirt = char:FindFirstChildOfClass("Shirt")
		if not shirt then
			shirt = Instance.new("Shirt")
			assert(shirt, "Failed to create Shirt")
			shirt.Name = "MoonMartUniformShirt"
			shirt.Parent = char
		end
		shirt.ShirtTemplate = shirtId
	end

	if Constants.Uniform.RemovePlayerShirtGraphic then
		local graphic = char:FindFirstChildOfClass("ShirtGraphic")
		if graphic then
			graphic.Graphic = ""
		end
	end

	if pantsId ~= "" then
		local pants = char:FindFirstChildOfClass("Pants")
		if not pants then
			pants = Instance.new("Pants")
			assert(pants, "Failed to create Pants")
			pants.Name = "MoonMartUniformPants"
			pants.Parent = char
		end
		pants.PantsTemplate = pantsId
	end

	if attachSculptedUniform(char, player.DisplayName) then
		if shirtId == "" and Constants.Uniform.HidePlayerShirt then
			-- Take the avatar's shirt off (put back by restoreAppearanceOnCharacter). Removing it, rather than blanking
			-- its template, also makes EquipmentViewController rebuild the first-person arms (bare forearms).
			local shirt = char:FindFirstChildOfClass("Shirt")
			local snap = savedAppearances[char]
			if shirt and snap then
				snap.HiddenShirt = shirt
				shirt.Parent = nil
			end
			if snap then
				local tops = snap.HiddenTops or {}
				for _, acc in ipairs(char:GetChildren()) do
					if acc:IsA("Accessory") and LAYERED_TOP_TYPES[acc.AccessoryType] then
						table.insert(tops, acc)
						acc.Parent = nil
					end
				end
				snap.HiddenTops = tops
			end
		end
	else
		attach3DStaffVest(char, player, shirtId == "")
	end
end

local function restoreAppearanceOnCharacter(char: Model)
	removeVestFromCharacter(char)
	local snap = savedAppearances[char]
	if not snap then
		return
	end

	local hiddenShirt = snap.HiddenShirt
	snap.HiddenShirt = nil
	if hiddenShirt and not char:FindFirstChildOfClass("Shirt") then
		hiddenShirt.Parent = char
	end
	local hiddenTops = snap.HiddenTops
	snap.HiddenTops = nil
	for _, acc in ipairs(hiddenTops or {}) do
		acc.Parent = char
	end

	local shirt = char:FindFirstChildOfClass("Shirt")
	if snap.HadShirt then
		if shirt then
			shirt.ShirtTemplate = snap.ShirtTemplate
		end
	elseif shirt and shirt.Name == "MoonMartUniformShirt" then
		shirt:Destroy()
	end

	local graphic = char:FindFirstChildOfClass("ShirtGraphic")
	if graphic and snap.HadShirtGraphic then
		graphic.Graphic = snap.Graphic
	end

	local pants = char:FindFirstChildOfClass("Pants")
	if snap.HadPants then
		if pants then
			pants.PantsTemplate = snap.PantsTemplate
		end
	elseif pants and pants.Name == "MoonMartUniformPants" then
		pants:Destroy()
	end
end

function UniformService:Init(registry: ServiceRegistry)
	strikeService = registry.StrikeService
end

function UniformService:Start()
	for _, locker in ipairs(CollectionService:GetTagged(Constants.Tags.UniformLocker)) do
		self:BindLocker(locker)
	end
	CollectionService:GetInstanceAddedSignal(Constants.Tags.UniformLocker):Connect(function(locker: Instance)
		self:BindLocker(locker)
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		self:CleanupPlayer(player)
	end)
end

function UniformService:BindLocker(inst: Instance)
	for _, d in ipairs(inst:GetDescendants()) do
		if d:IsA("BasePart") and not d.CanCollide then
			d.CanQuery = false
		end
	end

	local promptParent: Instance? = inst:FindFirstChild(Constants.Attachments.PromptPoint, true)
	if not promptParent then
		if inst:IsA("BasePart") then
			promptParent = inst
		elseif inst:IsA("Model") then
			promptParent = inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart")
		end
	end
	if not promptParent then
		return
	end
	if promptParent:IsA("Attachment") and inst:IsDescendantOf(workspace) then
		local att = promptParent :: Attachment
		if att.WorldPosition.X < -36.0 then
			att.WorldPosition = Vector3.new(-35.15, 3.85, att.WorldPosition.Z)
		end
	end

	local prompt = promptParent:FindFirstChildOfClass("ProximityPrompt")
	if not prompt then
		prompt = Instance.new("ProximityPrompt")
		assert(prompt, "Failed to create UniformLocker ProximityPrompt")
		prompt.RequiresLineOfSight = true
		prompt.Parent = promptParent
	end
	prompt.RequiresLineOfSight = true
	PromptMeta.Apply(prompt, "uniform.prompt_put_on", "uniform.object_name")
	prompt.MaxActivationDistance = 10
	prompt.HoldDuration = 0
	prompt.Enabled = true

	if lockerPrompts[prompt] then
		return
	end
	lockerPrompts[prompt] = true
	prompt.Triggered:Connect(function(player: Player)
		if strikeService and not strikeService:IsAlive(player) then
			return
		end
		if wearingUniform[player] then
			return
		end
		local now = os.clock()
		if lastLockerUseClock[player] and (now - lastLockerUseClock[player]) < 0.6 then
			return
		end
		lastLockerUseClock[player] = now

		self:ApplyUniform(player)
	end)
end

function UniformService:RegisterPlayer(player: Player)
	wearingUniform[player] = false
	player:SetAttribute(Constants.Attributes.WearingUniform, false)

	player.CharacterAdded:Connect(function(char: Model)
		task.defer(function()
			if player.Parent and wearingUniform[player] then
				applyUniformToCharacter(player, char)
			end
		end)
	end)
end

function UniformService:ApplyUniform(player: Player)
	wearingUniform[player] = true
	player:SetAttribute(Constants.Attributes.WearingUniform, true)
	if player.Character then
		applyUniformToCharacter(player, player.Character)
	end
	Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
		CueId = "SfxUniformEquip",
		Pitch = 1.0,
		Volume = 0.72,
	})
	Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
		MessageKey = "alert.uniform_equipped",
		Severity = "Info",
	})
end

function UniformService:RemoveUniform(player: Player, silent: boolean?)
	wearingUniform[player] = false
	player:SetAttribute(Constants.Attributes.WearingUniform, false)
	if player.Character then
		restoreAppearanceOnCharacter(player.Character)
	end
	if not silent then
		Remotes.GetEvent("Shift", "AudioCue"):FireClient(player, {
			CueId = "SfxUniformEquip",
			Pitch = 0.90,
			Volume = 0.55,
		})
		Remotes.GetEvent("Shift", "RuleAlert"):FireClient(player, {
			MessageKey = "alert.uniform_removed",
			Severity = "Info",
		})
	end
end

function UniformService:ResetForNewShift(_isContinuation: boolean?)
	for _, player in ipairs(Players:GetPlayers()) do
		if wearingUniform[player] or player:GetAttribute(Constants.Attributes.WearingUniform) == true then
			self:RemoveUniform(player, true)
		else
			wearingUniform[player] = false
			player:SetAttribute(Constants.Attributes.WearingUniform, false)
		end
	end
end

function UniformService:IsWearingUniform(player: Player): boolean
	return wearingUniform[player] == true
end

function UniformService:CleanupPlayer(player: Player)
	wearingUniform[player] = nil
	lastLockerUseClock[player] = nil
end

return UniformService
