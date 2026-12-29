-- What damage does to a ship's modules, in a running game: the default scenario with its economy, and a
-- frigate held still away from it all.
-- - What reaches the hull wears the working module nearest to where it strikes, from any side, as much as the
--   hull's loss says; a shield that holds keeps it off. A shot and a beam, kept on its target, do the same.
-- - Half a module gives half of what it did: a shield, thrust, a sensor's sensitivity, a reactor's output. The
--   ship has it a moment after the hit, and at once when a module breaks. A broken one is offline: it draws
--   nothing and gives nothing.
-- - What strikes nowhere in particular wears them all in time, and a hull with nothing left to break takes hits.
-- - Hits all over a larger warship or a hauler go through its shield and armor first. Then they reach its engines and
--   what is inside, and none of it breaks from a scratch, however small it is beside the engines.
-- - A mining laser the player found wears, breaks and is mended as any other, and stays the one it is.
-- - A ship that loses one of its two drone bays keeps the drones of the other.
-- - A worn drone bay loses drones, and builds them again once it is mended, also one whose drones don't fight.
-- - A crew patches worn modules with the hull, to 80% at most: a broken one works again, one that has more keeps it.
--   The debug menu's repair makes them whole.
-- - A docked ship's modules mend, a flying one's don't, also those a crew has patched; its hull and armor are left
--   as they are.
-- - A convoy's ship comes out of a jump with the modules it went in with.
-- - The wreck of a destroyed ship knows its modules' health.
-- - The game's save keeps the wear of the player's ship, its found laser's too, and what the wreck knows.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Fitting/ModuleDamageTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/fitting.md

local Scenarios = require('Config.Scenarios')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Registry = require('Core.ECS.Registry')
local CoreComponents = require('Modules.Core.Components')
local Constructs = require('Modules.Constructs.Components')
local BeamEntity = require('Modules.Constructs.Entities.BeamEntity')
local BeamSystem = require('Modules.Constructs.Systems.BeamSystem')
local ProjectileSystem = require('Modules.Constructs.Systems.ProjectileSystem')
local WeaponBattery = require('Modules.Constructs.Systems.WeaponBattery')
local Convoys = require('Modules.Convoys.Components')
local ConvoyShips = require('Modules.Convoys.Managers.ConvoyShips')
local Docking = require('Modules.Docking.Components')
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local Drones = require('Modules.Drones.Components')
local LaserDesigns = require('Modules.Economy.Managers.LaserDesigns')
local Economy = require('Modules.Economy.Components')
local CombatTacticsSystem = require('Modules.Factions.Systems.CombatTacticsSystem')
local Fitting = require('Modules.Fitting')
local Physics = require('Modules.Physics.Components')
local Salvage = require('Modules.Salvage.Components')
local WreckSystem = require('Modules.Salvage.Systems.WreckSystem')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local DamageDefs = require('Shared.Definitions.ModuleDamageDefs')
local PowerDefs = require('Shared.Definitions.PowerDefs')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local HullClasses = require('Shared.Economy.HullClasses')
local DamageChain = require('Shared.Helpers.DamageChain')
local BeamRegistry = require('Shared.Registries.BeamRegistry')
local ProjectileRegistry = require('Shared.Registries.ProjectileRegistry')
local DevCheats = require('Shared.Tools.DevCheats')
local GameSave = require('States.GameSave')
local Game = require('States.App.LTheoryRedux')

---@class ModuleDamageTest: LimitTheoryRedux
local ModuleDamageTest = Subclass("ModuleDamageTest", Game)

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'ModuleDamageTest')

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
ModuleDamageTest.autostartScenario = scenario
ModuleDamageTest.autostartSeed = 1

local ModuleDamage, ShipFit = Fitting.ModuleDamage, Fitting.ShipFit
local ShipModule, ShipPower = Fitting.ShipModule, Fitting.ShipPower
local SLOT, WRECK_NAME = "test-module-damage", "Test Loss"
local SETTLE_FRAMES = 60
-- Where the frigate is held: above the player's ship. How far off a shot starts, and the seconds it flies.
local ABOVE_M, SHOT_M, SHOT_S, STRIKES_WITHIN_S = 60000, 3000, 0.4, 5
-- Hits from random sides, and hits from nowhere in particular.
local SIDES, NOWHERE = 200, 600
-- Larger warships and a working ship, the hits that take the whole of one's hull, and the share of it none of its
-- modules breaks before when they land all over it.
local SHIPS, HITS = { "Corvette", "Destroyer", "Cruiser", "Battleship", "Dreadnought", "Hauler" }, 200
local HOLDS = 0.15
-- A mining laser the player found.
local FOUND = { model = "found:damage", name = "Orrin Dynamics Rockbiter", maker = "Orrin Dynamics",
    archetype = "Rockbiter", revision = 1, year = 60, price = 0, rangeM = 1200, rate = 2, burnS = 14, rechargeS = 5 }
-- How long a wreck may take to be left, how long a ship lies docked, and how soon a bay has its drones again when
-- it builds one each half second (simulated seconds).
local LOST_WITHIN_S, DOCKED_S, BUILT_WITHIN_S = 90, 6, 10
-- How far a crew patches its ship, and seconds of rest that are enough for all of that.
local PATCHED, LONG_REST_S = 0.8, 60

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function ModuleDamageTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("ModuleDamageTest: ok: " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ModuleDamageTest: FAILED: " .. what, ...)
    end
    return ok
end

local function near(a, b, off) return math.abs(a - b) <= (off or 1e-6) * math.max(1, math.abs(b)) end

---Lets the game run until `done` says so, at most `seconds` (simulated); all of them when nil.
local function wait(seconds, done)
    local waited = 0
    while waited < seconds do
        if done and done() then return true end
        waited = waited + coroutine.yield()
    end
    return done == nil or not not done()
end

local function slotsOf(ship) return ship:get(Fitting.Components.Slots) end

---The first slot of that type with a module, and the module.
local function slotOf(ship, slotType)
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        local module = slotsOf(ship):getModule(slot.id)
        if slot.type == slotType and module then return slot.id, module end
    end
    error("no module in a slot of type " .. slotType)
end

---Every slot with a module.
local function fitted(ship)
    local list = {}
    for _, slot in ipairs(slotsOf(ship):getSlots()) do
        local module = slotsOf(ship):getModule(slot.id)
        if module then list[#list + 1] = { slot = slot, module = module } end
    end
    return list
end

local function whole(ship)
    local sum = 0
    for _, entry in ipairs(fitted(ship)) do sum = sum + entry.module.health.max end
    return sum
end

---The share of its health a module loses with `damage` of the ship's hull.
local function wearFor(ship, damage)
    return damage / ship:get(CoreComponents.Health):getMaxHealth() * #fitted(ship) * DamageDefs.share
end

---Where a slot is in the world.
local function placeOf(ship, slot)
    local p = slot.position
    return ship:get(Physics.RigidBody):toWorldScaled(Vec3f(p.x, p.y, p.z))
end

---Whether no module is nearer to a place in the world than the one in the slot `id`, by where the slots are in
---it. A ship's two engines can be as near.
local function isNearest(ship, id, at)
    local least, own = math.huge, nil
    for _, entry in ipairs(fitted(ship)) do
        local d = placeOf(ship, entry.slot):distance(at)
        least = math.min(least, d)
        if entry.slot.id == id then own = d end
    end
    return own ~= nil and own <= 1.0001 * least
end

---The ids of the slots whose modules aren't whole, as text, and the shares of their health they lack, together.
local function worn(ship)
    local ids, lost = {}, 0
    for _, entry in ipairs(fitted(ship)) do
        local condition = ShipModule.condition(entry.module)
        if condition < 1 then ids[#ids + 1], lost = entry.slot.id, lost + 1 - condition end
    end
    return table.concat(ids, " "), lost
end

---Makes the frigate whole again: hull, modules, and no shield or armor in the way.
function ModuleDamageTest:renew()
    local ship = self.frigate.root
    ShipFit.repairModules(ship, 1)
    local health, defense = ship:get(CoreComponents.Health), ship:get(Constructs.Defense)
    health:setCurrentHealth(health:getMaxHealth())
    defense:setShieldRegen(0)
    defense:setCurrentShield(0)
    defense:setCurrentArmor(0)
end

---A still ship above the player's, turned some way; `offsetM` metres beside that place.
---@param offsetM number
---@param kindName string|nil A frigate when nil
function ModuleDamageTest:place(offsetM, kindName)
    kindName = kindName or "Frigate"
    local kind, hull = ShipKinds[kindName], HullClasses:sizeOf(kindName)
    local p = self.playerShip:get(Physics.RigidBody):getRigidBody():getPos()
    local handle = self.constructManager:createShip({ seed = 5791, shipType = Enums.ShipType.Fighter, config = {
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName), hull = hull,
        scale = Config.game.shipHulls.scale[hull], loadout = kindName, isKinematic = true,
        position = Position(p.x + metres(offsetM), p.y + metres(ABOVE_M), p.z),
        rotation = Quat.FromAxisAngle(Vec3f(0.6, 0, 0.8), 1.1),
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"],
    } })
    local health = handle.root:get(CoreComponents.Health)
    health:setMaxHealth(kind.hullHealth)
    health:setCurrentHealth(kind.hullHealth)
    -- For a shot to meet it.
    handle.root:add(Constructs.Targetable("debug", kind.sizeClass))
    return handle
end

function ModuleDamageTest:testSides()
    local ship, rng = self.frigate.root, RNG.Create(583)
    local c, radius = self.frigate.rigidBody:getPos(), self.frigate.bodyComponent:getRadius()
    local off, amiss, seen = 0, 0, {}
    for _ = 1, SIDES do
        self:renew()
        local x, y, z = rng:getUniform() * 2 - 1, rng:getUniform() * 2 - 1, rng:getUniform() * 2 - 1
        local k = radius / math.max(1e-3, math.sqrt(x * x + y * y + z * z))
        local at = Position(c.x + x * k, c.y + y * k, c.z + z * k)
        DamageChain.deal(ship, 100, nil, nil, nil, at)
        local got, lost = worn(ship)
        seen[got] = true
        if not isNearest(ship, got, at) then off = off + 1 end
        if not near(lost, wearFor(ship, 100)) then amiss = amiss + 1 end
    end
    local kinds = 0
    for _ in pairs(seen) do kinds = kinds + 1 end
    self:check(off == 0, "a hit wears the module nearest to it (%d of %d wrong)", off, SIDES)
    self:check(amiss == 0, "as much as the hull's loss says (%d of %d wrong)", amiss, SIDES)
    self:check(kinds > 2, "hits from all sides reach %d modules", kinds)

    self:renew()
    ship:get(Constructs.Defense):setCurrentShield(1000)
    DamageChain.deal(ship, 900, nil, nil, nil, c)
    self:check(worn(ship) == "", "a shield that holds keeps a hit off the modules (%s)", (worn(ship)))
    ship:get(Constructs.Defense):setCurrentShield(100)
    DamageChain.deal(ship, 300, nil, nil, nil, c)
    local _, lost = worn(ship)
    self:check(near(lost, wearFor(ship, 200)), "one that breaks lets the rest through (%.2f)", lost)
end

---A random place on the rounded box a ship's hull fills, in the world.
local function onHull(ship, rng)
    local body = ship:get(Physics.RigidBody)
    local box, c = body:getBoundingBoxLocal(), body:getPos()
    local x, y, z = rng:getUniform() * 2 - 1, rng:getUniform() * 2 - 1, rng:getUniform() * 2 - 1
    local k = 0.5 / math.max(1e-3, math.sqrt(x * x + y * y + z * z))
    local d = body:getRot():mulV(Vec3f(
        (box.upperx + box.lowerx) / 2 + (box.upperx - box.lowerx) * k * x,
        (box.uppery + box.lowery) / 2 + (box.uppery - box.lowery) * k * y,
        (box.upperz + box.lowerz) / 2 + (box.upperz - box.lowerz) * k * z))
    return Position(c.x + d.x, c.y + d.y, c.z + d.z)
end

---Takes the whole of a ship's hull with hits all over it.
---@return table<string, integer> hits How many the slots of a kind took
---@return integer reached The modules hit
---@return integer broken The modules that broke
---@return integer|nil first The hits until the first one did
local function batter(ship, rng)
    local health, hits, seen = ship:get(CoreComponents.Health), { engine = 0, internal = 0 }, {}
    local reached, broken, first = 0, 0, nil
    for i = 1, HITS do
        local id = ModuleDamage.strike(ship, health:getMaxHealth() / HITS, onHull(ship, rng))
        local slot = id and slotsOf(ship):getSlot(id)
        if slot then
            hits[slot.kind], reached = hits[slot.kind] + 1, reached + (seen[id] and 0 or 1)
            seen[id] = true
            if ShipModule.condition(slotsOf(ship):getModule(id)) == 0 then broken, first = broken + 1, first or i end
        end
    end
    return hits, reached, broken, first
end

function ModuleDamageTest:testShips()
    local rng = RNG.Create(1475)
    for _, kindName in ipairs(SHIPS) do
        local handle = self:place(-20000, kindName)
        local ship = handle.root
        local defense, hull = ship:get(Constructs.Defense), ship:get(CoreComponents.Health):getMaxHealth()
        local shield, armor = defense:getCurrentShield(), defense:getArmor()
        DamageChain.deal(ship, 0.999 * (shield + armor))
        self:check(shield > 0 and defense:getCurrentShield() < 0.01 * shield and worn(ship) == "",
            "%s: its shield takes %g and its armor %g before its hull of %g", kindName, shield, armor, hull)
        local modules, hits, reached, broken, first = #fitted(ship), batter(ship, rng)
        self:check(hits.engine > 0 and hits.internal > 0 and reached > modules / 2, "%s: %d hits reach its engines, %d"
            .. " what is inside, %d of its %d modules in all", kindName, hits.engine, hits.internal, reached, modules)
        self:check(broken < modules / 2 and (first or HITS) > HOLDS * HITS,
            "the first breaks at %.0f%% of its hull, %d by the end", 100 * (first or HITS) / HITS, broken)
        ShipFit.refresh(ship)
        self:check(Constructs.FlightProfile.ProfileOf(ship).thrustForward > 0, "and what is left still flies")
        self.constructManager:destroy(handle)
        coroutine.yield()
    end
end

---Turns the frigate so that `way` of its hull (+z its stern, -z its bow) faces the shooter, at +x.
function ModuleDamageTest:face(way)
    self.frigate.rigidBody:setRot(Quat.FromRotateTo(Vec3f(0, 0, way), Vec3f(1, 0, 0)))
    for _ = 1, 3 do coroutine.yield() end
end

function ModuleDamageTest:shoot(damage)
    local c, reach = self.frigate.rigidBody:getPos(), self.frigate.bodyComponent:getRadius() + metres(SHOT_M)
    local visual = ProjectileRegistry:get(Enums.Weapon.Projectile.IonBolt).visual
    local shooter = self.shooter.root
    local record = ProjectileSystem:newShot({ source = shooter, sourceShip = shooter,
        position = Position(c.x + reach, c.y, c.z), velocity = Vec3f(-reach / SHOT_S, 0, 0), damage = damage,
        lifetime = 4 * SHOT_S, visual = visual })
    table.insert(self.launcher.projectiles, record)
    ProjectileSystem:launch(self.launcher, record)
    return wait(STRIKES_WITHIN_S, function() return worn(self.frigate.root) ~= "" end)
end

---A laser held on the frigate's middle for `seconds` of its own time.
function ModuleDamageTest:burn(seconds)
    local effect = BeamRegistry:get(Enums.Weapon.Beam.Laser)
    local target = self.frigate
    local entity = BeamEntity(1, {}, { source = self.shooter.root, target = target.root, effect = effect,
        damagePerSecond = 100, duration = 100, targetPoint = target.rigidBody:getPos() })
    local record = { entity = entity, component = entity:get(Constructs.Beam), sourceBody = self.shooter.rigidBody }
    local state = { beams = { record }, world = self.world, removeBeam = WeaponBattery.removeBeam }
    for _ = 1, math.floor(seconds / 0.02) do BeamSystem:update(state, 0.02) end
    state:removeBeam(1)
end

---Checks that what struck the frigate wore the one module nearest to where its hull was met.
---@return number How far astern the module is, in the hull's mesh
function ModuleDamageTest:checkStruck(what)
    local ship, at = self.frigate.root, self.struckAt
    local id = worn(ship)
    local slot = slotsOf(ship):getSlot(id)
    local c, radius = self.frigate.rigidBody:getPos(), self.frigate.bodyComponent:getRadius()
    self:check(at ~= nil and at.x > c.x and Position(at.x, at.y, at.z):distance(c) <= 1.01 * radius,
        "%s meets the hull on the side it comes from", what)
    self:check(at ~= nil and slot ~= nil and isNearest(ship, id, Position(at.x, at.y, at.z)),
        "%s wears the module nearest to that (%s)", what, id)
    self.struckAt = nil
    return slot and slot.position.z or 0
end

function ModuleDamageTest:testWeapons()
    -- Where each hit on a hull is said to strike.
    local strike = ModuleDamage.strike
    ModuleDamage.strike = function(ship, damage, at)
        if ship.id == self.frigate.root.id then self.struckAt = at end
        return strike(ship, damage, at)
    end
    local shots, beams = {}, {}
    for _, side in ipairs({ { name = "stern", way = 1 }, { name = "bow", way = -1 } }) do
        self:face(side.way)
        self:renew()
        self:shoot(200)
        shots[side.name] = self:checkStruck("a shot at the " .. side.name)
        self:renew()
        self:burn(1)
        beams[side.name] = self:checkStruck("a beam held on the " .. side.name)
    end
    ModuleDamage.strike = strike
    self:check(shots.stern > shots.bow and beams.stern > beams.bow, "the modules worn are apart (%.2f and %.2f)",
        shots.stern - shots.bow, beams.stern - beams.bow)
end

---Hits the module in the slot of that type until it has `share` of its health left, and lets that count.
function ModuleDamageTest:wearTo(slotType, share)
    local ship = self.frigate.root
    self:renew()
    local id, module = slotOf(ship, slotType)
    local perHull = wearFor(ship, 1)
    local at = placeOf(ship, slotsOf(ship):getSlot(id))
    -- One that is to break is hit a little harder than it takes.
    local hit = share > 0 and 1 - share or 1.01
    DamageChain.deal(ship, hit / perHull, nil, nil, nil, at)
    self:check(near(ShipModule.condition(module), share, 1e-4), "the %s is at %.2f of its health (%.4f)", slotType,
        share, ShipModule.condition(module))
    return id
end

function ModuleDamageTest:testStats()
    local ship = self.frigate.root
    local defense, power = ship:get(Constructs.Defense), ShipPower.of(ship)
    self:renew()
    local shield, output = defense:getMaxShield(), power:getOutput()
    local class = Constructs.FlightProfile.ProfileOf(ship).thrustForward
    local sensitivity = ShipFit.sensorDials(ship).sensitivity
    local engines = 0
    for _, slot in ipairs(slotsOf(ship):getSlots()) do engines = engines + (slot.type == "engine" and 1 or 0) end

    self:wearTo("shield", 0.5)
    self:check(near(defense:getMaxShield(), shield), "a hit counts a moment later")
    wait(2 * DamageDefs.foldS)
    self:check(near(defense:getMaxShield(), shield / 2, 1e-3), "half a generator gives half the shield (%g of %g)",
        defense:getMaxShield(), shield)
    self:wearTo("engine", 0.5)
    wait(2 * DamageDefs.foldS)
    local thrust = Constructs.FlightProfile.ProfileOf(ship).thrustForward
    self:check(near(thrust, class * (1 - 0.5 / engines), 1e-3), "half of one of %d engines is that much less thrust"
        .. " (%.3f)", engines, thrust / class)
    self:wearTo("sensor", 0.5)
    wait(2 * DamageDefs.foldS)
    self:check(near(ShipFit.sensorDials(ship).sensitivity, sensitivity / 2, 1e-3), "half a sensor hears half as much")
    self:wearTo("reactor", 0.5)
    wait(2 * DamageDefs.foldS)
    self:check(near(power:getOutput(), output / 2, 1e-3), "half a reactor gives half its output (%g of %g MW)",
        power:getOutput(), output)

    self:renew()
    local id = slotOf(ship, "shield")
    self:check(power:drawOf(id) > 0, "a whole generator draws power (%g MW)", power:drawOf(id))
    local load = power:getLoad()
    self:wearTo("shield", 0)
    coroutine.yield()
    coroutine.yield()
    self:check(defense:getMaxShield() == 0 and power:stateOf(id) == "offline", "a broken one is offline at once (%s)",
        tostring(power:stateOf(id)))
    self:check(power:drawOf(id) == 0 and power:getLoad() < load, "it draws nothing (%g MW, the ship %g of %g)",
        power:drawOf(id), power:getLoad(), load)
    DamageChain.deal(ship, 100, nil, nil, nil, placeOf(ship, slotsOf(ship):getSlot(id)))
    local ids = worn(ship)
    self:check(ids ~= id and ids:find(id, 1, true) ~= nil, "the next hit there wears another (%s)", ids)
end

function ModuleDamageTest:testNowhere()
    local ship = self.frigate.root
    self:renew()
    local health = ship:get(CoreComponents.Health)
    for _ = 1, NOWHERE do
        DamageChain.deal(ship, 5)
        health:setCurrentHealth(health:getMaxHealth())
    end
    local ids, lost = worn(ship)
    local count = select(2, ids:gsub("%S+", ""))
    self:check(count == #fitted(ship), "hits from nowhere wear all modules in time (%d of %d)", count, #fitted(ship))
    self:check(near(lost, wearFor(ship, 5 * NOWHERE), 1e-3), "and lose none of what they do (%.2f of %.2f)", lost,
        wearFor(ship, 5 * NOWHERE))
    for _, entry in ipairs(fitted(ship)) do ShipFit.setHealth(ship, entry.slot.id, 0) end
    health:setCurrentHealth(1000)
    DamageChain.deal(ship, 100)
    self:check(health:getCurrentHealth() == 900, "a ship of broken modules is hit as any other")
    local thrust = Constructs.FlightProfile.ProfileOf(ship).thrustForward
    self:check(thrust > 0, "and still limps (%.3f)", thrust)
    self:renew()
    -- A flown ship's modules start up again once its reactor feeds them.
    wait(PowerDefs.resetS + 1)
    self:check(ShipFit.wearOf(ship) == nil and Constructs.FlightProfile.ProfileOf(ship).thrustForward > 2 * thrust,
        "mended, it flies again")
end

---What a crew does for its ship between fights.
function ModuleDamageTest:testRest()
    local ship = self.frigate.root
    self:renew()
    local health, power = ship:get(CoreComponents.Health), ShipPower.of(ship)
    local shield, shieldModule = slotOf(ship, "shield")
    local sensor, sensorModule = slotOf(ship, "sensor")
    health:setCurrentHealth(0.3 * health:getMaxHealth())
    ShipFit.setHealth(ship, shield, 0)
    ShipFit.setHealth(ship, sensor, 0.9 * sensorModule.health.max)
    local offline = power:stateOf(shield) == "offline"
    CombatTacticsSystem:patch(ship, 1)
    local first = ShipModule.condition(shieldModule)
    self:check(first > 0 and first < PATCHED, "a second of rest patches a broken module (%.2f)", first)
    wait(PowerDefs.resetS + 1)
    self:check(offline and power:stateOf(shield) ~= "offline" and ship:get(Constructs.Defense):getMaxShield() > 0,
        "it was offline and works again (%s)", tostring(power:stateOf(shield)))
    CombatTacticsSystem:patch(ship, LONG_REST_S)
    self:check(near(ShipModule.condition(shieldModule), PATCHED) and near(health:getCurrentHealth(), PATCHED
        * health:getMaxHealth()), "a long rest patches it and the hull to %.2f", ShipModule.condition(shieldModule))
    local ids = worn(ship)
    self:check(near(ShipModule.condition(sensorModule), 0.9) and #ids == #shield + 1 + #sensor,
        "a module that has more keeps it, and whole ones stay whole (%s)", ids)
    ShipFit.setHealth(ship, shield, 0.5 * shieldModule.health.max)
    CombatTacticsSystem:patch(ship, LONG_REST_S)
    self:check(near(ShipModule.condition(shieldModule), PATCHED), "modules are patched under a hull that needs none")
    local defense = ship:get(Constructs.Defense)
    ShipFit.setHealth(ship, shield, 0)
    DevCheats.repair(ship)
    wait(PowerDefs.resetS + 1)
    self:check(ShipFit.wearOf(ship) == nil and near(defense:getMaxShield(), shieldModule.stats.maxShield),
        "the debug menu's repair makes them whole, a broken shield too (%g)", defense:getMaxShield())
end

---A frigate's strike drones, and the builders of an industry ship, which never leave their bay.
---A dreadnought has its strike drones in two bays.
function ModuleDamageTest:testDrones()
    for _, kindName in ipairs({ "Frigate", "Dreadnought", "IndustryShip" }) do
        local handle = self:place(-20000, kindName)
        local ship = handle.root
        local bay, bays = ship:get(Drones.DroneBay), {}
        for _, entry in ipairs(fitted(ship)) do
            if entry.slot.type == "dronebay" then
                bays[#bays + 1] = entry
                entry.module.stats.rebuildS = 0.5
            end
        end
        local drones, id, most = bay.aboard, bays[1].slot.id, bays[1].module.health.max
        self:check(drones > 0 and drones == bay.capacity, "%s: %d drones in %d bay(s)", kindName, drones, #bays)
        ShipFit.setHealth(ship, id, most / 2)
        self:check(bay.aboard == drones - math.ceil(drones / #bays / 2), "half a bay holds half of its own (%d left)",
            bay.aboard)
        ShipFit.repairModules(ship, 1)
        self:check(wait(BUILT_WITHIN_S, function() return bay.aboard == drones end), "%s: mended, it builds them again"
            .. " (%d)", kindName, bay.aboard)
        ShipFit.setHealth(ship, id, 0)
        local others = drones - drones / #bays
        self:check(bay.aboard == others and (others == 0 or bay.on), "a broken bay holds none (%d left)", bay.aboard)
        for _, entry in ipairs(bays) do ShipFit.setHealth(ship, entry.slot.id, 0) end
        self:check(bay.aboard == 0 and bay.capacity == 0, "and with none left there are no drones")
        ShipFit.repairModules(ship, 1)
        self:check(wait(PowerDefs.resetS + BUILT_WITHIN_S, function() return bay.aboard == drones end),
            "but mended, it builds them all (%d)", bay.aboard)
        self.constructManager:destroy(handle)
        coroutine.yield()
    end
end

---The mining laser in a ship's slot, whether it is `FOUND`, and what the ship mines with (nil when it doesn't).
local function laserOf(ship)
    local id, module = slotOf(ship, "mining")
    local laser = ship:get(Economy.MiningLaser)
    return id, module, module.stats.model == FOUND.model and module.maker == FOUND.maker
        and module.archetype == FOUND.archetype and module.year == FOUND.year, laser and laser:getModel()
end

function ModuleDamageTest:testFoundLaser()
    local handle = self:place(-10000, "Miner")
    local ship = handle.root
    LaserDesigns.clear()
    LaserDesigns.add(FOUND)
    ShipFit.swapLasers(ship, FOUND.model)
    local id, module, found, minesWith = laserOf(ship)
    self:check(found and minesWith == FOUND.model, "a miner mines with a found laser")
    local at = placeOf(ship, slotsOf(ship):getSlot(id))
    local perHull = wearFor(ship, 1)
    DamageChain.deal(ship, 0.5 / perHull, true, nil, nil, at)
    self:check(near(ShipModule.condition(module), 0.5, 1e-4), "a hit wears it (%.2f)", ShipModule.condition(module))
    DamageChain.deal(ship, 0.51 / perHull, true, nil, nil, at)
    wait(2 * DamageDefs.foldS)
    id, module, found, minesWith = laserOf(ship)
    self:check(ShipModule.condition(module) == 0 and minesWith == nil and found and ShipFit.lasersOf(ship) == 1,
        "it breaks, and the miner still has it (%s)", id)
    ShipFit.repairModules(ship, 0.8)
    wait(PowerDefs.resetS + 1)
    id, module, found, minesWith = laserOf(ship)
    self:check(near(ShipModule.condition(module), 0.8) and found and minesWith == FOUND.model,
        "mended to %.2f, it mines again (%s)", ShipModule.condition(module), id)
    self.constructManager:destroy(handle)
    coroutine.yield()
end

function ModuleDamageTest:testDock()
    local station
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if entry.entity:get(Docking.DockingPorts) then station = entry.entity break end
    end
    local owner = SpawnerSystem:getFactions()[1].leader
    local ship = SpawnerSystem:spawnAgent({ kind = "Hauler", owner = owner, economy = false, name = WRECK_NAME,
        position = SpawnerSystem:besideStation(station, 40) })
    -- As a ship of the economy is given its hold.
    ship:get(Economy.Inventory):setCapacity(ShipKinds.Hauler.capacity)
    wait(0.5)
    local docking = ship:add(Docking.Docking(station.id, 1))
    docking:setPhase(Enums.DockingPhase.Docked)
    DockingSystem:holdBody(ship)
    self:renew()
    local flying = self.frigate.root
    local engine, pod = slotOf(ship, "engine"), slotOf(ship, "cargo")
    local health, defense = ship:get(CoreComponents.Health), ship:get(Constructs.Defense)
    local hold = ship:get(Economy.Inventory):getCapacity()
    health:setCurrentHealth(health:getMaxHealth() / 2)
    defense:setMaxArmor(100)
    defense:setCurrentArmor(40)
    ShipFit.setHealth(ship, engine, 0)
    ShipFit.setHealth(ship, pod, 0)
    ShipFit.setHealth(flying, slotOf(flying, "engine"), 0)
    self:check(ship:get(Economy.Inventory):getCapacity() < hold, "a hauler with a broken pod holds less")
    wait(DOCKED_S)
    local mended = ShipModule.condition(slotsOf(ship):getModule(engine))
    local want = DamageDefs.mendPerS * DOCKED_S
    self:check(DockingSystem:isDocked(ship) and mended > 0.6 * want and mended < 1.4 * want,
        "docked for %d s, its engine is at %.3f", DOCKED_S, mended)
    self:check(ShipModule.condition(select(2, slotOf(flying, "engine"))) == 0, "a flying ship's isn't")
    CombatTacticsSystem:patch(ship, LONG_REST_S)
    self:check(near(ShipModule.condition(slotsOf(ship):getModule(engine)), PATCHED), "its crew gets it to %.2f",
        ShipModule.condition(slotsOf(ship):getModule(engine)))
    health:setCurrentHealth(health:getMaxHealth() / 2)
    Fitting.Systems.ModuleHealth:mend(1 / DamageDefs.mendPerS)
    self:check(ShipFit.wearOf(ship) == nil and near(ship:get(Economy.Inventory):getCapacity(), hold),
        "in time the dock makes all whole, and the hold as big")
    self:check(health:getCurrentHealth() == health:getMaxHealth() / 2 and defense:getArmor() == 40,
        "its hull and armor are as they were")
    local restored, most = ShipFit.repairModules(ship, 1)
    self:check(restored == 0 and most == whole(ship), "and there is nothing left to mend")
    DockingSystem:release(ship)
    return ship, owner
end

---@param ship Entity
---@param owner Entity
---@return Entity ship The one that came out of the jump
function ModuleDamageTest:testConvoy(ship, owner)
    local engine = slotOf(ship, "engine")
    local _, module = slotOf(ship, "engine")
    ShipFit.setHealth(ship, engine, module.health.max * 0.3)
    ShipFit.setHealth(ship, slotOf(ship, "sensor"), 0)
    local was, at = ShipFit.wearOf(ship), ship:get(Physics.RigidBody):getRigidBody():getPos()
    at = Position(at.x, at.y, at.z)
    ship:add(Convoys.Member("module damage test", "cargo", 1))
    local record = ConvoyShips.take(ship, true)
    local out = record and ConvoyShips.put("module damage test", owner, { record }, function() return at end)[1]
    if not self:check(out ~= nil, "a hauler jumps with a convoy") then return ship end
    out:remove(Convoys.Member)
    local now, same = ShipFit.wearOf(out) or {}, true
    for id, share in pairs(was) do same = same and now[id] ~= nil and near(now[id], share) end
    self:check(same and now[engine] ~= nil, "its engine and sensor are as they were (%.2f)", now[engine] or 1)
    return out
end

---A frigate with a worn plate and part of its armor left, through a jump.
---@param at Position
---@param owner Entity
function ModuleDamageTest:testConvoyPlate(at, owner)
    local key = "module damage test plate"
    local ship = SpawnerSystem:spawnAgent({ kind = "Frigate", owner = owner, economy = false, position = at })
    local plate, module = slotOf(ship, "armor")
    ShipFit.setHealth(ship, plate, module.health.max * 0.5)
    local defense = ship:get(Constructs.Defense)
    local most = defense:getMaxArmor()
    defense:setCurrentArmor(most * 0.6)
    ship:add(Convoys.Member(key, "guard", 1))
    local record = ConvoyShips.take(ship, true)
    local out = record and ConvoyShips.put(key, owner, { record }, function() return at end)[1]
    if not self:check(out ~= nil, "a frigate jumps with a convoy") then return end
    defense = out:get(Constructs.Defense)
    self:check(near(defense:getMaxArmor(), most) and near(defense:getArmor(), most * 0.6),
        "half a plate comes out with the armor it had left (%g of %g)", defense:getArmor(), defense:getMaxArmor())
    -- Off with another convoy.
    ConvoyShips.take(out, true)
end

---The lost hauler's wreck.
local function wreckOf()
    for _, wreck in ipairs(WreckSystem:getWrecks()) do
        local data = Registry:hasEntity(wreck) and wreck:get(Salvage.Wreck)
        if data and data:getName() == "Wreck of " .. WRECK_NAME then return data end
    end
    return nil
end

---Destroys the ship and checks what its wreck knows; returns the slot of its worn engine and its health.
function ModuleDamageTest:testWreck(ship)
    local engine, module = slotOf(ship, "engine")
    local health = ship:get(CoreComponents.Health)
    -- Its last hit is on its reactor.
    DamageChain.deal(ship, health:getCurrentHealth(), true, nil, nil,
        placeOf(ship, slotsOf(ship):getSlot((slotOf(ship, "reactor")))))
    local left, reactor = module.health.current, select(2, slotOf(ship, "reactor")).health.current
    local reactorSlot = slotOf(ship, "reactor")
    self:check(wait(LOST_WITHIN_S, wreckOf), "the destroyed hauler leaves a wreck")
    local modules = wreckOf() and wreckOf():getModules() or {}
    self:check(modules[engine] ~= nil and modules[engine].health == left and modules[reactorSlot].health == reactor
        and modules[engine].design == module.blueprint, "which knows its modules' health (engine %.1f)",
        modules[engine] and modules[engine].health or -1)
    return engine, left
end

function ModuleDamageTest:testSave(wreckEngine, wreckLeft)
    local ship = self.playerShip
    ShipFit.repairModules(ship, 1)
    local engine, module = slotOf(ship, "engine")
    ShipFit.setHealth(ship, engine, module.health.max * 0.4)
    local capacitor = slotOf(ship, "capacitor")
    ShipFit.setHealth(ship, capacitor, 0)
    ShipFit.swapLasers(ship, FOUND.model)
    LaserDesigns.swapped("MkI", FOUND.model)
    local laser, laserModule = laserOf(ship)
    ShipFit.setHealth(ship, laser, laserModule.health.max * 0.6)
    local thrust = Constructs.FlightProfile.ProfileOf(ship).thrustForward
    self:check(self:saveGame(SLOT, { name = "ModuleDamageTest", now = true }), "the game is saved")
    while self.saveJob do coroutine.yield() end
    ShipFit.repairModules(ship, 1)
    self:check(self:requestLoad(GameSave.path(SLOT)), "and loaded")
    coroutine.yield()

    ship = self.playerShip
    local wear = ShipFit.wearOf(ship) or {}
    self:check(near(wear[engine] or 1, 0.4) and wear[capacitor] == 0, "the player's engine and capacitor are as worn"
        .. " (%.2f, %.2f)", wear[engine] or 1, wear[capacitor] or 1)
    self:check(near(Constructs.FlightProfile.ProfileOf(ship).thrustForward, thrust, 1e-3),
        "and give the ship as little (%.3f of %.3f)", Constructs.FlightProfile.ProfileOf(ship).thrustForward, thrust)
    self:check(ShipPower.of(ship):stateOf(capacitor) == "offline", "the capacitor is still offline")
    local _, mended, found, minesWith = laserOf(ship)
    self:check(found and minesWith == FOUND.model and near(ShipModule.condition(mended), 0.6),
        "its found laser is the one it was, and as worn (%.2f)", ShipModule.condition(mended))
    local data = wreckOf()
    local modules = data and data:getModules() or {}
    self:check(modules[wreckEngine] ~= nil and near(modules[wreckEngine].health, wreckLeft),
        "the wreck still knows its modules")
end

function ModuleDamageTest:run()
    for _ = 1, SETTLE_FRAMES do coroutine.yield() end
    self.frigate, self.shooter = self:place(0), self:place(10000)
    self.launcher = {
        name = "test launcher", projectiles = {}, removeProjectile = WeaponBattery.removeProjectile,
        removeProjectileRecord = WeaponBattery.removeProjectileRecord,
    }
    for _ = 1, SETTLE_FRAMES do coroutine.yield() end
    self:testSides()
    self:testStats()
    self:testNowhere()
    self:testShips()
    self:testWeapons()
    self:testRest()
    self:testDrones()
    self:testFoundLaser()
    local ship, owner = self:testDock()
    self:testConvoyPlate(SpawnerSystem:besideStation(SpawnerSystem:getStations()[1].entity, 60), owner)
    ship = self:testConvoy(ship, owner)
    local engine, left = self:testWreck(ship)
    self.launcher = nil
    self.constructManager:destroy(self.frigate)
    self.constructManager:destroy(self.shooter)
    self:testSave(engine, left)
end

function ModuleDamageTest:onInput(data)
    Game.onInput(self, data)
    if self.finished or not self.playerShip or self.loadJob then return end
    self.script = self.script or coroutine.create(function() self:run() end)
    local dt = data:deltaTime()
    if self.launcher then ProjectileSystem:update(self.launcher, dt) end
    local ok, err = coroutine.resume(self.script, dt)
    if not ok then self:check(false, "%s", debug.traceback(self.script, err)) end
    if ok and coroutine.status(self.script) ~= "dead" then return end
    self.finished = true
    Log.Info("ModuleDamageTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ModuleDamageTest
