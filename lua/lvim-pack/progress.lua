-- lvim-pack.progress: one panel for the builds that are running.
--
-- A native build takes minutes, and a notification that fades after a few seconds says nothing about a build that
-- is still going. While any build runs, ONE lvim-hud progress panel lists them — each with a spinner while it
-- builds, a tick or a cross once it is done, "queued" for the ones waiting their turn — and it clears a few
-- seconds after the last one ends (longer when one failed). lvim-hud is soft: without it (or with
-- `build_progress = false`) `available()` is false and the caller falls back to plain messages.
--
---@module "lvim-pack.progress"

local config = require("lvim-pack.config")

local M = {}

local ID = "lvim-pack-build"
local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local ICON = { ok = "󰄬", fail = "󰅖", queued = "󰔟" }

---@type table<string, { status: "queued"|"building"|"ok"|"fail", err?: string }>
local rows = {}
local order = {}
local timer, frame, registered = nil, 1, false
local clear_timer

---@return table|nil
local function hud()
    local ok, nm = pcall(require, "lvim-hud.notify")
    if ok and type(nm) == "table" and nm.progress_register and nm.progress_update and nm.progress_clear then
        return nm
    end
    return nil
end

--- Whether the panel can be drawn (lvim-hud is there and `build_progress` is not off).
---@return boolean
function M.available()
    return config.build_progress ~= false and hud() ~= nil
end

local function building()
    for _, r in pairs(rows) do
        if r.status == "building" then
            return true
        end
    end
    return false
end

local function render()
    local nm = hud()
    if not nm then
        return
    end
    local lines = {}
    for _, name in ipairs(order) do
        local r = rows[name]
        local mark = r.status == "building" and SPINNER[frame] or ICON[r.status]
        local line = (" %s %s"):format(mark, name)
        if r.status == "queued" then
            line = line .. "  — queued"
        elseif r.status == "fail" and r.err then
            line = line .. "  — " .. (vim.split(vim.trim(r.err), "\n")[1] or ""):sub(1, 80)
        end
        lines[#lines + 1] = line
    end
    nm.progress_update(ID, lines)
end

local function stop_timer()
    if timer then
        timer:stop()
        timer:close()
        timer = nil
    end
end

local function start_timer()
    if timer then
        return
    end
    timer = vim.uv.new_timer()
    timer:start(
        0,
        90,
        vim.schedule_wrap(function()
            if building() then
                frame = frame % #SPINNER + 1
                render()
            end
        end)
    )
end

local function ensure()
    local nm = hud()
    if clear_timer then
        clear_timer:stop()
        clear_timer:close()
        clear_timer = nil
    end
    if not registered and nm then
        nm.progress_register(ID, { name = "Build", icon = "󰏗", header_hl = "LvimNotifyHeaderInfo" })
        registered = true
    end
end

--- Put a plugin in the panel as waiting its turn.
---@param name string
function M.queue(name)
    ensure()
    if not rows[name] then
        order[#order + 1] = name
    end
    rows[name] = { status = "queued" }
    render()
end

--- A plugin's build started.
---@param name string
function M.begin(name)
    ensure()
    if not rows[name] then
        order[#order + 1] = name
    end
    rows[name] = { status = "building" }
    start_timer()
    render()
end

--- A plugin's build ended. When none is left running (or waiting), the panel clears itself after a pause.
---@param name string
---@param ok boolean
---@param err? string
function M.finish(name, ok, err)
    if not rows[name] then
        return
    end
    rows[name] = { status = ok and "ok" or "fail", err = err }
    render()
    for _, r in pairs(rows) do
        if r.status == "building" or r.status == "queued" then
            return
        end
    end
    stop_timer()
    local failed = false
    for _, r in pairs(rows) do
        failed = failed or r.status == "fail"
    end
    clear_timer = vim.uv.new_timer()
    clear_timer:start(
        failed and 12000 or 4000,
        0,
        vim.schedule_wrap(function()
            if clear_timer then
                clear_timer:close()
                clear_timer = nil
            end
            local nm = hud()
            if nm then
                nm.progress_clear(ID)
            end
            rows, order, registered = {}, {}, false
        end)
    )
end

--- Forget every row and stop the timers (a new session of builds starts from nothing).
function M.reset()
    stop_timer()
    if clear_timer then
        clear_timer:stop()
        clear_timer:close()
        clear_timer = nil
    end
    rows, order, registered = {}, {}, false
end

return M
