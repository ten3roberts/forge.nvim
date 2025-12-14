---@type Processor
local M = {
	name = "errorformat",
}

---@param output string[]
---@param job Job
---@return ProcessorResult[]
function M.on_exit(output, job)
	local compiler = job.task.compiler

	-- Save current compiler/errorformat state
	local old_compiler = vim.b.current_compiler
	local old_efm = vim.opt.efm:get()
	local old_makeprg = vim.o.makeprg

	-- Set compiler if task specifies one (this sets the errorformat)
	if compiler then
		vim.cmd("compiler! " .. compiler)
	end

	local efm = vim.o.errorformat

	-- Use vim's quickfix parsing with the (possibly compiler-specific) errorformat
	local qf = vim.fn.getqflist({ lines = output, efm = efm })

	-- Restore compiler state
	vim.b.current_compiler = old_compiler
	vim.opt.efm = old_efm
	vim.o.makeprg = old_makeprg
	if old_compiler then
		vim.cmd("compiler " .. old_compiler)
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
