--!strict
--[[
	Moon Mart — The rulebook's two sections, shared by the title notebook (TitleMenuController, "Rulebook" tab) and
	the in-shift duty book (RulebookUIController), so both look and behave the same (docs/17 D1-D2).
	* BuildTabs: two paper bookmarks, Rules | Index, along the top of a page.
	* RenderRules: the numbered rules on ruled lines; the number in the margin's red, the note on the line(s) under
	  it, and a Nightmare twist in red.
	* RenderIndex / ClearIndex: the Index, photos with post-its (IndexBook).
	Callers give the sizes (Metrics) for their page; the in-shift book's are the original duty-notebook numbers.
]]

local TextService = game:GetService("TextService")

local RulesConfig = require(script.Parent.Parent.Config.RulesConfig)
local Theme = require(script.Parent.Theme)
local IndexBook = require(script.Parent.IndexBook)
local SettingsPanel = require(script.Parent.SettingsPanel)
local i18n = require(script.Parent.Parent.i18n)

export type Section = "Rules" | "Index" | "Settings"

export type Metrics = {
	LinePitch: number, -- one ruled line
	NumberX: number, -- the red rule number
	TextX: number, -- where the writing starts
	RightGutter: number, -- kept clear at the right (scrollbar)
	WritingWidth: number?, -- design px for wrapping; the books sit under a UIScale, so AbsoluteSize can't be used
	IndexWidth: number, -- design px for the Index cards (after IndexInset)
	IndexInset: number,
	IndexColumns: number, -- photos side by side
	TitleSize: number,
	NoteSize: number,
	ZIndex: number,
}

export type RuleEntry = { Slot: number, Title: string, Description: string, Twist: string? }

export type Tabs = {
	Set: (Section) -> (),
	Get: () -> Section,
	Frame: Frame,
}

local RulebookSections = {}

local HAND_BOLD = Font.new(Font.fromEnum(Theme.Font.Hand).Family, Enum.FontWeight.Bold, Enum.FontStyle.Normal)

-- The in-shift duty notebook's original numbers (720 px modal)
RulebookSections.DutyBookMetrics = table.freeze({
	LinePitch = 32,
	NumberX = 56,
	TextX = 94,
	RightGutter = 26,
	WritingWidth = 588, -- 720 - scroll inset/scrollbar - TextX - right gutter
	IndexWidth = 600,
	IndexInset = 62, -- clear of the red margin (x 60) and the punched holes
	IndexColumns = 2,
	TitleSize = Theme.TextSize.Lead,
	NoteSize = Theme.TextSize.Label,
	ZIndex = 13,
} :: Metrics)

-- The title notebook's right-hand page (about 340 px of writing room)
RulebookSections.NotebookMetrics = table.freeze({
	LinePitch = 28,
	NumberX = 4,
	TextX = 32,
	RightGutter = 14,
	WritingWidth = 268, -- 346 px page - 32 px scroll inset - TextX - gutter
	IndexWidth = 296,
	IndexInset = 0,
	IndexColumns = 1,
	TitleSize = Theme.TextSize.Body,
	NoteSize = Theme.TextSize.Body,
	ZIndex = 17,
} :: Metrics)

local function clear(scroll: ScrollingFrame)
	for _, ch in ipairs(scroll:GetChildren()) do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
end

local function writingWidth(scroll: ScrollingFrame, m: Metrics): number
	if m.WritingWidth then
		return m.WritingWidth
	end
	local w = scroll.AbsoluteSize.X
	if w <= 0 then
		w = 340
	end
	return math.max(80, w - m.TextX - m.RightGutter)
end

-- A font's first-line height and the step from one line to the next (they differ: Kalam has tall leading)
local function lineMetrics(size: number, font: Enum.Font): (number, number)
	local h1 = TextService:GetTextSize("Ag", size, font, Vector2.new(10000, 1000)).Y
	local h2 = TextService:GetTextSize("Ag\nAg", size, font, Vector2.new(10000, 1000)).Y
	return h1, math.max(1, h2 - h1)
end

-- How many ruled lines a piece of text needs at this width (1..maxLines)
local function linesFor(text: string, size: number, font: Enum.Font, width: number, maxLines: number): number
	local h1, step = lineMetrics(size, font)
	local all = TextService:GetTextSize(text, size, font, Vector2.new(width, 10000)).Y
	return math.clamp(1 + math.floor((all - h1) / step + 0.5), 1, maxLines)
end

local function ruledRow(scroll: ScrollingFrame, name: string, order: number, lineCount: number, m: Metrics): Frame
	local row = Instance.new("Frame")
	row.Name = name
	row.LayoutOrder = order
	row.Size = UDim2.new(1, -8, 0, lineCount * m.LinePitch)
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.ZIndex = m.ZIndex
	row.Parent = scroll
	for lineIdx = 1, lineCount do
		local ruled = Instance.new("Frame")
		ruled.Name = `RuledLine_{lineIdx}`
		ruled.Position = UDim2.new(0, 2, 0, lineIdx * m.LinePitch - 1)
		ruled.Size = UDim2.new(1, -4, 0, 1)
		ruled.BackgroundColor3 = Theme.Color.Ballpoint
		ruled.BackgroundTransparency = Theme.Alpha.RuledLine
		ruled.BorderSizePixel = 0
		ruled.ZIndex = m.ZIndex - 1
		ruled.Parent = row
	end
	return row
end

local function writing(row: Frame, name: string, y: number, lines: number, text: string, size: number, color: Color3, m: Metrics, face: Font?): TextLabel
	local lbl = Instance.new("TextLabel")
	lbl.Name = name
	lbl.Position = UDim2.new(0, m.TextX, 0, y)
	lbl.Size = UDim2.new(1, -(m.TextX + 8), 0, lines * m.LinePitch - 2)
	lbl.BackgroundTransparency = 1
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextYAlignment = if lines > 1 then Enum.TextYAlignment.Top else Enum.TextYAlignment.Center
	lbl.TextWrapped = lines > 1
	lbl.TextTruncate = if lines > 1 then Enum.TextTruncate.None else Enum.TextTruncate.AtEnd
	lbl.TextColor3 = color
	if face then
		lbl.FontFace = face
	else
		lbl.Font = Theme.Font.Hand
	end
	lbl.TextSize = size
	if lines > 1 then
		-- wrapped writing sits on the ruled lines: one text line per LinePitch
		local _, step = lineMetrics(size, Theme.Font.Hand)
		lbl.LineHeight = math.clamp(m.LinePitch / step, 0.8, 3)
	end
	lbl.Text = text
	lbl.ZIndex = m.ZIndex + 1
	lbl.Parent = row
	return lbl
end

local function marginMark(row: Frame, text: string, m: Metrics)
	local num = Instance.new("TextLabel")
	num.Name = "RuleNumber"
	num.Position = UDim2.new(0, m.NumberX, 0, 0)
	num.Size = UDim2.new(0, math.max(16, m.TextX - m.NumberX - 6), 0, m.LinePitch - 2)
	num.BackgroundTransparency = 1
	num.TextXAlignment = Enum.TextXAlignment.Left
	num.TextColor3 = Theme.Color.DriedBlood
	num.FontFace = HAND_BOLD
	num.TextSize = m.TitleSize
	num.Text = text
	num.ZIndex = m.ZIndex + 1
	num.Parent = row
end

-- Rules in book order, in the current language; the Nightmare twist only when that's the difficulty
function RulebookSections.FormatRules(difficulty: string?): { RuleEntry }
	local list: { RuleEntry } = {}
	for _, rule in ipairs(RulesConfig) do
		local twist: string? = nil
		if difficulty == "Nightmare" and rule.NightmareTwistKey ~= nil then
			twist = i18n.Translate(rule.NightmareTwistKey)
		end
		table.insert(list, {
			Slot = rule.SlotNumber,
			Title = i18n.Translate(rule.TitleKey),
			Description = i18n.Translate(rule.DescriptionKey),
			Twist = twist,
		})
	end
	return list
end

-- Rules are a real sequence, so they keep their numbers, handwritten in the margin's red
function RulebookSections.RenderRules(scroll: ScrollingFrame, entries: { RuleEntry }, m: Metrics)
	clear(scroll)
	local width = writingWidth(scroll, m)
	for _, entry in ipairs(entries) do
		local titleLines = linesFor(entry.Title, m.TitleSize, Theme.Font.Hand, width, 2)
		local descLines = linesFor(entry.Description, m.NoteSize, Theme.Font.Hand, width, 3)
		local twistLines = if entry.Twist then linesFor(entry.Twist, Theme.TextSize.Body, Theme.Font.Hand, width, 2) else 0
		local row = ruledRow(scroll, `RuleRow_{entry.Slot}`, entry.Slot, titleLines + descLines + twistLines, m)
		marginMark(row, tostring(entry.Slot), m)
		writing(row, "RuleTitle", 0, titleLines, entry.Title, m.TitleSize, Theme.Color.Ballpoint, m)
		writing(row, "RuleDesc", titleLines * m.LinePitch, descLines, entry.Description, m.NoteSize, Theme.Color.PaperInkMuted, m)
		if entry.Twist then
			-- Nightmare twist, written underneath in the same red pen
			writing(row, "RuleTwist", (titleLines + descLines) * m.LinePitch, twistLines, entry.Twist, Theme.TextSize.Body, Theme.Color.DriedBlood, m)
		end
	end
end

-- The Index: photos pinned to the page with a post-it each (IndexBook). Call it only while the Index section is
-- shown; ClearIndex frees the live photos when it's hidden.
function RulebookSections.RenderIndex(scroll: ScrollingFrame, profile: { [string]: any }?, m: Metrics)
	IndexBook.Render(scroll, profile, { Width = m.IndexWidth, Inset = m.IndexInset, Columns = m.IndexColumns, ZIndex = m.ZIndex })
end

function RulebookSections.ClearIndex(scroll: ScrollingFrame)
	IndexBook.Clear(scroll)
end

function RulebookSections.RenderSettings(scroll: ScrollingFrame, ctx: SettingsPanel.RenderContext?, m: Metrics?)
	local resolvedMetrics = m
	if not resolvedMetrics then
		local absW = scroll.AbsoluteSize.X
		resolvedMetrics = if absW > 0 and absW < 420 then RulebookSections.NotebookMetrics else RulebookSections.DutyBookMetrics
	end
	SettingsPanel.Render(scroll, ctx, resolvedMetrics :: any)
end

function RulebookSections.ClearSettings(scroll: ScrollingFrame)
	SettingsPanel.Clear(scroll)
end

local function tabLabelFor(id: Section): string
	if id == "Rules" then
		return i18n.Translate("rulebook.tab_rules")
	elseif id == "Index" then
		return i18n.Translate("rulebook.tab_index")
	end
	return if i18n.HasKey("settings.tab") then i18n.Translate("settings.tab") else "Settings"
end

-- Two paper bookmarks that fit cleanly inside the 346px Notebook page (2 * 136 + 12 = 284px).
function RulebookSections.BuildTabs(parent: GuiObject, position: UDim2, zIndex: number, onSelect: (Section) -> ()): Tabs
	local tabWidth = 136
	local tabGap = 12
	local frame = Instance.new("Frame")
	frame.Name = "RulebookSectionTabs"
	frame.Position = position
	frame.Size = UDim2.fromOffset(2 * tabWidth + tabGap, 30)
	frame.BackgroundTransparency = 1
	frame.ZIndex = zIndex
	frame.Parent = parent

	local current: Section = "Rules"
	local buttons: { [Section]: TextButton } = {}
	local function paint()
		for id, btn in pairs(buttons) do
			local active = id == current
			btn.BackgroundColor3 = if active then Theme.Color.Cream else Theme.Color.PaperShade
			btn.TextColor3 = if active then Theme.Color.Ballpoint else Theme.Color.PaperInkMuted
			btn.FontFace = if active then HAND_BOLD else Font.fromEnum(Theme.Font.Hand)
		end
	end
	for idx, id in ipairs({ "Rules" :: Section, "Index" :: Section }) do
		local btn = Instance.new("TextButton")
		btn.Name = `SectionTab_{id}`
		btn.Position = UDim2.fromOffset((idx - 1) * (tabWidth + tabGap), 0)
		btn.Size = UDim2.fromOffset(tabWidth, 30)
		btn.AutoButtonColor = false
		btn.BorderSizePixel = 0
		btn.TextSize = Theme.TextSize.Body
		btn.TextTruncate = Enum.TextTruncate.AtEnd
		btn.Text = tabLabelFor(id)
		btn.ZIndex = zIndex
		btn.Parent = frame
		Theme.Corner(btn, 5)
		Theme.Stroke(btn, Theme.Color.Ballpoint, 1, 0.7)
		buttons[id] = btn
		btn.MouseButton1Click:Connect(function()
			if current ~= id then
				current = id
				paint()
				onSelect(current)
			end
		end)
	end
	paint()
	i18n.OnLocaleChanged(function()
		if frame.Parent then
			for id, btn in pairs(buttons) do
				btn.Text = tabLabelFor(id)
			end
		end
	end)

	return {
		Set = function(section: Section)
			current = section
			paint()
		end,
		Get = function(): Section
			return current
		end,
		Frame = frame,
	}
end

-- Small drawn icons for the bookmark tabs (same hand as the title notebook's tab icons)
local function bookmarkIcon(parent: GuiObject, section: Section, z: number)
	local wrap = Instance.new("Frame")
	wrap.Name = "Icon"
	wrap.AnchorPoint = Vector2.new(0.5, 0.5)
	wrap.Position = UDim2.fromScale(0.5, 0.48)
	wrap.Size = UDim2.fromOffset(24, 24)
	wrap.BackgroundTransparency = 1
	wrap.ZIndex = z
	wrap.Parent = parent
	local function bar(x: number, y: number, w: number, h: number, color: Color3)
		local f = Instance.new("Frame")
		f.Position = UDim2.fromOffset(x, y)
		f.Size = UDim2.fromOffset(w, h)
		f.BackgroundColor3 = color
		f.BorderSizePixel = 0
		f.ZIndex = z + 1
		f.Parent = wrap
		Theme.Corner(f, 1)
	end
	if section == "Rules" then
		-- a ruled page: the red margin and three written lines
		bar(4, 2, 2, 20, Theme.Color.DriedBlood)
		for i, w in ipairs({ 14, 12, 14 }) do
			bar(8, 2 + i * 5, w, 2, Theme.Color.Ballpoint)
		end
	elseif section == "Index" then
		-- the 3x3 index grid (the title notebook's Rulebook tab icon)
		for row = 0, 2 do
			for col = 0, 2 do
				bar(2 + col * 7, 2 + row * 7, 5, 5, if row == 0 and col == 1 then Theme.Color.DriedBlood else Theme.Color.PaperInkMuted)
			end
		end
	else
		-- three horizontal adjustment sliders with crisp thumb knobs
		bar(3, 5, 18, 2, Theme.Color.PaperInkMuted)
		bar(13, 3, 5, 6, Theme.Color.Ballpoint)
		bar(3, 11, 18, 2, Theme.Color.PaperInkMuted)
		bar(6, 9, 5, 6, Theme.Color.DriedBlood)
		bar(3, 17, 18, 2, Theme.Color.PaperInkMuted)
		bar(11, 15, 5, 6, Theme.Color.Ballpoint)
	end
end

-- Bookmark tabs sticking up from a book's top edge, like the title notebook's tab bar (TitleMenuController
-- TopTabBar): paper tabs with a drawn icon; the active one stands taller in the page's own colour so it runs into
-- the page. The parent must not clip its children while the tabs should show.
function RulebookSections.BuildBookmarkTabs(parent: GuiObject, x: number, zIndex: number, pageColor: Color3, onSelect: (Section) -> ()): Tabs
	local frame = Instance.new("Frame")
	frame.Name = "RulebookBookmarkTabs"
	frame.Position = UDim2.new(0, x, 0, -40)
	frame.Size = UDim2.fromOffset(3 * 62 + 2 * 12, 44)
	frame.BackgroundTransparency = 1
	frame.ZIndex = zIndex
	frame.Parent = parent

	local current: Section = "Rules"
	local buttons: { [Section]: TextButton } = {}
	local function paint()
		for id, btn in pairs(buttons) do
			local active = id == current
			btn.BackgroundColor3 = if active then pageColor else Theme.Color.PaperShade
			btn.Position = UDim2.new(0, btn.Position.X.Offset, 0, if active then 0 else 6)
			btn.Size = UDim2.fromOffset(62, if active then 42 else 36)
		end
	end
	for idx, id in ipairs({ "Rules" :: Section, "Index" :: Section, "Settings" :: Section }) do
		local btn = Instance.new("TextButton")
		btn.Name = `SectionTab_{id}`
		btn.Position = UDim2.fromOffset((idx - 1) * 74, 6)
		btn.Size = UDim2.fromOffset(62, 36)
		btn.AutoButtonColor = false
		btn.BorderSizePixel = 0
		btn.Text = ""
		btn.ZIndex = zIndex
		btn.Parent = frame
		Theme.Corner(btn, 6) -- paper tab, no outline (same as the title notebook)
		bookmarkIcon(btn, id, zIndex + 1)
		buttons[id] = btn
		btn.MouseButton1Click:Connect(function()
			if current ~= id then
				current = id
				paint()
				onSelect(current)
			end
		end)
	end
	paint()

	return {
		Set = function(section: Section)
			current = section
			paint()
		end,
		Get = function(): Section
			return current
		end,
		Frame = frame,
	}
end

return RulebookSections
