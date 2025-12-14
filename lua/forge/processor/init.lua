---@class ProcessorResult
---@field filename string
---@field lnum number
---@field col? number
---@field end_lnum? number
---@field end_col? number
---@field text string
---@field type? "E" | "W" | "I" | "H"

---@class Processor
---@field name string
---@field on_line? fun(line: string, job: Job): ProcessorResult|nil
---@field on_exit? fun(output: string[], job: Job): ProcessorResult[]

---@class ProcessorRegistry
---@field processors table<string, Processor>
---@field defaults string[]
local M = {
	processors = {},
	defaults = { "errorformat" },
}

---Register a processor
---@param processor Processor
function M.register(processor)
	M.processors[processor.name] = processor
end

---Get processor by name
---@param name string
---@return Processor|nil
function M.get(name)
	return M.processors[name]
end

---Get processors for a task
---@param task CommandTask
---@return Processor[]
function M.get_for_task(task)
	local names = task.processors or M.defaults
	local result = {}
	for _, name in ipairs(names) do
		local p = M.get(name)
		if p then
			table.insert(result, p)
		end
	end
	return result
end

---Process a line through all processors
---@param line string
---@param job Job
---@param processors Processor[]
---@return ProcessorResult[]
function M.process_line(line, job, processors)
	local results = {}
	for _, p in ipairs(processors) do
		if p.on_line then
			local result = p.on_line(line, job)
			if result then
				table.insert(results, result)
			end
		end
	end
	return results
end

---Process all output on exit
---@param output string[]
---@param job Job
---@param processors Processor[]
---@return ProcessorResult[]
function M.process_exit(output, job, processors)
	local results = {}
	for _, p in ipairs(processors) do
		if p.on_exit then
			local r = p.on_exit(output, job)
			vim.list_extend(results, r)
		end
	end
	return results
end

---Setup processors with configuration
---@param opts? { defaults?: string[], processors?: Processor[] }
function M.setup(opts)
	opts = opts or {}

	-- Set default processor list
	if opts.defaults then
		M.defaults = opts.defaults
	end

	-- Register built-in processors
	M.register(require("forge.processor.errorformat"))
	M.register(require("forge.processor.cargo"))

	-- Register custom processors
	if opts.processors then
		for _, processor in ipairs(opts.processors) do
			M.register(processor)
		end
	end
end

return M
