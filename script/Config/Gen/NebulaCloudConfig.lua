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
    -- The dust's tints: cool emission, warm dust, pale gas (each cloud picks one,
    -- then varies it per blob); mixed with the nebula's hue when lit
    tints = {
        { 0.55, 0.75, 1.00 },
        { 1.00, 0.70, 0.45 },
        { 0.85, 0.80, 0.75 },
        { 0.95, 0.55, 0.85 },
    },
}
