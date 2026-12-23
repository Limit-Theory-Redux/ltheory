--[[----------------------------------------------------------------------------
  test-navigators: licensed navigators (Modules.Navigation.Managers.Navigators):
  leasing and paying for one, what they do for tolls and capital passages, the
  jump drive with its embers and draughts, the rifts a cut ember tears, losing
  one with the ship, and the save round trip.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-navigators%.lua$") or "."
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
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local Infamy = require("Modules.NPC.Infamy")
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
HeadlessEnv.setGlobal("Meridian", mock)

-- The real jump code, on the stand-in game
local install = require("States.App.Meridian.TravelAndJump")
---@class (exact) NavigatorTestDeps
---@field Items Items
---@field PlayerCargo PlayerCargo
---@field Phase table<string, string>
---@type NavigatorTestDeps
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

Navigators.reset()
PlayerCargo:reset()
PlayerWallet:reset()
Infamy:reset()

print("1. Leasing")
local offers = Navigators.offers("1:2")
check(#offers == #cfg.grades and offers[1].name ~= offers[2].name, "a station offers one of each grade")
check(Navigators.offers("1:2")[1].name == offers[1].name, "the same ones each time")
PlayerWallet:remove(PlayerWallet:get(), "test")
check(not Navigators.lease(game, offers[1]) and not Navigators.licensed(), "nobody comes without the fee")
PlayerWallet:add(100000, "test")
Infamy:add(1e6)
check(not Navigators.lease(game, offers[1]), "and nobody comes to a terror")
Infamy:reset()
check(Navigators.lease(game, offers[2]) and Navigators.licensed() and PlayerWallet:get() == 100000 - cfg.grades[2].fee,
    offers[2].name .. " comes aboard for the fee")
check(not Navigators.lease(game, offers[1]), "one is all a ship takes")
rawset(mock, "simTime", 1800)
local before = PlayerWallet:get()
Navigators.payday(game)
check(before - PlayerWallet:get() == cfg.grades[2].perHour / 2, "half an hour costs half the hourly rate")

print("2. Tolls and passages")
local link = galaxy.links[1]
local a, b = link.a, link.b
Gatefire.set(a, b, Config.game.gatefire.tank)
local full, cut = Gatefire.toll(a, b, "L"), Gatefire.toll(a, b, "L", true)
check(full ~= nil and cut == full * (1 - cfg.tollCut), string.format("a toll of %d is %d with a navigator", full or 0, cut or 0))
Gatefire.set(a, b, Config.game.gatefire.tank * 0.1)
check(Gatefire.toll(a, b, "C") == nil and Gatefire.toll(a, b, "C", true) == cfg.passage,
    "a guttering gate takes a capital ship only for a booked passage")
Gatefire.set(a, b, 0)
check(Gatefire.toll(a, b, "C", true) == nil, "embers take none")

print("3. The jump drive")
local to = target()
local ok, reason = game:canDriveJump(to)
check(not ok and reason ~= nil and reason:find("Void Ember") ~= nil, "it needs an ember")
PlayerCargo:add(id("Cut Ember"), 1)
PlayerCargo:add(id("Void Ember"), 2)
check(game:canDriveJump(to), "with one, and a navigator, it can jump")
local held = Navigators.held
Navigators.held = nil
ok, reason = game:canDriveJump(to)
check(not ok and reason ~= nil and reason:find("navigator") ~= nil, "but not without the navigator")
Navigators.held = held
local slow = Navigators.spool(game)
stats.cradle = 0.4
check(math.abs(Navigators.spool(game) - slow * 1.4) < 1e-9, "a cradle takes the ship in faster")
Navigators.held = nil
check(Navigators.spool(game) == 1, "and is no use empty")
Navigators.held = held
local drive = Config.game.jumpDrive
PlayerCargo:add(id("Quieting Draught"), 1)
game:burnEmber()
check(PlayerCargo:count(id("Void Ember")) == 1 and PlayerCargo:count(id("Cut Ember")) == 1, "the better ember burns first")
local rested = game.jumpDriveReady - 1800
check(math.abs(rested - drive.cooldown * cfg.grades[2].rest) < 1e-6 and PlayerCargo:count(id("Quieting Draught")) == 0,
    "with a draught the navigator rests a while")
check(not game:canDriveJump(to), "and won't jump again until then")
game:burnEmber()
check(math.abs((game.jumpDriveReady - 1800) - rested * drive.restless) < 1e-6, "without one, far longer")

print("4. What a cut ember leaves")
ResourceZones:reset()
ResourceZones:enterSystem(game)
local own = #ResourceZones.zones
local tries = 0
while #ResourceZones.torn.list == 0 and tries < 200 do
    tries = tries + 1
    PlayerCargo:add(id("Cut Ember"), 1)
    game:burnEmber()
end
check(#ResourceZones.torn.list == 1 and said[#said]:find("rift") ~= nil, "sometimes it tears a rift")
local saved = ResourceZones:saveTorn()
local zones = ResourceZones:save()
ResourceZones:reset()
ResourceZones:restore(zones)
ResourceZones:restoreTorn(saved)
ResourceZones:enterSystem(game)
local last = ResourceZones.zones[#ResourceZones.zones]
check(#ResourceZones.zones == own + 1 and last.torn == true and last.kind == "rift" and last.position.x == 50000
    and last.position.z == 90000, "it stands where the ship was, after a save and a return")
rawset(mock, "currentSystemId", 2)
check(#ResourceZones:tornIn(2) == 0, "and in no other system")
rawset(mock, "currentSystemId", 1)
last.remaining = 0
ResourceZones:syncPersisted(last)
ResourceZones:enterSystem(game)
check(#ResourceZones.zones == own and #ResourceZones.torn.list == 0, "emptied or closed, it is gone for good")
ResourceZones:tear(1, Position(1, 2, 3), 100)
rawset(mock, "simTime", 1901)
check(#ResourceZones:tornIn(1) == 0, "and in time it closes by itself")

print("5. Losing one")
check(Navigators.lost(game) ~= nil and not Navigators.licensed(), "the navigator goes down with the ship")
local state = Navigators.snapshot()
Navigators.reset()
Navigators.restore(state)
before = PlayerWallet:get()
rawset(mock, "simTime", 1901 + cfg.insuredWait - 1)
Navigators.payday(game)
check(not Navigators.licensed() and PlayerWallet:get() == before, "no rate is paid while waiting (after a save too)")
rawset(mock, "simTime", 1901 + cfg.insuredWait)
Navigators.payday(game)
check(Navigators.licensed() and Navigators.grade() == cfg.grades[2] and PlayerWallet:get() == before,
    "then another of the same grade comes, at no charge")
PlayerWallet:remove(PlayerWallet:get(), "test")
rawset(mock, "simTime", 1901 + cfg.insuredWait + 3600)
Navigators.payday(game)
check(Navigators.held == nil, "unpaid, they are recalled")
PlayerWallet:add(100000, "test")
Navigators.lease(game, offers[1])
Infamy:add(1e6)
Navigators.payday(game)
check(Navigators.held == nil, "and from a pirate too")
Infamy:reset()

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
