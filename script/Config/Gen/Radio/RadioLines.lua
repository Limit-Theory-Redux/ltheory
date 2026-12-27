---What ships and stations say over the radio, by the kind of call (`RadioSystem`).
---
---A line is put together from its kind's `parts`, one entry drawn from each (`RadioVoice`). An entry is a
---text, or a table of the text with who says it: `manner` (a captain's way of speaking, `RadioVoice.manner`)
---and `faction` (`Enums.FactionType`s), and its `weight` (1, or 3 for one with a `manner` or `faction`). A
---`{name}` in a text is filled in; an entry that names something the call has not is left out, and a
---`nameless` one is only for a call to or about one without a name:
---
---  {other}   whom the call is to or about: the station to dock at, the ship that asked, the attacker
---  {cargo}   what the ship's job brings here
---  {pickup}  what it comes to fetch
---  {terms}   what a victor demands: "your cargo", "300 credits", "your ship"
---  {port}    where a marauder that calls falsely for help says it is from (`LureNames`)

local Faction = Enums.FactionType

---@alias RadioChannel "traffic"|"open"|"distress"|"hail" A hail is to the player, wherever they are in the system

---@class RadioCallKind
---@field channel RadioChannel How far it is heard (`Config.game.radio.rangeM`)
---@field priority integer 4 how a raid ended, 3 danger to the player or a call for help, 2 a fight near, 1 traffic
---@field parts (string|table)[][]
---@field given table<string, boolean>|nil The names every call of the kind comes with
---@field calm boolean|nil Whether it waits while a fight is on, whatever its priority
---@field staleS number|nil How long it waits for its turn at most (`Config.game.radio.staleS` by default)

---@type table<string, RadioCallKind>
return {
    -- Traffic: a ship asks a station for a berth, the station answers, and a ship leaves it.
    dockRequest = {
        channel = "traffic", priority = 1,
        parts = {
            {
                "{other},", "{other} control,",
                { "{other} control, good day.", manner = "formal" },
                { "Hey, {other}!", manner = "brash" },
                { "{other}, do you read?", manner = "nervous" },
                { "Greetings, {other}.", faction = { Faction.Kingdom, Faction.TribalUnion } },
            },
            {
                "requesting a berth.", "we'd like to dock.", "permission to dock?",
                { "requesting a berth, {cargo} to unload.", weight = 4 },
                { "coming in with {cargo}.", weight = 4 },
                { "we're here for your {pickup}.", weight = 4 },
                { "requesting permission to dock.", manner = "formal" },
                { "find us a berth, we haven't got all day.", manner = "brash" },
                { "is there a berth free? We'd rather not wait out here.", manner = "nervous" },
                { "our manifest is filed.", faction = { Faction.Corporation, Faction.TradingGuild } },
                { "in the Empire's name, clear us a berth.", faction = { Faction.Empire } },
            },
        },
    },
    dockCleared = {
        channel = "traffic", priority = 1,
        parts = {
            { "{other},", "Copy, {other}.", "{other}, we have you.", { "Copy.", nameless = true } },
            {
                "you are cleared to dock.", "your berth is free. Come on in.", "cleared for approach. Mind your speed.",
                { "you may approach. Welcome.", faction = { Faction.Kingdom, Faction.TribalUnion } },
                { "berth assigned. Docking fees apply.", faction = { Faction.Corporation, Faction.TradingGuild } },
                { "approach approved. Keep to your lane.", faction = { Faction.Empire, Faction.DemocraticUnion } },
            },
        },
    },
    dockWait = {
        channel = "traffic", priority = 1,
        parts = {
            { "{other},", "Copy, {other}.", "Negative, {other}.", { "Negative.", nameless = true } },
            {
                "all berths are taken. Hold outside.", "we're full. You are next in line.",
                "hold your position. We'll call you in.",
            },
        },
    },
    departure = {
        channel = "traffic", priority = 1,
        parts = {
            { "{other},", "{other} control," },
            {
                "we're clear of the dock.", "we're away. Thanks for the berth.", "undocked and on our way.",
                { "departure complete. Good day.", manner = "formal" },
                { "we're out. Don't scratch the next one.", manner = "brash" },
                { "we're clear. Let us know if you see anything out there.", manner = "nervous" },
            },
        },
    },

    -- Fights: a trader, a miner or a station calls for help; a warship tells its side.
    engaged = {
        channel = "open", priority = 2,
        parts = {
            {
                "Contact!", "Taking fire!", "We have hostiles!",
                { "Engaging the {other}.", weight = 3 },
                { "Hostile contact confirmed.", manner = "formal" },
                { "Finally, some action!", manner = "brash" },
                { "They're on us!", manner = "nervous" },
            },
            {
                "Returning fire.", "Weapons hot.", "Moving to engage.",
                { "Requesting backup, just in case.", manner = "nervous" },
                { "Let's dance.", manner = "brash" },
                { "For the crown!", faction = { Faction.Kingdom } },
                { "No quarter!", faction = { Faction.Marauders } },
            },
        },
    },
    attacked = {
        channel = "distress", priority = 3,
        parts = {
            {
                "We're under attack!", "We're taking fire!", "Mayday, mayday!",
                { "This is a distress call.", manner = "formal" },
                { "They're shooting at us!", manner = "nervous" },
                { "Somebody picked the wrong ship!", manner = "brash" },
            },
            {
                "Anyone in range, we need help!", "Requesting assistance!",
                { "It's the {other}!", weight = 2 }, { "The {other} is firing on us!", weight = 2 },
                { "Attacker is the {other}. Requesting assistance.", manner = "formal" },
                { "Please, is anybody out there?", manner = "nervous" },
                { "Come and get us, {other}!", manner = "brash" },
            },
        },
    },
    -- Marauders call their own, not whoever is in range: their base, or a ship of theirs that isn't out to fight.
    pirateHit = {
        channel = "open", priority = 3,
        parts = {
            {
                "They've found us!", "We're being shot at!", "Wake up, all of you!",
                { "All hands, we are under fire.", manner = "formal" },
                { "They know where we are!", manner = "nervous" },
                { "Look who came to die!", manner = "brash" },
            },
            {
                "Don't let them get away!", "To the guns!",
                { "It's the {other}!", weight = 2 }, { "Get the {other} off us!", weight = 2 },
                { "Target is the {other}.", manner = "formal" },
                { "Somebody get them off us!", manner = "nervous" },
                { "You'll be scrap by morning, {other}!", manner = "brash" },
            },
        },
    },
    -- A battle: someone who sees it tells of it.
    battle = {
        channel = "distress", priority = 2,
        parts = {
            {
                "Fleets are fighting near us!", "There's a battle going on out here!",
                { "Reporting a fleet engagement.", manner = "formal" },
                { "They're tearing each other apart out here!", manner = "nervous" },
                { "Now that's a fight!", manner = "brash" },
            },
            {
                "Stay clear if you can.", "Sending our position.",
                { "All traffic, keep your distance.", manner = "formal" },
                { "Anyone who wants in, now's the time.", manner = "brash" },
            },
        },
    },
    -- A raid: a raider closes in, and how it ended for the ship. The end is more urgent than the call, so
    -- the same ship may tell both.
    raided = {
        channel = "distress", priority = 3,
        parts = {
            {
                "A pirate is closing in on us!", "Pirates! They're after our cargo!", "Raider on our tail!",
                { "The {other} is closing in on us!", weight = 2 },
                { "This is a distress call. Raider approaching.", manner = "formal" },
                { "Not today, {other}!", manner = "brash" },
                { "They're coming right at us!", manner = "nervous" },
            },
            {
                "Anyone in range, we need help!", "We can't outrun them!", "Requesting any armed ship nearby!",
                { "We carry no weapons. Requesting an escort.", manner = "formal" },
                { "Please, hurry!", manner = "nervous" },
            },
        },
    },
    saved = {
        channel = "distress", priority = 4,
        parts = {
            {
                "They're running!", "The raider is gone.", "That did it!",
                { "Threat has withdrawn.", manner = "formal" },
                { "That's right, run!", manner = "brash" },
                { "Is it over? It's over.", manner = "nervous" },
            },
            {
                "Thank you, {other}!", "We owe you one, {other}.", "We won't forget this, {other}.",
                { "{other}, you have our gratitude.", manner = "formal" },
                { "Thank you!", nameless = true }, { "We owe you one.", nameless = true },
            },
        },
    },
    robbed = {
        channel = "distress", priority = 4,
        parts = {
            {
                "They took our cargo!", "They got what they came for.", "Part of our cargo is gone!",
                { "Cargo lost to raiders. Crew unharmed.", manner = "formal" },
                { "I'll have their hides for this!", manner = "brash" },
            },
        },
    },
    -- The same, for a building depot that raiders come to rob.
    depotRaided = {
        channel = "distress", priority = 3,
        parts = {
            {
                "Raiders are coming for our stores!", "Pirates closing in on the depot!",
                { "The {other} is closing in on the depot!", weight = 2 },
                { "This is a distress call. Raider approaching the depot.", manner = "formal" },
                { "They want our building goods!", manner = "nervous" },
            },
            {
                "Anyone in range, we need help!", "We have no guns here!", "Requesting any armed ship nearby!",
                { "This depot is unarmed. Requesting assistance.", manner = "formal" },
                { "Please, hurry!", manner = "nervous" },
            },
        },
    },
    depotRobbed = {
        channel = "distress", priority = 4,
        parts = {
            {
                "They emptied our racks!", "They got what they came for.", "Part of our stores is gone!",
                { "Stores lost to raiders. Crew unharmed.", manner = "formal" },
            },
        },
    },
    -- And for a station that raiders hold up.
    stationRaided = {
        channel = "distress", priority = 3,
        parts = {
            {
                "Raiders are lying off our docks!", "Pirates! They want our stores!",
                "Raiders out there, just past our guns!",
                { "This is a distress call. Raiders are holding us up.", manner = "formal" },
                { "They want us to pay. Let them come closer!", manner = "brash" },
            },
            {
                "Anyone in range, we need help!", "All guards, get out there!", "Requesting any armed ship nearby!",
                { "We can't hold out long.", manner = "nervous" },
            },
        },
    },
    stationRobbed = {
        channel = "distress", priority = 4,
        parts = {
            {
                "They have what they came for.", "Part of our stores is gone!",
                { "We gave them the goods. Nobody was hurt.", manner = "formal" },
                { "Next time we have guards out there!", manner = "brash" },
            },
        },
    },
    retreating = {
        channel = "open", priority = 2,
        parts = {
            {
                "We're breaking off!", "Our hull won't take much more!", "Pulling back!",
                { "Disengaging.", manner = "formal" },
                { "We have to get out of here!", manner = "nervous" },
                { "This isn't over, {other}!", manner = "brash" },
            },
            {
                "We need repairs.", "Cover us!", "We'll be back.",
                { "Damage control, report.", manner = "formal" },
                { "Go, go, go!", manner = "nervous" },
            },
        },
    },
    -- A marauder's false call for help (`LureSystem`), in words no honest ship uses: a port on no map, and a
    -- registry that isn't there. Then what the marauders say once the player has come.
    lure = {
        channel = "distress", priority = 3,
        parts = {
            {
                "Any ship, any ship! Our engines are out.", "Help! We're adrift.", "Mayday. Hull breach, no engines.",
                { "This is an automatic distress call.", manner = "formal" },
                { "Hello? Oh, good. We're, ah, in trouble.", manner = "nervous" },
                { "Hey! Broken ship over here!", manner = "brash" },
            },
            {
                { "We're a hauler out of {port}, holds full.", weight = 3 },
                { "Registered at {port}. You can look it up.", weight = 3 },
                { "Last port was {port}. Please hurry.", weight = 3 },
                "Our registry? It's, ah, a hauler's.", "The registry must have burned out. Come close.",
                { "Registry number to follow. Approach at once.", manner = "formal" },
            },
        },
    },
    trap = {
        channel = "open", priority = 3,
        parts = {
            {
                "Took you long enough.", "Nobody ever checks the registry.", "How kind of you to come.",
                { "There is no {port}, friend.", weight = 2 },
                { "Look what came to help!", manner = "brash" },
                { "All ships, close in.", manner = "formal" },
            },
        },
    },
    -- A victor to a ship as good as beaten, and what its captain says to that (`SurrenderSystem`).
    demand = {
        channel = "open", priority = 4,
        parts = {
            {
                "Enough. We want {terms}.", "Hold your fire. Give us {terms}, and you live.",
                { "It's {terms} or your life.", manner = "brash" },
                { "Hand over {terms}. Please. Nobody has to die.", manner = "nervous" },
                { "We demand {terms}. You have a moment to answer.", manner = "formal" },
                { "You're done. Give up.", weight = 0.2 },
            },
        },
    },
    yields = {
        channel = "open", priority = 4,
        parts = {
            {
                "Stop firing! We give up.", "All right. You win.", "Hold fire, we're done.",
                { "Please, no more! Take it!", manner = "nervous" },
                { "Fine. Have it.", manner = "brash" },
                { "We surrender. We are holding our fire.", manner = "formal" },
            },
        },
    },
    refused = {
        channel = "open", priority = 3,
        parts = {
            {
                "No.", "Not today.", "We're not done yet.",
                { "Come and take it!", manner = "brash" },
                { "I can't. I can't do that.", manner = "nervous" },
                { "Your demand is refused.", manner = "formal" },
            },
        },
    },
    -- An attacker to the player's ship
    threat = {
        channel = "open", priority = 3,
        parts = {
            {
                "You picked the wrong part of space.", "Power down and nobody gets hurt.",
                "You had your chance to leave.",
                { "Cut your engines. This is your only warning.", manner = "formal" },
                { "Ha! Easy pickings!", manner = "brash" },
                { "Hands off the controls and open your hold!", faction = { Faction.Marauders } },
                { "You are an enemy of the Empire.", faction = { Faction.Empire } },
            },
        },
    },
}
