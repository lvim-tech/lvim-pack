-- Help tags: written for a plugin that has none, rewritten when a help file changes, left alone otherwise.

local help = require("lvim-pack.help")

--- A plugin directory with one help file defining `tag`.
---@param tag string
---@return string dir
local function plugin(tag)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. "/doc", "p")
    vim.fn.writefile({ "*" .. tag .. "*" }, dir .. "/doc/" .. tag .. ".txt")
    return dir
end

describe("lvim-pack: help tags")

it("writes the tags of a plugin that has none", function()
    local dir = plugin("fresh")
    local written, failed = help.refresh({ dir })
    eq({ dir }, written)
    eq({}, failed)
    truthy(vim.uv.fs_stat(dir .. "/doc/tags"))
end)

it("leaves current tags alone and rewrites them when a help file is newer", function()
    local dir = plugin("aging")
    help.refresh({ dir })
    eq({}, (help.refresh({ dir })), "nothing changed")
    local later = os.time() + 10
    vim.uv.fs_utime(dir .. "/doc/aging.txt", later, later)
    eq({ dir }, (help.refresh({ dir })))
end)

it("skips a plugin without help", function()
    local bare = vim.fn.tempname()
    vim.fn.mkdir(bare, "p")
    local written, failed = help.refresh({ bare })
    eq({}, written)
    eq({}, failed)
end)

it("reports a help file :helptags rejects, and still handles the rest", function()
    local bad, good = plugin("twice"), plugin("after")
    vim.fn.writefile({ "*twice*" }, bad .. "/doc/other.txt")
    local written, failed = help.refresh({ bad, good })
    eq({ good }, written)
    truthy(failed[bad])
end)

it("indexes only what is not searched already, by full path and in order", function()
    local waiting, loaded = plugin("waiting"), plugin("loaded")
    vim.fn.writefile({ "*waiting*", "*Another*" }, waiting .. "/doc/waiting.txt")
    help.refresh({ waiting, loaded })
    local root = vim.fn.tempname()
    truthy(help.index(root, { waiting, loaded }, function(dir)
        return dir == loaded
    end))
    local doc = vim.fs.normalize(waiting) .. "/doc/waiting.txt"
    eq({
        "Another\t" .. doc .. "\t/*Another*",
        "waiting\t" .. doc .. "\t/*waiting*",
    }, vim.fn.readfile(root .. "/doc/tags"))
end)
