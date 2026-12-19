-- lvim-pack.replay: give a late handler the event it was too late for.
--
-- `nvim file` reads the file before the UI is up, and a plugin loaded on `event = "BufReadPost"` (or on
-- `VeryLazy`) registers its OWN BufReadPost handlers while it loads — after the read they were meant for.
-- Nothing re-sends it, so the statusline, the indent guides, the LSP attach … miss the first file.
--
-- The fix is to send the event again, but ONLY to the handlers that did not exist before: firing the event
-- through `nvim_exec_autocmds` would run every old handler a second time too. So a caller takes a
-- `snapshot` before the load, and `since` runs the handlers added after it, for the buffers it names.
--
---@module "lvim-pack.replay"

local M = {}

--- The ids of the handlers registered now for `events`.
---@param events string[]
---@return table<integer, boolean>
function M.snapshot(events)
    local ids = {}
    for _, au in ipairs(vim.api.nvim_get_autocmds({ event = events })) do
        if au.id then
            ids[au.id] = true
        end
    end
    return ids
end

--- Whether a handler's pattern covers the buffer. Patterns without a slash match the file's tail, like Vim's.
---@param au table
---@param buf integer
---@param event string
---@return boolean
local function applies(au, buf, event)
    if au.buflocal then
        return au.buffer == buf
    end
    local pat = au.pattern
    if pat == nil or pat == "*" then
        return true
    end
    local subject
    if event == "FileType" then
        subject = vim.bo[buf].filetype
    else
        subject = vim.api.nvim_buf_get_name(buf)
        if not pat:find("/", 1, true) then
            subject = vim.fn.fnamemodify(subject, ":t")
        end
    end
    if subject == "" then
        return false
    end
    local ok, re = pcall(vim.regex, vim.fn.glob2regpat(pat))
    return ok and re:match_str(subject) ~= nil
end

--- Run the handlers of `events` that were not in `before`, once for each buffer in `bufs`.
--- A `once` handler is removed after it ran, as it would have been.
---@param before table<integer, boolean>   from `snapshot`
---@param events string[]
---@param bufs integer[]
---@return integer ran  how many handler runs were made
function M.since(before, events, bufs)
    local ran = 0
    for _, au in ipairs(vim.api.nvim_get_autocmds({ event = events })) do
        if au.id and not before[au.id] then
            local done = false
            for _, buf in ipairs(bufs) do
                if not done and vim.api.nvim_buf_is_valid(buf) and applies(au, buf, au.event) then
                    local args = {
                        id = au.id,
                        event = au.event,
                        group = au.group,
                        match = au.event == "FileType" and vim.bo[buf].filetype or vim.api.nvim_buf_get_name(buf),
                        buf = buf,
                        file = vim.api.nvim_buf_get_name(buf),
                    }
                    local ok, res
                    if au.callback then
                        ok, res = pcall(au.callback, args)
                    elseif au.command and au.command ~= "" then
                        ok = pcall(vim.api.nvim_buf_call, buf, function()
                            vim.cmd(au.command)
                        end)
                    end
                    ran = ran + 1
                    if ok and (res == true or au.once) then
                        done = true
                    end
                end
            end
            if done then
                pcall(vim.api.nvim_del_autocmd, au.id)
            end
        end
    end
    return ran
end

--- The events a plugin loaded late would have missed for the files already open.
M.READ = { "BufReadPre", "BufReadPost", "BufNewFile", "FileType", "BufEnter" }

--- The buffers holding a file (loaded, with a name) — what the read events were about.
---@return integer[]
function M.file_buffers()
    local out = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) ~= "" then
            out[#out + 1] = buf
        end
    end
    return out
end

return M
