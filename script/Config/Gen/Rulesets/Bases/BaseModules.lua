-- What the modules and entrances of asteroid bases are shaped by (`BaseModules`, `Hulls/Bases`;
-- doc/script/asteroid-bases.md), each rule drawn by `RuleEvaluator`. Lengths are in kit units (a base's `kitUnitM`
-- metres each), angles radians.

local Rule = Enums.Gen.Rule

local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end
local function only(value) return { type = Rule.Fixed, value = value } end

return {
    modules = {
        -- Quarters: `tiers` set back on each other, a tower of decks out of the last; `aspect` how long they are.
        hab = { wide = range(1.5, 2.1), aspect = range(1, 1.6), tiers = count(2, 4), rise = range(0.6, 0.95),
            back = range(0.72, 0.86), tower = range(1.6, 3.0), offset = range(-0.4, 0.4), dish = chance(0.5) },
        -- A control tower: `high` to its deck, `deck` that broad.
        tower = { high = range(4.2, 6.2), girth = range(0.42, 0.6), deck = range(1.05, 1.5), decks = count(1, 2),
            dishes = count(1, 2) },
        -- The plants the stations have (`Bodies/Plants`), `size` long.
        tanks = { size = range(3.0, 3.8), ball = range(0.2, 0.28), count = count(3, 5), tiers = count(1, 2),
            store = weighted({ { "capsule", 2 }, { "ball", 2 }, { "drum", 1 } }), tall = range(0.95, 1.25),
            uneven = weighted({ { 0, 2 }, { 0.35, 1 } }), turned = weighted({ { 0, 1 }, { 1, 1 } }) },
        smelter = { size = range(4.0, 5.0), wide = range(0.25, 0.33), sails = count(3, 5), span = range(0.3, 0.46),
            pipes = count(8, 12) },
        reactor = { size = range(3.8, 4.8), ball = range(0.13, 0.17), blades = weighted({ { 2, 2 }, { 3, 3 },
            { 4, 2 } }), span = range(0.3, 0.44), panels = count(3, 5) },
        hopper = { size = range(3.0, 3.8), wide = range(0.38, 0.48), drum = range(0.17, 0.23),
            sides = weighted({ { 8, 2 }, { 12, 1 } }), bars = count(5, 8) },
        antenna = { high = range(4.5, 7), hoops = count(1, 3), needles = count(2, 4) },
        battery = { wide = range(0.95, 1.25), rise = range(0.6, 0.85), walls = count(3, 5) },
        pier = { long = range(4.5, 7), girth = range(0.42, 0.6), head = range(0.95, 1.3) },
        conveyor = { long = range(4.5, 6.5), high = range(1.1, 1.7), deep = range(0.5, 0.8), wide = range(0.3, 0.4) },
        pipes = { long = range(3.8, 5.8), count = count(3, 5), arch = range(0.6, 1.0) },
        floodMast = { high = range(3.6, 5.6), banks = count(1, 2) },
        bunker = { wide = range(1.5, 2.1), aspect = range(1.1, 1.6), rise = range(1.1, 1.5), sunk = range(0.35, 0.5),
            cupola = range(0.5, 0.68), at = range(-0.35, 0.35) },
        antennas = { needles = count(4, 7), high = range(2.8, 5.2) },
        scrap = { wide = range(1.4, 2.1), rise = range(0.45, 0.7), count = count(9, 14) },
        hullChunk = { girth = range(0.95, 1.4), long = range(3.2, 4.8), flat = range(0.55, 0.85), ribs = count(4, 7) },
        plating = { count = count(3, 5) },
        camo = { wide = range(1.4, 2.1), deep = range(1.2, 1.8), rise = range(0.6, 1.0), poles = count(2, 3) },
        containers = { long = range(0.95, 1.25), columns = count(2, 4), rows = count(1, 2), layers = count(2, 4) },
    },
    -- A form's own settings for a module, over everyone's: its tanks are those of its stations.
    modulesOf = {
        crystalline = { tanks = { store = only("prism"), ball = range(0.15, 0.2), tall = range(1.8, 2.4),
            count = count(4, 7), tiers = count(1, 1) }, hopper = { sides = only(6) } },
        organic = { tanks = { store = only("pod"), ball = range(0.2, 0.26), tall = range(1.4, 1.8),
            tiers = count(1, 1) }, hopper = { sides = only(36) } },
        ancient = { tanks = { store = only("drum"), tall = range(0.85, 1.2) }, hopper = { sides = only(4) } },
    },
    -- What moves on them (`Bodies/Movers`).
    movers = {
        sensor = weighted({ { "array", 3 }, { "bar", 2 }, { "hoop", 1 } }), sensorSize = range(0.75, 1.1),
        sensorRate = range(0.3, 0.8), dishSize = range(0.38, 0.58), dishRate = range(0.05, 0.12), jib = range(2.2, 3.2),
        craneRate = range(0.06, 0.12), craneSwing = range(0.6, 1.0),
    },
    -- An entrance (`Hulls/Bases/Entrances`): how broad its collar is round the way through (in the frame's section,
    -- `tr`), the crown standing out of it (`crown` of them, `crownHigh` in the way through's radius), its buttresses.
    entrance = {
        lip = range(1.5, 2.2), broad = range(0.45, 0.8), crown = count(5, 9), crownHigh = range(0.35, 0.7),
        turn = range(0, 6.283), buttresses = count(5, 8),
    },
    entrances = {
        blastDoor = { aspect = range(1.2, 1.45) },
        hangarSlot = { aspect = range(1.45, 1.85) },
        headframe = { aspect = range(1.25, 1.55), gantry = range(1.3, 1.9) },
    },
    -- A form's own, over everyone's.
    entranceOf = {
        ancient = { crown = count(4, 4), crownHigh = range(0.7, 1.1), broad = range(0.7, 1.0) },
        crystalline = { crown = count(6, 12), crownHigh = range(0.5, 1.1) },
        organic = { crown = count(7, 13), crownHigh = range(0.45, 0.85) },
    },
}
