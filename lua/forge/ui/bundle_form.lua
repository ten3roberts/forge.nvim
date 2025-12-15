local Popup = require("nui.popup")
local Task = require("forge.task")
local util = require("forge.util")

local M = {}

-- Line numbers (1-indexed)
local LINES = {
	NAME_LABEL = 1,
	NAME_VALUE = 2,
	TASKS_LABEL = 4,
	TASKS_VALUE_START = 5,
	-- TASKS_VALUE_END is dynamic based on available tasks
}

---@class BundleFormOpts
---@field task? BundleTask pre-fill for edit mode
---@field on_submit? fun(task: BundleTask) callback on submit

---Open bundle creation/edit modal
---@param opts BundleFormOpts|nil
function M.open(opts)
	opts = opts or {}

	-- Load available tasks (only command tasks, not bundles)
	local forge = require("forge")
	local all_tasks = forge.get_cached_tasks()
	local available_tasks = vim.tbl_filter(function(t)
		return t.type == "command"
	end, all_tasks)

	if #available_tasks == 0 then
		util.notify("Forge: No command tasks available to bundle", vim.log.levels.WARN)
		return
	end

	-- Track selected tasks
	local selected = {}
	if opts.task and opts.task.tasks then
		for _, name in ipairs(opts.task.tasks) do
			selected[name] = true
		end
	end

	local width = math.min(60, math.floor(vim.o.columns * 0.5))
	-- Height: name (2) + gap (1) + label (1) + tasks + gap (1) + button (1) + padding (2)
	local height = math.min(4 + #available_tasks + 4, math.floor(vim.o.lines * 0.8))

	local popup = Popup({
		enter = true,
		focusable = true,
		border = {
			style = "rounded",
			text = {
				top = opts.task and " Edit Bundle " or " Create Bundle ",
				top_align = "center",
			},
		},
		position = "50%",
		size = {
			width = width,
			height = height,
		},
		buf_options = {
			modifiable = true,
			buftype = "",
			swapfile = false,
		},
		win_options = {
			cursorline = true,
			number = false,
			relativenumber = false,
		},
	})

	popup:mount()

	local bufnr = popup.bufnr
	local winid = popup.winid

	-- Calculate line positions
	local TASKS_END = LINES.TASKS_VALUE_START + #available_tasks - 1
	local BUTTON_LINE = TASKS_END + 2

	-- Build buffer content
	local lines = {
		"  Name",
		"  " .. (opts.task and opts.task.name or ""),
		"",
		"  Tasks (space to toggle)",
	}

	for _, task in ipairs(available_tasks) do
		local marker = selected[task.name] and "[x]" or "[ ]"
		table.insert(lines, "  " .. marker .. " " .. task.name)
	end

	table.insert(lines, "")
	table.insert(lines, string.rep(" ", math.floor((width - 12) / 2)) .. "[ Create ]")

	vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

	-- Apply highlights
	local ns = vim.api.nvim_create_namespace("forge_bundle_form")

	local function apply_highlights()
		vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

		-- Label lines
		vim.api.nvim_buf_add_highlight(bufnr, ns, "ForgeFormLabel", LINES.NAME_LABEL - 1, 0, -1)
		vim.api.nvim_buf_add_highlight(bufnr, ns, "ForgeFormLabel", LINES.TASKS_LABEL - 1, 0, -1)

		-- Name input
		vim.api.nvim_buf_add_highlight(bufnr, ns, "ForgeFormInput", LINES.NAME_VALUE - 1, 0, -1)

		-- Task checkboxes
		for i = 1, #available_tasks do
			local line_idx = LINES.TASKS_VALUE_START + i - 2
			local task = available_tasks[i]
			if selected[task.name] then
				vim.api.nvim_buf_add_highlight(bufnr, ns, "ForgeRunning", line_idx, 2, 5) -- [x]
			else
				vim.api.nvim_buf_add_highlight(bufnr, ns, "Comment", line_idx, 2, 5) -- [ ]
			end
		end

		-- Button line
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		local button_hl = cursor_line == BUTTON_LINE and "ForgeFormButtonActive" or "ForgeFormButton"
		vim.api.nvim_buf_add_highlight(bufnr, ns, button_hl, BUTTON_LINE - 1, 0, -1)
	end

	apply_highlights()

	-- Cursor move updates highlights
	vim.api.nvim_create_autocmd("CursorMoved", {
		buffer = bufnr,
		callback = apply_highlights,
	})

	-- Prevent editing non-name lines
	vim.api.nvim_create_autocmd("InsertEnter", {
		buffer = bufnr,
		callback = function()
			local line = vim.api.nvim_win_get_cursor(winid)[1]
			if line ~= LINES.NAME_VALUE then
				vim.cmd("stopinsert")
				if line ~= BUTTON_LINE then
					util.notify("Cannot edit this line", vim.log.levels.WARN)
				end
			end
		end,
	})

	---Update checkbox display in buffer
	local function update_checkboxes()
		local buf_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
		for i, task in ipairs(available_tasks) do
			local line_idx = LINES.TASKS_VALUE_START + i - 1
			local marker = selected[task.name] and "[x]" or "[ ]"
			buf_lines[line_idx] = "  " .. marker .. " " .. task.name
		end
		vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, buf_lines)
		apply_highlights()
	end

	---Toggle task selection
	local function toggle_task()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		local task_idx = cursor_line - LINES.TASKS_VALUE_START + 1

		if task_idx >= 1 and task_idx <= #available_tasks then
			local task = available_tasks[task_idx]
			selected[task.name] = not selected[task.name]
			update_checkboxes()
		end
	end

	---Read name from buffer
	---@return string
	local function read_name()
		local buf_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
		local line = buf_lines[LINES.NAME_VALUE] or ""
		return vim.trim(line:gsub("^%s*", ""))
	end

	---Get selected task names
	---@return string[]
	local function get_selected_tasks()
		local result = {}
		for _, task in ipairs(available_tasks) do
			if selected[task.name] then
				table.insert(result, task.name)
			end
		end
		return result
	end

	---Validate and submit
	local function submit()
		local name = read_name()
		local task_names = get_selected_tasks()

		-- Validate required fields
		if name == "" then
			vim.api.nvim_win_set_cursor(winid, { LINES.NAME_VALUE, 2 })
			util.notify("Forge: Name is required", vim.log.levels.WARN)
			return
		end

		if #task_names == 0 then
			util.notify("Forge: Select at least one task", vim.log.levels.WARN)
			return
		end

		-- Build bundle task
		local bundle = Task.create({
			type = "bundle",
			name = name,
			tasks = task_names,
		})

		popup:unmount()

		-- Callback
		if opts.on_submit then
			opts.on_submit(bundle)
		else
			require("forge.provider.library_provider").add_task(bundle)
		end

		util.notify(
			"Forge: Bundle '" .. bundle.name .. "' " .. (opts.task and "updated" or "created"),
			vim.log.levels.INFO
		)
	end

	---Navigate to next navigable line
	local function next_field()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		local navigable = { LINES.NAME_VALUE }

		-- Add task lines
		for i = 1, #available_tasks do
			table.insert(navigable, LINES.TASKS_VALUE_START + i - 1)
		end

		table.insert(navigable, BUTTON_LINE)

		local next_line = navigable[1]
		for i, line in ipairs(navigable) do
			if line > cursor_line then
				next_line = line
				break
			end
			if i == #navigable then
				next_line = navigable[1]
			end
		end

		vim.api.nvim_win_set_cursor(winid, { next_line, 2 })
		apply_highlights()
	end

	---Navigate to previous navigable line
	local function prev_field()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		local navigable = { LINES.NAME_VALUE }

		-- Add task lines
		for i = 1, #available_tasks do
			table.insert(navigable, LINES.TASKS_VALUE_START + i - 1)
		end

		table.insert(navigable, BUTTON_LINE)

		local prev_line = navigable[#navigable]
		for i = #navigable, 1, -1 do
			if navigable[i] < cursor_line then
				prev_line = navigable[i]
				break
			end
			if i == 1 then
				prev_line = navigable[#navigable]
			end
		end

		vim.api.nvim_win_set_cursor(winid, { prev_line, 2 })
		apply_highlights()
	end

	-- Keymaps
	local map_opts = { buffer = bufnr, noremap = true, silent = true }

	-- Navigation
	vim.keymap.set("n", "<Tab>", next_field, map_opts)
	vim.keymap.set("n", "<S-Tab>", prev_field, map_opts)
	vim.keymap.set("n", "j", next_field, map_opts)
	vim.keymap.set("n", "k", prev_field, map_opts)

	-- Tab in insert mode: exit insert and go to next field
	vim.keymap.set("i", "<Tab>", function()
		vim.cmd("stopinsert")
		next_field()
	end, map_opts)

	vim.keymap.set("i", "<S-Tab>", function()
		vim.cmd("stopinsert")
		prev_field()
	end, map_opts)

	-- Space toggles task selection
	vim.keymap.set("n", "<Space>", function()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		local task_idx = cursor_line - LINES.TASKS_VALUE_START + 1

		if task_idx >= 1 and task_idx <= #available_tasks then
			toggle_task()
		end
	end, map_opts)

	-- Enter: submit if on button, toggle if on task, otherwise enter insert
	vim.keymap.set("n", "<CR>", function()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]

		if cursor_line == BUTTON_LINE then
			submit()
		elseif cursor_line == LINES.NAME_VALUE then
			vim.cmd("startinsert!")
		else
			local task_idx = cursor_line - LINES.TASKS_VALUE_START + 1
			if task_idx >= 1 and task_idx <= #available_tasks then
				toggle_task()
			end
		end
	end, map_opts)

	-- Close form
	vim.keymap.set("n", "<Esc>", function()
		popup:unmount()
	end, map_opts)

	vim.keymap.set("n", "q", function()
		popup:unmount()
	end, map_opts)

	-- Position cursor on name field
	vim.api.nvim_win_set_cursor(winid, { LINES.NAME_VALUE, 2 })
end

return M
