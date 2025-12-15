local async = require("plenary.async")
local util = require("forge.util")
local log = require("plenary.log").new({ plugin = "forge", level = "debug" })

--- Provider timeout in milliseconds
local PROVIDER_TIMEOUT_MS = 2000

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
---@field cached_tasks Task[] Last known tasks for sync access
---@field loading boolean Whether tasks are currently being loaded
local M = {
	providers = {},
	cached_tasks = {},
	loading = false,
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
	-- Always register library_provider first (for .forge.json persistence)
	M.register_provider(require("forge.provider.library_provider"))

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

---Deduplicate tasks by name (first occurrence wins - provider priority)
---@param tasks Task[]
---@return Task[]
local function dedupe_tasks(tasks)
	local seen = {}
	local result = {}

	for _, task in ipairs(tasks) do
		if not seen[task.name] then
			seen[task.name] = true
			table.insert(result, task)
		else
			log.debug("Skipping duplicate task '" .. task.name .. "' (already provided by earlier provider)")
		end
	end

	return result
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
				log.debug("Bundle '" .. task.name .. "' invalid: " .. table.concat(errors, ", "))
			end
		else
			table.insert(valid_tasks, task)
		end
	end

	return valid_tasks
end

---Load tasks from a single provider with timeout
---@async
---@param provider Provider
---@return Task[]
local function load_provider_tasks(provider)
	local name = provider_name(provider)
	log.debug("Querying provider: " .. name)

	local tasks = nil
	local timed_out = false

	-- Run provider with timeout
	local result = util.timeout(
		function()
			local ok, provider_tasks = pcall(provider.load_tasks)
			if ok and provider_tasks then
				return provider_tasks
			else
				local err = not ok and provider_tasks or "no tasks returned"
				util.log_error(string.format("Provider %s failed: %s", name, err))
				return {}
			end
		end,
		PROVIDER_TIMEOUT_MS,
		function()
			timed_out = true
			util.log_error(string.format("Provider %s timed out after %dms", name, PROVIDER_TIMEOUT_MS))
		end
	)

	tasks = result or {}

	if not timed_out and #tasks > 0 then
		log.debug("Provider " .. name .. " returned " .. #tasks .. " tasks")
	end

	-- Propagate provider icon to tasks
	if provider.icon then
		for _, task in ipairs(tasks) do
			task.icon = task.icon or provider.icon
		end
	end

	return tasks
end

---Load tasks from all providers in parallel with per-provider timeout
---@async
---@return Task[]
function M.load_tasks_async()
	log.debug("Loading tasks from " .. #M.providers .. " providers")

	-- Early return if no providers (async.util.join blocks on empty list)
	if #M.providers == 0 then
		M.cached_tasks = {}
		return {}
	end

	M.loading = true

	-- Store results per provider index to preserve order
	local provider_results = {}
	for i = 1, #M.providers do
		provider_results[i] = {}
	end

	-- Build list of async functions to run in parallel
	local futures = {}
	for i, provider in ipairs(M.providers) do
		table.insert(futures, function()
			local tasks = load_provider_tasks(provider)
			provider_results[i] = tasks
		end)
	end

	-- Run all providers in parallel
	async.util.join(futures)

	-- Merge results in provider order (first provider wins for duplicates)
	-- Also set provider name on each task
	local results = {}
	for i, provider in ipairs(M.providers) do
		for _, task in ipairs(provider_results[i]) do
			task.provider = provider.name
			table.insert(results, task)
		end
	end

	-- Dedupe by task name (first occurrence wins - provider priority)
	results = dedupe_tasks(results)

	-- Validate bundles against the full task list
	results = validate_bundles(results)

	-- Update cache
	M.cached_tasks = results
	M.loading = false

	log.debug("Total tasks loaded: " .. #results)
	return results
end

---Load tasks with callback (non-blocking)
---@param callback fun(tasks: Task[])
function M.load_tasks_with_callback(callback)
	async.void(function()
		local tasks = M.load_tasks_async()
		callback(tasks)
	end)()
end

---Get cached tasks (non-blocking, for command completion)
---Triggers async refresh in background if not already loading
---@return Task[]
function M.get_cached_tasks()
	-- Trigger async refresh in background
	if not M.loading then
		M.load_tasks_with_callback(function(_) end)
	end

	return M.cached_tasks
end
return M
