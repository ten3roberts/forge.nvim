--- Lualine component for forge.nvim
--- Shows a quick list of running/completed jobs with status indicators
---
--- Usage in lualine config:
---   local forge_lualine = require('forge.lualine')
---   require('lualine').setup({
---     sections = {
---       lualine_x = { forge_lualine.jobs() }
---     }
---   })

local M = {}

local joblist = require("forge.job_list")

---Get display name for a job (shortname or fallback to task name)
---@param job Job
---@return string
local function get_display_name(job)
	return job.task.shortname or job.task.name
end

---Lualine component showing running/completed jobs
---Groups jobs by shortname, showing count indicators for multiples
---Colors each group based on recent activity (green if active, gray if idle)
---@return table lualine component
function M.jobs()
	return {
		function()
			local jobs = joblist.get_jobs()
			if #jobs == 0 then
				return ""
			end

			-- Group jobs by display name (shortname), tracking activity per-job
			local groups = {}
			local group_order = {}
			for _, job in ipairs(jobs) do
				local name = get_display_name(job)
				if not groups[name] then
					groups[name] = { jobs = {} }
					table.insert(group_order, name)
				end
				table.insert(groups[name].jobs, job)
			end

			-- Build display parts with inline highlights
			local parts = {}
			for _, name in ipairs(group_order) do
				local g = groups[name]

				-- Check if any job in this group has recent activity
				local has_activity = false
				for _, job in ipairs(g.jobs) do
					if job:has_recent_activity() then
						has_activity = true
						break
					end
				end

				-- Build indicators for this group
				local indicators = {}
				for _, job in ipairs(g.jobs) do
					if job.running then
						table.insert(indicators, "●")
					elseif job.exitCode == 0 then
						table.insert(indicators, "✓")
					else
						table.insert(indicators, "✗")
					end
				end

				-- Build the display text for this group
				local text
				if #indicators > 0 then
					text = name .. " " .. table.concat(indicators, "")
				else
					text = name
				end

				-- Wrap with appropriate highlight
				local hl = has_activity and "ForgeActive" or "StatusLine"
				table.insert(parts, string.format("%%#%s#%s%%*", hl, text))
			end

			return table.concat(parts, " · ")
		end,
		cond = function()
			return #joblist.get_jobs() > 0
		end,
	}
end

return M
