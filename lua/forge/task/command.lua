local joblist = require("forge.job_list")

---@class CommandTask : Task
---@field name string
---@field shortname? string
---@field type "command"
---@field command string|string[]
---@field args? string[] additional arguments appended to command
---@field cwd? string
---@field env? table<string, string>
---@field terminal? TermConfig
---@field processors? string[]
---@field compiler? string compiler name for errorformat parsing (e.g. "cargo", "gcc")
---@field icon? string
local CommandTask = {}
CommandTask.__index = CommandTask

---@param o table
---@return CommandTask
function CommandTask.create(o)
	o.type = "command"
	return setmetatable(o, CommandTask)
end

---@return table
function CommandTask:serialize()
	return {
		type = self.type,
		name = self.name,
		shortname = self.shortname,
		command = self.command,
		args = self.args,
		cwd = self.cwd,
		env = self.env,
		terminal = self.terminal,
		processors = self.processors,
		compiler = self.compiler,
		icon = self.icon,
	}
end

---@param o table
---@return CommandTask
function CommandTask.deserialize(o)
	return CommandTask.create({
		name = o.name,
		shortname = o.shortname,
		command = o.command,
		args = o.args,
		cwd = o.cwd,
		env = o.env,
		terminal = o.terminal,
		processors = o.processors,
		compiler = o.compiler,
		icon = o.icon,
	})
end

---Creates a job from the task without starting it
---@return Job
function CommandTask:job()
	local job = require("forge.job")
	return job.create(self)
end

---Get subtasks (for polymorphic interface - returns self)
---@return CommandTask[]
function CommandTask:get_subtasks()
	return { self }
end

---Get jobs for this task
---@return Job[]
function CommandTask:get_jobs()
	return joblist.find_by_task(self.name)
end

---Start the task
---@param opts? { old_job?: Job }
---@return Job[]
function CommandTask:start(opts)
	opts = opts or {}
	local j = self:job()
	j:start(opts.old_job)
	return { j }
end

return CommandTask
