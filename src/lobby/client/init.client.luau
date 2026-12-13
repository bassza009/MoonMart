--!strict
--[[
	Moon Mart — Lobby Place Client Entry Point
	Waits for ReplicatedStorage.Shared replication, initializes i18n, and boots Lobby Controllers.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared", 15)
assert(Shared, "[LobbyClient] Timed out waiting for ReplicatedStorage.Shared")

local Bootstrapper = require(ReplicatedStorage.Shared.Bootstrapper)
local i18n = require(ReplicatedStorage.Shared.i18n)

local Controllers = script.Controllers
local LobbyUIController = require(Controllers.LobbyUIController)
local LoadoutPreviewController = require(Controllers.LoadoutPreviewController)

i18n.SetLocale(i18n.DetectLocale())

Bootstrapper.Run("LobbyClient", {
	LobbyUIController,
	LoadoutPreviewController,
})
