local M = {}

local joblist = require("forge.job_list")
local forge = require("forge")
local util = require("forge.util")
local frecency = require("forge.frecency")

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
		return "running", "ForgeRunning"
	elseif job.exitCode == 0 then
		return "exit 0", "ForgeSuccess"
	else
		return "exit " .. (job.exitCode or "?"), "ForgeFailed"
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

---@class PickTasksOpts
---@field focus? boolean Focus terminal after starting (default true)
---@field terminal? TermConfig Terminal config override

---Build picker items from tasks
---@param tasks Task[]
---@return table[]
local function build_picker_items(tasks)
	local items = {}
	local now = vim.loop.now()
	for _, task in ipairs(tasks) do
		-- Use task:get_jobs() for bundle-aware job lookup
		local jobs = task:get_jobs()
		table.insert(items, {
			text = task.name,
			task = task,
			jobs = jobs,
			running_count = #vim.tbl_filter(function(j)
				return j.running
			end, jobs),
			frecency_score = frecency.score(task.name, now),
		})
	end

	-- Sort by frecency score (highest first)
	table.sort(items, function(a, b)
		return a.frecency_score > b.frecency_score
	end)

	return items
end

---Pick and run/focus tasks
---@param opts? PickTasksOpts
function M.pick_tasks(opts)
	opts = opts or {}
	local focus = opts.focus ~= false -- default true
	local term_config = opts.terminal

	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		vim.notify("Forge: snacks.nvim is required for the picker", vim.log.levels.ERROR)
		return
	end

	-- Load tasks asynchronously
	forge.load_tasks_async(function(tasks)
		if #tasks == 0 then
			vim.notify("Forge: No tasks available", vim.log.levels.WARN)
			return
		end

		local items = build_picker_items(tasks)

		Snacks.picker.pick({
			source = "Forge Tasks",
			items = items,
			layout = select_layout,
			preview = function(ctx)
				local item = ctx.item
				if not item then
					return
				end

				local lines = {}

				if item.task.type == "bundle" then
					-- Bundle: show subtask names
					table.insert(lines, "bundle:")
					for _, name in ipairs(item.task.tasks or {}) do
						table.insert(lines, "  " .. name)
					end
				else
					-- Command task: show command
					local cmd = item.task.command
					if type(cmd) == "table" then
						cmd = table.concat(cmd, " ")
					end
					table.insert(lines, cmd)
					if item.task.cwd then
						table.insert(lines, "cwd: " .. item.task.cwd)
					end
				end

				ctx.preview:set_lines(lines)
			end,
			format = function(item, _)
				local dots = format_running_dots(item.running_count)
				local ret = {}

				-- Show icon if present
				if item.task.icon then
					table.insert(ret, { item.task.icon .. " ", "Comment" })
				end

				-- Show bundle indicator
				if item.task.type == "bundle" then
					table.insert(ret, { "[B] ", "Comment" })
				end

				table.insert(ret, { item.text })

				if dots ~= "" then
					table.insert(ret, { " " .. dots, "ForgeRunning" })
				end
				return ret
			end,
			confirm = function(picker)
				local items = picker:selected({ fallback = true })
				picker:close()
				if #items == 0 then
					return
				end

				-- Start all selected, focus only the last
				local last_job
				for _, item in ipairs(items) do
					local jobs = item.task:get_jobs()
					local running_jobs = vim.tbl_filter(function(j)
						return j.running
					end, jobs)

					if #running_jobs > 0 then
						-- Focus existing job (for bundles, pick the first running one)
						last_job = running_jobs[#running_jobs]
					else
						-- Start task (returns Job[] for both command and bundle)
						local started_jobs = item.task:start()
						if #started_jobs > 0 then
							last_job = started_jobs[#started_jobs]
						end
					end
				end

				if focus and last_job then
					last_job:open_terminal(term_config)
				end
			end,
			actions = {
				restart = function(picker)
					local items = picker:selected({ fallback = true })
					picker:close()
					if #items == 0 then
						return
					end
					-- Restart all selected, focus only the last
					local last_job
					for _, item in ipairs(items) do
						-- Stop existing jobs for this task
						local old_jobs = item.task:get_jobs()
						local old_job = old_jobs[#old_jobs] -- most recent
						for _, j in ipairs(old_jobs) do
							if j.running then
								j:stop()
							end
						end
						-- Start task (returns Job[])
						local started_jobs = item.task:start({ old_job = old_job })
						if #started_jobs > 0 then
							last_job = started_jobs[#started_jobs]
						end
					end
					if last_job then
						last_job:open_terminal()
					end
				end,
				restart_all = function(picker)
					local items = picker:selected({ fallback = true })
					picker:close()
					if #items == 0 then
						return
					end
					-- Restart all instances of all selected, focus only the last
					local last_job
					for _, item in ipairs(items) do
						-- Stop all jobs for this task (bundle-aware)
						local old_jobs = item.task:get_jobs()
						for _, j in ipairs(old_jobs) do
							j:stop()
						end
						-- Start task (returns Job[])
						local started_jobs = item.task:start()
						if #started_jobs > 0 then
							last_job = started_jobs[#started_jobs]
						end
					end
					if last_job then
						last_job:open_terminal()
					end
				end,
				stop = function(picker)
					local items = picker:selected({ fallback = true })
					picker:close()
					if #items == 0 then
						return
					end
					-- Stop all selected (bundle-aware)
					local names = {}
					for _, item in ipairs(items) do
						local jobs = item.task:get_jobs()
						for _, j in ipairs(jobs) do
							j:stop()
						end
						table.insert(names, item.task.name)
					end
					vim.notify("Forge: Stopped " .. table.concat(names, ", "), vim.log.levels.INFO)
				end,
				jobs = function(picker, item)
					picker:close()
					if not item then
						return
					end
					-- Open jobs picker filtered to this task (single item only)
					-- For bundles, show all jobs from subtasks
					if item.task.type == "bundle" then
						-- Show jobs for the bundle (aggregated from subtasks)
						M.pick_jobs_for_task(item.task)
					else
						M.pick_jobs(item.task.name)
					end
				end,
				edit = function(picker, item)
					picker:close()
					if not item then
						return
					end
					-- Edit single item only
					forge.edit_task(item.task)
				end,
				preview_float = function(picker, item)
					if not item then
						return
					end
					-- Preview single item only (bundle-aware)
					local jobs = item.task:get_jobs()
					local last = jobs[#jobs]
					if last then
						picker:close()
						last:open_terminal(float_config)
					else
						vim.notify("Forge: No running job to preview", vim.log.levels.WARN)
					end
				end,
				run_background = function(picker)
					local items = picker:selected({ fallback = true })
					if #items == 0 then
						return
					end
					-- Start all selected without focusing (bundle-aware)
					local names = {}
					for _, item in ipairs(items) do
						item.task:start()
						table.insert(names, item.task.name)
					end
					vim.notify("Forge: Started " .. table.concat(names, ", "), vim.log.levels.INFO)
					picker:refresh()
				end,
				run_tab = function(picker)
					local items = picker:selected({ fallback = true })
					picker:close()
					if #items == 0 then
						return
					end
					-- Start all selected, focus only the last in tab (bundle-aware)
					local last_job
					for _, item in ipairs(items) do
						local jobs = item.task:get_jobs()
						local running_jobs = vim.tbl_filter(function(j)
							return j.running
						end, jobs)

						if #running_jobs > 0 then
							last_job = running_jobs[#running_jobs]
						else
							local started_jobs = item.task:start()
							if #started_jobs > 0 then
								last_job = started_jobs[#started_jobs]
							end
						end
					end
					if last_job then
						last_job:open_terminal({ kind = "tab" })
					end
				end,
				run_split = function(picker)
					local items = picker:selected({ fallback = true })
					picker:close()
					if #items == 0 then
						return
					end
					-- Start/focus all selected in smart splits (bundle-aware)
					-- For bundles, open ALL subtask terminals in splits
					for _, item in ipairs(items) do
						local jobs = item.task:get_jobs()
						local running_jobs = vim.tbl_filter(function(j)
							return j.running
						end, jobs)

						if #running_jobs > 0 then
							-- Focus all running jobs in splits
							for _, j in ipairs(running_jobs) do
								j:open_terminal({ kind = "smart" })
							end
						else
							-- Start task and open all jobs in splits
							local started_jobs = item.task:start()
							for _, j in ipairs(started_jobs) do
								j:open_terminal({ kind = "smart" })
							end
						end
					end
				end,
			},
			win = {
				input = {
					keys = {
						["<C-r>"] = { "restart", mode = { "i", "n" }, desc = "Restart task" },
						["<C-x>"] = { "stop", mode = { "i", "n" }, desc = "Stop all instances" },
						["<C-o>"] = { "jobs", mode = { "i", "n" }, desc = "Show jobs for task" },
						["<C-e>"] = { "edit", mode = { "i", "n" }, desc = "Edit task" },
						["<C-f>"] = { "preview_float", mode = { "i", "n" }, desc = "Preview terminal" },
						["<C-s>"] = { "run_background", mode = { "i", "n" }, desc = "Run in background" },
						["<C-t>"] = { "run_tab", mode = { "i", "n" }, desc = "Run/focus in tab" },
						["<C-v>"] = { "run_split", mode = { "i", "n" }, desc = "Run/focus in split" },
					},
				},
			},
		})
	end)
end

---Pick jobs (optionally filtered by task name)
---@param task_name? string
function M.pick_jobs(task_name)
	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		vim.notify("Forge: snacks.nvim is required for the picker", vim.log.levels.ERROR)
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
		vim.notify("Forge: " .. msg, vim.log.levels.WARN)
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

	local title = task_name and ("Forge Jobs (" .. task_name .. ")") or "Forge Jobs"

	Snacks.picker.pick({
		source = title,
		items = items,
		layout = select_layout,
		preview = function(ctx)
			local item = ctx.item
			if not item then
				return
			end
			local cmd = item.job.task.command
			if type(cmd) == "table" then
				cmd = table.concat(cmd, " ")
			end
			local lines = { cmd }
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
				vim.notify("Forge: Stopped job " .. item.text .. " #" .. item.instance, vim.log.levels.INFO)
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
			dismiss = function(picker, item)
				if not item then
					return
				end
				if item.job.running then
					vim.notify("Forge: Cannot dismiss running job", vim.log.levels.WARN)
					return
				end
				local name = item.text .. " #" .. item.instance
				item.job:dispose()
				vim.notify("Forge: Dismissed " .. name, vim.log.levels.INFO)
				picker:refresh()
			end,
		},
		win = {
			input = {
				keys = {
					["<C-x>"] = { "stop", mode = { "i", "n" }, desc = "Stop job" },
					["<C-r>"] = { "restart", mode = { "i", "n" }, desc = "Restart job" },
					["<C-f>"] = { "preview_float", mode = { "i", "n" }, desc = "Preview terminal" },
					["<C-d>"] = { "dismiss", mode = { "i", "n" }, desc = "Dismiss completed job" },
				},
			},
		},
	})
end

---Pick jobs for a specific task (bundle-aware)
---@param task Task
function M.pick_jobs_for_task(task)
	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		vim.notify("Forge: snacks.nvim is required for the picker", vim.log.levels.ERROR)
		return
	end

	local jobs = task:get_jobs()

	if #jobs == 0 then
		vim.notify("Forge: No jobs for task: " .. task.name, vim.log.levels.WARN)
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

	local title = "Forge Jobs (" .. task.name .. ")"

	Snacks.picker.pick({
		source = title,
		items = items,
		layout = select_layout,
		preview = function(ctx)
			local item = ctx.item
			if not item then
				return
			end
			local cmd = item.job.task.command
			if type(cmd) == "table" then
				cmd = table.concat(cmd, " ")
			end
			local lines = { cmd }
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
				vim.notify("Forge: Stopped job " .. item.text .. " #" .. item.instance, vim.log.levels.INFO)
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
			dismiss = function(picker, item)
				if not item then
					return
				end
				if item.job.running then
					vim.notify("Forge: Cannot dismiss running job", vim.log.levels.WARN)
					return
				end
				local name = item.text .. " #" .. item.instance
				item.job:dispose()
				vim.notify("Forge: Dismissed " .. name, vim.log.levels.INFO)
				picker:refresh()
			end,
		},
		win = {
			input = {
				keys = {
					["<C-x>"] = { "stop", mode = { "i", "n" }, desc = "Stop job" },
					["<C-r>"] = { "restart", mode = { "i", "n" }, desc = "Restart job" },
					["<C-f>"] = { "preview_float", mode = { "i", "n" }, desc = "Preview terminal" },
					["<C-d>"] = { "dismiss", mode = { "i", "n" }, desc = "Dismiss completed job" },
				},
			},
		},
	})
end

return M
