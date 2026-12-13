--!strict
-- Authored shift timetable, shared by the authoritative clock and its UI readouts.
local Policy = { CutoffMinutes = 350, DawnMinutes = 360, CapMinutes = 380 }

function Policy.CanSpawn(hour: number, progress: number): boolean
	return (hour + progress) * 60 < Policy.CutoffMinutes - 1e-8
end

function Policy.IsPendingCustomer(record: any): boolean
	return (record.EncounterType == "NormalCheckout" or record.EncounterType == "ProductRequest")
		and record.CheckoutCompleted ~= true and record.State ~= "Leaving"
end

function Policy.FormatClock(hour: number, progress: number): string
	local minutes = math.floor(math.clamp((hour + progress) * 60 + 1e-6, 0, Policy.CapMinutes))
	return string.format("%02d:%02d", math.floor(minutes / 60), minutes % 60)
end

return table.freeze(Policy)
