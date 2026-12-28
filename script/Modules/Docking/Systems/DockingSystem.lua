local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ApproachSpec = require("Shared.Types.ApproachSpec")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Nav = require("Modules.Navigation")
local PhysicsComponents = require("Modules.Physics.Components")
local Docking = require("Modules.Docking.Components")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local DockPath = require("Shared.Helpers.DockPath")
local SimClock = require("Shared.Helpers.SimClock")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Constructs = require("Modules.Constructs.Components")
local PresenceComponents = require("Modules.Presence.Components")

-- Design: doc/script/docking.md

---Docks ships at stations. A ship that asks to dock holds a free port of the station; it flies a
---navigation `MoveTo` to the station's stand-off, then its controls are claimed (`Nav.claim`), its
---body is made kinematic and it glides into the port, turning to face out. While docked it is held in
---the port as the station moves. Undocking glides it back to the approach point, gives its body back
---to physics and its controls back to its orders. The glides run at PreSim, before the physics step
---moves the bodies.
---A station with traffic control (`DockingPortsComponent.traffic`: an asteroid base, whose ports lie
---along a cave) takes ships by size (a port's `maxShipRadiusM`) and one glide at a time (its lane): a
---ship flies to a holding slot outside the base and waits there for a berth and the lane, glides in
---along its port's path (`pathRadii`) on a smooth curve, slowing at the mouth and in the tunnel, and
---leaves by the same path when the lane is free, a launch going before an arrival.
---Ports take ships by size: a ship of `berthShipM` or more takes one of the station's large berths
---(`DockingPort.berth`), where it holds outside the hull, its stern to it, and a smaller one any other
---port. A ship that fits no port of a station can't dock there (`canTake`).
---@class DockingSystem
local DockingSystem = Class("DockingSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function DockingSystem:registerVars()
    self.profiler = QuickProfiler("DockingSystem", false, false)
    ---@type Entity[]
    self.dockingShips = {}
    ---@type DockingComponent[]
    self.dockingsNow = {}
    -- How fast a ship glides in and out of a port on average (the eased peak is 1.5 times it), and
    -- the bounds of a glide's duration.
    self.glideSpeed = ScaleConfig:toGameUnits(250, "starSystem")
    self.minGlideS = 3
    self.maxGlideS = 60
    -- How long a ship takes to turn round in a port it has come into nose first, seconds.
    self.turnRoundS = 5
    -- Navigation flies a docking ship to this gap off the station's hull, in metres.
    self.approachGapM = 1500
    -- A glide along a port's path (`pathRadii`), metres a second: outside the base, at the mouth (from
    -- `crawlLeadM` before its gate to its first point inside), in the tunnel, and the speed a launch
    -- leaves its exit at. It speeds up and slows down at `caveAccelM` (metres a second squared) at most,
    -- and settles into its berth (and leaves it) at `berthAccelM`; it takes `maxCaveGlideS` at most.
    self.caveSpeedM = { outside = 300, crawl = 30, tunnel = 70, exit = 60 }
    self.crawlLeadM = 250
    self.caveAccelM = 20
    self.berthAccelM = 3
    self.maxCaveGlideS = 300
    -- A path's samples, metres apart at most.
    self.caveStepM = 12
    -- Seconds a berth's clamp takes to let a ship go before it glides out (and to close on one).
    self.clampS = 2.5
    -- A glide is drawn smoothly (between its samples, turning between them) for a ship within this many
    -- metres of the camera; a farther one keeps the same timing from sample to sample.
    self.animateRangeM = 40e3
    ---@type (fun(ship: Entity): boolean)|nil Whether a docked ship gives its port up to one that needs it
    self.yieldRule = nil
end

-- Ships this large (radius, metres) or larger dock at large berths, smaller ones at the other ports. A
-- berth holds its ship's stern `berthGapM` off the hull, and its approach starts `berthApproachM` past its
-- outer end. On the class: the port rules read them.
DockingSystem.berthShipM = 100
DockingSystem.berthGapM = 40
DockingSystem.berthApproachM = 600
-- The least distance of a large berth's point from the station's centre, in station radii: a berth's ring
-- depends on the berth, not on the station, and the planner has no route to a goal inside the radius.
DockingSystem.berthPointMinRadii = 1.15
-- How far past its ring a ship's berth point lies, in ship radii. Navigation calls a flight done this far
-- from its point, so the ship still starts its glide outside the ring.
DockingSystem.berthArrivalRadii = 2

---Sets which docked ships give their port up (`yieldRule`): a ship that asks to dock with `evict` at a
---station whose ports are all held sends one docked ship the rule names on its way, and takes its
---port. A ship that only sits in its port, waiting for work, should not shut out one that trades.
---@param rule (fun(ship: Entity): boolean)|nil
function DockingSystem:setYieldRule(rule)
    self.yieldRule = rule
end

function DockingSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function DockingSystem:onPreSim(e)
    self:update(e:deltaTime())
end

---Whether the ship is virtual (`DormantShipSystem`): out of the physics scene, moved by its own mover.
---It docks at once on arrival and leaves its port at once, with no glide.
---@param ship Entity
---@return boolean
local function virtual(ship)
    return ship:get(PresenceComponents.Dormant) ~= nil
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody() or nil
end

---Whether a port is held: by a ship that exists and is docking at this port of this station. A
---port whose holder is gone or docks elsewhere is freed.
---@param port DockingPort
---@param stationId integer
---@param index integer
---@return boolean
local function isHeld(port, stationId, index)
    local occupant = Registry:alive(port.occupant)
    local docking = occupant and occupant:get(Docking.Docking)
    if docking and docking:getStation() == stationId and docking:getPort() == index then return true end
    port.occupant = nil
    return false
end

---Whether a port takes a ship of radius `radiusM` (metres): a large berth a ship of `berthShipM` or more
---up to its limit, another port a smaller one, or any up to its own limit when it has one. A ship of no
---known size (nil) takes the ports a small one does.
---@param port DockingPort
---@param radiusM number|nil
---@return boolean
local function fits(port, radiusM)
    local big = radiusM and radiusM >= DockingSystem.berthShipM
    if port.berth then return big and radiusM <= port.maxShipRadiusM or false end
    if port.maxShipRadiusM then return not (radiusM and radiusM > port.maxShipRadiusM) end
    return not big
end

---The squared distance from `at` to the port, where the station is now.
---@param station RigidBody
---@param port DockingPort
---@param at Position
---@return number
local function portDistanceSq(station, port, at)
    local o, radius, rot = port.offsetRadii, station:getBoundingRadius(), station:getRot()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    local centre = station:getPos()
    local x = centre.x + (right.x * o.right + up.x * o.up + forward.x * o.forward) * radius - at.x
    local y = centre.y + (right.y * o.right + up.y * o.up + forward.y * o.forward) * radius - at.y
    local z = centre.z + (right.z * o.right + up.z * o.up + forward.z * o.forward) * radius - at.z
    return x * x + y * y + z * z
end

---The free port that takes the ship (any ship when `radiusM` is nil): of those, the one whose size
---limit fits it most closely, so small ships leave the large berths to large ones; among equals one
---inside the station (not `outer`) before one outside it, then the one nearest the ship, and the first of
---them when either has no body.
---@param station Entity
---@param ports DockingPortsComponent
---@param radiusM number|nil
---@param ship Entity
---@return integer|nil index
local function freePort(station, ports, radiusM, ship)
    local stationBody, body = bodyOf(station), bodyOf(ship)
    local at = stationBody and body and body:getPos()
    local best, bestCap, bestOuter, bestDistance
    for index, port in ipairs(ports:getPorts()) do
        if fits(port, radiusM) and not isHeld(port, station.id, index) then
            local cap = port.maxShipRadiusM or math.huge
            local outer = port.outer and 1 or 0
            local distance = at and portDistanceSq(stationBody, port, at) or 0
            if not best or cap < bestCap or (cap == bestCap
                and (outer < bestOuter or (outer == bestOuter and distance < bestDistance))) then
                best, bestCap, bestOuter, bestDistance = index, cap, outer, distance
            end
        end
    end
    return best
end

---Whether any port of the station takes a ship of radius `radiusM`, free or not.
---@param ports DockingPortsComponent
---@param radiusM number|nil
---@return boolean
local function anyFits(ports, radiusM)
    for _, port in ipairs(ports:getPorts()) do
        if fits(port, radiusM) then return true end
    end
    return false
end

---A ship's radius in metres (its body's bounding radius).
---@param ship Entity
---@return number|nil
local function radiusOf(ship)
    local body = bodyOf(ship)
    return body and body:getBoundingRadius() / ScaleConfig:toGameUnits(1, "starSystem") or nil
end

---Sends a docked ship that `yieldRule` names out of the station's ports, for `ship`. A virtual ship
---leaves at once; one in the scene glides out, and its port is free when it has left. While a ship
---is still leaving for `ship`, no other is sent out: one port is enough for one arrival.
---@param ship Entity The ship that needs a port
---@param station Entity
---@param ports DockingPortsComponent
---@param radiusM number|nil The ship's radius (metres): only a port it fits is emptied for it
function DockingSystem:evictFor(ship, station, ports, radiusM)
    if not self.yieldRule then return end
    for _, port in ipairs(ports:getPorts()) do
        local holder = port.occupant and Registry:alive(port.occupant)
        local docking = holder and holder:get(Docking.Docking)
        if docking and docking:getPhase() == Enums.DockingPhase.Leaving and docking.evictedFor == ship.id then
            return
        end
    end
    for _, port in ipairs(ports:getPorts()) do
        local holder = port.occupant and port.occupant ~= ship.id and fits(port, radiusM)
            and Registry:alive(port.occupant)
        local docking = holder and holder:get(Docking.Docking)
        if docking and docking:getPhase() == Enums.DockingPhase.Docked and self.yieldRule(holder) then
            Log.Debug("[Docking] %s leaves its port at %s for %s", tostring(holder), tostring(station), tostring(ship))
            docking.evictedFor = ship.id
            self:undock(holder)
            return
        end
    end
end

---@param station Entity
---@param radiusM number|nil Count the ports that take a ship this large (metres); a small one's when nil
---@return integer free, integer total Ports of the station
function DockingSystem:countPorts(station, radiusM)
    local ports = station:get(Docking.DockingPorts)
    if not ports then return 0, 0 end
    local free, total = 0, 0
    for index, port in ipairs(ports:getPorts()) do
        if fits(port, radiusM) then
            total = total + 1
            if not isHeld(port, station.id, index) then free = free + 1 end
        end
    end
    return free, total
end

---The ships that hold a port of the station, in its ports' order: docked, or on their way in or out.
---@param station Entity
---@return { ship: Entity, phase: DockingPhase }[]
function DockingSystem:shipsAt(station)
    local ships = {}
    local ports = station:get(Docking.DockingPorts)
    for index, port in ipairs(ports and ports:getPorts() or {}) do
        if isHeld(port, station.id, index) then
            local ship = Registry:alive(port.occupant)
            ships[#ships + 1] = { ship = ship, phase = ship:get(Docking.Docking):getPhase() }
        end
    end
    return ships
end

---Whether the station has a port the ship fits, free or not.
---@param ship Entity
---@param station Entity
---@return boolean
function DockingSystem:canTake(ship, station)
    local ports = station:get(Docking.DockingPorts)
    return ports ~= nil and anyFits(ports, radiusOf(ship))
end

---Starts the station's drones moving cargo to (`loading`) or from a ship held at a large berth, for
---`seconds`; at another port, or not docked, nothing happens. Returns whether it holds a berth.
---@param ship Entity
---@param seconds number
---@param loading boolean
---@return boolean
function DockingSystem:startTransfer(ship, seconds, loading)
    local docking = ship:get(Docking.Docking)
    local station = docking and Registry:alive(docking:getStation())
    local ports = station and station:get(Docking.DockingPorts)
    local port = ports and docking:getPort() and ports:getPort(docking:getPort())
    if not (port and port.berth) then return false end
    docking.transferUntil = require("Shared.Helpers.SimClock"):now() + seconds
    docking.loading = loading
    return true
end

---Whether a docked ship holds one of its station's large berths.
---@param ship Entity
---@return boolean
function DockingSystem:atBerth(ship)
    local docking = ship:get(Docking.Docking)
    local station = docking and Registry:alive(docking:getStation())
    local ports = station and station:get(Docking.DockingPorts)
    local port = ports and docking:getPort() and ports:getPort(docking:getPort())
    return port ~= nil and port.berth ~= nil
end

---A ship's radius in metres, nil without a body: which ports take it.
---@param ship Entity
---@return number|nil
function DockingSystem:sizeOf(ship)
    return radiusOf(ship)
end

---The largest big ship (radius in metres, `berthShipM` or more) a port of the station takes, and the
---largest one a free port takes; 0 for none.
---@param station Entity
---@return number reach, number freeReach
function DockingSystem:bigReach(station)
    local ports = station:get(Docking.DockingPorts)
    local reach, free = 0, 0
    for index, port in ipairs(ports and ports:getPorts() or {}) do
        local limit = port.maxShipRadiusM or 0
        if limit >= DockingSystem.berthShipM then
            reach = math.max(reach, limit)
            if not isHeld(port, station.id, index) then free = math.max(free, limit) end
        end
    end
    return reach, free
end

---Takes the port of the ship farthest from the station among those still flying to one of its
---ports: that ship's docking ends (it asks again later), and its port is free.
---@param station Entity
---@param ports DockingPortsComponent
---@param radiusM number|nil Only ports that take a ship this large (metres)
---@return integer|nil index The freed port, or nil when no ship is on its way
function DockingSystem:bumpApproaching(station, ports, radiusM)
    local at = bodyOf(station):getPos()
    local index, holder, farthest = nil, nil, -1
    for i, port in ipairs(ports:getPorts()) do
        local ship = port.occupant and Registry:alive(port.occupant)
        local docking = ship and fits(port, radiusM) and ship:get(Docking.Docking)
        if docking and docking:getPhase() == Enums.DockingPhase.Approaching then
            -- A virtual ship has no body in the scene: it is far off.
            local body = bodyOf(ship)
            local d = body and body:getPos():distance(at) or math.huge
            if d > farthest then index, holder, farthest = i, ship, d end
        end
    end
    if not holder then return nil end
    Log.Debug("[Docking] %s gives up its port at %s", tostring(holder), tostring(station))
    self:release(holder)
    return index
end

---Asks for the ship to dock at the station: it takes a free port and flies to it. With `preempt`, at
---a station whose ports are all held, the port of a ship still on its way to it is taken
---(`bumpApproaching`). With `evict`, when none is, a docked ship that gives its port up
---(`setYieldRule`) is sent on its way: its port is taken at once when it leaves at once (a virtual
---ship), else on a later ask.
---@param ship Entity A ship that takes navigation orders
---@param station Entity A station with `DockingPortsComponent` and a rigid body
---@param evict boolean|nil Whether a docked ship that yields leaves for this one
---@param preempt boolean|nil Whether this ship goes before ships still flying in
---@return boolean asked False when the station has no free port, or the ship docks already
function DockingSystem:requestDock(ship, station, evict, preempt)
    if ship:get(Docking.Docking) then return false end
    local ports = station:get(Docking.DockingPorts)
    if not ports or not bodyOf(station) then return false end
    local radiusM = radiusOf(ship)
    local index = freePort(station, ports, radiusM, ship)
    if not index and preempt then index = self:bumpApproaching(station, ports, radiusM) end
    if not index and evict then
        self:evictFor(ship, station, ports, radiusM)
        index = freePort(station, ports, radiusM, ship)
    end
    local traffic = ports.traffic
    -- A station with traffic control keeps a ship that fits a berth waiting outside until one frees.
    if not index and not (traffic and anyFits(ports, radiusM)) then return false end

    if index then ports:getPort(index).occupant = ship.id end
    local docking = ship:add(Docking.Docking(station.id, index))
    docking.radiusM = radiusM
    WorldEvents:report("DockRequested", { ship = ship, station = station, waits = index == nil })
    if traffic then
        docking.waitSince = SimClock:now()
        self:sendToHold(ship, docking, station, ports)
        return true
    end
    -- Navigation brings the ship near; the glide does the precise part (see `beginGlide`). To a large
    -- berth it brings it onto the berth's axis, so that the glide comes straight in.
    local port = ports:getPort(index)
    local approach = { kind = Enums.ApproachKind.StandOff, gapM = self.approachGapM }
    if port.berth then
        local offsetRadii = DockingSystem.berthPoint(port, bodyOf(station):getBoundingRadius(), radiusM)
        approach = { kind = Enums.ApproachKind.Point, offsetRadii = offsetRadii }
    end
    docking.order = Nav.order(ship, Nav.Orders.MoveTo { target = station, approach = ApproachSpec.Of(approach) })
    return true
end

---Where a ship in a port starts a flight from: past the station's hull, out over the point it leaves the
---port by. Its port lies inside the hull, from where a flight's estimate reaches nothing (`NavEstimate`).
---@param ship Entity
---@return Position|nil outside Nil for a ship that is in no port
function DockingSystem:startOf(ship)
    local docking = ship:get(Docking.Docking)
    local phase = docking and docking:getPhase()
    if phase ~= Enums.DockingPhase.Docked and phase ~= Enums.DockingPhase.Entering
        and phase ~= Enums.DockingPhase.Leaving then return nil end
    local station = Registry:alive(docking:getStation())
    local body, stationBody = bodyOf(ship), station and bodyOf(station)
    local ports = station and station:get(Docking.DockingPorts)
    local port = ports and docking:getPort() and ports:getPort(docking:getPort())
    if not (body and stationBody and port) then return nil end
    local pos, rot, radius = stationBody:getPos(), stationBody:getRot(), stationBody:getBoundingRadius()
    local exit = port.exitRadii or port.approachRadii
    local out = math.sqrt(exit.right * exit.right + exit.up * exit.up + exit.forward * exit.forward)
    if out < 1e-6 then return nil end
    local k = math.max(out * radius, radius + body:getBoundingRadius()) / out
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    local x, y, z = exit.right * k, exit.up * k, exit.forward * k
    return Position(pos.x + right.x * x + up.x * y + forward.x * z, pos.y + right.y * x + up.y * y + forward.y * z,
        pos.z + right.z * x + up.z * y + forward.z * z)
end

---Asks for a docked ship to leave its port. A ship still on its way to the port gives it up at once.
---@param ship Entity
---@return boolean leaving
function DockingSystem:undock(ship)
    local docking = ship:get(Docking.Docking)
    if not docking then return false end
    local phase = docking:getPhase()
    if phase == Enums.DockingPhase.Docked or phase == Enums.DockingPhase.Entering then
        local station = Registry:alive(docking:getStation())
        if not station or virtual(ship) then
            self:release(ship, docking)
            return true
        end
        if station:get(Docking.DockingPorts).traffic then
            -- At a station with traffic control a ship leaves when the lane is free (`runTraffic`), a
            -- ship gliding in first reaching its berth.
            if not docking.wantsOut then docking.wantsOut, docking.wantsOutSince = true, SimClock:now() end
            return true
        end
        self:beginGlide(ship, docking, station, Enums.DockingPhase.Leaving)
        return true
    end
    if phase == Enums.DockingPhase.Approaching or phase == Enums.DockingPhase.Failed then
        self:release(ship, docking)
        return true
    end
    return phase == Enums.DockingPhase.Leaving
end

---@param ship Entity
---@return DockingPhase|nil phase Nil for a ship that isn't docking
function DockingSystem:phaseOf(ship)
    local docking = ship:get(Docking.Docking)
    return docking and docking:getPhase() or nil
end

---@param ship Entity
---@return boolean
function DockingSystem:isDocked(ship)
    return self:phaseOf(ship) == Enums.DockingPhase.Docked
end

---Ends a docking at once: the order is cancelled or released, the port freed, and the ship's body
---and controls given back. A virtual ship that was in its port, which glides nowhere, is outside the
---station from then on (`startOf`). A ship in a failed docking needs this before it docks again.
---@param ship Entity
---@param docking DockingComponent|nil
function DockingSystem:release(ship, docking)
    docking = docking or ship:get(Docking.Docking)
    if not docking then return end
    self:dropOrder(docking)
    local phase = docking:getPhase()
    if phase == Enums.DockingPhase.Docked or phase == Enums.DockingPhase.Leaving then
        WorldEvents:report("Undocked", { ship = ship, station = Registry:alive(docking:getStation()) })
    end
    if phase == Enums.DockingPhase.Entering or phase == Enums.DockingPhase.Docked or phase == Enums.DockingPhase.Leaving then
        local outside = virtual(ship) and self:startOf(ship)
        if outside then bodyOf(ship):setPos(outside) end
        self:freeBody(ship)
    end
    local station = Registry:alive(docking:getStation())
    local ports = station and station:get(Docking.DockingPorts)
    local port = ports and docking:getPort() and ports:getPort(docking:getPort())
    if port and port.occupant == ship.id then port.occupant = nil end
    local traffic = ports and ports.traffic
    if traffic then
        if traffic.lane == ship.id then traffic.lane = nil end
        if docking.slot and traffic.slots[docking.slot] == ship.id then traffic.slots[docking.slot] = nil end
    end
    ship:remove(Docking.Docking)
end

---The ship comes to rest in its port.
---@param ship Entity
---@param docking DockingComponent
---@param station Entity
function DockingSystem:arrive(ship, docking, station)
    docking:setPhase(Enums.DockingPhase.Docked)
    docking.dockedAt = SimClock:now()
    local traffic = station:get(Docking.DockingPorts).traffic
    if traffic and traffic.lane == ship.id then traffic.lane = nil end
    if docking.cave then
        local input = ship:get(Constructs.ControlInput)
        if input then input:setThrustForward(0) end
    end
    WorldEvents:report("Docked", { ship = ship, station = station })
end

---@param docking DockingComponent
function DockingSystem:dropOrder(docking)
    local order = docking.order
    docking.order = nil
    Nav.cancelAndRelease(order)
end

---@param ship Entity
function DockingSystem:freeBody(ship)
    local body = bodyOf(ship)
    if body then
        body:setKinematic(false)
        body:setCollidable(true)
    end
    Nav.unclaim(ship)
end

---Takes the ship's body out of physics for the glide: kinematic, and out of collisions, as a ship
---held against a hull would make contacts with it every step.
---@param ship Entity
function DockingSystem:holdBody(ship)
    Nav.claim(ship)
    local body = bodyOf(ship)
    body:setKinematic(true)
    body:setCollidable(false)
end

---The station's axes, and the place of an offset in station radii along them.
---@param station Entity
---@return Position stationPos, Quat stationRot, number radius
local function frameOf(station, dt)
    local body = bodyOf(station)
    local pos, rot = body:getPos(), body:getRot()
    -- The station moves in this frame's physics step too: lead it by its velocity, so a held ship
    -- keeps its place instead of trailing a step behind.
    local velocity = body:getVelocity()
    pos = Position(pos.x + velocity.x * dt, pos.y + velocity.y * dt, pos.z + velocity.z * dt)
    return pos, rot, body:getBoundingRadius()
end

---Where a point given in game units along the station's axes is in the world.
---@param pos Position
---@param rot Quat
---@param local3 { right: number, up: number, forward: number }
---@return Position
local function toWorld(pos, rot, local3)
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    return Position(
        pos.x + right.x * local3.right + up.x * local3.up + forward.x * local3.forward,
        pos.y + right.y * local3.right + up.y * local3.up + forward.y * local3.forward,
        pos.z + right.z * local3.right + up.z * local3.up + forward.z * local3.forward)
end

---@param pos Position
---@param rot Quat
---@param world Position
---@return { right: number, up: number, forward: number }
local function toLocal(pos, rot, world)
    local dx, dy, dz = world.x - pos.x, world.y - pos.y, world.z - pos.z
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    return {
        right = dx * right.x + dy * right.y + dz * right.z,
        up = dx * up.x + dy * up.y + dz * up.z,
        forward = dx * forward.x + dy * forward.y + dz * forward.z,
    }
end

---@param offset ApproachOffset In radii
---@param radius number
local function scaled(offset, radius)
    return { right = offset.right * radius, up = offset.up * radius, forward = offset.forward * radius }
end

---Where a ship docks in a port and the radius of the ring it comes in from, along the station's axes in
---game units. In a large berth its stern is `berthGapM` off the hull and its ring `berthApproachM` past
---the berth's outer end; in another port both are the port's.
---@param port DockingPort
---@param radius number The station's
---@param shipM number|nil The ship's radius, metres
---@return { right: number, up: number, forward: number } inPort, number ring
local function portPlace(port, radius, shipM)
    local inPort = scaled(port.offsetRadii, radius)
    local berth = port.berth
    if not berth then
        local a = scaled(port.approachRadii, radius)
        return inPort, math.sqrt(a.right * a.right + a.up * a.up + a.forward * a.forward)
    end
    local m = ScaleConfig:toGameUnits(1, "starSystem")
    local hull = math.sqrt(inPort.right * inPort.right + inPort.up * inPort.up + inPort.forward * inPort.forward)
    local k = 1 / math.max(hull, 1e-12)
    local inner = hull + DockingSystem.berthGapM * m
    local at = inner + math.min(shipM or berth.lengthM / 2, berth.lengthM / 2) * m
    local place = { right = inPort.right * k * at, up = inPort.up * k * at, forward = inPort.forward * k * at }
    return place, inner + (berth.lengthM + DockingSystem.berthApproachM) * m
end
DockingSystem.portPlace = portPlace

---The way straight out of a port, a unit direction along the station's axes: to its approach point, and for a
---large berth, whose ship holds past the hull, out from the station's middle.
---@param port DockingPort
---@return ApproachOffset
local function wayOut(port)
    local o, a = port.offsetRadii, port.approachRadii
    local x, y, z = a.right - o.right, a.up - o.up, a.forward - o.forward
    local length = math.sqrt(x * x + y * y + z * z)
    if port.berth or length < 1e-6 then
        x, y, z = o.right, o.up, o.forward
        length = math.sqrt(x * x + y * y + z * z)
    end
    return { right = x / length, up = y / length, forward = z / length }
end

---The orientation of a ship in the port, relative to the station: nose out of the port, or with `inward` into it.
---@param port DockingPort
---@param inward boolean|nil
---@return Quat
local function portFacing(port, inward)
    local d, u = wayOut(port), port.upRadii
    if inward then d = { right = -d.right, up = -d.up, forward = -d.forward } end
    -- In the station body's coordinates, whose z is back.
    local look = Vec3f(d.right, d.up, -d.forward)
    if u then return Quat.FromLook(look, Vec3f(u.right, u.up, -u.forward)) end
    -- A port out along the up axis (a large berth) has its ship's back to the station's back.
    return Quat.FromLook(look, math.abs(d.up) > 0.99 and Vec3f(0, 0, 1) or Vec3f(0, 1, 0))
end

-- Where a ship sits in each port and how it faces there (`berthOf`), for the station's size and the ship's then.
local berths = setmetatable({}, { __mode = "k" })

---The place in the port of a ship of `shipM` metres' radius (`portPlace`) and its facing there (`portFacing`),
---worked out once for a ship that stays: read them, don't change them.
---@param port DockingPort
---@param radius number
---@param shipM number|nil
---@return { right: number, up: number, forward: number } inPort
---@return Quat facing
local function berthOf(port, radius, shipM)
    local known = berths[port]
    if not known or known.radius ~= radius or known.shipM ~= shipM then
        known = { radius = radius, shipM = shipM, inPort = portPlace(port, radius, shipM), facing = portFacing(port) }
        berths[port] = known
    end
    return known.inPort, known.facing
end

---@param v { right: number, up: number, forward: number }
---@return number
local function length(v)
    return math.sqrt(v.right * v.right + v.up * v.up + v.forward * v.forward)
end

---@param v { right: number, up: number, forward: number }
---@param k number
local function times(v, k)
    return { right = v.right * k, up = v.up * k, forward = v.forward * k }
end

---Where a ship flies to for a large berth, on its axis: `berthArrivalRadii` of its own radii past its
---ring (`portPlace`), or further out when that is nearer the station than `berthPointMinRadii`. Along the
---station's axes, in station radii.
---@param port DockingPort A large berth
---@param radius number The station's
---@param shipM number|nil The ship's radius, metres
---@return { right: number, up: number, forward: number } offsetRadii
---@return { right: number, up: number, forward: number } out The unit direction out of the berth
function DockingSystem.berthPoint(port, radius, shipM)
    local _, ring = portPlace(port, radius, shipM)
    local margin = DockingSystem.berthArrivalRadii * ScaleConfig:toGameUnits(shipM or port.berth.lengthM / 2, "starSystem")
    local out = times(port.offsetRadii, 1 / length(port.offsetRadii))
    return times(out, math.max((ring + margin) / radius, DockingSystem.berthPointMinRadii)), out
end

---Where a ship waits outside the port it would be given now, and the direction from there into the
---port: both along the station's axes, the place in station radii. Nothing is held.
---@param ship Entity
---@param station Entity
---@return { right: number, up: number, forward: number }|nil offsetRadii Nil with no free port that takes the ship
---@return Vec3d|nil inward
function DockingSystem:approachPoint(ship, station)
    local ports = station:get(Docking.DockingPorts)
    local body = ports and bodyOf(station)
    if not body then return nil end
    local radiusM = radiusOf(ship)
    local index = freePort(station, ports, radiusM, ship)
    if not index then return nil end
    local port, radius = ports:getPort(index), body:getBoundingRadius()
    local wait, out
    if port.berth then
        wait, out = DockingSystem.berthPoint(port, radius, radiusM)
    else
        -- The way in starts towards the port, or, for a port with a path, towards its first point.
        local to = port.pathRadii and port.pathRadii[1] or port.offsetRadii
        wait = port.approachRadii
        out = { right = wait.right - to.right, up = wait.up - to.up, forward = wait.forward - to.forward }
        out = times(out, 1 / length(out))
    end
    return { right = wait.right, up = wait.up, forward = wait.forward }, Vec3d(-out.right, -out.up, -out.forward)
end

---The direction a share `t` of the way from unit `a` to unit `b`, on the great circle between them
---(about the station's up axis when they are opposite).
local function slerpDirection(a, b, t)
    local dot = math.max(-1, math.min(1, a.right * b.right + a.up * b.up + a.forward * b.forward))
    local angle = math.acos(dot)
    if angle < 1e-4 then return b end
    if math.pi - angle < 1e-3 then
        -- Opposite: turn about the up axis, through the direction a quarter turn from `a`.
        local side = { right = -a.forward, up = 0, forward = a.right }
        if length(side) < 1e-6 then side = { right = 1, up = 0, forward = 0 } end
        side = times(side, 1 / length(side))
        local phi = t * math.pi
        return {
            right = a.right * math.cos(phi) + side.right * math.sin(phi),
            up = a.up * math.cos(phi) + side.up * math.sin(phi),
            forward = a.forward * math.cos(phi) + side.forward * math.sin(phi),
        }
    end
    local wa, wb = math.sin((1 - t) * angle) / math.sin(angle), math.sin(t * angle) / math.sin(angle)
    return {
        right = a.right * wa + b.right * wb,
        up = a.up * wa + b.up * wb,
        forward = a.forward * wa + b.forward * wb,
    }
end

---A glide's path in the station's axes, in game units: a list of legs, each a straight `line`
---from `a` to `b` or an `arc` at radius `r` from direction `a` to direction `b`, with its length.
---@param from table Where the ship is
---@param port DockingPort
---@param radius number The station's
---@param phase DockingPhase Entering: out or in to the approach ring, round it to where the port's way
---out meets it and straight into the port, but to a large berth straight to the ring on its axis and in;
---Leaving: from the port straight out to the ring
---@param shipM number|nil The ship's radius (metres), where the port places it by size (a large berth)
---@return table[] legs, number total
local function gliderPath(from, port, radius, phase, shipM)
    local inPort, ring = portPlace(port, radius, shipM)
    -- Where on the ring its way in starts: over the port, or for one that does not look straight out from the
    -- station's middle, at its approach point.
    local portDir = times(inPort, 1 / length(inPort))
    local out = wayOut(port)
    if portDir.right * out.right + portDir.up * out.up + portDir.forward * out.forward < 1 - 1e-9 then
        portDir = times(port.approachRadii, 1 / length(port.approachRadii))
    end
    local legs = {}
    if phase == Enums.DockingPhase.Leaving then
        legs[1] = { kind = "line", a = from, b = times(portDir, ring) }
    elseif port.berth then
        -- The ship comes from near the axis, outside the ring: on the axis by the ring, it is clear of
        -- the station and straight in the berth's guide.
        legs[1] = { kind = "line", a = from, b = times(portDir, ring) }
        legs[2] = { kind = "line", a = times(portDir, ring), b = inPort }
    else
        local fromLength = length(from)
        local fromDir = fromLength > 1e-9 and times(from, 1 / fromLength) or portDir
        local onRing = times(fromDir, ring)
        local dot = math.max(-1, math.min(1, fromDir.right * portDir.right + fromDir.up * portDir.up + fromDir.forward * portDir.forward))
        legs[1] = { kind = "line", a = from, b = onRing }
        legs[2] = { kind = "arc", a = fromDir, b = portDir, r = ring, length = ring * math.acos(dot) }
        legs[3] = { kind = "line", a = times(portDir, ring), b = inPort }
    end
    local total = 0
    for _, leg in ipairs(legs) do
        if leg.kind == "line" then
            leg.length = length({ right = leg.b.right - leg.a.right, up = leg.b.up - leg.a.up, forward = leg.b.forward - leg.a.forward })
        end
        total = total + leg.length
    end
    return legs, total
end

---The point `distance` along the path.
---@param legs table[]
---@param distance number
---@return { right: number, up: number, forward: number }
local function pointOnPath(legs, distance)
    for i, leg in ipairs(legs) do
        if distance <= leg.length or i == #legs then
            local t = leg.length > 1e-12 and math.min(1, math.max(0, distance / leg.length)) or 1
            if leg.kind == "arc" then return times(slerpDirection(leg.a, leg.b, t), leg.r) end
            return {
                right = leg.a.right + (leg.b.right - leg.a.right) * t,
                up = leg.a.up + (leg.b.up - leg.a.up) * t,
                forward = leg.a.forward + (leg.b.forward - leg.a.forward) * t,
            }
        end
        distance = distance - leg.length
    end
    return legs[#legs].b
end

---@param t number 0 to 1
---@return number eased
local function smoothstep(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

-- A ship already where a port's way in starts turns its nose to the port over this much of that way.
local TURN_IN = 0.4

---A ship's orientation relative to the station `distance` along its glide into a port: from how it was, its
---nose turns to the port by where the port's way in starts, and it flies in nose first. In the port it turns
---round, nose out, by `turned`. Into a large berth, off the hull's end, it backs, its nose out all the way.
---@param legs table[] `gliderPath`'s
---@param distance number
---@param turned number 0 to 1
---@param from Quat How it was as its glide began
---@param port DockingPort
---@return Quat
local function glideFacing(legs, distance, turned, from, port)
    local out = portFacing(port)
    if port.berth then
        local total = 0
        for _, leg in ipairs(legs) do total = total + leg.length end
        return from:slerp(out, distance / math.max(total, 1e-12))
    end
    local nose = portFacing(port, true)
    if turned > 0 then return nose:slerp(out, smoothstep(turned)) end
    local over = math.max(legs[1].length + legs[2].length, legs[3].length * TURN_IN)
    return from:slerp(nose, smoothstep(distance / math.max(over, 1e-12)))
end

-- Paths along a port's waypoints ---------------------------------------------------------------------
-- A port with `pathRadii` (a berth in a cave, or outside it on its traffic's lines) is glided along a
-- smooth curve (`DockPath`) through its points, in the station body's own coordinates (x right, y up,
-- z back: the frame its rotation turns), game units.

---A point in station radii along the station's axes, in the station body's coordinates (game units).
---@param offset ApproachOffset
---@param radius number
---@return number[]
local function bodyPoint(offset, radius)
    return { offset.right * radius, offset.up * radius, -offset.forward * radius }
end

---Where a point in the station body's coordinates is in the world.
---@param pos Position
---@param rot Quat
---@param p number[]
---@return Position
local function bodyToWorld(pos, rot, p)
    local w = rot:mulV(Vec3f(p[1], p[2], p[3]))
    return Position(pos.x + w.x, pos.y + w.y, pos.z + w.z)
end

---A ship's orientation relative to the station, facing `forward` with `up` (body coordinates).
local function lookQuat(forward, up)
    return Quat.FromLook(Vec3f(forward[1], forward[2], forward[3]), Vec3f(up[1], up[2], up[3]))
end

-- Each path port's berth facing, worked out once: { forward, up, q }.
local facings = setmetatable({}, { __mode = "k" })

---A path port's berth facing: its nose back along the last leg of its path (the way it came in), its
---up the station's (its back where the leg runs along the up axis).
---@param port DockingPort
---@return table { forward: number[], up: number[], q: Quat }
local function caveFacing(port)
    local known = facings[port]
    if known then return known end
    local path, o = port.pathRadii, port.offsetRadii
    local last = path[#path]
    local back = DockPath.norm({ last.right - o.right, last.up - o.up, -(last.forward - o.forward) })
    local ref = math.abs(back[2]) < 0.95 and { 0, 1, 0 } or { 0, 0, 1 }
    local side = DockPath.norm(DockPath.cross(ref, back))
    local up = DockPath.cross(back, side)
    known = { forward = back, up = up, q = lookQuat(back, up) }
    facings[port] = known
    return known
end
DockingSystem.caveFacing = caveFacing

---The glide along a path port's curve: into the berth from where the ship is (`Entering`: to the
---port's approach point on the holding level, down its line to its gate, through the mouth and the
---tunnel to the berth) or out of it (`Leaving`: the same path back, up the line past the holding level
---to its exit). Each sample's time (the speed limits of where it is: outside, at the mouth, in the
---tunnel; eased into and out of the berth) and the ship's orientation there (turning from how it was
---onto the curve, along it, and into its berth facing at the end) are worked out once.
---@param docking DockingComponent
---@param port DockingPort
---@param radius number The station's
---@param phase DockingPhase
---@param topSpeed number The ship's, game units a second
function DockingSystem:caveGlide(docking, port, radius, phase, topSpeed)
    local g = ScaleConfig:toGameUnits(1, "starSystem")
    local facing = caveFacing(port)
    local berth = bodyPoint(port.offsetRadii, radius)
    local top = bodyPoint(port.approachRadii, radius)
    local way = {}
    for i, q in ipairs(port.pathRadii) do way[i] = bodyPoint(q, radius) end
    local entering = phase == Enums.DockingPhase.Entering
    local points = {}
    -- Which points are the gate (the line's end at the base) and the first one past the mouth.
    local gateAt, mouthAt
    if entering then
        local f = docking.from
        points[1] = { f.right, f.up, -f.forward }
        points[2] = top
        for _, q in ipairs(way) do points[#points + 1] = q end
        points[#points + 1] = berth
        gateAt, mouthAt = 3, math.min(4, #points)
    else
        points[1] = berth
        for i = #way, 1, -1 do points[#points + 1] = way[i] end
        points[#points + 1] = top
        points[#points + 1] = bodyPoint(port.exitRadii or port.approachRadii, radius)
        gateAt = #way + 1
        mouthAt = math.max(2, gateAt - 1)
    end
    local curve = DockPath.sample(points, self.caveStepM * g)
    local s, total = curve.s, curve.total
    local sGate, sMouth = s[curve.knots[gateAt]], s[curve.knots[mouthAt]]
    local speeds, lead = self.caveSpeedM, self.crawlLeadM * g
    -- A dent (its gate and a point at its mouth) has no tunnel: the crawl goes on to the berth.
    local tunnel = #way >= 3 and speeds.tunnel or speeds.crawl
    local berthAccel = self.berthAccelM * g
    local function limit(i)
        local at, v = s[i], nil
        if entering then
            if at < sGate - lead then v = speeds.outside elseif at <= sMouth then v = speeds.crawl else v = tunnel end
            v = math.min(v * g, topSpeed, math.sqrt(2 * berthAccel * (total - at)) + 1e-3 * g)
        else
            if at > sGate + lead then v = speeds.outside elseif at >= sMouth then v = speeds.crawl else v = tunnel end
            v = math.min(v * g, topSpeed, math.sqrt(2 * berthAccel * at) + 1e-3 * g)
        end
        return v
    end
    local t, v = DockPath.timing(s, limit, self.caveAccelM * g, 0, entering and 0 or speeds.exit * g)
    local time = t[#t]
    if time > self.maxCaveGlideS then
        local k = self.maxCaveGlideS / time
        for i = 1, #t do t[i], v[i] = t[i] * k, v[i] / k end
        time = self.maxCaveGlideS
    end
    -- The ship's orientation along it: frames carried back from the berth, so the berth's is its facing.
    local n = #curve.pts
    local q = {}
    if entering then
        local forward, up = DockPath.frames(curve.pts, facing.up)
        local sTop, sLast = s[curve.knots[2]], s[curve.knots[#points - 1]]
        for i = 1, n do
            local qi = lookQuat(forward[i], up[i])
            if s[i] < sTop then qi = docking.fromRot:slerp(qi, smoothstep(s[i] / math.max(sTop, 1e-9))) end
            if s[i] > sLast then qi = qi:slerp(facing.q, smoothstep((s[i] - sLast) / math.max(total - sLast, 1e-9))) end
            q[i] = qi
        end
    else
        local reversed = {}
        for i = 1, n do reversed[i] = curve.pts[n + 1 - i] end
        local forward, up = DockPath.frames(reversed, facing.up)
        local sFirst = s[curve.knots[2]]
        for i = 1, n do
            local f, u = forward[n + 1 - i], up[n + 1 - i]
            local qi = lookQuat({ -f[1], -f[2], -f[3] }, u)
            if s[i] < sFirst then qi = facing.q:slerp(qi, smoothstep(s[i] / math.max(sFirst, 1e-9))) end
            q[i] = qi
        end
    end
    docking.cave = { pts = curve.pts, s = s, t = t, v = v, q = q, total = time, entering = entering }
    docking.cursor = 1
    -- A launch waits for its clamp to let go.
    docking.elapsed = entering and 0 or -self.clampS
    docking.duration = time + (entering and 0 or self.clampS)
end

---Starts a glide from where the ship is: into the port (`Entering`), out to the approach ring round
---the station to the port's side first, or out of the port to the ring (`Leaving`). A path port's
---glide follows its path (`caveGlide`). A ship slower than the glide's speed
---is glided at its own top speed.
---@param ship Entity
---@param docking DockingComponent
---@param station Entity
---@param phase DockingPhase
function DockingSystem:beginGlide(ship, docking, station, phase)
    local pos, rot, radius = frameOf(station, 0)
    local body = bodyOf(ship)
    docking.from = toLocal(pos, rot, body:getPos())
    docking.fromRot = rot:inverse():mul(body:getRot())
    docking:setPhase(phase)
    local port = station:get(Docking.DockingPorts):getPort(docking:getPort())
    local topSpeed = Constructs.FlightProfile.ProfileOf(ship).maxSpeed
    if port.pathRadii then
        self:caveGlide(docking, port, radius, phase, topSpeed)
        return
    end
    docking.path, docking.pathLength = gliderPath(docking.from, port, radius, phase, docking.radiusM)
    docking.duration = math.max(self.minGlideS, math.min(self.maxGlideS, docking.pathLength / math.min(self.glideSpeed, topSpeed)))
    -- Into a port a ship turns round once it is in.
    docking.turnS = phase == Enums.DockingPhase.Entering and not port.berth and self.turnRoundS or 0
    docking.duration = docking.duration + docking.turnS
end

-- Traffic control --------------------------------------------------------------------------------------

---How far out (station radii) the holding slots of a base's ring `ring` stand, and how many it has.
---@param traffic DockingTraffic
---@param ring integer
---@return number r, integer count
local function ringOf(traffic, ring)
    local r = traffic.ringRadii + (ring - 1) * traffic.spacingRadii
    return r, math.max(4, math.floor(2 * math.pi * r / traffic.spacingRadii))
end

---The place of holding slot `k` round a base's holding ring (`DockingTraffic`), in station radii: the
---slots of a ring `spacingRadii` apart, ring after ring outward.
---@param traffic DockingTraffic
---@param k integer
---@return ApproachOffset
local function slotRadii(traffic, k)
    local ring, first = 1, 1
    local r, count = ringOf(traffic, ring)
    while k >= first + count do
        first, ring = first + count, ring + 1
        r, count = ringOf(traffic, ring)
    end
    local a = ((k - first) + (ring - 1) * 0.5) / count * 2 * math.pi
    local c, u, v = traffic.holdRadii, traffic.acrossA, traffic.acrossB
    local cu, su = math.cos(a) * r, math.sin(a) * r
    return { right = c.right + u.right * cu + v.right * su, up = c.up + u.up * cu + v.up * su,
        forward = c.forward + u.forward * cu + v.forward * su }
end
DockingSystem.slotRadii = slotRadii

---Whether holding slot `k` is held by a ship waiting at the station; a slot whose holder is gone or
---waits no more is freed.
---@param traffic DockingTraffic
---@param k integer
---@param stationId integer
---@return boolean
local function slotHeld(traffic, k, stationId)
    local ship = Registry:alive(traffic.slots[k])
    local docking = ship and ship:get(Docking.Docking)
    if docking and docking:getStation() == stationId and docking.slot == k then return true end
    traffic.slots[k] = nil
    return false
end

---The holding slot for a ship that comes to a station: the free one nearest it, of the innermost ring that has one,
---so that ships that come side by side do not cross each other's ways.
---@param ship Entity
---@param station Entity
---@param traffic DockingTraffic
---@return integer k
local function slotFor(ship, station, traffic)
    local body, own = bodyOf(station), bodyOf(ship)
    local radius = body:getBoundingRadius()
    local from = own and toLocal(body:getPos(), body:getRot(), own:getPos()) or { right = 0, up = 0, forward = 0 }
    local k, ring = 1, 1
    while true do
        local best, nearest
        local _, count = ringOf(traffic, ring)
        for _ = 1, count do
            if not slotHeld(traffic, k, station.id) then
                local at = slotRadii(traffic, k)
                local x, y = at.right * radius - from.right, at.up * radius - from.up
                local z = at.forward * radius - from.forward
                local d = x * x + y * y + z * z
                if not nearest or d < nearest then best, nearest = k, d end
            end
            k = k + 1
        end
        if best then return best end
        ring = ring + 1
    end
end

---Sends a ship docking at a station with traffic control to a free holding slot outside it, where it waits
---for a berth and the lane.
---@param ship Entity
---@param docking DockingComponent
---@param station Entity
---@param ports DockingPortsComponent
function DockingSystem:sendToHold(ship, docking, station, ports)
    local traffic = ports.traffic
    local k = slotFor(ship, station, traffic)
    traffic.slots[k] = ship.id
    docking.slot = k
    docking.order = Nav.order(ship, Nav.Orders.MoveTo {
        target = station,
        approach = ApproachSpec.Of { kind = Enums.ApproachKind.Point, offsetRadii = slotRadii(traffic, k) },
    })
end

---Whether the station's lane is held: by a ship gliding at it. A lane whose holder is gone or glides
---no more is freed.
---@param traffic DockingTraffic
---@param stationId integer
---@return boolean
local function laneHeld(traffic, stationId)
    local ship = Registry:alive(traffic.lane)
    local docking = ship and ship:get(Docking.Docking)
    local phase = docking and docking:getPhase()
    if docking and docking:getStation() == stationId
        and (phase == Enums.DockingPhase.Entering or phase == Enums.DockingPhase.Leaving) then
        return true
    end
    traffic.lane = nil
    return false
end

---A station's traffic, once a frame: ships waiting without a berth take free ones that fit them, in
---the order they asked; then, when the lane is free, the first ship asking to leave glides out, else the
---first ship waiting at its slot with a berth glides in. A virtual ship needs no lane: it docks as soon
---as it has a berth and has arrived.
---@param station Entity
---@param waiting table[] {ship, docking}: ships approaching the station
---@param leaving table[] {ship, docking}: docked ships asking to leave
function DockingSystem:runTraffic(station, waiting, leaving)
    local ports = station:get(Docking.DockingPorts)
    local traffic = ports.traffic
    table.sort(waiting, function(a, b)
        if a[2].waitSince ~= b[2].waitSince then return a[2].waitSince < b[2].waitSince end
        return a[1].id < b[1].id
    end)
    table.sort(leaving, function(a, b)
        if a[2].wantsOutSince ~= b[2].wantsOutSince then return a[2].wantsOutSince < b[2].wantsOutSince end
        return a[1].id < b[1].id
    end)
    -- The smallest ship of either class (`fits`) no port was free for: none is for a larger one of it.
    local noSmall, noBig = math.huge, math.huge
    for _, e in ipairs(waiting) do
        local docking = e[2]
        if not docking:getPort() then
            local radiusM = docking.radiusM or 0
            local big = radiusM >= DockingSystem.berthShipM
            if radiusM < (big and noBig or noSmall) then
                local index = freePort(station, ports, docking.radiusM, e[1])
                if index then
                    ports:getPort(index).occupant = e[1].id
                    docking.port = index
                elseif big then
                    noBig = radiusM
                else
                    noSmall = radiusM
                end
            end
        end
        if docking:getPort() and docking.arrived and virtual(e[1]) then
            self:holdBody(e[1])
            self:arrive(e[1], docking, station)
            -- (Whoever hears of it may free a port.)
            noSmall, noBig = math.huge, math.huge
        end
    end
    if laneHeld(traffic, station.id) then return end
    for _, e in ipairs(leaving) do
        local ship, docking = e[1], e[2]
        if docking:getPhase() == Enums.DockingPhase.Docked then
            docking.wantsOut = nil
            traffic.lane = ship.id
            self:beginGlide(ship, docking, station, Enums.DockingPhase.Leaving)
            return
        end
    end
    for _, e in ipairs(waiting) do
        local ship, docking = e[1], e[2]
        if docking:getPhase() == Enums.DockingPhase.Approaching and docking:getPort() and docking.arrived then
            if docking.slot and traffic.slots[docking.slot] == ship.id then traffic.slots[docking.slot] = nil end
            docking.slot = nil
            traffic.lane = ship.id
            self:holdBody(ship)
            self:beginGlide(ship, docking, station, Enums.DockingPhase.Entering)
            return
        end
    end
end

---@param dt number Seconds
function DockingSystem:update(dt)
    self.profiler:start()
    -- Listed first, in lists of the system's own: a docking may end in its turn.
    local ships, dockings, n = self.dockingShips, self.dockingsNow, 0
    for ship, docking in Registry:view(Docking.Docking) do
        n = n + 1
        ships[n], dockings[n] = ship, docking
    end
    for i = #ships, n + 1, -1 do ships[i], dockings[i] = nil, nil end
    -- The stations with traffic control that ships dock at, in the order first met.
    local traffics, byStation = {}, {}
    for i = 1, n do
        local ship, docking = ships[i], dockings[i]
        self:updateDocking(ship, docking, dt)
        if ship:get(Docking.Docking) == docking then
            local station = Registry:alive(docking:getStation())
            local ports = station and station:get(Docking.DockingPorts)
            if ports and ports.traffic then
                local t = byStation[station.id]
                if not t then
                    t = { station = station, waiting = {}, leaving = {} }
                    byStation[station.id] = t
                    traffics[#traffics + 1] = t
                end
                local phase = docking:getPhase()
                if phase == Enums.DockingPhase.Approaching then
                    t.waiting[#t.waiting + 1] = { ship, docking }
                elseif phase == Enums.DockingPhase.Docked and docking.wantsOut then
                    t.leaving[#t.leaving + 1] = { ship, docking }
                end
            end
        end
    end
    for _, t in ipairs(traffics) do self:runTraffic(t.station, t.waiting, t.leaving) end
    self.profiler:stop()
end

---@param ship Entity
---@param docking DockingComponent
---@param dt number
function DockingSystem:updateDocking(ship, docking, dt)
    local phase = docking:getPhase()
    if phase == Enums.DockingPhase.Failed then return end
    local station = Registry:alive(docking:getStation())
    if not station or not bodyOf(station) then
        -- The station is gone: whatever the phase, the ship flies on its own.
        self:dropOrder(docking)
        if phase ~= Enums.DockingPhase.Approaching then self:freeBody(ship) end
        docking:setPhase(Enums.DockingPhase.Failed)
        return
    end

    if phase == Enums.DockingPhase.Approaching and station:get(Docking.DockingPorts).traffic then
        -- Flying to its holding slot, then waiting there (`runTraffic` sends it in).
        local order = docking.order
        local status = order and Nav.status(order)
        if status == Enums.NavOrderStatus.Done then
            Nav.release(order)
            docking.order = nil
            docking.arrived = true
        elseif status == Enums.NavOrderStatus.Failed or status == Enums.NavOrderStatus.Cancelled then
            Log.Debug("[Docking] %s's flight to its holding slot at %s ended %s (%s)", tostring(ship), tostring(station),
                tostring(status), tostring(Nav.failure(order)))
            Nav.release(order)
            docking.order = nil
            local ports = station:get(Docking.DockingPorts)
            local port = docking:getPort() and ports:getPort(docking:getPort())
            if port and port.occupant == ship.id then port.occupant = nil end
            if docking.slot and ports.traffic.slots[docking.slot] == ship.id then ports.traffic.slots[docking.slot] = nil end
            docking.slot = nil
            docking:setPhase(Enums.DockingPhase.Failed)
        end
        return
    end

    if phase == Enums.DockingPhase.Approaching then
        local status = Nav.status(docking.order)
        if status == Enums.NavOrderStatus.Done then
            Nav.release(docking.order)
            docking.order = nil
            self:holdBody(ship)
            if virtual(ship) then
                self:arrive(ship, docking, station)
            else
                self:beginGlide(ship, docking, station, Enums.DockingPhase.Entering)
            end
        elseif status == Enums.NavOrderStatus.Failed or status == Enums.NavOrderStatus.Cancelled then
            Log.Debug("[Docking] %s's approach to %s ended %s (%s)", tostring(ship), tostring(station),
                tostring(status), tostring(Nav.failure(docking.order)))
            Nav.release(docking.order)
            docking.order = nil
            local port = station:get(Docking.DockingPorts):getPort(docking:getPort())
            if port and port.occupant == ship.id then port.occupant = nil end
            docking:setPhase(Enums.DockingPhase.Failed)
        end
        return
    end

    local pos, rot, radius = frameOf(station, dt)
    local port = station:get(Docking.DockingPorts):getPort(docking:getPort())
    if port.pathRadii then return self:updateCave(ship, docking, station, port, pos, rot, radius, dt) end
    local inPort, facing = berthOf(port, radius, docking.radiusM)

    if phase == Enums.DockingPhase.Docked then
        -- A virtual ship's body is out of the scene: it is placed in its port when it comes back.
        local body = bodyOf(ship)
        if virtual(ship) then
            body:setPos(toWorld(pos, rot, inPort))
            body:setRot(rot:mul(facing))
        else
            body:setKinematicTarget(toWorld(pos, rot, inPort), rot:mul(facing))
        end
        return
    end

    docking.progress = math.min(1, docking.progress + dt / docking.duration)
    local flying, elapsed = docking.duration - docking.turnS, docking.progress * docking.duration
    local distance = smoothstep(elapsed / flying) * docking.pathLength
    local at = pointOnPath(docking.path, distance)
    local relative = facing
    if phase == Enums.DockingPhase.Entering then
        local turned = docking.turnS > 0 and math.max(0, (elapsed - flying) / docking.turnS) or 0
        relative = glideFacing(docking.path, distance, turned, docking.fromRot, port)
    end
    bodyOf(ship):setKinematicTarget(toWorld(pos, rot, at), rot:mul(relative))

    if docking.progress >= 1 then
        if phase == Enums.DockingPhase.Entering then
            self:arrive(ship, docking, station)
        else
            self:release(ship, docking)
        end
    end
end

---Whether a ship is near enough the camera for its glide to be drawn smoothly.
---@param body RigidBody
---@return boolean
function DockingSystem:nearEye(body)
    local eye = CameraManager:getEye()
    if not eye then return true end
    local p = body:getPos()
    local range = ScaleConfig:toGameUnits(self.animateRangeM, "starSystem")
    return (p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2 < range * range
end

---A ship docked, gliding or leaving at a path port (`caveGlide`): held in its berth at its facing, or
---moved along its glide's samples by their times. Near the camera it moves between samples and turns
---between their orientations, and its engines burn as hard as it flies fast (idle at rest); farther off
---it keeps to the samples. A launch holds in the berth while its clamp lets go.
---@param ship Entity
---@param docking DockingComponent
---@param station Entity
---@param port DockingPort
---@param pos Position
---@param rot Quat
---@param radius number
---@param dt number
function DockingSystem:updateCave(ship, docking, station, port, pos, rot, radius, dt)
    local body = bodyOf(ship)
    local phase = docking:getPhase()
    if phase == Enums.DockingPhase.Docked or not docking.cave then
        local at, q = bodyToWorld(pos, rot, bodyPoint(port.offsetRadii, radius)), rot:mul(caveFacing(port).q)
        if virtual(ship) then
            body:setPos(at)
            body:setRot(q)
        else
            body:setKinematicTarget(at, q)
        end
        return
    end
    local cave = docking.cave
    docking.elapsed = docking.elapsed + dt
    local near = self:nearEye(body)
    local at, q, v
    if docking.elapsed <= 0 then
        at, q, v = cave.pts[1], cave.q[1], 0
    else
        local i, share = DockPath.at(cave.t, docking.elapsed, docking.cursor)
        docking.cursor = i
        local a, b = cave.pts[i], cave.pts[i + 1] or cave.pts[i]
        if near then
            at = { a[1] + (b[1] - a[1]) * share, a[2] + (b[2] - a[2]) * share, a[3] + (b[3] - a[3]) * share }
            q = cave.q[i]:slerp(cave.q[i + 1] or cave.q[i], share)
            v = cave.v[i] + ((cave.v[i + 1] or cave.v[i]) - cave.v[i]) * share
        else
            local k = share < 0.5 and i or math.min(i + 1, #cave.pts)
            at, q, v = cave.pts[k], cave.q[k], cave.v[k]
        end
    end
    body:setKinematicTarget(bodyToWorld(pos, rot, at), rot:mul(q))
    docking.progress = math.max(0, math.min(1, docking.elapsed / cave.total))
    local input = near and ship:get(Constructs.ControlInput)
    if input then
        input:setThrustForward(math.min(1, v / ScaleConfig:toGameUnits(self.caveSpeedM.outside, "starSystem")))
    end
    if docking.elapsed < cave.total then return end
    if cave.entering then
        self:arrive(ship, docking, station)
        return
    end
    -- Out at its exit: it flies on at the speed it left with, along the curve's last leg.
    local n = #cave.pts
    local d = DockPath.norm(DockPath.sub(cave.pts[n], cave.pts[n - 1] or cave.pts[n]))
    local w = rot:mulV(Vec3f(d[1], d[2], d[3]))
    local vs = bodyOf(station):getVelocity()
    local speed = cave.v[n]
    self:release(ship, docking)
    body:setVelocity(Vec3f(vs.x + w.x * speed, vs.y + w.y * speed, vs.z + w.z * speed), Vec3f(0, 0, 0))
end

-- The station paths' legs, for checks against them.
DockingSystem.gliderPath = gliderPath
DockingSystem.pointOnPath = pointOnPath
DockingSystem.glideFacing = glideFacing

return DockingSystem()
