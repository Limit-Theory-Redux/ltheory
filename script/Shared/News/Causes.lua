local Goods = require("Shared.History.Civ.MarketProcess").Goods
local Told = require("Shared.Diplomacy.Told")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("Why it happened")

---Why an event of the history happened, for a story about it: the reason the history wrote down
---(`Shared/History/Reasons`) as facts for the sheet, and one sentence that tells it.
local Causes = {}

---@class NewsCause
---@field why string A `Reasons.Why`
---@field X string|nil A system
---@field L string|nil A realm
---@field W string|nil A person
---@field y number|nil Years ago
---@field good string|nil
---@field n number|nil Credits

---An event's reason, as facts; nil for one without.
---@param model CivModel
---@param e CivEvent
---@return NewsCause|nil
function Causes.of(model, e)
    if not e.why then return nil end
    local why, of, cause = e.why, e.whyOf, { why = e.why }
    if why == "lost" or why == "word" or why == "free" or why == "weary" then
        local before = of and model.events[of]
        if not before then return nil end
        cause.y = e.year - before.year
        cause.X = why == "lost" and model.systems[before.place].name or nil
    elseif why == "border" or why == "far" then
        cause.X = of and model.systems[of].name
        if not cause.X then return nil end
    elseif why == "grudge" then
        local f = model.figures[of]
        cause.W = f and f.given .. " " .. f.family
    elseif why == "good" or why == "hunger" or why == "need" or why == "goods" or why == "helped" then
        cause.good = Goods[of] and Goods[of].name
    elseif why == "paid" then
        cause.n = of
    elseif why == "sworn" or why == "joined" or why == "foe" then
        cause.L = of and model.factions[of] and model.factions[of].name
        if not cause.L then return nil end
    elseif why == "oath" then
        cause.y = of and e.year - of
    end
    return cause
end

-- The sentences by event and reason. A reason that the desk tells itself (a good, a side that is beaten) has none.
local CLAUSES = {
    warDeclared = {
        lost = {
            "{A} wants {X} back, which it lost to {B} {:y} ago.",
            "The war is about {X}. {B} took it from {A} {:y} ago.",
        },
        border = {
            "The two share a border at {X}, and that is where the trouble began.",
            "It is a war over a border: the space of the two meets at {X}.",
        },
        grudge = {
            "There is an old score between the two leaders.",
            "The two leaders have been rivals since an earlier war.",
        },
        word = {
            "{B} broke with {A} {:y} ago. That is the reason given.",
            "The quarrel goes back {:y}, to the day {B} broke with {A}.",
        },
        free = {
            "{A} broke with {B} {:y} ago, and fights to stay free.",
            "{A} won its freedom from {B} {:y} ago. Now it fights to keep it.",
        },
    },
    treaty = {
        hunger = {
            "The war had left one side short of {:good}.",
            "One reason for the peace is {:good}: the war had made it scarce.",
        },
        weary = { "After {:y} of war neither side wanted more of it.", "Both sides had grown tired of a war of {:y}." },
        joined = {
            "The two had fought for {L} and against it, and that war is over.",
            "It was the war of {L}, and that one has ended.",
        },
        systems = { "{B} had lost half of the systems it went to war with." },
        ships = { "{B} had lost half of the ships it went to war with." },
    },
    allegiance = {
        levy = { "The levies {B} asked for had become too much.", "{A} was tired of paying levies to {B}." },
        grown = { "{A} had outgrown {B}.", "{A} no longer needs {B}: it has grown too strong." },
        poor = { "The treasury of {A} is empty.", "{A} is out of money, and {B} was no help." },
        stranger = { "The people of {A} never shared the ways of {B}." },
        wars = { "{A} was tired of the wars of {B}.", "It was the wars of {B} that {A} wanted no part of." },
        oath = { "The oath was {:y} old.", "The oath had held for {:y}." },
        quarrel = { "There had been quarrels over their border." },
        strong = { "{C} is the stronger of the two." },
        shelter = { "{A} was looking for shelter, and {B} is strong." },
    },
    schism = {
        far = { "The new realm lies far from {X}, the capital.", "{X}, the capital, is far away." },
        cutOff = { "The people there had been cut off from the rest of the realm." },
    },
    coup = {
        cruel = {
            "The leader who is gone was known as cruel.",
            "Few will miss the leader who is gone: they were known as cruel.",
        },
        broke = { "The realm's treasury is empty." },
        atWar = { "The realm is in the middle of a war." },
    },
    accord = {
        need = {
            "{A} is short of {:good}, and {B} makes it.",
            "Behind it is {:good}: {A} needs it, and {B} has it.",
        },
        goods = { "{B} is to bring {A} {:good} for it.", "The price is {:good}, which {B} has promised to bring." },
        helped = { "{B} had brought {A} {:good} when it was short of it. That was not forgotten." },
        ties = { "The two live off their trade with each other.", "Much of what {A} earns comes from trade with {B}." },
        near = { "The two are neighbours." },
        kept = { "{B} has kept its word before, and that counted.", "{A} says {B} has always kept its word." },
        foe = { "Both of them have the same enemy, {L}.", "What brings them together is {L}." },
        paid = { "{B} paid {:n} credits for it.", "It cost {B} {:n} credits." },
        tired = { "{A} is tired of the war.", "The war had gone on for too long for {A}." },
        beaten = { "{A} has lost much in this war.", "{A} needs the time: its losses are heavy." },
        weaker = { "{B} is far stronger than {A}." },
    },
}
-- The angles that tell the reason in the first sentence.
local TOLD = { broke = true, over = true }

---The sentence that tells why, for `NewsWriter:sentences`; nil when there is none, or when it was told already.
---@param s NewsSheet
---@param w NewsWriter
---@return table|nil
function Causes.clause(s, w)
    local cause = s.cause
    if not cause or TOLD[w.angle] then return nil end
    local list
    if s.event == "warDeclared" and cause.why == "sworn" then
        if cause.L == s.A.name then
            list = { "{B} is sworn to {A}, and {A} means to keep it that way." }
        elseif cause.L == s.B.name then
            list = { "{A} is sworn to {B}, and wants to be free." }
        else
            list = { "{A} is sworn to {L}, and fights at its side.", "{A} does it for {L}, to which it is sworn." }
        end
    else
        list = CLAUSES[s.event] and CLAUSES[s.event][cause.why]
    end
    if not list then return nil end
    return { w:pick("cause" .. s.event .. cause.why, list), x = {
        X = cause.X, L = cause.L, W = cause.W, y = cause.y and Words.years(math.max(1, cause.y)), good = cause.good,
        n = cause.n and Told.number(cause.n),
    } }
end

return Causes
