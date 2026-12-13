--!strict
-- docs/21: the night number under the shift clock ("วันที่ 3" / "DAY 3").
-- At 00:00 a taped paper slip shows it big under the time. After a few seconds the tape lets go and the slip drops
-- off the screen, leaving a small machine-type label under the time for the rest of the shift. Endless shows the slip
-- again on every new night; PreShift, the tutorial and the menus show nothing (RulebookUIController decides).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Theme = require(Shared.UI.Theme)
local i18n = require(Shared.i18n)

local DayLabel = {}

local SMALL_Y = 84 -- right under TimeClockReadout (y 54, 30 tall)
local SLIP_Y = 100
local SLIP_W, SLIP_H = 214, 72
local HOLD_SECONDS = 3.2
local FALL_SECONDS = 1.1

local hudFrame: Frame? = nil
local small: TextLabel? = nil
local slip: CanvasGroup? = nil
local slipText: TextLabel? = nil
local tape: Frame? = nil
local token = 0
local night = 0
local lastSlipClock = -math.huge
local atmosphere: any = nil
local roomChanged: ((number) -> ())? = nil
local roomPx = 0
local SLIP_FALL_ZINDEX = 13 -- above the alert slips (up to 12) so the falling paper drops in front of them

-- Tells the HUD how far down the hanging slip reaches (clock-HUD px, 0 = no slip) so the alert stack moves below it
local function setRoom(px: number)
	if px ~= roomPx then
		roomPx = px
		if roomChanged then
			roomChanged(px)
		end
	end
end

local function dayText(padded: boolean): string
	return i18n.Translate("hud.day_label", { n = if padded then string.format("%02d", night) else tostring(night) })
end

local function pageFlip(pitch: number)
	if atmosphere and atmosphere.PlaySfx then
		pcall(function()
			atmosphere:PlaySfx("SfxPageFlip", nil, pitch)
		end)
	end
end

local function clearSlip()
	if slip then
		slip:Destroy()
	end
	if tape then
		tape:Destroy()
	end
	slip, slipText, tape = nil, nil, nil
	setRoom(0)
end

-- Ruled paper strip with a red margin, the day in handwriting; the tape is a separate piece so it stays put when
-- the slip falls.
local function buildSlip(parent: Frame)
	local group = Instance.new("CanvasGroup")
	group.Name = "DayLabelSlip"
	group.AnchorPoint = Vector2.new(0.5, 0)
	group.Position = UDim2.new(0.5, 0, 0, SLIP_Y)
	group.Size = UDim2.fromOffset(SLIP_W + 8, SLIP_H + 8)
	group.BackgroundTransparency = 1
	group.ZIndex = 9
	group.Parent = parent

	local paper = Instance.new("Frame")
	paper.Name = "Paper"
	paper.Position = UDim2.fromOffset(4, 4)
	paper.Size = UDim2.fromOffset(SLIP_W, SLIP_H)
	paper.BackgroundColor3 = Theme.Color.StripPaper
	paper.BorderSizePixel = 0
	paper.Parent = group
	Theme.Stroke(paper, Theme.Color.PaperShade, 1, 0.2)

	for i = 1, 2 do
		local rule = Instance.new("Frame")
		rule.Name = `Rule_{i}`
		rule.Position = UDim2.fromOffset(4, 24 * i + 6)
		rule.Size = UDim2.new(1, -8, 0, 1)
		rule.BackgroundColor3 = Theme.Color.Ballpoint
		rule.BackgroundTransparency = Theme.Alpha.RuledLine
		rule.BorderSizePixel = 0
		rule.Parent = paper
	end
	local margin = Instance.new("Frame")
	margin.Name = "Margin"
	margin.Position = UDim2.fromOffset(20, 0)
	margin.Size = UDim2.new(0, 1, 1, 0)
	margin.BackgroundColor3 = Theme.Color.DriedBlood
	margin.BackgroundTransparency = Theme.Alpha.MarginLine
	margin.BorderSizePixel = 0
	margin.Parent = paper

	local text = Instance.new("TextLabel")
	text.Name = "Day"
	text.Position = UDim2.fromOffset(10, 4)
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundTransparency = 1
	text.FontFace = Theme.FontFace.HandBold
	text.TextSize = 40
	text.TextColor3 = Theme.Color.Ballpoint
	text.Text = dayText(false)
	text.ZIndex = 2
	text.Parent = paper

	local strip = Instance.new("Frame")
	strip.Name = "DayLabelTape"
	strip.AnchorPoint = Vector2.new(0.5, 0.5)
	strip.Position = UDim2.new(0.5, 0, 0, SLIP_Y + 5)
	strip.Size = UDim2.fromOffset(58, 16)
	strip.Rotation = 5
	strip.BackgroundColor3 = Theme.Color.Tape
	strip.BackgroundTransparency = Theme.Alpha.Tape
	strip.BorderSizePixel = 0
	strip.ZIndex = 10
	strip.Parent = parent

	slip, slipText, tape = group, text, strip
	return group, strip
end

function DayLabel.Build(timeHud: Frame, atmosphereController: any?, onRoomChanged: ((number) -> ())?)
	atmosphere = atmosphereController
	roomChanged = onRoomChanged
	hudFrame = timeHud
	local lbl = Instance.new("TextLabel")
	lbl.Name = "DayLabelSmall"
	lbl.AnchorPoint = Vector2.new(0.5, 0)
	lbl.Position = UDim2.new(0.5, 0, 0, SMALL_Y)
	lbl.Size = UDim2.fromOffset(160, 18)
	lbl.BackgroundTransparency = 1
	lbl.Font = Theme.Font.Machine
	lbl.TextSize = Theme.TextSize.Body
	lbl.TextColor3 = Theme.Color.TubeMuted
	lbl.TextStrokeColor3 = Theme.Color.Soot
	lbl.TextStrokeTransparency = 0.45
	lbl.Text = ""
	lbl.Visible = false
	lbl.ZIndex = 9
	lbl.Parent = timeHud
	small = lbl
end

-- withSlip: the big paper slip first (shift start, or a new Endless night); otherwise just the small label
function DayLabel.Show(n: number, withSlip: boolean)
	local parent, lbl = hudFrame, small
	if not parent or not lbl then
		return
	end
	n = math.max(1, math.floor(n))
	-- The night attribute and the phase change can arrive in either order: one slip per shift start
	if withSlip and os.clock() - lastSlipClock < HOLD_SECONDS + FALL_SECONDS + 1 then
		night = n
		DayLabel.RefreshText()
		return
	end
	night = n
	token += 1
	local myToken = token
	clearSlip()
	lbl.Text = dayText(true)
	if not withSlip then
		lbl.TextTransparency = 0
		lbl.TextStrokeTransparency = 0.45
		lbl.Visible = true
		return
	end
	lastSlipClock = os.clock()
	lbl.Visible = false

	local group, strip = buildSlip(parent)
	group.GroupTransparency = 1
	group.Rotation = -9
	group.Position = UDim2.new(0.5, 0, 0, SLIP_Y - 14)
	strip.BackgroundTransparency = 1
	setRoom(SLIP_Y + SLIP_H + 8)
	pageFlip(1)
	TweenService:Create(group, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		GroupTransparency = 0,
		Rotation = -2.5,
		Position = UDim2.new(0.5, 0, 0, SLIP_Y),
	}):Play()
	TweenService:Create(strip, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.2), {
		BackgroundTransparency = Theme.Alpha.Tape,
	}):Play()

	task.delay(HOLD_SECONDS, function()
		if myToken ~= token or not group.Parent then
			return
		end
		-- The tape lets go: the slip swings off and drops out of view, the tape fades where it was. The alerts slide
		-- back up behind it.
		pageFlip(0.78)
		group.ZIndex = SLIP_FALL_ZINDEX
		setRoom(0)
		TweenService:Create(group, TweenInfo.new(FALL_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.new(0.5, 26, 0, SLIP_Y + 340),
			Rotation = 24,
		}):Play()
		TweenService:Create(group, TweenInfo.new(0.5, Enum.EasingStyle.Linear, Enum.EasingDirection.In, 0, false, FALL_SECONDS - 0.5), {
			GroupTransparency = 1,
		}):Play()
		TweenService:Create(strip, TweenInfo.new(0.6, Enum.EasingStyle.Linear, Enum.EasingDirection.In, 0, false, 0.3), {
			BackgroundTransparency = 1,
		}):Play()
		task.delay(0.25, function()
			if myToken ~= token then
				return
			end
			lbl.TextTransparency = 1
			lbl.TextStrokeTransparency = 1
			lbl.Visible = true
			TweenService:Create(lbl, TweenInfo.new(0.45), { TextTransparency = 0, TextStrokeTransparency = 0.45 }):Play()
		end)
		task.delay(FALL_SECONDS + 0.1, function()
			if myToken == token then
				clearSlip()
			end
		end)
	end)
end

function DayLabel.Hide()
	token += 1
	clearSlip()
	if small then
		small.Visible = false
	end
end

-- Language changed (or the night arrived a moment after the slip went up)
function DayLabel.RefreshText()
	if night <= 0 then
		return
	end
	if small then
		small.Text = dayText(true)
	end
	if slipText then
		slipText.Text = dayText(false)
	end
end

return DayLabel
