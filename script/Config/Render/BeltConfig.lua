-- Asteroid belt / ring culling (Rust InstanceField, render/instance_field.rs)
Config.render.belt = {
    -- Worker threads for the per-frame belt cull. 0 or 1 = single-threaded on
    -- the main thread. Output is identical for any value. Fields smaller
    -- than ~20k asteroids always run inline. Env LTHEORY_BELT_WORKERS overrides.
    workers = 0,
    -- How many rocks a star-system belt and a planetary ring get. A belt:
    -- its circumference (world units) x its density x `beltPerUnit`; a ring:
    -- its density (0..1) x `ringMax`. Each clamped to [min, max].
    beltPerUnit = 0.05,
    beltMin     = 2000,
    beltMax     = 100000,
    ringMin     = 5000,
    ringMax     = 100000,
    -- The most rocks one belt or ring draws per frame (nearest chunks first);
    -- the GPU's vertex budget is the real limit, the cull is cheap.
    maxDrawnPerFrame = 20000,
}
