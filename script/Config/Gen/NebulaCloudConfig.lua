-- Local dust clouds (NebulaCloudSystem:populate): how each kind lies, in the cloud's own size. Which
-- planets and belts have one, where and how large comes from the rules
-- (`Config/Gen/Rulesets/Shared/NebulaClouds`). Design: doc/script/nebula-clouds.md
--
-- - `body`: its radii along its orbit (times the rules' `stretch` for a trojan cloud), across the
--   orbit's plane and toward the body it orbits;
-- - `bow`: how far its ends bend toward that body;
-- - `shear`: how far the orbit's shear has drawn its threads out along it (1: not at all);
-- - `depth`: how much dust it holds against `Config.render.spaceLight.dustClouds.thickness`.
Config.gen.nebulaClouds = {
    clearRadii      = 40,   -- no cloud comes nearer a planet or moon than this many of its radii
    minScale        = 0.35, -- a cloud shrunk below this share of its size to stay clear is left out
    kinds = {
        -- Dust held at L4 or L5: a cigar along the orbit, about half as high as it is deep
        trojan    = { body = { 0.62, 0.42, 0.62 }, bow = 0.35, shear = 1.7, depth = 1.0 },
        -- Dust a planet holds in step with it, some way behind it on its orbit: long, flat and thin
        wake      = { body = { 1.9, 0.34, 0.60 }, bow = 0.12, shear = 2.4, depth = 0.6 },
        -- What two asteroids left when they met: a narrow trail of parallel streaks behind its head
        collision = { body = { 1.6, 0.20, 0.26 }, bow = 0.0, shear = 5.0, depth = 1.6 },
        -- What a moon that broke up left along its orbit, round its rocks: long, narrow and bowed
        trail     = { body = { 1.8, 0.10, 0.16 }, bow = 0.02, shear = 3.5, depth = 1.0 },
    },
}
