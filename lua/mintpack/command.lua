local M = {}

local state = require "mintpack.state"
local ui = require "mintpack.ui"
local utils = require "mintpack.utils"

vim.api.nvim_create_user_command("PackUi", function()
  ui.open()
end, { desc = "Open the mintpack plugin window" })

vim.api.nvim_create_user_command("PackInstall", function()
  ui.install()
end, { desc = "Install missing plugins and dependencies" })

vim.api.nvim_create_user_command("PackBuild", function(opts)
  utils.build(opts.fargs)
end, {
  desc = "Build plugins",
  nargs = "*",
  complete = function(arglead, cmdline, cursorpos)
    local names = {}
    for name, spec in pairs(state.specs) do
      if spec.build then
        table.insert(names, name)
      end
    end
    table.sort(names)
    return utils.cmdline_complete(arglead, cmdline, cursorpos, names)
  end,
})

vim.api.nvim_create_user_command("PackClean", function(opts)
  ui.clean(opts.bang)
end, {
  desc = "Uninstall unused plugins (! to skip confirmation)",
  bang = true,
})

vim.api.nvim_create_user_command("PackUninstall", function(opts)
  if #opts.fargs == 0 then
    utils.log(vim.log.levels.WARN, "usage: :PackUninstall[!] {name} [names...]")
    return
  end
  ui.uninstall(opts.fargs, opts.bang)
end, {
  desc = "Uninstall plugins including active ones (! to skip confirmation)",
  nargs = "+",
  bang = true,
  complete = utils.plugins_complete,
})

vim.api.nvim_create_user_command("PackUpdate", function(opts)
  ui.update(opts.fargs, opts.bang)
end, {
  desc = "Install or update plugins (! to skip confirmation)",
  nargs = "*",
  bang = true,
  complete = utils.plugins_complete,
})

vim.api.nvim_create_user_command("PackStatus", function(opts)
  ui.status(opts.bang or nil)
end, {
  desc = "Check plugin status in the plugin window",
  bang = true,
})

vim.api.nvim_create_user_command("PackDiff", function()
  ui.diff()
end, { desc = "Show pending update commits and recent changes" })

return M
