---@class ExampleProvider: Provider
local M = {}

function M.load_tasks()
	local Task = require("stew.task")
	return {
		Task.create({ name = "echo", command = { "echo", "Hello, World!" } }),
	}
end
