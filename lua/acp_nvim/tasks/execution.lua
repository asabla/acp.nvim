local Anchor = require("acp_nvim.tasks.anchor")
local Git = require("acp_nvim.tasks.git")
local Prompt = require("acp_nvim.tasks.prompt")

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
  task.metadata.buffer_baseline = buffer_baseline(task)
  Git.capture(task.project_root, function(git_state)
    task.base_git_head = git_state.head
    task.metadata.git_baseline = git_state
    app.ensure_connection(task.provider, function(connection_error)
      if connection_error then done(connection_error); return end
      local function send()
        local session = app.state.sessions and app.state.sessions:active()
        task.session_id = session and session.id or nil
        local request, prompt_error = app.state.sessions:prompt(prompt, function(err, result)
          local baseline = task.metadata.buffer_baseline
          local conflict = baseline and vim.api.nvim_buf_is_valid(baseline.bufnr)
            and vim.api.nvim_buf_get_changedtick(baseline.bufnr) ~= baseline.changedtick
          local task_result = {
            prompt_result = result,
            git_baseline = git_state,
            prompt_metadata = { buffer_changedtick = prompt_meta.buffer_changedtick, diagnostics = prompt_meta.diagnostics },
            possible_buffer_conflict = conflict or false,
          }
          if conflict then app.state.transcript:add("warning", { text = "Target buffer changed while task was running; review for conflicts" }) end
          done(err, task_result)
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
