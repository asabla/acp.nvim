local M = {}

local MAX_FILES = 200
local MAX_FILE_SIZE = 1024 * 1024
local MAX_PATCH_SIZE = 2 * 1024 * 1024

local function run(root, args, callback, stdin)
  local command = { "git", "-C", root }
  vim.list_extend(command, args)
  vim.system(command, { text = true, stdin = stdin }, function(result)
    vim.schedule(function() callback(result.code == 0 and (result.stdout or "") or nil, result.stderr, result.code) end)
  end)
end

local function parallel(root, commands, callback)
  local result, remaining = {}, 0
  for key, args in pairs(commands) do
    remaining = remaining + 1
    run(root, args, function(stdout) result[key] = stdout; remaining = remaining - 1; if remaining == 0 then callback(result) end end)
  end
end

local function lines(text)
  local result = {}
  for line in (text or ""):gmatch("[^\r\n]+") do result[#result + 1] = line end
  return result
end

local function name_status(text)
  local result = {}
  for _, line in ipairs(lines(text)) do
    local fields = vim.split(line, "\t", { plain = true })
    if #fields >= 2 then result[#result + 1] = { status = fields[1]:sub(1, 1), path = fields[#fields] } end
  end
  return result
end

local function set_from_status(text)
  local result = {}
  for _, item in ipairs(name_status(text)) do result[item.path] = true end
  return result
end

local function read_file(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" then return nil end
  if stat.size > MAX_FILE_SIZE then return { hash = "oversize:" .. stat.size, size = stat.size } end
  local fd = vim.uv.fs_open(path, "r", 438); if not fd then return nil end
  local content = vim.uv.fs_read(fd, stat.size, 0); vim.uv.fs_close(fd)
  return { hash = vim.fn.sha256(content or ""), content = content, size = stat.size }
end

local function snapshot_paths(root, paths)
  local result, count = {}, 0
  for _, relative in ipairs(paths or {}) do
    if count >= MAX_FILES then break end
    if not result[relative] then result[relative], count = read_file(root .. "/" .. relative), count + 1 end
  end
  return result
end

local function buffer_snapshot(root)
  local result = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) then
      local path = vim.api.nvim_buf_get_name(bufnr)
      if path ~= "" and vim.fs.normalize(path):sub(1, #vim.fs.normalize(root) + 1) == vim.fs.normalize(root) .. "/" then
        local relative = vim.fs.normalize(path):sub(#vim.fs.normalize(root) + 2)
        local content = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
        if vim.bo[bufnr].eol then content = content .. "\n" end
        result[relative] = { bufnr = bufnr, changedtick = vim.api.nvim_buf_get_changedtick(bufnr), modified = vim.bo[bufnr].modified, hash = vim.fn.sha256(content) }
      end
    end
  end
  return result
end

local function scan(root)
  local paths = {}
  local function walk(dir, relative, depth)
    if depth > 8 or #paths >= MAX_FILES then return end
    local iterator = vim.fs.dir(dir)
    if not iterator then return end
    for name, kind in iterator do
      if name ~= ".git" then
        local child_relative = relative == "" and name or relative .. "/" .. name
        if kind == "directory" then walk(dir .. "/" .. name, child_relative, depth + 1)
        elseif kind == "file" then paths[#paths + 1] = child_relative end
        if #paths >= MAX_FILES then return end
      end
    end
  end
  walk(root, "", 0)
  return snapshot_paths(root, paths), #paths >= MAX_FILES
end

local function filesystem_baseline(root, extra)
  local files, truncated = scan(root)
  return vim.tbl_extend("force", {
    kind = "filesystem", root = root, files = files, truncated = truncated, buffers = buffer_snapshot(root),
  }, extra or {})
end

function M.capture(root, relevant_paths, callback)
  run(root, { "rev-parse", "--is-inside-work-tree" }, function(inside)
    if not inside then
      callback(filesystem_baseline(root))
      return
    end
    run(root, { "rev-parse", "--verify", "HEAD" }, function(head, head_error)
      if not head then
        run(root, { "symbolic-ref", "-q", "HEAD" }, function(unborn_head)
          if unborn_head then callback(filesystem_baseline(root, { git_unborn = true }))
          else callback({ kind = "error", root = root, error = "cannot resolve Git HEAD: " .. tostring(head_error) }) end
        end)
        return
      end
      run(root, { "stash", "create", "acp.nvim baseline" }, function(baseline_ref, baseline_error)
        if baseline_ref == nil then
          callback({ kind = "error", root = root, error = "cannot capture Git worktree baseline: " .. tostring(baseline_error) })
          return
        end
        parallel(root, {
          status = { "status", "--porcelain=v1" },
          staged = { "diff", "--cached", "--name-status" }, staged_patch = { "diff", "--cached", "--binary" },
          unstaged = { "diff", "--name-status" }, untracked = { "ls-files", "--others", "--exclude-standard" },
        }, function(result)
          local untracked = lines(result.untracked)
          local snapshots = snapshot_paths(root, untracked)
          for _, path in ipairs(relevant_paths or {}) do
            local relative = vim.fs.normalize(path):sub(1, #vim.fs.normalize(root) + 1) == vim.fs.normalize(root) .. "/"
              and vim.fs.normalize(path):sub(#vim.fs.normalize(root) + 2) or path
            if not snapshots[relative] then snapshots[relative] = read_file(root .. "/" .. relative) end
          end
          callback({
            kind = "git", root = root, head = vim.trim(head),
            baseline_ref = vim.trim(baseline_ref) ~= "" and vim.trim(baseline_ref) or vim.trim(head),
            status = result.status or "", dirty_files = set_from_status((result.staged or "") .. (result.unstaged or "")),
            staged_files = set_from_status(result.staged), unstaged_files = set_from_status(result.unstaged),
            staged_patch = result.staged_patch or "",
            untracked_files = untracked, snapshots = snapshots, buffers = buffer_snapshot(root),
          })
        end)
      end)
    end)
  end)
end

local function divergence(root, baseline, changed)
  local result = {}
  for _, item in ipairs(changed) do
    local path, bufnr = root .. "/" .. item.path, vim.fn.bufnr(root .. "/" .. item.path)
    if bufnr > 0 and vim.api.nvim_buf_is_loaded(bufnr) then
      local buffer_text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
      if vim.bo[bufnr].eol then buffer_text = buffer_text .. "\n" end
      local disk = read_file(path)
      if vim.bo[bufnr].modified or not disk or vim.fn.sha256(buffer_text) ~= disk.hash then result[#result + 1] = item.path end
    end
  end
  for path, before in pairs(baseline.buffers or {}) do
    if before.bufnr and vim.api.nvim_buf_is_valid(before.bufnr) and vim.api.nvim_buf_is_loaded(before.bufnr)
      and vim.api.nvim_buf_get_changedtick(before.bufnr) ~= before.changedtick then
      local found = false; for _, existing in ipairs(result) do if existing == path then found = true end end
      if not found then result[#result + 1] = path end
    end
  end
  return result
end

function M.finish(baseline, callback)
  if baseline.kind == "error" then callback({ kind = "error", root = baseline.root, files = {}, buffer_conflicts = {}, error = baseline.error }); return end
  if baseline.kind == "filesystem" then
    local current, truncated = scan(baseline.root)
    local changed = {}
    local all = {}; for path in pairs(baseline.files) do all[path] = true end; for path in pairs(current) do all[path] = true end
    for path in pairs(all) do
      local before, after = baseline.files[path], current[path]
      if not before then changed[#changed + 1] = { path = path, status = "A" }
      elseif not after then changed[#changed + 1] = { path = path, status = "D" }
      elseif before.hash ~= after.hash then changed[#changed + 1] = { path = path, status = "M" } end
    end
    local post_hashes = {}
    for _, item in ipairs(changed) do post_hashes[item.path] = current[item.path] or vim.NIL end
    callback({
      kind = "filesystem", root = baseline.root, files = changed, baseline_files = baseline.files,
      post_hashes = post_hashes, truncated = baseline.truncated or truncated,
      buffer_conflicts = divergence(baseline.root, baseline, changed),
    })
    return
  end
  parallel(baseline.root, {
    changed = { "diff", "--name-status", baseline.baseline_ref }, patch = { "diff", "--binary", baseline.baseline_ref },
    staged = { "diff", "--cached", "--name-status" }, unstaged = { "diff", "--name-status" },
    staged_patch = { "diff", "--cached", "--binary" },
    untracked = { "ls-files", "--others", "--exclude-standard" },
  }, function(result)
    local changed = name_status(result.changed)
    local baseline_untracked = {}; for _, path in ipairs(baseline.untracked_files or {}) do baseline_untracked[path] = true end
    local current_untracked = lines(result.untracked)
    for _, path in ipairs(current_untracked) do
      local before, after = baseline.snapshots[path], read_file(baseline.root .. "/" .. path)
      if not baseline_untracked[path] then changed[#changed + 1] = { path = path, status = "A", untracked = true }
      elseif before and after and before.hash ~= after.hash then changed[#changed + 1] = { path = path, status = "M", untracked = true } end
    end
    for path in pairs(baseline_untracked) do if not vim.tbl_contains(current_untracked, path) then changed[#changed + 1] = { path = path, status = "D", untracked = true } end end
    local post_hashes, overlap, revert_snapshots = {}, {}, {}
    for _, item in ipairs(changed) do
      post_hashes[item.path] = read_file(baseline.root .. "/" .. item.path) or vim.NIL
      if baseline.dirty_files[item.path] or baseline_untracked[item.path] then overlap[#overlap + 1] = item.path end
      if item.untracked and baseline.snapshots[item.path] then revert_snapshots[item.path] = baseline.snapshots[item.path] end
    end
    local staged, unstaged = set_from_status(result.staged), set_from_status(result.unstaged)
    local staged_introduced, unstaged_introduced = {}, {}
    for path in pairs(staged) do if not baseline.staged_files[path] then staged_introduced[#staged_introduced + 1] = path end end
    for path in pairs(unstaged) do if not baseline.unstaged_files[path] then unstaged_introduced[#unstaged_introduced + 1] = path end end
    local patch = result.patch or ""
    callback({
      kind = "git", head = baseline.head, baseline_ref = baseline.baseline_ref, files = changed,
      patch = #patch <= MAX_PATCH_SIZE and patch or nil, patch_oversize = #patch > MAX_PATCH_SIZE,
      post_hashes = post_hashes, overlap = overlap, staged_introduced = staged_introduced,
      unstaged_introduced = unstaged_introduced, baseline_snapshots = revert_snapshots,
      staging_changed = (result.staged_patch or "") ~= (baseline.staged_patch or ""),
      buffer_conflicts = divergence(baseline.root, baseline, changed), root = baseline.root,
    })
  end)
end

local function current_matches(record)
  local conflicts = {}
  for path, expected in pairs(record.post_hashes or {}) do
    local current = read_file(record.root .. "/" .. path)
    if expected == vim.NIL then expected = nil end
    if (not expected and current) or (expected and (not current or expected.hash ~= current.hash)) then conflicts[#conflicts + 1] = path end
    local bufnr = vim.fn.bufnr(record.root .. "/" .. path)
    if bufnr > 0 and vim.api.nvim_buf_is_loaded(bufnr) then
      local content = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
      if vim.bo[bufnr].eol then content = content .. "\n" end
      if vim.bo[bufnr].modified or (current and vim.fn.sha256(content) ~= current.hash) then
        conflicts[#conflicts + 1] = path .. " (buffer diverged from disk)"
      end
    end
  end
  return #conflicts == 0, conflicts
end

local function write_file(path, content)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local fd = vim.uv.fs_open(path, "w", 420); if not fd then return nil end
  vim.uv.fs_write(fd, content, 0); vim.uv.fs_close(fd); return true
end

function M.revert(record, callback)
  local safe, conflicts = current_matches(record)
  if not safe then callback("unsafe revert refused; later changes detected", conflicts); return end
  if record.kind == "filesystem" then
    for _, item in ipairs(record.files or {}) do
      local before = record.baseline_files[item.path]
      if before and not before.content then callback("safe revert unavailable: original file content was not retained", { item.path }); return end
    end
    for _, item in ipairs(record.files or {}) do
      local before = record.baseline_files[item.path]
      if before and before.content then write_file(record.root .. "/" .. item.path, before.content)
      elseif not before then vim.uv.fs_unlink(record.root .. "/" .. item.path) end
    end
    callback(nil, {})
    return
  end
  if record.staging_changed then callback("safe revert unavailable: the task changed the Git index", {}); return end
  if record.patch_oversize or not record.patch then callback("safe revert unavailable: task patch was not retained", {}); return end
  for _, item in ipairs(record.files or {}) do
    local before = item.untracked and record.baseline_snapshots[item.path] or nil
    if before and not before.content then callback("safe revert unavailable: original untracked file content was not retained", { item.path }); return end
  end
  local function restore_untracked()
    for _, item in ipairs(record.files or {}) do
      if item.untracked then
        local before = record.baseline_snapshots[item.path]
        if before and before.content then write_file(record.root .. "/" .. item.path, before.content)
        elseif not before then vim.uv.fs_unlink(record.root .. "/" .. item.path) end
      end
    end
    callback(nil, {})
  end
  if record.patch == "" then restore_untracked(); return end
  run(record.root, { "apply", "--reverse", "--binary", "-" }, function(_, stderr, code)
    if code ~= 0 then callback("reverse patch failed: " .. tostring(stderr), {}); return end
    restore_untracked()
  end, record.patch)
end

return M
