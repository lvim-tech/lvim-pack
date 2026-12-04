-- lvim-pack.help: `:help` for every plugin the loader knows — their tags kept current, and one index for
-- the plugins that are not on the runtimepath yet.
--
-- `vim.pack` writes `doc/tags` only when IT checks a plugin out. A `dir=` plugin is never checked out by it,
-- and neither is a copy cloned with plain `git` (the bootstrap) — so `:help <plugin>` did not know them at all.
-- The loader is what puts all of them on the runtimepath, so it is what keeps their tags.
--
-- A plugin still waiting for its trigger is not on the runtimepath, so its tags are not searched either. Loading
-- it for the sake of its manual would undo the lazy loading; instead its tags are gathered, with full file
-- paths, into one `doc/tags` of the loader's own that IS on the runtimepath.
--
---@module "lvim-pack.help"

local M = {}

--- A modification time as one comparable number.
---@param stat uv.fs_stat.result
---@return number
local function mtime(stat)
    return stat.mtime.sec + stat.mtime.nsec / 1e9
end

--- Whether `doc` holds help files its `tags` file does not cover: no tags yet, or a help file newer than it.
---@param doc string
---@return boolean
function M.stale(doc)
    local tags = vim.uv.fs_stat(doc .. "/tags")
    local written = tags and mtime(tags)
    local ok, iter, state = pcall(vim.fs.dir, doc)
    if not ok then
        return false
    end
    for name in iter, state do
        if name:match("%.txt$") then
            local file = vim.uv.fs_stat(doc .. "/" .. name)
            if file and (not written or mtime(file) > written) then
                return true
            end
        end
    end
    return false
end

--- Write the tags of every plugin directory whose help changed since they were written.
---@param dirs string[]  plugin root directories
---@return string[] written, table<string, string> failed  failed: plugin directory → the `:helptags` error
function M.refresh(dirs)
    local written, failed = {}, {}
    for _, dir in ipairs(dirs) do
        local doc = vim.fs.normalize(dir) .. "/doc"
        if M.stale(doc) then
            -- the argument is a path, not a pattern: no filename expansion of what it contains
            local ok, err = pcall(vim.cmd.helptags, { doc, magic = { file = false } })
            if ok then
                written[#written + 1] = dir
            else
                failed[dir] = tostring(err)
            end
        end
    end
    return written, failed
end

--- Write `root`/doc/tags with the tags of every directory in `dirs` that `skip` does not claim, each entry
--- pointing at the help file by its full path. A tag two plugins define is listed once, for the first.
--- The file is rewritten only when its content changes.
---@param root string             the index directory; `root` itself belongs on the runtimepath
---@param dirs string[]           plugin root directories
---@param skip fun(dir: string): boolean  true for a plugin Neovim already searches
---@return boolean ok, string|nil err
function M.index(root, dirs, skip)
    local entries, seen = {}, {}
    for _, dir in ipairs(dirs) do
        local doc = vim.fs.normalize(dir) .. "/doc"
        if not skip(dir) and vim.uv.fs_stat(doc .. "/tags") then
            for line in io.lines(doc .. "/tags") do
                local tag, file, address = line:match("^([^\t]+)\t([^\t]+)\t(.+)$")
                if tag and tag ~= "help-tags" and not seen[tag] then
                    seen[tag] = true
                    entries[#entries + 1] = { tag, ("%s\t%s/%s\t%s"):format(tag, doc, file, address) }
                end
            end
        end
    end
    -- Neovim searches a tags file by bisection: the order is by tag, bytewise.
    table.sort(entries, function(a, b)
        return a[1] < b[1]
    end)
    local lines = vim.tbl_map(function(e)
        return e[2]
    end, entries)

    local target = root .. "/doc/tags"
    if vim.uv.fs_stat(target) and vim.deep_equal(vim.fn.readfile(target), lines) then
        return true
    end
    local ok, err = pcall(function()
        vim.fn.mkdir(root .. "/doc", "p")
        assert(vim.fn.writefile(lines, target) == 0, "cannot write " .. target)
    end)
    return ok, not ok and tostring(err) or nil
end

return M
