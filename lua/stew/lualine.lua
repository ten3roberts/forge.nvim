--- Lualine component for stew.nvim
--- Shows a quick list of running/completed jobs with status indicators
---
--- Usage in lualine config:
---   local stew_lualine = require('stew.lualine')
---   require('lualine').setup({
---     sections = {
---       lualine_x = { stew_lualine.jobs() }
---     }
---   })

local M = {}

local joblist = require("stew.job_list")

---Get display name for a job (shortname or fallback to task name)
---@param job Job
---@return string
local function get_display_name(job)
	return job.task.shortname or job.task.name
end

---Lualine component showing running/completed jobs
---Groups jobs by shortname, showing count indicators for multiples
---@return table lualine component
function M.jobs()
	return {
		function()
			local jobs = joblist.get_jobs()
			if #jobs == 0 then
				return ""
			end

			-- Group jobs by display name (shortname)
			local groups = {}
			local group_order = {}
			for _, job in ipairs(jobs) do
				local name = get_display_name(job)
				if not groups[name] then
					groups[name] = { running = 0, success = 0, failed = 0 }
					table.insert(group_order, name)
				end
				if job.running then
					groups[name].running = groups[name].running + 1
				elseif job.exitCode == 0 then
					groups[name].success = groups[name].success + 1
				else
					groups[name].failed = groups[name].failed + 1
				end
			end

			-- Build display parts
			local parts = {}
			for _, name in ipairs(group_order) do
				local g = groups[name]
				local indicators = {}

				-- Show running indicators
				if g.running > 0 then
					table.insert(indicators, string.rep("●", g.running))
				end
				-- Show success indicators
				if g.success > 0 then
					table.insert(indicators, string.rep("✓", g.success))
				end
				-- Show failed indicators
				if g.failed > 0 then
					table.insert(indicators, string.rep("✗", g.failed))
				end

				if #indicators > 0 then
					table.insert(parts, name .. " " .. table.concat(indicators, ""))
				else
					table.insert(parts, name)
				end
			end

			return table.concat(parts, " · ")
		end,
		cond = function()
			return #joblist.get_jobs() > 0
		end,
		color = "StewRunning",
	}
end

return M
