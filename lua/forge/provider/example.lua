---@class ExampleProvider: Provider
local M = {
	name = "example",
	icon = "󰆍",
}

function M.init()
	-- No initialization needed for example provider
end

function M.load_tasks()
	local Task = require("forge.task")
	return {
		Task.create({ name = "echo", command = { "echo", "Hello, World!" } }),
	}
end

return M
