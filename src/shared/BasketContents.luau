--!strict
--[[
	Moon Mart — the products sitting in a shopping basket (docs/13 D).
	Used by the first-person viewmodel (EquipmentViewController, anchored, the viewmodel moves the whole model) and
	by the third-person held basket (InventoryService, welded to the basket's root part).
	Each product is scaled to fit a quarter of the basket and set on its floor in a 2x2 grid.
]]

local BasketContents = {}

local GRID = {
	Vector2.new(-0.22, -0.2),
	Vector2.new(0.22, -0.2),
	Vector2.new(-0.22, 0.2),
	Vector2.new(0.22, 0.2),
}

-- items: basket entries with a TemplateName; templates: the folder holding the product models.
-- weldTo: weld every product part to this part (unanchored, massless) instead of anchoring them.
function BasketContents.Fill(basket: Model, items: { any }, templates: Instance?, weldTo: BasePart?): { Model }
	local made: { Model } = {}
	if not templates or #items == 0 then
		return made
	end
	local boxCF, boxSize = basket:GetBoundingBox()
	-- The handle arches above the basket, so the floor sits near the bottom of the bounding box
	local floorY = -boxSize.Y / 2 + boxSize.Y * 0.07
	local cell = math.min(boxSize.X, boxSize.Z) * 0.3
	for i = 1, math.min(#GRID, #items) do
		local name = tostring(items[i].TemplateName or "")
		local tpl = if name ~= "" then templates:FindFirstChild(name) else nil
		if tpl and tpl:IsA("Model") then
			local mini = tpl:Clone()
			mini.Name = `BasketProduct_{i}`
			for _, d in ipairs(mini:GetDescendants()) do
				if d:IsA("ProximityPrompt") or d:IsA("Light") or d:IsA("LuaSourceContainer") then
					d:Destroy()
				end
			end
			local _, size = mini:GetBoundingBox()
			local maxDim = math.max(size.X, size.Y, size.Z)
			if maxDim > 0.01 then
				mini:ScaleTo(math.max(0.01, mini:GetScale() * cell / maxDim))
			end
			local _, s2 = mini:GetBoundingBox()
			local g = GRID[i]
			local target = boxCF * CFrame.new(g.X * boxSize.X, floorY + s2.Y / 2, g.Y * boxSize.Z) * CFrame.Angles(0, i * 0.9, 0)
			mini:PivotTo(target)
			-- Line the product's own box centre up with the target (pivots aren't always centred)
			local centre = mini:GetBoundingBox()
			mini:PivotTo(mini:GetPivot() + (target.Position - centre.Position))
			for _, d in ipairs(mini:GetDescendants()) do
				if d:IsA("BasePart") then
					d.CanCollide = false
					d.CanQuery = false
					d.CanTouch = false
					d.CastShadow = false
					if weldTo then
						d.Anchored = false
						d.Massless = true
						local w = Instance.new("WeldConstraint")
						w.Part0 = weldTo
						w.Part1 = d
						w.Parent = d
					else
						d.Anchored = true
					end
				end
			end
			mini.Parent = basket
			table.insert(made, mini)
		end
	end
	return made
end

return BasketContents
