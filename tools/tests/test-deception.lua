--[[----------------------------------------------------------------------------
  test-deception: the sensor and deception modules, and the two that answer the
  ship's death (Modules/Constructs/Systems/Deception.lua), fitted by name to
  real ships among real NPC records.

  Usage:
      luajit tools/tests/test-deception.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-deception%.lua$") or "."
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
-- Light stubs, so NpcSystem runs headless
HeadlessEnv.setPreload("Modules.Constructs.Managers.ArmedShipBuilder", function() return { destroy = function() end } end)
HeadlessEnv.setPreload("Modules.CelestialObjects.Managers.Planets", function() return { update = function() end } end)

local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Fittings = require("Shared.Registries.Fittings")
local ShipFittingSystem = require("Modules.Constructs.Systems.ShipFittingSystem")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local Deception = require("Modules.Constructs.Systems.Deception")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local Items = require("Shared.Registries.Items")
local Attack = require("Modules.NPC.Actions.Attack")
local Factions = require("Modules.NPC.Factions")
local NpcComponents = require("Modules.NPC.Components")
local NpcSystem = require("Modules.NPC.Systems.NpcSystem")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")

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
---@return FittingDefinition
local function fitting(name) return (assert(Fittings:getByName(name), name)) end

--- A ship with these fitted, at `x` game units along the axis.
---@param x number
---@param names string[] modules, then any keystone
---@param mounts? { mountId: string, sizeClass: string, weaponId?: string|integer }[]
---@return Entity ship, DefenseComponent defense, HealthComponent health, LoadoutComponent loadout
local function shipWith(x, names, mounts)
    local ship = env.makeMockShip({ name = "Traits", hullClass = "C", moduleSlots = 6, health = 1000, shield = 1000,
        shieldRegen = 10, armor = 0, pos = { x = x, y = 0, z = 0 }, mounts = mounts })
    local loadout = assert(ship:get(ConstructComponents.Loadout))
    loadout:setKeystoneSlots(1)
    loadout:setAuxiliarySlots(1)
    local slot = 0
    for _, name in ipairs(names) do
        local def = fitting(name)
        if def:isKeystone() then
            loadout:setKeystone(1, def)
        elseif def:isAuxiliary() then
            loadout:setAuxiliary(1, def)
        else
            slot = slot + 1
            loadout:setModule(slot, def)
        end
    end
    ShipFittingSystem:apply(ship)
    local defense = assert(ship:get(ConstructComponents.Defense))
    local health = assert(ship:get(CoreComponents.Health))
    defense:setCurrentShield(defense:getMaxShield())
    health:setCurrentHealth(health:getMaxHealth())
    return ship, defense, health, loadout
end

---@class (exact) DeceptionTestGame : HeadlessMockGame
---@field npcs NpcSystem
---@field targetable boolean
---@field arrivalGrace boolean|nil
---@field cloak { active: boolean }|nil
---@field playerBattery { isFiring: fun(): boolean }|nil

--- A game around `ship`, with an NPC system in it.
---@param ship Entity
---@param seed? integer
---@return Meridian meridian, DeceptionTestGame game, NpcSystem npcs
local function gameWith(ship, seed)
    AbilitySystem:reset()
    Deception.reset()
    local game = env.makeMockGame({ playerShip = ship, seed = seed or 11, simTime = 100 }) --[[@as DeceptionTestGame]]
    local meridian = game --[[@as Meridian]]
    game.targetable = true
    local extra = {
        fitStat = function(self, stat, fallback)
            return assert(self.playerShip:get(ConstructComponents.Loadout)):getStat(stat, fallback)
        end,
        setPlayerTargetable = function(_, on) game.targetable = on end,
        unseen = function(self) return Deception.masked(self) end,
        startArrivalGrace = function() game.arrivalGrace = true end,
        clearAllTargets = function() game.target = nil end,
        setCloak = function(_, on) game.cloak = { active = on } end,
        isTarget = function(_, entity) return game.target == entity end,
    }
    for name, fn in pairs(extra) do rawset(game, name, fn) end
    local npcs = NpcSystem(meridian)
    npcs.rng = RNG.Create(seed or 11)
    npcs:setPlayer(ship)
    game.npcs = npcs
    HeadlessEnv.setGlobal("Meridian", game)
    return meridian, game, npcs
end

--- An NPC among them, `x` game units off.
---@param npcs NpcSystem
---@param x number
---@param role string
---@param faction string
---@return NpcRecord
local function npcAt(npcs, x, role, faction)
    local ship = env.makeMockShip({ name = role, pos = { x = x, y = 0, z = 0 }, health = 100, shield = 100, team = faction })
    ---@type table<string, Entity>
    local handle = { entity = ship }
    ---@type table<string, Entity|string>
    local label = { entity = ship, label = role }
    ---@type NpcRecord
    local record = {
        faction = faction,
        role = role,
        toughness = 200,
        handle = handle --[[@as ConstructHandle]],
        entity = ship,
        body = assert(ship:get(env.PhysicsComponents.RigidBody)):getRigidBody(),
        pilot = NpcComponents.Pilot(role, Config.game.npc.roles[role]),
        cargo = { count = 0, capacity = 20 },
        label = role,
        labelEntry = label --[[@as WorldLabel]],
    }
    npcs.records[#npcs.records + 1] = record
    npcs.byEntity[ship] = record
    return record
end

print("1. Deathless Bulkhead")
do
    local ship, defense, health = shipWith(0, { "Deathless Bulkhead" })
    local meridian, game = gameWith(ship)
    PlayerFleet:reset()
    Deception.update(meridian, 0.1)
    defense:setCurrentShield(0)
    health:setCurrentHealth(0)
    check(not health:isDestroyed() and health:getCurrentHealth() <= health:getMaxHealth() * 0.05, "a killing blow leaves a sliver of hull")
    local sliver = health:getCurrentHealth()
    health:setCurrentHealth(-500)
    check(health:getCurrentHealth() == sliver, "and nothing after it counts while the ship holds together")
    for _ = 1, 20 do Deception.update(meridian, 0.1) end
    local here = assert(meridian:shipPosition())
    local away = math.sqrt(here.x ^ 2 + here.y ^ 2 + here.z ^ 2)
    check(away > 100 and GravityWellSystem:depthAt(here) <= 0 and game.arrivalGrace == true,
        string.format("then it is thrown clear, out of any well (%.0f km)", away * 10))
    Deception.update(meridian, 0.1)
    health:setCurrentHealth(0)
    check(health:isDestroyed(), "the next one kills: it is spent until a station")

    local plain, _, hull = shipWith(0, {})
    Deception.update((gameWith(plain)), 0.1)
    hull:setCurrentHealth(0)
    check(hull:isDestroyed(), "without one a ship dies as ever")
end

print("2. Falseface Beacon")
do
    local ship = shipWith(0, { "Falseface Beacon" })
    local meridian, game, npcs = gameWith(ship)
    local pirate = npcAt(npcs, 2, "pirate", Factions.Pirate)
    pirate.pilot:pushAction(Attack(ship))
    local ok = AbilitySystem:trigger(ship, "falseFace", meridian)
    check(not ok and game.targetable, "refused while a ship is attacking")
    pirate.pilot.actions = {}
    check(AbilitySystem:trigger(ship, "falseFace", meridian) and Deception.masked(meridian) and not game.targetable,
        "passes for another ship")
    npcs:setPlayerVisibility(false, 1, Deception.masked(meridian))
    local seen = false
    for _, contact in ipairs(npcs:contacts()) do if contact.entity == ship then seen = true end end
    check(not seen, "no pilot picks it out")
    game.playerBattery = { isFiring = function() return true end }
    Deception.update(meridian, 0.1)
    check(not Deception.masked(meridian) and game.targetable, "its own guns give it away")
end

print("3. Silence Engine")
do
    local ship = shipWith(0, { "Silence Engine" })
    local meridian, _, npcs = gameWith(ship)
    local near = npcAt(npcs, 5, "pirate", Factions.Pirate)
    local far = npcAt(npcs, 12, "pirate", Factions.Pirate)
    local reach = (near.pilot.stats.detectRange or 6) * (near.pilot.stats.sensor or 1) * 1.5
    check(AbilitySystem:trigger(ship, "silence", meridian) and Deception.silencedScale(near) == 0.5
        and Deception.silencedScale(far) == 1 and Deception.sensorScale(meridian) == 0.5,
        "halves the sensors of every ship within 60 km, and its own")
    near.body:setPos(Position(reach * 0.75, 0, 0))
    check(not npcs:canSee(near, ship), "a ship three quarters of its reach away loses sight of you")
    meridian.simTime = 200
    check(npcs:canSee(near, ship), "and finds you again once it ends")
end

print("4. Conjoined Fate")
do
    local ship = shipWith(0, { "Conjoined Fate" })
    local meridian, game, npcs = gameWith(ship)
    local prey = npcAt(npcs, 3, "pirate", Factions.Pirate)
    check(not AbilitySystem:trigger(ship, "conjoinedFate", meridian), "needs a locked ship")
    game.target = prey.entity
    check(AbilitySystem:trigger(ship, "conjoinedFate", meridian) and (prey._interdictedUntil or 0) > Engine:getTime()
        and GravityWellSystem:interdictor(meridian) == prey, "holds both ships out of warp")
    AbilitySystem:update(ship, 21)
    check(Deception.tethered(meridian) == nil and prey.tethered == nil, "for 20 s")
end

print("5. Censer Array and Vesper Bell")
do
    local ship = shipWith(0, { "Censer Array", "Vesper Bell" })
    local meridian, _, npcs = gameWith(ship)
    PlayerCargo:reset()
    local resin = assert(Items:getByName("Censer Resin"))
    check(not AbilitySystem:trigger(ship, "censer", meridian), "Censer Array: nothing without resin")
    PlayerCargo:get():add(resin.id, 2)
    check(AbilitySystem:trigger(ship, "censer", meridian) and PlayerCargo:count(resin.id) == 1
        and math.abs(Deception.signature(meridian) - 0.45) < 1e-6, "Censer Array: one resin, seen from 55% less far")

    local lurker = npcAt(npcs, 25, "pirate", Factions.Pirate)
    local beyond = npcAt(npcs, 40, "pirate", Factions.Pirate)
    check(AbilitySystem:trigger(ship, "vesperBell", meridian) and Deception.revealed(meridian, lurker)
        and not Deception.revealed(meridian, beyond), "Vesper Bell: names every ship within 300 km")
    check(lurker.quietUntil ~= nil, "Vesper Bell: and they hear it")
end

print("6. Passive ones")
do
    local ship = shipWith(0, { "Crowsight Array", "Hushbox", "Black Ledger" })
    local meridian, _, npcs = gameWith(ship)
    local fighter = npcAt(npcs, 900, "pirate", Factions.Pirate)
    check(not Deception.revealed(meridian, fighter), "Crowsight Array: a ship at peace stays unknown")
    fighter.pilot:pushAction(Attack(ship))
    check(Deception.revealed(meridian, fighter), "Crowsight Array: a ship that is fighting shows, however far")
    check(Deception.hushed(meridian, { x = 5, y = 0, z = 0 }) and not Deception.hushed(meridian, { x = 7, y = 0, z = 0 }),
        "Hushbox: distress calls within 60 km")
    fighter.cargo = { itemId = assert(Items:getByName("Censer Resin")).id, count = 10, capacity = 20 }
    local lines = assert(Deception.ledger(meridian, fighter))
    check(lines[1]:match("^cargo: .*%d") ~= nil and lines[2]:match("^bounty: ") ~= nil,
        "Black Ledger: " .. table.concat(lines, ", "))
    check(Deception.ledger((gameWith((shipWith(0, {})))), fighter) == nil, "Black Ledger: nothing without one")
end

print("7. Dread Standard")
do
    local ship = shipWith(0, { "Dread Standard" })
    local meridian, _, npcs = gameWith(ship, 5)
    local ran, whole, hurt = 0, 0, 40
    for i = 1, hurt do
        local record = npcAt(npcs, 1 + i * 0.01, "pirate", Factions.Pirate)
        record.pilot:pushAction(Attack(ship))
        assert(record.entity:get(CoreComponents.Health)):setCurrentHealth(50)
    end
    local fresh = npcAt(npcs, 1, "pirate", Factions.Pirate)
    fresh.pilot:pushAction(Attack(ship))
    for _ = 1, 5 do Deception.update(meridian, 1.1) end
    for _, record in ipairs(npcs.records) do
        if record.fleeAt then if record == fresh then whole = whole + 1 else ran = ran + 1 end end
    end
    check(ran > hurt * 0.2 and ran < hurt * 0.7 and whole == 0,
        string.format("some weaker ships run once hurt, asked once each (%d of %d), and none unhurt", ran, hurt))
end

print("8. Dead Man's Covenant")
do
    local meridian = gameWith((shipWith(0, { "Dead Man's Covenant" })))
    PlayerCargo:reset()
    PlayerFactories:reset()
    local resin = assert(Items:getByName("Censer Resin"))
    PlayerCargo:get():add(resin.id, 9)
    PlayerCargo:get():addHot(resin.id, 3, 500)
    ---@type table<string, string>
    local at = { key = "home", label = "Home" }
    local dock = at --[[@as StationDock]]
    check(Deception.sendHome(meridian, dock) == 5 and PlayerFactories:hangar("home"):count(resin.id) == 5,
        "half of each stack reaches storage")
    check(PlayerFactories:hangar("home"):hotCount(resin.id, 100) == 3, "stolen goods arrive just as hot")
    check(Deception.sendHome((gameWith((shipWith(0, {})))), dock) == nil, "nothing without one signed")
end

print(string.format("\ntest-deception: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
