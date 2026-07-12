local M = {}

local function normalize(text) return (text or ""):gsub("\n$", "") end

local function buffer_text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

local function apply(buf, text, modified)
  local lines = vim.split(normalize(text), "\n", { plain = true })
  vim.bo[buf].modifiable = true; vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = modified
end

local function write(path, text)
  local fd, err = vim.uv.fs_open(path, "w", 384)
  if not fd then return nil, err end
  vim.uv.fs_write(fd, text, 0); vim.uv.fs_close(fd); return true
end

local function merge(current, base, incoming, callback)
  if vim.fn.executable("git") ~= 1 then return callback("git is unavailable for three-way merge") end
  local paths = { vim.fn.tempname(), vim.fn.tempname(), vim.fn.tempname() }
  local values = { current, base, incoming }
  for index, path in ipairs(paths) do local ok, err = write(path, values[index]); if not ok then return callback(err) end end
  vim.system({ "git", "merge-file", "-p", paths[1], paths[2], paths[3] }, { text = true }, function(result)
    for _, path in ipairs(paths) do pcall(vim.uv.fs_unlink, path) end
    vim.schedule(function()
      if result.code == 0 then callback(nil, result.stdout)
      elseif result.code == 1 then callback("the buffer and harness changes overlap")
      else callback(result.stderr ~= "" and result.stderr or "three-way merge failed") end
    end)
  end)
end

function M.reconcile(diff)
  if not diff.path or diff.newText == nil then return end
  local buf = vim.fn.bufnr(diff.path)
  if buf < 0 or not vim.api.nvim_buf_is_loaded(buf) then return end
  local disk_lines = vim.fn.readfile(diff.path, "b")
  local disk = table.concat(disk_lines, "\n")
  if normalize(disk) ~= normalize(diff.newText) then return end
  local current = buffer_text(buf)
  if normalize(current) == normalize(diff.newText) then vim.bo[buf].modified = false; return end
  if not vim.bo[buf].modified then apply(buf, diff.newText, false); return end
  vim.ui.select({ "Merge changes", "Keep buffer", "Reload from disk" }, {
    prompt = ("ACP changed %s on disk while its buffer has unsaved changes"):format(diff.path),
  }, function(choice)
    if choice == "Reload from disk" then apply(buf, diff.newText, false)
    elseif choice == "Merge changes" then
      merge(current, diff.oldText or "", diff.newText, function(err, merged)
        if err then vim.notify("acp.nvim: merge refused: " .. err .. "; buffer preserved", vim.log.levels.WARN)
        else apply(buf, merged, true); vim.notify("acp.nvim: merged disk changes into the unsaved buffer") end
      end)
    end
  end)
end

return M
