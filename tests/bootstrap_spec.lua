-- A bootstrap clone is left in the state `vim.pack` leaves its own: detached, and at the pin.

local bootstrap = require("lvim-pack.bootstrap")
local config = require("lvim-pack.config")

--- A throwaway repository with two commits; returns its path and the first commit.
local function repo()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local function git(...)
        return vim.trim(vim.fn.system({ "git", "-C", dir, "-c", "user.name=t", "-c", "user.email=t@t", ... }))
    end
    git("init", "--quiet", "-b", "main")
    git("commit", "--quiet", "--allow-empty", "-m", "one")
    local first = git("rev-parse", "HEAD")
    git("commit", "--quiet", "--allow-empty", "-m", "two")
    return dir, first, git
end

--- Run `settle` with `pin` answering for the name.
local function settle(dir, pin)
    local saved = config.pin
    config.pin = pin
    bootstrap.settle("x", dir)
    config.pin = saved
end

describe("lvim-pack: settling a bootstrap clone")

it("goes to the pinned commit", function()
    local dir, first, git = repo()
    settle(dir, function()
        return first
    end)
    eq(first, git("rev-parse", "HEAD"))
    eq("HEAD", git("rev-parse", "--abbrev-ref", "HEAD"))
end)

it("is detached where it is without a pin, or with one that does not exist", function()
    for _, ref in ipairs({ false, "0000000000000000000000000000000000000000" }) do
        local dir, _, git = repo()
        local head = git("rev-parse", "HEAD")
        settle(dir, function()
            return ref or nil
        end)
        eq(head, git("rev-parse", "HEAD"))
        eq("HEAD", git("rev-parse", "--abbrev-ref", "HEAD"))
    end
end)
