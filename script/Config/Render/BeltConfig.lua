-- Asteroid belt / ring culling (Rust InstanceField, render/instance_field.rs)
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end
local function km(k) return metres(k * 1000) end
Config.render.belt = {
    -- Worker threads for the per-frame belt cull. 0 or 1 = single-threaded on
    -- the main thread. Output is identical for any value. Fields smaller
    -- than ~20k asteroids always run inline. Env LTHEORY_BELT_WORKERS overrides.
    workers = 0,
    -- How many rocks a star-system belt and a planetary ring get. A belt:
    -- its circumference x its density x `beltPerUnit` (per game unit, 0.005 a km); a ring:
    -- its density (0..1) x `ringMax`. Each clamped to [min, max].
    beltPerUnit = 0.005 / km(1),
    beltMin     = 2000,
    beltMax     = 100000,
    ringMin     = 5000,
    ringMax     = 100000,
    -- The most rocks one belt or ring draws per frame (nearest chunks first);
    -- the GPU's vertex budget is the real limit, the cull is cheap.
    maxDrawnPerFrame = 20000,
    -- A rock switching level of detail cross-fades its two meshes while it is within this factor of the
    -- switch's size in pixels (1: switches at once). InstanceField:setLodBlend.
    lodBlend = 1.2,
}
