---@class JobList
---@field jobs Job[]
local M = { jobs = {} }

---@param job Job
function M.add_job(job)
	table.insert(M.jobs, job)
end

---@param job Job
function M.remove_job(job)
	for i, j in ipairs(M.jobs) do
		if j == job then
			table.remove(M.jobs, i)
			return
		end
	end
end

---@return Job[]
function M.get_jobs()
	return vim.list_slice(M.jobs, 1, #M.jobs)
end

---@param task_name string
---@return Job[]
function M.find_by_task(task_name)
	local result = {}
	for _, job in ipairs(M.jobs) do
		if job.task.name == task_name then
			table.insert(result, job)
		end
	end
	return result
end

---@param task_name string
function M.stop_by_task(task_name)
	for _, job in ipairs(M.find_by_task(task_name)) do
		job:stop()
	end
end

---@param task_name string
---@return Job|nil
function M.last_job_for_task(task_name)
	local jobs = M.find_by_task(task_name)
	if #jobs == 0 then
		return nil
	end

	-- Find job with latest started_at
	local last = jobs[1]
	for i = 2, #jobs do
		if jobs[i].started_at > last.started_at then
			last = jobs[i]
		end
	end
	return last
end

---Stop all jobs
function M.stop_all()
	for _, job in ipairs(M.jobs) do
		job:stop()
	end
end

return M
