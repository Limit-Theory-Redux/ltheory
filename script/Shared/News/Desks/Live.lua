local Clauses = require("Shared.News.Clauses")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("News from the running game")

---The desks for what happens in the running game: battles, raids, shortages, lost convoys, new stations and what
---the player did. Their sheets come from `Sheets.event` (what the game wrote into the history) and `Sheets.live`.
---@type table<string, NewsDesk>
local Desks = {}

-- Ships lost from which on a battle is a costly one, and fights in a year from which on they are counted.
local COSTLY, AGAIN = 20, 3

---Who did it, for the end of a clause: raiders, a realm's ships, or nobody known.
local function by(s) return s.raiders and "raiders" or s.B and "ships of {B}" or "unknown attackers" end

---The war a fight belongs to, or that there is none.
local function warOrNot(s, w)
    if not s.B then return nil end
    local war = s.war
    if not war then return { "The two realms are not at war." } end
    return {
        w:pick("fightWar", {
            "The two have been at war since {:y}{:over}.",
            "The war between them began in {:y}{:over}.",
        }),
        x = {
            y = tostring(math.floor(war.year)),
            over = Clauses.about(war, ", over "),
        },
    }
end

Desks.battle = {
    angles = {
        {
            name = "named",
            worth = 9,
            when = function(s) return s.battle and { N = s.battle, n = Words.about(s.lostA + s.lostB) } end,
            head = {
                "{:N}: {:n} ships lost in {P}",
                "{:n} ships gone in {P}, and the battle has a name",
                "{A-} and {B-} fight {:N}",
            },
            lead = {
                "{A} and {B} have fought a battle in {P} that people already call {:N}. It cost {:n} ships.",
                "{:N} has cost {:n} ships. {A} and {B} fought it in {P}.",
                "They call it {:N}. In {P}, {A} and {B} have lost {:n} ships between them.",
            },
        },
        {
            name = "costly",
            worth = 8,
            when = function(s) return s.lostA + s.lostB >= COSTLY and { n = Words.about(s.lostA + s.lostB) } end,
            head = {
                "{:n} ships lost as {A-} and {B-} fight in {P}",
                "Heavy losses in {P}: {A-} against {B-}",
                "Battle in {P} costs {:n} ships",
            },
            lead = {
                "{A} and {B} have lost {:n} ships between them in {P}.",
                "The fighting in {P} has cost {:n} ships. {A} and {B} are the two sides.",
                "{:n} ships are gone after {A} and {B} fought in {P}.",
            },
        },
        {
            name = "again",
            worth = 6.5,
            when = function(s) return (s.times or 1) >= AGAIN and { t = Words.num(s.times), o = Words.ord(s.times) } end,
            head = {
                "{A-} and {B-} fight in {P} for {:o} time this year",
                "No quiet in {P}: {:t} fights in one year",
            },
            lead = {
                "{A} and {B} have fought in {P} again. It is the {:o} time this year.",
                "There has been another fight in {P}, the {:o} this year. {A} and {B} are the two sides.",
            },
        },
        {
            name = "plain",
            worth = 5,
            when = function() return true end,
            head = { "{A-} and {B-} clash in {P}", "Fighting in {P} between {A-} and {B-}", "{P}: {A-} fights {B-}" },
            lead = {
                "Ships of {A} and {B} have fought in {P}.",
                "There has been fighting in {P} between {A} and {B}.",
                "{A} and {B} have fought in {P}, and ships were lost.",
            },
        },
    },
    details = function(s, w)
        local out = {}
        local a, b = s.lostA, s.lostB
        if a < 0.5 or b < 0.5 then
            local loser, other = a > b and s.A or s.B, a > b and s.B or s.A
            local n = math.max(a, b)
            Clauses.add(out, {
                w:pick("fightOne", {
                    "{X} lost {:n} {:S}, {Y} none.",
                    "All the losses were on one side: {X} lost {:n} {:S}.",
                }),
                x = { X = loser, Y = other, n = Words.about(n), S = Words.plural(n, "ship") },
            })
        else
            Clauses.add(out, {
                w:pick("fightLost", {
                    "{A} lost {:a} {:S}, {B} {:b}.",
                    "The fighting cost {A} {:a} {:S} and {B} {:b}.",
                    "{B} lost {:b} {:T}, {A} {:a}.",
                }),
                x = {
                    a = Words.about(a), b = Words.about(b), S = Words.plural(a, "ship"), T = Words.plural(b, "ship"),
                },
            })
        end
        for _, clause in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, clause) end
        return out
    end,
    background = function(s, w)
        local out = {}
        Clauses.add(out, warOrNot(s, w))
        Clauses.add(out, s.war and Clauses.losses(s, w) or nil)
        return out
    end,
    other = Clauses.elsewhere,
    next = function(s, w) return { Clauses.stillWar(s, w) } end,
}

Desks.strike = {
    angles = {
        {
            name = "plain",
            worth = 8,
            when = function(s)
                local one = s.ships == 1
                return {
                    n = Words.num(s.ships), T = s.station, S = one and "warship" or "warships",
                    attack = one and "attacks" or "attack", are = one and "is" or "are", have = one and "has" or "have",
                }
            end,
            head = {
                "{:n} {A-} {:S} {:attack} {:T}",
                "{:T} under attack from {A-}",
                "{A-} strikes {:T} in {P}",
                "Battle at {:T} in {P}",
            },
            lead = {
                "{:n} {:S} of {A} {:are} attacking {:T} in {P}.",
                "{A} has sent {:n} {:S} against {:T} in {P}.",
                "{:T} in {P} is under fire from {:n} {:S} of {A}.",
                "Fighting has broken out at {:T} in {P}, where {:n} {:S} of {A} {:have} arrived.",
            },
        },
    },
    details = function(s) return s.B and { { "The station belongs to {B}." } } or nil end,
    quote = function(s, w)
        local out = {}
        if s.B then
            Clauses.add(out, Clauses.quote(s, w, s.RB, "defend", "said {Q}, {B's} {B=title}."))
            if not w.side then
                Clauses.add(out, Clauses.quote(s, w, s.RA, "attack", "said {Q,} who leads {A}."))
            end
        end
        return out
    end,
    background = function(s, w)
        local out = {}
        Clauses.add(out, warOrNot(s, w))
        Clauses.add(out, s.war and Clauses.losses(s, w) or nil)
        return out
    end,
}

Desks.stationLost = {
    angles = {
        {
            name = "many",
            worth = 9,
            when = function(s) return (s.magnitude or 1) >= 2 and { n = Words.num(s.magnitude) } end,
            head = { "{A-} loses {:n} stations in {P}", "{:n} stations destroyed in {P}" },
            lead = {
                "{A} has lost {:n} stations in {P} this year.",
                "{:n} stations of {A} have been destroyed in {P} within a year.",
            },
        },
        {
            name = "plain",
            worth = 8,
            when = function() return true end,
            head = { "{A-} station destroyed in {P}", "{A-} loses a station in {P}", "Station destroyed in {P}" },
            lead = {
                "A station of {A} has been destroyed in {P}.",
                "{A} has lost a station in {P}.",
                "In {P} a station has been destroyed. It belonged to {A}.",
            },
        },
    },
    details = function(s, w)
        local out = {}
        Clauses.add(out, s.B and {
            w:pick("stationBy", { "Ships of {B} destroyed it.", "It was {B} that attacked." }),
        } or { "Nobody has said who did it." })
        for _, clause in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, clause) end
        return out
    end,
    quote = function(s, w) return { Clauses.quote(s, w, s.RA, "hit", "said {Q}, {A's} {A=title}.") } end,
    background = function(s, w) return { warOrNot(s, w) } end,
}

---The place of a deed, and what it is called since.
---@param s NewsSheet
---@param w NewsWriter
---@return table[]
local function deedFacts(s, w)
    local out = {}
    for _, clause in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, clause) end
    Clauses.add(out, s.named and { "People there speak of {:N}.", x = { N = s.named } })
    return out
end

Desks.deed = {
    angles = {
        {
            name = "station",
            worth = 8,
            when = function(s) return s.outcome == "station" and { w = s.who or "an unknown pilot" } end,
            head = { "{A-} station in {P} destroyed by single pilot", "One pilot against {A-}: station in {P} is gone" },
            lead = {
                "A station of {A} in {P} has been destroyed. The attack was led by {:w}.",
                "{A} has lost a station in {P} to {:w}.",
            },
        },
        {
            name = "built",
            worth = 5,
            when = function(s) return s.outcome == "built" and { w = s.who or "an independent owner" } end,
            head = { "New station in {P} belongs to no realm", "{P} gets a new independent station" },
            lead = {
                "{P} has a new station. It belongs to {:w}.",
                "A new station is open in {P}. Its owner is {:w}.",
            },
        },
        {
            name = "lost",
            worth = 6,
            when = function(s) return s.outcome == "lost" and { w = s.who or "an independent owner" } end,
            head = { "Independent station destroyed in {P}" },
            lead = { "A station in {P} has been destroyed. It belonged to {:w}." },
        },
        {
            name = "raiders",
            worth = 7,
            when = function(s)
                return s.outcome == "raiders" and { n = Words.num(s.magnitude), w = s.who or "a pilot nobody knows" }
            end,
            head = {
                "Raiders beaten back in {P}", "{:n} ships lost in fight with raiders in {P}",
                "Single pilot stands up to raiders in {P}",
            },
            lead = {
                "Raiders have been beaten back in {P}, with {:n} ships lost. In the thick of it was {:w}.",
                "{:n} ships were lost in {P} in a fight with raiders. {:w} was there from the start.",
            },
        },
        {
            name = "fight",
            worth = 7,
            when = function(s)
                return s.outcome == "fight" and { n = Words.num(s.magnitude), w = s.who or "a pilot nobody knows" }
            end,
            head = { "{:n} ships lost in {P}", "Heavy fighting in {P}, and an outsider in it" },
            lead = {
                "{:n} ships have been lost in a fight in {P}. One of those who fought was {:w}.",
                "A fight in {P} has cost {:n} ships. Among those who fought was {:w}.",
            },
        },
        {
            name = "ships",
            worth = 6,
            when = function(s)
                if s.outcome then return nil end
                local n = math.floor((s.magnitude or 1) + 0.5)
                return { n = Words.num(n), S = Words.plural(n, "ship"), w = s.who or "a pilot nobody knows" }
            end,
            head = {
                "Lone pilot destroys {:n} {A-} {:S} in {P}",
                "{A-} loses {:n} {:S} to a single pilot",
                "One pilot against {A-} in {P}",
            },
            lead = {
                "{A} has lost {:n} {:S} in {P} to {:w}.",
                "{:n} {:S} of {A} have been shot down in {P}. The pilot was {:w}.",
                "In {P}, {:w} has destroyed {:n} {:S} of {A}.",
            },
        },
    },
    details = deedFacts,
}

---What a pilot did for a place.
local function good(outcome, T)
    return function(s)
        return s.outcome == outcome
            and { T = s.station or T, g = s.good or "goods", w = s.who or "a pilot nobody knows" }
    end
end

Desks.goodDeed = {
    angles = {
        {
            name = "saved",
            worth = 7,
            when = good("saved", "a station"),
            head = { "Raid on {:T} fails", "Raiders driven off {:T}", "Help came in time for {:T}" },
            lead = {
                "Raiders have been driven off {:T} in {P}. The station has {:w} to thank for it.",
                "A raid on {:T} in {P} has failed. {:w} drove the raiders off.",
            },
        },
        {
            name = "relief",
            worth = 6,
            when = good("relief", "a station"),
            head = { "{:T} has {:g} again", "Delivery ends shortage at {:T}" },
            lead = {
                "{:T} in {P} has enough {:g} again. Most of it was brought by {:w}.",
                "The shortage of {:g} at {:T} in {P} is over. The deliveries came from {:w}.",
            },
        },
        {
            name = "trail",
            worth = 6,
            when = good("trail", "an old site"),
            head = { "Old trail followed to its end in {P}", "Remains of an old war found in {P}" },
            lead = {
                "An old trail has been followed to its end in {P}. The finder is {:w}.",
                "What an old war left in {P} has been found. The finder is {:w}.",
            },
        },
    },
    details = deedFacts,
}

---What is known of why a station runs short, as an angle's words.
local function cause(kind)
    return function(s)
        return s.cause == kind and {
            T = s.station, g = s.good, by = by(s), L = s.lost, from = s.from or "another system",
        } or nil
    end
end

Desks.shortage = {
    angles = {
        {
            name = "ship",
            worth = 7,
            when = cause("ship"),
            head = {
                "{:T} runs short of {:g} after attack on its hauler",
                "Hauler destroyed, {:T} almost out of {:g}",
                "Attack on hauler leaves {:T} without {:g}",
                "{:T} waits for {:g} after loss of a hauler",
            },
            lead = {
                "{:T} in {P} is almost out of {:g}, after {:by} destroyed the hauler that was bringing more.",
                "The loss of a single hauler has left {:T} in {P} almost without {:g}.",
                "{:T} in {P} has hardly any {:g} left. The hauler that was bringing more has been destroyed.",
                "An attack on a hauler has cut off {:T} in {P} from its {:g}.",
            },
        },
        {
            name = "convoy",
            worth = 7.5,
            when = cause("convoy"),
            head = {
                "Lost convoy leaves {:T} without {:g}",
                "{:T} runs short of {:g} after loss of a convoy",
                "The {:g} never arrived: {:T} is almost out",
            },
            lead = {
                "{:T} in {P} is almost out of {:g}. The convoy that was bringing more was destroyed by {:by}.",
                "A convoy that {:by} destroyed never reached {:T} in {P}, and now the station has hardly any {:g} left.",
                "The convoy with {:g} for {:T} in {P} was destroyed by {:by}. The station's stores are nearly empty.",
            },
        },
        {
            name = "raid",
            worth = 7,
            when = cause("raid"),
            head = {
                "Robbed: {:T} almost out of {:g}",
                "{:T} runs short of {:g} after raid",
                "Raiders leave {:T} without {:g}",
            },
            lead = {
                "Raiders have robbed {:T} in {P}, and now it is almost out of {:g}.",
                "{:T} in {P} has hardly any {:g} left. Raiders have robbed its stores.",
                "After a raid on its stores, {:T} in {P} is running out of {:g}.",
            },
        },
        {
            name = "station",
            worth = 7,
            when = cause("station"),
            head = {
                "{:T} runs short of {:g} after loss of {:L}",
                "{:L} is gone, and {:T} feels it",
                "No more {:g} from {:L}: {:T} runs short",
            },
            lead = {
                "{:T} in {P} is almost out of {:g}, since {:L}, which made {:g}, was destroyed.",
                "The destruction of {:L} has left {:T} in {P} without {:g}.",
                "{:L} made {:g}. Since it was destroyed, {:T} in {P} has hardly any left.",
            },
        },
        {
            name = "plain",
            worth = 4,
            when = function(s) return { T = s.station, g = s.good } end,
            head = {
                "{:g} running out at {:T}",
                "{:T} short of {:g}",
                "Stores of {:g} nearly empty at {:T}",
                "{:T} in {P} needs {:g}",
            },
            lead = {
                "{:T} in {P} is almost out of {:g}. The cause is not known.",
                "Stores of {:g} at {:T} in {P} are nearly empty. Nobody has said why.",
                "{:T} in {P} has hardly any {:g} left. The cause is not known.",
                "{:T} in {P} is running out of {:g}, and it is not clear why.",
            },
        },
    },
    details = function(s, w)
        local out = {}
        if s.cause == "ship" then
            Clauses.add(out, {
                w:pick("route", {
                    "{:L} was on its way from {:from} when it was attacked.",
                    "The hauler, {:L}, had come from {:from}.",
                    "{:L} was caught on its way from {:from}.",
                }),
            })
        end
        if s.uses then
            Clauses.add(out, {
                w:pick("uses", {
                    "The station needs {:g} to make {:u}.",
                    "Without {:g} the station cannot make {:u}.",
                    "The station makes {:u} from {:g}.",
                }),
                x = { u = s.uses },
            })
        end
        return out
    end,
    background = function(s, w)
        if not s.A then return nil end
        return { { w:pick("stationOf", { "The station belongs to {A}.", "It is a station of {A}." }) } }
    end,
}

Desks.shortageOver = {
    angles = {
        {
            name = "plain",
            worth = 4,
            when = function(s) return { T = s.station, g = s.good, t = s.lasted } end,
            head = {
                "{:T} has {:g} again",
                "{:T} no longer short of {:g}",
                "End of shortage at {:T}",
            },
            lead = {
                "{:T} in {P} has enough {:g} again. The shortage lasted {:t}.",
                "After {:t} the shortage of {:g} at {:T} in {P} is over.",
                "New supplies of {:g} have reached {:T} in {P}, {:t} after its stores ran low.",
            },
        },
    },
}

Desks.convoy = {
    angles = {
        {
            name = "lost",
            worth = 7.5,
            when = function(s) return s.outcome == "lost" and { by = by(s), c = s.cargo } end,
            head = {
                "{A-} convoy destroyed on its way to {:to}",
                "Convoy for {:to} never arrived",
                "{A-} loses a whole convoy",
            },
            lead = {
                "A convoy of {A} has been destroyed by {:by} on its way from {:start} to {:to}.",
                "The convoy that {A} sent from {:start} to {:to} will not arrive. It was destroyed by {:by}.",
                "{A} has lost a convoy between {:start} and {:to}. It was destroyed by {:by}.",
            },
        },
        {
            name = "broken",
            worth = 5.5,
            when = function(s) return s.outcome == "broken" and { c = s.cargo } end,
            head = { "{A-} convoy to {:to} breaks up", "Convoy to {:to} gives up" },
            lead = {
                "A convoy of {A} from {:start} to {:to} has given up its journey after losing ships.",
                "{A} has called off a convoy between {:start} and {:to} after it lost ships.",
            },
        },
    },
    details = function(s, w)
        local out = {}
        if s.cargo then
            Clauses.add(out, {
                w:pick("cargo", { "It was carrying {:c}.", "It had {:c} on board.", "Its cargo was {:c}." }),
                x = { c = s.cargo },
            })
        end
        if s.ships and s.ships > 0 then
            Clauses.add(out, {
                w:pick("convoyShips", { "{:n} {:S} were lost.", "The attack cost {:n} {:S}." }),
                x = { n = Words.num(s.ships), S = Words.plural(s.ships, "ship") },
            })
            if s.ships == 1 then out[#out] = { "One ship was lost." } end
        end
        return out
    end,
    background = function(s, w) return not s.raiders and { warOrNot(s, w) } or nil end,
}

Desks.shipLost = {
    angles = {
        {
            name = "plain",
            worth = 6,
            when = function(s) return { L = s.ship } end,
            head = { "{:L} lost in {P}", "Your ship {:L} is gone", "{:L} does not answer any more" },
            lead = {
                "Your ship {:L} has been lost in {P}.",
                "{:L}, one of your ships, was lost in {P}.",
                "Contact with your ship {:L} broke off in {P}. It is lost.",
            },
        },
    },
}

Desks.robbery = {
    angles = {
        {
            name = "station",
            worth = 6,
            when = function(s) return s.station and { T = s.station, c = s.cargo or "goods" } end,
            head = { "Raiders rob {:T}", "{:T} in {P} robbed", "Raiders take {:c} from {:T}" },
            lead = {
                "Raiders have robbed {:T} in {P}. They took {:c}.",
                "{:T} in {P} has been robbed. The raiders got away with {:c}.",
                "Raiders held up {:T} in {P} and left with {:c}.",
            },
        },
        {
            name = "ship",
            worth = 4.5,
            when = function(s) return s.ship and s.cargo and { L = s.ship, c = s.cargo } end,
            head = { "Raiders rob hauler in {P}", "{:L} robbed in {P}", "Hauler loses its {:c} to raiders in {P}" },
            lead = {
                "Raiders have robbed {:L} in {P}. The hauler had to give up its {:c}.",
                "{:L} has been robbed in {P}. The raiders took its {:c}.",
                "{:L} has lost its {:c} to raiders in {P}.",
            },
        },
    },
    details = function(s) return s.A and s.station and { { "The station belongs to {A}." } } or nil end,
}

Desks.built = {
    angles = {
        {
            name = "plain",
            worth = 3,
            when = function(s) return s.A and { T = s.station } end,
            head = {
                "New station opens in {P}: {:T}",
                "{A-} opens {:T} in {P}",
                "{:T} starts work in {P}",
                "{P} gets a new station",
            },
            lead = {
                "{A} has opened {:T} in {P}.",
                "{:T} in {P} is finished. It belongs to {A}.",
                "A new station, {:T}, is open in {P}. {A} built it.",
                "{P} has a new station: {A} has opened {:T}.",
            },
        },
    },
    details = function(s, w) return Clauses.placeFacts(s, w) end,
}

return Desks
