local M = {}

local function normalize(text) return ((text or ""):gsub("\r\n", "\n"):gsub("\n$", "")) end

local function buffer_text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

local function apply(buf, text, modified)
  local lines = vim.split(normalize(text), "\n", { plain = true })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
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
  local values = { current .. "\n", normalize(base) .. "\n", normalize(incoming) .. "\n" }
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

local function disk_matches(path, incoming)
  local ok, lines = pcall(vim.fn.readfile, path, "b")
  return ok and normalize(table.concat(lines, "\n")) == incoming
end

function M.reconcile(diff, seen)
  if type(diff.path) ~= "string" or diff.path == "" or type(diff.newText) ~= "string" then return end
  local buf = vim.fn.bufnr(diff.path)
  local path = vim.fn.fnamemodify(diff.path, ":p")
  local function matches()
    return buf >= 0 and vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) == path
      and vim.bo[buf].buftype == "" and vim.bo[buf].modifiable
  end
  local incoming = normalize(diff.newText)
  if not matches() or not disk_matches(path, incoming) then return end
  local current = buffer_text(buf)
  if current == incoming then return end
  if not vim.bo[buf].modified then apply(buf, diff.newText, false); return end
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  if seen then
    local fingerprint = vim.fn.sha256(vim.json.encode({ path, tick, diff.oldText or "", diff.newText }))
    if seen[buf] == fingerprint then return end
    seen[buf] = fingerprint
  end
  local function still_current()
    if matches() and vim.api.nvim_buf_get_changedtick(buf) == tick and disk_matches(path, incoming) then return true end
    vim.notify("acp.nvim: skipped stale update for " .. path .. ". Check the buffer and disk before reloading.", vim.log.levels.WARN)
    return false
  end
  vim.ui.select({ "Merge changes", "Keep buffer", "Reload from disk" }, {
    prompt = ("ACP changed %s on disk while its buffer has unsaved changes"):format(diff.path),
  }, function(choice)
    if not choice or choice == "Keep buffer" or not still_current() then return end
    if choice == "Reload from disk" then apply(buf, diff.newText, false)
    elseif choice == "Merge changes" then
      merge(current, diff.oldText or "", diff.newText, function(err, merged)
        if err then vim.notify("acp.nvim: merge refused: " .. err .. "; buffer preserved", vim.log.levels.WARN)
        elseif still_current() then apply(buf, merged, true); vim.notify("acp.nvim: merged disk changes into the unsaved buffer") end
      end)
    end
  end)
end

return M
