-- Temporary Play-mode QA driver (Client). Verifies Mute button, LightMode switch preservation,
-- CCTV outage blocking, Hide camera, Footstep tile audio, and Ending/Restart UI cleanup.
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local lp = Players.LocalPlayer
local Remotes = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Network"):WaitForChild("Remotes"))
local controllers = lp:WaitForChild("PlayerScripts"):WaitForChild("ShiftClient"):WaitForChild("Controllers")
local atmosphere = require(controllers:WaitForChild("AtmosphereAudioController"))
local cctv = require(controllers:WaitForChild("CctvSpectatorController"))
local cutscene = require(controllers:WaitForChild("CutsceneController"))

local checks = {}
local failures = {}
local qaChannel = ReplicatedStorage:WaitForChild("_GameQAChannel", 15)

local function check(cond, msg)
	if not cond then
		error("CLIENT QA FAIL: " .. tostring(msg), 2)
	end
	table.insert(checks, tostring(msg))
end

local function buildReportJson(phaseName)
	return HttpService:JSONEncode({
		ok = #failures == 0,
		phase = phaseName,
		checks = checks,
		failures = failures,
	})
end

local function ack(name)
	workspace:SetAttribute("GameQAClientAck", name)
	if qaChannel then
		qaChannel:FireServer("Ack", name, buildReportJson(name))
	end
end

local function checkSwitchedOffLightsStayOff(label)
	local map = workspace:FindFirstChild("MoonMartGreybox")
	for _, fixture in ipairs(CollectionService:GetTagged("StoreLight")) do
		if fixture:IsDescendantOf(map) and fixture:GetAttribute("ZoneLightsOn") == false then
			for _, child in ipairs(fixture:GetDescendants()) do
				if child:IsA("Light") and child.Enabled then
					error("Client re-enabled switched-off light in " .. label .. ": " .. child:GetFullName(), 2)
				end
			end
		end
	end
end

local handledPhase = nil
local function handlePhase(phase)
	if not phase or phase == handledPhase then
		return
	end
	handledPhase = phase
	local ok, err = pcall(function()
		if phase == "StartShift" then
			local pg = lp:WaitForChild("PlayerGui", 10)
			local muteGui = pg:WaitForChild("MoonMartAudioMuteGui", 10)
			local muteBtn = muteGui:WaitForChild("MuteToggleButton", 5)
			check(muteBtn:IsA("GuiButton") and muteBtn.Visible, "MuteToggleButton present and visible")
			check(muteBtn.AbsoluteSize.X >= 44 and muteBtn.AbsoluteSize.Y >= 44, "MuteToggleButton meets 44x44 touch target")

			local startOk, startRes = Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("StartShift", {
				Difficulty = "Normal",
				PartyMode = "Solo",
			})
			check(startOk, "MenuAction StartShift accepted: " .. tostring(startRes))
			ack("StartShiftDone")

		elseif phase == "CheckLightModesPreservation" then
			for _, mode in ipairs({ "Blue", "Red", "Normal" }) do
				atmosphere:SetLightMode(mode)
				checkSwitchedOffLightsStayOff(mode)
				check(true, "Client respected ZoneLightsOn=false in LightMode " .. mode)
			end
			ack("LightModesPreserved")

		elseif phase == "OpenCctvForOutage" then
			cctv:EnterLiveCctvTerminal()
			task.wait(0.55)
			check(cctv:IsViewingCctv(), "CCTV opens cleanly when power is ON")
			ack("CctvOpened")

		elseif phase == "VerifyCctvBlockedInOutage" then
			task.wait(0.4)
			check(not cctv:IsViewingCctv() and cctv:IsFeedOffline(), "PowerOutage exits live CCTV and marks feed offline")
			cctv:EnterLiveCctvTerminal()
			task.wait(0.4)
			check(not cctv:IsViewingCctv(), "Cannot reopen CCTV during PowerOutage")
			ack("CctvBlockedInOutage")

		elseif phase == "VerifyRestoredClientLights" then
			task.wait(0.5)
			checkSwitchedOffLightsStayOff("RestoredAfterOutage")
			check(true, "Client keeps switched-off zones off after breaker restore")
			ack("RestoredClientLightsOk")

		elseif phase == "VerifyHideView" then
			local cam = workspace.CurrentCamera
			check(cam ~= nil and cam.CameraType == Enum.CameraType.Scriptable, "HideView sets camera Scriptable inside locker")
			ack("HideViewOk")

		elseif phase == "VerifyAudioAndMute" then
			local cam = workspace.CurrentCamera
			check(cam ~= nil and cam.CameraType == Enum.CameraType.Custom, "CameraType restored to Custom after HideSpot exit")

			-- Mute toggle [M] state verification
			check(not atmosphere:IsMuted(), "Audio starts unmuted")
			atmosphere:ToggleMute()
			check(atmosphere:IsMuted() and lp:GetAttribute("AudioMuted") == true, "ToggleMute enables mute")
			local sfxGrp = SoundService:FindFirstChild("MoonMartSfx")
			check(sfxGrp and sfxGrp:IsA("SoundGroup") and sfxGrp.Volume == 0, "SoundGroup volume drops to 0 when muted")
			atmosphere:ToggleMute()
			check((not atmosphere:IsMuted()) and lp:GetAttribute("AudioMuted") == false and sfxGrp.Volume > 0, "ToggleMute restores audio volume")

			-- Tile footstep sounds play & cleanup without overlap leak
			for _, mode in ipairs({ "Walk", "Sprint", "Crouch" }) do
				atmosphere:PlayFootstep(mode)
				task.wait(0.05)
				local expectedCue = if mode == "Sprint" then "SfxFootstepSprint" else "SfxFootstepWalk"
				local snd = SoundService:FindFirstChild(expectedCue)
				check(snd ~= nil and snd:IsA("Sound") and (snd.Playing or snd.IsPlaying), "Footstep plays for mode: " .. mode)
				task.wait(0.36)
				check(snd.Parent == nil, "Footstep sound cleans up cleanly: " .. mode)
			end
			ack("AudioAndMuteOk")

		elseif phase == "VerifyEndingAndRestart" then
			local openDeadline = os.clock() + 5
			while not cutscene:IsOverlayOpen() and os.clock() < openDeadline do
				task.wait(0.1)
			end
			check(cutscene:IsOverlayOpen(), "Ending overlay opens on EvaluateAndFinish")

			local pg = lp:WaitForChild("PlayerGui")
			local cGui = pg:WaitForChild("MoonMartCutsceneGui")
			local exCont = cGui:WaitForChild("ExcelCutsceneContainer")
			local exBtns = exCont:WaitForChild("Buttons")
			-- Wait for Excel animation (~4s for 1 row) so footer buttons appear naturally
			local btnDeadline = os.clock() + 12
			while not exBtns.Visible and os.clock() < btnDeadline do
				task.wait(0.2)
			end
			check(exBtns.Visible, "Excel ending buttons become visible cleanly")
			local nextBtn = exBtns:WaitForChild("NextShift") :: TextButton
			local menuBtn = exBtns:WaitForChild("Menu") :: TextButton
			local fitScaleObj = exCont:FindFirstChild("ViewportFitScale")
			local fitScale = if fitScaleObj and fitScaleObj:IsA("UIScale") then fitScaleObj.Scale else 1
			local vp = workspace.CurrentCamera.ViewportSize
			for _, spec in ipairs({ { btn = nextBtn, label = "Continue/NextShift" }, { btn = menuBtn, label = "Return Menu" } }) do
				local b = spec.btn
				check(b.Visible and #b.Text > 0 and b.TextBounds.X > 0 and b.TextBounds.Y > 0, spec.label .. " button has visible text rendered")
				check((b.AbsoluteSize.Y / fitScale) >= 44 and b.AbsoluteSize.Y >= 32, spec.label .. " button authored touch height >= 44px (" .. string.format("%.1fpx @ %.2fx", b.AbsoluteSize.Y, fitScale) .. ")")
				check(b.AbsolutePosition.Y >= 0 and (b.AbsolutePosition.Y + b.AbsoluteSize.Y) <= (vp.Y + 1), spec.label .. " button stays fully on-screen inside viewport")
			end

			-- Trigger Continue (1/1) via MenuAction RestartShift and confirm stuck overlay closes cleanly
			local rOk, rMsg = Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("RestartShift")
			check(rOk, "RestartShift vote accepted: " .. tostring(rMsg))
			local closeDeadline = os.clock() + 6
			while cutscene:IsOverlayOpen() and os.clock() < closeDeadline do
				task.wait(0.1)
			end
			check(not cutscene:IsOverlayOpen(), "End-of-shift overlay closes on Continue/RestartShift")
			ack("EndingAndRestartOk")
		end
	end)
	local reportJson = buildReportJson(phase)
	if not ok then
		table.insert(failures, tostring(err))
		reportJson = buildReportJson(phase)
		workspace:SetAttribute("GameQAClientError", tostring(err))
		if qaChannel then
			qaChannel:FireServer("Error", tostring(err), reportJson)
		end
	end
	workspace:SetAttribute("GameQAClientResult", reportJson)
end

workspace:GetAttributeChangedSignal("GameQAPhase"):Connect(function()
	handlePhase(workspace:GetAttribute("GameQAPhase"))
end)

local initialPhase = workspace:GetAttribute("GameQAPhase")
if initialPhase then
	task.spawn(handlePhase, initialPhase)
end
