-- The builds that run are one panel that stays while they run.

local build = require("lvim-pack.build")
local config = require("lvim-pack.config")
local progress = require("lvim-pack.progress")

describe("lvim-pack.progress: the build panel")

--- Stand in for lvim-hud's notify module, recording what the panel is told.
local function fake_hud()
    progress.reset()
    local calls = { registered = {}, updates = {}, cleared = {} }
    package.loaded["lvim-hud.notify"] = {
        progress_register = function(id)
            calls.registered[#calls.registered + 1] = id
        end,
        progress_update = function(_, lines)
            calls.updates[#calls.updates + 1] = vim.deepcopy(lines)
        end,
        progress_clear = function(id)
            calls.cleared[#calls.cleared + 1] = id
        end,
    }
    return calls
end

local saved = package.loaded["lvim-hud.notify"]

it("is available only with lvim-hud and build_progress on", function()
    fake_hud()
    truthy(progress.available())
    config.build_progress = false
    eq(false, progress.available())
    config.build_progress = true
    package.loaded["lvim-hud.notify"] = false
    package.preload["lvim-hud.notify"] = function()
        error("absent")
    end
    eq(false, progress.available())
    package.preload["lvim-hud.notify"] = nil
end)

it("lists queued plugins, shows the one building, then ticks it", function()
    local calls = fake_hud()
    progress.queue("one")
    progress.queue("two")
    local last = calls.updates[#calls.updates]
    truthy(last[1]:find("one", 1, true) and last[1]:find("queued", 1, true), vim.inspect(last))
    progress.begin("one")
    truthy(vim.deepcopy(calls.updates[#calls.updates])[1]:find("one", 1, true))
    eq(false, calls.updates[#calls.updates][1]:find("queued", 1, true) ~= nil)
    progress.finish("one", true)
    progress.begin("two")
    progress.finish("two", false, "boom\nmore")
    local final = calls.updates[#calls.updates]
    truthy(final[1]:find("󰄬", 1, true), "a tick for the one that built")
    truthy(final[2]:find("󰅖", 1, true) and final[2]:find("boom", 1, true), "a cross and the first line of the error")
    eq(1, #calls.registered, "one panel for all of them")
    eq(0, #calls.cleared, "it stays until the pause is over")
end)

it("a build run through build.run uses the panel instead of two messages", function()
    local calls = fake_hud()
    local seen = {}
    local notify = vim.notify
    vim.notify = function(msg)
        seen[#seen + 1] = msg
    end
    local done
    build.run("panelled", "true", nil, function(ok)
        done = ok
    end)
    vim.wait(5000, function()
        return done ~= nil
    end, 10)
    vim.notify = notify
    eq(true, done)
    eq({}, seen, "no start / done messages: the panel says it")
    truthy(#calls.updates >= 2)
end)

it("restores lvim-hud", function()
    package.loaded["lvim-hud.notify"] = saved
    config.build_progress = true
end)
