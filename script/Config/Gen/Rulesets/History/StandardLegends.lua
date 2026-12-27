-- What of a history becomes a legend, and what legends are called (`Shared/History/Legends`). Names are
-- drawn by `RuleEvaluator`, with an RNG of the legend's own; the context is the legend: `voice`, how the
-- losing side's culture tells its history (`NameCulture.Voices`).
-- A name's words: {system} the place, {victor} and {defender} the winning and the losing admiral's family,
-- {winner} and {loser} the factions, {founder} a faction's founder's family, {who} the player for a deed of
-- theirs, {site} the station it was done for. A name with a word its legend lacks is not drawn.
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

---The same names for every voice.
local function anyVoice(names)
    local types = {}
    for _, voice in ipairs({ "annals", "grand", "terse" }) do types[voice] = names end
    return byVoice(types)
end

local function fixed(value)
    return { type = Rule.Fixed, value = value }
end

return {
    -- The ships a battle must have cost, both sides together, to be told of at all.
    minShips = fixed(80),
    -- The same for a fight the player took part in, their own ships and raiders counted (`LiveDeeds`).
    playerShips = fixed(8),
    -- Of the player's deeds in a system within this many seconds of play, the strongest alone gives a name.
    eveningS = fixed(4 * 3600),
    -- The most deeds of the player's with a name in a galaxy: the weakest gives way.
    mostNames = fixed(50),
    -- What a deed that is no fight weighs against one, in ships lost.
    deedWeight = { built = fixed(15), saved = fixed(12), trail = fixed(10), relief = fixed(6) },
    -- What the player is called while they have no faction of their own.
    nameless = fixed("the Lone Captain"),
    -- A battle is named when the annals tell of its outcome, or when it cost at least this share of its
    -- war's costliest: at 1 the costliest alone; less makes longer trails.
    trailShare = fixed(0.5),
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
            -- The player's own, told by those they fought.
            deed = byVoice {
                annals = { { "{who}'s Victory", 3 }, { "{who}'s Victory at {system}", 2 } },
                grand = { { "The Wrath of {who}", 2 }, { "{who}'s Triumph", 2 }, { "{who}'s Night of Fire", 1 } },
                terse = { { "{who}'s Victory", 3 }, { "{who}'s Field", 1 } },
            },
            -- The same, where it was a crime.
            crime = byVoice {
                annals = { { "The {system} Killings", 3 }, { "{who}'s Crime", 2 } },
                grand = { { "The Black Day of {system}", 3 }, { "The Shame of {who}", 2 } },
                terse = { { "{system} Killings", 3 }, { "{who}'s Crime", 1 } },
            },
            -- Won over raiders.
            defence = byVoice {
                annals = { { "{who}'s Stand", 3 }, { "The Clearing of {system}", 2 } },
                grand = { { "{who}'s Stand", 2 }, { "The Deliverance of {system}", 2 } },
                terse = { { "{who}'s Stand", 3 }, { "Clearing of {system}", 1 } },
            },
        },
        -- Good the player did, by what it was.
        honour = {
            built = anyVoice { { "{who}'s Landing", 3 }, { "{who}'s Claim", 2 } },
            saved = anyVoice { { "{who}'s Watch", 3 }, { "The Relief of {site}", 2 } },
            relief = anyVoice { { "{who}'s Gift", 2 }, { "{who}'s Run", 3 } },
            trail = anyVoice { { "{who}'s Find", 3 }, { "{who}'s Trail", 2 } },
        },
        capital = byVoice {
            annals = { { "The Old Capital of {loser}", 3 }, { "The Empty Seat of {loser}", 1 } },
            grand = { { "The Broken Throne of {loser}", 3 }, { "The Silent Halls of {loser}", 2 } },
            terse = { { "Old Capital of {loser}", 3 } },
        },
        fleet = byVoice {
            annals = { { "The Lost Fleet of {loser}", 3 }, { "{defender}'s Fleet", 2 } },
            grand = { { "The Drowned Fleet of {loser}", 2 }, { "{defender}'s Ghosts", 3 } },
            terse = { { "Lost Fleet of {loser}", 2 }, { "{defender}'s Fleet", 2 } },
        },
        cache = byVoice {
            annals = { { "The War Stores of {loser}", 3 }, { "The Hidden Stores of {loser}", 1 } },
            grand = { { "The Last Hope of {loser}", 3 }, { "The Buried Hoard of {loser}", 2 } },
            terse = { { "War Cache of {loser}", 3 } },
        },
        -- The first station of a faction where it rose.
        cradle = byVoice {
            annals = { { "{founder}'s Landing", 3 }, { "{founder} Station", 2 } },
            grand = { { "{founder}'s Hope", 2 }, { "{founder}'s Rest", 2 }, { "Hall of {founder}", 1 } },
            terse = { { "{founder} Station", 3 }, { "Fort {founder}", 1 } },
        },
    },
    -- The ore field nearest to a named battle, for its losing admiral, or its winning one.
    fields = byVoice {
        annals = { { "{defender}'s Field", 4 }, { "{victor}'s Field", 1 } },
        grand = { { "{defender}'s Rest", 2 }, { "{defender}'s Field", 2 }, { "{victor}'s Curse", 1 } },
        terse = { { "{defender}'s Field", 3 }, { "{victor}'s Field", 1 } },
    },

    -- Near a battle of the player's.
    deedFields = byVoice {
        annals = { { "{who}'s Field", 1 } },
        grand = { { "{who}'s Field", 2 }, { "{who}'s Harvest", 1 } },
        terse = { { "{who}'s Field", 1 } },
    },

    -- An admiral's flagship: {family} the admiral's, {word} one of their culture's.
    ships = byVoice {
        annals = { { "{word}", 3 }, { "{family}", 2 }, { "Star of {word}", 1 } },
        grand = { { "Vigilant", 1 }, { "Dauntless", 1 }, { "Steadfast", 1 }, { "Unbowed", 1 },
            { "Resolute", 1 }, { "Undaunted", 1 }, { "Valiant", 1 }, { "Everfaithful", 1 }, { "Defiant", 1 },
            { "Merciful", 1 }, { "Relentless", 1 }, { "Magnanimous", 1 }, { "Indomitable", 1 },
            { "Righteous", 1 }, { "Glorious", 1 }, },
        terse = { { "{word}", 4 }, { "{family}", 1 } },
    },
    -- How often a faction gives its most famous ship's name to the next, once the admirals who flew ships of
    -- that name have at least this fame between them.
    passOn = { type = Rule.Chance, value = 0.5 },
    shipFame = fixed(10),
    -- How many of a faction's most famous names its live lead warships are drawn from.
    shipNames = fixed(3),

    -- How far a battle's signal is heard: its strength halves in `fadeYears` years toward `leastStrength`.
    fadeYears = fixed(300),
    leastStrength = fixed(0.35),

    -- What a battle's site tells after its events, in its losers' words (`Shared/History/LegendTeller`).
    -- {lost} and {theirs} are the ships each side lost, {defender} and {victor} the losers' and the winners'
    -- admiral.
    losses = byVoice {
        annals = { { "Of our ships {lost} were lost here, and {theirs} of theirs.", 2 },
            { "We counted {lost} of our ships lost, and {theirs} of theirs.", 1 } },
        grand = { { "{lost} of our ships burned here, and {theirs} of theirs burned with them.", 2 },
            { "Here {lost} of our ships went into the dark, and they paid for them with {theirs}.", 1 } },
        terse = { { "Lost: {lost} ships. Theirs: {theirs}.", 2 }, { "{lost} ships down, {theirs} of theirs.", 1 } },
    },
    -- The same where one side alone had ships to lose.
    deedLosses = byVoice {
        annals = { { "Of our ships {lost} were lost here.", 1 } },
        grand = { { "{lost} of our ships burned here, and hardly a mark on the one who burned them.", 1 } },
        terse = { { "Lost: {lost} ships.", 1 } },
    },
    -- Who led: the first of these with its words all there.
    command = {
        byVoice {
            annals = { { "{defender} commanded our line, {victor} theirs.", 1 } },
            grand = { { "{defender} stood for us; {victor} came for them.", 1 } },
            terse = { { "Ours under {defender}, theirs under {victor}.", 1 } },
        },
        byVoice {
            annals = { { "{defender} commanded our line.", 1 } },
            grand = { { "{defender} stood for us to the end.", 1 } },
            terse = { { "Under {defender}.", 1 } },
        },
        byVoice {
            annals = { { "{victor} commanded theirs.", 1 } },
            grand = { { "It was {victor} who broke us.", 1 } },
            terse = { { "Theirs under {victor}.", 1 } },
        },
    },
    -- Where the trail goes on, by the kind of the legend it goes on to: {where} is "here" or "at" a system,
    -- {whose} "our" or "their".
    onward = {
        battle = byVoice {
            annals = { { "The war went on {where}.", 1 } },
            grand = { { "And the war was not done with us: it found us again {where}.", 1 } },
            terse = { { "Next fight {where}.", 1 } },
        },
        capital = byVoice {
            annals = { { "What is left of {whose} old capital lies {where}.", 1 } },
            grand = { { "{whose} throne was broken in that war. Its halls lie {where}.", 1 } },
            terse = { { "Old capital, {whose} side: {where}.", 1 } },
        },
        fleet = byVoice {
            annals = { { "What was left of {whose} fleet was last seen {where}.", 1 } },
            grand = { { "{whose} great fleet never came home. It drifts {where}.", 1 } },
            terse = { { "Rest of {whose} fleet: lost {where}.", 1 } },
        },
        cache = byVoice {
            annals = { { "{whose} last stores were hidden {where}.", 1 } },
            grand = { { "What {whose} people could save they hid {where}, for those who come after.", 1 } },
            terse = { { "{whose} stores hidden {where}.", 1 } },
        },
    },

    -- What a trail's end tells after its war's events, by its kind; its words are a name's, {defender} the
    -- losers' admiral with their title and {lost} the ships of a lost fleet.
    found = {
        capital = byVoice {
            annals = { { "From here {loser} was governed, until {winner} came.", 1 } },
            grand = { { "Here stood the throne of {loser}. {winner} put out its lights.", 1 } },
            terse = { { "Seat of {loser}. {winner} took it.", 1 } },
        },
        fleet = byVoice {
            annals = { { "The hulls of {loser}, {lost} ships on the day. {defender} was aboard one of them.", 3 },
                { "The hulls of {loser}, {lost} ships on the day.", 1 } },
            grand = {
                { "This was the great fleet of {loser}: {lost} ships under {defender}. Nobody came for them.", 3 },
                { "This was the great fleet of {loser}: {lost} ships. Nobody came for them.", 1 },
            },
            terse = { { "Fleet of {loser}, {lost} ships, {defender} commanding. All lost.", 3 },
                { "Fleet of {loser}, {lost} ships. All lost.", 1 } },
        },
        cache = byVoice {
            annals = { { "The last stores of {loser}, set down here so that {winner} should not have them.", 1 } },
            grand = { { "Whoever finds this, take it in the name of {loser}. {winner} must never have it.", 1 } },
            terse = { { "Stores of {loser}. Not for {winner}.", 1 } },
        },
    },
    -- The most credits examining a battlefield of the past pays, remembered by name or not.
    battlefieldCredits = fixed(6000),
    -- A trail's end as a signal, or a battle of the running game: how far it is heard, and the credits it holds.
    ends = {
        battle = { strength = fixed(0.8), credits = { type = Rule.Range, min = 2000, max = 6000 } },
        capital = { strength = fixed(0.6), credits = { type = Rule.Range, min = 8000, max = 14000 } },
        fleet = { strength = fixed(0.5), credits = { type = Rule.Range, min = 12000, max = 20000 } },
        cache = { strength = fixed(0.25), credits = { type = Rule.Range, min = 18000, max = 30000 } },
    },

    -- A captain's last entry, by their side and its voice: {us} and {them} the factions, {admiral} their own
    -- side's and {enemy} the other's.
    captain = {
        -- Lost to the player, {who}.
        deed = byVoice {
            annals = {
                { "One ship did this. Let it be written that it was {who}.", 1 },
                { "We counted a single contact. We are out of ships to send at it.", 1 },
                { "Our wing is gone and {who} is turning back for us.", 1 },
            },
            grand = {
                { "One against all of us, and it was enough. Remember the name: {who}.", 1 },
                { "If you find this, remember {us}. Remember that we were many.", 1 },
                { "It comes out of the sun, and one of us goes dark. It comes again.", 1 },
            },
            terse = {
                { "Single hostile. {who}. Wing lost.", 1 },
                { "Can't shake it. Drive hit. Log ends.", 1 },
                { "Last ship of {us} on this side. Turning in.", 1 },
            },
        },
        loser = byVoice {
            annals = {
                { "Our line is open and {them} are through it. We hold what we can.", 1 },
                { "{admiral} has ordered the withdrawal. Our drives are gone, so we cover it.", 1 },
                { "{enemy} has our flank. Let it be written that {us} did not run.", 1 },
                { "Third wave from {them}. Four of us answer the call out of thirty.", 1 },
                { "Reactor failing. The crew is off. I stay to keep {them} busy.", 1 },
            },
            grand = {
                { "Tell them at home that {us} stood here, and that the sky burned for it.", 1 },
                { "{admiral}'s light went out an hour ago. We fight on in that name.", 1 },
                { "So many of {them}. I had not known there were so many stars that move.", 1 },
                { "{enemy} calls on us to yield. We have answered with every gun we have left.", 1 },
                { "If you find this, remember {us}. Remember that we were many.", 1 },
            },
            terse = {
                { "Hull open. {them} closing. Out of rounds.", 1 },
                { "{admiral} says hold. Holding.", 1 },
                { "Lost the wing. Lost the drive. {them} all round.", 1 },
                { "{enemy} won this one. Log ends.", 1 },
                { "Last ship of {us} on this side. Turning in.", 1 },
            },
        },
        winner = byVoice {
            annals = {
                { "The day is ours, but not for this ship. {them} left their mark.", 1 },
                { "{admiral} has the field. We were hit in the first pass and will not see the end.", 1 },
                { "{them} fought better than we were told. Note it for {us}.", 1 },
                { "{enemy}'s guns found us before the line closed. No power, no heat.", 1 },
            },
            grand = {
                { "Victory, they say. We hear {us} sing on the open band as the air runs out.", 1 },
                { "{admiral} will have a statue. We will have this.", 1 },
                { "{them} would not break. I have never seen the like, and shall not again.", 1 },
                { "{enemy} turned on us like a cornered beast. We were the nearest.", 1 },
            },
            terse = {
                { "We won. Not us, this ship. {us}.", 1 },
                { "{them} rammed us. Didn't expect that.", 1 },
                { "{admiral} moved on without us. Right call.", 1 },
                { "{enemy}'s last salvo. Bad luck.", 1 },
            },
        },
    },
}
