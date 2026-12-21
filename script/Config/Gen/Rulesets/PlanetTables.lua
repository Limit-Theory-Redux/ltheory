--- What kind of planet forms where, shared by the rulesets: `Custom` rules
--- (RuleEvaluator calls `fn(rng, rule, context)`) over complete tables, so a
--- type left out of a zone has no chance there. (A Weighted rule's override
--- weights fall back to the base weight for a type they leave out.)
---
--- The zones are in AU from the star; the generator puts `orbitRadius`,
--- `planetIndex` (1 = innermost) and `planetType` in the context.
local PlanetTables = {}

local T = Enums.Gen.PlanetTypes
local Ring = Enums.Gen.AsteroidRingTypes

--- Planet type by orbit: scorched close in, temperate, then the giants past
--- the frost line, and ice far out. The uncommon real kinds (hot Jupiters,
--- super-puffs, eyeballs, iron cores, Titans) are in here at low weights.
PlanetTables.typeZones = {
    { max = 0.45, weights = { [T.Lava] = 0.3, [T.Barren] = 0.24, [T.Desert] = 0.15, [T.Toxic] = 0.08, [T.Rocky] = 0.04,
                              [T.HotJupiter] = 0.1, [T.Iron] = 0.08, [T.Eyeball] = 0.05, [T.SuperPuff] = 0.03 } },
    { max = 1.0,  weights = { [T.Toxic] = 0.22, [T.Desert] = 0.18, [T.Rocky] = 0.18, [T.Barren] = 0.17, [T.Lava] = 0.08, [T.Ocean] = 0.05,
                              [T.Eyeball] = 0.06, [T.Iron] = 0.03, [T.SuperPuff] = 0.03 } },
    { max = 2.2,  weights = { [T.Rocky] = 0.33, [T.Ocean] = 0.2, [T.Desert] = 0.18, [T.Barren] = 0.14, [T.GasGiant] = 0.1,
                              [T.SuperPuff] = 0.02 } },
    { max = 6.0,  weights = { [T.GasGiant] = 0.42, [T.Barren] = 0.13, [T.Icy] = 0.14, [T.IceGiant] = 0.14, [T.Rocky] = 0.08,
                              [T.Methane] = 0.09 } },
    { max = 1e9,  weights = { [T.IceGiant] = 0.33, [T.Icy] = 0.33, [T.GasGiant] = 0.14, [T.Barren] = 0.13, [T.Methane] = 0.07 } },
}

--- The exotic kinds: a planet is one with `exoticChance` (about one system
--- in nine, at five or six planets a system), of a kind its orbit allows.
PlanetTables.exoticChance = 0.02
PlanetTables.exoticZones = {
    { max = 0.45, weights = { [T.Carbon] = 0.35, [T.Crystal] = 0.35, [T.Shattered] = 0.3 } },
    { max = 1.0,  weights = { [T.Carbon] = 0.25, [T.Crystal] = 0.2, [T.Hycean] = 0.2, [T.Living] = 0.15, [T.Ecumenopolis] = 0.1, [T.Shattered] = 0.1 } },
    { max = 2.2,  weights = { [T.Hycean] = 0.25, [T.Living] = 0.25, [T.Ecumenopolis] = 0.25, [T.Shattered] = 0.15, [T.Carbon] = 0.1 } },
    { max = 1e9,  weights = { [T.Shattered] = 0.6, [T.Carbon] = 0.4 } },
}

--- Whether a type is one of the rare exotic kinds.
---@param planetType string|nil
---@return boolean
function PlanetTables.isExotic(planetType)
    for _, zone in ipairs(PlanetTables.exoticZones) do
        if planetType and zone.weights[planetType] then return true end
    end
    return false
end

--- The giants (the rest are rocky or exotic).
PlanetTables.giants = { [T.GasGiant] = true, [T.IceGiant] = true, [T.HotJupiter] = true, [T.SuperPuff] = true }

--- A type's family, which its map icon's frame shows: "rocky", "giant" or
--- "exotic".
---@param planetType string|nil
---@return string
function PlanetTables.family(planetType)
    if PlanetTables.isExotic(planetType) then return "exotic" end
    if planetType and PlanetTables.giants[planetType] then return "giant" end
    return "rocky"
end

--- What each type is called (`short` for the overview's Type column) and a
--- line about it (the overview's tooltip, the map).
---@type table<string, { name: string, short: string, about: string }>
PlanetTables.info = {
    [T.Rocky]        = { name = "Terrestrial world", short = "Terrestrial", about = "Land and sea under a breathable-looking sky." },
    [T.GasGiant]     = { name = "Gas giant", short = "Gas giant", about = "Banded hydrogen and helium over a crushing deep. Its upper air holds Helium-3." },
    [T.Icy]          = { name = "Ice world", short = "Ice world", about = "Frozen seas and wide polar caps." },
    [T.Desert]       = { name = "Desert world", short = "Desert", about = "Dry ochre plains under thin cloud." },
    [T.Lava]         = { name = "Lava world", short = "Lava world", about = "Close to its star; molten cracks glow on the night side." },
    [T.Ocean]        = { name = "Ocean world", short = "Ocean world", about = "Mostly sea, under heavy cloud." },
    [T.Barren]       = { name = "Barren world", short = "Barren", about = "Airless grey rock, cratered and still." },
    [T.Toxic]        = { name = "Toxic world", short = "Toxic", about = "Smothered in sulphurous cloud; a runaway greenhouse below." },
    [T.IceGiant]     = { name = "Ice giant", short = "Ice giant", about = "Cold blue bands of methane over water and ammonia ices." },
    [T.HotJupiter]   = { name = "Hot Jupiter", short = "Hot Jupiter", about = "A giant that migrated into its star's glare: locked face-on, its night side glows with its own heat. Its swollen air streams off into space." },
    [T.SuperPuff]    = { name = "Super-puff", short = "Super-puff", about = "A giant's size with a fraction of the mass: a hazy, swollen ball barely holding itself together." },
    [T.Eyeball]      = { name = "Eyeball world", short = "Eyeball", about = "Tidally locked: one face scorched, the other buried in ice, and a temperate ring along the terminator." },
    [T.Iron]         = { name = "Iron world", short = "Iron world", about = "A naked metal core, its rocky mantle long stripped away. Rich in iron and the heavy metals." },
    [T.Methane]      = { name = "Methane world", short = "Methane", about = "An orange nitrogen haze over lakes of liquid methane." },
    [T.Carbon]       = { name = "Carbon world", short = "Carbon world", about = "Born from carbon-rich dust: graphite plains, tar seas and, deep down, diamond under pressure." },
    [T.Hycean]       = { name = "Hycean world", short = "Hycean", about = "A warm global ocean under a thick hydrogen sky." },
    [T.Shattered]    = { name = "Shattered world", short = "Shattered", about = "Broken by an ancient impact. Its molten core shows through the fractures, and its debris rings it." },
    [T.Crystal]      = { name = "Crystal world", short = "Crystal", about = "Silicate spires grown in a searing sky where it rains glass. It glitters where the light falls." },
    [T.Living]       = { name = "Living world", short = "Living world", about = "Every surface overgrown. After dark, the life itself glows." },
    [T.Ecumenopolis] = { name = "Ecumenopolis", short = "Ecumenopolis", about = "One city, pole to pole, long dead. A few automated districts still burn their lights." },
}

--- The chance a planet of a type keeps an atmosphere.
PlanetTables.atmosphereChance = {
    [T.Rocky] = 0.85, [T.Ocean] = 1.0, [T.Toxic] = 1.0, [T.GasGiant] = 1.0, [T.IceGiant] = 1.0,
    [T.Desert] = 0.5, [T.Icy] = 0.35, [T.Lava] = 0.4, [T.Barren] = 0.0,
    [T.HotJupiter] = 1.0, [T.SuperPuff] = 1.0, [T.Eyeball] = 0.9, [T.Iron] = 0.0, [T.Methane] = 1.0,
    [T.Carbon] = 0.6, [T.Hycean] = 1.0, [T.Shattered] = 0.0, [T.Crystal] = 0.7, [T.Living] = 1.0,
    [T.Ecumenopolis] = 1.0,
}

--- The kinds that keep their air however close to the star: giants, and
--- the worlds whose look is their air.
PlanetTables.keepsAir = {
    [T.GasGiant] = true, [T.IceGiant] = true, [T.HotJupiter] = true, [T.SuperPuff] = true,
    [T.Hycean] = true, [T.Crystal] = true,
}

--- The kinds that face their star with one side whatever their orbit.
PlanetTables.alwaysLocked = { [T.HotJupiter] = true, [T.Eyeball] = true }

--- The ring a planet of a type has: mostly none; the giants most often, and
--- a shattered world always wears its own debris.
PlanetTables.rings = {
    [T.GasGiant] = { [Ring.None] = 0.45, [Ring.Icy] = 0.35, [Ring.Rocky] = 0.2 },
    [T.IceGiant] = { [Ring.None] = 0.55, [Ring.Icy] = 0.45 },
    [T.Icy]      = { [Ring.None] = 0.8,  [Ring.Icy] = 0.2 },
    [T.Rocky]    = { [Ring.None] = 0.8,  [Ring.Rocky] = 0.2 },
    [T.Ocean]    = { [Ring.None] = 0.85, [Ring.Rocky] = 0.1, [Ring.Icy] = 0.05 },
    [T.Desert]   = { [Ring.None] = 0.85, [Ring.Rocky] = 0.15 },
    [T.Barren]   = { [Ring.None] = 0.85, [Ring.Rocky] = 0.15 },
    [T.Toxic]    = { [Ring.None] = 0.95, [Ring.Rocky] = 0.05 },
    [T.Lava]     = { [Ring.None] = 0.95, [Ring.Rocky] = 0.05 },
    [T.HotJupiter] = { [Ring.None] = 1.0 },
    [T.SuperPuff]  = { [Ring.None] = 0.7, [Ring.Icy] = 0.3 },
    [T.Eyeball]    = { [Ring.None] = 0.9, [Ring.Rocky] = 0.1 },
    [T.Iron]       = { [Ring.None] = 0.8, [Ring.Rocky] = 0.2 },
    [T.Methane]    = { [Ring.None] = 0.8, [Ring.Icy] = 0.2 },
    [T.Carbon]     = { [Ring.None] = 0.8, [Ring.Rocky] = 0.2 },
    [T.Hycean]     = { [Ring.None] = 0.85, [Ring.Icy] = 0.15 },
    [T.Shattered]  = { [Ring.Rocky] = 1.0 },
    [T.Crystal]    = { [Ring.None] = 0.7, [Ring.Rocky] = 0.3 },
    [T.Living]     = { [Ring.None] = 0.9, [Ring.Rocky] = 0.1 },
    [T.Ecumenopolis] = { [Ring.None] = 0.6, [Ring.Rocky] = 0.4 },
}

--- Pick a key of `weights` by weight, in a fixed order (repeatable per seed).
---@param rng RNG
---@param weights table<string, number>
---@return string|nil
function PlanetTables.pick(rng, weights)
    ---@type string[]
    local keys = {}
    local total = 0
    for key, w in pairs(weights) do
        if w > 0 then
            keys[#keys + 1] = key
            total = total + w
        end
    end
    if total <= 0 then return nil end
    table.sort(keys)
    local roll = rng:getUniformRange(0, total)
    for _, key in ipairs(keys) do
        roll = roll - weights[key]
        if roll <= 0 then return key end
    end
    return keys[#keys]
end

--- A Custom rule for `planets.aspects.type`. `overrides[index]`, if given,
--- fixes the type of the planet at that index (1 = innermost).
---@param overrides table<integer, string>|nil
---@return Rule
function PlanetTables.typeRule(overrides)
    return {
        type = Enums.Gen.Rule.Custom,
        default = T.Rocky,
        ---@param rng RNG
        ---@param _rule Rule
        ---@param context GenerationContext
        ---@return string
        fn = function(rng, _rule, context)
            local index = context:get("planetIndex")
            if overrides and index and overrides[index] then return overrides[index] end
            local orbit = context:get("orbitRadius") or 1.0
            if rng:getUniform() < PlanetTables.exoticChance then
                for _, zone in ipairs(PlanetTables.exoticZones) do
                    if orbit <= zone.max then return PlanetTables.pick(rng, zone.weights) or T.Rocky end
                end
            end
            for _, zone in ipairs(PlanetTables.typeZones) do
                if orbit <= zone.max then return PlanetTables.pick(rng, zone.weights) or T.Rocky end
            end
            return T.Rocky
        end,
    }
end

--- A Custom rule for `planets.aspects.atmosphere`.
---@return Rule
function PlanetTables.atmosphereRule()
    return {
        type = Enums.Gen.Rule.Custom,
        default = false,
        ---@param rng RNG
        ---@param _rule Rule
        ---@param context GenerationContext
        ---@return boolean
        fn = function(rng, _rule, context)
            local chance = PlanetTables.atmosphereChance[context:get("planetType")] or 0.5
            return rng:getUniform() < chance
        end,
    }
end

--- A Custom rule for `asteroidRings.aspects.type`: the ring a planet has
--- (None for most). `overrides[index]` fixes it for the planet at that index.
---@param overrides table<integer, string>|nil
---@return Rule
function PlanetTables.ringRule(overrides)
    return {
        type = Enums.Gen.Rule.Custom,
        default = Ring.None,
        ---@param rng RNG
        ---@param _rule Rule
        ---@param context GenerationContext
        ---@return string
        fn = function(rng, _rule, context)
            local index = context:get("planetIndex")
            if overrides and index and overrides[index] then return overrides[index] end
            local weights = PlanetTables.rings[context:get("planetType")]
            return weights and PlanetTables.pick(rng, weights) or Ring.None
        end,
    }
end

return PlanetTables
