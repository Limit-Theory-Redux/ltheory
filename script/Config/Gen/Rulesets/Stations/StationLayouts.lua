-- What a modular station is laid out by (`StationLayout`; doc/script/station-layouts.md): the blocks each
-- production module type stands in and how they behave, the shape families a station's graph is drawn
-- from, what each style changes of them, and what a placement is scored by. A setting is a rule drawn on
-- the station's stream (`RuleEvaluator`) or a plain value; lengths are shares of the station's radius.

local Rule = Enums.Gen.Rule

local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end

return {
    -- A block: its `shape` (`StationBlocks`), half sizes {out from its spine, across, along it}, and its
    -- tags. `stage`: where along the way from the intake dock (0) to the shipping dock (1) its work
    -- belongs; `pair`: built in twos, one each side of the spine; `sealed`: crew live or work in it;
    -- `hazard`, `heat`, `mass`: how dangerous, hot and heavy it is; `on`: the spines it stands on (`bays`
    -- without it); `flat`: thin in the system's plane, so edge-on to the star wherever it stands; `swept`:
    -- the half sizes it is kept clear in as it turns; `lane`: room kept clear beyond its outer face.
    modules = {
        SolarArray = { shape = "array", size = { 0.12, 0.07, 0.006 }, swept = { 0.12, 0.07, 0.04 }, on = "power",
            pair = true, mass = 0.5 },
        Reactor = { shape = "reactor", size = { 0.07, 0.07, 0.07 }, on = "tip", hazard = 3, heat = 4, mass = 3 },
        Smelter = { shape = "works", size = { 0.05, 0.036, 0.075 }, pair = true, stage = 0.4, hazard = 1, heat = 2,
            mass = 2 },
        Foundry = { shape = "works", size = { 0.06, 0.045, 0.085 }, pair = true, stage = 0.55, hazard = 1, heat = 3,
            mass = 3 },
        ElectronicsWorks = { shape = "works", size = { 0.045, 0.034, 0.06 }, pair = true, stage = 0.55, mass = 1 },
        Fabricator = { shape = "works", size = { 0.055, 0.04, 0.07 }, pair = true, stage = 0.6, heat = 1, mass = 2 },
        AssemblyHall = { shape = "works", size = { 0.07, 0.045, 0.1 }, pair = true, stage = 0.7, heat = 1, mass = 2 },
        Drydock = { shape = "frame", size = { 0.1, 0.085, 0.19 }, stage = 0.75, mass = 3, lane = 0.12 },
        Hydroponics = { shape = "farm", size = { 0.06, 0.018, 0.08 }, pair = true, stage = 0.5, sealed = true,
            mass = 1 },
        Settlement = { shape = "drum", size = { 0.042, 0.042, 0.085 }, pair = true, stage = 0.5, sealed = true,
            mass = 1 },
    },
    -- What a station needs beside its modules: crew quarters, radiators for the heat its modules give off
    -- (a pair for each `heatPerRadiator` of it), and stores until its bays are as full as its family asks.
    support = {
        quarters = { shape = "drum", size = { 0.03, 0.03, 0.06 }, stage = 0.5, sealed = true, mass = 1,
            count = count(1, 2) },
        radiator = { shape = "radiator", size = { 0.11, 0.05, 0.003 }, on = "power", pair = true, flat = true,
            mass = 0.3 },
        store = { shape = "container", size = { 0.032, 0.032, 0.045 }, pair = true, mass = 1.5 },
        heatPerRadiator = 3, mostRadiators = 4, mostStores = 24,
    },
    -- The stores of kinds that keep their goods otherwise than in containers.
    stores = { OreWorks = "tank", Refinery = "tank", Foundry = "tank", PowerPlant = "tank" },
    -- What a station that runs no module (a den) is built of.
    fallback = { "Settlement", "Settlement", "ElectronicsWorks" },

    -- The shape families. Each is the spines that grow from its core: `dir` (ahead, back, left, right, up,
    -- down, from the spine or core it grows on), `length`, what it carries (`job`: bays for modules, power
    -- for radiators and arrays, or a bare spoke) and its `tip` (a dock with its lane, a hall or second core,
    -- a ring, or a cap). `mirror`: the same again the opposite way; `fold`: that many at equal turns,
    -- `cycle` giving them settings by turns; `chance`: whether it grows at all; `at`: where along its parent
    -- (its tip without one); `grow`: the spines on it in turn. `main`: a spine the silhouette is read by.
    -- `settled`: how much the family pays for standing off balance; `fill`: how full its bays are.
    families = {
        Keel = { settled = 0.3, fill = range(0.6, 0.78), core = 1, spines = {
            { dir = "ahead", length = 1, tip = "dock", main = true },
            { dir = "back", length = range(0.5, 1), tip = "dock", main = true },
            { dir = "up", length = range(0.24, 0.32), job = "power" },
        } },
        Ell = { settled = 0, fill = range(0.55, 0.7), core = 1, spines = {
            { dir = "ahead", length = 1, tip = "dock", main = true },
            { dir = weighted({ { "left", 1 }, { "right", 1 } }), length = range(0.55, 0.85), main = true,
                tip = weighted({ { "dock", 2 }, { "cap", 1 } }) },
            { dir = "back", length = range(0.14, 0.24) },
            { dir = "up", length = range(0.24, 0.32), job = "power" },
        } },
        Cross = { settled = 1, fill = range(0.62, 0.78), core = 1.15, spines = {
            { dir = "ahead", length = 1, mirror = true, tip = "dock", main = true },
            { dir = "right", length = range(0.5, 0.8), mirror = chance(0.6), main = true },
            { dir = "up", length = range(0.26, 0.34), job = "power" },
        } },
        Cluster = { settled = 0.6, fill = range(0.6, 0.78), core = 1, spines = {
            { dir = "right", length = 1, mirror = true, job = "power", main = true },
            { dir = "ahead", length = range(0.5, 0.7), tip = "dock", main = true },
            { dir = "back", length = range(0.3, 0.45) },
            { dir = "down", length = range(0.24, 0.34), tip = weighted({ { "dock", 1 }, { "cap", 1 } }) },
        } },
        Star = { settled = 1, fill = range(0.6, 0.75), core = 1.5, spines = {
            { dir = "ahead", fold = weighted({ { 3, 2 }, { 4, 1 }, { 6, 2 } }), length = 1, main = true,
                cycle = { { tip = "dock" }, { tip = "cap", length = range(0.7, 0.85) } } },
            { dir = "up", length = range(0.24, 0.34), job = "power" },
        } },
        Wheel = { settled = 1, fill = range(0.55, 0.72), core = 1.2, ring = { tube = range(0.04, 0.055),
            height = range(0.045, 0.06) }, spines = {
            { dir = "ahead", fold = weighted({ { 3, 1 }, { 4, 2 } }), length = 0.8, job = "spoke", tip = "ring" },
            { dir = "up", length = range(0.6, 0.8), tip = "dock", main = true, grow = {
                { dir = "right", at = 0.72, length = range(0.26, 0.32), mirror = true, job = "power" } } },
            { dir = "down", length = range(0.5, 0.7), tip = "dock", main = true },
        } },
        Bus = { settled = 0.7, fill = range(0.6, 0.75), core = 0.9, spines = {
            { dir = "ahead", length = range(0.6, 0.75), mirror = true, tip = "hall", main = true, grow = {
                { dir = "right", length = range(0.42, 0.55), mirror = true, main = true } } },
            { dir = "right", length = range(0.3, 0.42), mirror = true, tip = "dock" },
            { dir = "up", length = range(0.24, 0.32), job = "power" },
        } },
        Depot = { settled = 0.5, fill = range(0.8, 0.88), core = 0.9, spines = {
            { dir = "ahead", length = 1, tip = "dock", main = true },
            { dir = "back", length = range(0.35, 0.7), tip = "dock", main = true },
            { dir = "up", length = range(0.24, 0.3), job = "power" },
        } },
        Aitch = { settled = 0.8, fill = range(0.6, 0.75), core = 1, spines = {
            { dir = "ahead", length = 0.75, mirror = true, tip = "dock", main = true },
            { dir = "right", length = range(0.5, 0.7), tip = "core", grow = {
                { dir = "left", length = range(0.6, 0.85), mirror = true, tip = "dock", main = true },
                { dir = "up", length = range(0.24, 0.32), job = "power" } } },
        } },
        Yard = { settled = 0.3, fill = range(0.62, 0.78), core = 1, spines = {
            { dir = "ahead", length = 1, tip = "dock", main = true },
            { dir = "back", length = range(0.4, 0.75), tip = "dock", main = true },
            { dir = weighted({ { "left", 1 }, { "right", 1 } }), length = range(0.3, 0.5), chance = chance(0.4) },
            { dir = "up", length = range(0.22, 0.3), job = "power" },
        } },
    },
    -- The families a station of a kind may take, by weight.
    kinds = {
        Outpost = { { "Cluster", 2 }, { "Ell", 2 }, { "Keel", 1 } },
        Den = { { "Ell", 2 }, { "Cluster", 1 }, { "Wheel", 1 } },
        PowerPlant = { { "Cluster", 4 }, { "Cross", 1 }, { "Star", 1 } },
        Refinery = { { "Keel", 3 }, { "Ell", 2 }, { "Depot", 1 }, { "Cross", 1 }, { "Star", 1 } },
        OreWorks = { { "Keel", 3 }, { "Ell", 2 }, { "Depot", 1 }, { "Cross", 1 }, { "Star", 1 } },
        Foundry = { { "Keel", 2 }, { "Cross", 2 }, { "Bus", 2 }, { "Ell", 1 }, { "Aitch", 1 } },
        Fabricator = { { "Bus", 3 }, { "Cross", 2 }, { "Ell", 1 }, { "Aitch", 1 }, { "Star", 1 } },
        PartsFactory = { { "Bus", 2 }, { "Aitch", 2 }, { "Cross", 2 }, { "Star", 1 } },
        Colony = { { "Wheel", 4 }, { "Star", 1 }, { "Cluster", 1 }, { "Aitch", 1 } },
        Shipyard = { { "Yard", 3 }, { "Aitch", 1 } },
    },
    -- What a style changes, by form: which families it leans to (a factor on their weight), its core's size,
    -- how far its spines stray from straight (degrees either way), how many spokes its stars have, and how
    -- much more it pays for standing off balance.
    styles = {
        industrial = { families = { Keel = 1.4, Ell = 1.4, Star = 0.3 }, balance = 0.6 },
        crystalline = { families = { Star = 4, Wheel = 1.5, Ell = 0.4 }, fold = weighted({ { 3, 1 }, { 6, 2 } }),
            balance = 1.5 },
        organic = { families = { Ell = 2, Star = 1.5, Depot = 0.4 }, stray = 16,
            fold = weighted({ { 3, 1 }, { 5, 2 } }), balance = 0.2 },
        ancient = { families = { Cross = 2, Aitch = 2, Ell = 0.3 }, core = 1.7, balance = 2.5 },
    },

    -- The spines and nodes: a spine's half width, the step its bays stand at, how far a block stands off it,
    -- the gap between blocks, a core's radius, a second core's and a hall's (shares of it), a knuckle's.
    frame = { spine = 0.013, step = 0.02, standoff = 0.012, gap = 0.008, core = range(0.07, 0.095), hall = 1.9,
        knuckle = 0.02,
        -- A power spine is at most this many times as long as what it carries, but no shorter than a boom.
        room = 1.7, boom = 0.24 },
    -- A block's size overall, drawn once a station.
    size = range(1.2, 1.55),
    -- The search: how many moves it makes, from how hot to how cold, how often a design is drawn again when
    -- its lanes and spines cross, and how much its blocks shrink when they do not fit.
    search = { moves = 900, hot = 0.6, cold = 0.02, draws = 8, shrinks = 10, shrink = 0.92 },
    -- What a placement pays for: a module's way to the nearest dock, heavy blocks far out on a spine, work
    -- out of the order of its recipe, crew near a hazard (within `hazardReach`), hot work far from the
    -- radiators, crew far from the core, blocks off the spines the shape is read by, a spine left empty,
    -- and the centre of mass off the core (times the family's `settled` and the style's `balance`).
    scores = { access = 0.4, support = 0.35, flow = 2.5, hazard = 1.2, hazardReach = 0.35, heat = 0.25, crew = 0.8,
        silhouette = 0.5, empty = 1.5, balance = 4 },
}
