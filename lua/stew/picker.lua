local M = {}

local joblist = require("stew.job_list")
local stew = require("stew")
local util = require("stew.util")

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

---Pick and run/focus tasks
function M.pick_tasks()
	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		vim.notify("Stew: snacks.nvim is required for the picker", vim.log.levels.ERROR)
		return
	end

	local tasks = stew.load_tasks()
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
		},
		win = {
			input = {
				keys = {
					["r"] = { "restart", desc = "Restart task" },
					["R"] = { "restart_all", desc = "Restart all instances" },
					["s"] = { "stop", desc = "Stop all instances" },
					["j"] = { "jobs", desc = "Show jobs for task" },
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
		},
		win = {
			input = {
				keys = {
					["s"] = { "stop", desc = "Stop job" },
					["r"] = { "restart", desc = "Restart job" },
				},
			},
		},
	})
end

return M
