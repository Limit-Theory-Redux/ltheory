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

print(string.format("\ntest-hull-traits: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
