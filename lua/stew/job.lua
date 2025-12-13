local api = vim.api
local fn = vim.fn
local joblist = require("stew.job_list")
local util = require("stew.util")

---@class Job
---@field task Task
---@field jobnr number|nil
---@field termbuf number|nil
---@field tabnr number|nil
---@field running boolean
---@field exitCode number|nil
---@field started_at number
local Job = {}
Job.__index = Job

---@param task Task
---@return Job
function Job.create(task)
	return setmetatable({
		task = task,
		jobnr = nil,
		termbuf = nil,
		tabnr = nil,
		running = false,
		exitCode = nil,
		started_at = 0,
	}, Job)
end

---Start the job
---@param old_job Job|nil job being replaced (for window reuse)
---@return Job
function Job:start(old_job)
	local function on_exit(_, code)
		self.running = false
		self.exitCode = code
		joblist.remove_job(self)

		util.report(string.format("Task %q completed.\n\tExit code: %d", self.task.name, code))
	end

	local termbuf = api.nvim_create_buf(false, true)
	self.termbuf = termbuf
	self.started_at = vim.loop.now()

	api.nvim_buf_call(termbuf, function()
		self.running = true

		local opts = {
			term = true,
			on_exit = vim.schedule_wrap(on_exit),
		}

		-- Apply task cwd
		if self.task.cwd and self.task.cwd ~= "" then
			opts.cwd = self.task.cwd
		end

		-- Apply task env
		if self.task.env and next(self.task.env) then
			opts.env = self.task.env
		end

		local jobnr = fn.jobstart(self.task.command, opts)
		self.jobnr = jobnr
	end)

	joblist.add_job(self)

	-- If replacing an old job, reuse its window
	if old_job and old_job.termbuf then
		local wins = fn.win_findbuf(old_job.termbuf)
		if #wins > 0 then
			api.nvim_win_set_buf(wins[1], self.termbuf)
		end
		-- Also inherit tab if it had one
		if old_job.tabnr and api.nvim_tabpage_is_valid(old_job.tabnr) then
			self.tabnr = old_job.tabnr
		end
		-- Schedule old buffer deletion
		vim.schedule(function()
			if api.nvim_buf_is_valid(old_job.termbuf) then
				api.nvim_buf_delete(old_job.termbuf, { force = true })
			end
		end)
	end

	return self
end

---Stop the job
function Job:stop()
	if self.running and self.jobnr then
		fn.jobstop(self.jobnr)
	end
end

local function resolve_size(size, parent_size)
	if type(size) == "number" then
		size = { size }
	end

	local min = parent_size
	for _, v in ipairs(size) do
		local resolved = v <= 1 and (v * parent_size) or v
		min = math.min(min, resolved)
	end

	return math.ceil(min)
end

---@class TermConfig
---@field height number|number[]
---@field width number|number[]
---@field kind "float"|"split"|"vsplit"|"smart"|"tab"
---@field border "none"|"single"|"double"|"rounded"|"solid"|"shadow"

---Opens a terminal window
---@param config TermConfig
---@param bufnr number terminal buffer number
---@return number|nil window handle
local function open_term_window(config, bufnr)
	config = vim.tbl_extend("keep", config or {}, {
		height = { 0.6, 40 },
		width = { 0.8, 120 },
		kind = "float",
		border = "rounded",
	})

	local function open_split(split)
		vim.cmd(split)
		local win = api.nvim_get_current_win()
		api.nvim_win_set_buf(win, bufnr)
		return win
	end

	if config.kind == "tab" then
		vim.cmd("tabnew")
		local win = api.nvim_get_current_win()
		api.nvim_win_set_buf(win, bufnr)
		return win
	elseif config.kind == "float" then
		local lines = vim.o.lines
		local cols = vim.o.columns
		local cmdheight = vim.o.cmdheight

		local height = resolve_size(config.height, lines)
		local width = resolve_size(config.width, cols)

		local row = math.ceil((lines - height) / 2 - cmdheight)
		local col = math.ceil((cols - width) / 2)

		local win = api.nvim_open_win(bufnr, true, {
			relative = "editor",
			row = row,
			col = col,
			height = height,
			width = width,
			border = config.border,
		})

		vim.keymap.set("n", "q", function()
			if api.nvim_win_is_valid(win) then
				api.nvim_win_close(win, false)
			end
		end, { buffer = bufnr })

		return win
	elseif config.kind == "split" then
		return open_split("split")
	elseif config.kind == "vsplit" then
		return open_split("vsplit")
	elseif config.kind == "smart" then
		local font_lh_ratio = 0.3
		local w, h = api.nvim_win_get_width(0) * font_lh_ratio, api.nvim_win_get_height(0)
		local cmd = (w > h) and "vsplit" or "split"
		return open_split(cmd)
	else
		api.nvim_err_writeln("Stew: Unknown terminal mode " .. config.kind)
		return nil
	end
end

---Open or focus the job's terminal
---@param config TermConfig|nil
function Job:open_terminal(config)
	if not self.termbuf then
		util.report_error("Job: Terminal buffer not created")
		return
	end

	-- Task-level terminal config overrides passed config and global config
	config = self.task.terminal or config or require("stew").get_config().terminal

	-- Tab mode: switch to existing tab if we have one
	if config.kind == "tab" then
		if self.tabnr and api.nvim_tabpage_is_valid(self.tabnr) then
			api.nvim_set_current_tabpage(self.tabnr)
			-- Find window with our buffer in this tab
			local wins = fn.win_findbuf(self.termbuf)
			for _, win in ipairs(wins) do
				if api.nvim_win_get_tabpage(win) == self.tabnr then
					api.nvim_set_current_win(win)
					return
				end
			end
			-- Buffer not in a window in this tab, set it
			api.nvim_win_set_buf(api.nvim_get_current_win(), self.termbuf)
			return
		end
		-- Create new tab
		local win = open_term_window(config, self.termbuf)
		if win then
			self.tabnr = api.nvim_win_get_tabpage(win)
		end
		return
	end

	-- Non-tab modes: check if buffer is already visible
	local wins = fn.win_findbuf(self.termbuf)
	if #wins > 0 then
		api.nvim_set_current_win(wins[1])
		return
	end

	-- Open new window
	local win = open_term_window(config, self.termbuf)
	if win then
		api.nvim_set_current_win(win)
	end
end

return Job
