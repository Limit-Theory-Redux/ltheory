-- Asteroid belt / ring culling (Rust InstanceField, render/instance_field.rs)
Config.render.belt = {
    -- Worker threads for the per-frame belt cull. 0 or 1 = single-threaded on
    -- the main thread. Output is identical for any value. Fields smaller
    -- than ~20k asteroids always run inline. Env MERIDIAN_BELT_WORKERS overrides.
    workers = 0,
    -- A rock switching level of detail cross-fades its two meshes while it is within
    -- this factor of the switch's size in pixels (1: switches at once). Off: the
    -- dithered blend of two different shapes reads as see-through rocks.
    lodBlend = 1,
}
