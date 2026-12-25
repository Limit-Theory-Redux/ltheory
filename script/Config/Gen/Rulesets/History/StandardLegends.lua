-- What of a history becomes a legend, and what legends are called (`Shared/History/Legends`). Names are
-- drawn by `RuleEvaluator`, with an RNG of the legend's own; the context is the legend: `voice`, how the
-- losing side's culture tells its history (`NameCulture.Voices`).
-- A name's words: {system} the place, {victor} and {defender} the winning and the losing admiral's family,
-- {winner} and {loser} the factions. A name with a word its legend lacks is not drawn.
-- Design: doc/script/history.md

local Rule = Enums.Gen.Rule

---A name drawn from a voice's own list.
local function byVoice(types)
    for voice, names in pairs(types) do
        local values = {}
        for i, name in ipairs(names) do values[i] = { value = name[1], weight = name[2] } end
        types[voice] = { type = Rule.Weighted, values = values }
    end
    return { type = Rule.ByType, parentKey = "voice", types = types }
end

local function fixed(value)
    return { type = Rule.Fixed, value = value }
end

return {
    -- The ships a battle must have cost, both sides together, to be told of at all.
    minShips = fixed(80),
    -- A battle is named when the annals tell of its outcome, or when it cost at least this share of its
    -- war's costliest: at 1 the costliest alone; less makes longer trails.
    trailShare = fixed(1),
    -- The most battles of one war that are named, a trail's links.
    maxPerWar = fixed(5),
    -- The ships one side must have lost in a battle for its lost fleet to end the war's trail; under it
    -- the trail ends at a cache of the losers'.
    fleetShips = fixed(100),

    -- By a legend's kind (`Legends.Kind`); a battle's by its outcome (`Legends.Outcome`).
    names = {
        battle = {
            capital = byVoice {
                annals = { { "The Fall of {system}", 3 }, { "The Sack of {system}", 2 },
                    { "The Loss of the Capital", 1 } },
                grand = { { "The Fall of Great {system}", 3 }, { "The Last Night of {system}", 2 },
                    { "{defender}'s Last Stand", 2 } },
                terse = { { "Fall of {system}", 3 }, { "{system} Lost", 2 } },
            },
            conquest = byVoice {
                annals = { { "The Fall of {system}", 3 }, { "The Conquest of {system}", 2 },
                    { "The Siege of {system}", 2 } },
                grand = { { "The Fall of {system}", 2 }, { "The Long Siege of {system}", 2 },
                    { "{defender}'s Stand", 3 } },
                terse = { { "Fall of {system}", 3 }, { "Siege of {system}", 2 }, { "{victor}'s Taking", 1 } },
            },
            seizure = byVoice {
                annals = { { "The Seizure of {system}", 2 }, { "The Rout at {system}", 2 },
                    { "{victor}'s Advance", 1 } },
                grand = { { "The Bitter Rout of {system}", 2 }, { "{defender}'s Stand", 3 },
                    { "The Flight from {system}", 2 } },
                terse = { { "Rout at {system}", 3 }, { "{victor}'s Push", 2 } },
            },
            raid = byVoice {
                annals = { { "The Raid on {system}", 3 }, { "The Burning of {system}", 1 } },
                grand = { { "The Burning of {system}", 3 }, { "The Dark Hour of {system}", 2 } },
                terse = { { "{system} Raid", 3 }, { "Raid on {system}", 2 } },
            },
            battle = byVoice {
                annals = { { "The Battle of {system}", 4 }, { "The Meeting at {system}", 1 } },
                grand = { { "The Great Battle of {system}", 3 }, { "{defender}'s Field", 2 },
                    { "The Thousand Fires of {system}", 1 } },
                terse = { { "Battle of {system}", 3 }, { "{system} Field", 2 } },
            },
        },
        capital = byVoice {
            annals = { { "The Old Capital of {loser}", 3 }, { "The Empty Seat of {loser}", 1 } },
            grand = { { "The Broken Throne of {loser}", 3 }, { "The Silent Halls of {loser}", 2 } },
            terse = { { "Old Capital, {loser}", 3 } },
        },
        fleet = byVoice {
            annals = { { "The Lost Fleet of {loser}", 3 }, { "{defender}'s Fleet", 2 } },
            grand = { { "The Drowned Fleet of {loser}", 2 }, { "{defender}'s Ghosts", 3 } },
            terse = { { "Lost Fleet, {loser}", 2 }, { "{defender}'s Fleet", 2 } },
        },
        cache = byVoice {
            annals = { { "The War Stores of {loser}", 3 }, { "The Hidden Stores of {loser}", 1 } },
            grand = { { "The Last Hope of {loser}", 3 }, { "The Buried Hoard of {loser}", 2 } },
            terse = { { "War Cache, {loser}", 3 } },
        },
    },
}
