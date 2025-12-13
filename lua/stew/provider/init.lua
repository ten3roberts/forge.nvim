---@class Provider
---@field init fun()
---@field load_tasks fun(): Task[]

---Stores a list of task providers.
---
---A task provider is able to produce tasks, from a varying sources.
---
---For instance:
--- - LibraryProvider: manually added tasks
--- - LSP: Provides tasks parsed from lsp runnables (like cargo)
--- - Justfile: Provides commands found in justfile
---@class ProviderRegistry
---@field providers Provider[]
local M = {
	providers = {},
}

---@param provider Provider
function M.register_provider(provider)
	provider.init()
	table.insert(M.providers, provider)
end

function M.setup(providers)
	for _, provider in ipairs(providers) do
		M.register_provider(provider)
	end
end

function M.load_tasks_async()
	local res = {}
	local futures = {}
	for _, provider in ipairs(M.providers) do
		local provider_tasks = provider.load_tasks()
	end
end

return M
