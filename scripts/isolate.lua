-- Load each plugin in a clean Neovim with ONLY its hard dependencies on the runtimepath, and report what fails:
--   nvim -l scripts/isolate.lua <scan.json> [plugins-dir]
-- Every module of the plugin is required and setup({}) is called. A failed require of another plugin is recorded even when a pcall
-- swallows it, so nothing has to be edited to see it. The XDG homes must point at a throwaway directory.
local scan_file = assert(arg[1], "scan.json")
local root = vim.fs.abspath(arg[2] or vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(arg[0])))))
assert((vim.env.XDG_STATE_HOME or ""):match("^/tmp/"), "set the XDG homes to a throwaway directory")
local scan = vim.json.decode(table.concat(vim.fn.readfile(scan_file), "\n")).plugins

local names = vim.tbl_keys(scan)
table.sort(names)
local owned = {}
for _, p in ipairs(names) do
    for entry in vim.fs.dir(root .. "/" .. p .. "/lua") do
        owned[(entry:gsub("%.lua$", ""))] = p
    end
end

local probe = [==[
local plugin, owned = %q, vim.json.decode(%q)
local missing, errors, real = {}, {}, require
require = function(m)
    local ok, res = pcall(real, m)
    if not ok then
        local o = owned[m:match("^[^%%.]+")]
        if o and o ~= plugin and tostring(res):match("module '.-' not found") then
            missing[o] = true
        end
        error(res, 0)
    end
    return res
end
local lua = %q
for _, f in ipairs(vim.fs.find(function(n) return n:match("%%.lua$") ~= nil end, { path = lua, type = "file", limit = math.huge })) do
    local mod = f:sub(#lua + 2, -5):gsub("/init$", ""):gsub("/", ".")
    local ok, err = pcall(require, mod)
    if not ok then errors[#errors + 1] = mod .. ": " .. tostring(err):match("^[^\n]*") end
end
for entry in vim.fs.dir(lua) do
    local ok, m = pcall(require, (entry:gsub("%%.lua$", "")))
    if ok and type(m) == "table" and type(m.setup) == "function" then
        local done, err = pcall(m.setup, {})
        if not done then errors[#errors + 1] = "setup: " .. tostring(err):match("^[^\n]*") end
    end
end
io.stdout:write("RESULT " .. vim.json.encode({ missing = vim.tbl_keys(missing), errors = errors }) .. "\n")
vim.cmd("qa!")
]==]

local bad = 0
for _, p in ipairs(names) do
    local rtp, queue = { [p] = true }, { p }
    while #queue > 0 do
        for _, d in ipairs(scan[table.remove(queue)].requires) do
            if scan[d] and not rtp[d] then
                rtp[d] = true
                queue[#queue + 1] = d
            end
        end
    end
    local file = vim.env.XDG_STATE_HOME .. "/probe.lua"
    vim.fn.mkdir(vim.env.XDG_STATE_HOME, "p")
    vim.fn.writefile(vim.split(probe:format(p, vim.json.encode(owned), root .. "/" .. p .. "/lua"), "\n"), file)
    local cmd = { vim.v.progpath, "--clean", "--headless", "-i", "NONE", "-n" }
    for d in pairs(rtp) do
        vim.list_extend(cmd, { "--cmd", "set rtp+=" .. root .. "/" .. d })
    end
    vim.list_extend(cmd, { "-c", "luafile " .. file, "-c", "qa!" })
    local out = vim.system(cmd, { text = true, timeout = 15000 }):wait()
    local line = ((out.stdout or "") .. (out.stderr or "")):match("RESULT (%b{})")
    if not line then
        bad = bad + 1
        print(p .. " | no result (exit " .. out.code .. ")")
    else
        local r = vim.json.decode(line)
        if #r.errors > 0 or #r.missing > 0 then
            bad = bad + 1
            table.sort(r.missing)
            print(p .. " | missing: " .. table.concat(r.missing, " ") .. (r.errors[1] and (" | ERR " .. #r.errors .. ": " .. r.errors[1]:sub(1, 150)) or ""))
        end
    end
end
print(("%d plugins, %d with something to look at"):format(#names, bad))
