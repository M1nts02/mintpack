local add = require "mintpack.add"
local core = require "mintpack.core"
local state = require "mintpack.state"
local utils = require "mintpack.utils"

local group = vim.api.nvim_create_augroup("Mintpack", { clear = true })

vim.api.nvim_create_autocmd("PackChanged", {
  group = group,
  desc = "Run mintpack build hooks and resolve pkg.json dependencies",
  callback = function(args)
    local data = args.data or {}
    local kind = data.kind
    local name = data.spec and data.spec.name
    if not name then
      return
    end

    local spec = state.specs[name]

    if kind == "install" then
      state.pending_builds[name] = true
      if spec then
        spec.manifest = utils.read_manifest(data.path) or false
        if type(spec.manifest) == "table" then
          utils.check_engine(name, spec.manifest)
        end
        if not state.syncing then
          if add.resolve_manifest_deps(name) then
            vim.schedule(core.sync)
          else
            vim.schedule(core.flush_builds)
          end
        end
      end
    elseif kind == "update" and spec then
      spec.manifest = utils.read_manifest(data.path) or false
      if not data.active then
        pcall(vim.cmd.packadd, name)
      end
      if spec.build then
        utils.build({ name })
      end
      if add.resolve_manifest_deps(name) then
        vim.schedule(core.sync)
      end
    elseif kind == "delete" and spec then
      spec.manifest = nil
    end

    local ok, ui = pcall(require, "mintpack.ui")
    if ok and ui.is_open() then
      ui.on_pack_changed(data)
    end
  end,
})

if vim.v.vim_did_enter == 1 then
  vim.schedule(core.sync)
else
  vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    once = true,
    desc = "Install and configure mintpack plugins",
    callback = core.sync,
  })
end
