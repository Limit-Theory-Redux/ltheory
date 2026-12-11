local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local PresenceComponents = require("Modules.Presence.Components")
local Rendering = require("Modules.Rendering.Components")
local JumpEvents = require("Shared.Helpers.JumpEvents")

-- Design: doc/script/presence.md

-- What a virtual ship gives up: the components the flight systems run it by. It keeps its travel
-- drive, which the estimates of its legs (and its captain's planning) count, but without controls
-- the drive system passes it by.
local STASHED = {
    ConstructComponents.ControlInput,
    PhysicsComponents.GravityWell,
}

---Keeps the AI ships far from the camera as **virtual** ships (`DormantComponent`), the way to 1-2k
---ships: a virtual ship's body is out of the physics world, its flight components (`STASHED`) are off
---it, so the flight, travel drive, gravity and navigation systems pass it by, its weapons stop, it is
---no target and it isn't drawn. What it does goes on as data:
---
--- - **Flight**: the head order of its queue (a MoveTo: a job's leg or a docking's approach) is flown
---   by `move` instead of the navigation world: straight at the order's goal, at the speed the
---   navigation estimate gives for the leg (`Nav.estimate`), and done on arrival (`Nav.complete`);
--- - **Docking**: it docks at once on arrival and leaves its port at once (`DockingSystem`);
--- - **Mining**: it takes ore at the rate runs take it (`MiningSystem`);
--- - **Waiting**: a ship that waits for work with no order waits by the nearest station, moving with it.
---
---Any economic ship goes virtual more than `sleepRange` from the camera (any, in a run without one)
---unless it is fighting (`CombatAgent`), someone's target or ward, or gliding in or out of a port. It
---comes back where it is when the camera comes within `wakeRange`, or when a raider picks it as prey or
---an escort takes it as its ward (`wake`); its order then flies on from there. At most `maxPerCheck`
---ships go virtual a check (every `checkS`). A virtual ship is stepped every `stepEvery` frames, by
---the time since its last step (in turn, by its id, so each frame steps a share of them): it is far
---from the camera and not drawn, so its moves need not be smooth. Runs at PreSim.
---@class DormantShipSystem
local DormantShipSystem = Class("DormantShipSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function DormantShipSystem:registerVars()
    self.profiler = QuickProfiler("DormantShipSystem", false, false)
    self.wakeRange = ScaleConfig:toGameUnits(30e3, "starSystem")
    self.sleepRange = ScaleConfig:toGameUnits(40e3, "starSystem")
    self.checkS = 1
    self.untilCheck = 0
    self.maxPerCheck = 100
    -- A virtual ship is stepped every this many frames, by the time since its last step.
    self.stepEvery = 4
    self.frame = 0
    -- A virtual ship's leg at no less than this (game units a second), when no estimate can be had.
    self.minSpeed = ScaleConfig:toGameUnits(500, "starSystem")
    -- A virtual follower closes on its target this much faster than the target moves.
    self.chaseFactor = 1.3
    -- A virtual follower keeps this far from its target, in game units (the combat agents' follow gap).
    self.followGap = ScaleConfig:toGameUnits(1500, "starSystem")
    -- Armed virtual ships fight a hostile target within this (the tactics range), by their kind's rate.
    self.fightRange = ScaleConfig:toGameUnits(50e3, "starSystem")
    self.enabled = os.getenv("LTHEORY_NO_DORMANCY") == nil
    ---@type Physics|nil
    self.world = nil
    ---@type WeaponCombatSystem|nil
    self.weaponCombat = nil
end

function DormantShipSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---Gives it the scene's physics world and weapons.
---@param world Physics
---@param weaponCombat WeaponCombatSystem|nil
function DormantShipSystem:attach(world, weaponCombat)
    self.world, self.weaponCombat = world, weaponCombat
end

---Wakes every dormant ship and forgets the scene (before it is torn down).
function DormantShipSystem:clear()
    local dormant = {}
    for ship in Registry:view(PresenceComponents.Dormant) do dormant[#dormant + 1] = ship end
    for _, ship in ipairs(dormant) do self:wake(ship) end
    self.world, self.weaponCombat = nil, nil
end

---@param e EventData
function DormantShipSystem:onPreSim(e)
    if not self.world or not self.enabled then return end
    self.profiler:start()
    local dt = e:deltaTime()
    local CombatAgent = require("Modules.Factions.Components").CombatAgent
    local every = self.stepEvery
    self.frame = self.frame + 1
    local turn = self.frame % every
    for ship, dormant in Registry:view(PresenceComponents.Dormant) do
        local due = (dormant.stepDt or 0) + dt
        if ship.id % every == turn then
            dormant.stepDt = 0
            self:move(ship, dormant, due)
            if ship:get(CombatAgent) then self:fight(ship, dormant, due) end
        else
            dormant.stepDt = due
        end
    end
    self.untilCheck = self.untilCheck - dt
    if self.untilCheck <= 0 then
        self.untilCheck = self.checkS
        self:check()
    end
    self.profiler:stop()
end

---@return Position|nil
local function observer()
    if not CameraManager:getActiveCameraEntity() then return nil end
    return CameraManager:getEye()
end

---@param a Position
---@param b Position
---@return number
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@param ship Entity
---@return RigidBody|nil
local function bodyOf(ship)
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody()
end

-- The orders a virtual ship flies (`move`, `moveAlong`): a MoveTo, a Follow, a Patrol, and a Hold,
-- which keeps it where it is. A ship whose head order is another (an Orbit, a Seek) stays in the
-- scene, where the navigation world flies it.
local VIRTUAL_ORDERS = { MoveToOrder = true, FollowOrder = true, PatrolOrder = true, HoldOrder = true }

---Whether a ship's head order (if any) is one a virtual ship flies.
---@param ship Entity
---@return boolean
local function fliesVirtual(ship)
    local Nav = require("Modules.Navigation")
    local queue = ship:get(Nav.Components.OrderQueue)
    local headId = queue and queue:head()
    local order = headId and Registry:getEntityById(headId)
    if not order then return true end
    for name in pairs(VIRTUAL_ORDERS) do
        if order:get(Nav.Components[name]) then return true end
    end
    return false
end

---Whether the ship may be virtual: an economic ship (awake) that isn't fighting, nobody's target or
---ward, not gliding in or out of a port, and with no head order a virtual ship doesn't fly.
---@param ship Entity
---@param targeted table<integer, boolean> The ships a fighting ship has as its target or ward
---@return boolean
local function virtualizable(ship, targeted)
    if targeted[ship.id] or not fliesVirtual(ship) then return false end
    -- A fighting ship flying maneuvers (`CombatTactics`) is in a fight that needs the scene.
    if ship:get(require("Modules.Factions.Components").CombatTactics) then return false end
    local Phase = Enums.DockingPhase
    local phase = require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship)
    if phase == Phase.Entering or phase == Phase.Leaving or phase == Phase.Failed then return false end
    return ship:get(ConstructComponents.ControlInput) ~= nil
end

---Puts ships to sleep and wakes those the camera comes near.
function DormantShipSystem:check()
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local eye = observer()
    local sleepers, waking = {}, {}
    local targeted = {}
    -- The ships that may go virtual: economic ships (their captains' posts).
    local economic = {}
    for commander in Registry:view(Economy.EconomyAgent) do
        local ship = PeopleManager:postOf(commander)
        if ship then economic[ship.id] = true end
    end
    local function near(ship)
        local body = bodyOf(ship)
        return eye ~= nil and body ~= nil and distance(body:getPos(), eye) <= self.sleepRange
    end
    -- A fighting ship and its target or ward are decided together, so neither flips in and out of
    -- the scene: both are in the scene while either is near the camera; else both may be virtual
    -- (their fight goes by rates). A ship that can't be virtual (a station, the player's) keeps one
    -- that fights it in the scene.
    for attacker, combat in Registry:iterEntities(require("Modules.Factions.Components").CombatAgent) do
        for _, id in ipairs({ combat.target or false, combat.ward or false }) do
            local other = id and Registry:getEntityById(id)
            if other and (near(attacker) or near(other) or not economic[id]) then
                targeted[attacker.id], targeted[id] = true, true
            end
        end
    end
    -- The leader a ship in the scene follows, and the ship it circles, stay in the scene too: its
    -- navigation reads their bodies (`NavOrderSystem` lets go of one that leaves).
    local Nav = require("Modules.Navigation")
    for _, kind in ipairs({ Nav.Components.FollowOrder, Nav.Components.OrbitOrder }) do
        for order, spec in Registry:iterEntities(kind) do
            local navOrder = order:get(Nav.Components.NavOrder)
            local status = order:get(Nav.Components.OrderStatus)
            local ship = navOrder and Registry:getEntityById(navOrder:getShipId())
            local id = spec.getLeaderEntityId and spec:getLeaderEntityId() or spec:getTargetEntityId()
            if ship and id and not (status and status:hasEnded()) and not ship:get(PresenceComponents.Dormant) then
                targeted[id] = true
            end
        end
    end
    for ship in Registry:view(PresenceComponents.Dormant) do
        local body = bodyOf(ship)
        if targeted[ship.id] or not fliesVirtual(ship)
            or (eye and body and distance(body:getPos(), eye) <= self.wakeRange) then
            waking[#waking + 1] = ship
        end
    end
    for commander in Registry:view(Economy.EconomyAgent) do
        if #sleepers >= self.maxPerCheck then break end
        local ship = PeopleManager:postOf(commander)
        if ship and Registry:hasEntity(ship) and not ship:get(PresenceComponents.Dormant) and virtualizable(ship, targeted) then
            local body = bodyOf(ship)
            if body and (not eye or distance(body:getPos(), eye) > self.sleepRange) then sleepers[#sleepers + 1] = ship end
        end
    end
    for _, ship in ipairs(waking) do self:wake(ship) end
    for _, ship in ipairs(sleepers) do self:sleep(ship) end
end

---The station nearest a point, with a body.
---@param at Position
---@return Entity|nil
local function nearestStation(at)
    local best, bestDist = nil, math.huge
    for station in Registry:view(Economy.Marketplace) do
        local body = bodyOf(station)
        if body then
            local d = distance(body:getPos(), at)
            if d < bestDist then best, bestDist = station, d end
        end
    end
    return best
end

---@param ship Entity
---@return WeaponBattery|nil
function DormantShipSystem:batteryOf(ship)
    if not self.weaponCombat then return nil end
    for _, battery in ipairs(self.weaponCombat:getBatteries()) do
        if battery.ship == ship or (battery.ship and battery.ship.id == ship.id) then return battery end
    end
    return nil
end

---Puts a ship to sleep.
---@param ship Entity
function DormantShipSystem:sleep(ship)
    local body = bodyOf(ship)
    if not body or not self.world then return end
    local dormant = PresenceComponents.Dormant()
    for _, kind in ipairs(STASHED) do
        local component = ship:get(kind)
        if component then
            dormant.stashed[#dormant.stashed + 1] = component
            ship:remove(kind)
        end
    end
    local battery = self:batteryOf(ship)
    if battery and self.weaponCombat:suspendBattery(battery) then dormant.battery = battery end
    local targetable = ship:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(false) end
    local render = ship:get(Rendering.Render)
    if render and render:isVisible() then
        render:setVisible(false)
        dormant.hidden = true
    end
    local p = body:getPos()
    dormant.position = Position(p.x, p.y, p.z)
    self.world:removeRigidBody(body)
    ship:add(dormant)
    self:anchor(ship, dormant)
end

---Ties a virtual ship that waits with no order to the nearest station, so it moves with it; one
---with an order (or in a port) moves on its own.
---@param ship Entity
---@param dormant DormantComponent
function DormantShipSystem:anchor(ship, dormant)
    dormant.anchorId, dormant.offset = nil, nil
    local queue = ship:get(require("Modules.Navigation").Components.OrderQueue)
    if (queue and queue:head()) or require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then return end
    local p = dormant.position
    local station = nearestStation(p)
    local stationBody = station and bodyOf(station)
    if stationBody then
        local s = stationBody:getPos()
        dormant.anchorId, dormant.offset = station.id, Vec3d(p.x - s.x, p.y - s.y, p.z - s.z)
    end
end

---The speed a virtual ship flies a leg of `length` toward `target` at: the leg's length over the
---navigation estimate's time (however slow the ship), or `minSpeed` when there is no estimate (an
---unreachable target, or an estimate that failed, which is logged once with its reason).
---@param ship Entity
---@param target Entity|Position
---@param length number
---@return number
function DormantShipSystem:legSpeed(ship, target, length)
    local Nav = require("Modules.Navigation")
    local ok, estimate = pcall(Nav.estimate, ship, target)
    if not ok and not self.estimateFailed then
        self.estimateFailed = true
        Log.Warn("[DormantShips] a virtual leg's estimate failed (legs fly at minSpeed): %s", tostring(estimate))
    end
    local time = ok and estimate and estimate.reachable and estimate.time
    if time and time > 0 then return length / time end
    return self.minSpeed
end

---Ends the jump a virtual ship's leg was under, where it is, if it was.
---@param ship Entity
---@param dormant DormantComponent
---@param body RigidBody
function DormantShipSystem:endJump(ship, dormant, body)
    if not dormant.jumped then return end
    dormant.jumped = false
    JumpEvents:report(JumpEvents.Arrive, ship, body:getPos(), body:getRot():getForward(), true)
end

---Whether a flown ship would take its travel drive on a leg of `length`: it has one, the
---autopilot may use it, and the leg is longer than `PlanFlight.driveMinLength` (the flown ships'
---rule; the leg's estimated time already counts the drive, so it can't decide).
---@param ship Entity
---@param length number
---@return boolean
function DormantShipSystem:legJumps(ship, length)
    if not ship:get(ConstructComponents.TravelDrive) or Config.game.autoPilot.enableTravelDrive == false then
        return false
    end
    local PlanFlight = require("Shared.Helpers.PlanFlight")
    return length > PlanFlight.driveMinLength(ConstructComponents.FlightProfile.ProfileOf(ship))
end

---Moves a virtual ship for `dt`: along its head order (a MoveTo) toward the order's goal, done on
---arrival; with no order, with the station it waits by.
---@param ship Entity
---@param dormant DormantComponent
---@param dt number
function DormantShipSystem:move(ship, dormant, dt)
    local body = bodyOf(ship)
    if not body then return end
    local Nav = require("Modules.Navigation")
    local queue = ship:get(Nav.Components.OrderQueue)
    local headId = queue and queue:head()
    local order = headId and Registry:getEntityById(headId)
    local navOrder = order and order:get(Nav.Components.NavOrder)
    local spec = order and order:get(Nav.Components.MoveToOrder)
    local running = navOrder and not order:get(Nav.Components.OrderStatus):hasEnded()
    if running and (order:get(Nav.Components.FollowOrder) or order:get(Nav.Components.PatrolOrder)) then
        self:endJump(ship, dormant, body)
        dormant.anchorId, dormant.offset = nil, nil
        return self:moveAlong(ship, dormant, order, body, dt)
    end
    if not (navOrder and spec) or order:get(Nav.Components.OrderStatus):hasEnded() then
        -- Its leg dropped without an arrival (the order cancelled): the drive's jump ends here.
        self:endJump(ship, dormant, body)
        local station = dormant.anchorId and Registry:getEntityById(dormant.anchorId)
        local stationBody = station and bodyOf(station)
        if stationBody and dormant.offset then
            local s, o = stationBody:getPos(), dormant.offset
            dormant.position = Position(s.x + o.x, s.y + o.y, s.z + o.z)
            body:setPos(dormant.position)
            dormant.velocity = stationBody:getVelocity()
        elseif not dormant.anchorId and not require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then
            self:anchor(ship, dormant)
        end
        return
    end
    dormant.anchorId, dormant.offset = nil, nil
    local goal = require("Shared.Helpers.OrderHandlers")[Enums.NavOrderKind.MoveTo].goal(spec, ship)
    if not goal then return end
    local p, t = body:getPos(), goal.targetPos
    local dx, dy, dz = t.x - p.x, t.y - p.y, t.z - p.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    local left = d - (goal.safeRange or 0)
    local nx, ny, nz = d > 1e-9 and dx / d or 0, d > 1e-9 and dy / d or 0, d > 1e-9 and dz / d or 0
    if dormant.orderId ~= order.id then
        dormant.orderId = order.id
        local targetId = spec:getTargetEntityId()
        dormant.speed = self:legSpeed(ship, targetId and Registry:getEntityById(targetId) or t, math.max(left, 0))
        -- Through a storm the leg takes longer, as a flown ship's drive would.
        dormant.speed = dormant.speed / require("Modules.Weather.Systems.WeatherSystem"):slowdownAlong(p, t)
        -- A leg long enough for a flown ship to take its drive is a jump out and, at its end, an
        -- arrival: reported as a flown ship's drive would, without one.
        dormant.jumped = self:legJumps(ship, left)
        if dormant.jumped then
            JumpEvents:report(JumpEvents.Depart, ship, p, Vec3f(nx, ny, nz), true)
        end
    end
    local step = dormant.speed * dt
    if left <= step + (goal.arrivalRadius or 0) then
        local stop = math.max(0, d - math.max(left, 0))
        dormant.position = Position(t.x - nx * stop, t.y - ny * stop, t.z - nz * stop)
        body:setPos(dormant.position)
        dormant.orderId, dormant.velocity = nil, nil
        if dormant.jumped then
            dormant.jumped = false
            JumpEvents:report(JumpEvents.Arrive, ship, dormant.position, Vec3f(nx, ny, nz), true)
        end
        Nav.complete(order)
        return
    end
    dormant.position = Position(p.x + nx * step, p.y + ny * step, p.z + nz * step)
    body:setPos(dormant.position)
    dormant.velocity = Vec3f(nx * dormant.speed, ny * dormant.speed, nz * dormant.speed)
    if d > 1e-9 then body:setRot(Quat.FromLook(Vec3f(nx, ny, nz), Vec3f(0, 1, 0))) end
end

---Moves a virtual ship along a Follow order (toward its leader, `followGap` short of it, closing at
---`chaseFactor` times the leader's speed or at its own leg speed, whichever is more) or a Patrol
---order (through its points in turn, at its leg speed). Neither ends by itself.
---@param ship Entity
---@param dormant DormantComponent
---@param order Entity
---@param body RigidBody
---@param dt number
function DormantShipSystem:moveAlong(ship, dormant, order, body, dt)
    local Nav = require("Modules.Navigation")
    local follow, patrol = order:get(Nav.Components.FollowOrder), order:get(Nav.Components.PatrolOrder)
    local p, goal, stop, leader = body:getPos(), nil, 0, nil
    if follow then
        leader = Registry:getEntityById(follow:getLeaderEntityId())
        local leaderBody = leader and bodyOf(leader)
        if not leaderBody then return end
        goal, stop = leaderBody:getPos(), self.followGap
    else
        local points = patrol:getPoints()
        local index = patrol:getIndex()
        goal = points[index]
        if not goal then return end
    end
    local dx, dy, dz = goal.x - p.x, goal.y - p.y, goal.z - p.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    local leg = order.id .. ":" .. (leader and leader.id or patrol:getIndex())
    if dormant.legKey ~= leg then
        dormant.legKey = leg
        dormant.speed = self:legSpeed(ship, leader or goal, math.max(d - stop, 0))
    end
    local speed = dormant.speed
    local leaderVirtual = leader and leader:get(PresenceComponents.Dormant)
    if leaderVirtual and leaderVirtual.speed then speed = math.max(speed, leaderVirtual.speed * self.chaseFactor) end
    local step = speed * dt
    if d - stop <= step then
        if patrol then
            -- As the order handler takes a patrol on (`OrderHandlers`): the next point, round to the
            -- first for a loop; done at the last point of one that doesn't loop.
            local points = patrol:getPoints()
            if patrol:getIndex() >= #points and not patrol:isLoop() then
                dormant.legKey, dormant.velocity = nil, nil
                Nav.complete(order)
                return
            end
            patrol:setIndex(patrol:getIndex() % #points + 1)
        end
        if d > stop and d > 1e-9 then
            local k = (d - stop) / d
            dormant.position = Position(p.x + dx * k, p.y + dy * k, p.z + dz * k)
            body:setPos(dormant.position)
        end
        dormant.velocity = nil
        return
    end
    local nx, ny, nz = dx / d, dy / d, dz / d
    dormant.position = Position(p.x + nx * step, p.y + ny * step, p.z + nz * step)
    body:setPos(dormant.position)
    dormant.velocity = Vec3f(nx * speed, ny * speed, nz * speed)
    body:setRot(Quat.FromLook(Vec3f(nx, ny, nz), Vec3f(0, 1, 0)))
end

---A virtual armed ship fights its target by rates: while the target is hostile, armed (a raid's prey
---is held up, not shot) and within `fightRange`, it takes the ship's kind's `virtualDps` a second off
---the target's hull, reported as hits are (`DamageEvents`), so the target is destroyed and its wreck
---left as a shot-down ship's.
---@param ship Entity
---@param dormant DormantComponent
---@param dt number
function DormantShipSystem:fight(ship, dormant, dt)
    local Factions = require("Modules.Factions.Components")
    local combat = ship:get(Factions.CombatAgent)
    local target = combat and combat.target and Registry:getEntityById(combat.target)
    if not target or not target:get(ConstructComponents.WeaponControl) then return end
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    if not FactionManager:isHostile(FactionManager:factionOf(ship), FactionManager:factionOf(target)) then return end
    local a, b = bodyOf(ship), bodyOf(target)
    if not a or not b or distance(a:getPos(), b:getPos()) > self.fightRange then return end
    if dormant.kindDef == nil then dormant.kindDef = self:kindOf(ship) or false end
    local dps = dormant.kindDef and dormant.kindDef.virtualDps or 0
    local health = target:get(require("Modules.Core.Components").Health)
    if dps <= 0 or not health or health:isDestroyed() then return end
    local damage = dps * dt
    health:setCurrentHealth(math.max(0, health:getCurrentHealth() - damage))
    require("Shared.Helpers.DamageEvents"):report(target.id, ship, damage)
end

---The `ShipKindDefs` entry of a spawned ship (its kind, as the spawner made it), or nil.
---@param ship Entity
---@return table|nil
function DormantShipSystem:kindOf(ship)
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        if entry.entity == ship then return require("Shared.Definitions.ShipKindDefs")[entry.kind] end
    end
    return nil
end

---Brings a virtual ship back into the scene where it is (nothing for one that is not virtual). A
---ship in a port or on a mining run is placed by those systems.
---@param ship Entity
function DormantShipSystem:wake(ship)
    local dormant = ship:get(PresenceComponents.Dormant)
    if not dormant then return end
    local body = bodyOf(ship)
    if body and self.world then
        local placed = require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) ~= nil
            or ship:get(Economy.Mining) ~= nil
        if not placed then body:setPos(dormant.position) end
        self.world:addRigidBody(body)
        -- It moves on as the mover moved it (or rests), not at what it had when it left the world,
        -- perhaps several legs ago.
        if not placed then body:setVelocity(dormant.velocity or Vec3f(0, 0, 0), Vec3f(0, 0, 0)) end
    end
    if dormant.hidden then
        local render = ship:get(Rendering.Render)
        if render then render:setVisible(true) end
    end
    for _, component in ipairs(dormant.stashed) do ship:add(component) end
    -- Its controls come back at rest, and its travel drive idle: the axes and the drive's state are
    -- the last a navigation step left before it went virtual, and a ship that wakes with no order would
    -- fly off on them. The next order's step sets them again.
    local controls = ship:get(ConstructComponents.ControlInput)
    if controls then controls:clearAxes() end
    local drive = ship:get(ConstructComponents.TravelDrive)
    if drive then
        drive:setState("idle")
        drive:setCurrentMult(1.0)
        drive:setChargeTime(0)
        drive:setActiveTime(0)
    end
    if dormant.battery and self.weaponCombat then self.weaponCombat:resumeBattery(dormant.battery) end
    local targetable = ship:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(true) end
    ship:remove(PresenceComponents.Dormant)
end

---@param ship Entity
---@return boolean
function DormantShipSystem:isDormant(ship)
    return ship:get(PresenceComponents.Dormant) ~= nil
end

---How many ships are dormant.
---@return integer
function DormantShipSystem:count()
    local n = 0
    for _ in Registry:view(PresenceComponents.Dormant) do n = n + 1 end
    return n
end

return DormantShipSystem()
