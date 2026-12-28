local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local BehaviourTree = require("Shared.Tools.BehaviourTree")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Doctrines = require("Shared.Definitions.CombatDoctrineDefs")
local ManeuverDefs = require("Shared.Definitions.ManeuverDefs")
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
local FightFit = require("Shared.Combat.FightFit")
local GunBearing = require("Shared.Combat.GunBearing")
local NavAgentHelper = require("Shared.Helpers.NavAgentHelper")

local Maneuvers = ManeuverDefs.all

-- Design: doc/script/battle-ai.md

---Flies the maneuvers of the ships that fight by a doctrine (`CombatDoctrineDefs`): for every ship on
---a fighting job with a target and a `CombatTacticsComponent`, every `tickS` (each at its own time, `Stagger`) it
---reads what the fight looks like (distance and bearing to the target, closing, its hull, a hit since
---the last look), runs the doctrine's behaviour tree, and keeps the maneuver it picks for at least the
---least time, unless an evasion or a retreat comes first. What a doctrine measures in turning radii, half turns and
---shares of a top speed is worked out for the ship it is flown by (`fitOf`, `FightFit`). A maneuver is flown as the
---fighting job's navigation order: a Seek through the maneuver's point at speed (no braking for a
---fighter, the doctrine's pass speed for others), with the nose on the target or not, its point moved
---every tick and ordered anew when the nose's goal changes.
---A ship boosts (`tendBoost`) to get away (breaking off, out after a run, off an enemy's guns behind it) and to close
---a long gap, on what its capacitor holds above the reserve its captain keeps for the guns.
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
-- A ship's measures (`fitOf`) are worked out again after so long: its engines and thrusters may have been hit.
local FIT_AGAIN_S = 10
-- The reach of the guns of a ship whose battery isn't known, in metres.
local DEFAULT_REACH_M = 30e3
-- A run at a large target ends farther out by this share of its hull's radius, so there is room to turn away.
local WIDE_BREAK = 0.3
-- A combat speed that moved by less than this share is left as it was.
local SPEED_STEP = 0.02
-- A wingman aims so many seconds of its lead's flight ahead of its slot, and makes up what it is behind by in so many.
local SLOT_AHEAD_S, SLOT_CATCH_UP_S = 3, 4
-- A maneuver's kept point is spent within so many turning radii of it.
local SPENT_R = 1.2

-- Boost: the share of its pool a captain in the middle of every trait keeps for the guns, how far caution raises and
-- aggression lowers it, and its bounds. A ship starts to boost with `START` more than that.
local RESERVE, RESERVE_LEAN, RESERVE_LEAST, RESERVE_MOST, START = 0.45, 0.3, 0.2, 0.75, 0.15
-- What counts of that reserve when a ship boosts to get away, by maneuver.
local AWAY = { retreat = 0.4, breakTurn = 0.8, splitS = 0.8, extend = 1, egress = 1 }
-- The maneuvers it closes a long gap in, and what counts of the reserve then.
local CLOSES, CLOSING = { turnIn = true, attack = true, bombRun = true, bracket = true, formUp = true }, 1.25
-- A veteran waits for the nose to come round before boosting (this cosine to the way there), as boost only pushes
-- ahead; a rookie doesn't, and flies a wider turn for it. Once boosting, it may be off by `ALIGNED_SLACK` more.
local ALIGNED, ALIGNED_SLACK = 0.7, 0.2
-- The fighting experience at which a captain is halfway to a veteran, and what counts as such.
local HALF_VETERAN, FIGHTING = 10, { "war", "patrol", "raid", "bounty" }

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

---Ends the boost and the speed limit a ship's maneuvers gave it.
---@param ship Entity
---@param tactics CombatTacticsComponent
function CombatTacticsSystem:restSpeed(ship, tactics)
    Nav.setBoost(ship, 0)
    if tactics.speedCapMS then Nav.setMaxSpeed(ship, nil) end
    tactics.speedCapMS = nil
end

---Ends a ship's tactics (its fighting job ended; the order is the job's to drop).
---@param ship Entity
function CombatTacticsSystem:release(ship)
    local tactics = ship:get(CombatTactics)
    if not tactics then return end
    -- Its combat speed and flying were its tactics': it flies at its own again.
    self:restSpeed(ship, tactics)
    Nav.setNoseOnCourse(ship, false)
    ship:remove(CombatTactics)
end

-- Conditions and actions ------------------------------------------------------------------------

---The share of its hull a captain breaks off at: the doctrine's, raised by caution and low morale, lowered by
---aggression.
---@param doctrine CombatDoctrine
---@return number 0..1
local function breakOffShare(doctrine, caution, aggression, morale)
    local share = doctrine.retreatHull * (0.6 + caution * 0.8 - aggression * 0.4 + (0.6 - morale))
    return math.max(0.05, math.min(0.6, share))
end

local conditions = {
    hullLow = function(c)
        local share = breakOffShare(c.doctrine, c.caution, c.aggression, c.morale)
        -- A ship that broke off stays out until its damage control has patched it well past that.
        if c.tactics.brokeOff then share = math.min(REPAIR_CAP, share * RETURN_FACTOR) end
        return c.hull < share
    end,
    -- A cautious captain jinks again sooner.
    hitLately = function(c)
        return c.hit and c.now - c.tactics.evadedAt >= c.fit.evadeCooldownS * (1.3 - c.caution * 0.6)
    end,
    -- Too close, or past the target on a run, or still out short of a new run's distance.
    overshot = function(c)
        local maneuver = c.tactics.maneuver
        if c.gapM < c.fit.breakM + WIDE_BREAK * c.targetRadiusM then return true end
        if maneuver == "attack" and c.aheadCos < 0 then return true end
        return maneuver == "extend" and c.gapM < c.fit.runM
    end,
    -- The target behind, close, its nose on this ship: it is on the tail.
    onTail = function(c)
        return c.aheadCos < -0.2 and c.gapM < c.fit.tailM and c.targetFacingCos > 0.75
    end,
    -- The target's nose on this ship as well: a head-on pass.
    headOn = function(c) return c.targetFacingCos > 0.6 end,
    -- Closing fast on a target that faces away: an overshoot coming.
    closingFast = function(c)
        return c.closing > units(0.5 * c.fit.speedMS) and c.gapM < c.fit.runM * 0.7 and c.targetFacingCos < 0.3
    end,
    -- A wingman's lead had an enemy on its tail lately, or is making its run.
    leadThreatened = function(c) return c.lead ~= nil and c.now - c.lead.tactics.threatenedAt < 2 end,
    leadAttacking = function(c)
        local m = c.lead and c.lead.tactics.maneuver
        return m == "attack" or m == "turnIn" or m == "highYoYo"
    end,
    -- Inside a bomber's release range, or egressing still short of its stand-off.
    inRelease = function(c) return c.gapM < c.fit.releaseM end,
    egressing = function(c) return c.tactics.maneuver == "egress" and c.gapM < c.fit.standoffM end,
    tooFar = function(c) return c.gapM > c.fit.holdMaxM end,
    tooNear = function(c) return c.gapM < c.fit.holdMinM end,
    -- Nose near the target within a run's reach, or a run under way that still has it ahead.
    linedUp = function(c)
        if c.tactics.maneuver == "attack" and c.aheadCos > 0 then return true end
        -- An aggressive captain starts a run from a wider angle off the nose.
        return c.aheadCos >= c.doctrine.lineUpCos - (c.aggression - 0.5) * 0.3
            and c.gapM <= c.fit.runM * 1.6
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

---How well a captain fights by what they have done, 0 (nobody aboard, or their first fight) towards 1.
---@param commander Entity|nil
---@return number
local function skillOf(commander)
    local career = commander and commander:get(People.Career)
    if not career then return 0 end
    local done = 0
    for i = 1, #FIGHTING do done = done + career:getExperience(FIGHTING[i]) end
    return done / (done + HALF_VETERAN)
end

-- How the ship at hand flies (`fitOf`).
local figures = {}

---A doctrine's measures for a ship (`FightFit`), kept with its tactics: worked out when the doctrine it fights by
---changes (a wingman's is another than a lead's), and now and then as its engines may have been hit. Its captain's
---skill is looked up along with them.
---@param ship Entity
---@param tactics CombatTacticsComponent
---@param name string The doctrine
---@param now number
---@return FightFigures
function CombatTacticsSystem:fitOf(ship, tactics, name, now)
    local fit = tactics.fit
    if fit and tactics.fitName == name and now >= tactics.fitAt and now - tactics.fitAt < FIT_AGAIN_S then
        return fit
    end
    local profile, doctrine = ConstructComponents.FlightProfile.ProfileOf(ship), Doctrines[name]
    local rb = ship:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if doctrine.holdReach and not tactics.reachM then
        local battery = require("Modules.Presence").DormantShips:batteryOf(ship)
        local reach = battery and battery.longestRange or 0
        tactics.reachM = reach > 0 and ScaleConfig:toRealMeters(reach, "starSystem") or nil
    end
    figures.topMS = ScaleConfig:toRealMeters(profile.maxSpeed, "starSystem")
    figures.turnRate = profile.pilotTurnRate
    figures.turnBuildS, figures.turnEaseS = profile.turnBuildS, profile.turnEaseS
    figures.radiusM = body and ScaleConfig:toRealMeters(body:getBoundingRadius(), "starSystem") or 0
    figures.reachM = tactics.reachM or DEFAULT_REACH_M
    tactics.fit, tactics.fitName, tactics.fitAt = FightFit.fit(fit or {}, doctrine, figures), name, now
    tactics.radiusM = figures.radiusM
    tactics.skill = skillOf(PeopleManager:commanderOf(ship))
    return tactics.fit
end

---How near its target a ship starts its maneuvers, in metres, by the doctrine it has now or would have; nil for one
---without any.
---@param ship Entity
---@return number|nil
function CombatTacticsSystem:approachOf(ship)
    local tactics = ship:get(CombatTactics)
    if tactics and tactics.fit then return tactics.fit.approachM end
    local name = self:doctrineOf(ship)
    if not name then return nil end
    local profile, doctrine = ConstructComponents.FlightProfile.ProfileOf(ship), Doctrines[name]
    return FightFit.approach(doctrine, ScaleConfig:toRealMeters(profile.maxSpeed, "starSystem"), DEFAULT_REACH_M)
end

---What a tick reads, for the conditions and the maneuvers: positions, the unit direction to the
---target, the distance in metres and that from hull to hull (`gapM`), how far the target is off the nose (a cosine),
---its hull share and whether it was hit since the last look.
---@return table|nil
local function lookAt(ship, target, tactics, doctrine, fit, now)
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
    local distM, targetRadiusM = dist / units(1), targetBody:getBoundingRadius() / units(1)
    -- The captain: their traits and morale, or the middle of each without one.
    local commander = PeopleManager:commanderOf(ship)
    local persona = commander and commander:get(People.Person)
    return {
        ship = ship, target = target, tactics = tactics, doctrine = doctrine, fit = fit, now = now,
        pos = p, targetPos = q, targetVelocity = tv, velocity = v,
        forward = forward, right = rot:getRight(), up = rot:getUp(),
        dir = dir, dist = dist, distM = distM, targetRadiusM = targetRadiusM,
        gapM = math.max(0, distM - targetRadiusM - tactics.radiusM),
        aheadCos = forward.x * dir.x + forward.y * dir.y + forward.z * dir.z,
        -- How straight the target's nose points at this ship.
        targetFacingCos = -(targetForward.x * dir.x + targetForward.y * dir.y + targetForward.z * dir.z),
        -- How fast the two close (positive) or open, in game units a second.
        closing = (v.x - tv.x) * dir.x + (v.y - tv.y) * dir.y + (v.z - tv.z) * dir.z,
        hull = hull, hit = hit,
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
    local fit, p, q, dir = c.fit, c.pos, c.targetPos, c.dir
    if maneuver == "attack" then
        -- Through the target's path and past it: where it will be, plus the pass beyond.
        local lead = math.min(c.gapM / fit.speedMS, 2)
        local v = c.targetVelocity
        local pass = units(fit.passM + c.targetRadiusM)
        return Position(q.x + v.x * lead + dir.x * pass, q.y + v.y * lead + dir.y * pass,
            q.z + v.z * lead + dir.z * pass), true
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
        local side, pass = units(fit.bracketM + c.targetRadiusM), units(fit.passM + c.targetRadiusM)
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
        -- Ahead of the slot beside and behind the lead, along the lead's way: it flies beside it, at its speed
        -- (`paceOf`), instead of round a point it can't stop at.
        local lead, slot = c.lead, units(fit.slotM)
        local r, f, u, v = lead.right, lead.forward, lead.up, lead.velocity
        local s = c.tactics.side
        -- Beside it (the second wingman a little further back), or the third above and behind.
        local across, back, above = slot * s, slot * (0.7 + 0.3 * (c.tactics.slot - 1)), 0
        if s == 0 then across, back, above = 0, slot * 1.3, slot * 0.6 end
        local x = lead.pos.x + r.x * across - f.x * back + u.x * above
        local y = lead.pos.y + r.y * across - f.y * back + u.y * above
        local z = lead.pos.z + r.z * across - f.z * back + u.z * above
        -- How far it has to the slot, or below 0 how far it is ahead of it, along the lead's nose.
        local dx, dy, dz = x - p.x, y - p.y, z - p.z
        local ahead = dx * f.x + dy * f.y + dz * f.z
        c.toSlot = ahead < 0 and ahead or math.sqrt(dx * dx + dy * dy + dz * dz)
        return Position(x + v.x * SLOT_AHEAD_S, y + v.y * SLOT_AHEAD_S, z + v.z * SLOT_AHEAD_S), false
    elseif maneuver == "egress" then
        -- Straight out, away from the target, a little off its line so the next run comes from aside.
        local ox, oy, oz = across(dir, self.rng:getUniform() * math.pi * 2)
        local out = units(fit.standoffM * 1.2)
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
        local hold = units(fit.holdM + c.targetRadiusM + c.tactics.radiusM)
        return Position(q.x + rx * hold, q.y + ry * hold, q.z + rz * hold), facesTarget
    elseif maneuver == "extend" then
        -- Out ahead, away from the target, a little off to one side: far enough to clear a large hull.
        local f = c.forward
        local ox, oy, oz = across(dir, self.rng:getUniform() * math.pi * 2)
        local out = units(fit.extendM)
        local side = 0.3 + 0.7 * math.min(1, c.targetRadiusM / math.max(c.distM, 1))
        local ax, ay, az = f.x - dir.x * 0.5 + ox * side, f.y - dir.y * 0.5 + oy * side, f.z - dir.z * 0.5 + oz * side
        local l = math.max(math.sqrt(ax * ax + ay * ay + az * az), 1e-9)
        return Position(p.x + ax / l * out, p.y + ay / l * out, p.z + az / l * out), false
    elseif maneuver == "evade" then
        local f = c.forward
        local ox, oy, oz = across(f, self.rng:getUniform() * math.pi * 2)
        local side, ahead = units(fit.evadeM), units(fit.evadeM * 0.35)
        return Position(p.x + ox * side + f.x * ahead, p.y + oy * side + f.y * ahead,
            p.z + oz * side + f.z * ahead), false
    end
    -- retreat: straight away from the target, far.
    local away = units(fit.retreatM)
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
    if live and tactics.facesTarget == facesTarget and (not facesTarget or tactics.facesId == c.target.id) then
        Nav.retarget(order, point)
    else
        CombatAgentSystem:dropOrder(agent)
        local passSpeed = c.fit.passSpeedMS and units(c.fit.passSpeedMS) or nil
        agent.order = Nav.order(ship, Nav.Orders.Seek {
            target = point, passSpeed = passSpeed, facing = facesTarget and { target = c.target } or nil,
            priority = Nav.Priority.Combat,
        })
    end
    agent.orderKind = "tactics"
    tactics.point, tactics.facesTarget, tactics.facesId = point, facesTarget, c.target.id
    self:hasten(ship, tactics, c, point)
end

---How fast a ship flies what it flies now, in metres a second at most: nil for all it can.
---@param c table The look
---@param maneuver string|nil
---@return number|nil
local function paceOf(c, maneuver)
    local fit = c.fit
    -- Breaking off it runs at full speed, out of the fight's pace, so pursuers held to theirs fall back; and one far
    -- behind catches up.
    if maneuver == "retreat" then return nil end
    if maneuver == "formUp" and c.lead then
        local v = c.lead.velocity
        local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) + (c.toSlot or 0) / SLOT_CATCH_UP_S
        return math.max(0.3 * fit.topMS, math.min(fit.topMS, speed / units(1)))
    end
    if maneuver ~= "backOff" and maneuver ~= "holdRange" and c.gapM > fit.farM then return nil end
    return fit.speedMS
end

---The least share of its pool a ship may boost down to in a maneuver, or nil when it has no use for boost in it.
---@param c table The look
---@param maneuver string|nil
---@param way number How far it is to where it flies, in metres
---@return number|nil
local function reserveFor(c, maneuver, way)
    local counts = AWAY[maneuver] or CLOSES[maneuver] and way > c.fit.boostM and CLOSING
    if not counts then return nil end
    local reserve = RESERVE + (c.caution - c.aggression) * RESERVE_LEAN
    return math.max(RESERVE_LEAST, math.min(RESERVE_MOST, reserve)) * counts
end

---Has a ship boost while its maneuver has use for it, its nose is on its way and its capacitor holds more than its
---captain keeps for the guns; and lets go when not. One without a capacitor doesn't boost: its reactor would feed
---that, and its guns with it. Boost ends with its tactics too (`release`), and with whoever else takes the controls
---(`ControlOwnerSystem`).
---@param ship Entity
---@param tactics CombatTacticsComponent
---@param c table The look
---@param point Position Where it flies to
---@return boolean boosts
function CombatTacticsSystem:tendBoost(ship, tactics, c, point)
    local input = ship:get(ConstructComponents.ControlInput)
    if not input then return false end
    local boosting = input:getBoost() > 0
    local p, f = c.pos, c.forward
    local dx, dy, dz = point.x - p.x, point.y - p.y, point.z - p.z
    local way = math.sqrt(dx * dx + dy * dy + dz * dz)
    local reserve = reserveFor(c, tactics.maneuver, way / units(1))
    local capacitor = reserve and ship:get(ConstructComponents.WeaponCapacitor)
    local charge = capacitor and capacitor:getChargeShare()
    local boosts = false
    if charge and way > 0 then
        local aligned = ALIGNED * tactics.skill - (boosting and ALIGNED_SLACK or 0)
        boosts = charge > reserve + (boosting and 0 or START)
            and (dx * f.x + dy * f.y + dz * f.z) / way >= aligned
    end
    if boosts ~= boosting then Nav.setBoost(ship, boosts and 1 or 0) end
    return input:getBoost() > 0
end

---Holds a ship to the speed of what it flies now (its doctrine can change as a fight wears on, and a formation it
---left lifts its limit), or lets it boost.
---@param ship Entity
---@param tactics CombatTacticsComponent
---@param c table The look
---@param point Position Where it flies to
function CombatTacticsSystem:hasten(ship, tactics, c, point)
    local cap = nil
    if not self:tendBoost(ship, tactics, c, point) then cap = paceOf(c, tactics.maneuver) end
    local held = ship:get(Nav.Components.MaxSpeed) ~= nil and tactics.speedCapMS or nil
    if not cap then
        if ship:get(Nav.Components.MaxSpeed) then Nav.setMaxSpeed(ship, nil) end
        tactics.speedCapMS = nil
    elseif not held or math.abs(cap - held) > SPEED_STEP * held then
        Nav.setMaxSpeed(ship, units(cap))
        tactics.speedCapMS = cap
    end
    -- And it flies like an aircraft: nose on its course, carving its turns, not sliding.
    if not ship:get(Nav.Components.NoseOnCourse) then Nav.setNoseOnCourse(ship, true) end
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
    return health:getCurrentHealth() / health:getMaxHealth() < breakOffShare(doctrine, caution, aggression, morale)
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
            self:restSpeed(ship, tactics)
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

---The maneuvers flown at the target, or round it.
local AIMED = { attack = true, turnIn = true, holdRange = true, backOff = true, bombRun = true, bracket = true }

---@param a Position
---@param b Position
---@param metres number
---@return boolean
local function isNear(a, b, metres)
    local dx, dy, dz, range = a.x - b.x, a.y - b.y, a.z - b.z, units(metres)
    return dx * dx + dy * dy + dz * dz < range * range
end

---The velocity a ship flies at, without what a gravity well carries it along with.
---@param ship Entity
---@param body RigidBody
---@return Vec3f
local function flownVelocity(ship, body)
    local v, cx, cy, cz = body:getVelocity(), NavAgentHelper.carriedVelocityOf(ship)
    v.x, v.y, v.z = v.x - cx, v.y - cy, v.z - cz
    return v
end

---One tick of a ship's tactics.
function CombatTacticsSystem:think(ship, agent, tactics, target, now)
    local lead = self:leadOf(tactics)
    local doctrineName = lead and "Wingman" or tactics.doctrine
    local doctrine = Doctrines[doctrineName]
    local fit = self:fitOf(ship, tactics, doctrineName, now)
    local c = lookAt(ship, target, tactics, doctrine, fit, now)
    if not c then
        Nav.setBoost(ship, 0)
        return
    end
    if lead then
        local rb = lead:get(PhysicsComponents.RigidBody)
        local body = rb and rb:getRigidBody()
        if body then
            local rot = body:getRot()
            c.lead = { tactics = lead:get(CombatTactics), pos = body:getPos(), forward = rot:getForward(),
                right = rot:getRight(), up = rot:getUp(), velocity = flownVelocity(lead, body) }
        else
            c.lead = nil
        end
    end
    -- A lead with an enemy on its tail says so: its wingman covers it.
    if not lead and fit.tailM and conditions.onTail(c) then tactics.threatenedAt = now end
    -- Another target than before: what it flew at the last one is over, but not a jink or a way out.
    if tactics.foughtId ~= target.id then
        if tactics.foughtId and AIMED[tactics.maneuver] then tactics.maneuver = nil end
        tactics.foughtId, tactics.offset = target.id, nil
    end
    self:treeOf(doctrineName):tick(c)
    local want, current = c.want or "turnIn", tactics.maneuver
    -- A tactical maneuver runs to its end (only a retreat cuts in); another maneuver runs its least
    -- time (an evasion its own), unless an evasion or a retreat cuts in.
    if current and want ~= current then
        if Maneuvers[current] then
            if tactics.leg and want ~= "retreat" then want = current end
        else
            local least = current == "evade" and fit.evadeS or fit.minManeuverS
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
    -- A turn-in holds its point beside the target until it gets there, then picks the next.
    if want == "turnIn" and fit.runM then
        local o = tactics.offset
        if o then
            local at, to = c.pos, c.targetPos
            local ox, oy, oz = to.x + o.x - at.x, to.y + o.y - at.y, to.z + o.z - at.z
            local reach = units(SPENT_R * fit.turnRadiusM)
            if ox * ox + oy * oy + oz * oz < reach * reach then o = nil end
        end
        tactics.offset = o or self:turnInOffset(c)
    end
    if Maneuvers[want] then return self:flyManeuver(ship, agent, tactics, c, Maneuvers[want], fresh) end
    -- An extension, a jink, an egress and a retreat keep their point until it is spent (one flown on after that would
    -- go round it); the others follow the target.
    local keepsPoint = want == "extend" or want == "evade" or want == "retreat" or want == "egress"
    if not fresh and tactics.point and keepsPoint and not isNear(c.pos, tactics.point, SPENT_R * fit.turnRadiusM) then
        local live = agent.order and Registry:hasEntity(agent.order)
            and not agent.order:get(Nav.Components.OrderStatus):hasEnded()
        if live then return self:hasten(ship, tactics, c, tactics.point) end
    end
    local point, facesTarget = self:pointOf(c, want)
    self:fly(ship, agent, tactics, c, point, facesTarget)
end

---A turn-in's point from its target, as the old game's attack picked it: a random direction on
---the ship's own side of the target (a little flattened), between close in and most of its run
---distance out, near more often than far.
---@param c table The look
---@return table offset {x, y, z} in game units
function CombatTacticsSystem:turnInOffset(c)
    local rng = self.rng
    local x, y, z = rng:getUniform() * 2 - 1, (rng:getUniform() * 2 - 1) * 0.4, rng:getUniform() * 2 - 1
    local l = math.max(math.sqrt(x * x + y * y + z * z), 1e-9)
    x, y, z = x / l, y / l, z / l
    -- The ship's own side: toward the ship, against its line to the target.
    if x * c.dir.x + y * c.dir.y + z * c.dir.z > 0 then x, y, z = -x, -y, -z end
    local near, far = c.fit.breakM * 2, c.fit.runM * 0.6
    local r = units(c.targetRadiusM + near + (far - near) * rng:getUniform() ^ 2)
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
            Nav.setBoost(ship, 0)
            return
        end
        tactics.legUntil = now + leg.turns * c.fit.halfTurnS
        if leg.offset then
            local o, r, u, f, p = leg.offset, c.right, c.up, c.forward, c.pos
            local x, y, z = o[1] * tactics.mirror, o[2], o[3]
            local dx, dy, dz = r.x * x + u.x * y + f.x * z, r.y * x + u.y * y + f.y * z, r.z * x + u.z * y + f.z * z
            local l = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
            local d = units(ManeuverDefs.DISTANCE_R * c.fit.turnRadiusM)
            tactics.legPoint = Position(p.x + dx / l * d, p.y + dy / l * d, p.z + dz / l * d)
        end
    end
    local point = leg.toTarget and Position(c.targetPos.x, c.targetPos.y, c.targetPos.z) or tactics.legPoint
    self:fly(ship, agent, tactics, c, point, leg.faceTarget == true)
end

return CombatTacticsSystem()
