-- What a virtual ship's modules do (`DormantShipSystem`), told to its power (`ShipPower`) at each of its
-- decisions, since the systems that run its engines and weapons in the scene pass it by. Its shield, its mining
-- laser and its drone bay are told by their own systems, as in the scene.
-- Design: doc/script/presence.md

local Registry = require("Core.ECS.Registry")
local Constructs = require("Modules.Constructs.Components")
local Physics = require("Modules.Physics.Components")
local ShipFit = require("Modules.Fitting.ShipFit")
local ShipPower = require("Modules.Fitting.ShipPower")

local VirtualWork = {}

---@param a Entity
---@param b Entity
---@param range number game units
---@return boolean
local function isWithin(a, b, range)
    local bodyA, bodyB = a:get(Physics.RigidBody), b:get(Physics.RigidBody)
    bodyA, bodyB = bodyA and bodyA:getRigidBody(), bodyB and bodyB:getRigidBody()
    return bodyA ~= nil and bodyB ~= nil and bodyA:getPos():distance(bodyB:getPos()) <= range
end

---The target a ship with a fighting job fires at from where it is: hostile, armed (a raid's prey is held up,
---not shot) and within `range`.
---@param ship Entity
---@param range number game units
---@return Entity|nil
function VirtualWork.foeOf(ship, range)
    local combat = ship:get(require("Modules.Factions.Components").CombatAgent)
    local target = combat and combat.target and Registry:getEntityById(combat.target)
    if not target or not target:get(Constructs.WeaponControl) then return nil end
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    if not FactionManager:engages(FactionManager:factionOf(ship), target, ship) then return nil end
    return isWithin(ship, target, range) and target or nil
end

---How hard its head order has a ship's engines work, 0 to 1: all they can on its way somewhere, a patrol or
---after a leader; within `beside` of that one as the leader's own do, which waits or flies on; and not at all
---with no order, in a port or by a station that takes it along.
---@param ship Entity
---@param beside number game units
---@return number
local function engineWork(ship, beside)
    local Nav = require("Modules.Navigation").Components
    local queue = ship:get(Nav.OrderQueue)
    local headId = queue and queue:head()
    local order = headId and Registry:getEntityById(headId)
    if not order or order:get(Nav.OrderStatus):hasEnded() then return 0 end
    local follow = order:get(Nav.FollowOrder)
    local leader = follow and Registry:getEntityById(follow:getLeaderEntityId())
    if leader and isWithin(ship, leader, beside) then
        local power = ShipPower.of(leader)
        return power and power:askedOf("engine") or 0
    end
    return (leader or order:get(Nav.MoveToOrder) or order:get(Nav.PatrolOrder)) and 1 or 0
end

---Tells a virtual ship's power what its engines and its weapons do now, and gives the ship what its modules come
---to when that has changed. One that fights works its engines all they can, as its maneuvers in the scene would,
---and recharges its capacitor.
---@param ship Entity
---@param fights boolean
---@param beside number How near its leader it flies with it, game units
function VirtualWork.report(ship, fights, beside)
    local power = ShipPower.of(ship)
    if not power then return end
    power:ask("engine", fights and 1 or engineWork(ship, beside))
    power:ask("capacitor", fights and 1 or 0)
    if power:balance(0) then ShipFit.refresh(ship) end
end

return VirtualWork
