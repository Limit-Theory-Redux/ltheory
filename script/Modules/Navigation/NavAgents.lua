local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local Components          = require("Modules.Navigation.Components")
local PresenceComponents  = require("Modules.Presence.Components")
local NavAgentHelper      = require("Shared.Helpers.NavAgentHelper")
local NavSpeedCaps        = require("Shared.Helpers.NavSpeedCaps")
local OrderGoals          = require("Shared.Helpers.OrderGoals")

---The ships' agents in the navigation world: each is given its slot in it, and taken out again.
---Design: doc/script/nav/navigation.md
local NavAgents = {}

---Takes a ship's agent out of the world. The control input is not touched: whoever owns it now
---(or, when the last order ends, the ownership system) resets it.
---@param world NavWorldComponent
---@param ship Entity
function NavAgents.detach(world, ship)
    local agent = ship:get(Components.NavAgent)
    if not agent then return end
    world:getNav():removeAgent(agent:getSlot())
    NavSpeedCaps.forget(agent:getSlot())
    world:unassign(agent:getSlot())
    ship:remove(Components.NavAgent)
    ship:remove(Components.NavRate)
end

---Gives a ship an agent in the world, if it has none.
---@param world NavWorldComponent
---@param ship Entity
---@param rb RigidBody
---@return boolean attached Whether the ship got a new agent (false: it had one)
function NavAgents.attach(world, ship, rb)
    if ship:get(Components.NavAgent) then return false end
    local nav = world:getNav()
    local slot = NavAgentHelper.addShip(nav, ship, rb)
    world:reserve(nav:slotCount())
    world:assign(slot, ship.id)
    ship:add(Components.NavAgent(slot, ship:get(ConstructComponents.FlightProfile), NavAgentHelper.boostOf(ship)))
    local maxSpeed = ship:get(Components.MaxSpeed)
    if maxSpeed then NavSpeedCaps.limit(nav, slot, maxSpeed:getSpeed()) end
    if ship:get(Components.NoseOnCourse) then nav:setNoseOnCourse(slot, true) end
    return true
end

---Whether the ship needs a new agent, because its flight limits or its boost aren't the ones its agent was made with.
---The world keeps those, so it steers the ship by thrust it no longer has. Boost counts at once. A plan being flown
---is worth keeping for limits that come and go, as they do while the reactor can't feed the engines all the time, so
---those have to last. Call it in every step of an order: it counts how long they have.
---@param ship Entity
---@param dt number Seconds since the last call
---@return boolean
function NavAgents.outdated(ship, dt)
    local agent = ship:get(Components.NavAgent)
    if not agent then return false end
    -- (Asked first in any case: it counts.)
    local worn = agent:isOutdated(ship:get(ConstructComponents.FlightProfile), dt)
    return worn or agent:getBoost() ~= NavAgentHelper.boostOf(ship)
end

---Removes the agents whose ship is gone or virtual, before the world steps. A body that has left the
---physics world in another way, the step finds (`dropLostBodies`).
---@param world NavWorldComponent
function NavAgents.dropLost(world)
    for slot, shipId in world:slots() do
        local ship = Registry:getEntityById(shipId)
        if not ship then
            world:getNav():removeAgent(slot)
            NavSpeedCaps.forget(slot)
            world:unassign(slot)
        elseif ship:get(PresenceComponents.Dormant) or not OrderGoals.bodyOf(ship) then
            -- A ship gone virtual leaves the world, its order ended or not.
            NavAgents.detach(world, ship)
        end
    end
end

---Removes the agents for which the last step found a body gone, their own or the one their behaviour
---tracked: it left the physics world, or left and came back as a new body. The ship's order attaches
---it again, and gives it its behaviour from the bodies there are then.
---@param world NavWorldComponent
function NavAgents.dropLostBodies(world)
    local lost = world:getLost()
    for slot, shipId in world:slots() do
        if lost[slot] then
            local ship = Registry:getEntityById(shipId)
            if ship then NavAgents.detach(world, ship) end
        end
    end
end

return NavAgents
