--!strict
--[[
	Moon Mart — Shared Category Shipping Sticker Builder for Stockroom Crates
	Applies realistic convenience-store category shipping labels onto the TOP and SIDES
	of both Stockroom rack boxes (Parts) and held/dropped StockCrate models (MeshParts),
	preserving the original crate geometry while making every category readable at a glance.
]]

local ProductsConfig = require(script.Parent.Config.ProductsConfig)

export type StickerMeta = {
	ZoneId: string,
	Code: string,
	LabelTh: string,
	LabelEn: string,
	Accent: Color3,
}

local STICKER_BY_ZONE: { [string]: StickerMeta } = {
	Snacks = {
		ZoneId = "Snacks",
		Code = "STK-01",
		LabelTh = "ขนมขบเคี้ยว",
		LabelEn = "SNACKS",
		Accent = Color3.fromRGB(235, 132, 34),
	},
	Bakery = {
		ZoneId = "Bakery",
		Code = "STK-02",
		LabelTh = "ขนมปัง",
		LabelEn = "BAKERY",
		Accent = Color3.fromRGB(218, 168, 78),
	},
	BottledWater = {
		ZoneId = "BottledWater",
		Code = "STK-03",
		LabelTh = "น้ำดื่ม",
		LabelEn = "WATER",
		Accent = Color3.fromRGB(56, 152, 224),
	},
	InstantNoodles = {
		ZoneId = "InstantNoodles",
		Code = "STK-04",
		LabelTh = "บะหมี่กึ่งฯ",
		LabelEn = "NOODLES",
		Accent = Color3.fromRGB(214, 58, 52),
	},
	DailyEssentials = {
		ZoneId = "DailyEssentials",
		Code = "STK-05",
		LabelTh = "ของใช้ประจำวัน",
		LabelEn = "ESSENTIALS",
		Accent = Color3.fromRGB(72, 168, 152),
	},
	ReadyMeals = {
		ZoneId = "ReadyMeals",
		Code = "STK-06",
		LabelTh = "อาหารอุ่นร้อน",
		LabelEn = "HOT FOOD",
		Accent = Color3.fromRGB(196, 68, 42),
	},
}

local StockCrateSticker = {}

function StockCrateSticker.GetMeta(zoneId: string?): StickerMeta?
	if not zoneId or zoneId == "" then
		return nil
	end
	local direct = STICKER_BY_ZONE[zoneId]
	if direct then
		return direct
	end
	local zoneDef = ProductsConfig.ByZoneId[zoneId]
	if not zoneDef then
		return nil
	end
	return {
		ZoneId = zoneDef.ZoneId,
		Code = "STK",
		LabelTh = zoneDef.ZoneSignShortTh,
		LabelEn = zoneDef.ZoneSignShortEn,
		Accent = zoneDef.AccentColor,
	}
end

local function buildStickerSurfaceGui(parent: BasePart, face: Enum.NormalId, meta: StickerMeta, isCompact: boolean, fillFace: boolean)
	local guiName = `CategorySticker_{face.Name}`
	local old = parent:FindFirstChild(guiName)
	if old then
		old:Destroy()
	end

	local sg = Instance.new("SurfaceGui")
	sg.Name = guiName
	sg.Face = face
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = if isCompact then 140 else 110
	sg.LightInfluence = 0.88
	sg.Brightness = 1.0
	sg.AlwaysOnTop = false
	sg.ClipsDescendants = true
	sg.Parent = parent

	-- Thermal paper shipping label card (leaves cardboard visible around the sticker when fillFace == false)
	local card = Instance.new("Frame")
	card.Name = "LabelCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = if fillFace then UDim2.fromScale(1, 1) else UDim2.fromScale(0.66, 0.58)
	card.BackgroundColor3 = Color3.fromRGB(244, 240, 228)
	card.BorderSizePixel = 0
	card.Parent = sg

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.06, 0)
	corner.Parent = card

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(34, 32, 30)
	stroke.Thickness = 2
	stroke.Transparency = 0.25
	stroke.Parent = card

	-- Top color-coded category strip
	local header = Instance.new("Frame")
	header.Name = "ColorBand"
	header.Size = UDim2.fromScale(1, 0.30)
	header.BackgroundColor3 = meta.Accent
	header.BorderSizePixel = 0
	header.Parent = card

	local hCorner = Instance.new("UICorner")
	hCorner.CornerRadius = UDim.new(0.10, 0)
	hCorner.Parent = header

	local codeLbl = Instance.new("TextLabel")
	codeLbl.Name = "Code"
	codeLbl.Size = UDim2.fromScale(0.92, 0.82)
	codeLbl.Position = UDim2.fromScale(0.04, 0.09)
	codeLbl.BackgroundTransparency = 1
	codeLbl.Font = Enum.Font.Code
	codeLbl.TextColor3 = Color3.fromRGB(252, 250, 246)
	codeLbl.TextScaled = true
	codeLbl.TextXAlignment = Enum.TextXAlignment.Left
	codeLbl.Text = `MOON MART  |  {meta.Code}`
	codeLbl.Parent = header

	-- Primary Thai category title
	local thLbl = Instance.new("TextLabel")
	thLbl.Name = "LabelTh"
	thLbl.Position = UDim2.fromScale(0.06, 0.34)
	thLbl.Size = UDim2.fromScale(0.88, 0.30)
	thLbl.BackgroundTransparency = 1
	thLbl.Font = Enum.Font.GothamBlack
	thLbl.TextColor3 = Color3.fromRGB(24, 24, 26)
	thLbl.TextScaled = true
	thLbl.Text = meta.LabelTh
	thLbl.Parent = card

	-- Secondary English subtitle
	local enLbl = Instance.new("TextLabel")
	enLbl.Name = "LabelEn"
	enLbl.Position = UDim2.fromScale(0.06, 0.63)
	enLbl.Size = UDim2.fromScale(0.88, 0.16)
	enLbl.BackgroundTransparency = 1
	enLbl.Font = Enum.Font.GothamBold
	enLbl.TextColor3 = Color3.fromRGB(78, 76, 72)
	enLbl.TextScaled = true
	enLbl.Text = meta.LabelEn
	enLbl.Parent = card

	-- Bottom shipping barcode bars
	local barStrip = Instance.new("Frame")
	barStrip.Name = "Barcode"
	barStrip.Position = UDim2.fromScale(0.08, 0.82)
	barStrip.Size = UDim2.fromScale(0.84, 0.13)
	barStrip.BackgroundTransparency = 1
	barStrip.Parent = card

	local widths = { 0.04, 0.02, 0.06, 0.02, 0.03, 0.05, 0.02, 0.04, 0.06, 0.02, 0.03, 0.05, 0.02, 0.04 }
	local x = 0.02
	for i, w in ipairs(widths) do
		local bar = Instance.new("Frame")
		bar.Size = UDim2.fromScale(w, 1)
		bar.Position = UDim2.fromScale(x, 0)
		bar.BackgroundColor3 = Color3.fromRGB(26, 26, 28)
		bar.BorderSizePixel = 0
		bar.Parent = barStrip
		x += w + (if i % 3 == 0 then 0.04 else 0.022)
		if x > 0.94 then
			break
		end
	end
end

-- Applies flush SurfaceGui stickers directly onto a rectangular box Part (top + all 4 sides)
function StockCrateSticker.ApplyToBoxPart(part: BasePart, zoneId: string?)
	local meta = StockCrateSticker.GetMeta(zoneId)
	if not meta then
		return
	end
	for _, face in ipairs({
		Enum.NormalId.Top,
		Enum.NormalId.Front,
		Enum.NormalId.Back,
		Enum.NormalId.Left,
		Enum.NormalId.Right,
	}) do
		buildStickerSurfaceGui(part, face, meta, false, false)
	end
end

-- Applies thin welded/anchored sticker plates onto the Top + 4 Sides of a held/dropped StockCrate Model (MeshPart-safe!)
function StockCrateSticker.ApplyToCrateModel(crateModel: Model, zoneId: string?, weldTo: BasePart?)
	-- Clean previous stickers first
	for _, ch in ipairs(crateModel:GetChildren()) do
		if ch.Name == "CrateCategoryStickers" then
			ch:Destroy()
		end
	end
	local meta = StockCrateSticker.GetMeta(zoneId)
	if not meta then
		return
	end

	-- Prefer the visible MeshPart (Realistic_StockCrate) so sticker plates sit right on the visible box surface
	local host: BasePart? = nil
	local realistic = crateModel:FindFirstChild("Realistic_StockCrate", true)
	if realistic and realistic:IsA("BasePart") then
		host = realistic
	else
		for _, d in ipairs(crateModel:GetDescendants()) do
			if d:IsA("BasePart") and d.Transparency < 0.95 then
				host = d
				break
			end
		end
	end
	if not host then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = "CrateCategoryStickers"
	folder.Parent = crateModel

	local sz = host.Size
	local cf = host.CFrame
	local minDim = math.min(sz.X, sz.Y, sz.Z)
	local thick = math.clamp(minDim * 0.006, 0.004, 0.012)
	local eps = thick * 0.5 + 0.002
	local sideYOffset = sz.Y * 0.03
	local isAnchored = host.Anchored and (weldTo == nil)

	local specs = {
		{ Name = "Sticker_Top", Face = Enum.NormalId.Top, Size = Vector3.new(sz.Z * 0.52, thick, sz.X * 0.56), Offset = CFrame.new(0, sz.Y * 0.5 + eps, 0) * CFrame.Angles(0, math.rad(-90), 0) },
		{ Name = "Sticker_Front", Face = Enum.NormalId.Front, Size = Vector3.new(sz.X * 0.58, sz.Y * 0.44, thick), Offset = CFrame.new(0, sideYOffset, -(sz.Z * 0.5 + eps)) },
		{ Name = "Sticker_Back", Face = Enum.NormalId.Back, Size = Vector3.new(sz.X * 0.58, sz.Y * 0.44, thick), Offset = CFrame.new(0, sideYOffset, sz.Z * 0.5 + eps) },
		{ Name = "Sticker_Left", Face = Enum.NormalId.Left, Size = Vector3.new(thick, sz.Y * 0.44, sz.Z * 0.58), Offset = CFrame.new(-(sz.X * 0.5 + eps), sideYOffset, 0) },
		{ Name = "Sticker_Right", Face = Enum.NormalId.Right, Size = Vector3.new(thick, sz.Y * 0.44, sz.Z * 0.58), Offset = CFrame.new(sz.X * 0.5 + eps, sideYOffset, 0) },
	}

	local targetWeld = weldTo or (if not isAnchored then host else nil)
	for _, sp in ipairs(specs) do
		local plate = Instance.new("Part")
		plate.Name = sp.Name
		plate.Size = sp.Size
		plate.CFrame = cf * sp.Offset
		plate.Color = Color3.fromRGB(244, 240, 228)
		plate.Material = Enum.Material.SmoothPlastic
		plate.Anchored = isAnchored
		plate.CanCollide = false
		plate.CanQuery = false
		plate.CanTouch = false
		plate.CastShadow = false
		plate.Massless = true
		plate.Parent = folder

		buildStickerSurfaceGui(plate, sp.Face, meta, true, true)

		if targetWeld then
			local w = Instance.new("WeldConstraint")
			w.Part0 = targetWeld
			w.Part1 = plate
			w.Parent = plate
		end
	end
end

return StockCrateSticker
