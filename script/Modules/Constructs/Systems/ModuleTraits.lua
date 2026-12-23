local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local CombatLog = require("Modules.Constructs.Systems.CombatLog")
local Units = require("Shared.Units")

--- What passive modules do beyond raising a stat: an engine that pushes
--- harder as the hull fails, plating that returns a hit, a shield that lends
--- itself to an escort. Each is a stat of its own (FittingDefinition.Stat), so
--- ShipFittingSystem adds it up and the refit screen lists it like any other;
--- this file is where those stats act.
---
--- Allocation-free for a ship with none of them fitted, which is nearly every
--- ship: a hit reads a few stats and leaves.
---@class (exact) ModuleTraitState
---@field learned table<string, number> weapon class -> share of its damage now shrugged off
---@field darkUntil number|nil sim time Mournveil works again
---@field history { shield: number, hull: number }[] once a second, newest last
---@field sampleIn number seconds to the next sample

---@class (exact) ModuleTraits
---@field state table<LoadoutComponent, ModuleTraitState>
---@field VEIL_SHARE number
---@field VEIL_DARK number
---@field THORN_REACH number
---@field LEARN_OVER number
---@field WARHORN_REACH number
---@field WARHORN_TIME number
---@field HISTORY integer
---@field GAZE_TIME number
---@field GAZE_LINGER number
---@field incoming fun(target: Entity, damage: number, classKey: string|nil): number
---@field struck fun(target: Entity, source: Entity|nil, damage: number)
---@field gaze fun(target: Entity, source: Entity|nil, held: number)
---@field thrustScale fun(ship: Entity, depth: number): number
---@field onKill fun(ship: Entity, game: Meridian)
---@field onSalvage fun(ship: Entity, units: integer)
---@field update fun(ship: Entity, dt: number)
---@field past fun(ship: Entity, seconds: number): { shield: number, hull: number }|nil
---@field swornMount fun(loadout: LoadoutComponent): string|nil
local ModuleTraits = {
    -- (weak: a ship's state goes with its loadout)
    state = setmetatable({}, { __mode = "k" }),
}

--- Mournveil: the share of shield and hull together a hit has to threaten, and
--- how long the veil is dark after.
ModuleTraits.VEIL_SHARE = 0.15
ModuleTraits.VEIL_DARK = 120
--- Thornward: how close an attacker has to be to be hurt.
ModuleTraits.THORN_REACH = Units.km(25)
--- Ashen Mantle: how much damage, in full shield-and-hulls of the ship, teaches it everything.
ModuleTraits.LEARN_OVER = 0.75
--- Warhorn: how far it carries, and for how long.
ModuleTraits.WARHORN_REACH = Units.km(30)
ModuleTraits.WARHORN_TIME = 12
--- Overdue Clock: how many seconds back the ship's state is remembered.
ModuleTraits.HISTORY = 12
--- A Gorgon's stare: how long in the beams takes everything it can, and how
--- long a ship stays slowed once out of them.
ModuleTraits.GAZE_TIME = 3
ModuleTraits.GAZE_LINGER = 3

---@param ship Entity|nil
---@return LoadoutComponent|nil
local function loadoutOf(ship)
    return ship and ship.get and ship:get(ConstructComponents.Loadout) or nil
end

---@param loadout LoadoutComponent
---@return ModuleTraitState
local function stateOf(loadout)
    local st = ModuleTraits.state[loadout]
    if not st then
        st = { learned = {}, history = {}, sampleIn = 0 }
        ModuleTraits.state[loadout] = st
    end
    return st
end

---@param ship Entity
---@param text string
---@param color number[]
local function tellPlayer(ship, text, color)
    if Meridian and Meridian.playerShip == ship and Meridian.logMessage then Meridian:logMessage(text, color) end
end

---@return number
local function simTime()
    return Meridian and Meridian.simTime or 0
end

--- A ship's shield and hull together, at their fullest.
---@param ship Entity
---@return number
local function toughness(ship)
    local defense = ship:get(ConstructComponents.Defense)
    local health = ship:get(CoreComponents.Health)
    return math.max(1, (defense and defense:getMaxShield() or 0) + (health and health:getMaxHealth() or 0))
end

--- What a target's own modules, and the ship lending it shields, leave of a
--- hit before its shield and armor take it.
---@param target Entity
---@param damage number
---@param classKey string|nil the weapon class that hit (WeaponClassData)
---@return number damage
function ModuleTraits.incoming(target, damage, classKey)
    local loadout = loadoutOf(target)
    if loadout then
        if loadout:getStat("mournveil", 0) > 0 and damage >= toughness(target) * ModuleTraits.VEIL_SHARE then
            local st = stateOf(loadout)
            local now = simTime()
            if now >= (st.darkUntil or 0) then
                st.darkUntil = now + ModuleTraits.VEIL_DARK
                tellPlayer(target, string.format("Mournveil swallowed the hit. It works again in %d s.",
                    ModuleTraits.VEIL_DARK), { 0.70, 0.62, 0.95 })
                return 0
            end
        end
        local most = loadout:getStat("learnedResist", 0)
        if most > 0 and classKey then
            local learned = stateOf(loadout).learned
            local known = learned[classKey] or 0
            local step = damage / (toughness(target) * ModuleTraits.LEARN_OVER) * most
            damage = damage * (1 - known)
            learned[classKey] = math.min(most, known + step)
            -- What it learns about one weapon it forgets about the others
            for other, share in pairs(learned) do
                if other ~= classKey then learned[other] = math.max(0, share - step) end
            end
        end
    end

    -- Hollow Crown: the flagship's shield stands in once the escort's is down
    local flight = target:get(ConstructComponents.ShipFlightControl)
    local patron = flight and flight.shieldPatron
    if patron and patron:isValid() then
        local own = target:get(ConstructComponents.Defense)
        local lent = patron:get(ConstructComponents.Defense)
        if lent and own and own:getCurrentShield() <= 0 and lent:getCurrentShield() > 0 then
            local taken = math.min(damage, lent:getCurrentShield())
            lent:setCurrentShield(lent:getCurrentShield() - taken)
            damage = damage - taken
        end
    end
    return damage
end

--- Thornward: part of a hit comes back at an attacker who is close.
---@param target Entity
---@param source Entity|nil
---@param damage number what was thrown at the target
function ModuleTraits.struck(target, source, damage)
    local loadout = loadoutOf(target)
    local share = loadout and loadout:getStat("thorns", 0) or 0
    if share <= 0 or damage <= 0 or not source or source == target or not source:isValid() then return end
    local health = source:get(CoreComponents.Health)
    if not health or health:isDestroyed() then return end
    local at = target:get(PhysicsComponents.Transform)
    local from = source:get(PhysicsComponents.Transform)
    local a, b = at and at:getPos(), from and from:getPos()
    if not a or not b then return end
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    if dx * dx + dy * dy + dz * dz > ModuleTraits.THORN_REACH ^ 2 then return end
    local back = damage * share
    local hull = back
    local defense = source:get(ConstructComponents.Defense)
    if defense then hull = defense:applyDamage(back) end
    if hull > 0 then health:setCurrentHealth(math.max(0, health:getCurrentHealth() - hull)) end
    local targetable = target:get(ConstructComponents.Targetable)
    CombatLog:report(target, targetable and targetable:getTeam() or nil, source, back, hull, health:isDestroyed(),
        nil, "Thornward")
end

--- A Gorgon's beams: the longer they hold a ship, the less it can fly or turn.
---@param target Entity
---@param source Entity|nil
---@param held number seconds of beam this hit stands for
function ModuleTraits.gaze(target, source, held)
    local loadout = loadoutOf(source)
    local most = loadout and loadout:getStat("gaze", 0) or 0
    if most <= 0 or held <= 0 or source == target then return end
    local flight = target.get and target:get(ConstructComponents.ShipFlightControl)
    if not flight then return end
    local now = Engine:getTime()
    local left = flight.gazeMult and now <= (flight.gazeUntil or 0) and flight.gazeMult or 1
    flight.gazeMult = math.max(1 - most, left - most * held / ModuleTraits.GAZE_TIME)
    flight.gazeUntil = now + ModuleTraits.GAZE_LINGER
end

--- What a ship's own passive modules make of its thrust this moment.
---@param ship Entity
---@param depth number how deep in a gravity well it is, 0..1
---@return number
function ModuleTraits.thrustScale(ship, depth)
    local loadout = loadoutOf(ship)
    if not loadout then return 1 end
    local scale = 1 + loadout:getStat("wellThrust", 0) * depth
    local spur = loadout:getStat("hullThrust", 0)
    if spur > 0 then
        local health = ship:get(CoreComponents.Health)
        if health then
            scale = scale * (1 + spur * (1 - math.max(0, health:getCurrentHealth()) / math.max(1, health:getMaxHealth())))
        end
    end
    return scale
end

--- The ship shot something down.
---@param ship Entity
---@param game Meridian
function ModuleTraits.onKill(ship, game)
    local loadout = loadoutOf(ship)
    if not loadout then return end
    local fed = loadout:getStat("killShield", 0)
    local defense = ship:get(ConstructComponents.Defense)
    if fed > 0 and defense then
        defense:setCurrentShield(defense:getCurrentShield() + defense:getMaxShield() * fed)
    end
    local horn = loadout:getStat("warhorn", 0)
    if horn > 0 then
        local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
        local CombatStatusHelper = require("Modules.Constructs.Systems.CombatStatusHelper")
        for _, ally in ipairs(CombatStatusHelper.findNearbyAllies(ship, game, ModuleTraits.WARHORN_REACH)) do
            local flight = ally.entity:get(ConstructComponents.ShipFlightControl)
            if flight then
                flight.fireControlTrack = math.max(flight.fireControlTrack or 1, 1 + horn)
                AbilitySystem:hold(ally.entity, "fireControl", ModuleTraits.WARHORN_TIME)
            end
        end
    end
end

--- The ship took `units` out of a wreck.
---@param ship Entity
---@param units integer
function ModuleTraits.onSalvage(ship, units)
    local loadout = loadoutOf(ship)
    local share = loadout and loadout:getStat("salvageHull", 0) or 0
    local health = ship:get(CoreComponents.Health)
    if share <= 0 or units <= 0 or not health or health:isDestroyed() then return end
    health:setCurrentHealth(math.min(health:getMaxHealth(),
        health:getCurrentHealth() + health:getMaxHealth() * share * units))
end

--- Remember the ship's shield and hull, once a second, for the Overdue Clock.
---@param ship Entity
---@param dt number
function ModuleTraits.update(ship, dt)
    local loadout = loadoutOf(ship)
    if not loadout or not loadout:findAbility("overdueClock") then return end
    local st = stateOf(loadout)
    st.sampleIn = st.sampleIn - dt
    if st.sampleIn > 0 then return end
    st.sampleIn = 1
    local defense = ship:get(ConstructComponents.Defense)
    local health = ship:get(CoreComponents.Health)
    st.history[#st.history + 1] = {
        shield = defense and defense:getCurrentShield() or 0,
        hull = health and health:getCurrentHealth() or 0,
    }
    if #st.history > ModuleTraits.HISTORY then table.remove(st.history, 1) end
end

--- The ship's shield and hull `seconds` ago, or as far back as is remembered.
---@param ship Entity
---@param seconds number
---@return { shield: number, hull: number }|nil
function ModuleTraits.past(ship, seconds)
    local loadout = loadoutOf(ship)
    if not loadout then return nil end
    local history = stateOf(loadout).history
    return history[math.max(1, #history - math.floor(seconds))]
end

--- The one mount a Vow Engine leaves speaking: the largest gun fitted, the
--- first by name among equals. Nil when nothing is sworn.
---@param loadout LoadoutComponent
---@return string|nil mountId
function ModuleTraits.swornMount(loadout)
    if loadout:getStat("vow", 0) <= 0 then return nil end
    local SIZE = { s = 1, m = 2, l = 3, c = 4 }
    ---@type string|nil
    local best
    local bestSize = 0
    for mountId in pairs(loadout.weapons) do
        local def = loadout:getWeapon(mountId)
        if def and def.weaponId then
            local size = SIZE[tostring(def.sizeClass or "s"):lower()] or 1
            if size > bestSize or (size == bestSize and best and mountId < best) then
                best, bestSize = mountId, size
            end
        end
    end
    return best
end

return ModuleTraits
