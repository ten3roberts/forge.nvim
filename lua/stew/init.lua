local M = {}

local TaskLibrary = {
	tasks = {},
}

local provider = require("stew.provider")

function M.setup()
	provider.setup()
end

local Task = require("stew.task")

---@param task Task
---@return Task
function M.create_task(task)
	local new_task = Task.create(task)

	table.insert(TaskLibrary.tasks, new_task)

	return new_task
end

---@async
function M.load_tasks()
	return provider.load_tasks_async()
end

--- Runs the provided task and adds it to the job list
---@param task Task|string
---@param stopExisting boolean if true, stops any existing occurences from the joblist (effectively restarting a singleton task)
function M.run_task(task, stopExisting, focus) end

function M.list_jobs() end

return M
