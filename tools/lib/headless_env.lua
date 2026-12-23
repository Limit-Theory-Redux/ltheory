--[[----------------------------------------------------------------------------
  headless_env: shared headless LuaJIT bootstrap for Meridian simulation tools.

  Configures package.path, Class, Toml data search paths, Log, Math,
  deterministic RNG, vector/color/position stubs, and Enums so balance and
  simulation harnesses (economy-sim, polity-sim, weapon-duel-sim) share one
  consistent engine shim layer.
----------------------------------------------------------------------------]]

---@class (exact) HeadlessEnv
---@field setGlobal fun(name: string, ...)
---@field setPreload fun(name: string, loader: fun(): ...)
---@field createRNG fun(seed?: integer): HeadlessRNG
---@field setup fun(opts?: { repoRoot?: string, loadGameConfig?: boolean, quietWarn?: boolean }): string
local HeadlessEnv = {}

---@class (exact) HeadlessRNG
---@field getUniform fun(self: HeadlessRNG): number
---@field getUniformRange fun(self: HeadlessRNG, lo: number, hi: number): number
---@field getInt fun(self: HeadlessRNG, lo: integer, hi: integer): integer
---@field getGaussian fun(self: HeadlessRNG): number
---@field getDir3 fun(self: HeadlessRNG): { x: number, y: number, z: number }
---@field get31 fun(self: HeadlessRNG): integer
---@field get64 fun(self: HeadlessRNG): integer

--- Install a headless engine shim into `_G` without polluting workspace-wide
--- LuaLS global type definitions or triggering read-only global warnings.
---@generic T
---@param name string
---@param value T
function HeadlessEnv.setGlobal(name, value)
    rawset(_G, name, value)
end

--- Register a `package.preload` module mock without triggering cross-file
--- `duplicate-set-field` collisions in LuaLS.
---@generic T
---@param name string
---@param loader fun(): T
function HeadlessEnv.setPreload(name, loader)
    rawset(package.preload, name, loader)
end

--- Resolve the repository root from this module's path.
---@return string
local function defaultRepoRoot()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]lib[/\\]headless_env%.lua$") or "."
end

--- Create a deterministic 31-bit Lehmer RNG implementing the engine's RNG interface.
---@param seed integer|nil
---@return HeadlessRNG
function HeadlessEnv.createRNG(seed)
    local state = (seed or 1) * 2654435761 % 0x7FFFFFFF
    if state == 0 then state = 1 end
    local function nextValue()
        state = (state * 48271) % 0x7FFFFFFF
        return state
    end
    ---@type HeadlessRNG
    local rng = {
        getUniform = function() return nextValue() / 0x7FFFFFFF end,
        getUniformRange = function(self, lo, hi) return lo + (hi - lo) * self:getUniform() end,
        getInt = function(self, lo, hi) return lo + math.floor(self:getUniform() * (hi - lo + 1 - 1e-12)) end,
        getGaussian = function(self) return (self:getUniform() + self:getUniform() + self:getUniform() - 1.5) * 2 end,
        getDir3 = function(self)
            local x, y, z = self:getGaussian(), self:getGaussian(), self:getGaussian()
            local l = math.sqrt(x * x + y * y + z * z)
            return { x = x / l, y = y / l, z = z / l }
        end,
        get31 = function() return nextValue() end,
        get64 = function() return nextValue() end,
    }
    return rng
end

--- Initialize the headless runtime globals and search paths.
---@param opts? { repoRoot?: string, loadGameConfig?: boolean, quietWarn?: boolean }
---@return string repoRoot
function HeadlessEnv.setup(opts)
    opts = opts or {}
    local repoRoot = opts.repoRoot or defaultRepoRoot()

    -- Simulation harnesses exercise many gameplay systems in one tight loop;
    -- raise LuaJIT's trace and mcode limits above the small 512 KB default so
    -- the JIT does not repeatedly flush and recompile hot traces.
    if jit and jit.opt then
        jit.opt.start("maxtrace=8000", "maxmcode=8192")
    end

    local scriptPath = repoRoot .. "/script/?.lua"
    local initPath = repoRoot .. "/script/?/__init__.lua"
    local toolsPath = repoRoot .. "/tools/?.lua"
    if not package.path:find(scriptPath, 1, true) then
        package.path = table.concat({
            scriptPath,
            initPath,
            toolsPath,
            package.path,
        }, ";")
    end

    if not rawget(_G, "Class") then
        dofile(repoRoot .. "/script/Core/Structures/Class.lua")
    end

    require("Shared.Data.Toml").addSearchPath(repoRoot .. "/res/data/")

    HeadlessEnv.setGlobal("Log", {
        Warn = opts.quietWarn
            and function() end
            or function(fmt, ...) io.stderr:write("WARN  " .. string.format(fmt, ...) .. "\n") end,
        Error = function(fmt, ...) io.stderr:write("ERROR " .. string.format(fmt, ...) .. "\n") end,
        Info = function() end,
        Debug = function() end,
    })

    HeadlessEnv.setGlobal("Math", {
        Round = function(x) return math.floor(x + 0.5) end,
        Clamp = function(x, lo, hi) return math.max(lo, math.min(hi, x)) end,
    })

    HeadlessEnv.setGlobal("SetLengthMetamethod", function(_) end)
    HeadlessEnv.setGlobal("rawtype", type)

    local nextGuid = 0
    HeadlessEnv.setGlobal("Guid", {
        Create = function()
            nextGuid = nextGuid + 1
            return nextGuid
        end,
    })

    HeadlessEnv.setGlobal("Color", function(r, g, b, a) return { r = r or 1, g = g or 1, b = b or 1, a = a or 1 } end)
    HeadlessEnv.setGlobal("Vec3f", function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end)
    HeadlessEnv.setGlobal("Vec3d", function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end)
    HeadlessEnv.setGlobal("Vec2f", function(x, y) return { x = x or 0, y = y or 0 } end)

    ---@param x? number
    ---@param y? number
    ---@param z? number
    ---@return { x: number, y: number, z: number }
    local function newPosition(x, y, z)
        return { x = x or 0, y = y or 0, z = z or 0 }
    end
    HeadlessEnv.setGlobal("Position", setmetatable({ New = newPosition }, {
        __call = function(_, x, y, z) return newPosition(x, y, z) end,
    }))

    HeadlessEnv.setGlobal("Ray", function(px, py, pz, dirx, diry, dirz, tMin, tMax)
        return {
            tMin = tMin or 0,
            tMax = tMax or 1,
            px = px or 0,
            py = py or 0,
            pz = pz or 0,
            dirx = dirx or 0,
            diry = diry or 0,
            dirz = dirz or 0,
        }
    end)

    -- Load real weapon and combat enums (used by Sfx, WeaponDefs, TurretHitModel, etc.)
    -- with a fallback metatable for unshimmed engine enum namespaces.
    HeadlessEnv.setGlobal("Enums", setmetatable({}, {
        ---@param t table<string, table<string, integer>>
        ---@param k string
        ---@return table<string, integer>
        __index = function(t, k)
            local v = setmetatable({}, { __index = function() return 1 end })
            t[k] = v
            return v
        end,
    }))
    dofile(repoRoot .. "/script/Enums/WeaponEnums.lua")
    dofile(repoRoot .. "/script/Enums/CombatEnums.lua")

    HeadlessEnv.setGlobal("RNG", {
        Create = HeadlessEnv.createRNG,
        FromTime = function() return HeadlessEnv.createRNG(os.time()) end,
    })

    if opts.loadGameConfig then
        HeadlessEnv.setGlobal("Config", { gen = {}, game = {} })
        require("Config.General.GameConfig")
    end

    return repoRoot
end

return HeadlessEnv
