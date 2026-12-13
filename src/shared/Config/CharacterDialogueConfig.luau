--!strict
--[[
	Moon Mart — Character-Specific Dialogue Registry
	Maps every human customer, special visitor, and Thai prankster ghost to distinct
	i18n key pools across all counter & handover dialogue categories.

	API:
	  CharacterDialogueConfig.PickLine(npcId: string, category: string): string?
	  CharacterDialogueConfig.GetLines(npcId: string, category: string): { string }?
	  CharacterDialogueConfig.HasCategory(npcId: string, category: string): boolean
]]

export type DialogueCategory =
	"Checkout"
	| "Microwave"
	| "ProductRequest"
	| "ExactCash"
	| "Underpaid"
	| "ScannedDone"
	| "WrongChangeLow"
	| "WrongChangeHigh"
	| "DeliveryHandover"

type CategoryPool = { [string]: { string } }
type NpcDialogueMap = { [string]: CategoryPool }

local CATEGORIES: { DialogueCategory } = {
	"Checkout",
	"Microwave",
	"ProductRequest",
	"ExactCash",
	"Underpaid",
	"ScannedDone",
	"WrongChangeLow",
	"WrongChangeHigh",
	"DeliveryHandover",
}

local POOLS: NpcDialogueMap = {
	-- Normal People (6)
	Normal_OfficeWorker = {
		Checkout = {
			"dlg.office_worker.checkout_1",
			"dlg.office_worker.checkout_2",
		},
		Microwave = {
			"dlg.office_worker.microwave_1",
			"dlg.office_worker.microwave_2",
		},
		ProductRequest = {
			"dlg.office_worker.product_req_1",
			"dlg.office_worker.product_req_2",
		},
		ExactCash = {
			"dlg.office_worker.exact_cash_1",
			"dlg.office_worker.exact_cash_2",
		},
		Underpaid = {
			"dlg.office_worker.underpaid_1",
			"dlg.office_worker.underpaid_2",
		},
		ScannedDone = {
			"dlg.office_worker.scanned_done_1",
			"dlg.office_worker.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.office_worker.wrong_low_1",
			"dlg.office_worker.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.office_worker.wrong_high_1",
			"dlg.office_worker.wrong_high_2",
		},
	},

	Normal_CollegeStudent = {
		Checkout = {
			"dlg.college_student.checkout_1",
			"dlg.college_student.checkout_2",
		},
		Microwave = {
			"dlg.college_student.microwave_1",
			"dlg.college_student.microwave_2",
		},
		ProductRequest = {
			"dlg.college_student.product_req_1",
			"dlg.college_student.product_req_2",
		},
		ExactCash = {
			"dlg.college_student.exact_cash_1",
			"dlg.college_student.exact_cash_2",
		},
		Underpaid = {
			"dlg.college_student.underpaid_1",
			"dlg.college_student.underpaid_2",
		},
		ScannedDone = {
			"dlg.college_student.scanned_done_1",
			"dlg.college_student.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.college_student.wrong_low_1",
			"dlg.college_student.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.college_student.wrong_high_1",
			"dlg.college_student.wrong_high_2",
		},
	},

	Normal_TaxiDriver = {
		Checkout = {
			"dlg.taxi_driver.checkout_1",
			"dlg.taxi_driver.checkout_2",
		},
		Microwave = {
			"dlg.taxi_driver.microwave_1",
			"dlg.taxi_driver.microwave_2",
		},
		ProductRequest = {
			"dlg.taxi_driver.product_req_1",
			"dlg.taxi_driver.product_req_2",
		},
		ExactCash = {
			"dlg.taxi_driver.exact_cash_1",
			"dlg.taxi_driver.exact_cash_2",
		},
		Underpaid = {
			"dlg.taxi_driver.underpaid_1",
			"dlg.taxi_driver.underpaid_2",
		},
		ScannedDone = {
			"dlg.taxi_driver.scanned_done_1",
			"dlg.taxi_driver.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.taxi_driver.wrong_low_1",
			"dlg.taxi_driver.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.taxi_driver.wrong_high_1",
			"dlg.taxi_driver.wrong_high_2",
		},
	},

	Normal_NightTeen = {
		Checkout = {
			"dlg.night_teen.checkout_1",
			"dlg.night_teen.checkout_2",
		},
		Microwave = {
			"dlg.night_teen.microwave_1",
			"dlg.night_teen.microwave_2",
		},
		ProductRequest = {
			"dlg.night_teen.product_req_1",
			"dlg.night_teen.product_req_2",
		},
		ExactCash = {
			"dlg.night_teen.exact_cash_1",
			"dlg.night_teen.exact_cash_2",
		},
		Underpaid = {
			"dlg.night_teen.underpaid_1",
			"dlg.night_teen.underpaid_2",
		},
		ScannedDone = {
			"dlg.night_teen.scanned_done_1",
			"dlg.night_teen.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.night_teen.wrong_low_1",
			"dlg.night_teen.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.night_teen.wrong_high_1",
			"dlg.night_teen.wrong_high_2",
		},
	},

	Normal_Auntie = {
		Checkout = {
			"dlg.auntie.checkout_1",
			"dlg.auntie.checkout_2",
		},
		Microwave = {
			"dlg.auntie.microwave_1",
			"dlg.auntie.microwave_2",
		},
		ProductRequest = {
			"dlg.auntie.product_req_1",
			"dlg.auntie.product_req_2",
		},
		ExactCash = {
			"dlg.auntie.exact_cash_1",
			"dlg.auntie.exact_cash_2",
		},
		Underpaid = {
			"dlg.auntie.underpaid_1",
			"dlg.auntie.underpaid_2",
		},
		ScannedDone = {
			"dlg.auntie.scanned_done_1",
			"dlg.auntie.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.auntie.wrong_low_1",
			"dlg.auntie.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.auntie.wrong_high_1",
			"dlg.auntie.wrong_high_2",
		},
	},

	Normal_DeliveryRider = {
		Checkout = {
			"dlg.delivery_rider.checkout_1",
			"dlg.delivery_rider.checkout_2",
		},
		Microwave = {
			"dlg.delivery_rider.microwave_1",
			"dlg.delivery_rider.microwave_2",
		},
		ProductRequest = {
			"dlg.delivery_rider.product_req_1",
			"dlg.delivery_rider.product_req_2",
		},
		ExactCash = {
			"dlg.delivery_rider.exact_cash_1",
			"dlg.delivery_rider.exact_cash_2",
		},
		Underpaid = {
			"dlg.delivery_rider.underpaid_1",
			"dlg.delivery_rider.underpaid_2",
		},
		ScannedDone = {
			"dlg.delivery_rider.scanned_done_1",
			"dlg.delivery_rider.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.delivery_rider.wrong_low_1",
			"dlg.delivery_rider.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.delivery_rider.wrong_high_1",
			"dlg.delivery_rider.wrong_high_2",
		},
	},

	-- Special People (6)
	Special_Inspector = {
		Checkout = {
			"dlg.inspector.checkout_1",
			"dlg.inspector.checkout_2",
		},
		Microwave = {
			"dlg.inspector.microwave_1",
			"dlg.inspector.microwave_2",
		},
		ProductRequest = {
			"dlg.inspector.product_req_1",
			"dlg.inspector.product_req_2",
		},
		ExactCash = {
			"dlg.inspector.exact_cash_1",
			"dlg.inspector.exact_cash_2",
		},
		Underpaid = {
			"dlg.inspector.underpaid_1",
			"dlg.inspector.underpaid_2",
		},
		ScannedDone = {
			"dlg.inspector.scanned_done_1",
			"dlg.inspector.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.inspector.wrong_low_1",
			"dlg.inspector.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.inspector.wrong_high_1",
			"dlg.inspector.wrong_high_2",
		},
	},

	Special_Monk = {
		Checkout = {
			"dlg.monk.checkout_1",
			"dlg.monk.checkout_2",
		},
		Microwave = {
			"dlg.monk.microwave_1",
			"dlg.monk.microwave_2",
		},
		ProductRequest = {
			"dlg.monk.product_req_1",
			"dlg.monk.product_req_2",
		},
		ExactCash = {
			"dlg.monk.exact_cash_1",
			"dlg.monk.exact_cash_2",
		},
		Underpaid = {
			"dlg.monk.underpaid_1",
			"dlg.monk.underpaid_2",
		},
		ScannedDone = {
			"dlg.monk.scanned_done_1",
			"dlg.monk.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.monk.wrong_low_1",
			"dlg.monk.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.monk.wrong_high_1",
			"dlg.monk.wrong_high_2",
		},
	},

	Special_Manager = {
		Checkout = {
			"dlg.manager.checkout_1",
			"dlg.manager.checkout_2",
		},
		Microwave = {
			"dlg.manager.microwave_1",
			"dlg.manager.microwave_2",
		},
		ProductRequest = {
			"dlg.manager.product_req_1",
			"dlg.manager.product_req_2",
		},
		ExactCash = {
			"dlg.manager.exact_cash_1",
			"dlg.manager.exact_cash_2",
		},
		Underpaid = {
			"dlg.manager.underpaid_1",
			"dlg.manager.underpaid_2",
		},
		ScannedDone = {
			"dlg.manager.scanned_done_1",
			"dlg.manager.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.manager.wrong_low_1",
			"dlg.manager.wrong_low_2",
		},
		WrongChangeHigh = {
			"dlg.manager.wrong_high_1",
			"dlg.manager.wrong_high_2",
		},
	},

	Special_DeliveryDriver = {
		DeliveryHandover = {
			"dlg.delivery_driver.handover_1",
			"dlg.delivery_driver.handover_2",
			"dlg.delivery_driver.handover_3",
		},
		Checkout = {
			"dlg.delivery_driver.checkout_1",
		},
		Microwave = {
			"dlg.delivery_driver.microwave_1",
		},
		ProductRequest = {
			"dlg.delivery_driver.product_req_1",
		},
		ExactCash = {
			"dlg.delivery_driver.exact_cash_1",
		},
		Underpaid = {
			"dlg.delivery_driver.underpaid_1",
		},
		ScannedDone = {
			"dlg.delivery_driver.scanned_done_1",
		},
		WrongChangeLow = {
			"dlg.delivery_driver.wrong_low_1",
		},
		WrongChangeHigh = {
			"dlg.delivery_driver.wrong_high_1",
		},
	},

	Special_EveningClerk = {
		Checkout = {
			"dlg.evening_clerk.checkout_1",
		},
		Microwave = {
			"dlg.evening_clerk.microwave_1",
		},
		ProductRequest = {
			"dlg.evening_clerk.product_req_1",
		},
		ExactCash = {
			"dlg.evening_clerk.exact_cash_1",
		},
		Underpaid = {
			"dlg.evening_clerk.underpaid_1",
		},
		ScannedDone = {
			"dlg.evening_clerk.scanned_done_1",
		},
		WrongChangeLow = {
			"dlg.evening_clerk.wrong_low_1",
		},
		WrongChangeHigh = {
			"dlg.evening_clerk.wrong_high_1",
		},
	},

	Special_PatrolOfficer = {
		Checkout = {
			"dlg.patrol_officer.checkout_1",
			"dlg.patrol_officer.checkout_2",
		},
		Microwave = {
			"dlg.patrol_officer.microwave_1",
		},
		ProductRequest = {
			"dlg.patrol_officer.product_req_1",
		},
		ExactCash = {
			"dlg.patrol_officer.exact_cash_1",
		},
		Underpaid = {
			"dlg.patrol_officer.underpaid_1",
		},
		ScannedDone = {
			"dlg.patrol_officer.scanned_done_1",
		},
		WrongChangeLow = {
			"dlg.patrol_officer.wrong_low_1",
		},
		WrongChangeHigh = {
			"dlg.patrol_officer.wrong_high_1",
		},
	},

	-- 3 Thai Prankster Ghosts
	PrankGhost_GrannyCoin = {
		Checkout = {
			"dlg.prank_granny.checkout_1",
			"dlg.prank_granny.checkout_2",
		},
		Microwave = {
			"dlg.prank_granny.microwave_1",
		},
		ProductRequest = {
			"dlg.prank_granny.product_req_1",
		},
		ExactCash = {
			"dlg.prank_granny.exact_cash_1",
		},
		Underpaid = {
			"dlg.prank_granny.underpaid_1",
		},
		ScannedDone = {
			"dlg.prank_granny.scanned_done_1",
			"dlg.prank_granny.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.prank_granny.wrong_low_1",
		},
		WrongChangeHigh = {
			"dlg.prank_granny.wrong_high_1",
		},
	},

	PrankGhost_TrickKid = {
		Checkout = {
			"dlg.prank_kid.checkout_1",
			"dlg.prank_kid.checkout_2",
		},
		Microwave = {
			"dlg.prank_kid.microwave_1",
		},
		ProductRequest = {
			"dlg.prank_kid.product_req_1",
		},
		ExactCash = {
			"dlg.prank_kid.exact_cash_1",
		},
		Underpaid = {
			"dlg.prank_kid.underpaid_1",
		},
		ScannedDone = {
			"dlg.prank_kid.scanned_done_1",
			"dlg.prank_kid.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.prank_kid.wrong_low_1",
		},
		WrongChangeHigh = {
			"dlg.prank_kid.wrong_high_1",
		},
	},

	PrankGhost_ColdMealLady = {
		Checkout = {
			"dlg.prank_cold_lady.checkout_1",
			"dlg.prank_cold_lady.checkout_2",
		},
		Microwave = {
			"dlg.prank_cold_lady.microwave_1",
			"dlg.prank_cold_lady.microwave_2",
		},
		ProductRequest = {
			"dlg.prank_cold_lady.product_req_1",
		},
		ExactCash = {
			"dlg.prank_cold_lady.exact_cash_1",
		},
		Underpaid = {
			"dlg.prank_cold_lady.underpaid_1",
		},
		ScannedDone = {
			"dlg.prank_cold_lady.scanned_done_1",
			"dlg.prank_cold_lady.scanned_done_2",
		},
		WrongChangeLow = {
			"dlg.prank_cold_lady.wrong_low_1",
		},
		WrongChangeHigh = {
			"dlg.prank_cold_lady.wrong_high_1",
		},
	},
}

-- Deep freeze all lookup tables so runtime callers cannot mutate pools.
for _, npcPool in pairs(POOLS) do
	for _, lines in pairs(npcPool) do
		table.freeze(lines)
	end
	table.freeze(npcPool)
end
table.freeze(POOLS)
table.freeze(CATEGORIES)

local CharacterDialogueConfig = {}
CharacterDialogueConfig.Categories = CATEGORIES
CharacterDialogueConfig.Pools = POOLS

function CharacterDialogueConfig.GetLines(npcId: string, category: string): { string }?
	if type(npcId) ~= "string" or type(category) ~= "string" then
		return nil
	end
	local npcPool = POOLS[npcId]
	if not npcPool then
		return nil
	end
	local lines = npcPool[category]
	if not lines or #lines == 0 then
		return nil
	end
	return lines
end

function CharacterDialogueConfig.HasCategory(npcId: string, category: string): boolean
	return CharacterDialogueConfig.GetLines(npcId, category) ~= nil
end

function CharacterDialogueConfig.PickLine(npcId: string, category: string): string?
	local lines = CharacterDialogueConfig.GetLines(npcId, category)
	if not lines then
		return nil
	end
	if #lines == 1 then
		return lines[1]
	end
	return lines[math.random(1, #lines)]
end

return table.freeze(CharacterDialogueConfig)
