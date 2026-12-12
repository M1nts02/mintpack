local M = {}

local add = require "mintpack.add"
local state = require "mintpack.state"
local utils = require "mintpack.utils"

local levels = vim.log.levels

--- Read `pkg.json` for plugins already on disk and register their dependencies.
---@param packs table<string, vim.pack.PlugData>
---@return boolean added Whether new specs were discovered.
local function resolve_disk_manifests(packs)
  local added = false
  for _, name in ipairs(state.order) do
    local spec = state.specs[name]
    local plug = packs[name]
    if plug and spec.manifest == nil then
      spec.manifest = utils.read_manifest(plug.path) or false
      if type(spec.manifest) == "table" then
        utils.check_engine(name, spec.manifest)
      end
    end
    if add.resolve_manifest_deps(name) then
      added = true
    end
  end
  return added
end

--- Run build hooks for plugins installed since the last flush (once loaded).
function M.flush_builds()
  if vim.tbl_isempty(state.pending_builds) then
    return
  end
  local packs = utils.get_packs()
  local pending = {}
  for name in pairs(state.pending_builds) do
    state.pending_builds[name] = nil
    local spec = state.specs[name]
    local plug = packs[name]
    if spec and spec.build and plug then
      if not plug.active then
        pcall(vim.cmd.packadd, name)
      end
      table.insert(pending, name)
    end
  end
  if #pending > 0 then
    table.sort(pending)
    utils.build(pending)
  end
end

--- Execute queued `config` callbacks in priority order (highest first).
function M.run_configs()
  local packs = utils.get_packs()
  local pending = {}
  for i, name in ipairs(state.order) do
    local spec = state.specs[name]
    local plug = packs[name]
    if spec.config and not state.configured[name] and plug and plug.active then
      pending[#pending + 1] = { name = name, config = spec.config, priority = spec.priority, index = i }
    end
  end

  table.sort(pending, function(a, b)
    if a.priority ~= b.priority then
      return a.priority > b.priority
    end
    return a.index < b.index
  end)

  for _, item in ipairs(pending) do
    state.configured[item.name] = true
    local ok, err = pcall(item.config)
    if not ok then
      utils.log(levels.ERROR, ("config failed for '%s':\n%s"):format(item.name, tostring(err)))
    end
  end
end

--- Install missing plugins and `pkg.json` dependencies, run build hooks, and
--- configure loaded plugins.
---@param opts? { configure?: boolean }
function M.sync(opts)
  if state.syncing then
    return
  end
  opts = opts or {}
  state.syncing = true

  local ok, err = xpcall(function()
    -- Each pass installs current specs; newly installed plugins may declare
    -- further `pkg.json` dependencies that require another pass.
    for _ = 1, 10 do
      resolve_disk_manifests(utils.get_packs())

      local specs = {}
      for _, name in ipairs(state.order) do
        local s = state.specs[name]
        specs[#specs + 1] = { src = s.src, name = s.name, version = s.version, data = s.data }
      end

      local count_before = #state.order
      local ok_add, err_add = pcall(vim.pack.add, specs, { confirm = false, load = true })
      if not ok_add then
        state.errors = vim.tbl_extend("force", state.errors, utils.parse_errors(err_add))
        utils.log(levels.ERROR, "install/load failed:\n" .. tostring(err_add))
      end

      local grew = #state.order > count_before
      local late = resolve_disk_manifests(utils.get_packs())
      if not grew and not late then
        break
      end
    end

    M.flush_builds()
    if opts.configure ~= false then
      M.run_configs()
    end
    state.loaded = true
  end, debug.traceback)

  state.syncing = false
  if not ok then
    utils.log(levels.ERROR, "sync failed:\n" .. tostring(err))
  end
end

return M
