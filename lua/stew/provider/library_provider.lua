local uv = require("plenary.async")
local util = require("stew.util")
local Task = require("stew.task")

---@class LibraryProvider : Provider
---@field tasks Task[]
local M = {
	tasks = {},
}

function M.persist_tasks()
	local t = {}
	for _, task in ipairs(M.tasks) do
		local json = task:serialize()
		table.insert(t, json)
	end

	local jsonString = vim.json.encode({ tasks = t })

	util.write_file_async(".stew.json", jsonString)
end

function M.restore_tasks()
	local jsonString = util.read_file_async(".stew.json")
	if not jsonString then
		util.report_error("Failed to read file")
		return
	end

	local json = vim.json.decode(jsonString)
	if not json then
		util.report_error("Failed to read tasks file")
		return
	end

	M.tasks = {}
	local loadedTasks = {}
	for _, o in ipairs(json.tasks) do
		local task = Task.deserialize(o)
		table.insert(M.tasks, task)
		table.insert(loadedTasks, task.name)
	end

	util.report(string.format("Loaded tasks:\n%s", table.concat(loadedTasks, "\n")), vim.log.levels.INFO)
end

function M.init()
	uv.void(M.restore_tasks)
end

function M.load_tasks()
	return M.tasks
end

return M
