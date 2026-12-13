-- Contract tests for ServerScriptService.ShiftServer.Services.PropToolGuard.
return function(t)
	local CollectionService = game:GetService("CollectionService")
	local ServerScriptService = game:GetService("ServerScriptService")
	local PropToolGuard = require(ServerScriptService.ShiftServer.Services.PropToolGuard)
	local expect = t.expect

	-- Converts Tools into anchored-safe Models while preserving Name, PrimaryPart, Attributes, Tags, and children.
	t.test("Start converts existing and newly added workspace Tools into Models", function()
		local container = Instance.new("Folder")
		container.Name = "QA_PropToolGuard_Scratch"
		container.Parent = workspace

		local ok, err = pcall(function()
			local existingTool = Instance.new("Tool")
			existingTool.Name = "QA_TestFlashlightTool"
			existingTool:SetAttribute("EquipmentId", "Flashlight")
			CollectionService:AddTag(existingTool, "QA_ToolTag")
			local handle1 = Instance.new("Part")
			handle1.Name = "Handle"
			handle1.Anchored = true
			handle1.Parent = existingTool
			existingTool.Parent = container

			PropToolGuard.Start()

			local converted1 = container:FindFirstChild("QA_TestFlashlightTool")
			expect.truthy(converted1 ~= nil)
			expect.equal(converted1.ClassName, "Model")
			expect.equal(converted1:GetAttribute("WasPropTool"), true)
			expect.equal(converted1:GetAttribute("EquipmentId"), "Flashlight")
			expect.truthy(CollectionService:HasTag(converted1, "QA_ToolTag"))
			expect.equal((converted1 :: Model).PrimaryPart, handle1)
			expect.falsy(existingTool.Parent ~= nil)

			-- Also verify DescendantAdded converts Tools spawned after Start()
			local lateTool = Instance.new("Tool")
			lateTool.Name = "QA_LatePropTool"
			local handle2 = Instance.new("Part")
			handle2.Name = "Handle"
			handle2.Anchored = true
			handle2.Parent = lateTool
			lateTool.Parent = container

			task.wait(0.15)
			local converted2 = container:FindFirstChild("QA_LatePropTool")
			expect.truthy(converted2 ~= nil)
			expect.equal(converted2.ClassName, "Model")
			expect.equal(converted2:GetAttribute("WasPropTool"), true)
		end)

		if container.Parent then
			container:Destroy()
		end
		if not ok then
			error(err, 0)
		end
	end)
end
