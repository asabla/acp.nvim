local M = {}

function M.check()
  vim.health.start("acp.nvim")
  if vim.fn.has("nvim-0.10") == 1 then vim.health.ok("Neovim 0.10 or newer")
  else vim.health.error("Neovim 0.10 or newer is required") end
  local ok, app = pcall(require, "acp_nvim")
  local config = ok and app._state and app._state.config or require("acp_nvim.config").defaults
  local harness = require("acp_nvim.harnesses").get(config.harness)
  local executable = harness and harness.command[1]
  if executable and vim.fn.executable(executable) == 1 then vim.health.ok(("%s executable: %s"):format(config.harness, executable))
  else vim.health.error(("Missing %s executable: %s"):format(config.harness, executable or "unknown")) end
  if config.ui.backend == "telescope" then
    local available, telescope_error = require("acp_nvim.ui.telescope").available()
    if available then vim.health.ok("Telescope view backend is available")
    else vim.health.error("ui.backend is 'telescope', but telescope.nvim is unavailable: " .. telescope_error) end
  end
  vim.health.info("ACP processes start lazily; setup() does not connect")
end

return M
