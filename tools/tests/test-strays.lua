--[[----------------------------------------------------------------------------
  test-strays: unlicensed navigators (Modules.Navigation.Managers.Navigators),
  the Proctors who come for them (Modules.NPC.Proctors), and the pirate raids
  they lead (Modules.NPC.StrayRaids): hiring one, their share, rough
  crossings, being noticed, and what comes of it.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-strays%.lua$") or "."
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
HeadlessEnv.setPreload("Modules.Constructs.Systems.ShipFlightSystem", function() return {} end)

local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Factions = require("Modules.NPC.Factions")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local NpcComponents = require("Modules.NPC.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local Proctors = require("Modules.NPC.Proctors")
local Reputation = require("Modules.NPC.Reputation")
local StrayRaids = require("Modules.NPC.StrayRaids")
local Items = require("Shared.Registries.Items")
local Navigators = require("Modules.Navigation.Managers.Navigators")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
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

math.randomseed(11)
local cfg = Config.game.navigators
local galaxy = GalaxyGenerator:generate(707, { position = Position(0, 0, 0), name = "NavHome" },
    ScaleConfig.universe, Config.game.galaxy)

---@type table<string, number>
local stats = { jumpRange = 0.55 }
---@type string[]
local said = {}
local ship = env.makeMockShip({ name = "Caller", pos = { x = 50000, y = 0, z = 90000 } })
local mock = env.makeMockGame({ playerShip = ship, seed = 733, currentSystemId = 1 })
rawset(mock, "galaxy", galaxy)
rawset(mock, "simTime", 0)
rawset(mock, "isTravelGame", function() return true end)
rawset(mock, "currentHostility", function() return nil, 1 end)
---@param _ HeadlessMockGame
---@param text string
rawset(mock, "notify", function(_, text) said[#said + 1] = text end)
---@param _ HeadlessMockGame
---@param text string
rawset(mock, "logMessage", function(_, text) said[#said + 1] = text end)
---@param _ HeadlessMockGame
---@param key string
---@param default? number
---@return number
rawset(mock, "fitStat", function(_, key, default) return stats[key] or default or 0 end)
---@param _ HeadlessMockGame
---@param title string
---@param text string
rawset(mock, "alert", function(_, title, text) said[#said + 1] = title .. ": " .. text end)
local refreshed = 0
rawset(mock, "refreshHostilities", function() refreshed = refreshed + 1 end)
HeadlessEnv.setPreload("Shared.Audio.ShipVoice", function() return { play = function() end } end)
HeadlessEnv.setGlobal("Meridian", mock)

-- A stand-in for the system's ships: records on mock entities
---@type NpcRecord[]
local ships = {}
---@param role string
---@param at NpcPoint|Position
---@return NpcRecord
local function spawn(_, role, at)
    local def = Config.game.npc.roles[role]
    local mockShip = env.makeMockShip({ name = role, health = def.maxHealth, shield = def.maxShield,
        pos = { x = at.x, y = at.y, z = at.z } })
    local body = assert(mockShip:get(PhysicsComponents.RigidBody))
    local handle = { entity = mockShip }
    local entry = { entity = mockShip, label = def.label }
    ---@type NpcRecord
    local record = {
        faction = def.faction, role = role, toughness = 1, handle = handle --[[@as ConstructHandle]], entity = mockShip,
        body = body:getRigidBody(), pilot = NpcComponents.Pilot(role, def), battery = nil,
        cargo = { count = 0, capacity = 1 }, label = def.label, labelEntry = entry --[[@as WorldLabel]],
    }
    ships[#ships + 1] = record
    return record
end
---@type string[]
local removed = {}
rawset(mock, "npcs", {
    records = ships,
    spawn = spawn,
    near = function(_, at) return at end,
    assignGuard = function(_, guard, charge) guard.charge = charge end,
    remove = function(_, record)
        record.removed = true
        removed[#removed + 1] = record.role
    end,
})

-- The real jump code, on the stand-in game
local install = require("States.App.Meridian.TravelAndJump")
---@class (exact) StrayTestDeps
---@field Items Items
---@field PlayerCargo PlayerCargo
---@field Phase table<string, string>
---@type StrayTestDeps
local deps = { Items = Items, PlayerCargo = PlayerCargo, Phase = {} }
local game = mock --[[@as Meridian]]
install(game, deps --[[@as MeridianDeps]])

---@param name string
---@return integer
local function id(name)
    local def = Items:getByName(name)
    assert(def, name)
    return def.id
end

--- The first system the drive reaches from here.
---@return integer
local function target()
    for i = 2, #galaxy.systems do
        local d = game:galaxyDistance(i)
        if d and d <= 0.5 then return i end
    end
    error("nothing in reach")
end

---@param n number
local function clock(n) rawset(mock, "simTime", n) end

--- A kind of stray, by its rank.
---@param rank string
---@return integer
local function kind(rank)
    for i, k in ipairs(cfg.strays) do
        if k.rank == rank then return i end
    end
    error(rank)
end

---@param rank string
local function aboard(rank)
    Navigators.held = { name = "Osk", grade = kind(rank), stray = true }
end

Navigators.reset()
Proctors.reset()
StrayRaids.reset()
PlayerCargo:reset()
PlayerWallet:reset()
Reputation:reset()
ResourceZones:reset()
ResourceZones:enterSystem(game)

print("1. Hiring one")
local offers = Navigators.strayOffers("1:9", true, 4, 0)
check(#offers == 2 and offers[1].name ~= offers[2].name, "a hideout knows of two")
check(#Navigators.strayOffers("1:2", false, 0, 0) == 0, "a quiet system's station of none")
local found = 0
for i = 1, 400 do found = found + #Navigators.strayOffers("7:" .. i, false, 3, 0) end
check(found > 400 * cfg.strayChance * 0.7 and found < 400 * cfg.strayChance * 1.3,
    string.format("a rough one's sometimes of one (%d of 400)", found))
PlayerWallet:remove(PlayerWallet:get(), "test")
check(not Navigators.lease(game, offers[1]), "nobody comes for nothing")
PlayerWallet:add(100000, "test")
check(Navigators.lease(game, offers[1]) and Navigators.stray() ~= nil and not Navigators.licensed(),
    offers[1].name .. " comes aboard, unlicensed")
aboard("Runaway")
local balance = PlayerWallet:get()
Navigators.payday(game)
check(PlayerWallet:get() == balance, "no share of what came in before")
PlayerWallet:add(10000, "Market sale")
PlayerWallet:add(5000, "supply refund")
Navigators.payday(game)
check(PlayerWallet:get() == balance + 15000 - 400, "then a share of what the player earns, and of no refund")
Navigators.payday(game)
check(PlayerWallet:get() == balance + 14600, "taken once")

print("2. Tolls")
local link = galaxy.links[1]
Gatefire.set(link.a, link.b, Config.game.gatefire.tank * 0.1)
check(Gatefire.toll(link.a, link.b, "C", Navigators.licensed()) == nil, "no passage at a guttering gate")

print("3. Crossings")
local to = target()
local TRIES = 4000
---@param rank string
---@param far boolean
---@param strain number
---@return number missed, number tore, boolean near whether each miss was next to the target
local function crossings(rank, far, strain)
    aboard(rank)
    local missed, tore, near = 0, 0, true
    ---@type table<integer, boolean>
    local beside = {}
    for _, l in ipairs(galaxy.systems[to].links) do
        beside[galaxy.links[l].a], beside[galaxy.links[l].b] = true, true
    end
    for _ = 1, TRIES do
        local landed, torn = Navigators.cross(game, to, far, strain)
        if landed ~= to then missed = missed + 1 end
        if torn then tore = tore + 1 end
        if not beside[landed] and landed ~= to then near = false end
        assert(landed == to or landed ~= game.currentSystemId)
    end
    return missed / TRIES, tore / TRIES, near
end
---@param value number
---@param want number
---@return boolean
local function about(value, want) return math.abs(value - want) < 0.04 end
local missed, tore, near = crossings("Runaway", false, 1)
check(about(tore, cfg.strays[kind("Runaway")].tear) and about(missed, cfg.strays[kind("Runaway")].drift) and near,
    string.format("a runaway misses %.0f%%, always next door, and tears %.0f%%", missed * 100, tore * 100))
local short, long = crossings("Washout", false, 1), crossings("Washout", true, 1)
check(about(short, cfg.strays[kind("Washout")].drift) and about(long, cfg.strays[kind("Washout")].longDrift),
    string.format("a washout misses %.0f%% near and %.0f%% far", short * 100, long * 100))
missed, tore = crossings("Defector", true, 1.3)
check(missed == 0 and tore == 0, "a defector never does either")
missed, tore = crossings("Runaway", false, 0)
check(missed == 0 and tore == 0, "nor does anyone with a Hallowed Ember")
Navigators.held = { name = "A licensed one", grade = 1 }
local landed, torn = Navigators.cross(game, to, true, 5)
check(landed == to and not torn, "nor a licensed navigator")

print("4. Through a rift")
aboard("Defector")
rawset(mock, "jumpDriveReady", nil)
check(not game:canDriveJump(to), "no ember, no crossing")
local before = #ResourceZones.zones
ResourceZones:tear(game, assert(game:shipPosition()), 1000)
check(#ResourceZones.zones == before + 1, "a rift opens where the ship is, at once")
check(game:canDriveJump(to), "a stray needs no ember beside it")
Navigators.held = { name = "A licensed one", grade = 1 }
check(not game:canDriveJump(to), "a licensed navigator won't go near it")
aboard("Defector")
PlayerCargo:add(id("Void Ember"), 1)
check(game:cross(to) == to and PlayerCargo:count(id("Void Ember")) == 1, "and no ember is burned")

print("5. Being noticed")
local stray = assert(Navigators.stray())
local guild, realm = Reputation:get("vesperate"), Reputation:get(Factions.here(Factions.Security))
Navigators.notice(game, 0)
check(not stray.seen, "not by everyone")
Navigators.notice(game, 1)
check(stray.seen == true and Reputation:get("vesperate") < guild
    and Reputation:get(Factions.here(Factions.Security)) < realm, "the Vesperate and the realm think less of the player")
guild = Reputation:get("vesperate")
Navigators.notice(game, 1)
check(Reputation:get("vesperate") == guild, "once")
local state = Navigators.snapshot()
Navigators.reset()
Navigators.restore(state)
stray = assert(Navigators.stray())
check(stray.seen == true and not Navigators.licensed(), "a save keeps that, and the stray a stray")

print("6. The Proctors")
local pc = Config.game.proctors
--- Let time pass until they come.
local function wait()
    local left = pc.every[2]
    while not Proctors.phase and left > 0 do
        left = left - 10
        Proctors.update(game, 10)
    end
end
clock(1000)
stray.seen = nil
wait()
check(Proctors.phase == nil, "nobody comes for a stray nobody has noticed")
stray.seen = true
wait()
check(Proctors.phase == "asking" and #Proctors.records >= pc.ships[1] and Proctors.asking(game) == pc.grace,
    "they come, and ask")
check(not Factions.isHostile(Factions.Player, Factions.Vesperate), "and do not shoot")
check(Proctors.job():getName() == "Waiting for an answer", "their ships circle")
clock(1000 + pc.grace - 1)
Proctors.update(game, 0.1)
check(Proctors.phase == "asking", "they wait")
local count = refreshed
clock(1000 + pc.grace)
Proctors.update(game, 0.1)
check(Proctors.phase == "hunting" and Factions.isHostile(Factions.Vesperate, Factions.Player) and refreshed > count,
    "then they attack, and the guns know it")
rawset(mock, "docked", {})
Proctors.update(game, 0.1)
rawset(mock, "docked", nil)
check(Proctors.phase == "leaving" and not Factions.isHostile(Factions.Vesperate, Factions.Player), "a dock shakes them off")
for _, record in ipairs(Proctors.records) do record.removed = true end
Proctors.update(game, 0.1)
check(Proctors.phase == nil, "once they are gone, it is quiet")
wait()
check(Proctors.phase == "asking", "but others come")
assert(Proctors.records[1].entity:get(ConstructComponents.Defense)):setCurrentShield(0)
Proctors.update(game, 0.1)
check(Proctors.phase == "hunting", "shot at, they stop asking")
balance, guild = PlayerWallet:get(), Reputation:get("vesperate")
local pay, fee = Proctors.reward(stray), cfg.strays[stray.grade].fee
Proctors.handOver(game)
check(Navigators.held == nil and PlayerWallet:get() == balance + pay and pay < fee and Reputation:get("vesperate") > guild
    and Proctors.phase == "leaving", "handed the stray, they pay and go")
check(Factions.isHostile(Factions.Pirate, Factions.Vesperate) and not Factions.isHostile("security", Factions.Vesperate),
    "pirates are their enemies, the realms are not")

print("7. A raid off the lanes")
for i = #ships, 1, -1 do ships[i] = nil end
local rng = RNG.Create(5)
rawset(mock, "currentHostility", function() return nil, 0 end)
spawn(nil, "trader", { x = 9, y = 0, z = 0 })
check(StrayRaids.strike(game, rng) == nil, "never in a secure system")
rawset(mock, "currentHostility", function() return nil, 3 end)
before = #ResourceZones.zones
local raid = assert(StrayRaids.strike(game, rng))
check(raid.record.role == "pirateCruiser" and #raid.guards >= 1 and #ResourceZones.zones == before + 1,
    "a warship and its raiders cross in, and leave a rift")
local sc = Config.game.strayRaids
local health = assert(raid.record.entity:get(CoreComponents.Health))
health:setCurrentHealth(health:getMaxHealth() * sc.fleeAt * 0.5)
StrayRaids.update(game, 0.1)
check(StrayRaids.raid ~= nil and raid.leaving == true, "badly hurt, it spools up")
clock(1000 + pc.grace + sc.spool + 1)
StrayRaids.update(game, 0.1)
check(StrayRaids.raid == nil and #removed == 1 + #raid.guards, "and crosses out with its raiders")
raid = assert(StrayRaids.strike(game, rng))
raid.record.killedByPlayer, raid.record.removed = true, true
StrayRaids.update(game, 0.1)
stray = assert(Navigators.stray())
check(stray.name == raid.name, "destroyed first, its stray asks to come aboard")

print("8. Losing one")
check(Navigators.lost(game) ~= nil and Navigators.held == nil, "lost with the ship, for good")

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
