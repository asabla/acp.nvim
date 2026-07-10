local Anchor = require("acp_nvim.tasks.anchor")
local Prompt = require("acp_nvim.tasks.prompt")
local ChangeTracker = require("acp_nvim.review.change_tracker")
local Reported = require("acp_nvim.review.reported")

local M = {}

local function buffer_baseline(task)
  local current = Anchor.current(task.anchor)
  return current.bufnr and {
    bufnr = current.bufnr,
    changedtick = vim.api.nvim_buf_get_changedtick(current.bufnr),
    modified = vim.bo[current.bufnr].modified,
  } or nil
end

function M.run(app, task, done)
  local prompt, prompt_meta = Prompt.build(task)
  if not prompt then done(prompt_meta); return end
  local target_buffer_baseline = buffer_baseline(task)
  ChangeTracker.capture(task.project_root, { task.anchor and task.anchor.path }, function(change_baseline)
    if change_baseline.kind == "error" then done(change_baseline.error); return end
    task.base_git_head = change_baseline.head
    local transcript_start = #app.state.transcript.entries
    app.ensure_connection(task.provider, function(connection_error)
      if connection_error then done(connection_error); return end
      local function send()
        local session = app.state.sessions and app.state.sessions:active()
        task.session_id = session and session.id or nil
        local request, prompt_error = app.state.sessions:prompt(prompt, function(err, result)
          local baseline = target_buffer_baseline
          local conflict = baseline and vim.api.nvim_buf_is_valid(baseline.bufnr)
            and vim.api.nvim_buf_get_changedtick(baseline.bufnr) ~= baseline.changedtick
          ChangeTracker.finish(change_baseline, function(change_record)
            local events = {}
            for index = transcript_start + 1, #app.state.transcript.entries do events[#events + 1] = app.state.transcript.entries[index] end
            local reported = Reported.extract(events, task.project_root)
            local task_result = {
              prompt_result = result, change_record = change_record, reported = reported,
              discrepancies = Reported.compare(reported, change_record),
              prompt_metadata = { buffer_changedtick = prompt_meta.buffer_changedtick, diagnostics = prompt_meta.diagnostics },
              possible_buffer_conflict = conflict or #(change_record.buffer_conflicts or {}) > 0,
            }
            if task_result.possible_buffer_conflict then
              app.state.transcript:add("warning", { text = "A loaded buffer diverged during task execution; review before accepting", session_id = task.session_id })
            end
            done(err, task_result)
          end)
        end)
        if not request then done(prompt_error) end
      end
      local current = app.state.sessions and app.state.sessions:active()
      if task.session_policy == "current" and current and current.status == "ready" then send()
      else
        app.state.sessions:create(task.project_root, function(session_error, session)
          if session_error then done(session_error); return end
          task.session_id = session.id
          send()
        end)
      end
    end)
  end)
end

return M
