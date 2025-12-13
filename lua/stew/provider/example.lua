---@class ExampleProvider: Provider
local M = {}

function M.init()
	-- No initialization needed for example provider
end

function M.load_tasks()
	local Task = require("stew.task")
	return {
		Task.create({ name = "echo", command = { "echo", "Hello, World!" } }),
	}
end

return M
