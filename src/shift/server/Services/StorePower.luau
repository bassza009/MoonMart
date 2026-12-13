--!strict
-- Register and meal timers count only the seconds for which the store has power.
local StorePower = {}

type Timer = { Due: number, Callback: () -> (), Thread: thread? }
local timers: { [Timer]: boolean } = {}
local outageStarted: number? = nil
local totalOutage = 0

function StorePower.IsOut(): boolean
	return outageStarted ~= nil
end

function StorePower.Now(): number
	return (outageStarted or os.clock()) - totalOutage
end

local function schedule(timer: Timer)
	timer.Thread = task.delay(math.max(0, timer.Due - StorePower.Now()), function()
		timers[timer] = nil
		timer.Callback()
	end)
end

function StorePower.Delay(seconds: number, callback: () -> ())
	local timer: Timer = { Due = StorePower.Now() + seconds, Callback = callback, Thread = nil }
	timers[timer] = true
	if not StorePower.IsOut() then
		schedule(timer)
	end
end

function StorePower.SetOutage(out: boolean)
	if out == StorePower.IsOut() then
		return
	end
	if out then
		outageStarted = os.clock()
		for timer in pairs(timers) do
			if timer.Thread then
				task.cancel(timer.Thread)
				timer.Thread = nil
			end
		end
	else
		totalOutage += os.clock() - (outageStarted :: number)
		outageStarted = nil
		for timer in pairs(timers) do
			schedule(timer)
		end
	end
	workspace:SetAttribute("StorePowerOut", out)
end

return StorePower
