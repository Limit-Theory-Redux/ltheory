-- The player's own faction sends no trade convoys (`Shared/Strategy/ConvoyChoice.lua`, `weigh`): a neighbouring system
-- it governs, with cheap goods, must not make its leader wish one, as `Shared/History/Seeder.lua` leaves the player's
-- faction out. Run from the repository root:
--   lua tools/tests/convoy_player_faction.lua
-- Plain Lua: the history's market, order and strategy helpers are stubbed, as they are not needed here.
package.path = "script/?.lua;script/?/__init__.lua;" .. package.path

package.loaded["Shared.History.Civ.MarketProcess"] = { Goods = { { name = "Food" }, { name = "Ore" } } }
package.loaded["Shared.History.Civ.OrderProcess"] = {
    isFreehold = function() return false end,
    lawlessness = function() return 0 end,
}
package.loaded["Shared.History.Civ.StrategyProcess"] = { boldness = function() return 0.5 end }

local ConvoyChoice = require("Shared.Strategy.ConvoyChoice")

local failed = 0
local function check(ok, what, expected, got)
    if ok then
        print("ok - " .. what)
    else
        failed = failed + 1
        print(string.format("FAILED: %s: expected %s, got %s", what, tostring(expected), tostring(got)))
    end
end

-- Two systems: 1 is the live one, held by faction 1; 2 is next to it, held by `neighbour`. Goods cost 10 in 2 and
-- sell for 100 in 1, and 2 has them in stock while 1 uses them: a convoy from 2 to 1 is worth a lot.
local function wishesFrom(neighbour)
    local model = {
        market = { price = { 100, 100, 10, 10 }, stock = { 0, 0, 50, 50 }, used = { 50, 50, 0, 0 } },
        systems = { { owner = 1 }, { owner = 2 } },
        factions = { [1] = { id = 1, name = "Live", alive = true }, [2] = neighbour },
        atWar = function() return false end,
    }
    return ConvoyChoice.wishes(model, 1, { 2 }, {}, { needWeight = 1, least = 0.1 })
end

local other = wishesFrom({ id = 2, name = "Next", alive = true })
check(#other == 1, "a neighbour's faction with cheap goods wishes a convoy", 1, #other)

local own = wishesFrom({ id = 2, name = "Player", alive = true, player = true })
check(#own == 0, "the player's faction, governing the neighbour, wishes no convoy", 0, #own)

print(string.format("ConvoyPlayerFaction: %d checks failed", failed))
os.exit(failed == 0 and 0 or 1)
