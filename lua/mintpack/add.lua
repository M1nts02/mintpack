local M = {}

local config = require "mintpack.config"
local state = require "mintpack.state"
local utils = require "mintpack.utils"

--- Resolve the full `src` URL for a plugin spec.
---@param src string Short plugin name or full URL/path.
---@return string src
local function resolve_src(src)
  if src:find("://", 1, true) or src:match "^git@" or src:sub(1, 1) == "/" or src:sub(1, 1) == "." then
    return src
  end
  local base_url = config.get().url
  if base_url:sub(-1) ~= "/" then
    base_url = base_url .. "/"
  end
  return base_url .. src
end

--- Derive the plugin directory name the same way Neovim 0.13 `vim.pack` does.
---@param src string Resolved source URL.
---@return string name
local function resolve_name(src)
  local stripped = src:gsub("/+$", ""):gsub("%.git$", "")
  return stripped:match "[^/]+$"
end

--- Register one or more plugin specs.
---
--- Accepts a string (`"user/repo"`), a single spec table (`{ "user/repo", ... }`),
--- or a mixed list of strings and spec tables (`{ "user/a", { "user/b" }, ... }`).
--- Plugins are installed and loaded in list order; duplicate names are merged.
---@param plugin string|table|nil A plugin spec or a list of specs.
---@return mintpack.Spec|nil spec The registered spec (nil if skipped/invalid).
---@return boolean is_new Whether a new plugin entry was created.
function M.add(plugin)
  local opt = type(plugin) == "string" and { plugin } or plugin

  if type(opt) ~= "table" then
    return nil, false
  end

  -- A single spec has at most one positional item (`[1] = src`). Anything else
  -- is a list of specs (tables, strings, or a mix of both).
  if type(opt[1]) == "table" or opt[2] ~= nil then
    for _, item in ipairs(opt) do
      M.add(item)
    end
    return nil, false
  end

  local enabled = opt.enabled
  if type(enabled) == "function" then
    local ok, res = pcall(enabled)
    enabled = ok and res or false
  end
  if enabled == false then
    return nil, false
  end

  local raw_src = type(opt.src) == "string" and opt.src or opt[1]
  if type(raw_src) ~= "string" or raw_src == "" then
    return nil, false
  end

  local src = resolve_src(raw_src)
  local name = type(opt.name) == "string" and opt.name or resolve_name(src)
  local version = opt.version

  local existing = state.specs[name]
  if existing then
    if existing.version == nil and version ~= nil then
      existing.version = version
    end
    if type(opt.priority) == "number" then
      existing.priority = opt.priority
    end
    if existing.build == nil and (type(opt.build) == "function" or type(opt.build) == "string") then
      existing.build = opt.build
    end
    if type(opt.config) == "function" then
      local prev = existing.config
      existing.config = prev and function()
        prev()
        opt.config()
      end or opt.config
    end
    return existing, false
  end

  ---@type mintpack.Spec
  local spec = {
    name = name,
    src = src,
    version = version,
    priority = type(opt.priority) == "number" and opt.priority or 50,
    config = type(opt.config) == "function" and opt.config or nil,
    build = (type(opt.build) == "function" or type(opt.build) == "string") and opt.build or nil,
    data = opt.data,
  }
  state.specs[name] = spec
  table.insert(state.order, name)

  if type(opt.init) == "function" then
    local ok, err = pcall(opt.init)
    if not ok then
      utils.log(vim.log.levels.ERROR, ("init failed for '%s':\n%s"):format(name, tostring(err)))
    end
  end

  return spec, true
end

--- Install dependencies declared in an installed plugin's `pkg.json` (Neovim 0.13+).
---@param name string Plugin name.
---@return boolean added Whether any new dependency specs were registered.
function M.resolve_manifest_deps(name)
  local spec = state.specs[name]
  if not spec or not config.get().manifest then
    return false
  end

  local manifest = spec.manifest
  if type(manifest) ~= "table" or type(manifest.dependencies) ~= "table" then
    return false
  end

  local added = false
  for _, dep in ipairs(manifest.dependencies) do
    if type(dep) == "table" and type(dep.src) == "string" then
      local version = dep.version
      if type(version) == "string" then
        version = version:match "^'(.+)'$" or vim.version.range(version)
      end
      local _, is_new = M.add { dep.src, version = version }
      added = added or is_new
    end
  end
  return added
end

--- Import plugin specs from Lua modules under `lua/<path>/` in the config directory.
---@param paths string|string[] Module path or list of module paths.
function M.import(paths)
  if type(paths) == "string" then
    paths = { paths }
  end
  if type(paths) ~= "table" then
    return
  end

  local config_dir = vim.fn.stdpath "config"

  for _, path in ipairs(paths) do
    if type(path) == "string" then
      local pattern = config_dir .. "/lua/" .. path:gsub("%.", "/")
      local entries = vim.fn.glob(pattern .. "/*", false, true)

      for _, entry in ipairs(entries) do
        local name = vim.fn.fnamemodify(entry, ":t")
        local module_name

        if vim.fn.isdirectory(entry) == 1 and vim.fn.filereadable(entry .. "/init.lua") == 1 then
          module_name = path .. "." .. name
        elseif entry:match "%.lua$" then
          module_name = path .. "." .. vim.fn.fnamemodify(entry, ":t:r")
        end

        if module_name then
          local ok, spec = pcall(require, module_name)
          if ok and spec ~= nil then
            M.add(spec)
          elseif not ok then
            utils.log(vim.log.levels.ERROR, ("failed to import '%s':\n%s"):format(module_name, tostring(spec)))
          end
        end
      end
    end
  end
end

return M
