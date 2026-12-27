local Clauses = require("Shared.News.Clauses")

-- Design: doc/script/news.md ("The text program")

---The desk for what two realms agree on without a war's end: a truce, trade rights, and how such a word is kept or
---broken (`Shared/Diplomacy/Accords`). `A` is the side whose reason it was, or the one that ended it.
---@type table<string, NewsDesk>
local Desks = {}

---@param outcome string
---@return fun(sheet: NewsSheet): boolean
local function came(outcome)
    return function(s) return s.outcome == outcome end
end

Desks.accord = {
    angles = {
        {
            name = "truce",
            worth = 7,
            when = came("truce"),
            head = { "{A-} and {B-} hold their fire", "Truce between {A-} and {B-}", "{A-} and {B-} agree on a truce" },
            lead = {
                "{A} and {B} have agreed on a truce. For two hours nobody shoots.",
                "The guns are silent between {A} and {B}. The two have agreed on a truce of two hours.",
            },
        },
        {
            name = "trade",
            worth = 5,
            when = came("trade"),
            head = { "{A-} and {B-} open their markets", "Trade rights for {A-} and {B-}" },
            lead = {
                "{A} and {B} have given each other trade rights. Their traders pay the home tax instead of double.",
                "From now on, traders of {A} and {B} pay the home tax in each other's markets.",
            },
        },
        {
            name = "truceBroken",
            worth = 8,
            when = came("truce broken"),
            head = { "{A-} breaks truce with {B-}", "{A-} opens fire, truce with {B-} is over" },
            lead = { "{A} has broken its truce with {B}.", "The truce between {A} and {B} is over. {A} broke it." },
        },
        {
            name = "tradeBroken",
            worth = 6,
            when = came("trade broken"),
            head = { "{A-} breaks its word to {B-}", "{A-} walks away from deal with {B-}" },
            lead = {
                "{A} has broken its agreement with {B} on trade, without notice.",
                "{A} had given {B} its word on trade rights. It has broken it.",
            },
        },
        {
            name = "tradeEnded",
            worth = 3,
            when = came("trade ended"),
            head = { "{A-} ends trade rights with {B-}", "No more trade rights for {A-} and {B-}" },
            lead = {
                "{A} has ended its trade rights with {B}, as agreed. Traders of both pay the double tax again.",
            },
        },
        {
            name = "refused",
            worth = 3,
            when = function(s) return s.outcome == "trade refused" or s.outcome == "truce refused" end,
            head = { "{A-} says no to {B-}", "{A-} turns down offer from {B-}" },
            lead = { "{A} has turned down an offer from {B}.", "{B} had made {A} an offer. The answer was no." },
        },
    },
    details = function(s, w)
        local out = {}
        if w.angle == "truceBroken" or w.angle == "tradeBroken" then
            Clauses.add(out, { w:pick("trust", {
                "Other leaders will think twice before they trust {A} again.",
                "Every leader has heard of it by now.",
            }) })
        end
        return out
    end,
    background = function(s, w)
        local out = {}
        Clauses.add(out, Clauses.sizes(s, w))
        return out
    end,
    next = function(s, w)
        if w.angle == "truce" then
            return { { w:pick("after", {
                "When it runs out, the two can make peace or fight on.",
                "Whether it becomes peace is not known.",
            }) } }
        elseif w.angle == "truceBroken" then
            return { { "The fighting goes on." } }
        end
        return nil
    end,
}

return Desks
