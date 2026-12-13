--!strict
--[[
	Moon Mart — Deterministic Store Aisle, 2-Lane Cashier Queue & Restroom Navigation Graph
	Routes roaming customers cleanly through the Front Glass Door, aisle corridors,
	browsing points, 2 ordered Cashier Counter queue lanes (C1_Q1..3, C2_Q1..3),
	and Staff Restroom without wall/shelf clipping.
]]

export type QueueSlotDef = {
	QueuePos: number,
	NodeId: string,
	StandPos: Vector3,
	LookAtPos: Vector3,
}

export type CashierLaneDef = {
	LaneIndex: number,
	DropPos: Vector3,
	ScannerPos: Vector3,
	LookAtPos: Vector3,
	QueueSlots: { QueueSlotDef },
}

export type CounterSlotDef = {
	SlotIndex: number,
	NodeId: string,
	StandPos: Vector3,
	DropPos: Vector3,
	LookAtPos: Vector3,
}

local Nodes: { [string]: Vector3 } = {
	OutsideSpawn = Vector3.new(35.5, 3.0, 30.0),
	FrontDoor = Vector3.new(27.0, 3.0, 30.0),

	-- South Promenade (Z = 30.0)
	A0_S = Vector3.new(-13.0, 3.0, 30.0),
	A1_S = Vector3.new(-2.0, 3.0, 30.0),
	A2_S = Vector3.new(9.0, 3.0, 30.0),
	A3_S = Vector3.new(19.5, 3.0, 30.0),

	-- Middle Cross-Aisle (Z = 4.5)
	A0_M = Vector3.new(-13.0, 3.0, 4.5),
	A1_M = Vector3.new(-2.0, 3.0, 4.5),
	A2_M = Vector3.new(9.0, 3.0, 4.5),
	A3_M = Vector3.new(19.5, 3.0, 4.5),

	-- North Freezer Promenade (Z = -12.8)
	A0_N = Vector3.new(-13.0, 3.0, -12.8),
	A1_N = Vector3.new(-2.0, 3.0, -12.8),
	A2_N = Vector3.new(9.0, 3.0, -12.8),
	A3_N = Vector3.new(19.5, 3.0, -12.8),

	-- Cashier Lane 1 Vertical Queue (Center bay, X = 14.60)
	C1_Q1 = Vector3.new(14.6, 3.0, 34.6),
	C1_Q2 = Vector3.new(14.6, 3.0, 31.5),
	C1_Q3 = Vector3.new(14.6, 3.0, 28.4),

	-- Cashier Lane 2 Vertical Queue (East bay, X = 21.00)
	C2_Q1 = Vector3.new(21.0, 3.0, 34.6),
	C2_Q2 = Vector3.new(21.0, 3.0, 31.5),
	C2_Q3 = Vector3.new(21.0, 3.0, 28.4),

	-- Legacy aliases preserved for compatibility
	Counter_1 = Vector3.new(14.6, 3.0, 34.6),
	Counter_2 = Vector3.new(21.0, 3.0, 34.6),
	Counter_3 = Vector3.new(8.8, 3.0, 34.6),

	-- Restroom Path (Rule 7)
	StaffDoor = Vector3.new(-17.0, 3.0, 30.0),
	Corridor_Mid = Vector3.new(-20.0, 3.0, 30.0),
	Corridor_South = Vector3.new(-20.0, 3.0, 39.5),
	ToiletDoorOut = Vector3.new(-30.0, 3.0, 39.5),
	RestroomInside = Vector3.new(-30.0, 3.0, 29.0),
}

local CashierLanes: { [number]: CashierLaneDef } = {
	[1] = {
		LaneIndex = 1,
		DropPos = Vector3.new(14.6, 3.06, 37.35),
		ScannerPos = Vector3.new(13.65, 3.35, 37.65),
		LookAtPos = Vector3.new(14.6, 3.0, 42.0),
		QueueSlots = {
			{ QueuePos = 1, NodeId = "C1_Q1", StandPos = Nodes.C1_Q1, LookAtPos = Vector3.new(14.6, 3.0, 42.0) },
			{ QueuePos = 2, NodeId = "C1_Q2", StandPos = Nodes.C1_Q2, LookAtPos = Vector3.new(14.6, 3.0, 38.0) },
			{ QueuePos = 3, NodeId = "C1_Q3", StandPos = Nodes.C1_Q3, LookAtPos = Vector3.new(14.6, 3.0, 38.0) },
		},
	},
	[2] = {
		LaneIndex = 2,
		DropPos = Vector3.new(21.0, 3.06, 37.35),
		ScannerPos = Vector3.new(20.05, 3.35, 37.65),
		LookAtPos = Vector3.new(21.0, 3.0, 42.0),
		QueueSlots = {
			{ QueuePos = 1, NodeId = "C2_Q1", StandPos = Nodes.C2_Q1, LookAtPos = Vector3.new(21.0, 3.0, 42.0) },
			{ QueuePos = 2, NodeId = "C2_Q2", StandPos = Nodes.C2_Q2, LookAtPos = Vector3.new(21.0, 3.0, 38.0) },
			{ QueuePos = 3, NodeId = "C2_Q3", StandPos = Nodes.C2_Q3, LookAtPos = Vector3.new(21.0, 3.0, 38.0) },
		},
	},
}

local CounterSlots: { CounterSlotDef } = {
	{
		SlotIndex = 1,
		NodeId = "C1_Q1",
		StandPos = Nodes.C1_Q1,
		DropPos = Vector3.new(14.6, 3.06, 37.35),
		LookAtPos = Vector3.new(14.6, 3.0, 42.0),
	},
	{
		SlotIndex = 2,
		NodeId = "C2_Q1",
		StandPos = Nodes.C2_Q1,
		DropPos = Vector3.new(21.0, 3.06, 37.35),
		LookAtPos = Vector3.new(21.0, 3.0, 42.0),
	},
}

local EdgePairs: { { string } } = {
	{ "OutsideSpawn", "FrontDoor" },
	{ "FrontDoor", "A3_S" },

	-- South row
	{ "A0_S", "A1_S" },
	{ "A1_S", "A2_S" },
	{ "A2_S", "A3_S" },

	-- Middle row
	{ "A0_M", "A1_M" },
	{ "A1_M", "A2_M" },
	{ "A2_M", "A3_M" },

	-- North row
	{ "A0_N", "A1_N" },
	{ "A1_N", "A2_N" },
	{ "A2_N", "A3_N" },

	-- Vertical aisles
	{ "A0_S", "A0_M" },
	{ "A0_M", "A0_N" },
	{ "A1_S", "A1_M" },
	{ "A1_M", "A1_N" },
	{ "A2_S", "A2_M" },
	{ "A2_M", "A2_N" },
	{ "A3_S", "A3_M" },
	{ "A3_M", "A3_N" },

	-- 2 Cashier lane queue graphs
	{ "A2_S", "C1_Q3" },
	{ "A3_S", "C1_Q3" },
	{ "C1_Q3", "C1_Q2" },
	{ "C1_Q2", "C1_Q1" },
	{ "C1_Q1", "A2_S" },

	{ "A3_S", "C2_Q3" },
	{ "FrontDoor", "C2_Q3" },
	{ "C2_Q3", "C2_Q2" },
	{ "C2_Q2", "C2_Q1" },
	{ "C2_Q1", "A3_S" },

	-- Legacy links
	{ "Counter_1", "C1_Q1" },
	{ "Counter_2", "C2_Q1" },
	{ "Counter_3", "A2_S" },

	-- Restroom route
	{ "A0_S", "StaffDoor" },
	{ "StaffDoor", "Corridor_Mid" },
	{ "Corridor_Mid", "Corridor_South" },
	{ "Corridor_South", "ToiletDoorOut" },
	{ "ToiletDoorOut", "RestroomInside" },
}

local Adjacency: { [string]: { string } } = {}
for nodeId in pairs(Nodes) do
	Adjacency[nodeId] = {}
end
for _, pair in ipairs(EdgePairs) do
	local a, b = pair[1], pair[2]
	if Nodes[a] and Nodes[b] then
		table.insert(Adjacency[a], b)
		table.insert(Adjacency[b], a)
	end
end

local StoreNavigationGraph = {
	Nodes = Nodes,
	CashierLanes = CashierLanes,
	CounterSlots = CounterSlots,
}

function StoreNavigationGraph.FindNearestNodeId(pos: Vector3): string
	local bestId = "A3_S"
	local bestDist = math.huge
	for nodeId, nodePos in pairs(Nodes) do
		local d = (Vector3.new(pos.X, 0, pos.Z) - Vector3.new(nodePos.X, 0, nodePos.Z)).Magnitude
		if d < bestDist then
			bestDist = d
			bestId = nodeId
		end
	end
	return bestId
end

function StoreNavigationGraph.FindNodePath(startNodeId: string, goalNodeId: string): { Vector3 }
	local startPos = Nodes[startNodeId]
	local goalPos = Nodes[goalNodeId]
	if not startPos or not goalPos then
		return {}
	end
	if startNodeId == goalNodeId then
		return { startPos }
	end

	local dist: { [string]: number } = {}
	local prev: { [string]: string } = {}
	local unvisited: { [string]: boolean } = {}

	for nodeId in pairs(Nodes) do
		dist[nodeId] = math.huge
		unvisited[nodeId] = true
	end
	dist[startNodeId] = 0

	while true do
		local current: string? = nil
		local minD = math.huge
		for nodeId in pairs(unvisited) do
			if dist[nodeId] < minD then
				minD = dist[nodeId]
				current = nodeId
			end
		end
		if not current or current == goalNodeId then
			break
		end
		unvisited[current] = nil

		local curPos = Nodes[current]
		for _, neighbor in ipairs(Adjacency[current] or {}) do
			if unvisited[neighbor] then
				local stepCost = (Nodes[neighbor] - curPos).Magnitude
				local alt = minD + stepCost
				if alt < dist[neighbor] then
					dist[neighbor] = alt
					prev[neighbor] = current
				end
			end
		end
	end

	local nodeChain: { string } = {}
	local cursor: string? = goalNodeId
	while cursor do
		table.insert(nodeChain, 1, cursor)
		if cursor == startNodeId then
			break
		end
		cursor = prev[cursor]
	end

	if nodeChain[1] ~= startNodeId then
		return { startPos, goalPos }
	end

	local result: { Vector3 } = {}
	for _, nodeId in ipairs(nodeChain) do
		table.insert(result, Nodes[nodeId])
	end
	return result
end

local function appendDeduped(points: { Vector3 }, pt: Vector3)
	local last = points[#points]
	if not last or (pt - last).Magnitude >= 0.4 then
		table.insert(points, pt)
	end
end

function StoreNavigationGraph.BuildPathToPosition(
	fromPos: Vector3,
	startNodeHint: string?,
	goalEntryNode: string,
	finalPos: Vector3?
): { Vector3 }
	local startId = if startNodeHint and Nodes[startNodeHint]
		then startNodeHint
		else StoreNavigationGraph.FindNearestNodeId(fromPos)
	local graphGoal = if Nodes[goalEntryNode] then goalEntryNode else StoreNavigationGraph.FindNearestNodeId(finalPos or fromPos)

	local waypoints: { Vector3 } = {}
	local nodePath = StoreNavigationGraph.FindNodePath(startId, graphGoal)
	for _, pt in ipairs(nodePath) do
		if (pt - fromPos).Magnitude >= 0.4 then
			appendDeduped(waypoints, pt)
		end
	end
	if finalPos then
		appendDeduped(waypoints, finalPos)
	end
	return waypoints
end

return StoreNavigationGraph
