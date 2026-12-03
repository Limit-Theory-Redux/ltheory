-- Local nebula and dust clouds (NebulaCloudSystem:populate): soft ellipsoid
-- blobs that thicken the space haze round some planets. Sizes are in the
-- planet's radii, so a cloud keeps its look whatever scale the system has.
Config.gen.nebulaClouds = {
    chancePerPlanet = 0.6,           -- a planet has a cloud this often (by the system's seed)
    distance        = { 2.5, 6.0 },  -- the cloud's centre from the planet's, in its radii
    size            = { 2.5, 5.0 },  -- the cloud's radius, in the planet's radii
    blobs           = { 7, 11 },     -- additive blobs per cloud
    carves          = { 2, 4 },      -- carving blobs per cloud (lanes and holes)
    flatten         = { 0.35, 0.8 }, -- a blob's shortest radius against its longest
    density         = 2.5,           -- x the space haze's density at a blob's centre (translucent, not a wall)
    -- The gas's glow, as pairs: `deep` where the gas lies shielded from the star,
    -- `hot` where the star's light ionizes it hard (each cloud picks a pair, then
    -- varies it per blob). Emission nebulae, kept muted: hydrogen-alpha's red-pink
    -- with oxygen's teal (Eagle), the same leaning teal (Veil), and a warmer one
    -- with sulphur's orange (Carina).
    palettes = {
        { deep = { 0.85, 0.36, 0.42 }, hot = { 0.46, 0.78, 0.80 } },
        { deep = { 0.42, 0.62, 0.78 }, hot = { 0.85, 0.48, 0.52 } },
        { deep = { 0.80, 0.46, 0.30 }, hot = { 0.55, 0.78, 0.76 } },
    },
}
