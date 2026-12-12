local M = {}

---@class mintpack.Spec
---@field name string Resolved plugin directory name.
---@field src string Resolved source URL.
---@field version string|vim.VersionRange|nil Branch, tag, commit, or semver range.
---@field priority number Config execution priority (higher runs first).
---@field config function|nil Configuration callback run after plugin loads.
---@field build (function|string)|nil Build hook run after install/update.
---@field data any Arbitrary data forwarded to `vim.pack.add()`.
---@field manifest vim.pack.Manifest|nil|false Cached `pkg.json` data (`false` if read).

--- Registered plugin specs keyed by resolved plugin name.
---@type table<string, mintpack.Spec>
M.specs = {}

--- Plugin names in registration order (dependencies before dependents).
---@type string[]
M.order = {}

--- Plugins installed during this session whose build hooks have not run yet.
---@type table<string, boolean>
M.pending_builds = {}

--- Plugins whose `config` callback has already run this session.
---@type table<string, boolean>
M.configured = {}

--- Whether the initial install/load pass has finished.
M.loaded = false

--- True while `core.sync()` is running.
M.syncing = false

--- Last install/load error message per plugin name.
---@type table<string, string>
M.errors = {}

return M
