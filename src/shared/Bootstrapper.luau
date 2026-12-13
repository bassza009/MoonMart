--!strict
--[[
	Moon Mart — Two-Phase Module Bootstrapper
	Registers modules, runs Init(registry) on all modules first, then Start() on all modules.
]]

local Types = require(script.Parent.Types)

type ServiceLifecycle = Types.ServiceLifecycle
type ServiceRegistry = Types.ServiceRegistry

local Bootstrapper = {}

function Bootstrapper.Run(contextName: string, modules: { ServiceLifecycle }): ServiceRegistry
	local registry: ServiceRegistry = {}

	-- Phase 0: Register all modules by Name
	for _, mod in ipairs(modules) do
		assert(type(mod.Name) == "string" and mod.Name ~= "", `[Bootstrapper:{contextName}] Module missing valid Name`)
		assert(registry[mod.Name] == nil, `[Bootstrapper:{contextName}] Duplicate module name '{mod.Name}'`)
		registry[mod.Name] = mod
	end

	-- Phase 1: Init (wire dependencies and create remotes/state)
	for _, mod in ipairs(modules) do
		if mod.Init ~= nil then
			local ok, err = pcall(function()
				(mod.Init :: (any, ServiceRegistry) -> ())(mod, registry)
			end)
			if not ok then
				error(`[Bootstrapper:{contextName}] Init failed for '{mod.Name}': {err}`)
			end
		end
	end

	-- Phase 2: Start (begin loops, listeners, and cross-service flows)
	for _, mod in ipairs(modules) do
		if mod.Start ~= nil then
			local ok, err = pcall(function()
				(mod.Start :: (any) -> ())(mod)
			end)
			if not ok then
				error(`[Bootstrapper:{contextName}] Start failed for '{mod.Name}': {err}`)
			end
		end
	end

	print(`[Bootstrapper:{contextName}] Booted {#modules} modules successfully.`)
	return registry
end

return Bootstrapper
