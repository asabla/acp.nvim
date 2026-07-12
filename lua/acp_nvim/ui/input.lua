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

local function window_config(buf, opts)
  local width = math.min(opts.width, math.max(1, vim.o.columns - 4))
  local height = math.min(display_rows(buf, width), max_height(opts.max_height))
  return {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    title = " " .. opts.prompt .. " ",
    title_pos = "center",
    footer = " <C-s> send · <C-c> cancel ",
    footer_pos = "center",
  }
end

function M.open(opts, callback)
  vim.validate({
    opts = { opts, "table" },
    callback = { callback, "function" },
    prompt = { opts.prompt, "string" },
    width = { opts.width, "number" },
    max_height = { opts.max_height, "number" },
  })
  local buf = vim.api.nvim_create_buf(false, true)
  local initial = vim.split(opts.default or "", "\n", { plain = true })
  if #initial == 0 then initial = { "" } end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, initial)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "acp-input"
  local win = vim.api.nvim_open_win(buf, true, window_config(buf, opts))
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].breakindent = true

  local finished = false
  local group
  local function finish(value)
    if finished then return end
    finished = true
    if group then pcall(vim.api.nvim_del_augroup_by_id, group) end
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_close(win, true) end
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    callback(value)
  end
  local function submit()
    finish(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
  end
  local function resize()
    if not finished and vim.api.nvim_win_is_valid(win) then vim.api.nvim_win_set_config(win, window_config(buf, opts)) end
  end

  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, desc = desc })
  end
  map({ "n", "i" }, "<C-s>", submit, "Submit ACP input")
  map({ "n", "i" }, "<C-c>", function() finish(nil) end, "Cancel ACP input")
  map("n", "q", function() finish(nil) end, "Cancel ACP input")

  group = vim.api.nvim_create_augroup("acp_nvim_input_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, { group = group, buffer = buf, callback = resize })
  vim.api.nvim_create_autocmd("VimResized", { group = group, callback = resize })
  vim.api.nvim_create_autocmd("BufWriteCmd", { group = group, buffer = buf, callback = submit })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    pattern = tostring(win),
    callback = function() finish(nil) end,
  })
  vim.api.nvim_win_set_cursor(win, { #initial, #initial[#initial] })
  vim.cmd.startinsert()
  return { buf = buf, win = win }
end

return M
