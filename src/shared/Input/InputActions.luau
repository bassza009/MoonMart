--!strict
--[[
	Moon Mart — PC + Mobile Input Action Registry
	Maps logical gameplay actions to PC KeyCodes and Mobile Touch HUD slots.
]]

local Types = require(script.Parent.Parent.Types)

type InputActionId = Types.InputActionId

export type InputActionBinding = {
	Id: InputActionId,
	LabelKey: string,
	KeyCodes: { Enum.KeyCode },
	MobileSlot: string,
	ShowWhenAlive: boolean,
	ShowInCctv: boolean,
}

local InputActions: { [InputActionId]: InputActionBinding } = {
	Interact = {
		Id = "Interact",
		LabelKey = "input.interact",
		KeyCodes = { Enum.KeyCode.E },
		MobileSlot = "PromptAuto",
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
	Sprint = {
		Id = "Sprint",
		LabelKey = "input.sprint",
		KeyCodes = { Enum.KeyCode.LeftShift },
		MobileSlot = "RightBottom1",
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
	Crouch = {
		Id = "Crouch",
		LabelKey = "input.crouch",
		KeyCodes = { Enum.KeyCode.C, Enum.KeyCode.LeftControl },
		MobileSlot = "RightBottom2",
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
	Flashlight = {
		Id = "Flashlight",
		LabelKey = "input.flashlight",
		KeyCodes = { Enum.KeyCode.F },
		MobileSlot = "RightMid1",
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
	ToggleGlasses = {
		Id = "ToggleGlasses",
		LabelKey = "input.glasses",
		KeyCodes = { Enum.KeyCode.V },
		MobileSlot = "RightTop1",
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
	Rulebook = {
		Id = "Rulebook",
		LabelKey = "input.rulebook",
		KeyCodes = { Enum.KeyCode.R, Enum.KeyCode.Tab },
		MobileSlot = "TopRight1",
		ShowWhenAlive = true,
		ShowInCctv = true,
	},
	ToggleTodo = {
		Id = "ToggleTodo",
		LabelKey = "input.todo",
		KeyCodes = { Enum.KeyCode.T },
		MobileSlot = "RightTop2",
		ShowWhenAlive = true,
		ShowInCctv = true,
	},
	DropItem = {
		Id = "DropItem",
		LabelKey = "input.drop_item",
		KeyCodes = { Enum.KeyCode.G },
		MobileSlot = "RightMid2",
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
	Slot1 = {
		Id = "Slot1",
		LabelKey = "input.slot_1",
		KeyCodes = { Enum.KeyCode.One },
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
	Slot2 = {
		Id = "Slot2",
		LabelKey = "input.slot_2",
		KeyCodes = { Enum.KeyCode.Two },
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
	ToggleMute = {
		Id = "ToggleMute",
		LabelKey = "input.toggle_mute",
		KeyCodes = { Enum.KeyCode.M },
		ShowWhenAlive = true,
		ShowInCctv = true,
	},
	QuickPing = {
		Id = "QuickPing",
		LabelKey = "input.quick_ping",
		KeyCodes = { Enum.KeyCode.Q },
		MobileSlot = "TopRight2",
		ShowWhenAlive = true,
		ShowInCctv = true,
	},
	CctvPrev = {
		Id = "CctvPrev",
		LabelKey = "input.cctv_prev",
		KeyCodes = { Enum.KeyCode.A, Enum.KeyCode.Left },
		MobileSlot = "CctvLeft",
		ShowWhenAlive = false,
		ShowInCctv = true,
	},
	CctvNext = {
		Id = "CctvNext",
		LabelKey = "input.cctv_next",
		KeyCodes = { Enum.KeyCode.D, Enum.KeyCode.Right },
		MobileSlot = "CctvRight",
		ShowWhenAlive = false,
		ShowInCctv = true,
	},
	CctvExit = {
		Id = "CctvExit",
		LabelKey = "input.cctv_exit",
		KeyCodes = { Enum.KeyCode.X, Enum.KeyCode.Escape },
		MobileSlot = "CctvBottom",
		ShowWhenAlive = false,
		ShowInCctv = true,
	},
	FreeMouse = {
		Id = "FreeMouse",
		LabelKey = "input.free_mouse",
		KeyCodes = { Enum.KeyCode.LeftAlt, Enum.KeyCode.RightAlt },
		ShowWhenAlive = true,
		ShowInCctv = false,
	},
}

return table.freeze(InputActions)
