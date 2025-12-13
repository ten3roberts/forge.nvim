local async = require("plenary.async")
local util = require("stew.util")

---@class Provider
---@field name string|nil
---@field icon string|nil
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

---Get provider name for logging
---@param provider Provider
---@return string
local function provider_name(provider)
	return provider.name or tostring(provider):gsub("table: ", "")
end

---Validate bundles against the full task list
---Removes invalid bundles and logs errors
---@param tasks Task[]
---@return Task[]
local function validate_bundles(tasks)
	-- Build lookup of all command tasks by name
	local command_tasks = {}
	for _, task in ipairs(tasks) do
		if task.type == "command" then
			command_tasks[task.name] = true
		end
	end

	-- Validate bundles
	local valid_tasks = {}
	for _, task in ipairs(tasks) do
		if task.type == "bundle" then
			local is_valid = true
			local errors = {}

			for _, subtask_name in ipairs(task.tasks or {}) do
				if not command_tasks[subtask_name] then
					is_valid = false
					table.insert(errors, "subtask not found: " .. subtask_name)
				end
			end

			if #(task.tasks or {}) == 0 then
				is_valid = false
				table.insert(errors, "bundle has no tasks")
			end

			if is_valid then
				table.insert(valid_tasks, task)
			else
				util.debug(string.format("Bundle '%s' invalid: %s", task.name, table.concat(errors, ", ")))
			end
		else
			table.insert(valid_tasks, task)
		end
	end

	return valid_tasks
end

---Load tasks from all providers in parallel
---@async
---@return Task[]
function M.load_tasks_async()
	local results = {}

	util.debug(string.format("Loading tasks from %d providers", #M.providers))

	-- Early return if no providers (async.util.join blocks on empty list)
	if #M.providers == 0 then
		return {}
	end

	-- Threshold for slow provider warning (ms)
	local SLOW_THRESHOLD_MS = 500

	-- Build list of async functions to run in parallel
	local futures = {}
	for _, provider in ipairs(M.providers) do
		local name = provider_name(provider)
		table.insert(futures, function()
			util.debug(string.format("  Querying provider: %s", name))
			local start_time = vim.loop.now()
			local ok, tasks = pcall(provider.load_tasks)
			local elapsed = vim.loop.now() - start_time

			-- Warn if provider took too long
			if elapsed > SLOW_THRESHOLD_MS then
				vim.notify(
					string.format("Stew: Provider '%s' took %.1fs to load", name, elapsed / 1000),
					vim.log.levels.WARN
				)
			end

			if ok and tasks then
				util.debug(string.format("  Provider %s returned %d tasks", name, #tasks))
				-- Propagate provider icon to tasks
				if provider.icon then
					for _, task in ipairs(tasks) do
						task.icon = task.icon or provider.icon
					end
				end
				vim.list_extend(results, tasks)
			else
				local err = not ok and tasks or "no tasks returned"
				util.debug(string.format("  Provider %s failed: %s", name, tostring(err)))
			end
		end)
	end

	-- Run all providers in parallel
	async.util.join(futures)

	-- Validate bundles against the full task list
	results = validate_bundles(results)

	util.debug(string.format("Total tasks loaded: %d", #results))
	return results
end

---Load tasks asynchronously with callback (non-blocking)
---@param callback fun(tasks: Task[])
function M.load_tasks_with_callback(callback)
	async.run(function()
		local tasks = M.load_tasks_async()
		callback(tasks)
	end)
end

---Load tasks synchronously (blocks with vim.wait)
---@return Task[]
function M.load_tasks()
	local tasks = {}
	local done = false

	M.load_tasks_with_callback(function(result)
		tasks = result
		done = true
	end)

	-- Wait for completion (with overall timeout)
	vim.wait(5000, function()
		return done
	end, 10)

	return tasks
end

return M
