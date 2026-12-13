--!strict
-- The sales fixtures share a room. Use the physical floors where the smaller event zones
-- overlap, or where the Stockroom event volume has been moved away from its walls.
local Placement = {}
-- The Haunter's runtime scale (9.5 studs standing); every body measurement below is for the authored size.
local SCALE: number = require(game:GetService("ReplicatedStorage").Shared.ShiftHaunter).Scale
local shellRooms = {
	{ "StockroomFloorMat", "Stockroom" },
	{ "CorridorFloorMat", "Corridor" },
	{ "SalesFloor_WhiteTile", "SalesFloor" },
}
local zoneRooms = { "EmployeeRoom", "StaffRestroom", "ManagerOffice", "BackdoorAlley", "DumpsterZone", "OutsideEntrance" }

local function containsXZ(part: BasePart, pos: Vector3, padding: number): boolean
	local p = part.CFrame:PointToObjectSpace(pos)
	return math.abs(p.X) <= part.Size.X / 2 + padding and math.abs(p.Z) <= part.Size.Z / 2 + padding
end

function Placement.RoomAt(map: Instance, position: Vector3): string
	local shell = map:FindFirstChild("BuildingShell")
	for _, area in ipairs(shellRooms) do
		local part = shell and shell:FindFirstChild(area[1])
		if part and part:IsA("BasePart") and containsXZ(part, position, 0.5) then
			return area[2]
		end
	end
	local zones = map:FindFirstChild("Zones")
	for _, name in ipairs(zoneRooms) do
		local part = zones and zones:FindFirstChild("Zone_" .. name)
		if part and part:IsA("BasePart") and containsXZ(part, position, 0) then
			-- This event volume covers both sides of the west exit door.
			if name == "BackdoorAlley" and shell then
				local door = shell:FindFirstChild("Wall_West_DoorHeader")
				local restroom = zones and zones:FindFirstChild("Zone_StaffRestroom")
				if door and door:IsA("BasePart") and restroom and restroom:IsA("BasePart")
					and position.X > door.Position.X and position.X < restroom.Position.X + restroom.Size.X / 2 then
					return "RearExit"
				end
			end
			return name
		end
	end
	return "Unmarked"
end

function Placement.FindSpot(map: Instance, target: CFrame, seated: boolean, rng: Random, character: Model?, occupied: {Vector3}?): CFrame?
	local position = target.Position
	local room = Placement.RoomAt(map, position)
	local ray = RaycastParams.new()
	ray.RespectCanCollide = true
	if character then ray.FilterDescendantsInstances = {character} end
	local occupancy = OverlapParams.new()
	occupancy.RespectCanCollide = true
	occupancy.MaxParts = 1
	local footprint = (if seated then Vector3.new(2.8, 5.5, 3.4) else Vector3.new(3.1, 7.6, 1.85)) * SCALE
	local centerZ = (if seated then -1.06 else -0.24) * SCALE
	local look = target.LookVector
	local heading = math.atan2(look.X, look.Z)
	local function trySpot(point: Vector3, checkSight: boolean): CFrame?
		if Placement.RoomAt(map, point) ~= room then return nil end
		local floor = workspace:Raycast(point + Vector3.yAxis * 0.6, Vector3.yAxis * -9, ray)
		if not floor or floor.Normal.Y < 0.9 then return nil end
		if map:FindFirstChild("InteriorProps") and floor.Instance:IsDescendantOf(map.InteriorProps) then return nil end
		local base = floor.Position
		-- Sit on a floor at foot level, never on a counter, shelf, bed or sink.
		if position.Y - base.Y < 1.7 or position.Y - base.Y > 7 then return nil end
		local toward = Vector3.new(position.X - base.X, 0, position.Z - base.Z)
		if toward.Magnitude < 2.8 * SCALE then return nil end
		local facing = CFrame.lookAt(base, base + toward)
		local body = facing * CFrame.new(0, footprint.Y / 2 + 0.14, centerZ)
		if occupied then
			for _, other in ipairs(occupied) do
				if ((other - body.Position) * Vector3.new(1, 0, 1)).Magnitude < 3.7 * SCALE then return nil end
			end
		end
		for _, sign in ipairs({-1, 1}) do
			for _, side in ipairs({-1, 1}) do
				local corner = facing:PointToWorldSpace(Vector3.new(sign * footprint.X / 2, 0, centerZ + side * footprint.Z / 2))
				if Placement.RoomAt(map, corner) ~= room then return nil end
				local support = workspace:Raycast(corner + Vector3.yAxis * 0.5, -Vector3.yAxis * 1.0, ray)
				if not support or math.abs(support.Position.Y - base.Y) > 0.35 then return nil end
			end
		end
		if #workspace:GetPartBoundsInBox(body, footprint, occupancy) > 0 then return nil end
		local eyes = position + Vector3.yAxis * 1.25
		local face = base + Vector3.yAxis * (if seated then 3.8 else 6.8) * SCALE
		if checkSight and workspace:Raycast(eyes, face - eyes, ray) then return nil end
		-- The 3rd-strike stare shows its body too, not just a head peeking over a counter
		local chest = facing:PointToWorldSpace(Vector3.new(0, 2.6 * SCALE, centerZ))
		if checkSight and seated and workspace:Raycast(eyes, chest - eyes, ray) then return nil end
		return facing
	end

	for i = 1, 72 do
		local spread = if i <= 24 then 1.12 else math.pi
		local radius = rng:NextNumber(3.5, if i <= 48 then 13 else 20)
		if seated and i <= 48 then
			-- The 3rd-strike stare: first right in front and close (5-9 studs), then the wider front arc
			spread = if i <= 24 then 0.55 else 1.12
			if i <= 24 then
				radius = rng:NextNumber(5, 9)
			end
		end
		local angle = heading + rng:NextNumber(-1, 1) * spread
		local found = trySpot(position + Vector3.new(math.sin(angle), 0, math.cos(angle)) * radius, true)
		if found then return found end
	end
	-- Exhaust a close ring in narrow rooms, any direction (the stare turns the player's view onto it): first where
	-- the player can see it whole, then anywhere. Furniture may hide a terminal apparition in that last pass, but
	-- solid walls and clutter must never force it into another room or inside a prop.
	if seated then
		for _, sight in ipairs({ true, false }) do
			for distance = 3.25, 20, 2.1 do
				for i = 0, 31 do
					local angle = heading + i * math.pi / 16
					local found = trySpot(position + Vector3.new(math.sin(angle), 0, math.cos(angle)) * distance, sight)
					if found then return found end
				end
			end
		end
	end
	return nil
end

-- docs/12 D: the Haunter knocking on the shop window from outside. A spot on the pavement just outside one of
-- the FrontGlass panes, facing in, near where a player on the sales floor is. Nil when they're elsewhere.
function Placement.FindWindowSpot(map: Instance, playerPos: Vector3, rng: Random, character: Model?): CFrame?
	local shell = map:FindFirstChild("BuildingShell")
	if not shell or Placement.RoomAt(map, playerPos) ~= "SalesFloor" then
		return nil
	end
	local ray = RaycastParams.new()
	ray.RespectCanCollide = true
	if character then
		ray.FilterDescendantsInstances = { character }
	end
	local best: CFrame? = nil
	local bestScore = math.huge
	for _, pane in ipairs(shell:GetChildren()) do
		if pane:IsA("BasePart") and string.find(pane.Name, "FrontGlass", 1, true) then
			-- The pane's thin axis is its normal; outward is the side that isn't the sales floor
			local cf, size = pane.CFrame, pane.Size
			local normal = if size.X < size.Z then cf.RightVector else cf.LookVector
			local along = if size.X < size.Z then cf.LookVector else cf.RightVector
			local halfLen = math.max(size.X, size.Z) * 0.5
			normal = Vector3.new(normal.X, 0, normal.Z).Unit
			if Placement.RoomAt(map, pane.Position + normal * 4) == "SalesFloor" then
				normal = -normal
			end
			local bottomY = pane.Position.Y - size.Y * 0.5
			for _ = 1, 6 do
				local t = math.clamp(along:Dot(playerPos - pane.Position) + rng:NextNumber(-9, 9), -halfLen + 2.5, halfLen - 2.5)
				local p = pane.Position + along * t + normal * 2.3
				-- Cast from just above the pavement (the canopy roof is overhead)
				local floor = workspace:Raycast(Vector3.new(p.X, bottomY + 4, p.Z), Vector3.new(0, -10, 0), ray)
				if floor and floor.Normal.Y > 0.85 then
					local base = floor.Position
					local dist = (Vector3.new(base.X, playerPos.Y, base.Z) - playerPos).Magnitude
					if dist > 6 and dist < 55 then
						local score = dist + rng:NextNumber(0, 6)
						if score < bestScore then
							bestScore = score
							best = CFrame.lookAt(base, base - normal)
						end
					end
				end
			end
		end
	end
	return best
end

return Placement
