--!strict
--[[
	Moon Mart — Shift Place Client Entry Point
	Waits for ReplicatedStorage.Shared replication, initializes i18n, and boots all Shift Controllers.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared", 15)
assert(Shared, "[ShiftClient] Timed out waiting for ReplicatedStorage.Shared")

local Bootstrapper = require(ReplicatedStorage.Shared.Bootstrapper)
local i18n = require(ReplicatedStorage.Shared.i18n)

local Controllers = script.Controllers
local CameraAndMovementController = require(Controllers.CameraAndMovementController)
local InputController = require(Controllers.InputController)
local CctvSpectatorController = require(Controllers.CctvSpectatorController)
local CutsceneController = require(Controllers.CutsceneController)
local RulebookUIController = require(Controllers.RulebookUIController)
local InteractableUIController = require(Controllers.InteractableUIController)
local TodoPaperUIController = require(Controllers.TodoPaperUIController)
local AtmosphereAudioController = require(Controllers.AtmosphereAudioController)
local EquipmentViewController = require(Controllers.EquipmentViewController)
local FreeTimeShopController = require(Controllers.FreeTimeShopController)
local TitleMenuController = require(Controllers.TitleMenuController)
local HideViewController = require(Controllers.HideViewController)
local PromptUIController = require(Controllers.PromptUIController)
local CashierPosController = require(Controllers.CashierPosController)
local PocketController = require(Controllers.PocketController)
local IndexSightingController = require(Controllers.IndexSightingController)
local CounterCheckoutController = require(Controllers.CounterCheckoutController)
local ThirdPersonPoseController = require(Controllers.ThirdPersonPoseController)
local TaskNoteController = require(Controllers.TaskNoteController)
local Day0Cutscene = require(Controllers.Day0Cutscene)
local Day1Tutorial = require(Controllers.Day1Tutorial)

i18n.SetLocale(i18n.DetectLocale())

Bootstrapper.Run("ShiftClient", {
	AtmosphereAudioController,
	CameraAndMovementController,
	CctvSpectatorController,
	CutsceneController,
	RulebookUIController,
	EquipmentViewController,
	FreeTimeShopController,
	InteractableUIController,
	TodoPaperUIController,
	TitleMenuController,
	InputController,
	HideViewController,
	PromptUIController,
	CashierPosController,
	PocketController,
	CounterCheckoutController,
	IndexSightingController,
	ThirdPersonPoseController,
	TaskNoteController,
	Day0Cutscene,
	Day1Tutorial,
})

game:GetService("Players").LocalPlayer:SetAttribute("ClientBooted", true)
