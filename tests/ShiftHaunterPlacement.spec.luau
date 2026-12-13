-- Run against the shift map in Studio Edit or a server playtest.
return function(placement, map)
	assert(placement, "room-aware shift haunter placement is missing")
	local cases = {
		{Vector3.new(-29, 3, 7), "EmployeeRoom"},
		{Vector3.new(-29, 3, 28), "StaffRestroom"},
		{Vector3.new(-29, 3, -34), "ManagerOffice"},
		{Vector3.new(-20, 3, 2), "Corridor"},
		{Vector3.new(8, 3, -22.5), "Stockroom"},
		{Vector3.new(14.6, 3, 32), "SalesFloor"},
		{Vector3.new(-31, 3, 42), "RearExit"},
		{Vector3.new(-47, 3, 43), "BackdoorAlley"},
	}
	for i, case in ipairs(cases) do
		local position, room = case[1], case[2]
		assert(placement.RoomAt(map, position) == room, "wrong room at " .. tostring(position))
		local spot = placement.FindSpot(map, CFrame.new(position), true, Random.new(i))
		assert(spot, "no seated spot in " .. room)
		assert(placement.RoomAt(map, spot.Position) == room, "spawn crossed the boundary of " .. room)
		assert(math.abs(spot.Y) < 1, "ghost perched on a prop in " .. room)
		local toPlayer = (position - spot.Position) * Vector3.new(1, 0, 1)
		assert(toPlayer.Magnitude > 2 and spot.LookVector:Dot(toPlayer.Unit) > 0.99, "ghost must face target")
	end
end
