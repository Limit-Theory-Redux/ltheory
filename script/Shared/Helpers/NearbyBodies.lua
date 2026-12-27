-- The entities whose bodies lie near a ship, found through the physics query index that avoidance
-- senses through. Design: doc/script/nav/navigation.md

local Registry          = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local clearTable        = require("table.clear")

-- The ship's place, while a query runs.
local centre = Position()

---@class NearbyBodies
local NearbyBodies = {
    -- The collision mask that matches every collision group.
    ALL_GROUPS = 0xFFFFFFFF,
    -- The collision group a jump gate is in, alone (every other body is in all groups): ships collide
    -- with it, but avoidance does not sense it (`ALL_BUT_GATES`), whose sphere round it would close the
    -- mouth a ship flies through.
    GATE_GROUP = 0x40000000,
    -- The collision mask that matches every body but the gates.
    ALL_BUT_GATES = 0xBFFFFFFF,
    -- The collision group a terrain body's sphere is in, alone: ships whose mask leaves it out
    -- (`ALL_BUT_GROUND`) are held over its ground instead (`GroundContactSystem`).
    GROUND_GROUP = 0x20000000,
    ALL_BUT_GROUND = 0xDFFFFFFF,
}

---One body near a ship.
---@class NavNeighbour
---@field entity Entity
---@field distance gameunit From the ship's centre to the neighbour's surface

---The entities whose bodies lie within `radius` of the ship's centre, nearest first. The ship itself is
---left out, and so is a body with no entity. The positions are those of the last physics update.
---@param physics Physics
---@param ship Entity
---@param radius gameunit
---@param filter (fun(entity: Entity, distance: gameunit): boolean)|nil Keeps the neighbours it returns true for
---@return NavNeighbour[]
function NearbyBodies.of(physics, ship, radius, filter)
    local rb = ship:get(PhysicsComponents.RigidBody)
    assert(rb, "NearbyBodies: the ship has no rigid body")
    rb = rb:getRigidBody()
    local found = physics:queryRadius(rb:getPos(), radius, rb, NearbyBodies.ALL_GROUPS)
    local neighbours, seen = {}, {}
    for i = 0, found.len - 1 do
        local id = tonumber(found.ids[i])
        -- A body with several colliders is listed once for each; the nearest comes first.
        if id ~= 0 and not seen[id] then
            seen[id] = true
            local entity = Registry:getEntityById(id)
            local distance = found.distances[i]
            if entity and entity.id ~= ship.id and (not filter or filter(entity, distance)) then
                neighbours[#neighbours + 1] = { entity = entity, distance = distance }
            end
        end
    end
    return neighbours
end

-- The ids `count` has met.
local met = {}

---How many entities `NearbyBodies.of` would list, without the list; it stops counting at `most`.
---@param physics Physics
---@param ship Entity
---@param radius gameunit
---@param filter fun(entity: Entity, distance: gameunit): boolean
---@param most integer
---@return integer
function NearbyBodies.count(physics, ship, radius, filter, most)
    local rb = ship:get(PhysicsComponents.RigidBody)
    assert(rb, "NearbyBodies: the ship has no rigid body")
    rb = rb:getRigidBody()
    rb:getPos(centre)
    local found = physics:queryRadius(centre, radius, rb, NearbyBodies.ALL_GROUPS)
    local n = 0
    clearTable(met)
    for i = 0, found.len - 1 do
        local id = tonumber(found.ids[i])
        if id ~= 0 and id ~= ship.id and not met[id] then
            met[id] = true
            local entity = Registry:getEntityById(id)
            if entity and filter(entity, found.distances[i]) then
                n = n + 1
                if n >= most then break end
            end
        end
    end
    return n
end

---Whether any body, with an entity or not, lies within `radius` of the ship's centre, the ship's own
---excluded. It asks what avoidance's sensing would find, without building the list.
---@param physics Physics
---@param ship Entity
---@param radius gameunit
---@return boolean
function NearbyBodies.anyWithin(physics, ship, radius)
    local rb = ship:get(PhysicsComponents.RigidBody)
    assert(rb, "NearbyBodies: the ship has no rigid body")
    rb = rb:getRigidBody()
    rb:getPos(centre)
    return physics:queryRadius(centre, radius, rb, NearbyBodies.ALL_GROUPS).len > 0
end

return NearbyBodies
