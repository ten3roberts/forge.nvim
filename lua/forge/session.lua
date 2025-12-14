---Session persistence module for forge.nvim
---Persists running tasks to disk for restoration across Neovim sessions
local async = require("plenary.async")
local util = require("forge.util")

local M = {}

---@class SessionConfig
---@field enabled boolean Enable save/restore (default true)
---@field restore_delay number Milliseconds before restore prompt on startup (default 1000)

---@class SessionTaskEntry
---@field provider string
---@field name string

---@class SessionState
---@field cwd string
---@field saved_at number
---@field tasks SessionTaskEntry[]

-- State
local save_timer = nil
local DEBOUNCE_MS = 1000
local writes_blocked = false

---Get the state directory path
---@return string
local function get_state_dir()
	return vim.fn.stdpath("state") .. "/forge/projects"
end

---Sanitize cwd for use as filename
---Replace / with -, invalid fs chars with %
---@param cwd string
---@return string
local function sanitize_cwd(cwd)
	-- Remove leading slash, replace remaining slashes with dashes
	local sanitized = cwd:gsub("^/", ""):gsub("/", "-")
	-- Replace invalid filesystem characters with %
	sanitized = sanitized:gsub("[<>:\"|?*\\]", "%%")
	return sanitized .. ".json"
end

---Get the state file path for current working directory
---@return string
local function get_state_file_path()
	local cwd = vim.fn.getcwd()
	return get_state_dir() .. "/" .. sanitize_cwd(cwd)
end

---Ensure state directory exists
---@async
local function ensure_state_dir()
	local dir = get_state_dir()
	if vim.fn.isdirectory(dir) == 0 then
		vim.fn.mkdir(dir, "p")
	end
end

---Read session state from disk
---@async
---@return SessionState|nil
local function read_state()
	local path = get_state_file_path()
	local data, err = util.read_file_async(path)
	if err or not data then
		return nil
	end

	local ok, state = pcall(vim.json.decode, data)
	if not ok or not state then
		return nil
	end

	return state
end

---Write session state to disk
---@async
---@param state SessionState
local function write_state(state)
	ensure_state_dir()
	local path = get_state_file_path()
	local data = vim.json.encode(state)
	util.write_file_async(path, data)
end

---Delete session state file
---@async
local function delete_state()
	local path = get_state_file_path()
	local uv = vim.loop
	uv.fs_unlink(path, function() end)
end

---Get running jobs that should be persisted (leaf tasks only, with provider)
---@return Job[]
local function get_persistable_jobs()
	local joblist = require("forge.job_list")
	local jobs = joblist.get_jobs()

	return vim.tbl_filter(function(job)
		-- Must be running
		if not job.running then
			return false
		end
		-- Must have a provider (not one-off)
		if not job.task.provider or job.task.provider == "" then
			return false
		end
		-- Skip bundle tasks (only persist leaves)
		if job.task.type == "bundle" then
			return false
		end
		return true
	end, jobs)
end

---Build session state from current running jobs
---@return SessionState
local function build_state()
	local jobs = get_persistable_jobs()
	local tasks = {}

	for _, job in ipairs(jobs) do
		table.insert(tasks, {
			provider = job.task.provider,
			name = job.task.name,
		})
	end

	return {
		cwd = vim.fn.getcwd(),
		saved_at = os.time(),
		tasks = tasks,
	}
end

---Perform the actual save operation
---@async
local function do_save()
	if writes_blocked then
		return
	end

	local state = build_state()

	if #state.tasks == 0 then
		-- No running tasks, delete state file
		delete_state()
	else
		write_state(state)
	end
end

---Schedule a debounced save
function M.schedule_save()
	if writes_blocked then
		return
	end

	if save_timer then
		save_timer:stop()
		if not save_timer:is_closing() then
			save_timer:close()
		end
	end

	save_timer = vim.defer_fn(function()
		async.run(do_save)
	end, DEBOUNCE_MS)
end

---Block writes (called on VimLeavePre)
function M.block_writes()
	writes_blocked = true
	if save_timer then
		save_timer:stop()
		if not save_timer:is_closing() then
			save_timer:close()
		end
		save_timer = nil
	end
end

---Clear session (delete state file)
function M.clear()
	async.run(delete_state)
end

---Resolve task entries to actual tasks
---@param entries SessionTaskEntry[]
---@param callback fun(resolved: Task[], missing: SessionTaskEntry[])
local function resolve_tasks(entries, callback)
	local provider = require("forge.provider")

	provider.load_tasks_with_callback(function(all_tasks)
		local resolved = {}
		local missing = {}

		for _, entry in ipairs(entries) do
			local found = false
			for _, task in ipairs(all_tasks) do
				if task.provider == entry.provider and task.name == entry.name then
					table.insert(resolved, task)
					found = true
					break
				end
			end
			if not found then
				table.insert(missing, entry)
			end
		end

		callback(resolved, missing)
	end)
end

---Show restore confirmation using snacks.nvim
---@param state SessionState
---@param on_restore fun(tasks: Task[])
local function show_restore_confirm(state, on_restore)
	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		-- Fallback to vim.ui.select
		vim.ui.select({ "Yes", "No", "Select" }, {
			prompt = "Restore " .. #state.tasks .. " tasks from last session?",
		}, function(choice)
			if choice == "Yes" then
				resolve_tasks(state.tasks, function(resolved, missing)
					for _, m in ipairs(missing) do
						vim.notify(
							"Forge: Failed to recover persistent task: " .. m.provider .. ":" .. m.name .. "\n\nRemoving",
							vim.log.levels.ERROR
						)
					end
					on_restore(resolved)
				end)
			elseif choice == "Select" then
				M.pick_restore(state, on_restore)
			end
			-- "No" or nil: do nothing, delete state
			async.run(delete_state)
		end)
		return
	end

	-- Build task list for display
	local task_lines = {}
	for _, t in ipairs(state.tasks) do
		table.insert(task_lines, "  " .. t.provider .. ":" .. t.name)
	end

	Snacks.notify.confirm({
		msg = "Restore " .. #state.tasks .. " tasks from last session?\n\n" .. table.concat(task_lines, "\n"),
		title = "Forge",
		actions = {
			yes = {
				key = "y",
				label = "Yes",
				action = function()
					resolve_tasks(state.tasks, function(resolved, missing)
						for _, m in ipairs(missing) do
							vim.notify(
								"Forge: Failed to recover persistent task: "
									.. m.provider
									.. ":"
									.. m.name
									.. "\n\nRemoving",
								vim.log.levels.ERROR
							)
						end
						on_restore(resolved)
					end)
				end,
			},
			no = {
				key = "n",
				label = "No",
				action = function()
					async.run(delete_state)
				end,
			},
			select = {
				key = "s",
				label = "Select",
				action = function()
					M.pick_restore(state, on_restore)
				end,
			},
		},
	})
end

---Show picker to select which tasks to restore
---@param state SessionState
---@param on_restore fun(tasks: Task[])
function M.pick_restore(state, on_restore)
	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		vim.notify("Forge: snacks.nvim required for task selection", vim.log.levels.ERROR)
		return
	end

	-- First resolve all tasks to show their actual info
	resolve_tasks(state.tasks, function(resolved, missing)
		-- Notify about missing tasks
		for _, m in ipairs(missing) do
			vim.notify(
				"Forge: Failed to recover persistent task: " .. m.provider .. ":" .. m.name .. "\n\nRemoving",
				vim.log.levels.ERROR
			)
		end

		if #resolved == 0 then
			vim.notify("Forge: No tasks available to restore", vim.log.levels.WARN)
			async.run(delete_state)
			return
		end

		-- Build picker items
		local items = {}
		for _, task in ipairs(resolved) do
			table.insert(items, {
				text = task.name,
				task = task,
			})
		end

		Snacks.picker.pick({
			source = "Restore Tasks",
			items = items,
			layout = {
				layout = {
					backdrop = false,
					width = 0.3,
					min_width = 40,
					height = 0.4,
					min_height = 12,
					box = "vertical",
					border = "rounded",
					title = "Select tasks to restore",
					title_pos = "center",
					{ win = "input", height = 1, border = "bottom" },
					{ win = "list", border = "none" },
				},
			},
			format = function(item, _)
				local ret = {}
				if item.task.icon then
					table.insert(ret, { item.task.icon .. " ", "Comment" })
				end
				table.insert(ret, { item.text })
				return ret
			end,
			confirm = function(picker)
				local selected = picker:selected({ fallback = true })
				picker:close()

				if #selected == 0 then
					async.run(delete_state)
					return
				end

				local tasks_to_restore = vim.tbl_map(function(item)
					return item.task
				end, selected)

				on_restore(tasks_to_restore)
				async.run(delete_state)
			end,
			win = {
				input = {
					keys = {
						["<C-a>"] = { "select_all", mode = { "i", "n" }, desc = "Select all" },
					},
				},
			},
		})
	end)
end

---Restore tasks (start them in background)
---@param tasks Task[]
local function do_restore(tasks)
	if #tasks == 0 then
		return
	end

	local names = {}
	for _, task in ipairs(tasks) do
		task:start()
		table.insert(names, task.name)
	end

	vim.notify("Forge: Restored " .. #tasks .. " tasks: " .. table.concat(names, ", "), vim.log.levels.INFO)
end

---Attempt to restore session (called on VimEnter with delay)
function M.try_restore()
	async.run(function()
		local state = read_state()
		if not state or not state.tasks or #state.tasks == 0 then
			return
		end

		-- Schedule on main thread
		vim.schedule(function()
			show_restore_confirm(state, do_restore)
		end)
	end)
end

---Manually trigger restore prompt
function M.restore_session()
	async.run(function()
		local state = read_state()
		if not state or not state.tasks or #state.tasks == 0 then
			vim.schedule(function()
				vim.notify("Forge: No session to restore", vim.log.levels.INFO)
			end)
			return
		end

		vim.schedule(function()
			show_restore_confirm(state, do_restore)
		end)
	end)
end

---Get session config with defaults
---@param config table|nil
---@return SessionConfig
function M.get_config(config)
	config = config or {}
	return {
		enabled = config.enabled ~= false,
		restore_delay = config.restore_delay or 1000,
	}
end

return M
