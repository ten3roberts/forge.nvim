---@type Processor
local M = {
	name = "errorformat",
}

---@param output string[]
---@param job Job
---@return ProcessorResult[]
function M.on_exit(output, job)
	local efm = vim.o.errorformat

	-- Use vim's quickfix parsing
	local qf = vim.fn.getqflist({ lines = output, efm = efm })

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
