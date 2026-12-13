--!strict
--[[
	Moon Mart — The Index (docs/17 C)
	Every ghost, event, customer and ending the staff notebook can record, in page order. Text keys:
	index.<Id>.summary (the post-it), .story, .tip (how to survive; shown once it has been survived).
	Danger: 1 strike only, 2 strike + chase/lunge, 3 can kill. Enabled = false: defined but nothing spawns it yet,
	so it stays off the pages (and out of the category count).
	Photo: Model = ReplicatedStorage.IndexModels[Id] (IndexModels.luau), Haunter = Shared.ShiftHaunterMesh,
	Cctv = a CCTV still, Dawn = the dawn sky.
	The entry text was drafted from the docs and code and written straight into i18n (docs/17 E2).
]]

export type IndexCategory = "Ghosts" | "Events" | "Customers" | "Endings"

export type IndexEntry = {
	Id: string,
	Category: IndexCategory,
	NameKey: string,
	SummaryKey: string?,
	StoryKey: string?,
	TipKey: string?,
	Danger: number,
	RuleSlots: { number },
	Photo: "Model" | "Haunter" | "Cctv" | "Dawn",
	Enabled: boolean,
}

local IndexConfig = {}

IndexConfig.Categories = table.freeze({
	{ Id = "Ghosts" :: IndexCategory, TitleKey = "index.category_ghosts" },
	{ Id = "Events" :: IndexCategory, TitleKey = "index.category_events" },
	{ Id = "Customers" :: IndexCategory, TitleKey = "index.category_customers" },
	{ Id = "Endings" :: IndexCategory, TitleKey = "index.category_endings" },
})

local ENTRIES: { IndexEntry } = {
	{ Id = "Ghost_MimicCustomer", Category = "Ghosts", NameKey = "npc.ghost_mimic_customer.name", SummaryKey = "index.Ghost_MimicCustomer.summary", StoryKey = "index.Ghost_MimicCustomer.story", TipKey = "index.Ghost_MimicCustomer.tip", Danger = 2, RuleSlots = { 6 }, Photo = "Model", Enabled = true },
	{ Id = "Ghost_UnblinkingStare", Category = "Ghosts", NameKey = "npc.ghost_unblinking_stare.name", SummaryKey = "index.Ghost_UnblinkingStare.summary", StoryKey = "index.Ghost_UnblinkingStare.story", TipKey = "index.Ghost_UnblinkingStare.tip", Danger = 2, RuleSlots = { 10 }, Photo = "Model", Enabled = true },
	{ Id = "Ghost_StockroomStalker", Category = "Ghosts", NameKey = "npc.ghost_stockroom_stalker.name", SummaryKey = "index.Ghost_StockroomStalker.summary", StoryKey = "index.Ghost_StockroomStalker.story", TipKey = "index.Ghost_StockroomStalker.tip", Danger = 2, RuleSlots = { 13 }, Photo = "Model", Enabled = true },
	{ Id = "Ghost_BackdoorKnocker", Category = "Ghosts", NameKey = "npc.ghost_backdoor_knocker.name", SummaryKey = "index.Ghost_BackdoorKnocker.summary", StoryKey = "index.Ghost_BackdoorKnocker.story", TipKey = "index.Ghost_BackdoorKnocker.tip", Danger = 2, RuleSlots = { 5 }, Photo = "Model", Enabled = true },
	{ Id = "Ghost_RelicSeeker", Category = "Ghosts", NameKey = "npc.ghost_relic_seeker.name", SummaryKey = "index.Ghost_RelicSeeker.summary", StoryKey = "index.Ghost_RelicSeeker.story", TipKey = "index.Ghost_RelicSeeker.tip", Danger = 1, RuleSlots = { 5 }, Photo = "Model", Enabled = true },
	{ Id = "PrankGhost_GrannyCoin", Category = "Ghosts", NameKey = "npc.prank_ghost_granny_coin.name", SummaryKey = "index.PrankGhost_GrannyCoin.summary", StoryKey = "index.PrankGhost_GrannyCoin.story", TipKey = "index.PrankGhost_GrannyCoin.tip", Danger = 2, RuleSlots = { 3 }, Photo = "Model", Enabled = true },
	{ Id = "PrankGhost_TrickKid", Category = "Ghosts", NameKey = "npc.prank_ghost_trick_kid.name", SummaryKey = "index.PrankGhost_TrickKid.summary", StoryKey = "index.PrankGhost_TrickKid.story", TipKey = "index.PrankGhost_TrickKid.tip", Danger = 2, RuleSlots = { 3 }, Photo = "Model", Enabled = true },
	{ Id = "PrankGhost_ColdMealLady", Category = "Ghosts", NameKey = "npc.prank_ghost_cold_meal_lady.name", SummaryKey = "index.PrankGhost_ColdMealLady.summary", StoryKey = "index.PrankGhost_ColdMealLady.story", TipKey = "index.PrankGhost_ColdMealLady.tip", Danger = 2, RuleSlots = { 3, 12 }, Photo = "Model", Enabled = true },
	{ Id = "SpecialGhost_LensPhantom", Category = "Ghosts", NameKey = "npc.sghost_lens_phantom.name", SummaryKey = "index.SpecialGhost_LensPhantom.summary", StoryKey = "index.SpecialGhost_LensPhantom.story", TipKey = "index.SpecialGhost_LensPhantom.tip", Danger = 2, RuleSlots = {  }, Photo = "Model", Enabled = true },
	{ Id = "SpecialGhost_FreezerWraith", Category = "Ghosts", NameKey = "npc.sghost_freezer_wraith.name", SummaryKey = "index.SpecialGhost_FreezerWraith.summary", StoryKey = "index.SpecialGhost_FreezerWraith.story", TipKey = "index.SpecialGhost_FreezerWraith.tip", Danger = 2, RuleSlots = {  }, Photo = "Model", Enabled = true },
	{ Id = "SpecialGhost_AnomalousCorpse", Category = "Ghosts", NameKey = "npc.sghost_anomalous_corpse.name", SummaryKey = "index.SpecialGhost_AnomalousCorpse.summary", StoryKey = "index.SpecialGhost_AnomalousCorpse.story", TipKey = "index.SpecialGhost_AnomalousCorpse.tip", Danger = 2, RuleSlots = { 2 }, Photo = "Model", Enabled = true },
	{ Id = "SpecialGhost_FormerManager", Category = "Ghosts", NameKey = "npc.sghost_former_manager.name", SummaryKey = "index.SpecialGhost_FormerManager.summary", StoryKey = "index.SpecialGhost_FormerManager.story", TipKey = "index.SpecialGhost_FormerManager.tip", Danger = 2, RuleSlots = { 1 }, Photo = "Model", Enabled = true },
	{ Id = "ShiftHaunter", Category = "Ghosts", NameKey = "index.ShiftHaunter.name", SummaryKey = "index.ShiftHaunter.summary", StoryKey = "index.ShiftHaunter.story", TipKey = "index.ShiftHaunter.tip", Danger = 3, RuleSlots = { 9, 10 }, Photo = "Haunter", Enabled = true },
	{ Id = "BlueLightAnomaly", Category = "Events", NameKey = "event.blue_light.title", SummaryKey = "index.BlueLightAnomaly.summary", StoryKey = "index.BlueLightAnomaly.story", TipKey = "index.BlueLightAnomaly.tip", Danger = 2, RuleSlots = { 10 }, Photo = "Cctv", Enabled = true },
	{ Id = "RedLightStockRitual", Category = "Events", NameKey = "event.red_light.title", SummaryKey = "index.RedLightStockRitual.summary", StoryKey = "index.RedLightStockRitual.story", TipKey = "index.RedLightStockRitual.tip", Danger = 3, RuleSlots = { 10 }, Photo = "Cctv", Enabled = true },
	{ Id = "StockroomLureVoice", Category = "Events", NameKey = "event.stockroom_voice.title", SummaryKey = "index.StockroomLureVoice.summary", StoryKey = "index.StockroomLureVoice.story", TipKey = "index.StockroomLureVoice.tip", Danger = 2, RuleSlots = { 13 }, Photo = "Cctv", Enabled = false },
	{ Id = "SpillIncident", Category = "Events", NameKey = "event.spill_incident.title", SummaryKey = "index.SpillIncident.summary", StoryKey = "index.SpillIncident.story", TipKey = "index.SpillIncident.tip", Danger = 1, RuleSlots = { 2 }, Photo = "Cctv", Enabled = true },
	{ Id = "AnomalousTrashDrop", Category = "Events", NameKey = "event.anomalous_trash.title", SummaryKey = "index.AnomalousTrashDrop.summary", StoryKey = "index.AnomalousTrashDrop.story", TipKey = "index.AnomalousTrashDrop.tip", Danger = 1, RuleSlots = { 2, 11 }, Photo = "Cctv", Enabled = true },
	{ Id = "BackdoorDelivery", Category = "Events", NameKey = "event.backdoor_delivery.title", SummaryKey = "index.BackdoorDelivery.summary", StoryKey = "index.BackdoorDelivery.story", TipKey = "index.BackdoorDelivery.tip", Danger = 2, RuleSlots = { 5 }, Photo = "Cctv", Enabled = true },
	{ Id = "NameCallerCustomer", Category = "Events", NameKey = "event.name_caller.title", SummaryKey = "index.NameCallerCustomer.summary", StoryKey = "index.NameCallerCustomer.story", TipKey = "index.NameCallerCustomer.tip", Danger = 2, RuleSlots = { 6 }, Photo = "Cctv", Enabled = true },
	{ Id = "RestroomRequest", Category = "Events", NameKey = "event.restroom_request.title", SummaryKey = "index.RestroomRequest.summary", StoryKey = "index.RestroomRequest.story", TipKey = "index.RestroomRequest.tip", Danger = 1, RuleSlots = { 7 }, Photo = "Cctv", Enabled = true },
	{ Id = "PowerOutage", Category = "Events", NameKey = "event.power_outage.title", SummaryKey = "index.PowerOutage.summary", StoryKey = "index.PowerOutage.story", TipKey = "index.PowerOutage.tip", Danger = 1, RuleSlots = {  }, Photo = "Cctv", Enabled = true },
	{ Id = "CctvMandatoryPhantom", Category = "Events", NameKey = "event.cctv_phantom.title", SummaryKey = "index.CctvMandatoryPhantom.summary", StoryKey = "index.CctvMandatoryPhantom.story", TipKey = "index.CctvMandatoryPhantom.tip", Danger = 2, RuleSlots = {  }, Photo = "Cctv", Enabled = true },
	{ Id = "SpecialGhostIncursion", Category = "Events", NameKey = "event.special_ghost.title", SummaryKey = "index.SpecialGhostIncursion.summary", StoryKey = "index.SpecialGhostIncursion.story", TipKey = "index.SpecialGhostIncursion.tip", Danger = 2, RuleSlots = { 2 }, Photo = "Cctv", Enabled = true },
	{ Id = "ShelfPoltergeistDrop", Category = "Events", NameKey = "event.shelf_poltergeist.title", SummaryKey = "index.ShelfPoltergeistDrop.summary", StoryKey = "index.ShelfPoltergeistDrop.story", TipKey = "index.ShelfPoltergeistDrop.tip", Danger = 1, RuleSlots = { 2, 8 }, Photo = "Cctv", Enabled = true },
	{ Id = "PhantomPhoneRing", Category = "Events", NameKey = "event.phantom_phone.title", SummaryKey = "index.PhantomPhoneRing.summary", StoryKey = "index.PhantomPhoneRing.story", TipKey = "index.PhantomPhoneRing.tip", Danger = 1, RuleSlots = { 6 }, Photo = "Cctv", Enabled = true },
	{ Id = "WindowWatcher", Category = "Events", NameKey = "event.window_watcher.title", SummaryKey = "index.WindowWatcher.summary", StoryKey = "index.WindowWatcher.story", TipKey = "index.WindowWatcher.tip", Danger = 1, RuleSlots = {  }, Photo = "Cctv", Enabled = true },
	{ Id = "FreezerDoorSurge", Category = "Events", NameKey = "event.freezer_surge.title", SummaryKey = "index.FreezerDoorSurge.summary", StoryKey = "index.FreezerDoorSurge.story", TipKey = "index.FreezerDoorSurge.tip", Danger = 2, RuleSlots = {  }, Photo = "Cctv", Enabled = true },
	{ Id = "Normal_OfficeWorker", Category = "Customers", NameKey = "npc.normal_office_worker.name", SummaryKey = "index.Normal_OfficeWorker.summary", StoryKey = "index.Normal_OfficeWorker.story", TipKey = "index.Normal_OfficeWorker.tip", Danger = 1, RuleSlots = { 3, 12 }, Photo = "Model", Enabled = true },
	{ Id = "Normal_CollegeStudent", Category = "Customers", NameKey = "npc.normal_college_student.name", SummaryKey = "index.Normal_CollegeStudent.summary", StoryKey = "index.Normal_CollegeStudent.story", TipKey = "index.Normal_CollegeStudent.tip", Danger = 1, RuleSlots = { 3, 12 }, Photo = "Model", Enabled = true },
	{ Id = "Normal_TaxiDriver", Category = "Customers", NameKey = "npc.normal_taxi_driver.name", SummaryKey = "index.Normal_TaxiDriver.summary", StoryKey = "index.Normal_TaxiDriver.story", TipKey = "index.Normal_TaxiDriver.tip", Danger = 1, RuleSlots = { 3, 12 }, Photo = "Model", Enabled = true },
	{ Id = "Normal_NightTeen", Category = "Customers", NameKey = "npc.normal_night_teen.name", SummaryKey = "index.Normal_NightTeen.summary", StoryKey = "index.Normal_NightTeen.story", TipKey = "index.Normal_NightTeen.tip", Danger = 1, RuleSlots = { 3, 7, 12 }, Photo = "Model", Enabled = true },
	{ Id = "Normal_Auntie", Category = "Customers", NameKey = "npc.normal_auntie.name", SummaryKey = "index.Normal_Auntie.summary", StoryKey = "index.Normal_Auntie.story", TipKey = "index.Normal_Auntie.tip", Danger = 1, RuleSlots = { 3, 12 }, Photo = "Model", Enabled = true },
	{ Id = "Normal_DeliveryRider", Category = "Customers", NameKey = "npc.normal_delivery_rider.name", SummaryKey = "index.Normal_DeliveryRider.summary", StoryKey = "index.Normal_DeliveryRider.story", TipKey = "index.Normal_DeliveryRider.tip", Danger = 1, RuleSlots = { 3, 12 }, Photo = "Model", Enabled = true },
	{ Id = "Special_EveningClerk", Category = "Customers", NameKey = "npc.special_evening_clerk.name", SummaryKey = "index.Special_EveningClerk.summary", StoryKey = "index.Special_EveningClerk.story", TipKey = "index.Special_EveningClerk.tip", Danger = 1, RuleSlots = {  }, Photo = "Model", Enabled = true },
	{ Id = "Special_Inspector", Category = "Customers", NameKey = "npc.special_inspector.name", SummaryKey = "index.Special_Inspector.summary", StoryKey = "index.Special_Inspector.story", TipKey = "index.Special_Inspector.tip", Danger = 1, RuleSlots = { 3, 9, 12 }, Photo = "Model", Enabled = true },
	{ Id = "Special_DeliveryDriver", Category = "Customers", NameKey = "npc.special_delivery_driver.name", SummaryKey = "index.Special_DeliveryDriver.summary", StoryKey = "index.Special_DeliveryDriver.story", TipKey = "index.Special_DeliveryDriver.tip", Danger = 1, RuleSlots = { 5 }, Photo = "Model", Enabled = true },
	{ Id = "Special_PatrolOfficer", Category = "Customers", NameKey = "npc.special_patrol_officer.name", SummaryKey = "index.Special_PatrolOfficer.summary", StoryKey = "index.Special_PatrolOfficer.story", TipKey = "index.Special_PatrolOfficer.tip", Danger = 1, RuleSlots = { 3, 9, 10, 12 }, Photo = "Model", Enabled = true },
	{ Id = "Special_Monk", Category = "Customers", NameKey = "npc.special_monk.name", SummaryKey = "index.Special_Monk.summary", StoryKey = "index.Special_Monk.story", TipKey = "index.Special_Monk.tip", Danger = 1, RuleSlots = { 5 }, Photo = "Model", Enabled = true },
	{ Id = "Special_Manager", Category = "Customers", NameKey = "npc.special_manager.name", SummaryKey = "index.Special_Manager.summary", StoryKey = "index.Special_Manager.story", TipKey = "index.Special_Manager.tip", Danger = 1, RuleSlots = { 5 }, Photo = "Model", Enabled = true },
	{ Id = "GoodShiftClear", Category = "Endings", NameKey = "ending.good.title", StoryKey = "ending.good.desc", Danger = 0, RuleSlots = {}, Photo = "Dawn", Enabled = true },
	{ Id = "BadAllEliminated", Category = "Endings", NameKey = "ending.bad.title", StoryKey = "ending.bad.desc", Danger = 0, RuleSlots = {}, Photo = "Dawn", Enabled = true },
	{ Id = "TrueTruthUncovered", Category = "Endings", NameKey = "ending.true.title", StoryKey = "ending.true.desc", Danger = 0, RuleSlots = {}, Photo = "Dawn", Enabled = true },
	{ Id = "SecretRule13Ending", Category = "Endings", NameKey = "ending.secret.title", StoryKey = "ending.secret.desc", Danger = 0, RuleSlots = {}, Photo = "Dawn", Enabled = true },
	{ Id = "SecretRelicPurified", Category = "Endings", NameKey = "ending.relic_purified.title", StoryKey = "ending.relic_purified.desc", Danger = 0, RuleSlots = {}, Photo = "Dawn", Enabled = true },
}

IndexConfig.Entries = table.freeze(ENTRIES)

local byId: { [string]: IndexEntry } = {}
for _, e in ipairs(ENTRIES) do
	byId[e.Id] = e
end
IndexConfig.ById = table.freeze(byId)

function IndexConfig.Get(id: string?): IndexEntry?
	if type(id) ~= "string" then
		return nil
	end
	return byId[id]
end

return table.freeze(IndexConfig)
