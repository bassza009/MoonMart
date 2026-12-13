--!nonstrict
-- Shared by ReplicatedFirst (before Shared replicates) and the ready check.
local Tween = game:GetService("TweenService")
local cream = Color3.fromRGB(255,239,202)
local soot = Color3.fromRGB(16,14,12)
local asset = "rbxassetid://111853135283024"
local Skin = { Store = asset }

local function node(p,class,name,x,y,w,h,z)
	local el = Instance.new(class)
	el.Name=name
	el.AnchorPoint=Vector2.new(.5,.5)
	el.Position=UDim2.fromScale(x,y)
	el.Size=UDim2.fromScale(w,h)
	el.BorderSizePixel=0
	el.BackgroundTransparency=1
	el.ZIndex=z
	el.Parent=p
	return el
end
local function text(p,name,x,y,w,h,sz,z)
	local t=node(p,"TextLabel",name,x,y,w,h,z or 4)
	t.Font=Enum.Font.RobotoCondensed
	t.TextColor3=cream
	t.TextScaled=true
	t.TextWrapped=true
	t.Text=""
	local lim=Instance.new("UITextSizeConstraint")
	lim.MaxTextSize=sz
	lim.Parent=t
	return t
end
local function edge(o,width)
	local s=Instance.new("UIStroke")
	s.Color=cream
	s.Thickness=width
	s.Transparency=.28
	s.ApplyStrokeMode=Enum.ApplyStrokeMode.Border
	s.Parent=o
end

function Skin.new(parent)
	local frame=node(parent,"Frame","NightWatch",.5,.5,1,1,2)
	frame.BackgroundColor3=soot
	frame.BackgroundTransparency=0
	local image=node(frame,"ImageLabel","Branch04",.5,.5,1,1,1)
	image.Image=asset
	image.ScaleType=Enum.ScaleType.Crop
	image.ImageColor3=Color3.fromRGB(190,204,211)
	local shade=node(frame,"Frame","Falloff",.5,.5,1,1,2)
	shade.BackgroundColor3=soot
	shade.BackgroundTransparency=0
	local gradient=Instance.new("UIGradient")
	gradient.Rotation=90
	gradient.Transparency=NumberSequence.new({
		NumberSequenceKeypoint.new(0,.27),NumberSequenceKeypoint.new(.26,.6),
		NumberSequenceKeypoint.new(.5,.98),NumberSequenceKeypoint.new(.72,.78),NumberSequenceKeypoint.new(1,.06)})
	gradient.Parent=shade
	local camera=text(frame,"Feed",.896,.066,.169,.054,24)
	camera.Text="CCTV CAM 01   /   #04"
	camera.BackgroundColor3=soot
	camera.BackgroundTransparency=.25
	edge(camera,1)
	local logo=node(frame,"ImageLabel","GameLogoImage",.5,.155,.39,.22,4)
	logo.Image="rbxassetid://106406994936247"
	logo.ScaleType=Enum.ScaleType.Fit
	local branch=text(frame,"Branch",.5,.289,.32,.054,29)
	branch.BackgroundColor3=soot
	branch.BackgroundTransparency=.12
	branch.Rotation=-2
	edge(branch,2)
	local header=text(frame,"Connect",.5,.351,.41,.042,20)
	header.Text="CONNECTING TO NIGHT SHIFT..."
	header.TextStrokeTransparency=.2
	local note=node(frame,"ImageLabel","TipSlip",.148,.873,.247,.155,4)
	note.Rotation=-4
	note.BackgroundColor3=cream
	note.BackgroundTransparency=0
	note.Image="rbxassetid://126294237910551"
	local tape=node(note,"Frame","Tape",.48,0,.3,.115,5)
	tape.BackgroundColor3=Color3.fromRGB(219,203,159)
	tape.BackgroundTransparency=.19
	tape.Rotation=-3
	local tip=text(note,"Tip",.5,.52,.88,.78,22,6)
	tip.TextXAlignment=Enum.TextXAlignment.Left
	tip.TextColor3=soot
	local clock=node(frame,"Frame","Clock",.5,.77,.055,.07,4)
	clock.BackgroundTransparency=.35
	clock.BackgroundColor3=soot
	local aspect=Instance.new("UIAspectRatioConstraint")
	aspect.Parent=clock
	local round=Instance.new("UICorner")
	round.CornerRadius=UDim.new(1,0)
	round.Parent=clock
	edge(clock,2)
	for i=0,11 do
		local a=i*math.pi/6
		local tick=node(clock,"Frame","Tick",.5+.41*math.sin(a),.5-.41*math.cos(a),.028,.09,5)
		tick.BackgroundTransparency=.1
		tick.BackgroundColor3=cream
		tick.Rotation=i*30
	end
	local hands=node(clock,"Frame","Hands",.5,.5,1,1,6)
	for _,o in {node(hands,"Frame","Minute",.5,.33,.047,.36,6),node(hands,"Frame","Hour",.61,.5,.24,.052,6)} do
		o.BackgroundColor3=cream
		o.BackgroundTransparency=0
	end
	local spin=Tween:Create(hands,TweenInfo.new(5,Enum.EasingStyle.Linear,Enum.EasingDirection.InOut,-1),{Rotation=360})
	spin:Play()
	frame.Destroying:Connect(function() spin:Cancel() end)
	local track=node(frame,"Frame","LoadTrack",.5,.87,.386,.061,5)
	track.BackgroundColor3=soot
	track.BackgroundTransparency=.15
	track.ClipsDescendants=true
	edge(track,2)
	local fill=node(track,"Frame","Progress",0,.5,0,.98,6)
	fill.AnchorPoint=Vector2.new(0,.5)
	fill.BackgroundColor3=Color3.fromRGB(245,197,113)
	fill.BackgroundTransparency=.06
	for i=0,18 do
		local mark=node(track,"Frame","Hatch",i/18,.5,.024,2,7)
		mark.Rotation=35
		mark.BackgroundColor3=cream
		mark.BackgroundTransparency=.57
	end
	local progress=text(track,"Percent",.5,.5,.65,1,23,8)
	progress.BackgroundColor3=cream
	progress.BackgroundTransparency=.07
	progress.TextColor3=soot
	local status=text(frame,"Status",.5,.944,.437,.064,23)
	status.TextStrokeTransparency=.15
	local function layout()
		local portrait=frame.AbsoluteSize.X<frame.AbsoluteSize.Y*1.17
		note.Position=if portrait then UDim2.fromScale(.38,.61) else UDim2.fromScale(.148,.873)
		note.Size=if portrait then UDim2.fromScale(.64,.124) else UDim2.fromScale(.247,.155)
		camera.Visible=not portrait
		track.Size=UDim2.fromScale(if portrait then .82 else .386,.061)
		logo.Size=UDim2.fromScale(if portrait then .73 else .39,.22)
		branch.Size=UDim2.fromScale(if portrait then .72 else .32,.054)
		header.Size=UDim2.fromScale(if portrait then .78 else .41,.042)
		status.Size=UDim2.fromScale(if portrait then .9 else .437,.064)
	end
	frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	layout()
	local api={Logo=logo,Photo=image}
	local barTween
	function api:Update(value,caption,thai)
		branch.Text=if thai then "สาขา #04  •  กะดึก 00:00–06:00" else "BRANCH #04  •  00:00–06:00"
		tip.Text=if thai then "คำแนะนำ  /  TIP\nใช้แว่น [V] มองหาสิ่งผิดปกติ\nกด [T] เพื่อตรวจรายการงาน" else "NIGHT SHIFT TIP\nUse [V] to spot anomalies.\nCheck your tasks with [T]."
		status.Text=caption
		local p=math.clamp(value,0,1)
		progress.Text=string.format("[ LOADING SHIFT... %d%% ]",math.round(p*100))
		if barTween then barTween:Cancel() end
		barTween=Tween:Create(fill,TweenInfo.new(.14),{Size=UDim2.fromScale(p,.98)})
		barTween:Play()
	end
	function api:Fade(info)
		spin:Cancel()
		for _,el in frame:GetDescendants() do
			if el:IsA("UIStroke") then Tween:Create(el,info,{Transparency=1}):Play()
			elseif el:IsA("GuiObject") then
				local props={BackgroundTransparency=1}
				if el:IsA("TextLabel") then props.TextTransparency=1 props.TextStrokeTransparency=1 end
				if el:IsA("ImageLabel") then props.ImageTransparency=1 end
				Tween:Create(el,info,props):Play()
			end
		end
		Tween:Create(frame,info,{BackgroundTransparency=1}):Play()
	end
	return api
end
return Skin
