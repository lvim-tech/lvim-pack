-- :LvimPackBuild — every build hook again, now, one after the other.

local build = require("lvim-pack.build")
local state = require("lvim-pack.state")

describe("lvim-pack.build: rebuilding")

local root = vim.fn.tempname()

--- Register a plugin whose build appends its name to `log`.
local function plant(name, hook)
    local dir = root .. "/" .. name
    vim.fn.mkdir(dir, "p")
    state.meta[name] = { repo = "o/" .. name, spec = { dir = dir, build = hook }, lazy = false }
    return dir
end

local function rebuild(names)
    local report
    build.rebuild(names, function(r)
        report = r
    end)
    vim.wait(10000, function()
        return report ~= nil
    end, 10)
    return report
end

it("runs every hook, in name order, whatever the marker says", function()
    local log = root .. "/log"
    vim.fn.mkdir(root, "p")
    plant("zeta", "echo zeta >> " .. log)
    plant("alpha", "echo alpha >> " .. log)
    state.meta.nohook = { repo = "o/nohook", spec = { dir = root }, lazy = false }
    local report = rebuild()
    eq({ "alpha", "zeta" }, report.built)
    eq({ "alpha", "zeta" }, vim.fn.readfile(log))
    -- again: a rebuild does not look at the marker
    rebuild()
    eq(4, #vim.fn.readfile(log))
end)

it("rebuilds only the named ones and reports a failure and an unknown name", function()
    plant("good", "true")
    plant("bad", "exit 3")
    local report = rebuild({ "good", "bad", "ghost" })
    eq({ "good" }, report.built)
    truthy(report.failed.bad)
    eq({ "ghost" }, report.unknown)
end)

it("lists the plugins that have a hook and are on disk", function()
    local dirs, names = build.buildable()
    truthy(dirs.good and dirs.bad and dirs.alpha)
    eq(nil, dirs.nohook)
    eq(names, vim.fn.sort(vim.deepcopy(names)))
end)

it("leaves nothing behind", function()
    for _, name in ipairs({ "zeta", "alpha", "nohook", "good", "bad" }) do
        state.meta[name] = nil
    end
    eq(nil, state.meta.zeta)
end)
