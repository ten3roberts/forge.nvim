---@class JustProvider : Provider
---Provides tasks from Justfile recipes via `just --dump --dump-format json`
local M = {
	name = "just",
	icon = "󰙛",
}

local Task = require("forge.task")
local util = require("forge.util")

---@class JustRecipe
---@field name string
---@field doc string|nil
---@field private boolean
---@field parameters table[]
---@field dependencies table[]

---Check if filename is a justfile (case-insensitive)
---@param name string
---@return boolean
local function is_justfile(name)
	local lower = name:lower()
	return lower == "justfile" or lower == ".justfile"
end

---Find justfile by walking up from cwd
---@return string|nil path, string|nil dir
local function find_justfile()
	local found = vim.fs.find(is_justfile, {
		upward = true,
		type = "file",
		path = vim.fn.getcwd(),
	})
	if #found > 0 then
		return found[1], vim.fs.dirname(found[1])
	end
	return nil, nil
end

---Parse JSON dump from just
---@param json_str string
---@return JustRecipe[]
local function parse_recipes(json_str)
	local ok, data = pcall(vim.json.decode, json_str)
	if not ok or not data or not data.recipes then
		return {}
	end

	local recipes = {}
	for name, recipe in pairs(data.recipes) do
		recipe.name = name
		table.insert(recipes, recipe)
	end

	-- Sort alphabetically
	table.sort(recipes, function(a, b)
		return a.name < b.name
	end)

	return recipes
end

---Convert recipe to task
---@param recipe JustRecipe
---@param cwd string
---@return Task
local function recipe_to_task(recipe, cwd)
	-- Build command - just recipe_name
	local cmd = { "just", recipe.name }

	-- Create descriptive name
	local name = "just " .. recipe.name

	-- Add subdir indicator if not in cwd
	local current_cwd = vim.fn.getcwd()
	if cwd ~= current_cwd then
		local relative = vim.fn.fnamemodify(cwd, ":~:.")
		name = string.format("just[%s] %s", relative, recipe.name)
	end

	return Task.create({
		name = name,
		shortname = recipe.name,
		command = cmd,
		cwd = cwd,
	})
end

function M.init()
	-- No initialization needed
end

---Load tasks from justfile
---@async
---@return Task[]
function M.load_tasks()
	-- Check if just is available
	if vim.fn.executable("just") == 0 then
		util.debug("just: executable not found")
		return {}
	end

	-- local justfile, cwd = util.timed("just: find justfile", function()
	local justfile, cwd = find_justfile()
	-- end)
	if not justfile or not cwd then
		util.debug(string.format("just: no justfile found (searched from %s)", vim.fn.getcwd()))
		return {}
	end

	util.debug(string.format("just: found %s", justfile))

	-- Use async vim.system to avoid blocking
	local result = util.system_async({ "just", "--unstable", "--dump", "--dump-format", "json" }, { cwd = cwd })

	if result.code ~= 0 then
		util.debug(string.format("just: command failed (code %d): %s", result.code, result.stderr or ""))
		return {}
	end

	util.debug(string.format("just: got JSON output (%d bytes)", #(result.stdout or "")))

	local recipes = util.timed("just: parse json", function()
		return parse_recipes(result.stdout)
	end)
	util.debug(string.format("just: parsed %d recipes", #recipes))

	local tasks = {}

	for _, recipe in ipairs(recipes) do
		-- Skip private recipes (prefixed with _)
		if not recipe.private then
			table.insert(tasks, recipe_to_task(recipe, cwd))
		end
	end

	util.debug(string.format("just: returning %d tasks (after filtering private)", #tasks))
	return tasks
end

return M
