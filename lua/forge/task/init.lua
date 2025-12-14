---@alias TaskType "command" | "bundle" | "alias"

---@class Task
---@field name string
---@field type TaskType
---@field serialize fun(self: Task): table
---@field get_subtasks fun(self: Task): Task[]
---@field get_jobs fun(self: Task): Job[]
---@field start fun(self: Task, opts?: { old_job?: Job }): Job[]

local CommandTask = require("forge.task.command")

local M = {}

---Create a task from a definition table
---Dispatches to CommandTask or BundleTask based on type field
---Defaults to "command" for backwards compatibility
---@param o table
---@return Task
function M.create(o)
	local task_type = o.type or "command"

	if task_type == "command" then
		return CommandTask.create(o)
	elseif task_type == "bundle" then
		local BundleTask = require("forge.task.bundle")
		return BundleTask.create(o)
	elseif task_type == "alias" then
		local AliasTask = require("forge.task.alias")
		return AliasTask.create(o)
	else
		error("Unknown task type: " .. tostring(task_type))
	end
end

---Deserialize a task from persisted data
---@param o table
---@return Task
function M.deserialize(o)
	local task_type = o.type or "command"

	if task_type == "command" then
		return CommandTask.deserialize(o)
	elseif task_type == "bundle" then
		local BundleTask = require("forge.task.bundle")
		return BundleTask.deserialize(o)
	elseif task_type == "alias" then
		-- AliasTask is provider-only, not serialized
		error("AliasTask cannot be deserialized")
	else
		error("Unknown task type: " .. tostring(task_type))
	end
end

return M
