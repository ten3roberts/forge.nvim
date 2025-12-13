local M = {}

local provider = require("stew.provider")
local joblist = require("stew.job_list")
local Task = require("stew.task")

---@class StewConfig
---@field providers Provider[]
---@field terminal TermConfig
---@field keymaps boolean

---@type StewConfig
local default_config = {
	providers = {},
	terminal = {
		kind = "float",
		height = { 0.6, 40 },
		width = { 0.8, 120 },
		border = "rounded",
	},
	keymaps = true,
}

---@type StewConfig
local config = vim.deepcopy(default_config)

---@class TaskLibrary
---@field tasks Task[]
local TaskLibrary = {
	tasks = {},
}

-- Setup highlight groups
local function setup_highlights()
	-- Picker highlights
	vim.api.nvim_set_hl(0, "StewRunning", { fg = "#ff00ff", default = true }) -- magenta
	vim.api.nvim_set_hl(0, "StewSuccess", { fg = "#00ff00", default = true }) -- green
	vim.api.nvim_set_hl(0, "StewFailed", { fg = "#ff0000", default = true }) -- red

	-- Form highlights
	vim.api.nvim_set_hl(0, "StewFormLabel", { fg = "#888888", bold = true, default = true })
	vim.api.nvim_set_hl(0, "StewFormInput", { bg = "#1a1a1a", default = true })
	vim.api.nvim_set_hl(0, "StewFormButton", { fg = "#ffffff", bg = "#444444", bold = true, default = true })
	vim.api.nvim_set_hl(0, "StewFormButtonActive", { fg = "#000000", bg = "#88ff88", bold = true, default = true })
end

-- Setup user commands
local function setup_commands()
	vim.api.nvim_create_user_command("Stew", function(opts)
		local subcmd = opts.fargs[1]
		local arg = opts.fargs[2]

		if subcmd == "run" or subcmd == "tasks" then
			if arg then
				local task = M.find_task(arg)
				if task then
					M.run_task(task, { focus = true })
				else
					vim.notify("Stew: Task not found: " .. arg, vim.log.levels.ERROR)
				end
			else
				require("stew.picker").pick_tasks()
			end
		elseif subcmd == "jobs" then
			require("stew.picker").pick_jobs(arg)
		elseif subcmd == "stop" then
			if arg then
				joblist.stop_by_task(arg)
			else
				joblist.stop_all()
			end
		elseif subcmd == "new" then
			M.build_task()
		elseif subcmd == "edit" then
			if arg then
				local task = M.find_task(arg)
				if task then
					M.edit_task(task)
				else
					vim.notify("Stew: Task not found: " .. arg, vim.log.levels.ERROR)
				end
			else
				vim.notify("Stew: Task name required for edit", vim.log.levels.ERROR)
			end
		else
			-- Default: open task picker
			require("stew.picker").pick_tasks()
		end
	end, {
		nargs = "*",
		complete = function(arglead, cmdline, _)
			local parts = vim.split(cmdline, "%s+")
			local n = #parts

			-- Complete subcommands
			if n == 2 then
				local subcmds = { "run", "tasks", "jobs", "stop", "new", "edit" }
				return vim.tbl_filter(function(s)
					return s:find(arglead, 1, true) == 1
				end, subcmds)
			end

			-- Complete task names for run/stop/edit/jobs
			if n == 3 and (parts[2] == "run" or parts[2] == "stop" or parts[2] == "jobs" or parts[2] == "edit") then
				local tasks = M.load_tasks()
				local names = vim.tbl_map(function(t)
					return t.name
				end, tasks)
				return vim.tbl_filter(function(s)
					return s:find(arglead, 1, true) == 1
				end, names)
			end

			return {}
		end,
	})
end

-- Setup keymaps
local function setup_keymaps()
	if not config.keymaps then
		return
	end

	vim.keymap.set("n", "<leader>sr", function()
		require("stew.picker").pick_tasks()
	end, { desc = "Stew: Run/focus task" })

	vim.keymap.set("n", "<leader>ss", function()
		require("stew.picker").pick_jobs()
	end, { desc = "Stew: List jobs" })

	vim.keymap.set("n", "<leader>sx", function()
		joblist.stop_all()
		vim.notify("Stew: Stopped all jobs", vim.log.levels.INFO)
	end, { desc = "Stew: Stop all jobs" })

	vim.keymap.set("n", "<leader>sn", function()
		M.build_task()
	end, { desc = "Stew: New task" })
end

---Setup stew.nvim
---@param opts StewConfig|nil
function M.setup(opts)
	config = vim.tbl_deep_extend("force", default_config, opts or {})

	provider.setup(config.providers)
	setup_highlights()
	setup_commands()
	setup_keymaps()
end

---Get current configuration
---@return StewConfig
function M.get_config()
	return config
end

---Create and register a task
---@param task Task
---@return Task
function M.create_task(task)
	local new_task = Task.create(task)
	table.insert(TaskLibrary.tasks, new_task)
	return new_task
end

---Load tasks from all providers
---@return Task[]
function M.load_tasks()
	local tasks = vim.list_slice(TaskLibrary.tasks, 1, #TaskLibrary.tasks)
	local provider_tasks = provider.load_tasks()
	vim.list_extend(tasks, provider_tasks)
	return tasks
end

---Find a task by name
---@param name string
---@return Task|nil
function M.find_task(name)
	-- Search library tasks first
	for _, task in ipairs(TaskLibrary.tasks) do
		if task.name == name then
			return task
		end
	end

	-- Then search provider tasks
	local provider_tasks = provider.load_tasks()
	for _, task in ipairs(provider_tasks) do
		if task.name == name then
			return task
		end
	end

	return nil
end

---Run a task
---@param task Task|string
---@param opts? { stop_existing?: boolean, focus?: boolean }
---@return Job|nil
function M.run_task(task, opts)
	opts = opts or {}

	-- Resolve task if string
	if type(task) == "string" then
		local found = M.find_task(task)
		if not found then
			vim.notify("Stew: Task not found: " .. task, vim.log.levels.ERROR)
			return nil
		end
		task = found
	end

	-- Stop existing instances if requested
	local old_job = nil
	if opts.stop_existing then
		old_job = joblist.last_job_for_task(task.name)
		joblist.stop_by_task(task.name)
	end

	-- Create and start job
	local job = task:job()
	job:start(old_job)

	-- Focus terminal if requested
	if opts.focus then
		job:open_terminal(config.terminal)
	end

	return job
end

---List all running jobs
---@return Job[]
function M.list_jobs()
	return joblist.get_jobs()
end

---Stop a specific job
---@param job Job
function M.stop_job(job)
	job:stop()
end

---Stop all jobs for a task
---@param task_name string
function M.stop_task(task_name)
	joblist.stop_by_task(task_name)
end

---Stop all jobs
function M.stop_all()
	joblist.stop_all()
end

---Open task creation modal
function M.build_task()
	require("stew.ui.task_form").open({
		on_submit = function(task)
			require("stew.provider.library_provider").add_task(task)
		end,
	})
end

---Open task edit modal
---@param task Task
function M.edit_task(task)
	require("stew.ui.task_form").open({
		task = task,
		on_submit = function(updated)
			local lib = require("stew.provider.library_provider")
			lib.remove_task(task.name)
			lib.add_task(updated)
		end,
	})
end

return M
