-- Seeding a star system whose factions have ships away with a convoy (`Shared/History/Seeder.lua`, `seed`): the
-- history still counts those ships in the system, and the convoy brings them back, so they must come off the
-- planned ships of their faction, by kind. Run from the repository root:
--   lua tools/tests/seeder_away.lua
-- Plain Lua: the engine's globals are stubbed, and the history's helpers a fake history here does not need.
package.path = "script/?.lua;script/?/__init__.lua;" .. package.path

local mt = {}
mt.__index = function() return setmetatable({}, mt) end
Enums = setmetatable({}, mt)
function DeepClone(t)
    if type(t) ~= "table" then return t end
    local r = {}
    for k, v in pairs(t) do r[k] = DeepClone(v) end
    return r
end
local warnings = {}
Log = setmetatable({ Warn = function(msg) warnings[#warnings + 1] = msg end },
    { __index = function() return function() end end })
function Class(_, init)
    local c = {}
    c.__index = c
    return setmetatable(c, { __call = function(_, ...)
        local self = setmetatable({}, c)
        return (init and init(self, ...)) or self
    end })
end
package.loaded["Shared.History.Ways"] = { isOpen = function() return false end }
package.loaded["Shared.History.Legends"] = { at = function() return {} end }
package.loaded["Shared.History.HomeFleets"] = { split = function() return {} end, worthAt = function() return 0 end }

local Seeder = require("Shared.History.Seeder")

local failed = 0
local function check(ok, what, expected, got)
    if ok then
        print("ok - " .. what)
    else
        failed = failed + 1
        print(string.format("FAILED: %s: expected %s, got %s", what, tostring(expected), tostring(got)))
    end
end

-- A history of two factions holding one system: the first has the bigger fleet.
local factions = {
    [1] = { id = 1, name = "Alpha", alive = true, wars = 0, treasury = 1e6, era = 1, culture = { polity = "Union" } },
    [2] = { id = 2, name = "Beta", alive = true, wars = 0, treasury = 1e6, era = 1, culture = { polity = "Union" } },
}
local system = {
    id = 1, name = "Test", owner = 1, security = 0, piracy = 0, credits = 0, links = {}, colonies = {},
    holdings = { { faction = 1, stations = 3, fleet = 200 }, { faction = 2, stations = 1, fleet = 40 } },
}
local model = {
    year = 100, maxHolders = 3, rates = { stationTax = 10, warAt = 1 }, relations = {},
    systems = { system }, factions = factions,
    pairKey = function(a, b) return a < b and (a .. ":" .. b) or (b .. ":" .. a) end,
    holdingsByFaction = function()
        return { [1] = { { 1, system.holdings[1] } }, [2] = { { 1, system.holdings[2] } } }
    end,
    atWar = function() return false end,
}

local function station(kind)
    return { kind = kind, planet = 1, angleDeg = 0, radii = 3, heightRadii = 1 }
end
local layout = {
    factions = {
        { type = 1, name = "Alpha", seed = 11, stations = { station("Factory"), station("Factory") }, haulers = 6,
            miners = 2, fighters = 4, bigShips = { Freighter = 3 } },
        { type = 2, name = "Beta", seed = 22, stations = { station("Factory") }, haulers = 2, miners = 1, fighters = 2 },
    },
    relations = {}, independents = {},
}

-- What a faction has planned here, by kind: haulers, fighters, big ships of each kind.
local function planned(taken, id)
    for _, t in ipairs(taken.factions) do
        if t.faction.id == id then
            local count = { Hauler = t.haulers or 0, Fighter = t.fighters or 0 }
            for kind, n in pairs(t.bigShips or {}) do count[kind] = (count[kind] or 0) + n end
            return count
        end
    end
    error("faction " .. id .. " is not planned here")
end

local _, base = Seeder.seed(model, layout, 1)
local away = {
    { faction = 1, kind = "Hauler" }, { faction = 1, kind = "Fighter" }, { faction = 1, kind = "Freighter" },
}
local _, after = Seeder.seed(model, layout, 1, away)

local before, now = planned(base, 1), planned(after, 1)
for _, kind in ipairs({ "Hauler", "Fighter", "Freighter" }) do
    local want = (before[kind] or 0) - 1
    check((before[kind] or 0) >= 1 and now[kind] == want,
        string.format("the system takes one %s of faction 1's away off its planned ones", kind),
        want, now[kind] or 0)
end
local other, otherAfter = planned(base, 2), planned(after, 2)
for kind, n in pairs(other) do
    check(otherAfter[kind] == n, string.format("faction 2's planned %s is kept", kind), n, otherAfter[kind] or 0)
end

-- An away ship with no planned counterpart changes nothing, and is logged rather than dropped silently.
local _, unmatched = Seeder.seed(model, layout, 1, { { faction = 2, kind = "Tanker" } })
check(#warnings == 1, "an away ship with no planned counterpart is logged", 1, #warnings)
local unmatchedNow = planned(unmatched, 2)
for kind, n in pairs(other) do
    check(unmatchedNow[kind] == n, string.format("faction 2's planned %s is kept with an unmatched away ship", kind),
        n, unmatchedNow[kind] or 0)
end

-- The ships away stay in the history's count: `taken` lists them by faction, the ones a faction has here or not.
local function awayOf(taken, id)
    for _, t in ipairs(taken.factions) do
        if t.faction.id == id then return t.away end
    end
end
check(#awayOf(base, 1) == 0 and #awayOf(after, 1) == 3, "faction 1's ships away are listed in the seeding",
    3, #awayOf(after, 1))
check(#awayOf(unmatched, 2) == 1, "an unmatched away ship is listed in the seeding too", 1, #awayOf(unmatched, 2))

-- A faction at war whose only fighter is away: the fighter floor must not put a fighter back in its place.
local warring = { factions = { layout.factions[1], { type = 2, name = "Beta", seed = 22, stations = { station("Factory") },
    haulers = 2, miners = 1, fighters = 0 } }, relations = {}, independents = {} }
-- With no fleet spare, a war fleet is not made (it needs the game's definitions), so the floor is what applies.
factions[2].wars, system.holdings[2].fleet = 1, 0
local _, floored = Seeder.seed(model, warring, 1, { { faction = 2, kind = "Fighter" } })
factions[2].wars, system.holdings[2].fleet = 0, 40
local warPlan = planned(floored, 2)
check(warPlan.Fighter == 0, "a faction at war whose only fighter is away has none here", 0, warPlan.Fighter or 0)

print(string.format("SeederAway: %d checks failed", failed))
os.exit(failed == 0 and 0 or 1)
