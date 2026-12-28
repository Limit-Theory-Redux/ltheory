-- How things are named (`Shared/History/NameCulture`). Drawn by `RuleEvaluator`, each name with an RNG of its own, so
-- a change here renames things and moves nothing else in a galaxy.
-- A template's words: {word} one of the people's tongue, {given} and {family} a person's name in it, and the lists
-- of `NameWords` by their names.
-- Design: doc/script/names.md

local Rule = Enums.Gen.Rule

---@param pairs table[] { value, weight }
local function weighted(pairs)
    local values = {}
    for i, p in ipairs(pairs) do values[i] = { value = p[1], weight = p[2] } end
    return { type = Rule.Weighted, values = values }
end

return {
    -- Where a people's tongue comes from: invented sounds (`Tempers`), one of Earth's families (`Tongues`), or
    -- invented sounds with a family's endings.
    tongue = weighted { { "invented", 60 }, { "mixed", 15 }, { "earth", 25 } },
    families = weighted { { "Marble", 3 }, { "Frost", 3 }, { "Birch", 3 }, { "Dune", 3 }, { "Reed", 3 }, { "Tide", 2 },
        { "Heather", 3 }, { "Steppe", 3 }, { "Olive", 3 }, { "Jade", 2 }, { "Slag", 2 }, { "Silk", 3 }, { "Spice", 3 },
        { "Drum", 2 } },
    -- How many of a family's sounds a people uses.
    sounds = { onsets = 8, nuclei = 4, mids = 7, codas = 3, place = 3, given = 4, family = 3 },
    -- The roots a people's words come back to: how many, how many a branch of it changes, how often one is used.
    roots = { count = 22, drift = 5, used = 0.65 },
    -- How many words are made for each one taken, and the points a word's faults cost: its chance to be the one is
    -- e to the minus its points.
    choices = 5,
    faults = { harmony = 2.5, cluster = 1.5, echo = 1.8, vowels = 1.5, thick = 1.2, long = 0.5 },

    -- A word's syllables, its ending's among them, by what it names.
    syllables = {
        place = weighted { { 2, 7 }, { 3, 3 }, { 1, 0.6 } },
        realm = weighted { { 1, 1 }, { 2, 8 }, { 3, 1 } },
        given = weighted { { 1, 3 }, { 2, 7 } },
        family = weighted { { 1, 1 }, { 2, 6 }, { 3, 2 } },
    },
    -- The fewest and the most letters of a word, by what it names.
    letters = { place = { 4, 10 }, realm = { 4, 9 }, given = { 3, 8 }, family = { 4, 10 } },

    -- What kind of state a people makes (`Enums.FactionType`'s names), and what each kind calls itself. Marauders are
    -- never drawn: a pirate realm becomes one.
    states = weighted { { "DemocraticUnion", 7 }, { "Empire", 4 }, { "TribalUnion", 1 }, { "Kingdom", 1 },
        { "Corporation", 1 }, { "TradingGuild", 1 } },
    polities = {
        DemocraticUnion = weighted { { "Republic", 3 }, { "Union", 3 }, { "League", 3 }, { "Commonwealth", 2 },
            { "Compact", 2 }, { "Concord", 2 }, { "Assembly", 2 }, { "Federation", 3 }, { "Confederacy", 2 },
            { "Alliance", 2 }, { "Coalition", 1 } },
        Empire = weighted { { "Empire", 4 }, { "Dominion", 3 }, { "Hegemony", 2 }, { "Ascendancy", 2 },
            { "Mandate", 2 }, { "Imperium", 2 } },
        TribalUnion = weighted { { "Covenant", 3 }, { "Conclave", 2 }, { "Kinship", 2 }, { "Clanhold", 2 },
            { "Fellowship", 1 } },
        Kingdom = weighted { { "Kingdom", 4 }, { "Throne", 2 }, { "Crown", 2 }, { "Principality", 2 }, { "Duchy", 1 } },
        Corporation = weighted { { "Directorate", 2 }, { "Corporation", 2 }, { "Combine", 3 }, { "Consortium", 3 },
            { "Conglomerate", 1 } },
        TradingGuild = weighted { { "Syndicate", 3 }, { "Guild", 3 }, { "Exchange", 2 }, { "Cartel", 2 } },
        Marauders = weighted { { "Freehold", 5 }, { "Brotherhood", 2 }, { "Horde", 1 } },
    },
    -- How a state's name is put, {polity} what it calls itself: with that at its end, or as "{polity} of".
    realms = {
        DemocraticUnion = weighted { { "{word} {polity}", 6 }, { "{polity} of {word}", 2 },
            { "Free {polity} of {word}", 1 },
            { "United {polity} of {word}", 1 } },
        Empire = weighted { { "{word} {polity}", 6 }, { "{polity} of {word}", 2 }, { "Eternal {polity} of {word}", 1 },
            { "Second {polity} of {word}", 1 } },
        TribalUnion = weighted { { "{word} {polity}", 5 }, { "{polity} of {word}", 3 }, { "Old {polity} of {word}",
            1 } },
        Kingdom = weighted { { "{polity} of {word}", 5 }, { "{word} {polity}", 4 }, { "High {polity} of {word}", 1 } },
        Corporation = weighted { { "{word} {polity}", 4 }, { "{family}-{family} {polity}", 2 },
            { "{family} {polity}", 2 } },
        TradingGuild = weighted { { "{word} {polity}", 5 }, { "{polity} of {word}", 2 },
            { "Grand {polity} of {word}", 1 } },
        Marauders = weighted { { "{word} {polity}", 5 }, { "{polity} of {word}", 1 } },
    },
    realmLetters = 27,

    -- Star systems; their planets carry the name on ("Halvik II").
    systems = weighted { { "{word}", 80 }, { "{fore}{aft}", 7 }, { "New {word}", 4 }, { "{word} Prime", 2 },
        { "{word} Major", 1 }, { "{word} Minor", 1 }, { "{family}'s Rest", 1 }, { "{family}'s Hope", 1 },
        { "Port {word}", 2 }, { "{nodstar}", 0.5 } },
    systemLetters = 14,
    -- How many of a galaxy's clusters speak a branch of its one old tongue; the others have one of their own.
    clusterKin = 0.45,
    -- How many names of its own a system has ready for its worlds, and how likely a world of a type has one; the others
    -- are called by the system and their number.
    worldNames = 2,
    worlds = { Terran = 1, Ocean = 0.8, Rocky = 0.3, Desert = 0.25, Icy = 0.15 },

    -- Stations, before their kind: "Cold Harbour Refinery".
    stations = weighted { { "{word}", 12 }, { "{look} {site}", 4 }, { "{family}'s", 2 }, { "New {word}", 1 },
        { "{fore}{aft}", 2 }, { "{nodsite}", 0.2 } },
    stationLetters = 16,

    -- Civilian ships, after their kind, by how their people tell their history: "Hauler Patient Heron".
    ships = {
        annals = weighted { { "{word}", 5 }, { "{trait} {thing}", 5 }, { "{thing}", 2 }, { "{family}'s {luck}", 3 },
            { "{given} {family}", 1 }, { "{nodship}", 0.2 } },
        grand = weighted { { "{word}", 4 }, { "Star of {word}", 2 }, { "Pride of {word}", 2 }, { "{trait} {thing}", 4 },
            { "{family}'s {luck}", 2 }, { "{nodship}", 0.2 } },
        terse = weighted { { "{word}", 6 }, { "{thing}", 4 }, { "{trait} {thing}", 2 }, { "{nodship}", 0.15 } },
    },
    -- The kinds of ship that dig: {thing} is one of `dig` for them.
    diggers = { Miner = true, MiningBarge = true, IndustryShip = true },
    -- Warships large enough for a name of their own.
    warships = {
        annals = weighted { { "{word}", 4 }, { "{family}", 3 }, { "{virtue}", 2 },
            { "{nodwar}", 0.15 } },
        grand = weighted { { "{virtue}", 6 }, { "Glory of {word}", 1 }, { "Wrath of {word}", 1 }, { "{word}", 1 },
            { "{nodwar}", 0.15 } },
        terse = weighted { { "{force}", 5 }, { "{word}", 3 }, { "{nodwar}", 0.15 } },
    },
    -- The most letters of a ship's name with its kind, and the fewest its own part is given.
    shipLetters = 28,
    shipLeast = 11,

    -- A realm's newspaper.
    papers = weighted { { "Herald", 3 }, { "Courier", 2 }, { "Gazette", 2 }, { "Tribune", 2 }, { "Observer", 2 },
        { "Dispatch", 2 }, { "Chronicle", 1 }, { "Devlog", 0.1 } },
}
