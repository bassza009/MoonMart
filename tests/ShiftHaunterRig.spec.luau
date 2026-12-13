-- A rotated, translated, oversized import with per-bone rest axes is representative
-- of Studio's FBX importer. Check both regular and camera-framed poses.
return function(haunter, data)
	local template = Instance.new("Model")
	local body = Instance.new("MeshPart")
	body.Name = "Skin"
	body.Anchored = true
	body.CFrame = CFrame.new(32, 40, -6) * CFrame.Angles(0.3, 1.1, 0)
	body.Parent = template
	local bones = {}
	for i, item in ipairs(data.bones) do
		local parent = bones[item.parent] or body
		local desired = body.CFrame * CFrame.new(Vector3.new(table.unpack(item.pos)) * 2.5) * CFrame.Angles(0.1*i, 0, 0.17*i)
		local bone = Instance.new("Bone")
		bone.Name = item.name
		bone.CFrame = (if parent:IsA("Bone") then parent.WorldCFrame else parent.CFrame):ToObjectSpace(desired)
		bone.Parent = parent
		bones[item.name] = bone
	end
	local rig = haunter.Create("TestHaunter", template)
	local actual = rig.model:FindFirstChild("Head", true)
	assert(actual and actual:IsA("Bone"), "game did not select imported skinned geometry")
	local function animated(bone)
		local parent = bone.Parent
		local prev = if parent:IsA("Bone") then animated(parent) else parent.CFrame
		return prev * bone.CFrame * bone.Transform
	end
	for _, sample in ipairs({{"IdleSeated",0.6},{"LungeBite",0.47}}) do
		local origin = CFrame.new(4,2,-8) * CFrame.Angles(0,0.7,0)
		haunter.Pose(rig, sample[1], sample[2], origin)
		for i, item in ipairs(data.bones) do
			local bone = rig.model:FindFirstChild(item.name, true)
			local expected = origin * rig.bones[i]
			assert((animated(bone).Position - expected.Position).Magnitude < 0.02, "incorrect skin joint " .. item.name)
		end
	end
	template:Destroy()
	rig.model:Destroy()
end
