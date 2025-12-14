local log = require("plenary.log").new({ plugin = "forge", level = "debug" })

---@class BundleTask : Task
---@field name string
---@field shortname? string
---@field type "bundle"
---@field tasks string[] subtask names
---@field icon? string
local BundleTask = {}
BundleTask.__index = BundleTask

---@param o table
---@return BundleTask
function BundleTask.create(o)
	o.type = "bundle"
	o.tasks = o.tasks or {}
	return setmetatable(o, BundleTask)
end

---@return table
function BundleTask:serialize()
	return {
		type = self.type,
		name = self.name,
		shortname = self.shortname,
		tasks = self.tasks,
		icon = self.icon,
	}
end

---@param o table
---@return BundleTask
function BundleTask.deserialize(o)
	return BundleTask.create({
		name = o.name,
		shortname = o.shortname,
		tasks = o.tasks,
		icon = o.icon,
	})
end

---Get subtasks (resolved Task objects)
---Validates that all referenced tasks exist and none are bundles
---@return Task[]
function BundleTask:get_subtasks()
	local forge = require("forge")
	local subtasks = {}

	for _, name in ipairs(self.tasks) do
		local task = forge.find_task(name)
		if not task then
			error("Bundle '" .. self.name .. "': subtask not found: " .. name)
		end
		if task.type == "bundle" then
			error("Bundle '" .. self.name .. "': nested bundles not allowed: " .. name)
		end
		table.insert(subtasks, task)
	end

	return subtasks
end

---Get jobs for all subtasks
---@return Job[]
function BundleTask:get_jobs()
	local joblist = require("forge.job_list")
	local all_jobs = {}

	-- Use pcall since get_subtasks can error
	local ok, subtasks = pcall(self.get_subtasks, self)
	if not ok then
		log.debug("Bundle '" .. self.name .. "': failed to get subtasks: " .. tostring(subtasks))
		return {}
	end

	for _, task in ipairs(subtasks) do
		local jobs = joblist.find_by_task(task.name)
		vim.list_extend(all_jobs, jobs)
	end

	return all_jobs
end

---Start all subtasks
---@param opts? { old_job?: Job }
---@return Job[]
function BundleTask:start(opts)
	opts = opts or {}
	local subtasks = self:get_subtasks() -- validates first

	local jobs = {}
	for _, task in ipairs(subtasks) do
		local task_jobs = task:start()
		vim.list_extend(jobs, task_jobs)
	end

	return jobs
end

---Validate the bundle (check all subtasks exist and are not bundles)
---@return boolean ok
---@return string|nil error_message
function BundleTask:validate()
	local ok, err = pcall(self.get_subtasks, self)
	if not ok then
		return false, tostring(err)
	end
	return true, nil
end

return BundleTask
