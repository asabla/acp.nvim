local Model = require("acp_nvim.tasks.model")
local Tracker = require("acp_nvim.review.change_tracker")

local Manager = {}
Manager.__index = Manager

local function now() return os.date("!%Y-%m-%dT%H:%M:%SZ") end

function Manager.new(controller)
  return setmetatable({ controller = assert(controller) }, Manager)
end

function Manager:list(only_pending)
  local result = {}
  for _, task in ipairs(self.controller.queue:list()) do
    if task.result and task.result.change_record and (not only_pending or task.status == "needs_review") then result[#result + 1] = task end
  end
  return result
end

function Manager:latest()
  local tasks = self:list(false)
  return tasks[#tasks]
end

function Manager:get(id)
  local task = id and self.controller.queue:get(id) or self:latest()
  if not task then return nil, "no task change record is available" end
  if not (task.result and task.result.change_record) then return nil, "task has no authoritative change record" end
  return task
end

function Manager:accept(id)
  local task, err = self:get(id); if not task then return nil, err end
  if task.status == "needs_review" then
    local ok; ok, err = Model.transition(task, "completed"); if not ok then return nil, err end
  end
  task.review = { decision = "accepted", decided_at = now(), attempt = #(task.attempts or {}) }
  self.controller:consume_task_contexts(task, true)
  self.controller:prune_review_history()
  return true
end

function Manager:needs_changes(id)
  local task, err = self:get(id); if not task then return nil, err end
  if task.status ~= "needs_review" and task.status ~= "completed" then return nil, "task cannot request changes from status " .. task.status end
  local ok = true
  if task.status == "needs_review" then ok, err = Model.transition(task, "completed") end
  if not ok then return nil, err end
  task.review = { decision = "needs_changes", decided_at = now(), attempt = #(task.attempts or {}) }
  self.controller:prune_review_history()
  return true
end

function Manager:revert(id, callback)
  local task, err = self:get(id)
  if not task then callback(err, {}); return end
  Tracker.revert(task.result.change_record, function(revert_error, conflicts)
    if not revert_error then
      task.review = { decision = "reverted", decided_at = now(), attempt = #(task.attempts or {}) }
      if task.status == "needs_review" or task.status == "completed" then Model.transition(task, "cancelled") end
      self.controller:prune_review_history()
    end
    callback(revert_error, conflicts)
  end)
end

return Manager
