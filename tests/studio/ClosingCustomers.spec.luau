--!nonstrict
-- Run in the server context of a disposable Studio Play session with one client at the title screen.
-- Isolate director records and capture its delayed callbacks so each timer can be fired across dawn.
local runService = game:GetService("RunService")
assert(runService:IsStudio() and runService:IsRunning() and runService:IsServer(), "Run in Studio Play, server context")
local player = assert(game:GetService("Players"):GetPlayers()[1], "Start a Studio Play session with one client")
local services = game:GetService("ServerScriptService").ShiftServer.Services
local probe = services.NpcDirectorService:Clone()
probe.Name = "ClosingCustomersTemporaryProbe"
probe.Source = probe.Source:gsub("return NpcDirectorService%s*$", [[
	return {
		Director = NpcDirectorService,
		Promote = promoteToCounterHead,
		Lanes = StoreNavigationGraph.CashierLanes,
		SetTestDependencies = function(power)
			StorePower = power
			isInsideCounter = function() return true end
		end,
	}
]])
probe.Parent = services

local originalCutoff = workspace:GetAttribute("NpcSpawningClosed")
local originalClosing = workspace:GetAttribute("ShiftClosing")
local director
local ok, failure = pcall(function()
	local access = require(probe)
	director = access.Director
	local timers = {}
	local served = 0
	local orders = {}
	access.SetTestDependencies({
		IsOut = function() return false end,
		Delay = function(seconds, callback)
			timers[seconds] = callback
		end,
	})
	director:Init({
		StoreDutyService = {
			WarnIfPowerOut = function() return false end,
			GiveColdMealForOrder = function(_, _, id)
				orders[id] = true
				return true
			end,
			TryDeliverHotMeal = function(_, _, id) return orders[id] == true end,
			ClearCustomerMicrowaveOrder = function(_, id) orders[id] = nil end,
			RecordCustomerServed = function() served += 1 end,
		},
		InventoryService = {
			ConsumeMatchingBasketItems = function() return true end,
		},
	})

	workspace:SetAttribute("NpcSpawningClosed", false)
	workspace:SetAttribute("ShiftClosing", false)
	local function fixture(kind, state)
		local rec = assert(director:SpawnNpc("Normal_OfficeWorker", CFrame.new(10, 3, 20)))
		rec.EncounterType = kind
		rec.State = state
		return rec
	end

	local microwave = fixture("NormalCheckout", "Acting")
	local ghost = fixture("RelicGhost", "Queuing")
	local request = fixture("ProductRequest", "Acting")
	local browser = fixture("NormalCheckout", "Browsing")
	local arrival = fixture("NormalCheckout", "Entering")
	local paid = fixture("NormalCheckout", "Acting")
	paid.CheckoutCompleted = true
	director:EnqueueRecordAtLane(microwave, 1)
	director:EnqueueRecordAtLane(ghost, 1)
	director:EnqueueRecordAtLane(request, 2)
	access.Promote(director, microwave, access.Lanes[1])
	access.Promote(director, request, access.Lanes[2])
	director:HandlePlayerChoice(player, microwave.RuntimeId, "AcceptHeat")
	assert(microwave.State == "WaitingMicrowave" and orders[microwave.RuntimeId], "Microwave order was opened")
	assert(timers[60] and timers[80] and timers[150], "Captured checkout, product and microwave timeouts")

	workspace:SetAttribute("NpcSpawningClosed", true)
	assert(director:SpawnNpc("Normal_OfficeWorker", CFrame.new()) == nil, "Cutoff blocks new customer")
	assert(director:SpawnNpc("Ghost_RelicSeeker", CFrame.new()) == nil, "Cutoff blocks new ghost")
	assert(director:GetActiveNpcs()[ghost.RuntimeId] == ghost, "Cutoff preserves present encounter until dawn")

	workspace:SetAttribute("ShiftClosing", true)
	director:BeginClosing()
	assert(director:GetActiveNpcs()[ghost.RuntimeId] == nil, "Dawn clears ghost encounter")
	assert(microwave.State == "WaitingMicrowave" and orders[microwave.RuntimeId], "Ghost behind lane head leaves the meal order intact")
	assert(director:GetPendingCheckoutCount() == 4, "Count includes arrivals, browsers, requests and meal orders")

	timers[80]()
	timers[150]()
	director:HandlePlayerChoice(player, request.RuntimeId, "RefuseRequest")
	assert(request.State == "Acting", "Closing protects basket orders")
	assert(microwave.State == "WaitingMicrowave" and orders[microwave.RuntimeId], "Closing protects the warming order")
	assert(director:GetPendingCheckoutCount() == 4, "Expired timers and refusal cannot satisfy closing")

	director:HandlePlayerChoice(player, request.RuntimeId, "DeliverBasket")
	assert(request.CheckoutCompleted and request.State == "Acting", "Paid customer counts before walking away")
	director:StartLeaveStore(request)
	director:EnqueueRecordAtLane(browser, 2)
	access.Promote(director, browser, access.Lanes[2])
	timers[60]()
	assert(browser.State == "Acting" and director:GetPendingCheckoutCount() == 3, "A browser can reach checkout without abandoning it")
	director:HandlePlayerChoice(player, microwave.RuntimeId, "GiveHotMeal")
	director:HandlePlayerChoice(player, browser.RuntimeId, "Checkout")
	assert(served == 3 and director:GetPendingCheckoutCount() == 1, "Service counts immediately, with an arrival still pending")
	director:HandlePlayerChoice(player, request.RuntimeId, "DeliverBasket")
	assert(served == 3, "Completed requests cannot be counted twice")
end)

if director then
	director:ResetForNewShift()
end
workspace:SetAttribute("NpcSpawningClosed", originalCutoff)
workspace:SetAttribute("ShiftClosing", originalClosing)
probe:Destroy()
assert(ok, tostring(failure))
return { passed = true }
