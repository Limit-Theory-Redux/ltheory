--[[----------------------------------------------------------------------------
  headless_env: shared headless LuaJIT bootstrap for Meridian simulation tools.

  Configures package.path, Class, Toml data search paths, Log, Math,
  deterministic RNG, vector/color/position stubs, and Enums so balance and
  simulation harnesses (economy-sim, polity-sim, weapon-duel-sim) share one
  consistent engine shim layer.
----------------------------------------------------------------------------]]

local HeadlessEnv = {}

--- Resolve the repository root from this module's path.
---@return string
local function defaultRepoRoot()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]lib[/\\]headless_env%.lua$") or "."
end

--- Create a deterministic 31-bit Lehmer RNG implementing the engine's RNG interface.
---@param seed integer|nil
---@return table
function HeadlessEnv.createRNG(seed)
    local state = (seed or 1) * 2654435761 % 0x7FFFFFFF
    if state == 0 then state = 1 end
    local rng = {}
    local function nextValue()
        state = (state * 48271) % 0x7FFFFFFF
        return state
    end
    function rng:getUniform() return nextValue() / 0x7FFFFFFF end
    function rng:getUniformRange(lo, hi) return lo + (hi - lo) * self:getUniform() end
    function rng:getInt(lo, hi) return lo + math.floor(self:getUniform() * (hi - lo + 1 - 1e-12)) end
    function rng:getGaussian() return (self:getUniform() + self:getUniform() + self:getUniform() - 1.5) * 2 end
    function rng:getDir3()
        local x, y, z = self:getGaussian(), self:getGaussian(), self:getGaussian()
        local l = math.sqrt(x * x + y * y + z * z)
        return { x = x / l, y = y / l, z = z / l }
    end
    function rng:get31() return nextValue() end
    function rng:get64() return nextValue() end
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

    if not _G.Class then
        dofile(repoRoot .. "/script/Core/Structures/Class.lua")
    end

    require("Shared.Data.Toml").addSearchPath(repoRoot .. "/res/data/")

    _G.Log = {
        Warn = opts.quietWarn
            and function() end
            or function(fmt, ...) io.stderr:write("WARN  " .. string.format(fmt, ...) .. "\n") end,
        Error = function(fmt, ...) io.stderr:write("ERROR " .. string.format(fmt, ...) .. "\n") end,
        Info = function() end,
        Debug = function() end,
    }

    _G.Math = {
        Round = function(x) return math.floor(x + 0.5) end,
        Clamp = function(x, lo, hi) return math.max(lo, math.min(hi, x)) end,
    }

    _G.SetLengthMetamethod = function(_) end
    _G.rawtype = type

    local nextGuid = 0
    _G.Guid = {
        Create = function()
            nextGuid = nextGuid + 1
            return nextGuid
        end,
    }

    _G.Color = function(r, g, b, a) return { r = r or 1, g = g or 1, b = b or 1, a = a or 1 } end
    _G.Vec3f = function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
    _G.Vec3d = function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
    _G.Vec2f = function(x, y) return { x = x or 0, y = y or 0 } end
    _G.Position = { New = function(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end }

    -- Load real weapon and combat enums (used by Sfx, WeaponDefs, TurretHitModel, etc.)
    -- with a fallback metatable for unshimmed engine enum namespaces.
    _G.Enums = setmetatable({}, {
        __index = function(t, k)
            local v = setmetatable({}, { __index = function() return 1 end })
            t[k] = v
            return v
        end,
    })
    dofile(repoRoot .. "/script/Enums/WeaponEnums.lua")
    dofile(repoRoot .. "/script/Enums/CombatEnums.lua")

    _G.RNG = {
        Create = HeadlessEnv.createRNG,
        FromTime = function() return HeadlessEnv.createRNG(os.time()) end,
    }

    if opts.loadGameConfig then
        _G.Config = { gen = {}, game = {} }
        require("Config.General.GameConfig")
    end

    return repoRoot
end

return HeadlessEnv
