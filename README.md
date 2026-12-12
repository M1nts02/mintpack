# mintpack

A lightweight Neovim plugin manager built on top of the built-in [`vim.pack`](https://neovim.io/doc/user/pack.html) API.

`mintpack` keeps the simplicity of `vim.pack` while adding a declarative spec format, automatic `pkg.json` dependency installation, priority-ordered `config` / `init` / `build` hooks, a vim-plug style `[Plugins]` window, and convenient user commands — all using only Neovim built-in features.

## Features

- **Tiny and transparent** — thin wrapper around `vim.pack`, zero external dependencies.
- **Neovim 0.13 `pkg.json` support** — automatically installs plugin dependencies declared in a plugin's `pkg.json` manifest (recursively, with semver range support) and checks `engines.nvim`.
- **vim-plug style UI** — split-window `[Plugins]` dashboard with live progress bar, install/update/uninstall/clean/status actions, pending-commit diff (`D`), and commit preview (`o`).
- **Flexible spec lists** — pass single specs, lists of tables, or mixed lists of strings and tables to `add()` and `import()`. Plugins load in list order.
- **Config hooks with priority** — run setup code after plugins are loaded, ordered by priority.
- **No lazy-loading** — plugins are installed and loaded eagerly on startup. Simple, predictable, and easy to debug.

## Requirements

- Neovim **0.13+** (uses `vim.pack`, `PackChanged`, `vim.system`, and `pkg.json` manifests).
- `git` executable.

## Installation

Add `mintpack` with `vim.pack.add()` in your `init.lua`:

```lua
vim.pack.add({
  { src = "https://github.com/m1nts02/mintpack.nvim", name = "mintpack" },
}, { confirm = false })

require("mintpack").setup()
```

## Quick Start

```lua
local mintpack = require("mintpack")
local add = mintpack.add

mintpack.setup()

-- Plugins without pkg.json: list dependencies before the plugin that uses them.
add({
  "nvim-lua/plenary.nvim",
  {
    "nvim-telescope/telescope.nvim",
    config = function()
      require("telescope").setup()
    end,
  },
})

-- Plugins are installed, loaded, and configured automatically after startup.
```

## Configuration

`mintpack.setup()` accepts an optional configuration table:

```lua
require("mintpack").setup({
  -- Base URL for short plugin names. Must end with "/".
  url = "https://github.com/",
  -- Register user commands (:PackInstall, :PackUpdate, :PackClean, etc.).
  commands = true,
  -- Automatically install dependencies declared in pkg.json manifests.
  manifest = true,
  -- vim-plug style window options.
  ui = {
    window = "vertical topleft new", -- like g:plug_window
    preview = "above 10new",         -- like g:plug_pwindow (commit diff preview)
    fetch_on_status = true,          -- fetch remotes on :PackStatus / :PackUi
  },
})
```

## API

### `mintpack.setup(opts?)`

Initialize mintpack, apply configuration, register user commands, and schedule the startup install/load pass (`VimEnter`, or immediately if called after startup).

### `mintpack.add(spec)`

Register one or more plugin specs. Plugins are registered in list order (put dependencies before the plugins that need them):

```lua
add("user/repo")                                       -- string
add({ "user/repo", config = function() end })          -- single spec table
add({ { "user/a" }, { "user/b" } })                    -- list of spec tables
add({ "user/a", "user/b", { "user/c" } })              -- mixed list of strings and tables
```

Duplicate plugin names are merged, so shared dependencies are safe to list multiple times.

### `mintpack.import(paths)`

Load plugin specs from Lua modules under `lua/<path>/` in your config directory:

```lua
mintpack.import("plugins")        -- loads lua/plugins/*.lua and lua/plugins/*/init.lua
mintpack.import({ "plugins", "colors" })
```

Each module's return value is passed to `add()` and accepts the same forms (single spec, list of tables, or mixed list).

### `mintpack.open()`

Open the `[Plugins]` split window in status view (same as `:PackUi`).

## Plugin Spec

| Field          | Type                            | Description                                                                     |
| -------------- | ------------------------------- | ------------------------------------------------------------------------------- |
| `[1]` / `src`  | `string`                        | Plugin source. Short names are expanded with `config.url`.                      |
| `name`         | `string?`                       | Override the plugin directory name (defaults to the repository name, without `.git`). |
| `version`      | `string \| vim.VersionRange?`   | Branch, tag, commit, or semver range passed to `vim.pack`.                      |
| `enabled`      | `boolean \| function?`          | Set to `false` (or return `false`) to skip this plugin.                         |
| `priority`     | `number?`                       | Config execution priority. Higher runs first. Default: `50`.                    |
| `init`         | `function?`                     | Called immediately when the spec is registered.                                 |
| `config`       | `function?`                     | Called once after the plugin is installed and loaded, in priority order.        |
| `build`        | `function \| string?`           | Build hook run after install or update.                                         |
| `data`         | `any?`                          | Arbitrary data forwarded to `vim.pack.add()`.                                   |

### Dependencies (`pkg.json` and list order)

Neovim 0.13 lets plugins declare metadata in a top-level `pkg.json` file ([packspec](https://packspec.org/)). While `vim.pack` runs `pkg.json` scripts (`install`, `update`, `preupdate`, `preuninstall`) natively, it does not install `pkg.json` dependencies itself.

`mintpack` fills that gap:

- **Plugins with `pkg.json`**: any `dependencies` listed in `pkg.json` are installed automatically — both on first install and after updates that introduce new dependencies.
  - `"version": ">=1.0.0"` is treated as a semver range (`vim.version.range()`).
  - `"version": "'main'"` (quoted) is treated as an exact branch, tag, or commit.
  - If `engines.nvim` does not match the running Neovim version, a warning is shown.
- **Plugins without `pkg.json`**: simply list their dependencies earlier in `add()` (or in an earlier `import()`ed file). `vim.pack.add()` loads `plugin/` scripts in the order specs are supplied.

### Version constraints

`version` follows Neovim 0.13's native `vim.pack.Spec`: plain strings are exact branch, tag, or commit names, while semver constraints use `vim.version.range()`:

```lua
version = "v1.10.2"                  -- exact tag
version = "main"                     -- branch
version = vim.version.range("1.0")   -- semver range
```

### `build` formats

Build hooks run only when a plugin is newly installed or updated (or manually via `:PackBuild`):

```lua
-- Lua function (receives { name, path, spec }).
build = function(ctx)
  print("Building " .. ctx.name .. " at " .. ctx.path)
end

-- Ex command (leading ":" is stripped).
build = ":TSUpdate"

-- Shell command run asynchronously via vim.system().
build = "!make"

-- Shell command run synchronously in the plugin directory via vim.system().
build = "make"
```

## UI (`[Plugins]` window)

Inspired by vim-plug, `:PackUi`, `:PackStatus`, `:PackInstall`, `:PackUpdate`, `:PackUninstall`, `:PackClean`, and `:PackDiff` open (or reuse) a `[Plugins]` split window. Startup auto-install stays silent and never steals focus.

```text
Finished. 0 error(s).
[====x]

- plenary.nvim: OK (a1b2c3d4)
+ telescope.nvim: Installed (e5f6g7h8)
* mini.nvim: a1b2c3d4 -> i9j0k1l2
~ old.nvim: Unused
x broken.nvim:
  fatal: repository not found
```

- Line 1 shows the task state (`Checking plugins ...`, `Installing plugins (2/5)`, `Finished. N error(s).`).
- Line 2 is a per-plugin progress bar (`=` done/pending, `x` failed).
- Bullets: `-` up to date, `+` newly installed / missing, `*` updated / update available, `~` unused / deleted, `x` error.

### Buffer keybindings

| Key         | Action                                                                   |
| ----------- | ------------------------------------------------------------------------ |
| `I`         | Install missing plugins and `pkg.json` dependencies.                     |
| `U`         | Update plugin(s) under cursor (or visual selection) immediately.         |
| `d` / `dd`  | Uninstall plugin(s) under cursor or visual selection, **including active plugins** (asks for confirmation). |
| `X`         | Clean unused (inactive) plugins (asks for confirmation).                 |
| `S`         | Fetch remotes and refresh status.                                        |
| `D`         | Toggle diff view: pending update commits and last-update commits.        |
| `o` / `<CR>`| In diff view, preview the commit diff in a split (`filetype=git`).       |
| `R`         | Retry failed install/update tasks, or refresh status.                    |
| `b` / `B`   | Run build hook for the plugin under cursor / all plugins.                |
| `]]` / `[[` | Jump to next / previous plugin.                                          |
| `q`         | Close the `[Plugins]` window (and commit preview window).                |

Uninstalling uses `vim.pack.del(..., { force = true })`, so active (currently loaded) plugins can be removed from disk immediately. If a plugin is still declared in your `init.lua` or a `pkg.json` manifest, the confirmation prompt notes that it will be reinstalled on the next startup; for the current session it is removed from mintpack's spec list so `I` / `U` will not reinstall it right away.

Highlight groups (`MintpackHeader`, `MintpackProgress`, `MintpackSection`, `MintpackBullet`, `MintpackName`, `MintpackOk`, `MintpackInstall`, `MintpackUpdate`, `MintpackDeleted`, `MintpackError`, `MintpackSha`, `MintpackHint`) link to built-in groups by default and can be overridden with `vim.api.nvim_set_hl()`.

## Commands

| Command                     | Description                                                         |
| --------------------------- | ------------------------------------------------------------------- |
| `:PackUi`                   | Open the `[Plugins]` window in status view.                         |
| `:PackInstall`              | Install missing plugins and dependencies in the `[Plugins]` window. |
| `:PackUpdate[!] [names...]` | Install or update plugins. Without `!`, uses Neovim 0.13's built-in `vim.pack.update()` confirmation buffer (`:write` to apply); with `!`, updates immediately in `[Plugins]`. |
| `:PackUninstall[!] {names...}` | Uninstall installed plugins, **including active ones**, in `[Plugins]` (`!` skips confirmation). |
| `:PackClean[!]`             | Delete unused (inactive) plugins in `[Plugins]` (`!` skips confirmation). |
| `:PackStatus[!]`            | Open `[Plugins]` and check status (`!` forces remote fetch).        |
| `:PackDiff`                 | Show pending update commits and recent changes (`PlugDiff` style).  |
| `:PackBuild [names...]`     | Run build hooks for the named plugins, or all with build hooks.     |

## Examples

### Split across files

```lua
-- init.lua
require("mintpack").setup()
require("mintpack").import("plugins")
```

```lua
-- lua/plugins/colorscheme.lua
return {
  "catppuccin/nvim",
  name = "catppuccin",
  priority = 1000,
  config = function()
    require("catppuccin").setup({ term_colors = true })
    vim.cmd.colorscheme("catppuccin-mocha")
  end,
}
```

```lua
-- lua/plugins/avante.lua
return {
  "nvim-lua/plenary.nvim",
  "MunifTanjim/nui.nvim",
  "nvim-mini/mini.nvim",
  {
    "yetone/avante.nvim",
    build = "make",
    config = function()
      require("avante").setup({ provider = "openai" })
    end,
  },
}
```

```lua
-- lua/plugins/treesitter.lua
return {
  "neovim-treesitter/treesitter-parser-registry",
  {
    "neovim-treesitter/nvim-treesitter",
    build = ":TSUpdate",
    config = function()
      require("nvim-treesitter").setup({})
    end,
  },
}
```

## How It Works

1. `mintpack.add()` flattens spec lists and registers plugins in order, deduplicating by plugin name.
2. `init` callbacks run immediately as specs are registered.
3. On `VimEnter`, `mintpack` reads `pkg.json` from already-installed plugins and registers any missing manifest dependencies.
4. `vim.pack.add()` installs missing plugins in parallel and loads them in spec order. `PackChanged` captures newly installed plugins, reads their `pkg.json`, and queues another pass if new dependencies were discovered.
5. `build` hooks run for plugins installed in this session (after they are loaded). On `vim.pack.update()`, `PackChanged` runs build hooks automatically.
6. `config` callbacks run once in priority order (highest first) for successfully loaded plugins.

## License

MIT
