local async = require("plenary.async")
local util = require("forge.util")
local Task = require("forge.task")

local TASKS_FILE = ".forge.json"

---@class LibraryProvider : Provider
---@field tasks Task[]
local M = {
	name = "library",
	icon = "",
	tasks = {},
	_initialized = false,
}

---Parse tasks from JSON data
---@param data string|nil
---@return Task[]
local function parse_tasks(data)
	if not data then
		return {}
	end

	local ok, json = pcall(vim.json.decode, data)
	if not ok or not json then
		return {}
	end

	local tasks = {}
	for _, o in ipairs(json.tasks or {}) do
		local task = Task.deserialize(o)
		table.insert(tasks, task)
	end
	return tasks
end

-- Memoized task loader - automatically reloads when file changes
local load_tasks_memoized = util.memoize_file(TASKS_FILE, parse_tasks)

---@async
function M.persist_tasks()
	local t = {}
	for _, task in ipairs(M.tasks) do
		local json = task:serialize()
		table.insert(t, json)
	end

	local jsonString = vim.json.encode({ tasks = t })
	util.write_file_async(TASKS_FILE, jsonString)
end

---@async
function M.restore_tasks()
	-- Try memoized loader first (handles file watching)
	local tasks = load_tasks_memoized()

	if tasks and #tasks > 0 then
		M.tasks = tasks
		util.report(string.format("Loaded %d tasks from %s", #tasks, TASKS_FILE), vim.log.levels.DEBUG)
		return
	end

	-- Fallback: try direct read (file might not exist yet, or path resolution failed)
	local jsonString, _ = util.read_file_async(TASKS_FILE)
	if jsonString then
		M.tasks = parse_tasks(jsonString)

		-- Set up file watching for changes
		local realpath = vim.loop.fs_realpath(TASKS_FILE)
		if realpath then
			util.watch_file(realpath, function()
				-- Reload tasks when file changes externally
				async.run(function()
					local data, _ = util.read_file_async(realpath)
					if data then
						M.tasks = parse_tasks(data)
					end
				end)
				return true -- Keep watching
			end)
		end
	end
end

function M.init()
	if M._initialized then
		return
	end
	M._initialized = true

	async.run(function()
		M.restore_tasks()
	end)
end

function M.load_tasks()
	return M.tasks
end

---@param task Task
function M.add_task(task)
	table.insert(M.tasks, task)
	async.run(function()
		M.persist_tasks()
	end)
end

---@param task_name string
---@return boolean removed
function M.remove_task(task_name)
	for i, task in ipairs(M.tasks) do
		if task.name == task_name then
			table.remove(M.tasks, i)
			async.run(function()
				M.persist_tasks()
			end)
			return true
		end
	end
	return false
end

return M
