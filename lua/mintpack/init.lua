local M = {}

local add = require "mintpack.add"

-- Public API
M.add = add.add
M.import = add.import

--- Initialize mintpack.
--- Applies configuration, registers user commands, and installs/loads queued
--- plugins on `VimEnter` (or immediately if startup has already finished).
---@param opts? mintpack.Config
function M.setup(opts)
  local config = require "mintpack.config"
  config.setup(opts)

  if config.get().commands then
    require "mintpack.command"
  end
  require "mintpack.autocmd"
end

--- Open the vim-plug style `[Plugins]` window.
function M.open()
  require("mintpack.ui").open()
end

return M
