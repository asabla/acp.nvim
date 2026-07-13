local M = {}

function M.get()
  local ok, result = pcall(function()
    local snacks = require("snacks")
    assert(type(snacks.win) == "table", "Snacks.win is unavailable")
    assert(type(snacks.layout) == "table" and type(snacks.layout.new) == "function", "Snacks.layout is unavailable")
    assert(type(snacks.picker) == "table" and type(snacks.picker.pick) == "function", "Snacks.picker is unavailable")
    return snacks
  end)
  if ok then return result end
  local reason = tostring(result):match("[^\n]+") or "module unavailable"
  return nil, "Snacks views require folke/snacks.nvim: " .. reason
end

function M.available()
  local snacks, err = M.get()
  return snacks ~= nil, err
end

return M
