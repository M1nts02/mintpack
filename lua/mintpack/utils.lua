local M = {}

local state = require "mintpack.state"

local levels = vim.log.levels

--- Notify the user with a `mintpack:` prefix.
---@param level integer `vim.log.levels` value.
---@param msg string Message text.
function M.log(level, msg)
  vim.notify("mintpack: " .. msg, level)
end

--- Read and decode `pkg.json` from a plugin directory.
---@param path string Plugin root directory.
---@return vim.pack.Manifest|nil manifest Decoded manifest, or `nil` if absent/invalid.
function M.read_manifest(path)
  local fd = io.open(vim.fs.joinpath(path, "pkg.json"), "r")
  if not fd then
    return nil
  end
  local content = fd:read "*a"
  fd:close()
  local ok, manifest = pcall(vim.json.decode, content)
  if ok and type(manifest) == "table" then
    return manifest
  end
  return nil
end

--- Warn if a plugin's `engines.nvim` requirement is not satisfied.
---@param name string Plugin name.
---@param manifest vim.pack.Manifest|nil Plugin manifest.
function M.check_engine(name, manifest)
  local req = manifest and manifest.engines and manifest.engines.nvim
  if type(req) ~= "string" then
    return
  end
  local ok, range = pcall(vim.version.range, req)
  if ok and range and not range:has(vim.version()) then
    M.log(levels.WARN, ("'%s' requires Neovim %s (current: %s)"):format(name, tostring(range), tostring(vim.version())))
  end
end

--- Return installed/managed plugins indexed by name.
---@param opts? vim.pack.keyset.get Options passed to `vim.pack.get()`.
---@return table<string, vim.pack.PlugData> packs Map of plugin name to pack data.
function M.get_packs(opts)
  local ok, list = pcall(vim.pack.get, nil, opts or { info = false })
  local map = {}
  if ok and type(list) == "table" then
    for _, plug in ipairs(list) do
      if plug.spec and plug.spec.name then
        map[plug.spec.name] = plug
      end
    end
  end
  return map
end

--- Extract per-plugin error messages from a `vim.pack.add()` error string.
---@param err any Error value from `pcall(vim.pack.add, ...)`.
---@return table<string, string> errors Map of plugin name to error text.
function M.parse_errors(err)
  local out = {}
  if type(err) ~= "string" then
    return out
  end
  for name, msg in err:gmatch "`([^`]+)`:\n(.-)\n\n" do
    out[name] = vim.trim(msg)
  end
  local last_name, last_msg = err:match "`([^`]+)`:\n(.+)$"
  if last_name then
    out[last_name] = vim.trim(last_msg)
  end
  return out
end

--- Filter command-line completion candidates by prefix.
---@param arglead string Leading portion of the argument being completed.
---@param _cmdline string Full command line (unused).
---@param _cursorpos number Cursor position in the command line (unused).
---@param plist string[] List of candidate strings.
---@return string[] Matching candidates.
function M.cmdline_complete(arglead, _cmdline, _cursorpos, plist)
  local result = {}
  for _, p in ipairs(plist) do
    if p and (arglead == "" or p:find(arglead, 1, true) == 1) then
      table.insert(result, p)
    end
  end
  return result
end

--- Complete plugin names managed by `vim.pack`.
---@param arglead string The leading portion of the argument.
---@param cmdline string Full command line.
---@param cursorpos number Cursor position.
---@return string[] Matching plugin names.
function M.plugins_complete(arglead, cmdline, cursorpos)
  local names = {}
  for name in pairs(M.get_packs()) do
    table.insert(names, name)
  end
  table.sort(names)
  return M.cmdline_complete(arglead, cmdline, cursorpos, names)
end

--- Delete inactive plugins managed by `vim.pack`, optionally asking first.
---@param force? boolean Skip confirmation prompt.
function M.clean(force)
  local inactive = {}
  for name, plug in pairs(M.get_packs()) do
    if not plug.active then
      table.insert(inactive, name)
    end
  end
  table.sort(inactive)

  if #inactive == 0 then
    M.log(levels.INFO, "no inactive plugins to uninstall")
    return
  end

  if not force then
    local msg = ("Delete %d inactive plugin(s)?\n%s"):format(#inactive, table.concat(inactive, ", "))
    if vim.fn.confirm(msg, "&Yes\n&No", 2) ~= 1 then
      return
    end
  end

  vim.pack.del(inactive)
end

--- Run build hooks for the given plugins, or all plugins with a `build` hook.
--- Supports Lua functions, `":ExCommand"`, `"!async shell"`, and sync shell strings.
---@param names string[] Plugin names; empty means all plugins with build hooks.
function M.build(names)
  if type(names) ~= "table" then
    names = {}
  end
  if #names == 0 then
    for _, name in ipairs(state.order) do
      if state.specs[name].build then
        table.insert(names, name)
      end
    end
  end

  local packs = M.get_packs()

  for _, name in ipairs(names) do
    local spec = state.specs[name]
    local build = spec and spec.build
    local plug = packs[name]

    if not build then
      M.log(levels.WARN, ("no build hook for '%s'"):format(name))
    elseif not plug or vim.fn.isdirectory(plug.path) ~= 1 then
      M.log(levels.WARN, ("skipping build for '%s' (not installed)"):format(name))
    elseif type(build) == "function" then
      local ok, err = pcall(build, { name = name, path = plug.path, spec = spec })
      if ok then
        M.log(levels.INFO, "built " .. name)
      else
        M.log(levels.ERROR, ("build failed for '%s':\n%s"):format(name, tostring(err)))
      end
    elseif type(build) == "string" then
      local first = build:sub(1, 1)
      if first == ":" then
        local ok, err = pcall(vim.cmd, build:sub(2))
        if ok then
          M.log(levels.INFO, "built " .. name)
        else
          M.log(levels.ERROR, ("build failed for '%s':\n%s"):format(name, tostring(err)))
        end
      elseif first == "!" then
        local cmd = build:sub(2)
        M.log(levels.INFO, ("building %s: %s"):format(name, cmd))
        vim.system({ vim.o.shell, vim.o.shellcmdflag, cmd }, { cwd = plug.path, text = true }, function(res)
          vim.schedule(function()
            if res.code == 0 then
              M.log(levels.INFO, "built " .. name)
            else
              local out = res.stderr ~= "" and res.stderr or res.stdout
              M.log(levels.ERROR, ("build failed for '%s' (exit %d):\n%s"):format(name, res.code, out))
            end
          end)
        end)
      else
        M.log(levels.INFO, ("building %s: %s"):format(name, build))
        local res = vim.system({ vim.o.shell, vim.o.shellcmdflag, build }, { cwd = plug.path, text = true }):wait()
        if res.code == 0 then
          M.log(levels.INFO, "built " .. name)
        else
          local out = res.stderr ~= "" and res.stderr or res.stdout
          M.log(levels.ERROR, ("build failed for '%s' (exit %d):\n%s"):format(name, res.code, out))
        end
      end
    end
  end
end

return M
