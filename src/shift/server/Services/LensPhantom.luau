--!strict
--[[
	Moon Mart — the CCTV lens phantom (docs/14 §4, ghost package 3)
	  * While the CctvMandatoryPhantom event runs it stands in view of one CCTV camera, turned to the lens with its
	    head tilted up into it. Its parts are "CctvOnly", so only the CCTV feeds show it.
	  * Whoever keeps watching that feed for 4 s (server-side, from StrikeService's CCTV viewer list) gets it bursting
	    out of the screen (GhostScares lunge) plus a personal strike with its own reason, "CctvLensStare". Then it
	    hops to another camera.
	  * When a viewer switches away from its feed it hops to another camera a few seconds later (Nightmare: twice as
	    fast), so you have to keep finding it.
	  * docs/24 G: while it is up, every other feed is pure static (workspace attribute LensPhantomCam = its camera
	    index; CctvSpectatorController:IsFeedJammed, drawn by InteractableUIController).
	Driven by EventCast (Show at the event's start, Clear at its end and when the shift clears).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Constants = require(ReplicatedStorage.Shared.Constants)
local NpcCastModels = require(script.Parent.NpcCastModels)
local GhostScares = require(script.Parent.GhostScares)

local LensPhantom = {}

local NPC_ID = "SpecialGhost_LensPhantom"
local SCARE_TEMPLATE = "sghost_lens_phantom"
local STRIKE_ID = "CctvLensStare"
local STARE_SECONDS = 4
local HOP_AFTER_SWITCH = 4 -- Nightmare: half
local DISTANCES = { 14, 12, 16, 10, 18, 8 } -- studs in front of the lens, best first
local HEAD_ABOVE_FLOOR = 4.6

type State = {
	Model: Model,
	CamIndex: number,
	Watch: { [Player]: number },
	WasOn: { [Player]: boolean },
	HopAt: number?,
	Conn: RBXScriptConnection?,
}

local current: State? = nil

-- Lazy: these services require modules that EventCast's chain would otherwise load in a loop.
local function strikeService(): any
	return require(script.Parent.StrikeService) :: any
end
local function shiftState(): any
	return require(script.Parent.ShiftStateService) :: any
end

local function isNightmare(): boolean
	local ok, d = pcall(function()
		return shiftState():GetDifficulty()
	end)
	return ok and d == "Nightmare"
end

-- The CCTV mounts in the same order the client numbers them (CctvSpectatorController.refreshCameraMounts).
local function cameraMounts(): { Instance }
	local mounts = CollectionService:GetTagged(Constants.Tags.CctvMount)
	table.sort(mounts, function(a: Instance, b: Instance)
		local idA = tostring(a:GetAttribute(Constants.Attributes.CameraId) or a.Name)
		local idB = tostring(b:GetAttribute(Constants.Attributes.CameraId) or b.Name)
		return idA < idB
	end)
	return mounts
end

local function lensCFrame(mount: Instance): CFrame?
	local lens = mount:FindFirstChild(Constants.Attachments.LensAnchor, true)
	if lens and lens:IsA("Attachment") then
		return lens.WorldCFrame
	elseif mount:IsA("BasePart") then
		return mount.CFrame
	end
	return nil
end

-- Somewhere in front of camera `index` that the lens can see, standing on the floor. Returns its pivot CFrame and
-- the neck pitch that tilts its head up into the lens.
local function placeFor(index: number, ignore: { Instance }): (CFrame?, number)
	local mount = cameraMounts()[index]
	local lens = if mount then lensCFrame(mount) else nil
	if not lens then
		return nil, 0
	end
	local look = Vector3.new(lens.LookVector.X, 0, lens.LookVector.Z)
	if look.Magnitude < 0.05 then
		return nil, 0
	end
	look = look.Unit
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local filter = table.clone(ignore)
	if mount then
		table.insert(filter, mount)
	end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character then
			table.insert(filter, plr.Character)
		end
	end
	params.FilterDescendantsInstances = filter
	for _, dist in ipairs(DISTANCES) do
		local p = lens.Position + look * dist
		local down = workspace:Raycast(Vector3.new(p.X, lens.Position.Y - 0.5, p.Z), Vector3.new(0, -40, 0), params)
		-- floor level only: a shelf or counter top under the spot doesn't count
		if down and down.Position.Y < 1.5 then
			local floorY = down.Position.Y
			local head = Vector3.new(p.X, floorY + HEAD_ABOVE_FLOOR, p.Z)
			local toHead = head - lens.Position
			local los = workspace:Raycast(lens.Position, toHead * 0.97, params)
			if not los then
				local pivot = CFrame.lookAt(Vector3.new(p.X, floorY + 3, p.Z), Vector3.new(lens.Position.X, floorY + 3, lens.Position.Z))
				local pitch = math.atan2(lens.Position.Y - head.Y, dist)
				return pivot, math.clamp(pitch, 0, math.rad(60))
			end
		end
	end
	return nil, 0
end

local function setPitch(model: Model, pitch: number)
	local neck = model:FindFirstChild("Neck", true)
	if neck and neck:IsA("Motor6D") then
		local base = neck:GetAttribute("BaseC0")
		if typeof(base) ~= "CFrame" then
			base = neck.C0
			neck:SetAttribute("BaseC0", base)
		end
		neck.C0 = (base :: CFrame) * CFrame.Angles(pitch, 0, 0)
	end
end

-- Moves it to a camera (any but `avoid`). False if no camera has a clear spot.
local function hop(s: State, avoid: number?): boolean
	local count = #cameraMounts()
	if count == 0 then
		return false
	end
	local order = {}
	for i = 1, count do
		if i ~= avoid then
			table.insert(order, i)
		end
	end
	for i = #order, 2, -1 do
		local j = math.random(1, i)
		order[i], order[j] = order[j], order[i]
	end
	for _, idx in ipairs(order) do
		local pivot, pitch = placeFor(idx, { s.Model })
		if pivot then
			s.Model:PivotTo(pivot)
			setPitch(s.Model, pitch)
			s.CamIndex = idx
			s.HopAt = nil
			table.clear(s.Watch)
			if current == s then
				workspace:SetAttribute("LensPhantomCam", idx) -- docs/24 G: the clear feed moves with it
			end
			return true
		end
	end
	return false
end

-- Is it in what `plr` sees on that feed? A camera the player is aiming (CctvAim attributes) has to point at it,
-- within ~40° of the middle of the picture. An auto-panning camera keeps it in frame (it stands mid-sweep).
local VIEW_CONE = math.cos(math.rad(40))
local function inView(s: State, plr: Player): boolean
	local mount = cameraMounts()[s.CamIndex]
	if not mount or mount:GetAttribute("AimBy") ~= plr.UserId then
		return true
	end
	local lens = lensCFrame(mount)
	local ay, ap = mount:GetAttribute("AimYaw"), mount:GetAttribute("AimPitch")
	if not lens or type(ay) ~= "number" or type(ap) ~= "number" then
		return true
	end
	local motor = mount:FindFirstChild("Motor", true)
	local pivot = if motor and motor:IsA("BasePart") then motor.Position else lens.Position
	local look = lens.LookVector
	local yaw = math.atan2(-look.X, -look.Z) + math.rad(ay)
	local dir = (CFrame.Angles(0, yaw, 0) * CFrame.Angles(-math.rad(ap), 0, 0)).LookVector
	local head = s.Model:FindFirstChild("Head")
	local target = if head and head:IsA("BasePart") then head.Position else s.Model:GetPivot().Position
	return dir:Dot((target - pivot).Unit) >= VIEW_CONE
end

local function step(s: State, dt: number)
	if not s.Model.Parent then
		return
	end
	local ok, viewers = pcall(function()
		return strikeService():GetCctvViewers()
	end)
	if not ok or type(viewers) ~= "table" then
		return
	end
	local now = os.clock()
	local hopDelay = if isNightmare() then HOP_AFTER_SWITCH * 0.5 else HOP_AFTER_SWITCH
	local strikes = strikeService()
	for _, plr in ipairs(Players:GetPlayers()) do
		-- dead spectators watch the feeds too; it only goes for the living
		local alive = strikes.IsAlive == nil or strikes:IsAlive(plr)
		local on = alive and viewers[plr] == s.CamIndex
		if on and not inView(s, plr) then
			-- on its feed but aimed away from it: the stare starts over, and it doesn't move on
			s.Watch[plr] = 0
			s.WasOn[plr] = true
		elseif on then
			s.Watch[plr] = (s.Watch[plr] or 0) + dt
			s.WasOn[plr] = true
			if s.Watch[plr] >= STARE_SECONDS then
				-- it bursts out of the screen at whoever kept watching
				s.Watch[plr] = 0
				GhostScares.Scare(plr, SCARE_TEMPLATE, "Lunge")
				pcall(function()
					strikes:AddStrike(plr, STRIKE_ID)
				end)
				hop(s, s.CamIndex)
				return
			end
		else
			s.Watch[plr] = nil
			if s.WasOn[plr] then
				-- they switched away: it moves on a few seconds later
				s.WasOn[plr] = nil
				s.HopAt = s.HopAt or (now + hopDelay)
			end
		end
	end
	if s.HopAt and now >= s.HopAt then
		hop(s, s.CamIndex)
	end
end

function LensPhantom.Clear()
	local s = current
	current = nil
	workspace:SetAttribute("LensPhantomCam", nil) -- docs/24 G: the feeds clear up

	if s then
		if s.Conn then
			s.Conn:Disconnect()
		end
		if s.Model.Parent then
			s.Model:Destroy()
		end
	end
end

-- The CctvMandatoryPhantom event has started.
function LensPhantom.Show()
	if workspace:GetAttribute("NpcSpawningClosed") == true then
		return
	end
	LensPhantom.Clear()
	local model = NpcCastModels.Clone(NPC_ID, "EventCast_CctvMandatoryPhantom", CFrame.new(0, -200, 0))
	if not model then
		return
	end
	model:SetAttribute("DirectorEventId", "CctvMandatoryPhantom")
	-- only the CCTV feeds show it (CctvSpectatorController.applyCctvPartVisibility, "CctvOnly"). Not
	-- IsHiddenInNakedEye: the glasses pass sets those parts fully transparent, which CCTV can't undo.
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") and part ~= model.PrimaryPart then
			part:SetAttribute("CctvOnly", true)
		end
	end
	local s: State = {
		Model = model,
		CamIndex = 0,
		Watch = {},
		WasOn = {},
		HopAt = nil,
		Conn = nil,
	}
	if not hop(s, nil) then
		model:Destroy()
		return
	end
	model.Parent = workspace
	current = s
	-- docs/24 G: every feed but this camera's turns to pure static on the clients (CctvSpectatorController:IsFeedJammed)
	workspace:SetAttribute("LensPhantomCam", s.CamIndex)
	s.Conn = RunService.Heartbeat:Connect(function(dt: number)
		step(s, dt)
	end)
end

return LensPhantom
