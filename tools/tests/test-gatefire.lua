--[[----------------------------------------------------------------------------
  test-gatefire: what gates burn (Modules.Navigation.Managers.Gatefire): the
  tanks and their states, ships passing, queues, the Vesperate buying from
  the stations' shelves, and the galaxy off-screen with remnant and without.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-gatefire%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
local env = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })
require("Shared.Definitions.ProductionDefs")

local Economy = require("Modules.Economy.Components")
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local Items = require("Shared.Registries.Items")
local RemnantOps = require("Modules.Economy.Managers.RemnantOps")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        io.stderr:write("  FAIL  " .. msg .. "\n")
    end
end

local cfg = Config.game.gatefire
local fire = Gatefire.itemId()
local refinedDef = Items:getByName("Refined Remnant")
assert(refinedDef)
local refined = refinedDef.id
local galaxy = GalaxyGenerator:generate(707, { position = Position(0, 0, 0), name = "GateHome" },
    ScaleConfig.universe, Config.game.galaxy)
for i, system in ipairs(galaxy.systems) do system.hostility = i % 4 end

---@param units number
---@return number
local function near(units) return math.floor(units * 1000 + 0.5) end

print("1. Tanks")
GalaxyEconomy:reset()
local gates = Gatefire.gatesOf(galaxy, 1)
local dest = gates[1]
local back = false
for _, id in ipairs(Gatefire.gatesOf(galaxy, dest)) do back = back or id == 1 end
check(#gates == #galaxy.systems[1].links and back, "a gate for each link, on both sides")
check(Gatefire.fuel(1, dest) >= cfg.tank * 0.5 and Gatefire.state(1, dest) == "bright", "a new game's gates are bright")
Gatefire.set(1, dest, cfg.tank * cfg.guttering - 1)
check(Gatefire.state(1, dest) == "guttering" and Gatefire.traffic(galaxy, 1) == 1, "low on fuel it gutters, and freight still moves")
Gatefire.set(1, dest, 0)
check(Gatefire.state(1, dest) == "ember", "empty, it is down to its embers")
check(near(Gatefire.traffic(galaxy, 1)) == near((#gates - 1 + cfg.emberTraffic) / #gates), "which lets a quarter of its freight through")
check(Gatefire.state(dest, 1) == "bright", "the other side has a tank of its own")

print("2. Ships")
Gatefire.set(1, dest, 50)
Gatefire.passage(1, dest, "S")
local small = 50 - Gatefire.fuel(1, dest)
Gatefire.set(1, dest, 50)
Gatefire.passage(1, dest, "C")
check(near(small) == near(cfg.perPassage.S) and near(50 - Gatefire.fuel(1, dest)) == near(cfg.perPassage.C),
    "each passage burns fuel, a capital's far more")
Gatefire.set(1, dest, 0)
Gatefire.passage(1, dest, "L")
check(Gatefire.fuel(1, dest) == 0, "never less than nothing")
check(Gatefire.queueFor(1, dest, "L") == cfg.queue and Gatefire.queueFor(1, dest, "M") == 0,
    "large ships queue at an ember gate, smaller ones don't")
Gatefire.set(1, dest, cfg.tank)
check(Gatefire.queueFor(1, dest, "L") == 0, "and nobody queues at a bright one")

print("2b. Tolls, refusals and routes")
check(Gatefire.toll(1, dest, "S") == 0 and Gatefire.toll(1, dest, "M") == cfg.toll.M
    and Gatefire.toll(1, dest, "C") == cfg.toll.C, "a bright gate asks by hull size, small ships nothing")
Gatefire.set(1, dest, 1)
check(Gatefire.toll(1, dest, "L") == cfg.toll.L * 2 and Gatefire.toll(1, dest, "S") == 0, "tolls double as it gutters")
check(Gatefire.toll(1, dest, "C") == nil, "and it refuses capital ships")
check(Gatefire.linkState(galaxy.links[1]) ~= nil, "a link has a state for the map")
do
    -- A small ring: 1-2 direct, 1-3-2 the long way round
    ---@param a integer
    ---@param b integer
    ---@param id integer
    ---@param distance number
    ---@return GalaxyLink
    local function link(id, a, b, distance)
        ---@type GalaxyLink
        local made = { id = id, a = a, b = b, distance = distance, inTree = true }
        return made
    end
    local ring = GalaxyGenerator:generate(11, { position = Position(0, 0, 0), name = "Ring" },
        ScaleConfig.universe, Config.game.galaxy)
    ring.links = { link(1, 1, 2, 1), link(2, 1, 3, 1), link(3, 3, 2, 1) }
    for i, system in ipairs(ring.systems) do
        system.links = ({ { 1, 2 }, { 1, 3 }, { 2, 3 } })[i] or {}
    end
    Gatefire.set(1, 2, 1)
    Gatefire.set(1, 3, 100)
    Gatefire.set(3, 2, 100)
    local nimble, big = Gatefire.route(ring, 1, 2, "S"), Gatefire.route(ring, 1, 2, "C")
    assert(nimble)
    assert(big)
    check(#nimble == 1 and #big == 2 and big[1] == 3, "a capital is routed round a low gate, a small ship through it")
    local tolls, refusedAt = Gatefire.routeTolls(1, big, "C")
    check(tolls == cfg.toll.C * 2 and refusedAt == nil, "the route's tolls add up")
    Gatefire.set(1, 3, 1)
    local stuck = Gatefire.route(ring, 1, 2, "C")
    assert(stuck)
    local _, at = Gatefire.routeTolls(1, stuck, "C")
    check(#stuck == 1 and at == 1, "with every way low it gets the shortest, and is told where it stops")

    local PlayerArmy = require("Modules.NPC.PlayerArmy")
    PlayerArmy:reset()
    local fleet = PlayerArmy:createFleet("Test", 1)
    assert(fleet)
    ---@param size string
    ---@return ArmyShip
    local function ship(size)
        return { id = 1, name = "Test", classKey = "S", sizeClass = size, power = 1, hp = 1, maxHp = 1, upkeep = 0,
            archetype = size }
    end
    ---@type boolean[]
    local held = {}
    ---@type { galaxy: Galaxy }
    local stub = { galaxy = ring }
    local game = stub --[[@as Meridian]]
    for i, size in ipairs({ "capital", "small" }) do
        fleet.ships, fleet.route, fleet.legProgress, fleet.systemId, fleet.order = { ship(size) }, { 2 }, 0, 1, "patrol"
        PlayerArmy:update(game, PlayerArmy.JUMP_TIME * 0.5)
        held[i] = fleet.legProgress == 0
    end
    check(held[1] and not held[2], "a fleet with a capital waits at a low gate, one without goes on")
    PlayerArmy:reset()
end

print("3. The Vesperate buys")
for i, id in ipairs(gates) do Gatefire.set(1, id, i == 1 and 10 or 60) end
local shelf = 40
local bought = Gatefire.step(galaxy, 1, 1, 0, function(units)
    local got = math.min(shelf, units)
    shelf = shelf - got
    return got
end)
check(bought == 40 and near(Gatefire.fuel(1, gates[1])) == near(50 - cfg.burnPerHour), "the emptiest gate is filled first")
for _, id in ipairs(gates) do Gatefire.set(1, id, 10) end
local most = Gatefire.step(galaxy, 1, 0.5, 0, function(units) return units end)
check(near(most) == near(cfg.fillPerHour * 0.5 * #gates), "and filling a tank takes time, whatever is on the shelves")
Gatefire.set(1, gates[1], 60)
Gatefire.step(galaxy, 1, 2, 0, function() return 0 end)
check(near(Gatefire.fuel(1, gates[1])) == near(60 - 2 * cfg.burnPerHour), "a gate burns whether or not anyone passes")

print("4. A live system")
local hubShip = env.makeMockShip({ name = "Hub", pos = { x = 0, y = 0, z = 0 } })
local hub = hubShip --[[@as StationEntity]]
hub:add(Economy.Stock())
hub.isTradeHub, hub.stationArchetype = true, "tradeHub"
require("Modules.Economy.Systems.ProductionSystem"):assign(hub, RNG.Create(5), false, {}, "tradeHub")
local production = hub:get(Economy.Production)
local stock = hub:get(Economy.Stock)
assert(production and stock)
local makes = false
for _, recipe in ipairs(production:getRecipes()) do
    for _, entry in ipairs(recipe.outputs) do makes = makes or entry.item.id == fire end
end
check(makes, "every trade hub makes gatefire")
stock:add(fire, 30)
for _, id in ipairs(gates) do Gatefire.set(1, id, 20) end
local mock = env.makeMockGame({ playerShip = hubShip, seed = 1, currentSystemId = 1 })
rawset(mock, "galaxy", galaxy)
rawset(mock, "stations", { hub })
local before = StationTradeSystem:targetStock(hub, fire)
Gatefire.update(mock --[[@as Meridian]], cfg.tick)
local filled = 0
for _, id in ipairs(gates) do filled = filled + Gatefire.fuel(1, id) end
check(stock:count(fire) < 30 and filled > 20 * #gates, "the Vesperate takes it off the hub's shelf")
check(StationTradeSystem:targetStock(hub, fire) >= before, "and the hub keeps more for it")

print("5. Off-screen")
--- Hours of the galaxy with the player nowhere; returns gates by state.
---@param hours integer
---@param from number
---@return table<GatefireState, integer> count, number clock
local function run(hours, from)
    local clock = from
    for _ = 1, hours * 4 do
        clock = clock + 900
        GalaxyEconomy:update(900, clock, -1, galaxy)
    end
    ---@type table<GatefireState, integer>
    local count = { bright = 0, guttering = 0, ember = 0 }
    for _, system in ipairs(galaxy.systems) do
        for _, id in ipairs(Gatefire.gatesOf(galaxy, system.id)) do
            local state = Gatefire.state(system.id, id)
            count[state] = count[state] + 1
        end
    end
    return count, clock
end
GalaxyEconomy:reset()
GalaxyEconomy:seedGalaxy(galaxy, -1, 0)
local count, clock = run(8, 0)
check(count.ember == 0 and count.guttering == 0, string.format("after 8 hours every gate is bright (%d)", count.bright))
check(GalaxyEconomy.stats.gatefire > 0, string.format("on %d units bought", GalaxyEconomy.stats.gatefire))
-- The rifts stop giving, and the shelves are bare
local supply = RemnantOps.supply
RemnantOps.supply = function() return 0 end
for _, ledger in pairs(GalaxyEconomy.stations) do ledger.stock[refined], ledger.stock[fire], ledger.stock[RemnantOps.rawId()] = 0, 0, 0 end
count, clock = run(16, clock)
check(count.bright == 0 and count.ember > 0, string.format("with no remnant they go out (%d to embers)", count.ember))
local runsBefore = GalaxyEconomy.stats.runs
clock = select(2, run(3, clock))
local perHour = (GalaxyEconomy.stats.runs - runsBefore) / 3
check(perHour > 0, string.format("freight keeps moving on the reserve (%d runs an hour)", perHour))
RemnantOps.supply = supply
count = run(12, clock)
check(count.ember == 0, string.format("and the gates come back once remnant does (%d bright)", count.bright))
local saved = GalaxyEconomy:snapshot()
local held = Gatefire.fuel(1, dest)
GalaxyEconomy:restoreState(saved)
check(Gatefire.fuel(1, dest) == held, "the tanks are saved")

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
