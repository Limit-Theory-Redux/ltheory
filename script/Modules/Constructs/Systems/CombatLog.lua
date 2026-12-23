local FlightRecorder = require("Modules.Constructs.Systems.FlightRecorder")

--- Who hit whom: every hit the weapons land, reported where the damage is
--- applied (ProjectileSystem, BeamSystem) through the firing battery
--- (WeaponBattery:reportDamage), and environmental hazards reported through
--- `reportHazard`. It is the record credit and blame come from: the shooter
--- (or hazard) of each hit, and the cause of the killing blow (the hit that
--- took the target's hull from above zero to zero), exactly.
---
--- Listeners: `onHit(fn)` for every hit, `onKill(fn)` for killing blows,
--- called with an event table:
---   { attacker = Entity|nil (the firing ship), attackerTeam = string|nil,
---     target = Entity, damage = number (before shields),
---     hullDamage = number (what got through), killed = boolean,
---     mountId = string|nil (the mount that fired), weapon = string|nil
---     (its weapon's name), hazard = string|nil (environmental hazard name) }
---@class (exact) CombatLogEvent
---@field attacker Entity|nil
---@field attackerTeam string|nil
---@field target Entity
---@field damage number
---@field hullDamage number
---@field killed boolean
---@field mountId string|nil
---@field weapon string|nil
---@field hazard string|nil

---@class (exact) CombatLogCause
---@field attacker Entity|nil
---@field hazard string|nil
---@field at number

---@class (exact) CombatLog
---@field hitListeners (fun(event: CombatLogEvent))[]
---@field killListeners (fun(event: CombatLogEvent))[]
---@field lastAttacker table<Entity, Entity|nil>
---@field lastCause table<Entity, CombatLogCause|nil>
local CombatLog = {
    hitListeners = {},
    killListeners = {},
    -- target -> the ship that hit it last (weak: entities come and go)
    lastAttacker = setmetatable({}, { __mode = "k" }),
    -- target -> most recent weapon or hazard cause with timestamp (weak keys)
    lastCause = setmetatable({}, { __mode = "k" }),
}

---@param now number|nil
---@return number
local function currentSimTime(now)
    if now ~= nil then return now end
    return Meridian and Meridian.simTime or 0
end

---@param fn fun(event: CombatLogEvent)
function CombatLog:onHit(fn)
    table.insert(self.hitListeners, fn)
end

---@param fn fun(event: CombatLogEvent)
function CombatLog:onKill(fn)
    table.insert(self.killListeners, fn)
end

--- A hit landed.
---@param attacker Entity|nil the firing ship
---@param attackerTeam string|nil
---@param target Entity
---@param damage number before shields
---@param hullDamage number after shields
---@param killed boolean this hit destroyed the target
---@param mountId string|nil the mount that fired
---@param weapon string|nil the name of its weapon
---@param now number|nil optional sim time override
function CombatLog:report(attacker, attackerTeam, target, damage, hullDamage, killed, mountId, weapon, now)
    if not target then return end
    local at = currentSimTime(now)
    self.lastAttacker[target] = attacker
    self.lastCause[target] = {
        attacker = attacker,
        hazard = nil,
        at = at,
    }
    local event = {
        attacker = attacker,
        attackerTeam = attackerTeam,
        target = target,
        damage = damage,
        hullDamage = hullDamage,
        killed = killed,
        mountId = mountId,
        weapon = weapon,
        hazard = nil,
    }
    for _, fn in ipairs(self.hitListeners) do fn(event) end
    if killed then
        for _, fn in ipairs(self.killListeners) do fn(event) end
    end
end

--- Environmental hazard damage landed on `target`, clearing any stale attacker.
---@param target Entity
---@param hazardName string
---@param damage number before shields
---@param hullDamage number after shields
---@param killed boolean this tick destroyed the target
---@param now number|nil optional sim time override
function CombatLog:reportHazard(target, hazardName, damage, hullDamage, killed, now)
    if not target then return end
    local at = currentSimTime(now)
    self.lastAttacker[target] = nil
    self.lastCause[target] = {
        attacker = nil,
        hazard = hazardName,
        at = at,
    }
    local event = {
        attacker = nil,
        attackerTeam = nil,
        target = target,
        damage = damage,
        hullDamage = hullDamage,
        killed = killed,
        mountId = nil,
        weapon = nil,
        hazard = hazardName,
    }
    for _, fn in ipairs(self.hitListeners) do fn(event) end
    if killed then
        for _, fn in ipairs(self.killListeners) do fn(event) end
    end
end

--- Most recent combat or environmental cause of damage on `target`, or nil if
--- none was recorded or it expired past `maxAge` (defaults to FlightRecorder.FIGHT_GAP).
---@param target Entity
---@param now number|nil
---@param maxAge number|nil
---@return CombatLogCause|nil
function CombatLog:getLastCause(target, now, maxAge)
    local cause = target and self.lastCause[target] or nil
    if not cause then return nil end
    local limit = maxAge or FlightRecorder.FIGHT_GAP
    local t = currentSimTime(now)
    if t - cause.at >= limit then return nil end
    return cause
end

--- The ship that hit `target` last (within expiry window), or nil.
---@param target Entity
---@param now number|nil
---@param maxAge number|nil
---@return Entity|nil
function CombatLog:getLastAttacker(target, now, maxAge)
    local cause = self:getLastCause(target, now, maxAge)
    return cause and cause.attacker or nil
end

return CombatLog
