local M = {}

local function strip_trailing(path)
  if path == "/" then return path end
  return path:gsub("[/\\]+$", "")
end

function M.canonical(path)
  if type(path) ~= "string" or path == "" then return nil, "workspace path must be a non-empty string" end
  local absolute = vim.fn.fnamemodify(vim.fn.expand(path), ":p")
  local resolved = vim.uv.fs_realpath(absolute) or absolute
  return strip_trailing(vim.fs.normalize(resolved))
end

local function git_root(path)
  local directory = vim.fn.isdirectory(path) == 1 and path or vim.fs.dirname(path)
  local marker = vim.fs.find(".git", { path = directory, upward = true, limit = 1 })[1]
  return marker and vim.fs.dirname(marker) or nil
end

function M.resolve(paths, fallback)
  local fallback_workspace, fallback_error = M.canonical(fallback or vim.fn.getcwd())
  if not fallback_workspace then return nil, fallback_error end
  local workspace
  for _, path in ipairs(paths or {}) do
    local candidate = M.canonical(git_root(path) or fallback_workspace)
    if workspace and candidate ~= workspace then
      return nil, ("contexts span multiple workspaces: %s and %s"):format(workspace, candidate)
    end
    workspace = candidate
  end
  return workspace or fallback_workspace
end

function M.current(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_name(buf) or ""
  if name ~= "" and not name:match("^acp://") then return M.resolve({ name }, vim.fn.getcwd()) end
  return M.canonical(vim.fn.getcwd())
end

return M
