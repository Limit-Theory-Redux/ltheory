---How a civilization builds its ships (doc/script/ship-generators.md): a style names, for each ship
---kind (`ShipKindDefs`), the hull generator (`HullGenerators`) and its params; a kind the style leaves
---out gets its ship type's legacy hull. A faction builds in the style of its type (`byFactionType`);
---a ship without a faction in `independent`'s. Mount sockets (`hardpoints`, `sockets`) carry the mounts'
---pair, size and role, which the armaments' mount discovery takes (`ArmamentRecipeDefs`).

local ShipRulesets = require("Config.Gen.ShipRulesets")

local Weapon = Enums.Weapon

-- A fighter's guns: a pair of medium line mounts, on its wing tips (or its fore hull without wings).
local FIGHTER_GUNS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Line },
}
-- A bomber's launchers: a pair of medium missile mounts on its stub wings.
local BOMBER_LAUNCHERS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Missile },
}
-- A drone's guns: a pair of small mounts on its shoulders.
local DRONE_GUNS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.SM,
        mountRole = Weapon.MountRole.Line, xFactor = 0.45 },
}
-- The big working ships' sizes (their radius in metres, drawn by the design's seed): the small expedition ship;
-- medium freighters, tankers and barges; heavy bulk and container ships; industry ships and constructors up to a
-- kilometre long.
local BIG_KINDS = {
    ExpeditionShip = { radiusM = { 75, 100 } },
    Freighter = { radiusM = { 135, 200 } },
    Tanker = { radiusM = { 135, 200 } },
    MiningBarge = { radiusM = { 135, 175 } },
    BulkFreighter = { radiusM = { 270, 400 } },
    ContainerShip = { radiusM = { 270, 400 } },
    IndustryShip = { radiusM = { 300, 500 } },
    Constructor = { radiusM = { 300, 450 } },
}
-- The big working ships' kinds, in a fixed order (the gallery's rows).
local BIG_KIND_ORDER = { "Freighter", "Tanker", "MiningBarge", "BulkFreighter", "ContainerShip", "IndustryShip",
    "Constructor", "ExpeditionShip" }
---A big working ship's generation in a style's form: the freighter generator with the kind's size, its
---cranes, boom and drill as moving parts, and its layout rules from the ruleset (laid on in
---`generationOf`).
local function big(kind, form)
    local size = BIG_KINDS[kind]
    return { id = "freighter", params = { role = kind, form = form, radiusM = size.radiusM, movingParts = true } }
end

-- A frigate's mount decks, nose to tail: lasers fore, point defence and plasma amidships.
local FRIGATE_DECKS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Line, at = 0.27, xFactor = 0.55 }, -- (behind the nose's curve)
    { pairId = Weapon.MountPairId.MidPd, zone = Weapon.MountZone.Mid, mountSizeClass = Weapon.MountSizeClass.SM,
        mountRole = Weapon.MountRole.PointDefense, at = 0.42, xFactor = 0.7 },
    { pairId = Weapon.MountPairId.Mid, zone = Weapon.MountZone.Mid, mountSizeClass = Weapon.MountSizeClass.L,
        mountRole = Weapon.MountRole.Heavy, at = 0.55, xFactor = 0.4 },
}

-- A capital ship's guns: `heavy`, `line` and point defence pairs, fore to aft. Its hull has places of its own for
-- each role (`ShipShape.guns`).
local HEAVY_PAIRS = { Weapon.MountPairId.ForeHeavy, Weapon.MountPairId.Mid, Weapon.MountPairId.MidHeavy,
    Weapon.MountPairId.AftInner }
local LINE_PAIRS = { Weapon.MountPairId.ForeOuter, Weapon.MountPairId.MidOuter, Weapon.MountPairId.AftOuter }
local PD_PAIRS = { Weapon.MountPairId.ForePdOuter, Weapon.MountPairId.MidPd, Weapon.MountPairId.AftPd,
    Weapon.MountPairId.ForeInner }
local function capitalGuns(heavy, line, pointDefense)
    local guns = {}
    local function add(pairIds, count, sizeClass, role)
        for i = 1, count do
            local zone = i <= count / 3 and Weapon.MountZone.Fore or i <= count * 2 / 3 and Weapon.MountZone.Mid
                or Weapon.MountZone.Aft
            guns[#guns + 1] = { pairId = pairIds[i], zone = zone, mountSizeClass = sizeClass, mountRole = role }
        end
    end
    add(HEAVY_PAIRS, heavy, Weapon.MountSizeClass.L, Weapon.MountRole.Heavy)
    add(LINE_PAIRS, line, Weapon.MountSizeClass.M, Weapon.MountRole.Line)
    add(PD_PAIRS, pointDefense, Weapon.MountSizeClass.SM, Weapon.MountRole.PointDefense)
    return guns
end

-- The larger warships' sizes (as the big working ships'): a corvette is about 100 m long, a destroyer 350, a cruiser
-- 750, a battleship 2 km, a dreadnought 4.
-- Their plumes are shorter for their wide nozzles (`plumeLength`, a share of the style's): not longer than the ship.
local CAPITAL_KINDS = {
    Corvette = { radiusM = { 47, 53 }, plumeLength = 0.9 },
    Destroyer = { radiusM = { 167, 183 }, plumeLength = 0.7 },
    Cruiser = { radiusM = { 355, 395 }, plumeLength = 0.55 },
    Battleship = { radiusM = { 920, 990 }, plumeLength = 0.4 },
    Dreadnought = { radiusM = { 1950, 2100 }, plumeLength = 0.25 },
}

-- The other kinds, drones to dreadnoughts, and the mounts each has.
local HARDPOINTS = { Drone = DRONE_GUNS, Fighter = FIGHTER_GUNS, Bomber = BOMBER_LAUNCHERS, Hauler = {}, Miner = {},
    Frigate = FRIGATE_DECKS, Corvette = capitalGuns(0, 1, 1), Destroyer = capitalGuns(1, 2, 4),
    Cruiser = capitalGuns(2, 2, 2), Battleship = capitalGuns(2, 3, 3), Dreadnought = capitalGuns(4, 3, 4) }

---@class HullStyle
---@field name string
---@field kinds table<string, { id: string, params: table }> Ship kind -> its hull's generation
---@field plumes table<string, HullPlume>|nil Ship kind (or `default`) -> its drives' plume

---@class HullPlume
---@field type integer An `Enums.PlumeType`
---@field length number|nil The plume's length against the standard (default 1)
---@field width number|nil Its width against the standard (default 1)
---@field color number[]|nil Its colour {r, g, b} (default: its hull material's engine colour)

---@type table<string, HullStyle>
-- A style's `material`: its hull's `Materials.ShipHull` params (res/shader/fragment/material/shiphull.glsl),
-- each `{x, y, z, w}`, sizes in metres; a kind's `material` fields override the style's.
local HullStyles = {
    -- The hulls ships had before styles: every kind its ship type's legacy generator.
    Legacy = { name = "Legacy", kinds = {} },
    -- Plain working shapes: hexagonal chamfered fighters, broad freighter slabs, cylinder-bodied miners,
    -- ribbed warships.
    Industrial = {
        name = "Industrial",
        -- Chemical rockets; its small craft burn hot afterburners.
        plumes = { default = { type = Enums.PlumeType.Chemical },
            Fighter = { type = Enums.PlumeType.Afterburner, length = 0.7, width = 1.2 },
            Bomber = { type = Enums.PlumeType.Afterburner, length = 0.8, width = 1.25 },
            Drone = { type = Enums.PlumeType.Afterburner, length = 0.9, width = 1.1 } },
        -- Its stations: the station generator in the style's form (`StationHull`), detailed like its ships.
        stations = { id = "station", params = { form = "industrial", parts = { greebles = 60, plates = 40 } } },
        -- Its gates: the gate generator in the style's form (`GateHull`).
        gates = { id = "gate", params = { form = "industrial" } },
        -- Bone-grey working paint with whole sections in a dull oxide orange, warm cabin lights, blue-white drives.
        material = { hullColor = { 0.43, 0.39, 0.32, 0.8 }, accentColor = { 0.5, 0.3, 0.07, 0.6 },
            panel = { 5, 0.25, 0.35, 0 }, windows = { 1.8, 0.45, 2, 1 }, glowColor = { 1.0, 0.72, 0.42, 1.0 },
            engine = { 0.45, 0.7, 1.0, 3.5 }, features = { 1, 1, 0, 0.35 }, pattern = { 0, 0.25, 0, 0 },
            -- Sections of it painted, a warning band beside each.
            livery = { 1, 10, 0.95, 0 }, liveryColor = { 0.42, 0.165, 0.05, 0 } },
    },
    -- Monumental and old: long hulls of chamfered modules, terraced decks, angular prows, swept fins
    -- with rust-red inlays, dense machinery in clusters; weathered dark grey.
    Ancient = {
        name = "Ancient",
        -- Fusion torches on its big hulls, ion drives on its small craft.
        plumes = { default = { type = Enums.PlumeType.Fusion, length = 1.6, width = 0.9, color = { 1.0, 0.7, 0.35 } },
            Fighter = { type = Enums.PlumeType.Ion, length = 1.6, width = 0.8, color = { 0.3, 0.75, 1.0 } },
            Bomber = { type = Enums.PlumeType.Ion, length = 1.5, width = 0.9, color = { 0.3, 0.75, 1.0 } },
            Drone = { type = Enums.PlumeType.Ion, length = 1.6, width = 0.7 } },
        -- Its stations: the station generator in the style's form (`StationHull`), detailed like its ships.
        stations = { id = "station", params = { form = "ancient", parts = { greebles = 60, plates = 40 } } },
        -- Its gates: the gate generator in the style's form (`GateHull`).
        gates = { id = "gate", params = { form = "ancient" } },
        -- Gunmetal with an oxblood prow and stripe along its middle, dull bronze fittings, ember-red slits of light.
        material = { hullColor = { 0.18, 0.18, 0.18, 0.85 }, accentColor = { 0.27, 0.17, 0.08, 0.5 },
            panel = { 3.5, 0.18, 0.35, 0 }, windows = { 2.0, 0.2, 1, 1 }, glowColor = { 1.0, 0.4, 0.18, 1.0 },
            engine = { 1.0, 0.5, 0.2, 3.5 }, features = { 1, 1, 0.3, 0.4 }, pattern = { 0, 0.35, 0, 0 },
            livery = { 2, 12, 0.95, 0 }, liveryColor = { 0.17, 0.035, 0.026, 0 } },
    },
    -- Grown, not built: lobed, swelling bodies on a curved spine, crescent blades, trailing tendrils,
    -- carapace plates. A species' kinds share the body plan in different proportions.
    Alien = {
        name = "Alien",
        -- Grown drives that push plasma out in pulses.
        plumes = { default = { type = Enums.PlumeType.Bio, length = 1.3, width = 1.2 },
            Fighter = { type = Enums.PlumeType.Bio, length = 1.1, width = 1.1 } },
        -- Its stations: the station generator in the style's form (`StationHull`), detailed like its ships.
        stations = { id = "station", params = { form = "organic", parts = { greebles = 60, plates = 40 } } },
        -- Its gates: the gate generator in the style's form (`GateHull`).
        gates = { id = "gate", params = { form = "organic" } },
        -- A beetle's shell in small irregular scales: umber, its underside near black; pores of a pale green light.
        material = { hullColor = { 0.33, 0.25, 0.16, 0.9 }, accentColor = { 0.12, 0.085, 0.045, 0 },
            panel = { 2.5, 0.06, 0.7, 0 }, windows = { 3.0, 0.3, 3, 2 }, glowColor = { 0.62, 1.0, 0.55, 0.9 },
            engine = { 0.3, 1.0, 0.5, 3.5 }, features = { 1, 1, 0, 0 }, pattern = { 1, 0, 0, 0 },
            -- The dark underside runs up into the umber in blotches.
            livery = { 4, 6, 0.9, 0 }, liveryColor = { 0.085, 0.075, 0.05, 0 } },
    },
    -- Sharp and faceted: hexagonal hulls cut in crisp facets, long blade noses, deltas and
    -- forward-swept wings, canted fins, ram spears.
    Crystalline = {
        name = "Crystalline",
        -- Ion drives; its warships fire pulse drives.
        plumes = { default = { type = Enums.PlumeType.Ion, length = 1.8, width = 0.75, color = { 0.45, 0.9, 1.0 } },
            Frigate = { type = Enums.PlumeType.Pulse, length = 1.5, width = 1.0, color = { 0.85, 0.35, 1.0 } },
            Corvette = { type = Enums.PlumeType.Pulse, length = 1.5, width = 1.0, color = { 0.85, 0.35, 1.0 } },
            Destroyer = { type = Enums.PlumeType.Pulse, length = 1.5, width = 1.0, color = { 0.85, 0.35, 1.0 } },
            Cruiser = { type = Enums.PlumeType.Pulse, length = 1.5, width = 1.0, color = { 0.85, 0.35, 1.0 } },
            Battleship = { type = Enums.PlumeType.Pulse, length = 1.5, width = 1.0, color = { 0.85, 0.35, 1.0 } },
            Dreadnought = { type = Enums.PlumeType.Pulse, length = 1.5, width = 1.0, color = { 0.85, 0.35, 1.0 } } },
        -- Its stations: the station generator in the style's form (`StationHull`), detailed like its ships.
        stations = { id = "station", params = { form = "crystalline", parts = { greebles = 60, plates = 40 } } },
        -- Its gates: the gate generator in the style's form (`GateHull`).
        gates = { id = "gate", params = { form = "crystalline" } },
        -- Pale ceramic in long, fine-seamed plates, slashed with slate blue; steel fittings, cold white lights.
        material = { hullColor = { 0.6, 0.61, 0.62, 0.8 }, accentColor = { 0.16, 0.24, 0.3, 0.4 },
            panel = { 8, 0.15, 0.2, 0 }, windows = { 1.6, 0.5, 1, 1 }, glowColor = { 0.68, 0.87, 1.0, 1.0 },
            engine = { 0.35, 0.85, 1.0, 3.5 }, features = { 1, 1, 0, 0.15 }, pattern = { 1, 0, 0, 0 },
            livery = { 3, 6, 0.95, 0 }, liveryColor = { 0.045, 0.06, 0.085, 0 } },
    },
}

-- Every style's ships and its stations are built in one form, their shared design language (`HullLanguages`): what
-- a kind looks like comes from the ship rules (`Config/Gen/Rulesets/Ships/ShipBodies`).
for _, style in pairs(HullStyles) do
    local form = style.stations and style.stations.params and style.stations.params.form
    if form then
        style.kinds = style.kinds or {}
        for kind, hardpoints in pairs(HARDPOINTS) do
            style.kinds[kind] = { id = "ship", params = { kind = kind, form = form, hardpoints = hardpoints,
                radiusM = CAPITAL_KINDS[kind] and CAPITAL_KINDS[kind].radiusM } }
        end
    end
end

-- Every style's big working ships, built in its stations' form: Industrial octagons and truss, Crystalline
-- hex shards, Alien grown forms, Ancient terraced blocks (the ruleset's `styleLayouts` give each its build).
for _, style in pairs(HullStyles) do
    local form = style.stations and style.stations.params and style.stations.params.form
    if form then
        for _, kind in ipairs(BIG_KIND_ORDER) do style.kinds[kind] = big(kind, form) end
    end
end

-- Each style's ship hulls build their mounts' pads in its stations' form, the form its turrets are built
-- in (`TurretLooks:formOf`), whichever generator builds them (a crystalline style's ships are hard-surface).
for _, style in pairs(HullStyles) do
    local form = style.stations and style.stations.params and style.stations.params.form
    for _, kind in pairs(style.kinds or {}) do
        if form and kind.params then kind.params.mountForm = form end
    end
end

-- The style of each faction type, and of ships with no faction.
local byFactionType = {
    [Enums.FactionType.TribalUnion] = "Alien",
    [Enums.FactionType.TradingGuild] = "Industrial",
    [Enums.FactionType.Marauders] = "Crystalline",
    [Enums.FactionType.Empire] = "Ancient",
}
local independent = "Industrial"

---@class HullStyleDefs
local HullStyleDefs = { styles = HullStyles, ruleset = ShipRulesets.StandardShips, bigKinds = BIG_KINDS }

---Feature rules merged in order, each set over those before it; a set may be nil (a style or kind with no
---rules of its own), and the ones after it still apply.
local function mergedRules(...)
    local features = {}
    for i = 1, select('#', ...) do
        for k, v in pairs(select(i, ...) or {}) do features[k] = v end
    end
    return features
end

---The big working ships' kinds, in a fixed order (the gallery's rows).
HullStyleDefs.BIG_KIND_ORDER = BIG_KIND_ORDER

---The sizes a kind's hulls are drawn from by their seeds, a radius in metres from least to most: nil for a kind built
---at its hull class's size (`Config.game.shipHulls`).
---@param kindName string
---@return number[]|nil
function HullStyleDefs.radiusOf(kindName)
    local sized = BIG_KINDS[kindName] or CAPITAL_KINDS[kindName]
    return sized and sized.radiusM
end

---How many pairs of guns a kind with point defence has: its heavy and line guns, which do a ship of any size full
---damage, and its point defence. Nil for a kind without point defence.
---@param kindName string
---@return integer|nil heavyAndLine
---@return integer|nil pointDefense
function HullStyleDefs.gunPairsOf(kindName)
    local guns, light = 0, 0
    for _, mount in ipairs(HARDPOINTS[kindName] or {}) do
        if mount.mountRole == Weapon.MountRole.PointDefense then light = light + 1 else guns = guns + 1 end
    end
    if light == 0 then return nil end
    return guns, light
end

---Roll hull features by another ship-generation ruleset (`Config.Gen.ShipRulesets`) from now on.
---@param ruleset table
function HullStyleDefs.setRuleset(ruleset)
    HullStyleDefs.ruleset = ruleset
    for _, style in pairs(HullStyles) do style.generations, style.stationGenerations, style.gateGenerations = nil, nil, nil end
end

---The style of a faction type (nil for no faction).
---@param factionType integer|nil An `Enums.FactionType`
---@return HullStyle
function HullStyleDefs.forFactionType(factionType)
    return HullStyles[factionType and byFactionType[factionType] or independent] or HullStyles.Legacy
end

-- How many times larger than on ships a station draws its plates and its metal: at a station's size, plates
-- of true size would be a mosaic below a pixel. Its windows and decks keep their true size (the hull
-- shader's `pattern.z`): they show its scale.
local STATION_DETAIL_SCALE = 5

---What a station generator takes from a station kind (a `StationEconomyDefs` key): the radii it is spawned
---at (`SpawnerSystem:stationRadiusM`; its hangars are sized in metres) and the modules it runs, {type,
---size} (`ProductionModuleDefs` keys; its bulk houses them). Empty for a kind that is none.
---@param kindName string
---@return table {radiusM, modules}
function HullStyleDefs.stationEconomyParams(kindName)
    local economy = require("Shared.Definitions.StationEconomyDefs")[kindName]
    if not economy then
        -- A building depot has no economy, but a size.
        local depot = require("Config.Economy.ConstructionConfig").depot
        return kindName == depot.body and { radiusM = { depot.radiusM, depot.radiusM } } or {}
    end
    local typeOf = {}
    for key, def in pairs(require("Shared.Definitions.ProductionModuleDefs")) do typeOf[def] = key end
    local modules = {}
    for i, m in ipairs(economy.modules or {}) do modules[i] = { type = typeOf[m.module], size = m.size } end
    return { radiusM = economy.radiusM, modules = modules }
end

---The generation of a station kind (a `StationEconomyDefs` key) in a style, or nil for the old station
---generator: the style's station generator with the kind, its material and the feature rules (the
---ruleset's, then its `stations` rules: stations are crewed and lit; then its kind's, `stationKinds`).
---@param style HullStyle
---@param kindName string
---@return table|nil {id, params, material, features}
function HullStyleDefs.stationGenerationOf(style, kindName)
    local stations = style.stations
    if not stations then return nil end
    style.stationGenerations = style.stationGenerations or {}
    local generation = style.stationGenerations[kindName]
    if not generation then
        local params = {}
        for k, v in pairs(stations.params or {}) do params[k] = v end
        params.kind = kindName
        for k, v in pairs(HullStyleDefs.stationEconomyParams(kindName)) do params[k] = v end
        local ruleset = HullStyleDefs.ruleset
        local features = mergedRules(ruleset.features, ruleset.styles and ruleset.styles[style.name],
            ruleset.stations, ruleset.stationKinds and ruleset.stationKinds[kindName])
        generation = { id = stations.id, params = params, material = style.material, features = features,
            detailScale = stations.detailScale or STATION_DETAIL_SCALE, station = true, style = style.name }
        style.stationGenerations[kindName] = generation
    end
    return generation
end

---The generation of a gate in a style, or nil for a style without gates (it takes the industrial
---style's): the style's gate generator with the gate's size class and state, its material and the
---station feature rules (a gate is crewed and lit like a station).
---@param style HullStyle
---@param size integer 1..3 (`GalaxyGate.size`)
---@param state string `GalaxyGate.state`
---@return table|nil {id, params, material, features}
function HullStyleDefs.gateGenerationOf(style, size, state)
    local gates = style.gates or HullStyles.Industrial.gates
    local key = size .. "|" .. state
    style.gateGenerations = style.gateGenerations or {}
    local generation = style.gateGenerations[key]
    if not generation then
        local params = {}
        for k, v in pairs(gates.params or {}) do params[k] = v end
        params.size, params.state = size, state
        local ruleset = HullStyleDefs.ruleset
        local features = mergedRules(ruleset.features, ruleset.styles and ruleset.styles[style.name],
            ruleset.stations)
        -- A derelict's lights are out, and it is worn.
        if state == "derelict" then
            features.litShare = { type = Enums.Gen.Rule.Fixed, value = 0 }
            features.weathering = { type = Enums.Gen.Rule.Fixed, value = 1 }
        end
        generation = { id = gates.id, params = params, material = style.material or HullStyles.Industrial.material,
            features = features, detailScale = gates.detailScale or STATION_DETAIL_SCALE, station = true }
        style.gateGenerations[key] = generation
    end
    return generation
end

---The generation of a ship kind in a style, or nil for its type's legacy hull.
---@param style HullStyle
---@param kindName string
---@return table|nil {id, params}
function HullStyleDefs.generationOf(style, kindName)
    local kind = style.kinds[kindName]
    if not kind or not style.material then return kind end
    style.generations = style.generations or {}
    local generation = style.generations[kindName]
    if not generation then
        -- The style's material with the kind's own fields over it.
        local material = {}
        for k, v in pairs(style.material) do material[k] = v end
        for k, v in pairs(kind.material or {}) do material[k] = v end
        -- The ruleset's feature rules: its defaults, the style's over them, the kind's over both.
        local ruleset = HullStyleDefs.ruleset
        local features = mergedRules(ruleset.features, ruleset.styles and ruleset.styles[style.name],
            ruleset.kinds and ruleset.kinds[kindName])
        -- Its drives' plume (`EngineExhaustSystem`): the kind's own, else the style's.
        local plumes = style.plumes or {}
        local plume = plumes[kindName] or plumes.default
        local share = CAPITAL_KINDS[kindName] and CAPITAL_KINDS[kindName].plumeLength
        if plume and share then
            local own = {}
            for k, v in pairs(plume) do own[k] = v end
            own.length = (plume.length or 1) * share
            plume = own
        end
        -- A big working ship's layout rules (`layouts`): the kind's, its style's (`styleLayouts`) laid over
        -- them, into its params for its generator.
        local params = kind.params
        local layout = ruleset.layouts and ruleset.layouts[kindName]
        if layout then
            local merged = {}
            for k, v in pairs(layout) do merged[k] = v end
            for k, v in pairs(ruleset.styleLayouts and ruleset.styleLayouts[style.name] or {}) do merged[k] = v end
            params = {}
            for k, v in pairs(kind.params) do params[k] = v end
            params.layout = merged
        end
        generation = { id = kind.id, params = params, material = material, features = features,
            style = style.name, plume = plume }
        style.generations[kindName] = generation
    end
    return generation
end

return HullStyleDefs
