local joblist = require("forge.job_list")

---@class AliasTask : Task
---@field name string
---@field shortname? string
---@field type "alias"
---@field target string name of target CommandTask
---@field args? string[] additional arguments to append
---@field env? table<string, string> override/merge env
---@field processors? string[] override processors
---@field icon? string
local AliasTask = {}
AliasTask.__index = AliasTask

---@param o table
---@return AliasTask
function AliasTask.create(o)
	o.type = "alias"
	return setmetatable(o, AliasTask)
end

---Resolve target task and validate it's a CommandTask
---@return CommandTask
---@private
function AliasTask:_resolve_target()
	local forge = require("forge")
	local target = forge.find_task(self.target)

	if not target then
		error("Alias '" .. self.name .. "': target task not found: " .. self.target)
	end

	if target.type ~= "command" then
		error("Alias '" .. self.name .. "': target must be a command task, got: " .. target.type)
	end

	return target
end

---Create an ephemeral CommandTask with merged properties
---@return CommandTask
---@private
function AliasTask:_create_merged_task()
	local CommandTask = require("forge.task.command")
	local target = self:_resolve_target()

	-- Concatenate args: target args first, then alias args
	local merged_args = {}
	if target.args then
		vim.list_extend(merged_args, target.args)
	end
	if self.args then
		vim.list_extend(merged_args, self.args)
	end

	-- Merge env: target env as base, alias env overrides
	local merged_env = nil
	if target.env or self.env then
		merged_env = vim.tbl_extend("force", target.env or {}, self.env or {})
	end

	return CommandTask.create({
		name = self.name, -- use alias name for job tracking
		shortname = self.shortname or target.shortname,
		command = target.command,
		args = #merged_args > 0 and merged_args or nil,
		cwd = target.cwd,
		terminal = target.terminal,
		env = merged_env,
		processors = self.processors or target.processors,
		icon = self.icon or target.icon,
	})
end

---Get subtasks (returns resolved target for interface compatibility)
---@return CommandTask[]
function AliasTask:get_subtasks()
	local merged = self:_create_merged_task()
	return { merged }
end

---Get jobs for this alias (tracked by alias name)
---@return Job[]
function AliasTask:get_jobs()
	return joblist.find_by_task(self.name)
end

---Start the alias (creates and starts merged task)
---@param opts? { old_job?: Job }
---@return Job[]
function AliasTask:start(opts)
	opts = opts or {}
	local merged = self:_create_merged_task()
	local j = merged:job()
	j:start(opts.old_job)
	return { j }
end

return AliasTask
