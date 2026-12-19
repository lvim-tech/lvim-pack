-- A handler registered after its event still gets that event once.
--
-- `nvim file` reads the file before the UI is up, so a plugin that loads on BufReadPost (or VeryLazy) and
-- registers its own BufReadPost handler would never see the first file. replay.since sends the event to the
-- handlers added after a snapshot -- and to no others, which already had it.

local replay = require("lvim-pack.replay")
local load = require("lvim-pack.load")
local state = require("lvim-pack.state")

describe("lvim-pack: replaying an event to the handlers that came late")

local file = vim.fn.tempname() .. ".lua"
vim.fn.writefile({ "x" }, file)

--- Open `file` in a fresh buffer and wipe it afterwards.
local function with_buffer(fn)
    vim.cmd("silent edit " .. vim.fn.fnameescape(file))
    local buf = vim.api.nvim_get_current_buf()
    fn(buf)
    vim.cmd("silent! bwipeout! " .. buf)
end

it("runs only the handlers added after the snapshot, once per buffer", function()
    local group = vim.api.nvim_create_augroup("ReplayTest", { clear = true })
    local old, new = 0, 0
    vim.api.nvim_create_autocmd("BufReadPost", {
        group = group,
        callback = function()
            old = old + 1
        end,
    })
    with_buffer(function(buf)
        local before = replay.snapshot({ "BufReadPost" })
        vim.api.nvim_create_autocmd("BufReadPost", {
            group = group,
            callback = function(args)
                new = new + 1
                eq(buf, args.buf)
                eq(file, args.file)
            end,
        })
        eq(1, replay.since(before, { "BufReadPost" }, { buf }))
        eq(1, new, "the late handler ran")
        eq(1, old, "the old one is not run again")
    end)
    vim.api.nvim_del_augroup_by_id(group)
end)

it("respects the pattern and removes a once handler", function()
    local group = vim.api.nvim_create_augroup("ReplayTest2", { clear = true })
    with_buffer(function(buf)
        local before = replay.snapshot({ "BufReadPost" })
        local hits = {}
        vim.api.nvim_create_autocmd("BufReadPost", {
            group = group,
            pattern = "*.py",
            callback = function()
                hits.py = true
            end,
        })
        vim.api.nvim_create_autocmd("BufReadPost", {
            group = group,
            pattern = "*.lua",
            once = true,
            callback = function()
                hits.lua = (hits.lua or 0) + 1
            end,
        })
        replay.since(before, { "BufReadPost" }, { buf })
        eq(nil, hits.py, "a *.py handler does not see a .lua file")
        eq(1, hits.lua)
        eq(0, replay.since(before, { "BufReadPost" }, { buf }), "the once handler is gone")
    end)
    vim.api.nvim_del_augroup_by_id(group)
end)

it("a plugin loaded on an event gets its own handler run for the file that loaded it", function()
    local seen = 0
    local spec = {
        event = "BufReadPost",
        dir = vim.fn.tempname(),
        config = function()
            vim.api.nvim_create_autocmd("BufReadPost", {
                callback = function()
                    seen = seen + 1
                end,
            })
        end,
    }
    state.meta.replayed = { repo = "o/replayed", spec = spec, lazy = true }
    load.triggers("replayed", spec)
    vim.cmd("silent edit " .. vim.fn.fnameescape(file))
    eq(true, state.loaded.replayed)
    eq(1, seen, "the first read reached the handler the plugin registered while loading")
    vim.cmd("silent! %bwipeout!")
    state.meta.replayed, state.loaded.replayed = nil, nil
end)
