-- Scan the lvim-* plugins beside this checkout and report what each one's code requires:
--   nvim -l scripts/deps.lua [plugins-dir]
-- hard: required at the top level of a file, or required without pcall and never pcall'd anywhere in the plugin.
-- optional: only ever pcall'd (or only in health.lua). review: pcall'd in one place and required bare in another.
-- Reports only; writes nothing.

local here = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(arg[0])))
local root = vim.fs.abspath(arg[1] or vim.fs.dirname(here))
local THIRD = { sqlite = "sqlite.lua" }

local plugins, owner = {}, {}
for name, kind in vim.fs.dir(root) do
    local lua = root .. "/" .. name .. "/lua"
    if kind == "directory" and name:match("^lvim%-") and vim.uv.fs_stat(lua) then
        plugins[#plugins + 1] = name
        for entry in vim.fs.dir(lua) do
            owner[(entry:gsub("%.lua$", ""))] = name
        end
    end
end
table.sort(plugins)

local function scan(plugin)
    local seen = {}
    local files = vim.fs.find(function(n)
        return n:match("%.lua$") ~= nil
    end, { path = root .. "/" .. plugin .. "/lua", type = "file", limit = math.huge })
    for _, file in ipairs(files) do
        local health = file:match("/health%.lua$") ~= nil
        for line in io.lines(file) do
            local code = line:match("^%s*%-%-") and "" or line
            for pos, mod in code:gmatch("()require[%s%(,]*[\"']([%w_%-]+)") do
                local dep = owner[mod] or THIRD[mod]
                if dep and dep ~= plugin then
                    local s = seen[dep] or { top = false, bare = false, safe = false }
                    seen[dep] = s
                    local safe = code:sub(1, pos - 1):match("pcall%s*%(%s*$") ~= nil or code:match("pcall%s*%(function") ~= nil
                    if safe or health then
                        s.safe = true
                    else
                        s.bare = true
                        if code:match("^local%s") or code:match("^require") then
                            s.top = true
                        end
                    end
                end
            end
        end
    end
    local hard, optional, review = {}, {}, {}
    for dep, s in pairs(seen) do
        if s.top or (s.bare and not s.safe) then
            hard[#hard + 1] = dep
        elseif s.bare then
            review[#review + 1] = dep
        else
            optional[#optional + 1] = dep
        end
    end
    table.sort(hard)
    table.sort(optional)
    table.sort(review)
    local top = {}
    for dep, s in pairs(seen) do
        top[dep] = s.top
    end
    return { requires = hard, optional = optional, review = review, top = top }
end

local result = {}
for _, p in ipairs(plugins) do
    result[p] = scan(p)
end

-- A cycle closed by a require that only happens inside a function is not a load dependency: the lower layer reaches up at run time
-- (lvim-utils → lvim-msgarea). Such an edge is demoted to optional; what is left in `cycles` is a real load-time cycle.
local function reaches(from, to, seen)
    for _, d in ipairs(result[from] and result[from].requires or {}) do
        if d == to then
            return true
        end
        if not seen[d] then
            seen[d] = true
            if reaches(d, to, seen) then
                return true
            end
        end
    end
    return false
end
local demoted = {}
for _, p in ipairs(plugins) do
    local r = result[p]
    for i = #r.requires, 1, -1 do
        local d = r.requires[i]
        if not r.top[d] and reaches(d, p, {}) then
            table.remove(r.requires, i)
            r.optional[#r.optional + 1] = d
            demoted[#demoted + 1] = p .. " -> " .. d
        end
    end
    r.top = nil
end

-- cycles in the hard graph
local cycles, state, stack = {}, {}, {}
local function visit(p)
    state[p] = 1
    stack[#stack + 1] = p
    for _, d in ipairs(result[p] and result[p].requires or {}) do
        if state[d] == 1 then
            local from = 1
            while stack[from] ~= d do
                from = from + 1
            end
            cycles[#cycles + 1] = table.concat(stack, " -> ", from) .. " -> " .. d
        elseif not state[d] then
            visit(d)
        end
    end
    stack[#stack] = nil
    state[p] = 2
end
for _, p in ipairs(plugins) do
    if not state[p] then
        visit(p)
    end
end

-- A hard dependency (`requires` in the plugin's pack.lua) is required plainly. This lists every one a pcall can swallow, whether the
-- pcall is on the same line or a `pcall(function() … end)` block around it. The two below are deliberate.
local ALLOWED = {
    ["lvim-installer/lua/lvim-installer/bootstrap.lua"] = "lvim-pkg", -- runs on a first install, before lvim-pkg is cloned
    ["lvim-fuzzy-picker/lua/lvim-picker/build/actions.lua"] = "lvim-ui", -- re-raised with error()
}
local swallowed = {}
for _, p in ipairs(plugins) do
    local manifest = vim.fn.glob(root .. "/" .. p .. "/lua/*/pack.lua", true, true)[1]
    local hard = {}
    for _, repo in ipairs(manifest and dofile(manifest).requires or {}) do
        hard[repo:match("([^/]+)$")] = true
    end
    local files = vim.fs.find(function(n)
        return n:match("%.lua$") ~= nil and n ~= "health.lua"
    end, { path = root .. "/" .. p .. "/lua", type = "file", limit = math.huge })
    for _, file in ipairs(files) do
        local rel, block, number = file:sub(#root + 2), nil, 0
        for line in io.lines(file) do
            number = number + 1
            local code = line:match("^%s*%-%-") and "" or line
            local indent = #code:match("^%s*")
            if block and indent <= block and code:match("^%s*end") then
                block = nil
            end
            -- `pcall(require("x").fn, …)` is not one: the require runs before the pcall and raises
            local inline = code:match("pcall%s*%(%s*require%s*,") or code:match("pcall%s*%(function.*require")
            if inline or block then
                local mod = code:match("require[%s%(,]*[\"']([%w_%-]+)")
                local dep = mod and (owner[mod] or THIRD[mod])
                if dep and dep ~= p and hard[dep] and ALLOWED[rel] ~= dep then
                    swallowed[#swallowed + 1] = rel .. ":" .. number .. " " .. dep
                end
            end
            if not block and code:match("pcall%s*%(function%s*%(%s*%)%s*$") then
                block = indent
            end
        end
    end
end

io.write(vim.json.encode({ plugins = result, cycles = cycles, demoted = demoted, swallowed = swallowed }), "\n")
