-- lvim-pack.config: the LIVE configuration. `setup()` merges the user's options into this table in
-- place, and every module reads `require("lvim-pack.config")` — so what is read is always what is
-- in effect, with no second copy to drift.
--
-- The loader is DISTRIBUTION-AGNOSTIC: everything it cannot know about the host — where the specs
-- come from, how a version is pinned, who records the loads, who paints the install — is a hook
-- here with a working default. A config that supplies only `spec` gets the whole lvim-tech
-- experience; one that supplies more replaces exactly the piece it names.
--
---@module "lvim-pack.config"

---@class LvimPackConfig
---@field spec (fun():table)|table|nil  the plugin table, or a function returning it (REQUIRED —
---   the loader has nothing to load without it)
---@field bootstrap string[]  repos cloned with plain `git` BEFORE the first `vim.pack.add`
---@field github string  base URL a bare `owner/name` is resolved against
---@field pin fun(name: string):(string|nil)  the version/commit a plugin is pinned to, by NAME
---@field start_time integer|nil  `vim.uv.hrtime()` taken at process start, for `stats()`
---@field disabled_builtins string[]  load-guard globals set to 1 before anything loads
---@field very_lazy_delay integer  ms after UIEnter before the VeryLazy event fires
---@field build_progress boolean  show the running builds in one lvim-hud panel that stays while they run (false: plain messages)
---@field replay boolean  after VeryLazy, give the files already open the read events its plugins registered too late for
---@field ensure_builds_delay integer  ms after startup before pending builds are swept
---@field build_notify boolean  say when a slow build (shell / async hook) starts and is done; a failure is always reported
---@field build_cache "cache"|"tmp"|"plugin"|string  where a shell build's CARGO_TARGET_DIR goes: "cache" = stdpath("cache")/lvim-pack/build/<plugin> (default), "tmp" = $TMPDIR or /tmp, "plugin" = left to the build (its own target/), an absolute path = <path>/<plugin>
---@field remote_threads integer|false  on the server end of `:connect ssh://`: the thread pool size given to commands started from there (libuv and V8) and Neovim's own pool started at once, so a host that counts threads as processes is not exhausted (see remote.setup_threads); false leaves it
---@field remote_clipboard "osc52"|false  the clipboard on the server end of `:connect ssh://` (when `g:clipboard` is unset): OSC 52 through the terminal, or false to leave it
---@field build_marker string  LEGACY name of the in-repo stamp older versions wrote; markers now live under stdpath("data")/lvim-pack/built/ and the sweep migrates+removes the old file
---@field on_register (fun(registry: table))|nil  the whole static registry, once, after resolve
---@field on_load (fun(name: string, reason: string, ms: number))|nil  one plugin finished loading
---@field install_ui (fun(specs: table[], ctx: table):boolean)|nil  drive the install; return false
---   to fall back to a plain `vim.pack.add`. `ctx` carries `on_visible()` (call it once the UI is
---   on screen) and `build_runner(name, done)` — an ASYNC contract: it starts the plugin's build
---   hook and reports through `done(ok, err)`, so a UI must wait for that call, never for the
---   return, before it counts the build as finished

---@type LvimPackConfig
local M = {
    -- THE ONE REQUIRED OPTION. A table, or a function returning one — a function so the host can
    -- build it lazily (merging its base and user layers) at the moment the loader asks, not at
    -- the moment it configures.
    spec = nil,

    -- CLONED WITH PLAIN `git`, NOT through vim.pack. The first `vim.pack.add` reconciles the WHOLE
    -- lockfile: run it before these exist and it clones every plugin behind vim.pack's own
    -- aggregate progress bar, bypassing the installer's per-plugin panel and the build phase. So
    -- the few plugins the install itself needs are fetched directly first, and the first
    -- `vim.pack.add` stays where it belongs — inside the installer.
    bootstrap = {
        "lvim-tech/lvim-utils",
        "lvim-tech/lvim-pkg",
        "lvim-tech/lvim-installer",
    },

    github = "https://github.com/",

    -- The pin for a plugin, by name. The default pins nothing — a distribution that keeps a
    -- snapshot file answers from it.
    ---@return string|nil
    pin = function()
        return nil
    end,

    -- Process start, for the startup stat. Only the host's own `init.lua` can take it (this
    -- plugin is not loaded yet at that moment), so it is passed in rather than measured here.
    start_time = nil,

    -- Built-in Vim plugins that cost startup and are not used. netrw is deliberately absent: whether
    -- it is replaced is the host's decision.
    disabled_builtins = {
        "loaded_gzip",
        "loaded_tarPlugin",
        "loaded_tutor_mode_plugin",
    },

    very_lazy_delay = 50,
    replay = true,
    ensure_builds_delay = 1000,
    -- Where a shell build's compile cache goes (CARGO_TARGET_DIR). Not in the plugin: a Rust build
    -- cache is gigabytes, and it is not the plugin's to keep. "cache" survives a reboot; "tmp" keeps the
    -- disk untouched but starts cold after one; "plugin" leaves it to the build script.
    build_cache = "cache",
    -- Say "building <plugin>…" / "built <plugin>" around a slow build (a shell command, an async
    -- hook — a native library compiles for a minute), so a background compile is not invisible.
    -- A failure is reported either way. The installer panel shows its own progress, so it is quiet there.
    build_notify = true,
    build_progress = true,
    -- On the server end of `:connect ssh://`, yank and put go through OSC 52, to the terminal the UI runs
    -- in — the user's clipboard. false leaves the clipboard to Neovim.
    remote_clipboard = "osc52",
    -- On the server end of `:connect ssh://`, the thread pools of Neovim and of the commands it starts (Node
    -- language servers) are this small, and Neovim's own pool starts at once. false leaves them alone.
    remote_threads = 2,
    build_marker = ".lvim-built",

    -- The DATA HUB. Defaults report to lvim-pkg when it is there and do nothing when it is not:
    -- the loader must load plugins on a machine where the introspection plugin is absent.
    on_register = nil,
    on_load = nil,

    -- THE INSTALL UI. The default hands the specs to lvim-installer's bootstrap panel; without it
    -- the loader falls back to a plain `vim.pack.add`, which installs correctly and silently.
    install_ui = nil,
}

return M
