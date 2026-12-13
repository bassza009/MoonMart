--!strict
--[[
	Moon Mart — Shared Core Type Definitions
	Strict type contracts shared across Lobby Place, Shift Place, Server, and Client.
]]

export type LocaleCode = "th" | "en"

export type ControlHoldMode = "Hold" | "Toggle"

export type ShaderQuality = "Off" | "Medium" | "High"

export type HudLayoutDeviceProfile = "Touch" | "Desktop"

export type HudSlotTransform = {
	XScale: number,
	YScale: number,
	Scale: number,
}

export type CustomHudLayoutMap = {
	Touch: { [string]: HudSlotTransform },
	Desktop: { [string]: HudSlotTransform },
}

export type DifficultyMode = "Normal" | "Nightmare" | "Endless"

export type ShiftMode = "tutorial" | "shift"

export type ShiftPhase =
	"TitleMenu"
	| "WaitingForPlayers"
	| "PreShift"
	| "IntroOrTutorial"
	| "ActiveShift"
	| "ShiftEnded"
	| "ReturningToLobby"

export type NpcArchetype = "NormalPerson" | "SpecialPerson" | "NormalGhost" | "SpecialGhost"

export type RigType = "R6" | "Custom"

export type TellChannel =
	"Visual"
	| "CctvDiscrepancy"
	| "Dialogue"
	| "Item"
	| "EnvironmentAudio"

export type RuleCategory = "Passive" | "EventTriggered" | "EntitySpecific"

export type RuleSeverity = "PersonalStrike" | "StoreWideBreach"

export type StoreDutyId =
	"Cashier"
	| "SecurityUtilities"
	| "RestockStockroom"
	| "CleaningMaintenance"
	| "MicrowaveDrinks"
	| "BackdoorDelivery"
	| "AnomalousDisposal"

export type EndingId =
	"GoodShiftClear"
	| "BadAllEliminated"
	| "TrueTruthUncovered"
	| "SecretRule13Ending"
	| "SecretRelicPurified"

export type InputActionId =
	"Interact"
	| "Sprint"
	| "Crouch"
	| "Flashlight"
	| "ToggleGlasses"
	| "Rulebook"
	| "ToggleTodo"
	| "DropItem"
	| "Slot1"
	| "Slot2"
	| "ToggleMute"
	| "QuickPing"
	| "CctvPrev"
	| "CctvNext"
	| "CctvExit"
	| "FreeMouse"

export type LightMode = "Normal" | "Outage" | "Blue" | "Red"

export type RuleDefinition = {
	Id: string,
	SlotNumber: number,
	TitleKey: string,
	DescriptionKey: string,
	NightmareTwistKey: string?,
	Category: RuleCategory,
	Severity: RuleSeverity,
	ActiveFromHour: number,
	RelatedDuty: StoreDutyId | "All",
}

export type NpcDefinition = {
	Id: string,
	NameKey: string,
	Archetype: NpcArchetype,
	RigType: RigType,
	ModelTemplateName: string,
	WalkSpeed: number,
	ChaseSpeed: number?,
	DefaultTellChannels: { TellChannel },
	RelatedRuleIds: { string },
}

export type DirectorEventDefinition = {
	Id: string,
	TitleKey: string,
	MinHour: number,
	DurationSeconds: number,
	CooldownSeconds: number,
	WeightByHour: { [number]: number },
	ConflictsWith: { string },
	AllowConflictInNightmare: boolean?,
	PlayerScaling: { [number]: number },
}

export type StoreDutyConfig = {
	Id: StoreDutyId,
	NameKey: string,
	PromptKey: string,
	TagName: string,
	BaseDurationSeconds: number,
	RewardWeight: number,
}

export type ShopItemDefinition = {
	Id: string,
	NameKey: string,
	DescriptionKey: string,
	Category: "StarterTool" | "Charm" | "CosmeticTitle",
	PriceMoonCoins: number,
	CarryWeight: number,
	UnlockOnly: boolean?, -- not for sale: given by the game (docs/17 C5 Index titles)
}

export type EndingDefinition = {
	Id: EndingId,
	TitleKey: string,
	DescriptionKey: string,
	BaseMoonCoins: number,
	BadgeId: number,
}

export type StrikeSnapshot = {
	UserId: number,
	Strikes: number,
	MaxStrikes: number,
	IsAlive: boolean,
	AwaitingBite: boolean?,
	IsCctvSpectator: boolean,
	LastRuleId: string?,
	ViolatedRules: { string }?,
	EliminatedAtSec: number?,
	EliminatedClock: string?,
}

export type PlayerShiftRecord = {
	UserId: number,
	DisplayName: string,
	Username: string,
	ViolatedRules: { string },
	Strikes: number,
	MaxStrikes: number,
	DurationSeconds: number,
	ClockReached: string,
	IsAlive: boolean,
}

export type PocketSlot = {
	Id: string,
	Count: number,
}

export type PlayerProfile = {
	SchemaVersion: number,
	HasCompletedTutorial: boolean,
	MoonCoins: number,
	OwnedItems: { [string]: boolean },
	EquippedLoadout: {
		StarterTool: string,
		CharmId: string?,
		CosmeticTitle: string,
	},
	Codex: {
		RulesDiscovered: { [string]: boolean },
		NpcsEncountered: { [string]: number },
		LoreNotes: { [string]: boolean },
	},
	EndingsUnlocked: { [string]: boolean },
	-- Schema v2 (docs/17): consumable stock, the pocket, the Index and Robux receipts
	Consumables: { [string]: number },
	PocketLoadout: { PocketSlot },
	InPocket: { PocketSlot }, -- the pocket of the shift in progress; back to stock on a crash
	Index: {
		Seen: { [string]: number },
		Survived: { [string]: number },
	},
	IndexRewardsPaid: { [string]: boolean },
	ProcessedReceipts: { string },
	GiftedStarterPocket: boolean,
	-- Schema v3 (docs/23): the Normal campaign day, the Endless unlock, the player's ครับ/ค่ะ and the new-tutorial badge
	NormalDay: number, -- the next Normal day to play (starts at 1, independent of tutorial)
	EndlessUnlocked: boolean,
	SpeechParticle: ("krub" | "ka")?,
	SeenTutorialV2: boolean,
	Stats: {
		ShiftsCleared: number,
		ShiftsFailed: number,
		TotalStrikes: number,
		DutiesCompleted: number,
		GhostsDetected: number,
		-- Schema v4 (docs/24 L): the leaderboard scores. Nights survived counts each cleared shift and each Endless
		-- night lived through; coins earned is lifetime (spending never lowers it).
		NightsSurvived: number,
		CoinsEarned: number,
	},
	Settings: {
		Locale: LocaleCode,
		ShaderQuality: ShaderQuality,
		LowDetail: boolean,
		BrightMode: boolean,
		ShadowsEnabled: boolean,
		CameraBob: boolean,
		ReduceFlashing: boolean,
		Fov: number,
		MasterVolume: number,
		AmbienceVolume: number,
		SfxVolume: number,
		Muted: boolean,
		Sensitivity: number,
		InvertY: boolean,
		SprintMode: ControlHoldMode,
		CrouchMode: ControlHoldMode,
		CrosshairEnabled: boolean,
		CustomHudLayout: CustomHudLayoutMap,
	},
}

export type TeleportPayload = {
	MatchId: string,
	Mode: ShiftMode,
	Difficulty: DifficultyMode,
	HostUserId: number,
	PartyUserIds: { number },
	PartySize: number,
	PreferredLocale: LocaleCode,
	IsDevMock: boolean?,
}

export type FreeTimeShopActionKind =
	"GetState"
	| "BuyMoonCoins"
	| "EquipStarterTool"
	| "SetPocketSlots"
	| "BuyRobux"

export type FreeTimeShopState = {
	MoonCoins: number,
	OwnedItems: { [string]: boolean },
	Consumables: { [string]: number },
	EquippedLoadout: {
		StarterTool: string,
		CharmId: string?,
		CosmeticTitle: string,
	},
	PocketSlots: { PocketSlot },
	MaxPocketSlots: number,
	ExtraSlotOwned: boolean,
	PreShiftRemaining: number?,
	IsPreShift: boolean?,
}

export type MonetizationProductReward = {
	Kind: "Consumable" | "Permanent" | "MoonCoins" | "StarterPack",
	ItemId: string,
	Count: number,
}

export type MonetizationGrantedPayload = {
	Kind: "Consumable" | "Permanent" | "GamePass" | "MoonCoins" | "StarterPack",
	ItemId: string,
	Count: number,
	ProductId: number?,
	GamePassId: number?,
}

export type ServiceRegistry = { [string]: any }

export type ServiceLifecycle = {
	Name: string,
	Init: ((self: any, registry: ServiceRegistry) -> ())?,
	Start: ((self: any) -> ())?,
}

return {}
