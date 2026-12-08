-- Local nebula and dust clouds (NebulaCloudSystem:populate): soft ellipsoid
-- blobs that thicken the space haze round some planets. Sizes are in the
-- planet's radii, so a cloud keeps its look whatever scale the system has.
Config.gen.nebulaClouds = {
    chancePerPlanet = 0.6,           -- a planet has a cloud this often (by the system's seed)
    distance        = { 10, 24 },    -- the cloud's centre from the planet's, in its radii
    size            = { 12, 28 },    -- the cloud's radius, in the planet's radii: it dwarfs the planet
    blobs           = { 9, 12 },     -- additive blobs per cloud
    carves          = { 2, 3 },      -- carving blobs per cloud (lanes and holes)
    flatten         = { 0.15, 0.55 },-- a blob's shorter radii against its longest: walls and sheets
    pillars         = 0.3,           -- the share of blobs that are pillars (a tall column, thin across)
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
