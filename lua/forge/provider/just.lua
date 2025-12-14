---@class JustProvider : Provider
---Provides tasks from Justfile recipes via `just --dump --dump-format json`
local M = {
	name = "just",
	icon = "󰙛",
}

local Task = require("forge.task")
local util = require("forge.util")
local log = require("plenary.log").new({ plugin = "forge", level = "debug" })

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
		log.debug("just: executable not found")
		return {}
	end

	local justfile, cwd = find_justfile()
	if not justfile or not cwd then
		log.debug("just: no justfile found (searched from " .. vim.fn.getcwd() .. ")")
		return {}
	end

	log.debug("just: found " .. justfile)

	-- Use async vim.system to avoid blocking
	local result = util.system_async({ "just", "--unstable", "--dump", "--dump-format", "json" }, { cwd = cwd })

	if result.code ~= 0 then
		log.debug("just: command failed (code " .. result.code .. "): " .. (result.stderr or ""))
		return {}
	end

	log.debug("just: got JSON output (" .. #(result.stdout or "") .. " bytes)")

	local recipes = parse_recipes(result.stdout)
	log.debug("just: parsed " .. #recipes .. " recipes")

	local tasks = {}

	for _, recipe in ipairs(recipes) do
		-- Skip private recipes (prefixed with _)
		if not recipe.private then
			table.insert(tasks, recipe_to_task(recipe, cwd))
		end
	end

	log.debug("just: returning " .. #tasks .. " tasks (after filtering private)")
	return tasks
end

return M
