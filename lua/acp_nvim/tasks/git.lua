local M = {}

local function run(root, args, callback)
  local command = { "git", "-C", root }
  vim.list_extend(command, args)
  vim.system(command, { text = true }, function(result)
    vim.schedule(function() callback(result.code == 0 and (result.stdout or "") or nil) end)
  end)
end

function M.capture(root, callback)
  if not vim.uv.fs_stat(root .. "/.git") then callback({ is_git = false }); return end
  local result, remaining = { is_git = true }, 3
  local function complete(key, value)
    result[key] = value
    remaining = remaining - 1
    if remaining == 0 then
      result.dirty = result.status and result.status ~= "" or false
      result.diff_hash = vim.fn.sha256((result.status or "") .. "\n" .. (result.diff or ""))
      result.diff = nil
      callback(result)
    end
  end
  run(root, { "rev-parse", "HEAD" }, function(value) complete("head", value and vim.trim(value) or nil) end)
  run(root, { "status", "--porcelain=v1" }, function(value) complete("status", value and vim.trim(value) or nil) end)
  run(root, { "diff", "--binary", "HEAD" }, function(value) complete("diff", value) end)
end

return M
