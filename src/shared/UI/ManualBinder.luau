--!nonstrict
-- The case sits below the live UI. The moving sheet renders above it, so ink on
-- the resting pages is occluded by paper, not drawn through a turning leaf.
local RunService = game:GetService("RunService")
local Manual = {}
local rgb = Color3.fromRGB
local paper = "rbxassetid://126294237910551"
local leather = "rbxassetid://96232660352583"
local ruled = "rbxassetid://109617478147924"
Manual.Paper, Manual.Ruled, Manual.Leather = paper, ruled, leather
local W,H = 356,496
local function skin(page)
	return if page=="Cover" then leather elseif page=="Rules" or page=="Overview" or page=="Tutorial" then ruled else paper
end

local function part(parent,name,size,cf,color)
	local p=Instance.new("Part")
	p.Name=name
	p.Size=size
	p.CFrame=cf
	p.Color=color
	p.Anchored=true
	p.CanCollide=false
	p.CanTouch=false
	p.CanQuery=false
	p.CastShadow=false
	p.Parent=parent
	return p
end

local function printFace(p,face,image)
	local d=Instance.new("Decal")
	d.Name=face.Name.."Print"
	d.Face=face
	d.ColorMapContent=Content.fromUri(image)
	d.Parent=p
	return d
end

local function viewport(root,name,z)
	local v=Instance.new("ViewportFrame")
	v.BackgroundTransparency=1
	v.Name=name
	v.AnchorPoint=Vector2.new(.5,.5)
	v.Position=UDim2.fromScale(.5,.5)
	v.Size=UDim2.fromOffset(790,568)
	v.Ambient=rgb(210,208,205)
	v.LightColor=rgb(98,96,92)
	v.LightDirection=Vector3.new(.34,-.5,-1)
	v.ZIndex=z
	v.Parent=root
	local camera=Instance.new("Camera")
	camera.FieldOfView=15
	camera.CFrame=CFrame.new(0,0,2.84/math.tan(math.rad(7.5)))
	camera.Parent=v
	v.CurrentCamera=camera
	local world=Instance.new("WorldModel")
	world.Parent=v
	local model=Instance.new("Model")
	model.Name="MoonMartBinder"
	model.Parent=world
	return v,model
end

local function stack(model,sign)
	local m=Instance.new("Model")
	m.Name=if sign<0 then "LeftStack" else "RightStack"
	m.Parent=model
	local board=part(m,"LeatherBoard",Vector3.new(3.66,5.08,.09),CFrame.new(1.82*sign,0,-.145),rgb(71,40,24))
	printFace(board,Enum.NormalId.Back,leather)
	for i=1,4 do
		local edge=part(m,"Deckle"..i,Vector3.new(3.55-i*.014,4.98-i*.025,.022),
			CFrame.new(sign*(1.813-i*.005),0,-.095+i*.022)*CFrame.Angles(0,0,math.rad(i%2-.5)),if i%2==1 then rgb(173,144,104) else rgb(227,208,172))
	end
	local leaf=part(m,"Face",Vector3.new(3.48,4.84,.02),CFrame.new(1.78*sign,0,.025),rgb(249,239,212))
	local decal=printFace(leaf,Enum.NormalId.Back,paper)
	decal.Transparency=.19
	if sign<0 then decal.Rotation=180 end
	return m,decal
end

local function rings(model)
	for i,y in {1.98,1.62,.24,-.24,-1.62,-1.98} do
		for _,s in {-1,1} do
			local g=part(model,"Grommet",Vector3.new(.026,.138,.138),CFrame.new(.138*s,y,.052)*CFrame.Angles(0,math.pi/2,0),rgb(80,55,31))
			g.Shape=Enum.PartType.Cylinder
			local hole=part(model,"Punch",Vector3.new(.028,.098,.098),CFrame.new(.138*s,y,.06)*CFrame.Angles(0,math.pi/2,0),rgb(24,16,11))
			hole.Shape=Enum.PartType.Cylinder
		end
		for j=1,9 do
			local a=math.pi*(j-.5)/9
			local p=part(model,"Ring"..i,Vector3.new(.06,.052,.052),
				CFrame.new(.14*math.cos(a),y,.06+.14*math.sin(a))*CFrame.Angles(0,a-math.pi/2,0),
				if j==5 or j==6 then rgb(228,205,170) elseif j<3 or j>7 then rgb(82,54,44) else rgb(159,126,95))
			p.Shape=Enum.PartType.Cylinder
			p.Material=Enum.Material.Metal
		end
	end
end

-- Every leaf has two independently printed sides. The five hinge chain
-- follows a shallow arc, while the rigid front board has its own single hinge.
local function buildLeaf(model,board)
	local n=if board then 1 else 5
	local width=(if board then 3.61 else 3.52)/n
	local root=part(model,"Spine",Vector3.new(.02,4.8,.02),CFrame.new(0,0,.075),rgb(74,47,28))
	root.Transparency=1
	model.PrimaryPart=root
	local prev=root
	local joints={}
	for i=1,n do
		local panel=part(model,"Leaf"..i,Vector3.new(width+.002,if board then 5 else 4.86,if board then .075 else .012),CFrame.identity,if board then rgb(76,42,25) else rgb(252,241,212))
		local front=printFace(panel,Enum.NormalId.Back,paper)
		local back=printFace(panel,Enum.NormalId.Front,paper)
		for _,d in {front,back} do
			d.UVScale=Vector2.new(1/n,1)
			d.UVOffset=Vector2.new(if d==front then (i-1)/n else (n-i)/n,0)
		end
		local motor=Instance.new("Motor6D")
		motor.Name=if board then "CoverHinge" elseif i==1 then "PageHinge" else "Curl"..i
		motor.Part0=prev
		motor.Part1=panel
		motor.C1=CFrame.new(-width/2,0,0)
		motor.Parent=prev
		panel.Anchored=false
		joints[i]={motor,front,back}
		prev=panel
	end
	local function pose(t)
		local bend=math.sin(t*math.pi)*.16
		for i,j in joints do
			local ang=if i==1 then -math.pi*t-bend*(n-1)*.5 else bend
			local m=j[1]
			m.C0=CFrame.new(if i==1 then 0 else width/2,0,0)*CFrame.Angles(0,ang,0)
			-- A WorldModel can render between simulation ticks. Pose synchronously.
			m.Part1.CFrame=m.Part0.CFrame*m.C0*m.C1:Inverse()
		end
	end
	local function swap(a,b)
		for _,j in joints do
			j[2].ColorMapContent=Content.fromUri(skin(a))
			j[3].ColorMapContent=Content.fromUri(skin(b))
		end
		model:SetAttribute("Recto",a)
		model:SetAttribute("Verso",b)
	end
	pose(0)
	return pose,swap
end

function Manual.new(parent,name,lobby)
	local self={Compact=false,LeftOnly=false,Busy=false,Open=false}
	local crop=Instance.new("Frame")
	crop.Name=name
	crop.BackgroundTransparency=1
	crop.AnchorPoint=Vector2.new(.5,.5)
	crop.ZIndex=12
	crop.Parent=parent
	local scale=Instance.new("UIScale")
	scale.Parent=crop
	local root=Instance.new("Frame")
	root.Name="BookFitLayer"
	root.Size=UDim2.fromOffset(2*W,H)
	root.BackgroundTransparency=1
	root.AnchorPoint=Vector2.new(.5,.5)
	root.Parent=crop
	self.Root=root
	self.Host=crop
	local _,shell=viewport(root,"Binding",1)
	local left,ld=stack(shell,-1)
	local _,rd=stack(shell,1)
	rings(shell)
	local boardV,boardM=viewport(root,"CoverRig",3)
	local boardPose,boardSwap=buildLeaf(boardM,true)
	boardSwap("Cover","Overview")
	local turnV,turnM=viewport(root,"PageRig",60)
	local turnPose,turnSwap=buildLeaf(turnM,false)
	turnV.Visible=false
	local lock=Instance.new("TextButton")
	lock.Name="TurnGuard"
	lock.Size=UDim2.fromScale(1,1)
	lock.Text=""
	lock.BackgroundTransparency=1
	lock.ZIndex=75
	lock.Selectable=false
	lock.Visible=false
	lock.Parent=crop
	local token=0
	local function fit()
		local v=parent.AbsoluteSize
		if v.X<2 or v.Y<2 then return end
		local compact=v.X/v.Y<1.26 or v.X<680
		local changed=compact~=self.Compact
		self.Compact=compact
		if not compact then self.LeftOnly=false end
		local one=compact or not self.Open
		local w=if one then 396 else 758
		crop.ClipsDescendants=one
		crop.Size=UDim2.fromOffset(w,556)
		local sc=math.min(2.25,(v.X-10)/w,(v.Y-12)/556)
		scale.Scale=math.max(.1,sc)
		local off=if one then (if self.LeftOnly then W/2 else -W/2) else 0
		root.Position=UDim2.new(.5,off,.5,if self.Open then 18 else 0)
		local x=if lobby and not self.Open and not compact then math.max(.26,(w/2+34)*sc/v.X) else .5
		crop.Position=UDim2.fromScale(x,.5)
		if self.OnLayout then self.OnLayout(changed) end
	end
	function self:Stock(a,b)
		ld.ColorMapContent=Content.fromUri(skin(a))
		rd.ColorMapContent=Content.fromUri(skin(b))
		shell:SetAttribute("Left",a)
		shell:SetAttribute("Right",b)
	end
	function self:FocusLeft(value)
		self.LeftOnly=self.Compact and value
		fit()
	end
	function self:Reset(open)
		token+=1
		self.Busy=false
		lock.Visible=false
		self.Open=open
		self.LeftOnly=false
		turnV.Visible=false
		boardV.Visible=not open
		boardV.ZIndex=3
		boardPose(0)
		left.Parent=if open then shell else nil
		fit()
	end
	function self:Turn(from,to,commit)
		if self.Busy then return false end
		if from==to then commit() return true end
		token+=1
		local id=token
		local dir=if to>from then 1 else -1
		local count=math.abs(to-from)
		lock.Visible=true
		self.Busy=true
		local function run()
			for step=1,count do
				local a=from+dir*(step-1)
				local b=a+dir
				local board=a==0 or b==0
				local view=if board then boardV else turnV
				local pose=if board then boardPose else turnPose
				local function stock(p) return if self.PageKind then self.PageKind(p) else "Rules" end
				if board then
					boardV.ZIndex=60
					if dir==1 then
						self.Open=true
						left.Parent=shell
						fit()
					end
				else
					turnSwap(stock(math.min(a,b)),stock(math.max(a,b)))
				end
				view.Visible=true
				pose(if dir==1 then 0 else 1)
				if dir==1 then commit(b) end
				local duration=if board then .38 elseif count==1 then .31 else .52/count
				local elapsed=0
				repeat
					elapsed+=RunService.RenderStepped:Wait()
					if token~=id or not root.Parent then return end
					local t=math.min(elapsed/duration,1)
					local eased=.5-.5*math.cos(t*math.pi)
					pose(if dir==1 then eased else 1-eased)
				until elapsed>=duration
				if dir==-1 then commit(b) end
				view.Visible=false
			end
			if to==0 then self:Reset(false) end
		end
		task.spawn(function()
			local ok,why=pcall(run)
			if not ok then warn("Manual turn",why) end
			if id==token then
				lock.Visible=false
				self.Busy=false
				if not ok then self:Reset(to~=0) end
			end
		end)
		return true
	end
	self:Reset(false)
	local conn=parent:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	crop.Destroying:Connect(function()
		token+=1
		conn:Disconnect()
		if not left.Parent then left:Destroy() end
	end)
	task.defer(fit)
	return self
end
return Manual
