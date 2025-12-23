local api = vim.api
local fn = vim.fn
local joblist = require("forge.job_list")
local util = require("forge.util")
local frecency = require("forge.frecency")
local session = require("forge.session")

---@class Job
---@field task Task
---@field jobnr number|nil
---@field termbuf number|nil
---@field tabnr number|nil
---@field running boolean
---@field exitCode number|nil
---@field started_at number
---@field last_output_at number
---@field output_lines string[]
---@field processor_results ProcessorResult[]
---@field disposal_timer uv_timer_t|nil
---@field disposed boolean
---@field activity_autocmd number|nil
---@field subscribers table<JobEvent, JobCallback[]>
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
		last_output_at = 0,
		output_lines = {},
		processor_results = {},
		disposal_timer = nil,
		disposed = false,
		activity_autocmd = nil,
		subscribers = { start = {}, exit = {} },
	}, Job)
end

---Extract output lines from terminal buffer
---@private
---@return string[]
function Job:_get_output_lines()
	if not self.termbuf or not api.nvim_buf_is_valid(self.termbuf) then
		return {}
	end

	local raw_lines = api.nvim_buf_get_lines(self.termbuf, 0, -1, false)

	-- Strip ANSI escape codes and filter trailing empty lines
	local lines = {}
	for _, line in ipairs(raw_lines) do
		table.insert(lines, util.remove_escape_codes(line))
	end

	-- Filter out empty lines from the end (terminal often has trailing empty lines)
	while #lines > 0 and lines[#lines] == "" do
		table.remove(lines)
	end

	return lines
end

---Process output through registered processors
---@private
function Job:_process_output()
	local processor = require("forge.processor")
	local processors = processor.get_for_task(self.task)

	if #processors == 0 then
		return
	end

	-- Get output from terminal buffer
	self.output_lines = self:_get_output_lines()

	-- Process through streaming processors (on_line)
	local streaming_results = {}
	for _, line in ipairs(self.output_lines) do
		local line_results = processor.process_line(line, self, processors)
		vim.list_extend(streaming_results, line_results)
	end

	-- Process through batch processors (on_exit)
	local batch_results = processor.process_exit(self.output_lines, self, processors)

	-- Combine results
	self.processor_results = {}
	vim.list_extend(self.processor_results, streaming_results)
	vim.list_extend(self.processor_results, batch_results)

	-- Populate quickfix if we have results
	if #self.processor_results > 0 then
		self:_populate_quickfix()
	end
end

---Populate quickfix list with processor results
---@private
function Job:_populate_quickfix()
	local items = {}
	for _, r in ipairs(self.processor_results) do
		table.insert(items, {
			filename = r.filename,
			lnum = r.lnum,
			col = r.col,
			text = r.text,
			type = r.type,
		})
	end

	fn.setqflist({}, "r", {
		title = self.task.name,
		items = items,
	})

	-- Auto-open quickfix if configured and there are errors
	local forge_config = require("forge").get_config()
	if forge_config.quickfix and forge_config.quickfix.auto_open then
		local has_errors = false
		for _, r in ipairs(self.processor_results) do
			if r.type == "E" then
				has_errors = true
				break
			end
		end
		if has_errors then
			-- Use trouble.nvim if available, otherwise fall back to built-in
			local has_trouble, trouble = pcall(require, "trouble")
			if has_trouble then
				trouble.open("qflist")
			else
				vim.cmd("copen")
			end
		end
	end
end

---Actually start the job process
---@private
function Job:_do_start()
	local function on_exit(_, code)
		self.running = false
		self.exitCode = code

		-- Emit exit event (even if disposed, subscribers may want to know)
		joblist.emit("exit", self)

		-- Skip cleanup if job was already disposed (e.g., during restart)
		if self.disposed then
			return
		end

		-- Process output before disposing job
		self:_process_output()

		-- Schedule disposal after configured timeout
		local timeout = require("forge").get_config().job_dispose_timeout or 300
		self.disposal_timer = vim.defer_fn(function()
			self:dispose()
		end, timeout * 1000)

		-- Schedule session persistence save (job stopped, remove from session)
		session.schedule_save()

		util.report(string.format("Task %q completed.\n\tExit code: %d", self.task.name, code))
	end

	api.nvim_buf_call(self.termbuf, function()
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

		-- Build final command with args
		local cmd = self.task.command
		if self.task.args and #self.task.args > 0 then
			-- Convert string command to table if needed
			if type(cmd) == "string" then
				cmd = { cmd }
			else
				cmd = vim.list_slice(cmd, 1, #cmd) -- shallow copy
			end
			vim.list_extend(cmd, self.task.args)
		end

		local jobnr = fn.jobstart(cmd, opts)
		self.jobnr = jobnr
	end)
end

---Start the job
---@param old_job Job|nil job being replaced (for window reuse)
---@return Job
function Job:start(old_job)
	-- Dispose any non-running jobs for this task (superseded by new start)
	for _, old in ipairs(joblist.find_by_task(self.task.name)) do
		if not old.running and old ~= old_job then
			old:dispose()
		end
	end

	local termbuf = api.nvim_create_buf(true, false)
	api.nvim_set_option_value("bufhidden", "hide", { buf = termbuf })
	self.termbuf = termbuf
	self.started_at = vim.loop.now()
	self.last_output_at = self.started_at

	-- Setup autocommand to track terminal output activity
	self.activity_autocmd = api.nvim_create_autocmd("TextChangedT", {
		buffer = termbuf,
		callback = function()
			self.last_output_at = vim.loop.now()
		end,
	})

	-- Record frecency for this task
	frecency.record_use(self.task.name)

	joblist.add_job(self)
	joblist.emit("start", self)

	-- Schedule session persistence save
	session.schedule_save()

	-- If replacing an old job, reuse its window and delay start
	if old_job and old_job.termbuf then
		local wins = fn.win_findbuf(old_job.termbuf)
		if #wins > 0 then
			api.nvim_win_set_buf(wins[1], self.termbuf)
		end
		-- Also inherit tab if it had one
		if old_job.tabnr and api.nvim_tabpage_is_valid(old_job.tabnr) then
			self.tabnr = old_job.tabnr
		end
		-- Dispose the old job immediately (removes from joblist, cancels disposal timer)
		old_job:dispose()

		-- Delay start by 1s to let old process release sockets/resources
		vim.defer_fn(function()
			if api.nvim_buf_is_valid(self.termbuf) then
				self:_do_start()
			end
		end, 1000)
	else
		-- Fresh start, no delay needed
		self:_do_start()
	end

	return self
end

---Stop the job
function Job:stop()
	if self.running and self.jobnr then
		fn.jobstop(self.jobnr)
	end
end

---Subscribe to this job's lifecycle events
---@param event JobEvent
---@param callback JobCallback
function Job:subscribe(event, callback)
	table.insert(self.subscribers[event], callback)
end

---Dispose the job (remove from list, cleanup resources)
function Job:dispose()
	-- Mark as disposed to prevent on_exit callback from running cleanup
	self.disposed = true

	-- Cancel pending disposal timer if any
	if self.disposal_timer then
		self.disposal_timer:stop()
		if not self.disposal_timer:is_closing() then
			self.disposal_timer:close()
		end
		self.disposal_timer = nil
	end

	-- Clean up activity tracking autocommand
	if self.activity_autocmd then
		pcall(api.nvim_del_autocmd, self.activity_autocmd)
		self.activity_autocmd = nil
	end

	-- Remove from joblist
	joblist.remove_job(self)

	-- Delete terminal buffer if valid and not visible in any window
	if self.termbuf and api.nvim_buf_is_valid(self.termbuf) then
		local wins = fn.win_findbuf(self.termbuf)
		if #wins == 0 then
			api.nvim_buf_delete(self.termbuf, { force = true })
		end
	end
end

---Check if job has recent output activity
---@param threshold_ms number|nil threshold in milliseconds (default 5000)
---@return boolean
function Job:has_recent_activity(threshold_ms)
	threshold_ms = threshold_ms or 5000
	local now = vim.loop.now()
	return (now - self.last_output_at) < threshold_ms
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

Job.default_term_config = {
	kind = "float",
	height = { 0.6, 80 },
	width = { 0.8, 180 },
	border = "shadow",
}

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
	config = vim.tbl_extend("keep", config or {}, Job.default_term_config)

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

		-- Close on 'q' key
		vim.keymap.set("n", "q", function()
			if api.nvim_win_is_valid(win) then
				api.nvim_win_close(win, false)
			end
		end, { buffer = bufnr })

		-- Close when clicking outside (losing focus)
		-- Deferred to prevent issues with other plugins
		vim.defer_fn(function()
			api.nvim_create_autocmd("WinLeave", {
				buffer = bufnr,
				once = true,
				callback = function()
					if api.nvim_win_is_valid(win) then
						api.nvim_win_close(win, false)
					end
				end,
			})
		end, 500)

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
		api.nvim_err_writeln("Forge: Unknown terminal mode " .. config.kind)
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
	config = self.task.terminal or config or require("forge").get_config().terminal

	-- Tab mode: switch to existing tab if we have one
	if config.kind == "tab" then
		if self.tabnr and api.nvim_tabpage_is_valid(self.tabnr) then
			api.nvim_set_current_tabpage(self.tabnr)
			-- Find window with our buffer in this tab
			local wins = fn.win_findbuf(self.termbuf)
			for _, win in ipairs(wins) do
				if api.nvim_win_get_tabpage(win) == self.tabnr then
					api.nvim_set_current_win(win)
					util.scroll_to_end(win)
					return
				end
			end
			-- Buffer not in a window in this tab, set it
			local win = api.nvim_get_current_win()
			api.nvim_win_set_buf(win, self.termbuf)
			util.scroll_to_end(win)
			return
		end
		-- Create new tab
		local win = open_term_window(config, self.termbuf)
		if win then
			self.tabnr = api.nvim_win_get_tabpage(win)
			util.scroll_to_end(win)
		end
		return
	end

	-- Non-tab modes: check if buffer is already visible
	local wins = fn.win_findbuf(self.termbuf)
	if #wins > 0 then
		api.nvim_set_current_win(wins[1])
		util.scroll_to_end(wins[1])
		return
	end

	-- Open new window
	local win = open_term_window(config, self.termbuf)
	if win then
		api.nvim_set_current_win(win)
		util.scroll_to_end(win)
	end
end

return Job
