local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local Components          = require("Modules.Navigation.Components")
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
    ship:add(Components.NavAgent(slot, ship:get(ConstructComponents.FlightProfile)))
    local maxSpeed = ship:get(Components.MaxSpeed)
    if maxSpeed then NavSpeedCaps.limit(nav, slot, maxSpeed:getSpeed()) end
    if ship:get(Components.NoseOnCourse) then nav:setNoseOnCourse(slot, true) end
    return true
end

---Whether the ship needs a new agent, because its flight limits aren't the ones its agent was made with. The world
---keeps those, so it steers the ship by thrust it no longer has. A plan being flown is worth keeping for limits that
---come and go, as they do while the reactor can't feed the engines all the time, so those have to last.
---@param ship Entity
---@param dt number Seconds since the last call
---@return boolean
function NavAgents.outdated(ship, dt)
    local agent = ship:get(Components.NavAgent)
    return agent ~= nil and agent:isOutdated(ship:get(ConstructComponents.FlightProfile), dt)
end

---Removes the agents whose ship is gone or out of the physics world (virtual), before the world steps:
---it panics if an agent's body has left.
---@param world NavWorldComponent
function NavAgents.dropLost(world)
    local DormantShips = require("Modules.Presence").DormantShips
    for slot, shipId in world:slots() do
        local ship = Registry:getEntityById(shipId)
        if not ship then
            world:getNav():removeAgent(slot)
            NavSpeedCaps.forget(slot)
            world:unassign(slot)
        elseif DormantShips:isDormant(ship) or not OrderGoals.bodyOf(ship) or not world:getNav():hasBody(slot) then
            -- A ship whose body has left the physics world (gone virtual, its order ended or not),
            -- or left and came back as a new body, leaves the world too: the step reads every
            -- agent's body. Its order attaches it again from the body it has now.
            NavAgents.detach(world, ship)
        end
    end
end

return NavAgents
