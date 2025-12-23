local api = vim.api
local fn = vim.fn
local CommandTask = require("forge.task.command")
local joblist = require("forge.job_list")
local util = require("forge.util")

local M = {}

---@class ForgeTermConfig
---@field auto_insert? boolean Enter insert mode when opening terminal (default false)
---@field float? TermConfig Float terminal config
---@field split? TermConfig Split terminal config (used for smart split)

---@type ForgeTermConfig
local default_config = {
	auto_insert = false,
	float = {
		kind = "float",
		height = { 0.6, 40 },
		width = { 0.8, 120 },
		border = "rounded",
	},
	split = {
		kind = "smart",
		height = { 0.4, 20 },
		width = { 0.4, 60 },
	},
}

---@type ForgeTermConfig
local config = vim.deepcopy(default_config)

-- Internal registry for term tasks (not exposed to picker)
---@type table<number, CommandTask>
local term_tasks = {}

-- Internal task name prefix
local TASK_PREFIX = "forge:term:"

---Setup term module
---@param opts? ForgeTermConfig
function M.setup(opts)
	config = vim.tbl_deep_extend("force", default_config, opts or {})
end

---Get config
---@return ForgeTermConfig
function M.get_config()
	return config
end

---Expand vim special patterns in a string (%, #, <cword>, etc.)
---@param s string
---@return string
local function expand_command(s)
	-- Expand % # and modifiers like :p :h :t :r :e
	-- Also expand <cword>, <cfile>, <cexpr>, etc.
	return s:gsub("([%%#][:phtre]*)", fn.expand):gsub("(<%a+>[:phtre]*)", fn.expand)
end

---Get or create a term task for the given number
---@param nr number
---@param cmd? string Optional command to run instead of shell
---@return CommandTask
local function get_or_create_task(nr, cmd)
	local command = cmd or vim.o.shell
	local existing = term_tasks[nr]

	-- If command differs from existing task's command, create a new task
	if existing and existing.command ~= command then
		-- Stop any running job for the old task
		local jobs = joblist.find_by_task(existing.name)
		for _, job in ipairs(jobs) do
			if job.running then
				job:stop()
			end
		end
		term_tasks[nr] = nil
	end

	if not term_tasks[nr] then
		term_tasks[nr] = CommandTask.create({
			name = TASK_PREFIX .. nr,
			shortname = cmd and ("term:" .. nr .. " " .. cmd) or ("term:" .. nr),
			command = command,
			-- Terminal config is applied at open time based on float/split choice
		})
	end
	return term_tasks[nr]
end

---Get the active job for a term number (if any)
---@param nr number
---@return Job|nil
local function get_job(nr)
	local task = term_tasks[nr]
	if not task then
		return nil
	end
	local jobs = joblist.find_by_task(task.name)
	-- Return most recent non-disposed job that is still running or has a valid buffer
	for i = #jobs, 1, -1 do
		local job = jobs[i]
		if not job.disposed and job.running and job.termbuf and api.nvim_buf_is_valid(job.termbuf) then
			return job
		end
	end
	return nil
end

---Check if terminal window is visible
---@param job Job
---@return boolean
---@return number|nil win Window handle if visible
local function is_visible(job)
	if not job or not job.termbuf or not api.nvim_buf_is_valid(job.termbuf) then
		return false, nil
	end
	local wins = fn.win_findbuf(job.termbuf)
	if #wins > 0 then
		return true, wins[1]
	end
	return false, nil
end

---Enter insert mode if configured
---@param win number
local function maybe_enter_insert(win)
	if config.auto_insert then
		api.nvim_set_current_win(win)
		vim.cmd("startinsert")
	end
end

---Open terminal window for job
---@param job Job
---@param term_config TermConfig
---@return number|nil win
local function open_terminal_window(job, term_config)
	if not job.termbuf or not api.nvim_buf_is_valid(job.termbuf) then
		return nil
	end

	-- Use job's open_terminal but with our config
	-- We need to temporarily set the task terminal config
	local original_terminal = job.task.terminal
	job.task.terminal = term_config
	job:open_terminal()
	job.task.terminal = original_terminal

	-- Return the window
	local wins = fn.win_findbuf(job.termbuf)
	return wins[1]
end

---@class ToggleTermOpts
---@field float? boolean Use float mode (default) instead of split
---@field cmd? string Command to run instead of shell

---Toggle terminal by number
---@param nr? number Terminal number (default 0)
---@param opts? ToggleTermOpts
function M.toggle(nr, opts)
	nr = nr or 0
	opts = opts or {}

	local task = get_or_create_task(nr, opts.cmd)
	local job = get_job(nr)

	-- Determine terminal config
	local term_config = opts.float ~= false and config.float or config.split

	if job then
		local visible, win = is_visible(job)
		if visible and win then
			-- Hide: close window but keep job alive
			api.nvim_win_close(win, false)
		else
			-- Show: open terminal window
			local new_win = open_terminal_window(job, term_config)
			if new_win then
				maybe_enter_insert(new_win)
			end
		end
	else
		-- Start new job
		local jobs = task:start()
		if #jobs > 0 then
			job = jobs[1]
			-- Need to defer opening since job:start schedules the actual start
			vim.schedule(function()
				local new_win = open_terminal_window(job, term_config)
				if new_win then
					maybe_enter_insert(new_win)
				end
			end)
		end
	end
end

---Hide terminal by number (close window but keep job)
---@param nr? number Terminal number (default 0)
function M.hide(nr)
	nr = nr or 0
	local job = get_job(nr)
	if job then
		local visible, win = is_visible(job)
		if visible and win then
			api.nvim_win_close(win, false)
		end
	end
end

---Send command to terminal
---@param nr? number Terminal number (default 0)
---@param cmd string Command to send
function M.send(nr, cmd)
	-- Handle overloaded call: send(cmd) vs send(nr, cmd)
	if type(nr) == "string" then
		cmd = nr
		nr = 0
	end
	nr = nr or 0

	local job = get_job(nr)
	if job and job.jobnr and job.running then
		fn.chansend(job.jobnr, cmd .. "\n")
	else
		util.notify("ForgeTerm: Terminal " .. nr .. " is not running", vim.log.levels.WARN)
	end
end

---Setup ForgeTerm user command
function M.setup_command()
	api.nvim_create_user_command("ForgeTerm", function(opts)
		local args = opts.fargs
		local nr = 0
		local cmd = nil

		-- Parse arguments: ForgeTerm [nr] [cmd...]
		if #args >= 1 then
			local first = tonumber(args[1])
			if first then
				nr = first
				-- Rest is command
				if #args > 1 then
					cmd = table.concat(vim.list_slice(args, 2), " ")
				end
			else
				-- First arg is not a number, treat all as command
				cmd = table.concat(args, " ")
			end
		end

		-- Expand vim special patterns (%, #, <cword>, etc.) in command
		if cmd then
			cmd = expand_command(cmd)
		end

		-- Toggle the terminal with the command as the job (not sent to shell)
		M.toggle(nr, { cmd = cmd })
	end, {
		nargs = "*",
		desc = "Toggle ForgeTerm terminal",
	})
end

return M
