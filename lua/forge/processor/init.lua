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
---@field on_line? fun(line: string, job: Job, config: ProcessorConfig?): ProcessorResult|nil
---@field on_exit? fun(output: string[], job: Job, config: ProcessorConfig?): ProcessorResult[]

---@alias ProcessorConfig table<string, any>
---@alias ProcessorSpec string|table<string, ProcessorConfig>

---@class ProcessorRegistry
---@field processors table<string, Processor>
---@field defaults ProcessorSpec[]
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

---@class ProcessorWithConfig
---@field processor Processor
---@field config ProcessorConfig?

---Normalize processor specs into a consistent format
---Supports: { "name" } or { name = { config } } or mixed
---@param specs ProcessorSpec[]
---@return table<string, ProcessorConfig?> map of name -> config
local function normalize_specs(specs)
	local result = {}
	for key, value in pairs(specs) do
		if type(key) == "number" and type(value) == "string" then
			-- Array style: { "errorformat" }
			result[value] = nil
		elseif type(key) == "string" and type(value) == "table" then
			-- Map style: { errorformat = { compiler = "cargo" } }
			result[key] = value
		end
	end
	return result
end

---Get processors for a task with their configs
---@param task CommandTask
---@return ProcessorWithConfig[]
function M.get_for_task(task)
	local specs = task.processors or M.defaults
	local normalized = normalize_specs(specs)
	local result = {}
	for name, config in pairs(normalized) do
		local p = M.get(name)
		if p then
			table.insert(result, { processor = p, config = config })
		end
	end
	return result
end

---Process a line through all processors
---@param line string
---@param job Job
---@param processors ProcessorWithConfig[]
---@return ProcessorResult[]
function M.process_line(line, job, processors)
	local results = {}
	for _, pwc in ipairs(processors) do
		if pwc.processor.on_line then
			local result = pwc.processor.on_line(line, job, pwc.config)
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
---@param processors ProcessorWithConfig[]
---@return ProcessorResult[]
function M.process_exit(output, job, processors)
	local results = {}
	for _, pwc in ipairs(processors) do
		if pwc.processor.on_exit then
			local r = pwc.processor.on_exit(output, job, pwc.config)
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
