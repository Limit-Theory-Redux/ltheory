local PhysicsComponents   = require("Modules.Physics.Components")
local UIMouse = require("Input.UIMouse")
local ConstructComponents = require("Modules.Constructs.Components")
local ShipActions         = require("Input.ActionBindings.ShipActions")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")

--- Travel Drive System — provides high-speed interplanetary travel.
--- Operates on the TravelDriveComponent attached to ship entities.
---
--- States: Idle -> Charging -> Active -> Decelerating -> Idle
---@class (exact) TravelDriveBody
---@field entity Entity
---@field kind string

---@class (exact) TravelDriveSystem
---@field bodies TravelDriveBody[]
---@field interdictBanner { who: string, pulledOut: boolean, untilTime: number }|nil
---@field warpOf fun(shipEntity: Entity|nil): boolean, Position|nil
---@field bodyPlace fun(entity: Entity): Position|nil, number
---@field sayInterdicted fun(who: string, pulledOut: boolean)
---@field activeInterdiction fun(): { who: string, pulledOut: boolean }|nil
---@field slipSpeedMult fun(shipEntity: Entity|nil): number
local TravelDriveSystem = {
    --- The large bodies the drive will not fly into: { entity, kind }.
    bodies = {},
}

--- Whether the ship's drive is engaged (at warp, or coasting down from
--- it: the ship passes through things), and where the autopilot is taking
--- it, if anywhere.
---@param shipEntity Entity|nil
---@return boolean engaged
---@return Position|nil destination
function TravelDriveSystem.warpOf(shipEntity)
    if not shipEntity or not shipEntity:isValid() then return false, nil end
    local drive = shipEntity:get(ConstructComponents.TravelDrive)
    local state = drive and drive:getState()
    if state ~= "active" and state ~= "decelerating" then return false, nil end
    local ap = shipEntity:get(ConstructComponents.AutoPilot)
    if not ap or not ap:isActive() then return true, nil end
    local target = ap:getTargetEntity()
    if target and target:isValid() then
        local rbCmp = target:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then return true, body:getPos() end
        local transform = target:get(PhysicsComponents.Transform)
        if transform then return true, transform:getPos() end
    end
    return true, ap:getTargetPos()
end

--- The system's planets, moons and star, on loading a system.
---@param bodies { entity: Entity, kind: string }[]
function TravelDriveSystem:setBodies(bodies)
    self.bodies = bodies or {}
end

---@param entity Entity
---@return Position|nil position, number radius
local function bodyPlace(entity)
    if not entity:isValid() then return nil, 0 end
    local transform = entity:get(PhysicsComponents.Transform)
    if not transform then return nil, 0 end
    local radius = transform:getScale() or 0
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    local bRadius = body and body:getBoundingRadius() or 0
    if bRadius > radius then radius = bRadius end
    return transform:getPos(), radius
end

TravelDriveSystem.bodyPlace = bodyPlace

--- The body the ship will reach within `reach` along its velocity, keeping
--- `margin` radii above the surface: the body's kind, or nil.
---@param rb RigidBody
---@param reach number seconds
---@param margin number
---@return string|nil
function TravelDriveSystem:bodyAhead(rb, reach, margin)
    local vel = rb:getVelocity()
    local speed = math.sqrt(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z)
    if speed ~= speed or speed <= 1e-6 then return nil end
    local dx, dy, dz = vel.x / speed, vel.y / speed, vel.z / speed
    local range = speed * reach
    local shipPos = rb:getPos()
    for _, b in ipairs(self.bodies) do
        local pos, radius = bodyPlace(b.entity)
        if pos and radius > 0 then
            local rel = pos:relativeTo(shipPos)
            local along = rel.x * dx + rel.y * dy + rel.z * dz
            local distSq = rel.x * rel.x + rel.y * rel.y + rel.z * rel.z
            local safe = radius * (1 + margin)
            -- Already within the margin (setting off from close by): only a
            -- path into the body itself counts, so leaving it is not stopped
            if distSq < safe * safe then safe = radius * 1.02 end
            -- Heading toward it
            if along > 0 then
                local missSq = distSq - along * along
                if missSq < safe * safe then
                    -- How far to where the path enters the margin
                    local entry = along - math.sqrt(safe * safe - missSq)
                    if entry < range then
                        return require("Modules.CelestialObjects.Managers.CelestialNames"):of(b.entity, b.kind)
                    end
                end
            end
        end
    end
    return nil
end

local interdictSaid = -math.huge
---@type { who: string, pulledOut: boolean, untilTime: number }|nil
TravelDriveSystem.interdictBanner = nil

--- Tell the player the drive was interdicted (at most every few seconds) and
--- raise the prominent top-center HUD interdiction banner.
---@param who string the interdicting ship
---@param pulledOut boolean pulled out of warp, not stopped charging
function TravelDriveSystem.sayInterdicted(who, pulledOut)
    if not (Meridian and Meridian.notify) then return end
    local now = Meridian.simTime or 0
    TravelDriveSystem.interdictBanner = {
        who = who,
        pulledOut = pulledOut == true,
        untilTime = now + (pulledOut and 5.5 or 4.0),
    }
    if now - interdictSaid < 3 and not pulledOut then return end
    interdictSaid = now
    if require("Modules.Constructs.Systems.Deception").tethered(Meridian) then
        Meridian:notify(string.format("You are tied to %s: neither ship can warp.", who), { 1.0, 0.5, 0.3 })
        return
    end
    local zone = GravityWellSystem.deepZone
    local where = zone and zone.parentName and (zone.parentName .. "'s well") or "this gravity well"
    Meridian:notify(string.format(pulledOut and "Pulled out of warp: %s interdicted you in %s."
        or "Drive interdicted: %s holds you in %s. Climb out of the well, or deal with it.",
        who, where), { 1.0, 0.5, 0.3 })
end

--- Active interdiction banner info for the HUD, or nil when clear.
---@return { who: string, pulledOut: boolean }|nil
function TravelDriveSystem.activeInterdiction()
    local now = Meridian and Meridian.simTime or 0
    local b = TravelDriveSystem.interdictBanner
    if b and now <= b.untilTime then
        return b
    end
    local live = Meridian and GravityWellSystem:interdictorLabel(Meridian)
    if live then
        return { who = live, pulledOut = false }
    end
    return nil
end

--- Engaged, the ship passes through everything (the big bodies it is kept
--- off by dropping out); back at normal speed, it collides again.
---@param drive TravelDriveComponent
---@param rb RigidBody
---@param phased boolean
local function setPhased(drive, rb, phased)
    if (drive.phased == true) == phased then return end
    drive.phased = phased
    rb:setCollidable(not phased)
end

--- Per-ship slip-cell state for the current warp cycle:
---   nil   = idle / not yet latched
---   true  = Deuterium Slip-Cell burned (+15% warp speed, 0.85x charge time)
---   false = emergency capacitor warp (0.72x warp speed, 1.20x charge time)
---@type table<EntityId|Entity, boolean>
local slipFueled = {}
local emergencyWarpSaid = -math.huge

--- Latch Deuterium Slip-Cell consumption when the player ship enters warp charge.
---@param shipEntity Entity
---@return boolean|nil fueled nil for non-player ships
local function latchSlipFuel(shipEntity)
    if not (Meridian and Meridian.playerShip == shipEntity) then return nil end
    local key = shipEntity.id or shipEntity
    local existing = slipFueled[key]
    if existing ~= nil then return existing end
    local Items = require("Shared.Registries.Items")
    local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
    local cellDef = Items:getByName("Deuterium Slip-Cell")
    local cellId = cellDef and cellDef.id or nil
    local hold = cellId and PlayerCargo:get() or nil
    if cellId and hold and hold:count(cellId) >= 1 and hold:remove(cellId, 1) > 0 then
        slipFueled[key] = true
        return true
    end
    slipFueled[key] = false
    local now = Meridian.simTime or 0
    if now - emergencyWarpSaid >= 20 and Meridian.notify then
        emergencyWarpSaid = now
        Meridian:notify("No Deuterium Slip-Cells: emergency capacitor warp (72% speed).", { 1.0, 0.78, 0.4 })
    end
    return false
end

--- Warp speed multiplier from Deuterium Slip-Cell fuel state for this ship.
---@param shipEntity Entity|nil
---@return number
function TravelDriveSystem.slipSpeedMult(shipEntity)
    if not (shipEntity and Meridian and Meridian.playerShip == shipEntity) then return 1.0 end
    local fueled = slipFueled[shipEntity.id or shipEntity]
    if fueled == true then return 1.15 end
    if fueled == false then return 0.72 end
    return 1.0
end

--- The drive off at once, the ship solid again (docking: the drive cannot
--- be left engaged, or passing through things, inside a station).
---@param shipEntity Entity|nil
function TravelDriveSystem:reset(shipEntity)
    if not shipEntity or not shipEntity:isValid() then return end
    slipFueled[shipEntity.id or shipEntity] = nil
    local drive = shipEntity:get(ConstructComponents.TravelDrive)
    if not drive then return end
    drive:resetState()
    drive:setCurrentMult(1.0)
    drive:setChargeTime(0)
    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then setPhased(drive, rb, false) end
end

--- Update the travel drive for a ship entity
---@param dt number Delta time
---@param shipEntity Entity
function TravelDriveSystem:update(dt, shipEntity)
    if not shipEntity then return end

    local drive = shipEntity:get(ConstructComponents.TravelDrive)
    if not drive then return end

    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    if not rbCmp then return end
    local rb = rbCmp:getRigidBody()
    if not rb then return end

    local cfg = Config.game.travelDrive
    local state = drive:getState()

    -- Toggle travel drive with dedicated key (T). If autopilot/approach is
    -- active, pressing T cancels approach & warp cleanly without snapping
    -- active warp to idle before decelerating.
    if ShipActions.TravelDrive:isPressed() then
        local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
        if AutoPilotSystem:isActive(shipEntity) then
            local wasActive = (state == "active")
            local wasCharging = (state == "charging")
            local wasWarp = wasActive or wasCharging
            AutoPilotSystem:disengage(shipEntity, { preserveWarp = wasActive })
            if Meridian then
                Meridian.course = nil
                if Meridian.clearArrivalAction then Meridian:clearArrivalAction() end
                if Meridian.notify then
                    Meridian:notify(wasWarp and "Warp & approach canceled." or "Approach canceled.",
                        { 0.75, 0.85, 1.0 })
                end
            end
            if wasActive then
                drive:transition("decelerating", "player cancelled autopilot warp")
            end
            return
        end
        local targetable = shipEntity:get(ConstructComponents.Targetable)
        local sz = targetable and targetable:getSizeClass() or "medium"
        local hullWarpScale = (sz == "small" or sz == Enums.Target.SizeClass.Small) and 0.80
            or ((sz == "large" or sz == Enums.Target.SizeClass.Large) and 1.45
            or ((sz == "capital" or sz == Enums.Target.SizeClass.Capital) and 2.25 or 1.0))
        local cargoWarp = (Meridian and Meridian.playerShip == shipEntity)
            and require("Modules.Economy.Managers.PlayerCargo"):weightPenalty(sz) or nil
        local chargeWeight = cargoWarp and cargoWarp.warpChargeMult or 1.0

        if state == "idle" then
            local blocker = GravityWellSystem:interdictorLabel(Meridian)
            if blocker then
                TravelDriveSystem.sayInterdicted(blocker, false)
                return
            end
            drive:setState("charging")
            drive:setChargeTime(0)
            state = "charging"
            -- Deep in a well, the drive takes longer: say so
            local need = GravityWellSystem:chargeTimeAt(rb:getPos()) * hullWarpScale * chargeWeight
            local zone = GravityWellSystem.deepZone
            if zone and need > cfg.chargeRequired * 1.15 and Meridian and Meridian.notify then
                Meridian:notify(string.format("Deep in %s's well: the drive needs %.0f s to charge.",
                    zone.parentName or "the", need), { 0.75, 0.85, 1.0 })
            end
        elseif state == "active" or state == "charging" then
            drive:setState("decelerating")
            state = "decelerating"
        end
    end

    local currentMult = drive:getCurrentMult()

    if state == "idle" then
        slipFueled[shipEntity.id or shipEntity] = nil
        currentMult = math.max(1.0, currentMult - cfg.rampDownSpeed * dt)

    elseif state == "charging" then
        -- Interdicted: the charge collapses
        local blocker = GravityWellSystem:interdictorLabel(Meridian)
        if blocker then
            ---@cast drive -nil
            drive:setState("idle")
            drive:setChargeTime(0)
            slipFueled[shipEntity.id or shipEntity] = nil
            TravelDriveSystem.sayInterdicted(blocker, false)
            return
        end
        local fueled = latchSlipFuel(shipEntity)
        local slipCharge = fueled == true and 0.85 or (fueled == false and 1.20 or 1.0)
        local targetable = shipEntity:get(ConstructComponents.Targetable)
        local sz = targetable and targetable:getSizeClass() or "medium"
        local hullWarpScale = (sz == "small" or sz == Enums.Target.SizeClass.Small) and 0.80
            or ((sz == "large" or sz == Enums.Target.SizeClass.Large) and 1.45
            or ((sz == "capital" or sz == Enums.Target.SizeClass.Capital) and 2.25 or 1.0))
        local cargoWarp = (Meridian and Meridian.playerShip == shipEntity)
            and require("Modules.Economy.Managers.PlayerCargo"):weightPenalty(sz) or nil
        local chargeTime = drive:getChargeTime() + dt
        drive:setChargeTime(chargeTime)
        local need = GravityWellSystem:chargeTimeAt(rb:getPos()) * hullWarpScale
            * (cargoWarp and cargoWarp.warpChargeMult or 1.0) * slipCharge
        drive:setChargeNeeded(need)
        if chargeTime >= need then
            drive:setState("active")
            drive:setActiveTime(0)
        end
        currentMult = math.max(1.0, currentMult - cfg.rampDownSpeed * dt)

    elseif state == "active" then
        drive:setActiveTime(drive:getActiveTime() + dt)

        -- About to fly into a planet, moon or star: drop out now. Without
        -- the drive's thrust, drag brings the ship down to normal speed in
        -- about 1 / linearDrag seconds of travel, so look that far ahead
        -- (and a little more), and keep a margin above the surface.
        -- Interdicted: pulled out of warp
        local blocker = GravityWellSystem:interdictorLabel(Meridian)
        if blocker then
            ---@cast drive -nil
            drive:setState("idle")
            drive:setCurrentMult(1.0)
            setPhased(drive, rb, false)
            TravelDriveSystem.sayInterdicted(blocker, true)
            return
        end

        local drop = cfg.dropOut or {}
        local drag = math.max(Config.game.shipFlight.linearDrag or 2, 0.1)
        local kind = self:bodyAhead(rb, 1.5 / drag + (drop.reaction or 0.4), drop.margin or 0.25)
        if kind then
            ---@cast drive -nil
            drive:setState("idle")
            drive:setCurrentMult(1.0)
            setPhased(drive, rb, false)
            if Meridian and Meridian.notify then
                Meridian:notify(string.format("Warp speed disengaged: %s ahead", kind),
                    { 1.0, 0.75, 0.35 })
            end
            return
        end

        -- When AutoPilot is active, follow its authoritative ease-in / cruise /
        -- ease-out target multiplier so TravelDriveSystem never fights autopilot
        -- deceleration. Otherwise use manual zone-based warp ramp.
        local ap = shipEntity:get(ConstructComponents.AutoPilot)
        local apTarget = ap and ap:isActive() and ap.warpTargetMult or nil

        if apTarget then
            if currentMult > apTarget then
                -- Decelerating: track the ease-out curve tightly
                currentMult = math.max(apTarget,
                    apTarget + (currentMult - apTarget) * math.exp(-8.0 * dt))
            else
                -- Accelerating: follow the smoothstep ease-in curve
                currentMult = apTarget
            end
        else
            local targetable = shipEntity:get(ConstructComponents.Targetable)
            local sz = targetable and targetable:getSizeClass() or "medium"
            local cargoWarp = (Meridian and Meridian.playerShip == shipEntity)
                and require("Modules.Economy.Managers.PlayerCargo"):weightPenalty(sz) or nil
            local slipMult = TravelDriveSystem.slipSpeedMult(shipEntity)
            local maxSpeed = math.max(1.0, GravityWellSystem:getMaxDriveSpeed()
                * (cargoWarp and cargoWarp.warpSpeedMult or 1.0) * slipMult)
            if currentMult > maxSpeed then
                currentMult = math.max(maxSpeed,
                    maxSpeed + (currentMult - maxSpeed) * math.exp(-cfg.rampDownSpeed * 2.5 * dt))
            else
                local expRate = math.max(1.2, (cfg.rampUpSpeed or 0.3) * 7.5)
                currentMult = math.min(maxSpeed,
                    math.max(currentMult + 12.0 * dt, currentMult * math.exp(expRate * dt)))
            end
        end

        -- Apply forward thrust, or cut thrust + gently retro-brake when actual
        -- velocity exceeds the deceleration envelope (prevents high-C overshoot).
        local baseSpeed = (ap and ap.warpBaseSpeed) or math.max(0.1, Config.game.shipFlight.maxSpeedGame or 0.5)
        local targetSpeed = baseSpeed * currentMult
        local speed = rb:getSpeed()
        if apTarget and speed > targetSpeed * 1.05 then
            local excess = speed - targetSpeed
            local vel = rb:getVelocity()
            if speed > 1e-6 then
                local brakeAccel = math.min(excess * 3.0, speed * drag * 1.5)
                local scale = -brakeAccel * rb:getMass() / speed
                rb:applyForce(Vec3f(vel.x * scale, vel.y * scale, vel.z * scale))
            end
        else
            local rot = rb:getRot()
            local fwd = rot:getForward()
            local thrustForward = Config.game.shipFlight.thrustForward
            rb:applyForce(fwd:scale(thrustForward * currentMult))
        end

    elseif state == "decelerating" then
        currentMult = math.max(1.0,
            currentMult * math.exp(-cfg.rampDownSpeed * 3.0 * dt) - 10.0 * dt)
        if currentMult <= 1.1 then
            drive:setState("idle")
            currentMult = 1.0
        end
    end

    drive:setCurrentMult(currentMult)

    -- Through smaller things while engaged and coasting down; solid again
    -- once back to normal speed
    state = drive:getState()
    ---@cast drive -nil
    setPhased(drive, rb, state == "active" or state == "decelerating")

    -- Weapon fire cancels manual travel drive (a click on a panel is not fire,
    -- and left-clicking while autopilot is charging should not cancel autopilot's warp)
    if ShipActions.Fire and ShipActions.Fire:get() > 0.5 and not UIMouse.overPanel then
        local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
        if not AutoPilotSystem:isActive(shipEntity) then
            state = drive:getState()
            if state == "active" or state == "charging" then
                drive:setState("decelerating")
            end
        end
    end
end

return TravelDriveSystem
