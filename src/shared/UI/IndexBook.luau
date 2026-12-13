--!strict
--[[
	Moon Mart — The Index pages (docs/17 C; layout from the user's sketch, 2026-11-30)
	Every entry is a photo pinned to the page with a post-it stuck across its bottom edge. The post-it carries the
	name and a one-line summary. Tapping it peels it up off the page and unfolds it over the photo with the whole
	entry; tapping again folds it back down. Only one post-it is open at a time on a page.
	Stages (docs/17 C2): not seen = black silhouette and ???; seen = photo and story, the way to survive still ???;
	survived = everything, with the related rule. Endings open when they're reached.
	Photos: ghosts and customers are a ViewportFrame of ReplicatedStorage.IndexModels[id] (IndexModels.luau on the
	server); the Shift Haunter is built from Shared.ShiftHaunterMesh; events are a CCTV still; endings a dawn sky.
	Two columns side by side, the right one a little lower (wide pages); one zig-zagging column on narrow pages.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local IndexConfig = require(script.Parent.Parent.Config.IndexConfig)
local Theme = require(script.Parent.Theme)
local i18n = require(script.Parent.Parent.i18n)

export type Layout = {
	Width: number, -- design px available for the cards
	Inset: number, -- left indent (the duty book keeps clear of its red margin and punched holes)
	Columns: number, -- 2 on the in-shift duty book, 1 on the title notebook's page
	ZIndex: number,
	Page: number?,
}

type Stage = "Unseen" | "Seen" | "Survived"

local IndexBook = {}

local HAND_BOLD = Font.new(Font.fromEnum(Theme.Font.Hand).Family, Enum.FontWeight.Bold, Enum.FontStyle.Normal)
local POSTIT = Color3.fromRGB(247, 226, 122)
local POSTIT_GLUE = Color3.fromRGB(236, 208, 96)
local PHOTO_PAPER = Color3.fromRGB(247, 245, 239)
local MUGSHOT_WALL = Color3.fromRGB(190, 194, 198)

-- the open post-it of each page (a page = one scroll)
local openNotes: { [ScrollingFrame]: () -> () } = setmetatable({}, { __mode = "k" }) :: any

local function clear(scroll: ScrollingFrame)
	openNotes[scroll] = nil -- its post-it goes with the page; nothing to fold back
	for _, ch in ipairs(scroll:GetChildren()) do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
end

local function stageOf(entry: IndexConfig.IndexEntry, profile: { [string]: any }?): (Stage, number, number)
	if not profile then
		return "Unseen", 0, 0
	end
	if entry.Category == "Endings" then
		local unlocked = type(profile.EndingsUnlocked) == "table" and profile.EndingsUnlocked[entry.Id] == true
		return if unlocked then "Survived" else "Unseen", 0, 0
	end
	local index = profile.Index
	local seen = if type(index) == "table" and type(index.Seen) == "table" then tonumber(index.Seen[entry.Id]) or 0 else 0
	local survived = if type(index) == "table" and type(index.Survived) == "table" then tonumber(index.Survived[entry.Id]) or 0 else 0
	if survived > 0 then
		return "Survived", seen, survived
	elseif seen > 0 then
		return "Seen", seen, survived
	end
	return "Unseen", seen, survived
end

local function label(parent: GuiObject, name: string, text: string, size: number, color: Color3, z: number, bold: boolean?): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Size = UDim2.new(1, 0, 0, 0)
	l.AutomaticSize = Enum.AutomaticSize.Y
	l.TextWrapped = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Top
	if bold then
		l.FontFace = HAND_BOLD
	else
		l.Font = Theme.Font.Hand
	end
	l.TextSize = size
	l.TextColor3 = color
	l.Text = text
	l.ZIndex = z
	l.Parent = parent
	return l
end

-- ------------------------------------------------------------------ photos

local function framePhoto(vp: ViewportFrame, model: Model, yaw: number)
	local world = Instance.new("WorldModel") -- skinned meshes only bend inside a WorldModel
	world.Parent = vp
	model:PivotTo(CFrame.Angles(0, math.rad(yaw), 0))
	model.Parent = world
	local cf, size = model:GetBoundingBox()
	local cam = Instance.new("Camera")
	cam.FieldOfView = 26
	-- a portrait: from the knees up, a little above centre
	local fitHeight = size.Y * 0.82
	local target = cf.Position + Vector3.new(0, size.Y * 0.1, 0)
	local dist = (fitHeight / 2) / math.tan(math.rad(cam.FieldOfView / 2)) + math.max(size.X, size.Z) * 0.5
	cam.CFrame = CFrame.lookAt(target + Vector3.new(0, size.Y * 0.04, -dist), target)
	cam.Parent = vp
	vp.CurrentCamera = cam
end

local function modelPhoto(area: Frame, entry: IndexConfig.IndexEntry, stage: Stage, z: number)
	local vp = Instance.new("ViewportFrame")
	vp.Name = "Photo3D"
	vp.Size = UDim2.fromScale(1, 1)
	vp.BackgroundColor3 = MUGSHOT_WALL
	vp.BorderSizePixel = 0
	-- not seen yet: only its black outline (the model is painted black and the lights are off)
	local unseen = stage == "Unseen"
	vp.Ambient = if unseen then Color3.new(0, 0, 0) else Color3.fromRGB(150, 148, 144)
	vp.LightColor = if unseen then Color3.new(0, 0, 0) else Color3.fromRGB(255, 242, 226)
	vp.LightDirection = Vector3.new(-0.45, -1, -0.7)
	vp.ZIndex = z
	vp.Parent = area

	local model: Model? = nil
	if entry.Photo == "Haunter" then
		local ok, rig = pcall(function()
			local Haunter = require(ReplicatedStorage.Shared.ShiftHaunter) :: any
			local r = Haunter.Create("IndexHaunter")
			Haunter.Pose(r, "IdleStanding", 0, CFrame.new())
			return r
		end)
		if ok and rig then
			model = rig.model
		end
	else
		local folder = ReplicatedStorage:FindFirstChild("IndexModels")
		local template = if folder then folder:FindFirstChild(entry.Id) else nil
		if template and template:IsA("Model") then
			model = template:Clone()
		end
	end
	if model and not unseen then
		-- realistic NPCs wear SurfaceAppearance (PBR), which a ViewportFrame doesn't draw (they come out grey):
		-- show each one's colour map as the mesh texture instead
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("SurfaceAppearance") and d.Parent and d.Parent:IsA("MeshPart") then
				local meshPart = d.Parent :: MeshPart
				pcall(function()
					local colorMap = (d :: any).ColorMap
					if type(colorMap) == "string" and colorMap ~= "" then
						meshPart.TextureID = colorMap
					end
				end)
			end
		end
	end
	if model then
		if unseen then
			for _, d in ipairs(model:GetDescendants()) do
				if d:IsA("BasePart") then
					d.Color = Color3.new(0, 0, 0)
					d.Material = Enum.Material.SmoothPlastic
					d.Reflectance = 0
					if d:IsA("MeshPart") then
						d.TextureID = ""
					end
				elseif d:IsA("SpecialMesh") then
					d.TextureId = ""
				elseif
					d:IsA("SurfaceAppearance") or d:IsA("Decal") or d:IsA("Texture") or d:IsA("Clothing")
					or d:IsA("ShirtGraphic") or d:IsA("BodyColors")
				then
					d:Destroy()
				end
			end
		end
		framePhoto(vp, model, if entry.Photo == "Haunter" then 180 else -18)
	else
		-- the model hasn't arrived (or doesn't exist): a blank print with a question mark
		local q = Instance.new("TextLabel")
		q.Size = UDim2.fromScale(1, 1)
		q.BackgroundTransparency = 1
		q.FontFace = HAND_BOLD
		q.TextSize = 34
		q.TextColor3 = Theme.Color.PaperInkMuted
		q.Text = "?"
		q.ZIndex = z + 1
		q.Parent = vp
	end
end

local function cctvPhoto(area: Frame, entry: IndexConfig.IndexEntry, stage: Stage, z: number, order: number)
	local still = Instance.new("Frame")
	still.Name = "CctvStill"
	still.Size = UDim2.fromScale(1, 1)
	still.BackgroundColor3 = Color3.fromRGB(26, 28, 30)
	still.BorderSizePixel = 0
	still.ZIndex = z
	still.Parent = area
	-- a few soft scan lines
	for i = 1, 5 do
		local line = Instance.new("Frame")
		line.Position = UDim2.fromScale(0, i / 6)
		line.Size = UDim2.new(1, 0, 0, 1)
		line.BackgroundColor3 = Theme.Color.TubeLight
		line.BackgroundTransparency = 0.9
		line.BorderSizePixel = 0
		line.ZIndex = z + 1
		line.Parent = still
	end
	local rec = Instance.new("TextLabel")
	rec.Position = UDim2.fromOffset(6, 4)
	rec.Size = UDim2.new(0.5, 0, 0, 14)
	rec.BackgroundTransparency = 1
	rec.Font = Theme.Font.Machine
	rec.TextSize = 11
	rec.TextXAlignment = Enum.TextXAlignment.Left
	rec.TextColor3 = Theme.Color.RecRed
	rec.Text = "● REC"
	rec.ZIndex = z + 2
	rec.Parent = still
	local cam = Instance.new("TextLabel")
	cam.AnchorPoint = Vector2.new(1, 0)
	cam.Position = UDim2.new(1, -6, 0, 4)
	cam.Size = UDim2.new(0.5, 0, 0, 14)
	cam.BackgroundTransparency = 1
	cam.Font = Theme.Font.Machine
	cam.TextSize = 11
	cam.TextXAlignment = Enum.TextXAlignment.Right
	cam.TextColor3 = Theme.Color.TubeMuted
	cam.Text = string.format("CAM %02d", ((order * 5) % 8) + 1)
	cam.ZIndex = z + 2
	cam.Parent = still
	local mid = Instance.new("TextLabel")
	mid.AnchorPoint = Vector2.new(0.5, 0.5)
	mid.Position = UDim2.fromScale(0.5, 0.45)
	mid.Size = UDim2.new(1, -16, 0.5, 0)
	mid.BackgroundTransparency = 1
	mid.TextWrapped = true
	mid.ZIndex = z + 2
	if stage == "Unseen" then
		mid.Font = Theme.Font.Machine
		mid.TextSize = 14
		mid.TextColor3 = Theme.Color.TubeMuted
		mid.Text = "NO SIGNAL"
	else
		mid.FontFace = HAND_BOLD
		mid.TextSize = 18
		mid.TextColor3 = Theme.Color.TubeLight
		mid.Text = i18n.Translate(entry.NameKey)
	end
	mid.Parent = still
end

local function dawnPhoto(area: Frame, stage: Stage, z: number)
	local sky = Instance.new("Frame")
	sky.Name = "DawnSky"
	sky.Size = UDim2.fromScale(1, 1)
	sky.BackgroundColor3 = Color3.new(1, 1, 1)
	sky.BorderSizePixel = 0
	sky.ZIndex = z
	sky.Parent = area
	local grad = Instance.new("UIGradient")
	grad.Rotation = 90
	grad.Color = if stage == "Unseen"
		then ColorSequence.new(Color3.fromRGB(14, 16, 26), Color3.fromRGB(34, 34, 46))
		else ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(22, 28, 58)),
			ColorSequenceKeypoint.new(0.6, Color3.fromRGB(122, 86, 118)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(242, 168, 96)),
		})
	grad.Parent = sky
	local orb = Instance.new("Frame")
	orb.AnchorPoint = Vector2.new(0.5, 0.5)
	orb.Position = UDim2.fromScale(0.72, if stage == "Unseen" then 0.32 else 0.78)
	orb.Size = UDim2.fromOffset(22, 22)
	orb.BackgroundColor3 = if stage == "Unseen" then Color3.fromRGB(200, 204, 214) else Color3.fromRGB(255, 214, 140)
	orb.BorderSizePixel = 0
	orb.ZIndex = z + 1
	orb.Parent = sky
	Theme.Round(orb)
	if stage == "Unseen" then
		local q = Instance.new("TextLabel")
		q.Size = UDim2.fromScale(1, 1)
		q.BackgroundTransparency = 1
		q.FontFace = HAND_BOLD
		q.TextSize = 34
		q.TextColor3 = Theme.Color.TubeMuted
		q.Text = "?"
		q.ZIndex = z + 2
		q.Parent = sky
	end
end

-- ------------------------------------------------------------------ the post-it

local function dangerText(danger: number): string
	if danger <= 0 then
		return ""
	end
	return string.rep("●", danger) .. string.rep("○", 3 - danger)
end

local function fullText(entry: IndexConfig.IndexEntry, stage: Stage, seen: number, survived: number): { { Kind: string, Text: string } }
	local lines: { { Kind: string, Text: string } } = {}
	local name = if stage == "Unseen" then "???" else i18n.Translate(entry.NameKey)
	table.insert(lines, { Kind = "Name", Text = name })
	if stage == "Unseen" then
		table.insert(lines, { Kind = "Muted", Text = i18n.Translate("index.unseen") })
		return lines
	end
	if entry.Danger > 0 then
		table.insert(lines, { Kind = "Danger", Text = `{i18n.Translate("index.danger")} {dangerText(entry.Danger)}` })
	end
	if entry.StoryKey then
		table.insert(lines, { Kind = "Body", Text = i18n.Translate(entry.StoryKey) })
	end
	if entry.TipKey then
		table.insert(lines, { Kind = "Heading", Text = i18n.Translate("index.tip_label") })
		if stage == "Survived" then
			table.insert(lines, { Kind = "Body", Text = i18n.Translate(entry.TipKey) })
			if #entry.RuleSlots > 0 then
				local nums = {}
				for _, n in ipairs(entry.RuleSlots) do
					table.insert(nums, tostring(n))
				end
				table.insert(lines, { Kind = "Rule", Text = i18n.Translate("index.rule_label", { n = table.concat(nums, ", ") }) })
			end
		else
			table.insert(lines, { Kind = "Muted", Text = i18n.Translate("index.tip_locked") })
		end
	end
	if entry.Category ~= "Endings" then
		table.insert(lines, { Kind = "Muted", Text = i18n.Translate("index.counts", { seen = tostring(seen), survived = tostring(survived) }) })
	end
	return lines
end

type CardGeom = {
	HomePos: UDim2,
	HomeSize: UDim2,
	HomeRot: number,
	CoverPos: UDim2,
	CoverSize: UDim2,
	PeelRot: number,
}

local function buildPostIt(scroll: ScrollingFrame, card: Frame, row: Frame, entry: IndexConfig.IndexEntry, stage: Stage, seen: number, survived: number, g: CardGeom, z: number)
	local shadow = Instance.new("Frame")
	shadow.Name = "PostItShadow"
	shadow.Position = g.HomePos + UDim2.fromOffset(3, 4)
	shadow.Size = g.HomeSize
	shadow.Rotation = g.HomeRot
	shadow.BackgroundColor3 = Theme.Color.Soot
	shadow.BackgroundTransparency = 0.78
	shadow.BorderSizePixel = 0
	shadow.ZIndex = z + 2
	shadow.Parent = card
	Theme.Corner(shadow, 2)

	local note = Instance.new("TextButton")
	note.Name = "PostIt"
	note.AutoButtonColor = false
	note.Text = ""
	note.Position = g.HomePos
	note.Size = g.HomeSize
	note.Rotation = g.HomeRot
	note.BackgroundColor3 = POSTIT
	note.BorderSizePixel = 0
	note.ClipsDescendants = true
	note.ZIndex = z + 3
	note.Parent = card
	Theme.Corner(note, 2)
	local scale = Instance.new("UIScale")
	scale.Parent = note

	local glue = Instance.new("Frame")
	glue.Name = "GlueStrip"
	glue.Size = UDim2.new(1, 0, 0, 7)
	glue.BackgroundColor3 = POSTIT_GLUE
	glue.BorderSizePixel = 0
	glue.ZIndex = z + 4
	glue.Parent = note

	-- folded: the name and the one-liner
	local short = Instance.new("Frame")
	short.Name = "Summary"
	short.Position = UDim2.fromOffset(8, 9)
	short.Size = UDim2.new(1, -16, 1, -12)
	short.BackgroundTransparency = 1
	short.ZIndex = z + 4
	short.Parent = note
	local shortList = Instance.new("UIListLayout")
	shortList.Padding = UDim.new(0, 1)
	shortList.SortOrder = Enum.SortOrder.LayoutOrder
	shortList.Parent = short
	local shortLabels: { TextLabel } = {}
	local unseen = stage == "Unseen"
	local nameLbl = label(short, "Name", if unseen then "???" else i18n.Translate(entry.NameKey), Theme.TextSize.Body, Theme.Color.Ballpoint, z + 5, true)
	nameLbl.LayoutOrder = 1
	table.insert(shortLabels, nameLbl)
	local summaryText = if unseen then "???" elseif entry.SummaryKey then i18n.Translate(entry.SummaryKey) else ""
	if summaryText ~= "" then
		local line = label(short, "Line", summaryText, Theme.TextSize.Caption, Theme.Color.PaperInkMuted, z + 5)
		line.LayoutOrder = 2
		table.insert(shortLabels, line)
	end

	-- unfolded: the whole entry (scrolls if it runs long)
	local full = Instance.new("ScrollingFrame")
	full.Name = "FullEntry"
	full.Position = UDim2.fromOffset(10, 12)
	full.Size = UDim2.new(1, -20, 1, -18)
	full.BackgroundTransparency = 1
	full.BorderSizePixel = 0
	full.ScrollBarThickness = 3
	full.ScrollBarImageColor3 = Theme.Color.PaperInkMuted
	full.AutomaticCanvasSize = Enum.AutomaticSize.Y
	full.CanvasSize = UDim2.new()
	full.Visible = false
	full.ZIndex = z + 4
	full.Parent = note
	local fullList = Instance.new("UIListLayout")
	fullList.Padding = UDim.new(0, 4)
	fullList.SortOrder = Enum.SortOrder.LayoutOrder
	fullList.Parent = full
	local fullPad = Instance.new("UIPadding")
	fullPad.PaddingRight = UDim.new(0, 8) -- keep the writing clear of the scrollbar
	fullPad.Parent = full
	local fullLabels: { TextLabel } = {}
	for i, line in ipairs(fullText(entry, stage, seen, survived)) do
		local l: TextLabel
		if line.Kind == "Name" then
			l = label(full, "Name", line.Text, Theme.TextSize.Lead, Theme.Color.Ballpoint, z + 5, true)
		elseif line.Kind == "Danger" or line.Kind == "Rule" then
			l = label(full, line.Kind, line.Text, Theme.TextSize.Body, Theme.Color.DriedBlood, z + 5, true)
		elseif line.Kind == "Heading" then
			l = label(full, "Heading", line.Text, Theme.TextSize.Body, Theme.Color.DriedBlood, z + 5, true)
		elseif line.Kind == "Muted" then
			l = label(full, "Muted", line.Text, Theme.TextSize.Caption, Theme.Color.PaperInkMuted, z + 5)
		else
			l = label(full, "Body", line.Text, Theme.TextSize.Body, Theme.Color.Ballpoint, z + 5)
		end
		l.LayoutOrder = i
		l.TextTransparency = 1
		table.insert(fullLabels, l)
	end

	local function fade(labels: { TextLabel }, to: number, seconds: number)
		for _, l in ipairs(labels) do
			TweenService:Create(l, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { TextTransparency = to }):Play()
		end
	end

	-- while it's open the card (and its row) sits above its neighbours on the page
	local baseCardZ, baseRowZ = card.ZIndex, row.ZIndex
	local open = false
	local token = 0
	local close: () -> ()

	local function expand()
		token += 1
		local my = token
		open = true
		card.ZIndex = baseCardZ + 1
		row.ZIndex = baseRowZ + 1
		-- 1) peel: the post-it lifts off the page (it turns away, grows a touch, its shadow drops) and the
		-- summary fades
		local peel = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		TweenService:Create(note, peel, { Rotation = g.PeelRot }):Play()
		TweenService:Create(scale, peel, { Scale = 1.07 }):Play()
		TweenService:Create(shadow, peel, {
			Rotation = g.PeelRot,
			Position = g.HomePos + UDim2.fromOffset(9, 12),
			BackgroundTransparency = 0.62,
		}):Play()
		fade(shortLabels, 1, 0.12)
		task.delay(0.16, function()
			if token ~= my then
				return
			end
			short.Visible = false
			full.Visible = true
			full.CanvasPosition = Vector2.zero
			-- 2) unfold over the photo, settling flat
			local unfold = TweenInfo.new(0.38, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
			TweenService:Create(note, unfold, { Position = g.CoverPos, Size = g.CoverSize, Rotation = 0 }):Play()
			TweenService:Create(scale, unfold, { Scale = 1 }):Play()
			TweenService:Create(shadow, unfold, {
				Position = g.CoverPos + UDim2.fromOffset(4, 6),
				Size = g.CoverSize,
				Rotation = 0,
				BackgroundTransparency = 0.7,
			}):Play()
			task.delay(0.2, function()
				if token == my then
					fade(fullLabels, 0, 0.18)
				end
			end)
		end)
	end

	local function collapse()
		token += 1
		local my = token
		open = false
		fade(fullLabels, 1, 0.08)
		task.delay(0.08, function()
			if token ~= my then
				return
			end
			-- 1) fold back down to its place, still lifted a little
			local fold = TweenInfo.new(0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
			TweenService:Create(note, fold, { Position = g.HomePos, Size = g.HomeSize, Rotation = g.PeelRot * 0.6 }):Play()
			TweenService:Create(scale, fold, { Scale = 1.04 }):Play()
			TweenService:Create(shadow, fold, {
				Position = g.HomePos + UDim2.fromOffset(7, 9),
				Size = g.HomeSize,
				Rotation = g.PeelRot * 0.6,
			}):Play()
			task.delay(0.3, function()
				if token ~= my then
					return
				end
				full.Visible = false
				short.Visible = true
				-- 2) press it back onto the page
				local press = TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
				TweenService:Create(note, press, { Rotation = g.HomeRot }):Play()
				TweenService:Create(scale, press, { Scale = 1 }):Play()
				TweenService:Create(shadow, press, {
					Position = g.HomePos + UDim2.fromOffset(3, 4),
					Rotation = g.HomeRot,
					BackgroundTransparency = 0.78,
				}):Play()
				fade(shortLabels, 0, 0.14)
				card.ZIndex = baseCardZ
				row.ZIndex = baseRowZ
			end)
		end)
	end

	close = function()
		if open then
			collapse()
		end
	end

	note.Activated:Connect(function()
		if open then
			collapse()
			if openNotes[scroll] == close then
				openNotes[scroll] = nil
			end
		else
			local other = openNotes[scroll]
			if other then
				other()
			end
			openNotes[scroll] = close
			expand()
		end
	end)
end

-- ------------------------------------------------------------------ the page

local function heading(scroll: ScrollingFrame, order: number, text: string, z: number, inset: number)
	local h = Instance.new("TextLabel")
	h.Name = "IndexCategory"
	h.LayoutOrder = order
	h.Size = UDim2.new(1, -8, 0, 34)
	-- the page's list layout places it, so indent with padding (Position is ignored there)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, inset)
	pad.Parent = h
	h.BackgroundTransparency = 1
	h.FontFace = HAND_BOLD
	h.TextSize = Theme.TextSize.Lead
	h.TextXAlignment = Enum.TextXAlignment.Left
	h.TextYAlignment = Enum.TextYAlignment.Bottom
	h.TextColor3 = Theme.Color.DriedBlood
	h.Text = text
	h.ZIndex = z
	h.Parent = scroll
end

-- Draws the whole Index into `scroll` (cleared first). Call it only while the Index section is shown: every
-- photo is a live ViewportFrame.
-- A category always starts on a new page, even after a partial row.
local pages = {}
for _, cat in ipairs(IndexConfig.Categories) do
	local count = 0
	for _, entry in ipairs(IndexConfig.Entries) do
		if entry.Enabled and entry.Category == cat.Id then
			if count % 4 == 0 then
				table.insert(pages, { Category = cat.Id, First = count + 1, TitleKey = cat.TitleKey })
			end
			count += 1
		end
	end
end
IndexBook.Pages = table.freeze(pages)

function IndexBook.Render(scroll: ScrollingFrame, profile: { [string]: any }?, layout: Layout)
	clear(scroll)
	local z = layout.ZIndex
	local inset = layout.Inset
	local cols = math.max(1, layout.Columns)
	local gap = 26
	local colW = math.floor((layout.Width - (cols - 1) * gap) / cols)
	local stagger = if layout.Page then 12 elseif cols == 2 then 28 else 0
	local photoW = colW - 22
	local photoH = math.floor(photoW * 0.62)
	local noteW = math.floor(colW * (if layout.Page then 0.94 else 0.68))
	local noteH = if layout.Page then 84 else 70
	local overlap = 30
	local cardH = photoH + noteH - overlap + 6

	local order = 0
	for _, cat in ipairs(IndexConfig.Categories) do
		local entries: { IndexConfig.IndexEntry } = {}
		local found = 0
		for _, e in ipairs(IndexConfig.Entries) do
			if e.Category == cat.Id and e.Enabled then
				table.insert(entries, e)
				if stageOf(e, profile) ~= "Unseen" then
					found += 1
				end
			end
		end
		local page = if layout.Page then pages[layout.Page] else nil
		if #entries > 0 and (not page or page.Category == cat.Id) then
			order += 1
			heading(scroll, order, `{i18n.Translate(cat.TitleKey)}  {found}/{#entries}`, z + 1, inset)
			local i = if page then page.First else 1
			local last = if page then math.min(i + 3, #entries) else #entries
			while i <= last do
				order += 1
				local row = Instance.new("Frame")
				row.Name = "IndexRow"
				row.LayoutOrder = order
				row.Size = UDim2.new(1, -8, 0, cardH + stagger + 20)
				row.BackgroundTransparency = 1
				row.ZIndex = z
				row.Parent = scroll
				for c = 1, cols do
					local entry = entries[i]
					if i > last or not entry then
						break
					end
					local stage, seen, survived = stageOf(entry, profile)
					-- narrow pages zig-zag: the post-it alternates sides down the page
					local onRight = if cols == 2 then c == 2 else (i % 2 == 0)
					local card = Instance.new("Frame")
					card.Name = `Entry_{entry.Id}`
					card.Position = UDim2.fromOffset(inset + (c - 1) * (colW + gap), if cols == 2 and c == 2 then stagger else 0)
					card.Size = UDim2.fromOffset(colW, cardH)
					card.BackgroundTransparency = 1
					card.ZIndex = z
					card.Parent = row

					-- the photo, pinned with a strip of tape
					local photoX = if onRight then 0 else colW - photoW
					local photo = Instance.new("Frame")
					photo.Name = "Photo"
					photo.Position = UDim2.fromOffset(photoX, 6)
					photo.Size = UDim2.fromOffset(photoW, photoH)
					photo.Rotation = if onRight then -1.2 else 1.2
					photo.BackgroundColor3 = PHOTO_PAPER
					photo.BorderSizePixel = 0
					photo.ZIndex = z + 1
					photo.Parent = card
					Theme.Stroke(photo, Theme.Color.PaperShade, 1, 0.2)
					local area = Instance.new("Frame")
					area.Name = "Print"
					area.Position = UDim2.fromOffset(7, 7)
					area.Size = UDim2.new(1, -14, 1, -14)
					area.BackgroundTransparency = 1
					area.ClipsDescendants = true
					area.ZIndex = z + 1
					area.Parent = photo
					if entry.Photo == "Model" or entry.Photo == "Haunter" then
						modelPhoto(area, entry, stage, z + 1)
					elseif entry.Photo == "Dawn" then
						dawnPhoto(area, stage, z + 1)
					else
						cctvPhoto(area, entry, stage, z + 1, i)
					end
					local tape = Instance.new("Frame")
					tape.Name = "Tape"
					tape.AnchorPoint = Vector2.new(0.5, 0.5)
					tape.Position = UDim2.new(0.5, 0, 0, 0)
					tape.Size = UDim2.fromOffset(54, 14)
					tape.Rotation = if onRight then 4 else -4
					tape.BackgroundColor3 = Theme.Color.Tape
					tape.BackgroundTransparency = Theme.Alpha.Tape
					tape.BorderSizePixel = 0
					tape.ZIndex = z + 2
					tape.Parent = photo

					-- the post-it across the photo's bottom edge, on the outer side
					local noteX = if onRight then colW - noteW else 0
					local homeRot = if onRight then 2.4 else -2.4
					buildPostIt(scroll, card, row, entry, stage, seen, survived, {
						HomePos = UDim2.fromOffset(noteX, 6 + photoH - overlap),
						HomeSize = UDim2.fromOffset(noteW, noteH),
						HomeRot = homeRot,
						CoverPos = UDim2.fromOffset(photoX - 4, 0),
						CoverSize = UDim2.fromOffset(photoW + 8, cardH),
						PeelRot = if onRight then 9 else -9,
					}, z)
					i += 1
				end
			end
		end
	end
end

-- Frees the photos when the Index section is hidden
IndexBook.Clear = clear

return IndexBook
