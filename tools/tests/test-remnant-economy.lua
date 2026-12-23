--[[----------------------------------------------------------------------------
  test-remnant-economy: who rakes the rifts besides the player. Which hubs
  refine remnant (RemnantOps, ProductionSystem), miners at a rift (Rifts,
  NpcSystem:riftWork, Jobs/Mining), the supply off-screen (GalaxyEconomy),
  what haulers will and won't carry (Freight), and the Cutting Still.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-remnant%-economy%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
local env = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })
local HeadlessEnv = require("lib.headless_env")

HeadlessEnv.setPreload("Shared.Audio.FeedbackCue", function()
    return { emit = function() end }
end)
-- Light stubs, so NpcSystem runs headless
HeadlessEnv.setPreload("Modules.Constructs.Managers.ArmedShipBuilder", function() return { destroy = function() end } end)
HeadlessEnv.setPreload("Modules.CelestialObjects.Managers.Planets", function() return { update = function() end } end)
require("Shared.Definitions.ProductionDefs")

local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.NPC.Factions")
local Fittings = require("Shared.Registries.Fittings")
local Freight = require("Modules.Economy.Managers.Freight")
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Items = require("Shared.Registries.Items")
local MiningField = require("Modules.NPC.Managers.MiningField")
local MiningJob = require("Modules.NPC.Jobs.Mining")
local NpcComponents = require("Modules.NPC.Components")
local NpcSystem = require("Modules.NPC.Systems.NpcSystem")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
local Productions = require("Shared.Registries.Productions")
local RemnantOps = require("Modules.Economy.Managers.RemnantOps")
local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
local Rifts = require("Modules.Exploration.Managers.Rifts")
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

---@param name string
---@return integer
local function id(name)
    local def = Items:getByName(name)
    assert(def, name)
    return def.id
end
local raw, refined, fire = id("Raw Remnant"), id("Refined Remnant"), id("Gatefire")
local cfg = Config.game.remnant

local galaxy = GalaxyGenerator:generate(707, { position = Position(0, 0, 0), name = "RemnantHome" },
    ScaleConfig.universe, Config.game.galaxy)
for i, system in ipairs(galaxy.systems) do system.hostility = i % 5 end

---@param recipes { id: integer }[]
---@return boolean
local function refines(recipes)
    for _, line in ipairs(recipes) do
        local recipe = Productions:getDefinition(line.id)
        assert(recipe)
        for _, entry in ipairs(recipe.outputs) do
            if entry.item.id == refined then return true end
        end
    end
    return false
end

print("1. Which hubs refine it")
GalaxyEconomy:reset()
GalaxyEconomy:seedGalaxy(galaxy, -1, 0)
local refining, agree = 0, true
for key, ledger in pairs(GalaxyEconomy.stations) do
    local hub = key:match(":1$") ~= nil
    local worth = hub and RemnantOps.held(galaxy, ledger.systemId, ledger.hostility) >= cfg.minUnits
    if refines(ledger.recipes) ~= worth then agree = false end
    if worth then refining = refining + 1 end
end
check(refining >= 3 and refining < #galaxy.systems,
    string.format("%d of %d systems have rifts worth a line", refining, #galaxy.systems))
check(agree, "their trade hubs refine Raw Remnant, and no one else does")

print("2. Off-screen")
local clock = 0
---@param hours number
local function run(hours)
    for _ = 1, hours * 60 do
        clock = clock + 60
        GalaxyEconomy:update(60, clock, -1, galaxy)
    end
end
for _, ledger in pairs(GalaxyEconomy.stations) do ledger.stock[raw], ledger.stock[refined], ledger.stock[fire] = 0, 0, 0 end
run(6)
local short = 0
for key, ledger in pairs(GalaxyEconomy.stations) do
    if key:match(":1$") and refines(ledger.recipes)
        and (ledger.stock[refined] or 0) + (ledger.stock[fire] or 0) < 1 then short = short + 1 end
end
check(GalaxyEconomy.stats.raked > 0 and short == 0,
    string.format("%d units raked in 6 h, and every refining hub has some refined or burning", GalaxyEconomy.stats.raked))
-- With no rift worked, nothing arrives from anywhere
local supply = RemnantOps.supply
RemnantOps.supply = function() return 0 end
for _, ledger in pairs(GalaxyEconomy.stations) do ledger.stock[raw], ledger.stock[refined] = 0, 0 end
run(6)
local appeared = 0
for _, ledger in pairs(GalaxyEconomy.stations) do
    appeared = appeared + (ledger.stock[raw] or 0) + (ledger.stock[refined] or 0)
end
RemnantOps.supply = supply
check(appeared == 0, "with the rifts left alone no remnant appears, raw or refined")
check(RemnantOps.supply(20, 0, 12, 3600) == 20 * cfg.regrowPerHour
    and RemnantOps.supply(20, 1000, 12, 3600) == 0, "a hub takes the crust as it grows back, until its shelf is full")

print("3. What haulers carry")
check(not Freight.travels(raw) and Freight.travels(refined), "Raw Remnant stays in its system, refined travels")
GalaxyEconomy:reset()
GalaxyEconomy:seedGalaxy(galaxy, -1, 0)
local giver ---@type GalaxyLedger|nil
for _, ledger in pairs(GalaxyEconomy.stations) do
    if not ledger.isHideout and ledger.target[refined] then giver = giver or ledger end
end
assert(giver)
for _, ledger in pairs(GalaxyEconomy.stations) do
    if ledger.systemId == giver.systemId then ledger.stock[refined] = 0 end
end
check(Freight.spareAt(giver.systemId, refined) == 0, "a system with none has none to spare")
giver.stock[refined] = giver.target[refined] * Config.game.freight.exportAbove + 5
check(Freight.spareAt(giver.systemId, refined) == 5, "one with more than it keeps spares the rest")

print("4. Miners at a rift")
local ship = env.makeMockShip({ name = "Bystander", hullClass = "C", moduleSlots = 6, health = 1000, shield = 1000,
    pos = { x = 0, y = 0, z = 0 } })
local game = env.makeMockGame({ playerShip = ship, seed = 733, currentSystemId = 1, simTime = 100 })
rawset(game, "galaxy", galaxy)
rawset(game, "isTravelGame", function() return true end)
rawset(game, "currentHostility", function() return nil, 5 end)
rawset(game, "harrowJobInfo", function() return nil end)
rawset(game, "fitStat", function(_, _, default) return default or 0 end)
local meridian = game --[[@as Meridian]]
HeadlessEnv.setGlobal("Meridian", game)
ResourceZones:reset()
ResourceZones:enterSystem(meridian)
local rift ---@type ResourceZone|nil
for _, zone in ipairs(ResourceZones.zones) do
    if zone.kind == "rift" then rift = rift or zone end
end
assert(rift)
local rock = Rifts.rockOf(rift)
assert(rock)
local kept = rift.capacity * cfg.keepShare
check(rock.itemId == raw and rock.yield == math.floor(rift.capacity - kept), "a miner sees all but the player's share")
local field = MiningField()
local before, took = rift.remaining, 0
while field:take(rock) do took = took + 1 end
check(took == math.floor(before - kept) and rift.remaining == before - took and rift.remaining >= kept,
    string.format("it takes %d of %d and leaves the rest", took, before))
check(rift.restless == 0, "and doesn't stir the rift")
Rifts.update(meridian, 3600)
check(math.abs(rift.remaining - math.min(rift.capacity, before - took + rift.capacity * cfg.regrowPerHour)) < 1e-6,
    "the crust grows back")
local persisted = ResourceZones.persisted[rift.key]
check(persisted ~= nil and math.abs(persisted.remaining - rift.remaining) < 1e-6, "and is kept as it grows")
rift.restless = cfg.leaveAt
local stirred = Rifts.rockOf(rift)
check(stirred ~= nil and stirred.yield == 0, "nobody rakes a rift that is stirring")
rift.restless, rift.remaining = 0, rift.capacity

local hubShip = env.makeMockShip({ name = "Hub", pos = { x = 50, y = 0, z = 0 } })
local hub = hubShip --[[@as StationEntity]]
hub:add(Economy.Stock())
hub.isTradeHub, hub.stationArchetype, hub.remnantSupply = true, "tradeHub", raw
ProductionSystem:assign(hub, RNG.Create(5), false, {}, "tradeHub")
local production = hub:get(Economy.Production)
assert(production)
local lines = production:getRecipes()
local line = false
for _, recipe in ipairs(lines) do
    if refines({ { id = recipe.id } }) then line = true end
end
check(line, "a live hub its rifts supply runs the line")

local npcs = NpcSystem(meridian)
---@type StationDock
local hubDock = { entity = hubShip, label = "Hub", key = "1:1", position = Position(50, 0, 0), radius = 1,
    faction = Factions.Trader }
npcs.places.docks = { hubDock }
rawset(npcs, "canDock", function() return true end)
rawset(npcs, "distance", function() return 10 end)
---@return NpcRecord
local function makeMiner()
    local entity = env.makeMockShip({ name = "Miner", pos = { x = 0, y = 0, z = 0 } })
    ---@type table<string, Entity>
    local handle = { entity = entity }
    ---@type table<string, Entity|string>
    local label = { entity = entity, label = "Miner" }
    ---@type NpcRecord
    local record = {
        faction = Factions.Trader,
        role = "miner",
        toughness = 200,
        handle = handle --[[@as ConstructHandle]],
        entity = entity,
        body = assert(entity:get(env.PhysicsComponents.RigidBody)):getRigidBody(),
        pilot = NpcComponents.Pilot("miner", Config.game.npc.roles.miner),
        cargo = { count = 0, capacity = 6 },
        label = "Miner",
        labelEntry = label --[[@as WorldLabel]],
    }
    return record
end
local miner, other = makeMiner(), makeMiner()
local found, dock = npcs:riftWork(miner)
check(found ~= nil and found.rift ~= nil and dock ~= nil and dock.entity == hubShip, "a miner finds a rift, and who refines it")
local job = MiningJob(miner, npcs) --[[@as NpcRepeat]]
local actions = job.make(miner, npcs)
assert(actions)
check(#actions == 6 and miner.rock ~= nil and miner.rock.rift ~= nil and actions[2]:getName() == "Raking Raw Remnant",
    "it flies there, rakes, and brings the load to the hub")
for _, taken in ipairs(Rifts.rocks()) do taken.claimed = miner end
check(npcs:riftWork(other) == nil, "one miner to a rift")
check(not npcs:oreWantedHere(), "so no more miners are called in")
for _, taken in ipairs(Rifts.rocks()) do taken.claimed = nil end
check(npcs:oreWantedHere(), "a free rift calls a miner in, even where no ore is wanted")
local stock = hub:get(Economy.Stock)
assert(stock)
stock:add(raw, math.ceil(StationTradeSystem:targetStock(hub, raw) * Config.game.mining.surplusAt) + 1)
check(npcs:riftWork(other) == nil, "none once the hub has plenty")

print("5. Cutting Still")
local still = Fittings:getByName("Cutting Still")
assert(still)
local loadout = ship:get(ConstructComponents.Loadout)
assert(loadout)
loadout:setModule(1, still)
local sold = false
for _, name in ipairs(Config.game.hideouts.fittings) do sold = sold or name == "Cutting Still" end
check(sold and still.blackMarket == true, "only a pirate hideout sells it")
PlayerCargo:reset()
AbilitySystem:reset()
local hold = PlayerCargo:get()
assert(hold)
local slag, cut = id("Anodized Slag"), id("Cut Remnant")
check(not AbilitySystem:trigger(ship, "cuttingStill", meridian), "nothing without remnant and slag")
local health = ship:get(CoreComponents.Health)
assert(health)
local realRandom = math.random
--- One batch with the roll fixed.
---@param roll number
---@return integer rawUsed, integer made, number hurt
local function batch(roll)
    AbilitySystem:reset()
    hold:remove(raw, hold:count(raw))
    hold:remove(slag, hold:count(slag))
    hold:remove(cut, hold:count(cut))
    hold:add(raw, 6)
    hold:add(slag, 3)
    health:setCurrentHealth(health:getMaxHealth())
    rawset(math, "random", function() return roll end)
    local fired = AbilitySystem:trigger(ship, "cuttingStill", meridian)
    rawset(math, "random", realRandom)
    assert(fired)
    return 6 - hold:count(raw), hold:count(cut), health:getMaxHealth() - health:getCurrentHealth()
end
local used, made, hurt = batch(0.9)
check(used == 3 and made == 4 and hurt == 0 and hold:count(slag) == 0, "3 remnant and 3 slag make 4 Cut Remnant")
used, made, hurt = batch(0.01)
check(used == 3 and made == 0 and hurt == 0, "a batch can curdle")
used, made, hurt = batch(0.08)
check(used == 3 and made == 0 and hurt > 0, "or burn the hull")
used, made, hurt = batch(0.17)
check(used == 6 and made == 0 and hurt == 0, "or burn more of the remnant")

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
