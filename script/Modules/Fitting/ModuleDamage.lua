---What a hit on a ship's hull does to its modules: the working one nearest the impact wears, or a random one,
---the larger the likelier, when it strikes nowhere in particular. A broken module is passed by, and what
---breaks one wears no other. The ship has what its modules come to a moment later (`takeDue`), so a beam
---that hits it every step doesn't fold it every step. A ship built without a loadout has no modules to hit.
---Design: doc/script/fitting.md

local CoreComponents = require("Modules.Core.Components")
local Fitting = require("Modules.Fitting.Components")
local Physics = require("Modules.Physics.Components")
local ShipModule = require("Modules.Fitting.ShipModule")
local Defs = require("Shared.Definitions.ModuleDamageDefs")
local SimRandom = require("Shared.Helpers.SimRandom")

local ModuleDamage = {}

local rng = SimRandom.get("ModuleDamage")

---@type table<integer, number> Ship id -> seconds until it is given what its worn modules come to
local worn = {}

---A place in the world in the space of the ship's hull mesh, where its slots' positions are.
---@param ship Entity
---@param at Position|Vec3f
---@return Vec3f|nil
local function inMesh(ship, at)
    local rigidBody = ship:get(Physics.RigidBody)
    local body = rigidBody and rigidBody:getRigidBody()
    if not body then return nil end
    local p, scale = body:getPos(), body:getScale()
    local v = body:getRot():inverse():mulV(Vec3f(at.x - p.x, at.y - p.y, at.z - p.z))
    return Vec3f(v.x / scale, v.y / scale, v.z / scale)
end

---The working module nearest `place`.
---@param working { id: string, module: ShipModule, position: SlotPosition }[]
---@param place Vec3f
---@return table
local function nearest(working, place)
    local best, least = working[1], math.huge
    for _, entry in ipairs(working) do
        local p = entry.position
        local d = (p.x - place.x) ^ 2 + (p.y - place.y) ^ 2 + (p.z - place.z) ^ 2
        if d < least then best, least = entry, d end
    end
    return best
end

---A random working module, by its size.
---@param working { id: string, module: ShipModule, position: SlotPosition }[]
---@return table
local function anyOf(working)
    local sum = 0
    for _, entry in ipairs(working) do sum = sum + Defs.sizeWeights[entry.module.size] end
    local draw = rng:getUniform() * sum
    for _, entry in ipairs(working) do
        draw = draw - Defs.sizeWeights[entry.module.size]
        if draw < 0 then return entry end
    end
    return working[#working]
end

---Wears a module of `ship` for `damage` its hull took: by a share of its own health, so that a small module of a
---ship with huge engines doesn't break from a scratch.
---@param ship Entity
---@param damage number What the hull lost
---@param at Position|Vec3f|nil Where it was struck, in the world; nil for nowhere in particular
---@return string|nil id The slot of the module that took it; nil when none did
function ModuleDamage.strike(ship, damage, at)
    local slots, health = ship:get(Fitting.Slots), ship:get(CoreComponents.Health)
    if damage <= 0 or not health or not (slots and slots:getBuilt()) then return nil end
    local working, count = {}, 0
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module then
            count = count + 1
            if ShipModule.condition(module) > 0 then
                working[#working + 1] = { id = slot.id, module = module, position = slot.position }
            end
        end
    end
    if #working == 0 then return nil end
    local place = at and inMesh(ship, at)
    local hit = place and nearest(working, place) or anyOf(working)
    local left = hit.module.health
    left.current = math.max(0, left.current - damage / health:getMaxHealth() * count * Defs.share * left.max)
    worn[ship.id] = left.current <= 0 and 0 or worn[ship.id] or Defs.foldS
    return hit.id
end

---The ships whose modules' wear is due to count, `dt` seconds after the last call.
---@param dt number
---@return integer[] ids
function ModuleDamage.takeDue(dt)
    local due = {}
    for id, seconds in pairs(worn) do
        if seconds <= dt then
            due[#due + 1] = id
            worn[id] = nil
        else
            worn[id] = seconds - dt
        end
    end
    return due
end

return ModuleDamage
