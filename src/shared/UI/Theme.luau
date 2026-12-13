--!strict
--[[
	Moon Mart — UI Theme Tokens (single source of truth for every client interface)
	Concept: every screen is an object a Thai convenience-store night clerk actually handles —
	the staff duty notebook, POS thermal paper, shelf price tags, the CCTV monitor.
	Paper carries the identity; dark chrome stays translucent so the store is always visible behind it.
	Visual reference: docs/ui-redesign-preview.html

	Rules for controllers:
	- Use Theme.Color / Theme.Font / Theme.TextSize instead of local Color3/Enum.Font literals.
	- Special Elite = printed store forms (headings, buttons, labels).
	  Kalam = the clerk's handwriting (rules, duty notes, report fields).
	  Roboto Mono = machines only (clock digits, CCTV overlay, the receipt).
	- Thai glyphs always fall back to Roblox's Thai font, so Thai-heavy text stays >= TextSize.Body (16).
	- Sentence case copy, no ALL-CAPS labels (except machine print: CCTV overlay, receipt header).
]]

local Theme = {}

-- Six core tokens
local SOOT = Color3.fromRGB(9, 8, 10) -- #09080A void night: HUD backing, loading backdrop
local DUTY_PAPER = Color3.fromRGB(238, 232, 217) -- #EEE8D9 staff duty notebook
local THERMAL_PAPER = Color3.fromRGB(244, 240, 230) -- #F4F0E6 POS printer paper
local BALLPOINT = Color3.fromRGB(29, 30, 36) -- #1D1E24 heavy 4B/6B graphite sketch ink
local DRIED_BLOOD = Color3.fromRGB(184, 24, 34) -- #B81822 scratch crimson matching logo blood drips
local TUBE_LIGHT = Color3.fromRGB(236, 234, 226) -- #ECEAE2 chalk white ink on dark
local SIGN_AMBER = Color3.fromRGB(244, 140, 34) -- #F48C22 convenience-store signage orange

Theme.Asset = table.freeze({
	GameLogo = "rbxassetid://106406994936247",
	PylonSign = "rbxassetid://111828192257087",
	StorefrontSign = "rbxassetid://89838294811753",
	SketchBorder = "rbxassetid://139741814634057",
	SketchRule = "rbxassetid://92230590659039",
	IsleTunnelVignette = "rbxassetid://86815003128442",
	IsleVeinsTrunks = "rbxassetid://104829137791709",
	IsleVeinsMid = "rbxassetid://101355474512677",
	IsleVeinsCapillaries = "rbxassetid://78571118243693",
	IsleBloodSplatter = "rbxassetid://108677105931470",
	HuntEyeCuriousSheet = "rbxassetid://80989210267625",
	HuntEyeChaseSclera = "rbxassetid://71296009141993",
	HuntEyeChaseRim = "rbxassetid://84891796912566",
	HuntEyeChaseIris = "rbxassetid://86560479588317",
})

Theme.Color = table.freeze({
	Soot = SOOT,
	DutyPaper = DUTY_PAPER,
	ThermalPaper = THERMAL_PAPER,
	Ballpoint = BALLPOINT,
	Graphite = BALLPOINT,
	PencilDust = Color3.fromRGB(102, 101, 108), -- #66656C 2H pencil hatch / caption ink
	DriedBlood = DRIED_BLOOD,
	TubeLight = TUBE_LIGHT,
	ChalkWhite = TUBE_LIGHT,
	SignAmber = SIGN_AMBER,

	-- Derived roles (tints of the core sketch palette)
	TubeMuted = Color3.fromRGB(186, 182, 174), -- #BAB6AE secondary chalk text on dark chrome
	SootRaised = Color3.fromRGB(24, 22, 26), -- pressed/hover state of soot buttons
	PaperInkMuted = Color3.fromRGB(92, 88, 78), -- #5C584E field labels / secondary text on paper
	PaperShade = Color3.fromRGB(208, 199, 178), -- inactive tabs, paper edge shading
	ReceiptInk = Color3.fromRGB(52, 50, 58), -- #34323A faded thermal print
	BloodBright = Color3.fromRGB(222, 40, 52), -- #DE2834 live danger glow
	Brass = SIGN_AMBER, -- unified with exterior convenience-store amber
	BrassLight = Color3.fromRGB(255, 194, 102), -- warm highlight amber
	Tape = Color3.fromRGB(214, 202, 160), -- masking tape (use with Alpha.Tape)
	RecRed = Color3.fromRGB(210, 58, 58), -- CCTV REC dot only
	Cream = Color3.fromRGB(243, 239, 228), -- #F3EFE4 sketchbook paper
	StripPaper = Color3.fromRGB(250, 247, 238), -- #FAF7EE torn paper strips taped onto cream pages
})

-- BackgroundTransparency values (Roblox: 0 = opaque)
Theme.Alpha = table.freeze({
	HudBacking = 0.28, -- translucent soot cards/keys over the 3D store
	Paper = 0, -- paper is opaque
	Tape = 0.25,
	RuledLine = 0.82, -- Ballpoint lines on paper
	MarginLine = 0.4, -- DriedBlood margin line on paper
	Hairline = 0.55, -- TubeLight hairlines on dark
	Stamp = 0.12, -- rubber stamps (VOID, grade)
})

Theme.Font = table.freeze({
	Printed = Enum.Font.SpecialElite,
	Hand = Enum.Font.Kalam,
	Machine = Enum.Font.RobotoMono,
})

local handRegular = Font.fromEnum(Enum.Font.Kalam)
Theme.FontFace = table.freeze({
	Printed = Font.fromEnum(Enum.Font.SpecialElite),
	Hand = handRegular,
	HandBold = Font.new(handRegular.Family, Enum.FontWeight.Bold, Enum.FontStyle.Normal),
	Machine = Font.fromEnum(Enum.Font.RobotoMono),
})

-- Type scale (px). Body is the minimum for Thai-heavy text.
Theme.TextSize = table.freeze({
	Caption = 14, -- key hints, Latin-only small print
	Body = 16,
	Label = 17, -- buttons
	Lead = 19, -- dialogue speech, rule lines
	Heading = 22,
	Title = 28,
	Clock = 26,
	Stamp = 44,
})

Theme.MinTouchTarget = 44

-- Small shared constructors (controllers may keep their own makeCorner/makeStroke; prefer these for new UI)
function Theme.Corner(parent: GuiObject, radius: number?): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius or 3)
	corner.Parent = parent
	return corner
end

function Theme.Round(parent: GuiObject): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = parent
	return corner
end

function Theme.Stroke(parent: GuiObject, color: Color3?, thickness: number?, transparency: number?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color or TUBE_LIGHT
	stroke.Thickness = thickness or 1
	stroke.Transparency = transparency or 0
	stroke.Parent = parent
	return stroke
end

-- Hand-drawn 9-slice pencil frame overlay (tintable via ImageColor3; pass insetPx=0 if parent ClipsDescendants=true)
function Theme.SketchBorder(
	parent: GuiObject,
	color: Color3?,
	transparency: number?,
	zIndex: number?,
	insetPx: number?
): ImageLabel
	local inset = if insetPx ~= nil then insetPx else 3
	local img = Instance.new("ImageLabel")
	img.Name = "SketchBorder"
	img.Position = UDim2.fromOffset(-inset, -inset)
	img.Size = UDim2.new(1, inset * 2, 1, inset * 2)
	img.BackgroundTransparency = 1
	img.Image = Theme.Asset.SketchBorder
	img.ImageColor3 = color or BALLPOINT
	img.ImageTransparency = transparency or 0.14
	img.ScaleType = Enum.ScaleType.Slice
	img.SliceCenter = Rect.new(44, 44, 212, 212)
	img.SliceScale = 0.28
	img.Active = false
	img.ZIndex = zIndex or (parent.ZIndex + 2)
	img.Parent = parent
	return img
end

-- Hand-drawn horizontal pencil divider or underline
function Theme.SketchRule(
	parent: GuiObject,
	position: UDim2,
	size: UDim2,
	color: Color3?,
	transparency: number?,
	zIndex: number?,
	name: string?
): ImageLabel
	local img = Instance.new("ImageLabel")
	img.Name = name or "SketchRule"
	img.Position = position
	img.Size = size
	img.BackgroundTransparency = 1
	img.Image = Theme.Asset.SketchRule
	img.ImageColor3 = color or BALLPOINT
	img.ImageTransparency = transparency or 0.22
	img.ScaleType = Enum.ScaleType.Stretch
	img.Active = false
	img.ZIndex = zIndex or (parent.ZIndex + 1)
	img.Parent = parent
	return img
end

-- Subtle angled graphite corner hatching tucked behind card content
function Theme.SketchCrosshatch(
	parent: GuiObject,
	corner: "TopLeft" | "TopRight" | "BottomLeft" | "BottomRight",
	color: Color3?,
	transparency: number?,
	zIndex: number?
): Frame
	local wrap = Instance.new("Frame")
	wrap.Name = `SketchCrosshatch_{corner}`
	wrap.BackgroundTransparency = 1
	wrap.Size = UDim2.fromOffset(64, 64)
	wrap.ClipsDescendants = true
	wrap.Active = false
	wrap.ZIndex = zIndex or (parent.ZIndex + 1)
	if corner == "TopLeft" then
		wrap.AnchorPoint = Vector2.new(0, 0)
		wrap.Position = UDim2.fromOffset(6, 6)
	elseif corner == "TopRight" then
		wrap.AnchorPoint = Vector2.new(1, 0)
		wrap.Position = UDim2.new(1, -6, 0, 6)
	elseif corner == "BottomLeft" then
		wrap.AnchorPoint = Vector2.new(0, 1)
		wrap.Position = UDim2.new(0, 6, 1, -6)
	else
		wrap.AnchorPoint = Vector2.new(1, 1)
		wrap.Position = UDim2.new(1, -6, 1, -6)
	end
	wrap.Parent = parent

	local col = color or Theme.Color.PencilDust
	local alpha = math.clamp(transparency or 0.72, 0.15, 0.94)
	local baseRot = if corner == "TopLeft" or corner == "BottomRight" then -38 else 38
	for i = 1, 5 do
		local line = Instance.new("Frame")
		line.Name = `Hatch_{i}`
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.Position = UDim2.fromOffset(14 + i * 8, 14 + i * 7)
		line.Size = UDim2.fromOffset(18 + (i % 3) * 10, 1)
		line.Rotation = baseRot + ((i % 2) * 3 - 1)
		line.BackgroundColor3 = col
		line.BackgroundTransparency = alpha
		line.BorderSizePixel = 0
		line.Active = false
		line.ZIndex = wrap.ZIndex
		line.Parent = wrap
	end
	return wrap
end

-- Rubber stamp (VOID / grade): bordered, rotated, slightly faded ink
function Theme.Stamp(parent: GuiObject, text: string, rotationDeg: number, zIndex: number): TextLabel
	local stamp = Instance.new("TextLabel")
	stamp.Name = "RubberStamp"
	stamp.AutomaticSize = Enum.AutomaticSize.XY
	stamp.BackgroundTransparency = 1
	stamp.Font = Theme.Font.Printed
	stamp.TextSize = Theme.TextSize.Stamp
	stamp.TextColor3 = DRIED_BLOOD
	stamp.TextTransparency = Theme.Alpha.Stamp
	stamp.Text = text
	stamp.Rotation = rotationDeg
	stamp.ZIndex = zIndex
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.PaddingTop = UDim.new(0, 2)
	pad.PaddingBottom = UDim.new(0, 2)
	pad.Parent = stamp
	Theme.Stroke(stamp, DRIED_BLOOD, 3, Theme.Alpha.Stamp)
	Theme.Corner(stamp, 4)
	stamp.Parent = parent
	return stamp
end

--[[
	Text-only link for notebook pages: no fill, no border, no box.
	A hand-sketched pencil underline shows on hover/press; a bold crimson sketch stroke marks the selected choice.
	Returns setSelected(boolean) for toggle groups (Solo/Online, difficulty).
]]
function Theme.TextLink(button: TextButton, ink: Color3?): (boolean) -> ()
	local inkColor = ink or BALLPOINT
	button.BackgroundTransparency = 1
	button.BorderSizePixel = 0
	button.AutoButtonColor = false
	button.TextColor3 = inkColor
	for _, child in button:GetChildren() do
		if child:IsA("UIStroke") or child:IsA("UICorner") or child:IsA("UIGradient") then
			child:Destroy()
		end
	end

	local line = Instance.new("ImageLabel")
	line.Name = "LinkUnderline"
	line.BackgroundTransparency = 1
	line.Image = Theme.Asset.SketchRule
	line.ImageColor3 = inkColor
	line.ScaleType = Enum.ScaleType.Stretch
	line.Rotation = -0.6
	line.Visible = false
	line.Active = false
	line.ZIndex = button.ZIndex
	line.Parent = button

	local selected, hovered, pressed = false, false, false

	local function refresh()
		local textW = math.min(button.TextBounds.X, button.AbsoluteSize.X)
		local textH = button.TextBounds.Y
		local boxW, boxH = button.AbsoluteSize.X, button.AbsoluteSize.Y
		local pad = button:FindFirstChildOfClass("UIPadding")
		local padL = if pad then pad.PaddingLeft.Offset else 0
		local padR = if pad then pad.PaddingRight.Offset else 0
		local x = padL
		if button.TextXAlignment == Enum.TextXAlignment.Center then
			x = padL + (boxW - padL - padR - textW) / 2
		elseif button.TextXAlignment == Enum.TextXAlignment.Right then
			x = boxW - padR - textW
		end
		local h = if selected then 6 else 4
		line.Position = UDim2.fromOffset(x - 3, math.min(boxH - h, (boxH + textH) / 2 - 1))
		line.Size = UDim2.fromOffset(textW + 6, h)
		line.ImageColor3 = if selected then DRIED_BLOOD else inkColor
		line.ImageTransparency = if selected then 0.08 elseif pressed then 0.25 else 0.48
		line.Visible = selected or hovered or pressed
		line.ZIndex = button.ZIndex
	end

	button.MouseEnter:Connect(function()
		hovered = true
		refresh()
	end)
	button.MouseLeave:Connect(function()
		hovered = false
		pressed = false
		refresh()
	end)
	button.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			pressed = true
			refresh()
		end
	end)
	button.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			pressed = false
			if input.UserInputType == Enum.UserInputType.Touch then
				hovered = false
			end
			refresh()
		end
	end)
	button:GetPropertyChangedSignal("TextBounds"):Connect(refresh)
	button:GetPropertyChangedSignal("AbsoluteSize"):Connect(refresh)
	refresh()

	return function(isSelected: boolean)
		selected = isSelected
		refresh()
	end
end

--[[
	Turns a plain rectangle into a torn strip of paper taped onto the page:
	StripPaper fill, a small deterministic tilt (about +/-1 degree from `seed`), a torn bottom edge, sketchy ink border, and tape.
	Call after the frame is sized; children (text, buttons) stay as they are.
]]
function Theme.PaperStrip(strip: GuiObject, seed: number)
	strip.BackgroundColor3 = Theme.Color.StripPaper
	strip.BackgroundTransparency = 0
	strip.BorderSizePixel = 0
	strip.Rotation = (((seed * 37) % 5) - 2) * 0.5
	for _, child in strip:GetChildren() do
		if child:IsA("UIStroke") or child:IsA("UICorner") or child:IsA("UIGradient") then
			child:Destroy()
		end
	end
	if not strip:FindFirstChild("SketchBorder") then
		Theme.SketchBorder(strip, BALLPOINT, 0.34, strip.ZIndex + 1, 0)
	end

	-- Torn bottom edge: a row of small rotated squares hanging below the strip, clipped to a thin band
	local edge = Instance.new("Frame")
	edge.Name = "TornEdge"
	edge.BackgroundTransparency = 1
	edge.BorderSizePixel = 0
	edge.Position = UDim2.new(0, 0, 1, 0)
	edge.Size = UDim2.new(1, 0, 0, 4)
	edge.ClipsDescendants = true
	edge.ZIndex = strip.ZIndex
	edge.Parent = strip
	local teeth = 26
	for i = 0, teeth do
		local tooth = Instance.new("Frame")
		tooth.AnchorPoint = Vector2.new(0.5, 0.5)
		tooth.Rotation = 45
		tooth.Size = UDim2.fromOffset(6, 6)
		tooth.Position = UDim2.new(i / teeth, 0, 0, -((i * 7 + seed) % 3))
		tooth.BackgroundColor3 = Theme.Color.StripPaper
		tooth.BorderSizePixel = 0
		tooth.ZIndex = strip.ZIndex
		tooth.Parent = edge
	end

	-- Masking tape across the top-left corner
	local tape = Instance.new("Frame")
	tape.Name = "StripTape"
	tape.AnchorPoint = Vector2.new(0.5, 0.5)
	tape.Position = UDim2.fromOffset(18, 1)
	tape.Size = UDim2.fromOffset(34, 11)
	tape.Rotation = -12
	tape.BackgroundColor3 = Theme.Color.Tape
	tape.BackgroundTransparency = Theme.Alpha.Tape
	tape.BorderSizePixel = 0
	tape.ZIndex = strip.ZIndex + 1
	tape.Parent = strip
end

return table.freeze(Theme)
