-- lvim-pack.deps: the dependency graph resolver.
--
-- It lives HERE, inside the loader, and not in the data hub it came from: the loader cannot work
-- without it, and a resolver reached across a plugin boundary could be missing at exactly the
-- moment it is needed — which is what used to happen, silently, when a dev checkout had not yet
-- been put on the runtimepath.
-- Expands the `dependencies` declared on plugin specs into the flat module map the
-- loader installs from: every dependency — recursively — becomes its own module entry
-- so vim.pack clones it (vim.pack does NOT auto-install dependencies), while load order
-- is preserved through the normalized `dependencies` name list.
--
-- A dependency may be a bare "owner/repo" string, or a spec table carrying its own
-- config/opts and version pin:
--     dependencies = {
--       "owner/repo",
--       { "owner/repo2", opts = {...}, config = fn, commit = "abc123" },
--     }
-- Its config/opts run when it loads (deps load before their parent), and any pin
-- (commit/version/branch) is kept. A dependency can also be pinned by name through the
-- snapshot, exactly like a top-level plugin (applied by the loader, not here).
--
-- Plugins that exist ONLY as a dependency are tagged `dependency = true` + `dep_of` so
-- the installer can mark them in the browser; plugins also declared at top level keep
-- their own (authoritative) spec and are never tagged.
--
---@module "lvim-pack.deps"

local M = {}

-- Manifests read so far, by checkout (false: it has none), shared by `bundle` and `resolve` so each is read once a start.
-- `M.forget` starts it over after a clone, when a manifest may have appeared.
---@type table<string, table|false>
local manifests = {}

--- Drop the manifests read so far: what was not on disk may be now.
---@return nil
function M.forget()
    manifests = {}
end

--- Load a module's OWN distribution manifest (`lua/<name>/pack.lua`) from its plugin directory, if present.
--- A dir= (dev) plugin is read from its checkout; an installed plugin from the package opt dir. Returns the
--- table it exports, or nil (no manifest / unreadable / not on disk yet — e.g. first install before clone).
---@param repo string   "owner/repo"
---@param spec table     its module spec (may carry `dir`)
---@return table|nil
local function read_pack_manifest(repo, spec)
    local name = repo:match("([^/]+)$")
    if not name then
        return nil
    end
    local base = spec.dir or (vim.fn.stdpath("data") .. "/site/pack/core/opt/" .. name)
    local known = manifests[base]
    if known ~= nil then
        return known or nil
    end
    manifests[base] = false
    local file = base .. "/lua/" .. name .. "/pack.lua"
    if not vim.uv.fs_stat(file) then
        -- A repo whose Lua module is not named like it (lvim-fuzzy-picker → lua/lvim-picker). Only the lvim set is searched.
        file = name:match("^lvim%-") and vim.fn.glob(base .. "/lua/*/pack.lua", true, true)[1] or nil
        if not file then
            return nil
        end
    end
    local ok, manifest = pcall(dofile, file)
    manifests[base] = (ok and type(manifest) == "table") and manifest or false
    return manifests[base] or nil
end

--- Repo basename → the name its Lua module has, from every manifest that states it (`modules` in the umbrella's pack.lua).
---@param modules table<string, table|false>
---@return table<string, string>
local function aliases(modules)
    local map = {}
    for repo, spec in pairs(modules) do
        if type(spec) == "table" then
            local manifest = read_pack_manifest(repo, spec)
            for name, mod in pairs(manifest and manifest.modules or {}) do
                map[name] = mod
            end
        end
    end
    return map
end

--- The name a repo is known by: its basename, or the module name a manifest states for it.
---@param map table<string, string>
---@param repo string
---@return string
local function module_name(map, repo)
    local name = repo:match("([^/]+)$") or repo
    return map[name] or name
end

--- DISTRIBUTION expansion: for every module that ships its own `pack.lua` (an umbrella like lvim-nvim), ensure
--- each plugin it lists is registered so the package manager installs it — WITHOUT making it a load-order
--- dependency (so each still loads on its own spec / lazy triggers). A plugin the user ALREADY declared (top
--- level, with its own config/opts) is left untouched — the user's spec is authoritative; this only FILLS IN
--- the ones they did not declare. Mutates and returns `modules`. Call BEFORE `M.resolve`.
---@param modules table<string, table|false>
---@return table<string, table|false>
function M.bundle(modules)
    -- Snapshot the roots first; the loop inserts new (install-only) entries as it goes.
    local roots = {}
    for repo, spec in pairs(modules) do
        if type(spec) == "table" then
            roots[#roots + 1] = repo
        end
    end
    -- What the host already declared (a disabled entry included), by module name: a renamed repo listed here and declared
    -- there under its old name is ONE plugin, and a second clone of it would shadow the first on the runtimepath.
    local map = aliases(modules)
    local declared = {}
    for repo in pairs(modules) do
        declared[module_name(map, repo)] = true
    end
    for _, repo in ipairs(roots) do
        local manifest = read_pack_manifest(repo, modules[repo])
        local deps = manifest and manifest.dependencies
        if type(deps) == "table" then
            for _, dep in ipairs(deps) do
                local drepo = type(dep) == "string" and dep or (type(dep) == "table" and dep[1] or nil)
                local name = drepo and module_name(map, drepo)
                if name and not declared[name] then
                    declared[name] = true
                    -- Install-only: register it so vim.pack clones it. NOT added to any `dependencies` list,
                    -- so it loads on its own (lazy) spec — its config is the user's to add.
                    modules[drepo] = { bundled = true, bundled_by = repo }
                end
            end
        end
    end
    return modules
end

--- Normalize one dependency entry to (repo, spec-without-the-repo).
---@param dep string|table
---@return string|nil repo, table spec
local function normalize(dep)
    if type(dep) == "string" then
        return dep, {}
    end
    if type(dep) == "table" and type(dep[1]) == "string" then
        local spec = {}
        for k, v in pairs(dep) do
            if k ~= 1 then
                spec[k] = v
            end
        end
        return dep[1], spec
    end
    return nil, {}
end

--- Append a plugin's OWN hard dependencies (`requires` in its pack.lua) to the spec's `dependencies`. What the spec already
--- lists stays first and stays authoritative. A repo the host declared under its module name (lvim-picker for
--- lvim-fuzzy-picker) is that entry, not a second plugin.
---@param modules table<string, table|false>
---@param map table<string, string>
---@param repo string
---@param spec table
local function add_requires(modules, map, repo, spec)
    local manifest = read_pack_manifest(repo, spec)
    local requires = manifest and manifest.requires
    if type(requires) ~= "table" or #requires == 0 then
        return
    end
    local listed, list = {}, {}
    for _, dep in ipairs(spec.dependencies or {}) do
        local drepo = normalize(dep)
        if drepo then
            listed[module_name(map, drepo)] = true
        end
        list[#list + 1] = dep
    end
    for _, dep in ipairs(requires) do
        local name = module_name(map, dep)
        if not listed[name] then
            listed[name] = true
            local key = dep
            if modules[key] == nil then
                for other in pairs(modules) do
                    if module_name(map, other) == name then
                        key = other
                        break
                    end
                end
            end
            if modules[key] ~= false then
                list[#list + 1] = key
            end
        end
    end
    spec.dependencies = list
end

--- Expand every spec's `dependencies` (and each plugin's own `requires`) into top-level module entries (recursively).
--- Mutates and returns `modules` (repo → spec). Cycle-safe.
---@param modules table<string, table|false>
---@return table<string, table|false>
function M.resolve(modules)
    local seen = {}
    local map = aliases(modules)

    local function visit(repo, spec)
        if seen[repo] or type(spec) ~= "table" then
            return
        end
        seen[repo] = true
        add_requires(modules, map, repo, spec)
        local deps = spec.dependencies
        if type(deps) ~= "table" or #deps == 0 then
            return
        end
        -- Normalize spec.dependencies to a flat list of repo strings, so the loader's
        -- existing `dep:match("([^/]+)$")` load-order walk keeps working.
        local names = {}
        for _, dep in ipairs(deps) do
            local drepo, dspec = normalize(dep)
            if drepo then
                names[#names + 1] = drepo
                if not modules[drepo] then
                    -- Pulled in only as a dependency: register it so vim.pack installs it.
                    dspec.dependency = true
                    dspec.dep_of = repo
                    modules[drepo] = dspec
                end
                visit(drepo, modules[drepo]) -- recurse (its own deps); seen-guarded
            end
        end
        spec.dependencies = names
    end

    -- Snapshot the original keys first; visit() inserts new ones as it goes.
    local roots = {}
    for repo, spec in pairs(modules) do
        if type(spec) == "table" then
            roots[#roots + 1] = repo
        end
    end
    for _, repo in ipairs(roots) do
        visit(repo, modules[repo])
    end
    return modules
end

return M
