--!strict
-- docs/23 C: whatever the current tutorial step needs gets an outline. Roblox Highlight, outline only, warm amber,
-- with a soft pulse. Client-side only, so each player sees only their own steps.
--
--   StoryHighlight.Set("counter", workspace.MoonMartGreybox.Counter)
--   StoryHighlight.Clear("counter")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Theme = require(ReplicatedStorage.Shared.UI.Theme)

export type HighlightOptions = {
	Color: Color3?, -- default warm amber
	ThroughWalls: boolean?, -- default true: the outline shows through other parts so the target is easy to find
	Pulse: boolean?, -- default true
}

local StoryHighlight = {}

local FOLDER_NAME = "MoonMartStoryHighlights"
local active: { [string]: { Highlight: Highlight, Tween: Tween?, Conn: RBXScriptConnection? } } = {}

local function folder(): Folder
	local f = workspace:FindFirstChild(FOLDER_NAME)
	if f and f:IsA("Folder") then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = FOLDER_NAME
	nf.Parent = workspace -- created on the client, so it never replicates
	return nf
end

function StoryHighlight.Clear(key: string)
	local entry = active[key]
	if not entry then
		return
	end
	active[key] = nil
	if entry.Tween then
		entry.Tween:Cancel()
	end
	if entry.Conn then
		entry.Conn:Disconnect()
	end
	entry.Highlight:Destroy()
end

-- Outlines target (a Model or a BasePart) under this key, replacing whatever the key outlined before
function StoryHighlight.Set(key: string, target: Instance?, opts: HighlightOptions?)
	StoryHighlight.Clear(key)
	if not target or not (target:IsA("Model") or target:IsA("BasePart")) then
		return
	end
	local o: HighlightOptions = opts or {}
	local h = Instance.new("Highlight")
	h.Name = `StoryHighlight_{key}`
	h.Adornee = target
	h.FillTransparency = 1
	h.OutlineColor = o.Color or Theme.Color.BrassLight
	h.OutlineTransparency = 0.05
	h.DepthMode = if o.ThroughWalls == false then Enum.HighlightDepthMode.Occluded else Enum.HighlightDepthMode.AlwaysOnTop
	h.Parent = folder()

	local tween: Tween? = nil
	if o.Pulse ~= false then
		tween = TweenService:Create(h, TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			OutlineTransparency = 0.6,
		})
		tween:Play()
	end
	-- The target went away (a customer left, a spill was mopped): drop the outline with it
	local conn = target.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			StoryHighlight.Clear(key)
		end
	end)
	active[key] = { Highlight = h, Tween = tween, Conn = conn }
end

function StoryHighlight.Has(key: string): boolean
	return active[key] ~= nil
end

function StoryHighlight.ClearAll()
	local keys = {}
	for k in pairs(active) do
		table.insert(keys, k)
	end
	for _, k in ipairs(keys) do
		StoryHighlight.Clear(k)
	end
end

return StoryHighlight
