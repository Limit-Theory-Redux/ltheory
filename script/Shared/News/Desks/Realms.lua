local Clauses = require("Shared.News.Clauses")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("The text program")

---The desks for realms as a whole: one breaks away, one swears itself to another, one is gone.
---@type table<string, NewsDesk>
local Desks = {}

local function schismLead(s)
    local n = math.floor(math.max(1, s.magnitude - 1) + 0.5)
    return { n = Words.num(n), S = Words.plural(n, "system"), many = n > 1, one = n == 1 }
end

Desks.schism = {
    own = {
        only = { leave = true },
        A = { head = { "{P} is free: {A-} founded" } },
        B = { head = { "Rebels under {K-} take {P} from {B-}", "{P} deserts {B-}" } },
    },
    angles = {
        {
            name = "war",
            worth = 9,
            when = function(s)
                return not s.outcome and #Clauses.others(s.B.wars, s.A.name) > 0
                    and {
                        l = Words.list(Clauses.others(s.B.wars, s.A.name)),
                        n = schismLead(s).n,
                        S = schismLead(s).S,
                        many = schismLead(s).many,
                        one = schismLead(s).one,
                    }
            end,
            head = { "{P} {~breaks} {B-} in the middle of a war", "{B-}, at war, loses {P} to breakaway {A-}" },
            lead = {
                {
                    "{:n} {:S} around {P} have {~broken} {B}, which is at war with {:l}. They call themselves {A}.",
                    key = "many",
                },
                { "{P} has {~broken} {B}, which is at war with {:l}. The new realm calls itself {A}.", key = "one" },
            },
        },
        {
            name = "leave",
            worth = 8,
            when = function(s) return not s.outcome and schismLead(s) end,
            head = {
                "{P} {~breaks} {B-}",
                { "{:n} {:S} leave {B-} and found {A-}", key = "many" },
                { "{P} leaves {B-} and founds {A-}", key = "one" },
            },
            lead = {
                { "{:n} {:S} around {P} have {~broken} {B} and founded a realm of their own, {A}.", key = "many" },
                { "{P} has {~broken} {B} and founded a realm of its own, {A}.", key = "one" },
                {
                    "{B} has lost {P} and its neighbours, {:n} {:S} in all. They now form a new realm, {A}.",
                    key = "many",
                },
                { "{B} has lost {P}. The system now belongs to a new realm, {A}.", key = "one" },
            },
        },
        {
            name = "sworn",
            worth = 7,
            when = function(s) return s.outcome == "sworn" end,
            head = { "{B-} stations at {P} go over to {C-}", "{P} branch leaves {B-} for {C-}" },
            lead = {
                "The people of {B} at {P} have broken with it. They now call themselves {A} and are sworn to {C}, which "
                    .. "governs the system.",
            },
        },
        {
            name = "loyal",
            worth = 4,
            when = function(s) return s.outcome == "loyal" end,
            head = { "{B-} branch at {P} becomes {A-}, but stays loyal" },
            lead = { "The people of {B} at {P} now have a realm of their own, {A}. It stays sworn to {B}." },
        },
        {
            name = "branch",
            worth = 6,
            when = function() return true end,
            head = { "{B-} branch at {P} breaks away as {A-}", "Cut off from home, {P} branch leaves {B-}" },
            lead = {
                "The people of {B} at {P}, cut off from the rest of their realm, have broken away. They call themselves {A}.",
            },
        },
    },
    details = function(s, w)
        local out = {}
        Clauses.add(out, { w:pick("leads", { "{K,} leads the new realm.", "At its head stands {K}." }) })
        if s.B.systems > 0 then
            Clauses.add(out, { "{B} still holds {:n} {:S}.", x = { n = s.B.systems, S = Words.plural(s.B.systems, "system") } })
        end
        for _, p in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, p) end
        return out
    end,
    quote = function(s, w)
        local out = {}
        local a = Clauses.quote(s, w, s.K, "free")
        local b = s.outcome ~= "loyal" and Clauses.quote(s, w, s.RB, "lossOfPeople", "said {Q}, {B's} {B=title}.")
        return Clauses.voices(w, a, b)
    end,
    next = function(s, w)
        if not s.outcome then return { { "Whether {B} will try to take the system back is open." } } end
    end,
}

Desks.allegiance = {
    angles = {
        {
            name = "independent",
            worth = 7.5,
            when = function(s) return (s.outcome == nil or s.outcome == "independent") and { n = s.wars and 1 } end,
            head = { "{A-} {~breaks} {B-}", "{A-} ends its oath to {B-}" },
            lead = {
                "{A} has {~broken} {B}, to which it was sworn.",
                "{A} no longer answers to {B}. It has ended its oath.",
            },
        },
        {
            name = "switched",
            worth = 8,
            when = function(s) return s.outcome == "switched" end,
            head = { "{A-} leaves {B-} for {C-}", "{A-} changes sides, from {B-} to {C-}" },
            lead = { "{A} has left {B} and sworn itself to {C}." },
        },
        {
            name = "defected",
            worth = 9,
            when = function(s) return s.outcome == "defected" end,
            head = { "{A-} deserts {B-} in the middle of a war", "{A-} goes over to the enemy of {B-}" },
            lead = { "{A} has turned against {B}, to which it was sworn, and joined its enemy {C} in the war." },
        },
        {
            name = "absorbed",
            worth = 6.5,
            when = function(s) return s.outcome == "absorbed" end,
            head = { "{A-} swears itself to {B-}", "{A-} gives up its independence to {B-}" },
            lead = { "{A} has sworn itself to {B} and no longer stands alone." },
        },
    },
    details = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.sizes(s, w))
        return out
    end,
    quote = function(s, w)
        local out = {}
        if s.outcome ~= "absorbed" then
            Clauses.add(out, Clauses.quote(s, w, s.RA, "free", "said {Q}, {A's} {A=title}."))
            Clauses.add(out, Clauses.quote(s, w, s.RB, "lossOfPeople", "said {Q}, who leads {B}."))
        end
        return out
    end,
    background = function(s, w)
        local out = {}
        if s.B and #s.B.wars > 0 then
            Clauses.add(out, { "{B} is at war with {:l}.", x = { l = Words.list(s.B.wars) } })
        end
        return out
    end,
}

Desks.charter = {
    angles = {
        {
            name = "cut off",
            worth = 5,
            when = function(s) return s.outcome == "cutOff" end,
            head = { "Wormhole closes behind settlers of {B-}", "Settlers stranded at {P}" },
            lead = { "A wormhole has closed behind settlers of {B}. They are left at {P}, and call themselves {A}." },
        },
        {
            name = "far",
            worth = 4,
            when = function(s) return s.outcome == "far" end,
            head = { "{B-} settles far-off {P}", "{A-} founded at {P}, far from home" },
            lead = { "{B} has settled {P}, far from its other systems. The colony rules itself as {A}, sworn to {B}." },
        },
        {
            name = "plain",
            worth = 3,
            when = function(s) return s.outcome ~= "far" and s.outcome ~= "cutOff" end,
            head = { "{B-} lets {P} govern itself", "{A-} founded at {P}, under {B-}" },
            lead = { "{B} has founded a new realm in its own space: {A}, at {P}. It stays sworn to {B}." },
        },
    },
    details = function(s, w)
        local out = { { "{K,} will lead it." } }
        for _, p in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, p) end
        return out
    end,
    quote = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.quote(s, w, s.K, "power"))
        return out
    end,
}

Desks.collapse = {
    angles = {
        {
            name = "money",
            worth = 9,
            when = function(s)
                return s.outcome ~= "capital"
                    and {
                        n = Words.num(math.max(1, s.magnitude - 1)),
                        S = Words.plural(math.max(1, s.magnitude - 1), "system"),
                        y = Words.years(s.now - s.A.founded),
                    }
            end,
            head = { "Bankrupt {A-} collapses", "Out of money, {A-} falls apart after {:y}" },
            lead = {
                "{A} has collapsed. It could no longer pay for its fleet and its stations.",
                "After {:y}, {A} has ceased to exist. It had run out of money.",
            },
        },
    },
    details = function(s, w)
        local out = {}
        if s.magnitude >= 2 then
            Clauses.add(out, {
                "Its {:n} {:S} now belong to no one.",
                x = { n = Words.num(s.magnitude - 1), S = Words.plural(s.magnitude - 1, "system") },
            })
        end
        Clauses.add(out, { "The realm was founded in {:y}.", x = { y = tostring(math.floor(s.A.founded)) } })
        if s.K then Clauses.add(out, { "Its last {A=title} was {K}." }) end
        return out
    end,
}

Desks.extinction = {
    angles = {
        {
            name = "plain",
            worth = 7,
            when = function(s) return { y = Words.years(s.now - s.A.founded) } end,
            head = { "{A-} is no more", "{A-} loses its last station" },
            lead = { "{A} has lost its last station and no longer exists. It was {:y} old." },
        },
    },
    details = function(s)
        local out, fall = {}, s.fall
        local war = s.war and { X = s.war.a == s.A.name and s.war.b or s.war.a, y = tostring(s.war.year) }
        if fall.place then
            Clauses.add(out, { "The last station was at {:p}, and {X} took it.", x = { p = fall.place, X = fall.by } })
        end
        if war and war.X == fall.by and fall.place then
            Clauses.add(out, { s.war.year == s.year and "The war between the two had begun earlier in the same year."
                or "The war between the two had begun in {:y}.", x = war })
        elseif war then
            Clauses.add(out, { "The war with {X} began in {:y}.", x = war })
        end
        return out
    end,
    background = function(s)
        local out, fall = {}, s.fall
        if fall.from and fall.from ~= s.A.name then Clauses.add(out, { "{A} had once broken away from {X}.", x = { X = fall.from } }) end
        if fall.most > 0 then
            Clauses.add(out, {
                "At its largest, around {:y}, it held {:n} {:S}.",
                x = { y = tostring(fall.year), n = Words.num(fall.most), S = Words.plural(fall.most, "system") },
            })
        elseif not fall.governed then
            Clauses.add(out, { "As far as the records show, it never governed a system of its own." })
        end
        if fall.wars >= 2 then Clauses.add(out, { "It had fought {:n} wars.", x = { n = Words.num(fall.wars) } }) end
        return out
    end,
    next = function(s)
        if not s.K then return nil end
        local led = s.fall.led
        return {
            {
                led and led >= 1 and "Its last {A=title} was {K}, who had led it for {:n}." or "Its last {A=title} was {K}.",
                x = { n = led and Words.years(led) },
            },
        }
    end,
}

Desks.dominance = {
    angles = {
        {
            name = "plain",
            worth = 5,
            when = function() return true end,
            head = { "{P} passes from {B-} to {A-} without a shot" },
            lead = {
                "{A} now governs {P} in place of {B}. No war was fought over it: {A} simply had more stations there.",
            },
        },
    },
    details = function(s, w) return Clauses.placeFacts(s, w) end,
}

---What it means for the player, from where they live: only facts.

return Desks
