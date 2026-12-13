--!strict
--[[
	Moon Mart — the Day 1 tutorial, client half (docs/23 C). TutorialService runs the steps and moves พี่แอน; this
	module shows what it is told on CutsceneCommand { Type = "Tut", Op = ... }:
	  Begin      -- the small "วันที่ 01" label under the clock, the soft staff-room music
	  Say        -- lines in the story dialogue box { Lines = { { Speaker, Key, Args } }, Choices?, Letterbox?, AutoAdvance? }
	  Note       -- a line on the current-task note { NoteOp = Set|Done|Remove, Id, Key, Args }
	  Highlight  -- an outline { Key, Target?, Path? } (no target = clear)
	  WatchRules -- answers once the player has scrolled to the last rule and closed the book
	  Card       -- the POS card { Text } on black, held black; Reveal opens it again
	  EndingC    -- the ending, version C (TutorialEndingC): พี่แอน taken behind the counter, then black, held black
	  Black      -- fades to black
	  End        -- tidies everything away
	Ops with a Seq are answered on StoryAction { Op = "TutReply", Token, Seq, Choice? } once done. Say, WatchRules,
	Card, EndingC and Black run one at a time, in order.
	Args: a string "@key" is translated; a list of keys becomes their names joined with ", ".
	While พี่แอน speaks a line the player must click through, the camera zooms onto her face like a customer
	conversation (CameraAndMovementController:StartDialogueZoom); the nudges that close by themselves don't zoom.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local AudioConfig = require(Shared.Config.AudioConfig)
local Remotes = require(Shared.Network.Remotes)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local DayLabel = require(script.Parent.DayLabel)
local PosDayCard = require(script.Parent.PosDayCard)
local StoryDialogue = require(script.Parent.StoryDialogue)
local StoryHighlight = require(script.Parent.StoryHighlight)
local TutorialEndingC = require(script.Parent.TutorialEndingC)

type ServiceRegistry = Types.ServiceRegistry

local Day1Tutorial = {
	Name = "Day1Tutorial",
}

local MUSIC_CUE = "BgmTutorialSoft" -- docs/23 C: soft, relaxed, from the staff room until the 03:00 card
local CLOSE_GRACE = 0.35 -- a Say that follows soon after keeps the box (and its letterbox) up
local ZOOM_MAX_DIST = 18 -- studs: further off, her line is heard without the face zoom
local ZOOM_FACE_WAIT = 0.6 -- seconds to let her finish turning to the player before the camera moves
local SPEAKER_MODELS: { [string]: string } = { Anne = "Tut_Anne" }
local RULES_END_SLACK = 10 -- px: "scrolled to the bottom" of the rules list

local localPlayer = Players.LocalPlayer
local atmosphere: any = nil
local rulebook: any = nil
local taskNote: any = nil
local camMove: any = nil
local interactableUI: any = nil
local counterCheckout: any = nil

local active = false
local serverToken = -1
local queue: { { [string]: any } } = {}
local workerRunning = false
local closeToken = 0
local music: Sound? = nil
local wantedHighlights: { [string]: string } = {} -- key -> path still wanted (waits for streaming)
local zoomedOn: Model? = nil -- the speaker this module zoomed the camera onto (nil = the camera isn't ours)

------------------------------------------------------------------------------------------------------------------------

local function reply(seq: any, extra: { [string]: any }?)
	if type(seq) ~= "number" then
		return
	end
	local payload: { [string]: any } = { Op = "TutReply", Token = serverToken, Seq = seq }
	if extra then
		for k, v in pairs(extra) do
			payload[k] = v
		end
	end
	Remotes.GetEvent("Shift", "StoryAction"):FireServer(payload)
end

local function resolveArgs(args: any): { [string]: string | number }?
	if type(args) ~= "table" then
		return nil
	end
	local out: { [string]: string | number } = {}
	for k, v in pairs(args) do
		if type(v) == "table" then
			local names: { string } = {}
			for _, key in ipairs(v) do
				table.insert(names, i18n.Translate(tostring(key)))
			end
			out[tostring(k)] = table.concat(names, ", ")
		elseif type(v) == "string" and string.sub(v, 1, 1) == "@" then
			out[tostring(k)] = i18n.Translate(string.sub(v, 2))
		elseif type(v) == "number" then
			out[tostring(k)] = v
		else
			out[tostring(k)] = tostring(v)
		end
	end
	return out
end

local function speakerFor(name: any): StoryDialogue.Speaker
	local s = (StoryDialogue.Speakers :: any)[tostring(name)]
	return if s then s else StoryDialogue.Speakers.Anne
end

local function fadeMusic(level: number, seconds: number)
	local cfg = AudioConfig[MUSIC_CUE]
	if not cfg then
		return
	end
	local s = music
	if not s or not s.Parent then
		if level <= 0 then
			return
		end
		local ns = Instance.new("Sound")
		ns.Name = `Day1_{MUSIC_CUE}`
		ns.SoundId = cfg.AssetId
		ns.Looped = true
		ns.PlaybackSpeed = cfg.PlaybackSpeed
		ns.Volume = 0
		local group = SoundService:FindFirstChild(`MoonMart{cfg.Group}`)
		if group and group:IsA("SoundGroup") then
			ns.SoundGroup = group
		end
		ns.Parent = SoundService
		music = ns
		s = ns
	end
	local snd = s :: Sound
	local target = cfg.Volume * level
	if target > 0 and not snd.IsPlaying then
		snd:Play()
	end
	local tw = TweenService:Create(snd, TweenInfo.new(math.max(0.05, seconds), Enum.EasingStyle.Sine), { Volume = target })
	tw:Play()
	if target <= 0 then
		tw.Completed:Once(function(state)
			if state == Enum.PlaybackState.Completed and snd.Volume <= 0.001 then
				snd:Stop()
			end
		end)
	end
	if atmosphere and atmosphere.SetStoryMusicOverride then
		pcall(function()
			atmosphere:SetStoryMusicOverride(target > 0)
		end)
	end
end

local function clearHighlights()
	for key in pairs(wantedHighlights) do
		StoryHighlight.Clear(key)
	end
	table.clear(wantedHighlights)
	-- keys whose target never streamed in are covered above; the rest of this module's keys all start with tut_
end

local function resolvePath(path: string): Instance?
	local parts = string.split(path, ".")
	local cur: Instance? = game
	for i, name in ipairs(parts) do
		if i == 1 and name == "Workspace" then
			cur = workspace
		elseif cur then
			cur = cur:FindFirstChild(name)
		end
		if not cur then
			return nil
		end
	end
	return cur
end

local function setHighlight(key: string, target: Instance?, path: string?)
	if not target and not path then
		wantedHighlights[key] = nil
		StoryHighlight.Clear(key)
		return
	end
	wantedHighlights[key] = path or ""
	if target then
		StoryHighlight.Set(key, target)
		return
	end
	-- Not streamed in yet (the dumpster from the counter, say): try again for a while
	local wantPath = path :: string
	task.spawn(function()
		local untilClock = os.clock() + 60
		while active and wantedHighlights[key] == wantPath and os.clock() < untilClock do
			local inst = resolvePath(wantPath)
			if inst then
				StoryHighlight.Set(key, inst)
				return
			end
			task.wait(0.5)
		end
	end)
end

------------------------------------------------------------------------------------------------------------------------
-- The face zoom (the same shot as talking to a customer at the counter)

local function stopZoom()
	if zoomedOn and camMove and camMove.StopDialogueZoom then
		zoomedOn = nil
		pcall(function()
			camMove:StopDialogueZoom()
		end)
	end
	zoomedOn = nil
end

-- The speaker's model when this line should zoom onto them: they are in the world and near the player
local function zoomTargetFor(speakerName: any): Model?
	local modelName = SPEAKER_MODELS[tostring(speakerName)]
	local m = if modelName then workspace:FindFirstChild(modelName) else nil
	local char = localPlayer.Character
	local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local head = if m then m:FindFirstChild("Head") else nil
	if not m or not m:IsA("Model") or not root or not head or not head:IsA("BasePart") then
		return nil
	end
	if (head.Position - root.Position).Magnitude > ZOOM_MAX_DIST then
		return nil
	end
	return m
end

local function startZoom(target: Model)
	if zoomedOn == target or not camMove or not camMove.StartDialogueZoom then
		return
	end
	if zoomedOn then
		stopZoom()
	elseif camMove.IsInDialogue and camMove:IsInDialogue() then
		return -- a customer conversation has the camera; leave it be
	end
	-- She turns to face the player while idle (server side); the shot is framed from her face, so let her finish
	local head = target:FindFirstChild("Head") :: BasePart?
	local untilClock = os.clock() + ZOOM_FACE_WAIT
	while head and head.Parent and os.clock() < untilClock do
		local char = localPlayer.Character
		local root = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
		if not root then
			break
		end
		local toPlayer = Vector3.new(root.Position.X - head.Position.X, 0, root.Position.Z - head.Position.Z)
		local look = Vector3.new(head.CFrame.LookVector.X, 0, head.CFrame.LookVector.Z)
		if toPlayer.Magnitude < 0.1 or look.Magnitude < 0.1 or toPlayer.Unit:Dot(look.Unit) > 0.97 then
			break
		end
		task.wait()
	end
	pcall(function()
		camMove:StartDialogueZoom(target)
	end)
	if camMove.IsInDialogue and camMove:IsInDialogue() then
		zoomedOn = target
	end
end

local function closeSoon()
	StoryDialogue.HideBox()
	closeToken += 1
	local myToken = closeToken
	task.delay(CLOSE_GRACE, function()
		if myToken == closeToken then
			StoryDialogue.Close()
			stopZoom()
		end
	end)
end

------------------------------------------------------------------------------------------------------------------------
-- Ops that take their turn

local function runSay(p: { [string]: any })
	-- Wait for any active customer dialogue or counter checkout UI to close so Anne's box never overlaps it
	while active and p.Token == serverToken and (
		(interactableUI ~= nil and interactableUI.IsDialogOpen ~= nil and interactableUI:IsDialogOpen() == true)
		or (counterCheckout ~= nil and counterCheckout.IsActive ~= nil and counterCheckout:IsActive() == true)
	) do
		task.wait(0.1)
	end
	if not active or p.Token ~= serverToken then
		reply(p.Seq)
		return
	end
	closeToken += 1 -- keep a box that is about to close
	StoryDialogue.Open({ Letterbox = p.Letterbox == true })
	local lines = if type(p.Lines) == "table" then p.Lines else {}
	local choices = if type(p.Choices) == "table" and #p.Choices > 0 then p.Choices else nil
	local picked: string? = nil
	-- Lines the player clicks through zoom onto the speaker's face; the self-closing nudges leave the camera alone
	local first = lines[1]
	local zoomTarget = if p.Seq ~= nil and type(first) == "table" then zoomTargetFor(first.Speaker) else nil
	if zoomTarget then
		startZoom(zoomTarget)
	elseif p.Seq ~= nil then
		stopZoom()
	end
	for i, line in ipairs(lines) do
		if type(line) ~= "table" then
			continue
		end
		local speaker = speakerFor(line.Speaker)
		local text = i18n.Translate(tostring(line.Key or ""), resolveArgs(line.Args))
		if choices and i == #lines then
			local list: { StoryDialogue.Choice } = {}
			for _, c in ipairs(choices) do
				table.insert(list, { Id = tostring(c.Id), Text = i18n.Translate(tostring(c.Key or c.Id)) })
			end
			picked = StoryDialogue.Choose(list, { Speaker = speaker, Text = text })
		else
			local auto = tonumber(p.AutoAdvance)
			if not StoryDialogue.Say(speaker, text, if auto then { AutoAdvance = auto } else nil) then
				break
			end
		end
	end
	if choices and #lines == 0 then
		local list: { StoryDialogue.Choice } = {}
		for _, c in ipairs(choices) do
			table.insert(list, { Id = tostring(c.Id), Text = i18n.Translate(tostring(c.Key or c.Id)) })
		end
		picked = StoryDialogue.Choose(list)
	end
	closeSoon()
	reply(p.Seq, if picked then { Choice = picked } else nil)
end

-- docs/23 C3: "read the rules" = the list scrolled to its last rule, then the book closed
local function runWatchRules(p: { [string]: any })
	local reachedEnd = false
	local closeNoted = false
	while active and p.Token == serverToken do
		local open = rulebook ~= nil and rulebook:IsRulebookOpen()
		if open and not reachedEnd then
			local gui = localPlayer:FindFirstChildOfClass("PlayerGui")
			local scroll = if gui then gui:FindFirstChild("RulesScroll", true) else nil
			if scroll and scroll:IsA("ScrollingFrame") and scroll.Visible and scroll.AbsoluteCanvasSize.Y > 0 then
				local bottom = scroll.CanvasPosition.Y + scroll.AbsoluteWindowSize.Y
				if bottom >= scroll.AbsoluteCanvasSize.Y - RULES_END_SLACK then
					reachedEnd = true
				end
			end
		end
		if reachedEnd and not closeNoted and taskNote then
			closeNoted = true
			taskNote:SetLine("tut_read", { Key = "tut.task_close_rules" })
		end
		if reachedEnd and not open then
			break
		end
		task.wait(0.15)
	end
	reply(p.Seq)
end

local function runCard(p: { [string]: any })
	StoryDialogue.Close()
	stopZoom()
	local opening = p.Opening == true
	if not opening then
		fadeMusic(0, 1.2) -- At 03:00, leave only the night ambience.
	end
	local text = if opening then PosDayCard.DayText(1) else tostring(p.Text or "")
	PosDayCard.Play(text, { KeepBlack = true, HoldSeconds = 1.2 })
	reply(p.Seq)
end

local function runBlack(p: { [string]: any })
	StoryDialogue.Close()
	stopZoom()
	fadeMusic(0, 1.0)
	PosDayCard.ToBlack(1.2)
	task.wait(1.3)
	reply(p.Seq)
end

-- docs/23 E: the ending plays out on this client; the server finishes the tutorial once it is black
local function runEndingC(p: { [string]: any })
	closeToken += 1
	StoryDialogue.Close()
	stopZoom()
	clearHighlights()
	fadeMusic(0, 0.8)
	TutorialEndingC.Play(p, atmosphere, camMove)
	reply(p.Seq)
end

local function pump()
	if workerRunning then
		return
	end
	workerRunning = true
	task.spawn(function()
		while #queue > 0 do
			local p = table.remove(queue, 1) :: { [string]: any }
			if active and p.Token == serverToken then
				local ok, err = pcall(function()
					if p.Op == "Say" then
						runSay(p)
					elseif p.Op == "WatchRules" then
						runWatchRules(p)
					elseif p.Op == "Card" then
						runCard(p)
					elseif p.Op == "EndingC" then
						runEndingC(p)
					elseif p.Op == "Black" then
						runBlack(p)
					end
				end)
				if not ok then
					warn(`[Day1Tutorial] {p.Op} failed: {err}`)
					reply(p.Seq)
				end
			end
		end
		workerRunning = false
	end)
end

------------------------------------------------------------------------------------------------------------------------

local function tidy(keepBlack: boolean)
	active = false
	table.clear(queue)
	closeToken += 1
	StoryDialogue.Close()
	stopZoom()
	clearHighlights()
	fadeMusic(0, 0.6)
	if not keepBlack then
		PosDayCard.Hide()
	end
end

local function onCommand(p: { [string]: any })
	local op = p.Op
	if op == "Begin" then
		if type(p.AnneName) == "string" then
			SPEAKER_MODELS.Anne = p.AnneName
		end
		serverToken = tonumber(p.Token) or -1
		active = true
		table.clear(queue)
		DayLabel.Show(1, false) -- docs/23 C: the small "วันที่ 01" only (the POS card did the slip's job)
		fadeMusic(1, 2.5)
		return
	end
	if not active or tonumber(p.Token) ~= serverToken then
		return
	end
	if op == "Say" or op == "WatchRules" or op == "Card" or op == "EndingC" or op == "Black" then
		table.insert(queue, p)
		pump()
	elseif op == "Note" then
		if not taskNote then
			return
		end
		local id = tostring(p.Id or "")
		if p.NoteOp == "Set" then
			taskNote:SetLine(id, { Key = p.Key, Args = resolveArgs(p.Args) })
		elseif p.NoteOp == "Done" then
			taskNote:CompleteLine(id)
		elseif p.NoteOp == "Remove" then
			taskNote:RemoveLine(id)
		end
	elseif op == "Highlight" then
		local target = if typeof(p.Target) == "Instance" then p.Target else nil
		local path = if type(p.Path) == "string" then p.Path else nil
		setHighlight(tostring(p.Key or ""), target, path)
	elseif op == "Reveal" then
		PosDayCard.Reveal(0.9)
	elseif op == "End" then
		tidy(false)
	end
end

function Day1Tutorial:Init(registry: ServiceRegistry)
	atmosphere = (registry :: any).AtmosphereAudioController
	rulebook = (registry :: any).RulebookUIController
	taskNote = (registry :: any).TaskNoteController
	camMove = (registry :: any).CameraAndMovementController
	interactableUI = (registry :: any).InteractableUIController
	counterCheckout = (registry :: any).CounterCheckoutController
end

function Day1Tutorial:Start()
	Remotes.GetEvent("Shift", "CutsceneCommand").OnClientEvent:Connect(function(payload: { [string]: any })
		if type(payload) == "table" and payload.Type == "Tut" then
			onCommand(payload)
		end
	end)
	-- Back at the title (the tutorial ended, or the player left it): put everything away
	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		local phase = tostring(state.Phase or "")
		if phase == "TitleMenu" and (active or music ~= nil or PosDayCard.IsShowing()) then
			tidy(false)
		end
	end)
end

return Day1Tutorial
