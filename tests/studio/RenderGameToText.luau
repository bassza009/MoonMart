-- GameQA: AI-readable snapshot of live Moon Mart game state (/game-qa render_game_to_text contract).
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Constants = require(Shared.Constants)

local RenderGameToText = {}

local function round1(n: number): number
	return math.floor(n * 10 + 0.5) / 10
end

function RenderGameToText.Capture(shiftState: any, ruleEngine: any, storeDuty: any, strikeSvc: any, player: Player?): string
	local targetPlayer = player or Players:GetPlayers()[1]
	local char = if targetPlayer then targetPlayer.Character else nil
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil

	local switchedOffZones = {}
	local map = workspace:FindFirstChild("MoonMartGreybox")
	if map then
		for k, v in pairs(map:GetAttributes()) do
			if string.sub(k, 1, 9) == "LightsOn_" and v == false then
				table.insert(switchedOffZones, string.sub(k, 10))
			end
		end
		table.sort(switchedOffZones)
	end

	local lingeringTools = 0
	for _, d in ipairs(workspace:GetDescendants()) do
		if d:IsA("Tool") then
			lingeringTools += 1
		end
	end

	local snap = if targetPlayer and strikeSvc and strikeSvc.GetSnapshot then strikeSvc:GetSnapshot(targetPlayer) else nil
	local stats = if storeDuty and storeDuty.GetShiftStats then storeDuty:GetShiftStats() else {}

	local payload = {
		coords = "origin:world x:east y:up z:south",
		phase = if shiftState and shiftState.GetPhase then shiftState:GetPhase() else "Unknown",
		hour = if shiftState and shiftState.GetCurrentHour then shiftState:GetCurrentHour() else 0,
		powerOut = workspace:GetAttribute("StorePowerOut") == true,
		lightMode = if ruleEngine and ruleEngine.GetLightMode then ruleEngine:GetLightMode() else "Normal",
		player = if targetPlayer then {
			name = targetPlayer.Name,
			pos = if root then { round1(root.Position.X), round1(root.Position.Y), round1(root.Position.Z) } else nil,
			walkSpeed = if hum then round1(hum.WalkSpeed) else 0,
			anchored = if root then root.Anchored else false,
			wearingUniform = targetPlayer:GetAttribute(Constants.Attributes.WearingUniform) == true,
			hiding = targetPlayer:GetAttribute("HidingInSpot") == true,
			inCctv = targetPlayer:GetAttribute("InCctv") == true,
			muted = targetPlayer:GetAttribute("AudioMuted") == true,
			strikes = if snap then snap.Strikes else 0,
			isAlive = if snap then snap.IsAlive == true else true,
		} else nil,
		stats = stats,
		switchedOffZones = switchedOffZones,
		lingeringTools = lingeringTools,
	}

	return HttpService:JSONEncode(payload)
end

return RenderGameToText
