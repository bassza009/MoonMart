-- Temporary Play-mode QA driver (Server). Verifies gameplay invariants, store walls/floor/lights,
-- power outage lockout, hide spots, and shift end/restart flow against the live ShiftServer VM.
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local checks = {}
local failures = {}
local stateSnapshots = {}

local function check(cond, msg)
	if not cond then
		table.insert(failures, "SERVER FAIL: " .. tostring(msg))
		error("QA assertion failed: " .. tostring(msg), 2)
	end
	table.insert(checks, tostring(msg))
end

local qaChannel = ReplicatedStorage:FindFirstChild("_GameQAChannel")
if qaChannel then
	qaChannel:Destroy()
end
qaChannel = Instance.new("RemoteEvent")
qaChannel.Name = "_GameQAChannel"
qaChannel.Parent = ReplicatedStorage

local clientAck = nil
local clientError = nil
local clientReport = nil

qaChannel.OnServerEvent:Connect(function(_sender, kind, payload, extra)
	if kind == "Ack" then
		clientAck = payload
		if type(extra) == "string" and extra ~= "" then
			pcall(function()
				clientReport = HttpService:JSONDecode(extra)
			end)
		end
	elseif kind == "Error" then
		clientError = tostring(payload)
		if type(extra) == "string" and extra ~= "" then
			pcall(function()
				clientReport = HttpService:JSONDecode(extra)
			end)
		end
	end
end)

local function waitClientPhase(expectedPhase, timeoutSec)
	local deadline = os.clock() + (timeoutSec or 15)
	while os.clock() < deadline do
		if clientAck == expectedPhase then
			return true
		end
		if clientError and clientError ~= "" then
			error("Client phase error: " .. tostring(clientError), 2)
		end
		task.wait(0.05)
	end
	error("Timed out waiting for GameQAClientAck=" .. tostring(expectedPhase), 2)
end

local ok, err = pcall(function()
	local services = ServerScriptService:WaitForChild("ShiftServer"):WaitForChild("Services")
	local shiftState = require(services:WaitForChild("ShiftStateService"))
	local storeDuty = require(services:WaitForChild("StoreDutyService"))
	local storePower = require(services:WaitForChild("StorePower"))
	local eventDirector = require(services:WaitForChild("EventDirectorService"))
	local strikeService = require(services:WaitForChild("StrikeService"))
	local ruleEngine = require(services:WaitForChild("RuleEngineService"))
	local inventoryService = require(services:WaitForChild("InventoryService"))
	local uniformService = require(services:WaitForChild("UniformService"))
	local endingService = require(services:WaitForChild("EndingService"))
	local EventsConfig = require(ReplicatedStorage.Shared.Config.EventsConfig)
	local Constants = require(ReplicatedStorage.Shared.Constants)
	local RenderGameToText = require(ServerStorage.UnitTest.RenderGameToText)

	local player = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
	local char = player.Character or player.CharacterAdded:Wait()
	local root = char:WaitForChild("HumanoidRootPart")
	local hum = char:WaitForChild("Humanoid")

	-- Wait for TitleMenu boot cleanly
	local bootDeadline = os.clock() + 12
	while shiftState:GetPhase() ~= "TitleMenu" and os.clock() < bootDeadline do
		task.wait(0.1)
	end
	check(shiftState:GetPhase() == "TitleMenu", "Server boots into TitleMenu")

	-- 1. Tell client to verify TitleMenu & Mute button, then click StartShift
	workspace:SetAttribute("GameQAPhase", "StartShift")
	waitClientPhase("StartShiftDone", 15)

	local shiftDeadline = os.clock() + 15
	while (shiftState:GetPhase() == "WaitingForPlayers" or shiftState:GetPhase() == "TitleMenu") and os.clock() < shiftDeadline do
		task.wait(0.1)
	end
	task.wait(0.3)
	check(shiftState:GetPhase() == "PreShift" or shiftState:GetPhase() == "ActiveShift", "Shift started cleanly (" .. tostring(shiftState:GetPhase()) .. ")")
	check(not root.Anchored, "Player HumanoidRootPart is unanchored after shift start")
	check(hum.WalkSpeed > 0, "Player WalkSpeed > 0 after shift start")

	local snapJson = RenderGameToText.Capture(shiftState, ruleEngine, storeDuty, strikeService, player)
	local decoded = HttpService:JSONDecode(snapJson)
	stateSnapshots.afterBoot = decoded
	check(decoded.coords == "origin:world x:east y:up z:south", "RenderGameToText includes valid coords contract")
	check(decoded.lingeringTools == 0, "No raw lingering Roblox Tools in workspace")

	-- 2. Invariant 1 + Equipment + PropToolGuard + Store Duties
	root.Anchored = true
	uniformService:ApplyUniform(player)
	check(uniformService:IsWearingUniform(player), "UniformService equips staff uniform")

	-- Verify 2-slot cap and claim/remove cleanly around each duty
	for _, slotItem in ipairs({ "Flashlight", "AnomalyGlasses", "Mop", "Broom", "StockCrate", "ColdMeal", "HotMeal" }) do
		inventoryService:RemoveEquipment(player, slotItem)
	end
	local okFlash = inventoryService:TryClaimFromStand(player, "Flashlight")
	check(okFlash, "Claimed starter equipment: Flashlight")
	local okGlasses = inventoryService:TryClaimFromStand(player, "AnomalyGlasses")
	check(okGlasses, "Claimed starter equipment: AnomalyGlasses")
	local okExtra, extraReason = inventoryService:TryAddEquipment(player, "StockCrate")
	check(not okExtra and extraReason == "SlotsFull", "2-slot cap rejects 3rd item with SlotsFull")

	inventoryService:RemoveEquipment(player, "AnomalyGlasses")
	local hasCrate = inventoryService:TryAddEquipment(player, "StockCrate")
	check(hasCrate, "Added StockCrate for restock")

	local map = workspace:WaitForChild("MoonMartGreybox")
	local props = map:WaitForChild("InteriorProps")
	local microwave = props:WaitForChild("MicrowaveOven"):WaitForChild("MicrowaveUnit_1")

	local function interactAt(target, dutyId, actionArg)
		root.CFrame = target:GetPivot() * CFrame.new(0, 2, -2)
		task.wait(0.38)
		return storeDuty:HandleInteractDuty(player, dutyId, target, actionArg)
	end

	-- Restock first shelf (consumes StockCrate, freeing slot 2)
	local shelves = CollectionService:GetTagged(Constants.Tags.ShelfRestock)
	check(#shelves > 0, "Store has ShelfRestock fixtures")
	local firstShelf = shelves[1]
	local restockOk, restockReason = interactAt(firstShelf, "RestockStockroom", "RestockShelf")
	check(restockOk, "Shelf restock succeeded: " .. tostring(restockReason))
	check((firstShelf:GetAttribute("ShelfStockPct") or 0) == 100, "Restocked shelf at 100%")

	-- Spawn and clean a floor spill (needs Mop in slot 2)
	local okMop = inventoryService:TryClaimFromStand(player, "Mop")
	check(okMop, "Claimed Mop for CleanSpill")
	storeDuty:SpawnSpill()
	task.wait(0.1)
	local hazardsFolder = workspace:FindFirstChild("DynamicStoreHazards")
	local spillTarget = nil
	if hazardsFolder then
		for _, child in ipairs(hazardsFolder:GetChildren()) do
			if string.sub(child.Name, 1, 13) == "DynamicSpill_" then
				spillTarget = child
				break
			end
		end
	end
	check(spillTarget ~= nil, "SpawnSpill created DynamicSpill in DynamicStoreHazards")
	local cleanOk, cleanReason = interactAt(spillTarget, "CleaningMaintenance", "CleanSpill")
	check(cleanOk, "CleanSpill succeeded: " .. tostring(cleanReason))
	inventoryService:RemoveEquipment(player, "Mop")

	-- Microwave heating & cashier score/revenue
	local gaveMeal, mealErr = storeDuty:GiveColdMealForOrder(player, "qa-meal-1", "QA Bento", 65)
	check(gaveMeal, "ColdMeal issued: " .. tostring(mealErr))
	local heatOk, heatErr = interactAt(microwave, "MicrowaveDrinks", "PrepOrder")
	check(heatOk and storeDuty:GetMealOrderStage("qa-meal-1") == "Heating", "Microwave began heating order: " .. tostring(heatErr))
	task.wait(5.2)
	check(storeDuty:GetMealOrderStage("qa-meal-1") == "Ready", "Microwave completed order to Ready")
	local pickOk, pickErr = interactAt(microwave, "MicrowaveDrinks", "PrepOrder")
	check(pickOk, "Collected HotMeal from microwave: " .. tostring(pickErr))
	inventoryService:RemoveEquipment(player, "HotMeal")

	storeDuty:RecordCustomerServed(65)
	local statsNow = storeDuty:GetShiftStats()
	check(statsNow.CustomersServed >= 1 and statsNow.RevenueBaht >= 65 and statsNow.ShelvesRestocked >= 1 and statsNow.SpillsCleaned >= 1, "Score & telemetry counters increment accurately")

	-- 3. Store Floor, Walls & 8-Zone Light Switches vs Blackout
	local buildingShell = map:WaitForChild("BuildingShell")
	local whiteTile = buildingShell:FindFirstChild("SalesFloor_WhiteTile")
	check(whiteTile and whiteTile:IsA("BasePart") and whiteTile.Material == Enum.Material.CeramicTiles, "SalesFloor_WhiteTile uses CeramicTiles")
	local wallCount = 0
	for _, d in ipairs(buildingShell:GetDescendants()) do
		if d:IsA("BasePart") then
			wallCount += 1
			check(d.Anchored, "BuildingShell BasePart anchored: " .. d.Name)
			local isTrimOrStripe = d:FindFirstAncestor("DoorFrames") ~= nil or string.sub(d.Name, 1, 6) == "Decor_"
			if not isTrimOrStripe then
				check(d.CanCollide, "BuildingShell structural part CanCollide: " .. d:GetFullName())
			end
		end
	end
	check(wallCount >= 20, "BuildingShell contains expected walls & floors (" .. wallCount .. ")")

	local switches = {}
	for _, sw in ipairs(CollectionService:GetTagged(Constants.Tags.LightSwitch)) do
		if sw:IsDescendantOf(map) then
			table.insert(switches, sw)
			local sOk, sErr = interactAt(sw, "SecurityUtilities", "ToggleSwitch")
			check(sOk, "Toggled zone switch off: " .. tostring(sw:GetAttribute("ZoneId")) .. " (" .. tostring(sErr) .. ")")
			local zId = sw:GetAttribute("ZoneId")
			local offCount = 0
			for _, lt in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
				if lt:IsDescendantOf(map) and lt:GetAttribute("ZoneId") == zId then
					offCount += 1
					check(lt:GetAttribute("ZoneLightsOn") == false, "StoreLight ZoneLightsOn=false for " .. tostring(zId))
					local desc = lt:GetDescendants()
					table.insert(desc, lt)
					for _, p in ipairs(desc) do
						check(not p:IsA("Light") or not p.Enabled, "No patchy Light left Enabled in " .. p:GetFullName())
						check(not p:IsA("BasePart") or p.Transparency >= 0.99 or p.Material ~= Enum.Material.Neon, "No patchy Neon tube left lit in " .. p:GetFullName())
					end
				end
			end
			check(offCount > 0, "Zone has StoreLight fixtures: " .. tostring(zId))
		end
	end
	check(#switches == 8, "Exactly 8 LightSwitch zones verified")

	workspace:SetAttribute("GameQAPhase", "CheckLightModesPreservation")
	waitClientPhase("LightModesPreserved", 10)

	-- Re-enable zones 3..8 so zones 1..2 stay switched OFF across the upcoming blackout test
	for i = 3, #switches do
		local okPreOn = interactAt(switches[i], "SecurityUtilities", "ToggleSwitch")
		check(okPreOn, "Restored zone switch ON before blackout test: " .. tostring(switches[i]:GetAttribute("ZoneId")))
	end

	-- 4. Power Outage Lockout (Counter, CCTV, Microwave) & Breaker Reset
	workspace:SetAttribute("GameQAPhase", "OpenCctvForOutage")
	waitClientPhase("CctvOpened", 10)

	local gaveMeal2, mealErr2 = storeDuty:GiveColdMealForOrder(player, "qa-meal-2", "QA Ramen", 50)
	check(gaveMeal2, "ColdMeal #2 issued: " .. tostring(mealErr2))
	local heatOk2, heatErr2 = interactAt(microwave, "MicrowaveDrinks", "PrepOrder")
	check(heatOk2, "Microwave #2 started heating before outage: " .. tostring(heatErr2))
	task.wait(0.5)

	eventDirector:TriggerEvent(EventsConfig.PowerOutage)
	local frozenPowerNow = storePower.Now()
	task.wait(0.6)

	for _, lt in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
		if lt:IsDescendantOf(map) then
			for _, p in ipairs(lt:GetDescendants()) do
				check(not p:IsA("Light") or not p.Enabled, "Blackout disabled StoreLight " .. p:GetFullName())
			end
		end
	end

	for _, spec in ipairs({ { props.CashierCounter_Station, "Cashier", "Serve" }, { microwave, "MicrowaveDrinks", "PrepOrder" } }) do
		local okAct, reasonAct = interactAt(spec[1], spec[2], spec[3])
		check(not okAct and reasonAct == "PowerOutage", spec[2] .. " blocked with PowerOutage")
	end

	workspace:SetAttribute("GameQAPhase", "VerifyCctvBlockedInOutage")
	waitClientPhase("CctvBlockedInOutage", 10)

	task.wait(2.5)
	check(storePower.IsOut() and storePower.Now() == frozenPowerNow, "StorePower.Now stays frozen during blackout")
	check(storeDuty:GetMealOrderStage("qa-meal-2") == "Heating", "Microwave cooking pauses during blackout")

	local brOk, brErr = interactAt(props.BreakerPanel, "SecurityUtilities", "ResetBreaker")
	check(brOk and not storePower.IsOut(), "BreakerPanel restores store power: " .. tostring(brErr))
	for i = 1, 2 do
		local offZoneId = switches[i]:GetAttribute("ZoneId")
		for _, lt in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
			if lt:IsDescendantOf(map) and lt:GetAttribute("ZoneId") == offZoneId then
				check(lt:GetAttribute("ZoneLightsOn") == false, "Breaker reset preserves switched-OFF zone: " .. tostring(offZoneId))
			end
		end
	end
	for i = 3, #switches do
		local onZoneId = switches[i]:GetAttribute("ZoneId")
		for _, lt in ipairs(CollectionService:GetTagged(Constants.Tags.StoreLight)) do
			if lt:IsDescendantOf(map) and lt:GetAttribute("ZoneId") == onZoneId then
				check(lt:GetAttribute("ZoneLightsOn") ~= false, "Breaker reset restores switched-ON zone: " .. tostring(onZoneId))
			end
		end
	end
	task.wait(5.0)
	check(storeDuty:GetMealOrderStage("qa-meal-2") == "Ready", "Microwave finishes remaining cook after breaker restore")
	storeDuty:ClearCustomerMicrowaveOrder("qa-meal-2")

	workspace:SetAttribute("GameQAPhase", "VerifyRestoredClientLights")
	waitClientPhase("RestoredClientLightsOk", 10)

	-- Turn remaining switches 1..2 back ON cleanly
	for i = 1, 2 do
		local okOn = interactAt(switches[i], "SecurityUtilities", "ToggleSwitch")
		check(okOn, "Restored switch ON: " .. tostring(switches[i]:GetAttribute("ZoneId")))
	end

	-- 5. HideSpot Enter & Exit
	local hideSpots = CollectionService:GetTagged(Constants.Tags.HideSpot)
	local lockerSpot = nil
	for _, hs in ipairs(hideSpots) do
		if hs:IsDescendantOf(map) and hs:GetAttribute("HideKind") ~= "UnderCounter" and not string.find(hs.Name, "Counter") then
			lockerSpot = hs
			break
		end
	end
	check(lockerSpot ~= nil, "Found a Locker HideSpot")
	root.Anchored = false
	storeDuty:ToggleHidePlayer(player, lockerSpot)
	task.wait(1.25) -- exceeds StoreDutyService HIDE_TOGGLE_COOLDOWN (1.1s)
	check(player:GetAttribute("HidingInSpot") == true, "Player entered Locker HideSpot")
	workspace:SetAttribute("GameQAPhase", "VerifyHideView")
	waitClientPhase("HideViewOk", 10)

	storeDuty:ExitHideSpot(player)
	task.wait(1.25)
	check(player:GetAttribute("HidingInSpot") == nil, "Player exited HideSpot cleanly")
	check(not root.Anchored and hum.WalkSpeed > 0, "Movement & unanchor restored after HideSpot exit")

	-- 6. Client Mute & Footsteps
	workspace:SetAttribute("GameQAPhase", "VerifyAudioAndMute")
	waitClientPhase("AudioAndMuteOk", 12)

	-- 7. End-of-Shift Overlay, Continue (0/1) -> (1/1) & Clean Overlay Dismissal on Restart
	endingService:EvaluateAndFinish("DawnReached")
	task.wait(0.25)
	workspace:SetAttribute("GameQAPhase", "VerifyEndingAndRestart")
	waitClientPhase("EndingAndRestartOk", 20)

	local afterRestartDeadline = os.clock() + 10
	while shiftState:GetPhase() == "ShiftEnded" and os.clock() < afterRestartDeadline do
		task.wait(0.1)
	end
	check(shiftState:GetPhase() ~= "ShiftEnded", "Unanimous Continue vote restarts into new shift cleanly")
	stateSnapshots.afterRestart = HttpService:JSONDecode(RenderGameToText.Capture(shiftState, ruleEngine, storeDuty, strikeService, player))

	-- Clean up lingering tools or state before finishing
	check(stateSnapshots.afterRestart.lingeringTools == 0, "Zero lingering Tools after full QA pass")
end)

if not ok then
	table.insert(failures, tostring(err))
end

workspace:SetAttribute("GameQAServerResult", HttpService:JSONEncode({
	ok = ok and #failures == 0,
	error = if ok then nil else tostring(err),
	checks = checks,
	failures = failures,
	clientReport = clientReport,
	snapshots = stateSnapshots,
}))
if qaChannel and qaChannel.Parent then
	qaChannel:Destroy()
end
