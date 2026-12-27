local Clauses = require("Shared.News.Clauses")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("The text program")

---The desks for wars: how they begin, what is taken in them, who falls, and how they end.
---@type table<string, NewsDesk>
local Desks = {}

Desks.warDeclared = {
    own = {
        only = { plain = true, old = true },
        A = { head = { "{A-} goes to war with {B-}", "{A=title} sends {A-} to war with {B-}" } },
        B = { head = { "{A-} attacks {B-}", "{B-} under attack from {A-}" } },
    },
    angles = {
        {
            name = "again",
            worth = 9,
            when = function(s) return s.century >= 3 and { n = Words.ord(s.century), p = Words.years(s.lastPeace or 0) } end,
            head = {
                "{A-} {~declares} {B-} for {:n} time in a century",
                "{A-} and {B-} at war again, {:n} time in a century",
                "{:n} war in a century: {A-} {~declares} {B-}",
            },
            lead = {
                "{A} has {~declared} {B}. It is the {:n} war between the two in a hundred years.",
                "{A} and {B} are at war again, for the {:n} time in a hundred years. {A} made the first move.",
                "The peace between {A} and {B} has failed again. {A} has {~declared} its old enemy, the {:n} war "
                    .. "between them in a hundred years.",
            },
        },
        {
            name = "broke",
            worth = 9.5,
            when = function(s)
                return s.broke and s.broke.first and { y = Words.years(s.broke.years), Z = s.broke.place }
            end,
            head = { "{A-} {~declares} breakaway {B-}", "{:y} after break, {A-} {~declares} {B-}" },
            lead = {
                "{A} has {~declared} {B}, which broke away from it only {:y} ago.",
                "{A} wants its lost systems back: it has {~declared} {B}, which left it {:y} ago.",
            },
        },
        {
            name = "front",
            worth = 8.5,
            when = function(s)
                local o = Clauses.others(s.A.wars, s.B.name)
                return #o >= 1 and { list = Words.list(o), n = Words.ord(#o + 1), O = o[1], m = Words.num(#o) }
            end,
            head = { "{A-} starts {:n} war, now against {B-}", "Already at war, {A-} {~declares} {B-}" },
            lead = {
                "{A} has {~declared} {B}, although it is already fighting {:list}.",
                "{A} now has a {:n} war on its hands: it has {~declared} {B}.",
            },
        },
        {
            name = "over",
            worth = 8,
            when = function(s) return Clauses.good(s.war.over) and { good = Clauses.good(s.war.over) } end,
            head = {
                "{A-} {~declares} {B-} over {:good}",
                "War over {:good}: {A-} against {B-}",
                "Short of {:good}, {A-} {~declares} {B-}",
            },
            lead = {
                "{A} has {~declared} {B} to get hold of {:good} it lacks at home.",
                "A shortage of {:good} has led to war: {A} has {~declared} its neighbour, {B}.",
            },
        },
        {
            name = "peace",
            worth = 7,
            when = function(s)
                return s.lastPeace and s.lastPeace >= 40 and s.lastPeace <= 300 and { y = Words.years(s.lastPeace) }
            end,
            head = { "{:y} of peace end as {A-} {~declares} {B-}", "{A-} {~declares} {B-} after {:y} of peace" },
            lead = {
                "{A} has {~declared} {B}, ending {:y} of peace between them.",
                "After {:y} of peace, {A} and {B} are at war again. {A} made the first move.",
            },
        },
        {
            name = "small",
            worth = 7.5,
            when = function(s)
                return s.A.systems > 0 and s.B.systems >= s.A.systems * 3
                    and { n = Words.num(s.A.systems), m = Words.num(s.B.systems), S = Words.plural(s.A.systems, "system") }
            end,
            head = { "Small {A-} takes on {B-}", "{A-} {~declares} far larger {B-}" },
            lead = { "{A}, which holds just {:n} {:S}, has {~declared} {B}, which holds {:m}." },
        },
        {
            name = "old",
            worth = 5.5,
            when = function(s)
                local l = s.wars[#s.wars - 1]
                return l and { y = tostring(math.floor(l.year)) }
            end,
            head = { "{A-} {~declares} {B-}", "War between {A-} and {B-}" },
            lead = { "{A} has {~declared} {B}. The two last went to war in {:y}." },
        },
        {
            name = "plain",
            worth = 5,
            when = function() return true end,
            head = { "{A-} {~declares} {B-}", "War between {A-} and {B-}", "{B-} at war with {A-}" },
            lead = {
                "{A} has {~declared} {B}. It is the first war between the two.",
                "War has broken out between {A} and {B}, who had never fought before.",
            },
        },
    },
    details = function(s, w)
        local out = {}
        if Clauses.good(s.war.over) and w.angle ~= "over" then
            Clauses.add(out, {
                w:pick("why", {
                    "The war is about {:good}: {A} is short of {:it}, and {B} has plenty.",
                    "Behind it is a shortage. {A} needs {:good}, and {B} has more than it uses.",
                    "At the heart of it is {:good}. {A} does not have enough, {B} does.",
                }),
                x = { good = Clauses.good(s.war.over), it = Clauses.them(s.war.over) },
            })
        end
        Clauses.add(out, Clauses.sizes(s, w))
        for _, h in ipairs(Clauses.helpers(s) or {}) do Clauses.add(out, h) end
        return out
    end,
    quote = function(s, w)
        local out = {}
        local a = Clauses.quote(s, w, s.RA, "attack", w:pick("saidA", { "said {Q,} who leads {A}.", "said {A's} {A=title}, {Q}." }))
        local b = Clauses.quote(s, w, s.RB, "defend", w:pick("saidB", { "said {Q}, {B's} {B=title}.", "said {Q,} who leads {B}." }))
        return Clauses.voices(w, a, b)
    end,
    background = function(s, w)
        local out = {}
        if s.newA and s.RA and not s.RA.dead then
            Clauses.add(out, {
                s.newA == 0 and "{RA} has been in office for less than a year." or "{RA} came to power only {:n} ago.",
                x = { n = Words.years(s.newA) },
            })
        end
        Clauses.add(out, Clauses.leaders(s, w))
        Clauses.add(out, Clauses.before(s, w, true))
        return out
    end,
    other = function(s, w) return Clauses.elsewhere(s, w) end,
    next = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.losses(s, w))
        local o = s.out and s.out[1]
        if o then
            Clauses.add(out, {
                w:pick("out", {
                    "{X}, which is sworn to {Y}, has not joined the war.",
                    "{Y} cannot count on everyone: {X}, sworn to it, stays out of the war.",
                }),
                x = { X = o.name, Y = o.of },
            })
        end
        return out
    end,
}

local TAKEN = {
    own = {
        only = { plain = true, streak = true },
        A = { head = { "Victory at {P}: {K-} beats {B-}", "{A-} victorious at {P}", "{K-} brings {P} under {A-}" } },
        B = { head = { "{P} lost after attack by {A-}", "{A-} seizes {P}", "{K-} overruns {P} for {A-}" } },
    },
    details = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.career(s, w))
        for _, p in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, p) end
        Clauses.add(out, w.angle ~= "back" and w.angle ~= "hands" and Clauses.handed(s, w) or nil)
        return out
    end,
    quote = function(s, w)
        local a = Clauses.quote(s, w, s.K, "victory")
        local b = s.B.alive
            and Clauses.quote(s, w, s.RB, Clauses.lossMoment(s),
                w:pick("saidL", { "said {Q}, {B's} {B=title}.", "said {Q,} who leads {B}." }))
            or nil
        return Clauses.voices(w, a, b)
    end,
    background = function(s, w)
        local out = {}
        local war = s.war
        if war and war.years >= 1 then
            local x = {
                X = war.a,
                Y = war.b,
                y = tostring(war.year),
                over = Clauses.good(war.over) and (" over " .. Clauses.good(war.over)) or "",
            }
            if w.paper.realm ~= war.a and war.lostA >= 1.5 and war.lostB >= 1.5
                and w:pick("join", { "yes", "no" }) == "yes" then
                Clauses.add(out, {
                    who = "{X}",
                    does = w:pick("sinceJ", {
                        "started the war against {Y} in {:y}{:over}",
                        "began this war{:over} in {:y}",
                    }),
                    x = x,
                })
                Clauses.add(out, {
                    who = "{X}",
                    does = "has lost {:nx} ships since then, against {:ny} on the other side",
                    x = { X = war.a, nx = Words.about(war.lostA), ny = Words.about(war.lostB) },
                })
                return out
            end
            Clauses.add(out, {
                w:pick("since", {
                    "The war between {X} and {Y} began in {:y}{:over}.",
                    "{X} started the war against {Y} in {:y}{:over}.",
                }),
                x = x,
            })
        end
        Clauses.add(out, Clauses.losses(s, w))
        return out
    end,
    other = function(s, w) return Clauses.elsewhere(s, w) end,
    next = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.stillWar(s, w))
        return out
    end,
}

local function killed(s)
    local l = Clauses.also(s, "fallen", function(o) return o.outcome == "leader" and o.place == s.P.name end)[1]
    return l and l.who
end

Desks.conquest = Clauses.desk(TAKEN, {
    {
        name = "killed",
        worth = 12,
        when = function(s)
            local k = s.outcome == "capital" and killed(s)
            return k and { D = k }
        end,
        head = { "{B-} leader killed as {A-} {~takes} capital {P}", "{D-} killed, {B-} capital {P} falls to {A-}" },
        lead = {
            "{A} has {~taken} {P}, the capital of {B}, and {D,} who led the realm, was killed.",
            "{D,} the {B=title} of {B}, was killed when {A} took the realm's capital, {P}.",
        },
    },
    {
        name = "end",
        worth = 11,
        when = function(s) return s.outcome == "capital" and #Clauses.also(s, "collapse") > 0 end,
        head = {
            "{B-} falls apart as {A-} {~takes} its capital",
            "{A-} {~takes} {P}, and {B-} is no more",
            "Capital {P} lost: {B-} collapses",
        },
        lead = {
            "{B} has fallen apart after {A} took its capital, {P}.",
            "{A} has {~taken} {P}, the capital of {B}. The realm did not survive the loss.",
        },
    },
    {
        name = "capital",
        worth = 10,
        when = function(s) return s.outcome == "capital" end,
        head = { "{A-} {~takes} {B-} capital {P}", "{B-} loses its capital to {A-}" },
        lead = { "{A} has {~taken} {P}, the capital of {B}." },
    },
    {
        name = "back",
        worth = 9,
        when = function(s)
            local c = s.P.changes
            for i = #c - 1, 1, -1 do
                if c[i].to == s.A.name then return end
                if c[i].from == s.A.name then
                    return s.now - c[i].year <= 150
                        and { y = Words.years(s.now - c[i].year), yy = tostring(math.floor(c[i].year)) }
                end
            end
        end,
        head = { "{A-} wins back {P} after {:y}", "{P} returns to {A-} after {:y}" },
        lead = {
            "{A} has won back {P}, which it lost in {:yy}. The defeated side is {B}.",
            "{:y} after losing it, {A} again controls {P}. It took the system from {B}.",
        },
    },
    {
        name = "hands",
        worth = 8,
        when = function(s)
            local n = 0
            for _, c in ipairs(s.P.changes) do
                if s.now - c.year <= 100 then n = n + 1 end
            end
            return n >= 3 and { n = Words.ord(n) }
        end,
        head = { "{P} conquered for {:n} time in a century", "{A-} {~takes} {P}, its {:n} conquest in a century" },
        lead = {
            "{A} has {~taken} {P} from {B}. It is the {:n} time in a hundred years that the system has been conquered.",
        },
    },
    {
        name = "streak",
        worth = 7,
        when = function(s) return s.K and s.K.wins >= 3 and { n = Words.ord(s.K.wins) } end,
        head = { "{K-} takes {P} in {:n} victory", "{A-} {~takes} {P} from {B-} under {K-}" },
        lead = {
            "{K} of {A} has {~taken} {P} from {B}, the {:n} victory of the admiral's career.",
            "{A} has {~taken} {P} from {B}. For {K}, who led the attack, it is victory number {:n}.",
        },
    },
    {
        name = "plain",
        worth = 6,
        when = function() return true end,
        head = { "{A-} {~takes} {P} from {B-}", "{B-} loses {P} to {A-}", "{P} falls to {A-}" },
        lead = {
            "{A} has {~taken} the system of {P} from {B}. {K} led the attack.",
            "The system of {P} is now in the hands of {A}. {K} took it from {B}.",
        },
    },
})

Desks.seizure = Clauses.desk(TAKEN, {
    {
        name = "many",
        worth = 7,
        when = function(s)
            local n = 1
            for _, o in ipairs(s.also) do
                if o.kind == "seizure" and o.a == s.A.name and o.b == s.B.name then n = n + 1 end
            end
            return n >= 2 and { n = Words.num(n) }
        end,
        head = {
            "{A-} {~drives} {B-} out of {:n} systems in one year",
            "{B-} loses its stations in {:n} systems to {A-}",
        },
        lead = {
            "{A} has {~driven} {B} out of {:n} systems within a year, the latest of them {P}.",
            "{B} has lost its stations in {:n} systems this year, all to {A}.",
        },
    },
    {
        name = "streak",
        worth = 6,
        when = function(s)
            return s.K and s.K.wins >= 4
                and { n = Words.ord(s.K.wins), n2 = Words.num(s.K.wins), y = tostring(math.floor(s.K.firstWin)) }
        end,
        head = { "{:n} victory for {K-} as {B-} loses {P}", "{K-} beats {B-} again, now at {P}" },
        lead = { "{K} of {A} has {~driven} {B} out of {P}. It is the admiral's {:n} victory since {:y}." },
        leadB = { "{B} has lost {P} to {A}. The attack was led by {K}, who has now taken {:n2} places since {:y}." },
        leadA = {
            "{K} has won again: under the admiral's command {A} has driven {B} out of {P}. It is victory number {:n2} since {:y}.",
        },
    },
    {
        name = "first",
        worth = 5.5,
        when = function(s) return s.K and s.K.wins == 1 and s.K.age >= 60 and { a = s.K.age } end,
        head = { "{A-} admiral, {:a}, wins first victory at {P}", "First victory at {:a}: {K-} takes {P}" },
        lead = { "{K,} of {A} has won a first victory, and at a late age: the admiral's ships drove {B} out of {P}." },
    },
    {
        name = "plain",
        worth = 4,
        when = function() return true end,
        head = { "{A-} {~drives} {B-} out of {P}", "{B-} loses its stations at {P} to {A-}" },
        lead = {
            "{A} has {~driven} {B} out of {P} and now runs its stations there. {K} led the attack.",
            "The stations of {B} at {P} are in the hands of {A}, after an attack led by {K}.",
        },
    },
}, {
    other = function(s, w)
        if w.angle == "many" then
            local l = {}
            for _, o in ipairs(s.also) do
                if o.kind == "seizure" and o.a == s.A.name then l[#l + 1] = o.place end
            end
            return {
                {
                    w:pick("many", {
                        "Before that, {A} had taken the stations at {:l}.",
                        "{B} had already lost its stations at {:l}.",
                    }),
                    x = { l = Words.list(Clauses.others(Clauses.uniq(l), s.P.name)) },
                },
            }
        end
        return Clauses.elsewhere(s, w)
    end,
})

Desks.treaty = {
    own = {
        only = { plain = true, long = true },
        A = { head = { "Peace with {B-} after {:n} of war", "War with {B-} is over after {:n}" } },
        B = { head = { "Peace with {A-} after {:n} of war", "War with {A-} is over after {:n}" } },
    },
    angles = {
        {
            name = "terms",
            worth = 7,
            when = function(s) return s.outcome == "terms" and { n = Words.years(s.war.years) } end,
            head = {
                "{B-} gives up, {A-} sets terms of peace",
                "Beaten, {B-} accepts peace on {A-'s} terms",
                "{A-} wins war against {B-}",
            },
            lead = {
                "{B} has asked for peace and accepted the terms of {A}, after {:n} of war.",
                "The war between {A} and {B} is over after {:n}, and {A} set the terms.",
            },
        },
        {
            name = "nothing",
            worth = 7.5,
            when = function(s) return s.war.years >= 2 and #s.war.took == 0 and { n = Words.years(s.war.years) } end,
            head = {
                "{A-} and {B-} end war that moved no border",
                "{:n} of war, nothing gained: {A-} and {B-} make peace",
            },
            lead = { "{A} and {B} have made peace after {:n} of war in which neither took a single system." },
        },
        {
            name = "lopsided",
            worth = 8,
            when = function(s)
                local a, b = Clauses.lostBy(s, s.A.name), Clauses.lostBy(s, s.B.name)
                if math.max(a, b) < 3 or math.min(a, b) * 3 > math.max(a, b) then return end
                return {
                    L = a > b and s.A or s.B,
                    V = a > b and s.B or s.A,
                    k = Words.num(math.max(a, b)),
                    n = Words.years(s.war.years),
                }
            end,
            head = {
                "{L-} makes peace after losing {:k} systems to {V-}",
                "Peace at a high price: {L-} loses {:k} systems to {V-}",
                "{V-} keeps {:k} systems as war with {L-} ends",
            },
            lead = {
                "{L} has made peace with {V}, after a war of {:n} in which it was driven out of {:k} systems.",
                "The war between {V} and {L} is over after {:n}, and {L} has paid for it: it was driven out of {:k} systems.",
            },
        },
        {
            name = "long",
            worth = 6.5,
            when = function(s) return s.war.years >= 5 and { n = Words.years(s.war.years) } end,
            head = { "{A-} and {B-} make peace after {:n} of war", "{:n} of war end for {A-} and {B-}" },
            lead = {
                "{A} and {B} have signed a treaty, ending a war that lasted {:n}.",
                "After {:n} the war between {A} and {B} is over. The two signed a treaty.",
            },
        },
        {
            name = "plain",
            worth = 5,
            when = function(s) return { n = Words.years(s.war.years) } end,
            head = { "{A-} and {B-} sign treaty", "{A-} makes peace with {B-}" },
            lead = { "{A} and {B} have made peace after {:n} of war." },
        },
    },
    details = function(s, w)
        local out, war = {}, s.war
        local by = {}
        for _, t in ipairs(war.took) do
            if t.by == war.a or t.by == war.b then by[t.by] = (by[t.by] or 0) + 1 end
        end
        if w.angle ~= "nothing" and w.angle ~= "lopsided" then
            local na, nb = by[war.a] or 0, by[war.b] or 0
            if na > 0 and nb > 0 then
                Clauses.add(out, {
                    "In the course of it {X} drove the enemy out of {:na} {:sa}, and {Y} did the same in {:nb}.",
                    x = { X = war.a, Y = war.b, na = na, nb = nb, sa = Words.plural(na, "system") },
                })
            elseif na + nb > 0 then
                local win = na > 0 and war.a or war.b
                local places = {}
                for _, t in ipairs(war.took) do
                    if t.by == win then places[#places + 1] = t.place end
                end
                places = Clauses.uniq(places)
                if #places <= 3 then
                    Clauses.add(out, { "{X} took over the enemy's stations at {:l}.", x = { X = win, l = Words.list(places) } })
                else
                    Clauses.add(out, {
                        "{X} drove the enemy out of {:n} systems and lost none itself.",
                        x = { X = win, n = #places },
                    })
                end
            end
        end
        local l = Clauses.losses(s, w)
        if l then
            l[1] = l[1]:gsub(" so far", ""):gsub("So far (.*) are gone", "%1 were lost")
            Clauses.add(out, l)
        end
        return out
    end,
    quote = function(s, w)
        local out = {}
        -- Who came out of it well, and who did not, by the systems each lost.
        local la, lb = Clauses.lostBy(s, s.A.name), Clauses.lostBy(s, s.B.name)
        local function mood(mine, theirs, won)
            if won ~= nil then return won and "peaceWon" or "peaceLost" end
            if mine >= 3 and theirs * 3 <= mine then return "peaceLost" end
            if theirs >= 3 and mine * 3 <= theirs then return "peaceWon" end
            return "peace"
        end
        local terms = s.outcome == "terms"
        Clauses.add(out,
            Clauses.quote(s, w, s.RA, mood(la, lb, terms and true or nil),
                w:pick("saidP", { "said {Q}, {A's} {A=title}.", "said {Q,} who leads {A}." })))
        local lost = nil
        if terms then lost = false end
        Clauses.add(out, Clauses.quote(s, w, s.RB, mood(lb, la, lost),
            w:pick("saidPB", { "said {Q} for {B}.", "said {B's} {B=title}, {Q}." })))
        return out
    end,
    background = function(s, w)
        local out, war = {}, s.war
        Clauses.add(out, {
            w:pick("began", {
                "{X} had started the war in {:y}{:over}.",
                "The war began in {:y}, when {X} attacked{:over}.",
            }),
            x = {
                X = war.a,
                y = tostring(war.year),
                over = Clauses.good(war.over) and (" to get at " .. Clauses.good(war.over)) or "",
            },
        })
        return out
    end,
    next = function(s, w)
        local out = {}
        if s.century >= 3 then
            Clauses.add(out, {
                w:pick("holds3", {
                    "It was the {:n} war between the two in a hundred years.",
                    "They have now made peace {:m} times in a hundred years.",
                }),
                x = { n = Words.ord(s.century), m = Words.num(s.century) },
            })
        elseif s.century == 2 and s.lastPeace and s.lastPeace > 35 then
            Clauses.add(out, {
                w:pick("holds", {
                    "The last peace between them held for {:g}.",
                    "They have made peace before. The last time it held for {:g}.",
                }),
                x = { g = Words.years(s.lastPeace) },
            })
        elseif s.century < 2 then
            Clauses.add(out, { w:pick("holds1", { "It was the only war between the two in a hundred years." }) })
        end
        local more = Clauses.others(s.A.wars, s.B.name)
        if #more > 0 then Clauses.add(out, { "{A} remains at war with {:l}.", x = { l = Words.list(more) } }) end
        return out
    end,
}

Desks.fallen = {
    angles = {
        {
            name = "leader",
            worth = 10,
            when = function(s) return s.outcome == "leader" end,
            head = { "{A-} {A=title} {K-} killed at {P}" },
            lead = { "{K,} the {A=title} of {A}, was killed when {P} fell to {B}." },
        },
        {
            name = "admiral",
            worth = 7.5,
            when = function(s) return s.K.wins >= 2 and { n = Words.num(s.K.wins) } end,
            head = { "{K-}, winner of {:n} battles, killed at {P}", "{A-} loses its admiral {K-} at {P}" },
            lead = {
                "{K} of {A}, who won {:n} battles, has been killed at {P}.",
                "{A} has lost one of its best commanders: {K,} was killed at {P}.",
            },
        },
        {
            name = "plain",
            worth = 5.5,
            when = function() return true end,
            head = { "{A-} admiral {K-} killed at {P}" },
            lead = { "{K,} an admiral of {A}, has been killed in battle at {P}." },
        },
    },
    details = function(s, w)
        local out = {}
        if s.K.wins >= 2 and not s.chapters then
            local l = {}
            for i = #s.K.places, math.max(1, #s.K.places - 3), -1 do l[#l + 1] = s.K.places[i] end
            Clauses.add(out, { "Among the victories were {:l}.", x = { l = Words.list(Clauses.uniq(l)) } })
        end
        for _, p in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, p) end
        return out
    end,
    quote = function(s, w)
        local out = {}
        if s.RA and s.RA.id ~= s.K.id then
            Clauses.add(out, Clauses.quote(s, w, s.RA, "loss", "said {Q}, {A's} {A=title}."))
        end
        return out
    end,
    background = TAKEN.background,
    next = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.stillWar(s, w))
        return out
    end,
}

return Desks
