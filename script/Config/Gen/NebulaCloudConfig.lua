-- Local dust clouds (NebulaCloudSystem:populate): soft ellipsoid blobs that thicken the space
-- haze at the Lagrange points L4 and L5 of some planets. Where they are, and how large, comes from
-- the rules (`Config/Gen/Rulesets/Shared/NebulaClouds`); this is how they are built and drawn.
Config.gen.nebulaClouds = {
    clearRadii      = 40,            -- no cloud comes nearer a planet or moon than this many of its radii
    minScale        = 0.35,          -- a cloud shrunk below this share of its size to stay clear is left out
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
