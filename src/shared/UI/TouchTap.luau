--!strict
--[[
	Moon Mart — touch-safe buttons (docs/24 H)
	  * Mouse, keyboard and gamepad: the button fires on Activated, exactly as before.
	  * Touch: it fires only when the finger lifts off without having dragged more than DRAG_PX, so a thumb swipe
	    that starts on a button turns the camera instead of pressing it.
	  * Touch with Hold (actions that can cost a strike or can't be undone): the finger has to stay down for
	    Hold seconds while a bar fills along the bottom of the button; it fires when the bar is full. Lifting early
	    or dragging cancels.
	TouchTap.Bind(button, onTap, { Hold = TouchTap.HOLD_SECONDS }) returns a function that disconnects it.
]]

local RunService = game:GetService("RunService")

local TouchTap = {}

TouchTap.DRAG_PX = 12
TouchTap.HOLD_SECONDS = 0.4

local FILL_COLOR = Color3.fromRGB(240, 178, 64) -- sign amber, readable on paper and on soot

export type Options = {
	Hold: number?, -- seconds the finger must stay down on touch (nil/0 = a lift-off tap)
	FillParent: GuiObject?, -- where the hold bar goes (default: the button)
	CanTap: (() -> boolean)?, -- checked when it would fire; false = ignore
}

local function makeFill(parent: GuiObject): Frame
	local bar = Instance.new("Frame")
	bar.Name = "TouchHoldFill"
	bar.AnchorPoint = Vector2.new(0, 1)
	bar.Position = UDim2.fromScale(0, 1)
	bar.Size = UDim2.new(0, 0, 0, 4)
	bar.BackgroundColor3 = FILL_COLOR
	bar.BackgroundTransparency = 0.05
	bar.BorderSizePixel = 0
	bar.Active = false
	bar.ZIndex = parent.ZIndex + 2
	bar.Parent = parent
	return bar
end

function TouchTap.Bind(button: GuiButton, onTap: () -> (), opts: Options?): () -> ()
	local hold = if opts and opts.Hold and opts.Hold > 0 then opts.Hold else 0
	local canTap = opts and opts.CanTap
	local fillParent: GuiObject = (opts and opts.FillParent) or button
	local conns: { RBXScriptConnection } = {}
	local active: InputObject? = nil
	local startPos = Vector3.zero
	local cancelled = false
	local fill: Frame? = nil
	local holdConn: RBXScriptConnection? = nil
	local inputConns: { RBXScriptConnection } = {}

	local function fire()
		if canTap and not canTap() then
			return
		end
		onTap()
	end

	local function finish()
		active = nil
		if holdConn then
			holdConn:Disconnect()
			holdConn = nil
		end
		for _, c in ipairs(inputConns) do
			c:Disconnect()
		end
		table.clear(inputConns)
		if fill then
			fill:Destroy()
			fill = nil
		end
	end

	-- Mouse / keyboard / gamepad: unchanged. A touch tap also raises Activated; the touch path below owns those.
	table.insert(conns, button.Activated:Connect(function(input: InputObject?)
		if input and input.UserInputType == Enum.UserInputType.Touch then
			return
		end
		fire()
	end))

	table.insert(conns, button.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType ~= Enum.UserInputType.Touch or active ~= nil then
			return
		end
		active = input
		startPos = input.Position
		cancelled = false
		local myInput = input
		table.insert(inputConns, input:GetPropertyChangedSignal("Position"):Connect(function()
			if active == myInput and (myInput.Position - startPos).Magnitude > TouchTap.DRAG_PX then
				cancelled = true -- a swipe, not a press
				finish()
			end
		end))
		table.insert(inputConns, input:GetPropertyChangedSignal("UserInputState"):Connect(function()
			local st = myInput.UserInputState
			if active ~= myInput or (st ~= Enum.UserInputState.End and st ~= Enum.UserInputState.Cancel) then
				return
			end
			local tap = hold == 0 and not cancelled and st == Enum.UserInputState.End
			finish()
			if tap then
				fire()
			end
		end))
		if hold > 0 then
			fill = makeFill(fillParent)
			local started = os.clock()
			holdConn = RunService.RenderStepped:Connect(function()
				if active ~= myInput then
					return
				end
				local frac = math.clamp((os.clock() - started) / hold, 0, 1)
				if fill then
					fill.Size = UDim2.new(frac, 0, 0, 4)
				end
				if frac >= 1 then
					finish()
					fire()
				end
			end)
		end
	end))

	return function()
		finish()
		for _, c in ipairs(conns) do
			c:Disconnect()
		end
		table.clear(conns)
	end
end

return TouchTap
