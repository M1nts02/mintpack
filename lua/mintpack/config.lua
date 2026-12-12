local M = {}

---@class mintpack.UIConfig
---@field window string Ex command used to open the plugin window (like vim-plug's `g:plug_window`).
---@field preview string Ex command used to open the commit diff preview window (like vim-plug's `g:plug_pwindow`).
---@field fetch_on_status boolean Whether `:PackStatus` fetches remote updates by default.
M.defaults = {
  url = "https://github.com/",
  commands = true,
  manifest = true,
  ui = {
    window = "vertical topleft new",
    preview = "above 12new",
    fetch_on_status = true,
  },
}

local options = vim.deepcopy(M.defaults)

--- Apply user options on top of the defaults.
---@param opts? mintpack.Config
function M.setup(opts)
  options = vim.tbl_deep_extend("force", M.defaults, opts or {})
end

--- Return the current configuration.
---@return mintpack.Config
function M.get()
  return options
end

return M
