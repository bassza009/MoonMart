-- Companion to StoreSystems.server.luau. Runs only during the temporary Studio playtest.
local checks = {}
local failures = {}
local controllers = game.Players.LocalPlayer.PlayerScripts:WaitForChild("ShiftClient"):WaitForChild("Controllers")
local cctv = require(controllers.CctvSpectatorController)
local atmosphere = require(controllers.AtmosphereAudioController)
local function check(value, message)
	assert(value, message)
	table.insert(checks, message)
end
local function checkOff()
	for _, fixture in game.CollectionService:GetTagged("StoreLight") do
		if fixture:IsDescendantOf(workspace.MoonMartGreybox) and fixture:GetAttribute("ZoneLightsOn") == false then
			for _, light in fixture:GetDescendants() do
				assert(not light:IsA("Light") or not light.Enabled, "Client re-enabled " .. light:GetFullName())
			end
		end
	end
end
local function runPhase()
	local phase = workspace:GetAttribute("StoreFixTestPhase")
	local ok, err = pcall(function()
		if phase == "ZonesOff" then
			for _, mode in {"Blue", "Red", "Normal"} do
				atmosphere:SetLightMode(mode)
				checkOff()
				check(true, "Client switches respected in " .. mode)
			end
			cctv:EnterLiveCctvTerminal()
			task.wait(0.5)
			check(cctv:IsViewingCctv(), "CCTV opens with power")
		elseif phase == "Outage" then
			task.wait(0.6)
			check(not cctv:IsViewingCctv() and cctv:IsFeedOffline(), "Blackout exits live CCTV")
			cctv:EnterLiveCctvTerminal()
			task.wait(0.5)
			check(not cctv:IsViewingCctv(), "CCTV cannot reopen without power")
			cctv:EnterDeadSpectatorMode()
			check(cctv:IsDeadSpectator() and cctv:IsFeedOffline(), "Dead spectator receives offline feed")
		elseif phase == "Restored" then
			task.wait(0.7)
			check(cctv:IsViewingCctv() and not cctv:IsFeedOffline(), "Spectator feed returns with power")
			checkOff()
			check(true, "Client preserves switched-off zones after restoration")
		elseif phase == "Complete" then
			cctv:ResetForNewShift()
			for _, mode in {"Walk", "Sprint", "Crouch"} do
				atmosphere:PlayFootstep(mode)
				task.wait(0.04)
				local cue = game.SoundService:FindFirstChild(if mode == "Sprint" then "SfxFootstepSprint" else "SfxFootstepWalk")
				check(cue ~= nil and cue.IsLoaded and cue.IsPlaying, "Tile impact plays: " .. mode)
				task.wait(0.35)
				check(cue.Parent == nil, "Tile impact cleans up: " .. mode)
			end
		end
	end)
	if not ok then table.insert(failures, tostring(err)) end
	workspace:SetAttribute("StoreFixClientResult", game.HttpService:JSONEncode({ok=#failures==0,errors=failures,phase=phase,checks=checks}))
end
workspace:GetAttributeChangedSignal("StoreFixTestPhase"):Connect(runPhase)
