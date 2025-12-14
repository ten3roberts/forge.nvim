local M = {}

local provider = require("stew.provider")
local joblist = require("stew.job_list")
local Task = require("stew.task")

---@class QuickfixConfig
---@field auto_open? boolean

---@class StewConfig
---@field providers Provider[]
---@field terminal TermConfig
---@field keymaps boolean
---@field default_processors? string[]
---@field processors? Processor[]
---@field quickfix? QuickfixConfig
---@field job_dispose_timeout? number seconds before completed jobs are disposed (default 300)
---@field term? StewTermConfig toggle terminal configuration

---@type StewConfig
local default_config = {
	providers = {
		require("stew.provider.just"),
		require("stew.provider.npm"),
		require("stew.provider.lsp.cargo"),
		require("stew.provider.opencode"),
	},
	terminal = {
		kind = "float",
		height = { 0.6, 40 },
		width = { 0.8, 120 },
		border = "rounded",
	},
	keymaps = true,
	default_processors = { "errorformat" },
	processors = {},
	quickfix = {
		auto_open = false,
	},
	job_dispose_timeout = 300, -- 5 minutes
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
	-- Picker highlights (link to existing semantic highlight groups)
	vim.api.nvim_set_hl(0, "StewRunning", { link = "DiagnosticSignHint", default = true })
	vim.api.nvim_set_hl(0, "StewSuccess", { link = "DiagnosticOk", default = true })
	vim.api.nvim_set_hl(0, "StewFailed", { link = "DiagnosticError", default = true })

	-- Lualine activity highlights
	vim.api.nvim_set_hl(0, "StewActive", { link = "DiagnosticOk", default = true })

	-- Form highlights
	vim.api.nvim_set_hl(0, "StewFormLabel", { link = "Comment", default = true })
	vim.api.nvim_set_hl(0, "StewFormInput", { link = "Normal", default = true })
	vim.api.nvim_set_hl(0, "StewFormButton", { link = "StatusLine", default = true })
	vim.api.nvim_set_hl(0, "StewFormButtonActive", { link = "PmenuSel", default = true })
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
			M.build_new()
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
		require("stew.picker").pick_tasks()
	end, { desc = "Stew: Run/focus task" })

	vim.keymap.set("n", "<leader>sx", function()
		joblist.stop_all()
		vim.notify("Stew: Stopped all jobs", vim.log.levels.INFO)
	end, { desc = "Stew: Stop all jobs" })

	vim.keymap.set("n", "<leader>sn", function()
		M.build_new()
	end, { desc = "Stew: New task/bundle" })
end

---Setup stew.nvim
---@param opts StewConfig|nil
function M.setup(opts)
	config = vim.tbl_deep_extend("force", default_config, opts or {})

	provider.setup(config.providers)

	-- Setup processors
	require("stew.processor").setup({
		defaults = config.default_processors,
		processors = config.processors,
	})

	setup_highlights()
	setup_commands()
	setup_keymaps()

	-- Setup term module
	local term = require("stew.term")
	term.setup(config.term)
	term.setup_command()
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

---Load tasks from all providers asynchronously
---@param callback fun(tasks: Task[])
function M.load_tasks_async(callback)
	local tasks = vim.list_slice(TaskLibrary.tasks, 1, #TaskLibrary.tasks)
	provider.load_tasks_with_callback(function(provider_tasks)
		vim.list_extend(tasks, provider_tasks)
		callback(tasks)
	end)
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
---@return Job[] started jobs
function M.run_task(task, opts)
	opts = opts or {}

	-- Resolve task if string
	if type(task) == "string" then
		local found = M.find_task(task)
		if not found then
			vim.notify("Stew: Task not found: " .. task, vim.log.levels.ERROR)
			return {}
		end
		task = found
	end

	-- Stop existing instances if requested (bundle-aware)
	local old_job = nil
	if opts.stop_existing then
		local old_jobs = task:get_jobs()
		old_job = old_jobs[#old_jobs] -- most recent
		for _, j in ipairs(old_jobs) do
			j:stop()
		end
	end

	-- Start task (returns Job[] for both command and bundle)
	local jobs = task:start({ old_job = old_job })

	-- Focus terminal if requested (focus the last job)
	if opts.focus and #jobs > 0 then
		jobs[#jobs]:open_terminal(config.terminal)
	end

	return jobs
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

---Open task creation modal (command task)
function M.build_task()
	require("stew.ui.task_form").open({
		on_submit = function(task)
			require("stew.provider.library_provider").add_task(task)
		end,
	})
end

---Open bundle creation modal
function M.build_bundle()
	require("stew.ui.bundle_form").open({
		on_submit = function(bundle)
			require("stew.provider.library_provider").add_task(bundle)
		end,
	})
end

---Prompt user to choose between creating a task or bundle
function M.build_new()
	vim.ui.select({ "Command Task", "Bundle" }, {
		prompt = "Create:",
	}, function(choice)
		if choice == "Command Task" then
			M.build_task()
		elseif choice == "Bundle" then
			M.build_bundle()
		end
	end)
end

---Open task edit modal
---@param task Task
function M.edit_task(task)
	if task.type == "bundle" then
		require("stew.ui.bundle_form").open({
			task = task,
			on_submit = function(updated)
				local lib = require("stew.provider.library_provider")
				lib.remove_task(task.name)
				lib.add_task(updated)
			end,
		})
	else
		require("stew.ui.task_form").open({
			task = task,
			on_submit = function(updated)
				local lib = require("stew.provider.library_provider")
				lib.remove_task(task.name)
				lib.add_task(updated)
			end,
		})
	end
end

-- Term API (toggle terminal)

---Toggle terminal by number
---@param nr? number Terminal number (default 0)
---@param opts? ToggleTermOpts
function M.toggle_term(nr, opts)
	require("stew.term").toggle(nr, opts)
end

---Hide terminal by number
---@param nr? number Terminal number (default 0)
function M.hide_term(nr)
	require("stew.term").hide(nr)
end

---Send command to terminal
---@param nr? number|string Terminal number (default 0), or command if string
---@param cmd? string Command to send
function M.send_to_term(nr, cmd)
	require("stew.term").send(nr, cmd)
end

return M
