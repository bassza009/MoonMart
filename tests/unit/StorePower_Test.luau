-- Contract tests for ServerScriptService.ShiftServer.Services.StorePower.
return function(t)
	local ServerScriptService = game:GetService("ServerScriptService")
	local StorePower = require(ServerScriptService.ShiftServer.Services.StorePower)
	local expect = t.expect

	local function withRestoredPower(fn)
		StorePower.SetOutage(false)
		local ok, err = pcall(fn)
		StorePower.SetOutage(false)
		if not ok then
			error(err, 0)
		end
	end

	-- Power starts restored and StorePower.Now advances normally.
	t.test("Now advances when store power is on", function()
		withRestoredPower(function()
			expect.falsy(StorePower.IsOut())
			local t0 = StorePower.Now()
			task.wait(0.15)
			local t1 = StorePower.Now()
			expect.truthy(t1 > t0 + 0.08)
		end)
	end)

	-- SetOutage(true) updates IsOut, workspace attribute, and freezes StorePower.Now().
	t.test("SetOutage freezes StorePower.Now and sets StorePowerOut attribute", function()
		withRestoredPower(function()
			StorePower.SetOutage(true)
			expect.truthy(StorePower.IsOut())
			expect.equal(workspace:GetAttribute("StorePowerOut"), true)
			local frozen = StorePower.Now()
			task.wait(0.2)
			expect.near(StorePower.Now(), frozen, 1e-4)

			StorePower.SetOutage(false)
			expect.falsy(StorePower.IsOut())
			expect.equal(workspace:GetAttribute("StorePowerOut"), false)
		end)
	end)

	-- Delayed callbacks pause during an outage and complete once power is restored.
	t.test("StorePower.Delay pauses during outage and resumes on restore", function()
		withRestoredPower(function()
			local fired = false
			StorePower.Delay(0.25, function()
				fired = true
			end)
			task.wait(0.08)
			StorePower.SetOutage(true)
			task.wait(0.32)
			expect.falsy(fired)

			StorePower.SetOutage(false)
			task.wait(0.28)
			expect.truthy(fired)
		end)
	end)
end
