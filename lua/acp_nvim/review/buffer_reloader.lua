local M = {}

local function loaded_buffer(path)
  local bufnr = vim.fn.bufnr(path)
  if bufnr > 0 and vim.api.nvim_buf_is_loaded(bufnr) then return bufnr end
end

function M.reload(record, baseline)
  local result = { reloaded = {}, skipped = {} }
  local reloaded = {}
  for _, item in ipairs(record.files or {}) do
    local absolute = record.root .. "/" .. item.path
    local bufnr = loaded_buffer(absolute)
    if bufnr then
      local before = baseline and baseline.buffers and baseline.buffers[item.path]
      local reason
      if vim.bo[bufnr].modified then
        reason = "buffer has unsaved changes"
      elseif before and vim.api.nvim_buf_get_changedtick(bufnr) ~= before.changedtick then
        reason = "buffer changed during task execution"
      elseif item.status == "D" or not vim.uv.fs_stat(absolute) then
        reason = "file was deleted"
      end
      if reason then
        result.skipped[#result.skipped + 1] = { path = item.path, reason = reason }
      else
        local ok, err = pcall(vim.api.nvim_buf_call, bufnr, function() vim.cmd("silent edit!") end)
        if ok then
          result.reloaded[#result.reloaded + 1] = item.path
          reloaded[item.path] = true
        else
          result.skipped[#result.skipped + 1] = { path = item.path, reason = tostring(err) }
        end
      end
    end
  end
  local conflicts = {}
  for _, path in ipairs(record.buffer_conflicts or {}) do
    if not reloaded[path] then conflicts[#conflicts + 1] = path end
  end
  record.buffer_conflicts = conflicts
  return result
end

return M
