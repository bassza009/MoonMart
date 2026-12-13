--!strict
--[[
	Moon Mart — Viewport Fit Helper
	Panels are authored in fixed design pixels (e.g. a 640x560 summary card). On phones the screen can be
	only ~390px tall, which pushes buttons off-screen. These helpers add a UIScale that shrinks (never
	grows) a panel, or a whole layer of panels, so the design box always fits the visible GUI area.
]]

local ViewportFit = {}

local DEFAULT_MARGIN = 12
local MIN_SCALE = 0.35

local function getAvailableSize(target: GuiObject): Vector2
	local gui = target:FindFirstAncestorWhichIsA("LayerCollector")
	if gui and gui:IsA("GuiBase2d") then
		local abs = (gui :: GuiBase2d).AbsoluteSize
		if abs.X > 0 and abs.Y > 0 then
			return abs
		end
	end
	local camera = workspace.CurrentCamera
	return if camera then camera.ViewportSize else Vector2.new(1280, 720)
end

local function computeScale(available: Vector2, designWidth: number, designHeight: number, margin: number, maxScale: number?): number
	local fit = math.min(
		maxScale or 1,
		(available.X - margin * 2) / designWidth,
		(available.Y - margin * 2) / designHeight
	)
	return math.max(MIN_SCALE, fit)
end

-- Re-runs `refresh` whenever the viewport or the target's ancestry changes; cleans up with the target.
local function bindRefresh(target: GuiObject, refresh: () -> ())
	local connections: { RBXScriptConnection } = {}
	local function deferRefresh()
		task.defer(refresh)
	end

	local camera = workspace.CurrentCamera
	if camera then
		table.insert(connections, camera:GetPropertyChangedSignal("ViewportSize"):Connect(deferRefresh))
	end
	table.insert(connections, target.AncestryChanged:Connect(deferRefresh))
	table.insert(connections, target.Destroying:Connect(function()
		for _, conn in ipairs(connections) do
			conn:Disconnect()
		end
		table.clear(connections)
	end))

	refresh()
	deferRefresh()
end

local function getOrCreateScale(target: GuiObject): UIScale
	local existing = target:FindFirstChild("ViewportFitScale")
	if existing and existing:IsA("UIScale") then
		return existing
	end
	local scale = Instance.new("UIScale")
	scale.Name = "ViewportFitScale"
	scale.Parent = target
	return scale
end

--[[
	Shrinks a single fixed-size panel (and everything inside it) to fit the screen.
	Best for centered panels (AnchorPoint 0.5, 0.5), since UIScale scales around the anchor point.
]]
function ViewportFit.FitPanel(panel: GuiObject, designWidth: number, designHeight: number, margin: number?, maxScale: number?): UIScale
	local pad = margin or DEFAULT_MARGIN
	local scale = getOrCreateScale(panel)
	bindRefresh(panel, function()
		scale.Scale = computeScale(getAvailableSize(panel), designWidth, designHeight, pad, maxScale)
	end)
	return scale
end

--[[
	Creates a transparent full-screen layer whose children are authored in design pixels (offsets) and
	screen fractions (scales). The layer is sized to 1/scale of its parent and then scaled by `scale`, so it
	still covers exactly the full screen while every pixel offset inside shrinks together. Use this when
	several panels animate between offset positions that must stay aligned (e.g. a book cover + spread).
]]
function ViewportFit.CreateScaledLayer(
	parent: GuiObject,
	name: string,
	designWidth: number,
	designHeight: number,
	margin: number?,
	maxScale: number?
): Frame
	local pad = margin or DEFAULT_MARGIN
	local layer = Instance.new("Frame")
	layer.Name = name
	layer.BackgroundTransparency = 1
	layer.BorderSizePixel = 0
	layer.Position = UDim2.fromScale(0, 0)
	layer.Size = UDim2.fromScale(1, 1)
	layer.Parent = parent

	local scale = getOrCreateScale(layer)
	bindRefresh(layer, function()
		local s = computeScale(getAvailableSize(parent), designWidth, designHeight, pad, maxScale)
		scale.Scale = s
		layer.Size = UDim2.fromScale(1 / s, 1 / s)
	end)
	return layer
end

return ViewportFit
