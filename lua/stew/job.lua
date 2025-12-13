local api = vim.api
local joblist = require("stew.job_list")
local util = require("stew.util")

---@class Job
---@field task Task
---@field jobnr number
---@field termbuf number
---@field running boolean
---@field exitCode number?
local Job = {}
Job.__index = Job

---@param task Task
function Job.create(task)
	return setmetatable({
		task = task,
		jobnr = nil,
		running = false,
		exitCode = nil,
	}, Job)
end

function Job:start()
	local function on_exit(_, code)
		self.running = false
		self.exitCode = code
		joblist.remove_job(self)

		util.report(string.format("Task %q completed.\n\tExit code: %d", self.task.name, code))
		-- Here you can add more logic to handle the job completion
	end

	local termbuf = api.nvim_create_buf(false, true)
	self.termbuf = termbuf

	vim.api.nvim_buf_call(termbuf, function()
		self.running = true
		local jobnr = vim.fn.jobstart(self.task.command, { term = true, on_exit = vim.schedule_wrap(on_exit) })
		self.jobnr = jobnr
	end)

	joblist.add_job(self)

	return self
end

local function resolve_size(size, parent_size)
	if type(size) == "number" then
		size = { size }
	end

	local min = parent_size
	for _, v in ipairs(size) do
		local v = v <= 1 and (v * parent_size) or v
		min = math.min(min, v)
	end

	return math.ceil(min)
end

---@class TermConfig
---@field height number
---@field width number
---@field kind "float" | "split" | "vsplit" | "smart"
---@field border "none" | "single" | "double" | "rounded" | "solid" | "shadow"
---@field global_terminal boolean

---Opens a new terminal
---@param config TermConfig
---@param bufnr number terminal buffer number
local function open_term_window(config, bufnr)
	config = vim.tbl_extend("keep", config or {}, {
		height = { 0.3, 20 },
		width = { 0.3, 80 },
		kind = "float",
		border = "single",
		global_terminal = true,
	})

	local function open_split(split)
		vim.cmd(split)
		local win = vim.api.nvim_get_current_win()
		api.nvim_win_set_buf(win, bufnr)
		return win
	end

	if config.kind == "float" then
		local lines = vim.o.lines
		local cols = vim.o.columns
		local cmdheight = vim.o.cmdheight

		local height = math.ceil(resolve_size(config.height, lines))
		local width = math.ceil(resolve_size(config.width, cols))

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
		api.nvim_err_writeln("Recipe: Unknown terminal mode " .. config.kind)
	end
end

function Job:open_terminal(config)
	if not self.termbuf then
		util.report_error("Job: Terminal buffer not created")
	end

	local win = open_term_window(config, self.termbuf)
	vim.api.nvim_win_set_buf(win, self.termbuf)
	vim.api.nvim_set_current_win(win)
end

return Job
