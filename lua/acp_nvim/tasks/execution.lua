local Anchor = require("acp_nvim.tasks.anchor")
local Prompt = require("acp_nvim.tasks.prompt")
local ChangeTracker = require("acp_nvim.review.change_tracker")
local BufferReloader = require("acp_nvim.review.buffer_reloader")
local Reported = require("acp_nvim.review.reported")

local M = {}

local function buffer_baselines(task)
  local result = {}
  for _, anchor in ipairs(task.anchors or (task.anchor and { task.anchor }) or {}) do
    local current = Anchor.current(anchor)
    if current.bufnr then
      result[#result + 1] = {
        path = anchor.path, bufnr = current.bufnr,
        changedtick = vim.api.nvim_buf_get_changedtick(current.bufnr), modified = vim.bo[current.bufnr].modified,
      }
    end
  end
  return result
end

function M.run(app, task, done)
  local finished = false
  local function finish(err, result)
    if finished then return end
    finished = true
    if err then
      local message = "Task failed: " .. tostring(err)
      app.state.transcript:add("error", { text = message, session_id = task.session_id })
      app.notify(message, vim.log.levels.ERROR)
    end
    done(err, result)
  end
  local prompt, prompt_meta = Prompt.build(task, app.config.prompt)
  if not prompt then finish(prompt_meta); return end
  local target_buffer_baselines = buffer_baselines(task)
  local relevant_paths, seen_paths = {}, {}
  for _, anchor in ipairs(task.anchors or (task.anchor and { task.anchor }) or {}) do
    if not seen_paths[anchor.path] then seen_paths[anchor.path] = true; relevant_paths[#relevant_paths + 1] = anchor.path end
  end
  ChangeTracker.capture(task.project_root, relevant_paths, function(change_baseline)
    if change_baseline.kind == "error" then finish(change_baseline.error); return end
    task.base_git_head = change_baseline.head
    local transcript_start = #app.state.transcript.entries
    app.ensure_connection(task.provider, function(connection_error)
      if connection_error then finish(connection_error); return end
      local function send_prompt()
        local session = app.state.sessions and app.state.sessions:active()
        task.session_id = session and session.id or nil
        local request, prompt_error = app.state.sessions:prompt(prompt, function(err, result)
          local conflict = false
          for _, baseline in ipairs(target_buffer_baselines) do
            if vim.api.nvim_buf_is_valid(baseline.bufnr) and vim.api.nvim_buf_get_changedtick(baseline.bufnr) ~= baseline.changedtick then
              conflict = true; break
            end
          end
          ChangeTracker.finish(change_baseline, function(change_record)
            local buffer_reload = { reloaded = {}, skipped = {} }
            if app.config.reload_changed_buffers then
              buffer_reload = BufferReloader.reload(change_record, change_baseline)
              if #buffer_reload.reloaded > 0 then
                app.notify(("reloaded %d changed buffer%s"):format(
                  #buffer_reload.reloaded,
                  #buffer_reload.reloaded == 1 and "" or "s"
                ))
              end
            end
            local events = {}
            for index = transcript_start + 1, #app.state.transcript.entries do events[#events + 1] = app.state.transcript.entries[index] end
            local reported = Reported.extract(events, task.project_root)
            local task_result = {
              prompt_result = result, change_record = change_record, reported = reported,
              discrepancies = Reported.compare(reported, change_record),
              prompt_metadata = { buffer_changedticks = prompt_meta.buffer_changedticks, diagnostics = prompt_meta.diagnostics },
              buffer_reload = buffer_reload,
              possible_buffer_conflict = conflict or #(change_record.buffer_conflicts or {}) > 0,
            }
            if task_result.possible_buffer_conflict then
              app.state.transcript:add("warning", { text = "A loaded buffer diverged during task execution; review before accepting", session_id = task.session_id })
            end
            finish(err, task_result)
          end)
        end)
        if not request then finish(prompt_error) end
      end
      local function send()
        if not task.model then send_prompt(); return end
        local request, model_error = app.state.sessions:set_model(task.model, function(err)
          if err then finish(("cannot select model %q: %s"):format(task.model, err)); return end
          send_prompt()
        end)
        if not request then finish(("cannot select model %q: %s"):format(task.model, model_error)) end
      end
      local current = app.state.sessions and app.state.sessions:active()
      if task.session_policy == "current" and current and current.status == "ready" then send()
      else
        app.state.sessions:create(task.project_root, function(session_error, session)
          if session_error then finish(session_error); return end
          task.session_id = session.id
          send()
        end)
      end
    end)
  end)
end

return M
