local Popup = require("nui.popup")
local Task = require("forge.task")
local util = require("forge.util")

local M = {}

local KIND_OPTIONS = { "float", "split", "vsplit", "smart", "tab" }

-- Line numbers (1-indexed)
local LINES = {
	NAME_LABEL = 1,
	NAME_VALUE = 2,
	CMD_LABEL = 4,
	CMD_VALUE = 5,
	CWD_LABEL = 7,
	CWD_VALUE = 8,
	ENV_LABEL = 10,
	ENV_VALUE_START = 11,
	ENV_VALUE_END = 13, -- 3 lines for env
	KIND_LABEL = 15,
	KIND_VALUE = 16,
	BUTTON = 18,
}

local EDITABLE_LINES = { 2, 5, 8, 11, 12, 13, 16 }

-- Field order for tab navigation
local FIELD_ORDER = { 2, 5, 8, 11, 12, 13, 16, 18 } -- includes button

---Check if line is editable
---@param line number
---@return boolean
local function is_editable(line)
	return vim.tbl_contains(EDITABLE_LINES, line)
end

---Parse environment lines to table
---@param lines string[]
---@return table<string, string>
local function parse_env(lines)
	local env = {}
	for _, line in ipairs(lines) do
		line = vim.trim(line)
		if line ~= "" then
			local key, val = line:match("^%s*([^=]+)%s*=%s*(.*)%s*$")
			if key and val then
				env[vim.trim(key)] = val
			end
		end
	end
	return env
end

---Convert env table to lines
---@param env table<string, string>|nil
---@return string[]
local function env_to_lines(env)
	local lines = { "", "", "" }
	if not env then
		return lines
	end
	local i = 1
	for k, v in pairs(env) do
		if i <= 3 then
			lines[i] = k .. "=" .. v
			i = i + 1
		end
	end
	return lines
end

---@class TaskFormOpts
---@field task? Task pre-fill for edit mode
---@field on_submit? fun(task: Task) callback on submit

---Open task creation/edit modal
---@param opts TaskFormOpts|nil
function M.open(opts)
	opts = opts or {}

	local width = math.min(80, math.floor(vim.o.columns * 0.6))
	local height = math.min(20, math.floor(vim.o.lines * 0.8))

	-- Main popup container
	local popup = Popup({
		enter = true,
		focusable = true,
		border = {
			style = "rounded",
			text = {
				top = opts.task and " Edit Task " or " Create Task ",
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
			cursorline = false,
			number = false,
			relativenumber = false,
		},
	})

	popup:mount()

	local bufnr = popup.bufnr
	local winid = popup.winid

	-- Initialize values from task or defaults
	local init_values = {
		name = "",
		command = "",
		cwd = "",
		env = { "", "", "" },
		kind = "float",
	}

	if opts.task then
		init_values.name = opts.task.name or ""
		init_values.command = type(opts.task.command) == "table" and table.concat(opts.task.command, " ")
			or (opts.task.command or "")
		init_values.cwd = opts.task.cwd or ""
		init_values.env = env_to_lines(opts.task.env)
		init_values.kind = opts.task.terminal and opts.task.terminal.kind or "float"
	end

	-- Build initial buffer content
	local lines = {
		"  Name", -- 1
		"  " .. init_values.name, -- 2
		"", -- 3
		"  Command", -- 4
		"  " .. init_values.command, -- 5
		"", -- 6
		"  Working Directory", -- 7
		"  " .. init_values.cwd, -- 8
		"", -- 9
		"  Environment (KEY=val per line)", -- 10
		"  " .. init_values.env[1], -- 11
		"  " .. init_values.env[2], -- 12
		"  " .. init_values.env[3], -- 13
		"", -- 14
		"  Kind", -- 15
		"  " .. init_values.kind, -- 16
		"", -- 17
		string.rep(" ", math.floor((width - 12) / 2)) .. "[ Create ]", -- 18
	}

	vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)

	-- Apply highlights
	local ns = vim.api.nvim_create_namespace("forge_task_form")

	local function apply_highlights()
		vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

		-- Label lines
		local label_lines = { 1, 4, 7, 10, 15 }
		for _, lnum in ipairs(label_lines) do
			vim.api.nvim_buf_add_highlight(bufnr, ns, "ForgeFormLabel", lnum - 1, 0, -1)
		end

		-- Editable lines (darker background)
		for _, lnum in ipairs(EDITABLE_LINES) do
			vim.api.nvim_buf_add_highlight(bufnr, ns, "ForgeFormInput", lnum - 1, 0, -1)
		end

		-- Button line
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		local button_hl = cursor_line == LINES.BUTTON and "ForgeFormButtonActive" or "ForgeFormButton"
		vim.api.nvim_buf_add_highlight(bufnr, ns, button_hl, LINES.BUTTON - 1, 0, -1)
	end

	apply_highlights()

	-- Cursor move updates button highlight
	vim.api.nvim_create_autocmd("CursorMoved", {
		buffer = bufnr,
		callback = apply_highlights,
	})

	-- Prevent editing non-editable lines
	vim.api.nvim_create_autocmd("InsertEnter", {
		buffer = bufnr,
		callback = function()
			local line = vim.api.nvim_win_get_cursor(winid)[1]
			if not is_editable(line) then
				vim.cmd("stopinsert")
				-- If on button, don't notify - user probably wants to submit
				if line ~= LINES.BUTTON then
					util.notify("Cannot edit this line", vim.log.levels.WARN)
				end
			end
		end,
	})

	---Read all values from buffer
	---@return table
	local function read_values()
		local buf_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

		-- Strip leading "  " from values
		local function get_value(lnum)
			local line = buf_lines[lnum] or ""
			return vim.trim(line:gsub("^%s*", ""))
		end

		return {
			name = get_value(LINES.NAME_VALUE),
			command = get_value(LINES.CMD_VALUE),
			cwd = get_value(LINES.CWD_VALUE),
			env = {
				get_value(LINES.ENV_VALUE_START),
				get_value(LINES.ENV_VALUE_START + 1),
				get_value(LINES.ENV_VALUE_START + 2),
			},
			kind = get_value(LINES.KIND_VALUE),
		}
	end

	---Validate and submit
	local function submit()
		local values = read_values()

		-- Validate required fields
		if values.name == "" then
			vim.api.nvim_win_set_cursor(winid, { LINES.NAME_VALUE, 2 })
			util.notify("Forge: Name is required", vim.log.levels.WARN)
			return
		end

		if values.command == "" then
			vim.api.nvim_win_set_cursor(winid, { LINES.CMD_VALUE, 2 })
			util.notify("Forge: Command is required", vim.log.levels.WARN)
			return
		end

		-- Validate kind
		if not vim.tbl_contains(KIND_OPTIONS, values.kind) then
			values.kind = "float"
		end

		-- Build task
		local task_data = {
			name = values.name,
			command = values.command,
		}

		if values.cwd ~= "" then
			task_data.cwd = values.cwd
		end

		local env = parse_env(values.env)
		if next(env) then
			task_data.env = env
		end

		if values.kind ~= "float" then
			task_data.terminal = { kind = values.kind }
		end

		local task = Task.create(task_data)

		popup:unmount()

		-- Callback
		if opts.on_submit then
			opts.on_submit(task)
		else
			require("forge.provider.library_provider").add_task(task)
		end

		util.notify("Forge: Task '" .. task.name .. "' " .. (opts.task and "updated" or "created"), vim.log.levels.INFO)
	end

	---Navigate to next field
	local function next_field()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		local next_line = FIELD_ORDER[1]

		for i, line in ipairs(FIELD_ORDER) do
			if line > cursor_line then
				next_line = line
				break
			end
			-- Wrap around
			if i == #FIELD_ORDER then
				next_line = FIELD_ORDER[1]
			end
		end

		vim.api.nvim_win_set_cursor(winid, { next_line, 2 })
		apply_highlights()
	end

	---Navigate to previous field
	local function prev_field()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		local prev_line = FIELD_ORDER[#FIELD_ORDER]

		for i = #FIELD_ORDER, 1, -1 do
			if FIELD_ORDER[i] < cursor_line then
				prev_line = FIELD_ORDER[i]
				break
			end
			-- Wrap around
			if i == 1 then
				prev_line = FIELD_ORDER[#FIELD_ORDER]
			end
		end

		vim.api.nvim_win_set_cursor(winid, { prev_line, 2 })
		apply_highlights()
	end

	---Cycle kind option
	local function cycle_kind()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		if cursor_line ~= LINES.KIND_VALUE then
			return
		end

		local values = read_values()
		local current_idx = 1
		for i, opt in ipairs(KIND_OPTIONS) do
			if opt == values.kind then
				current_idx = i
				break
			end
		end

		local next_idx = (current_idx % #KIND_OPTIONS) + 1
		local new_kind = KIND_OPTIONS[next_idx]

		-- Update buffer line
		local new_line = "  " .. new_kind
		vim.api.nvim_buf_set_lines(bufnr, LINES.KIND_VALUE - 1, LINES.KIND_VALUE, false, { new_line })
		apply_highlights()
	end

	-- Keymaps
	local map_opts = { buffer = bufnr, noremap = true, silent = true }

	-- Navigation
	vim.keymap.set("n", "<Tab>", next_field, map_opts)
	vim.keymap.set("n", "<S-Tab>", prev_field, map_opts)

	-- Tab in insert mode: exit insert and go to next field
	vim.keymap.set("i", "<Tab>", function()
		vim.cmd("stopinsert")
		next_field()
	end, map_opts)

	vim.keymap.set("i", "<S-Tab>", function()
		vim.cmd("stopinsert")
		prev_field()
	end, map_opts)

	-- Space cycles kind (normal mode only, on kind line)
	vim.keymap.set("n", "<Space>", function()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		if cursor_line == LINES.KIND_VALUE then
			cycle_kind()
		end
	end, map_opts)

	-- Enter: submit if on button, otherwise enter insert
	vim.keymap.set("n", "<CR>", function()
		local cursor_line = vim.api.nvim_win_get_cursor(winid)[1]
		if cursor_line == LINES.BUTTON then
			submit()
		elseif is_editable(cursor_line) then
			vim.cmd("startinsert!")
		end
	end, map_opts)

	-- Close form
	vim.keymap.set("n", "<Esc>", function()
		popup:unmount()
	end, map_opts)

	vim.keymap.set("n", "q", function()
		popup:unmount()
	end, map_opts)

	-- Position cursor on first field
	vim.api.nvim_win_set_cursor(winid, { LINES.NAME_VALUE, 2 })
end

return M
