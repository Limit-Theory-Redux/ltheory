-- Reproducing a run: the seed in full, crash-report facts and breadcrumbs,
-- and the LTR_PROBE per-frame hook.
--
--   LTR_SEED=<decimal uint64>  the game's seed, with LTR_AUTOSTART=1
--   LTR_PROBE=<file.lua>       a Lua file whose returned function(game, dt)
--                              runs every sim frame (tests and diagnosis)
--
-- A crash report (crash/crash-*.txt) holds a ready repro line built from
-- the facts set here.

local Repro = {}

--- A decimal string as a full 64-bit seed (tonumber would round anything
--- past 2^53). nil when it isn't one.
---@param text string|nil
---@return GameSeed|nil
function Repro.parseSeed(text)
    if type(text) ~= "string" then return nil end
    text = text:gsub("ULL$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" or text:find("%D") or #text > 20 then return nil end
    local v = 0ULL
    for i = 1, #text do
        v = v * 10ULL + (text:byte(i) - 48)
    end
    return v --[[@as GameSeed]]
end

--- A seed as plain decimal (no ULL suffix), as LTR_SEED takes it.
---@param seed GameSeed
---@return string
function Repro.seedText(seed)
    return (tostring(seed):gsub("U?L?L$", ""))
end

--- LTR_SEED, if it is set and is a seed.
---@return GameSeed|nil
function Repro.envSeed()
    local text = os.getenv("LTR_SEED")
    if not text then return nil end
    local seed = Repro.parseSeed(text)
    if not seed then Log.Warn("LTR_SEED: '%s' is not a seed (a decimal number up to 2^64-1)", text) end
    return seed
end

--- A fact for the crash report ("" removes it).
---@param key string
---@param value string
function Repro.fact(key, value)
    Core.FFI.Engine.SetCrashFact(key, value)
end

--- Runs fn with a breadcrumb: a crash inside it names what was going on.
---@generic T
---@param what string
---@param fn fun(): T
---@return T
function Repro.during(what, fn)
    Core.FFI.Engine.PushContext(what)
    local res = { fn() }
    Core.FFI.Engine.PopContext()
    return res[1]
end

---@type (fun(game: Meridian, dt: number))|false|nil
local probe = nil

--- The LTR_PROBE hook, once a sim frame. Loaded the first time; a file that
--- fails to load is reported once and left off.
---@param game Meridian
---@param dt number
function Repro.probe(game, dt)
    if probe == nil then
        probe = false
        local path = os.getenv("LTR_PROBE")
        if path and path ~= "" then
            local chunk, err = loadfile(path)
            if not chunk then
                Log.Error("LTR_PROBE: %s", err)
            else
                local fn = chunk() --[[@as TableVal|function|nil]]
                if type(fn) == "function" then
                    probe = fn --[[@as fun(game: Meridian, dt: number)]]
                    Log.Info("LTR_PROBE: running %s each frame", path)
                else
                    Log.Error("LTR_PROBE: %s has to return a function(game, dt)", path)
                end
            end
        end
    end
    if probe then probe(game, dt) end
end

return Repro
