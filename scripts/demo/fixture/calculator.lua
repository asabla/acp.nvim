local M = {}

function M.invoice_total(items)
  local total = 0
  for _, item in ipairs(items) do
    total = total + item.price
  end
  return total
end

return M
