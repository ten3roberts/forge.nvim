--- Frecency tracking for tasks
--- Stores last_use timestamp and use_count per task, scoped by working directory

local M = {}

---@class FrecencyEntry
---@field last_use number timestamp in ms
---@field use_count number

---@class FrecencyData
---@field tasks table<string, FrecencyEntry>

---@type FrecencyData|nil
local cache = nil

---@type string|nil
local cache_path = nil

---Escape scope string for filename
---@param scope string
---@return string
local function escape_scope(scope)
	return scope:gsub(" ", "%%"):gsub("\\", "%%"):gsub("/", "%%")
end

---Get cache file path for current working directory
---@return string
local function get_cache_path()
	if cache_path then
		return cache_path
	end

	local scope = vim.loop.fs_realpath(vim.fn.getcwd()) or vim.fn.getcwd()
	local dir = vim.fn.stdpath("state") .. "/forge"
	vim.fn.mkdir(dir, "p")
	cache_path = dir .. "/" .. escape_scope(scope) .. ".json"
	return cache_path
end

---Load frecency data from disk
---@return FrecencyData
local function load_data()
	if cache then
		return cache
	end

	local path = get_cache_path()
	local file = io.open(path, "r")
	if not file then
		cache = { tasks = {} }
		return cache
	end

	local content = file:read("*a")
	file:close()

	local ok, data = pcall(vim.json.decode, content)
	if ok and data and data.tasks then
		cache = data
	else
		cache = { tasks = {} }
	end

	return cache
end

---Save frecency data to disk
local function save_data()
	if not cache then
		return
	end

	local path = get_cache_path()
	local json = vim.json.encode(cache)

	local file = io.open(path, "w")
	if file then
		file:write(json)
		file:close()
	end
end

---Record a task usage
---@param task_name string
function M.record_use(task_name)
	local data = load_data()
	local entry = data.tasks[task_name] or { last_use = 0, use_count = 0 }

	entry.last_use = vim.loop.now()
	entry.use_count = entry.use_count + 1
	data.tasks[task_name] = entry

	-- Save asynchronously to not block
	vim.schedule(save_data)
end

---Get frecency entry for a task
---@param task_name string
---@return FrecencyEntry|nil
function M.get(task_name)
	local data = load_data()
	return data.tasks[task_name]
end

---Calculate frecency score for a task
---Higher score = more recent + more frequent
---@param task_name string
---@param now? number current timestamp (defaults to vim.loop.now())
---@return number
function M.score(task_name, now)
	now = now or vim.loop.now()
	local entry = M.get(task_name)

	if not entry then
		return 0
	end

	-- Recency component: decays over time
	-- 100000 points at time of use, decays by 1 point per second
	local recency = 0
	if entry.last_use > 0 then
		local age_seconds = (now - entry.last_use) / 1000
		recency = math.max(0, 100000 - age_seconds)
	end

	-- Frequency component: each use adds points
	-- Capped to prevent dominating recency
	local frequency = math.min(entry.use_count * 1000, 50000)

	return recency + frequency
end

---Clear all frecency data (for testing/reset)
function M.clear()
	cache = { tasks = {} }
	save_data()
end

---Invalidate cache (call when cwd changes)
function M.invalidate()
	cache = nil
	cache_path = nil
end

return M
