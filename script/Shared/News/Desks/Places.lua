local Clauses = require("Shared.News.Clauses")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("The text program")

---The desks for places: a plague, raiders who settle, a new colony.
---@type table<string, NewsDesk>
local Desks = {}

Desks.plague = {
    angles = {
        {
            name = "again",
            worth = 5,
            when = function(s)
                local p = s.P.plagues
                local l = p[#p - 1]
                return l and s.now - l <= 60 and { d = Words.people(s.magnitude), y = Words.years(s.now - l) }
            end,
            head = { "Plague returns to {P}, {:d} dead", "Second plague in {:y} hits {P}" },
            lead = { "Plague has killed {:d} people in {P}, {:y} after the last outbreak there." },
        },
        {
            name = "plain",
            worth = 4,
            when = function(s) return { d = Words.people(s.magnitude), of = s.A and ", a system of {A}" or "" } end,
            head = { "Plague kills {:d} in {P}", "{:d} dead as plague strikes {P}" },
            lead = { "A plague has killed {:d} people in {P}{:of}.", "{:d} people have died of plague in {P}{:of}." },
        },
    },
    details = function(s, w)
        local share = s.magnitude / (s.magnitude + s.P.pop)
        local out = {
            {
                w:pick("share", {
                    "That is about one in {:n} of those who lived there.",
                    "About one person in {:n} there has died.",
                }),
                x = { n = Words.num(1 / share) },
            },
        }
        Clauses.add(out, {
            "The system has {:st} {:S}. {:pp} people are left.",
            x = { st = Words.num(s.P.stations), S = Words.plural(s.P.stations, "station"), pp = Words.people(s.P.pop) },
        })
        return out
    end,
    background = function(s, w)
        local out = {}
        if s.A and #s.A.wars > 0 then
            Clauses.add(out, { "{A}, which governs the system, is also at war with {:l}.", x = Clauses.atWar(s) })
        end
        return out
    end,
}

Desks.lawless = {
    angles = {
        {
            name = "plain",
            worth = 5.5,
            when = function(s)
                return {
                    whose = s.A and ", and {A} cannot keep its lanes open" or "",
                    whose2 = s.A and ": pirates raid its lanes, and {A} cannot stop them" or ": pirates raid its lanes",
                }
            end,
            head = { "Pirates gain the upper hand in {P}", "{P} slips out of control" },
            lead = { "Pirates have the upper hand in {P}{:whose}.", "{P} is no longer safe{:whose2}." },
        },
    },
    details = function(s, w)
        local out = {}
        for _, p in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, p) end
        if s.A and #s.A.wars > 0 then Clauses.add(out, { "{A} is at war with {:l}.", x = Clauses.atWar(s) }) end
        return out
    end,
}

Desks.cleared = {
    angles = {
        {
            name = "plain",
            worth = 5,
            when = function(s) return { n = Words.years(tonumber(s.outcome) or 0) } end,
            head = { "{P} is safe again after {:n}", "Pirates driven from {P}" },
            lead = { "The pirates are gone from {P}, {:n} after they took over its lanes." },
        },
    },
    details = function(s, w)
        local out = {}
        if s.A then Clauses.add(out, { "{A} governs the system." }) end
        for _, p in ipairs(Clauses.placeFacts(s, w) or {}) do Clauses.add(out, p) end
        return out
    end,
}

Desks.haven = {
    angles = {
        {
            name = "realm",
            worth = 9,
            when = function(s) return s.outcome == "realm" end,
            head = { "Pirates of {P} declare their own realm" },
            lead = { "The pirates of {P} have founded a realm of their own. They call it {A}." },
        },
        {
            name = "fell",
            worth = 6,
            when = function(s) return s.outcome == "fell" end,
            head = { "Pirate haven at {P} falls" },
            lead = { "The pirate haven at {P} is gone." },
        },
        {
            name = "rose",
            worth = 7,
            when = function() return true end,
            head = { "Pirates settle in {P}" },
            lead = { "Pirates have made {P} their base." },
        },
    },
    details = function(s, w) return Clauses.placeFacts(s, w) end,
}

Desks.colony = {
    angles = {
        {
            name = "world",
            worth = 2,
            when = function(s) return s.outcome == "world" end,
            head = { "{A-} founds colony in {P}" },
            lead = { "{A} has founded a colony on a world of {P}." },
        },
        {
            name = "system",
            worth = 4,
            when = function() return true end,
            head = { "{A-} settles {P}" },
            lead = { "{A} has settled {P}, until now an empty system." },
        },
    },
    details = function(s)
        local held = s.A.systems
        return held > 0 and { { "{A} now holds {:n} {:S}.", x = { n = held, S = Words.plural(held, "system") } } } or nil
    end,
}

return Desks
