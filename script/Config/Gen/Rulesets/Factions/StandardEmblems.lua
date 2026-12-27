-- How a faction's emblem is built (`Shared/Generation/Emblems/EmblemRecipe`). The rules hold how shapes are built and
-- how likely each way is, never a finished symbol; the faction's seed draws within them (`RuleEvaluator`). What a rule
-- may depend on: `kind`, the kind of state (`NameCulture.KindOfPolity`); `voice`, how the people tell their history
-- (`NameCulture.Voices`); `star`, their first star's type; `world`, `living` and `sky`, drawn here before; and how
-- livable their home is. Lengths are in units of the emblem's half height.
-- Design: doc/script/emblems.md

local Rule = Enums.Gen.Rule

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end
local function fixed(value) return { type = Rule.Fixed, value = value } end

---One of `list`'s entries, { value, weight } each.
local function pick(list)
    local values = {}
    for i, entry in ipairs(list) do values[i] = { value = entry[1], weight = entry[2] } end
    return { type = Rule.Weighted, values = values }
end

---The entry of `types` for what the context holds at `key`.
local function by(key, types) return { type = Rule.ByType, parentKey = key, types = types } end

local SHIELD = { form = "shield", straight = range(-0.1, 0.35), width = range(0.72, 0.84),
    top = pick { { "flat", 3 }, { "peak", 2 }, { "dip", 2 } } }
local ROUND = { form = "round", sides = pick { { 0, 5 }, { 10, 1 }, { 12, 1 } } }
local SQUARE = { form = "square", corner = range(0.06, 0.34), cut = chance(0.4) }
local HEXAGON = { form = "hexagon", corner = range(0, 0.14), flat = chance(0.5) }

return {
    signs = require("Config.Gen.Rulesets.Factions.EmblemSigns"),

    -- The outline, by how they rule.
    outline = by("kind", {
        Empire = { form = "spear", shoulder = range(0.42, 0.74), foot = range(0.24, 0.56), width = range(0.68, 0.8) },
        Kingdom = SHIELD, DemocraticUnion = ROUND, Corporation = SQUARE, TradingGuild = HEXAGON,
        TribalUnion = { form = "drop", body = range(0.66, 0.78) },
        Marauders = { form = "torn" },
        -- The player's own faction is of no kind: any plain outline.
        Player = pick { { SHIELD, 1 }, { ROUND, 1 }, { SQUARE, 1 }, { HEXAGON, 1 } },
    }),

    -- How a people draws, by how it tells its history: how many parts a ring has, how they end, how heavy the lines
    -- are, how it lays an emblem out. The whole people shares them, so related realms draw alike.
    hand = by("voice", {
        annals = { fold = pick { { 7, 2 }, { 8, 3 }, { 9, 2 }, { 10, 2 }, { 12, 1 } },
            tip = pick { { "flat", 3 }, { "round", 2 }, { "pointed", 1 } }, weight = range(0.8, 1.05) },
        grand = { fold = pick { { 9, 1 }, { 10, 2 }, { 12, 3 }, { 14, 2 }, { 16, 2 } },
            tip = pick { { "pointed", 4 }, { "round", 1 } }, weight = range(0.8, 1) },
        terse = { fold = pick { { 6, 2 }, { 7, 2 }, { 8, 1 } },
            tip = pick { { "flat", 2 }, { "pointed", 1 }, { "round", 2 } }, weight = range(1.1, 1.4) },
    }),
    -- The sign alone, over a ground, in a ring, between two sprays, or across a field in two halves.
    layout = by("voice", {
        annals = pick { { "crown", 3 }, { "ground", 3 }, { "wreath", 2 }, { "split", 1 } },
        grand = pick { { "crown", 4 }, { "wreath", 2 }, { "split", 1 }, { "ground", 1 } },
        terse = pick { { "alone", 3 }, { "split", 3 }, { "ground", 2 } },
    }),
    -- What lies on the field under the sign.
    field = by("layout", {
        alone = pick { { "plain", 3 }, { "bar", 1 }, { "half", 1 } }, split = fixed("half"),
        crown = pick { { "plain", 5 }, { "half", 1 } }, ground = fixed("plain"),
        wreath = pick { { "plain", 4 }, { "half", 1 } },
    }),

    -- What the main sign tells of: how they rule, their sky, their world or their work.
    theme = by("kind", {
        Empire = pick { { "sky", 4 }, { "rule", 5 }, { "world", 1 }, { "work", 1 } },
        Kingdom = pick { { "sky", 4 }, { "rule", 5 }, { "world", 1 }, { "work", 1 } },
        DemocraticUnion = pick { { "sky", 5 }, { "rule", 4 }, { "world", 2 }, { "work", 1 } },
        Corporation = pick { { "sky", 4 }, { "rule", 5 }, { "world", 1 }, { "work", 2 } },
        TradingGuild = pick { { "sky", 4 }, { "rule", 4 }, { "world", 1 }, { "work", 2 } },
        TribalUnion = pick { { "sky", 4 }, { "rule", 4 }, { "world", 3 } },
        Marauders = pick { { "sky", 3 }, { "rule", 3 }, { "world", 2 } },
        Player = pick { { "sky", 4 }, { "rule", 3 }, { "world", 2 }, { "work", 2 } },
    }),
    sign = {
        -- "home": what stands in their own sky (`home`); the others are of the sky at large and tell nothing of theirs.
        sky = pick { { "home", 5 }, { "orbits", 2 }, { "corona", 2 }, { "gate", 2 }, { "comet", 1 }, { "inline", 1 },
            { "gasGiant", 1.5 }, { "moon", 1.5 } },
        home = by("star", {
            M = fixed("redDwarf"), K = fixed("redDwarf"), BrownDwarf = fixed("giant"),
            G = fixed("sun"), F = fixed("sun"), A = fixed("sun"), B = fixed("sun"), O = fixed("sun"),
            WhiteDwarf = fixed("redDwarf"), WolfRayet = fixed("corona"), Protostar = fixed("haze"),
            RedGiant = fixed("giant"), BlueGiant = fixed("giant"), Supergiant = fixed("giant"),
            Pulsar = fixed("neutron"), Magnetar = fixed("neutron"), BlackHole = fixed("blackHole"),
            -- More than one star, a system rich in rock, one inside a nebula.
            Several = fixed("binary"), Rocks = fixed("belt"), Nebula = fixed("haze"),
        }),
        world = by("world", {
            Ocean = pick { { "tide", 3 }, { "halo", 1 } }, Terran = pick { { "frond", 3 }, { "bloom", 2 } },
            Desert = pick { { "dunes", 3 }, { "stack", 1 } }, Icy = pick { { "frost", 2 }, { "shards", 2 },
                { "crystals", 1 } },
            Lava = pick { { "flame", 3 }, { "iris", 1 } }, Toxic = fixed("spores"),
            Rocky = pick { { "shards", 2 }, { "crystals", 2 } }, Barren = pick { { "shards", 1 }, { "moon", 2 } },
        }),
        rule = by("kind", {
            Empire = pick { { "wings", 4 }, { "chevrons", 3 } }, Kingdom = pick { { "scrolls", 4 }, { "lens", 2 },
                { "wings", 1 } },
            DemocraticUnion = pick { { "halo", 3 }, { "links", 2 }, { "net", 1 } },
            Corporation = pick { { "plate", 3 }, { "bars", 3 }, { "shards", 1 } },
            TradingGuild = pick { { "net", 4 }, { "lens", 1 }, { "links", 1 } },
            TribalUnion = pick { { "stack", 4 }, { "iris", 2 }, { "scrolls", 1 } },
            Marauders = pick { { "wings", 2 }, { "chevrons", 1 }, { "iris", 2 }, { "shards", 1 } },
            Player = pick { { "wings", 1 }, { "chevrons", 1 }, { "scrolls", 1 }, { "halo", 1 }, { "links", 1 },
                { "net", 1 },
                { "plate", 1 }, { "bars", 1 }, { "stack", 1 }, { "lens", 1 }, { "iris", 1 } },
        }),
        work = by("living", {
            prospector = pick { { "shards", 2 }, { "crystals", 2 } }, garden = pick { { "frond", 2 }, { "bloom", 2 } },
            martial = pick { { "chevrons", 2 }, { "wings", 2 } }, hardy = pick { { "stack", 1 }, { "shards", 1 } },
            insular = pick { { "halo", 1 }, { "lens", 1 } }, trade = pick { { "net", 2 }, { "lens", 1 } },
            industry = pick { { "iris", 2 }, { "plate", 2 } },
        }),
    },

    -- What their home world is like: the history knows how livable it is (0..1), not which of the planets it is.
    world = {
        type = Rule.Weighted,
        values = { { value = "Terran", weight = 1 }, { value = "Ocean", weight = 1 }, { value = "Desert", weight = 1 },
            { value = "Rocky", weight = 1 }, { value = "Icy", weight = 1 }, { value = "Lava", weight = 1 },
            { value = "Toxic", weight = 1 }, { value = "Barren", weight = 1 } },
        condition = { type = Enums.Gen.Condition.Habitability, ranges = {
            { min = 0.8, weights = { Terran = 3, Ocean = 2, Desert = 0, Rocky = 0, Icy = 0, Lava = 0, Toxic = 0,
                Barren = 0 } },
            { min = 0.45, weights = { Terran = 1, Ocean = 2, Desert = 2, Rocky = 2, Icy = 1, Lava = 0, Toxic = 0,
                Barren = 0 } },
            { weights = { Terran = 0, Ocean = 0, Desert = 1, Rocky = 1, Icy = 2, Lava = 1, Toxic = 1, Barren = 1 } },
        } },
    },
    -- What a realm lives from when its cradle gave it no trait (`CivModel.Origin`): `calling` is its kind of state
    -- where that has an entry here, else "Other".
    living = by("calling", { TradingGuild = fixed("trade"), Corporation = fixed("industry"),
        Other = pick { { "industry", 1 }, { "trade", 1 }, { "garden", 1 } } }),

    -- The second shape, by what they live from: an outline standing on (0, 0) and reaching (0, 1), widest at
    -- `belly`, how it ends and what it holds; and the ground it makes under a sign.
    piece = by("living", {
        prospector = { belly = range(0.35, 0.65), wide = range(0.2, 0.34), curved = false, tip = fixed("pointed"),
            foot = pick { { "pointed", 3 }, { "flat", 1 } }, inner = pick { { "none", 2 }, { "facet", 2 }, { "hole",
                1 } } },
        garden = { belly = range(0.35, 0.7), wide = range(0.16, 0.32), curved = true,
            tip = pick { { "pointed", 3 }, { "round", 1 } }, foot = fixed("pointed"),
            inner = pick { { "none", 3 }, { "vein", 2 }, { "leaflets", 1 } } },
        martial = { belly = range(0.12, 0.35), wide = range(0.1, 0.2), curved = false, tip = fixed("pointed"),
            foot = pick { { "flat", 2 }, { "pointed", 1 } }, inner = pick { { "none", 2 }, { "vein", 2 } } },
        hardy = { belly = range(0, 0.15), wide = range(0.18, 0.3), curved = false, tip = pick { { "flat", 2 },
            { "round", 1 } },
            foot = fixed("flat"), inner = pick { { "none", 2 }, { "step", 2 } } },
        insular = { belly = range(0.4, 0.6), wide = range(0.12, 0.26), curved = true, tip = fixed("round"),
            foot = fixed("round"), inner = pick { { "none", 1 }, { "hole", 2 } } },
        trade = { belly = range(0.4, 0.6), wide = range(0.1, 0.24), curved = true, tip = fixed("round"),
            foot = fixed("round"), inner = pick { { "none", 1 }, { "chain", 3 } } },
        industry = { belly = range(0, 0.3), wide = range(0.16, 0.3), curved = false, tip = fixed("flat"),
            foot = fixed("flat"), inner = pick { { "none", 2 }, { "step", 2 }, { "hole", 1 } } },
    }),
    pieceForm = { bend = range(0.6, 1.5), many = count(2, 3), lean = range(0.45, 0.95) },
    ground = by("living", {
        prospector = pick { { "pieces", 3 }, { "seams", 1 } }, garden = pick { { "fan", 4 }, { "rows", 1 } },
        martial = pick { { "fan", 2 }, { "angles", 3 } }, hardy = pick { { "peaks", 4 }, { "rows", 1 } },
        insular = fixed("arcs"), trade = pick { { "road", 3 }, { "arcs", 2 } }, industry = pick { { "wheel", 3 },
            { "rows", 2 } },
    }),
    groundForm = { many = count(1, 3), lean = range(0.34, 0.6), size = range(0.5, 0.72), high = range(-0.42, -0.2),
        steep = range(0.45, 0.95), thick = range(0.14, 0.24), at = range(-0.8, 0.8), teeth = count(11, 17),
            even = chance(0.5),
        tops = { many = 5, of = range(0, 1) } },

    -- A cut through the field, and the ring and the sprays around a sign.
    cut = { turn = range(-1.55, 1.55), fold = range(0, 0.9), kind = pick { { "line", 4 }, { "angle", 2 } } },
    around = { twice = chance(0.35), at = range(0.46, 0.56), size = range(0.4, 0.52), side = count(3, 5),
        lean = range(-0.5, 0.3) },

    -- Which of the faction's shades the field, the sign and the rest have.
    scheme = pick { { "deep,pale,vivid", 4 }, { "vivid,pale,deep", 3 }, { "deep,vivid,pale", 3 }, { "pale,deep,vivid",
        2 },
        { "deep,pale,other", 3 }, { "vivid,deep,pale", 2 }, { "pale,vivid,deep", 1 }, { "ink,vivid,pale", 1 } },
    -- The second colour's hue, away from the first (a turn is 1).
    otherHue = range(0.32, 0.6),
    -- Years a realm has stood for its emblem to have a rim, and a second line in it.
    rim = { one = fixed(150), two = fixed(900) },

    -- A realm that comes out of another keeps its parent's sign as often as this: cut in two when it broke away, with a
    -- border of its own when it stayed loyal. Most of a galaxy's realms split off a few old ones, so only some keep it.
    keeps = { broke = chance(0.2), loyal = chance(0.4) },

    -- Pirates paint over what they took.
    pirates = {
        hue = pick { { 0.047, 1 }, { 0.07, 1 }, { 0.102, 1 }, { 0.156, 1 } },
        scheme = pick { { "deep,vivid,pale", 3 }, { "deep,pale,vivid", 2 }, { "vivid,ink,ink", 2 } },
        mark = pick { { "slashes", 3 }, { "shot", 2 }, { "broken", 3 } }, sides = count(8, 13), cuts = count(2, 4),
        lean = range(0.12, 0.42), slip = range(0.08, 0.16), turn = range(-1, 1),
        plate = { many = 13, of = { turn = range(0, 0.55), out = range(0.8, 0.98) } },
        shots = { many = 5, of = { turn = range(0, 0.7), out = range(0.2, 0.62), size = range(0.06, 0.15) } },
    },
}
