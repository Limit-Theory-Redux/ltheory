local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local BehaviourTree = require("Shared.Tools.BehaviourTree")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Doctrines = require("Shared.Definitions.CombatDoctrineDefs")
local Maneuvers = require("Shared.Definitions.ManeuverDefs")
local Nav = require("Modules.Navigation")
local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ShipFit = require("Modules.Fitting.ShipFit")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local CombatTactics = require("Modules.Factions.Components.CombatTacticsComponent")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local People = require("Modules.People.Components")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local Stagger = require("Shared.Helpers.Stagger")
local GunBearing = require("Shared.Combat.GunBearing")

-- Design: doc/script/battle-ai.md

---Flies the maneuvers of the ships that fight by a doctrine (`CombatDoctrineDefs`): for every ship on
---a fighting job with a target and a `CombatTacticsComponent`, every `tickS` (each at its own time, `Stagger`) it
---reads what the fight looks like (distance and bearing to the target, closing, its hull, a hit since
---the last look), runs the doctrine's behaviour tree, and keeps the maneuver it picks for at least the
---doctrine's `minManeuverS`, unless an evasion or a retreat comes first. A maneuver is flown as the
---fighting job's navigation order: a Seek through the maneuver's point at speed (no braking for a
---fighter, the doctrine's pass speed for others), with the nose on the target or not, its point moved
---every tick and ordered anew when the nose's goal changes.
---A tactical maneuver (`ManeuverDefs`: a break turn, a Split-S, an Immelmann, a high yo-yo) is flown
---leg by leg and runs to its end; only a retreat cuts in. Every `pairS` the free dogfighters of a
---side form wings within `pairRangeM` (`pair`): a lead and up to `wingSize` - 1 wingmen, the first
---two beside it and the third above and behind. The lead fights by its doctrine, the wingmen by the
---Wingman doctrine on its lead's target (covering it, holding their slots, and bracketing its target
---from both sides and from above: a pincer) until they are gone; a lead short of wingmen takes on
---free ones near it. The captain's traits and morale (`TraitDefs`) shift the doctrine: an
---aggressive captain attacks from wider angles and stays in longer, a cautious one jinks sooner and
---breaks off earlier, low morale breaks off earlier still, and an undisciplined wingman leaves its slot
---to hunt. A ship that broke off patches its hull and modules once out of fire (`repair`) and returns
---to the fight when its hull is whole enough.
---`CombatAgentSystem` picks the target and leaves the flying to this system. Runs at PreSim.
---@class CombatTacticsSystem
local CombatTacticsSystem = Class("CombatTacticsSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- The maneuvers that may cut in on one that has not run its least time.
local PREEMPTS = { evade = true, retreat = true }
-- Damage control: a ship that broke off and has not been hit for `REPAIR_QUIET_S` patches its hull and
-- its modules by `REPAIR_RATE` of their maximum a second, up to `REPAIR_CAP`; it returns to the fight
-- once its hull is `RETURN_FACTOR` times the share it broke off at.
local REPAIR_QUIET_S, REPAIR_RATE, REPAIR_CAP, RETURN_FACTOR = 4, 0.03, 0.8, 1.8
-- How much faster than its doctrine's combat speed a ship breaking off runs.
local RETREAT_SPEED_FACTOR = 1.6

function CombatTacticsSystem:registerVars()
    self.profiler = QuickProfiler("CombatTacticsSystem", false, false)
    self.tickS = 0.35
    self.pairS = 3
    self.pairRangeM = 3000
    -- A wing: its lead and up to three wingmen.
    self.wingSize = 4
    self.nextPairAt = 0
    self.rng = require("Shared.Helpers.SimRandom").get("CombatTacticsSystem")
    ---@type table<string, BehaviourTree>
    self.trees = {}
end

function CombatTacticsSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function CombatTacticsSystem:onPreSim(e)
    self:update()
end

---@param metres number
---@return number
local function units(metres)
    return ScaleConfig:toGameUnits(metres, "starSystem")
end

---The doctrine a ship fights by: its own (`DoctrineComponent`, a bomber's), else from what it is and
---carries; nil for one that has none (it follows its target as before). Armed small hulls dogfight;
---medium and larger ones fight as gunships.
---@param ship Entity
---@return string|nil
function CombatTacticsSystem:doctrineOf(ship)
    local own = ship:get(Factions.Doctrine)
    if own then return own:getDoctrine() end
    if not ship:get(ConstructComponents.WeaponControl) then return nil end
    local targetable = ship:get(ConstructComponents.Targetable)
    local size = targetable and targetable:getSizeClass() or "small"
    if size == "small" then return "Dogfighter" end
    return "Gunship"
end

---Gives a ship on a fighting job its tactics if it has a doctrine. Returns whether it fights by them.
---@param ship Entity
---@return boolean
function CombatTacticsSystem:adopt(ship)
    if ship:get(CombatTactics) then return true end
    -- A virtual ship (`DormantShipSystem`) fights by rates, with no maneuvers.
    if require("Modules.Presence").DormantShips:isDormant(ship) then return false end
    local doctrine = self:doctrineOf(ship)
    if not doctrine then return false end
    local tactics = ship:add(CombatTactics(doctrine))
    -- A fleet spawned at once doesn't think in one frame.
    tactics.nextTickAt = Stagger.next(nil, MarketplaceSystem:now(), self.tickS, ship.id)
    return true
end

---Ends a ship's tactics (its fighting job ended; the order is the job's to drop).
---@param ship Entity
function CombatTacticsSystem:release(ship)
    local tactics = ship:get(CombatTactics)
    if not tactics then return end
    -- Its combat speed and flying were its tactics': it flies at its own again.
    if tactics.speedCapMS then Nav.setMaxSpeed(ship, nil) end
    Nav.setNoseOnCourse(ship, false)
    ship:remove(CombatTactics)
end

-- Conditions and actions ------------------------------------------------------------------------

---The share of its hull and armor together (`ShipFit.leftOf`) a captain breaks off at: the doctrine's, raised by
---caution and low morale, lowered by aggression. Never while more than 0.6 of the hull is left, so that a ship its
---crew has patched can always return.
---@param doctrine CombatDoctrine
---@param hullPart number The part of the two that is the hull's
---@return number 0..1
local function breakOffShare(doctrine, hullPart, caution, aggression, morale)
    local share = doctrine.retreatHull * (0.6 + caution * 0.8 - aggression * 0.4 + (0.6 - morale))
    return math.max(0.05, math.min(0.6 * hullPart, share))
end

local conditions = {
    hullLow = function(c)
        local share = breakOffShare(c.doctrine, c.hullPart, c.caution, c.aggression, c.morale)
        if not c.tactics.brokeOff then return c.left < share end
        -- A ship that broke off stays out until its damage control has patched it well past that: by its hull alone,
        -- as its crew mends no armor.
        return c.hull < math.min(REPAIR_CAP, share / c.hullPart * RETURN_FACTOR)
    end,
    -- A cautious captain jinks again sooner.
    hitLately = function(c)
        return c.hit and c.now - c.tactics.evadedAt >= c.doctrine.evadeCooldownS * (1.3 - c.caution * 0.6)
    end,
    -- Too close, or past the target on a run, or still out short of a new run's distance.
    overshot = function(c)
        local d, maneuver = c.doctrine, c.tactics.maneuver
        if c.distM < d.breakDistanceM then return true end
        if maneuver == "attack" and c.aheadCos < 0 then return true end
        return maneuver == "extend" and c.distM < d.runDistanceM
    end,
    -- The target behind, close, its nose on this ship: it is on the tail.
    onTail = function(c)
        return c.aheadCos < -0.2 and c.distM < c.doctrine.runDistanceM and c.targetFacingCos > 0.75
    end,
    -- The target's nose on this ship as well: a head-on pass.
    headOn = function(c) return c.targetFacingCos > 0.6 end,
    -- Closing fast on a target that faces away: an overshoot coming.
    closingFast = function(c)
        return c.closing > 0.5 * c.speed and c.distM < c.doctrine.runDistanceM * 0.7 and c.targetFacingCos < 0.3
    end,
    -- A wingman's lead had an enemy on its tail lately, or is making its run.
    leadThreatened = function(c) return c.lead ~= nil and c.now - c.lead.tactics.threatenedAt < 2 end,
    leadAttacking = function(c)
        local m = c.lead and c.lead.tactics.maneuver
        return m == "attack" or m == "turnIn" or m == "highYoYo"
    end,
    -- Inside a bomber's release range, or egressing still short of its stand-off.
    inRelease = function(c) return c.distM < c.doctrine.releaseM end,
    egressing = function(c) return c.tactics.maneuver == "egress" and c.distM < c.doctrine.standoffM end,
    tooFar = function(c) return c.distM > c.doctrine.holdMaxM end,
    tooNear = function(c) return c.distM < c.doctrine.holdMinM end,
    -- Nose near the target within a run's reach, or a run under way that still has it ahead.
    linedUp = function(c)
        local d = c.doctrine
        if c.tactics.maneuver == "attack" and c.aheadCos > 0 then return true end
        -- An aggressive captain starts a run from a wider angle off the nose.
        return c.aheadCos >= d.lineUpCos - (c.aggression - 0.5) * 0.3 and c.distM <= d.runDistanceM * 1.6
    end,
}

local actions = {}
for _, name in ipairs({ "attack", "extend", "turnIn", "evade", "retreat", "holdRange", "backOff", "bombRun",
    "egress", "bracket", "formUp" }) do
    actions[name] = function(c)
        c.want = name
        return true
    end
end
for name in pairs(Maneuvers) do
    actions[name] = function(c)
        c.want = name
        return true
    end
end
-- Defending against one on the tail: a break turn or a Split-S, each captain at random.
local defendRng = require("Shared.Helpers.SimRandom").get("CombatTacticsSystem.defend")
actions.defend = function(c)
    c.want = defendRng:getUniform() < 0.5 and "breakTurn" or "splitS"
    return true
end

---@param name string
---@return BehaviourTree
function CombatTacticsSystem:treeOf(name)
    local tree = self.trees[name]
    if not tree then
        tree = BehaviourTree(assert(Doctrines[name], "no combat doctrine " .. tostring(name)).tree, conditions, actions)
        self.trees[name] = tree
    end
    return tree
end

-- The fight as a ship sees it ----------------------------------------------------------------------

---@param body RigidBody
---@return Vec3f
local function velocityOf(body)
    return (body:getVelocity())
end

---Whether the ship was hit past its shield since the last look: its hull or its armor lost some.
---@param ship Entity
---@param tactics CombatTacticsComponent
---@param hull number Its hull share now
---@param now number
---@return boolean
local function noteHit(ship, tactics, hull, now)
    local defense = ship:get(ConstructComponents.Defense)
    local armor = defense and defense:getArmor() or 0
    local hit = tactics.lastHull ~= nil and hull < tactics.lastHull - 1e-6 or armor < (tactics.lastArmor or 0)
    tactics.lastHull, tactics.lastArmor = hull, armor
    if hit then tactics.hitAt = now end
    return hit
end

---What a tick reads, for the conditions and the maneuvers: positions, the unit direction to the
---target, the distance in metres, how far the target is off the nose (a cosine), its hull share and
---whether it was hit since the last look.
---@return table|nil
local function lookAt(ship, target, tactics, doctrine, now)
    local rb = ship:get(PhysicsComponents.RigidBody)
    local trb = target:get(PhysicsComponents.RigidBody)
    local body, targetBody = rb and rb:getRigidBody(), trb and trb:getRigidBody()
    if not body or not targetBody then return nil end
    local p, q = body:getPos(), targetBody:getPos()
    local dx, dy, dz = q.x - p.x, q.y - p.y, q.z - p.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    local inv = dist > 0 and 1 / dist or 0
    local dir = { x = dx * inv, y = dy * inv, z = dz * inv }
    local rot = body:getRot()
    local forward = rot:getForward()
    local targetForward = targetBody:getRot():getForward()
    local v, tv = velocityOf(body), velocityOf(targetBody)
    local health = ship:get(CoreComponents.Health)
    local hull = health and health:getMaxHealth() > 0 and health:getCurrentHealth() / health:getMaxHealth() or 1
    local hit = noteHit(ship, tactics, hull, now)
    local left, hullPart = 1, 1
    if health then left, hullPart = ShipFit.leftOf(ship) end
    -- The captain: their traits and morale, or the middle of each without one.
    local commander = PeopleManager:commanderOf(ship)
    local persona = commander and commander:get(People.Person)
    return {
        ship = ship, target = target, tactics = tactics, doctrine = doctrine, now = now,
        pos = p, targetPos = q, targetVelocity = tv, velocity = v,
        forward = forward, right = rot:getRight(), up = rot:getUp(),
        dir = dir, dist = dist, distM = dist / units(1),
        aheadCos = forward.x * dir.x + forward.y * dir.y + forward.z * dir.z,
        -- How straight the target's nose points at this ship.
        targetFacingCos = -(targetForward.x * dir.x + targetForward.y * dir.y + targetForward.z * dir.z),
        -- How fast the two close (positive) or open, and this ship's own speed, in game units a second.
        closing = (v.x - tv.x) * dir.x + (v.y - tv.y) * dir.y + (v.z - tv.z) * dir.z,
        speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z),
        hull = hull, left = left, hullPart = hullPart, hit = hit,
        aggression = persona and persona:getTrait("aggression") or 0.5,
        caution = persona and persona:getTrait("caution") or 0.5,
        discipline = persona and persona:getTrait("discipline") or 0.6,
        morale = persona and persona:getMorale() or 0.6,
    }
end

---A unit vector across `dir`, turned by `angle` about it.
---@return number, number, number
local function across(dir, angle)
    -- Any vector not along dir, then made perpendicular.
    local ax, ay, az = 0, 1, 0
    if math.abs(dir.y) > 0.9 then ax, ay, az = 1, 0, 0 end
    local ux, uy, uz = dir.y * az - dir.z * ay, dir.z * ax - dir.x * az, dir.x * ay - dir.y * ax
    local ul = math.sqrt(ux * ux + uy * uy + uz * uz)
    ux, uy, uz = ux / ul, uy / ul, uz / ul
    local vx, vy, vz = dir.y * uz - dir.z * uy, dir.z * ux - dir.x * uz, dir.x * uy - dir.y * ux
    local c, s = math.cos(angle), math.sin(angle)
    return ux * c + vx * s, uy * c + vy * s, uz * c + vz * s
end

---Where a maneuver flies to now, and whether the nose stays on the target.
---@param c table The look
---@param maneuver string
---@return Position point, boolean facesTarget
function CombatTacticsSystem:pointOf(c, maneuver)
    local d, p, q, dir = c.doctrine, c.pos, c.targetPos, c.dir
    if maneuver == "attack" then
        -- Through the target's path and past it: where it will be, plus the pass beyond.
        local lead = math.min(c.dist, units(d.runDistanceM)) / math.max(units(300), 1e-9)
        local v = c.targetVelocity
        local pass = units(d.passM)
        return Position(q.x + v.x * math.min(lead, 2) + dir.x * pass, q.y + v.y * math.min(lead, 2) + dir.y * pass,
            q.z + v.z * math.min(lead, 2) + dir.z * pass), true
    elseif maneuver == "turnIn" and c.tactics.offset then
        -- At a point beside the target on its own side, held for the maneuver and carried with the
        -- target: one long curve in, not a chase after a point that jumps.
        local o = c.tactics.offset
        return Position(q.x + o.x, q.y + o.y, q.z + o.z), false
    elseif maneuver == "turnIn" or maneuver == "bombRun" then
        return Position(q.x, q.y, q.z), true
    elseif maneuver == "bracket" then
        -- At the target from the side away from the lead, through and past it.
        local lead = c.lead
        local lx, ly, lz = q.x - lead.pos.x, q.y - lead.pos.y, q.z - lead.pos.z
        local ll = math.max(math.sqrt(lx * lx + ly * ly + lz * lz), 1e-9)
        lx, ly, lz = lx / ll, ly / ll, lz / ll
        local side, pass = units(d.bracketM), units(d.passM)
        if c.tactics.side == 0 then
            -- The third wingman closes the pincer from above the lead's line.
            local ux, uy, uz = c.lead.up.x, c.lead.up.y, c.lead.up.z
            return Position(q.x + ux * side + dir.x * pass, q.y + uy * side + dir.y * pass,
                q.z + uz * side + dir.z * pass), true
        end
        -- Across the lead's line, on the wingman's side: up x the lead's line.
        local sx, sy, sz = -lz * c.tactics.side, 0, lx * c.tactics.side
        local sl = math.max(math.sqrt(sx * sx + sz * sz), 1e-9)
        return Position(q.x + sx / sl * side + dir.x * pass, q.y + dir.y * pass,
            q.z + sz / sl * side + dir.z * pass), true
    elseif maneuver == "formUp" then
        -- The slot beside and behind the lead, where the lead will be in half a second.
        local lead, slot = c.lead, units(d.slotM)
        local r, f, u, v = lead.right, lead.forward, lead.up, lead.velocity
        local s = c.tactics.side
        -- Beside it (the second wingman a little further back), or the third above and behind.
        local across, back, above = slot * s, slot * (0.7 + 0.3 * (c.tactics.slot - 1)), 0
        if s == 0 then across, back, above = 0, slot * 1.3, slot * 0.6 end
        return Position(lead.pos.x + v.x * 0.5 + r.x * across - f.x * back + u.x * above,
            lead.pos.y + v.y * 0.5 + r.y * across - f.y * back + u.y * above,
            lead.pos.z + v.z * 0.5 + r.z * across - f.z * back + u.z * above), false
    elseif maneuver == "egress" then
        -- Straight out, away from the target, a little off its line so the next run comes from aside.
        local ox, oy, oz = across(dir, self.rng:getUniform() * math.pi * 2)
        local out = units(d.standoffM * 1.2)
        local ax, ay, az = -dir.x + ox * 0.35, -dir.y + oy * 0.35, -dir.z + oz * 0.35
        local l = math.max(math.sqrt(ax * ax + ay * ay + az * az), 1e-9)
        return Position(p.x + ax / l * out, p.y + ay / l * out, p.z + az / l * out), false
    elseif maneuver == "holdRange" or maneuver == "backOff" then
        -- On the circle round the target at the hold range: straight out from it to back off, a
        -- part of the way round it (each ship its own way) to hold, its nose on the target or, when more of its
        -- guns bear abeam (`GunBearing`), on its course with the target at its side.
        local rx, ry, rz = -dir.x, -dir.y, -dir.z
        local facesTarget = true
        if maneuver == "holdRange" then
            local turn = (c.ship.id % 2 == 0) and 1 or -1
            -- Round the target in the plane across "up": the tangent is up x radial.
            local tx, tz = -rz * turn, rx * turn
            rx, rz = rx + tx * 0.6, rz + tz * 0.6
            local l = math.max(math.sqrt(rx * rx + ry * ry + rz * rz), 1e-9)
            rx, ry, rz = rx / l, ry / l, rz / l
            local tactics = c.tactics
            if tactics.showsSide == nil then
                local battery = require("Modules.Presence").DormantShips:batteryOf(c.ship)
                if battery then tactics.showsSide = GunBearing.showsSide(battery, turn) end
            end
            facesTarget = not tactics.showsSide
        end
        local hold = units(d.holdM)
        return Position(q.x + rx * hold, q.y + ry * hold, q.z + rz * hold), facesTarget
    elseif maneuver == "extend" then
        -- Out ahead, away from the target, a little off to one side.
        local f = c.forward
        local ox, oy, oz = across(dir, self.rng:getUniform() * math.pi * 2)
        local out = units(d.extendM)
        local ax, ay, az = f.x - dir.x * 0.5 + ox * 0.3, f.y - dir.y * 0.5 + oy * 0.3, f.z - dir.z * 0.5 + oz * 0.3
        local l = math.max(math.sqrt(ax * ax + ay * ay + az * az), 1e-9)
        return Position(p.x + ax / l * out, p.y + ay / l * out, p.z + az / l * out), false
    elseif maneuver == "evade" then
        local f = c.forward
        local ox, oy, oz = across(f, self.rng:getUniform() * math.pi * 2)
        local side, ahead = units(d.evadeM), units(d.evadeM * 0.6)
        return Position(p.x + ox * side + f.x * ahead, p.y + oy * side + f.y * ahead,
            p.z + oz * side + f.z * ahead), false
    end
    -- retreat: straight away from the target, far.
    local away = units(d.extendM * 3)
    return Position(p.x - dir.x * away, p.y - dir.y * away, p.z - dir.z * away), false
end

-- Flying it ----------------------------------------------------------------------------------------

---Sends the maneuver's point to navigation as a Seek order (through the point at speed, no plan, no
---stop): a new order when there is none, it has ended, or the nose's goal changes; else the order's
---point is moved, which costs nothing.
---@param ship Entity
---@param agent CombatAgentComponent
---@param tactics CombatTacticsComponent
---@param c table The look
---@param point Position
---@param facesTarget boolean
function CombatTacticsSystem:fly(ship, agent, tactics, c, point, facesTarget)
    local CombatAgentSystem = require("Modules.Factions.Systems.CombatAgentSystem")
    local order = agent.order
    local live = order and Registry:hasEntity(order) and not order:get(Nav.Components.OrderStatus):hasEnded()
        and order:get(Nav.Components.SeekOrder) ~= nil
    if live and tactics.facesTarget == facesTarget then
        Nav.retarget(order, point)
    else
        CombatAgentSystem:dropOrder(agent)
        local passSpeed = c.doctrine.passSpeedMS and units(c.doctrine.passSpeedMS) or nil
        agent.order = Nav.order(ship, Nav.Orders.Seek {
            target = point, passSpeed = passSpeed, facing = facesTarget and { target = c.target } or nil,
            priority = Nav.Priority.Combat,
        })
    end
    agent.orderKind = "tactics"
    tactics.point, tactics.facesTarget = point, facesTarget
    -- Its doctrine's combat speed (the doctrine can change as a fight wears on, and a formation it
    -- left lifts its limit).
    local cap = c.doctrine.combatSpeedMS
    -- Breaking off it runs at full speed, out of the fight's pace, so pursuers held to theirs fall back.
    if tactics.maneuver == "retreat" and cap then cap = cap * RETREAT_SPEED_FACTOR end
    if tactics.speedCapMS ~= cap or (cap and not ship:get(Nav.Components.MaxSpeed)) then
        Nav.setMaxSpeed(ship, cap and units(cap) or nil)
        tactics.speedCapMS = cap
        -- And it flies like an aircraft: nose on its course, carving its turns, not sliding.
        Nav.setNoseOnCourse(ship, true)
    end
end

---What a captain is like, or the middle of each trait without one.
---@param ship Entity
---@return number aggression, number caution, number morale, PersonComponent|nil person
local function temperOf(ship)
    local commander = PeopleManager:commanderOf(ship)
    local person = commander and commander:get(People.Person)
    return person and person:getTrait("aggression") or 0.5, person and person:getTrait("caution") or 0.5,
        person and person:getMorale() or 0.6, person
end

---Whether a ship is damaged so badly that its captain breaks off, by its doctrine, in the scene or virtual.
---@param ship Entity
---@return boolean
function CombatTacticsSystem:isSpent(ship)
    local health, doctrine = ship:get(CoreComponents.Health), Doctrines[self:doctrineOf(ship)]
    if not health or not doctrine or health:getMaxHealth() <= 0 then return false end
    local aggression, caution, morale = temperOf(ship)
    local left, hullPart = ShipFit.leftOf(ship)
    return left < breakOffShare(doctrine, hullPart, caution, aggression, morale)
end

---Damage control on a ship out of a fight for `seconds`: its crew patches its hull and its modules, each up to
---`REPAIR_CAP` of its maximum. Only a dock makes them whole.
---@param ship Entity
---@param seconds number
function CombatTacticsSystem:patch(ship, seconds)
    local health = ship:get(CoreComponents.Health)
    if not health or health:isDestroyed() or health:getMaxHealth() <= 0 then return end
    local max, current = health:getMaxHealth(), health:getCurrentHealth()
    local share = REPAIR_RATE * seconds
    if current < max * REPAIR_CAP then
        health:setCurrentHealth(math.min(max * REPAIR_CAP, current + max * share))
    end
    ShipFit.repairModules(ship, share, REPAIR_CAP)
end

-- The ships whose tick is due in `update`, and their tactics: taken first, as thinking changes who has some.
local dueShips, dueTactics = {}, {}

function CombatTacticsSystem:update()
    self.profiler:start()
    local now = MarketplaceSystem:now()
    if now >= self.nextPairAt then
        self.nextPairAt = now + self.pairS
        self:pair()
    end
    local n = 0
    for ship, tactics in Registry:view(CombatTactics) do
        if now >= tactics.nextTickAt then
            n = n + 1
            dueShips[n], dueTactics[n] = ship, tactics
        end
    end
    for i = 1, n do
        local ship, tactics = dueShips[i], dueTactics[i]
        dueShips[i], dueTactics[i] = nil, nil
        tactics.nextTickAt = Stagger.next(tactics.nextTickAt, now, self.tickS, ship.id)
        self:repair(ship, tactics, now)
        local agent = ship:get(Factions.CombatAgent)
        -- A wingman fights its lead's target, its weapons on it too.
        local lead = self:leadOf(tactics)
        local leadAgent = lead and lead:get(Factions.CombatAgent)
        if agent and leadAgent and leadAgent.target and agent.orderKind == "tactics" then
            agent.target = leadAgent.target
            local control = ship:get(ConstructComponents.WeaponControl)
            if control then control:setFocusTarget(agent.target) end
        end
        local targetId = agent and agent.target
        local target = targetId and Entity(targetId)
        if target and Registry:hasEntity(target) and agent.orderKind == "tactics" then
            self:think(ship, agent, tactics, target, now)
        else
            tactics.maneuver, tactics.point = nil, nil
        end
    end
    self.profiler:stop()
end

---Damage control on a ship that broke off: once out of fire for a while it is patched up (`patch`), so it can
---return to the fight.
function CombatTacticsSystem:repair(ship, tactics, now)
    local since = tactics.repairedAt or now
    tactics.repairedAt = now
    if not tactics.brokeOff or now - (tactics.hitAt or -math.huge) < REPAIR_QUIET_S then return end
    self:patch(ship, now - since)
end

---A wingman's lead while both fly; the pair is undone when either is gone.
---@param tactics CombatTacticsComponent
---@return Entity|nil
function CombatTacticsSystem:leadOf(tactics)
    if not tactics.leadId then return nil end
    local lead = Entity(tactics.leadId)
    local leadTactics = Registry:hasEntity(lead) and lead:get(CombatTactics)
    if not leadTactics then
        tactics.leadId = nil
        return nil
    end
    return lead
end

---Forms the free dogfighters of each side into wings: a lead short of wingmen takes on the nearest
---free one within `pairRangeM`, and the free ones left pair up, the first the lead. A wingman whose
---lead is gone is free again; a lead keeps the wingmen that still follow it.
function CombatTacticsSystem:pair()
    local leads, free = {}, {}
    for ship, tactics in Registry:view(CombatTactics) do
        local kept = {}
        for _, id in ipairs(tactics.wingIds) do
            local wing = Entity(id)
            local wingTactics = Registry:hasEntity(wing) and wing:get(CombatTactics)
            if wingTactics and wingTactics.leadId == ship.id then kept[#kept + 1] = id end
        end
        tactics.wingIds = kept
        if tactics.doctrine == "Dogfighter" and not self:leadOf(tactics) then
            local rb = ship:get(PhysicsComponents.RigidBody)
            local body = rb and rb:getRigidBody()
            local faction = FactionManager:factionOf(ship)
            if body and faction then
                local entry = { ship = ship, tactics = tactics, pos = body:getPos() }
                if #kept > 0 then
                    leads[faction.id] = leads[faction.id] or {}
                    table.insert(leads[faction.id], entry)
                else
                    free[faction.id] = free[faction.id] or {}
                    table.insert(free[faction.id], entry)
                end
            end
        end
    end
    local range = units(self.pairRangeM)
    local function nearest(a, list, taken, from)
        local best, bestD = nil, range
        for j = from, #list do
            if not taken[j] then
                local b = list[j]
                local dx, dy, dz = a.pos.x - b.pos.x, a.pos.y - b.pos.y, a.pos.z - b.pos.z
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                if d < bestD then best, bestD = j, d end
            end
        end
        return best
    end
    local function join(lead, wing)
        table.insert(lead.tactics.wingIds, wing.ship.id)
        local slot = #lead.tactics.wingIds
        wing.tactics.leadId = lead.ship.id
        wing.tactics.slot = slot
        wing.tactics.side = slot == 3 and 0 or (slot == 1 and 1 or -1)
        wing.tactics.maneuver, wing.tactics.leg = nil, nil
    end
    for factionId, list in pairs(free) do
        table.sort(list, function(a, b) return a.ship.id < b.ship.id end)
        local taken = {}
        -- Leads short of wingmen take on free ones first.
        local own = leads[factionId] or {}
        table.sort(own, function(a, b) return a.ship.id < b.ship.id end)
        for _, lead in ipairs(own) do
            while #lead.tactics.wingIds < self.wingSize - 1 do
                local j = nearest(lead, list, taken, 1)
                if not j then break end
                taken[j] = true
                join(lead, list[j])
            end
        end
        -- The free ones left pair up: the first the lead.
        for i, a in ipairs(list) do
            if not taken[i] then
                local j = nearest(a, list, taken, i + 1)
                if j then
                    taken[i], taken[j] = true, true
                    join(a, list[j])
                end
            end
        end
    end
end

---One tick of a ship's tactics.
function CombatTacticsSystem:think(ship, agent, tactics, target, now)
    local lead = self:leadOf(tactics)
    local doctrineName = lead and "Wingman" or tactics.doctrine
    local doctrine = Doctrines[doctrineName]
    local c = lookAt(ship, target, tactics, doctrine, now)
    if not c then return end
    if lead then
        local rb = lead:get(PhysicsComponents.RigidBody)
        local body = rb and rb:getRigidBody()
        if body then
            local rot = body:getRot()
            c.lead = { tactics = lead:get(CombatTactics), pos = body:getPos(), forward = rot:getForward(),
                right = rot:getRight(), up = rot:getUp(), velocity = body:getVelocity() }
        else
            c.lead = nil
        end
    end
    -- A lead with an enemy on its tail says so: its wingman covers it.
    if not lead and doctrine.runDistanceM and conditions.onTail(c) then tactics.threatenedAt = now end
    self:treeOf(doctrineName):tick(c)
    local want, current = c.want or "turnIn", tactics.maneuver
    -- A tactical maneuver runs to its end (only a retreat cuts in); another maneuver runs its least
    -- time (an evasion its own), unless an evasion or a retreat cuts in.
    if current and want ~= current then
        if Maneuvers[current] then
            if tactics.leg and want ~= "retreat" then want = current end
        else
            local least = current == "evade" and doctrine.evadeS or doctrine.minManeuverS
            if now - tactics.since < least and not PREEMPTS[want] then want = current end
        end
    end
    -- An undisciplined wingman leaves its slot to hunt on its own.
    if want == "formUp" and c.discipline < 0.3 then want = "attack" end
    -- A wingman's maneuvers need its lead: one whose lead is gone turns in instead.
    if (want == "bracket" or want == "formUp") and not c.lead then want = "turnIn" end
    -- Broken off until patched up: it stays out, and returns once its hull allows.
    if want == "retreat" then
        if not tactics.brokeOff then WorldEvents:report("Retreating", { ship = ship, from = c.target }) end
        tactics.brokeOff = true
    elseif tactics.brokeOff then
        tactics.brokeOff, tactics.returnedAt = false, now
    end
    local fresh = want ~= current
    if fresh then
        tactics.maneuver, tactics.since = want, now
        tactics.leg = nil
        if want == "evade" then tactics.evadedAt = now end
        tactics.offset = nil
    end
    -- A turn-in holds its point beside the target until it gets there (within a second's flight),
    -- then picks the next.
    if want == "turnIn" and doctrine.runDistanceM then
        local o = tactics.offset
        if o then
            local at, to = c.pos, c.targetPos
            local ox, oy, oz = to.x + o.x - at.x, to.y + o.y - at.y, to.z + o.z - at.z
            local reach = units(doctrine.combatSpeedMS or 1000)
            if ox * ox + oy * oy + oz * oz < reach * reach then o = nil end
        end
        tactics.offset = o or self:turnInOffset(c, doctrine)
    end
    if Maneuvers[want] then return self:flyManeuver(ship, agent, tactics, c, Maneuvers[want], fresh) end
    -- An extension, a jink, an egress and a retreat keep their point; the others follow the target.
    local keepsPoint = want == "extend" or want == "evade" or want == "retreat" or want == "egress"
    if not fresh and tactics.point and keepsPoint then
        local live = agent.order and Registry:hasEntity(agent.order)
            and not agent.order:get(Nav.Components.OrderStatus):hasEnded()
        if live then return end
    end
    local point, facesTarget = self:pointOf(c, want)
    self:fly(ship, agent, tactics, c, point, facesTarget)
end

---A turn-in's point from its target, as the old game's attack picked it: a random direction on
---the ship's own side of the target (a little flattened), between close in and most of its run
---distance out, near more often than far.
---@param c table The look
---@param doctrine CombatDoctrine
---@return table offset {x, y, z} in game units
function CombatTacticsSystem:turnInOffset(c, doctrine)
    local rng = self.rng
    local x, y, z = rng:getUniform() * 2 - 1, (rng:getUniform() * 2 - 1) * 0.4, rng:getUniform() * 2 - 1
    local l = math.max(math.sqrt(x * x + y * y + z * z), 1e-9)
    x, y, z = x / l, y / l, z / l
    -- The ship's own side: toward the ship, against its line to the target.
    if x * c.dir.x + y * c.dir.y + z * c.dir.z > 0 then x, y, z = -x, -y, -z end
    local near, far = units(doctrine.breakDistanceM or 350) * 2, units(doctrine.runDistanceM) * 0.6
    local r = near + (far - near) * rng:getUniform() ^ 2
    return { x = x * r, y = y * r, z = z * r }
end

---Flies a tactical maneuver's legs in turn: a leg's point is fixed in the ship's axes where the leg
---starts, or follows the target. When the last leg is over the maneuver ends, and the next tick picks
---anew.
---@param definition ManeuverDefinition
---@param fresh boolean Whether the maneuver has just started
function CombatTacticsSystem:flyManeuver(ship, agent, tactics, c, definition, fresh)
    local now = c.now
    if fresh then
        tactics.leg, tactics.legUntil = 0, now
        tactics.mirror = definition.mirror and self.rng:getUniform() < 0.5 and -1 or 1
    end
    if not tactics.leg then return end
    local leg = definition.legs[tactics.leg]
    if now >= tactics.legUntil then
        tactics.leg = tactics.leg + 1
        leg = definition.legs[tactics.leg]
        if not leg then
            -- Over: the next tick's tree picks what comes next.
            tactics.leg, tactics.maneuver = nil, nil
            return
        end
        tactics.legUntil = now + leg.s
        if leg.offset then
            local o, r, u, f, p = leg.offset, c.right, c.up, c.forward, c.pos
            local x, y, z = o[1] * tactics.mirror, o[2], o[3]
            local dx, dy, dz = r.x * x + u.x * y + f.x * z, r.y * x + u.y * y + f.y * z, r.z * x + u.z * y + f.z * z
            local l = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
            local d = units(leg.distM)
            tactics.legPoint = Position(p.x + dx / l * d, p.y + dy / l * d, p.z + dz / l * d)
        end
    end
    local point = leg.toTarget and Position(c.targetPos.x, c.targetPos.y, c.targetPos.z) or tactics.legPoint
    self:fly(ship, agent, tactics, c, point, leg.faceTarget == true)
end

return CombatTacticsSystem()
