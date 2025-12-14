---@class CargoLspProvider : Provider
---Provides tasks from rust-analyzer's experimental/runnables
local M = {
	name = "lsp/cargo",
	icon = "󱘗",
}

local async = require("plenary.async")
local Task = require("forge.task")
local util = require("forge.util")

---@class CargoArgs
---@field cargoArgs string[]
---@field cargoExtraArgs string[]
---@field executableArgs string[]
---@field workspaceRoot string

---@class CargoRunnable
---@field kind string
---@field args CargoArgs
---@field label string

---Request runnables from a single LSP client
---@param client vim.lsp.Client
---@param bufnr number
---@param cb fun(err: any, result: CargoRunnable[]|nil)
local function request_runnables(client, bufnr, cb)
	client.request(
		"experimental/runnables",
		{
			textDocument = vim.lsp.util.make_text_document_params(bufnr),
			position = nil, -- nil = all runnables in file
		},
		cb,
		bufnr
	)
end

-- Wrap callback-based request into async function
---@type fun(client: vim.lsp.Client, bufnr: number): any, CargoRunnable[]|nil
local request_runnables_async = async.wrap(request_runnables, 3)

---Build cargo command from runnable args
---@param runnable CargoRunnable
---@return string[]
local function build_command(runnable)
	local cmd = { "cargo" }
	vim.list_extend(cmd, runnable.args.cargoArgs or {})
	vim.list_extend(cmd, runnable.args.cargoExtraArgs or {})

	if runnable.args.executableArgs and #runnable.args.executableArgs > 0 then
		table.insert(cmd, "--")
		vim.list_extend(cmd, runnable.args.executableArgs)
	end

	return cmd
end

---Convert CargoRunnable to Task
---@param runnable CargoRunnable
---@return Task
local function runnable_to_task(runnable)
	-- Extract shortname from label (e.g., "cargo test foo" -> "test foo")
	local shortname = runnable.label:gsub("^cargo%s*", "")
	return Task.create({
		name = runnable.label,
		shortname = shortname,
		command = build_command(runnable),
		cwd = runnable.args.workspaceRoot,
	})
end

---Query runnables from rust-analyzer
---@param bufnr number
---@return CargoRunnable[]
local function query_runnables(bufnr)
	-- Only query rust-analyzer, which is the only LSP that supports experimental/runnables
	local clients = vim.lsp.get_clients({ bufnr = bufnr, name = "rust_analyzer" })

	if #clients == 0 then
		return {}
	end

	local results = {}
	local futures = {}

	for _, client in ipairs(clients) do
		table.insert(futures, function()
			local err, runnables = request_runnables_async(client, bufnr)
			if not err and runnables then
				for _, r in ipairs(runnables) do
					table.insert(results, r)
				end
			end
		end)
	end

	-- Run all requests in parallel
	async.util.join(futures)

	return results
end

function M.init()
	-- No initialization needed - tasks are loaded fresh each time
end

---Load tasks from rust-analyzer
---@return Task[]
function M.load_tasks()
	local bufnr = vim.api.nvim_get_current_buf()
	local ft = vim.bo[bufnr].filetype

	-- Only query for Rust files
	if ft ~= "rust" then
		return {}
	end

	local runnables = util.timed("lsp/cargo: query runnables", function()
		return query_runnables(bufnr)
	end, 500)

	local tasks = {}

	for _, runnable in ipairs(runnables) do
		if runnable.kind == "cargo" then
			table.insert(tasks, runnable_to_task(runnable))
		end
	end

	return tasks
end

return M
