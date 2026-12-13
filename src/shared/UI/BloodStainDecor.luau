--!strict
--[[
	Moon Mart — Procedural Dried-Blood Stain & Drip Decorator
	Builds lightweight layered crimson/rust blotches, thin edge gravity drips,
	and dried smear streaks tucked behind text/borders to reinforce analog horror UI.
]]

local BloodStainDecor = {}

local COAGULATED_RUST = Color3.fromRGB(74, 10, 15)
local OXIDE_CRIMSON = Color3.fromRGB(138, 21, 30)

export type CornerName = "TopLeft" | "TopRight" | "BottomLeft" | "BottomRight"

export type DripSpec = {
	XScale: number,
	XOffset: number?,
	Length: number,
	Width: number?,
	Transparency: number?,
}

local function makeCornerCircle(parent: GuiObject)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = parent
end

local function makeFadeGradient(parent: GuiObject, rotation: number, startTrans: number)
	local grad = Instance.new("UIGradient")
	grad.Rotation = rotation
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, startTrans),
		NumberSequenceKeypoint.new(0.55, math.min(1, startTrans + 0.22)),
		NumberSequenceKeypoint.new(1, 1),
	})
	grad.Parent = parent
end

function BloodStainDecor.AddCornerSmudge(
	parent: GuiObject,
	corner: CornerName,
	scale: number?,
	zIndex: number?,
	baseTransparency: number?
): Folder
	local folder = Instance.new("Folder")
	folder.Name = `BloodStain_{corner}`
	folder.Parent = parent

	local s = scale or 1
	local z = zIndex or (parent.ZIndex + 1)
	local alpha = math.clamp(baseTransparency or 0.48, 0.15, 0.9)

	local anchorX = if corner == "TopLeft" or corner == "BottomLeft" then 0 else 1
	local anchorY = if corner == "TopLeft" or corner == "TopRight" then 0 else 1
	local signX = if anchorX == 0 then 1 else -1
	local signY = if anchorY == 0 then 1 else -1

	-- Primary soft blotch tucked into the corner
	local main = Instance.new("Frame")
	main.Name = "SmudgeCore"
	main.AnchorPoint = Vector2.new(0.5, 0.5)
	main.Position = UDim2.new(anchorX, signX * math.round(14 * s), anchorY, signY * math.round(12 * s))
	main.Size = UDim2.fromOffset(math.round(48 * s), math.round(34 * s))
	main.Rotation = if corner == "TopLeft" or corner == "BottomRight" then -22 else 22
	main.BackgroundColor3 = COAGULATED_RUST
	main.BackgroundTransparency = alpha
	main.BorderSizePixel = 0
	main.ZIndex = z
	main.Parent = folder
	makeCornerCircle(main)

	local grad = Instance.new("UIGradient")
	grad.Rotation = if corner == "TopLeft" then 45 elseif corner == "TopRight" then 135 elseif corner == "BottomRight" then 225 else 315
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.55, 0.45),
		NumberSequenceKeypoint.new(1, 1),
	})
	grad.Parent = main

	-- Overlapping outer crimson halo
	local halo = Instance.new("Frame")
	halo.Name = "SmudgeHalo"
	halo.AnchorPoint = Vector2.new(0.5, 0.5)
	halo.Position = UDim2.new(anchorX, signX * math.round(24 * s), anchorY, signY * math.round(9 * s))
	halo.Size = UDim2.fromOffset(math.round(32 * s), math.round(22 * s))
	halo.Rotation = if corner == "TopLeft" or corner == "BottomRight" then 14 else -14
	halo.BackgroundColor3 = OXIDE_CRIMSON
	halo.BackgroundTransparency = math.min(0.95, alpha + 0.14)
	halo.BorderSizePixel = 0
	halo.ZIndex = z
	halo.Parent = folder
	makeCornerCircle(halo)

	-- Tiny satellite dried-blood droplets
	local dots = {
		{ x = 36, y = 18, sz = 5 },
		{ x = 22, y = 29, sz = 4 },
		{ x = 44, y = 7, sz = 3 },
	}
	for idx, dotSpec in ipairs(dots) do
		local dot = Instance.new("Frame")
		dot.Name = `SpatterDot_{idx}`
		dot.AnchorPoint = Vector2.new(0.5, 0.5)
		dot.Position = UDim2.new(anchorX, signX * math.round(dotSpec.x * s), anchorY, signY * math.round(dotSpec.y * s))
		local px = math.max(2, math.round(dotSpec.sz * s))
		dot.Size = UDim2.fromOffset(px, px)
		dot.BackgroundColor3 = if idx == 2 then COAGULATED_RUST else OXIDE_CRIMSON
		dot.BackgroundTransparency = math.min(0.92, alpha + 0.08)
		dot.BorderSizePixel = 0
		dot.ZIndex = z
		dot.Parent = folder
		makeCornerCircle(dot)
	end

	return folder
end

function BloodStainDecor.AddEdgeDrips(
	parent: GuiObject,
	specs: { DripSpec },
	topOffset: number?,
	zIndex: number?
): Folder
	local folder = Instance.new("Folder")
	folder.Name = "BloodDrips_Top"
	folder.Parent = parent

	local yTop = topOffset or 0
	local z = zIndex or (parent.ZIndex + 2)

	for idx, spec in ipairs(specs) do
		local width = spec.Width or 3
		local length = spec.Length
		local alpha = math.clamp(spec.Transparency or 0.24, 0.1, 0.85)
		local xOff = spec.XOffset or 0

		local streak = Instance.new("Frame")
		streak.Name = `BloodDrip_{idx}`
		streak.AnchorPoint = Vector2.new(0.5, 0)
		streak.Position = UDim2.new(spec.XScale, xOff, 0, yTop)
		streak.Size = UDim2.fromOffset(width, length)
		streak.BackgroundColor3 = OXIDE_CRIMSON
		streak.BackgroundTransparency = 0
		streak.BorderSizePixel = 0
		streak.ZIndex = z
		streak.Parent = folder
		makeFadeGradient(streak, 90, alpha)

		local bead = Instance.new("Frame")
		bead.Name = "DripBead"
		bead.AnchorPoint = Vector2.new(0.5, 0.5)
		bead.Position = UDim2.new(0.5, 0, 1, -2)
		bead.Size = UDim2.fromOffset(width + 2, width + 2)
		bead.BackgroundColor3 = COAGULATED_RUST
		bead.BackgroundTransparency = math.min(0.9, alpha + 0.18)
		bead.BorderSizePixel = 0
		bead.ZIndex = z
		bead.Parent = streak
		makeCornerCircle(bead)
	end

	return folder
end

function BloodStainDecor.AddStreakSmear(
	parent: GuiObject,
	pos: UDim2,
	size: UDim2,
	rotation: number,
	zIndex: number?,
	transparency: number?
): Frame
	local smear = Instance.new("Frame")
	smear.Name = "BloodSmearStreak"
	smear.AnchorPoint = Vector2.new(0.5, 0.5)
	smear.Position = pos
	smear.Size = size
	smear.Rotation = rotation
	smear.BackgroundColor3 = COAGULATED_RUST
	smear.BackgroundTransparency = math.clamp(transparency or 0.42, 0.15, 0.9)
	smear.BorderSizePixel = 0
	smear.ZIndex = zIndex or (parent.ZIndex + 1)
	smear.Parent = parent
	makeCornerCircle(smear)
	makeFadeGradient(smear, 0, 0.08)
	return smear
end

return BloodStainDecor
