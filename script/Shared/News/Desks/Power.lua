local Clauses = require("Shared.News.Clauses")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("The text program")

---The desks for who leads a realm: a death and an heir, a coup, a murder.
---@type table<string, NewsDesk>
local Desks = {}

local function reignText(s) return s.reign and s.reign >= 1 and Words.years(s.reign) end

local RULE = {
    details = function(s, w)
        local out, k, f = {}, s.K, s.F
        if s.event == "succession" then
            if k.generation >= 3 then
                Clauses.add(out, {
                    who = "{K,}",
                    does = "is the {:n} member of the family in a row to lead {A}",
                    x = { n = Words.ord(k.generation) },
                })
            elseif not k.wasAdmiral then
                Clauses.add(out, {
                    who = "{K,}",
                    does = k.generation == 2 and "belongs to the same family" or "comes from another family",
                })
            end
            if k.wasAdmiral then Clauses.add(out, { who = "{K}", does = "led the fleet before" }) end
        else
            if k.wasAdmiral then
                if w.angle ~= "admiral" then Clauses.add(out, { "{K,} had commanded the fleet until then." }) end
            else
                Clauses.add(out, { "{K,} is not related to {F}." })
            end
        end
        local o = s.office
        if o and s.reign and s.reign >= 10 then
            local own = {}
            if o.wars >= 1 then
                own[#own + 1] = "started " .. Words.num(o.wars) .. " " .. Words.plural(o.wars, "war")
            end
            if o.won >= 1 then own[#own + 1] = "took " .. Words.num(o.won) .. " " .. Words.plural(o.won, "system") end
            if o.lost >= 1 then
                own[#own + 1] = "lost " .. Words.num(o.lost)
                    .. (o.won >= 1 and "" or " " .. Words.plural(o.lost, "system"))
            end
            if #own > 0 then Clauses.add(out, { "Under {F}, {A} {:l}.", x = { l = Words.list(own) } }) end
            local left = o.left[#o.left]
            if left and s.year - left.year <= 15 then
                Clauses.add(out, {
                    left.year == s.year and "In the same year {L} broke away."
                        or "In {:y} {L} broke away from the realm.",
                    x = { L = left.name, y = tostring(left.year) },
                })
            end
        end
        if w.angle ~= "long" and reignText(s) then
            Clauses.add(out, { "{F} had led the realm for {:n}.", x = { n = reignText(s) } })
        end
        return out
    end,
    quote = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.quote(s, w, s.K, "power"))
        return out
    end,
    background = function(s, w)
        local out = {}
        local fleet, held = s.A.fleet, s.A.systems
        Clauses.add(out, {
            held == 0 and (fleet < 1 and "{A} governs no system of its own and has no fleet."
                    or "{A} governs no system of its own. It has a fleet of {:f} {:F}.")
                or fleet < 1 and "{A} holds {:n} {:S} and has no fleet."
                or "{A} holds {:n} {:S} and has a fleet of {:f} {:F}.",
            x = {
                n = held, S = Words.plural(held, "system"), f = Words.about(fleet),
                F = fleet < 1.5 and fleet >= 1 and "ship" or "ships",
            },
        })
        if #s.A.wars > 0 and w.angle ~= "war" then Clauses.add(out, { "It is at war with {:l}.", x = Clauses.atWar(s) }) end
        if s.A.liege then Clauses.add(out, { "It is sworn to {X}.", x = { X = s.A.liege } }) end
        return out
    end,
    next = function(s, w)
        if w.angle == "war" then
            return {
                {
                    w:pick("inherit", {
                        "Whether the new {A=title} will go on with the war is not known.",
                        "The new {A=title} has not said how the war is to end.",
                    }),
                },
            }
        end
    end,
}

Desks.succession = Clauses.desk(RULE, {
    {
        name = "murder",
        worth = 9,
        when = function(s) return s.oldFate == "assassinated" end,
        head = { "{K-} takes over in {A-} after murder of {F-}" },
        lead = { "{K} is the new {A=title} of {A} after the murder of {F}." },
    },
    {
        name = "war",
        worth = 6,
        when = function(s) return Clauses.atWar(s) end,
        head = {
            "New {A=title} takes over {A-} in the middle of a war",
            "{K-} succeeds {F-} at head of {A-}, and inherits a war",
        },
        lead = { "{K} is the new {A=title} of {A}, and takes office in the middle of a war with {:l}. {F} has died." },
    },
    {
        name = "long",
        worth = 5.5,
        when = function(s) return s.reign and s.reign >= 25 and { n = Words.years(s.reign) } end,
        head = { "{A-} mourns {F-}, leader for {:n}", "{F-} dies after {:n} at head of {A-}" },
        lead = { "{F}, who led {A} for {:n}, has died. {K} takes over." },
    },
    {
        name = "plain",
        worth = 3,
        when = function() return true end,
        head = { "{K-} becomes {A=title} of {A-}", "{A-} has new {A=title}: {K-}" },
        lead = {
            "{K} is the new {A=title} of {A}. {F} has died.",
            "{F}, the {A=title} of {A}, has died. {K} takes over.",
        },
    },
})

Desks.coup = Clauses.desk(RULE,
    {
        {
            name = "war",
            worth = 7.5,
            when = function(s) return Clauses.atWar(s) end,
            head = { "{K-} {~grabs} {A-} in the middle of a war", "Coup in {A-} while its fleet is at war" },
            lead = {
                "{K} has seized power in {A} while the realm is at war with {:l}. {F}, who led it before, is dead.",
            },
        },
        {
            name = "admiral",
            worth = 7,
            when = function(s) return s.K.wasAdmiral end,
            head = { "Admiral {K-} {~grabs} {A-}" },
            lead = { "{K}, until now a commander of the fleet, has seized power in {A} after the death of {F}." },
        },
        {
            name = "plain",
            worth = 5,
            when = function() return true end,
            head = { "{K-} {~grabs} {A-}", "Coup in {A-}: {K-} takes over from {F-}" },
            lead = { "{K} has seized power in {A} after the death of {F}. No heir of the family followed." },
        },
    }, { next = function(s, w) return nil end })

Desks.assassination = {
    angles = {
        {
            name = "war",
            worth = 11,
            when = function() return true end,
            head = { "{A-} {A=title} {K-} murdered", "{K-}, {A=title} of {A-}, murdered; {F-} suspected" },
            lead = {
                "{K,} the {A=title} of {A}, has been murdered. Suspicion falls on {F}, who leads {B}, the realm's enemy in war.",
                "{A} has lost its {A=title}: {K,} was murdered, and many suspect {F} of {B}.",
            },
        },
    },
    details = function(s, w)
        local out = {}
        if reignText(s) then
            Clauses.add(out, { who = "{K}", does = "had led {A} for {:n}", x = { n = reignText(s) } })
        end
        if s.K.wins > 0 then
            Clauses.add(out, {
                who = "{K}",
                does = "was known for {:n} {:b}",
                x = { n = s.K.wins, b = Words.plural(s.K.wins, "victory", "victories") },
            })
        end
        local b = s.suspectedBefore
        if b then
            Clauses.add(out, {
                "{F} was already suspected in {:y}, when {:who} of {X} was murdered.",
                x = { X = b.of, who = b.who, y = tostring(b.year) },
            })
        end
        Clauses.add(out, {
            w:pick("proof", {
                "No proof has been shown.",
                "So far it is a suspicion, and nothing more.",
                "Nobody has shown any proof.",
            }),
        })
        return out
    end,
    background = function(s, w)
        local out, war = {}, s.war
        if war then
            Clauses.add(out, {
                war.years < 1 and "The two realms went to war earlier in the same year{:over}."
                    or "The two realms have been at war since {:y}{:over}.",
                x = { y = tostring(war.year), over = Clauses.good(war.over) and (", over " .. Clauses.good(war.over)) or "" },
            })
            Clauses.add(out, Clauses.losses(s, w))
        end
        return out
    end,
    other = function(s, w)
        local next = Clauses.also(s, "succession")[1] or Clauses.also(s, "coup")[1]
        if next then
            return { { "{N,} has taken over.", x = { N = next.who } }, Clauses.quote(s, w, next.who, "power") }
        end
    end,
    next = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.stillWar(s, w))
        return out
    end,
}

return Desks
