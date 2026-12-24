--[[----------------------------------------------------------------------------
  test-hull-traits: what the lore's hulls do by themselves (hulls.toml
  `traits`), and hulls with a lone gun on the centreline.

  Usage:
      luajit tools/tests/test-hull-traits.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-hull%-traits%.lua$") or "."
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
local ShipFittingSystem = require("Modules.Constructs.Systems.ShipFittingSystem")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local ActionBar = require("Modules.Constructs.Managers.ActionBar")
local Hulls = require("Shared.Registries.Hulls")
local ModuleTraits = require("Modules.Constructs.Systems.ModuleTraits")
local FlightModifierHelper = require("Modules.Constructs.Systems.FlightModifierHelper")
local Factions = require("Modules.NPC.Factions")
local NpcComponents = require("Modules.NPC.Components")
local NpcSystem = require("Modules.NPC.Systems.NpcSystem")

local CarrierBays = require("Modules.Constructs.Managers.CarrierBays")
local Deception = require("Modules.Constructs.Systems.Deception")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local Items = require("Shared.Registries.Items")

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
---@return HullDefinition
local function hull(name) return (assert(Hulls:getByName(name), name)) end

--- A ship flying a hull, with nothing fitted.
---@param name string
---@param role? integer which of its hull's traits
---@return Entity ship, LoadoutComponent loadout
local function flying(name, role)
    PlayerFleet:reset(name)
    local record = assert(PlayerFleet:active())
    record.role = role
    local ship = env.makeMockShip({ name = name, hullClass = "M", moduleSlots = 6, health = 1000, shield = 1000,
        shieldRegen = 10, armor = 0, pos = { x = 0, y = 0, z = 0 } })
    local loadout = assert(ship:get(ConstructComponents.Loadout))
    loadout.trait = PlayerFleet.traitOf(record)
    ShipFittingSystem:apply(ship)
    return ship, loadout
end

---@class (exact) HullTraitTestGame : HeadlessMockGame
---@field npcs NpcSystem

--- A game around `ship`, with an NPC system in it.
---@param ship Entity
---@return Meridian meridian, NpcSystem npcs
local function gameWith(ship)
    AbilitySystem:reset()
    local game = env.makeMockGame({ playerShip = ship, seed = 11, simTime = 100 }) --[[@as HullTraitTestGame]]
    local npcs = NpcSystem(game --[[@as Meridian]])
    npcs:setPlayer(ship)
    game.npcs = npcs
    HeadlessEnv.setGlobal("Meridian", game)
    return game --[[@as Meridian]], npcs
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

---@param a number
---@param b number
---@return boolean
local function near(a, b) return math.abs(a - b) < 1e-3 end

print("1. Traits and the fit")
do
    local _, wisp = flying("Wisp")
    check(wisp:getStat("thrust", 1) == 1.5 and wisp:getStat("turn", 1) == 1.2, "a Wisp flies half as fast again")
    check(#wisp:listAll() == 0, "its trait is no part to take off")
    check(#ActionBar.refs(wisp) == 0, "and nothing to press")
    local _, selkie = flying("Selkie")
    check(table.concat(ActionBar.refs(selkie), " ") == "h:1" and ActionBar.fitting(selkie, "h:1") == selkie.trait,
        "a Selkie's false skin is on the action bar")
    check(selkie:findAbility("falseFace") == selkie.trait and selkie:getStat("hiddenCargo", 0) == 1200,
        "found like a module's, with its hidden hold")
    local _, plain = flying("Harpy")
    check(plain.trait == nil and #ActionBar.refs(plain) == 0, "an older hull has none")
end

print("2. One gun")
do
    local wisp = hull("Wisp")
    check(Hulls.mountCount(wisp) == 1 and Hulls.describe(wisp):find("1×M mounts", 1, true) ~= nil,
        "a Wisp has a single mount")
    check(Hulls.mountCount(hull("Gorgon")) == 4, "a pair is still two")
    check(ShipFittingSystem.formatMountName("fore_outer_center") == "Centerline Bow Outer", "the refit screen says where")
end

print("3. Keening Array")
do
    local ship, loadout = flying("Banshee")
    local meridian, npcs = gameWith(ship)
    check(loadout:getStat("hush", 0) > 0, "it drowns out distress calls")
    check(not AbilitySystem:trigger(ship, "wail", meridian), "nothing to wail at")
    local close, far, friend = npcAt(npcs, 5, "pirate", Factions.Pirate), npcAt(npcs, 8, "pirate", Factions.Pirate),
        npcAt(npcs, 2, "security", Factions.Security)
    check(AbilitySystem:trigger(ship, "wail", meridian), "wails")
    ---@param record NpcRecord
    ---@return number
    local function aim(record) return FlightModifierHelper.jam(record.entity) end
    check(aim(close) == 0.5 and aim(far) == 1 and aim(friend) == 1, "halves the aim of enemies within 60 km, and no one else's")
end

print("4. Stilling Gaze")
do
    local ship = flying("Gorgon")
    local prey = env.makeMockShip({ name = "Prey", pos = { x = 2, y = 0, z = 0 } })
    ModuleTraits.gaze(prey, ship, ModuleTraits.GAZE_TIME / 2)
    check(near(FlightModifierHelper.gaze(prey), 1 - 0.85 / 2), "half the time takes half of it")
    for _ = 1, 10 do ModuleTraits.gaze(prey, ship, 1) end
    check(near(FlightModifierHelper.gaze(prey), 0.15) and near(FlightModifierHelper.abilitySpeedMultiplier(prey), 0.15),
        "never more than 85%")
    assert(prey:get(ConstructComponents.ShipFlightControl)).gazeUntil = Engine:getTime() - 1
    check(FlightModifierHelper.gaze(prey) == 1, "it flies free once out of the beams")
    ModuleTraits.gaze(prey, (flying("Harpy")), 5)
    check(FlightModifierHelper.gaze(prey) == 1, "another hull's beams slow nothing")
end

print("5. Chimera")
do
    local _, gunship = flying("Chimera")
    check(gunship:getStat("weaponDamage", 1) == 1.15, "a gunship to begin with")
    local _, hauler = flying("Chimera", 2)
    check(hauler:getStat("cargoMass", 0) == gunship:getStat("cargoMass", 0) + 6000 and hauler:getStat("weaponDamage", 1) == 1, "or a hauler")
    local ship, mender = flying("Chimera", 3)
    local meridian, npcs = gameWith(ship)
    check(mender:findAbility("mend") ~= nil and not AbilitySystem:trigger(ship, "mend", meridian), "or a repair ship: nothing hurt")
    local friend, foe = npcAt(npcs, 1, "security", Factions.Security), npcAt(npcs, 1, "pirate", Factions.Pirate)
    ---@type HealthComponent[]
    local hulls = {}
    for i, entity in ipairs({ ship, friend.entity, foe.entity }) do
        hulls[i] = assert(entity:get(CoreComponents.Health))
        hulls[i]:setCurrentHealth(hulls[i]:getMaxHealth() * 0.5)
    end
    check(AbilitySystem:trigger(ship, "mend", meridian), "welds")
    check(near(hulls[1]:getCurrentHealth() / hulls[1]:getMaxHealth(), 0.7)
        and near(hulls[2]:getCurrentHealth() / hulls[2]:getMaxHealth(), 0.7)
        and near(hulls[3]:getCurrentHealth() / hulls[3]:getMaxHealth(), 0.5), "itself and its friends, not its enemies")
end

print("6. Roc")
do
    local ship, loadout = flying("Roc")
    local meridian, npcs = gameWith(ship)
    check(loadout:findAbility("launchBays") ~= nil, "it has bays")
    ---@param self NpcSystem
    ---@param role string
    ---@param at NpcPoint|Position
    ---@return NpcRecord|nil
    npcs.spawn = function(self, role, at) return npcAt(self, at.x, role, Factions.Player) end
    check(AbilitySystem:trigger(ship, "launchBays", meridian) and #CarrierBays.out == 2, "two fighters go out")
    local first, second = CarrierBays.out[1], CarrierBays.out[2]
    check(assert(assert(first.assignment).escort)() == npcs.player, "and guard the ship that sent them")
    check(not AbilitySystem:trigger(ship, "launchBays", meridian), "the bays need a moment")
    AbilitySystem:reset()
    local realDead, realAlive = NpcSystem.isDead, NpcSystem.isAlive
    ---@param record NpcRecord
    ---@return boolean
    NpcSystem.isDead = function(_, record) return record == first end
    ---@param record NpcRecord
    ---@return boolean
    NpcSystem.isAlive = function(_, record) return record ~= first end
    CarrierBays.update(meridian)
    local record = assert(PlayerFleet:active())
    check(#CarrierBays.out == 1 and CarrierBays.out[1] == second and record.baysEmpty == 1, "a lost one leaves its bay empty")
    ---@type NpcRecord|nil
    local taken
    ---@param gone NpcRecord
    npcs.remove = function(_, gone) taken = gone end
    check(AbilitySystem:trigger(ship, "launchBays", meridian) and taken == second and #CarrierBays.out == 0, "the same command calls the other back")
    AbilitySystem:reset()
    check(AbilitySystem:trigger(ship, "launchBays", meridian) and #CarrierBays.out == 1, "and only that one can go out again")
    CarrierBays.refill(meridian)
    check(#CarrierBays.out == 0 and record.baysEmpty == nil, "until docking fills the bays")
    NpcSystem.isDead, NpcSystem.isAlive = realDead, realAlive
end

print("7. Cyclops")
do
    local cyclops = hull("Cyclops")
    check(cyclops.sockets[1].centre == true and cyclops.sockets[1].mountSizeClass == Enums.Weapon.MountSizeClass.C and cyclops.sockets[1].arc == 80,
        "one capital gun on the centreline, facing forward")
    local ship, loadout = flying("Cyclops")
    local meridian = gameWith(ship)
    -- (`fitStat` belongs to the game's state, which this mock is not)
    ---@param stat string
    ---@param base number
    ---@return number
    meridian.fitStat = function(_, stat, base) return loadout:getStat(stat, base) end
    local body = assert(ship:get(env.PhysicsComponents.RigidBody)):getRigidBody()
    local ahead = body:getRot():getForward()
    ---@param by number
    ---@return NpcPoint
    local function along(by) return { x = ahead.x * by, y = ahead.y * by, z = ahead.z * by } end
    check(Deception.astern(meridian, along(-3)) and not Deception.astern(meridian, along(3)), "it can't see behind itself")
    --- Something to aim at, `by` ahead.
    ---@param by number
    ---@return WeaponContact
    local function contactAt(by)
        local at = along(by)
        return { id = ship.id, entity = ship, body = body, enabled = true, team = "", sizeClass = "", label = "",
            healthFraction = 1, frame = 0, position = Position(at.x, at.y, at.z) }
    end
    local contacts = { contactAt(-3), contactAt(3) }
    ---@type table<string, RigidBody>
    local battery = { shipBody = body }
    local origin = Position(0, 0, 0)
    local turret = ConstructComponents.Turret("m", origin, { weaponId = 1, yawMin = -math.rad(80), yawMax = math.rad(80) })
    local reach = WeaponBattery.inArc(battery --[[@as WeaponBattery]], turret, origin, contacts)
    check(#reach == 1 and reach[1] == contacts[2], "its gun looks only for what is ahead")
    check(#WeaponBattery.inArc(battery --[[@as WeaponBattery]], ConstructComponents.Turret("n", origin, { weaponId = 1 }), origin, contacts) == 2,
        "any other gun turns all the way round")
end

print("8. Nidhogg")
do
    local ship, loadout = flying("Nidhogg")
    local meridian = gameWith(ship)
    check(loadout:getStat("shroudedHold", 0) == 1, "raw remnant keeps in its hold")
    local at = Position(0, 0, 0)
    meridian.shipPosition = function() return at end
    local raw, water = assert(Items:getByName("Raw Remnant")), assert(Items:getByName("Stillwater"))
    local refined = assert(Items:getByName("Refined Remnant"))
    local depth, realDepth = 0, GravityWellSystem.depthAt
    GravityWellSystem.depthAt = function() return depth end
    ResourceZones.zones = {}
    check(not AbilitySystem:trigger(ship, "riftRefine", meridian), "an empty hold refines nothing")
    PlayerCargo:add(raw.id, 27)
    PlayerCargo:add(water.id, 54)
    depth = 0.4
    check(not AbilitySystem:trigger(ship, "riftRefine", meridian) and PlayerCargo:count(raw.id) == 27, "nor does it work in gravity")
    depth = 0
    check(AbilitySystem:trigger(ship, "riftRefine", meridian) and PlayerCargo:count(refined.id) == 8
        and PlayerCargo:count(raw.id) == 15 and PlayerCargo:count(water.id) == 30, "four batches in open space")
    AbilitySystem:reset()
    local Rifts = require("Modules.Exploration.Managers.Rifts")
    local realAt = Rifts.at
    ---@type table<string, string>
    local rift = { kind = "rift" }
    Rifts.at = function() return rift --[[@as ResourceZone]], 1 end
    check(AbilitySystem:trigger(ship, "riftRefine", meridian) and PlayerCargo:count(refined.id) == 20, "half as much again beside a rift")
    Rifts.at, GravityWellSystem.depthAt = realAt, realDepth
end

print(string.format("\ntest-hull-traits: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
