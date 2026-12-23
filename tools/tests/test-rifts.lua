--[[----------------------------------------------------------------------------
  test-rifts: rifts (Modules.Exploration.Managers.Rifts over ResourceZones):
  where they stand, raking and what depth does, waking and settling, opening,
  closing for the bounty, fading by themselves, false contacts, raw remnant
  crumbling in gravity, and the save round trip.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-rifts%.lua$") or "."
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

local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local ExplorationData = require("Shared.Data.ExplorationData")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local Items = require("Shared.Registries.Items")
local PhysicsComponents = env.PhysicsComponents
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
local Rifts = require("Modules.Exploration.Managers.Rifts")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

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

local galaxy = GalaxyGenerator:generate(
    707,
    { position = Position(0, 0, 0), name = "RiftHome" },
    ScaleConfig.universe,
    Config.game.galaxy
)

---@type table<string, number>
local stats = {}
local hostility = 5
local ship = env.makeMockShip({ name = "Raker", pos = { x = 0, y = 0, z = 0 } })
local mock = env.makeMockGame({ playerShip = ship, seed = 733, currentSystemId = 1 })
rawset(mock, "galaxy", galaxy)
rawset(mock, "simTime", 0)
rawset(mock, "isTravelGame", function() return true end)
---@param _ HeadlessMockGame
---@param key string
---@param default? number
---@return number
rawset(mock, "fitStat", function(_, key, default) return stats[key] or default or 0 end)
rawset(mock, "currentHostility", function() return nil, hostility end)
rawset(mock, "releaseTarget", function() end)
rawset(mock, "sensorRange", function() return 500 end)
---@type HarvestJob|nil
local harrowJob = nil
rawset(mock, "harrowJobInfo", function() return harrowJob end)
local game = mock --[[@as Meridian]]
HeadlessEnv.setGlobal("Meridian", mock)

--- Put the ship `away` game units from a zone's heart
---@param zone ResourceZone
---@param away number
local function park(zone, away)
    local body = ship:get(PhysicsComponents.RigidBody)
    assert(body)
    body:getRigidBody():setPos(Position(zone.position.x + away, zone.position.y, zone.position.z))
end

---@param level integer
---@param seed integer|nil
---@return ResourceZone[]
local function riftsAt(level, seed)
    hostility = level
    rawset(mock, "seed", seed or 733)
    ResourceZones:reset()
    ResourceZones:enterSystem(game)
    ---@type ResourceZone[]
    local out = {}
    for _, z in ipairs(ResourceZones.zones) do
        if z.kind == "rift" then out[#out + 1] = z end
    end
    return out
end

local raw = Items:getByName("Raw Remnant")
assert(raw)
local tool = { kind = "harrow", cycle = 9, units = 1 }

print("Where rifts open")
local safeMost, wildMost, wildCount, safeCount = 0, 0, 0, 0
for seed = 740, 751 do
    for _, z in ipairs(riftsAt(1, seed)) do
        safeMost, safeCount = math.max(safeMost, z.capacity), safeCount + 1
    end
    for _, z in ipairs(riftsAt(5, seed)) do
        wildMost, wildCount = math.max(wildMost, z.capacity), wildCount + 1
    end
end
check(safeCount >= 1, "there are rifts in secure systems")
check(wildCount > safeCount, string.format("more of them where nobody rules (%d against %d)", wildCount, safeCount))
check(wildMost > safeMost, string.format("and richer ones (%d against %d)", wildMost, safeMost))

local rift = riftsAt(5)[1]
assert(rift)
check(GravityWellSystem:depthAt(Position(rift.position.x, rift.position.y, rift.position.z)) == 0,
    "a rift stands clear of every gravity well")

print("Raking")
rift.capacity, rift.remaining = 40, 40
park(rift, rift.radius + 1)
check(Rifts.at(game:shipPosition()) == nil, "too far off to rake")
park(rift, rift.radius * 0.99)
local _, edge = Rifts.at(game:shipPosition())
park(rift, 0)
local at, deep = Rifts.at(game:shipPosition())
check(at == rift and deep == 1 and edge < 0.05, "depth runs from the reach of the harrow to the lip")
PlayerCargo:reset()
local ok, took = Rifts.rake(game, rift, tool, 0)
local calmStep = rift.restless
check(ok and took == 1 and PlayerCargo:count(raw.id) == 1, "a pass at the edge brings in one")
rift.restless = 0
local _, more = Rifts.rake(game, rift, tool, 1)
check(more > took, string.format("a pass at the lip brings in more (%d)", more))
check(rift.restless > calmStep * more, "and stirs the rift more for each")
local step = rift.restless
rift.restless = 0
Rifts.rake(game, rift, { kind = "harrow", cycle = 9, units = 1, wake = 2 }, 1)
check(math.abs(rift.restless - 2 * step) < 1e-6, "a harrow's own wake counts")

print("Settling, and what the sensors make of it")
rift.restless = 0.7
check(Rifts.stage(0) == "Calm" and Rifts.stage(0.7) == "Whispering", "stages are named")
check(#Rifts.falseContacts(game) >= 2, "a stirring rift puts ships on the map that aren't there")
rawset(mock, "simTime", ExplorationData.zones().rift.settleAfter + 1)
Rifts.update(game, ExplorationData.zones().rift.settleTime * 2)
check(rift.restless == 0, "left alone, it calms")
check(#Rifts.falseContacts(game) == 0, "and they are gone")
stats.riftSight = 1
rift.restless = 0.42
check(Rifts.state(game, rift) == "Stirring 42%", "a spectrometer gives the figure")
check(#Rifts.readings(game, rift.key) == 3 and Rifts.readings(game, rift.key)[1] == "state: stirring 42%",
    "analysing it reads its state, its bounty and its hazard")
stats.riftSight = nil
check(Rifts.state(game, rift) == "Stirring", "without one there is only the word")

print("Pushed too far")
local defense, health = ship:get(ConstructComponents.Defense), ship:get(CoreComponents.Health)
assert(defense)
assert(health)
local hull = health:getCurrentHealth()
rift.restless = 0.999
ok = Rifts.rake(game, rift, tool, 1)
check(not ok and rift.remaining == 0, "it opens, and the rest of its crust is lost")
check(defense:getCurrentShield() == 0, "the shields go")
check(health:getCurrentHealth() < hull and health:getCurrentHealth() > 0, "and part of the hull")
health:setCurrentHealth(1)
rift.remaining = 5
Rifts.open(game, rift)
check(health:getCurrentHealth() == 1, "it doesn't kill by itself")
health:setCurrentHealth(hull)

print("Closing")
rift = riftsAt(5)[1]
assert(rift)
park(rift, 0)
rift.relics = 1
PlayerCargo:reset()
PlayerWallet:reset()
local before, pay = PlayerWallet:get(), Rifts.payFor(rift)
check(pay > rift.bounty, "what is left in it is paid for")
Rifts.close(game, rift)
check(PlayerWallet:get() == before + pay, "the Vesperate pays")
local pearl, hour = Items:getByName("Voidpearl"), Items:getByName("Stilled Hour")
assert(pearl)
assert(hour)
check(PlayerCargo:count(pearl.id) == 1 and PlayerCargo:count(hour.id) == 1, "it can leave a pearl and an hour")
check(rift.remaining == 0 and Rifts.at(game:shipPosition()) == nil, "nothing left to rake")

print("Fading")
rift = riftsAt(5)[1]
assert(rift)
assert(rift.fadesAt)
rawset(mock, "simTime", rift.fadesAt + 1)
harrowJob = { zone = rift }
Rifts.update(game, 0.1)
check(rift.remaining > 0, "a rift being raked stays")
harrowJob = nil
rift.discovered = true
ResourceZones:syncPersisted(rift)
local kept = ResourceZones:save()
ResourceZones:reset()
ResourceZones:restore(kept)
local saved = ResourceZones.persisted[rift.key]
check(saved ~= nil and saved.fadesAt == rift.fadesAt, "when it fades is saved")
rift = riftsAt(5)[1]
assert(rift)
Rifts.update(game, 0.1)
rawset(mock, "simTime", (rift.fadesAt or 0) + 1)
Rifts.update(game, 0.1)
check(rift.remaining == 0, "left alone it closes by itself")

print("Raw remnant in gravity")
---@param depth number
local function well(depth)
    rawset(GravityWellSystem, "depthAt", function() return depth end)
end
local depthAt = GravityWellSystem.depthAt
PlayerCargo:reset()
PlayerCargo:add(raw.id, 20)
Rifts.reset()
well(0)
Rifts.update(game, 600)
check(PlayerCargo:count(raw.id) == 20, "it keeps in deep space")
well(1)
stats.shroudedHold = 1
Rifts.update(game, 600)
check(PlayerCargo:count(raw.id) == 20, "and in a Shrouded Hold")
stats.shroudedHold = nil
Rifts.update(game, 60)
local left = PlayerCargo:count(raw.id)
check(left < 20 and left > 0, string.format("deep in a well it crumbles (20 to %d in a minute)", left))
rawset(GravityWellSystem, "depthAt", depthAt)

print(string.format("test-rifts: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
