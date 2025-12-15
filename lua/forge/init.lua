local M = {}

local provider = require("forge.provider")
local joblist = require("forge.job_list")
local Task = require("forge.task")
local util = require("forge.util")

---@class QuickfixConfig
---@field auto_open? boolean

---@class ForgePickerKeymaps
---@field restart? string|false Restart task (default: "<C-r>")
---@field stop? string|false Stop task (default: "<C-x>")
---@field jobs? string|false Show jobs for task (default: "<C-o>")
---@field edit? string|false Edit task (default: "<C-e>")
---@field preview? string|false Preview terminal (default: "<C-f>")
---@field background? string|false Run in background (default: "<C-s>")
---@field tab? string|false Run/focus in tab (default: "<C-t>")
---@field split? string|false Run/focus in split (default: "<C-v>")
---@field persist? string|false Save task to library (default: "<C-p>")

---@class ForgeJobsPickerKeymaps
---@field stop? string|false Stop job (default: "<C-x>")
---@field restart? string|false Restart job (default: "<C-r>")
---@field preview? string|false Preview terminal (default: "<C-f>")
---@field dismiss? string|false Dismiss completed job (default: "<C-d>")
---@field persist? string|false Save task to library (default: "<C-e>")
---@field save_bundle? string|false Save all running as bundle (default: "<C-b>")

---@class ForgeKeymaps
---@field tasks? string|string[]|false Open task picker (default: {"<leader>sr", "<leader>ss"})
---@field stop_all? string|string[]|false Stop all jobs (default: "<leader>sx")
---@field new? string|string[]|false Create new task/bundle (default: "<leader>sn")
---@field term? string|string[]|false Toggle terminal (default: "<leader>ht")
---@field picker? ForgePickerKeymaps Task picker keymaps
---@field jobs_picker? ForgeJobsPickerKeymaps Jobs picker keymaps

---@class ForgePersistenceConfig
---@field enabled? boolean Enable save/restore (default true)
---@field restore_delay? number Milliseconds before restore prompt on startup (default 1000)

---@class ForgeConfig
---@field providers Provider[]
---@field terminal TermConfig
---@field keymaps ForgeKeymaps|boolean|false Keymap configuration (default: true for defaults, false to disable)
---@field default_processors? string[]
---@field processors? Processor[]
---@field quickfix? QuickfixConfig
---@field job_dispose_timeout? number seconds before completed jobs are disposed (default 300)
---@field term? ForgeTermConfig toggle terminal configuration
---@field persistence? ForgePersistenceConfig session persistence configuration

---@type ForgePickerKeymaps
local default_picker_keymaps = {
	restart = "<C-r>",
	stop = "<C-x>",
	jobs = "<C-o>",
	edit = "<C-e>",
	preview = "<C-f>",
	background = "<C-s>",
	tab = "<C-t>",
	split = "<C-v>",
	persist = "<C-e>",
}

---@type ForgeJobsPickerKeymaps
local default_jobs_picker_keymaps = {
	stop = "<C-x>",
	restart = "<C-r>",
	preview = "<C-f>",
	dismiss = "<C-d>",
	persist = "<C-e>",
	save_bundle = "<C-b>",
}

---@type ForgeKeymaps
local default_keymaps = {
	tasks = { "<leader>sr", "<leader>ss" },
	stop_all = "<leader>sx",
	new = "<leader>sn",
	term = "<leader>ht",
	picker = default_picker_keymaps,
	jobs_picker = default_jobs_picker_keymaps,
}

---@type ForgeConfig
local default_config = {
	providers = {
		require("forge.provider.just"),
		require("forge.provider.npm"),
		require("forge.provider.lsp.cargo"),
		require("forge.provider.opencode"),
	},
	terminal = {
		kind = "float",
		height = { 0.6, 40 },
		width = { 0.8, 120 },
		border = "rounded",
	},
	keymaps = default_keymaps,
	default_processors = { "errorformat" },
	processors = {},
	quickfix = {
		auto_open = false,
	},
	job_dispose_timeout = 300, -- 5 minutes
	persistence = {
		enabled = true,
		restore_delay = 1000,
	},
}

---@type ForgeConfig
local config = vim.deepcopy(default_config)

-- Setup highlight groups
local function setup_highlights()
	-- Picker highlights (link to existing semantic highlight groups)
	vim.api.nvim_set_hl(0, "ForgeRunning", { link = "DiagnosticSignHint", default = true })
	vim.api.nvim_set_hl(0, "ForgeSuccess", { link = "DiagnosticOk", default = true })
	vim.api.nvim_set_hl(0, "ForgeFailed", { link = "DiagnosticError", default = true })

	-- Lualine activity highlights
	vim.api.nvim_set_hl(0, "ForgeActive", { link = "DiagnosticOk", default = true })

	-- Form highlights
	vim.api.nvim_set_hl(0, "ForgeFormLabel", { link = "Comment", default = true })
	vim.api.nvim_set_hl(0, "ForgeFormInput", { link = "Normal", default = true })
	vim.api.nvim_set_hl(0, "ForgeFormButton", { link = "StatusLine", default = true })
	vim.api.nvim_set_hl(0, "ForgeFormButtonActive", { link = "PmenuSel", default = true })
end

-- Setup session persistence
local function setup_persistence()
	local session = require("forge.session")
	local persistence_config = config.persistence or {}

	if persistence_config.enabled == false then
		return
	end

	-- Block writes on VimLeavePre (preserve state for crash recovery)
	vim.api.nvim_create_autocmd("VimLeavePre", {
		callback = function()
			session.block_writes()
		end,
	})

	-- Try to restore session on VimEnter (with delay)
	vim.api.nvim_create_autocmd("VimEnter", {
		callback = function()
			local delay = persistence_config.restore_delay or 1000
			vim.defer_fn(function()
				session.try_restore()
			end, delay)
		end,
	})
end

-- Setup user commands
local function setup_commands()
	vim.api.nvim_create_user_command("Forge", function(opts)
		local subcmd = opts.fargs[1]
		local arg = opts.fargs[2]

		if subcmd == "run" or subcmd == "tasks" then
			if arg then
				local task = M.find_task(arg)
				if task then
					M.run_task(task, { focus = true })
				else
					util.notify("Forge: Task not found: " .. arg, vim.log.levels.ERROR)
				end
			else
				require("forge.picker").pick_tasks()
			end
		elseif subcmd == "jobs" then
			require("forge.picker").pick_jobs(arg)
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
					util.notify("Forge: Task not found: " .. arg, vim.log.levels.ERROR)
				end
			else
				util.notify("Forge: Task name required for edit", vim.log.levels.ERROR)
			end
		elseif subcmd == "save-bundle" then
			if arg then
				local ok, err = M.save_running_as_bundle(arg)
				if ok then
					local task_names = M.get_running_task_names()
					util.notify(
						string.format("Forge: Saved %d running task(s) as bundle '%s'", #task_names, arg),
						vim.log.levels.INFO
					)
				else
					util.notify("Forge: " .. (err or "Failed to save bundle"), vim.log.levels.ERROR)
				end
			else
				M.save_running_as_bundle_ui()
			end
		elseif subcmd == "restore" then
			require("forge.session").restore_session()
		elseif subcmd == "clear-session" then
			require("forge.session").clear()
			util.notify("Forge: Session cleared", vim.log.levels.INFO)
		else
			-- Default: open task picker
			require("forge.picker").pick_tasks()
		end
	end, {
		nargs = "*",
		complete = function(arglead, cmdline, _)
			local parts = vim.split(cmdline, "%s+")
			local n = #parts

			-- Complete subcommands
			if n == 2 then
				local subcmds = { "run", "tasks", "jobs", "stop", "new", "edit", "save-bundle", "restore", "clear-session" }
				return vim.tbl_filter(function(s)
					return s:find(arglead, 1, true) == 1
				end, subcmds)
			end

			-- Complete task names for run/stop/edit/jobs
			-- Uses cached tasks to avoid blocking; triggers async refresh in background
			if n == 3 and (parts[2] == "run" or parts[2] == "stop" or parts[2] == "jobs" or parts[2] == "edit") then
				local tasks = provider.get_cached_tasks()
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

---Set keymap(s) for an action
---@param keys string|string[]|false
---@param action fun()
---@param desc string
local function set_keymap(keys, action, desc)
	if keys == false then
		return
	end

	-- Normalize to array
	if type(keys) == "string" then
		keys = { keys }
	end

	for _, key in ipairs(keys) do
		vim.keymap.set("n", key, action, { desc = desc })
	end
end

-- Setup keymaps
local function setup_keymaps()
	-- Handle keymaps = false (disable all)
	if config.keymaps == false then
		return
	end

	-- Handle keymaps = true (use defaults)
	local keymaps = config.keymaps
	if keymaps == true then
		keymaps = default_keymaps
	end

	-- Merge with defaults for partial overrides
	keymaps = vim.tbl_extend("keep", keymaps, default_keymaps)

	set_keymap(keymaps.tasks, function()
		require("forge.picker").pick_tasks()
	end, "Forge: Run/focus task")

	set_keymap(keymaps.stop_all, function()
		joblist.stop_all()
		util.notify("Forge: Stopped all jobs", vim.log.levels.INFO)
	end, "Forge: Stop all jobs")

	set_keymap(keymaps.new, function()
		M.build_new()
	end, "Forge: New task/bundle")

	set_keymap(keymaps.term, function()
		require("forge.term").toggle()
	end, "Forge: Toggle terminal")
end

---Setup forge.nvim
---@param opts ForgeConfig|nil
function M.setup(opts)
	config = vim.tbl_deep_extend("force", default_config, opts or {})

	provider.setup(config.providers)

	-- Setup processors
	require("forge.processor").setup({
		defaults = config.default_processors,
		processors = config.processors,
	})

	setup_highlights()
	setup_commands()
	setup_keymaps()
	setup_persistence()

	-- Setup term module
	local term = require("forge.term")
	term.setup(config.term)
	term.setup_command()
end

---Get current configuration
---@return ForgeConfig
function M.get_config()
	return config
end

---Get picker keymaps (resolved with defaults)
---@return ForgePickerKeymaps, ForgeJobsPickerKeymaps
function M.get_picker_keymaps()
	local keymaps = config.keymaps
	if keymaps == false then
		return {}, {}
	end
	if keymaps == true then
		keymaps = default_keymaps
	end

	local picker = vim.tbl_extend("keep", keymaps.picker or {}, default_picker_keymaps)
	local jobs_picker = vim.tbl_extend("keep", keymaps.jobs_picker or {}, default_jobs_picker_keymaps)

	return picker, jobs_picker
end

---Create and register a task
---@param task Task
---@return Task
function M.create_task(task)
	local new_task = Task.create(task)
	table.insert(TaskLibrary.tasks, new_task)
	return new_task
end

---Get cached tasks (non-blocking, for sync access like completion)
---Triggers async refresh in background
---@return Task[]
function M.get_cached_tasks()
	return provider.get_cached_tasks()
end

---Load tasks from all providers asynchronously
---@param callback fun(tasks: Task[])
function M.load_tasks_async(callback)
	provider.load_tasks_with_callback(function(tasks)
		callback(tasks)
	end)
end

---Find a task by name (uses cached tasks)
---@param name string
---@return Task|nil
function M.find_task(name)
	local tasks = provider.get_cached_tasks()
	for _, task in ipairs(tasks) do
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
			util.notify("Forge: Task not found: " .. task, vim.log.levels.ERROR)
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
	require("forge.ui.task_form").open({
		on_submit = function(task)
			require("forge.provider.library_provider").add_task(task)
		end,
	})
end

---Open bundle creation modal
function M.build_bundle()
	require("forge.ui.bundle_form").open({
		on_submit = function(bundle)
			require("forge.provider.library_provider").add_task(bundle)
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

---Get unique task names from currently running jobs
---@return string[] task_names
function M.get_running_task_names()
	local jobs = joblist.get_jobs()
	local seen = {}
	local task_names = {}

	for _, job in ipairs(jobs) do
		if job.running and not seen[job.task.name] then
			seen[job.task.name] = true
			table.insert(task_names, job.task.name)
		end
	end

	return task_names
end

---Save currently running tasks as a bundle
---@param bundle_name string
---@param opts? { task_names?: string[] } Optional: specific task names to include
---@return boolean success
---@return string|nil error_message
function M.save_running_as_bundle(bundle_name, opts)
	opts = opts or {}
	local task_names = opts.task_names or M.get_running_task_names()

	if #task_names == 0 then
		return false, "No running tasks to save"
	end

	if bundle_name == "" then
		return false, "Bundle name is required"
	end

	-- Check if bundle name already exists
	local lib = require("forge.provider.library_provider")
	if lib.has_task(bundle_name) then
		return false, "A task with name '" .. bundle_name .. "' already exists"
	end

	-- Only save non-provider tasks to the library (provider tasks are already available)
	for _, name in ipairs(task_names) do
		if not lib.has_task(name) then
			local task = M.find_task(name)
			-- Only save tasks without a provider (one-off/ad-hoc tasks)
			if task and (not task.provider or task.provider == "") then
				lib.save_task(task)
			end
		end
	end

	-- Create and save the bundle
	local bundle = Task.create({
		type = "bundle",
		name = bundle_name,
		tasks = task_names,
	})

	lib.add_task(bundle)
	return true, nil
end

---Open UI to save running tasks as a bundle
function M.save_running_as_bundle_ui()
	local task_names = M.get_running_task_names()

	if #task_names == 0 then
		util.notify("Forge: No running tasks to save as bundle", vim.log.levels.WARN)
		return
	end

	vim.ui.input({
		prompt = "Bundle name: ",
		default = "",
	}, function(name)
		if not name or name == "" then
			return
		end

		local ok, err = M.save_running_as_bundle(name)
		if ok then
			util.notify(
				string.format("Forge: Saved %d running task(s) as bundle '%s'", #task_names, name),
				vim.log.levels.INFO
			)
		else
			util.notify("Forge: " .. (err or "Failed to save bundle"), vim.log.levels.ERROR)
		end
	end)
end

---Open task edit modal
---@param task Task
function M.edit_task(task)
	if task.type == "bundle" then
		require("forge.ui.bundle_form").open({
			task = task,
			on_submit = function(updated)
				local lib = require("forge.provider.library_provider")
				lib.remove_task(task.name)
				lib.add_task(updated)
			end,
		})
	else
		require("forge.ui.task_form").open({
			task = task,
			on_submit = function(updated)
				local lib = require("forge.provider.library_provider")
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
	require("forge.term").toggle(nr, opts)
end

---Hide terminal by number
---@param nr? number Terminal number (default 0)
function M.hide_term(nr)
	require("forge.term").hide(nr)
end

---Send command to terminal
---@param nr? number|string Terminal number (default 0), or command if string
---@param cmd? string Command to send
function M.send_to_term(nr, cmd)
	require("forge.term").send(nr, cmd)
end

return M
