---@class Task
---@field name string
---@field command string|string[]
local Task = {}
Task.__index = Task

---@param o Task
function Task.create(o)
	return setmetatable(o, Task)
end

local util = require("stew.util")
local job = require("stew.job")

function Task:serialize()
	return {
		name = self.name,
		command = self.command,
	}
end

function Task.deserialize(o)
	return Task.create(o)
end

---Creates a job from the task without starting it
---@return Job
function Task:job()
	return job.create(self)
end

return Task
