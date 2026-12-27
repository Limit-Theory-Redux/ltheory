local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local PresenceComponents = require("Modules.Presence.Components")
local Rendering = require("Modules.Rendering.Components")
local DamageChain = require("Shared.Helpers.DamageChain")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local JumpEvents = require("Shared.Helpers.JumpEvents")
local CombatPower = require("Shared.Combat.CombatPower")
local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")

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
---it, so the flight, travel drive, gravity and navigation systems pass it by, its weapons stop and it
---is no target; it is drawn only within its show range of the camera (a dot or a speck there). What it
---does goes on as data:
---
--- - **Flight**: the head order of its queue (a MoveTo: a job's leg or a docking's approach) is flown
---   by `move` instead of the navigation world: straight at the order's goal, at the speed the
---   navigation estimate gives for the leg (`Nav.estimate`), and done on arrival (`Nav.complete`);
--- - **Docking**: it docks at once on arrival and leaves its port at once (`DockingSystem`);
--- - **Mining**: it takes ore at the rate runs take it (`MiningSystem`);
--- - **Waiting**: a ship that waits for work with no order waits by the nearest station, moving with it.
---
---Any economic ship (or one `allow`ed) goes virtual more than `sleepRange` from the camera (any, in a
---run without one) unless its fight, as target or ward, is near the camera, or it is gliding in or out
---of a port; one flying maneuvers trades them for a Follow on its target and fights by rates (`fight`).
---It comes back where it is when the camera comes within `wakeRange` (`wakesPerFrame` a frame, the
---nearest first), or when a raider picks it as prey or an escort takes it as its ward (`wake`); its
---order then flies on from there. At most `maxPerCheck`
---ships go virtual a check (every `checkS`, its parts over several frames: `checkStep`).
---
---A virtual ship moves along a **leg**: a straight line from where it was, at a velocity, from a start
---time to an end time (`setLeg`), evaluated every frame, so it moves smoothly on the map and comes back
---into the scene where the leg has it, at the leg's velocity. Its **decisions** (the order's goal, a
---leader's or a patrol point's position, a fight) are taken every `decideEvery` frames, in turn by id
---(each frame takes a share of them), and at once when its leg ends (an arrival is never late). Runs
---at PreSim.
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
    -- The check's sleepers go virtual at most this many a frame (`checkStep`).
    self.sleepsPerFrame = 25
    -- The check's waking ships come back at most this many a frame, the nearest the camera first, so
    -- a battle the camera reaches doesn't come back in one frame.
    self.wakesPerFrame = 10
    -- A virtual ship within this of the camera stays drawn (a dot or a speck at that distance: it moves
    -- along its leg every frame), so a fleet in view doesn't pop in when it wakes; farther off it is
    -- hidden, and costs the renderer nothing.
    self.showRange = ScaleConfig:toGameUnits(80e3, "starSystem")
    -- A big ship is drawn farther, out to where its radius covers `hidePx` pixels of a 1080-line screen at
    -- a 60 degree field (`showRangeOf`): an 800 m hull hidden at `showRange` would vanish while still
    -- several pixels tall. The scene list culls what is smaller than its dots still.
    self.hidePx = 0.5
    self.pxPerRadian = 0.5 * 1080 / math.tan(math.rad(30))
    -- The check under way (`checkStep`), nil between checks.
    self.checking = nil
    -- A virtual ship decides every this many frames (by the time since its last decision); it moves
    -- along its leg every frame.
    self.decideEvery = 16
    self.frame = 0
    -- Game seconds since the system began: the legs' clock.
    self.clock = 0
    -- A virtual ship's leg at no less than this (game units a second), when no estimate can be had.
    self.minSpeed = ScaleConfig:toGameUnits(500, "starSystem")
    -- A virtual follower closes on its target this much faster than the target moves.
    self.chaseFactor = 1.3
    -- A virtual follower keeps this far from its target, in game units (the combat agents' follow gap).
    self.followGap = ScaleConfig:toGameUnits(1500, "starSystem")
    -- Armed virtual ships fight a hostile target within this (the tactics range), by their kind's rate.
    self.fightRange = ScaleConfig:toGameUnits(50e3, "starSystem")
    -- A virtual armed ship's damage a second is its kind's rate times this, by the target's
    -- size class (a big target is easier to hit), calibrated against fights in the scene
    -- (`Testbeds/Battle`, LTHEORY_BATTLE_TWIN).
    self.hitBySize = { small = 0.6, medium = 1, large = 1 }
    -- Fights in the scene are uneven (who gets on whose tail, who misses): a virtual ship's fire is
    -- its rate times its luck (drawn once, `luckSpread` either side of 1) times a draw each decision
    -- (`burstSpread` either side of 1), so its targets don't all go down together; both from `rng`.
    self.luckSpread, self.burstSpread, self.rng = 0.8, 0.5, require("Shared.Helpers.SimRandom").get("DormantShipSystem")
    -- Ships that may go virtual though they aren't economic (`allow`), by id.
    self.allowed = {}
    self.enabled = os.getenv("LTHEORY_NO_DORMANCY") == nil
    ---@type Physics|nil
    self.world = nil
    ---@type WeaponCombatSystem|nil
    self.weaponCombat = nil
end

function DormantShipSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---Lets a ship that isn't economic (a testbed's, a scenario's) go virtual as economic ships do.
---@param ship Entity
function DormantShipSystem:allow(ship)
    self.allowed[ship.id] = true
end

---Gives it the scene's physics world and weapons.
---@param world Physics
---@param weaponCombat WeaponCombatSystem|nil
function DormantShipSystem:attach(world, weaponCombat)
    self.world, self.weaponCombat = world, weaponCombat
end

---Wakes every dormant ship and forgets the scene (before it is torn down).
function DormantShipSystem:clear()
    self.checking = nil
    local dormant = {}
    for ship in Registry:view(PresenceComponents.Dormant) do dormant[#dormant + 1] = ship end
    for _, ship in ipairs(dormant) do self:wake(ship) end
    self.world, self.weaponCombat = nil, nil
    self.allowed = {}
end

---@param e EventData
function DormantShipSystem:onPreSim(e)
    if not self.world or not self.enabled then return end
    self.profiler:start()
    local dt = e:deltaTime()
    local CombatAgent = require("Modules.Factions.Components").CombatAgent
    local every = self.decideEvery
    self.frame = self.frame + 1
    self.clock = self.clock + dt
    local clock, turn = self.clock, self.frame % every
    local t = Engine:getTime()
    for ship, dormant in Registry:view(PresenceComponents.Dormant) do
        -- Its leg, where it has it now (held at its end once it ends).
        local t0 = dormant.t0
        if t0 then
            local s, tEnd = clock - t0, dormant.tEnd
            if tEnd and clock >= tEnd then
                s = tEnd - t0
                dormant.legEnded = true
            end
            local pos = dormant.position
            pos.x, pos.y, pos.z = dormant.lx + dormant.vx * s, dormant.ly + dormant.vy * s, dormant.lz + dormant.vz * s
            dormant.body:setPos(pos)
        end
        local due = (dormant.decideDt or 0) + dt
        if ship.id % every == turn or dormant.legEnded then
            dormant.decideDt = 0
            self:move(ship, dormant, due)
            if ship:get(CombatAgent) then self:fight(ship, dormant, due) end
        else
            dormant.decideDt = due
        end
    end
    SubscriberProfile:mark("dormant: move and decide", t)
    self.untilCheck = self.untilCheck - dt
    if self.checking or self.untilCheck <= 0 then
        if not self.checking then self.untilCheck = self.checkS end
        t = Engine:getTime()
        self:checkStep()
        SubscriberProfile:mark("dormant: check", t)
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
    if targeted[ship.id] then return false end
    -- A ship flying maneuvers (`CombatTactics`, its order a Seek) gives them up for a Follow on its
    -- target when it goes virtual (`CombatAgentSystem:fightVirtual`): its whole fight is far from the
    -- camera (`collectTargeted`), and goes on by rates.
    local tactics = ship:get(require("Modules.Factions.Components").CombatTactics)
    if not tactics and not fliesVirtual(ship) then return false end
    local Phase = Enums.DockingPhase
    local phase = require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship)
    if phase == Phase.Entering or phase == Phase.Leaving or phase == Phase.Failed then return false end
    return ship:get(ConstructComponents.ControlInput) ~= nil
end

---Puts ships to sleep and wakes those the camera comes near, a part a frame (`checkPhases`), so no
---frame has the whole of it: which ships fight or are followed, which virtual ones wake, which may
---sleep; then the waking come back, and the sleepers go virtual `sleepsPerFrame` a frame. A ship is
---tested again as it goes to sleep, as frames have passed since it was chosen. Returns whether the
---check is done.
---@return boolean
function DormantShipSystem:checkStep()
    local c = self.checking
    if not c then
        c = { phase = 1, eye = observer(), targeted = {}, economic = {}, waking = {}, sleepers = {}, slept = 0 }
        self.checking = c
    end
    local phase = c.phase
    c.phase = phase + 1
    local t = Engine:getTime()
    if phase == 1 then
        self:collectTargeted(c)
        SubscriberProfile:mark("dormant check: fights and followed", t)
    elseif phase == 2 then
        self:collectWaking(c)
        SubscriberProfile:mark("dormant check: waking", t)
    elseif phase == 3 then
        self:collectSleepers(c)
        SubscriberProfile:mark("dormant check: sleepers", t)
    elseif phase == 4 then
        local waking, n = c.waking, 0
        c.woken = c.woken or 0
        while c.woken < #waking and n < self.wakesPerFrame do
            c.woken = c.woken + 1
            local ship = waking[c.woken]
            if Registry:hasEntity(ship) and ship:get(PresenceComponents.Dormant) then
                self:wake(ship)
                n = n + 1
            end
        end
        SubscriberProfile:mark("dormant check: wake", t)
        if c.woken < #waking then
            c.phase = phase
            return false
        end
        self:showNear(c.eye)
    else
        local sleepers, n = c.sleepers, 0
        while c.slept < #sleepers and n < self.sleepsPerFrame do
            c.slept = c.slept + 1
            local ship = sleepers[c.slept]
            if Registry:hasEntity(ship) and not ship:get(PresenceComponents.Dormant)
                and virtualizable(ship, c.targeted) then
                self:sleep(ship)
                n = n + 1
            end
        end
        SubscriberProfile:mark("dormant check: sleep", t)
        if c.slept < #sleepers then
            c.phase = phase
            return false
        end
        self.checking = nil
        return true
    end
    return false
end

---Whether a ship is within `range` of the eye (never, with no eye).
local function within(ship, eye, range)
    local body = bodyOf(ship)
    return eye ~= nil and body ~= nil and distance(body:getPos(), eye) <= range
end

---The economic ships (captains' posts), and the ships that must stay in the scene: in a fight the
---camera is near, or followed or circled by a ship in it.
---@param c table the check under way
function DormantShipSystem:collectTargeted(c)
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local eye, targeted, economic = c.eye, c.targeted, c.economic
    -- The ships that may go virtual: economic ships (their captains' posts).
    for commander in Registry:view(Economy.EconomyAgent) do
        local ship = PeopleManager:postOf(commander)
        if ship then economic[ship.id] = true end
    end
    for id in pairs(self.allowed) do
        if Registry:getEntityById(id) then economic[id] = true else self.allowed[id] = nil end
    end
    -- A fighting ship and its target or ward are decided together, so neither flips in and out of
    -- the scene: both are in the scene while either is near the camera; else both may be virtual
    -- (their fight goes by rates). A ship that can't be virtual (a station, the player's) keeps one
    -- that fights it in the scene.
    local range = self.sleepRange
    for attacker, combat in Registry:iterEntities(require("Modules.Factions.Components").CombatAgent) do
        for k = 1, 2 do
            local id = k == 1 and combat.target or combat.ward
            local other = id and Registry:getEntityById(id)
            if other and (not economic[id] or within(attacker, eye, range) or within(other, eye, range)) then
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
end

---The virtual ships to wake: targeted, flying an order a virtual ship doesn't, or near the camera.
---@param c table the check under way
function DormantShipSystem:collectWaking(c)
    local waking, targeted, eye = c.waking, c.targeted, c.eye
    local near = {}
    for ship, dormant in Registry:view(PresenceComponents.Dormant) do
        if targeted[ship.id] or not fliesVirtual(ship) or within(ship, eye, self.wakeRange) then
            waking[#waking + 1] = ship
            near[ship] = eye and dormant.position and distance(dormant.position, eye) or 0
        end
    end
    -- The nearest the camera first: they come back a few a frame (`wakesPerFrame`).
    table.sort(waking, function(a, b) return near[a] < near[b] end)
end

---How far off a ship of this body is drawn while virtual: `showRange`, or farther for a big one.
---@param body RigidBody
---@return number
function DormantShipSystem:showRangeOf(body)
    return math.max(self.showRange, body:getBoundingRadius() * self.pxPerRadian / self.hidePx)
end

---Shows the virtual ships within their show range (`showRangeOf`) of the eye and hides those farther off (with no eye,
---none is shown). A ship it shows is drawn where its leg has it.
---@param eye Position|nil
function DormantShipSystem:showNear(eye)
    for ship, dormant in Registry:view(PresenceComponents.Dormant) do
        local show = eye ~= nil and dormant.position ~= nil
            and distance(dormant.position, eye) <= (dormant.showRange or self.showRange)
        if show == (dormant.hidden == true) then
            local render = ship:get(Rendering.Render)
            if render and (dormant.hidden or render:isVisible()) then
                render:setVisible(show)
                dormant.hidden = not show
            end
        end
    end
end

---Up to `maxPerCheck` ships to put to sleep: economic, awake, virtualizable, far from the camera.
---@param c table the check under way
function DormantShipSystem:collectSleepers(c)
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local sleepers, targeted, eye = c.sleepers, c.targeted, c.eye
    local function consider(ship)
        if ship and Registry:hasEntity(ship) and not ship:get(PresenceComponents.Dormant)
            and virtualizable(ship, targeted) then
            local body = bodyOf(ship)
            if body and (not eye or distance(body:getPos(), eye) > self.sleepRange) then
                sleepers[#sleepers + 1] = ship
            end
        end
    end
    for commander in Registry:view(Economy.EconomyAgent) do
        if #sleepers >= self.maxPerCheck then break end
        consider(PeopleManager:postOf(commander))
    end
    for id in pairs(self.allowed) do
        if #sleepers >= self.maxPerCheck then break end
        consider(Registry:getEntityById(id))
    end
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
    -- Hidden unless the camera is near enough to see it (`showNear` keeps that up to date).
    local p = body:getPos()
    local render = ship:get(Rendering.Render)
    local eye = observer()
    dormant.showRange = self:showRangeOf(body)
    if render and render:isVisible() and not (eye and distance(p, eye) <= dormant.showRange) then
        render:setVisible(false)
        dormant.hidden = true
    end
    dormant.position = Position(p.x, p.y, p.z)
    dormant.body = body
    self.world:removeRigidBody(body)
    ship:add(dormant)
    -- Its maneuvers, if it flew any, give way to a Follow on its target.
    require("Modules.Factions.Systems.CombatAgentSystem"):fightVirtual(ship)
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

---The estimate of a virtual ship's flight to `target`. It flies straight through the bodies in its way, so a leg can
---start or end inside one: the estimate is then taken from over it (`NavEstimate.outside`).
---@param ship Entity
---@param target Entity|Position
---@return NavEstimateResult
local function estimateLeg(ship, target)
    local NavEstimate = require("Shared.Helpers.NavEstimate")
    local request = require("Shared.Helpers.EstimateRequest").build(ship, { target })
    local start, goals, Goal = request.start, request.goals, NavEstimate.Goal
    local x, y, z = Goal.X + 1, Goal.Y + 1, Goal.Z + 1
    start[1], start[2], start[3] = NavEstimate.outside(request, start[1], start[2], start[3])
    goals[x], goals[y], goals[z] = NavEstimate.outside(request, goals[x], goals[y], goals[z])
    return NavEstimate.many(request, request.ship, start, goals, request.goalCount)[1]
end

---The speed a virtual ship flies a leg of `length` toward `target` at: the leg's length over the
---navigation estimate's time (however slow the ship), or `minSpeed` when there is no estimate (a
---target that is gone, or an estimate that failed, which is logged once with its reason).
---@param ship Entity
---@param target Entity|Position
---@param length number
---@return number
function DormantShipSystem:legSpeed(ship, target, length)
    local ok, estimate = pcall(estimateLeg, ship, target)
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

-- A virtual ship's goal is worked out again after this long on its leg (seconds), and when its leg
-- ends: far out it only drifts with its target's orbit.
local GOAL_REFRESH_S = 1
-- A leg's end within this many seconds of flight (at its speed) of the goal is an arrival: the goal
-- drifts (a station's orbit) while the leg is flown toward where it was.
local ARRIVE_S = 0.1
-- A leg whose goal has moved off to this many times the length it was timed for is timed again.
local LEG_REGROWN = 4
-- Its body is turned to its heading only when that has turned by more than this (the cosine, about a
-- degree): nobody sees a virtual ship, and a straight leg is one turn.
local TURN_COS = 0.9998

---Sets a virtual ship's velocity (kept on its component, given to its body when it wakes), in place.
---@param dormant DormantComponent
local function setVelocity(dormant, x, y, z)
    local v = dormant.velocity
    if v then
        v.x, v.y, v.z = x, y, z
    else
        dormant.velocity = Vec3f(x, y, z)
    end
end

---Sets a virtual ship's leg: from `p` at velocity (vx, vy, vz), from now for `duration` seconds (for
---good, with none), where it then stops (`legEnded`). Its velocity is the leg's.
---@param dormant DormantComponent
---@param p Position
---@param duration number|nil
function DormantShipSystem:setLeg(dormant, p, vx, vy, vz, duration)
    dormant.lx, dormant.ly, dormant.lz = p.x, p.y, p.z
    dormant.vx, dormant.vy, dormant.vz = vx, vy, vz
    dormant.t0 = self.clock
    dormant.tEnd = duration and self.clock + duration or nil
    dormant.legEnded = false
    local pos = dormant.position
    pos.x, pos.y, pos.z = p.x, p.y, p.z
    setVelocity(dormant, vx, vy, vz)
end

---Ends a virtual ship's leg where it is: it rests (no velocity) until a decision gives it another.
---@param dormant DormantComponent
local function clearLeg(dormant)
    dormant.t0, dormant.tEnd, dormant.legEnded = nil, nil, false
    dormant.velocity = nil
end

---Turns a virtual ship's body to the unit heading (nx, ny, nz), if it has turned enough since the last.
---@param dormant DormantComponent
---@param body RigidBody
local function face(dormant, body, nx, ny, nz)
    local f = dormant.facing
    if f and f.x * nx + f.y * ny + f.z * nz > TURN_COS then return end
    if f then
        f.x, f.y, f.z = nx, ny, nz
    else
        f = Vec3f(nx, ny, nz)
        dormant.facing = f
    end
    -- Straight up or down, the y axis is no "up" to turn by.
    body:setRot(Quat.FromLook(f, math.abs(ny) > 0.99 and Vec3f(0, 0, 1) or Vec3f(0, 1, 0)))
end

---Decides a virtual ship's leg: along its head order (a MoveTo) toward the order's goal, done on
---arrival; along a Follow or Patrol (`moveAlong`); with no order, with the station it waits by.
---@param ship Entity
---@param dormant DormantComponent
---@param dt number Seconds since its last decision
function DormantShipSystem:move(ship, dormant, dt)
    local body = dormant.body or bodyOf(ship)
    if not body then return end
    dormant.body = body
    -- With no leg, where its body is: a port or a mining run may have placed it.
    if not dormant.t0 then
        local q, pos = body:getPos(), dormant.position
        pos.x, pos.y, pos.z = q.x, q.y, q.z
    end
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
        return self:moveAlong(ship, dormant, order, body)
    end
    if not (navOrder and spec) or order:get(Nav.Components.OrderStatus):hasEnded() then
        -- Its leg dropped without an arrival (the order cancelled): the drive's jump ends here.
        self:endJump(ship, dormant, body)
        dormant.orderId, dormant.goal = nil, nil
        local station = dormant.anchorId and Registry:getEntityById(dormant.anchorId)
        local stationBody = station and bodyOf(station)
        if stationBody and dormant.offset then
            -- With the station: where it is by it now, moving as it moves until the next decision.
            local s, o, v = stationBody:getPos(), dormant.offset, stationBody:getVelocity()
            self:setLeg(dormant, Position(s.x + o.x, s.y + o.y, s.z + o.z), v.x, v.y, v.z, nil)
            body:setPos(dormant.position)
        else
            clearLeg(dormant)
            if not dormant.anchorId and not require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then
                self:anchor(ship, dormant)
            end
        end
        return
    end
    dormant.anchorId, dormant.offset = nil, nil
    local goal = dormant.goal
    dormant.goalAge = (dormant.goalAge or 0) + dt
    if not goal or dormant.orderId ~= order.id or dormant.legEnded or dormant.goalAge >= GOAL_REFRESH_S then
        goal = require("Shared.Helpers.OrderHandlers")[Enums.NavOrderKind.MoveTo].goal(spec, ship)
        dormant.goal, dormant.goalAge = goal, 0
    end
    if not goal then
        clearLeg(dormant)
        return
    end
    local p, t = dormant.position, goal.targetPos
    local dx, dy, dz = t.x - p.x, t.y - p.y, t.z - p.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    local left = d - (goal.safeRange or 0)
    local nx, ny, nz = d > 1e-9 and dx / d or 0, d > 1e-9 and dy / d or 0, d > 1e-9 and dz / d or 0
    -- The leg's speed is timed once for its length; a target that has moved off far beyond it (a leader
    -- gone under its drive) is a new leg, timed again: else the chase keeps the pace of the short one.
    local regrown = dormant.orderId == order.id and dormant.legLength
        and left > LEG_REGROWN * math.max(dormant.legLength, 1)
    if dormant.orderId ~= order.id or regrown then
        dormant.orderId = order.id
        dormant.legLength = math.max(left, 0)
        local targetId = spec:getTargetEntityId()
        dormant.speed = self:legSpeed(ship, targetId and Registry:getEntityById(targetId) or t, math.max(left, 0))
        -- Through a storm the leg takes longer, as a flown ship's drive would.
        dormant.speed = dormant.speed / require("Modules.Weather.Systems.WeatherSystem"):slowdownAlong(p, t)
        -- A leg long enough for a flown ship to take its drive is a jump out and, at its end, an
        -- arrival: reported as a flown ship's drive would, without one.
        local jumped = dormant.jumped
        dormant.jumped = jumped or self:legJumps(ship, left)
        if dormant.jumped and not jumped then
            JumpEvents:report(JumpEvents.Depart, ship, p, Vec3f(nx, ny, nz), true)
        end
    end
    local speed = dormant.speed
    if left <= speed * ARRIVE_S + (goal.arrivalRadius or 0) then
        local stop = math.max(0, d - math.max(left, 0))
        dormant.position = Position(t.x - nx * stop, t.y - ny * stop, t.z - nz * stop)
        body:setPos(dormant.position)
        clearLeg(dormant)
        dormant.orderId, dormant.goal = nil, nil
        if dormant.jumped then
            dormant.jumped = false
            JumpEvents:report(JumpEvents.Arrive, ship, dormant.position, Vec3f(nx, ny, nz), true)
        end
        Nav.complete(order)
        return
    end
    self:setLeg(dormant, p, nx * speed, ny * speed, nz * speed, left / speed)
    if d > 1e-9 then face(dormant, body, nx, ny, nz) end
end

---Decides a virtual ship's leg along a Follow order (toward its leader, `followGap` short of it,
---closing at `chaseFactor` times the leader's speed or at its own leg speed, whichever is more) or a
---Patrol order (through its points in turn, at its leg speed). Its own speed is timed again when the way
---left has grown to `LEG_REGROWN` times the one it was timed for, as when a leader has left it behind.
---Within `ARRIVE_S` of flight it is there, and is put there. Neither order ends by itself.
---@param ship Entity
---@param dormant DormantComponent
---@param order Entity
---@param body RigidBody
function DormantShipSystem:moveAlong(ship, dormant, order, body)
    local Nav = require("Modules.Navigation")
    local follow, patrol = order:get(Nav.Components.FollowOrder), order:get(Nav.Components.PatrolOrder)
    local p, goal, stop, leader = dormant.position, nil, 0, nil
    if follow then
        leader = Registry:getEntityById(follow:getLeaderEntityId())
        local leaderBody = leader and bodyOf(leader)
        if not leaderBody then
            clearLeg(dormant)
            return
        end
        goal, stop = leaderBody:getPos(), self.followGap
    else
        local points = patrol:getPoints()
        local index = patrol:getIndex()
        goal = points[index]
        if not goal then
            clearLeg(dormant)
            return
        end
    end
    local dx, dy, dz = goal.x - p.x, goal.y - p.y, goal.z - p.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    local leg = order.id .. ":" .. (leader and leader.id or patrol:getIndex())
    local left = math.max(d - stop, 0)
    -- A wing timed while it was together must not keep that pace across the system.
    if dormant.legKey ~= leg or left > LEG_REGROWN * math.max(dormant.alongLength, stop) then
        dormant.legKey, dormant.alongLength = leg, left
        dormant.speed = self:legSpeed(ship, leader or goal, left)
    end
    local speed = dormant.speed
    local leaderVirtual = leader and leader:get(PresenceComponents.Dormant)
    -- (One in the scene, watched by the camera, has the speed of its body.)
    local ahead = leader and not leaderVirtual and bodyOf(leader)
    local pace = leaderVirtual and leaderVirtual.speed or ahead and ahead:getVelocity():length()
    if pace then speed = math.max(speed, pace * self.chaseFactor) end
    if d - stop <= speed * ARRIVE_S then
        -- The rest of the way is a moment's flight: at a jump's speed that is thousands of kilometres.
        if d > stop then
            local k = (d - stop) / d
            p.x, p.y, p.z = p.x + dx * k, p.y + dy * k, p.z + dz * k
            body:setPos(p)
        end
        if patrol then
            -- As the order handler takes a patrol on (`OrderHandlers`): the next point, round to the
            -- first for a loop; done at the last point of one that doesn't loop.
            local points = patrol:getPoints()
            if patrol:getIndex() >= #points and not patrol:isLoop() then
                dormant.legKey = nil
                clearLeg(dormant)
                Nav.complete(order)
                return
            end
            patrol:setIndex(patrol:getIndex() % #points + 1)
        end
        clearLeg(dormant)
        return
    end
    local nx, ny, nz = dx / d, dy / d, dz / d
    self:setLeg(dormant, p, nx * speed, ny * speed, nz * speed, (d - stop) / speed)
    face(dormant, body, nx, ny, nz)
end

---The damage a second a ship of a kind deals from afar when every shot hits: by its pairs of guns, those of its point
---defence only against ships that aren't large; a kind without point defence by its `virtualDps`.
---@param kindDef ShipKindDefinition
---@param size string The target's size class
---@return number
local function farRate(kindDef, size)
    local guns, light = HullStyleDefs.gunPairsOf(kindDef.name)
    if not guns then return kindDef.virtualDps or 0 end
    local pair = Config.game.battles.farPairs
    return guns * pair.heavyAndLine + (CombatPower.LARGE[size] and 0 or light * pair.pointDefense)
end

---The hull damage a second a ship of a kind deals to a target from afar, as many of its shots as hit such a target.
---@param kindDef ShipKindDefinition
---@param target Entity
---@return number
function DormantShipSystem:rateAt(kindDef, target)
    local targetable, body = target:get(ConstructComponents.Targetable), bodyOf(target)
    local size = targetable and targetable:getSizeClass() or "small"
    local radiusM = body and ScaleConfig:toRealMeters(body:getBoundingRadius(), "starSystem") or 0
    return farRate(kindDef, size) * CombatPower.hitOn(size, radiusM, self.hitBySize, Config.game.battles.hitNarrow)
end

---A virtual armed ship fights its target by rates: while the target is hostile, armed (a raid's prey
---is held up, not shot) and within `fightRange`, it deals its kind's damage a second (`farRate`), times
---the share of the shots that hit such a target (`CombatPower.hitOn`), its luck and the decision's
---burst. The damage goes down the `DamageChain`, as a shot's in the scene does, and what gets past the
---shield is reported as hits are (`DamageEvents`), so the target is destroyed and its wreck left as a
---shot-down ship's.
---@param ship Entity
---@param dormant DormantComponent
---@param dt number
function DormantShipSystem:fight(ship, dormant, dt)
    local Factions = require("Modules.Factions.Components")
    local combat = ship:get(Factions.CombatAgent)
    local target = combat and combat.target and Registry:getEntityById(combat.target)
    if not target or not target:get(ConstructComponents.WeaponControl) then return end
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    if not FactionManager:engages(FactionManager:factionOf(ship), target, ship) then return end
    local a, b = bodyOf(ship), bodyOf(target)
    if not a or not b or distance(a:getPos(), b:getPos()) > self.fightRange then return end
    if dormant.kindDef == nil then dormant.kindDef = self:kindOf(ship) or false end
    if not dormant.luck then dormant.luck = 1 + (2 * self.rng:getUniform() - 1) * self.luckSpread end
    local dps = dormant.kindDef and self:rateAt(dormant.kindDef, target) or 0
    local health = target:get(require("Modules.Core.Components").Health)
    if dps <= 0 or not health or health:isDestroyed() then return end
    local burst = 1 + (2 * self.rng:getUniform() - 1) * self.burstSpread
    local damage = dps * dormant.luck * burst * dt
    local _, armor, hull = DamageChain.deal(target, damage)
    DamageEvents:report(target.id, ship, armor + hull)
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

---Gives a ship back the components it lacked while virtual, with the drag of the modules and cargo it has now.
---@param ship Entity
---@param stashed Component[]
local function unstash(ship, stashed)
    for _, component in ipairs(stashed) do ship:add(component) end
    local well, profile = ship:get(PhysicsComponents.GravityWell), ConstructComponents.FlightProfile.ProfileOf(ship)
    if well and profile then well:setLinearDrag(profile.linearDrag) end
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
    unstash(ship, dormant.stashed)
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
