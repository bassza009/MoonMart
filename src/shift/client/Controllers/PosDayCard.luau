--!strict
-- docs/23 B7: the day card between scenes. A black screen with a POS display typing the text letter by letter
-- ("วันที่ 00" / "DAY 00", "วันที่ 01", "03:00"): docs/21 variant A's look scaled up (soot panel, hairline border,
-- RobotoMono, a block cursor) with a POS beep per letter.
--
-- Usage (Play yields):
--   PosDayCard.Attach(atmosphereController)
--   PosDayCard.Play(PosDayCard.DayText(0), { KeepBlack = true }) -- the screen stays black after the card
--   ... set the scene up ...
--   PosDayCard.Reveal(0.8) -- fade from black into the scene
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Theme = require(Shared.UI.Theme)
local i18n = require(Shared.i18n)

export type PlayOptions = {
	Caption: string?, -- top-right caption on the display (default: the night-shift hours)
	HoldSeconds: number?, -- how long the finished text stays (default 1.4)
	CharSeconds: number?, -- seconds per letter (default 0.11)
	FadeIn: number?, -- black fade-in when the screen isn't black yet (default 0.35)
	KeepBlack: boolean?, -- leave the screen black afterwards (call Reveal later)
}

local PosDayCard = {}

local PANEL_W, PANEL_H = 560, 200
local DEFAULT_CAPTION = "NIGHT SHIFT 00:00-06:00"
local BRAND_CAPTION = "MOON MART  POS-01"

local localPlayer = Players.LocalPlayer
local atmosphere: any = nil

local gui: ScreenGui? = nil
local backdrop: Frame? = nil
local panel: CanvasGroup? = nil
local panelScale: UIScale? = nil
local textLabel: TextLabel? = nil
local captionLabel: TextLabel? = nil
local cursor: Frame? = nil
local token = 0
local cursorToken = 0
local showing = false

local function beep()
	if atmosphere and atmosphere.PlaySfx then
		pcall(function()
			atmosphere:PlaySfx("SfxPosBeep", nil, 1.18 + math.random() * 0.06, 0.12, 0.3, true)
		end)
	end
end

local function fitScale()
	local screen, scale = gui, panelScale
	if not screen or not scale then
		return
	end
	local w = screen.AbsoluteSize.X
	scale.Scale = if w > 0 then math.clamp((w * 0.86) / PANEL_W, 0.5, 1.25) else 1
end

local function build()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartPosDayCard")
	if old then
		old:Destroy()
	end

	local screen = Instance.new("ScreenGui")
	screen.Name = "MoonMartPosDayCard"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.DisplayOrder = 70
	screen.Enabled = false
	screen.Parent = pg
	gui = screen

	local black = Instance.new("Frame")
	black.Name = "Black"
	black.Size = UDim2.fromScale(1, 1)
	black.BackgroundColor3 = Color3.new(0, 0, 0)
	black.BackgroundTransparency = 1
	black.BorderSizePixel = 0
	black.Active = true -- swallow clicks while the card is up
	black.ZIndex = 1
	black.Parent = screen
	backdrop = black

	local group = Instance.new("CanvasGroup")
	group.Name = "PosDisplay"
	group.AnchorPoint = Vector2.new(0.5, 0.5)
	group.Position = UDim2.fromScale(0.5, 0.5)
	group.Size = UDim2.fromOffset(PANEL_W, PANEL_H)
	group.BackgroundColor3 = Theme.Color.Soot
	group.BorderSizePixel = 0
	group.GroupTransparency = 1
	group.Visible = false -- a CanvasGroup at GroupTransparency 1 can still draw its last frame: hide it outright
	group.ZIndex = 2
	group.Parent = screen
	Theme.Corner(group, 4)
	Theme.Stroke(group, Theme.Color.TubeLight, 1, Theme.Alpha.Hairline)
	local scale = Instance.new("UIScale")
	scale.Parent = group
	panel = group
	panelScale = scale

	-- A few faint scanlines so it reads as a screen, not a card
	for i = 1, 9 do
		local line = Instance.new("Frame")
		line.Name = `Scanline_{i}`
		line.Position = UDim2.fromOffset(0, i * 20)
		line.Size = UDim2.new(1, 0, 0, 1)
		line.BackgroundColor3 = Theme.Color.TubeLight
		line.BackgroundTransparency = 0.96
		line.BorderSizePixel = 0
		line.ZIndex = 2
		line.Parent = group
	end

	local brand = Instance.new("TextLabel")
	brand.Name = "Brand"
	brand.Position = UDim2.fromOffset(22, 14)
	brand.Size = UDim2.new(0.5, -22, 0, 18)
	brand.BackgroundTransparency = 1
	brand.Font = Theme.Font.Machine
	brand.TextSize = Theme.TextSize.Caption
	brand.TextColor3 = Theme.Color.TubeMuted
	brand.TextXAlignment = Enum.TextXAlignment.Left
	brand.Text = BRAND_CAPTION
	brand.ZIndex = 3
	brand.Parent = group

	local caption = Instance.new("TextLabel")
	caption.Name = "Caption"
	caption.AnchorPoint = Vector2.new(1, 0)
	caption.Position = UDim2.new(1, -22, 0, 14)
	caption.Size = UDim2.new(0.5, -22, 0, 18)
	caption.BackgroundTransparency = 1
	caption.Font = Theme.Font.Machine
	caption.TextSize = Theme.TextSize.Caption
	caption.TextColor3 = Theme.Color.TubeMuted
	caption.TextXAlignment = Enum.TextXAlignment.Right
	caption.Text = DEFAULT_CAPTION
	caption.ZIndex = 3
	caption.Parent = group
	captionLabel = caption

	local rule = Instance.new("Frame")
	rule.Name = "Hairline"
	rule.Position = UDim2.fromOffset(22, 40)
	rule.Size = UDim2.new(1, -44, 0, 1)
	rule.BackgroundColor3 = Theme.Color.TubeLight
	rule.BackgroundTransparency = Theme.Alpha.Hairline
	rule.BorderSizePixel = 0
	rule.ZIndex = 3
	rule.Parent = group

	-- The typed text and the block cursor right after it
	local row = Instance.new("Frame")
	row.Name = "TypedRow"
	row.Position = UDim2.fromOffset(30, 70)
	row.Size = UDim2.new(1, -60, 0, 84)
	row.BackgroundTransparency = 1
	row.ZIndex = 3
	row.Parent = group
	local rowList = Instance.new("UIListLayout")
	rowList.FillDirection = Enum.FillDirection.Horizontal
	rowList.VerticalAlignment = Enum.VerticalAlignment.Center
	rowList.SortOrder = Enum.SortOrder.LayoutOrder
	rowList.Padding = UDim.new(0, 8)
	rowList.Parent = row

	local txt = Instance.new("TextLabel")
	txt.Name = "DayText"
	txt.LayoutOrder = 1
	txt.AutomaticSize = Enum.AutomaticSize.X
	txt.Size = UDim2.fromOffset(0, 80)
	txt.BackgroundTransparency = 1
	txt.Font = Theme.Font.Machine
	txt.TextSize = 64
	txt.TextColor3 = Theme.Color.TubeLight
	txt.TextXAlignment = Enum.TextXAlignment.Left
	txt.Text = ""
	txt.ZIndex = 3
	txt.Parent = row
	textLabel = txt

	local cur = Instance.new("Frame")
	cur.Name = "BlockCursor"
	cur.LayoutOrder = 2
	cur.Size = UDim2.fromOffset(30, 62)
	cur.BackgroundColor3 = Theme.Color.TubeLight
	cur.BorderSizePixel = 0
	cur.ZIndex = 3
	cur.Parent = row
	cursor = cur

	screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitScale)
	fitScale()
end

local function ensureBuilt(): boolean
	if not gui or not gui.Parent then
		build()
	end
	return gui ~= nil
end

local function startCursorBlink()
	cursorToken += 1
	local myToken = cursorToken
	task.spawn(function()
		local on = true
		while myToken == cursorToken and showing do
			if cursor then
				cursor.BackgroundTransparency = if on then 0 else 1
			end
			on = not on
			task.wait(0.53)
		end
	end)
end

-- "วันที่ 03" / "DAY 03" (always two digits on the card)
function PosDayCard.DayText(n: number): string
	return i18n.Translate("hud.day_label", { n = string.format("%02d", math.max(0, math.floor(n))) })
end

-- Fades to black, types the text on the POS display, holds, then fades out (or stays black). Yields.
function PosDayCard.Play(text: string, opts: PlayOptions?)
	if not ensureBuilt() then
		return
	end
	token += 1
	local myToken = token
	local screen, black, group, lbl, cap = gui :: ScreenGui, backdrop :: Frame, panel :: CanvasGroup, textLabel :: TextLabel, captionLabel :: TextLabel
	local o: PlayOptions = opts or {}
	showing = true
	screen.Enabled = true
	fitScale()
	cap.Text = o.Caption or DEFAULT_CAPTION
	lbl.Text = ""

	local fadeIn = o.FadeIn or 0.35
	if black.BackgroundTransparency > 0.01 then
		TweenService:Create(black, TweenInfo.new(fadeIn, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0,
		}):Play()
		task.wait(fadeIn)
	end
	if myToken ~= token then
		return
	end
	group.GroupTransparency = 1
	group.Visible = true
	TweenService:Create(group, TweenInfo.new(0.25), { GroupTransparency = 0 }):Play()
	startCursorBlink()
	task.wait(0.45)

	local step = o.CharSeconds or 0.11
	for _, last in utf8.graphemes(text) do
		if myToken ~= token then
			return
		end
		lbl.Text = string.sub(text, 1, last)
		if string.sub(text, last, last) ~= " " then
			beep()
		end
		task.wait(step)
	end
	task.wait(o.HoldSeconds or 1.4)
	if myToken ~= token then
		return
	end

	TweenService:Create(group, TweenInfo.new(0.3), { GroupTransparency = 1 }):Play()
	task.wait(0.32)
	if myToken ~= token then
		return
	end
	group.Visible = false
	if o.KeepBlack then
		return
	end
	PosDayCard.Reveal(0.5)
end

-- Fades the black screen away (after Play with KeepBlack, or after ToBlack). Doesn't yield.
function PosDayCard.Reveal(seconds: number?)
	if not ensureBuilt() then
		return
	end
	token += 1
	local myToken = token
	local black = backdrop :: Frame
	local dur = seconds or 0.6
	if panel then
		panel.GroupTransparency = 1
		panel.Visible = false
	end
	TweenService:Create(black, TweenInfo.new(dur, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		BackgroundTransparency = 1,
	}):Play()
	task.delay(dur + 0.02, function()
		if myToken == token and gui then
			showing = false
			cursorToken += 1
			gui.Enabled = false
		end
	end)
end

-- Cuts (or fades) to plain black with no display, e.g. the cut to black before a card. Doesn't yield.
function PosDayCard.ToBlack(seconds: number?)
	if not ensureBuilt() then
		return
	end
	token += 1
	local screen, black = gui :: ScreenGui, backdrop :: Frame
	showing = true
	screen.Enabled = true
	if panel then
		panel.GroupTransparency = 1
		panel.Visible = false
	end
	local dur = seconds or 0
	if dur <= 0 then
		black.BackgroundTransparency = 0
	else
		TweenService:Create(black, TweenInfo.new(dur, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0,
		}):Play()
	end
end

function PosDayCard.IsShowing(): boolean
	return showing
end

-- Removes the card at once (e.g. the player left to the title)
function PosDayCard.Hide()
	token += 1
	cursorToken += 1
	showing = false
	if backdrop then
		backdrop.BackgroundTransparency = 1
	end
	if panel then
		panel.GroupTransparency = 1
		panel.Visible = false
	end
	if gui then
		gui.Enabled = false
	end
end

function PosDayCard.Attach(atmosphereController: any)
	atmosphere = atmosphereController
	ensureBuilt()
end

return PosDayCard
