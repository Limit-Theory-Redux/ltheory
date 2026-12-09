local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ApproachSpec = require("Shared.Types.ApproachSpec")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Nav = require("Modules.Navigation")
local PhysicsComponents = require("Modules.Physics.Components")
local Docking = require("Modules.Docking.Components")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/docking.md

---Docks ships at stations. A ship that asks to dock holds a free port of the station; it flies a
---navigation `MoveTo` to the port's approach point (a `Point` approach, which moves with the
---station), then its controls are claimed (`Nav.claim`), its body is made kinematic and it glides
---into the port, turning to face out. While docked it is held in the port as the station moves.
---Undocking glides it back to the approach point, gives its body back to physics and its controls
---back to its orders. The glides run at PreSim, before the physics step moves the bodies.
---@class DockingSystem
local DockingSystem = Class("DockingSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function DockingSystem:registerVars()
    self.profiler = QuickProfiler("DockingSystem", false, false)
    -- How fast a ship glides in and out of a port on average (the eased peak is 1.5 times it), and
    -- the bounds of a glide's duration.
    self.glideSpeed = ScaleConfig:toGameUnits(250, "starSystem")
    self.minGlideS = 3
    self.maxGlideS = 60
    -- Navigation flies a docking ship to this gap off the station's hull, in metres.
    self.approachGapM = 1500
    ---@type (fun(ship: Entity): boolean)|nil Whether a docked ship gives its port up to one that needs it
    self.yieldRule = nil
end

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

---@param entityOrId Entity|integer|nil
---@return Entity|nil
local function alive(entityOrId)
    if entityOrId == nil then return nil end
    local entity = rawtype(entityOrId) == "number" and Entity(entityOrId) or entityOrId
    return Registry:hasEntity(entity) and entity or nil
end

---Whether the ship is virtual (`DormantShipSystem`): out of the physics scene, moved by its own mover.
---It docks at once on arrival and leaves its port at once, with no glide.
---@param ship Entity
---@return boolean
local function virtual(ship)
    return ship:get(require("Modules.Presence.Components").Dormant) ~= nil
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
    local occupant = alive(port.occupant)
    local docking = occupant and occupant:get(Docking.Docking)
    if docking and docking:getStation() == stationId and docking:getPort() == index then return true end
    port.occupant = nil
    return false
end

---@param station Entity
---@param ports DockingPortsComponent
---@return integer|nil index
local function freePort(station, ports)
    for index, port in ipairs(ports:getPorts()) do
        if not isHeld(port, station.id, index) then return index end
    end
    return nil
end

---Sends a docked ship that `yieldRule` names out of the station's ports, for `ship`. A virtual ship
---leaves at once; one in the scene glides out, and its port is free when it has left. While a ship
---is still leaving for `ship`, no other is sent out: one port is enough for one arrival.
---@param ship Entity The ship that needs a port
---@param station Entity
---@param ports DockingPortsComponent
function DockingSystem:evictFor(ship, station, ports)
    if not self.yieldRule then return end
    for _, port in ipairs(ports:getPorts()) do
        local holder = port.occupant and alive(port.occupant)
        local docking = holder and holder:get(Docking.Docking)
        if docking and docking:getPhase() == Enums.DockingPhase.Leaving and docking.evictedFor == ship.id then
            return
        end
    end
    for _, port in ipairs(ports:getPorts()) do
        local holder = port.occupant and port.occupant ~= ship.id and alive(port.occupant)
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
---@return integer free, integer total Ports of the station
function DockingSystem:countPorts(station)
    local ports = station:get(Docking.DockingPorts)
    if not ports then return 0, 0 end
    local free = 0
    for index, port in ipairs(ports:getPorts()) do
        if not isHeld(port, station.id, index) then free = free + 1 end
    end
    return free, #ports:getPorts()
end

---Takes the port of the ship farthest from the station among those still flying to one of its
---ports: that ship's docking ends (it asks again later), and its port is free.
---@param station Entity
---@param ports DockingPortsComponent
---@return integer|nil index The freed port, or nil when no ship is on its way
function DockingSystem:bumpApproaching(station, ports)
    local at = bodyOf(station):getPos()
    local index, holder, farthest = nil, nil, -1
    for i, port in ipairs(ports:getPorts()) do
        local ship = port.occupant and alive(port.occupant)
        local docking = ship and ship:get(Docking.Docking)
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
    local index = freePort(station, ports)
    if not index and preempt then index = self:bumpApproaching(station, ports) end
    if not index and evict then
        self:evictFor(ship, station, ports)
        index = freePort(station, ports)
    end
    if not index then return false end

    local port = ports:getPort(index)
    port.occupant = ship.id
    local docking = ship:add(Docking.Docking(station.id, index))
    -- Navigation brings the ship near; the glide does the precise part (see `beginGlide`).
    docking.order = Nav.order(ship, Nav.Orders.MoveTo {
        target = station,
        approach = ApproachSpec.Of { kind = Enums.ApproachKind.StandOff, gapM = self.approachGapM },
    })
    return true
end

---Asks for a docked ship to leave its port. A ship still on its way to the port gives it up at once.
---@param ship Entity
---@return boolean leaving
function DockingSystem:undock(ship)
    local docking = ship:get(Docking.Docking)
    if not docking then return false end
    local phase = docking:getPhase()
    if phase == Enums.DockingPhase.Docked or phase == Enums.DockingPhase.Entering then
        local station = alive(docking:getStation())
        if not station or virtual(ship) then
            self:release(ship, docking)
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
---and controls given back. A ship in a failed docking needs this before it docks again.
---@param ship Entity
---@param docking DockingComponent|nil
function DockingSystem:release(ship, docking)
    docking = docking or ship:get(Docking.Docking)
    if not docking then return end
    self:dropOrder(docking)
    local phase = docking:getPhase()
    if phase == Enums.DockingPhase.Docked or phase == Enums.DockingPhase.Leaving then
        WorldEvents:report("Undocked", { ship = ship, station = alive(docking:getStation()) })
    end
    if phase == Enums.DockingPhase.Entering or phase == Enums.DockingPhase.Docked or phase == Enums.DockingPhase.Leaving then
        self:freeBody(ship)
    end
    local station = alive(docking:getStation())
    local ports = station and station:get(Docking.DockingPorts)
    local port = ports and ports:getPort(docking:getPort())
    if port and port.occupant == ship.id then port.occupant = nil end
    ship:remove(Docking.Docking)
end

---The ship comes to rest in its port.
---@param ship Entity
---@param docking DockingComponent
---@param station Entity
function DockingSystem:arrive(ship, docking, station)
    docking:setPhase(Enums.DockingPhase.Docked)
    WorldEvents:report("Docked", { ship = ship, station = station })
end

---@param docking DockingComponent
function DockingSystem:dropOrder(docking)
    local order = docking.order
    docking.order = nil
    if not order or not Registry:hasEntity(order) then return end
    if order:get(Nav.Components.OrderStatus):hasEnded() then
        Nav.release(order)
    else
        -- The navigation system ends it at its next update; it is released then.
        Nav.cancel(order)
        self.cancelled = self.cancelled or {}
        self.cancelled[#self.cancelled + 1] = order
    end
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

---The orientation of a ship in the port, relative to the station: nose out of the port.
---@param port DockingPort
---@return Quat
local function portFacing(port)
    local o = port.offsetRadii
    local length = math.sqrt(o.right * o.right + o.up * o.up + o.forward * o.forward)
    return Quat.FromLook(Vec3f(o.right / length, o.up / length, o.forward / length), Vec3f(0, 1, 0))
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
---@param phase DockingPhase Entering: out or in to the approach ring, round it to the port and into
---the port; Leaving: from the port straight out to the ring
---@return table[] legs, number total
local function gliderPath(from, port, radius, phase)
    local inPort = scaled(port.offsetRadii, radius)
    local ring = length(scaled(port.approachRadii, radius))
    local portDir = times(inPort, 1 / length(inPort))
    local legs = {}
    if phase == Enums.DockingPhase.Leaving then
        legs[1] = { kind = "line", a = from, b = times(portDir, ring) }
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

---Starts a glide from where the ship is: into the port (`Entering`), out to the approach ring round
---the station to the port's side first, or out of the port to the ring (`Leaving`).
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
    docking.path, docking.pathLength = gliderPath(docking.from, port, radius, phase)
    docking.duration = math.max(self.minGlideS, math.min(self.maxGlideS, docking.pathLength / self.glideSpeed))
end

---@param dt number Seconds
function DockingSystem:update(dt)
    self.profiler:start()
    self:releaseCancelled()
    local dockings = {}
    for ship, docking in Registry:view(Docking.Docking) do dockings[#dockings + 1] = { ship, docking } end
    for _, entry in ipairs(dockings) do
        self:updateDocking(entry[1], entry[2], dt)
    end
    self.profiler:stop()
end

function DockingSystem:releaseCancelled()
    if not self.cancelled then return end
    local waiting = {}
    for _, order in ipairs(self.cancelled) do
        if Registry:hasEntity(order) then
            if order:get(Nav.Components.OrderStatus):hasEnded() then Nav.release(order) else waiting[#waiting + 1] = order end
        end
    end
    self.cancelled = #waiting > 0 and waiting or nil
end

---@param t number 0 to 1
---@return number eased
local function smoothstep(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

---@param ship Entity
---@param docking DockingComponent
---@param dt number
function DockingSystem:updateDocking(ship, docking, dt)
    local phase = docking:getPhase()
    if phase == Enums.DockingPhase.Failed then return end
    local station = alive(docking:getStation())
    if not station or not bodyOf(station) then
        -- The station is gone: whatever the phase, the ship flies on its own.
        self:dropOrder(docking)
        if phase ~= Enums.DockingPhase.Approaching then self:freeBody(ship) end
        docking:setPhase(Enums.DockingPhase.Failed)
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
    local inPort = scaled(port.offsetRadii, radius)
    local facing = portFacing(port)

    if phase == Enums.DockingPhase.Docked then
        -- A virtual ship's body is out of the scene: it is placed in its port when it comes back.
        if virtual(ship) then
            bodyOf(ship):setPos(toWorld(pos, rot, inPort))
            bodyOf(ship):setRot(rot:mul(facing))
        else
            bodyOf(ship):setKinematicTarget(toWorld(pos, rot, inPort), rot:mul(facing))
        end
        return
    end

    docking.progress = math.min(1, docking.progress + dt / docking.duration)
    local s = smoothstep(docking.progress)
    local at = pointOnPath(docking.path, s * docking.pathLength)
    local relative = phase == Enums.DockingPhase.Entering and docking.fromRot:slerp(facing, s) or facing
    bodyOf(ship):setKinematicTarget(toWorld(pos, rot, at), rot:mul(relative))

    if docking.progress >= 1 then
        if phase == Enums.DockingPhase.Entering then
            self:arrive(ship, docking, station)
        else
            self:release(ship, docking)
        end
    end
end

return DockingSystem()
