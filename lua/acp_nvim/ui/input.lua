local SnacksUI = require("acp_nvim.ui.snacks")
local M = {}

local function max_height(value)
  local available = math.max(1, vim.o.lines - 4)
  if value <= 1 then return math.max(1, math.floor(available * value)) end
  return math.min(available, math.floor(value))
end

local function display_rows(buf, width)
  local rows = 0
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    rows = rows + math.max(1, math.ceil(vim.fn.strdisplaywidth(line) / width))
  end
  return math.max(1, rows)
end

function M.open(opts, callback)
  vim.validate({
    opts = { opts, "table" },
    callback = { callback, "function" },
    prompt = { opts.prompt, "string" },
    width = { opts.width, "number" },
    max_height = { opts.max_height, "number" },
  })
  local snacks, dependency_error = SnacksUI.get()
  if not snacks then
    vim.notify("acp.nvim: " .. dependency_error, vim.log.levels.ERROR)
    callback(nil)
    return nil, dependency_error
  end

  local buf = vim.api.nvim_create_buf(false, true)
  local initial = vim.split(opts.default or "", "\n", { plain = true })
  if #initial == 0 then initial = { "" } end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, initial)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "acp-input"

  local finished = false
  local group
  local view
  local function cleanup()
    if group then pcall(vim.api.nvim_del_augroup_by_id, group); group = nil end
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  end
  local function finish(value)
    if finished then return end
    finished = true
    if view and not view.closed then view:close() end
    cleanup()
    callback(value)
  end
  local function submit()
    finish(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
  end

  local function width()
    return math.min(opts.width, math.max(1, vim.o.columns - 4))
  end
  view = snacks.win({
    buf = buf,
    enter = true,
    position = "float",
    width = width,
    height = function() return math.min(display_rows(buf, width()), max_height(opts.max_height)) end,
    min_height = 1,
    max_height = max_height(opts.max_height),
    border = "rounded",
    title = " " .. opts.prompt .. " ",
    title_pos = "center",
    footer = " <C-s> send · <C-c> cancel ",
    footer_pos = "center",
    fixbuf = true,
    wo = { wrap = true, linebreak = true, breakindent = true },
    on_close = function()
      if not finished then
        finished = true
        cleanup()
        callback(nil)
      end
    end,
  })

  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, desc = desc })
  end
  map({ "n", "i" }, "<C-s>", submit, "Submit ACP input")
  map({ "n", "i" }, "<C-c>", function() finish(nil) end, "Cancel ACP input")
  map("n", "q", function() finish(nil) end, "Cancel ACP input")

  group = vim.api.nvim_create_augroup("acp_nvim_input_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    buffer = buf,
    callback = function() if not finished and view and not view.closed then view:update() end end,
  })
  vim.api.nvim_create_autocmd("VimResized", {
    group = group,
    callback = function() if not finished and view and not view.closed then view:update() end end,
  })
  vim.api.nvim_create_autocmd("BufWriteCmd", { group = group, buffer = buf, callback = submit })
  vim.api.nvim_win_set_cursor(view.win, { #initial, #initial[#initial] })
  vim.cmd.startinsert()
  return { buf = buf, win = view.win, view = view }
end

return M
