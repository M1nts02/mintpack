local M = {}

local config = require "mintpack.config"
local core = require "mintpack.core"
local state = require "mintpack.state"
local utils = require "mintpack.utils"

local api = vim.api
local levels = vim.log.levels
local ns = api.nvim_create_namespace "mintpack.ui"

local hl_links = {
  MintpackHeader = "Title",
  MintpackProgress = "Repeat",
  MintpackSection = "Type",
  MintpackBullet = "Special",
  MintpackName = "Label",
  MintpackOk = "DiagnosticOk",
  MintpackInstall = "Function",
  MintpackUpdate = "DiagnosticInfo",
  MintpackDeleted = "Comment",
  MintpackError = "DiagnosticError",
  MintpackSha = "Identifier",
  MintpackHint = "Comment",
}

local buf, win, preview_win
local view = "status"
local packs = {}
local results = {}
local errors = {}
local failed = {}
local line_names = {}
local commit_lines = {}
local busy = false

local function define_highlights()
  for group, link in pairs(hl_links) do
    api.nvim_set_hl(0, group, { link = link, default = true })
  end
end

function M.is_open()
  return win ~= nil and api.nvim_win_is_valid(win)
end

function M.close()
  if preview_win and api.nvim_win_is_valid(preview_win) then
    api.nvim_win_close(preview_win, true)
  end
  preview_win = nil
  if M.is_open() then
    api.nvim_win_close(win, true)
  end
  win = nil
  buf = nil
end

local function set_keymaps()

  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, nowait = true, silent = true, desc = desc })
  end

  local function selected_names()
    local names = {}
    local first = api.nvim_win_get_cursor(win)[1]
    local last = first
    if api.nvim_get_mode().mode:match "^[vV\22]" then
      local vstart = vim.fn.getpos("v")[2]
      first, last = math.min(first, vstart), math.max(first, vstart)
    end
    for i = first, last do
      local name = line_names[i]
      if name and not vim.tbl_contains(names, name) then
        names[#names + 1] = name
      end
    end
    return names
  end

  local function preview_commit()
    local row = api.nvim_win_get_cursor(win)[1]
    local item = commit_lines[row]
    if not item then
      return
    end
    if preview_win and api.nvim_win_is_valid(preview_win) then
      api.nvim_win_close(preview_win, true)
    end
    local res = vim.system({ "git", "show", "--no-show-signature", item.sha }, { cwd = item.path, text = true }):wait()
    if res.code ~= 0 then
      utils.log(levels.ERROR, res.stderr)
      return
    end
    local prev = api.nvim_get_current_win()
    vim.cmd(config.get().ui.preview)
    preview_win = api.nvim_get_current_win()
    local pbuf = api.nvim_get_current_buf()
    api.nvim_buf_set_lines(pbuf, 0, -1, false, vim.split(res.stdout, "\n", { plain = true }))
    vim.bo[pbuf].buftype = "nofile"
    vim.bo[pbuf].bufhidden = "wipe"
    vim.bo[pbuf].swapfile = false
    vim.bo[pbuf].buflisted = false
    vim.bo[pbuf].modifiable = false
    vim.bo[pbuf].filetype = "git"
    vim.wo[preview_win].wrap = false
    vim.keymap.set("n", "q", function()
      if preview_win and api.nvim_win_is_valid(preview_win) then
        api.nvim_win_close(preview_win, true)
      end
      preview_win = nil
    end, { buffer = pbuf, nowait = true, silent = true })
    api.nvim_set_current_win(prev)
  end

  map("n", "q", M.close, "Close plugin window")
  map("n", "S", function()
    M.status(true)
  end, "Check plugin status")
  map("n", "I", function()
    M.install()
  end, "Install missing plugins")
  map("n", "U", function()
    M.update(selected_names(), true)
  end, "Update plugin(s) under cursor")
  map("x", "U", function()
    local names = selected_names()
    api.nvim_feedkeys(api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)
    M.update(names, true)
  end, "Update selected plugins")
  local function uninstall_selected(force)
    local names = selected_names()
    api.nvim_feedkeys(api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)
    M.uninstall(names, force)
  end
  map("n", "d", function()
    uninstall_selected(false)
  end, "Uninstall plugin(s) under cursor")
  map("n", "dd", function()
    uninstall_selected(false)
  end, "Uninstall plugin(s) under cursor")
  map("x", "d", function()
    uninstall_selected(false)
  end, "Uninstall selected plugins")
  map("n", "X", function()
    M.clean(false)
  end, "Clean unused plugins")
  map("n", "D", function()
    M.diff()
  end, "Show pending update commits")
  map("n", "R", function()
    M.retry()
  end, "Retry failed tasks / refresh")
  map("n", "o", preview_commit, "Preview commit diff")
  map("n", "<CR>", preview_commit, "Preview commit diff")
  map("n", "b", function()
    local name = line_names[api.nvim_win_get_cursor(win)[1]]
    if name then
      utils.build { name }
    end
  end, "Build plugin under cursor")
  map("n", "B", function()
    utils.build {}
  end, "Build all plugins")
  map("n", "]]", function()
    vim.fn.search([[\%([+*x~-]\) ]], "W")
  end, "Next plugin")
  map("n", "[[", function()
    vim.fn.search([[\%([+*x~-]\) ]], "bW")
  end, "Previous plugin")
end

local function ensure_open()
  define_highlights()
  if M.is_open() then
    api.nvim_set_current_win(win)
    return
  end
  vim.cmd(config.get().ui.window)
  win = api.nvim_get_current_win()
  buf = api.nvim_get_current_buf()

  pcall(api.nvim_buf_set_name, buf, "[Plugins]")
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "mintpack"
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = true
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].spell = false
  vim.wo[win].colorcolumn = ""

  set_keymaps()

  api.nvim_create_autocmd("BufWipeout", {
    group = api.nvim_create_augroup("MintpackUI", { clear = true }),
    buffer = buf,
    once = true,
    callback = function()
      win = nil
      buf = nil
      line_names = {}
      commit_lines = {}
    end,
  })
end

local function set_buffer(lines, marks)
  if not (buf and api.nvim_buf_is_valid(buf)) then
    return
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, m in ipairs(marks) do
    api.nvim_buf_set_extmark(buf, ns, m[1], m[2], { end_col = m[3], hl_group = m[4] })
  end
  vim.bo[buf].modifiable = false
end

local function ordered_names()
  local names, seen = {}, {}
  for _, name in ipairs(state.order) do
    names[#names + 1] = name
    seen[name] = true
  end
  local extra = {}
  for name in pairs(packs) do
    if not seen[name] then
      seen[name] = true
      extra[#extra + 1] = name
    end
  end
  for name in pairs(results) do
    if not seen[name] then
      extra[#extra + 1] = name
    end
  end
  table.sort(extra)
  vim.list_extend(names, extra)
  return names
end

local function short(rev)
  return type(rev) == "string" and rev:sub(1, 8) or ""
end

local bullet_hl = {
  ["-"] = { "MintpackBullet", "MintpackHint" },
  ["+"] = { "MintpackInstall", "MintpackOk" },
  ["*"] = { "MintpackUpdate", "MintpackUpdate" },
  ["~"] = { "MintpackDeleted", "MintpackDeleted" },
  ["x"] = { "MintpackError", "MintpackError" },
}

local function status_entry(name)
  if results[name] then
    return results[name][1], results[name][2]
  end
  local plug = packs[name]
  if not plug or vim.fn.isdirectory(plug.path) ~= 1 then
    return "+", "Not installed"
  end
  if plug.rev_to and plug.rev_to ~= plug.rev then
    return "*", ("%s -> %s"):format(short(plug.rev), short(plug.rev_to))
  end
  if plug.active then
    local rev = short(plug.rev)
    return "-", rev ~= "" and ("OK (%s)"):format(rev) or "OK"
  end
  return "~", "Unused"
end

local function render_status(header, bar)
  if not M.is_open() then
    return
  end
  local names = ordered_names()
  local lines, marks = {}, {}
  line_names = {}
  commit_lines = {}

  local bar_chars = {}
  local missing, updates, unused, err_count = 0, 0, 0, 0

  lines[1] = header or ""
  lines[2] = ""
  lines[3] = ""

  for _, name in ipairs(names) do
    local bullet, msg = status_entry(name)
    local hls = bullet_hl[bullet] or bullet_hl["-"]
    if bullet == "x" then
      err_count = err_count + 1
      bar_chars[#bar_chars + 1] = "x"
      lines[#lines + 1] = ("x %s:"):format(name)
      marks[#marks + 1] = { #lines - 1, 0, 1, "MintpackError" }
      marks[#marks + 1] = { #lines - 1, 2, #name + 3, "MintpackName" }
      line_names[#lines] = name
      local detail = errors[name] or state.errors[name] or msg
      for _, eline in ipairs(vim.split(detail, "\n", { plain = true })) do
        lines[#lines + 1] = "  " .. eline
        marks[#marks + 1] = { #lines - 1, 0, #eline + 2, "MintpackError" }
        line_names[#lines] = name
      end
    else
      if bullet == "+" then
        missing = missing + 1
      elseif bullet == "*" then
        updates = updates + 1
      elseif bullet == "~" then
        unused = unused + 1
      end
      bar_chars[#bar_chars + 1] = "="
      lines[#lines + 1] = ("%s %s: %s"):format(bullet, name, msg)
      local lnum = #lines - 1
      marks[#marks + 1] = { lnum, 0, 1, hls[1] }
      marks[#marks + 1] = { lnum, 2, 2 + #name + 1, "MintpackName" }
      marks[#marks + 1] = { lnum, 2 + #name + 2, #lines[#lines], hls[2] }
      line_names[#lines] = name
    end
  end

  if not header then
    lines[1] = ("%d plugin(s): %d missing, %d update(s), %d unused"):format(#names, missing, updates, unused)
  end
  lines[2] = bar or ("[" .. (#bar_chars > 0 and table.concat(bar_chars) or "=") .. "]")
  marks[#marks + 1] = { 0, 0, #lines[1], "MintpackHeader" }
  marks[#marks + 1] = { 1, 0, #lines[2], err_count > 0 and "MintpackError" or "MintpackProgress" }

  lines[#lines + 1] = ""
  lines[#lines + 1] = "Keys: I Install  U Update  d Uninstall  X Clean  S Status  D Diff  R Retry  b Build  q Quit"
  marks[#marks + 1] = { #lines - 1, 0, #lines[#lines], "MintpackHint" }

  local cursor = api.nvim_win_get_cursor(win)
  set_buffer(lines, marks)
  api.nvim_win_set_cursor(win, { math.min(cursor[1], #lines), 0 })
end

--- Show plugin status in the `[Plugins]` window.
---@param fetch? boolean Fetch remotes to detect pending updates.
function M.status(fetch)
  ensure_open()
  if busy then
    return
  end
  busy = true
  view = "status"
  results = {}
  errors = {}
  failed = {}

  if fetch == nil then
    fetch = config.get().ui.fetch_on_status
  end
  render_status "Checking plugins ..."
  vim.cmd.redraw()

  local ok, err = pcall(function()
    packs = utils.get_packs { info = true, offline = not fetch }
  end)
  busy = false
  if not ok then
    utils.log(levels.ERROR, "status check failed:\n" .. tostring(err))
  end
  render_status()
end

--- Called from `PackChanged` to update rows live while `vim.pack` runs.
---@param data vim.event.packchanged.data
function M.on_pack_changed(data)
  if not M.is_open() or view ~= "status" then
    return
  end
  local name = data.spec and data.spec.name
  if not name then
    return
  end

  if data.kind == "delete" then
    packs[name] = nil
    results[name] = { "~", "Deleted" }
    errors[name] = nil
    failed[name] = nil
    render_status()
    return
  end

  local res = vim.system({ "git", "rev-parse", "HEAD" }, { cwd = data.path, text = true }):wait()
  local rev = res.code == 0 and vim.trim(res.stdout) or nil
  packs[name] = vim.tbl_extend("force", packs[name] or {}, {
    path = data.path,
    active = true,
    rev = rev,
    spec = data.spec,
  })
  errors[name] = nil
  state.errors[name] = nil
  failed[name] = nil

  if data.kind == "install" then
    results[name] = { "+", rev and ("Installed (%s)"):format(short(rev)) or "Installed" }
    if busy then
      local done = 0
      for _, r in pairs(results) do
        if r[1] == "+" then
          done = done + 1
        end
      end
      local total = math.max(#state.order, done)
      render_status(("Installing plugins (%d/%d)"):format(done, total), ("[%s%s]"):format(
        string.rep("=", done),
        string.rep(" ", math.max(0, total - done))
      ))
      vim.cmd.redraw()
      return
    end
  elseif data.kind == "update" then
    results[name] = { "*", rev and ("Updated (%s)"):format(short(rev)) or "Updated" }
  end
  render_status()
end

--- Install missing plugins and `pkg.json` dependencies.
function M.install()
  ensure_open()
  if busy then
    return
  end
  busy = true
  view = "status"
  results = {}
  errors = {}
  failed = {}
  packs = utils.get_packs { info = false }

  local missing = 0
  for _, name in ipairs(state.order) do
    if not packs[name] or vim.fn.isdirectory(packs[name].path) ~= 1 then
      missing = missing + 1
    end
  end

  if missing == 0 then
    busy = false
    render_status "Finished. 0 error(s). All plugins installed."
    return
  end

  render_status(("Installing plugins (0/%d)"):format(missing), ("[%s]"):format(string.rep(" ", missing)))
  vim.cmd.redraw()
  core.sync()
  busy = false

  packs = utils.get_packs { info = true, offline = true }
  local err_count = 0
  for _, name in ipairs(state.order) do
    local plug = packs[name]
    if not plug or vim.fn.isdirectory(plug.path) ~= 1 or not plug.active then
      err_count = err_count + 1
      failed[name] = "install"
      results[name] = { "x", state.errors[name] or "Installation failed" }
      errors[name] = state.errors[name] or "Installation failed"
    end
  end
  render_status(("Finished. %d error(s)."):format(err_count))
end

--- Install missing plugins and update installed ones.
---@param names? string[] Plugin names; nil/empty means all plugins.
---@param force? boolean Skip the built-in confirmation buffer.
function M.update(names, force)
  ensure_open()
  if busy then
    return
  end
  busy = true
  view = "status"
  if names and #names == 0 then
    names = nil
  end

  packs = utils.get_packs { info = true, offline = true }
  local missing = false
  for _, name in ipairs(names or state.order) do
    if not packs[name] or vim.fn.isdirectory(packs[name].path) ~= 1 then
      missing = true
    end
  end
  if missing then
    render_status "Installing missing plugins ..."
    vim.cmd.redraw()
    core.sync()
  end

  packs = utils.get_packs { info = true, offline = false }
  local targets = names
  if not targets then
    targets = {}
    for name in pairs(packs) do
      targets[#targets + 1] = name
    end
    table.sort(targets)
  end

  local old_revs = {}
  local installed_targets = {}
  for _, name in ipairs(targets) do
    local plug = packs[name]
    if plug and vim.fn.isdirectory(plug.path) == 1 then
      old_revs[name] = plug.rev
      installed_targets[#installed_targets + 1] = name
      results[name] = nil
      errors[name] = nil
      failed[name] = nil
    else
      results[name] = { "x", "Not installed" }
      failed[name] = "install"
    end
  end

  if #installed_targets == 0 then
    busy = false
    render_status "Nothing to update."
    return
  end

  if not force then
    busy = false
    render_status "Confirm updates in the vim.pack buffer (:write to apply, :quit to cancel) ..."
    vim.cmd.redraw()
    vim.pack.update(installed_targets, { force = false })
    packs = utils.get_packs { info = true, offline = true }
    render_status()
    return
  end

  render_status(("Updating plugins (0/%d)"):format(#installed_targets), ("[%s]"):format(string.rep(" ", #installed_targets)))
  vim.cmd.redraw()
  local ok, err = pcall(vim.pack.update, installed_targets, { force = true })
  busy = false

  packs = utils.get_packs { info = true, offline = true }
  local err_count = 0
  for _, name in ipairs(installed_targets) do
    local plug = packs[name]
    if not ok then
      err_count = err_count + 1
      failed[name] = "update"
      results[name] = { "x", "Update failed" }
      errors[name] = tostring(err)
    elseif plug and old_revs[name] and plug.rev and old_revs[name] ~= plug.rev then
      results[name] = { "*", ("%s -> %s"):format(short(old_revs[name]), short(plug.rev)) }
    else
      results[name] = { "-", ("Already up to date (%s)"):format(short(plug and plug.rev)) }
    end
  end
  render_status(("Finished. %d error(s)."):format(err_count))
end

--- Delete unused (inactive) plugins.
---@param force? boolean Skip confirmation.
function M.clean(force)
  ensure_open()
  if busy then
    return
  end
  view = "status"
  packs = utils.get_packs { info = false }

  local inactive = {}
  for name, plug in pairs(packs) do
    if not plug.active then
      inactive[#inactive + 1] = name
    end
  end
  table.sort(inactive)

  if #inactive == 0 then
    render_status "Finished. No unused plugins."
    return
  end

  results = {}
  for _, name in ipairs(inactive) do
    results[name] = { "~", "Unused" }
  end
  render_status(("Found %d unused plugin(s)."):format(#inactive))

  if not force then
    if vim.fn.confirm(("Delete %d unused plugin(s)?"):format(#inactive), "&Yes\n&No", 2) ~= 1 then
      render_status "Aborted."
      return
    end
  end

  busy = true
  local ok, err = pcall(vim.pack.del, inactive)
  busy = false
  if not ok then
    utils.log(levels.ERROR, tostring(err))
  end
  packs = utils.get_packs { info = true, offline = true }
  local deleted = 0
  for _, name in ipairs(inactive) do
    if not packs[name] then
      deleted = deleted + 1
      results[name] = { "~", "Deleted" }
    else
      results[name] = { "x", "Failed to delete" }
      errors[name] = "Plugin is still active"
    end
  end
  render_status(("Finished. %d plugin(s) deleted."):format(deleted))
end

--- Uninstall plugins (including active plugins) and remove them from this session.
--- Plugins still declared in `init.lua` will be reinstalled on the next startup.
---@param names string[] Plugin names to uninstall.
---@param force? boolean Skip confirmation prompt.
function M.uninstall(names, force)
  ensure_open()
  if busy then
    return
  end
  if type(names) ~= "table" or #names == 0 then
    utils.log(levels.WARN, "no plugin selected to uninstall")
    return
  end

  view = "status"
  packs = utils.get_packs { info = false }

  local on_disk, active_list, declared_list = {}, {}, {}
  for _, name in ipairs(names) do
    local plug = packs[name]
    if plug and vim.fn.isdirectory(plug.path) == 1 then
      on_disk[#on_disk + 1] = name
      if plug.active then
        active_list[#active_list + 1] = name
      end
    end
    if state.specs[name] then
      declared_list[#declared_list + 1] = name
    end
  end

  if #on_disk == 0 and #declared_list == 0 then
    utils.log(levels.WARN, "selected plugin(s) are not installed")
    return
  end

  results = {}
  for _, name in ipairs(names) do
    results[name] = { "~", "Pending uninstall" }
  end
  render_status(("Uninstall %d plugin(s)?"):format(#names))

  if not force then
    local msg = { ("Uninstall %d plugin(s)?"):format(#names) }
    if #active_list > 0 then
      msg[#msg + 1] = "Active (loaded): " .. table.concat(active_list, ", ")
    end
    if #declared_list > 0 then
      msg[#msg + 1] = "Still in config (returns on restart): " .. table.concat(declared_list, ", ")
    end
    if vim.fn.confirm(table.concat(msg, "\n"), "&Yes\n&No", 2) ~= 1 then
      results = {}
      render_status "Aborted."
      return
    end
  end

  busy = true
  if #on_disk > 0 then
    local ok, err = pcall(vim.pack.del, on_disk, { force = true })
    if not ok then
      utils.log(levels.ERROR, tostring(err))
    end
  end
  busy = false

  local removed = {}
  for _, name in ipairs(names) do
    removed[name] = true
    state.specs[name] = nil
    state.configured[name] = nil
    state.pending_builds[name] = nil
    state.errors[name] = nil
    errors[name] = nil
    failed[name] = nil
  end
  state.order = vim.tbl_filter(function(name)
    return not removed[name]
  end, state.order)

  packs = utils.get_packs { info = false }
  local count = 0
  for _, name in ipairs(names) do
    if not packs[name] then
      count = count + 1
      results[name] = { "~", "Uninstalled" }
    else
      results[name] = { "x", "Failed to uninstall" }
      errors[name] = "Failed to remove plugin directory"
    end
  end
  render_status(("Finished. %d plugin(s) uninstalled."):format(count))
end

--- Show pending update commits and recent changes (`:PlugDiff` equivalent).
function M.diff()
  ensure_open()
  if busy then
    return
  end
  busy = true
  view = "diff"
  results = {}
  errors = {}
  failed = {}

  render_status "Collecting changes ..."
  vim.cmd.redraw()
  packs = utils.get_packs { info = true, offline = true }

  local lines, marks = { "Pending updates:", "----------------", "" }, {
    { 0, 0, 16, "MintpackSection" },
    { 1, 0, 16, "MintpackSection" },
  }
  commit_lines = {}
  line_names = {}

  local pending_count = 0
  for _, name in ipairs(ordered_names()) do
    local plug = packs[name]
    if plug and plug.rev_to and plug.rev ~= plug.rev_to and vim.fn.isdirectory(plug.path) == 1 then
      local res = vim.system({
        "git", "log", "--no-show-signature",
        "--pretty=format:%H%x01%h%x01%d%x01%s%x01%cr",
        plug.rev .. ".." .. plug.rev_to,
      }, { cwd = plug.path, text = true }):wait()
      if res.code == 0 and vim.trim(res.stdout) ~= "" then
        pending_count = pending_count + 1
        lines[#lines + 1] = "- " .. name .. ":"
        marks[#marks + 1] = { #lines - 1, 0, 1, "MintpackUpdate" }
        marks[#marks + 1] = { #lines - 1, 2, #name + 3, "MintpackName" }
        line_names[#lines] = name
        for _, cline in ipairs(vim.split(res.stdout, "\n", { plain = true })) do
          local full_sha, short_sha, refs, subject, date = cline:match "^([^\1]+)\1([^\1]+)\1([^\1]+)\1([^\1]+)\1(.*)$"
          if full_sha then
            local tag = refs:match "tag: ([^,)]+)"
            lines[#lines + 1] = ("  * %s%s %s (%s)"):format(short_sha, tag and (" (tag: " .. tag .. ")") or "", subject, date)
            commit_lines[#lines] = { path = plug.path, sha = full_sha }
            line_names[#lines] = name
          end
        end
        lines[#lines + 1] = ""
      end
    end
  end

  if pending_count == 0 then
    lines[#lines + 1] = "No pending updates."
    lines[#lines + 1] = ""
  end

  local last_count = 0
  for _, name in ipairs(ordered_names()) do
    local plug = packs[name]
    if plug and plug.active and vim.fn.isdirectory(plug.path) == 1 then
      local res = vim.system({
        "git", "log", "--no-show-signature", "-n", "20",
        "--pretty=format:%H%x01%h%x01%d%x01%s%x01%cr",
        "HEAD@{1}..HEAD",
      }, { cwd = plug.path, text = true }):wait()
      if res.code == 0 and vim.trim(res.stdout) ~= "" then
        if last_count == 0 then
          vim.list_extend(lines, { "Last update:", "------------", "" })
          marks[#marks + 1] = { #lines - 3, 0, 12, "MintpackSection" }
          marks[#marks + 1] = { #lines - 2, 0, 12, "MintpackSection" }
        end
        last_count = last_count + 1
        lines[#lines + 1] = "- " .. name .. ":"
        marks[#marks + 1] = { #lines - 1, 0, 1, "MintpackBullet" }
        marks[#marks + 1] = { #lines - 1, 2, #name + 3, "MintpackName" }
        line_names[#lines] = name
        for _, cline in ipairs(vim.split(res.stdout, "\n", { plain = true })) do
          local full_sha, short_sha, refs, subject, date = cline:match "^([^\1]+)\1([^\1]+)\1([^\1]+)\1([^\1]+)\1(.*)$"
          if full_sha then
            local tag = refs:match "tag: ([^,)]+)"
            lines[#lines + 1] = ("  * %s%s %s (%s)"):format(short_sha, tag and (" (tag: " .. tag .. ")") or "", subject, date)
            commit_lines[#lines] = { path = plug.path, sha = full_sha }
            line_names[#lines] = name
          end
        end
        lines[#lines + 1] = ""
      end
    end
  end

  lines[#lines + 1] = "Keys: o/<CR> Preview commit  S Status  U Update  q Quit"
  marks[#marks + 1] = { #lines - 1, 0, #lines[#lines], "MintpackHint" }
  busy = false

  local cursor = api.nvim_win_get_cursor(win)
  set_buffer(lines, marks)
  api.nvim_win_set_cursor(win, { math.min(math.max(4, cursor[1]), #lines), 0 })
end

--- Retry failed install/update tasks, or refresh status if none failed.
function M.retry()
  local install_names, update_names = {}, {}
  for name, kind in pairs(failed) do
    if kind == "install" then
      install_names[#install_names + 1] = name
    else
      update_names[#update_names + 1] = name
    end
  end
  if #install_names > 0 then
    M.install()
  elseif #update_names > 0 then
    M.update(update_names, true)
  else
    M.status(true)
  end
end

--- Open the `[Plugins]` window in status view.
function M.open()
  M.status(false)
end

return M
