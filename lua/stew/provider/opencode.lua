---@class OpencodeProvider : Provider
---Provides tasks from opencode sessions
local M = {
	name = "opencode",
	icon = "",
}

local Task = require("stew.task")
local util = require("stew.util")

-- Cache for sessions per cwd
local cache = {
	cwd = nil,
	sessions = nil,
	timestamp = 0,
}
local CACHE_TTL_MS = 5 * 60 * 1000 -- 5 minutes

---Log time taken for a section (debug only)
---@param name string
---@param fn fun(): any
---@return any
local function timed(name, fn)
	local start = vim.loop.now()
	local result = fn()
	util.debug(string.format("%s: %dms", name, vim.loop.now() - start))
	return result
end

---Truncate string to max length with ellipsis
---@param str string
---@param max_len number
---@return string
local function truncate(str, max_len)
	if #str <= max_len then
		return str
	end
	return str:sub(1, max_len - 1) .. "…"
end

-- Base task name constant
local BASE_TASK_NAME = "opencode"

---Convert opencode session to alias task
---@param session table
---@return Task
local function session_to_alias(session)
	local title = session.title
	if not title or title == "" then
		title = session.id
	end
	return Task.create({
		type = "alias",
		name = "opencode " .. truncate(title, 50),
		shortname = "opencode",
		target = BASE_TASK_NAME,
		args = { "-s", session.id },
	})
end

---Create the base opencode task
---@return Task
local function create_base_task()
	return Task.create({
		name = BASE_TASK_NAME,
		shortname = "opencode",
		command = { "opencode" },
		terminal = { kind = "tab" },
	})
end

function M.init()
	-- No initialization needed
end

---Fetch sessions from opencode CLI
---@return table[]|nil
local function fetch_sessions()
	return timed("opencode: fetch sessions", function()
		-- Use vim.system with :wait() for synchronous execution
		local result = vim.system({ "opencode", "session", "list", "--format", "json", "-n", "25" }, { text = true })
			:wait(5000)

		if result.code ~= 0 then
			util.debug("opencode: session list failed: " .. (result.stderr or ""))
			return nil
		end

		local ok, sessions = pcall(vim.json.decode, result.stdout or "")
		if not ok or not sessions then
			util.debug("opencode: failed to parse sessions JSON")
			return nil
		end

		return sessions
	end)
end

---Get sessions, using cache if valid
---@param cwd string
---@return table[]
local function get_sessions(cwd)
	local now = vim.loop.now()

	-- Check cache validity
	if cache.cwd == cwd and cache.sessions and (now - cache.timestamp) < CACHE_TTL_MS then
		util.debug("opencode: using cached sessions")
		return cache.sessions
	end

	-- Fetch fresh data
	local sessions = fetch_sessions()
	if sessions then
		cache.cwd = cwd
		cache.sessions = sessions
		cache.timestamp = now
		util.debug("opencode: cached " .. #sessions .. " sessions")
	end

	return sessions or {}
end

---Load tasks from opencode sessions
---@return Task[]
function M.load_tasks()
	util.debug("Fetching opencode sessions")

	-- Check if opencode is available
	if vim.fn.executable("opencode") == 0 then
		util.debug("opencode: executable not found")
		return {}
	end

	local cwd = vim.fn.getcwd()
	local sessions = get_sessions(cwd)

	local tasks = {}

	-- Add base task first (required for aliases to resolve)
	table.insert(tasks, create_base_task())

	local count = 0
	local max_sessions = 5

	-- Collect matching sessions
	local matching = {}
	for _, session in ipairs(sessions) do
		if session.directory == cwd and count < max_sessions then
			table.insert(matching, session)
			count = count + 1
		end
	end

	-- Add session aliases (reversed so most recent appears last)
	for i = #matching, 1, -1 do
		table.insert(tasks, session_to_alias(matching[i]))
	end

	-- Add "new" alias at the end (no args, just runs base opencode)
	table.insert(
		tasks,
		Task.create({
			type = "alias",
			name = "opencode new",
			shortname = "opencode",
			target = BASE_TASK_NAME,
		})
	)

	return tasks
end

return M
