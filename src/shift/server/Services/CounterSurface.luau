--!strict
-- Counter goods use the supporting worktop, never a fixed navigation height.
local CounterSurface = {}

function CounterSurface.Resolve(counter: Instance?, requested: Vector3): Vector3
	if not counter then return requested end
	local surfaces: { Instance } = {}
	local upper, lower = -math.huge, math.huge
	for _, part in counter:GetDescendants() do
		if part:IsA("BasePart") and (part:GetAttribute("CountertopSurface") == true or part.Name:find("QuartzTop")) then
			table.insert(surfaces, part)
			local radius = part.Size.Magnitude / 2
			upper = math.max(upper, part.Position.Y + radius)
			lower = math.min(lower, part.Position.Y - radius)
		end
	end
	if #surfaces == 0 then return requested end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = surfaces
	local origin = Vector3.new(requested.X, upper + 1, requested.Z)
	local hit = workspace:Raycast(origin, Vector3.new(0, lower - upper - 2, 0), params)
	if hit and hit.Normal.Y > 0.5 then
		return Vector3.new(requested.X, hit.Position.Y, requested.Z)
	end
	return requested
end

return CounterSurface
