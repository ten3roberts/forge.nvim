local async = require("plenary.async")

---@class Provider
---@field init fun()|nil
---@field load_tasks fun(): Task[]

---Stores a list of task providers.
---
---A task provider is able to produce tasks from varying sources.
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
	if provider.init then
		provider.init()
	end
	table.insert(M.providers, provider)
end

---@param providers Provider[]|nil
function M.setup(providers)
	-- Always register library_provider first (for .stew.json persistence)
	M.register_provider(require("stew.provider.library_provider"))

	-- Register user-provided providers
	providers = providers or {}
	for _, provider in ipairs(providers) do
		M.register_provider(provider)
	end
end

---Load tasks from all providers
---@async
---@return Task[]
function M.load_tasks_async()
	local results = {}

	for _, provider in ipairs(M.providers) do
		local ok, tasks = pcall(provider.load_tasks)
		if ok and tasks then
			vim.list_extend(results, tasks)
		end
	end

	return results
end

---Load tasks synchronously (wraps async version)
---@return Task[]
function M.load_tasks()
	local tasks = {}
	local done = false

	async.run(function()
		tasks = M.load_tasks_async()
	end, function()
		done = true
	end)

	-- Wait for completion (with timeout)
	vim.wait(5000, function()
		return done
	end, 10)

	return tasks
end

return M
