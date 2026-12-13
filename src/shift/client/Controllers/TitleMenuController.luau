--!strict
-- Night shift binder over the isolated, prompt-free CCTV store.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SocialService = game:GetService("SocialService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local RulesConfig = require(Shared.Config.RulesConfig)
local ConsumablesConfig = require(Shared.Config.ConsumablesConfig)
local MonetizationConfig = require(Shared.Config.MonetizationConfig)
local RobuxPriceResolver = require(Shared.Config.RobuxPriceResolver)
local ShopAndCodexConfig = require(Shared.Config.ShopAndCodexConfig)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Network.Remotes)
local BloodStainDecor = require(Shared.UI.BloodStainDecor)
local Theme = require(Shared.UI.Theme)
local RulebookSections = require(Shared.UI.RulebookSections)
local SettingsPanel = require(Shared.UI.SettingsPanel)
local Binder = require(Shared.UI.ManualBinder)
local Reader = require(Shared.UI.ManualReader)
local LoadingSkin = require(game:GetService("ReplicatedFirst"):WaitForChild("ShiftLoadingSkin") :: ModuleScript)
local Types = require(Shared.Types)
local i18n = require(Shared.i18n)
local PosDayCard = require(script.Parent.PosDayCard)

type DifficultyMode = Types.DifficultyMode
type ServiceRegistry = Types.ServiceRegistry

local TitleMenuController = {
	Name = "TitleMenuController",
}

local localPlayer = Players.LocalPlayer
local cameraController: any = nil
local rulebookController: any = nil
local todoPaperController: any = nil
local equipmentViewController: any = nil
local atmosphereController: any = nil
local cutsceneController: any = nil

local isMenuActive = false
local isBookOpen = false
type BookPageId = "Shift" | "Shop" | "Codex" | "Tutorial" | "Settings"
local activeBookPage: BookPageId = "Shift"
local binding: any
local guide: any
local menuBlur: BlurEffect?
local chapters: {BookPageId} = {"Shift","Shop","Codex","Tutorial","Settings"}
local shopFolio = 1
local shopPageCount = 1
local shopNav: any
local setShopPage: (number) -> () = function() end
local camBound = false
local camSequenceClock = 0
local lastShotIndex = 0
local selectedDifficulty: DifficultyMode = "Normal"
local selectedPartyMode: "Solo" | "Online" = "Solo"
local latestProfile: { [string]: any }? = nil
local latestRoomState: {
	ShiftInProgress: boolean,
	Phase: string,
	CurrentHour: number,
	Rooms: { { [string]: any } },
} = {
	ShiftInProgress = false,
	Phase = "TitleMenu",
	CurrentHour = 0,
	Rooms = {},
}

-- UI References
local screenGui: ScreenGui? = nil
local rootFrame: Frame? = nil
local bookCoverFrame: Frame? = nil
local openBookSpread: Frame? = nil
local leftPageWrap: Frame? = nil
local rightPageWrap: Frame? = nil
local topTabBar: Frame? = nil
local shiftPageFrame: Frame? = nil
local shopPageFrame: Frame? = nil
local codexPageFrame: Frame? = nil
local tutorialPageFrame: Frame? = nil
local settingsPageFrame: Frame? = nil
local shopScroll: ScrollingFrame? = nil
local settingsScroll: ScrollingFrame? = nil
local refreshPocketRows: () -> () = function() end -- docs/17 D3, set below
local closePocketPicker: () -> () = function() end
local staticFlashFrame: Frame? = nil
local flashScanlines: { Frame } = {}
local camHudBadge: TextLabel? = nil
local coinsBadgeLabel: TextLabel? = nil
local spreadCoinsLabel: TextLabel? = nil
local overviewClearedLabel: TextLabel? = nil
local overviewFailedLabel: TextLabel? = nil
local overviewEndingsLabel: TextLabel? = nil
local overviewTitleLabel: TextLabel? = nil
local subtitleLabel: TextLabel? = nil
local manualBadgeLabel: TextLabel? = nil
local contentsHeaderLabel: TextLabel? = nil
local rightHeaderLabel: TextLabel? = nil
local closeBookBtnRef: TextButton? = nil
local createShiftBtnRef: TextButton? = nil
local tutorialBtnRef: TextButton? = nil
local shopBtnRef: TextButton? = nil
local langToggleBtnRef: TextButton? = nil
local coverSettingsBtnRef: TextButton? = nil
local spreadLangBtnRef: TextButton? = nil
local setupTitleLabel: TextLabel? = nil
local startShiftBtnRef: TextButton? = nil
local cancelSetupBtnRef: TextButton? = nil
local startTutorialBtnRef: TextButton? = nil
local tutorialDescLabel: TextLabel? = nil
local diffBtnRefs: { [string]: TextButton } = {}
local onlineDiffBtnRefs: { [string]: TextButton } = {}
local lobbyDiffBtnRefs: { [string]: TextButton } = {} -- docs/23: the in-room difficulty row (Endless lock)
local tutorialNewBadge: TextLabel? = nil -- docs/23 A6: "NEW" on the Tutorial button for players of the old tutorial
local modeBtnRefs: { [string]: TextButton } = {}
local tabBtnRefs: { [string]: TextButton } = {}
local statCaptionRefs: { [TextLabel]: string } = {} -- overview stat caption -> i18n key
local shiftInProgressBannerWrapRef: Frame? = nil
local shiftInProgressBannerRef: TextLabel? = nil
local soloPanelFrameRef: Frame? = nil
local onlinePanelFrameRef: Frame? = nil
local onlineBrowserViewRef: Frame? = nil
local onlineLobbyViewRef: Frame? = nil
local onlineRoomsHeaderRef: TextLabel? = nil
local onlineRoomsScrollRef: ScrollingFrame? = nil
local createOnlineRoomBtnRef: TextButton? = nil
local createPrivacyBtnRef: TextButton? = nil
local createPrivacySetter: ((boolean) -> ())? = nil
local onlineSearchBoxRef: TextBox? = nil
local onlineSearchClearRef: TextButton? = nil
local onlineLobbyHeaderRef: TextLabel? = nil
local onlineLobbyDiffWrapRef: Frame? = nil
local lobbyPrivacyBtnRef: TextButton? = nil
local lobbyPrivacySetter: ((boolean) -> ())? = nil
local onlineLobbyMembersRef: Frame? = nil
local onlineReadyBtnRef: TextButton? = nil
local onlineStartBtnRef: TextButton? = nil
local onlineLeaveBtnRef: TextButton? = nil
local shiftLogSlipLabel: TextLabel? = nil
local renderOnlineUiFn: (() -> ())? = nil
local shiftLoadingGui: ScreenGui? = nil
local waitSkin: any
local isShiftLoading = false

type FriendEntry = {
	UserId: number,
	Username: string,
	DisplayName: string,
	IsOnline: boolean,
	InMoonMart: boolean,
	InPrivateShift: boolean,
	LocationType: number,
	PlaceId: number,
	GameId: string,
}

local avatarCache: { [number]: string } = {}
local avatarPending: { [number]: { { Image: ImageLabel, Fallback: TextLabel? } } } = {}
local createFriendsOnly = false
local onlineSearchQuery = ""
local onlineNoticeKey: string? = nil
local onlineNoticeRaw: string? = nil
local onlineNoticeToken = 0
local friendsListCache: { FriendEntry } = {}
local friendsFetchInFlight = false
local lastFriendsFetchAt = 0
local FRIENDS_REFRESH_COOLDOWN = 12
local wasInOnlineRoom = false

-- Palette: every colour comes from Theme (docs/ui-redesign-preview.html).
-- Notebook pages (cover page + spread) = Cream; clickables are text links; boxed rows are torn PaperStrips; ink = Ballpoint.
local Color = Theme.Color
local Face = Theme.Font
local TextSize = Theme.TextSize
local Alpha = Theme.Alpha

local BACKDROP_OFFSET = Constants.TitleBackdropOffset

local SPREAD_W, SPREAD_H = 712, 496

local exteriorShots = {
	{
		Mode = "Glide",
		Duration = 8.0,
		PosA = Vector3.new(47.0, 8.6, 36.0) + BACKDROP_OFFSET,
		PosB = Vector3.new(50.0, 9.2, 12.0) + BACKDROP_OFFSET,
		LookA = Vector3.new(20.0, 4.0, 20.0) + BACKDROP_OFFSET,
		LookB = Vector3.new(18.0, 4.0, 22.0) + BACKDROP_OFFSET,
	},
	{
		Mode = "CCTV",
		MountIndex = 1,
		Duration = 6.0,
		PanDeg = 22,
	},
	{
		Mode = "Glide",
		Duration = 7.5,
		PosA = Vector3.new(34.0, 5.2, -16.0) + BACKDROP_OFFSET,
		PosB = Vector3.new(48.0, 6.4, 24.0) + BACKDROP_OFFSET,
		LookA = Vector3.new(20.0, 3.8, 14.0) + BACKDROP_OFFSET,
		LookB = Vector3.new(22.0, 4.0, 32.0) + BACKDROP_OFFSET,
	},
	{
		Mode = "CCTV",
		MountIndex = 2,
		Duration = 6.0,
		PanDeg = -24,
	},
	{
		Mode = "Glide",
		Duration = 7.5,
		PosA = Vector3.new(51.0, 11.2, 46.0) + BACKDROP_OFFSET,
		PosB = Vector3.new(36.0, 10.0, 52.0) + BACKDROP_OFFSET,
		LookA = Vector3.new(10.0, 3.8, 30.0) + BACKDROP_OFFSET,
		LookB = Vector3.new(22.0, 4.0, 18.0) + BACKDROP_OFFSET,
	},
	{
		Mode = "CCTV",
		MountIndex = 6,
		Duration = 6.0,
		PanDeg = 20,
	},
	{
		Mode = "Glide",
		Duration = 7.0,
		PosA = Vector3.new(43.0, 5.8, 38.0) + BACKDROP_OFFSET,
		PosB = Vector3.new(46.0, 6.2, -4.0) + BACKDROP_OFFSET,
		LookA = Vector3.new(24.0, 6.0, 10.0) + BACKDROP_OFFSET,
		LookB = Vector3.new(26.0, 5.5, 30.0) + BACKDROP_OFFSET,
	},
}

local function makeCorner(parent: GuiObject, radius: number)
	Theme.Corner(parent, radius)
end

local function makeStroke(parent: GuiObject, color: Color3, thick: number, transparency: number?)
	Theme.Stroke(parent, color, thick, transparency)
end

-- Long or translated strings in tight boxes shrink (down to 10px) instead of spilling out of the box.
local function fitText(obj: GuiObject, maxSize: number)
	local textObj = obj :: any
	textObj.TextScaled = true
	textObj.TextWrapped = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = maxSize
	limit.MinTextSize = 10
	limit.Parent = obj
end

local function stamp(btn: TextButton, primary: boolean?, tilt: number?)
	btn.TextXAlignment = Enum.TextXAlignment.Center
	btn.BackgroundTransparency = 0
	btn.BorderSizePixel = 0
	btn.BackgroundColor3 = if primary then Color.DriedBlood else Color.StripPaper
	btn.TextColor3 = if primary then Color.StripPaper else Color.Ballpoint
	btn.FontFace = Theme.FontFace.HandBold
	btn.Rotation = tilt or 0
	makeCorner(btn, 4)
	makeStroke(btn, if primary then Color.DriedBlood else Color.Ballpoint, 1.6, .22)
	Theme.SketchBorder(btn, if primary then Color.StripPaper else Color.Ballpoint, .4, btn.ZIndex+1, 3)
end

local function tape(parent: GuiObject, width: number, tilt: number)
	local t = Instance.new("Frame")
	t.Name = "MaskingTape"
	t.Size = UDim2.fromOffset(width, 12)
	t.BackgroundColor3 = Color3.fromRGB(217,197,153)
	t.BackgroundTransparency = .27
	t.AnchorPoint = Vector2.new(.5,.5)
	t.Position = UDim2.fromScale(.5,0)
	t.Rotation = tilt
	t.BorderSizePixel = 0
	t.ZIndex = parent.ZIndex + 2
	t.Parent = parent
end

local function getBackdropCctvMounts(): { Instance }
	local mounts = CollectionService:GetTagged(Constants.Tags.TitleCctvMount)
	if #mounts == 0 then
		mounts = CollectionService:GetTagged(Constants.Tags.CctvMount)
	end
	table.sort(mounts, function(a: Instance, b: Instance)
		return tostring(a:GetAttribute(Constants.Attributes.CameraId) or a.Name)
			< tostring(b:GetAttribute(Constants.Attributes.CameraId) or b.Name)
	end)
	return mounts
end

local function buildTabIcon(parent: GuiObject, tabId: BookPageId, zIdx: number)
	local wrap = Instance.new("Frame")
	wrap.AnchorPoint = Vector2.new(0.5, 0.5)
	wrap.Position = UDim2.fromScale(0.5, 0.48)
	wrap.Size = UDim2.fromOffset(24, 24)
	wrap.BackgroundTransparency = 1
	wrap.ZIndex = zIdx
	wrap.Parent = parent

	if tabId == "Shift" then
		-- Clock dial icon
		local ring = Instance.new("Frame")
		ring.Size = UDim2.fromOffset(20, 20)
		ring.Position = UDim2.fromOffset(2, 2)
		ring.BackgroundTransparency = 1
		ring.ZIndex = zIdx
		ring.Parent = wrap
		makeCorner(ring, 10)
		makeStroke(ring, Color.Ballpoint, 1.8)

		local handUp = Instance.new("Frame")
		handUp.Position = UDim2.fromOffset(11, 5)
		handUp.Size = UDim2.fromOffset(2, 7)
		handUp.BackgroundColor3 = Color.Ballpoint
		handUp.BorderSizePixel = 0
		handUp.ZIndex = zIdx + 1
		handUp.Parent = wrap

		local handRight = Instance.new("Frame")
		handRight.Position = UDim2.fromOffset(11, 11)
		handRight.Size = UDim2.fromOffset(6, 2)
		handRight.BackgroundColor3 = Color.DriedBlood
		handRight.BorderSizePixel = 0
		handRight.ZIndex = zIdx + 1
		handRight.Parent = wrap
	elseif tabId == "Shop" then
		-- Currency '$' emblem
		local sym = Instance.new("TextLabel")
		sym.Size = UDim2.fromScale(1, 1)
		sym.BackgroundTransparency = 1
		sym.Font = Face.Printed
		sym.TextSize = TextSize.Heading
		sym.TextColor3 = Color.Ballpoint
		sym.Text = "$"
		sym.ZIndex = zIdx + 1
		sym.Parent = wrap
	elseif tabId == "Codex" then
		-- 3x3 document index grid icon (Tropico Almanac style)
		for row = 0, 2 do
			for col = 0, 2 do
				local cell = Instance.new("Frame")
				cell.Position = UDim2.fromOffset(2 + col * 7, 2 + row * 7)
				cell.Size = UDim2.fromOffset(5, 5)
				cell.BackgroundColor3 = if (row == 0 and col == 1) then Color.DriedBlood else Color.PaperInkMuted
				cell.BorderSizePixel = 0
				cell.ZIndex = zIdx + 1
				cell.Parent = wrap
				makeCorner(cell, 1)
			end
		end
	elseif tabId == "Tutorial" then
		-- Concentric bullseye target icon
		for _, spec in ipairs({ { sz = 20, col = Color.Ballpoint, thick = 1.6 }, { sz = 12, col = Color.PaperInkMuted, thick = 1.4 } }) do
			local c = Instance.new("Frame")
			c.AnchorPoint = Vector2.new(0.5, 0.5)
			c.Position = UDim2.fromScale(0.5, 0.5)
			c.Size = UDim2.fromOffset(spec.sz, spec.sz)
			c.BackgroundTransparency = 1
			c.ZIndex = zIdx + 1
			c.Parent = wrap
			makeCorner(c, 12)
			makeStroke(c, spec.col, spec.thick)
		end
		local bull = Instance.new("Frame")
		bull.AnchorPoint = Vector2.new(0.5, 0.5)
		bull.Position = UDim2.fromScale(0.5, 0.5)
		bull.Size = UDim2.fromOffset(4, 4)
		bull.BackgroundColor3 = Color.DriedBlood
		bull.BorderSizePixel = 0
		bull.ZIndex = zIdx + 2
		bull.Parent = wrap
		makeCorner(bull, 2)
	elseif tabId == "Settings" then
		-- 3 horizontal slider bars with knobs (Lobby Settings bookmark)
		for rowIdx, knobX in ipairs({ 6, 15, 9 }) do
			local y = 4 + (rowIdx - 1) * 7
			local track = Instance.new("Frame")
			track.Position = UDim2.fromOffset(2, y)
			track.Size = UDim2.fromOffset(20, 2)
			track.BackgroundColor3 = Color.Ballpoint
			track.BorderSizePixel = 0
			track.ZIndex = zIdx + 1
			track.Parent = wrap

			local knob = Instance.new("Frame")
			knob.Position = UDim2.fromOffset(knobX, y - 2)
			knob.Size = UDim2.fromOffset(6, 6)
			knob.BackgroundColor3 = if rowIdx == 2 then Color.DriedBlood else Color.Ballpoint
			knob.BorderSizePixel = 0
			knob.ZIndex = zIdx + 2
			knob.Parent = wrap
			makeCorner(knob, 3)
		end
	end
end

-- Every clickable thing on a notebook page is a plain text link (Theme.TextLink): no fill, border or box.
-- Toggle-group links (Solo/Online, difficulty rows) keep their setSelected so the chosen one gets a solid underline.
-- Buttons keep their full size (>= 44px tall) as the tap area; only the look is text.
local choiceLinkSetters: { [TextButton]: (boolean) -> () } = {}

local function paintMultiplayerDiffCard(btn: TextButton, specId: string, selected: boolean, locked: boolean)
	local stroke = btn:FindFirstChildOfClass("UIStroke")
	local accent = btn:FindFirstChild("ModeAccentBar")
	local disabled = (specId == "Nightmare") or (specId == "Endless" and locked)

	local bgColor: Color3
	local strokeColor: Color3
	local accentColor: Color3
	local textColor: Color3

	if specId == "Normal" then
		accentColor = Color3.fromRGB(46, 86, 140)
		bgColor = if selected then Color3.fromRGB(230, 238, 250) else Color3.fromRGB(246, 242, 230)
		strokeColor = if selected then Color3.fromRGB(34, 68, 118) else Color3.fromRGB(165, 160, 146)
		textColor = Color.Ballpoint
	elseif specId == "Nightmare" then
		accentColor = Color.DriedBlood
		bgColor = Color3.fromRGB(238, 224, 224)
		strokeColor = Color3.fromRGB(178, 128, 128)
		textColor = Color3.fromRGB(132, 62, 66)
	else
		accentColor = if disabled then Color3.fromRGB(152, 146, 134) else Color3.fromRGB(196, 134, 26)
		bgColor = if disabled
			then Color3.fromRGB(228, 224, 214)
			elseif selected then Color3.fromRGB(252, 236, 198)
			else Color3.fromRGB(248, 241, 222)
		strokeColor = if disabled
			then Color3.fromRGB(168, 162, 150)
			elseif selected then Color3.fromRGB(168, 104, 16)
			else Color3.fromRGB(190, 164, 116)
		textColor = if disabled then Color.PaperInkMuted else Color.Ballpoint
	end

	btn.BackgroundTransparency = 0
	btn.BackgroundColor3 = bgColor
	btn.TextColor3 = textColor
	btn.FontFace = if selected then Theme.FontFace.HandBold else Theme.FontFace.Printed
	if stroke then
		stroke.Color = strokeColor
		stroke.Thickness = if selected then 2.2 else 1.2
		stroke.Transparency = if disabled then 0.35 elseif selected then 0 else 0.15
	end
	if accent and accent:IsA("Frame") then
		accent.BackgroundColor3 = accentColor
	end
end

local function makeMultiplayerDiffCard(btn: TextButton, specId: string)
	btn:SetAttribute("ModeCardId", specId)
	btn.BackgroundTransparency = 0
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	makeCorner(btn, 4)

	local stroke = Instance.new("UIStroke")
	stroke.Name = "ModeCardStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Thickness = 1.2
	stroke.Parent = btn

	local accent = Instance.new("Frame")
	accent.Name = "ModeAccentBar"
	accent.Size = UDim2.new(1, 0, 0, 4)
	accent.Position = UDim2.fromOffset(0, 0)
	accent.BorderSizePixel = 0
	accent.ZIndex = btn.ZIndex + 1
	accent.Parent = btn

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 6)
	pad.PaddingLeft = UDim.new(0, 5)
	pad.PaddingRight = UDim.new(0, 5)
	pad.PaddingBottom = UDim.new(0, 3)
	pad.Parent = btn

	paintMultiplayerDiffCard(btn, specId, false, false)
end

local function makeChoiceLink(btn: TextButton)
	choiceLinkSetters[btn] = Theme.TextLink(btn)
end

local function setChoice(btn: TextButton, active: boolean)
	local cardId = btn:GetAttribute("ModeCardId")
	if type(cardId) == "string" then
		btn:SetAttribute("CardSelected", active)
		local locked = btn:GetAttribute("CardLocked") == true
		paintMultiplayerDiffCard(btn, cardId, active, locked)
		return
	end
	local setSelected = choiceLinkSetters[btn]
	if setSelected then
		setSelected(active)
	end
end

-- A disabled link fades to muted ink (its underline too) instead of greying out a box.
local function setLinkEnabled(btn: TextButton, enabled: boolean)
	local cardId = btn:GetAttribute("ModeCardId")
	if type(cardId) == "string" then
		btn:SetAttribute("CardLocked", not enabled)
		local selected = btn:GetAttribute("CardSelected") == true
		paintMultiplayerDiffCard(btn, cardId, selected, not enabled)
		return
	end
	local ink = if enabled then Color.Ballpoint else Color.PaperInkMuted
	btn.TextColor3 = ink
	local underline = btn:FindFirstChild("LinkUnderline")
	if underline and underline:IsA("ImageLabel") then
		underline.ImageColor3 = ink
	elseif underline and underline:IsA("Frame") then
		underline.BackgroundColor3 = ink
	end
end

local function loadAvatarThumbnail(userId: number, imgLabel: ImageLabel, fallbackLabel: TextLabel?)
	if type(userId) ~= "number" or userId <= 0 then
		return
	end
	local cached = avatarCache[userId]
	if cached then
		imgLabel.Image = cached
		if fallbackLabel then
			fallbackLabel.Visible = false
		end
		return
	end
	local entry = { Image = imgLabel, Fallback = fallbackLabel }
	local waitList = avatarPending[userId]
	if waitList then
		table.insert(waitList, entry)
		return
	end
	local newList = { entry }
	avatarPending[userId] = newList
	task.spawn(function()
		local resolvedContent = ""
		local isReady = false
		for attempt = 1, 3 do
			local ok, content, ready = pcall(function()
				return Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
			end)
			if ok and type(content) == "string" and content ~= "" then
				resolvedContent = content
				isReady = ready == true
				if isReady then
					break
				end
			end
			if attempt < 3 then
				task.wait(0.4)
			end
		end
		if resolvedContent == "" and userId > 0 then
			resolvedContent = `rbxthumb://type=AvatarHeadShot&id={userId}&w=100&h=100`
		end
		local list = avatarPending[userId]
		avatarPending[userId] = nil
		if resolvedContent ~= "" then
			if isReady then
				avatarCache[userId] = resolvedContent
			end
			if list then
				for _, target in ipairs(list) do
					if target.Image.Parent ~= nil then
						target.Image.Image = resolvedContent
						if target.Fallback and target.Fallback.Parent ~= nil then
							target.Fallback.Visible = false
						end
					end
				end
			end
		end
	end)
end

local function createPortraitFrame(
	parent: GuiObject,
	userId: number,
	sizePx: number,
	zIndex: number,
	showTape: boolean?,
	fallbackText: string?
): Frame
	local frame = Instance.new("Frame")
	frame.Name = "AvatarFrame"
	frame.Size = UDim2.fromOffset(sizePx, sizePx)
	frame.BackgroundColor3 = Color.DutyPaper
	frame.BackgroundTransparency = 0
	frame.BorderSizePixel = 0
	frame.ZIndex = zIndex
	frame.Parent = parent
	Theme.Corner(frame, 2)
	Theme.SketchBorder(frame, Color.Ballpoint, 0.24, zIndex + 3, 1)

	local img = Instance.new("ImageLabel")
	img.Name = "AvatarImage"
	img.Position = UDim2.fromOffset(2, 2)
	img.Size = UDim2.new(1, -4, 1, -4)
	img.BackgroundColor3 = Color.PaperShade
	img.BackgroundTransparency = 0.55
	img.BorderSizePixel = 0
	img.ScaleType = Enum.ScaleType.Crop
	img.Image = ""
	img.ZIndex = zIndex + 1
	img.Parent = frame
	Theme.Corner(img, 1)

	local fallback = Instance.new("TextLabel")
	fallback.Name = "AvatarFallback"
	fallback.Size = UDim2.fromScale(1, 1)
	fallback.BackgroundTransparency = 1
	fallback.Font = Face.Printed
	fallback.TextSize = math.max(12, math.floor(sizePx * 0.46))
	fallback.TextColor3 = Color.PaperInkMuted
	local firstChar = string.upper(string.sub(tostring(fallbackText or "?"), 1, 1))
	fallback.Text = if firstChar ~= "" then firstChar else "?"
	fallback.ZIndex = zIndex + 2
	fallback.Parent = img

	if showTape then
		local tape = Instance.new("Frame")
		tape.Name = "PortraitTape"
		tape.AnchorPoint = Vector2.new(0.5, 0.5)
		tape.Position = UDim2.new(0.5, 0, 0, 0)
		tape.Size = UDim2.fromOffset(14, 5)
		tape.Rotation = -6
		tape.BackgroundColor3 = Color.Tape
		tape.BackgroundTransparency = Alpha.Tape
		tape.BorderSizePixel = 0
		tape.ZIndex = zIndex + 4
		tape.Parent = frame
	end

	loadAvatarThumbnail(userId, img, fallback)
	return frame
end

local function setOnlineNotice(key: string?, rawFallback: string?)
	onlineNoticeToken += 1
	local myToken = onlineNoticeToken
	onlineNoticeKey = key
	onlineNoticeRaw = rawFallback
	if renderOnlineUiFn then
		renderOnlineUiFn()
	end
	if key ~= nil or rawFallback ~= nil then
		task.delay(6, function()
			if onlineNoticeToken == myToken and (onlineNoticeKey ~= nil or onlineNoticeRaw ~= nil) then
				onlineNoticeKey = nil
				onlineNoticeRaw = nil
				if renderOnlineUiFn then
					renderOnlineUiFn()
				end
			end
		end)
	end
end

local function getOnlineNoticeText(): string?
	if onlineNoticeKey ~= nil then
		return i18n.Translate(onlineNoticeKey)
	end
	return onlineNoticeRaw
end

local function findMyRoom(): { [string]: any }?
	local roomList = latestRoomState.Rooms or {}
	for _, room in ipairs(roomList) do
		if type(room.Members) == "table" then
			for _, m in ipairs(room.Members) do
				if m.UserId == localPlayer.UserId then
					return room
				end
			end
		end
	end
	return nil
end

local function applyRoomSnapshotIfTable(resData: unknown)
	if type(resData) == "table" and type((resData :: any).Rooms) == "table" then
		local snap = resData :: { [string]: any }
		latestRoomState = {
			ShiftInProgress = snap.ShiftInProgress == true,
			Phase = tostring(snap.Phase or latestRoomState.Phase),
			CurrentHour = tonumber(snap.CurrentHour) or 0,
			Rooms = snap.Rooms,
		}
		if renderOnlineUiFn then
			renderOnlineUiFn()
		end
	end
end

local function attemptJoinRoom(roomId: string)
	task.spawn(function()
		local okCall, okRes, resData = pcall(function()
			return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("JoinRoom", roomId)
		end)
		if not okCall then
			setOnlineNotice("menu.friend_follow_err", nil)
			return
		end
		if okRes then
			setOnlineNotice(nil, nil)
			applyRoomSnapshotIfTable(resData)
		elseif resData == "FriendsOnly" then
			setOnlineNotice("menu.room_locked_friends_err", nil)
		elseif type(resData) == "string" and resData ~= "" then
			setOnlineNotice(nil, resData)
		end
	end)
end

local function attemptFollowFriend(targetUserId: number)
	task.spawn(function()
		local okCall, okRes, _resData = pcall(function()
			return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("FollowFriend", {
				TargetUserId = targetUserId,
			})
		end)
		if not okCall or not okRes then
			setOnlineNotice("menu.friend_follow_err", nil)
		else
			setOnlineNotice(nil, nil)
		end
	end)
end

local function promptInviteFriends()
	task.spawn(function()
		pcall(function()
			local okCan, canSend = pcall(function()
				return SocialService:CanSendGameInviteAsync(localPlayer)
			end)
			if not okCan or canSend ~= false then
				SocialService:PromptGameInvite(localPlayer)
			end
		end)
	end)
end

local function refreshFriendsAsync(force: boolean?)
	if friendsFetchInFlight then
		return
	end
	if not force and (os.clock() - lastFriendsFetchAt) < FRIENDS_REFRESH_COOLDOWN and #friendsListCache > 0 then
		return
	end
	friendsFetchInFlight = true
	task.spawn(function()
		local byId: { [number]: FriendEntry } = {}
		local lobbyPlaceId = if Constants.PlaceIds.Lobby ~= 0 then Constants.PlaceIds.Lobby else game.PlaceId
		local shiftPlaceId = Constants.PlaceIds.Shift

		if localPlayer.UserId > 0 then
			local okPages, friendPages = pcall(function()
				return Players:GetFriendsAsync(localPlayer.UserId)
			end)
			if okPages and friendPages then
				local pageCount = 0
				while pageCount < 4 do
					pageCount += 1
					local okCur, pageItems = pcall(function()
						return friendPages:GetCurrentPage()
					end)
					if okCur and type(pageItems) == "table" then
						for _, item in ipairs(pageItems :: { { [string]: any } }) do
							local uid = tonumber(item.Id) or 0
							if uid > 0 and uid ~= localPlayer.UserId then
								local uName = tostring(item.Username or ("Player " .. tostring(uid)))
								local dName = tostring(item.DisplayName or uName)
								byId[uid] = {
									UserId = uid,
									Username = uName,
									DisplayName = dName,
									IsOnline = item.IsOnline == true,
									InMoonMart = false,
									InPrivateShift = false,
									LocationType = 0,
									PlaceId = 0,
									GameId = "",
								}
							end
						end
					end
					if friendPages.IsFinished then
						break
					end
					local okAdv = pcall(function()
						friendPages:AdvanceToNextPageAsync()
					end)
					if not okAdv then
						break
					end
				end
			end

			local okOnline, onlineList = pcall(function()
				return localPlayer:GetFriendsOnlineAsync(200)
			end)
			if okOnline and type(onlineList) == "table" then
				for _, rawEntry in ipairs(onlineList :: { { [string]: any } }) do
					local uid = tonumber(rawEntry.VisitorId or rawEntry.Id) or 0
					if uid > 0 and uid ~= localPlayer.UserId then
						local locType = tonumber(rawEntry.LocationType) or 0
						local placeId = tonumber(rawEntry.PlaceId) or 0
						local gameId = tostring(rawEntry.GameId or "")
						local isShiftSubPlace = (shiftPlaceId ~= 0 and shiftPlaceId ~= lobbyPlaceId and placeId == shiftPlaceId)
						local isMoonMartPlace = (
							placeId ~= 0
							and (
								placeId == game.PlaceId
								or placeId == lobbyPlaceId
								or (shiftPlaceId ~= 0 and placeId == shiftPlaceId)
							)
						)
						local inGame = (locType == 4 or locType == 1 or isMoonMartPlace)
						local inPrivateShift = inGame and isMoonMartPlace and (isShiftSubPlace or gameId == "")
						local existing = byId[uid]
						local uName = tostring(rawEntry.UserName or (if existing then existing.Username else ("Player " .. tostring(uid))))
						local dName = tostring(rawEntry.DisplayName or (if existing then existing.DisplayName else uName))
						byId[uid] = {
							UserId = uid,
							Username = uName,
							DisplayName = dName,
							IsOnline = (rawEntry.IsOnline ~= false),
							InMoonMart = inGame and isMoonMartPlace,
							InPrivateShift = inPrivateShift,
							LocationType = locType,
							PlaceId = placeId,
							GameId = gameId,
						}
					end
				end
			end
		end

		local nextList: { FriendEntry } = {}
		for _, entry in pairs(byId) do
			table.insert(nextList, entry)
		end
		friendsListCache = nextList
		lastFriendsFetchAt = os.clock()
		friendsFetchInFlight = false

		if isMenuActive and selectedPartyMode == "Online" and renderOnlineUiFn then
			renderOnlineUiFn()
		end
	end)
end

local function refreshSelectionButtons()
	for diff, btn in pairs(diffBtnRefs) do
		setChoice(btn, diff == selectedDifficulty)
	end
	for diff, btn in pairs(onlineDiffBtnRefs) do
		setChoice(btn, diff == selectedDifficulty)
	end
	for mode, btn in pairs(modeBtnRefs) do
		setChoice(btn, mode == selectedPartyMode)
	end
	if soloPanelFrameRef then
		soloPanelFrameRef.Visible = (selectedPartyMode == "Solo")
	end
	if onlinePanelFrameRef then
		onlinePanelFrameRef.Visible = (selectedPartyMode == "Online")
	end
	if selectedPartyMode == "Online" then
		refreshFriendsAsync(false)
	end
	if guide and guide.Active then guide:Refresh() end
	if renderOnlineUiFn then
		renderOnlineUiFn()
	end
end

-- docs/23 A4: Endless stays locked until the Day-5 manager talk (the server refuses it too)
local function isEndlessLocked(): boolean
	return latestProfile == nil or latestProfile.EndlessUnlocked ~= true
end

-- docs/23: Endless lock on every difficulty row, and the "NEW" badge on the Tutorial button
local function refreshProgressionLocks()
	local locked = isEndlessLocked()
	if locked and selectedDifficulty == "Endless" then
		selectedDifficulty = "Normal"
		refreshSelectionButtons()
	end
	local lockedLong = i18n.Translate("menu.diff_endless_locked")
	local lockedShort = i18n.Translate("menu.diff_endless_locked_short")
	for index, row in ipairs({ { diffBtnRefs, lockedLong }, { onlineDiffBtnRefs, lockedShort }, { lobbyDiffBtnRefs, lockedShort } }) do
		local refs, lockedText = row[1] :: { [string]: TextButton }, row[2] :: string
		local nightmare = refs.Nightmare
		if nightmare then
			local label = i18n.Translate("menu.diff_nightmare")
			nightmare.Text = if index == 1 then label else string.gsub(label, " — ", "\n")
			nightmare.Interactable = false
			nightmare.Active = false
			nightmare.Selectable = false
			nightmare.AutoButtonColor = false
			setLinkEnabled(nightmare, false)
		end
		local btn = refs.Endless
		if btn then
			btn.Text = if locked then lockedText else i18n.Translate("menu.diff_endless")
			setLinkEnabled(btn, not locked)
			btn.AutoButtonColor = not locked
		end
	end

	local showNew = latestProfile ~= nil and latestProfile.HasCompletedTutorial == true and latestProfile.SeenTutorialV2 ~= true
	if tutorialBtnRef and showNew and not tutorialNewBadge then
		local badge = Instance.new("TextLabel")
		badge.Name = "TutorialNewBadge"
		badge.AnchorPoint = Vector2.new(1, 0.5)
		badge.Position = UDim2.new(1, -8, 0.5, 0)
		badge.Size = UDim2.fromOffset(64, 26)
		badge.BackgroundTransparency = 1
		badge.FontFace = Theme.FontFace.HandBold
		badge.TextSize = 20
		badge.TextColor3 = Color.DriedBlood
		badge.Rotation = -6
		badge.ZIndex = 34
		badge.Parent = tutorialBtnRef
		tutorialNewBadge = badge
	end
	if tutorialNewBadge then
		tutorialNewBadge.Text = i18n.Translate("menu.tutorial_new")
		tutorialNewBadge.Visible = showNew
	end
end

local function refreshBookIndexHighlight()
	for id, tBtn in pairs(tabBtnRefs) do
		local active = (id == activeBookPage)
		tBtn.BackgroundColor3 = if active then Color.Cream else Color.PaperShade
		tBtn.Position = UDim2.new(tBtn.Position.X.Scale, tBtn.Position.X.Offset, 0, if active then 0 else 6)
		tBtn.Size = UDim2.fromOffset(56, if active then 42 else 36)
		tBtn.ZIndex = if active then 16 else 11
	end
	if rightHeaderLabel then
		local key = if activeBookPage == "Shift"
			then "menu.select_difficulty"
			elseif activeBookPage == "Shop" then "menu.shop_title"
			elseif activeBookPage == "Codex" then "menu.codex_title"
			elseif activeBookPage == "Settings" then "settings.tab"
			else "menu.tutorial"
		rightHeaderLabel.Text = i18n.Translate(key)
	end
end

local function setBlur(open: boolean)
	if menuBlur then
		TweenService:Create(menuBlur, TweenInfo.new(.24), { Size = if open then 17 else 0 }):Play()
	end
end

local function renderLobbySettings()
	if not settingsScroll then
		return
	end
	local renderFn = (RulebookSections :: any).RenderSettings
	if type(renderFn) == "function" then
		renderFn(settingsScroll, { InShift = false }, RulebookSections.NotebookMetrics)
		return
	end
	local panelMod = Shared.UI:FindFirstChild("SettingsPanel")
	if panelMod and panelMod:IsA("ModuleScript") then
		local okP, mod = pcall(require, panelMod :: any)
		if okP and type(mod) == "table" and type((mod :: any).Render) == "function" then
			(mod :: any).Render(settingsScroll, { InShift = false }, RulebookSections.NotebookMetrics)
		end
	end
end

local function showPageContent(pageId: BookPageId)
	closePocketPicker()
	activeBookPage = pageId
	if shiftPageFrame then shiftPageFrame.Visible = (pageId == "Shift") end
	if shopPageFrame then shopPageFrame.Visible = (pageId == "Shop") end
	if codexPageFrame then codexPageFrame.Visible = (pageId == "Codex") end
	if tutorialPageFrame then tutorialPageFrame.Visible = (pageId == "Tutorial") end
	if settingsPageFrame then settingsPageFrame.Visible = (pageId == "Settings") end
	if pageId == "Settings" then
		renderLobbySettings()
	elseif pageId == "Shift" and selectedPartyMode == "Online" then
		refreshFriendsAsync(false)
	end
	guide:Visible(pageId == "Codex")
	if pageId ~= "Codex" then binding:Stock("Overview",pageId) end
	refreshBookIndexHighlight()
end

local function navigate(target: number)
	if not binding or binding.Busy then return end
	local from = if isBookOpen then table.find(chapters,activeBookPage) or 1 else 0
	binding:FocusLeft(false)
	if target == from then return end
	if atmosphereController then atmosphereController:PlaySfx("SfxPageFlip",nil,1.05) end
	setBlur(target > 0)
	binding:Turn(from,target,function(i: number)
		isBookOpen = i ~= 0
		if bookCoverFrame then bookCoverFrame.Visible = i == 0 end
		if openBookSpread then openBookSpread.Visible = i > 0 end
		if i > 0 then
			showPageContent(chapters[i])
		else
			guide:Visible(false)
			closePocketPicker()
		end
	end)
end

local function openManualSpread(page: BookPageId)
	navigate(table.find(chapters,page) or 1)
end

local function closeManualToCover()
	navigate(0)
end

local function populateShopAndCodex()
	if not shopScroll then return end
	for _, ch in ipairs(shopScroll:GetChildren()) do
		if ch:IsA("GuiObject") then ch:Destroy() end
	end
	local folios = {}
	local section: TextLabel?
	local items: {any} = {}

	local prof = latestProfile or {
		MoonCoins = 0,
		OwnedItems = { Flashlight_Standard = true, Title_NightTrainee = true },
		EquippedLoadout = { StarterTool = "Flashlight_Standard", CharmId = nil, CosmeticTitle = "Title_NightTrainee" },
		EndingsUnlocked = {},
		Stats = { ShiftsCleared = 0, ShiftsFailed = 0 },
	}
	local endingsTbl = prof.EndingsUnlocked or prof.UnlockedEndings
	local coinsTxt = i18n.Translate("menu.coins_label", { coins = tostring(prof.MoonCoins or 0) })
	if coinsBadgeLabel then coinsBadgeLabel.Text = coinsTxt end
	if spreadCoinsLabel then spreadCoinsLabel.Text = `{coinsTxt}` end
	-- Overview ledger: captions are separate printed labels (see makeStatLine); these are the hand-written values.
	if overviewClearedLabel then
		local cCount = if prof.Stats then tostring(prof.Stats.ShiftsCleared or 0) else "0"
		overviewClearedLabel.Text = cCount
	end
	if overviewFailedLabel then
		local fCount = if prof.Stats then tostring(prof.Stats.ShiftsFailed or 0) else "0"
		overviewFailedLabel.Text = fCount
	end
	if overviewEndingsLabel then
		local unlockedN = 0
		if type(endingsTbl) == "table" then
			for _, v in pairs(endingsTbl) do
				if v then unlockedN += 1 end
			end
		end
		overviewEndingsLabel.Text = `{unlockedN}/5`
	end

	-- Index-style pinned grid: 2 columns wide (1 column ultra-narrow), square 1:1 retro Thai ad-poster card
	local shopOrder = 0
	local function nextShopOrder(): number
		shopOrder += 1
		return shopOrder
	end
	local function addShopSectionLabel(textKey: string)
		local hdr = Instance.new("TextLabel")
		hdr.Name = "ShopSectionLabel"
		hdr.LayoutOrder = nextShopOrder()
		hdr.Size = UDim2.new(1, -6, 0, 24)
		hdr.BackgroundTransparency = 1
		hdr.Font = Face.Printed
		hdr.TextSize = TextSize.Body
		hdr.TextXAlignment = Enum.TextXAlignment.Left
		hdr.TextColor3 = Color.DriedBlood
		hdr.Text = i18n.Translate(textKey)
		hdr.ZIndex = 17
		hdr.Parent = shopScroll
		section = hdr
		fitText(hdr, 16)
	end

	local posterAssets: any = nil
	local posterModObj = Shared.Config:FindFirstChild("ShopPosterAssets")
	if posterModObj and posterModObj:IsA("ModuleScript") then
		local okP, modP = pcall(require, posterModObj :: any)
		if okP and type(modP) == "table" and type((modP :: any).Get) == "function" then
			posterAssets = modP
		end
	end

	local cols = 2
	local colGap = 10
	local rowGap = 14
	local cardW = if cols == 2 then 142 else 284
	local posterSize = if cols == 2 then 126 else 164
	local baseCardH = if cols == 2 then 266 else 304
	local dualCardH = baseCardH + 54

	local function createShopGrid(name: string): Frame
		local grid = Instance.new("Frame")
		grid.Name = name
		grid.LayoutOrder = nextShopOrder()
		grid.Size = UDim2.new(1, -6, 0, 10)
		grid.BackgroundTransparency = 1
		grid.ClipsDescendants = false
		grid.ZIndex = 16
		grid.Parent = shopScroll
		return grid
	end

	type SecondaryActionSpec = {
		Text: string,
		OnAction: (TextButton) -> (),
	}

	local function buildPinnedPosterCard(
		grid: Frame,
		idx: number,
		cardH: number,
		itemId: string,
		itemName: string,
		itemDesc: string,
		defaultBadgeKey: string,
		priceNum: number,
		statusText: string,
		statusActive: boolean,
		actionText: string,
		isEquippedStamp: boolean,
		isLockedAction: boolean,
		onAction: (TextButton) -> (),
		secondaryAction: SecondaryActionSpec?
	)
		local col = (idx - 1) % cols
		local cardX = if cols == 2 then col * (cardW + colGap) else 6
		local cardY = 7
		if col == 0 then
			table.insert(folios, {Header = section, Grid = grid})
		end

		local card = Instance.new("Frame")
		card.Name = `ShopCard_{itemId}`
		card.Position = UDim2.fromOffset(cardX, cardY)
		card.Size = UDim2.fromOffset(cardW, cardH)
		card.BackgroundColor3 = Color.StripPaper
		card.BackgroundTransparency = 0
		card.BorderSizePixel = 0
		card.Rotation = (((idx * 37) % 5) - 2) * 0.45
		card.ZIndex = 16
		card.Parent = grid
		Theme.Corner(card,2)
		table.insert(items, {Card = card, Folio = #folios})
		Theme.SketchBorder(card, Color.Ballpoint, 0.30, 20, 0)

		-- Masking tape pinned at top center
		local tape = Instance.new("Frame")
		tape.Name = "PinTape"
		tape.AnchorPoint = Vector2.new(0.5, 0.5)
		tape.Position = UDim2.new(0.5, 0, 0, 1)
		tape.Size = UDim2.fromOffset(38, 11)
		tape.Rotation = if idx % 2 == 0 then -5 else 5
		tape.BackgroundColor3 = Color.Tape
		tape.BackgroundTransparency = Alpha.Tape
		tape.BorderSizePixel = 0
		tape.ZIndex = 21
		tape.Parent = card

		local posterInfo: any = if posterAssets then posterAssets.Get(itemId) else nil
		local posterImageId = if type(posterInfo) == "table" and type(posterInfo.ImageId) == "string"
			then posterInfo.ImageId
			elseif type(posterInfo) == "string" then posterInfo
			else ""
		local posterBg = if type(posterInfo) == "table" and typeof(posterInfo.BgColor) == "Color3"
			then posterInfo.BgColor
			else Color.DutyPaper
		local posterAccent = if type(posterInfo) == "table" and typeof(posterInfo.AccentColor) == "Color3"
			then posterInfo.AccentColor
			else Color.DriedBlood
		local badgeKey = if type(posterInfo) == "table" and type(posterInfo.BadgeTextKey) == "string"
			then posterInfo.BadgeTextKey
			else defaultBadgeKey

		-- Square 1:1 retro Thai ad-poster
		local posterX = math.floor((cardW - posterSize) / 2)
		local posterFrame = Instance.new("Frame")
		posterFrame.Name = "PosterFrame"
		posterFrame.Position = UDim2.fromOffset(posterX, 10)
		posterFrame.Size = UDim2.fromOffset(posterSize, posterSize)
		posterFrame.BackgroundColor3 = posterBg
		posterFrame.BorderSizePixel = 0
		posterFrame.ClipsDescendants = true
		posterFrame.ZIndex = 17
		posterFrame.Parent = card
		Theme.Corner(posterFrame, 2)
		Theme.Stroke(posterFrame, Color.Ballpoint, 1.2, 0.25)

		if posterImageId ~= "" then
			local posterImg = Instance.new("ImageLabel")
			posterImg.Name = "PosterImage"
			posterImg.Size = UDim2.fromScale(1, 1)
			posterImg.BackgroundTransparency = 1
			posterImg.Image = posterImageId
			posterImg.ScaleType = Enum.ScaleType.Fit
			posterImg.ZIndex = 18
			posterImg.Parent = posterFrame
		else
			-- Vintage stylized Thai poster fallback
			local innerBorder = Instance.new("Frame")
			innerBorder.Position = UDim2.fromOffset(5, 5)
			innerBorder.Size = UDim2.new(1, -10, 1, -10)
			innerBorder.BackgroundTransparency = 1
			innerBorder.ZIndex = 18
			innerBorder.Parent = posterFrame
			Theme.Stroke(innerBorder, posterAccent, 1.4, 0.25)

			local emblem = Instance.new("Frame")
			emblem.AnchorPoint = Vector2.new(0.5, 0.5)
			emblem.Position = UDim2.fromScale(0.5, 0.42)
			emblem.Size = UDim2.fromOffset(44, 44)
			emblem.BackgroundColor3 = posterAccent
			emblem.BackgroundTransparency = 0.82
			emblem.BorderSizePixel = 0
			emblem.ZIndex = 18
			emblem.Parent = posterFrame
			Theme.Round(emblem)
			Theme.Stroke(emblem, posterAccent, 1.5, 0.25)

			local posterTitle = Instance.new("TextLabel")
			posterTitle.Position = UDim2.fromOffset(8, 22)
			posterTitle.Size = UDim2.new(1, -16, 1, -44)
			posterTitle.BackgroundTransparency = 1
			posterTitle.Font = Face.Printed
			posterTitle.TextColor3 = posterAccent
			posterTitle.Text = itemName
			posterTitle.ZIndex = 19
			posterTitle.Parent = posterFrame
			fitText(posterTitle, TextSize.Body)
		end

		-- Category badge pill (top-left of poster)
		local badgePill = Instance.new("TextLabel")
		badgePill.Name = "CategoryBadge"
		badgePill.Position = UDim2.fromOffset(4, 4)
		badgePill.AutomaticSize = Enum.AutomaticSize.X
		badgePill.Size = UDim2.fromOffset(0, 16)
		badgePill.BackgroundColor3 = posterAccent
		badgePill.BackgroundTransparency = 0.08
		badgePill.BorderSizePixel = 0
		badgePill.Font = Face.Printed
		badgePill.TextSize = 10
		badgePill.TextColor3 = Color.Cream
		badgePill.Text = i18n.Translate(badgeKey)
		badgePill.ZIndex = 20
		badgePill.Parent = posterFrame
		Theme.Corner(badgePill, 2)
		local bPad = Instance.new("UIPadding")
		bPad.PaddingLeft = UDim.new(0, 4)
		bPad.PaddingRight = UDim.new(0, 4)
		bPad.Parent = badgePill

		-- Vintage price tag / stamp (bottom-right of poster)
		local priceTag = Instance.new("TextLabel")
		priceTag.Name = "PriceStamp"
		priceTag.AnchorPoint = Vector2.new(1, 1)
		priceTag.Position = UDim2.new(1, -4, 1, -4)
		priceTag.AutomaticSize = Enum.AutomaticSize.X
		priceTag.Size = UDim2.fromOffset(0, 18)
		priceTag.Rotation = -5
		priceTag.BackgroundColor3 = Color.DutyPaper
		priceTag.BackgroundTransparency = 0.06
		priceTag.BorderSizePixel = 0
		priceTag.Font = Face.Machine
		priceTag.TextSize = 11
		priceTag.TextColor3 = Color.DriedBlood
		priceTag.Text = if priceNum > 0 then `{priceNum}` elseif isLockedAction then "★" else "0"
		priceTag.ZIndex = 20
		priceTag.Parent = posterFrame
		Theme.Corner(priceTag, 2)
		Theme.Stroke(priceTag, Color.DriedBlood, 1.2, 0.2)
		local pPad = Instance.new("UIPadding")
		pPad.PaddingLeft = UDim.new(0, 5)
		pPad.PaddingRight = UDim.new(0, 5)
		pPad.Parent = priceTag

		-- Below poster: Name, Description (สรรพคุณ), Owned/Stock, and 44px Action Button
		local contentY = 10 + posterSize + 6
		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "ItemName"
		nameLbl.Position = UDim2.fromOffset(7, contentY)
		nameLbl.Size = UDim2.new(1, -14, 0, 20)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = Face.Printed
		nameLbl.TextSize = TextSize.Body
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextColor3 = Color.Ballpoint
		nameLbl.Text = itemName
		nameLbl.ZIndex = 18
		nameLbl.Parent = card
		fitText(nameLbl, TextSize.Body)

		local descLbl = Instance.new("TextLabel")
		descLbl.Name = "ItemDesc"
		descLbl.Position = UDim2.fromOffset(7, contentY + 20)
		descLbl.Size = UDim2.new(1, -14, 0, 36)
		descLbl.BackgroundTransparency = 1
		descLbl.Font = Face.Hand
		descLbl.TextSize = 14
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.TextColor3 = Color.PaperInkMuted
		descLbl.Text = itemDesc
		descLbl.ZIndex = 18
		descLbl.Parent = card
		fitText(descLbl, 14)

		local stockLbl = Instance.new("TextLabel")
		stockLbl.Name = "StockOrStatus"
		stockLbl.Position = UDim2.fromOffset(7, contentY + 58)
		stockLbl.Size = UDim2.new(1, -14, 0, 18)
		stockLbl.BackgroundTransparency = 1
		stockLbl.Font = Face.Hand
		stockLbl.TextSize = 14
		stockLbl.TextXAlignment = Enum.TextXAlignment.Left
		stockLbl.TextColor3 = if statusActive then Color.Ballpoint else Color.PaperInkMuted
		stockLbl.Text = statusText
		stockLbl.ZIndex = 18
		stockLbl.Parent = card
		fitText(stockLbl, 14)

		local hasSecondary = secondaryAction ~= nil
		local actBtnY = if hasSecondary then cardH - 98 else cardH - 48
		local actBtn = Instance.new("TextButton")
		actBtn.Name = "ActionBtn"
		actBtn.Position = UDim2.fromOffset(7, actBtnY)
		actBtn.Size = UDim2.new(1, -14, 0, 44)
		actBtn.Font = Face.Printed
		actBtn.TextSize = TextSize.Body
		actBtn.Text = actionText
		actBtn.ZIndex = 19
		actBtn.Parent = card
		fitText(actBtn, TextSize.Body)
		local actPad = Instance.new("UIPadding")
		actPad.PaddingLeft = UDim.new(0, 4)
		actPad.PaddingRight = UDim.new(0, 4)
		actPad.Parent = actBtn
		if isEquippedStamp then
			actBtn.BackgroundTransparency = 1
			actBtn.TextColor3 = Color.DriedBlood
			makeCorner(actBtn, 3)
			makeStroke(actBtn, Color.DriedBlood, 1.5, Alpha.Stamp)
		elseif isLockedAction then
			actBtn.BackgroundColor3 = Color.PaperShade
			actBtn.BackgroundTransparency = 0.45
			actBtn.TextColor3 = Color.PaperInkMuted
			actBtn.AutoButtonColor = false
			makeCorner(actBtn, 3)
		else
			actBtn.BackgroundColor3 = Color.DutyPaper
			actBtn.BackgroundTransparency = 0
			actBtn.TextColor3 = Color.Ballpoint
			makeCorner(actBtn, 3)
			makeStroke(actBtn, Color.Ballpoint, 1.2, 0.35)
		end

		actBtn.MouseButton1Click:Connect(function()
			onAction(actBtn)
		end)

		if secondaryAction then
			local secBtn = Instance.new("TextButton")
			secBtn.Name = "RobuxActionBtn"
			secBtn.Position = UDim2.fromOffset(7, cardH - 49)
			secBtn.Size = UDim2.new(1, -14, 0, 44)
			secBtn.BackgroundColor3 = Color.StripPaper:Lerp(Color.SignAmber, 0.14)
			secBtn.BackgroundTransparency = 0
			secBtn.Font = Face.Printed
			secBtn.TextSize = TextSize.Body
			secBtn.TextColor3 = Color.Ballpoint
			secBtn.Text = secondaryAction.Text
			secBtn.ZIndex = 19
			secBtn.Parent = card
			fitText(secBtn, TextSize.Body)
			makeCorner(secBtn, 3)
			makeStroke(secBtn, Color.SignAmber, 1.4, 0.12)
			local secPad = Instance.new("UIPadding")
			secPad.PaddingLeft = UDim.new(0, 4)
			secPad.PaddingRight = UDim.new(0, 4)
			secPad.Parent = secBtn
			secBtn.MouseButton1Click:Connect(function()
				secondaryAction.OnAction(secBtn)
			end)
		end
	end

	addShopSectionLabel("menu.shop_section_mooncoins")
	local moonCoinsGrid = createShopGrid("MoonCoinsGrid")
	local coinCardH = baseCardH
	local starterPack = MonetizationConfig.StarterPackProduct
	local starterRobux = RobuxPriceResolver.GetDisplayPrice(starterPack.ItemId, starterPack.Robux)
	local starterOwned = prof.OwnedItems and prof.OwnedItems.StarterPack == true
	local starterBusy = false
	buildPinnedPosterCard(
		moonCoinsGrid,
		1,
		coinCardH,
		starterPack.ItemId,
		i18n.Translate("shop.starter_pack.name"),
		i18n.Translate("shop.starter_pack.desc"),
		"shop.badge_bundle",
		starterRobux,
		if starterOwned then i18n.Translate("menu.owned") else `{starterRobux} R$`,
		starterOwned,
		if starterOwned then i18n.Translate("menu.starter_pack_owned") else i18n.Translate("menu.buy_robux", { robux = tostring(starterRobux) }),
		starterOwned,
		starterOwned,
		function(btn: TextButton)
			if starterOwned or starterBusy then
				return
			end
			starterBusy = true
			task.spawn(function()
				local shopFn = Remotes.GetFunction("Lobby", "ShopAction")
				local ok, res = shopFn:InvokeServer("BuyRobux", starterPack.ItemId)
				if not ok and type(res) == "string" then
					btn.Text = res
				end
				starterBusy = false
			end)
		end,
		nil
	)
	local extraSlotProd = MonetizationConfig.ExtraEquipSlotProduct
	local extraRobux = RobuxPriceResolver.GetDisplayPrice(extraSlotProd.ItemId, extraSlotProd.Robux)
	local extraOwned = (prof.OwnedItems and prof.OwnedItems.ExtraEquipSlot == true)
		or localPlayer:GetAttribute("HasExtraSlot") == true
		or localPlayer:GetAttribute("HasPocketSlotPass") == true
	local extraBusy = false
	buildPinnedPosterCard(
		moonCoinsGrid,
		2,
		coinCardH,
		extraSlotProd.ItemId,
		i18n.Translate("freetime.extralot_title"),
		i18n.Translate("freetime.extralot_desc"),
		"shop.badge_gear",
		extraRobux,
		if extraOwned then i18n.Translate("freetime.unlocked_badge") else `{extraRobux} R$`,
		extraOwned,
		if extraOwned then i18n.Translate("freetime.unlocked_badge") else i18n.Translate("menu.buy_robux", { robux = tostring(extraRobux) }),
		extraOwned,
		extraOwned,
		function(btn: TextButton)
			if extraOwned or extraBusy then
				return
			end
			extraBusy = true
			task.spawn(function()
				local shopFn = Remotes.GetFunction("Lobby", "ShopAction")
				local ok, res = shopFn:InvokeServer("BuyRobux", extraSlotProd.ItemId)
				if not ok and type(res) == "string" then
					btn.Text = res
				end
				extraBusy = false
			end)
		end,
		nil
	)
	local coinPacksList = MonetizationConfig.MoonCoinPacks
	for packIdx, pack in ipairs(coinPacksList) do
		local packRobux = RobuxPriceResolver.GetDisplayPrice(pack.ItemId, pack.Robux)
		local packBusy = false
		buildPinnedPosterCard(
			moonCoinsGrid,
			packIdx + 2,
			coinCardH,
			pack.ItemId,
			i18n.Translate(pack.NameKey),
			i18n.Translate("shop.mooncoin_pack.desc"),
			"shop.badge_mooncoins",
			packRobux,
			`{packRobux} R$`,
			true,
			i18n.Translate("menu.buy_robux", { robux = tostring(packRobux) }),
			false,
			false,
			function(btn: TextButton)
				if packBusy then
					return
				end
				packBusy = true
				task.spawn(function()
					local shopFn = Remotes.GetFunction("Lobby", "ShopAction")
					local ok, res = shopFn:InvokeServer("BuyRobux", pack.ItemId)
					if not ok and type(res) == "string" then
						btn.Text = res
					end
					packBusy = false
				end)
			end,
			nil
		)
	end
	local coinRows = math.max(1, math.ceil((#coinPacksList + 2) / cols))
	moonCoinsGrid.Size = UDim2.new(1, -6, 0, coinRows * (coinCardH + rowGap) + 8)

	addShopSectionLabel("menu.shop_section_supplies")
	local suppliesGrid = createShopGrid("SuppliesGrid")
	local rawConsumables = (prof :: any).Consumables
	local consumableStock: { [string]: any } = if type(rawConsumables) == "table" then rawConsumables else {}
	local suppliesList = ConsumablesConfig.List()
	local hasSupplyRobux = false
	for _, def in ipairs(suppliesList) do
		if def.RobuxBundle and def.RobuxBundle.ProductId > 0 then
			hasSupplyRobux = true
			break
		end
	end
	local supplyCardH = if hasSupplyRobux then dualCardH else baseCardH
	for supplyIdx, def in ipairs(suppliesList) do
		local stock = math.max(0, math.floor(tonumber(consumableStock[def.Id]) or 0))
		local defaultBadge = if def.Id == "KwaiThanu" or def.Id == "BlessedBuffaloHide"
			then "shop.badge_prank"
			else "shop.badge_consumable"
		local busy = false
		local secondarySpec: SecondaryActionSpec? = nil
		if def.RobuxBundle and def.RobuxBundle.ProductId > 0 then
			local robuxPrice = RobuxPriceResolver.GetDisplayPrice(def.Id, def.RobuxBundle.Robux)
			local robuxBusy = false
			secondarySpec = {
				Text = i18n.Translate("freetime.buy_robux_bundle", {
					count = tostring(def.RobuxBundle.Count),
					robux = tostring(robuxPrice),
				}),
				OnAction = function(btn: TextButton)
					if robuxBusy then
						return
					end
					robuxBusy = true
					task.spawn(function()
						local shopFn = Remotes.GetFunction("Lobby", "ShopAction")
						local ok, res = shopFn:InvokeServer("BuyRobux", def.Id)
						if not ok and type(res) == "string" then
							btn.Text = if res == "NotConfigured" then i18n.Translate("freetime.robux_not_configured") else res
						end
						robuxBusy = false
					end)
				end,
			}
		end
		buildPinnedPosterCard(
			suppliesGrid,
			supplyIdx,
			supplyCardH,
			def.Id,
			i18n.Translate(def.NameKey),
			i18n.Translate(def.DescriptionKey),
			defaultBadge,
			def.PriceMoonCoins,
			i18n.Translate("menu.in_stock", { count = tostring(stock) }),
			stock > 0,
			i18n.Translate("menu.buy", { price = tostring(def.PriceMoonCoins) }),
			false,
			false,
			function(btn: TextButton)
				if busy then
					return
				end
				busy = true
				task.spawn(function()
					local shopFn = Remotes.GetFunction("Lobby", "ShopAction")
					local ok, res = shopFn:InvokeServer("Buy", def.Id)
					if ok then
						local okP, profRes = shopFn:InvokeServer("GetProfile")
						if okP and type(profRes) == "table" then
							latestProfile = profRes :: { [string]: any }
							populateShopAndCodex()
						end
					elseif type(res) == "string" then
						btn.Text = if res == "InsufficientCoins" then i18n.Translate("menu.not_enough_coins") else res
					end
					busy = false
				end)
			end,
			secondarySpec
		)
	end
	local supplyRows = math.max(1, math.ceil(#suppliesList / cols))
	suppliesGrid.Size = UDim2.new(1, -6, 0, supplyRows * (supplyCardH + rowGap) + 8)

	addShopSectionLabel("menu.shop_section_gear")
	local gearGrid = createShopGrid("GearGrid")

	local catOrder: { [string]: number } = { StarterTool = 1, Charm = 2, CosmeticTitle = 3 }
	local itemsList: { any } = {}
	for _, item in pairs(ShopAndCodexConfig.ShopItems) do
		table.insert(itemsList, item)
	end
	table.sort(itemsList, function(a: any, b: any)
		local ca = catOrder[tostring(a.Category)] or 9
		local cb = catOrder[tostring(b.Category)] or 9
		if ca ~= cb then return ca < cb end
		if a.PriceMoonCoins ~= b.PriceMoonCoins then return a.PriceMoonCoins < b.PriceMoonCoins end
		return tostring(a.Id) < tostring(b.Id)
	end)

	local proOwned = prof.OwnedItems and prof.OwnedItems.Flashlight_Pro == true
	local gearCardH = if not proOwned then dualCardH else baseCardH
	for itemIdx, item in ipairs(itemsList) do
		local owned = prof.OwnedItems and prof.OwnedItems[item.Id] == true
		local equipped = prof.EquippedLoadout
			and ((item.Category == "StarterTool" and prof.EquippedLoadout.StarterTool == item.Id)
				or (item.Category == "Charm" and prof.EquippedLoadout.CharmId == item.Id)
				or (item.Category == "CosmeticTitle" and prof.EquippedLoadout.CosmeticTitle == item.Id))
		local statusTxt = if equipped
			then i18n.Translate("menu.equipped")
			elseif owned then i18n.Translate("menu.owned")
			elseif item.UnlockOnly then i18n.Translate("menu.unlock_from_index")
			else i18n.Translate("menu.buy", { price = tostring(item.PriceMoonCoins) })
		local actTxt = if equipped
			then i18n.Translate("menu.equipped")
			elseif owned then i18n.Translate("menu.equip")
			elseif item.UnlockOnly then i18n.Translate("menu.unlock_from_index")
			else i18n.Translate("menu.buy", { price = tostring(item.PriceMoonCoins) })
		local locked = (item.UnlockOnly == true) and not owned
		local busy = false
		local gearSecondary: SecondaryActionSpec? = nil
		if item.Id == "Flashlight_Pro" and not owned then
			local robuxPrice = RobuxPriceResolver.GetDisplayPrice("Flashlight_Pro", MonetizationConfig.FlashlightProProduct.Robux)
			local robuxBusy = false
			gearSecondary = {
				Text = i18n.Translate("menu.buy_robux", { robux = tostring(robuxPrice) }),
				OnAction = function(btn: TextButton)
					if robuxBusy then
						return
					end
					robuxBusy = true
					task.spawn(function()
						local shopFn = Remotes.GetFunction("Lobby", "ShopAction")
						local ok, res = shopFn:InvokeServer("BuyRobux", "Flashlight_Pro")
						if not ok and type(res) == "string" then
							btn.Text = if res == "NotConfigured" then i18n.Translate("freetime.robux_not_configured") else res
						end
						robuxBusy = false
					end)
				end,
			}
		end
		buildPinnedPosterCard(
			gearGrid,
			itemIdx,
			gearCardH,
			item.Id,
			i18n.Translate(item.NameKey),
			i18n.Translate(item.DescriptionKey),
			"shop.badge_gear",
			item.PriceMoonCoins,
			statusTxt,
			owned,
			actTxt,
			equipped == true,
			locked,
			function(btn: TextButton)
				if locked or busy then
					return
				end
				busy = true
				task.spawn(function()
					local shopFn = Remotes.GetFunction("Lobby", "ShopAction")
					local ok, res = shopFn:InvokeServer(if owned then "Equip" else "Buy", item.Id)
					if ok then
						local okP, profRes = shopFn:InvokeServer("GetProfile")
						if okP and type(profRes) == "table" then
							latestProfile = profRes :: { [string]: any }
							populateShopAndCodex()
						end
					elseif type(res) == "string" then
						btn.Text = if res == "InsufficientCoins" then i18n.Translate("menu.not_enough_coins") else res
					end
					busy = false
				end)
			end,
			gearSecondary
		)
	end
	local gearRows = math.max(1, math.ceil(#itemsList / cols))
	gearGrid.Size = UDim2.new(1, -6, 0, gearRows * (gearCardH + rowGap) + 8)

	shopPageCount = math.max(#folios, 1)
	setShopPage = function(n: number)
		shopFolio = math.clamp(n, 1, shopPageCount)
		local current = folios[shopFolio]
		if not current or not shopScroll then return end
		for _, child in shopScroll:GetChildren() do
			if child:IsA("GuiObject") then child.Visible = child == current.Header or child == current.Grid end
		end
		current.Grid.Size = UDim2.new(1,-6,0,339)
		for _, item in items do item.Card.Visible = item.Folio == shopFolio end
		if shopNav then shopNav(shopFolio,shopFolio,shopPageCount) end
	end
	setShopPage(shopFolio)
	if guide and guide.Active then guide:Refresh() end
	refreshPocketRows()
end

-- ------------------------------------------------------------------ docs/17 D3: tonight's pocket (Shift page)
-- One line under the difficulty (solo) / under the sign-in sheet (online room): a label, then each slot as a text
-- link. A slot opens a small paper card with the items in stock and x1/x2/x3 links. Saved with ShopAction
-- "SetPocket"; the night start takes what the stock allows (PocketService).
local POCKET_SHORT_KEYS: { [string]: string } = {
	EnergyDrink = "pocket.short.energy_drink",
	Incense = "pocket.short.incense",
	GhostRiceBowl = "pocket.short.rice_bowl",
	LuckyCat = "pocket.short.lucky_cat",
	ThaiAmulet = "pocket.short.amulet",
	KwaiThanu = "pocket.short.kwai_thanu",
	BlessedBuffaloHide = "pocket.short.buffalo_hide",
}
type PocketRow = { Frame: Frame, Label: TextLabel, Slots: { TextButton }, Page: GuiObject }
type PocketPick = { Id: string, Count: number }
local pocketRows: { PocketRow } = {}
local pocketPicker: Frame? = nil

local function pocketSlotCount(): number
	-- Pocket consumables stay cleanly at 2 slots; the 3rd-slot pass grants a 3rd hand equipment slot (MaxEquipSlots = 3)
	return ConsumablesConfig.Pocket.BaseSlots
end

local function pocketLoadout(): { PocketPick }
	local out: { PocketPick } = {}
	local prof = latestProfile
	if prof and type(prof.PocketLoadout) == "table" then
		for _, e in ipairs(prof.PocketLoadout) do
			if type(e) == "table" and ConsumablesConfig.Get(e.Id) then
				table.insert(out, { Id = e.Id, Count = math.floor(tonumber(e.Count) or 0) })
			end
		end
	end
	return out
end

local function pocketStock(id: string): number
	local prof = latestProfile
	local stock = if prof and type(prof.Consumables) == "table" then prof.Consumables[id] else nil
	return math.max(0, math.floor(tonumber(stock) or 0))
end

closePocketPicker = function()
	if pocketPicker then
		pocketPicker:Destroy()
		pocketPicker = nil
	end
end

local function savePocket(slots: { PocketPick })
	closePocketPicker()
	task.spawn(function()
		local shopFn = Remotes.GetFunction("Lobby", "ShopAction")
		local ok = shopFn:InvokeServer("SetPocket", slots)
		if ok then
			local okP, profRes = shopFn:InvokeServer("GetProfile")
			if okP and type(profRes) == "table" then
				latestProfile = profRes :: { [string]: any }
			end
		end
		refreshPocketRows()
	end)
end

local function openPocketPicker(page: GuiObject, slotIdx: number)
	closePocketPicker()
	local loadout = pocketLoadout()
	local taken: { [string]: boolean } = {}
	for i, e in ipairs(loadout) do
		if i ~= slotIdx then
			taken[e.Id] = true -- one item type per slot
		end
	end
	local choices: { ConsumablesConfig.ConsumableDef } = {}
	for _, def in ipairs(ConsumablesConfig.List()) do
		if not taken[def.Id] then
			table.insert(choices, def)
		end
	end

	local LINE = 32
	local card = Instance.new("Frame")
	card.Name = "PocketPicker"
	card.Position = UDim2.new(0, 16, 0, 52)
	card.Size = UDim2.new(1, -32, 0, 46 + (#choices + 1) * LINE + 8)
	card.ZIndex = 30
	card.Parent = page
	Theme.PaperStrip(card, 9 + slotIdx)
	pocketPicker = card

	local title = Instance.new("TextLabel")
	title.Position = UDim2.new(0, 12, 0, 8)
	title.Size = UDim2.new(1, -96, 0, 26)
	title.BackgroundTransparency = 1
	title.Font = Face.Printed
	title.TextSize = TextSize.Body
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Color.DriedBlood
	title.Text = i18n.Translate("menu.pocket_slot_title", { n = tostring(slotIdx) })
	title.ZIndex = 32
	title.Parent = card

	local closeBtn = Instance.new("TextButton")
	closeBtn.Position = UDim2.new(1, -84, 0, 2)
	closeBtn.Size = UDim2.new(0, 76, 0, 36)
	closeBtn.Font = Face.Printed
	closeBtn.TextSize = TextSize.Body
	closeBtn.TextXAlignment = Enum.TextXAlignment.Right
	closeBtn.Text = i18n.Translate("menu.pocket_close")
	closeBtn.ZIndex = 32
	closeBtn.Parent = card
	Theme.TextLink(closeBtn)
	closeBtn.MouseButton1Click:Connect(closePocketPicker)

	local clearBtn = Instance.new("TextButton")
	clearBtn.Name = "LeaveEmpty"
	clearBtn.Position = UDim2.new(0, 12, 0, 40)
	clearBtn.Size = UDim2.new(1, -24, 0, LINE)
	clearBtn.Font = Face.Hand
	clearBtn.TextSize = TextSize.Body
	clearBtn.TextXAlignment = Enum.TextXAlignment.Left
	clearBtn.Text = i18n.Translate("menu.pocket_clear")
	clearBtn.ZIndex = 32
	clearBtn.Parent = card
	Theme.TextLink(clearBtn)
	clearBtn.MouseButton1Click:Connect(function()
		local slots = table.clone(loadout)
		if slotIdx <= #slots then
			table.remove(slots, slotIdx)
		end
		savePocket(slots)
	end)

	for i, def in ipairs(choices) do
		local y = 40 + i * LINE
		local stock = pocketStock(def.Id)
		local name = Instance.new("TextLabel")
		name.Position = UDim2.new(0, 12, 0, y)
		name.Size = UDim2.new(1, -(24 + def.MaxPerSlot * 44), 0, LINE)
		name.BackgroundTransparency = 1
		name.Font = Face.Hand
		name.TextSize = TextSize.Body
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextColor3 = if stock > 0 then Color.Ballpoint else Color.PaperInkMuted
		name.Text = `{i18n.Translate(def.NameKey)}  {i18n.Translate("menu.pocket_have", { count = tostring(stock) })}`
		name.ZIndex = 32
		name.Parent = card
		fitText(name, TextSize.Body)
		for c = 1, def.MaxPerSlot do
			local countBtn = Instance.new("TextButton")
			countBtn.Name = `Pick_{def.Id}_{c}`
			countBtn.Position = UDim2.new(1, -(def.MaxPerSlot - c + 1) * 44 - 8, 0, y)
			countBtn.Size = UDim2.new(0, 40, 0, LINE)
			countBtn.Font = Face.Printed
			countBtn.TextSize = TextSize.Label
			countBtn.Text = `×{c}`
			countBtn.ZIndex = 32
			countBtn.Parent = card
			Theme.TextLink(countBtn)
			local enabled = c <= stock
			setLinkEnabled(countBtn, enabled)
			countBtn.Active = enabled
			countBtn.AutoButtonColor = enabled
			countBtn.MouseButton1Click:Connect(function()
				if not enabled then
					return
				end
				local slots = table.clone(loadout)
				local pick: PocketPick = { Id = def.Id, Count = c }
				if slotIdx <= #slots then
					slots[slotIdx] = pick
				else
					table.insert(slots, pick)
				end
				savePocket(slots)
			end)
		end
	end
end

local function buildPocketRow(parent: GuiObject, y: number, page: GuiObject)
	local row = Instance.new("Frame")
	row.Name = "PocketRow"
	row.Position = UDim2.new(0, 20, 0, y)
	row.Size = UDim2.new(1, -40, 0, 62)
	row.BackgroundTransparency = 1
	row.ZIndex = 16
	row.Parent = parent

	-- the label on its own line in red, the slots written under it like the difficulty choices
	local label = Instance.new("TextLabel")
	label.Name = "PocketLabel"
	label.Size = UDim2.new(1, 0, 0, 18)
	label.BackgroundTransparency = 1
	label.Font = Face.Printed
	label.TextSize = TextSize.Caption
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextColor3 = Color.DriedBlood
	label.Text = i18n.Translate("menu.pocket_label")
	label.ZIndex = 17
	label.Parent = row
	fitText(label, TextSize.Caption)

	local holder = Instance.new("Frame")
	holder.Name = "PocketSlots"
	holder.Position = UDim2.new(0, 0, 0, 18)
	holder.Size = UDim2.new(1, 0, 0, 44)
	holder.BackgroundTransparency = 1
	holder.ZIndex = 16
	holder.Parent = row
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 6)
	list.Parent = holder

	local slots: { TextButton } = {}
	for i = 1, ConsumablesConfig.Pocket.MaxSlots do
		local b = Instance.new("TextButton")
		b.Name = `PocketSlot_{i}`
		b.LayoutOrder = i
		b.Size = UDim2.new(0.5, -6, 1, 0)
		b.Font = Face.Printed
		b.TextSize = TextSize.Label
		b.TextXAlignment = Enum.TextXAlignment.Left
		b.TextTruncate = Enum.TextTruncate.AtEnd
		b.Text = ""
		b.ZIndex = 17
		b.Parent = holder
		Theme.TextLink(b)
		local slotIdx = i
		b.MouseButton1Click:Connect(function()
			openPocketPicker(page, slotIdx)
		end)
		slots[i] = b
	end
	table.insert(pocketRows, { Frame = row, Label = label, Slots = slots, Page = page })
end

refreshPocketRows = function()
	local n = pocketSlotCount()
	local loadout = pocketLoadout()
	for _, r in ipairs(pocketRows) do
		r.Label.Text = i18n.Translate("menu.pocket_label")
		for i, b in ipairs(r.Slots) do
			b.Visible = i <= n
			b.Size = UDim2.new(1 / n, -6, 1, 0)
			local e = loadout[i]
			if e then
				local short = i18n.Translate(POCKET_SHORT_KEYS[e.Id] or e.Id)
				local stock = pocketStock(e.Id)
				if stock <= 0 then
					b.Text = `{short} ✕`
				elseif stock < e.Count then
					b.Text = `{short} ×{stock}/{e.Count}`
				else
					b.Text = `{short} ×{e.Count}`
				end
				-- red when the stock can't cover what's picked (the night start takes what there is)
				b.TextColor3 = if stock < e.Count then Color.DriedBlood else Color.Ballpoint
			else
				b.Text = i18n.Translate("menu.pocket_empty")
				b.TextColor3 = Color.PaperInkMuted
			end
		end
	end
end

-- Thermal slip taped into the overview page: shift hours + the strike limit as a blank tally.
local function shiftLogSlipText(): string
	local hours = i18n.Translate("menu.subtitle")
	local strikes = i18n.Translate("ui.strike_count", { strikes = "0", max = tostring(Constants.MaxStrikes) })
	return `{hours}\n{strikes}`
end

local function refreshMenuTexts(skipSettingsRender: boolean?)
	if subtitleLabel then subtitleLabel.Text = i18n.Translate("menu.subtitle") end
	if shiftLogSlipLabel then shiftLogSlipLabel.Text = shiftLogSlipText() end
	if manualBadgeLabel then manualBadgeLabel.Text = i18n.Translate("menu.manual_badge") end
	if contentsHeaderLabel then contentsHeaderLabel.Text = i18n.Translate("menu.contents_header") end
	if closeBookBtnRef then closeBookBtnRef.Text = i18n.Translate("menu.close_book") end
	if createShiftBtnRef then createShiftBtnRef.Text = i18n.Translate("menu.create_shift") end
	if tutorialBtnRef then tutorialBtnRef.Text = i18n.Translate("menu.tutorial") end
	if shopBtnRef then shopBtnRef.Text = i18n.Translate("menu.shop_codex") end
	if langToggleBtnRef then langToggleBtnRef.Text = i18n.Translate("ui.settings_language") end
	if coverSettingsBtnRef then coverSettingsBtnRef.Text = i18n.Translate("settings.tab") end
	if spreadLangBtnRef then spreadLangBtnRef.Text = i18n.Translate("ui.settings_language") end
	if setupTitleLabel then setupTitleLabel.Text = i18n.Translate("menu.select_difficulty") end
	if startShiftBtnRef then startShiftBtnRef.Text = i18n.Translate("menu.start_btn") end
	if cancelSetupBtnRef then cancelSetupBtnRef.Text = i18n.Translate("menu.cancel_btn") end
	if startTutorialBtnRef then startTutorialBtnRef.Text = i18n.Translate("menu.tutorial") end
	if tutorialDescLabel then tutorialDescLabel.Text = i18n.Translate("tutorial.step_rulebook") end
	if modeBtnRefs.Solo then modeBtnRefs.Solo.Text = i18n.Translate("menu.mode_solo") end
	if modeBtnRefs.Online then modeBtnRefs.Online.Text = i18n.Translate("menu.online_mode") end
	if createOnlineRoomBtnRef then createOnlineRoomBtnRef.Text = i18n.Translate("menu.create_online_room") end
	if onlineRoomsHeaderRef then onlineRoomsHeaderRef.Text = i18n.Translate("menu.online_rooms_title") end
	if onlineSearchBoxRef then onlineSearchBoxRef.PlaceholderText = i18n.Translate("menu.search_placeholder") end
	if onlineSearchClearRef then onlineSearchClearRef.Text = i18n.Translate("menu.close_book") end
	if onlineLeaveBtnRef then onlineLeaveBtnRef.Text = i18n.Translate("menu.leave_room_btn") end
	if diffBtnRefs.Normal then diffBtnRefs.Normal.Text = i18n.Translate("menu.diff_normal") end
	if diffBtnRefs.Nightmare then diffBtnRefs.Nightmare.Text = i18n.Translate("menu.diff_nightmare") end
	if diffBtnRefs.Endless then diffBtnRefs.Endless.Text = i18n.Translate("menu.diff_endless") end
	if onlineDiffBtnRefs.Normal then onlineDiffBtnRefs.Normal.Text = i18n.Translate("menu.diff_normal") end
	if onlineDiffBtnRefs.Nightmare then onlineDiffBtnRefs.Nightmare.Text = i18n.Translate("menu.diff_nightmare") end
	if onlineDiffBtnRefs.Endless then onlineDiffBtnRefs.Endless.Text = i18n.Translate("menu.diff_endless") end
	refreshProgressionLocks()
	for captionLabel, key in statCaptionRefs do
		captionLabel.Text = i18n.Translate(key)
	end
	refreshBookIndexHighlight()
	populateShopAndCodex()
	if activeBookPage == "Settings" and not skipSettingsRender then
		renderLobbySettings()
	end
	if renderOnlineUiFn then
		renderOnlineUiFn()
	end
end

-- Dark CCTV Blackout camera-cut flash
local function triggerCctvBlackoutCut()
	if not staticFlashFrame then
		return
	end
	staticFlashFrame.Visible = true
	staticFlashFrame.BackgroundTransparency = 0.08
	for idx, line in ipairs(flashScanlines) do
		line.BackgroundTransparency = 0.28 + (idx % 2) * 0.22
		TweenService:Create(line, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		}):Play()
	end
	local tw = TweenService:Create(staticFlashFrame, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	})
	tw:Play()
	task.delay(0.25, function()
		if staticFlashFrame then
			staticFlashFrame.Visible = false
		end
	end)
end

local function stepTitleMenuCamera(dt: number)
	if not isMenuActive then
		return
	end
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end

	camSequenceClock += dt
	local totalCycle = 0
	for _, shot in ipairs(exteriorShots) do
		totalCycle += shot.Duration
	end
	local t = camSequenceClock % totalCycle
	local acc = 0
	local activeIdx = 1
	local localAlpha = 0
	for i, shot in ipairs(exteriorShots) do
		if t <= acc + shot.Duration then
			activeIdx = i
			localAlpha = (t - acc) / shot.Duration
			break
		end
		acc += shot.Duration
	end

	if activeIdx ~= lastShotIndex then
		if lastShotIndex > 0 then
			triggerCctvBlackoutCut()
		end
		lastShotIndex = activeIdx
	end

	local shot = exteriorShots[activeIdx]
	cam.CameraType = Enum.CameraType.Scriptable
	cam.FieldOfView = if shot.Mode == "CCTV" then 64 else 58

	if shot.Mode == "Glide" and shot.PosA and shot.PosB and shot.LookA and shot.LookB then
		local smooth = localAlpha * localAlpha * (3 - 2 * localAlpha)
		local pos = shot.PosA:Lerp(shot.PosB, smooth)
		local look = shot.LookA:Lerp(shot.LookB, smooth)
		cam.CFrame = CFrame.lookAt(pos, look)
		if camHudBadge then
			camHudBadge.Text = i18n.Translate("menu.exterior_view_tag")
		end
	else
		local mounts = getBackdropCctvMounts()
		local mIdx = ((shot.MountIndex or 1) - 1) % math.max(1, #mounts) + 1
		local mount = mounts[mIdx]
		if mount then
			local baseCF: CFrame
			local lens = mount:FindFirstChild(Constants.Attachments.LensAnchor, true)
			if lens and lens:IsA("Attachment") then
				baseCF = lens.WorldCFrame
			elseif mount:IsA("BasePart") then
				baseCF = mount.CFrame
			else
				baseCF = CFrame.new(Vector3.new(10, 12, 20) + BACKDROP_OFFSET, Vector3.new(10, 4, 30) + BACKDROP_OFFSET)
			end
			local yaw = math.rad(math.sin(localAlpha * math.pi) * (shot.PanDeg or 18))
			cam.CFrame = baseCF * CFrame.Angles(0, yaw, 0)
			local camId = tostring(mount:GetAttribute(Constants.Attributes.CameraId) or mount.Name)
			local prettyCam = camId
			local camNum, camPlace = string.match(camId, "^CAM_(%d+)_(.+)$")
			if camNum and camPlace then
				local camLabel = i18n.Translate("cctv.cam_label", { n = camNum })
				local keyMap: { [string]: string } = {
					COUNTER = "cctv.counter",
					AISLES = "cctv.aisles_mid",
					AISLES_EAST = "cctv.aisles_east",
					AISLES_WEST = "cctv.aisles_west",
					FREEZERS = "cctv.freezers",
					FREEZER = "cctv.freezers",
					STOCK = "cctv.stock_east",
					STOCKROOM = "cctv.stock_east",
					BACKDOOR = "cctv.backdoor",
					HALL = "cctv.hall_south",
					STAFFROOM = "cctv.staffroom",
					MANAGER = "cctv.manager",
					ALLEY = "cctv.alley",
					OUTSIDE = "cctv.outside",
				}
				local locKey = keyMap[string.upper(camPlace)]
				local placeLabel = if locKey then i18n.Translate(locKey) else string.gsub(camPlace, "_", " ")
				prettyCam = `{camLabel}  {placeLabel}`
			end
			if camHudBadge then
				camHudBadge.Text = i18n.Translate("menu.cctv_live_tag", { cam = prettyCam })
			end
		end
	end
end

local function buildUi()
	local pg = localPlayer:WaitForChild("PlayerGui", 10) :: PlayerGui?
	if not pg then
		return
	end
	local old = pg:FindFirstChild("MoonMartTitleMenu")
	if old then
		old:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "MoonMartTitleMenu"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 40
	gui.Enabled = false
	gui.Parent = pg
	screenGui = gui

	local root = Instance.new("Frame")
	root.Name = "RootBackdrop"
	root.Size = UDim2.fromScale(1, 1)
	root.BackgroundTransparency = 1
	root.Parent = gui
	rootFrame = root

	binding = Binder.new(root,"EmployeeManual",true)
	binding.PageKind = function(i: number)
		local chapter = chapters[i]
		return if chapter == "Codex" then guide.Section else chapter or "Overview"
	end
	local bookLayer = binding.Root
	local blur = Instance.new("BlurEffect")
	blur.Name = "OpenManualBlur"
	blur.Size = 0
	blur.Parent = game:GetService("Lighting")
	menuBlur = blur
	gui.Destroying:Connect(function() blur:Destroy() end)
	bookLayer.ZIndex = 12

	local leftGrad = Instance.new("Frame")
	leftGrad.Size = UDim2.new(0.45, 0, 1, 0)
	leftGrad.BackgroundColor3 = Color.Soot
	leftGrad.BorderSizePixel = 0
	leftGrad.ZIndex = 2
	leftGrad.Parent = root
	local g = Instance.new("UIGradient")
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(0.65, 0.52),
		NumberSequenceKeypoint.new(1, 1),
	})
	g.Parent = leftGrad

	local cursorBtn = Instance.new("TextButton")
	cursorBtn.Size = UDim2.fromOffset(1, 1)
	cursorBtn.BackgroundTransparency = 1
	cursorBtn.Text = ""
	cursorBtn.Modal = true
	cursorBtn.Parent = root

	-- Dark CCTV Blackout Flash + Horizontal Scanlines
	local flash = Instance.new("Frame")
	flash.Name = "CctvBlackoutFlash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Color.Soot
	flash.BackgroundTransparency = 1
	flash.Visible = false
	flash.ZIndex = 45
	flash.Parent = root
	staticFlashFrame = flash
	table.clear(flashScanlines)
	for i = 1, 6 do
		local scan = Instance.new("Frame")
		scan.Position = UDim2.new(0, 0, (i - 0.5) / 6, 0)
		scan.Size = UDim2.new(1, 0, 0, 3)
		scan.BackgroundColor3 = Color.TubeMuted
		scan.BackgroundTransparency = 1
		scan.BorderSizePixel = 0
		scan.ZIndex = 46
		scan.Parent = flash
		table.insert(flashScanlines, scan)
	end

	-- Top-right minimal surveillance badge (stays well right of book tabs)
	local camBadge = Instance.new("TextLabel")
	camBadge.AnchorPoint = Vector2.new(1, 0)
	camBadge.Position = UDim2.new(1, -68, 0, 14)
	camBadge.Size = UDim2.new(0, 220, 0, 28)
	camBadge.BackgroundColor3 = Color.Soot
	camBadge.BackgroundTransparency = Alpha.HudBacking
	camBadge.Font = Face.Machine -- CCTV overlay is machine print
	camBadge.TextSize = TextSize.Caption
	camBadge.TextTruncate = Enum.TextTruncate.AtEnd
	camBadge.TextColor3 = Color.TubeLight
	camBadge.Text = i18n.Translate("menu.exterior_view_tag")
	camBadge.ZIndex = 10
	camBadge.Parent = root
	makeCorner(camBadge, 2)
	Theme.SketchBorder(camBadge, Color.TubeLight, 0.32, 11, 2)
	camHudBadge = camBadge

	local function refreshCamBadgeResponsive()
		local vw = gui.AbsoluteSize.X
		if vw <= 0 then
			local cam = workspace.CurrentCamera
			vw = if cam then cam.ViewportSize.X else 1280
		end
		local compact = vw <= 920
		camBadge.Position = UDim2.new(1, if compact then -62 else -68, 0, if compact then 8 else 14)
		camBadge.Size = UDim2.new(0, if compact then 172 else 220, 0, if compact then 24 else 28)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshCamBadgeResponsive)
	refreshCamBadgeResponsive()

	-- === 1. CLOSED EMPLOYEE MANUAL COVER (Left Side) ===
	local cover = Instance.new("Frame")
	cover.Name = "BookCoverFrame"
	cover.Position = UDim2.fromOffset(356,0)
	cover.Size = UDim2.fromOffset(356,496)
	cover.BackgroundTransparency = 1
	cover.ZIndex = 30
	cover.Parent = bookLayer
	bookCoverFrame = cover

	-- Store brand on a torn paper strip taped to the page (hand-sketched Moon Mart logo image)
	local coverLabel = Instance.new("Frame")
	coverLabel.Name = "CoverTitlePaperPlate"
	coverLabel.Position = UDim2.fromOffset(42,32)
	coverLabel.Size = UDim2.fromOffset(288,134)
	coverLabel.ZIndex = 32
	coverLabel.Parent = cover
	Theme.PaperStrip(coverLabel, 3)

	local badgeLbl = Instance.new("TextLabel")
	badgeLbl.Position = UDim2.fromOffset(12,85)
	badgeLbl.Size = UDim2.new(1,-24,0,22)
	badgeLbl.BackgroundTransparency = 1
	badgeLbl.Font = Face.Printed
	badgeLbl.TextSize = 18
	badgeLbl.TextColor3 = Color.Ballpoint
	badgeLbl.Text = i18n.Translate("menu.manual_badge")
	badgeLbl.ZIndex = 33
	badgeLbl.Parent = coverLabel
	manualBadgeLabel = badgeLbl

	local logoImg = Instance.new("ImageLabel")
	logoImg.Name = "CoverBrandLogoImage"
	logoImg.Position = UDim2.fromOffset(12,5)
	logoImg.Size = UDim2.new(1,-24,0,78)
	logoImg.BackgroundTransparency = 1
	logoImg.Image = Theme.Asset.GameLogo
	logoImg.ScaleType = Enum.ScaleType.Fit
	logoImg.ZIndex = 33
	logoImg.Parent = coverLabel

	local subLbl = Instance.new("TextLabel")
	subLbl.Position = UDim2.fromOffset(12,108)
	subLbl.Size = UDim2.new(1,-24,0,21)
	subLbl.BackgroundTransparency = 1
	subLbl.Font = Face.Hand
	subLbl.TextSize = TextSize.Body
	subLbl.TextWrapped = true
	subLbl.TextXAlignment = Enum.TextXAlignment.Center
	subLbl.TextColor3 = Color.Ballpoint
	subLbl.Text = i18n.Translate("menu.subtitle")
	subLbl.ZIndex = 33
	subLbl.Parent = coverLabel
	subtitleLabel = subLbl

	local function makeCoverButton(text: string, yPos: number, primary: boolean): TextButton
		local btn = Instance.new("TextButton")
		btn.Position = UDim2.fromOffset(if primary then 57 else 68, yPos+31)
		btn.Size = UDim2.fromOffset(if primary then 255 else 232, if primary then 48 else 44)
		btn.Text = text
		btn.ZIndex = 33
		btn.Parent = cover
		stamp(btn,primary,if primary then -1.6 else .45)
		fitText(btn,if primary then 25 else 20)
		if primary then tape(btn,65,-5) end
		return btn
	end

	local btnCreate = makeCoverButton(i18n.Translate("menu.create_shift"), 158, true)
	btnCreate.Name = "CoverCreateShiftBtn"
	createShiftBtnRef = btnCreate
	local btnTutorial = makeCoverButton(i18n.Translate("menu.tutorial"), 216, false)
	btnTutorial.Name = "CoverTutorialBtn"
	tutorialBtnRef = btnTutorial
	local btnShop = makeCoverButton(i18n.Translate("menu.shop_codex"), 274, false)
	btnShop.Name = "CoverShopCodexBtn"
	shopBtnRef = btnShop

	local coinsLbl = Instance.new("TextLabel")
	coinsLbl.Position = UDim2.fromOffset(79,373)
	coinsLbl.Size = UDim2.fromOffset(210,33)
	coinsLbl.BackgroundColor3 = Color.StripPaper
	coinsLbl.Rotation = -1.4
	coinsLbl.Font = Face.Machine -- coin counter is a machine readout
	coinsLbl.TextSize = TextSize.Body
	coinsLbl.TextXAlignment = Enum.TextXAlignment.Center
	coinsLbl.TextColor3 = Color.Ballpoint
	coinsLbl.Text = i18n.Translate("menu.coins_label", { coins = "0" })
	coinsLbl.ZIndex = 33
	coinsLbl.Parent = cover
	tape(coinsLbl,53,-4)
	coinsBadgeLabel = coinsLbl

	local langBtn = Instance.new("TextButton")
	langBtn.Position = UDim2.fromOffset(40,434)
	langBtn.Size = UDim2.fromOffset(108,36)
	langBtn.Font = Face.Printed
	langBtn.TextSize = TextSize.Body
	langBtn.TextXAlignment = Enum.TextXAlignment.Left
	langBtn.Text = i18n.Translate("ui.settings_language")
	langBtn.ZIndex = 33
	langBtn.Parent = cover
	stamp(langBtn,false,-2)
	langToggleBtnRef = langBtn

	local coverSettingsBtn = Instance.new("TextButton")
	coverSettingsBtn.Name = "CoverSettingsBtn"
	coverSettingsBtn.Position = UDim2.fromOffset(203,434)
	coverSettingsBtn.Size = UDim2.fromOffset(112,36)
	coverSettingsBtn.Font = Face.Printed
	coverSettingsBtn.TextSize = TextSize.Body
	coverSettingsBtn.TextXAlignment = Enum.TextXAlignment.Right
	coverSettingsBtn.Text = i18n.Translate("settings.tab")
	coverSettingsBtn.ZIndex = 33
	coverSettingsBtn.Parent = cover
	stamp(coverSettingsBtn,false,-1)
	coverSettingsBtnRef = coverSettingsBtn

	local spread = Instance.new("Frame")
	spread.Name = "OpenBookSpread"
	spread.AnchorPoint = Vector2.new(0, 0.5)
	spread.Position = UDim2.fromScale(0,.5)
	spread.Size = UDim2.new(0, SPREAD_W, 0, SPREAD_H)
	spread.BackgroundTransparency = 1
	spread.Visible = false
	spread.ClipsDescendants = false
	spread.ZIndex = 12
	spread.Parent = bookLayer
	openBookSpread = spread

	-- Top-edge protruding Almanac icon tabs
	local tabBar = Instance.new("Frame")
	tabBar.Name = "TopTabBar"
	tabBar.Position = UDim2.new(0, 16, 0, -40)
	tabBar.Size = UDim2.new(1, -32, 0, 44)
	tabBar.BackgroundTransparency = 1
	tabBar.ZIndex = 15
	tabBar.Parent = spread
	topTabBar = tabBar

	local tabSpecs: { { Id: BookPageId, X: number } } = {
		{ Id = "Shift", X = 12 },
		{ Id = "Shop", X = 76 },
		{ Id = "Codex", X = 140 },
		{ Id = "Tutorial", X = 204 },
		{ Id = "Settings", X = 268 },
	}
	for _, spec in ipairs(tabSpecs) do
		local tBtn = Instance.new("TextButton")
		tBtn.Name = `BookmarkTab_{spec.Id}`
		tBtn.Position = UDim2.new(0, spec.X, 0, 6)
		tBtn.Size = UDim2.fromOffset(56, 36)
		tBtn.BackgroundColor3 = Color.PaperShade
		tBtn.Text = ""
		tBtn.ZIndex = 11
		tBtn.Parent = tabBar
		makeCorner(tBtn, 6) -- paper tab: Cream when active, PaperShade otherwise; no outline
		buildTabIcon(tBtn, spec.Id, 17)
		tabBtnRefs[spec.Id] = tBtn
		tBtn.MouseButton1Click:Connect(function()
			openManualSpread(spec.Id)
		end)
	end

	local lWrap = Instance.new("Frame")
	lWrap.Name = "LeftPageWrap"
	lWrap.AnchorPoint = Vector2.new(1, 0)
	lWrap.Position = UDim2.new(0.5, -2, 0, 8)
	lWrap.Size = UDim2.new(0.5, -10, 1, -16)
	lWrap.BackgroundTransparency = 1
	lWrap.ClipsDescendants = true
	lWrap.ZIndex = 13
	lWrap.Parent = spread
	leftPageWrap = lWrap

	local leftPage = Instance.new("Frame")
	leftPage.Name = "LeftPagePaper"
	leftPage.Size = UDim2.new(0, math.floor(SPREAD_W * 0.5) - 10, 1, 0)
	leftPage.BackgroundColor3 = Color.Cream
	leftPage.BackgroundTransparency = 1
	leftPage.BorderSizePixel = 0
	leftPage.ZIndex = 13
	leftPage.Parent = lWrap
	makeCorner(leftPage, 2)

	local leftHeader = Instance.new("TextLabel")
	leftHeader.Position = UDim2.new(0, 18, 0, 12)
	leftHeader.Size = UDim2.new(1, -36, 0, 28)
	leftHeader.BackgroundTransparency = 1
	leftHeader.FontFace = Theme.FontFace.HandBold
	leftHeader.TextSize = 24
	leftHeader.TextColor3 = Color.Ballpoint
	leftHeader.Text = i18n.Translate("menu.contents_header")
	leftHeader.ZIndex = 15
	leftHeader.Parent = leftPage
	contentsHeaderLabel = leftHeader

	Theme.SketchRule(leftPage, UDim2.new(0, 16, 0, 40), UDim2.new(1, -32, 0, 5), Color.Ballpoint, 0.42, 15, "LeftHeaderRule")

	-- Overview ledger line, almanac style: "Shifts cleared ............ 3", ruled underneath.
	-- The dot leader spans the row behind; caption and value sit on cream patches that hide the dots under them.
	-- Returns the value label (populateShopAndCodex writes only the value);
	-- statCaptionRefs lets refreshMenuTexts relabel the caption when the language changes.
	local function makeStatLine(yPos: number, captionKey: string, value: string): TextLabel
		local leader = Instance.new("TextLabel")
		leader.Name = "StatLeader"
		leader.Position = UDim2.new(0, 20, 0, yPos)
		leader.Size = UDim2.new(1, -40, 0, 24)
		leader.BackgroundTransparency = 1
		leader.ClipsDescendants = true
		leader.Font = Face.Printed
		leader.TextSize = TextSize.Body
		leader.TextTruncate = Enum.TextTruncate.AtEnd
		leader.TextXAlignment = Enum.TextXAlignment.Left
		leader.TextColor3 = Color.PaperInkMuted
		leader.Text = string.rep(".", 90)
		leader.ZIndex = 15
		leader.Parent = leftPage

		local caption = i18n.Translate(captionKey)
		local cap = Instance.new("TextLabel")
		statCaptionRefs[cap] = captionKey
		cap.Name = "StatCaption"
		cap.Position = UDim2.new(0, 20, 0, yPos)
		cap.Size = UDim2.new(0, 0, 0, 24)
		cap.AutomaticSize = Enum.AutomaticSize.X
		cap.BackgroundColor3 = Color.Cream
		cap.BackgroundTransparency = Alpha.Paper
		cap.BorderSizePixel = 0
		cap.Font = Face.Printed
		cap.TextSize = TextSize.Body
		cap.TextXAlignment = Enum.TextXAlignment.Left
		cap.TextColor3 = Color.Ballpoint
		cap.Text = caption
		cap.ZIndex = 16
		cap.Parent = leftPage
		local capPad = Instance.new("UIPadding")
		capPad.PaddingRight = UDim.new(0, 4)
		capPad.Parent = cap

		local lbl = Instance.new("TextLabel")
		lbl.Name = "StatValue"
		lbl.AnchorPoint = Vector2.new(1, 0)
		lbl.Position = UDim2.new(1, -20, 0, yPos - 2)
		lbl.Size = UDim2.new(0, 0, 0, 26)
		lbl.AutomaticSize = Enum.AutomaticSize.X
		lbl.BackgroundColor3 = Color.Cream
		lbl.BackgroundTransparency = Alpha.Paper
		lbl.BorderSizePixel = 0
		lbl.Font = Face.Hand
		lbl.TextSize = TextSize.Lead
		lbl.TextXAlignment = Enum.TextXAlignment.Right
		lbl.TextColor3 = Color.Ballpoint
		lbl.Text = value
		lbl.ZIndex = 16
		lbl.Parent = leftPage
		local valPad = Instance.new("UIPadding")
		valPad.PaddingLeft = UDim.new(0, 4)
		valPad.Parent = lbl

		local ruled = Instance.new("Frame")
		ruled.Name = "StatRule"
		ruled.Position = UDim2.new(0, 20, 0, yPos + 25)
		ruled.Size = UDim2.new(1, -40, 0, 1)
		ruled.BackgroundColor3 = Color.Ballpoint
		ruled.BackgroundTransparency = Alpha.RuledLine
		ruled.BorderSizePixel = 0
		ruled.ZIndex = 15
		ruled.Parent = leftPage
		return lbl
	end

	local ovCoins = Instance.new("TextLabel")
	ovCoins.Name = "OverviewCoins"
	ovCoins.Position = UDim2.new(0, 20, 0, 58)
	ovCoins.Size = UDim2.new(1, -40, 0, 26)
	ovCoins.BackgroundTransparency = 1
	ovCoins.Font = Face.Machine -- coin counter is a machine readout
	ovCoins.TextSize = TextSize.Body
	ovCoins.TextXAlignment = Enum.TextXAlignment.Left
	ovCoins.TextColor3 = Color.Ballpoint
	ovCoins.Text = i18n.Translate("menu.coins_label", { coins = "0" })
	ovCoins.ZIndex = 15
	ovCoins.Parent = leftPage
	spreadCoinsLabel = ovCoins
	overviewClearedLabel = makeStatLine(92, "menu.stat_cleared", "0")
	ovCoins.BackgroundTransparency = .25
	ovCoins.BackgroundColor3 = Color3.fromRGB(223,202,162)
	ovCoins.TextSize = 18
	overviewClearedLabel = makeStatLine(118, "menu.stat_cleared", "0")
	overviewClearedLabel.TextColor3 = Color3.fromRGB(39,100,61)
	overviewFailedLabel = makeStatLine(160, "menu.stat_failed", "0")
	overviewFailedLabel.TextColor3 = Color.DriedBlood
	overviewEndingsLabel = makeStatLine(202, "menu.stat_endings", "0/5")
	local ovTitle = makeStatLine(244, "menu.stat_branch", "#04")
	ovTitle.TextColor3 = Color.PaperInkMuted
	overviewTitleLabel = ovTitle

	-- Torn paper strip taped onto the page (shift hours + strike limit), printed like a POS slip
	local slip = Instance.new("Frame")
	slip.Name = "LedgerSlipCard"
	slip.Position = UDim2.new(0, 20, 1, -138)
	slip.Size = UDim2.new(1, -40, 0, 84)
	slip.ZIndex = 15
	slip.Parent = leftPage
	Theme.PaperStrip(slip, 4)
	-- Faded barcode on the slip's right end
	for c = 1, 7 do
		local bar = Instance.new("Frame")
		bar.Position = UDim2.new(1, -74 + c * 8, 0.22, 0)
		bar.Size = UDim2.new(0, if c % 3 == 0 then 4 else 2, 0.56, 0)
		bar.BackgroundColor3 = Color.ReceiptInk
		bar.BackgroundTransparency = 0.35
		bar.BorderSizePixel = 0
		bar.ZIndex = 15
		bar.Parent = slip
	end
	local slipTxt = Instance.new("TextLabel")
	slipTxt.Name = "ShiftLogSlipText"
	slipTxt.Position = UDim2.new(0, 12, 0, 12)
	slipTxt.Size = UDim2.new(1, -98, 1, -20)
	slipTxt.BackgroundTransparency = 1
	slipTxt.Font = Face.Machine -- thermal print
	slipTxt.TextSize = TextSize.Body
	slipTxt.TextXAlignment = Enum.TextXAlignment.Left
	slipTxt.TextColor3 = Color.ReceiptInk
	slipTxt.Text = shiftLogSlipText()
	slipTxt.ZIndex = 16
	slipTxt.Parent = slip
	fitText(slipTxt, TextSize.Body)
	shiftLogSlipLabel = slipTxt

	local spLangBtn = Instance.new("TextButton")
	spLangBtn.Position = UDim2.new(0, 20, 1, -50)
	spLangBtn.Size = UDim2.new(0, 110, 0, 44)
	spLangBtn.Font = Face.Printed
	spLangBtn.TextSize = TextSize.Body
	spLangBtn.TextXAlignment = Enum.TextXAlignment.Left
	spLangBtn.Text = i18n.Translate("ui.settings_language")
	spLangBtn.ZIndex = 16
	spLangBtn.Parent = leftPage
	Theme.TextLink(spLangBtn)
	spreadLangBtnRef = spLangBtn

	-- Right Binder Page
	local rWrap = Instance.new("Frame")
	rWrap.Name = "RightPageWrap"
	rWrap.AnchorPoint = Vector2.new(0, 0)
	rWrap.Position = UDim2.new(0.5, 2, 0, 8)
	rWrap.Size = UDim2.new(0.5, -10, 1, -16)
	rWrap.BackgroundTransparency = 1
	rWrap.ClipsDescendants = true
	rWrap.ZIndex = 13
	rWrap.Parent = spread
	rightPageWrap = rWrap

	local rightPage = Instance.new("Frame")
	rightPage.Name = "RightPagePaper"
	rightPage.Size = UDim2.fromScale(1, 1)
	rightPage.BackgroundColor3 = Color.Cream
	rightPage.BackgroundTransparency = 1
	rightPage.BorderSizePixel = 0
	rightPage.ZIndex = 13
	rightPage.Parent = rWrap
	makeCorner(rightPage, 2)

	local rightHeader = Instance.new("TextLabel")
	rightHeader.Position = UDim2.new(0, 20, 0, 12)
	rightHeader.Size = UDim2.new(1, -40, 0, 28)
	rightHeader.BackgroundTransparency = 1
	rightHeader.FontFace = Theme.FontFace.HandBold
	rightHeader.TextSize = 22
	rightHeader.TextColor3 = Color.Ballpoint
	rightHeader.Text = i18n.Translate("menu.select_difficulty")
	rightHeader.ZIndex = 15
	rightHeader.Parent = rightPage
	rightHeaderLabel = rightHeader
	setupTitleLabel = rightHeader

	Theme.SketchRule(rightPage, UDim2.new(0, 18, 0, 40), UDim2.new(1, -36, 0, 5), Color.Ballpoint, 0.42, 15, "RightHeaderRule")


	-- Page 1: Create New Shift Setup (Right Page)
	local pShift = Instance.new("Frame")
	pShift.Name = "CreateShiftPage"
	pShift.Position = UDim2.new(0, 0, 0, 48)
	pShift.Size = UDim2.new(1, 0, 1, -48)
	pShift.BackgroundTransparency = 1
	pShift.ZIndex = 15
	pShift.Parent = rightPage
	shiftPageFrame = pShift

	for idx, spec in ipairs({ { Id = "Solo", Key = "menu.mode_solo" }, { Id = "Online", Key = "menu.online_mode" } }) do
		local mBtn = Instance.new("TextButton")
		mBtn.Position = UDim2.new(0, 20 + (idx - 1) * 156, 0, 4)
		mBtn.Size = UDim2.new(0, 148, 0, 44)
		mBtn.Font = Face.Printed
		mBtn.TextSize = TextSize.Label
		mBtn.TextXAlignment = Enum.TextXAlignment.Center
		mBtn.Text = i18n.Translate(spec.Key)
		mBtn.ZIndex = 16
		mBtn.Parent = pShift
		makeChoiceLink(mBtn)
		makeStroke(mBtn,Color.PaperInkMuted,1.4,.25)
		makeCorner(mBtn,4)
		setChoice(mBtn, spec.Id == selectedPartyMode)
		modeBtnRefs[spec.Id] = mBtn
		mBtn.MouseButton1Click:Connect(function()
			selectedPartyMode = spec.Id :: ("Solo" | "Online")
			refreshSelectionButtons()
		end)
	end

	local shiftBannerWrap = Instance.new("Frame")
	shiftBannerWrap.Name = "ShiftInProgressBanner"
	-- Only shown while another shift is running: a torn strip with the notice in red ink
	shiftBannerWrap.Position = UDim2.new(0, 20, 0, 49)
	shiftBannerWrap.Size = UDim2.new(1, -40, 0, 31)
	shiftBannerWrap.Visible = false
	shiftBannerWrap.ZIndex = 17
	shiftBannerWrap.Parent = pShift
	Theme.PaperStrip(shiftBannerWrap, 5)
	shiftInProgressBannerWrapRef = shiftBannerWrap

	local shiftBanner = Instance.new("TextLabel")
	shiftBanner.Name = "ShiftBannerText"
	shiftBanner.Size = UDim2.fromScale(1, 1)
	shiftBanner.BackgroundTransparency = 1
	shiftBanner.Font = Face.Printed
	shiftBanner.TextSize = TextSize.Body
	shiftBanner.TextColor3 = Color.DriedBlood
	shiftBanner.Text = ""
	shiftBanner.ZIndex = 18
	shiftBanner.Parent = shiftBannerWrap
	fitText(shiftBanner, TextSize.Body)
	local bannerPad = Instance.new("UIPadding")
	bannerPad.PaddingLeft = UDim.new(0, 12)
	bannerPad.PaddingRight = UDim.new(0, 8)
	bannerPad.Parent = shiftBanner
	shiftInProgressBannerRef = shiftBanner

	local soloPanel = Instance.new("Frame")
	soloPanel.Name = "SoloPanel"
	soloPanel.Position = UDim2.new(0, 0, 0, 50)
	soloPanel.Size = UDim2.new(1, 0, 1, -50)
	soloPanel.BackgroundTransparency = 1
	soloPanel.ZIndex = 15
	soloPanel.Parent = pShift
	soloPanelFrameRef = soloPanel

	for idx, spec in ipairs({
		{ Id = "Normal", Key = "menu.diff_normal" },
		{ Id = "Nightmare", Key = "menu.diff_nightmare" },
		{ Id = "Endless", Key = "menu.diff_endless" },
	}) do
		local dBtn = Instance.new("TextButton")
		dBtn.Position = UDim2.fromOffset(20+(idx-1)*104,20)
		dBtn.Size = UDim2.fromOffset(96,70)
		dBtn.Font = Face.Printed
		dBtn.TextSize = TextSize.Label
		dBtn.TextXAlignment = Enum.TextXAlignment.Center
		dBtn.Text = i18n.Translate(spec.Key)
		dBtn.ZIndex = 16
		dBtn.Parent = soloPanel
		fitText(dBtn,14)
		makeMultiplayerDiffCard(dBtn,spec.Id)
		tape(dBtn,34,idx*4-7)
		setChoice(dBtn, spec.Id == selectedDifficulty)
		diffBtnRefs[spec.Id] = dBtn

		dBtn.MouseButton1Click:Connect(function()
			if spec.Id == "Nightmare" or (spec.Id == "Endless" and isEndlessLocked()) then
				return -- docs/23 A4
			end
			selectedDifficulty = spec.Id :: DifficultyMode
			refreshSelectionButtons()
		end)
	end

	buildPocketRow(soloPanel, 4 + 3 * 44 + 8, pShift)

	local startShiftBtn = Instance.new("TextButton")
	startShiftBtn.Name = "ClockInNowBtn"
	startShiftBtn.Position = UDim2.new(0, 20, 1, -58)
	startShiftBtn.Size = UDim2.new(0, 188, 0, 44)
	startShiftBtn.Font = Face.Printed
	startShiftBtn.TextSize = TextSize.Lead -- the page's main action: slightly larger text, still no box
	startShiftBtn.TextXAlignment = Enum.TextXAlignment.Left
	startShiftBtn.Text = i18n.Translate("menu.start_btn")
	startShiftBtn.ZIndex = 16
	startShiftBtn.Parent = soloPanel
	stamp(startShiftBtn,true,-1)
	startShiftBtnRef = startShiftBtn

	local cancelSetupBtn = Instance.new("TextButton")
	cancelSetupBtn.Name = "CancelSetupBtn"
	cancelSetupBtn.Position = UDim2.new(0, 218, 1, -58)
	cancelSetupBtn.Size = UDim2.new(0, 108, 0, 44)
	cancelSetupBtn.Font = Face.Printed
	cancelSetupBtn.TextSize = TextSize.Label
	cancelSetupBtn.TextXAlignment = Enum.TextXAlignment.Left
	cancelSetupBtn.Text = i18n.Translate("menu.cancel_btn")
	cancelSetupBtn.ZIndex = 16
	cancelSetupBtn.Parent = soloPanel
	stamp(cancelSetupBtn,false,.5)
	cancelSetupBtnRef = cancelSetupBtn

	local onlinePanel = Instance.new("Frame")
	onlinePanel.Name = "OnlinePanel"
	onlinePanel.Position = UDim2.new(0, 0, 0, 50)
	onlinePanel.Size = UDim2.new(1, 0, 1, -50)
	onlinePanel.BackgroundTransparency = 1
	onlinePanel.Visible = false
	onlinePanel.ZIndex = 15
	onlinePanel.Parent = pShift
	onlinePanelFrameRef = onlinePanel

	-- Sub-view A: Room Browser + Search + Friends Directory
	local browserView = Instance.new("Frame")
	browserView.Name = "BrowserView"
	browserView.Size = UDim2.fromScale(1, 1)
	browserView.BackgroundTransparency = 1
	browserView.ZIndex = 15
	browserView.Parent = onlinePanel
	onlineBrowserViewRef = browserView

	for idx, spec in ipairs({
		{ Id = "Normal", Key = "menu.diff_normal" },
		{ Id = "Nightmare", Key = "menu.diff_nightmare" },
		{ Id = "Endless", Key = "menu.diff_endless" },
	}) do
		local odBtn = Instance.new("TextButton")
		odBtn.Name = "OnlineDiff_" .. spec.Id
		odBtn.Position = UDim2.new(0, 20 + (idx - 1) * 105, 0, 0)
		odBtn.Size = UDim2.new(0, 96, 0, 50)
		odBtn.Font = Face.Printed
		odBtn.TextSize = TextSize.Caption
		odBtn.Text = i18n.Translate(spec.Key)
		odBtn.ZIndex = 16
		odBtn.Parent = browserView
		fitText(odBtn, TextSize.Caption)
		makeMultiplayerDiffCard(odBtn, spec.Id)
		setChoice(odBtn, spec.Id == selectedDifficulty)
		onlineDiffBtnRefs[spec.Id] = odBtn
		odBtn.MouseButton1Click:Connect(function()
			if spec.Id == "Nightmare" or (spec.Id == "Endless" and isEndlessLocked()) then
				return -- docs/23 A4
			end
			selectedDifficulty = spec.Id :: DifficultyMode
			refreshSelectionButtons()
		end)
	end

	local createRoomBtn = Instance.new("TextButton")
	createRoomBtn.Name = "CreateOnlineRoomBtn"
	createRoomBtn.Position = UDim2.new(0, 20, 0, 56)
	createRoomBtn.Size = UDim2.new(0, 118, 0, 44)
	createRoomBtn.Font = Face.Printed
	createRoomBtn.TextSize = TextSize.Lead
	createRoomBtn.TextXAlignment = Enum.TextXAlignment.Left
	createRoomBtn.Text = i18n.Translate("menu.create_online_room")
	createRoomBtn.ZIndex = 16
	createRoomBtn.Parent = browserView
	fitText(createRoomBtn, TextSize.Lead)
	Theme.TextLink(createRoomBtn)
	createOnlineRoomBtnRef = createRoomBtn

	local createPrivacyBtn = Instance.new("TextButton")
	createPrivacyBtn.Name = "CreateRoomPrivacyBtn"
	createPrivacyBtn.Position = UDim2.new(0, 142, 0, 56)
	createPrivacyBtn.Size = UDim2.new(1, -162, 0, 44)
	createPrivacyBtn.Font = Face.Printed
	createPrivacyBtn.TextSize = TextSize.Body
	createPrivacyBtn.TextXAlignment = Enum.TextXAlignment.Right
	createPrivacyBtn.Text = i18n.Translate("menu.room_privacy_toggle", {
		state = i18n.Translate("menu.room_public"),
	})
	createPrivacyBtn.ZIndex = 16
	createPrivacyBtn.Parent = browserView
	fitText(createPrivacyBtn, TextSize.Body)
	createPrivacySetter = Theme.TextLink(createPrivacyBtn)
	createPrivacyBtnRef = createPrivacyBtn
	createPrivacyBtn.MouseButton1Click:Connect(function()
		createFriendsOnly = not createFriendsOnly
		if renderOnlineUiFn then
			renderOnlineUiFn()
		end
	end)

	local searchWrap = Instance.new("Frame")
	searchWrap.Name = "OnlineSearchWrap"
	searchWrap.Position = UDim2.new(0, 20, 0, 102)
	searchWrap.Size = UDim2.new(1, -40, 0, 44)
	searchWrap.BackgroundTransparency = 1
	searchWrap.ZIndex = 16
	searchWrap.Parent = browserView
	Theme.SketchRule(searchWrap, UDim2.new(0, 0, 1, -5), UDim2.new(1, 0, 0, 5), Color.Ballpoint, 0.35, 16, "SearchUnderline")

	local searchBox = Instance.new("TextBox")
	searchBox.Name = "OnlineSearchBox"
	searchBox.Position = UDim2.fromOffset(2, 0)
	searchBox.Size = UDim2.new(1, -46, 1, 0)
	searchBox.BackgroundTransparency = 1
	searchBox.ClearTextOnFocus = false
	searchBox.Font = Face.Hand
	searchBox.TextSize = TextSize.Body
	searchBox.TextXAlignment = Enum.TextXAlignment.Left
	searchBox.TextColor3 = Color.Ballpoint
	searchBox.PlaceholderColor3 = Color.PaperInkMuted
	searchBox.PlaceholderText = i18n.Translate("menu.search_placeholder")
	searchBox.Text = ""
	searchBox.ZIndex = 17
	searchBox.Parent = searchWrap
	onlineSearchBoxRef = searchBox

	local searchClearBtn = Instance.new("TextButton")
	searchClearBtn.Name = "ClearSearchBtn"
	searchClearBtn.AnchorPoint = Vector2.new(1, 0.5)
	searchClearBtn.Position = UDim2.new(1, 0, 0.5, 0)
	searchClearBtn.Size = UDim2.fromOffset(44, 44)
	searchClearBtn.Font = Face.Printed
	searchClearBtn.TextSize = TextSize.Body
	searchClearBtn.Text = i18n.Translate("menu.close_book")
	searchClearBtn.Visible = false
	searchClearBtn.ZIndex = 17
	searchClearBtn.Parent = searchWrap
	Theme.TextLink(searchClearBtn, Color.PaperInkMuted)
	onlineSearchClearRef = searchClearBtn

	searchBox:GetPropertyChangedSignal("Text"):Connect(function()
		local raw = searchBox.Text
		onlineSearchQuery = string.lower(string.gsub(raw, "^%s*(.-)%s*$", "%1"))
		searchClearBtn.Visible = (raw ~= "")
		if renderOnlineUiFn then
			renderOnlineUiFn()
		end
	end)
	searchClearBtn.MouseButton1Click:Connect(function()
		searchBox.Text = ""
	end)

	local roomsScroll = Instance.new("ScrollingFrame")
	roomsScroll.Name = "OnlineRoomsScroll"
	-- No box around the list: the room strips and friends directory sit straight on the notebook page.
	-- Extra list padding leaves room for each strip's torn edge, tilt and tape.
	roomsScroll.Position = UDim2.new(0, 20, 0, 148)
	roomsScroll.Size = UDim2.new(1, -40, 1, -154)
	roomsScroll.BackgroundTransparency = 1
	roomsScroll.BorderSizePixel = 0
	roomsScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	roomsScroll.CanvasSize = UDim2.new()
	roomsScroll.ScrollBarThickness = 4
	roomsScroll.ScrollBarImageColor3 = Color.PaperInkMuted
	roomsScroll.ZIndex = 16
	roomsScroll.Parent = browserView
	local roomsLayout = Instance.new("UIListLayout")
	roomsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	roomsLayout.Padding = UDim.new(0, 10)
	roomsLayout.Parent = roomsScroll
	local roomsPad = Instance.new("UIPadding")
	roomsPad.PaddingTop = UDim.new(0, 8)
	roomsPad.PaddingBottom = UDim.new(0, 8)
	roomsPad.PaddingLeft = UDim.new(0, 6)
	roomsPad.PaddingRight = UDim.new(0, 6)
	roomsPad.Parent = roomsScroll
	onlineRoomsScrollRef = roomsScroll

	-- Sub-view B: Inside Room Lobby
	local lobbyView = Instance.new("Frame")
	lobbyView.Name = "OnlineLobbyView"
	lobbyView.Size = UDim2.fromScale(1, 1)
	lobbyView.BackgroundTransparency = 1
	lobbyView.Visible = false
	lobbyView.ZIndex = 15
	lobbyView.Parent = onlinePanel
	onlineLobbyViewRef = lobbyView

	local lobbyHeader = Instance.new("TextLabel")
	lobbyHeader.Position = UDim2.new(0, 20, 0, 2)
	lobbyHeader.Size = UDim2.new(1, -40, 0, 24)
	lobbyHeader.BackgroundTransparency = 1
	lobbyHeader.Font = Face.Printed
	lobbyHeader.TextSize = TextSize.Body
	lobbyHeader.TextTruncate = Enum.TextTruncate.AtEnd
	lobbyHeader.TextXAlignment = Enum.TextXAlignment.Left
	lobbyHeader.TextColor3 = Color.Ballpoint
	lobbyHeader.Text = ""
	lobbyHeader.ZIndex = 16
	lobbyHeader.Parent = lobbyView
	onlineLobbyHeaderRef = lobbyHeader

	local lobbyScroll = Instance.new("ScrollingFrame")
	lobbyScroll.Name = "LobbyContentScroll"
	lobbyScroll.Position = UDim2.new(0, 0, 0, 26)
	lobbyScroll.Size = UDim2.new(1, 0, 1, -80)
	lobbyScroll.BackgroundTransparency = 1
	lobbyScroll.BorderSizePixel = 0
	lobbyScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	lobbyScroll.CanvasSize = UDim2.new()
	lobbyScroll.ScrollBarThickness = 4
	lobbyScroll.ScrollBarImageColor3 = Color.PaperInkMuted
	lobbyScroll.ZIndex = 15
	lobbyScroll.Parent = lobbyView
	local lobbyScrollLayout = Instance.new("UIListLayout")
	lobbyScrollLayout.SortOrder = Enum.SortOrder.LayoutOrder
	lobbyScrollLayout.Padding = UDim.new(0, 2)
	lobbyScrollLayout.Parent = lobbyScroll

	local lobbyDiffWrap = Instance.new("Frame")
	lobbyDiffWrap.Name = "LobbyDiffWrap"
	lobbyDiffWrap.LayoutOrder = 1
	lobbyDiffWrap.Size = UDim2.new(1, 0, 0, 54)
	lobbyDiffWrap.BackgroundTransparency = 1
	lobbyDiffWrap.ZIndex = 16
	lobbyDiffWrap.Parent = lobbyScroll
	onlineLobbyDiffWrapRef = lobbyDiffWrap

	for idx, spec in ipairs({
		{ Id = "Normal", Key = "menu.diff_normal" },
		{ Id = "Nightmare", Key = "menu.diff_nightmare" },
		{ Id = "Endless", Key = "menu.diff_endless" },
	}) do
		local ldBtn = Instance.new("TextButton")
		ldBtn.Name = "LobbyDiff_" .. spec.Id
		ldBtn.Position = UDim2.new(0, 20 + (idx - 1) * 105, 0, 2)
		ldBtn.Size = UDim2.new(0, 96, 0, 50)
		ldBtn.Font = Face.Printed
		ldBtn.TextSize = TextSize.Caption
		ldBtn.Text = i18n.Translate(spec.Key)
		ldBtn.ZIndex = 17
		ldBtn.Parent = lobbyDiffWrap
		fitText(ldBtn, TextSize.Caption)
		makeMultiplayerDiffCard(ldBtn, spec.Id)
		setChoice(ldBtn, false)
		lobbyDiffBtnRefs[spec.Id] = ldBtn
		ldBtn.MouseButton1Click:Connect(function()
			if spec.Id == "Nightmare" or (spec.Id == "Endless" and isEndlessLocked()) then
				return -- docs/23 A4
			end
			task.spawn(function()
				Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("SetDifficulty", spec.Id)
			end)
		end)
	end

	local lobbyPrivacyWrap = Instance.new("Frame")
	lobbyPrivacyWrap.Name = "LobbyPrivacyWrap"
	lobbyPrivacyWrap.LayoutOrder = 2
	lobbyPrivacyWrap.Size = UDim2.new(1, 0, 0, 44)
	lobbyPrivacyWrap.BackgroundTransparency = 1
	lobbyPrivacyWrap.ZIndex = 16
	lobbyPrivacyWrap.Parent = lobbyScroll

	local lobbyPrivacyBtn = Instance.new("TextButton")
	lobbyPrivacyBtn.Name = "LobbyPrivacyToggleBtn"
	lobbyPrivacyBtn.Position = UDim2.new(0, 20, 0, 0)
	lobbyPrivacyBtn.Size = UDim2.new(1, -40, 0, 44)
	lobbyPrivacyBtn.Font = Face.Printed
	lobbyPrivacyBtn.TextSize = TextSize.Body
	lobbyPrivacyBtn.TextXAlignment = Enum.TextXAlignment.Left
	lobbyPrivacyBtn.Text = i18n.Translate("menu.room_privacy_toggle", {
		state = i18n.Translate("menu.room_public"),
	})
	lobbyPrivacyBtn.ZIndex = 17
	lobbyPrivacyBtn.Parent = lobbyPrivacyWrap
	fitText(lobbyPrivacyBtn, TextSize.Body)
	lobbyPrivacySetter = Theme.TextLink(lobbyPrivacyBtn)
	lobbyPrivacyBtnRef = lobbyPrivacyBtn
	lobbyPrivacyBtn.MouseButton1Click:Connect(function()
		local room = findMyRoom()
		if not room or room.HostUserId ~= localPlayer.UserId then
			return
		end
		local nextVal = not (room.FriendsOnly == true)
		task.spawn(function()
			local okCall, okRes, resData = pcall(function()
				return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("SetFriendsOnly", nextVal)
			end)
			if okCall and okRes then
				applyRoomSnapshotIfTable(resData)
			end
		end)
	end)

	local membersWrap = Instance.new("Frame")
	membersWrap.Name = "OnlineLobbyMembers"
	-- Sign-in sheet written straight on the page (rows are ruled lines with portrait photos)
	membersWrap.LayoutOrder = 3
	membersWrap.Size = UDim2.new(1, 0, 0, 48)
	membersWrap.BackgroundTransparency = 1
	membersWrap.ZIndex = 16
	membersWrap.Parent = lobbyScroll
	local mLayout = Instance.new("UIListLayout")
	mLayout.SortOrder = Enum.SortOrder.LayoutOrder
	mLayout.Padding = UDim.new(0, 4)
	mLayout.Parent = membersWrap
	local mPad = Instance.new("UIPadding")
	mPad.PaddingTop = UDim.new(0, 4)
	mPad.PaddingLeft = UDim.new(0, 20)
	mPad.PaddingRight = UDim.new(0, 20)
	mPad.Parent = membersWrap
	onlineLobbyMembersRef = membersWrap

	local lobbyPocketWrap = Instance.new("Frame")
	lobbyPocketWrap.Name = "LobbyPocketWrap"
	lobbyPocketWrap.LayoutOrder = 4
	lobbyPocketWrap.Size = UDim2.new(1, 0, 0, 68)
	lobbyPocketWrap.BackgroundTransparency = 1
	lobbyPocketWrap.ZIndex = 16
	lobbyPocketWrap.Parent = lobbyScroll
	buildPocketRow(lobbyPocketWrap, 4, pShift)

	local onlineStartBtn = Instance.new("TextButton")
	onlineStartBtn.Name = "OnlineStartRoomBtn"
	onlineStartBtn.Position = UDim2.new(0, 20, 1, -50)
	onlineStartBtn.Size = UDim2.new(0, 188, 0, 44)
	onlineStartBtn.Font = Face.Printed
	onlineStartBtn.TextSize = TextSize.Lead
	onlineStartBtn.TextXAlignment = Enum.TextXAlignment.Left
	onlineStartBtn.Text = i18n.Translate("menu.start_btn")
	onlineStartBtn.ZIndex = 16
	onlineStartBtn.Parent = lobbyView
	Theme.TextLink(onlineStartBtn)
	onlineStartBtnRef = onlineStartBtn

	local onlineReadyBtn = Instance.new("TextButton")
	onlineReadyBtn.Name = "OnlineReadyBtn"
	onlineReadyBtn.Position = UDim2.new(0, 20, 1, -50)
	onlineReadyBtn.Size = UDim2.new(0, 188, 0, 44)
	onlineReadyBtn.Font = Face.Printed
	onlineReadyBtn.TextSize = TextSize.Lead
	onlineReadyBtn.TextXAlignment = Enum.TextXAlignment.Left
	onlineReadyBtn.Text = i18n.Translate("menu.ready_btn")
	onlineReadyBtn.Visible = false
	onlineReadyBtn.ZIndex = 16
	onlineReadyBtn.Parent = lobbyView
	Theme.TextLink(onlineReadyBtn)
	onlineReadyBtnRef = onlineReadyBtn

	local onlineLeaveBtn = Instance.new("TextButton")
	onlineLeaveBtn.Name = "OnlineLeaveRoomBtn"
	onlineLeaveBtn.Position = UDim2.new(0, 218, 1, -50)
	onlineLeaveBtn.Size = UDim2.new(0, 108, 0, 44)
	onlineLeaveBtn.Font = Face.Printed
	onlineLeaveBtn.TextSize = TextSize.Label
	onlineLeaveBtn.TextXAlignment = Enum.TextXAlignment.Left
	onlineLeaveBtn.Text = i18n.Translate("menu.leave_room_btn")
	onlineLeaveBtn.ZIndex = 16
	onlineLeaveBtn.Parent = lobbyView
	Theme.TextLink(onlineLeaveBtn)
	onlineLeaveBtnRef = onlineLeaveBtn

	createRoomBtn.MouseButton1Click:Connect(function()
		if latestRoomState.ShiftInProgress then
			return
		end
		task.spawn(function()
			local okCall, okRes, resData = pcall(function()
				return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("CreateRoom", {
					Difficulty = selectedDifficulty,
					FriendsOnly = createFriendsOnly,
				})
			end)
			if okCall and okRes then
				setOnlineNotice(nil, nil)
				applyRoomSnapshotIfTable(resData)
			elseif okCall and not okRes and type(resData) == "string" and resData ~= "" then
				setOnlineNotice(nil, resData)
			end
		end)
	end)
	onlineReadyBtn.MouseButton1Click:Connect(function()
		task.spawn(function()
			Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("ToggleReady")
		end)
	end)
	onlineStartBtn.MouseButton1Click:Connect(function()
		if latestRoomState.ShiftInProgress then
			return
		end
		task.spawn(function()
			Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("StartRoomShift")
		end)
	end)
	onlineLeaveBtn.MouseButton1Click:Connect(function()
		task.spawn(function()
			Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("LeaveRoom")
		end)
	end)

	renderOnlineUiFn = function()
		local shiftActive = latestRoomState.ShiftInProgress == true
		local panelTop = if shiftActive then 84 else 50
		if soloPanelFrameRef then
			soloPanelFrameRef.Position = UDim2.new(0, 0, 0, panelTop)
			soloPanelFrameRef.Size = UDim2.new(1, 0, 1, -panelTop)
		end
		if onlinePanelFrameRef then
			onlinePanelFrameRef.Position = UDim2.new(0, 0, 0, panelTop)
			onlinePanelFrameRef.Size = UDim2.new(1, 0, 1, -panelTop)
		end
		if shiftInProgressBannerWrapRef then
			shiftInProgressBannerWrapRef.Visible = shiftActive
		end
		if shiftInProgressBannerRef then
			shiftInProgressBannerRef.Text = i18n.Translate("menu.shift_in_progress", {
				hour = string.format("%02d", tonumber(latestRoomState.CurrentHour) or 0),
			})
		end
		if startShiftBtnRef then
			startShiftBtnRef.Active = not shiftActive
			startShiftBtnRef.AutoButtonColor = not shiftActive
			setLinkEnabled(startShiftBtnRef, not shiftActive)
		end
		if createOnlineRoomBtnRef then
			createOnlineRoomBtnRef.Active = not shiftActive
			createOnlineRoomBtnRef.AutoButtonColor = not shiftActive
			setLinkEnabled(createOnlineRoomBtnRef, not shiftActive)
		end
		if startTutorialBtnRef then
			startTutorialBtnRef.Active = not shiftActive
			startTutorialBtnRef.AutoButtonColor = not shiftActive
			setLinkEnabled(startTutorialBtnRef, not shiftActive)
		end
		if createPrivacyBtnRef then
			local stateText = i18n.Translate(if createFriendsOnly then "menu.room_friends_only" else "menu.room_public")
			createPrivacyBtnRef.Text = i18n.Translate("menu.room_privacy_toggle", { state = stateText })
			createPrivacyBtnRef.TextColor3 = if createFriendsOnly then Color.DriedBlood else Color.Ballpoint
			if createPrivacySetter then
				createPrivacySetter(createFriendsOnly)
			end
		end

		local roomList = latestRoomState.Rooms or {}
		local myRoom = findMyRoom()
		if wasInOnlineRoom and not myRoom then
			closePocketPicker()
		end
		wasInOnlineRoom = (myRoom ~= nil)

		if onlineBrowserViewRef and onlineLobbyViewRef then
			onlineBrowserViewRef.Visible = (myRoom == nil)
			onlineLobbyViewRef.Visible = (myRoom ~= nil)
		end

		if myRoom then
			local members = myRoom.Members or {}
			local isHost = (myRoom.HostUserId == localPlayer.UserId)
			local roomFriendsOnly = (myRoom.FriendsOnly == true)
			if onlineLobbyHeaderRef then
				local codeTxt = i18n.Translate("menu.room_code_label", { id = tostring(myRoom.RoomId or "") })
				local countTxt = i18n.Translate("menu.room_players_label", {
					count = tostring(#members),
					max = tostring(Constants.MaxRoomPlayers),
				})
				onlineLobbyHeaderRef.Text = `{codeTxt}     {countTxt}`
			end
			if onlineLobbyDiffWrapRef then
				for _, child in ipairs(onlineLobbyDiffWrapRef:GetChildren()) do
					if child:IsA("TextButton") then
						local dId = string.sub(child.Name, 11)
						local isSel = (dId == tostring(myRoom.Difficulty))
						if dId == "Nightmare" then
							child.Visible = true
							continue -- refreshProgressionLocks owns this disabled option
						end
						child.Text = i18n.Translate("menu.diff_" .. string.lower(dId))
						child.Visible = isHost or isSel
						child.Active = isHost
						setChoice(child :: TextButton, isSel)
						if dId == "Endless" then
							-- docs/23 A4: a locked host sees Endless greyed out
							local lockedHere = isEndlessLocked() and not isSel
							if lockedHere then
								child.Text = i18n.Translate("menu.diff_endless_locked_short")
							end
							setLinkEnabled(child :: TextButton, not lockedHere)
						end
					end
				end
			end
			if lobbyPrivacyBtnRef then
				local stateText = i18n.Translate(if roomFriendsOnly then "menu.room_friends_only" else "menu.room_public")
				lobbyPrivacyBtnRef.Text = i18n.Translate("menu.room_privacy_toggle", { state = stateText })
				lobbyPrivacyBtnRef.Active = isHost
				lobbyPrivacyBtnRef.AutoButtonColor = isHost
				setLinkEnabled(lobbyPrivacyBtnRef, isHost)
				if lobbyPrivacySetter then
					lobbyPrivacySetter(isHost and roomFriendsOnly)
				end
				if isHost and roomFriendsOnly then
					lobbyPrivacyBtnRef.TextColor3 = Color.DriedBlood
				end
			end
			if onlineLobbyMembersRef then
				for _, child in ipairs(onlineLobbyMembersRef:GetChildren()) do
					if child:IsA("GuiObject") then
						child:Destroy()
					end
				end
				local allReady = true
				local amReady = false
				for idx, m in ipairs(members) do
					local mUid = tonumber(m.UserId) or 0
					local mName = tostring(m.DisplayName or "Clerk")
					local isMemberHost = (mUid == myRoom.HostUserId)
					local isReady = (m.Ready == true) or isMemberHost
					if not isReady then
						allReady = false
					end
					if mUid == localPlayer.UserId then
						amReady = isReady
					end
					-- Staff sign-in sheet: 34x34 framed portrait, hand-written name on a ruled line, printed status on the right
					local row = Instance.new("Frame")
					row.Name = `LobbyMember_{mUid}`
					row.LayoutOrder = idx
					row.Size = UDim2.new(1, 0, 0, 42)
					row.BackgroundTransparency = 1
					row.ZIndex = 17
					row.Parent = onlineLobbyMembersRef

					local signLine = Instance.new("Frame")
					signLine.Name = "SignInRule"
					signLine.Position = UDim2.new(0, 0, 1, -1)
					signLine.Size = UDim2.new(1, 0, 0, 1)
					signLine.BackgroundColor3 = Color.Ballpoint
					signLine.BackgroundTransparency = Alpha.RuledLine
					signLine.BorderSizePixel = 0
					signLine.ZIndex = 17
					signLine.Parent = row

					local portrait = createPortraitFrame(row, mUid, 34, 18, true, mName)
					portrait.Position = UDim2.new(0, 2, 0.5, -17)

					local nameLbl = Instance.new("TextLabel")
					nameLbl.Position = UDim2.new(0, 44, 0, 0)
					nameLbl.Size = UDim2.new(0.62, -44, 1, 0)
					nameLbl.BackgroundTransparency = 1
					nameLbl.Font = Face.Hand
					nameLbl.TextSize = TextSize.Body
					nameLbl.TextXAlignment = Enum.TextXAlignment.Left
					nameLbl.TextColor3 = Color.Ballpoint
					nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
					nameLbl.Text = mName
					nameLbl.ZIndex = 18
					nameLbl.Parent = row

					local badgeLbl = Instance.new("TextLabel")
					badgeLbl.Position = UDim2.new(0.62, 0, 0, 0)
					badgeLbl.Size = UDim2.new(0.38, -4, 1, 0)
					badgeLbl.BackgroundTransparency = 1
					badgeLbl.Font = Face.Printed
					badgeLbl.TextSize = TextSize.Body
					badgeLbl.TextXAlignment = Enum.TextXAlignment.Right
					badgeLbl.Text = if isMemberHost
						then i18n.Translate("menu.host_tag")
						elseif isReady then i18n.Translate("menu.ready_tag")
						else i18n.Translate("menu.not_ready_tag")
					badgeLbl.TextColor3 = if isMemberHost
						then Color.DriedBlood
						elseif isReady then Color.Ballpoint
						else Color.PaperInkMuted
					badgeLbl.ZIndex = 18
					badgeLbl.Parent = row
				end
				onlineLobbyMembersRef.Size = UDim2.new(1, 0, 0, math.max(48, #members * 46 + 8))
				if onlineStartBtnRef then
					onlineStartBtnRef.Visible = isHost
					local canStart = isHost and allReady and not shiftActive
					onlineStartBtnRef.Active = canStart
					onlineStartBtnRef.AutoButtonColor = canStart
					setLinkEnabled(onlineStartBtnRef, canStart)
					onlineStartBtnRef.Text = if allReady then i18n.Translate("menu.start_btn") else i18n.Translate("menu.waiting_ready")
				end
				if onlineReadyBtnRef then
					onlineReadyBtnRef.Visible = not isHost
					onlineReadyBtnRef.Text = i18n.Translate(if amReady then "menu.unready_btn" else "menu.ready_btn")
					-- Not ready yet: "Ready" is the page's main action (larger text). Already ready: "Not ready" is a normal link.
					onlineReadyBtnRef.TextSize = if amReady then TextSize.Label else TextSize.Lead
				end
			end
		elseif onlineRoomsScrollRef then
			for _, child in ipairs(onlineRoomsScrollRef:GetChildren()) do
				if child:IsA("GuiObject") then
					child:Destroy()
				end
			end

			local orderSeq = 0
			local function nextOrder(): number
				orderSeq += 1
				return orderSeq
			end

			local noticeMsg = getOnlineNoticeText()
			if noticeMsg and noticeMsg ~= "" then
				local noticeCard = Instance.new("Frame")
				noticeCard.Name = "OnlineNoticeStrip"
				noticeCard.LayoutOrder = nextOrder()
				noticeCard.Size = UDim2.new(1, 0, 0, 44)
				noticeCard.ZIndex = 17
				noticeCard.Parent = onlineRoomsScrollRef
				Theme.PaperStrip(noticeCard, 11)

				local noticeLbl = Instance.new("TextLabel")
				noticeLbl.Name = "NoticeText"
				noticeLbl.Position = UDim2.fromOffset(10, 4)
				noticeLbl.Size = UDim2.new(1, -20, 1, -8)
				noticeLbl.BackgroundTransparency = 1
				noticeLbl.Font = Face.Hand
				noticeLbl.TextSize = TextSize.Body
				noticeLbl.TextWrapped = true
				noticeLbl.TextXAlignment = Enum.TextXAlignment.Left
				noticeLbl.TextColor3 = Color.DriedBlood
				noticeLbl.Text = noticeMsg
				noticeLbl.ZIndex = 19
				noticeLbl.Parent = noticeCard
				fitText(noticeLbl, TextSize.Body)
			end

			local roomsHdr = Instance.new("TextLabel")
			roomsHdr.Name = "OnlineRoomsHeader"
			roomsHdr.LayoutOrder = nextOrder()
			roomsHdr.Size = UDim2.new(1, 0, 0, 22)
			roomsHdr.BackgroundTransparency = 1
			roomsHdr.Font = Face.Printed
			roomsHdr.TextSize = TextSize.Body
			roomsHdr.TextXAlignment = Enum.TextXAlignment.Left
			roomsHdr.TextColor3 = Color.Ballpoint
			roomsHdr.Text = i18n.Translate("menu.online_rooms_title")
			roomsHdr.ZIndex = 17
			roomsHdr.Parent = onlineRoomsScrollRef
			onlineRoomsHeaderRef = roomsHdr

			local q = onlineSearchQuery
			local qCode = string.gsub(q, "^#", "")
			local filteredRooms: { { [string]: any } } = {}
			local roomByMemberUid: { [number]: { [string]: any } } = {}
			for _, room in ipairs(roomList) do
				local rMembers = if type(room.Members) == "table" then room.Members else {}
				for _, m in ipairs(rMembers) do
					local mUid = tonumber(m.UserId) or 0
					if mUid > 0 then
						roomByMemberUid[mUid] = room
					end
				end
				if q == "" then
					table.insert(filteredRooms, room)
				else
					local idMatch = qCode ~= "" and string.find(string.lower(tostring(room.RoomId or "")), qCode, 1, true) ~= nil
					local hostMatch = string.find(string.lower(tostring(room.HostName or "")), q, 1, true) ~= nil
					local memberMatch = false
					for _, m in ipairs(rMembers) do
						if string.find(string.lower(tostring(m.DisplayName or "")), q, 1, true) ~= nil then
							memberMatch = true
							break
						end
					end
					if idMatch or hostMatch or memberMatch then
						table.insert(filteredRooms, room)
					end
				end
			end

			if #filteredRooms == 0 then
				local emptyLbl = Instance.new("TextLabel")
				emptyLbl.Name = "EmptyRoomsLabel"
				emptyLbl.LayoutOrder = nextOrder()
				emptyLbl.Size = UDim2.new(1, 0, 0, 34)
				emptyLbl.BackgroundTransparency = 1
				emptyLbl.Font = Face.Hand
				emptyLbl.TextSize = TextSize.Body
				emptyLbl.TextWrapped = true
				emptyLbl.TextXAlignment = Enum.TextXAlignment.Left
				emptyLbl.TextColor3 = Color.PaperInkMuted
				emptyLbl.Text = i18n.Translate("menu.no_rooms_yet")
				emptyLbl.ZIndex = 17
				emptyLbl.Parent = onlineRoomsScrollRef
			else
				for roomIdx, room in ipairs(filteredRooms) do
					local members = room.Members or {}
					local rId = tostring(room.RoomId or "")
					local hostUid = tonumber(room.HostUserId) or 0
					local hostName = tostring(room.HostName or i18n.Translate("menu.host_tag"))
					local isFriendsOnly = (room.FriendsOnly == true)
					local full = (#members >= Constants.MaxRoomPlayers) or (room.IsLaunching == true)

					-- Each open room is a torn paper strip taped onto the page
					local row = Instance.new("Frame")
					row.Name = `RoomCard_{rId}`
					row.LayoutOrder = nextOrder()
					row.Size = UDim2.new(1, 0, 0, if isFriendsOnly then 76 else 58)
					row.ZIndex = 17
					row.Parent = onlineRoomsScrollRef
					Theme.PaperStrip(row, roomIdx)

					local hostPortrait = createPortraitFrame(row, hostUid, 32, 19, false, hostName)
					hostPortrait.Position = UDim2.new(0, 8, 0, 12)

					local codeTxt = i18n.Translate("menu.room_code_label", { id = rId })
					local countTxt = i18n.Translate("menu.room_players_label", {
						count = tostring(#members),
						max = tostring(Constants.MaxRoomPlayers),
					})
					local diffTxt = i18n.Translate("menu.diff_" .. string.lower(tostring(room.Difficulty or "Normal")))

					local infoLbl = Instance.new("TextLabel")
					infoLbl.Position = UDim2.new(0, 48, 0, 7)
					infoLbl.Size = UDim2.new(1, -122, 0, 22)
					infoLbl.BackgroundTransparency = 1
					infoLbl.Font = Face.Hand
					infoLbl.TextSize = TextSize.Body
					infoLbl.TextXAlignment = Enum.TextXAlignment.Left
					infoLbl.TextColor3 = Color.Ballpoint
					infoLbl.TextTruncate = Enum.TextTruncate.AtEnd
					infoLbl.Text = `{codeTxt}   {hostName}`
					infoLbl.ZIndex = 19
					infoLbl.Parent = row

					local metaLbl = Instance.new("TextLabel")
					metaLbl.Name = "RoomMeta"
					metaLbl.Position = UDim2.new(0, 48, 0, 29)
					metaLbl.Size = UDim2.new(1, -122, 0, 20)
					metaLbl.BackgroundTransparency = 1
					metaLbl.Font = Face.Hand
					metaLbl.TextSize = TextSize.Body
					metaLbl.TextXAlignment = Enum.TextXAlignment.Left
					metaLbl.TextColor3 = Color.PaperInkMuted
					metaLbl.Text = `{countTxt}   {diffTxt}`
					metaLbl.ZIndex = 19
					metaLbl.Parent = row
					fitText(metaLbl, TextSize.Body)

					if isFriendsOnly then
						local lockBadge = Instance.new("TextLabel")
						lockBadge.Name = "FriendsOnlyBadge"
						lockBadge.Position = UDim2.new(0, 48, 0, 51)
						lockBadge.AutomaticSize = Enum.AutomaticSize.X
						lockBadge.Size = UDim2.fromOffset(0, 20)
						lockBadge.BackgroundColor3 = Color.DutyPaper
						lockBadge.BackgroundTransparency = 0
						lockBadge.BorderSizePixel = 0
						lockBadge.Font = Face.Printed
						lockBadge.TextSize = TextSize.Body
						lockBadge.TextColor3 = Color.DriedBlood
						lockBadge.Text = i18n.Translate("menu.room_friends_only")
						lockBadge.ZIndex = 19
						lockBadge.Parent = row
						Theme.Corner(lockBadge, 2)
						Theme.Stroke(lockBadge, Color.DriedBlood, 1, 0.35)
						local badgePad = Instance.new("UIPadding")
						badgePad.PaddingLeft = UDim.new(0, 5)
						badgePad.PaddingRight = UDim.new(0, 5)
						badgePad.Parent = lockBadge
					end

					local joinBtn = Instance.new("TextButton")
					joinBtn.Name = "JoinRoomBtn"
					joinBtn.Position = UDim2.new(1, -72, 0.5, -22)
					joinBtn.Size = UDim2.fromOffset(66, 44)
					local canJoin = not full and not shiftActive
					joinBtn.Font = Face.Printed
					joinBtn.TextSize = TextSize.Body
					joinBtn.TextXAlignment = Enum.TextXAlignment.Right
					joinBtn.Text = i18n.Translate("menu.join_room_btn")
					joinBtn.Active = canJoin
					joinBtn.AutoButtonColor = canJoin
					joinBtn.ZIndex = 19
					joinBtn.Parent = row
					fitText(joinBtn, TextSize.Body)
					Theme.TextLink(joinBtn)
					setLinkEnabled(joinBtn, canJoin)
					joinBtn.MouseButton1Click:Connect(function()
						if not canJoin then
							return
						end
						attemptJoinRoom(rId)
					end)
				end
			end

			local dividerWrap = Instance.new("Frame")
			dividerWrap.Name = "FriendsSectionDivider"
			dividerWrap.LayoutOrder = nextOrder()
			dividerWrap.Size = UDim2.new(1, 0, 0, 8)
			dividerWrap.BackgroundTransparency = 1
			dividerWrap.ZIndex = 16
			dividerWrap.Parent = onlineRoomsScrollRef
			Theme.SketchRule(dividerWrap, UDim2.new(0, 0, 0.5, -2), UDim2.new(1, 0, 0, 4), Color.Ballpoint, 0.48, 17, "DividerRule")

			local friendsHeaderRow = Instance.new("Frame")
			friendsHeaderRow.Name = "FriendsHeaderRow"
			friendsHeaderRow.LayoutOrder = nextOrder()
			friendsHeaderRow.Size = UDim2.new(1, 0, 0, 44)
			friendsHeaderRow.BackgroundTransparency = 1
			friendsHeaderRow.ZIndex = 17
			friendsHeaderRow.Parent = onlineRoomsScrollRef

			local friendsHeaderLbl = Instance.new("TextLabel")
			friendsHeaderLbl.Name = "FriendsHeaderLabel"
			friendsHeaderLbl.Size = UDim2.new(0.45, 0, 1, 0)
			friendsHeaderLbl.BackgroundTransparency = 1
			friendsHeaderLbl.Font = Face.Printed
			friendsHeaderLbl.TextSize = TextSize.Body
			friendsHeaderLbl.TextXAlignment = Enum.TextXAlignment.Left
			friendsHeaderLbl.TextColor3 = Color.Ballpoint
			friendsHeaderLbl.Text = i18n.Translate("menu.friends_header")
			friendsHeaderLbl.ZIndex = 17
			friendsHeaderLbl.Parent = friendsHeaderRow

			local inviteBtn = Instance.new("TextButton")
			inviteBtn.Name = "InviteFriendsBtn"
			inviteBtn.AnchorPoint = Vector2.new(1, 0)
			inviteBtn.Position = UDim2.new(1, 0, 0, 0)
			inviteBtn.Size = UDim2.new(0.55, 0, 0, 44)
			inviteBtn.Font = Face.Printed
			inviteBtn.TextSize = TextSize.Body
			inviteBtn.TextXAlignment = Enum.TextXAlignment.Right
			inviteBtn.Text = i18n.Translate("menu.invite_friends_btn")
			inviteBtn.ZIndex = 18
			inviteBtn.Parent = friendsHeaderRow
			fitText(inviteBtn, TextSize.Body)
			Theme.TextLink(inviteBtn, Color.DriedBlood)
			inviteBtn.MouseButton1Click:Connect(promptInviteFriends)

			type ResolvedFriend = {
				Entry: FriendEntry,
				Priority: number,
				StatusText: string,
				StatusColor: Color3,
				ActionKind: "Join" | "Follow" | "InShift" | "None",
				RoomId: string?,
				CanAct: boolean,
			}

			local resolvedFriends: { ResolvedFriend } = {}
			for _, f in ipairs(friendsListCache) do
				local matchesSearch = true
				if q ~= "" then
					local dn = string.lower(f.DisplayName)
					local un = string.lower(f.Username)
					matchesSearch = (string.find(dn, q, 1, true) ~= nil) or (string.find(un, q, 1, true) ~= nil)
				end
				if matchesSearch then
					local openRoom = roomByMemberUid[f.UserId]
					local inThisServer = Players:GetPlayerByUserId(f.UserId) ~= nil
					local priority = 5
					local statusText = i18n.Translate("menu.friend_offline")
					local statusColor = Color.PaperInkMuted
					local actionKind: "Join" | "Follow" | "InShift" | "None" = "None"
					local targetRoomId: string? = nil
					local canAct = false

					if openRoom then
						local rMembers = openRoom.Members or {}
						local roomFull = (#rMembers >= Constants.MaxRoomPlayers) or (openRoom.IsLaunching == true)
						targetRoomId = tostring(openRoom.RoomId or "")
						priority = 1
						statusText = i18n.Translate("menu.friend_in_room", { id = targetRoomId :: string })
						statusColor = Color.DriedBlood
						actionKind = "Join"
						canAct = (not roomFull) and (not shiftActive)
					elseif inThisServer then
						if shiftActive then
							priority = 3
							statusText = i18n.Translate("menu.friend_in_private_shift")
							statusColor = Color.PaperInkMuted
							actionKind = "InShift"
						else
							priority = 2
							statusText = i18n.Translate("menu.friend_in_moonmart")
							statusColor = Color.Ballpoint
							actionKind = "None"
						end
					elseif f.InMoonMart then
						if f.InPrivateShift then
							priority = 3
							statusText = i18n.Translate("menu.friend_in_private_shift")
							statusColor = Color.PaperInkMuted
							actionKind = "InShift"
						elseif f.GameId ~= "" and f.GameId ~= game.JobId then
							priority = 2
							statusText = i18n.Translate("menu.friend_in_moonmart")
							statusColor = Color.Ballpoint
							actionKind = "Follow"
							canAct = true
						else
							priority = 2
							statusText = i18n.Translate("menu.friend_in_moonmart")
							statusColor = Color.Ballpoint
							actionKind = "None"
						end
					elseif f.IsOnline then
						priority = 4
						statusText = i18n.Translate("menu.friend_online_other")
						statusColor = Color.PaperInkMuted
						actionKind = "None"
					end

					table.insert(resolvedFriends, {
						Entry = f,
						Priority = priority,
						StatusText = statusText,
						StatusColor = statusColor,
						ActionKind = actionKind,
						RoomId = targetRoomId,
						CanAct = canAct,
					})
				end
			end

			table.sort(resolvedFriends, function(a: ResolvedFriend, b: ResolvedFriend)
				if a.Priority ~= b.Priority then
					return a.Priority < b.Priority
				end
				return string.lower(a.Entry.DisplayName) < string.lower(b.Entry.DisplayName)
			end)

			if #resolvedFriends == 0 then
				local noFriendsLbl = Instance.new("TextLabel")
				noFriendsLbl.Name = "NoFriendsFoundLabel"
				noFriendsLbl.LayoutOrder = nextOrder()
				noFriendsLbl.Size = UDim2.new(1, 0, 0, 36)
				noFriendsLbl.BackgroundTransparency = 1
				noFriendsLbl.Font = Face.Hand
				noFriendsLbl.TextSize = TextSize.Body
				noFriendsLbl.TextWrapped = true
				noFriendsLbl.TextXAlignment = Enum.TextXAlignment.Left
				noFriendsLbl.TextColor3 = Color.PaperInkMuted
				noFriendsLbl.Text = i18n.Translate("menu.no_friends_found")
				noFriendsLbl.ZIndex = 17
				noFriendsLbl.Parent = onlineRoomsScrollRef
			else
				local renderLimit = math.min(#resolvedFriends, 60)
				for idx = 1, renderLimit do
					local rf = resolvedFriends[idx]
					local f = rf.Entry
					local hasRightColumn = (rf.ActionKind ~= "None")

					local fRow = Instance.new("Frame")
					fRow.Name = `FriendRow_{f.UserId}`
					fRow.LayoutOrder = nextOrder()
					fRow.Size = UDim2.new(1, 0, 0, 48)
					fRow.BackgroundTransparency = 1
					fRow.ZIndex = 17
					fRow.Parent = onlineRoomsScrollRef

					local rule = Instance.new("Frame")
					rule.Name = "FriendRule"
					rule.Position = UDim2.new(0, 0, 1, -1)
					rule.Size = UDim2.new(1, 0, 0, 1)
					rule.BackgroundColor3 = Color.Ballpoint
					rule.BackgroundTransparency = Alpha.RuledLine
					rule.BorderSizePixel = 0
					rule.ZIndex = 17
					rule.Parent = fRow

					local portrait = createPortraitFrame(fRow, f.UserId, 34, 18, false, f.DisplayName)
					portrait.Position = UDim2.new(0, 2, 0.5, -17)

					local textWidthOffset = if hasRightColumn then -140 else -48
					local fNameLbl = Instance.new("TextLabel")
					fNameLbl.Name = "FriendName"
					fNameLbl.Position = UDim2.new(0, 44, 0, 2)
					fNameLbl.Size = UDim2.new(1, textWidthOffset, 0, 22)
					fNameLbl.BackgroundTransparency = 1
					fNameLbl.Font = Face.Hand
					fNameLbl.TextSize = TextSize.Body
					fNameLbl.TextXAlignment = Enum.TextXAlignment.Left
					fNameLbl.TextColor3 = if f.IsOnline or rf.Priority <= 3 then Color.Ballpoint else Color.PaperInkMuted
					fNameLbl.TextTruncate = Enum.TextTruncate.AtEnd
					fNameLbl.Text = f.DisplayName
					fNameLbl.ZIndex = 18
					fNameLbl.Parent = fRow

					local fStatusLbl = Instance.new("TextLabel")
					fStatusLbl.Name = "FriendStatus"
					fStatusLbl.Position = UDim2.new(0, 44, 0, 24)
					fStatusLbl.Size = UDim2.new(1, textWidthOffset, 0, 20)
					fStatusLbl.BackgroundTransparency = 1
					fStatusLbl.Font = Face.Hand
					fStatusLbl.TextSize = TextSize.Body
					fStatusLbl.TextXAlignment = Enum.TextXAlignment.Left
					fStatusLbl.TextColor3 = rf.StatusColor
					fStatusLbl.TextTruncate = Enum.TextTruncate.AtEnd
					fStatusLbl.Text = rf.StatusText
					fStatusLbl.ZIndex = 18
					fStatusLbl.Parent = fRow
					fitText(fStatusLbl, TextSize.Body)

					if rf.ActionKind == "Join" and rf.RoomId then
						local targetRoom = rf.RoomId
						local joinFriendBtn = Instance.new("TextButton")
						joinFriendBtn.Name = "FriendJoinRoomBtn"
						joinFriendBtn.AnchorPoint = Vector2.new(1, 0.5)
						joinFriendBtn.Position = UDim2.new(1, 0, 0.5, 0)
						joinFriendBtn.Size = UDim2.fromOffset(90, 44)
						joinFriendBtn.Font = Face.Printed
						joinFriendBtn.TextSize = TextSize.Body
						joinFriendBtn.TextXAlignment = Enum.TextXAlignment.Right
						joinFriendBtn.Text = i18n.Translate("menu.join_room_btn")
						joinFriendBtn.Active = rf.CanAct
						joinFriendBtn.AutoButtonColor = rf.CanAct
						joinFriendBtn.ZIndex = 18
						joinFriendBtn.Parent = fRow
						fitText(joinFriendBtn, TextSize.Body)
						Theme.TextLink(joinFriendBtn)
						setLinkEnabled(joinFriendBtn, rf.CanAct)
						joinFriendBtn.MouseButton1Click:Connect(function()
							if not rf.CanAct then
								return
							end
							attemptJoinRoom(targetRoom)
						end)
					elseif rf.ActionKind == "Follow" then
						local targetUid = f.UserId
						local followBtn = Instance.new("TextButton")
						followBtn.Name = "FriendFollowBtn"
						followBtn.AnchorPoint = Vector2.new(1, 0.5)
						followBtn.Position = UDim2.new(1, 0, 0.5, 0)
						followBtn.Size = UDim2.fromOffset(90, 44)
						followBtn.Font = Face.Printed
						followBtn.TextSize = TextSize.Body
						followBtn.TextXAlignment = Enum.TextXAlignment.Right
						followBtn.Text = i18n.Translate("menu.follow_friend_btn")
						followBtn.ZIndex = 18
						followBtn.Parent = fRow
						fitText(followBtn, TextSize.Body)
						Theme.TextLink(followBtn)
						followBtn.MouseButton1Click:Connect(function()
							attemptFollowFriend(targetUid)
						end)
					elseif rf.ActionKind == "InShift" then
						local shiftTag = Instance.new("TextLabel")
						shiftTag.Name = "FriendInShiftTag"
						shiftTag.AnchorPoint = Vector2.new(1, 0.5)
						shiftTag.Position = UDim2.new(1, 0, 0.5, 0)
						shiftTag.Size = UDim2.fromOffset(90, 44)
						shiftTag.BackgroundTransparency = 1
						shiftTag.Font = Face.Printed
						shiftTag.TextSize = TextSize.Body
						shiftTag.TextXAlignment = Enum.TextXAlignment.Right
						shiftTag.TextColor3 = Color.PaperInkMuted
						shiftTag.Text = i18n.Translate("menu.friend_in_private_shift")
						shiftTag.ZIndex = 18
						shiftTag.Parent = fRow
						fitText(shiftTag, TextSize.Body)
					end
				end
			end
		end
	end

	-- Page 2: Shop Page
	local pShop = Instance.new("Frame")
	pShop.Name = "ShopPage"
	pShop.Position = UDim2.new(0, 0, 0, 48)
	pShop.Size = UDim2.new(1, 0, 1, -48)
	pShop.BackgroundTransparency = 1
	pShop.Visible = false
	pShop.ZIndex = 15
	pShop.Parent = rightPage
	shopPageFrame = pShop

	local sScroll = Instance.new("ScrollingFrame")
	sScroll.Position = UDim2.new(0, 16, 0, 6)
	sScroll.Size = UDim2.new(1,-32,1,-54)
	sScroll.BackgroundTransparency = 1
	sScroll.BorderSizePixel = 0
	sScroll.ScrollingEnabled=false
	sScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	sScroll.ScrollBarThickness=0
	sScroll.ScrollBarImageColor3 = Color.PaperInkMuted
	sScroll.ZIndex = 16
	sScroll.Parent = pShop
	-- Extra spacing so each torn strip's ragged edge, tilt and tape don't run into the next strip
	local sl = Instance.new("UIListLayout")
	sl.Padding = UDim.new(0, 10)
	sl.SortOrder = Enum.SortOrder.LayoutOrder -- populateShopAndCodex numbers every row (docs/17: supplies first)
	sl.Parent = sScroll
	local sPad = Instance.new("UIPadding")
	sPad.PaddingTop = UDim.new(0, 8)
	sPad.PaddingLeft = UDim.new(0, 2)
	sPad.Parent = sScroll
	shopScroll = sScroll
	shopNav = Reader.pager(pShop,388,1,1,function(dir: number)
		if binding.Busy then return end
		local dest = shopFolio + dir
		if dest < 1 or dest > shopPageCount then return end
		if atmosphereController then atmosphereController:PlaySfx("SfxPageFlip") end
		binding:Turn(2,2+dir,function() setShopPage(dest) end,"Shop")
	end)

	-- Page 3: Codex / Rules Page
	local pCodex = Instance.new("Frame")
	pCodex.Name = "CodexPage"
	pCodex.Position = UDim2.new(0, 0, 0, 48)
	pCodex.Size = UDim2.new(1, 0, 1, -48)
	pCodex.BackgroundTransparency = 1
	pCodex.Visible = false
	pCodex.ZIndex = 15
	pCodex.Parent = rightPage
	codexPageFrame = pCodex

	guide = Reader.new(binding,pCodex,{
		Profile=function() return latestProfile end,
		Difficulty=function() return selectedDifficulty end,
		Sound=function() if atmosphereController then atmosphereController:PlaySfx("SfxPageFlip") end end,
	})

	-- Page 4: Tutorial Page
	local pTut = Instance.new("Frame")
	pTut.Name = "TutorialPage"
	pTut.Position = UDim2.new(0, 0, 0, 48)
	pTut.Size = UDim2.new(1, 0, 1, -48)
	pTut.BackgroundTransparency = 1
	pTut.Visible = false
	pTut.ZIndex = 15
	pTut.Parent = rightPage
	tutorialPageFrame = pTut

	local tDesc = Instance.new("TextLabel")
	tDesc.Position = UDim2.new(0, 20, 0, 18)
	tDesc.Size = UDim2.new(1, -40, 0, 120)
	tDesc.BackgroundTransparency = 1
	tDesc.Font = Face.Hand
	tDesc.TextSize = TextSize.Lead
	tDesc.TextWrapped = true
	tDesc.TextXAlignment = Enum.TextXAlignment.Left
	tDesc.TextYAlignment = Enum.TextYAlignment.Top
	tDesc.TextColor3 = Color.Ballpoint
	tDesc.Text = i18n.Translate("tutorial.step_rulebook")
	tDesc.ZIndex = 16
	tDesc.Parent = pTut
	tutorialDescLabel = tDesc

	local startTutBtn = Instance.new("TextButton")
	startTutBtn.Name = "StartTutorialBtn"
	startTutBtn.Position = UDim2.new(0, 20, 0, 150)
	startTutBtn.Size = UDim2.new(0, 190, 0, 44)
	startTutBtn.Font = Face.Printed
	startTutBtn.TextSize = TextSize.Lead
	startTutBtn.TextXAlignment = Enum.TextXAlignment.Left
	startTutBtn.Text = i18n.Translate("menu.tutorial")
	startTutBtn.ZIndex = 16
	startTutBtn.Parent = pTut
	stamp(startTutBtn,true,-1)
	startTutorialBtnRef = startTutBtn

	-- Page 5: Lobby Settings Page
	local pSettings = Instance.new("Frame")
	pSettings.Name = "SettingsPage"
	pSettings.Position = UDim2.new(0, 0, 0, 48)
	pSettings.Size = UDim2.new(1, 0, 1, -48)
	pSettings.BackgroundTransparency = 1
	pSettings.Visible = false
	pSettings.ZIndex = 15
	pSettings.Parent = rightPage
	settingsPageFrame = pSettings

	local stScroll = Instance.new("ScrollingFrame")
	stScroll.Name = "SettingsScroll"
	stScroll.Position = UDim2.new(0, 16, 0, 6)
	stScroll.Size = UDim2.new(1, -32, 1, -24)
	stScroll.BackgroundTransparency = 1
	stScroll.BorderSizePixel = 0
	stScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	stScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	stScroll.ScrollBarThickness = 5
	stScroll.ScrollBarImageColor3 = Color.PaperInkMuted
	stScroll.ZIndex = 16
	stScroll.Parent = pSettings
	local stLayout = Instance.new("UIListLayout")
	stLayout.SortOrder = Enum.SortOrder.LayoutOrder
	stLayout.Parent = stScroll
	local stPad = Instance.new("UIPadding")
	stPad.PaddingTop = UDim.new(0, 6)
	stPad.PaddingLeft = UDim.new(0, 2)
	stPad.Parent = stScroll
	settingsScroll = stScroll

	-- Close mark: a plain printed "X" in the right page's top-right corner with >= 44px effective touch hit pad
	local closeRibbon = Instance.new("TextButton")
	closeRibbon.Name = "CloseManualBtn"
	closeRibbon.AnchorPoint = Vector2.new(1, 0)
	closeRibbon.Position = UDim2.new(1, -8, 0, 6)
	closeRibbon.Size = UDim2.fromOffset(52, 52)
	closeRibbon.Font = Face.Printed
	closeRibbon.TextSize = TextSize.Heading
	closeRibbon.Text = i18n.Translate("menu.close_book")
	closeRibbon.ZIndex = 24
	closeRibbon.Parent = spread
	closeRibbon.TextColor3 = Color.DriedBlood
	closeRibbon.BackgroundTransparency = 1
	closeRibbon.TextSize = 27
	closeRibbon.Rotation = -6
	closeBookBtnRef = closeRibbon

	local closeHitPad = Instance.new("TextButton")
	closeHitPad.Name = "CloseManualTouchHitPad"
	closeHitPad.AnchorPoint = Vector2.new(0.5, 0.5)
	closeHitPad.Position = UDim2.fromScale(0.5, 0.5)
	closeHitPad.Size = UDim2.fromOffset(72, 72)
	closeHitPad.BackgroundTransparency = 1
	closeHitPad.Text = ""
	closeHitPad.ZIndex = 25
	closeHitPad.Parent = closeRibbon
	closeHitPad.Activated:Connect(closeManualToCover)

	-- Wiring
	btnCreate.MouseButton1Click:Connect(function()
		openManualSpread("Shift")
	end)
	btnShop.MouseButton1Click:Connect(function()
		populateShopAndCodex()
		openManualSpread("Shop")
	end)
	coverSettingsBtn.MouseButton1Click:Connect(function()
		openManualSpread("Settings")
	end)
	btnTutorial.MouseButton1Click:Connect(function()
		openManualSpread("Tutorial")
	end)
	startTutBtn.MouseButton1Click:Connect(function()
		if latestRoomState.ShiftInProgress then
			return
		end
		task.spawn(function()
			Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("StartTutorial")
		end)
	end)

	closeRibbon.MouseButton1Click:Connect(closeManualToCover)
	cancelSetupBtn.MouseButton1Click:Connect(closeManualToCover)

	startShiftBtn.MouseButton1Click:Connect(function()
		if latestRoomState.ShiftInProgress then
			return
		end
		task.spawn(function()
			Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("StartShift", {
				Difficulty = selectedDifficulty,
				PartyMode = "Solo",
			})
		end)
	end)

	local function toggleLang()
		local nextLoc = if i18n.GetLocale() == "th" then "en" else "th"
		i18n.SetLocale(nextLoc)
		Remotes.GetEvent("Shared", "SetLocale"):FireServer(nextLoc)
	end
	langBtn.MouseButton1Click:Connect(toggleLang)
	spLangBtn.MouseButton1Click:Connect(toggleLang)

	local overview = Instance.new("TextButton")
	overview.Name = "FocusOverview"
	overview.Size = UDim2.fromOffset(46,36)
	overview.ZIndex = 29
	overview.Parent = spread
	stamp(overview)
	binding.OnLayout = function()
		local left = binding.LeftOnly
		overview.Visible = binding.Compact
		overview.Text = if left then "›" else "‹"
		overview.TextSize = 27
		overview.Position = UDim2.fromOffset(if left then 297 else 361, -39)
		tabBar.Position = if binding.Compact then UDim2.fromOffset(if left then -5 else 411,-40) else UDim2.fromOffset(15,-40)
		for i,id in chapters do
			local t = tabBtnRefs[id]
			t.Position = UDim2.fromOffset(if binding.Compact then (i-1)*58+6 else (i-1)*64+10,t.Position.Y.Offset)
		end
		lWrap.Visible = not binding.Compact or left
		rWrap.Visible = not left
		closeRibbon.Position = UDim2.new(if left then .5 else 1, -8, 0, 6)
	end
	overview.Activated:Connect(function() binding:FocusLeft(not binding.LeftOnly) end)
	binding:FocusLeft(false)
	refreshSelectionButtons()
	refreshBookIndexHighlight()
end

function TitleMenuController:OpenManualPage(pageId: BookPageId)
	openManualSpread(pageId)
end

function TitleMenuController:SetShiftLoadingVisible(visible: boolean, readyCnt: number?, totalCnt: number?)
	isShiftLoading = visible
	if not visible then
		if shiftLoadingGui then shiftLoadingGui.Enabled = false end
		return
	end
	if not shiftLoadingGui then
		local gui = Instance.new("ScreenGui")
		gui.Name = "MoonMartShiftLoadingGui"
		gui.DisplayOrder = 95
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		gui.Parent = localPlayer:WaitForChild("PlayerGui")
		shiftLoadingGui = gui
		waitSkin = LoadingSkin.new(gui)
	end
	if shiftLoadingGui then shiftLoadingGui.Enabled = true end
	local ready,total = readyCnt or 1, math.max(1,totalCnt or 1)
	waitSkin:Update(ready/total,i18n.Translate("loading.waiting_players",{ready=tostring(ready),total=tostring(total)}),i18n.GetLocale()=="th")
end

function TitleMenuController:SetMenuActive(active: boolean)
	localPlayer:SetAttribute("InTitleMenu", active)
	local inCctv = localPlayer:GetAttribute("InCctv") == true
	ProximityPromptService.Enabled = (not active) and (not isShiftLoading) and (not inCctv)

	if isMenuActive == active then
		if screenGui then
			screenGui.Enabled = active
		end
		if active then
			if todoPaperController then todoPaperController:SetTemporarilyHidden(true) end
			if equipmentViewController then equipmentViewController:SetTemporarilyHidden(true) end
			if rulebookController then rulebookController:SetHudTemporarilyHidden(true) end
		end
		return
	end
	isMenuActive = active

	if screenGui then
		screenGui.Enabled = active
	end
	isBookOpen = false
	setBlur(false)
	if binding then binding:Reset(false) end
	if guide then guide:Visible(false) end
	if openBookSpread then openBookSpread.Visible = false end
	if bookCoverFrame then bookCoverFrame.Visible = true end

	if cameraController then
		cameraController:SetMenuLock(active)
	end
	if todoPaperController then
		todoPaperController:SetTemporarilyHidden(active)
	end
	if equipmentViewController then
		equipmentViewController:SetTemporarilyHidden(active)
	end
	if rulebookController then
		rulebookController:SetHudTemporarilyHidden(active)
	end

	if active then
		lastShotIndex = 0
		if not camBound then
			camBound = true
			RunService:BindToRenderStep("MoonMartTitleMenuCam", Enum.RenderPriority.Camera.Value + 5, function(dt: number)
				stepTitleMenuCamera(dt)
			end)
		end
		populateShopAndCodex()
		if selectedPartyMode == "Online" then
			refreshFriendsAsync(false)
		end
	else
		if camBound then
			camBound = false
			RunService:UnbindFromRenderStep("MoonMartTitleMenuCam")
		end
		if staticFlashFrame then
			staticFlashFrame.Visible = false
		end
	end
end

function TitleMenuController:IsMenuActive(): boolean
	return isMenuActive
end

function TitleMenuController:Init(registry: ServiceRegistry)
	cameraController = registry.CameraAndMovementController
	rulebookController = registry.RulebookUIController
	todoPaperController = registry.TodoPaperUIController
	equipmentViewController = registry.EquipmentViewController
	atmosphereController = registry.AtmosphereAudioController
	cutsceneController = registry.CutsceneController
end

function TitleMenuController:Start()
	buildUi()
	ProximityPromptService.Enabled = false

	RobuxPriceResolver.OnPricesUpdated(function()
		populateShopAndCodex()
	end)
	RobuxPriceResolver.PrefetchAll()

	i18n.OnLocaleChanged(function()
		refreshMenuTexts(true)
		if rulebookController and rulebookController.PopulateRulebookCards then
			rulebookController:PopulateRulebookCards()
		end
	end)

	Remotes.GetEvent("Shared", "ProfileSync").OnClientEvent:Connect(function(prof: { [string]: any })
		latestProfile = prof
		SettingsPanel.HydrateFromProfile(prof)
		populateShopAndCodex()
		refreshProgressionLocks()
	end)

	localPlayer:GetAttributeChangedSignal("HasExtraSlot"):Connect(function()
		populateShopAndCodex()
	end)

	Remotes.GetEvent("Lobby", "RoomStateUpdated").OnClientEvent:Connect(function(snap: { [string]: any })
		if type(snap) == "table" then
			latestRoomState = {
				ShiftInProgress = snap.ShiftInProgress == true,
				Phase = tostring(snap.Phase or "TitleMenu"),
				CurrentHour = tonumber(snap.CurrentHour) or 0,
				Rooms = if type(snap.Rooms) == "table" then snap.Rooms else {},
			}
			if renderOnlineUiFn then
				renderOnlineUiFn()
			end
		end
	end)

	Remotes.GetEvent("Shift", "ShiftStateChanged").OnClientEvent:Connect(function(state: { [string]: any })
		local phase = tostring(state.Phase or "")
		latestRoomState.ShiftInProgress = (state.ShiftInProgress == true)
		latestRoomState.CurrentHour = tonumber(state.Hour) or 0
		if renderOnlineUiFn then
			renderOnlineUiFn()
		end
		if phase == "TitleMenu" then
			self:SetShiftLoadingVisible(false)
			self:SetMenuActive(true)
		elseif phase == "WaitingForPlayers" then
			self:SetMenuActive(false)
			self:SetShiftLoadingVisible(true, tonumber(state.ReadyCount) or 1, tonumber(state.TotalCount) or 1)
			ProximityPromptService.Enabled = false
			task.spawn(function()
				local char = localPlayer.Character or localPlayer.CharacterAdded:Wait()
				if char then
					char:WaitForChild("HumanoidRootPart", 5)
				end
				task.wait(0.45)
				Remotes.GetEvent("Shift", "ShiftClientReady"):FireServer()
			end)
		elseif phase == "PreShift" or phase == "IntroOrTutorial" or phase == "ActiveShift" or phase == "ShiftEnded" then
			self:SetShiftLoadingVisible(false)
			self:SetMenuActive(false)
		end
	end)

	task.spawn(function()
		local ok, res = pcall(function()
			return Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("GetMenuState")
		end)
		if ok and type(res) == "table" then
			latestProfile = (res :: any).Profile
			if latestProfile then
				SettingsPanel.HydrateFromProfile(latestProfile)
			end
			refreshProgressionLocks()
			local phase = tostring((res :: any).Phase or "TitleMenu")
			-- docs/23 B1: a first-timer starts the tutorial after the loading screen, no title menu. Live games
			-- only (Studio's mock profile is always new); set workspace attribute Day0AutoStartInStudio to test it.
			-- A reserved shift/tutorial server starts its own session from the teleport payload.
			local firstTimer = latestProfile ~= nil and latestProfile.HasCompletedTutorial ~= true
			local reservedServer = (res :: any).ReservedServer == true
			local autoStart = phase == "TitleMenu"
				and firstTimer
				and not reservedServer
				and (not RunService:IsStudio() or workspace:GetAttribute("Day0AutoStartInStudio") == true)
			if autoStart then
				self:SetMenuActive(false)
				PosDayCard.ToBlack(0)
				local pg = localPlayer:FindFirstChildOfClass("PlayerGui")
				local deadline = os.clock() + 240
				while pg and pg:FindFirstChild("MoonMartLaunchLoadingGui") and os.clock() < deadline do
					task.wait(0.1)
				end
				local okStart, started = pcall(function()
					return Remotes.GetFunction("Shift", "MenuAction"):InvokeServer("StartTutorial")
				end)
				if not okStart or started ~= true then
					PosDayCard.Hide()
					self:SetMenuActive(true)
				end
			else
				self:SetMenuActive(phase == "TitleMenu")
			end
		else
			self:SetMenuActive(true)
		end
		local okRoom, okSnap, snap = pcall(function()
			return Remotes.GetFunction("Lobby", "RoomAction"):InvokeServer("GetState")
		end)
		if okRoom and okSnap and type(snap) == "table" then
			latestRoomState = {
				ShiftInProgress = (snap :: any).ShiftInProgress == true,
				Phase = tostring((snap :: any).Phase or "TitleMenu"),
				CurrentHour = tonumber((snap :: any).CurrentHour) or 0,
				Rooms = if type((snap :: any).Rooms) == "table" then (snap :: any).Rooms else {},
			}
			if renderOnlineUiFn then
				renderOnlineUiFn()
			end
		end
	end)

	task.spawn(function()
		while true do
			task.wait(20)
			if isMenuActive and isBookOpen and activeBookPage == "Shift" and selectedPartyMode == "Online" and onlineBrowserViewRef and onlineBrowserViewRef.Visible then
				refreshFriendsAsync(false)
			end
		end
	end)
end

return TitleMenuController
