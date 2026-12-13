-- Run in Studio Play/server; isolates clock state and stubs services without starting loops.
local services = game.ServerScriptService.ShiftServer.Services
local probe = services.ShiftStateService:Clone()
probe.Name = "ClosingClockTemporaryProbe"
probe.Source = probe.Source:gsub("return ShiftStateService%s*$", [[
broadcastState = function() end
function ShiftStateService.SetTestClock(hour, seconds, difficulty)
 resetClosing()
 currentHour, hourElapsedSeconds = hour, seconds
 currentPayload = {Mode="shift", Difficulty=difficulty or "Normal", PartySize=1}
 currentPhase, clockRunning = "ActiveShift", true
 shiftStartedClock, shiftEndedClock = os.clock(), 0
end
return ShiftStateService
]])
probe.Parent = services
local oldClosing = workspace:GetAttribute("ShiftClosing")
local oldCutoff = workspace:GetAttribute("NpcSpawningClosed")
local pacing = require(services.NightPacing)
local oldNight = pacing.GetNight()
local assertions = 0
local function check(value, message)
 assertions += 1
 assert(value, message)
end
local ok, failure = xpcall(function()
 local clock = require(probe)
 local pending, pendingBite, finishes, cleanup, nights, events, resets = 1, false, 0, 0, 0, 0, 0
 clock:Init({
  NpcDirectorService = {
   BeginClosing = function() cleanup += 1 end,
   GetPendingCheckoutCount = function() return pending end,
   OnEndlessNewNight = function() nights += 1 end,
  },
  StoreDutyService = {BeginClosing=function() end, OnEndlessNewNight=function() end},
  EventDirectorService = {ResetForNewShift=function() resets += 1 end, OnHourChanged=function() events += 1 end},
  RuleEngineService = {OnHourChanged=function() end},
  InventoryService = {ResetForNewShift=function() end},
  StrikeService = {HasPendingBites=function() return pendingBite end},
  EndingService = {EvaluateAndFinish=function(_, reason) check(reason=="DawnReached", "dawn reason"); finishes += 1 end},
 })
 clock.SetTestClock(5, 49 * 1.5)
 clock:AdvanceClock(1.49)
 check(workspace:GetAttribute("NpcSpawningClosed")==false, "05:49 remains open")
 clock:AdvanceClock(0.01)
 check(workspace:GetAttribute("NpcSpawningClosed")==true, "05:50 closes arrivals")
 check(not clock:IsClosing(), "danger remains before dawn")
 clock:AdvanceClock(15)
 check(clock:IsClosing(), "06:00 enters safe closing")
 check(clock:GetPhase()=="ActiveShift", "checkout remains active")
 check(clock:GetFormattedClock()=="06:00", "dawn clock")
 check(finishes==0 and cleanup==1 and resets==1, "pending order defers ending; cleanup once")
 clock:AdvanceClock(7.5)
 check(clock:GetFormattedClock()=="06:05", "closing advances")
 clock:AdvanceClock(900)
 check(clock:GetFormattedClock()=="06:20", "closing cap")
 check(clock:GetCurrentHour()==6 and math.abs(clock:GetHourProgress()-1/3)<1e-8, "clock remains capped")
 check(finishes==0 and cleanup==1, "waiting never fails or reruns cleanup")
 pending = 0
 pendingBite = true
 clock:AdvanceClock(1)
 check(finishes==0, "pre-dawn committed bite finishes first")
 pendingBite = false
 clock:AdvanceClock(1)
 check(finishes==1 and clock:GetPhase()=="ShiftEnded", "last payment finishes normal shift")
 clock:AdvanceClock(100)
 check(finishes==1, "ending is not repeated")
 clock.SetTestClock(5, 89, "Normal")
 clock:AdvanceClock(1)
 check(finishes==2 and clock:GetFormattedClock()=="06:00", "empty dawn ends immediately")
 pending = 2
 clock.SetTestClock(5, 89, "Endless")
 clock:AdvanceClock(1)
 check(nights==0 and clock:IsClosing(), "Endless also waits for checkout")
 clock:AdvanceClock(300)
 check(clock:GetFormattedClock()=="06:20" and nights==0, "Endless holds cap")
 pending = 0
 clock:AdvanceClock(1)
 check(nights==1 and finishes==2, "Endless rolls rather than ends")
 check(clock:GetCurrentHour()==0 and clock:GetHourProgress()==0, "new night starts at midnight")
 check(not clock:IsClosing() and workspace:GetAttribute("NpcSpawningClosed")==false, "new night opens spawns and danger")
 clock:AdvanceClock(1)
 check(nights==1, "rollover not repeated")
 clock.SetTestClock(6,30)
 clock:BeginClosing()
 clock:ReturnToTitleMenu()
 check(not clock:IsClosing() and workspace:GetAttribute("NpcSpawningClosed")==false, "title clears closing")
 check(clock:GetCurrentHour()==0, "title resets clock")
end, debug.traceback)
probe:Destroy()
workspace:SetAttribute("ShiftClosing", oldClosing)
workspace:SetAttribute("NpcSpawningClosed", oldCutoff)
pacing.SetNight(oldNight)
assert(ok, failure)
return {passed=true, assertions=assertions}
