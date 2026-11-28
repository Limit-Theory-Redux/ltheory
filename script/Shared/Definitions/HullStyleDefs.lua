---How a civilization builds its ships (doc/script/ship-generators.md): a style names, for each ship
---kind (`ShipKindDefs`), the hull generator (`HullGenerators`) and its params; a kind the style leaves
---out gets its ship type's legacy hull. A faction builds in the style of its type (`byFactionType`);
---a ship without a faction in `independent`'s. Mount sockets (`hardpoints`, `sockets`) carry the mounts'
---pair, size and role, which the armaments' mount discovery takes (`ArmamentRecipeDefs`).

local Weapon = Enums.Weapon

-- A fighter's guns: a pair of medium line mounts, on its wing tips (or its fore hull without wings).
local FIGHTER_GUNS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Line },
}
-- A frigate's mount decks, nose to tail: lasers fore, point defence and plasma amidships.
-- A bomber's launchers: a pair of medium missile mounts on its stub wings.
local BOMBER_LAUNCHERS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Missile },
}
-- What each kind carries on its hull (`HullParts`): engines, a canopy or a bridge, a fin, greebles.
local PARTS = {
    Fighter = { engines = 2, cockpit = true, greebles = 6 },
    Bomber = { engines = 3, cockpit = true, greebles = 10 },
    Hauler = { engines = 4, bridge = true, greebles = 22 },
    Miner = { engines = 2, greebles = 12 },
    Frigate = { engines = 4, bridge = true, fin = true, greebles = 30 },
}
local FRIGATE_DECKS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Line, at = 0.2, xFactor = 0.55 },
    { pairId = Weapon.MountPairId.MidPd, zone = Weapon.MountZone.Mid, mountSizeClass = Weapon.MountSizeClass.SM,
        mountRole = Weapon.MountRole.PointDefense, at = 0.42, xFactor = 0.7 },
    { pairId = Weapon.MountPairId.Mid, zone = Weapon.MountZone.Mid, mountSizeClass = Weapon.MountSizeClass.L,
        mountRole = Weapon.MountRole.Heavy, at = 0.55, xFactor = 0.4 },
}

---@class HullStyle
---@field name string
---@field kinds table<string, { id: string, params: table }> Ship kind -> its hull's generation

---@type table<string, HullStyle>
local HullStyles = {
    -- The hulls ships had before styles: every kind its ship type's legacy generator.
    Legacy = { name = "Legacy", kinds = {} },
    -- Plain working shapes: hexagonal chamfered fighters, broad freighter slabs, cylinder-bodied miners,
    -- ribbed warships.
    Industrial = {
        name = "Industrial",
        kinds = {
            Fighter = { id = "industrial", params = { parts = PARTS.Fighter, preset = "classic", prismSides = 6, chamferSteps = 4,
                wingSpan = 2.0, wingSweepDeg = 20, hardpoints = FIGHTER_GUNS } },
            Hauler = { id = "flame-extrude", params = { parts = PARTS.Hauler, preset = "bulbous", depth = 5, bevel = 0.5 } },
            Bomber = { id = "industrial", params = { parts = PARTS.Bomber, preset = "bulbous", prismSides = 4,
                chamferSteps = 4, wingSpan = 1.2, wingSweepDeg = 10, hardpoints = BOMBER_LAUNCHERS } },
            Miner = { id = "industrial", params = { parts = PARTS.Miner, preset = "bulbous", prismSides = 8, cylinder = true, wingSpan = 0 } },
            Frigate = { id = "fractal-extrude", params = { parts = PARTS.Frigate, weights = { linear = 1, swirl = 0.3 }, sockets = FRIGATE_DECKS } },
        },
    },
    -- Sharp and splintered: triangular serrated fighters with swept, angled wings, jagged freighters,
    -- faceted spindles, swirl-bent warships.
    Crystalline = {
        name = "Crystalline",
        kinds = {
            Fighter = { id = "industrial", params = { parts = PARTS.Fighter, preset = "serrated", prismSides = 3, wingSpan = 3.0,
                wingSweepDeg = 35, cutDeg = 8, noise = 0.12, hardpoints = FIGHTER_GUNS } },
            Hauler = { id = "flame-extrude", params = { parts = PARTS.Hauler, preset = "plasma", noise = 0.15, depth = 3, bevel = 0.1 } },
            Bomber = { id = "industrial", params = { parts = PARTS.Bomber, preset = "bifurcated", prismSides = 3,
                wingSpan = 1.6, wingSweepDeg = 45, cutDeg = 5, hardpoints = BOMBER_LAUNCHERS } },
            Miner = { id = "flame-revolve", params = { parts = PARTS.Miner, preset = "classic", prismSides = 6 } },
            Frigate = { id = "fractal-extrude", params = { parts = PARTS.Frigate, weights = { linear = 1, swirl = 0.55, horseshoe = 0.2 },
                modifiers = { ribs = 12, dorsal = 1.6, wedge = 0.4 }, sockets = FRIGATE_DECKS } },
        },
    },
}

-- The style of each faction type, and of ships with no faction.
local byFactionType = {
    [Enums.FactionType.TradingGuild] = "Industrial",
    [Enums.FactionType.Marauders] = "Crystalline",
}
local independent = "Industrial"

---@class HullStyleDefs
local HullStyleDefs = { styles = HullStyles }

---The style of a faction type (nil for no faction).
---@param factionType integer|nil An `Enums.FactionType`
---@return HullStyle
function HullStyleDefs.forFactionType(factionType)
    return HullStyles[factionType and byFactionType[factionType] or independent] or HullStyles.Legacy
end

---The generation of a ship kind in a style, or nil for its type's legacy hull.
---@param style HullStyle
---@param kindName string
---@return table|nil {id, params}
function HullStyleDefs.generationOf(style, kindName)
    return style.kinds[kindName]
end

return HullStyleDefs
