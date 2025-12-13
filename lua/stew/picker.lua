local M = {}

local joblist = require("stew.job_list")
local stew = require("stew")
local util = require("stew.util")

---@class LoadingIndicator
---@field win number|nil
---@field buf number|nil
---@field timer any|nil

---Create and show a loading indicator
---@return LoadingIndicator
local function create_loading_indicator()
	local buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "  Loading tasks...  " })

	local width = 22
	local height = 1
	local win = vim.api.nvim_open_win(buf, false, {
		relative = "editor",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
		style = "minimal",
		border = "rounded",
		noautocmd = true,
	})

	-- Set highlight
	vim.api.nvim_set_option_value("winhl", "Normal:Normal,FloatBorder:FloatBorder", { win = win })

	return { win = win, buf = buf, timer = nil }
end

---Close loading indicator
---@param indicator LoadingIndicator
local function close_loading_indicator(indicator)
	if indicator.timer then
		indicator.timer:stop()
		indicator.timer:close()
		indicator.timer = nil
	end
	if indicator.win and vim.api.nvim_win_is_valid(indicator.win) then
		vim.api.nvim_win_close(indicator.win, true)
	end
	if indicator.buf and vim.api.nvim_buf_is_valid(indicator.buf) then
		vim.api.nvim_buf_delete(indicator.buf, { force = true })
	end
end

---Format running indicator dots (up to 8)
---@param count number
---@return string
local function format_running_dots(count)
	if count == 0 then
		return ""
	end
	return string.rep("●", math.min(count, 8))
end

---Format job duration
---@param job Job
---@return string
local function format_duration(job)
	local now = vim.loop.now()
	local elapsed = now - job.started_at
	return util.format_time(elapsed)
end

---Format job status
---@param job Job
---@return string, string -- status text, highlight group
local function format_job_status(job)
	if job.running then
		return "running", "StewRunning"
	elseif job.exitCode == 0 then
		return "exit 0", "StewSuccess"
	else
		return "exit " .. (job.exitCode or "?"), "StewFailed"
	end
end

-- Float terminal config for preview
local float_config = {
	kind = "float",
	height = { 0.7, 80 },
	width = { 0.8, 120 },
	border = "rounded",
}

-- Compact centered layout (like vim.ui.select)
local select_layout = {
	layout = {
		backdrop = false,
		width = 0.3,
		min_width = 40,
		height = 0.4,
		min_height = 12,
		box = "vertical",
		border = "rounded",
		title = "{title}",
		title_pos = "center",
		{ win = "input", height = 1, border = "bottom" },
		{ win = "list", border = "none" },
		{ win = "preview", height = 3, border = "top" },
	},
}

---Pick and run/focus tasks
function M.pick_tasks()
	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		vim.notify("Stew: snacks.nvim is required for the picker", vim.log.levels.ERROR)
		return
	end

	-- Show loading indicator after 300ms delay
	local indicator = nil
	local loading_timer = vim.uv.new_timer()
	loading_timer:start(300, 0, vim.schedule_wrap(function()
		indicator = create_loading_indicator()
	end))

	-- Load tasks (may be slow due to LSP, etc.)
	local tasks = stew.load_tasks()

	-- Cancel/close loading indicator
	loading_timer:stop()
	loading_timer:close()
	if indicator then
		close_loading_indicator(indicator)
	end

	if #tasks == 0 then
		vim.notify("Stew: No tasks available", vim.log.levels.WARN)
		return
	end

	local items = {}
	for _, task in ipairs(tasks) do
		local jobs = joblist.find_by_task(task.name)
		table.insert(items, {
			text = task.name,
			task = task,
			jobs = jobs,
			running_count = #vim.tbl_filter(function(j)
				return j.running
			end, jobs),
		})
	end

	Snacks.picker.pick({
		source = "Stew Tasks",
		items = items,
		layout = select_layout,
		preview = function(ctx)
			local item = ctx.item
			if not item then
				return
			end
			local lines = {
				item.task.command,
			}
			if item.task.cwd then
				table.insert(lines, "cwd: " .. item.task.cwd)
			end
			ctx.preview:set_lines(lines)
		end,
		format = function(item, _)
			local dots = format_running_dots(item.running_count)
			local ret = {
				{ item.text },
			}
			if dots ~= "" then
				table.insert(ret, { " " .. dots, "StewRunning" })
			end
			return ret
		end,
		confirm = function(picker, item)
			picker:close()
			if not item then
				return
			end

			local jobs = joblist.find_by_task(item.task.name)
			local running_jobs = vim.tbl_filter(function(j)
				return j.running
			end, jobs)

			if #running_jobs > 0 then
				-- Focus last running job
				local last = joblist.last_job_for_task(item.task.name)
				if last then
					last:open_terminal()
				end
			else
				-- Start the task
				stew.run_task(item.task, { focus = true })
			end
		end,
		actions = {
			restart = function(picker, item)
				picker:close()
				if not item then
					return
				end
				-- Stop last job, start new one (reuses window)
				local old_job = joblist.last_job_for_task(item.task.name)
				if old_job then
					old_job:stop()
				end
				local job = item.task:job()
				job:start(old_job)
				job:open_terminal()
			end,
			restart_all = function(picker, item)
				picker:close()
				if not item then
					return
				end
				-- Stop all instances, start fresh
				joblist.stop_by_task(item.task.name)
				stew.run_task(item.task, { focus = true })
			end,
			stop = function(picker, item)
				picker:close()
				if not item then
					return
				end
				joblist.stop_by_task(item.task.name)
				vim.notify("Stew: Stopped all instances of " .. item.task.name, vim.log.levels.INFO)
			end,
			jobs = function(picker, item)
				picker:close()
				if not item then
					return
				end
				-- Open jobs picker filtered to this task
				M.pick_jobs(item.task.name)
			end,
			edit = function(picker, item)
				picker:close()
				if not item then
					return
				end
				stew.edit_task(item.task)
			end,
			preview_float = function(picker, item)
				if not item then
					return
				end
				local last = joblist.last_job_for_task(item.task.name)
				if last then
					picker:close()
					last:open_terminal(float_config)
				else
					vim.notify("Stew: No running job to preview", vim.log.levels.WARN)
				end
			end,
		},
		win = {
			input = {
				keys = {
					["<C-r>"] = { "restart", desc = "Restart task" },
					["<C-s>"] = { "restart_all", desc = "Restart all instances" },
					["<C-q>"] = { "stop", desc = "Stop all instances" },
					["<C-j>"] = { "jobs", desc = "Show jobs for task" },
					["<C-e>"] = { "edit", desc = "Edit task" },
					["<C-f>"] = { "preview_float", desc = "Preview terminal" },
				},
			},
		},
	})
end

---Pick jobs (optionally filtered by task name)
---@param task_name? string
function M.pick_jobs(task_name)
	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		vim.notify("Stew: snacks.nvim is required for the picker", vim.log.levels.ERROR)
		return
	end

	local jobs
	if task_name then
		jobs = joblist.find_by_task(task_name)
	else
		jobs = joblist.get_jobs()
	end

	if #jobs == 0 then
		local msg = task_name and ("No jobs for task: " .. task_name) or "No running jobs"
		vim.notify("Stew: " .. msg, vim.log.levels.WARN)
		return
	end

	-- Sort by started_at descending (newest first)
	table.sort(jobs, function(a, b)
		return a.started_at > b.started_at
	end)

	-- Build items with instance numbers per task
	local task_counts = {}
	local items = {}
	for _, job in ipairs(jobs) do
		task_counts[job.task.name] = (task_counts[job.task.name] or 0) + 1
		local instance_num = task_counts[job.task.name]

		table.insert(items, {
			text = job.task.name,
			job = job,
			instance = instance_num,
		})
	end

	local title = task_name and ("Stew Jobs (" .. task_name .. ")") or "Stew Jobs"

	Snacks.picker.pick({
		source = title,
		items = items,
		layout = select_layout,
		preview = function(ctx)
			local item = ctx.item
			if not item then
				return
			end
			local lines = {
				item.job.task.command,
			}
			if item.job.task.cwd then
				table.insert(lines, "cwd: " .. item.job.task.cwd)
			end
			ctx.preview:set_lines(lines)
		end,
		format = function(item, _)
			local status, hl = format_job_status(item.job)
			local duration = format_duration(item.job)

			return {
				{ item.text .. " #" .. item.instance },
				{ "  " },
				{ status, hl },
				{ "  " },
				{ duration, "Comment" },
			}
		end,
		confirm = function(picker, item)
			picker:close()
			if not item then
				return
			end
			item.job:open_terminal()
		end,
		actions = {
			stop = function(picker, item)
				picker:close()
				if not item then
					return
				end
				item.job:stop()
				vim.notify("Stew: Stopped job " .. item.text .. " #" .. item.instance, vim.log.levels.INFO)
			end,
			restart = function(picker, item)
				picker:close()
				if not item then
					return
				end
				-- Stop this job, start new instance (reuses window)
				item.job:stop()
				local new_job = item.job.task:job()
				new_job:start(item.job)
				new_job:open_terminal()
			end,
			preview_float = function(picker, item)
				if not item then
					return
				end
				picker:close()
				item.job:open_terminal(float_config)
			end,
		},
		win = {
			input = {
				keys = {
					["<C-q>"] = { "stop", desc = "Stop job" },
					["<C-r>"] = { "restart", desc = "Restart job" },
					["<C-f>"] = { "preview_float", desc = "Preview terminal" },
				},
			},
		},
	})
end

return M
