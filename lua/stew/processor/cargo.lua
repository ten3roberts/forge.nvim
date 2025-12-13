---@type Processor
local M = {
	name = "cargo",
}

---@param line string
---@param job Job
---@return ProcessorResult|nil
function M.on_line(line, job)
	-- Cargo outputs JSON with --message-format=json
	if not line:match("^{") then
		return nil
	end

	local ok, data = pcall(vim.json.decode, line)
	if not ok or not data then
		return nil
	end

	if data.reason == "compiler-message" then
		local msg = data.message
		if msg and msg.spans and #msg.spans > 0 then
			local span = msg.spans[1]
			return {
				filename = span.file_name,
				lnum = span.line_start,
				col = span.column_start,
				end_lnum = span.line_end,
				end_col = span.column_end,
				text = msg.message,
				type = msg.level == "error" and "E" or msg.level == "warning" and "W" or "I",
			}
		end
	end

	return nil
end

return M
