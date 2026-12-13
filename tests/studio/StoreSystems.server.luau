-- Studio integration check: insert as a temporary Script for one playtest, then remove.
local HttpService = game:GetService("HttpService")
local checks = {}
local function check(value, message)
	assert(value, message)
	table.insert(checks, message)
end
local ok, err = pcall(function()
	task.wait(3)
	local services = game.ServerScriptService.ShiftServer.Services
	local duty = require(services.StoreDutyService)
	local power = require(services.StorePower)
	local director = require(services.EventDirectorService)
	local player = game.Players:GetPlayers()[1] or game.Players.PlayerAdded:Wait()
	local character = player.Character or player.CharacterAdded:Wait()
	local root = character:WaitForChild("HumanoidRootPart")
	local oldPose = root.CFrame
	require(services.StrikeService):RegisterPlayer(player)
	root.Anchored = true
	local map = workspace.MoonMartGreybox
	local props = map.InteriorProps
	local microwave = props.MicrowaveOven.MicrowaveUnit_1
	local function interact(target, dutyId, action)
		root.CFrame = target:GetPivot() * CFrame.new(0, 2, -2)
		task.wait(0.38)
		return duty:HandleInteractDuty(player, dutyId, target, action)
	end
	local switches = {}
	for _, sw in game.CollectionService:GetTagged("LightSwitch") do
		if sw:IsDescendantOf(map) then
			table.insert(switches, sw)
			local success, reason = interact(sw, "SecurityUtilities", "ToggleSwitch")
			assert(success, reason)
			local fixtures = 0
			for _, light in game.CollectionService:GetTagged("StoreLight") do
				if light:IsDescendantOf(map) and light:GetAttribute("ZoneId") == sw:GetAttribute("ZoneId") then
					fixtures += 1
					assert(light:GetAttribute("ZoneLightsOn") == false)
					local parts = light:GetDescendants()
					table.insert(parts, light)
					for _, part in parts do
						assert(not part:IsA("Light") or not part.Enabled, part:GetFullName())
						assert(not part:IsA("BasePart") or part.Transparency >= 0.99 or part.Material ~= Enum.Material.Neon, part:GetFullName())
					end
				end
			end
			check(fixtures > 0, "All fixtures off: " .. sw:GetAttribute("ZoneId"))
		end
	end
	check(#switches == 8, "Eight independently switched zones")
	workspace:SetAttribute("StoreFixTestPhase", "ZonesOff")
	task.wait(1)
	local given, reason = duty:GiveColdMealForOrder(player, "power-regression", "Test bento", 55)
	assert(given, reason)
	local started, startReason = interact(microwave, "MicrowaveDrinks", "PrepOrder")
	assert(started, startReason)
	check(duty:GetMealOrderStage("power-regression") == "Heating", "Microwave heats with power")
	task.wait(0.5)
	director:TriggerEvent(require(game.ReplicatedStorage.Shared.Config.EventsConfig).PowerOutage)
	local frozenTime = power.Now()
	workspace:SetAttribute("StoreFixTestPhase", "Outage")
	for _, spec in {{props.CashierCounter_Station,"Cashier","Serve"}, {microwave,"MicrowaveDrinks","PrepOrder"}} do
		local accepted, blockedReason = interact(spec[1], spec[2], spec[3])
		check(not accepted and blockedReason == "PowerOutage", spec[2] .. " blocked by server")
	end
	task.wait(6)
	check(power.IsOut() and power.Now() == frozenTime, "Power clock paused during blackout")
	check(duty:GetMealOrderStage("power-regression") == "Heating", "Cooking does not finish during blackout")
	local restored, restoreReason = interact(props.BreakerPanel, "SecurityUtilities", "ResetBreaker")
	assert(restored, restoreReason)
	check(not power.IsOut() and workspace:GetAttribute("StorePowerOut") == false, "Breaker restores power")
	workspace:SetAttribute("StoreFixTestPhase", "Restored")
	check(duty:GetMealOrderStage("power-regression") == "Heating", "Remaining cooking time resumes")
	task.wait(5)
	check(duty:GetMealOrderStage("power-regression") == "Ready", "Cooking completes after remaining powered time")
	for _, sw in switches do
		check(sw:GetAttribute("ZoneLightsOn") == false, "Switch preserved after outage: " .. sw:GetAttribute("ZoneId"))
		local success, why = interact(sw, "SecurityUtilities", "ToggleSwitch")
		assert(success, why)
	end
	workspace:SetAttribute("StoreFixTestPhase", "Complete")
	root.CFrame = oldPose
	root.Anchored = false
end)
workspace:SetAttribute("StoreFixServerResult", HttpService:JSONEncode({ok=ok, error=tostring(err), checks=checks}))
