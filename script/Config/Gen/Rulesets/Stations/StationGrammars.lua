-- The grammars stations are grown from (`HullGrammar`, its parts `HullGrammarParts`;
-- doc/script/hull-grammars.md). Each is a part and its settings, and what grows on each of its sites;
-- a setting is a rule drawn on the station's stream or a plain value, lengths in shares of the
-- station's radius. Every copy on a site is alike, so symmetry and rhythm hold for every seed.
-- Design: doc/script/station-generators.md

local Rule = Enums.Gen.Rule

local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end

return {
    -- A flight deck: a flat hub across the axis, long booms reaching out from its rim with modules along
    -- them, hangars to fly into and landing rings at their tips by turns, a mast up and a tower hung
    -- below.
    Deck = {
        part = "deck", flat = true, radius = range(0.19, 0.23), thickness = range(0.045, 0.055), ribs = 12,
        tower = range(0.2, 0.28),
        sites = {
            { site = "crown", rule = { part = "pylon", length = range(0.24, 0.34), width = range(0.014, 0.018),
                sites = { { site = "tip", rule = { part = "needle", length = range(0.06, 0.1), radius = 0.006 } } } } },
            { site = "keel", rule = { part = "pylon", length = range(0.18, 0.24), width = range(0.012, 0.016),
                sites = { { site = "along", rule = { part = "radiator", count = count(1, 2), sides = 2, sweep = 1,
                    length = range(0.08, 0.12), span = range(0.05, 0.07), panels = 2 } } } } },
            { site = "rim", rule = {
                count = weighted({ { 3, 1 }, { 4, 2 }, { 6, 1 } }), turn = 0,
                -- Booms of their own lengths by turns: a long one to a hangar, a short one to a ring or a
                -- pod, a heavy one dense with modules, a middling one to a ring.
                cycle = {
                    { part = "boom", tip = "hangar", length = range(0.56, 0.66), width = range(0.011, 0.014),
                        modules = count(4, 6), pitch = range(-0.06, 0.06), yaw = range(-0.08, 0.08) },
                    { part = "boom", tip = weighted({ { "ring", 2 }, { "array", 1 } }), length = range(0.3, 0.38),
                        width = range(0.01, 0.012), modules = count(2, 3), ring = range(0.07, 0.085),
                        pitch = range(-0.18, 0.18), yaw = range(-0.12, 0.12) },
                    { part = "boom", tip = "hangar", heavy = true, length = range(0.44, 0.52),
                        width = range(0.016, 0.02), modules = count(5, 7), pitch = range(-0.04, 0.04) },
                    { part = "boom", tip = "ring", length = range(0.42, 0.5), width = range(0.011, 0.013),
                        modules = count(3, 5), ring = range(0.075, 0.09), pitch = range(-0.12, 0.12),
                        yaw = range(-0.1, 0.1) },
                } } },
        },
    },
    -- A power plant: its reactor out on a long boom from the core's crown, radiators down the boom, the
    -- crew's wheel at the core's far end and the docks below it.
    Reactor = {
        part = "core", length = range(0.62, 0.92), radius = range(0.08, 0.12), waist = range(0.38, 0.5),
        vanes = weighted({ { 0, 1 }, { 3, 1 }, { 4, 1 } }), vaneTurns = range(1.0, 1.4), vaneDepth = range(0.8, 1.05),
        vaneFrom = 0.58, vaneTo = 0.96,
        dock = 0.12, lower = 0.25,
        sites = {
            { site = "crown", rule = { part = "reactor", length = range(0.38, 0.56), radius = range(0.1, 0.16),
                width = range(0.024, 0.03),
                sites = {
                    { site = "along", rule = { part = "radiator", count = count(2, 4), sides = 2,
                        length = range(0.22, 0.38), span = range(0.1, 0.18), panels = count(2, 4), sweep = 1 } },
                } } },
            { site = "waist", rule = { part = "wheel",
                round = weighted({ { 0, 1 }, { 1, 2 } }), radius = range(0.42, 0.64), tube = range(0.035, 0.06),
                flat = range(0.7, 1.0), spokes = weighted({ { 3, 1 }, { 4, 2 }, { 6, 1 } }), hub = 0.08 } },
            { site = "dock", rule = { count = 2, turn = 0, part = "pylon", length = range(0.66, 0.74),
                width = range(0.022, 0.028),
                sites = {
                    { site = "along", rule = { part = "arm", count = count(1, 2), sides = 2, lean = range(0.05, 0.15),
                        length = range(0.06, 0.08) } },
                    { site = "tip", rule = { part = "cap", size = range(0.03, 0.04) } },
                } } },
            { site = "lower", rule = { count = weighted({ { 3, 1 }, { 4, 1 }, { 6, 1 } }), turn = range(0, math.pi),
                part = "stores", size = range(0.04, 0.07) } },
        },
    },
    -- A core along the axis with one habitat wheel turning round its waist; two docking pylons out past the
    -- wheel below it, radiators above, the kind's stores round its foot.
    Wheel = {
        part = "core", length = range(1.0, 1.2), radius = range(0.09, 0.12), waist = range(0.56, 0.64),
        vanes = weighted({ { 0, 1 }, { 3, 2 }, { 4, 2 } }), vaneTurns = range(1.1, 1.6), vaneDepth = range(0.85, 1.15),
        vaneFrom = 0.68, vaneTo = 0.97,
        sites = {
            { site = "crown", rule = { part = "needle", length = range(0.18, 0.28), radius = 0.012 } },
            { site = "waist", rule = { part = "wheel",
                round = weighted({ { 0, 1 }, { 1, 2 } }), radius = range(0.6, 0.7), tube = range(0.045, 0.06),
                flat = range(0.7, 1.0), spokes = weighted({ { 3, 1 }, { 4, 2 }, { 6, 1 } }), hub = 0.08 } },
            { site = "dock", rule = { count = 2, turn = 0, part = "pylon", length = range(0.78, 0.86),
                width = range(0.022, 0.03),
                sites = {
                    { site = "along", rule = { part = "arm", count = count(1, 2), sides = 2, lean = range(0.05, 0.15),
                        length = range(0.06, 0.09) } },
                    { site = "tip", rule = { part = "cap", size = range(0.03, 0.04) } },
                } } },
            { site = "upper", rule = { count = weighted({ { 2, 2 }, { 4, 1 } }), turn = math.pi / 2, part = "radiator",
                length = range(0.38, 0.5), span = range(0.12, 0.17), panels = count(2, 4), yieldsToVanes = true } },
            { site = "lower", rule = { count = weighted({ { 3, 1 }, { 4, 1 }, { 6, 1 } }), turn = range(0, math.pi),
                part = "stores", size = range(0.05, 0.075) } },
        },
    },
    -- A long core with wheels stacked along it, the middle one largest: a colony's.
    Stack = {
        part = "core", length = range(1.3, 1.9), radius = range(0.07, 0.09), waist = range(0.5, 0.6),
        dock = 0.08, upper = 0.94, lower = 0.17, high = range(0.78, 0.88), low = range(0.24, 0.32),
        sites = {
            { site = "crown", rule = { part = "needle", length = range(0.12, 0.2), radius = 0.01 } },
            { site = "high", rule = { part = "wheel",
                round = weighted({ { 0, 1 }, { 1, 2 } }), radius = range(0.2, 0.4), tube = range(0.026, 0.042),
                flat = range(0.7, 0.9), spokes = weighted({ { 3, 1 }, { 4, 1 } }), hub = 0.06 } },
            { site = "waist", rule = { part = "wheel",
                round = weighted({ { 0, 1 }, { 1, 2 } }), radius = range(0.5, 0.68), tube = range(0.045, 0.065),
                flat = range(0.8, 1.0), spokes = weighted({ { 4, 1 }, { 6, 1 } }), hub = 0.06 } },
            { site = "low", rule = { part = "wheel",
                round = weighted({ { 0, 1 }, { 1, 2 } }), radius = range(0.2, 0.4), tube = range(0.026, 0.042),
                flat = range(0.7, 0.9), spokes = weighted({ { 3, 1 }, { 4, 1 } }), hub = 0.06 } },
            { site = "dock", rule = { count = 2, turn = 0, part = "pylon", length = range(0.62, 0.7),
                width = range(0.02, 0.026),
                sites = {
                    { site = "along", rule = { part = "arm", count = count(1, 2), sides = 2, lean = range(0.05, 0.15),
                        length = range(0.06, 0.08) } },
                    { site = "tip", rule = { part = "cap", size = range(0.028, 0.036) } },
                } } },
            { site = "upper", rule = { count = weighted({ { 2, 1 }, { 4, 2 } }), turn = math.pi / 4, part = "radiator",
                length = range(0.26, 0.34),
                span = range(0.1, 0.14), panels = count(2, 3) } },
            { site = "lower", rule = { count = weighted({ { 3, 1 }, { 4, 1 } }), turn = range(0, math.pi),
                part = "stores", size = range(0.04, 0.06) } },
        },
    },
    -- Two great wheels on one long core, near its ends, the docks below them and radiators above: a
    -- colony's.
    Twin = {
        part = "core", length = range(1.3, 1.6), radius = range(0.08, 0.1), waist = 0.52,
        dock = 0.08, upper = 0.94, lower = 0.17, high = range(0.74, 0.82), low = range(0.28, 0.36),
        sites = {
            { site = "crown", rule = { part = "needle", length = range(0.14, 0.22), radius = 0.012 } },
            { site = "high", rule = { part = "wheel",
                round = weighted({ { 0, 1 }, { 1, 3 } }), radius = range(0.46, 0.56), tube = range(0.04, 0.055),
                flat = range(0.75, 1.0), spokes = weighted({ { 4, 1 }, { 6, 1 } }), hub = 0.06 } },
            { site = "low", rule = { part = "wheel",
                round = weighted({ { 0, 1 }, { 1, 3 } }), radius = range(0.46, 0.56), tube = range(0.04, 0.055),
                flat = range(0.75, 1.0), spokes = weighted({ { 4, 1 }, { 6, 1 } }), hub = 0.06 } },
            { site = "dock", rule = { count = 2, turn = 0, part = "pylon", length = range(0.66, 0.74),
                width = range(0.02, 0.026),
                sites = {
                    { site = "along", rule = { part = "arm", count = count(1, 2), sides = 2, lean = range(0.05, 0.15),
                        length = range(0.06, 0.08) } },
                    { site = "tip", rule = { part = "cap", size = range(0.028, 0.036) } },
                } } },
            { site = "upper", rule = { count = weighted({ { 2, 1 }, { 4, 1 } }), turn = math.pi / 4, part = "radiator",
                length = range(0.24, 0.32), span = range(0.1, 0.14), panels = count(2, 3) } },
            { site = "lower", rule = { count = weighted({ { 3, 1 }, { 4, 1 } }), turn = range(0, math.pi),
                part = "stores", size = range(0.04, 0.06) } },
        },
    },
    -- A broad short core, its pylons out round its waist in one plane, by turns carrying cradles and
    -- radiators (hub and spines, working).
    Hub = {
        part = "core", length = range(0.42, 0.52), radius = range(0.2, 0.26), waist = 0.5, dock = 0.5,
        vanes = weighted({ { 0, 1 }, { 4, 1 }, { 6, 1 } }), vaneTurns = range(0.5, 0.8), vaneDepth = range(0.4, 0.55),
        vaneFrom = 0.6, vaneTo = 0.98,
        upper = 0.85, lower = 0.2,
        sites = {
            { site = "crown", rule = { part = "needle", length = range(0.35, 0.5), radius = 0.02 } },
            { site = "keel", rule = { part = "needle", length = range(0.2, 0.3), radius = 0.016 } },
            { site = "girdle", rule = {
                count = weighted({ { 4, 2 }, { 6, 1 } }), turn = range(0, math.pi),
                cycle = {
                    { part = "pylon", length = range(0.6, 0.7), width = range(0.026, 0.034),
                        sites = {
                            { site = "along", rule = { part = "arm", count = count(1, 2), sides = 2,
                                lean = range(0.05, 0.15), length = range(0.06, 0.09) } },
                            { site = "tip", rule = { part = "cap", size = range(0.035, 0.045) } },
                        } },
                    { part = "radiator", length = range(0.42, 0.55), span = range(0.16, 0.22), panels = count(3, 4),
                        sweep = 1 },
                },
            } },
            { site = "lower", rule = { count = weighted({ { 4, 1 }, { 6, 1 } }), turn = range(0, math.pi),
                part = "stores", size = range(0.06, 0.08) } },
            { site = "upper", rule = { count = weighted({ { 4, 1 }, { 6, 1 } }), turn = range(0, math.pi),
                part = "stores", size = range(0.05, 0.07), yieldsToVanes = true } },
        },
    },
    -- A domed hub crowned with needles, its spines flat round it in one plane: spines with docking arms
    -- in mirrored pairs between spines bare to their caps (tabletop stations, a dome on spines).
    HubAndSpines = {
        part = "hub", radius = range(0.3, 0.36), height = range(0.1, 0.13),
        sites = {
            { site = "crown", rule = { part = "needle", length = range(0.4, 0.55), radius = 0.024 } },
            { site = "keel", rule = { part = "needle", length = range(0.25, 0.38), radius = 0.02 } },
            { site = "rim", rule = {
                count = weighted({ { 4, 1 }, { 6, 1 } }), turn = range(0, math.pi),
                cycle = {
                    { part = "spine", length = range(0.5, 0.56), width = range(0.03, 0.036),
                        pitch = range(0.08, 0.1),
                        sites = {
                            { site = "along", rule = { part = "arm", count = count(1, 2), sides = 2,
                                lean = range(0.05, 0.2), length = range(0.09, 0.12) } },
                            { site = "tip", rule = { part = "cap", size = range(0.035, 0.045) } },
                        } },
                    { part = "spine", length = range(0.38, 0.46), width = range(0.036, 0.044),
                        pitch = range(0.07, 0.09),
                        sites = { { site = "tip", rule = { part = "cap", size = range(0.045, 0.055) } } } },
                },
            } },
        },
    },
    -- A small hub whose spines fork into smaller spines, and those again (a fractal: `Branch` uses
    -- itself at a smaller scale): a crystal's growth, a coral's.
    Branching = {
        part = "hub", radius = range(0.14, 0.18), height = range(0.07, 0.09),
        rules = {
            Branch = { part = "spine", length = range(0.3, 0.36), width = range(0.022, 0.028),
                pitch = range(0.07, 0.09),
                sites = {
                    { site = "fork", rule = { count = weighted({ { 2, 1 }, { 3, 1 } }), turn = range(0, math.pi),
                        lean = range(0.6, 0.9), use = "Branch", scale = range(0.55, 0.65), depth = 4 } },
                    { site = "tip", rule = { part = "cap", size = range(0.02, 0.03) } },
                } },
        },
        sites = {
            { site = "crown", rule = { part = "needle", length = range(0.3, 0.4), radius = 0.02 } },
            { site = "keel", rule = { part = "needle", length = range(0.2, 0.3), radius = 0.016 } },
            { site = "rim", rule = { count = weighted({ { 3, 1 }, { 4, 1 } }), turn = range(0, math.pi),
                use = "Branch", scale = 1, depth = 4 } },
        },
    },
}
