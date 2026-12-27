local Registry            = require("Core.ECS.Registry")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local StarHeat            = require("Modules.CelestialObjects.StarHeat")
local ConstructComponents = require("Modules.Constructs.Components")
local AutoPilotPlaces     = require("Modules.Constructs.Managers.AutoPilotPlaces")
local ControlOwnerSystem  = require("Modules.Constructs.Systems.ControlOwnerSystem")
local Nav                 = require("Modules.Navigation")
local ArrivalFacing       = require("Shared.Helpers.ArrivalFacing")
local NavConfig           = require("Config.Navigation.NavConfig")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local FrameOffset         = require("Shared.Helpers.FrameOffset")
local OrderGoals          = require("Shared.Helpers.OrderGoals")
local PlanFlight          = require("Shared.Helpers.PlanFlight")

local Status = Enums.NavOrderStatus

--- AutoPilot System: the player's autopilot is a MoveTo order given to the player's ship (or a Patrol
--- through a route, `engageRoute`), at `Urgent` priority. The order system flies it; this system issues it, ends it, and hands the
--- controls between the player (manual input) and the order. Taking the controls back by hand
--- cancels the order. Design: doc/script/nav/navigation.md
---@class AutoPilotSystem
local AutoPilotSystem = {}

-- A place with no body to keep an offset from (a drifting wreck) is aimed at again once it has moved this
-- share of the ship's distance from it, or of the stand-off.
local PLACE_DRIFT, PLACE_DRIFT_NEAR = 0.02, 0.25

-- Defined below, where the hand-back it uses is.
local settle

---@param target NavTarget
---@return boolean
local function isEntity(target)
    return rawtype(target) == "table" and target.isValid ~= nil
end

---The order of the ship's autopilot, if it has one.
---@param shipEntity Entity
---@return Entity|nil order
---@return AutoPilotComponent|nil ap
local function orderOf(shipEntity)
    local ap = shipEntity:get(ConstructComponents.AutoPilot)
    return ap and ap:getOrder() or nil, ap
end

---Where the autopilot stops at a target and how the nose is there. At a station: outside a free port
---that takes the ship, nose to the station; with no such port, as at an asteroid.
---@param shipEntity Entity
---@param target NavTarget
---@return ApproachSpecId|ApproachSpecConstructor|nil approach Nil for the target kind's own
---@return NavArrivalFacing|nil arriveFacing
local function arrivalAt(shipEntity, target)
    if not (isEntity(target) and target:get(ConstructComponents.SpaceStation)) then
        return nil, ArrivalFacing.ToTarget(target)
    end
    -- Docking is built on flight, so it is looked up when needed rather than required here.
    local offsetRadii, inward = require("Modules.Docking.Systems.DockingSystem"):approachPoint(shipEntity, target)
    if not offsetRadii then
        return Enums.ApproachSpec.AsteroidStandOff, ArrivalFacing.ToTarget(target)
    end
    return { kind = Enums.ApproachKind.Point, offsetRadii = offsetRadii }, { relativeDirection = inward }
end

---How far from a star's centre the autopilot stops: outside the radius its heat warns within, and off
---the star itself (a giant's warning radius may lie within it).
---@param star Entity
---@param luminosity LuminosityComponent
---@return number
local function starStandOff(star, luminosity)
    local cfg = NavConfig.starStandOff
    return (math.max(StarHeat.radius(Config.game.starHeat.warn, luminosity:getLuminosity()) * cfg.warnRadii,
        PlanFlight.radiusOf(star) * cfg.radii))
end

---The direction from `centre` in which a stop `distance` out is `keep` or more from `other`, nearest to
---the direction given: it is turned about the centre, away from the other. Where no direction is far
---enough, the one straight away from it.
---@param x number The direction from the centre, of unit length
---@param y number
---@param z number
---@param centre Position
---@param distance number
---@param other Position
---@param keep number
---@return number x
---@return number y
---@return number z
local function turnedClear(x, y, z, centre, distance, other, keep)
    local ux, uy, uz = other.x - centre.x, other.y - centre.y, other.z - centre.z
    local apart = math.sqrt(ux * ux + uy * uy + uz * uz)
    if apart <= 0 then return x, y, z end
    ux, uy, uz = ux / apart, uy / apart, uz / apart
    -- The cosine of the angle from the other's direction at which the stop is just `keep` from it.
    local limit = (distance * distance + apart * apart - keep * keep) / (2 * distance * apart)
    local along = x * ux + y * uy + z * uz
    if along <= limit then return x, y, z end
    if limit <= -1 then return -ux, -uy, -uz end
    local vx, vy, vz = x - along * ux, y - along * uy, z - along * uz
    local across = math.sqrt(vx * vx + vy * vy + vz * vz)
    if across < 1e-6 then
        -- Straight behind the other: every side is as near, so any direction across is taken.
        if math.abs(ux) < 0.9 then vx, vy, vz = 0, uz, -uy else vx, vy, vz = -uz, 0, ux end
        across = math.sqrt(vx * vx + vy * vy + vz * vz)
    end
    local side = math.sqrt(1 - limit * limit) / across
    return ux * limit + vx * side, uy * limit + vy * side, uz * limit + vz * side
end

---Whether the point `distance` out from `centre` in a direction is outside the heat of every one of `others`.
---@param others { position: Position, keep: number }[]
---@return boolean
local function isClear(x, y, z, centre, distance, others)
    for _, other in ipairs(others) do
        local at = other.position
        local dx, dy = centre.x + x * distance - at.x, centre.y + y * distance - at.y
        local dz = centre.z + z * distance - at.z
        -- A point turned to just `keep` away counts, whatever its rounding.
        if math.sqrt(dx * dx + dy * dy + dz * dz) < other.keep * (1 - 1e-6) then return false end
    end
    return true
end

local function cross(ax, ay, az, bx, by, bz)
    return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
end

---@return number x, number y, number z, number length The vector at unit length, and what it was
local function unit(x, y, z)
    local length = math.sqrt(x * x + y * y + z * z)
    if length < 1e-9 then return 0, 0, 0, 0 end
    return x / length, y / length, z / length, length
end

-- The steps a search for a clear stop turns by: away from the ship's direction, and round it.
local CLEAR_STEP, ROUND_STEPS = math.rad(2), 12

---The direction near (ux, uy, uz) whose stop is outside the heat of every star, looked for at growing angles
---from it: first in the stars' plane, then out of it. Nil where none is found.
---@param others { position: Position, keep: number }[]
---@return number|nil x, number|nil y, number|nil z
local function clearDirection(ux, uy, uz, centre, distance, others)
    -- The stars' plane through the target and two others, else the one the world's up stands on.
    local a, b = others[1].position, (others[2] or others[1]).position
    local nx, ny, nz, flat = unit(cross(a.x - centre.x, a.y - centre.y, a.z - centre.z,
        b.x - centre.x, b.y - centre.y, b.z - centre.z))
    if flat == 0 then nx, ny, nz = 0, 1, 0 end
    -- Across the ship's direction: in the plane, and out of it.
    local ex, ey, ez, across = unit(cross(nx, ny, nz, ux, uy, uz))
    if across == 0 then ex, ey, ez = unit(cross(1, 0, 0, ux, uy, uz)) end
    local fx, fy, fz = cross(ux, uy, uz, ex, ey, ez)
    for pass = 1, 2 do
        for i = 1, math.floor(math.pi / CLEAR_STEP) do
            local out, side = math.cos(i * CLEAR_STEP), math.sin(i * CLEAR_STEP)
            for k = 0, ROUND_STEPS - 1 do
                -- Half turns lie in the plane: those first, then every other one.
                if (k % (ROUND_STEPS / 2) == 0) == (pass == 1) then
                    local round = k / ROUND_STEPS * 2 * math.pi
                    local c, s = math.cos(round) * side, math.sin(round) * side
                    local x, y, z = ux * out + ex * c + fx * s, uy * out + ey * c + fy * s, uz * out + ez * c + fz * s
                    if isClear(x, y, z, centre, distance, others) then return x, y, z end
                end
            end
        end
    end
    return nil
end

---A star is not flown to as other bodies are, whose stand-off lies in its heat: the flight goes to a
---point outside the heat's warning radius, on the line out from the star to the ship. From outside the
---ship stops short of the heat, from inside it turns out. Where that point is in the heat of another
---star, it is turned about the target to the nearest place outside; where that lands in a third star's heat,
---the nearest direction clear of them all is searched for. Any other target is returned as it is.
---@param shipEntity Entity
---@param target NavTarget
---@param frame Entity|nil
---@return NavTarget target
---@return Entity|nil frame
local function outsideHeat(shipEntity, target, frame)
    local luminosity = isEntity(target) and target:get(CelestialComponents.Star)
        and target:get(CelestialComponents.Luminosity)
    if not luminosity then return target, frame end
    local star, ship = EntityPosition.Get(target), EntityPosition.Get(shipEntity)
    local distance = starStandOff(target, luminosity)
    local x, y, z = ship.x - star.x, ship.y - star.y, ship.z - star.z
    local length = math.sqrt(x * x + y * y + z * z)
    if length <= 0 then x, length = 1, 1 end
    x, y, z = x / length, y / length, z / length
    local toShipX, toShipY, toShipZ = x, y, z
    local others = {}
    for other in Registry:view(CelestialComponents.Star) do
        local heat = other ~= target and other:get(CelestialComponents.Luminosity)
        if heat then
            local at, keep = EntityPosition.Get(other), starStandOff(other, heat)
            others[#others + 1] = { position = at, keep = keep }
            x, y, z = turnedClear(x, y, z, star, distance, at, keep)
        end
    end
    if not isClear(x, y, z, star, distance, others) then
        local cx, cy, cz = clearDirection(toShipX, toShipY, toShipZ, star, distance, others)
        if cx then x, y, z = cx, cy, cz end
    end
    return Position(star.x + x * distance, star.y + y * distance, star.z + z * distance),
        OrderGoals.bodyOf(target) and target or nil
end

--- Engage the autopilot: fly to an entity (to its stand-off; a star's is outside its heat), or to a
--- point. An engagement while the autopilot flies gives the order the new target.
---@param shipEntity Entity The player's ship, with an `AutoPilotComponent`
---@param target NavTarget
---@param frame Entity|nil For a point: an entity with a rigid body that the point keeps its offset from
function AutoPilotSystem:engage(shipEntity, target, frame)
    local ap = shipEntity:get(ConstructComponents.AutoPilot)
    if not ap then return end
    settle(shipEntity, ap)

    local targetEntity = isEntity(target) and target or nil
    target, frame = outsideHeat(shipEntity, target, frame)
    local approach, arriveFacing = arrivalAt(shipEntity, target)
    local order = ap:getOrder()
    local moveTo = order and order:get(Nav.Components.MoveToOrder)
    -- An order's approach is set when it is made: a change of it takes a new order. So does a route's
    -- patrol order, which takes no target.
    if order and (approach or not moveTo or moveTo:getApproach()) then
        Nav.cancelAndRelease(order)
        ap:endEngagement()
        order = nil
    end
    if order then
        Nav.retarget(order, target, frame, arriveFacing)
    else
        order = Nav.order(shipEntity, Nav.Orders.MoveTo {
            target = target, frame = frame, approach = approach, arriveFacing = arriveFacing,
            priority = Nav.Priority.Urgent,
        })
        -- The order flies the ship once the player's manual input has let go of it.
        ControlOwnerSystem:setManual(shipEntity, false)
        Log.Info("AutoPilot: engaged to %s", targetEntity and tostring(targetEntity) or "position")
    end
    ap:setEngagement(order, targetEntity)
end

--- Points the ship's order at a place's stop, giving it an order when it has none.
---@param shipEntity Entity
---@param ap AutoPilotComponent
---@param place AutoPilotPlace
---@return boolean aimed False when the place is gone
local function aimAt(shipEntity, ap, place)
    local point, frame, centre = AutoPilotPlaces.stop(place, shipEntity)
    if not point then return false end
    local order = ap:getOrder()
    -- A route is a Patrol, which has no target to change.
    if order and not order:get(Nav.Components.MoveToOrder) then
        Nav.cancel(order)
        ap:endEngagement()
        order = nil
    end
    if order then
        Nav.retarget(order, point, frame)
    else
        order = Nav.order(shipEntity, Nav.Orders.MoveTo { target = point, frame = frame, priority = Nav.Priority.Urgent })
        ControlOwnerSystem:setManual(shipEntity, false)
    end
    ap:setPlaceEngagement(order, place, centre)
    place.aimedRadius = place.radius()
    return true
end

--- Engage the autopilot to a place (`AutoPilotPlaces`: a rock of a belt or ring, a wreck): fly to a
--- point beside it, which goes along with the body the place does. The flight does not depend on
--- whether the place is an entity: a rock becomes one as the player nears it, under the same point.
---@param shipEntity Entity The player's ship, with an `AutoPilotComponent`
---@param place AutoPilotPlace
---@return boolean engaged False when the place is gone
function AutoPilotSystem:engagePlace(shipEntity, place)
    local ap = shipEntity:get(ConstructComponents.AutoPilot)
    if not ap then return false end
    settle(shipEntity, ap)
    if not aimAt(shipEntity, ap, place) then return false end
    Log.Info("AutoPilot: engaged to %s", place.name)
    return true
end

--- Follow the place a ship's autopilot flies to: one that is gone ends the flight, one that drifts on its
--- own is aimed at again.
---@param shipEntity Entity
---@param ap AutoPilotComponent
local function followPlace(shipEntity, ap)
    local place, at = ap:getPlace()
    if not place then return end
    local now = place.position()
    if not now then
        Log.Info("AutoPilot: %s is gone", place.name)
        require("UI.HmGui.Views.Gameplay.InGame"):noticef("Autopilot off: %s is gone", place.name)
        AutoPilotSystem:disengage(shipEntity)
    elseif not place.frame() then
        local reach = math.max(PLACE_DRIFT * EntityPosition.Get(shipEntity):distance(now),
            PLACE_DRIFT_NEAR * (place.stopGap or place.radius() * place.stopRadii))
        -- A wreck's hull is built only when near: the stop is taken again once it shows its size.
        if now:distance(at) > reach or place.radius() > place.aimedRadius then aimAt(shipEntity, ap, place) end
    end
end

--- Engage the autopilot along a route: through `points` in turn (as a gate's approach, then past its
--- mouth), the HUD naming `targetEntity`. An order it flew before is cancelled for it.
---@param shipEntity Entity The player's ship, with an `AutoPilotComponent`
---@param points Position[]
---@param targetEntity Entity|nil What the route leads to, for its name and place
function AutoPilotSystem:engageRoute(shipEntity, points, targetEntity)
    local ap = shipEntity:get(ConstructComponents.AutoPilot)
    if not ap then return end
    settle(shipEntity, ap)
    local old = ap:getOrder()
    if old then
        Nav.cancel(old)
        ap:endEngagement()
    end
    local order = Nav.order(shipEntity, Nav.Orders.Patrol { points = points, priority = Nav.Priority.Urgent })
    ControlOwnerSystem:setManual(shipEntity, false)
    Log.Info("AutoPilot: engaged along %d points to %s", #points, targetEntity and tostring(targetEntity) or "a route")
    ap:setEngagement(order, targetEntity)
end

--- Disengage the autopilot: the order is cancelled and the player has the controls at once. The
--- order system ends the order at its next update.
---@param shipEntity Entity
function AutoPilotSystem:disengage(shipEntity)
    local order, ap = orderOf(shipEntity)
    if not order then return end
    Log.Info("AutoPilot: disengaged")
    Nav.cancel(order)
    self:handBack(shipEntity, ap)
end

--- Settle the autopilot of a ship: an order that has ended (arrived or failed) gives the player the
--- controls back, and every ended order is released.
---@param shipEntity Entity
---@param ap AutoPilotComponent
function settle(shipEntity, ap)
    local order = ap:getOrder()
    if order and order:get(Nav.Components.OrderStatus):hasEnded() then
        if Nav.status(order) == Status.Done then Log.Info("AutoPilot: arrived at destination") end
        AutoPilotSystem:handBack(shipEntity, ap)
    end
end

--- Settle the autopilot of every ship and keep up with the places they fly to, once per frame.
function AutoPilotSystem:update()
    for shipEntity, ap in Registry:iterEntities(ConstructComponents.AutoPilot) do
        settle(shipEntity, ap)
        followPlace(shipEntity, ap)
    end
end

--- The player has the controls: the engagement is forgotten (its order is released once it has
--- ended), and the ownership system resets the input (no axes left over, the travel drive stopped
--- and its cap lifted).
---@param shipEntity Entity
---@param ap AutoPilotComponent
function AutoPilotSystem:handBack(shipEntity, ap)
    local order = ap:getOrder()
    ap:endEngagement()
    Nav.cancelAndRelease(order)
    ControlOwnerSystem:setManual(shipEntity, true)
end

--- Is autopilot currently active for this ship?
---@param shipEntity Entity
---@return boolean
function AutoPilotSystem:isActive(shipEntity)
    local ap = shipEntity:get(ConstructComponents.AutoPilot)
    return ap ~= nil and ap:isActive()
end

--- Is the ship's path still being planned? The ship steers straight to the target until the plan has come.
---@param shipEntity Entity
---@return boolean
function AutoPilotSystem:isPlanning(shipEntity)
    local order = orderOf(shipEntity)
    return order ~= nil and Nav.status(order) == Status.Planning
end

--- Get target name for HUD display
---@param shipEntity Entity
---@return string
function AutoPilotSystem:getTargetName(shipEntity)
    local ap = shipEntity:get(ConstructComponents.AutoPilot)
    return ap and ap:getTargetName() or ""
end

--- How far the flight is from its end: the distance left to the order's goal, the ETA and the next
--- waypoint (see `OrderProgressComponent`).
---@param shipEntity Entity
---@return OrderProgressComponent|nil progress Nil while the autopilot is off
function AutoPilotSystem:getProgress(shipEntity)
    local order = orderOf(shipEntity)
    return order and Nav.progress(order) or nil
end

--- The path the autopilot has left to fly (`Nav.route`): the plan's corners and the goal, or the goal
--- alone while the plan is out and on the final approach.
---@param shipEntity Entity
---@param out Position[]|nil A table to fill; a new one when nil
---@return Position[]|nil route Nil while the autopilot is off
function AutoPilotSystem:getRoute(shipEntity, out)
    local order = orderOf(shipEntity)
    return order and Nav.route(order, out) or nil
end

--- The path the autopilot has flown under its current plan (`Nav.routeFlown`): the ship's place when
--- the plan was asked for, then the corners passed.
---@param shipEntity Entity
---@param out Position[]|nil A table to fill; a new one when nil
---@return Position[]|nil route Nil while the autopilot is off
function AutoPilotSystem:getRouteFlown(shipEntity, out)
    local order = orderOf(shipEntity)
    return order and Nav.routeFlown(order, out) or nil
end

--- The path left to fly as the line it is flown along (`Nav.routeLine`), for a map to draw.
---@param shipEntity Entity
---@param out Position[]|nil A table to fill; a new one when nil
---@return Position[]|nil line Nil while the autopilot is off
function AutoPilotSystem:getRouteLine(shipEntity, out)
    local order = orderOf(shipEntity)
    return order and Nav.routeLine(order, out) or nil
end

--- The path the autopilot has flown under its current plan (`Nav.routeFlownLine`): the ship's place
--- when the plan was asked for, then the line up to where it is.
---@param shipEntity Entity
---@param out Position[]|nil A table to fill; a new one when nil
---@return Position[]|nil line Nil while the autopilot is off
function AutoPilotSystem:getRouteFlownLine(shipEntity, out)
    local order = orderOf(shipEntity)
    return order and Nav.routeFlownLine(order, out) or nil
end

--- Where the autopilot's target is now: the place's or the entity's position, or the point (which moves with its
--- frame entity, if it has one).
---@param shipEntity Entity
---@return Position|nil position Nil while the autopilot is off, or when the frame entity is gone
function AutoPilotSystem:getTargetPosition(shipEntity)
    local order, ap = orderOf(shipEntity)
    if not order then return nil end
    local place = ap:getPlace()
    if place then return place.position() end
    local targetEntity = ap:getTargetEntity()
    if targetEntity then return EntityPosition.Get(targetEntity) end
    local moveTo = order:get(Nav.Components.MoveToOrder)
    if not moveTo then return nil end
    local frameId = moveTo:getFrameEntityId()
    if not frameId then return moveTo:getTargetPos() end
    local frame = Registry:getEntityById(frameId)
    return frame and FrameOffset.point(frame, moveTo:getFrameOffset()) or nil
end

return AutoPilotSystem
