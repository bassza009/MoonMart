--!nonstrict
-- Manual smoke: execute this file in the SERVER context of a disposable Studio Play session.
-- Uses the already-running services; never calls Init/Start or replaces their dependencies.
-- StepActiveNpcs also advances any existing NPCs by 0.1 s per case. No waits are introduced.
-- Returns 22 asset-model case results and readable failures; it does not prove encounter scheduling.
local report = { passed = false, expectedCases = 22, total = 0, passedCount = 0, failedCount = 0, cases = {}, failed = {} }
local director, config, templates, haunter
local setupOK, setupError = pcall(function()
	local run = game:GetService("RunService")
	assert(run:IsStudio() and run:IsRunning() and run:IsServer(), "Run in Studio Play, server context")
	local shared = assert(game:GetService("ReplicatedStorage"):FindFirstChild("Shared"), "Shared missing")
	local server = assert(game:GetService("ServerScriptService"):FindFirstChild("ShiftServer"), "ShiftServer missing")
	director = require(server.Services.NpcDirectorService)
	config = require(shared.Config.NpcsConfig)
	haunter = require(shared.ShiftHaunter)
	local assets = assert(game:GetService("ServerStorage"):FindFirstChild("AssetTemplates"), "AssetTemplates missing")
	templates = assert(assets:FindFirstChild("Npcs"), "Npcs templates missing")
end)
if not setupOK then
	table.insert(report.failed, "Setup: " .. tostring(setupError))
	report.failedCount = 1
	return report
end

local function changed(before, after)
	local delta = before:ToObjectSpace(after)
	local _, angle = delta:ToAxisAngle()
	return delta.Position.Magnitude > 0.0001 or math.abs(angle) > 0.0001
end

local function textured(mesh)
	if mesh.TextureID ~= "" then
		return true
	end
	local appearance = mesh:FindFirstChildWhichIsA("SurfaceAppearance")
	return appearance ~= nil and appearance.ColorMap ~= ""
end

local function runCase(name, check, cleanup)
	local result = { name = name, passed = false }
	local ok, err = xpcall(function()
		check(result)
	end, debug.traceback)
	local cleanOK, cleanError = pcall(cleanup)
	result.passed = ok and cleanOK
	if not ok then
		result.error = tostring(err)
	end
	if not cleanOK then
		result.error = (result.error or "") .. " Cleanup: " .. tostring(cleanError)
	end
	table.insert(report.cases, result)
	report.total += 1
	if result.passed then
		report.passedCount += 1
	else
		report.failedCount += 1
		table.insert(report.failed, name .. ": " .. (result.error or "Unknown failure"))
	end
end

local ids = {}
for id in pairs(config) do
	table.insert(ids, id)
end
table.sort(ids)
local bodyNames = { "Head", "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg" }
local motors = {
	RootJoint = { "HumanoidRootPart", "Torso" },
	LeftShoulder = { "Torso", "Left Arm" },
	RightShoulder = { "Torso", "Right Arm" },
	LeftHip = { "Torso", "Left Leg" },
	RightHip = { "Torso", "Right Leg" },
}

for index, id in ipairs(ids) do
	local existing = {}
	for runtimeId in pairs(director:GetActiveNpcs()) do
		existing[runtimeId] = true
	end
	local spawnedModel
	runCase(id, function(result)
		local definition = config[id]
		local template = assert(templates:FindFirstChild(definition.ModelTemplateName), "Imported template missing")
		assert(template:IsA("Model"), "Template is not a Model")
		local source = template:GetAttribute("CastSource")
		assert(source ~= nil and tostring(source) ~= "", "Imported CastSource missing")
		local rec = assert(director:SpawnNpc(id, CFrame.new(2000 + index * 12, 3, 2000)), "SpawnNpc returned nil")
		spawnedModel = assert(rec.Model, "SpawnNpc returned no model")
		assert(spawnedModel:GetAttribute("CastSource") == source, "Spawn lost CastSource; possible fallback model")
		assert(spawnedModel.PrimaryPart and spawnedModel.PrimaryPart.Name == "HumanoidRootPart", "Root primary part missing")
		local meshes = 0
		for _, descendant in ipairs(spawnedModel:GetDescendants()) do
			if descendant:IsA("MeshPart") then
				meshes += 1
			end
		end
		assert(meshes >= 6, "Expected at least six imported meshes")
		for _, name in ipairs(bodyNames) do
			local body = spawnedModel:FindFirstChild(name)
			assert(body and body:IsA("MeshPart"), "Imported body MeshPart missing: " .. name)
			assert(body.MeshId ~= "" and textured(body), "Body mesh or color texture missing: " .. name)
		end
		assert(rec.Joints, "Runtime did not bind the R6 joints")
		for name, parts in pairs(motors) do
			local motor = spawnedModel:FindFirstChild(name, true)
			assert(motor and motor:IsA("Motor6D"), "Motor6D missing: " .. name)
			assert(motor.Part0 == spawnedModel:FindFirstChild(parts[1]), name .. " has wrong Part0")
			assert(motor.Part1 == spawnedModel:FindFirstChild(parts[2]), name .. " has wrong Part1")
			assert(rec.Joints[name] == motor, "Runtime did not bind imported motor: " .. name)
		end
		local before = spawnedModel:GetPivot().Position
		local hipBefore = rec.Joints.LeftHip.C0
		local target = before + Vector3.new(20, 0, 0)
		director:SetRecordPath(rec, { target }, nil, nil)
		director:StepActiveNpcs(0.1)
		local after = spawnedModel:GetPivot().Position
		assert((after - before).Magnitude > 0.001, "StepActiveNpcs did not move model")
		assert((target - after).Magnitude < (target - before).Magnitude, "Model did not approach waypoint")
		assert(changed(hipBefore, rec.Joints.LeftHip.C0), "StepActiveNpcs did not animate hip C0")
		result.meshes = meshes
		result.castSource = source
		result.distanceMoved = (after - before).Magnitude
	end, function()
		-- Capture newly registered records even if SpawnNpc errors before returning its record.
		local created = {}
		for runtimeId, rec in pairs(director:GetActiveNpcs()) do
			if not existing[runtimeId] and rec.Definition.Id == id then
				table.insert(created, runtimeId)
			end
		end
		local errors = {}
		for _, runtimeId in ipairs(created) do
			local record = director:GetActiveNpcs()[runtimeId]
			local model = record and record.Model
			local ok, err = pcall(function()
				director:DespawnNpc(runtimeId)
				assert(director:GetActiveNpcs()[runtimeId] == nil, "Record retained after DespawnNpc")
			end)
			if not ok then
				table.insert(errors, tostring(err))
			end
			if model and model.Parent then
				model:Destroy()
				table.insert(errors, "DespawnNpc left its model alive; test removed it")
			end
		end
		if spawnedModel and spawnedModel.Parent then
			spawnedModel:Destroy()
			table.insert(errors, "DespawnNpc left its model alive; test removed it")
		end
		assert(#errors == 0, table.concat(errors, "; "))
	end)
end

local rig
runCase("ShiftHaunterMesh", function(result)
	rig = haunter.Create("NpcCastSmoke_Haunter")
	assert(rig.skin and #rig.skin == 29, "Create did not bind the 29-bone imported skin")
	local meshes, bones = 0, 0
	for _, descendant in ipairs(rig.model:GetDescendants()) do
		if descendant:IsA("MeshPart") then
			meshes += 1
			assert(descendant.MeshId ~= "" and textured(descendant), "Haunter mesh texture missing: " .. descendant.Name)
		elseif descendant:IsA("Bone") then
			bones += 1
		end
	end
	assert(meshes == 5 and bones == 29, "Expected five Haunter meshes and 29 bones")
	local jaw = assert(rig.model:FindFirstChild("Jaw", true), "Jaw bone missing")
	local hair = assert(rig.model:FindFirstChild("HairM2", true), "HairM2 bone missing")
	assert(jaw:IsA("Bone") and hair:IsA("Bone"), "Jaw/hair are not skin bones")
	local anchor = CFrame.new(2200, 3, 2000)
	haunter.Pose(rig, "IdleSeated", 0, anchor)
	local idleHair = hair.Transform
	haunter.Pose(rig, "IdleSeated", 0.6, anchor)
	assert(changed(idleHair, hair.Transform), "IdleSeated did not animate hair")
	local idleJaw, seatedHair = jaw.Transform, hair.Transform
	haunter.Pose(rig, "JumpScare", 0.53, anchor)
	assert(changed(idleJaw, jaw.Transform), "JumpScare did not change jaw from IdleSeated")
	assert(changed(seatedHair, hair.Transform), "JumpScare did not change hair from IdleSeated")
	result.meshes, result.bones = meshes, bones
end, function()
	if rig and rig.model then
		rig.model:Destroy()
	end
end)

if #ids ~= 21 or report.total ~= report.expectedCases then
	report.failedCount += 1
	table.insert(report.failed, string.format("Registry coverage: expected 21 NPCs + Haunter; got %d NPCs and %d cases", #ids, report.total))
end
report.passed = report.failedCount == 0
return report
