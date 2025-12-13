---@class Task
---@field name string
---@field command string|string[]
---@field cwd? string
---@field env? table<string, string>
---@field terminal? TermConfig
local Task = {}
Task.__index = Task

---@param o Task
---@return Task
function Task.create(o)
	return setmetatable(o, Task)
end

local job = require("stew.job")

function Task:serialize()
	return {
		name = self.name,
		command = self.command,
		cwd = self.cwd,
		env = self.env,
		terminal = self.terminal,
	}
end

---@param o table
---@return Task
function Task.deserialize(o)
	return Task.create({
		name = o.name,
		command = o.command,
		cwd = o.cwd,
		env = o.env,
		terminal = o.terminal,
	})
end

---Creates a job from the task without starting it
---@return Job
function Task:job()
	return job.create(self)
end

return Task
