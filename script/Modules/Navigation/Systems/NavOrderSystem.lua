local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local Components          = require("Modules.Navigation.Components")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local ControlOwnerSystem  = require("Modules.Constructs.Systems.ControlOwnerSystem")
local NavConfig           = require("Config.Navigation.NavConfig")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local NavAgentHelper      = require("Shared.Helpers.NavAgentHelper")
local PlanFlight          = require("Shared.Helpers.PlanFlight")
local OrderGoals          = require("Shared.Helpers.OrderGoals")
local OrderHandlers       = require("Shared.Helpers.OrderHandlers")
local ProgressWatch       = require("Shared.Helpers.ProgressWatch")
local CostZones           = require("Shared.Helpers.CostZones")
local NavZoneSystem       = require("Modules.Navigation.Systems.NavZoneSystem")
local NavRateSystem       = require("Modules.Navigation.Systems.NavRateSystem")
local WingDrive           = require("Modules.Navigation.Systems.WingDrive")
local Stagger             = require("Shared.Helpers.Stagger")
local NavSpeedCaps        = require("Shared.Helpers.NavSpeedCaps")
local EstimateRequest     = require("Shared.Helpers.EstimateRequest")
local ArrivalFacing       = require("Shared.Helpers.ArrivalFacing")

local Phase   = PlanFlight.Phase
local Status  = Enums.NavOrderStatus
local Failure = Enums.NavOrderFailure

-- The event each end of an order is announced with; the payload is the order's entity id.
local END_EVENTS = {
    [Status.Done]      = "NavOrderDone",
    [Status.Failed]    = "NavOrderFailed",
    [Status.Cancelled] = "NavOrderCancelled",
}

-- The events announced when a running order gives way to one of higher priority, and when it takes
-- the ship back; the payload is the order's entity id.
local TRANSITION_EVENTS = {
    suspended = "NavOrderSuspended",
    resumed   = "NavOrderResumed",
}

-- The events about a running order; the payload is the order's entity id. `NavOrderArrived`: the ship
-- reached the goal (each Patrol point; a MoveTo just before it is done; an Orbit or Follow taking its
-- circle or slot). `NavOrderReplanned`: a plan that was flown is made again. `NavOrderBlocked`: the
-- ship has not come closer to its goal for the stall window (once per stall).
local FLIGHT_EVENTS = {
    arrived   = "NavOrderArrived",
    replanned = "NavOrderReplanned",
    blocked   = "NavOrderBlocked",
}

---@class OrderHead A ship's head order, with what the frame needs of it
---@field order Entity
---@field ship Entity
---@field slot integer The ship's agent
---@field handler OrderHandler|nil Nil for a Hold or a Seek
---@field goal OrderGoal|nil
---@field facing FacingGoalComponent|nil What the nose is to face, when the order says
---@field arrival MoveToOrderComponent|nil The order, when it has an arrival facing that applies
---@field zoneSignature integer `CostZones.signature` of this frame
---@field dt number The frame's length in seconds
---@field drift integer|nil The handler's drift key of this frame; nil for a goal that does not move

local bodyOf = OrderGoals.bodyOf

-- Where the ship at hand is (read in a call, kept by nobody).
local scratchShip = Position()

---@param ship Entity
---@return integer The revision of the ship's cost profile, 0 for a ship without one
local function costProfileRevision(ship)
    local profile = ship:get(Components.CostProfile)
    return profile and profile:getRevision() or 0
end

---Whether orders own the ship's control input, so that the system may write it. A ship that the player
---pilots or that an AI has claimed is not flown by orders.
---@param ship Entity
---@return boolean
local function flownByOrders(ship)
    return ControlOwnerSystem:ownerOf(ship) == Enums.ControlOwner.Orders
        -- A ship without control input (a virtual ship, `DormantShipSystem`) is moved by its own mover.
        and ship:get(ConstructComponents.ControlInput) ~= nil
end

---Takes a ship's agent out of the world. The control input is not touched: whoever owns it now
---(or, when the last order ends, the ownership system) resets it.
---@param world NavWorldComponent
---@param ship Entity
local function detachAgent(world, ship)
    local agent = ship:get(Components.NavAgent)
    if not agent then return end
    world:getNav():removeAgent(agent:getSlot())
    NavSpeedCaps.forget(agent:getSlot())
    world:unassign(agent:getSlot())
    ship:remove(Components.NavAgent)
    ship:remove(Components.NavRate)
end

---Tells the travel drive to stop, if orders own the ship's input.
---@param ship Entity
local function disengageDrive(ship)
    local input = ship:get(ConstructComponents.ControlInput)
    if input and flownByOrders(ship) then input:setDriveRequest(Enums.TravelDriveRequest.Disengage) end
end

---Gives a ship an agent in the world, if it has none.
---@param world NavWorldComponent
---@param ship Entity
---@param rb RigidBody
---@return boolean attached Whether the ship got a new agent (false: it had one)
local function attachAgent(world, ship, rb)
    if ship:get(Components.NavAgent) then return false end
    local nav = world:getNav()
    local slot = NavAgentHelper.addShip(nav, ship, rb)
    world:reserve(nav:slotCount())
    world:assign(slot, ship.id)
    ship:add(Components.NavAgent(slot))
    local maxSpeed = ship:get(Components.MaxSpeed)
    if maxSpeed then NavSpeedCaps.limit(nav, slot, maxSpeed:getSpeed()) end
    if ship:get(Components.NoseOnCourse) then nav:setNoseOnCourse(slot, true) end
    return true
end

---Drops the flight's plan and the refresh of it that is out; a reply still to come is thrown away.
---@param flight OrderFlightComponent
local function dropPlans(flight)
    PlanFlight.drop(flight.plan)
    flight.plan = nil
    if flight.pending then PlanFlight.drop(flight.pending.plan) end
    flight.pending = nil
    flight.replanDue = false
    flight.legsBefore = 0
end

---Takes the behaviour an order gave the ship's agent off it: the agent outlasts the order, and a behaviour
---left on it would go on reading the body it rides on or tracks (a panic in the world's step once that body
---has left).
---@param world NavWorldComponent
---@param ship Entity|nil
---@param flight OrderFlightComponent
local function dropBehaviour(world, ship, flight)
    flight.tracking = false
    local agent = ship and ship:get(Components.NavAgent)
    local slot = agent and agent:getSlot()
    if slot then world:getNav():clearBehaviour(slot) end
end

---Ends the tracking of an order that keeps its target's place (Orbit, Follow), if it is at that.
---@param world NavWorldComponent
---@param ship Entity|nil
---@param flight OrderFlightComponent
local function dropTracking(world, ship, flight)
    if flight.tracking then dropBehaviour(world, ship, flight) end
end

---Ends an order: its status, its plan, its place in the ship's queue, the ship's agent if the queue
---is empty, and the event that announces it.
---@param world NavWorldComponent
---@param order Entity
---@param ship Entity|nil The ship, nil when it is gone
---@param status NavOrderStatusId `Done`, `Failed` or `Cancelled`
---@param failure NavOrderFailureId|nil
local function endOrder(world, order, ship, status, failure)
    local orderStatus = order:get(Components.OrderStatus)
    orderStatus:setStatus(status)
    if failure then orderStatus:setFailure(failure) end
    local flight = order:get(Components.OrderFlight)
    -- (One that waited behind another gave the agent nothing.)
    if flight.begun then dropBehaviour(world, ship, flight) end
    dropPlans(flight)

    if ship then
        local queue = ship:get(Components.OrderQueue)
        queue:remove(order.id)
        disengageDrive(ship)
        if queue:count() == 0 then
            detachAgent(world, ship)
            -- With no order left, the ship's controls are reset if orders were the ones to own them.
            ControlOwnerSystem:setOrders(ship, false)
        end
    end
    EventBus:dispatch(Event[END_EVENTS[status]], order.id)
end

---Removes the agents whose ship is gone or out of the physics world (virtual), before the world steps:
---it panics if an agent's body has left.
---@param world NavWorldComponent
local function dropLostAgents(world)
    local DormantShips = require("Modules.Presence").DormantShips
    for slot, shipId in world:slots() do
        local ship = Registry:getEntityById(shipId)
        if not ship then
            world:getNav():removeAgent(slot)
            NavSpeedCaps.forget(slot)
            world:unassign(slot)
        elseif DormantShips:isDormant(ship) or not bodyOf(ship) or not world:getNav():hasBody(slot) then
            -- A ship whose body has left the physics world (gone virtual, its order ended or not),
            -- or left and came back as a new body, leaves the world too: the step reads every
            -- agent's body. Its order attaches it again from the body it has now.
            detachAgent(world, ship)
        end
    end
end

---Ends the order if it is cancelled or its ship is lost. Returns the ship while the order goes on.
---@param world NavWorldComponent
---@param order Entity
---@param navOrder Component
---@return Entity|nil
local function checkOrder(world, order, navOrder)
    local ship = Registry:getEntityById(navOrder:getShipId())
    if order:get(Components.OrderStatus):isCancelRequested() then
        endOrder(world, order, ship, Status.Cancelled)
        return nil
    end
    if not ship or not bodyOf(ship) then
        endOrder(world, order, ship, Status.Failed, Failure.ShipLost)
        return nil
    end
    return ship
end

---Takes a running order off its ship, because an order of higher priority is the head now, or
---because the ship's controls belong to someone else: its plan is dropped and it will begin again
---from where the ship is. What the order itself holds (a Patrol's point, an Orbit's plane, its
---target and facing) stays.
---@param world NavWorldComponent
---@param order Entity
---@param ship Entity
local function suspendOrder(world, order, ship)
    local flight = order:get(Components.OrderFlight)
    dropBehaviour(world, ship, flight)
    dropPlans(flight)
    flight.begun = false
    order:get(Components.OrderStatus):setStatus(Status.Suspended)
    disengageDrive(ship)
    EventBus:dispatch(Event[TRANSITION_EVENTS.suspended], order.id)
end

---Gives a suspended order the ship back, now that it is the head again.
---@param order Entity
local function resumeOrder(order)
    local status = order:get(Components.OrderStatus)
    if status:getStatus() ~= Status.Suspended then return end
    status:setStatus(Status.Planning)
    EventBus:dispatch(Event[TRANSITION_EVENTS.resumed], order.id)
end

---Gives the agent a Seek order's point, when the order moved it (or has just begun).
---@param world NavWorldComponent
---@param head OrderHead
---@param seek SeekOrderComponent
local function aimSeek(world, head, seek)
    local flight = head.order:get(Components.OrderFlight)
    if flight.seekRevision == seek:getRevision() then return end
    flight.seekRevision = seek:getRevision()
    world:getNav():setSeek(head.slot, seek:getPoint(), NavConfig.pointArrival(), seek:getPassSpeed())
end

---Starts a head order that has not begun: the ship gets its agent, and a Hold or a Seek its goal.
---@param world NavWorldComponent
---@param head OrderHead
local function beginOrder(world, head)
    local flight = head.order:get(Components.OrderFlight)
    local attached = attachAgent(world, head.ship, bodyOf(head.ship))
    head.slot = head.ship:get(Components.NavAgent):getSlot()
    -- An order that began keeps its state, but a new agent (the ship's body left the physics world
    -- and came back) needs what a begin gives the agent again.
    if flight.begun and not attached then return end
    if not flight.begun then
        flight.begun = true
        flight.elapsed = 0
        flight.watch = ProgressWatch.new(0)
        flight.watchedLeg = nil
        flight.advanced = false
        flight.turnRevision = nil
    end
    -- The agent outlasts an order, so a facing left by the order before is not this order's.
    world:getNav():clearFacing(head.slot)
    -- Nor is a detour held from it.
    world:getNav():refresh(head.slot)
    if not head.handler then
        local seek = head.order:get(Components.SeekOrder)
        if seek then
            flight.seekRevision = nil
            aimSeek(world, head, seek)
        else
            world:getNav():setHold(head.slot, NavConfig.pointArrival())
        end
        head.order:get(Components.OrderStatus):setStatus(Status.Active)
    end
end

---Points the nose of the order's ship at its facing goal, as of now. A facing entity that is gone
---ends the order as failed.
---@param world NavWorldComponent
---@param head OrderHead
local function aimFacing(world, head)
    local point = NavAgentHelper.facingPoint(head.facing)
    if not point then
        endOrder(world, head.order, head.ship, Status.Failed, Failure.TargetLost)
        return
    end
    world:getNav():setFacing(head.slot, point)
end

---@param ship Entity
---@return boolean Whether the ship has no travel drive, or its drive is neither charging nor engaged
local function driveIdle(ship)
    local drive = ship:get(ConstructComponents.TravelDrive)
    return not drive or drive:getState() == "idle"
end

---Has the ship's agent fly nose on course while the travel drive is active or it flies a corner's arc,
---or when the ship always does (`NoseOnCourseComponent`). The drive moves the ship along its nose with
---the thrusters off, so a nose turned to the acceleration would brake nothing: at a corner over a right
---angle it would turn to face backwards first. On an arc the acceleration stays near the size at which
---the nose changes over to it, so the nose would swing between the two.
---@param world NavWorldComponent
---@param head OrderHead
local function aimNose(world, head)
    local drive = head.ship:get(ConstructComponents.TravelDrive)
    local driven = drive ~= nil and drive:isActive()
    local plan = head.order:get(Components.OrderFlight).plan
    local onArc = plan ~= nil and plan.follower ~= nil and plan.follower.arc ~= nil
    world:getNav():setNoseOnCourse(head.slot,
        driven or onArc or head.ship:get(Components.NoseOnCourse) ~= nil)
end

---Asks the planner for the path to the order's goal from where the ship is.
---@param head OrderHead
---@return PlanFlightState
local function beginPlan(head)
    local goal, rb, arrival = head.goal, bodyOf(head.ship), head.arrival
    local axis
    if arrival then
        local x, y, z = ArrivalFacing.DirectionFrom(arrival:getArrivalFacing(), goal.targetPos,
            rb:getBoundingRadius(), arrival:getTargetEntityId())
        axis = x and { x = x, y = y, z = z }
    end
    -- The travel drive thrusts along the nose, which a facing holds elsewhere: the path has no drive leg.
    return PlanFlight.begin(head.ship, rb, goal.targetPos, goal.safeRange,
        goal.arrivalRadius, goal.frameEntity, head.facing ~= nil, axis)
end

---Notes what the plan being asked for is made under, and when the timer asks next. `delay` is the
---seconds until then.
---@param head OrderHead
---@param flight OrderFlightComponent
---@param delay number
local function notePlanned(head, flight, delay)
    flight.plannedProfileRevision = costProfileRevision(head.ship)
    flight.plannedZoneSignature = head.zoneSignature
    flight.plannedDrift = head.drift
    flight.nextRefresh = flight.elapsed + delay
    flight.replanDue = false
end

---Makes a new plan for the goal, dropping the one that was flown: the ship flies straight to the goal
---until it comes. A plan that was being flown and is made again is announced when `announce`.
---@param world NavWorldComponent
---@param head OrderHead
---@param key integer The goal's key
---@param announce boolean
local function startPlan(world, head, key, announce)
    local flight = head.order:get(Components.OrderFlight)
    -- A plan, of this order or of the agent's last one, may hold the agent to a corner's speed.
    NavSpeedCaps.cap(world:getNav(), head.slot, math.huge)
    dropPlans(flight)
    flight.plan = beginPlan(head)
    -- The ship's course changes: the detour held for the old goal is not for this one.
    world:getNav():refresh(head.slot)
    flight.plannedGoalKey = key
    flight.refreshedLegs = 0
    -- The first refresh waits one period and a share of another, which keeps orders begun together apart.
    notePlanned(head, flight, NavRateSystem.replanPeriodS(head.ship) * (1 + Stagger.of(head.order.id)))
    -- The stall check measures a new plan from the start.
    flight.watchedLeg = nil
    if announce then EventBus:dispatch(Event[FLIGHT_EVENTS.replanned], head.order.id) end
end

---Asks for a new plan while the ship flies the old one, which the reply replaces (`adoptPending`).
---@param head OrderHead
---@param flight OrderFlightComponent
---@param announce boolean Whether the replacement is announced
local function requestRefresh(head, flight, announce)
    notePlanned(head, flight, NavRateSystem.replanPeriodS(head.ship))
    flight.refreshedLegs = flight.plan.legs
    local fresh = beginPlan(head)
    -- With the ship in range of the goal there is nothing to plan.
    if not fresh.taskId then return end
    flight.pending = { plan = fresh, announce = announce, legs = flight.plan.legs }
end

---Whether the line the ship flies now, to the corner it is sent to or, past the last, to the goal,
---passes through a body's safe sphere.
---@param head OrderHead
---@param plan PlanFlightState
---@param shipPos Position
---@return boolean
local function leavesClearPath(head, plan, shipPos)
    local to = plan.phase == Phase.Plan and plan.follower.target
        or plan.phase == Phase.Final and head.goal.targetPos
    return to and PlanFlight.crossesBody(plan, shipPos, to) or false
end

---Whether a refresh is out and still to be waited for. One asked under what has changed since is
---dropped, and a replan that fell due meanwhile is announced by the one that is out.
---@param flight OrderFlightComponent
---@param changed boolean Whether what the plan is made under has changed
---@return boolean
local function awaitingRefresh(flight, changed)
    local pending = flight.pending
    if not pending then return false end
    if changed then
        flight.replanDue = flight.replanDue or pending.announce
        PlanFlight.drop(pending.plan)
        flight.pending = nil
        return false
    end
    if flight.replanDue then pending.announce, flight.replanDue = true, false end
    return true
end

---Gives the order its plan: a new one when there is none or the goal is another one (the old is
---dropped), a refresh asked for in the background when what the plan was made under has changed, a
---goal that moves has gone far from where the plan ends, the ship has stalled, a corner has been passed,
---or the period has run out. A drift never drops a plan or a request that is out: a goal that moves
---fast would leave the ship with none. Replacing a plan that was being flown is announced for a goal
---change, a drift or what it was made under, but not for a corner or the period, unless the order went
---on to its next goal.
---@param world NavWorldComponent
---@param head OrderHead
---@param spec Component
local function ensurePlan(world, head, spec)
    local flight = head.order:get(Components.OrderFlight)
    local handler, shipPos = head.handler, bodyOf(head.ship):getPos(scratchShip)
    local key = handler.key(spec, head.goal, shipPos, head.ship)
    head.drift = handler.drift and handler.drift(spec, head.goal, shipPos, head.ship)
    local advanced = flight.advanced
    flight.advanced = false
    local plan = flight.plan
    if not plan or flight.plannedGoalKey ~= key then
        startPlan(world, head, key, plan ~= nil and not advanced)
        return
    end
    local changed = flight.plannedProfileRevision ~= costProfileRevision(head.ship)
        or flight.plannedZoneSignature ~= head.zoneSignature
    -- The first plan is still out: it has nothing to fly meanwhile, so it is asked for again. A drift
    -- waits for the reply, which is then refreshed.
    if plan.phase == Phase.Planning then
        if changed then startPlan(world, head, key, true) end
        return
    end
    if awaitingRefresh(flight, changed) then return end
    -- The planner times a path from a ship at rest, with the drive still to charge: a plan asked for under
    -- a drive run would place the corners' bodies late and cut the run short. Whatever is due waits.
    if PlanFlight.onArc(plan) then return end
    if not driveIdle(head.ship) then
        -- A ship under the drive may have left the path the planner cleared (a drive's turn ends off it)
        -- and fly at a body: a plan with late corners is better than none. The turn also leaves the
        -- ship off the plan's last leg, which a new plan from where it is then shows as it is flown.
        if leavesClearPath(head, plan, shipPos) or PlanFlight.leftLastLeg(plan) then
            requestRefresh(head, flight, true)
        end
        return
    end
    local announce = changed or flight.plannedDrift ~= head.drift or flight.replanDue
    if not announce and PlanFlight.runningIn(plan, shipPos) then return end
    local corner = plan.phase == Phase.Plan and plan.legs > flight.refreshedLegs
    local period = plan.phase ~= Phase.Direct and flight.elapsed >= flight.nextRefresh
    if announce or corner or period then requestRefresh(head, flight, announce) end
end

---Takes the refresh that is out once it has come: it replaces the plan that is flown, if the ship is not
---on an arc and has passed no corner since it was asked for, which would leave the new plan's first
---corner behind. A reply with no usable plan is dropped, and the old plan is flown on.
---@param world NavWorldComponent
---@param head OrderHead
---@param flight OrderFlightComponent
local function adoptPending(world, head, flight)
    local pending = flight.pending
    if not pending then return end
    local fresh, old = pending.plan, flight.plan
    if not PlanFlight.receive(fresh) then return end
    if old.legs ~= pending.legs then
        flight.replanDue = flight.replanDue or pending.announce
        flight.pending = nil
        return
    end
    if PlanFlight.onArc(old) then return end
    flight.pending = nil
    -- Asked for before the run-in began, and flown from there it would spoil it.
    if not pending.announce and PlanFlight.runningIn(old, bodyOf(head.ship):getPos()) then return end
    PlanFlight.fly(fresh, {
        nav = world:getNav(), agent = head.slot, rb = bodyOf(head.ship),
        profile = ConstructComponents.FlightProfile.ProfileOf(head.ship),
    })
    if fresh.phase == Phase.Direct then return end
    flight.legsBefore = flight.legsBefore + old.legs
    flight.plan = fresh
    flight.refreshedLegs = 0
    flight.adopted = flight.adopted + 1
    if pending.announce then EventBus:dispatch(Event[FLIGHT_EVENTS.replanned], head.order.id) end
end

---Moves an order from flying its plan to keeping the world's behaviour: the plan is dropped, and the
---agent takes the behaviour, which the world flies from the next step on. Announces the arrival.
---@param world NavWorldComponent
---@param head OrderHead
---@param spec Component
local function beginTracking(world, head, spec)
    local flight = head.order:get(Components.OrderFlight)
    dropPlans(flight)
    flight.tracking = true
    NavSpeedCaps.cap(world:getNav(), head.slot, math.huge)
    head.handler.track.start(world, head, spec)
    EventBus:dispatch(Event[FLIGHT_EVENTS.arrived], head.order.id)
end

---Switches a tracking order's flight: a follower far from its slot goes back to planning, and one near
---it (or a ship that has arrived) takes the behaviour. Returns whether the order is tracking now.
---@param world NavWorldComponent
---@param head OrderHead
---@param spec Component
---@param flight OrderFlightComponent
---@return boolean
local function switchTracking(world, head, spec, flight)
    local track, goal = head.handler.track, head.goal
    local shipPos = bodyOf(head.ship):getPos(scratchShip)
    if flight.tracking and track.leaves(spec, goal, shipPos, head.ship) then flight.tracking = false end
    if not flight.tracking and track.joins(spec, goal, shipPos, head.ship) then beginTracking(world, head, spec) end
    return flight.tracking
end

-- The ships' order across their approach, and up it (the grid's columns, and each column's rows).
local function acrossOrder(a, b)
    if a.spreadA ~= b.spreadA then return a.spreadA < b.spreadA end
    return a.ship.id < b.ship.id
end

local function upOrder(a, b)
    if a.spreadB ~= b.spreadB then return a.spreadB < b.spreadB end
    return a.ship.id < b.ship.id
end

-- The ships of one column of the grid, reused.
local column = {}

---Gives the ships that fly a `MoveTo` to one entity each its own place beside the stand-off point
---(`head.spreadU`, `head.spreadV`: its column and row, centred on 0, along `head.spreadAxes`). Without
---one they all stop at the point on their line to it, and ships coming in from about the same side meet
---there. The places form a grid across their mean approach, filled in the order the ships lie across it,
---so none crosses another's path to reach its own.
---@param heads OrderHead[]
local function spreadApproaches(heads)
    local groups
    for _, head in ipairs(heads) do
        head.spreadU, head.spreadV, head.spreadAxes = nil, nil, nil
        local moveTo = head.handler and head.order:get(Components.MoveToOrder)
        local targetId = moveTo and moveTo:getTargetEntityId()
        if targetId and not head.order:get(Components.OrderStatus):hasEnded() then
            groups = groups or {}
            local group = groups[targetId]
            if not group then
                group = {}
                groups[targetId] = group
            end
            group[#group + 1] = head
        end
    end
    if not groups then return end
    for targetId, group in pairs(groups) do
        local target = #group > 1 and Registry:getEntityById(targetId)
        if target then
            local at = EntityPosition.Get(target)
            -- The mean direction the ships come in from.
            local mx, my, mz = 0, 0, 0
            for _, head in ipairs(group) do
                local p = bodyOf(head.ship):getPos()
                local dx, dy, dz = p.x - at.x, p.y - at.y, p.z - at.z
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                if d > 0 then mx, my, mz = mx + dx / d, my + dy / d, mz + dz / d end
                head.spreadAt = p
            end
            -- Across it: the mean crossed with up (or with x, when the ships come in along up); and the
            -- second axis of the grid, across both.
            local ax, ay, az = -mz, 0, mx
            if ax * ax + az * az < 1e-6 * (mx * mx + my * my + mz * mz) then ax, ay, az = 0, mz, -my end
            local al = math.sqrt(ax * ax + ay * ay + az * az)
            if al > 0 then
                ax, ay, az = ax / al, ay / al, az / al
                local bx, by, bz = my * az - mz * ay, mz * ax - mx * az, mx * ay - my * ax
                local bl = math.sqrt(bx * bx + by * by + bz * bz)
                bx, by, bz = bx / bl, by / bl, bz / bl
                for _, head in ipairs(group) do
                    local p = head.spreadAt
                    local dx, dy, dz = p.x - at.x, p.y - at.y, p.z - at.z
                    head.spreadA, head.spreadB = dx * ax + dy * ay + dz * az, dx * bx + dy * by + dz * bz
                end
                table.sort(group, acrossOrder)
                local n = #group
                local columns = math.ceil(math.sqrt(n))
                local rows = math.ceil(n / columns)
                local axes = { ax, ay, az, bx, by, bz }
                for c = 1, columns do
                    for i = #column, 1, -1 do column[i] = nil end
                    for k = (c - 1) * rows + 1, math.min(c * rows, n) do column[#column + 1] = group[k] end
                    table.sort(column, upOrder)
                    for r, head in ipairs(column) do
                        head.spreadU, head.spreadV = c - (columns + 1) / 2, r - (#column + 1) / 2
                        head.spreadAxes = axes
                    end
                end
                for i = #column, 1, -1 do column[i] = nil end
            end
            for _, head in ipairs(group) do head.spreadAt, head.spreadA, head.spreadB = nil, nil, nil end
        end
    end
end

---Where a goal order's ship stops: the stand-off point on its line to the target, moved to its place
---beside it when it shares the target (`spreadApproaches`, `PlanFlight.placeSpacing`).
---@param head OrderHead
---@param shipPos Position
---@param dist gameunit
---@return Position
local function stopOf(head, shipPos, dist)
    local goal = head.goal
    local stop = PlanFlight.standOffGoal(shipPos, goal.targetPos, dist, dist, goal.safeRange)
    local e = head.spreadAxes
    if not e or dist <= goal.safeRange then return stop end
    local step = PlanFlight.placeSpacing(PlanFlight.radiusOf(head.ship), goal.arrivalRadius)
    local u, v = head.spreadU * step, head.spreadV * step
    return Position(stop.x + e[1] * u + e[4] * v, stop.y + e[2] * u + e[5] * v, stop.z + e[3] * u + e[6] * v)
end

---Before the step of a goal order: its plan, and its goal on the world unless the plan's corners are flown.
---A tracking order has neither: the world holds its behaviour.
---@param world NavWorldComponent
---@param head OrderHead
---@param dt number
local function aimGoal(world, head, dt)
    local spec = head.order:get(head.handler.spec)
    head.goal = head.handler.goal(spec, head.ship)
    if not head.goal then
        endOrder(world, head.order, head.ship, Status.Failed, Failure.TargetLost)
        return
    end
    local flight = head.order:get(Components.OrderFlight)
    if flight.turnRevision then
        local arrival = head.arrival
        if arrival and arrival:getRevision() == flight.turnRevision then
            ArrivalFacing.Aim(world:getNav(), head.slot, arrival:getArrivalFacing(), bodyOf(head.ship),
                arrival:getTargetEntityId())
            return
        end
        -- The target changed during the turn: the ship flies again.
        flight.turnRevision = nil
        world:getNav():clearFacing(head.slot)
    end
    if head.handler.track and switchTracking(world, head, spec, flight) then return end
    ensurePlan(world, head, spec)
    adoptPending(world, head, flight)
    -- A plan that is still to come keeps its snapshot's clock; one taken now is advanced below.
    if flight.pending then flight.pending.plan.snapshot:advance(dt) end
    local plan, goal = flight.plan, head.goal
    local rb = bodyOf(head.ship)
    if plan.phase == Phase.Planning then
        PlanFlight.poll(plan, {
            nav = world:getNav(), agent = head.slot, rb = rb,
            profile = ConstructComponents.FlightProfile.ProfileOf(head.ship),
        })
    end
    flight.elapsed = flight.elapsed + dt
    if plan.snapshot then plan.snapshot:advance(dt) end
    if plan.phase == Phase.Plan then return end
    local shipPos = rb:getPos(scratchShip)
    local dist = shipPos:distance(goal.targetPos)
    PlanFlight.setGoal(world:getNav(), head.slot, goal.frameBody, stopOf(head, shipPos, dist), goal.arrivalRadius)
end

---After the step, with the plan's corners flown: moves the follower on and drives the legs.
---@param head OrderHead
---@param plan PlanFlightState
---@param flight OrderFlightComponent
---@param arrived boolean
---@param zoneMax number
---@return number eta Seconds
local function flyCorners(head, plan, flight, arrived, zoneMax)
    local ship = head.ship
    plan.follower:advance(arrived, ShipFlightSystem:getSpeed(ship), flight.elapsed, plan.listener,
        NavAgentHelper.isCarried(ship))
    local drive = ship:get(ConstructComponents.TravelDrive)
    local input = ship:get(ConstructComponents.ControlInput)
    if drive and input and plan.phase == Phase.Plan and not head.facing then
        PlanFlight.driveLeg(plan, drive, input, ConstructComponents.FlightProfile.ProfileOf(ship), zoneMax)
    end
    return math.max(0, plan.goal.time - plan.snapshot.age)
end

-- The ETA the player reads (the HUD's and the route overlay's, of a ship with an autopilot) on the way
-- to the goal: estimated along the line to the stop, through every drive zone it crosses and with the
-- jump out still to come (`EstimateRequest.flight`), every `ETA_REFRESH_S` of the order's flight and
-- counted down between; the flight takes the scene of bodies when it starts and again every
-- `ETA_SCENE_S` of its own time, so a scene never outlives its flight or depends on the wall clock.
-- Other ships' ETAs, which nobody reads, take the zone they are in.
local ETA_REFRESH_S, ETA_SCENE_S = 0.5, 2

---The ETA of a ship with an autopilot to its goal along the way, through the zones it will cross.
---@param head OrderHead
---@param flight OrderFlightComponent
---@param profile FlightProfile
---@param dist gameunit Distance to the target's centre
---@param driven boolean
---@param fallback number The ETA from the zone the ship is in
---@return number eta Seconds
local function playerEta(head, flight, profile, dist, driven, fallback)
    local goal = head.goal
    if flight.etaAt and flight.etaGoalKey == flight.plannedGoalKey and flight.elapsed - flight.etaAt < ETA_REFRESH_S then
        return math.max(0, flight.eta - (flight.elapsed - flight.etaAt))
    end
    if not flight.etaScene or flight.elapsed - flight.etaSceneAt >= ETA_SCENE_S then
        flight.etaScene, flight.etaSceneAt = EstimateRequest.scene(), flight.elapsed
    end
    local start = EntityPosition.Get(head.ship)
    local stop = PlanFlight.standOffGoal(start, goal.targetPos, dist, dist, goal.safeRange)
    local estimate = EstimateRequest.flight(flight.etaScene, head.ship, profile, stop, goal.arrivalRadius, driven)
    flight.eta = estimate.reachable and estimate.time or fallback
    flight.etaAt, flight.etaGoalKey = flight.elapsed, flight.plannedGoalKey
    return flight.eta
end

---After the step, on the way to the goal: the drive follows the braking law.
---@param head OrderHead
---@param plan PlanFlightState
---@param flight OrderFlightComponent
---@param dist gameunit Distance to the target's centre
---@param zoneMax number
---@return number eta Seconds
local function flyApproach(head, plan, flight, dist, zoneMax)
    local ship, goal = head.ship, head.goal
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    local drive = ship:get(ConstructComponents.TravelDrive)
    local input = ship:get(ConstructComponents.ControlInput)
    -- The drive runs on the final approach and a flight with no usable plan, never while the plan is out
    -- or while the order has a facing.
    local driven = drive and input and plan.phase ~= Phase.Planning and not head.facing
    if driven then
        PlanFlight.updateDrive(drive, input, bodyOf(ship), goal, profile, zoneMax)
    end
    local willDrive = not head.facing and PlanFlight.driveWillRun(drive, profile, math.max(0, dist - goal.safeRange))
    local eta = PlanFlight.travelTime(math.max(0, dist - goal.safeRange), goal.arrivalRadius, profile, zoneMax,
        willDrive, drive)
    if ship:get(ConstructComponents.AutoPilot) then
        eta = playerEta(head, flight, profile, dist, willDrive, eta)
    end
    return eta
end

---Announces a stall of the flight: no progress for the stall window toward the leg being flown (the
---plan's corner, or the goal when there is no corner), which restarts the check at each leg.
---@param order Entity
---@param flight OrderFlightComponent
---@param plan PlanFlightState
---@param shipPos Position
---@param goalDist gameunit Distance to the goal, which is the measure when no corner is flown
---@param arrived boolean Whether the ship is where it was flying to
local function checkBlocked(order, flight, plan, shipPos, goalDist, arrived)
    local atCorners = plan.phase == Phase.Plan
    -- A ship at its goal that still turns to its facing is not stalled.
    if arrived and not atCorners then return end
    -- The legs of the plans a refresh replaced count too: the check restarts at a corner, not at a refresh.
    local leg = atCorners and flight.legsBefore + plan.legs or -1
    if flight.watchedLeg ~= leg then
        flight.watchedLeg = leg
        ProgressWatch.reset(flight.watch, flight.elapsed)
    end
    local dist = atCorners and shipPos:distance(plan.follower.target) or goalDist
    if ProgressWatch.update(flight.watch, dist, flight.elapsed) then
        -- A stalled ship asks for a new plan, which may find the way round what holds it.
        flight.replanDue = true
        EventBus:dispatch(Event[FLIGHT_EVENTS.blocked], order.id)
    end
end

---After the step of a Hold: the axes, with the drive released.
---@param world NavWorldComponent
---@param head OrderHead
local function finishHold(world, head)
    local input = head.ship:get(ConstructComponents.ControlInput)
    if not input then return end
    NavAgentHelper.writeAxes(world:getAxes(), head.slot, head.ship, input, head.dt)
    local drive = head.ship:get(ConstructComponents.TravelDrive)
    -- (A wing's drive carries it along: `WingDrive`.)
    if drive and drive:getState() ~= "idle" and not drive:getWing() then
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
    end
end

---After the step of a ship that has arrived: whether it still turns to its arrival facing, in which
---case the order goes on.
---@param world NavWorldComponent
---@param head OrderHead
---@param flight OrderFlightComponent
---@return boolean
local function turnOnArrival(world, head, flight)
    local arrival = head.arrival
    -- (a turn it made ends once the ship rests, not as it swings through its facing)
    if not arrival or ArrivalFacing.IsSettled(arrival:getArrivalFacing(), bodyOf(head.ship),
        arrival:getTargetEntityId()) and (not flight.turnRevision or NavAgentHelper.turnOver(head.ship)) then
        flight.turnRevision = nil
        return false
    end
    -- Under the drive the ship's speed is not one its thrusters brake from: it first drops out.
    local drive = head.ship:get(ConstructComponents.TravelDrive)
    local driven = drive and drive:getState() ~= "idle"
    if flight.turnRevision ~= arrival:getRevision() and not driven then
        flight.turnRevision = arrival:getRevision()
        -- The ship stops and turns, on a point fixed as of now. One that went on following the ship,
        -- or one far off, would keep it creeping, its nose on the thrust instead of the facing.
        PlanFlight.setGoal(world:getNav(), head.slot, head.goal.frameBody,
            ArrivalFacing.StopPoint(head.ship, head.goal.frameBody), head.goal.arrivalRadius)
    end
    finishHold(world, head)
    local progress = head.order:get(Components.OrderProgress)
    progress.distanceLeft, progress.eta = 0, 0
    head.order:get(Components.OrderStatus):setStatus(Status.Active)
    return true
end

---After the step of a ship that has arrived: its turns there, and then the order's end, its next goal, or
---the tracking of its target.
---@param world NavWorldComponent
---@param head OrderHead
---@param flight OrderFlightComponent
---@return boolean False while the ship still turns to its order's facing, holding its goal
local function finishArrival(world, head, flight)
    if turnOnArrival(world, head, flight) then return true end
    local spec = head.order:get(head.handler.spec)
    if head.handler.track then
        beginTracking(world, head, spec)
        return true
    end
    -- An order that is over at its goal is not over in the middle of the turn to its facing.
    if not NavAgentHelper.onFacing(head.ship, bodyOf(head.ship), head.facing) then return false end
    EventBus:dispatch(Event[FLIGHT_EVENTS.arrived], head.order.id)
    if head.handler.arrive(spec) then
        endOrder(world, head.order, head.ship, Status.Done)
    else
        flight.advanced = true
    end
    return true
end

---After the step of a goal order: arrival, the corners or the approach, the axes, and the progress.
---@param world NavWorldComponent
---@param head OrderHead
local function finishGoal(world, head)
    local order, ship, goal = head.order, head.ship, head.goal
    local flight = order:get(Components.OrderFlight)
    local plan = flight.plan
    -- No plan: tracking ended this update (its target left the scene) and dropped it; the next
    -- update plans again.
    if not plan then return end
    local rb = bodyOf(ship)
    local arrived = world:getArrived()[head.slot]
    local dist = rb:getPos(scratchShip):distance(goal.targetPos)
    local zoneMax = GravityWellSystem:getMaxDriveSpeedAt(scratchShip, ConstructComponents.FlightProfile.ProfileOf(ship))
    local atCorners = plan.phase == Phase.Plan

    if not atCorners and (arrived or flight.turnRevision) and finishArrival(world, head, flight) then return end
    local eta
    if atCorners then
        eta = flyCorners(head, plan, flight, arrived, zoneMax)
    else
        eta = flyApproach(head, plan, flight, dist, zoneMax)
    end
    checkBlocked(order, flight, plan, rb:getPos(scratchShip), dist, arrived)
    local input = ship:get(ConstructComponents.ControlInput)
    if input then
        -- The planner's drive turn takes a nose that follows the course at once, and the agent is
        -- registered with the full torque: in that turn the ship's smaller share is made up for.
        local turning = plan.follower ~= nil and plan.follower:inDriveTurn()
        NavAgentHelper.writeAxes(world:getAxes(), head.slot, ship, input, head.dt,
            turning and ShipFlightSystem:torqueShare(ship) or nil)
    end

    order:get(Components.OrderStatus):setStatus(plan.phase == Phase.Planning and Status.Planning or Status.Active)
    local progress = order:get(Components.OrderProgress)
    progress.distanceLeft = math.max(0, dist - goal.safeRange)
    progress.eta = eta
    -- The phase after the step: the follower that has just passed its last corner no longer steers to it.
    progress.nextWaypoint = plan.phase == Phase.Plan and plan.follower.target or goal.targetPos
    local patrol = order:get(Components.PatrolOrder)
    if patrol then progress.waypointIndex = patrol:getIndex() end
end

---After the step of a tracking order: the axes of the world's behaviour, with the drive released, and
---the distance from the circle or the slot as the progress.
---@param world NavWorldComponent
---@param head OrderHead
local function finishTrack(world, head)
    finishHold(world, head)
    local goal = head.goal
    local progress = head.order:get(Components.OrderProgress)
    progress.distanceLeft = math.abs(bodyOf(head.ship):getPos(scratchShip):distance(goal.targetPos)
        - goal.safeRange)
    progress.eta = 0
    progress.nextWaypoint = nil
    head.order:get(Components.OrderStatus):setStatus(Status.Active)
end

---The first world of the game: the orders are flown in it.
---@return NavWorldComponent|nil
local function firstWorld()
    for _, world in Registry:view(Components.NavWorld) do return world end
    return nil
end

--- Navigation order system: flies the head order of every ship that has orders. A ship with an order is an
--- agent of the navigation world, and the system writes its control input from the world's axes
--- every update; a ship with no order left leaves the world and drifts. Design: doc/script/nav/navigation.md
---@class NavOrderSystem
---@overload fun(): NavOrderSystem
local NavOrderSystem = Class("NavOrderSystem", function(self)
    local names = {}
    for _, name in pairs(END_EVENTS) do names[#names + 1] = name end
    for _, name in pairs(TRANSITION_EVENTS) do names[#names + 1] = name end
    for _, name in pairs(FLIGHT_EVENTS) do names[#names + 1] = name end
    Event.AddEvents(names)
    for _, name in ipairs(names) do
        EventBus:register(Event[name], name, FrameStage.PostSim)
    end
    self.zones = NavZoneSystem()
    self.rates = NavRateSystem()
    ---@type Entity[] Orders cancelled by their issuers (`cancelAndRelease`), destroyed once they have ended
    self.releasing = {}
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---@param data EventData
function NavOrderSystem:onPreSim(data)
    self:update(data:deltaTime())
end

---Ends the orders that are cancelled or whose ship is lost, and returns those that are the head of
---their ship's queue (resuming one that was suspended). An order behind the head waits; one that
---had begun is suspended.
---@param world NavWorldComponent
---@return OrderHead[]
-- The heads of this frame (the list and the records are kept from frame to frame: one per order, its
-- fields set again each frame), so a frame makes no table per ship.
local heads, headOf = {}, setmetatable({}, { __mode = "k" })

local function collectHeads(world)
    local DormantShips = require("Modules.Presence").DormantShips
    local n = 0
    for order, navOrder in Registry:view(Components.NavOrder) do
        if not order:get(Components.OrderStatus):hasEnded() then
            local ship = checkOrder(world, order, navOrder)
            -- A virtual ship's head order is flown by its mover (`DormantShipSystem`), and goes on:
            -- neither a head here nor suspended (its status stays). Its flight starts over, as a
            -- suspended one does: the plan was made where the ship was, and it planned again from
            -- where the mover has taken it when it is back in the scene.
            if ship and DormantShips:isDormant(ship)
                and ship:get(Components.OrderQueue):head() == order.id then
                local flight = order:get(Components.OrderFlight)
                if flight.begun then
                    dropTracking(world, ship, flight)
                    dropPlans(flight)
                    flight.begun = false
                end
                ship = nil
            end
            -- A ship the player pilots or an AI has claimed flies no order: it leaves the world.
            if ship and not flownByOrders(ship) then detachAgent(world, ship) end
            if ship and flownByOrders(ship) and ship:get(Components.OrderQueue):head() == order.id then
                resumeOrder(order)
                local head = headOf[order]
                if not head then
                    head = {}
                    headOf[order] = head
                end
                head.order, head.ship = order, ship
                head.handler, head.facing = OrderHandlers[navOrder:getKind()], order:get(Components.FacingGoal)
                local moveTo = not head.facing and order:get(Components.MoveToOrder)
                head.arrival = moveTo and moveTo:getArrivalFacing() and moveTo or nil
                head.slot, head.goal, head.drift, head.zoneSignature = nil, nil, nil, nil
                n = n + 1
                heads[n] = head
            elseif ship and order:get(Components.OrderFlight).begun then
                suspendOrder(world, order, ship)
            end
        end
    end
    for i = n + 1, #heads do heads[i] = nil end
    return heads
end

---Whether a tracking order's target (a Follow's leader, an Orbit's target) has its body in the
---physics world: not gone, and not a virtual ship (`DormantShipSystem`), whose body is out of it.
---@param order Entity
---@return boolean
local function trackedInScene(order)
    local follow, orbit = order:get(Components.FollowOrder), order:get(Components.OrbitOrder)
    local id = (follow and follow:getLeaderEntityId()) or (orbit and orbit:getTargetEntityId())
    local target = id and Registry:getEntityById(id)
    if not target then return false end
    return not require("Modules.Presence").DormantShips:isDormant(target)
        and bodyOf(target) ~= nil
end

---Lets go of the tracked targets whose body has left the physics world (gone, or gone virtual): the world
---would read it in its step. The order plans again, and tracks it again (bringing it back into the scene) when
---it comes near.
---@param world NavWorldComponent
---@param list OrderHead[]
local function dropLostTargets(world, list)
    for _, head in ipairs(list) do
        local flight = head.order:get(Components.OrderFlight)
        if flight.tracking and not trackedInScene(head.order) then dropTracking(world, head.ship, flight) end
    end
end

---Steps the world and copies what it computed.
---@param world NavWorldComponent
---@param dt number Seconds
local function stepWorld(world, dt)
    local nav = world:getNav()
    nav:step(dt)
    nav:copyArrived(world:getArrived(), nav:slotCount())
    nav:copyAxes(world:getAxes(), nav:slotCount() * NavWorld.AxisCount())
end

---@param dt number Seconds
function NavOrderSystem:update(dt)
    local world = firstWorld()
    if not world then return end
    dropLostAgents(world)

    local heads = collectHeads(world)
    self:releaseEnded()
    -- (Before any order begins: one that starts to track a virtual leader brings it back with a new body,
    -- and an agent that tracked its old one would keep that.)
    dropLostTargets(world, heads)
    local zoneSignature = CostZones.signature()
    spreadApproaches(heads)
    for _, head in ipairs(heads) do
        head.zoneSignature, head.dt = zoneSignature, dt
        beginOrder(world, head)
        NavAgentHelper.setFrameFromWell(world:getNav(), head.slot, head.ship)
        aimNose(world, head)
        if head.facing then aimFacing(world, head) end
        local seek = not head.handler and head.order:get(Components.SeekOrder)
        if seek and not head.order:get(Components.OrderStatus):hasEnded() then aimSeek(world, head, seek) end
        if head.handler and not head.order:get(Components.OrderStatus):hasEnded() then aimGoal(world, head, dt) end
    end
    dropLostTargets(world, heads)
    local changed = self.zones:update()
    self.rates:update(world, dt, heads, changed)
    if not world:hasAgents() then return end
    stepWorld(world, dt)

    for _, head in ipairs(heads) do
        if not head.order:get(Components.OrderStatus):hasEnded() then
            if not head.handler then
                finishHold(world, head)
            elseif head.order:get(Components.OrderFlight).tracking then
                finishTrack(world, head)
            else
                finishGoal(world, head)
            end
        end
    end
    WingDrive.update(heads, dt)
end

---Ends an order done that something other than the world flew: a virtual ship's mover
---(`DormantShipSystem`) when the ship has arrived.
---@param order Entity
function NavOrderSystem:complete(order)
    local world = firstWorld()
    local status = order:get(Components.OrderStatus)
    if not world or status:hasEnded() then return end
    local navOrder = order:get(Components.NavOrder)
    -- As a flown order arriving does: the flight's arrival event, then the end.
    EventBus:dispatch(Event[FLIGHT_EVENTS.arrived], order.id)
    endOrder(world, order, Registry:getEntityById(navOrder:getShipId()), Status.Done)
end

---Cancels every order that has not ended; used when the world goes.
---@param world NavWorldComponent
function NavOrderSystem:cancelAll(world)
    for order, navOrder in Registry:view(Components.NavOrder) do
        if not order:get(Components.OrderStatus):hasEnded() then
            endOrder(world, order, Registry:getEntityById(navOrder:getShipId()), Status.Cancelled)
        end
    end
    self:releaseEnded()
end

---Ends an order its issuer no longer wants and destroys it: at once when it has ended, else once
---this system has ended it (cancelled, at its next update). The issuer forgets the order.
---@param order Entity|nil
function NavOrderSystem:cancelAndRelease(order)
    if not order or not Registry:hasEntity(order) then return end
    local status = order:get(Components.OrderStatus)
    if status:hasEnded() then
        Registry:destroyEntity(order)
        return
    end
    status:requestCancel()
    self.releasing[#self.releasing + 1] = order
end

---Destroys the orders given up by their issuers (`cancelAndRelease`) that have ended.
function NavOrderSystem:releaseEnded()
    if #self.releasing == 0 then return end
    local waiting = {}
    for _, order in ipairs(self.releasing) do
        if Registry:hasEntity(order) then
            if order:get(Components.OrderStatus):hasEnded() then Registry:destroyEntity(order) else waiting[#waiting + 1] = order end
        end
    end
    self.releasing = waiting
end

return NavOrderSystem
