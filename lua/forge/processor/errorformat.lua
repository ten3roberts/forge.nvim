---@type Processor
local M = {
	name = "errorformat",
}

-- Generic errorformat patterns that work for most compilers/tools
-- Format: file:line:col: message or file:line: message
local GENERIC_ERRORFORMAT = table.concat({
	"%f:%l:%c:%m", -- file:line:col:message
	"%f:%l:%m", -- file:line:message
	"%f(%l):%m", -- file(line):message (MSVC style)
}, ",")

---@param output string[]
---@param job Job
---@param config? { compiler?: string }
---@return ProcessorResult[]
function M.on_exit(output, job, config)
	local compiler = config and config.compiler

	local efm
	if compiler then
		-- Save current compiler/errorformat state
		local old_compiler = vim.b.current_compiler
		local old_efm = vim.opt.efm:get()
		local old_makeprg = vim.o.makeprg

		-- Set compiler (this sets the errorformat)
		vim.cmd("compiler! " .. compiler)
		efm = vim.o.errorformat

		-- Restore compiler state immediately
		vim.b.current_compiler = old_compiler
		vim.opt.efm = old_efm
		vim.o.makeprg = old_makeprg
		if old_compiler then
			vim.cmd("compiler " .. old_compiler)
		end
	else
		-- Use generic errorformat when no compiler specified
		efm = GENERIC_ERRORFORMAT
	end

	-- Use vim's quickfix parsing with the errorformat
	local ok, qf = pcall(vim.fn.getqflist, { lines = output, efm = efm })
	if not ok then
		-- Errorformat is invalid, return empty
		return {}
	end

	local results = {}
	for _, item in ipairs(qf.items or {}) do
		if item.valid == 1 then
			table.insert(results, {
				filename = item.bufnr > 0 and vim.fn.bufname(item.bufnr) or "",
				lnum = item.lnum,
				col = item.col,
				text = item.text,
				type = item.type,
			})
		end
	end

	return results
end

return M
