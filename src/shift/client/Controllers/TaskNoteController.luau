--!strict
--[[
	Moon Mart — Current-task note (docs/23 D)
	A small duty-paper note pinned with a red pushpin at the middle of the left edge. It shows only the tasks of the
	moment: the tutorial's steps (sent by the server through CutsceneCommand Type "TaskNote") and, in every shift,
	customer fetch requests (NPC models tagged "MoonMartFetchRequest" by NpcDirectorService). Done lines get the red
	strike-through like the duty note, then fade; with no task left the note slides away to the left.
	Hidden while viewing CCTV, during a customer dialogue and in the title menu. Movable in the HUD layout editor.

	Server payloads (CutsceneCommand, Type = "TaskNote"):
	  { Op = "Set", Id = "tut_uniform", Key = "tut.task_uniform", Args = { ... }? } -- add or update a line
	  { Op = "Done", Id = "tut_uniform" }   -- strike it through, then it fades
	  { Op = "Remove", Id = "tut_uniform" } -- fade it out without a strike
	  { Op = "Clear" }
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local HudLayoutStore = require(Shared.UI.HudLayoutStore)
local Remotes = require(Shared.Network.Remotes)
local Theme = require(Shared.UI.Theme)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local PosDayCard = require(script.Parent.PosDayCard)
local StoryDialogue = require(script.Parent.StoryDialogue)

type ServiceRegistry = Types.ServiceRegistry

local TaskNoteController = {
	Name = "TaskNoteController",
}

local FETCH_TAG = "MoonMartFetchRequest"
local LAYOUT_ID = "TaskNote"
local NOTE_W = 270
local HEADER_H = 40
local DONE_FADE_DELAY = 1.6
local DONE_TEXT_ALPHA = 0.35
local TEXT_W = NOTE_W - 32 - 18 -- paper padding, then the bullet column
local ROW_MIN_H = 26

type Line = {
	Id: string,
	Key: string?, -- i18n key (re-translated when the language changes)
	Args: { [string]: any }?,
	FetchKeys: { string }?, -- product name keys of a fetch request
	Text: string?, -- literal text
	Done: boolean,
	Leaving: boolean,
	Order: number,
	Row: Frame?,
	Label: TextLabel?,
	Strike: Frame?,
}

local localPlayer = Players.LocalPlayer
local atmosphereController: any = nil
local cctvController: any = nil
local interactController: any = nil

local screenGui: ScreenGui? = nil
local mount: Frame? = nil
local paper: Frame? = nil
local rowsHolder: Frame? = nil
local headerLabel: TextLabel? = nil

local lines: { [string]: Line } = {}
local orderCounter = 0
local tempHidden = false
local blocked = false -- CCTV, a customer dialogue or the title menu
local slidOut = true
local slidingOut = false
local slideToken = 0

local function lineText(line: Line): string
	if line.FetchKeys then
		local names: { string } = {}
		for _, k in ipairs(line.FetchKeys) do
			table.insert(names, i18n.Translate(k))
		end
		return i18n.Translate("task.fetch_items", { items = table.concat(names, ", ") })
	end
	if line.Key then
		local args: { [string]: string | number } = {}
		if line.Args then
			for k, v in pairs(line.Args) do
				args[tostring(k)] = if type(v) == "number" then v else tostring(v)
			end
		end
		return i18n.Translate(line.Key, args)
	end
	return line.Text or ""
end

local function liveLineCount(): number
	local n = 0
	for _, line in pairs(lines) do
		if not line.Leaving then
			n += 1
		end
	end
	return n
end

local function applyLayout()
	local m, p = mount, paper
	if not m or not p then
		return
	end
	local h = math.max(HEADER_H + 20, p.AbsoluteSize.Y)
	local s = m:FindFirstChild("CustomHudScale")
	if s and s:IsA("UIScale") and s.Scale > 0 then
		h = h / s.Scale
	end
	HudLayoutStore.ApplyGuiTransform(m, LAYOUT_ID, Vector2.new(0, 0.5), UDim2.new(0, 16, 0.5, -24), UDim2.fromOffset(NOTE_W, math.ceil(h)))
end

local function offscreenX(): number
	local m = mount
	if not m then
		return -(NOTE_W + 60)
	end
	return -(m.AbsolutePosition.X + NOTE_W + 60)
end

local function refreshVisibility()
	local gui = screenGui
	if not gui then
		return
	end
	gui.Enabled = not tempHidden and not blocked and (liveLineCount() > 0 or not slidOut)
end

local function slide(show: boolean)
	local p = paper
	if not p then
		return
	end
	if show then
		-- Wait until nothing covers the note (CCTV, a dialogue, the menu) so the slide-in is seen; Heartbeat retries
		if blocked or tempHidden or (not slidOut and not slidingOut) then
			return
		end
		slideToken += 1
		local fromOutside = slidOut
		slidOut, slidingOut = false, false
		refreshVisibility()
		applyLayout()
		if fromOutside then
			p.Position = UDim2.fromOffset(offscreenX(), 0)
		end
		TweenService:Create(p, TweenInfo.new(0.38, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Position = UDim2.fromOffset(0, 0),
		}):Play()
		if fromOutside and atmosphereController and atmosphereController.PlaySfx then
			pcall(function()
				atmosphereController:PlaySfx("SfxPageFlip", nil, 1.25)
			end)
		end
	else
		if slidOut or slidingOut then
			return
		end
		slideToken += 1
		local myToken = slideToken
		slidingOut = true
		TweenService:Create(p, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.fromOffset(offscreenX(), 0),
		}):Play()
		task.delay(0.32, function()
			if myToken == slideToken then
				slidOut, slidingOut = true, false
				refreshVisibility()
			end
		end)
	end
end

local function destroyRow(line: Line)
	if line.Row then
		line.Row:Destroy()
	end
	line.Row, line.Label, line.Strike = nil, nil, nil
end

-- Width of a run of text in the note's hand (or its line height with height = true)
local function textWidth(text: string, height: boolean?): number
	local ok, b = pcall(function()
		return TextService:GetTextSize(text, Theme.TextSize.Label, Theme.Font.Hand, Vector2.new(10000, 2000))
	end)
	if not ok then
		return if height then 20 else 8 * #text
	end
	return if height then b.Y else b.X
end

-- The widths of the lines a text wraps into on the note (words break at spaces, like the label does)
local function wrapWidths(text: string): { number }
	local widths: { number } = {}
	local current = ""
	for word in string.gmatch(text, "%S+") do
		local candidate = if current == "" then word else current .. " " .. word
		if current ~= "" and textWidth(candidate) > TEXT_W then
			table.insert(widths, textWidth(current))
			current = word
		else
			current = candidate
		end
	end
	if current ~= "" then
		table.insert(widths, textWidth(current))
	end
	if #widths == 0 then
		table.insert(widths, 0)
	end
	return widths
end

-- Wrapped Thai text doesn't grow an AutomaticSize label reliably, so each row is measured
local function sizeRow(line: Line)
	local row, lbl = line.Row, line.Label
	if not row or not lbl then
		return
	end
	local ok, bounds = pcall(function()
		return TextService:GetTextSize(lbl.Text, Theme.TextSize.Label, Theme.Font.Hand, Vector2.new(TEXT_W, 2000))
	end)
	local h = if ok then math.max(ROW_MIN_H, math.ceil(bounds.Y) + 6) else ROW_MIN_H
	lbl.Size = UDim2.new(1, -18, 0, h)
	row.Size = UDim2.new(1, 0, 0, h)
end

local function buildRow(line: Line)
	local holder = rowsHolder
	if not holder then
		return
	end
	local row = Instance.new("Frame")
	row.Name = `TaskLine_{line.Id}`
	row.LayoutOrder = line.Order
	row.Size = UDim2.new(1, 0, 0, ROW_MIN_H)
	row.BackgroundTransparency = 1
	row.ZIndex = 5
	row.Parent = holder

	local dot = Instance.new("Frame")
	dot.Name = "Bullet"
	dot.Position = UDim2.fromOffset(4, 9)
	dot.Size = UDim2.fromOffset(6, 6)
	dot.BackgroundColor3 = Theme.Color.DriedBlood
	dot.BorderSizePixel = 0
	dot.ZIndex = 6
	dot.Parent = row
	Theme.Round(dot)

	local lbl = Instance.new("TextLabel")
	lbl.Name = "TaskText"
	lbl.Position = UDim2.fromOffset(18, 0)
	lbl.Size = UDim2.new(1, -18, 0, ROW_MIN_H)
	lbl.BackgroundTransparency = 1
	lbl.FontFace = Theme.FontFace.Hand
	lbl.TextSize = Theme.TextSize.Label
	lbl.TextColor3 = Theme.Color.Ballpoint
	lbl.TextWrapped = true
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextYAlignment = Enum.TextYAlignment.Top
	lbl.Text = lineText(line)
	lbl.ZIndex = 6
	lbl.Parent = row

	-- Angled pen strike over the first text line, drawn left to right when the task is done
	local strike = Instance.new("Frame")
	strike.Name = "StrikeLine"
	strike.Position = UDim2.fromOffset(16, 11)
	strike.Size = UDim2.new(0, 0, 0, 2)
	strike.Rotation = -0.8
	strike.BackgroundColor3 = Theme.Color.DriedBlood
	strike.BorderSizePixel = 0
	strike.ZIndex = 7
	strike.Parent = row

	line.Row, line.Label, line.Strike = row, lbl, strike
	sizeRow(line)
end

local function fadeOutLine(line: Line, delaySeconds: number)
	line.Leaving = true
	local id = line.Id
	task.delay(delaySeconds, function()
		local current = lines[id]
		if current ~= line then
			return
		end
		local lbl = line.Label
		if lbl then
			TweenService:Create(lbl, TweenInfo.new(0.45), { TextTransparency = 1 }):Play()
		end
		if line.Row then
			for _, d in ipairs(line.Row:GetDescendants()) do
				if d:IsA("TextLabel") and d ~= lbl then
					TweenService:Create(d, TweenInfo.new(0.45), { TextTransparency = 1 }):Play()
				elseif d:IsA("Frame") then
					TweenService:Create(d, TweenInfo.new(0.45), { BackgroundTransparency = 1 }):Play()
				end
			end
		end
		task.wait(0.47)
		if lines[id] ~= line then
			return
		end
		lines[id] = nil
		destroyRow(line)
		if liveLineCount() == 0 then
			slide(false)
		end
		task.defer(applyLayout)
	end)
	if liveLineCount() == 0 then
		-- the last task: let the strike show, then the whole note goes
		task.delay(delaySeconds + 0.1, function()
			if liveLineCount() == 0 then
				slide(false)
			end
		end)
	end
end

local function buildUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartTaskNote")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartTaskNote"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 6
	gui.Enabled = false
	gui.Parent = pg
	screenGui = gui

	local m = Instance.new("Frame")
	m.Name = "TaskNoteMount"
	m.AnchorPoint = Vector2.new(0, 0.5)
	m.Position = UDim2.new(0, 16, 0.5, -24)
	m.Size = UDim2.fromOffset(NOTE_W, 120)
	m.BackgroundTransparency = 1
	m.Parent = gui
	mount = m

	-- Soft shadow under the paper (a sibling: a child would draw over the paper); it follows the paper's slide
	local shadow = Instance.new("Frame")
	shadow.Name = "PaperShadow"
	shadow.Size = UDim2.fromOffset(NOTE_W, HEADER_H + 20)
	shadow.Position = UDim2.fromOffset(-(NOTE_W + 60) + 5, 6)
	shadow.Rotation = 1.2
	shadow.BackgroundColor3 = Theme.Color.Soot
	shadow.BackgroundTransparency = 0.55
	shadow.BorderSizePixel = 0
	shadow.ZIndex = 1
	shadow.Parent = m
	Theme.Corner(shadow, 4)

	local p = Instance.new("Frame")
	p.Name = "TaskNotePaper"
	p.Size = UDim2.fromOffset(NOTE_W, HEADER_H + 20)
	p.Position = UDim2.fromOffset(-(NOTE_W + 60), 0)
	p.Rotation = 1.2
	p.BackgroundColor3 = Theme.Color.DutyPaper
	p.BackgroundTransparency = Theme.Alpha.Paper
	p.BorderSizePixel = 0
	p.ZIndex = 2
	p.Parent = m
	Theme.Corner(p, 2)
	Theme.SketchBorder(p, Theme.Color.Ballpoint, 0.24, 4, 2)
	paper = p
	p:GetPropertyChangedSignal("Position"):Connect(function()
		shadow.Position = p.Position + UDim2.fromOffset(5, 6)
	end)
	p:GetPropertyChangedSignal("Size"):Connect(function()
		shadow.Size = p.Size
	end)

	local header = Instance.new("TextLabel")
	header.Name = "TaskNoteHeader"
	header.Position = UDim2.fromOffset(16, 8)
	header.Size = UDim2.new(1, -56, 0, 26)
	header.BackgroundTransparency = 1
	header.FontFace = Theme.FontFace.HandBold
	header.TextSize = Theme.TextSize.Lead
	header.TextColor3 = Theme.Color.Ballpoint
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.Text = i18n.Translate("task.note_title")
	header.ZIndex = 5
	header.Parent = p
	headerLabel = header
	Theme.SketchRule(p, UDim2.fromOffset(14, HEADER_H - 8), UDim2.new(1, -52, 0, 4), Theme.Color.Ballpoint, 0.4, 5, "TaskNoteHeaderRule")

	-- Red pushpin in the top-right corner: shadow, head, glint
	local pinShadow = Instance.new("Frame")
	pinShadow.Name = "PinShadow"
	pinShadow.AnchorPoint = Vector2.new(0.5, 0.5)
	pinShadow.Position = UDim2.new(1, -18, 0, 16)
	pinShadow.Size = UDim2.fromOffset(16, 10)
	pinShadow.BackgroundColor3 = Theme.Color.Soot
	pinShadow.BackgroundTransparency = 0.6
	pinShadow.BorderSizePixel = 0
	pinShadow.ZIndex = 8
	pinShadow.Parent = p
	Theme.Round(pinShadow)
	local pin = Instance.new("Frame")
	pin.Name = "Pushpin"
	pin.AnchorPoint = Vector2.new(0.5, 0.5)
	pin.Position = UDim2.new(1, -22, 0, 11)
	pin.Size = UDim2.fromOffset(18, 18)
	pin.BackgroundColor3 = Theme.Color.DriedBlood
	pin.BorderSizePixel = 0
	pin.ZIndex = 9
	pin.Parent = p
	Theme.Round(pin)
	Theme.Stroke(pin, Color3.fromRGB(110, 12, 20), 1.5)
	local glint = Instance.new("Frame")
	glint.Name = "Glint"
	glint.Position = UDim2.fromOffset(4, 3)
	glint.Size = UDim2.fromOffset(5, 5)
	glint.BackgroundColor3 = Theme.Color.TubeLight
	glint.BackgroundTransparency = 0.35
	glint.BorderSizePixel = 0
	glint.ZIndex = 10
	glint.Parent = pin
	Theme.Round(glint)

	local holder = Instance.new("Frame")
	holder.Name = "TaskLines"
	holder.Position = UDim2.fromOffset(16, HEADER_H)
	holder.Size = UDim2.new(1, -32, 0, 0)
	holder.BackgroundTransparency = 1
	holder.ZIndex = 5
	holder.Parent = p
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 6)
	list.Parent = holder
	rowsHolder = holder
	-- The paper grows with its lines (sizes in unscaled px: the HUD layout editor may scale the mount)
	list:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
		local s = m:FindFirstChild("CustomHudScale")
		local k = if s and s:IsA("UIScale") and s.Scale > 0 then s.Scale else 1
		local contentH = math.ceil(list.AbsoluteContentSize.Y / k)
		holder.Size = UDim2.new(1, -32, 0, contentH)
		p.Size = UDim2.fromOffset(NOTE_W, HEADER_H + math.max(contentH, 26) + 14)
	end)

	p:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyLayout)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyLayout)
	local unsubLayout = HudLayoutStore.OnChanged(function()
		task.defer(applyLayout)
	end)
	gui.Destroying:Connect(unsubLayout)
	applyLayout()
end

-- Adds a line or updates its text (a done line comes back as not done)
function TaskNoteController:SetLine(id: string, spec: { Key: string?, Args: { [string]: any }?, Text: string?, FetchKeys: { string }? })
	local line = lines[id]
	if line and line.Leaving then
		lines[id] = nil
		destroyRow(line)
		line = nil
	end
	if not line then
		orderCounter += 1
		local newLine: Line = {
			Id = id,
			Done = false,
			Leaving = false,
			Order = orderCounter,
		}
		lines[id] = newLine
		line = newLine
	end
	local l = line :: Line
	l.Key, l.Args, l.Text, l.FetchKeys = spec.Key, spec.Args, spec.Text, spec.FetchKeys
	l.Done = false
	if not l.Row then
		buildRow(l)
	elseif l.Label then
		l.Label.Text = lineText(l)
		l.Label.TextTransparency = 0
		sizeRow(l)
		if l.Strike then
			l.Strike.Size = UDim2.new(0, 0, 0, 2)
		end
	end
	slide(true)
	task.defer(applyLayout)
end

-- Strikes the line through in red, then fades it out
function TaskNoteController:CompleteLine(id: string)
	local line = lines[id]
	if not line or line.Done or line.Leaving then
		return
	end
	line.Done = true
	local strike, lbl, row = line.Strike, line.Label, line.Row
	if strike and lbl and row then
		-- One pen stroke per wrapped line, drawn one after another
		local widths = wrapWidths(lbl.Text)
		local lineH = textWidth("Ag", true)
		for i, lineW in ipairs(widths) do
			local bar = strike
			if i > 1 then
				bar = strike:Clone()
				bar.Name = `StrikeLine_{i}`
				bar.Position = UDim2.fromOffset(16, 11 + (i - 1) * lineH)
				bar.Size = UDim2.new(0, 0, 0, 2)
				bar.Parent = row
			end
			TweenService:Create(bar, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, (i - 1) * 0.18), {
				Size = UDim2.new(0, math.min(lineW + 6, TEXT_W), 0, 2),
			}):Play()
		end
		TweenService:Create(lbl, TweenInfo.new(0.4), { TextTransparency = DONE_TEXT_ALPHA }):Play()
	end
	if atmosphereController and atmosphereController.PlaySfx then
		pcall(function()
			atmosphereController:PlaySfx("SfxPageFlip", nil, 1.5, 0.25, 0.35)
		end)
	end
	fadeOutLine(line, DONE_FADE_DELAY)
end

-- Fades the line out without a strike (a request that failed or went away)
function TaskNoteController:RemoveLine(id: string)
	local line = lines[id]
	if not line or line.Leaving then
		return
	end
	fadeOutLine(line, 0)
end

function TaskNoteController:Clear()
	for id, line in pairs(lines) do
		destroyRow(line)
		lines[id] = nil
	end
	slideToken += 1
	slidOut, slidingOut = true, false
	if paper then
		paper.Position = UDim2.fromOffset(offscreenX(), 0)
	end
	refreshVisibility()
end

function TaskNoteController:HasLines(): boolean
	return liveLineCount() > 0
end

function TaskNoteController:SetTemporarilyHidden(hidden: boolean)
	tempHidden = hidden
	refreshVisibility()
end

-- Fetch requests: NpcDirectorService tags the customer once the request has been heard (attributes FetchItems =
-- product name keys joined by "|", FetchState = "Done" once delivered); the tag goes when the customer leaves.
local fetchConns: { [Instance]: RBXScriptConnection } = {}

local function fetchLineId(model: Instance): string
	local rid = model:GetAttribute("FetchRuntimeId")
	return "fetch:" .. (if type(rid) == "string" and rid ~= "" then rid else model:GetFullName())
end

local function readFetchKeys(model: Instance): { string }
	local raw = model:GetAttribute("FetchItems")
	local keys: { string } = {}
	if type(raw) == "string" then
		for k in string.gmatch(raw, "[^|]+") do
			table.insert(keys, k)
		end
	end
	return keys
end

local function onFetchTagged(model: Instance)
	local id = fetchLineId(model)
	local function sync()
		if model:GetAttribute("FetchState") == "Done" then
			TaskNoteController:CompleteLine(id)
		else
			local keys = readFetchKeys(model)
			if #keys > 0 then
				TaskNoteController:SetLine(id, { FetchKeys = keys })
			end
		end
	end
	if fetchConns[model] then
		fetchConns[model]:Disconnect()
	end
	fetchConns[model] = model.AttributeChanged:Connect(function(attr: string)
		if attr == "FetchState" or attr == "FetchItems" then
			sync()
		end
	end)
	sync()
end

local function onFetchUntagged(model: Instance)
	local conn = fetchConns[model]
	if conn then
		conn:Disconnect()
		fetchConns[model] = nil
	end
	local id = fetchLineId(model)
	local line = lines[id]
	if line and not line.Done then
		TaskNoteController:RemoveLine(id)
	end
end

function TaskNoteController:Init(registry: ServiceRegistry)
	atmosphereController = registry.AtmosphereAudioController
	cctvController = registry.CctvSpectatorController
	interactController = registry.InteractableUIController
end

function TaskNoteController:Start()
	buildUi()
	-- The other docs/23 story pieces get their sounds here (Day 0, the tutorial and the talks use them later)
	StoryDialogue.Attach(atmosphereController)
	PosDayCard.Attach(atmosphereController)

	i18n.OnLocaleChanged(function()
		if headerLabel then
			headerLabel.Text = i18n.Translate("task.note_title")
		end
		for _, line in pairs(lines) do
			if line.Label then
				line.Label.Text = lineText(line)
				sizeRow(line)
			end
		end
	end)

	RunService.Heartbeat:Connect(function()
		local inCctv = cctvController ~= nil and cctvController.IsViewingCctv ~= nil and cctvController:IsViewingCctv() == true
		local inDialog = interactController ~= nil and interactController.IsDialogOpen ~= nil and interactController:IsDialogOpen() == true
		local inMenu = localPlayer:GetAttribute("InTitleMenu") == true
		local nowBlocked = inCctv or inDialog or inMenu
		if nowBlocked ~= blocked then
			blocked = nowBlocked
			refreshVisibility()
			if not blocked then
				task.defer(applyLayout)
			end
		end
		if (slidOut or slidingOut) and not blocked and not tempHidden and liveLineCount() > 0 then
			slide(true)
		end
	end)

	Remotes.GetEvent("Shift", "CutsceneCommand").OnClientEvent:Connect(function(payload: { [string]: any })
		if type(payload) ~= "table" or payload.Type ~= "TaskNote" then
			return
		end
		local op = tostring(payload.Op or "")
		local id = tostring(payload.Id or "")
		if op == "Clear" then
			TaskNoteController:Clear()
		elseif id == "" then
			return
		elseif op == "Set" then
			TaskNoteController:SetLine(id, {
				Key = if type(payload.Key) == "string" then payload.Key else nil,
				Args = if type(payload.Args) == "table" then payload.Args else nil,
				Text = if type(payload.Text) == "string" then payload.Text else nil,
			})
		elseif op == "Done" then
			TaskNoteController:CompleteLine(id)
		elseif op == "Remove" then
			TaskNoteController:RemoveLine(id)
		end
	end)

	-- A new shift, the title, the lobby or the end-of-shift report: start with a clean note
	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		local phase = tostring(state.Phase or "")
		if phase == "TitleMenu" or phase == "WaitingForPlayers" or phase == "PreShift" or phase == "ShiftEnded" then
			TaskNoteController:Clear()
		end
	end)

	CollectionService:GetInstanceAddedSignal(FETCH_TAG):Connect(onFetchTagged)
	CollectionService:GetInstanceRemovedSignal(FETCH_TAG):Connect(onFetchUntagged)
	for _, model in ipairs(CollectionService:GetTagged(FETCH_TAG)) do
		task.spawn(onFetchTagged, model)
	end
end

return TaskNoteController
