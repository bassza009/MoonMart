--!nonstrict
-- Fixed print layout shared by the title menu and the employee's field manual.
local Binder = require(script.Parent.ManualBinder)
local Sections = require(script.Parent.RulebookSections)
local Index = require(script.Parent.IndexBook)
local Theme = require(script.Parent.Theme)
local i18n = require(script.Parent.Parent.i18n)
local Reader = {}
local red,ink=Color3.fromRGB(143,30,34),Color3.fromRGB(36,28,24)
local function tr(th,en) return if i18n.GetLocale()=="th" then th else en end
local function ui(parent,class,name,x,y,w,h,z)
	local obj=Instance.new(class)
	obj.Name=name
	obj.Position=UDim2.fromOffset(x,y)
	obj.Size=UDim2.fromOffset(w,h)
	obj.BackgroundTransparency=1
	obj.BorderSizePixel=0
	obj.ZIndex=z or 18
	obj.Parent=parent
	return obj
end
local function lettering(o,txt,size,color,bold)
	o.Text=txt
	o.TextScaled=true
	o.TextWrapped=true
	o.TextColor3=color or ink
	o.FontFace=if bold then Theme.FontFace.HandBold else Theme.FontFace.Printed
	local limit=Instance.new("UITextSizeConstraint")
	limit.MinTextSize=7
	limit.MaxTextSize=size
	limit.Parent=o
	return o
end
local function label(p,name,x,y,w,h,txt,size,color,bold)
	return lettering(ui(p,"TextLabel",name,x,y,w,h),txt,size,color,bold)
end
local function stamp(o,color)
	local s=Instance.new("UIStroke")
	s.ApplyStrokeMode=Enum.ApplyStrokeMode.Border
	s.Thickness=1.5
	s.Color=color or ink
	s.Transparency=.2
	s.Parent=o
	local c=Instance.new("UICorner")
	c.CornerRadius=UDim.new(0,4)
	c.Parent=o
end
local function button(p,name,x,y,w,h,txt,fn,active)
	local b=lettering(ui(p,"TextButton",name,x,y,w,h,23),txt,15,if active then red else ink,true)
	b.BackgroundColor3=if active then Color3.fromRGB(255,247,224) else Color3.fromRGB(220,202,167)
	b.BackgroundTransparency=if active then .13 else .54
	stamp(b,b.TextColor3)
	b.Activated:Connect(fn)
	return b
end
function Reader.pager(p,y,number,count,onPage)
	local prev=button(p,"PreviousPage",18,y,91,32,tr("‹  ก่อนหน้า","‹  PREV"),function() onPage(-1) end)
	local nextBtn=button(p,"NextPage",217,y,91,32,tr("ถัดไป  ›","NEXT  ›"),function() onPage(1) end)
	local num=label(p,"Folio",111,y,104,34,"",15,red,true)
	local function update(first,last,n)
		prev.Visible=first>1
		nextBtn.Visible=last<n
		num.Text=(if first==last then tostring(first) else tostring(first).."–"..last).." / "..n
	end
	update(number,number,count)
	return update
end

local ranges={{1,4},{5,9},{10,13}}
local function rules(p,n,difficulty)
	local entries=Sections.FormatRules(difficulty)
	local first,last=unpack(ranges[n])
	local y=0
	for i=first,last do
		local r=entries[i]
		local h=if n==1 then ({60,98,88,60})[i] elseif n==2 then 61 else 76
		local num=label(p,"RuleNumber",3,y+1,22,22,tostring(r.Slot),15,ink,true)
		stamp(num,red)
		num.UIStroke.Thickness=1.8
		num.UICorner.CornerRadius=UDim.new(1,0)
		num.Rotation=if i%2==1 then -5 else 5
		local title=label(p,"RuleTitle"..i,32,y,260,21,r.Title,16,ink,true)
		title.TextXAlignment=Enum.TextXAlignment.Left
		local desc=label(p,"RuleText"..i,32,y+21,261,h-24,r.Description..(if r.Twist then " "..r.Twist else ""),14,ink)
		desc.TextXAlignment=Enum.TextXAlignment.Left
		desc.TextYAlignment=Enum.TextYAlignment.Top
		local line=ui(p,"Frame","RuleLine",30,y+h-2,263,1)
		line.BackgroundColor3=ink
		line.BackgroundTransparency=.76
		y+=h
	end
	local sticker=label(p,"Caution",28,314,256,21,tr("⚠  โปรดปฏิบัติตามกฎกะดึกอย่างเคร่งครัด","!   FOLLOW ALL NIGHT SHIFT RULES"),12,ink,true)
	sticker.BackgroundColor3=Color3.fromRGB(252,202,61)
	sticker.BackgroundTransparency=.08
	sticker.Rotation=-1
end

local function list(p,name)
	local s=ui(p,"ScrollingFrame",name,0,0,298,331)
	s.CanvasSize=UDim2.new()
	s.ScrollBarThickness=4
	s.ScrollBarImageColor3=ink
	s.AutomaticCanvasSize=Enum.AutomaticSize.Y
	local layout=Instance.new("UIListLayout")
	layout.SortOrder=Enum.SortOrder.LayoutOrder
	layout.Parent=s
	return s
end

local function photos(p,n,profile)
	local s=list(p,"IndexPlate")
	s.Size=UDim2.fromOffset(560,550)
	s.ScrollingEnabled=false
	s.AutomaticCanvasSize=Enum.AutomaticSize.None
	s.ScrollBarThickness=0
	local scale=Instance.new("UIScale")
	scale.Scale=.535
	scale.Parent=s
	Index.Render(s,profile,{Width=550,Inset=4,Columns=2,ZIndex=18,Page=n})
	local badge=label(p,"Confidential",53,301,192,25,"CONFIDENTIAL",15,red,true)
	stamp(badge,red)
	badge.Rotation=-4
end

local function directory(p,section)
	local head=label(p,"Contents",12,10,265,42,tr("สารบัญ","Contents"),28,ink,true)
	head.Rotation=-3
	local strip=label(p,"Division",35,59,232,27,if section=="Index" then "ENTITY  INDEX" elseif section=="Settings" then "PREFERENCES" else "NIGHT SHIFT RULES",14,red,true)
	stamp(strip,red)
	local function line(i,txt,num)
		local t=label(p,"Section"..i,8,101+41*(i-1),225,32,txt,16,ink,true)
		t.TextXAlignment=Enum.TextXAlignment.Left
		label(p,"Range",232,100+41*(i-1),58,32,num,16,red,true)
		Theme.SketchRule(p,UDim2.fromOffset(8,132+41*(i-1)),UDim2.fromOffset(282,3),ink,.58,18,"Rule")
	end
	if section=="Index" then
		local i=1
		for j,page in Index.Pages do
			if j==1 or Index.Pages[j-1].Category~=page.Category then
				line(i,i18n.Translate(page.TitleKey),string.format("%02d",j))
				i+=1
			end
		end
	elseif section=="Settings" then
		for i,key in {"settings.sec_graphic","settings.sec_audio","settings.sec_controls"} do line(i,i18n.Translate(key),"0"..i) end
	else
		for j,r in ranges do line(j,tr("กฎข้อ ","Rules ")..r[1].." – "..r[2],"0"..j) end
	end
	label(p,"Branch",8,291,283,42,"MOON MART   /   #04     •     00:00 – 06:00",12,red,true)
end

-- Lobby passes a single right-hand page. In a shift the left is contents (0)
-- or an even folio, and each physical turn exposes the next odd right folio.
function Reader.new(binder,slot,context)
	local duty=slot==nil
	local host=slot or binder.Root
	local self={Section="Rules",At={Rules=1,Index=1,Settings=1},Active=false}
	local plates={}
	local tabs={}
	local function close() context.Close() end
	local function play() if context.Sound then context.Sound() end end
	local function dual() return duty and not binder.Compact end
	local function leftPage()
		local n=self.At[self.Section]
		return if dual() then n-n%2 else n
	end
	local function reset()
		for _,plate in plates do
			local photosList=plate:FindFirstChild("IndexPlate",true)
			if photosList then Index.Clear(photosList) end
			local settings=plate:FindFirstChild("SettingsScroll",true)
			if settings then Sections.ClearSettings(settings) end
			plate:Destroy()
		end
		table.clear(plates)
	end
	local function count()
		return if self.Section=="Rules" then #ranges elseif self.Section=="Index" then #Index.Pages else 1
	end
	local function flip(dir)
		if binder.Busy then return end
		local n=leftPage()+(if dual() then 2 else 1)*dir
		if n<0 or n>count() then return end
		local old=self.Section
		play()
		binder:Turn(2,2+dir,function()
			self.At[old]=math.max(1,n)
			self:Refresh()
		end)
	end
	function self:Choose(id)
		if binder.Busy or self.Section==id then return end
		local ord={Rules=1,Index=2,Settings=3}
		local from=ord[self.Section]
		play()
		binder:Turn(from,ord[id],function(step)
			self.Section=({"Rules","Index","Settings"})[step]
			self:Refresh()
		end)
	end
	local function plate(side,n)
		local p=ui(host,"Frame","Folio"..n,if duty then (if side<0 then 10 else 376) else 10,if duty then 12 else 0,326,470,17)
		table.insert(plates,p)
		local section=self.Section
		p:SetAttribute("Section",section)
		if duty then
			label(p,"BookTitle",31,2,263,32,if n==0 then "MOON MART" elseif section=="Index" then "Index" elseif section=="Settings" then i18n.Translate("settings.tab") else i18n.Translate("ui.rulebook_title"),23,ink,true)
			label(p,"Subtitle",28,33,270,18,if n==0 then "STAFF MANUAL   /   #04" elseif section=="Index" then "ENTITY INDEX" elseif section=="Settings" then "SETTINGS" else "NIGHT SHIFT GUIDE",12,red)
			if side>0 then
				local x=lettering(ui(p,"TextButton","CloseRulebookBtn",274,-1,48,46,25),"× [R]",17,red,true)
				x.Activated:Connect(close)
			end
		end
		local dy=if duty then 54 else 1
		if side>0 then
			for j,id in (if duty then {"Rules","Index","Settings"} else {"Rules","Index"}) do
				local w=if duty then 96 else 146
				local t=button(p,"SectionTab_"..id,14+(j-1)*(w+5),dy,w,31,
					if id=="Rules" then tr("กฎ / RULES","RULES") elseif id=="Index" then "Index" else i18n.Translate("settings.tab"),function() self:Choose(id) end,id==section)
				tabs[id]=t
				if id=="Index" and duty then
					local dot=ui(t,"Frame","NewEntryDot",85,-3,10,10,28)
					dot.BackgroundTransparency=0
					dot.BackgroundColor3=red
					Theme.Round(dot)
					if section=="Index" then self.NewEntry=false end
					dot.Visible=self.NewEntry==true
					self.Dot=dot
				end
			end
		elseif n>0 then
			label(p,"SectionMark",13,dy,295,29,"—   "..string.upper(section).."   —",15,red,true)
		end
		local body=ui(p,"Frame","Print",14,dy+37,298,338)
		if n==0 then directory(body,section)
		elseif section=="Rules" then rules(body,n,context.Difficulty())
		elseif section=="Index" then photos(body,n,context.Profile())
		else
			local settings=list(body,"SettingsScroll")
			Sections.RenderSettings(settings,{InShift=true,CloseBook=close},Sections.NotebookMetrics)
		end
		if side>0 and section~="Settings" then
			local foot=Reader.pager(p,dy+379,1,count(),flip)
			foot(math.max(1,leftPage()),n,count())
		elseif side<0 and n>0 then
			label(p,"LeftFolio",20,dy+379,286,32,"—  "..n.."  —",14,red,true)
		end
	end
	function self:Refresh()
		reset()
		if not self.Active then return end
		local n=leftPage()
		if dual() then plate(-1,n) end
		plate(1,if dual() then math.min(n+1,count()) else n)
		binder:Stock(if duty then self.Section else "Overview",self.Section)
	end
	function self:Visible(show)
		self.Active=show
		self:Refresh()
	end
	if duty then
		binder.PageKind=function() return self.Section end
		binder.OnLayout=function(changed) if changed then self:Refresh() end end
	end
	return self
end
return Reader
