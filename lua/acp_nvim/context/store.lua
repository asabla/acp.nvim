local Store = {}
Store.__index = Store
local Highlights = require("acp_nvim.highlights")

local namespace = vim.api.nvim_create_namespace("acp.nvim.context")

local function source(buf, first, last)
  return table.concat(vim.api.nvim_buf_get_lines(buf, first - 1, last, false), "\n")
end

local function same_load(item)
  return vim.api.nvim_buf_is_loaded(item.buf) and vim.b[item.buf].acp_context_cleanup == item.load_id
end

local function location(item)
  if not same_load(item) or vim.api.nvim_buf_get_name(item.buf) ~= item.path then return end
  local mark = vim.api.nvim_buf_get_extmark_by_id(item.buf, namespace, item.extmark, { details = true })
  if #mark == 0 or mark[3].invalid or not mark[3].end_row then return end
  -- The end is exclusive. A collapsed or inverted mark no longer owns a line.
  local first, last = mark[1] + 1, mark[3].end_row
  if mark[3].end_col > 0 then last = last + 1 end
  if last < first or last > vim.api.nvim_buf_line_count(item.buf) then return end
  return first, last
end

function Store.new()
  Highlights.setup()
  return setmetatable({ items = {}, next_id = 1 }, Store)
end

local function decorate(item, first, last)
  if not first then first, last = location(item) end
  if not first then return end
  item.extmark = vim.api.nvim_buf_set_extmark(item.buf, namespace, first - 1, 0, {
    id = item.extmark,
    end_row = last,
    end_col = 0,
    invalidate = true,
    sign_text = item.staged and "✓" or ">",
    sign_hl_group = item.staged and "AcpNvimStaged" or "AcpNvimSource",
    virt_text = { { item.staged and (" ACP staged %d"):format(item.id) or (" ACP context %d"):format(item.id), item.staged and "AcpNvimStaged" or "AcpNvimSource" } },
    virt_text_pos = "eol",
  })
end

function Store:add(buf, first, last, instruction)
  if not vim.api.nvim_buf_is_loaded(buf) then return nil, "context buffer is not loaded" end
  if vim.api.nvim_buf_get_name(buf) == "" or vim.bo[buf].buftype ~= "" then return nil, "context requires a file-backed buffer" end
  first, last = math.min(first, last), math.max(first, last)
  local line_count = vim.api.nvim_buf_line_count(buf)
  if first < 1 or last > line_count then return nil, "context range is outside the buffer" end
  -- Clear marks on unload and use the autocmd ID to distinguish reused mark IDs.
  if not vim.b[buf].acp_context_cleanup then
    vim.b[buf].acp_context_cleanup = vim.api.nvim_create_autocmd("BufUnload", {
      buffer = buf, once = true,
      callback = function()
        vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
        vim.b[buf].acp_context_cleanup = nil
      end,
    })
  end
  local id = self.next_id
  self.next_id = id + 1
  local item = {
    id = id, buf = buf, path = vim.api.nvim_buf_get_name(buf), load_id = vim.b[buf].acp_context_cleanup,
    start_line = first, end_line = last, instruction = instruction, staged = false,
    changedtick = vim.api.nvim_buf_get_changedtick(buf),
  }
  decorate(item, first, last)
  self.items[#self.items + 1] = item
  return item
end

function Store:list() return self.items end

function Store:get(id)
  for _, item in ipairs(self.items) do if item.id == id then return item end end
end

function Store:stage(id, value)
  local item = self:get(id)
  if not item then return nil, ("unknown context %s"):format(id) end
  item.staged = value == nil and true or value
  decorate(item)
  return true
end

function Store:stage_all(value)
  for _, item in ipairs(self.items) do item.staged = value == nil and true or value; decorate(item) end
end

function Store:remove(id)
  for index, item in ipairs(self.items) do
    if item.id == id then
      if same_load(item) then vim.api.nvim_buf_del_extmark(item.buf, namespace, item.extmark) end
      table.remove(self.items, index)
      return true
    end
  end
  return nil, ("unknown context %s"):format(id)
end

function Store:remove_range(buf, first, last)
  first, last = math.min(first, last), math.max(first, last)
  local ids = {}
  for _, item in ipairs(self.items) do
    if item.buf == buf then
      local item_first, item_last = location(item)
      if item_first and item_first <= last and item_last >= first then ids[#ids + 1] = item.id end
    end
  end
  for _, id in ipairs(ids) do self:remove(id) end
  return #ids
end

function Store:move(id, offset)
  for index, item in ipairs(self.items) do
    if item.id == id then
      local target = math.max(1, math.min(#self.items, index + offset))
      table.remove(self.items, index); table.insert(self.items, target, item)
      return true
    end
  end
  return nil, ("unknown context %s"):format(id)
end

function Store:snapshot(item)
  item = type(item) == "table" and item or self:get(item)
  if not item then return nil, "unknown context" end
  local first, last = location(item)
  if not first then
    return nil, ("stale context %d in %s. Unstage it with x or remove it with d and add the range again."):format(item.id, item.path)
  end
  return {
    path = item.path, start_line = first, end_line = last,
    text = source(item.buf, first, last),
    instruction = item.instruction,
  }
end

local function range_diagnostics(cache, buf, first, last)
  if not cache[buf] then
    cache[buf] = vim.diagnostic.get(buf)
    table.sort(cache[buf], function(a, b)
      if a.lnum ~= b.lnum then return a.lnum < b.lnum end
      return a.col < b.col
    end)
  end
  local messages = {}
  for _, diagnostic in ipairs(cache[buf]) do
    if diagnostic.lnum >= last then break end
    -- Diagnostics are zero-based and end just before the reported end column.
    local finish = diagnostic.end_lnum or diagnostic.lnum
    if finish > diagnostic.lnum and diagnostic.end_col == 0 then finish = finish - 1 end
    if finish >= first - 1 then messages[#messages + 1] = diagnostic.message end
  end
  return messages
end

function Store:freeze_staged()
  local frozen, diagnostics = {}, {}
  for _, item in ipairs(self.items) do
    if item.staged then
      local snapshot, err = self:snapshot(item)
      if not snapshot then return nil, err end
      local first, last, text = snapshot.start_line, snapshot.end_line, snapshot.text
      frozen[#frozen + 1] = {
        id = item.id, path = item.path, start_line = first, end_line = last,
        text = text, hash = vim.fn.sha256(text), instruction = item.instruction,
        diagnostics = range_diagnostics(diagnostics, item.buf, first, last),
      }
    end
  end
  if #frozen == 0 then return nil, "no contexts are staged" end
  return frozen
end

function Store:consume(ids)
  local wanted = {}
  for _, id in ipairs(ids) do wanted[id] = true end
  for index = #self.items, 1, -1 do
    if wanted[self.items[index].id] then self:remove(self.items[index].id) end
  end
end

Store.namespace = namespace
return Store
