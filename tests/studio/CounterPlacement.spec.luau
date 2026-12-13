-- Run in Studio Edit with execute_luau; no test objects are retained.
local services = game.ServerScriptService.ShiftServer.Services
local surface = require(services.CounterSurface)
local counter = workspace.MoonMartGreybox.InteriorProps.CashierCounter_Station
local top = counter.CounterBodyV2.MainQuartzTop_SegCenter
local requested = Vector3.new(14.6, 3.06, 37.35)
local actual = surface.Resolve(counter, requested)
assert(math.abs(actual.Y - (top.Position.Y+top.Size.Y/2)) < 0.005, "Worktop height")
assert(math.abs(actual.Y-requested.Y)>0.1, "Regression fixture must differ from old fixed height")
assert(surface.Resolve(nil, requested)==requested, "Missing counter fallback")
local empty = Instance.new("Folder")
assert(surface.Resolve(empty, requested)==requested, "Missing surfaces fallback")
empty:Destroy()

local original = top.CFrame
top.CFrame += Vector3.new(0, 0.7, 0)
local moved = surface.Resolve(counter, requested)
top.CFrame = original
assert(math.abs(moved.Y-actual.Y-0.7)<0.005, "Placement follows changed worktop height")

local probe = services.NpcDirectorService:Clone()
probe.Name = "CounterPlacementTemporaryProbe"
probe.Source = probe.Source:gsub("return NpcDirectorService%s*$", "return placeProductOnCounter")
probe.Parent = services
local place = require(probe)
local products = {}
local ok, err = pcall(function()
	local names = {"prod_bento_meal", "prod_water_bottle", "prod_cup_noodles", "prod_soda_can"}
	for index, x in {14.05, 15.15, 20.45, 21.55} do
		local model = assert(place(names[index], Vector3.new(x, 3.06, 37.35)))
		table.insert(products, model)
		local bottom = math.huge
		for _, p in model:GetDescendants() do
			if p:IsA("BasePart") and p.Transparency<0.99 and p.Size.Magnitude>0.04 then
				local cf, half = p.CFrame, p.Size/2
				local extentY = math.abs(cf.RightVector.Y)*half.X + math.abs(cf.UpVector.Y)*half.Y + math.abs(cf.LookVector.Y)*half.Z
				bottom = math.min(bottom, p.Position.Y-extentY)
				assert(p.Anchored and not p.CanCollide and p.CastShadow, "Product flags")
			end
		end
		local height = surface.Resolve(counter, Vector3.new(x,3.06,37.35)).Y
		assert(math.abs(bottom-height)<0.005, "Product floats or sinks: " .. names[index])
	end
end)
for _, product in products do product:Destroy() end
probe:Destroy()
assert(ok, tostring(err))
return {passed=true, products=4, lanes=2, oldHeight=requested.Y, actualHeight=actual.Y, heightChangeTracked=0.7}
