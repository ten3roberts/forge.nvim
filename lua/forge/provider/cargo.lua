---@class CargoProvider : Provider
---Provides static cargo tasks (clean, doc, etc.)
local M = {
	name = "cargo",
	icon = "󱘗",
}

local Task = require("forge.task")

---Find Cargo.toml by walking up from cwd
---@return string|nil path, string|nil dir
local function find_cargo_toml()
	local found = vim.fs.find("Cargo.toml", {
		upward = true,
		type = "file",
		path = vim.fn.getcwd(),
	})
	if #found > 0 then
		return found[1], vim.fs.dirname(found[1])
	end
	return nil, nil
end

function M.init()
	-- No initialization needed
end

---Load static cargo tasks
---@return Task[]
function M.load_tasks()
	-- Check if cargo is available
	if vim.fn.executable("cargo") == 0 then
		return {}
	end

	local _, cwd = find_cargo_toml()
	if not cwd then
		return {}
	end

	local tasks = {}

	table.insert(tasks, Task.create({
		name = "cargo clean",
		shortname = "clean",
		command = { "cargo", "clean" },
		cwd = cwd,
	}))

	table.insert(tasks, Task.create({
		name = "cargo doc",
		shortname = "doc",
		command = { "cargo", "doc", "--all-features", "--open" },
		cwd = cwd,
	}))

	table.insert(tasks, Task.create({
		name = "cargo upgrade",
		shortname = "upgrade",
		command = { "cargo", "upgrade" },
		cwd = cwd,
	}))

	return tasks
end

return M
