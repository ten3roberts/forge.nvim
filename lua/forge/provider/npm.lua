---@class NpmProvider : Provider
---Provides tasks from package.json scripts with automatic package manager detection
local M = {
	name = "npm",
	icon = "󰎙",
}

local Task = require("forge.task")

---@alias PackageManager "bun" | "pnpm" | "yarn" | "npm"

---@class PackageJson
---@field name string|nil
---@field scripts table<string, string>|nil

---Lockfile to package manager mapping (priority order)
---@type { file: string, manager: PackageManager }[]
local LOCKFILES = {
	{ file = "bun.lockb", manager = "bun" },
	{ file = "bun.lock", manager = "bun" },
	{ file = "pnpm-lock.yaml", manager = "pnpm" },
	{ file = "yarn.lock", manager = "yarn" },
	{ file = "package-lock.json", manager = "npm" },
}

---Detect package manager by looking for lockfiles
---@param dir string
---@return PackageManager
local function detect_package_manager(dir)
	for _, lockfile in ipairs(LOCKFILES) do
		local path = dir .. "/" .. lockfile.file
		if vim.fn.filereadable(path) == 1 then
			return lockfile.manager
		end
	end
	-- Default to npm if no lockfile found
	return "npm"
end

---Find package.json by walking up from a directory
---@param start_dir string
---@return string|nil path, string|nil dir
local function find_package_json(start_dir)
	local found = vim.fs.find("package.json", {
		upward = true,
		type = "file",
		path = start_dir,
	})
	if #found > 0 then
		return found[1], vim.fs.dirname(found[1])
	end
	return nil, nil
end

---Get directories from open buffers that might have package.json
---@return string[] unique directories
local function get_buffer_directories()
	local dirs = {}
	local seen = {}

	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) then
			local name = vim.api.nvim_buf_get_name(buf)
			if name and name ~= "" then
				local dir = vim.fs.dirname(name)
				if dir and not seen[dir] then
					seen[dir] = true
					table.insert(dirs, dir)
				end
			end
		end
	end

	return dirs
end

---Discover all package.json files from cwd and open buffers
---@return table<string, string> map of directory to package.json path
local function discover_package_jsons()
	local packages = {}
	local cwd = vim.fn.getcwd()

	-- Start with cwd
	local pkg_path, pkg_dir = find_package_json(cwd)
	if pkg_path and pkg_dir then
		packages[pkg_dir] = pkg_path
	end

	-- Check directories from open buffers (for monorepo subpackages)
	for _, dir in ipairs(get_buffer_directories()) do
		-- Skip if we already have this directory or a parent
		local dominated = false
		for known_dir, _ in pairs(packages) do
			if dir == known_dir or vim.startswith(dir, known_dir .. "/") then
				dominated = true
				break
			end
		end

		if not dominated then
			local buf_pkg_path, buf_pkg_dir = find_package_json(dir)
			if buf_pkg_path and buf_pkg_dir and not packages[buf_pkg_dir] then
				packages[buf_pkg_dir] = buf_pkg_path
			end
		end
	end

	return packages
end

---Parse package.json and extract scripts
---@param path string
---@return PackageJson|nil
local function parse_package_json(path)
	local content = vim.fn.readfile(path)
	if #content == 0 then
		return nil
	end

	local json_str = table.concat(content, "\n")
	local ok, data = pcall(vim.json.decode, json_str)
	if not ok or not data then
		return nil
	end

	return data
end

---Convert script to task
---@param script_name string
---@param pkg_dir string
---@param pkg_name string|nil
---@param manager PackageManager
---@return Task
local function script_to_task(script_name, pkg_dir, pkg_name, manager)
	local cmd = { manager, "run", script_name }

	-- Build display name
	local name
	local current_cwd = vim.fn.getcwd()

	if pkg_dir == current_cwd then
		-- Root package
		name = string.format("%s run %s", manager, script_name)
	elseif pkg_name then
		-- Subpackage with name
		name = string.format("%s[%s] run %s", manager, pkg_name, script_name)
	else
		-- Subpackage without name, use relative path
		local relative = vim.fn.fnamemodify(pkg_dir, ":~:.")
		name = string.format("%s[%s] run %s", manager, relative, script_name)
	end

	return Task.create({
		name = name,
		shortname = script_name,
		command = cmd,
		cwd = pkg_dir,
	})
end

function M.init()
	-- No initialization needed
end

---Load tasks from all discovered package.json files
---@return Task[]
function M.load_tasks()
	local packages = discover_package_jsons()
	local tasks = {}

	for pkg_dir, pkg_path in pairs(packages) do
		local pkg = parse_package_json(pkg_path)
		if pkg and pkg.scripts then
			local manager = detect_package_manager(pkg_dir)

			-- Collect and sort script names for consistent ordering
			local script_names = {}
			for name, _ in pairs(pkg.scripts) do
				table.insert(script_names, name)
			end
			table.sort(script_names)

			for _, script_name in ipairs(script_names) do
				local task = script_to_task(script_name, pkg_dir, pkg.name, manager)
				table.insert(tasks, task)
			end
		end
	end

	return tasks
end

return M
