local M = {}

local joblist = require("forge.job_list")
local util = require("forge.util")
local frecency = require("forge.frecency")

---Build snacks picker key binding if keymap is not false
---@param key string|false|nil
---@param action string
---@param desc string
---@return table|nil
local function picker_key(key, action, desc)
	if key == false or key == nil then
		return nil
	end
	return { action, mode = { "i", "n" }, desc = desc }
end

---Build keys table from keymap config, filtering out disabled keys
---@param keymaps table<string, string|false>
---@param mappings table<string, {action: string, desc: string}>
---@return table
local function build_keys(keymaps, mappings)
	local keys = {}
	for name, mapping in pairs(mappings) do
		local key = keymaps[name]
		if key and key ~= false then
			keys[key] = { mapping.action, mode = { "i", "n" }, desc = mapping.desc }
		end
	end
	return keys
end

---Format running indicator dots (up to 8)
---@param count number
---@return string
local function format_running_dots(count)
	if count == 0 then
		return ""
	end
	return string.rep("●", math.min(count, 8), " ")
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
		-- Get jobs for running_count calculation only
		-- Don't store job objects - they contain uv_timer_t userdata that can't be deepcopied
		local jobs = task:get_jobs()
		table.insert(items, {
			text = task.name,
			task = task,
			running_count = #vim.tbl_filter(function(j)
				return j.running
			end, jobs),
			frecency_score = frecency.score(task.name, now),
		})
	end

	-- Sort: running first (by started_at), then completed (by started_at), then frecency
	table.sort(items, function(a, b)
		-- Get most recent started_at for each task's jobs
		local a_jobs = a.task:get_jobs()
		local b_jobs = b.task:get_jobs()
		local a_started = #a_jobs > 0 and a_jobs[#a_jobs].started_at or nil
		local b_started = #b_jobs > 0 and b_jobs[#b_jobs].started_at or nil

		-- Tasks with jobs come first
		local a_has_job = a_started ~= nil
		local b_has_job = b_started ~= nil
		if a_has_job ~= b_has_job then
			return a_has_job
		end

		-- If both have jobs, running tasks come first
		if a_has_job and b_has_job then
			local a_running = a.running_count > 0
			local b_running = b.running_count > 0
			if a_running ~= b_running then
				return a_running
			end
			-- Same running status: sort by started_at descending
			return a_started > b_started
		end

		-- Neither has jobs: sort by frecency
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

	local forge = require("forge")
	local picker_keymaps, _ = forge.get_picker_keymaps()

	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		util.notify("Forge: snacks.nvim is required for the picker", vim.log.levels.ERROR)
		return
	end

	-- Load tasks asynchronously
	forge.load_tasks_async(function(tasks)
		if #tasks == 0 then
			util.notify("Forge: No tasks available", vim.log.levels.WARN)
			return
		end

		local items = build_picker_items(tasks)

		-- Track picker state for subscription cleanup
		local picker_ref = nil

		-- Subscribe to job events to refresh picker
		joblist.subscribe("start", function(_)
			if picker_ref and not picker_ref.closed then
				picker_ref:refresh()
				return true
			end
			return false
		end)
		joblist.subscribe("exit", function(_)
			if picker_ref and not picker_ref.closed then
				picker_ref:refresh()
				return true
			end
			return false
		end)

		picker_ref = Snacks.picker.pick({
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
				local selected_items = picker:selected({ fallback = true })
				picker:close()
				if #selected_items == 0 then
					return
				end

				-- Start all selected, focus only the last
				local last_job
				local last_task_jobs
				for _, item in ipairs(selected_items) do
					local jobs = item.task:get_jobs()
					local running_jobs = vim.tbl_filter(function(j)
						return j.running
					end, jobs)

					if #running_jobs > 0 then
						-- Focus existing job (for bundles, pick the first running one)
						last_job = running_jobs[#running_jobs]
						last_task_jobs = jobs
					else
						-- Start task (returns Job[] for both command and bundle)
						local started_jobs = item.task:start()
						if #started_jobs > 0 then
							last_job = started_jobs[#started_jobs]
							last_task_jobs = started_jobs
						end
					end
				end

				if focus and last_job then
					-- If multiple jobs for this task, open job picker instead
					if last_task_jobs and #last_task_jobs > 1 then
						M.pick_jobs_for_task(last_job.task)
					else
						last_job:open_terminal(term_config)
					end
				end
			end,
			actions = {
				restart = function(picker)
					local selected_items = picker:selected({ fallback = true })
					picker:close()
					if #selected_items == 0 then
						return
					end
					-- Restart all selected, focus only the last
					local last_job
					for _, item in ipairs(selected_items) do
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
					local selected_items = picker:selected({ fallback = true })
					picker:close()
					if #selected_items == 0 then
						return
					end
					-- Restart all instances of all selected, focus only the last
					local last_job
					for _, item in ipairs(selected_items) do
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
					local selected_items = picker:selected({ fallback = true })
					if #selected_items == 0 then
						return
					end
					-- Stop all selected (bundle-aware)
					local names = {}
					for _, item in ipairs(selected_items) do
						local jobs = item.task:get_jobs()
						for _, j in ipairs(jobs) do
							j:stop()
						end
						table.insert(names, item.task.name)
					end
					util.notify("Forge: Stopped " .. table.concat(names, ", "), vim.log.levels.INFO)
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
					if #jobs == 0 then
						util.notify("Forge: No job to preview", vim.log.levels.WARN)
						return
					end
					picker:close()
					-- If multiple jobs, open job picker instead
					if #jobs > 1 then
						M.pick_jobs_for_task(item.task)
					else
						jobs[1]:open_terminal()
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
					util.notify("Forge: Started " .. table.concat(names, ", "), vim.log.levels.INFO)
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
					local last_task_jobs
					for _, item in ipairs(items) do
						local jobs = item.task:get_jobs()
						local running_jobs = vim.tbl_filter(function(j)
							return j.running
						end, jobs)

						if #running_jobs > 0 then
							last_job = running_jobs[#running_jobs]
							last_task_jobs = jobs
						else
							local started_jobs = item.task:start()
							if #started_jobs > 0 then
								last_job = started_jobs[#started_jobs]
								last_task_jobs = started_jobs
							end
						end
					end
					if last_job then
						-- If multiple jobs for this task, open job picker instead
						if last_task_jobs and #last_task_jobs > 1 then
							M.pick_jobs_for_task(last_job.task)
						else
							last_job:open_terminal({ kind = "tab" })
						end
					end
				end,
				run_split = function(picker)
					picker:close()
					local items = picker:selected({ fallback = true })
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
				persist = function(picker, item)
					if not item then
						return
					end
					local lib = require("forge.provider.library_provider")
					local task = item.task

					-- Only allow persisting one-off tasks (no provider)
					if task.provider and task.provider ~= "" then
						util.notify("Forge: Only one-off tasks can be saved to library", vim.log.levels.WARN)
						return
					end

					-- Check if name already exists in library
					if lib.has_task(task.name) then
						util.notify(
							"Forge: Task with name '" .. task.name .. "' already exists in library",
							vim.log.levels.WARN
						)
						return
					end

					-- Save to library
					if lib.save_task(task) then
						util.notify("Forge: Saved '" .. task.name .. "' to library", vim.log.levels.INFO)
						picker:refresh()
					else
						util.notify("Forge: Failed to save task to library", vim.log.levels.ERROR)
					end
				end,
			},
			win = {
				input = {
					keys = build_keys(picker_keymaps, {
						restart = { action = "restart", desc = "Restart task" },
						stop = { action = "stop", desc = "Stop all instances" },
						jobs = { action = "jobs", desc = "Show jobs for task" },
						edit = { action = "edit", desc = "Edit task" },
						preview = { action = "preview_float", desc = "Preview terminal" },
						background = { action = "run_background", desc = "Run in background" },
						tab = { action = "run_tab", desc = "Run/focus in tab" },
						split = { action = "run_split", desc = "Run/focus in split" },
						persist = { action = "persist", desc = "Save to library" },
					}),
				},
			},
		})
	end)
end

---Internal: Core jobs picker implementation
---@param opts { jobs: Job[], title: string, empty_msg: string }
local function pick_jobs_impl(opts)
	local ok, Snacks = pcall(require, "snacks")
	if not ok then
		util.notify("Forge: snacks.nvim is required for the picker", vim.log.levels.ERROR)
		return
	end

	local forge = require("forge")
	local _, jobs_keymaps = forge.get_picker_keymaps()

	local jobs = opts.jobs
	if #jobs == 0 then
		util.notify("Forge: " .. opts.empty_msg, vim.log.levels.WARN)
		return
	end

	-- Sort: running first (by started_at), then completed (by started_at)
	table.sort(jobs, function(a, b)
		-- Running jobs first
		if a.running ~= b.running then
			return a.running
		end
		-- Same status: sort by started_at descending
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

	-- Track picker state for subscription cleanup
	local picker_ref = nil

	-- Subscribe to job events to refresh picker
	joblist.subscribe("start", function(_)
		if picker_ref and not picker_ref.closed then
			picker_ref:refresh()
			return true
		end
		return false
	end)
	joblist.subscribe("exit", function(_)
		if picker_ref and not picker_ref.closed then
			picker_ref:refresh()
			return true
		end
		return false
	end)

	picker_ref = Snacks.picker.pick({
		source = opts.title,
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
				if not item then
					return
				end
				item.job:stop()
				util.notify("Forge: Stopped job " .. item.text .. " #" .. item.instance, vim.log.levels.INFO)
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
				item.job:open_terminal()
			end,
			dismiss = function(picker, item)
				if not item then
					return
				end
				if item.job.running then
					util.notify("Forge: Cannot dismiss running job", vim.log.levels.WARN)
					return
				end
				local name = item.text .. " #" .. item.instance
				item.job:dispose()
				util.notify("Forge: Dismissed " .. name, vim.log.levels.INFO)
				picker:refresh()
			end,
			persist = function(picker, item)
				if not item then
					return
				end
				local lib = require("forge.provider.library_provider")
				local task = item.job.task

				-- Only allow persisting one-off tasks (no provider)
				if task.provider and task.provider ~= "" then
					util.notify("Forge: Only one-off tasks can be saved to library", vim.log.levels.WARN)
					return
				end

				-- Check if name already exists in library
				if lib.has_task(task.name) then
					util.notify(
						"Forge: Task with name '" .. task.name .. "' already exists in library",
						vim.log.levels.WARN
					)
					return
				end

				-- Save to library
				if lib.save_task(task) then
					util.notify("Forge: Saved '" .. task.name .. "' to library", vim.log.levels.INFO)
				else
					util.notify("Forge: Failed to save task to library", vim.log.levels.ERROR)
				end
			end,
			save_bundle = function(picker, item)
				picker:close()
				require("forge").save_running_as_bundle_ui()
			end,
		},
		win = {
			input = {
				keys = build_keys(jobs_keymaps, {
					stop = { action = "stop", desc = "Stop job" },
					restart = { action = "restart", desc = "Restart job" },
					preview = { action = "preview_float", desc = "Preview terminal" },
					dismiss = { action = "dismiss", desc = "Dismiss completed job" },
					persist = { action = "persist", desc = "Save to library" },
					save_bundle = { action = "save_bundle", desc = "Save running as bundle" },
				}),
			},
		},
	})
end

---Pick jobs (optionally filtered by task name)
---@param task_name? string
function M.pick_jobs(task_name)
	local jobs = task_name and joblist.find_by_task(task_name) or joblist.get_jobs()
	pick_jobs_impl({
		jobs = jobs,
		title = task_name and ("Forge Jobs (" .. task_name .. ")") or "Forge Jobs",
		empty_msg = task_name and ("No jobs for task: " .. task_name) or "No running jobs",
	})
end

---Pick jobs for a specific task (bundle-aware)
---@param task Task
function M.pick_jobs_for_task(task)
	pick_jobs_impl({
		jobs = task:get_jobs(),
		title = "Forge Jobs (" .. task.name .. ")",
		empty_msg = "No jobs for task: " .. task.name,
	})
end

return M
