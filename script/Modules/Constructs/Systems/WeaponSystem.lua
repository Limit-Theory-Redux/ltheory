---Weapon firing: fire planning, capacitor budgets, aim and shot spawning.
---
---Consumes the targets and aim solutions produced by AIWeaponSystem and
---WeaponTrackingSystem, then decides what fires when: fire modes and burst
---sequences, capacitor reservation/commit per shot, line-of-sight and range
---gates, turret slew limits, and target choice (battery focus vs per-mount).
---Shots are handed to the host state through its spawnProjectile/spawnBeam
---callbacks, which must run ProjectileSystem/BeamSystem afterwards (tick
---order is owned by the host state; see AIWeaponSystem.lua).
---@class WeaponSystem
---@overload fun(): WeaponSystem
local WeaponSystem = Class("WeaponSystem", function() end)

local ffi = require("ffi")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local WeaponResolver = require("Shared.Content.WeaponResolver")
local MuzzleLights = require("Shared.Helpers.MuzzleLights")
local ProjectileRenderSystem = require("Modules.Constructs.Systems.ProjectileRenderSystem")
local PhysicsComponents = require("Modules.Physics.Components")
local RaycastHelper = require("Shared.Helpers.RaycastHelper")
local TimedRayCheck = require("Shared.Helpers.TimedRayCheck")
local HullRays = require("Shared.Helpers.HullRays")
local BeamAimHelper = require("Shared.Helpers.BeamAimHelper")
local GunSize = require("Shared.Helpers.GunSize")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")
local NULL_RIGID_BODY = ffi.cast("RigidBody*", nil)
local clearTable = require("table.clear")
local ROOT_EPSILON = 0.000001
local EMPTY = {}

local function clamp(value, minimum, maximum)
    return (math.max(minimum, math.min(maximum, value)))
end

---@param turret table
---@return table
function WeaponSystem:resolveWeapon(turret)
    assert(turret, "weapon resolution requires a turret")
    local weapon = WeaponResolver:resolve(turret)
    if turret.weaponRef and not weapon then
        error("unregistered procedural weapon: "
            .. tostring(turret.weaponRef.canonicalKey), 0)
    end
    if not weapon then
        error("unregistered weapon: " .. tostring(turret.weaponId), 2)
    end
    return weapon
end

local TWO_PI = 2 * math.pi
local warnedAngle = false

---The angle in [-pi, pi]. A non-finite angle (an aim at a degenerate point) is 0, and warned of once:
---stepping it by whole turns would never end.
local function wrapAngle(angle)
    if angle ~= angle or angle == math.huge or angle == -math.huge then
        if not warnedAngle then
            warnedAngle = true
            Log.Warn("WeaponSystem: non-finite aim angle %s (taken as 0)\n%s", tostring(angle), debug.traceback())
        end
        return 0
    end
    if angle > math.pi or angle < -math.pi then
        angle = math.fmod(angle + math.pi, TWO_PI)
        if angle < 0 then angle = angle + TWO_PI end
        angle = angle - math.pi
    end
    return angle
end

local function stepAngle(current, target, maximumDelta)
    local delta = wrapAngle(target - current)
    if math.abs(delta) <= maximumDelta then
        return target
    end
    return current + (delta > 0 and maximumDelta or -maximumDelta)
end

local function getRayHitPosition(hit, hitBody)
    if hit and hit.position then
        return hit.position
    end
    if hit and hit.posx ~= nil and hit.posy ~= nil and hit.posz ~= nil then
        return (Position(hit.posx, hit.posy, hit.posz))
    end
    if hitBody and hitBody.getPos then
        return hitBody:getPos()
    end
    return nil
end

-- A hull's target surface (`TargetSurface`: its triangles by area), made once per mesh and kept while
-- the mesh is: ships of a design share their hull's mesh, and the surface goes with it.
local surfaceOfMesh = setmetatable({}, { __mode = "k" })

---A hull's target surface, which weapons aim at points of (`AimField`).
---@param mesh Mesh
---@return TargetSurface
function WeaponSystem:targetSurfaceOf(mesh)
    local surface = surfaceOfMesh[mesh]
    if not surface then
        surface = TargetSurface.Create(mesh)
        surfaceOfMesh[mesh] = surface
    end
    return surface
end

---@param world Physics
---@param sourceBody RigidBody
---@param targetBody RigidBody
---@param sourcePosition Vec3f
---@param targetPosition Vec3f
---@param obstacles table[]|nil
---@return boolean, string, Vec3f|nil
-- A hull hit nearer the mount than this share of the hull's radius is the mount sitting inside its
-- own hull's collision shape, not the hull in the way.
local START_INSIDE_SHARE = 0.02

-- How long a mount's line of sight to its target is taken as known (seconds of the battery's time):
-- a ray a frame for every mount was a large share of firing.
local LINE_OF_SIGHT_PERIOD_S = 0.15

-- Its line of fire is tested against its own hull from this share of its turret's radius out
-- (past its own barrels' roots, still short of the deck round it).
local MOUNT_CLEAR_SHARE = 0.25

---How far out from a mount its own hull doesn't count as in its line of fire, in game units.
---@param mountBody RigidBody|nil The mount's turret
---@return number
function WeaponSystem:mountClearance(mountBody)
    return mountBody and MOUNT_CLEAR_SHARE * mountBody:getBoundingRadius() or 0
end

---What its line of fire, from the mount to where its shots go (`aimPosition`), crosses that it must
---not fire through: its own ship's hull ("hull") or a ship its battery does not engage, an ally's or
---a neutral's ("friendly"). Nil when clear, as a gunner holds fire while a friend crosses his
---sights.
---
---Its own hull is tested as drawn (`HullRays`, the battery's `hullMesh`): its collision shape, a
---convex decomposition, closes round its mounts.
---@param state table The battery
---@param sourcePosition Position
---@param aimPosition Position
---@param targetBody RigidBody|nil
---@param mountBody RigidBody|nil The mount's turret, for the size of its barrels' roots
---@return string|nil reason, Position|nil hitPosition
function WeaponSystem:lineOfFireBlock(state, sourcePosition, aimPosition, targetBody, mountBody)
    local world, own = state.world, state.shipBody
    local hit = RaycastHelper:castSegment(world, sourcePosition, aimPosition, RaycastHelper.passing(own))
    local body = hit and hit.body
    if body ~= nil and body ~= NULL_RIGID_BODY and body ~= targetBody then
        local teams, hostile = state.shipTeams, state.isHostileTeam
        local team = teams and teams[tonumber(body:getUserId())]
        if team ~= nil and hostile and not hostile(state.team, team or nil) then
            return "friendly", hit.position
        end
    end
    if not (own and state.hullMesh) then return nil end
    local dx, dy, dz = aimPosition.x - sourcePosition.x, aimPosition.y - sourcePosition.y,
        aimPosition.z - sourcePosition.z
    local length = math.sqrt(dx * dx + dy * dy + dz * dz)
    local clear = self:mountClearance(mountBody)
    if length <= clear then return nil end
    local k = clear / length
    local from = Position(sourcePosition.x + dx * k, sourcePosition.y + dy * k, sourcePosition.z + dz * k)
    local across = HullRays.segmentHit(state.hullMesh, own, from, aimPosition)
    if across then return "hull", across end
    return nil
end

---`hasLineOfSight` for a mount, and then its line of fire to `aimPosition` clear (`lineOfFireBlock`).
---@return boolean hasSight, string|nil reason, Position|nil hitPosition
function WeaponSystem:sightAndLineOfFire(state, sourceBody, targetBody, sourcePosition, targetPosition, aimPosition)
    local hasSight, reason, hitPosition = self:hasLineOfSight(state.world, sourceBody, targetBody, sourcePosition,
        targetPosition, state.losObstacles, state.losIgnoreBody)
    if hasSight then
        local blocked, blockedAt = self:lineOfFireBlock(state, sourcePosition, aimPosition or targetPosition,
            targetBody, sourceBody)
        if blocked then return false, blocked, blockedAt end
    end
    return hasSight, reason, hitPosition
end

---`hasLineOfSight` for a mount, and its line of fire to `aimPosition` clear (`lineOfFireBlock`), kept
---on its turret component for `LINE_OF_SIGHT_PERIOD_S` while it aims at the same target.
---@param state table The battery
---@param turret table The mount's turret component
---@param aimPosition Position|nil Where its shots go; its target point when nil
---@return boolean hasSight, string|nil reason, Position|nil hitPosition
function WeaponSystem:cachedLineOfSight(state, turret, sourceBody, targetBody, sourcePosition, targetPosition,
                                        aimPosition)
    turret.lineOfSight = turret.lineOfSight or TimedRayCheck(LINE_OF_SIGHT_PERIOD_S)
    local _, hasSight, reason, hitPosition = turret.lineOfSight:get(targetBody, state.targetPointTime or 0,
        self.sightAndLineOfFire, self, state, sourceBody, targetBody, sourcePosition, targetPosition, aimPosition)
    return hasSight, reason, hitPosition
end

---@param ignoreBody RigidBody|nil A body the line passes through (the shooter's own ship, for a small
---ship); the source's own body when nil
function WeaponSystem:hasLineOfSight(world, sourceBody, targetBody, sourcePosition, targetPosition, obstacles, ignoreBody)
    assert(world and sourceBody and targetBody and sourcePosition and targetPosition)

    local dx = targetPosition.x - sourcePosition.x
    local dy = targetPosition.y - sourcePosition.y
    local dz = targetPosition.z - sourcePosition.z
    local distanceSquared = dx * dx + dy * dy + dz * dz
    if distanceSquared < ROOT_EPSILON then
        return true
    end

    local distance = math.sqrt(distanceSquared)
    local invDistance = 1 / distance
    local nx = dx * invDistance
    local ny = dy * invDistance
    local nz = dz * invDistance

    local hit = RaycastHelper:castSegment(
        world,
        sourcePosition,
        targetPosition,
        RaycastHelper.passing(ignoreBody or sourceBody))
    local hitBody = hit and hit.body
    -- Nothing in the way: the point is on the target's drawn hull, where its collision shape (a convex
    -- decomposition, coarser than the mesh: a station's rings and piers) may not reach.
    if hitBody == nil or hitBody == NULL_RIGID_BODY then
        return true, "none"
    end

    if hitBody == sourceBody then
        return false, "source", hit.position
    end

    local hitPosition = hit.position
    if hitBody == targetBody then
        return true, "target", hitPosition
    end

    for _, obstacle in ipairs(obstacles or EMPTY) do
        local obstacleBody = obstacle.body or obstacle
        if hitBody == obstacleBody then
            local hitPosition = getRayHitPosition(hit, hitBody)
            if obstacle.kind == "hull" then
                local center = obstacle.position
                    or (obstacleBody.getPos and obstacleBody:getPos())
                local radius = obstacle.radius
                    or (obstacleBody.getBoundingRadius and obstacleBody:getBoundingRadius())
                -- A hit at the ray's very start: the mount sits inside its own hull's collision shape
                -- (a convex decomposition bulges past the mesh), which blocks nothing it fires at;
                -- the line goes on from the mount without its own hull.
                if hit.position and radius then
                    local hx, hy, hz = hit.position.x - sourcePosition.x, hit.position.y - sourcePosition.y,
                        hit.position.z - sourcePosition.z
                    if hx * hx + hy * hy + hz * hz <= (radius * START_INSIDE_SHARE) ^ 2 then
                        local onward = RaycastHelper:castSegment(world, sourcePosition, targetPosition,
                            RaycastHelper.passingBoth(sourceBody, obstacleBody))
                        if not onward or onward.body == targetBody then
                            -- (A copy: the target point is refilled each turn, and this answer is kept.)
                            return true, "target", onward and onward.position
                                or Position(targetPosition.x, targetPosition.y, targetPosition.z)
                        end
                        return false, "other", getRayHitPosition(onward, onward.body)
                    end
                end
                if center and radius then
                    local sourceOffsetX = sourcePosition.x - center.x
                    local sourceOffsetY = sourcePosition.y - center.y
                    local sourceOffsetZ = sourcePosition.z - center.z
                    local sourceRadiusSquared = sourceOffsetX * sourceOffsetX
                        + sourceOffsetY * sourceOffsetY
                        + sourceOffsetZ * sourceOffsetZ
                    local outwardDot = sourceOffsetX * nx
                        + sourceOffsetY * ny
                        + sourceOffsetZ * nz
                    local targetOffsetX = targetPosition.x - center.x
                    local targetOffsetY = targetPosition.y - center.y
                    local targetOffsetZ = targetPosition.z - center.z
                    local targetRadiusSquared = targetOffsetX * targetOffsetX
                        + targetOffsetY * targetOffsetY
                        + targetOffsetZ * targetOffsetZ
                    local radiusSquared = radius * radius

                    local hullExitNormal = hit.normal
                    local hullExitDot = hullExitNormal
                        and (hullExitNormal.x * nx
                            + hullExitNormal.y * ny
                            + hullExitNormal.z * nz)
                    local isOutwardHullHit = hullExitDot == nil
                        or hullExitDot > ROOT_EPSILON
                    if sourceRadiusSquared < radiusSquared
                        and targetRadiusSquared > radiusSquared
                        and outwardDot > ROOT_EPSILON
                        and isOutwardHullHit
                        and hit.position
                    then
                        local discriminant = outwardDot * outwardDot
                            + radiusSquared - sourceRadiusSquared
                        local exitDistance = -outwardDot + math.sqrt(math.max(0, discriminant))
                        if exitDistance < distance - ROOT_EPSILON then
                            local continuationHit = RaycastHelper:castSegment(
                                world,
                                hit.position,
                                targetPosition,
                                RaycastHelper.passingBoth(sourceBody, obstacleBody))
                            if continuationHit then
                                if continuationHit.body == targetBody then
                                    return true, "target", continuationHit.position
                                end
                                for _, continuationObstacle in ipairs(obstacles or {}) do
                                    local continuationObstacleBody = continuationObstacle.body
                                        or continuationObstacle
                                    if continuationHit.body == continuationObstacleBody then
                                        return false,
                                            continuationObstacle.reason or continuationObstacle.kind or "other",
                                            getRayHitPosition(continuationHit, continuationHit.body)
                                    end
                                end
                                return false, "other",
                                    getRayHitPosition(continuationHit, continuationHit.body)
                            end
                        end
                    end
                end
                return false, "hull", hitPosition
            end
            return false, obstacle.reason or "other", hitPosition
        end
    end

    local hitPosition = getRayHitPosition(hit, hitBody)
    return false, "other", hitPosition
end

---@param origin Vec3f
---@param originVelocity Vec3f
---@param targetPosition Vec3f
---@param targetVelocity Vec3f
---@param projectileSpeed number
---@param maxPredictionTime number|nil
---@return table|nil
function WeaponSystem:solveIntercept(
    origin,
    originVelocity,
    targetPosition,
    targetVelocity,
    projectileSpeed,
    maxPredictionTime)
    assert(origin and originVelocity and targetPosition and targetVelocity)
    assert(projectileSpeed and projectileSpeed >= 0)
    assert(maxPredictionTime == nil or maxPredictionTime >= 0)

    local rx = targetPosition.x - origin.x
    local ry = targetPosition.y - origin.y
    local rz = targetPosition.z - origin.z

    local vx = targetVelocity.x - originVelocity.x
    local vy = targetVelocity.y - originVelocity.y
    local vz = targetVelocity.z - originVelocity.z

    local a = vx * vx + vy * vy + vz * vz - projectileSpeed * projectileSpeed
    local b = 2 * (rx * vx + ry * vy + rz * vz)
    local c = rx * rx + ry * ry + rz * rz

    local time

    if math.abs(a) < ROOT_EPSILON then
        if math.abs(b) < ROOT_EPSILON then
            if c < ROOT_EPSILON then
                time = 0
            else
                return nil
            end
        else
            local candidate = -c / b
            if candidate >= 0 then
                time = candidate
            else
                return nil
            end
        end
    else
        local discriminant = b * b - 4 * a * c
        if discriminant < 0 then
            return nil
        end

        local root = math.sqrt(math.max(0, discriminant))
        local first = (-b - root) / (2 * a)
        local second = (-b + root) / (2 * a)

        if first >= 0 then
            time = first
        end
        if second >= 0 and (not time or second < time) then
            time = second
        end
        if not time then
            return nil
        end
    end

    if maxPredictionTime ~= nil and time > maxPredictionTime then
        return nil
    end

    return {
        time = time,
        position = Position(
            targetPosition.x + targetVelocity.x * time,
            targetPosition.y + targetVelocity.y * time,
            targetPosition.z + targetVelocity.z * time
        )
    }
end

---@param origin Vec3f
---@param time number
---@param motion table|nil
---@return table
function WeaponSystem:sampleTargetMotion(origin, time, motion)
    assert(origin and time and motion)
    local position = Position(origin.x, origin.y, origin.z)
    local velocity = Vec3f()
    if motion.enabled == false then
        return { position = position, velocity = velocity }
    end

    if motion.mode == "orbit" then
        local center = motion.center or { x = 0, y = 0, z = 0 }
        local centerX = center.x or 0
        local centerY = center.y or 0
        local centerZ = center.z or 0
        local radiusX = origin.x - centerX
        local radiusY = origin.y - centerY
        local radiusZ = origin.z - centerZ
        local radius = motion.radius or math.sqrt(
            radiusX * radiusX + radiusY * radiusY + radiusZ * radiusZ)
        assert(radius > ROOT_EPSILON, "orbit target motion requires a positive radius")

        local plane = motion.plane or "xz"
        local axisA = { x = 1, y = 0, z = 0 }
        local axisB
        if plane == "xz" or plane == "horizontal" then
            axisB = { x = 0, y = 0, z = 1 }
        elseif plane == "xy" or plane == "vertical" then
            axisB = { x = 0, y = 1, z = 0 }
        elseif plane == "yz" then
            axisA = { x = 0, y = 1, z = 0 }
            axisB = { x = 0, y = 0, z = 1 }
        elseif plane == "tilted" then
            local tilt = motion.tilt or math.rad(35)
            axisB = { x = 0, y = math.cos(tilt), z = math.sin(tilt) }
        else
            error("unsupported target orbit plane: " .. tostring(plane))
        end

        local direction = motion.direction or 1
        assert(direction == 1 or direction == -1,
            "target orbit direction must be 1 or -1")
        local angularSpeed = motion.angularSpeed
        if angularSpeed == nil then
            angularSpeed = (motion.frequency or 0) * 2 * math.pi
        end
        local phase = (motion.phase or 0) + time * angularSpeed * direction
        local cosine = math.cos(phase)
        local sine = math.sin(phase)
        local orbitX = radius * (axisA.x * cosine + axisB.x * sine)
        local orbitY = radius * (axisA.y * cosine + axisB.y * sine)
        local orbitZ = radius * (axisA.z * cosine + axisB.z * sine)
        position.x = centerX + orbitX
        position.y = centerY + orbitY
        position.z = centerZ + orbitZ
        if plane == "xz" or plane == "horizontal" then
            position.y = origin.y
        elseif plane == "xy" or plane == "vertical" then
            position.z = origin.z
        end

        local angularVelocity = angularSpeed * direction
        velocity = Vec3f(
            radius * angularVelocity * (-axisA.x * sine + axisB.x * cosine),
            radius * angularVelocity * (-axisA.y * sine + axisB.y * cosine),
            radius * angularVelocity * (-axisA.z * sine + axisB.z * cosine))
        if plane == "xz" or plane == "horizontal" then
            velocity.y = 0
        elseif plane == "xy" or plane == "vertical" then
            velocity.z = 0
        elseif plane == "yz" then
            velocity.x = 0
        end
        return {
            position = position,
            velocity = velocity,
            phase = phase,
            radius = radius,
            plane = plane,
        }
    end

    local amplitude = math.abs(motion.amplitude or 0)
    local frequency = motion.frequency or 0
    local phase = (motion.phase or 0) + time * 2 * math.pi * frequency
    local offset = amplitude * math.sin(phase)
    local speed = amplitude * 2 * math.pi * frequency * math.cos(phase)
    local axis = motion.axis or "y"
    if axis == "x" then
        position.x = position.x + offset
        velocity.x = speed
    elseif axis == "y" then
        position.y = position.y + offset
        velocity.y = speed
    elseif axis == "z" then
        position.z = position.z + offset
        velocity.z = speed
    else
        error("unsupported target motion axis: " .. tostring(axis))
    end

    return { position = position, velocity = velocity, phase = phase }
end

---@param sourcePosition Vec3f
---@param targetPosition Vec3f
---@param weapon table
---@param seed number
---@param out table|nil Its `position`, `offset` and `angles` are written if given, else a new table's are
---@return table
local accuracyRng

function WeaponSystem:applyAccuracy(sourcePosition, targetPosition, weapon, seed, out)
    assert(sourcePosition and targetPosition and weapon)
    local dx = targetPosition.x - sourcePosition.x
    local dy = targetPosition.y - sourcePosition.y
    local dz = targetPosition.z - sourcePosition.z
    local distanceSquared = dx * dx + dy * dy + dz * dz
    out = out or { position = Position(), offset = Vec3f(), angles = Vec3f() }
    local position, offset, angles = out.position, out.offset, out.angles
    if distanceSquared < ROOT_EPSILON then
        position.x, position.y, position.z = targetPosition.x, targetPosition.y, targetPosition.z
        offset.x, offset.y, offset.z = 0, 0, 0
        angles.x, angles.y, angles.z = 0, 0, 0
        return out
    end

    local distance = math.sqrt(distanceSquared)
    local invDistance = 1 / distance
    local lookX = dx * invDistance
    local lookY = dy * invDistance
    local lookZ = dz * invDistance
    local rightX
    local rightY
    local rightZ
    if math.abs(lookY) < 0.9 then
        rightX = -lookZ
        rightY = 0
        rightZ = lookX
    else
        rightX = 0
        rightY = lookZ
        rightZ = -lookY
    end
    local rightLength = math.sqrt(rightX * rightX + rightY * rightY + rightZ * rightZ)
    rightX = rightX / rightLength
    rightY = rightY / rightLength
    rightZ = rightZ / rightLength
    local upX = rightY * lookZ - rightZ * lookY
    local upY = rightZ * lookX - rightX * lookZ
    local upZ = rightX * lookY - rightY * lookX

    local accuracy = weapon.accuracy or EMPTY
    local spread = math.max(0, accuracy.spread or 0)
    local trackingJitter = math.max(0, accuracy.trackingJitter or 0)
    -- One generator for every aim, started over from the aim's seed: the values `RNG.Create(seed)`
    -- gives, without making one an aim.
    accuracyRng = accuracyRng or RNG.Create(0)
    accuracyRng:reseed(seed or 0)
    local angleRight = (accuracyRng:getUniform() * 2 - 1) * spread
        + (accuracyRng:getUniform() * 2 - 1) * trackingJitter
    local angleUp = (accuracyRng:getUniform() * 2 - 1) * spread
        + (accuracyRng:getUniform() * 2 - 1) * trackingJitter
    local rightOffset = math.tan(angleRight) * distance
    local upOffset = math.tan(angleUp) * distance
    offset.x = rightX * rightOffset + upX * upOffset
    offset.y = rightY * rightOffset + upY * upOffset
    offset.z = rightZ * rightOffset + upZ * upOffset
    position.x, position.y, position.z = targetPosition.x + offset.x, targetPosition.y + offset.y,
        targetPosition.z + offset.z
    angles.x, angles.y, angles.z = angleRight, angleUp, 0
    return out
end

---An id as text, which it mostly is.
---@param id any
---@return string
local function textOf(id)
    if rawtype(id) == "string" then return id end
    return (tostring(id))
end

local function getCapacitorBanks(capacitor)
    if not capacitor then
        return nil
    end
    if capacitor.getBanks then
        return capacitor:getBanks()
    end
    return capacitor.banks or capacitor
end

local function ensureBankId(bank, declarationIndex)
    if bank.id == nil then
        bank.id = "bank_" .. tostring(declarationIndex)
    else
        bank.id = textOf(bank.id)
    end
    return bank.id
end

local function getReservationLedger(capacitor)
    capacitor.weaponReservationScopes = capacitor.weaponReservationScopes or {}
    return capacitor.weaponReservationScopes
end

local function normalizeReservationOwner(ownerKey)
    if ownerKey == nil then
        return nil
    end
    local normalized = textOf(ownerKey)
    if #normalized == 0 then
        return nil
    end
    return normalized
end

local function reservationStorageKey(requestId, ownerKey)
    local normalizedOwner = normalizeReservationOwner(ownerKey)
    if requestId == nil or normalizedOwner == nil then
        return nil
    end
    local normalizedRequest = textOf(requestId)
    return #normalizedOwner .. ":" .. normalizedOwner .. ":" .. #normalizedRequest .. ":" .. normalizedRequest
end

local function setReservation(capacitor, storageKey, reservation)
    getReservationLedger(capacitor)[storageKey] = reservation
    if capacitor.setReservation then
        capacitor:setReservation(reservation.requestId, reservation)
    end
end

local function removeReservation(capacitor, storageKey)
    local ledger = getReservationLedger(capacitor)
    local reservation = ledger[storageKey]
    ledger[storageKey] = nil
    if reservation and capacitor.removeReservation then
        local visible
        if capacitor.getReservation then
            visible = capacitor:getReservation(reservation.requestId)
        elseif capacitor.reservations then
            visible = capacitor.reservations[reservation.requestId]
        end
        if visible == reservation
            or (visible and visible.storageKey == storageKey)
        then
            capacitor:removeReservation(reservation.requestId)
        end
    end
    return reservation
end

local function nextReservationId(capacitor, prefix)
    if capacitor.nextReservationId then
        return capacitor:nextReservationId(prefix)
    end
    capacitor.reservationSerial = (capacitor.reservationSerial or 0) + 1
    return (prefix or "capacitor") .. ":" .. tostring(capacitor.reservationSerial)
end

local function getBankById(capacitor, banks, id)
    if capacitor.getBank then
        return capacitor:getBank(id)
    end
    for _, bank in ipairs(banks or {}) do
        if textOf(bank.id) == textOf(id) then
            return bank
        end
    end
    return nil
end

-- JIT note: the comparator is made once; a closure made per call is FNEW, which LuaJIT can't compile.
local function byReservationId(left, right)
    return tostring(left) < tostring(right)
end

local function sortedReservationIds(ledger)
    local ids = {}
    for id in pairs(ledger or {}) do
        table.insert(ids, id)
    end
    table.sort(ids, byReservationId)
    return ids
end

local function reservedAmount(ledger, bankId)
    local amount = 0
    if next(ledger) == nil then return amount end
    for _, requestId in ipairs(sortedReservationIds(ledger)) do
        local reservation = ledger[requestId]
        for _, allocation in ipairs(reservation.allocations or {}) do
            if textOf(allocation.bankId) == textOf(bankId) then
                amount = amount + allocation.amount
            end
        end
    end
    return amount
end

local function bankSupportsWeapon(bank, weapon)
    local supported = bank.supportedSizeClasses
    if not supported or #supported == 0 or weapon.mountSizeClass == nil then
        return true
    end
    local sizeClass = WeaponMountSizing:normalize(weapon.mountSizeClass)
    for _, supportedSizeClass in ipairs(supported) do
        if WeaponMountSizing:normalize(supportedSizeClass) == sizeClass then
            return true
        end
    end
    return false
end

---How well a bank suits a weapon: the lower each, the sooner it is drawn from.
---@return integer exact 0 for a bank made for its size
---@return integer group 0 for one of its group
---@return number flexibility How many sizes can use it
local function preferenceOf(bank, weapon)
    local sizeClass = weapon.mountSizeClass and WeaponMountSizing:normalize(weapon.mountSizeClass)
    local supported = bank.supportedSizeClasses
    local exact = 1
    if sizeClass and supported and #supported == 1
        and WeaponMountSizing:normalize(supported[1]) == sizeClass
    then
        exact = 0
    end
    local group = 1
    if weapon.capacitorGroup ~= nil and bank.groupId == weapon.capacitorGroup then
        group = 0
    end
    return exact, group, supported and #supported or math.huge
end

local function bankPreference(bank, weapon, declarationIndex)
    local exact, group, flexibility = preferenceOf(bank, weapon)
    return {
        bank = bank,
        exact = exact,
        group = group,
        flexibility = flexibility,
        declarationIndex = declarationIndex,
    }
end

local function validateCapacityPolicy(mode, weapon, capacitor)
    local policy = weapon.capacityPolicy and weapon.capacityPolicy[mode]
    if capacitor then
        local configuredPolicy
        if capacitor.getPolicy then
            configuredPolicy = capacitor:getPolicy(mode)
        elseif capacitor.policies then
            configuredPolicy = capacitor.policies[mode]
        end
        policy = configuredPolicy or policy
    end
    local policies = Enums.Weapon.CapacityPolicy
    if mode == Enums.Weapon.FireMode.Volley then
        assert(not policy or policy.id == policies.Burst,
            "volley weapon must use burst capacity policy")
    elseif mode == Enums.Weapon.FireMode.Sequence then
        assert(not policy or policy.id == policies.Sustain,
            "sequence weapon must use sustain capacity policy")
    end
end

local function releaseReservation(capacitor, requestId, ownerKey)
    if not capacitor or not requestId then
        return false
    end
    -- Nothing is reserved between shots: a battery that holds its fire asks every turn.
    local scopes = capacitor.weaponReservationScopes
    if not scopes or next(scopes) == nil then
        return false
    end
    local storageKey = reservationStorageKey(requestId, ownerKey)
    if not storageKey then
        return false
    end
    return removeReservation(capacitor, storageKey) ~= nil
end

---Recharges the banks over the last `dt`, but for the time that boost drew on them (`rechargeTime`).
---@param capacitor table
---@param dt number
function WeaponSystem:rechargeCapacitors(capacitor, dt)
    assert(capacitor and dt >= 0)
    local seconds = capacitor.rechargeTime and capacitor:rechargeTime(dt) or dt
    for _, bank in ipairs(getCapacitorBanks(capacitor) or {}) do
        bank.charge = clamp((bank.charge or 0) + (bank.chargeRate or 0) * seconds, 0, bank.maxCharge or 0)
    end
    self:refreshCapacitorReservations(capacitor)
end

---@param capacitor table
---@param cost number
---@return boolean
function WeaponSystem:dischargeCapacitors(capacitor, cost)
    assert(capacitor and cost >= 0)
    if cost == 0 then
        return true
    end
    local banks = getCapacitorBanks(capacitor) or {}
    local ledger = getReservationLedger(capacitor)
    local available = 0
    for declarationIndex, bank in ipairs(banks) do
        ensureBankId(bank, declarationIndex)
        available = available + math.max(0,
            (bank.charge or 0) - reservedAmount(ledger, bank.id))
    end
    if available + ROOT_EPSILON < cost then
        return false
    end
    local remaining = cost
    for declarationIndex, bank in ipairs(banks) do
        ensureBankId(bank, declarationIndex)
        local free = math.max(0,
            (bank.charge or 0) - reservedAmount(ledger, bank.id))
        local used = math.min(free, remaining)
        bank.charge = bank.charge - used
        remaining = remaining - used
        if remaining <= ROOT_EPSILON then
            break
        end
    end
    return true
end

---@param capacitor table
function WeaponSystem:refreshCapacitorReservations(capacitor)
    if not capacitor then
        return
    end
    local ledger = getReservationLedger(capacitor)
    if next(ledger) == nil then
        return
    end
    local requestIds = sortedReservationIds(ledger)
    for _, storageKey in ipairs(requestIds) do
        local reservation = ledger[storageKey]
        if reservation and reservation.mode and reservation.weaponByMount then
            self:reserveFirePlan(
                reservation.mode,
                {
                    shots = reservation.shots or {},
                    nextIndex = reservation.nextIndex,
                },
                reservation.weaponByMount,
                capacitor,
                reservation.requestId,
                reservation.ownerKey)
        end
    end
end

-- JIT note: these two are made once, as `byReservationId` is.

---The bank a demand takes from first: made for its size, then for its group, then the one the fewest sizes
---can use, by id and by its place in the ship's list.
local function byPreference(left, right)
    if left.exact ~= right.exact then
        return left.exact < right.exact
    end
    if left.group ~= right.group then
        return left.group < right.group
    end
    if left.flexibility ~= right.flexibility then
        return left.flexibility < right.flexibility
    end
    local leftId, rightId = textOf(left.bank.id), textOf(right.bank.id)
    if leftId ~= rightId then
        return leftId < rightId
    end
    return left.declarationIndex < right.declarationIndex
end

---The demand served first: the one with the fewest banks to take from, then the largest mount's.
local function byScarcity(left, right)
    if #left.candidates ~= #right.candidates then
        return #left.candidates < #right.candidates
    end
    local leftSize = left.sizeClass and (WeaponMountSizing:order(left.sizeClass) or 0) or 0
    local rightSize = right.sizeClass and (WeaponMountSizing:order(right.sizeClass) or 0) or 0
    if leftSize ~= rightSize then
        return leftSize > rightSize
    end
    return left.order < right.order
end

---Pays for a single shot out of the bank it draws from first (`byPreference`), if nothing is reserved and that
---bank holds enough: what `reserveFirePlan` and `commitFireReservation` do for such a shot, without their lists.
---@param mode integer
---@param weapon table
---@param capacitor table
---@return boolean paid False: nothing was taken
local function payOne(mode, weapon, capacitor)
    if next(getReservationLedger(capacitor)) ~= nil then return false end
    validateCapacityPolicy(mode, weapon, capacitor)
    local cost = math.max(0, weapon.capacitorCost or 0)
    if cost <= ROOT_EPSILON then return false end
    local banks = getCapacitorBanks(capacitor) or EMPTY
    local best, bestExact, bestGroup, bestFlexibility = nil, 0, 0, 0
    for i = 1, #banks do
        local bank = banks[i]
        ensureBankId(bank, i)
        if bankSupportsWeapon(bank, weapon) then
            local exact, group, flexibility = preferenceOf(bank, weapon)
            local better = best == nil or exact < bestExact
            if best and exact == bestExact then
                better = group < bestGroup or group == bestGroup and (flexibility < bestFlexibility
                    or flexibility == bestFlexibility and bank.id < best.id)
            end
            if better then best, bestExact, bestGroup, bestFlexibility = bank, exact, group, flexibility end
        end
    end
    local free = best and math.max(0, best.charge or 0) or 0
    if free <= ROOT_EPSILON or cost - math.min(free, cost) > ROOT_EPSILON then return false end
    best.charge = math.max(0, best.charge - math.min(free, cost))
    return true
end

---@param mode integer
---@param plan table
---@param weaponByMount table<string, table>
---@param capacitor table|nil
---@param requestId string|nil
---@param ownerKey string|nil
---@return table
function WeaponSystem:reserveFirePlan(mode, plan, weaponByMount, capacitor, requestId, ownerKey)
    assert(mode and plan and weaponByMount)
    local demands = {}
    local selectedShots = {}
    local selectedWeapons = {}
    local required = 0
    for order, mountId in ipairs(plan.shots or {}) do
        if mode == Enums.Weapon.FireMode.Sequence and order > 1 then
            break
        end
        table.insert(selectedShots, mountId)
        local weapon = weaponByMount[mountId]
        if not weapon then error("missing weapon for capacitor plan mount: " .. tostring(mountId)) end
        selectedWeapons[mountId] = weapon
        validateCapacityPolicy(mode, weapon, capacitor)
        local amount = math.max(0, weapon.capacitorCost or 0)
        if amount > ROOT_EPSILON then
            table.insert(demands, {
                mountId = mountId,
                amount = amount,
                order = order,
                sizeClass = weapon.mountSizeClass,
                weapon = weapon,
                candidates = {},
                remaining = amount,
            })
            required = required + amount
        end
    end

    if not capacitor then
        return {
            ready = true,
            required = required,
            allocated = required,
            reservationId = nil,
            demands = demands,
            shots = selectedShots,
        }
    end
    requestId = textOf(requestId or nextReservationId(capacitor, "weapon"))
    local normalizedOwnerKey = normalizeReservationOwner(ownerKey)
    if #demands == 0 then
        local storageKey = reservationStorageKey(requestId, normalizedOwnerKey)
        if storageKey then
            removeReservation(capacitor, storageKey)
        end
        return {
            ready = true,
            required = required,
            allocated = required,
            reservationId = nil,
            demands = demands,
            shots = selectedShots,
        }
    end
    assert(normalizedOwnerKey,
        "capacitor reservations require a non-empty owner key")
    local storageKey = reservationStorageKey(requestId, normalizedOwnerKey)

    local banks = getCapacitorBanks(capacitor) or {}
    local ledger = getReservationLedger(capacitor)
    removeReservation(capacitor, storageKey)

    for _, demand in ipairs(demands) do
        for declarationIndex, bank in ipairs(banks) do
            ensureBankId(bank, declarationIndex)
            if bankSupportsWeapon(bank, demand.weapon) then
                -- Each goes to its place: a ship has few banks, and a sort for every shot costs more.
                local candidates, candidate = demand.candidates, bankPreference(bank, demand.weapon, declarationIndex)
                local at = #candidates + 1
                while at > 1 and byPreference(candidate, candidates[at - 1]) do
                    candidates[at] = candidates[at - 1]
                    at = at - 1
                end
                candidates[at] = candidate
            end
        end
    end

    table.sort(demands, byScarcity)

    local allocations = {}
    local allocatedByBank = {}
    local allocated = 0
    for _, demand in ipairs(demands) do
        local remaining = demand.amount
        for _, candidate in ipairs(demand.candidates) do
            local bank = candidate.bank
            local bankId = textOf(bank.id)
            local free = math.max(0, (bank.charge or 0)
                - reservedAmount(ledger, bankId)
                - (allocatedByBank[bankId] or 0))
            if free > ROOT_EPSILON then
                local amount = math.min(free, remaining)
                table.insert(allocations, {
                    mountId = demand.mountId,
                    bankId = bankId,
                    amount = amount,
                })
                allocatedByBank[bankId] = (allocatedByBank[bankId] or 0) + amount
                allocated = allocated + amount
                remaining = remaining - amount
                if remaining <= ROOT_EPSILON then
                    break
                end
            end
        end
        demand.remaining = remaining
    end

    local ready = true
    for _, demand in ipairs(demands) do
        if demand.remaining > ROOT_EPSILON then
            ready = false
            break
        end
    end
    local reservation = {
        requestId = requestId,
        ownerKey = normalizedOwnerKey,
        storageKey = storageKey,
        mode = mode,
        nextIndex = plan.nextIndex,
        shots = selectedShots,
        weaponByMount = selectedWeapons,
        demands = demands,
        allocations = allocations,
        required = required,
        allocated = allocated,
        ready = ready,
    }
    setReservation(capacitor, storageKey, reservation)
    return reservation
end

---@param capacitor table
---@param requestId string
---@param ownerKey string
---@return boolean
function WeaponSystem:commitFireReservation(capacitor, requestId, ownerKey)
    if not capacitor or not requestId then
        return true
    end
    local storageKey = reservationStorageKey(requestId, ownerKey)
    if not storageKey then
        return false
    end
    local ledger = getReservationLedger(capacitor)
    local reservation = ledger[storageKey]
    if not reservation
        or reservation.ownerKey ~= normalizeReservationOwner(ownerKey)
        or not reservation.ready
    then
        return false
    end
    local banks = getCapacitorBanks(capacitor) or {}
    local bankById = {}
    for _, bank in ipairs(banks) do
        bankById[textOf(bank.id)] = bank
    end
    local requiredByBank = {}
    for _, allocation in ipairs(reservation.allocations or {}) do
        local bankId = textOf(allocation.bankId)
        local bank = bankById[bankId]
        if not bank then
            return false
        end
        requiredByBank[bankId] = (requiredByBank[bankId] or 0) + allocation.amount
    end
    for bankId, amount in pairs(requiredByBank) do
        local bank = bankById[bankId]
        if (bank.charge or 0) + ROOT_EPSILON < amount then
            return false
        end
    end
    for _, allocation in ipairs(reservation.allocations or {}) do
        local bank = bankById[textOf(allocation.bankId)]
        bank.charge = math.max(0, bank.charge - allocation.amount)
    end
    removeReservation(capacitor, storageKey)
    return true
end

---@param capacitor table
---@param requestId string
---@param ownerKey string
---@return boolean
function WeaponSystem:releaseFireReservation(capacitor, requestId, ownerKey)
    return releaseReservation(capacitor, requestId, ownerKey)
end

function WeaponSystem:getStateCapacitorRequestId(state)
    if not state.weaponCapacitorRequestId then
        local ownerKey = state.capacitorOwnerKey
            or state.weaponCapacitorOwnerKey
            or state.seed
            or state.name
            or "weapon-state"
        state.weaponCapacitorRequestId = "weapon:" .. tostring(ownerKey)
    end
    return state.weaponCapacitorRequestId
end

function WeaponSystem:releaseStateCapacitorReservation(state)
    if state and state.weaponCapacitor and state.weaponCapacitorRequestId then
        self:releaseFireReservation(
            state.weaponCapacitor,
            state.weaponCapacitorRequestId,
            state.capacitorOwnerKey
                or state.weaponCapacitorOwnerKey
                or state.weaponCapacitorRequestId)
    end
end

function WeaponSystem:fundStateFirePlan(state, mode, plan, weaponByMount)
    if not plan or #(plan.shots or EMPTY) == 0 then
        self:releaseStateCapacitorReservation(state)
        return false
    end
    if not state.weaponCapacitor then
        return true
    end
    -- (A sequence pays for its first shot alone.)
    if (#plan.shots == 1 or mode == Enums.Weapon.FireMode.Sequence)
        and payOne(mode, weaponByMount[plan.shots[1]], state.weaponCapacitor) then
        return true
    end
    local requestId = self:getStateCapacitorRequestId(state)
    local reservation = self:reserveFirePlan(
        mode,
        plan,
        weaponByMount,
        state.weaponCapacitor,
        requestId,
        state.capacitorOwnerKey
            or state.weaponCapacitorOwnerKey
            or requestId)
    if not reservation.ready then
        return false
    end
    return self:commitFireReservation(
        state.weaponCapacitor,
        requestId,
        state.capacitorOwnerKey
            or state.weaponCapacitorOwnerKey
            or requestId)
end

---@param mode integer
---@param plan table
---@param weaponByMount table<string, table>
---@param capacitor table
---@return table
function WeaponSystem:gateFirePlan(mode, plan, weaponByMount, capacitor)
    assert(mode and plan and weaponByMount)
    if not capacitor then
        return plan
    end
    local requestId = nextReservationId(capacitor, "gate")
    local reservation = self:reserveFirePlan(
        mode, plan, weaponByMount, capacitor, requestId, "gateFirePlan")
    if not reservation.ready then
        self:releaseFireReservation(capacitor, requestId, "gateFirePlan")
        local denied = {}
        for _, mountId in ipairs(plan.shots or {}) do
            table.insert(denied, mountId)
        end
        return {
            shots = {},
            nextIndex = plan.startIndex or plan.nextIndex,
            denied = denied,
        }
    end
    assert(self:commitFireReservation(capacitor, requestId, "gateFirePlan"),
        "ready capacitor reservation failed to commit")
    return {
        shots = reservation.shots or plan.shots,
        nextIndex = plan.nextIndex,
        denied = {},
    }
end

---A turret's cooldown after `dt` more seconds. It may run below zero by up to `dt`: the part of the
---step it was ready for counts toward the next shot (`rearm`), so a weapon that thinks every few
---frames (`WeaponCombatSystem`) fires at its own rate, not at whole steps of the frame rate.
---@param cooldown number|nil
---@param dt number|nil
---@return number
local function coolDown(cooldown, dt)
    dt = dt or 0
    return (math.max(-dt, (cooldown or 0) - dt))
end

---Whether a turret `dt` from now can shoot as far as its loading goes: its cooldown is over, or its burst's next shot
---is due.
---@param turret table The mount's component
---@param dt number|nil
---@return boolean
function WeaponSystem:isLoadedAfter(turret, dt)
    local due = (turret.burstGap or 0) - (dt or 0) <= 0
    if (turret.burstRemaining or 0) > 0 then return due end
    return coolDown(turret.cooldown, dt) <= 0
end

---A turret that just fired starts its cooldown, less the time it was ready before the step ended.
---@param turret table The mount's component
---@param weapon table
local function rearm(turret, weapon)
    turret.cooldown = weapon.cooldown + math.min(0, turret.cooldown or 0)
end

---How many turrets a Sequence may fire in one update of `state`: one a frame of the update
---(`state.turnFrames`, when its battery thinks every few frames), while the weapons' gap between
---shots is under a frame; one otherwise.
---@param state table
---@param weaponByMount table<string, table>
---@return integer
local function sequenceShots(state, weaponByMount)
    local frames = state.turnFrames or 1
    if frames <= 1 then return 1 end
    local gap = 0
    for _, weapon in pairs(weaponByMount) do gap = math.max(gap, weapon.interShotGap or 0) end
    return gap * frames <= (state.deltaTime or 0) and frames or 1
end

---@param mode string
---@param mountIds string[]
---@param readyByMount table<string, boolean>
---@param sequenceIndex integer|nil
---@param maxShots integer|nil How many ready turrets a Sequence fires, in order (1 when nil)
---@param out table|nil A plan written anew (with its `shots`) if given, else a new table is returned
---@return table
function WeaponSystem:planFire(mode, mountIds, readyByMount, sequenceIndex, maxShots, out)
    local fireModes = Enums.Weapon.FireMode
    assert(mode == fireModes.Volley or mode == fireModes.Sequence, "unsupported weapon fire mode")
    assert(mountIds and readyByMount)

    local plan = out or { shots = {} }
    clearTable(plan.shots)
    plan.nextIndex, plan.startIndex = sequenceIndex or 1, sequenceIndex or 1

    if #mountIds == 0 then
        return plan
    end

    if mode == Enums.Weapon.FireMode.Volley then
        for _, mountId in ipairs(mountIds) do
            if readyByMount[mountId] then
                table.insert(plan.shots, mountId)
            end
        end
        return plan
    end

    local index = sequenceIndex or 1
    index = ((index - 1) % #mountIds) + 1
    for offset = 0, #mountIds - 1 do
        local candidateIndex = ((index + offset - 1) % #mountIds) + 1
        local mountId = mountIds[candidateIndex]
        if readyByMount[mountId] then
            table.insert(plan.shots, mountId)
            plan.nextIndex = (candidateIndex % #mountIds) + 1
            if #plan.shots >= (maxShots or 1) then break end
        end
    end

    return plan
end

---@param sizeClass string|nil
---@param aiConfig table|nil
---@return string
function WeaponSystem:selectFireMode(sizeClass, aiConfig)
    aiConfig = aiConfig or EMPTY
    local modeBySizeClass = aiConfig.modeBySizeClass or EMPTY
    local mode = modeBySizeClass[sizeClass or "small"]
        or aiConfig.defaultMode
        or Enums.Weapon.FireMode.Sequence
    assert(mode == Enums.Weapon.FireMode.Volley or mode == Enums.Weapon.FireMode.Sequence,
        "AI weapon mode must be a known enum value")
    return mode
end

---The nearest candidate in range; with `combatRole`, of those the role engages (weight above 0,
---`Config.weapons.targetPriorityByRole`).
---@param origin Vec3f
---@param candidates table[]
---@param range number
---@param combatRole string|nil
---@return table|nil
function WeaponSystem:selectNearestTarget(origin, candidates, range, combatRole)
    assert(origin and candidates and range >= 0)

    local rangeSquared = range * range
    local best = nil
    local bestDistanceSquared = math.huge
    local weights = combatRole and Config.weapons.targetPriorityByRole[combatRole]

    for _, candidate in ipairs(candidates) do
        if candidate.enabled ~= false and candidate.position
            and not (weights and weights[candidate.sizeClass] == 0) then
            local dx = candidate.position.x - origin.x
            local dy = candidate.position.y - origin.y
            local dz = candidate.position.z - origin.z
            local distanceSquared = dx * dx + dy * dy + dz * dz

            local closer = distanceSquared < bestDistanceSquared
            local tied = math.abs(distanceSquared - bestDistanceSquared) < ROOT_EPSILON
            local lowerId = best and candidate.id < best.id

            if distanceSquared <= rangeSquared and (not best or closer or (tied and lowerId)) then
                best = candidate
                bestDistanceSquared = distanceSquared
            end
        end
    end

    return best
end



---Select the highest-priority target in range for a weapon role.
---Score = sizeClassPriority / distance; closer and role-appropriate
---contacts win. Hysteresis keeps the current target unless a candidate
---scores decisively better.
---@param origin Vec3f
---@param candidates table[]
---@param range number
---@param combatRole string|nil
---@param currentEntity Entity|nil
---@return table|nil best, number bestScore
function WeaponSystem:selectPriorityTarget(
    origin, candidates, range, combatRole, currentEntity)
    assert(origin and candidates and range >= 0)

    local priorities = Config.weapons.targetPriorityByRole
    local weights = (combatRole and priorities[combatRole])
        or priorities[Enums.Weapon.CombatRole.Line]
    local rangeSquared = range * range
    local switchHysteresis = 1.3

    local best, bestScore, bestIsCurrent = nil, 0.0, false
    for _, candidate in ipairs(candidates) do
        if candidate.enabled ~= false and candidate.position then
            local dx = candidate.position.x - origin.x
            local dy = candidate.position.y - origin.y
            local dz = candidate.position.z - origin.z
            local distanceSquared = dx * dx + dy * dy + dz * dz
            local weight = weights[candidate.sizeClass] or 1.0
            if distanceSquared <= rangeSquared and weight > 0 then
                local distance = math.sqrt(distanceSquared)
                -- Weight dominates; distance applies a soft falloff so a
                -- high-priority large hull beats a close low-priority one,
                -- and among equals the nearer wins (a capped falloff made
                -- every contact in half range tie, and the list's order chose).
                local score = weight * (0.5 + 1 / (1 + distance / math.max(range, 0.0001)))
                local isCurrent = currentEntity ~= nil
                    and candidate.entity == currentEntity
                if not best
                    or score > bestScore * (bestIsCurrent and switchHysteresis or 1.0)
                    or (isCurrent and not bestIsCurrent
                        and score >= bestScore / switchHysteresis)
                then
                    best = candidate
                    bestScore = score
                    bestIsCurrent = isCurrent
                end
            end
        end
    end

    return best, bestScore
end

---Choose the best target for one weapon mount from live candidates.
---Scoring: role-based size-class weight divided by distance. An explicit
---focusTarget (set by external systems) overrides scoring when valid and
---in range.
---@param mount table Mount record with body/position context
---@param candidates table[] Live candidate records
---@param origin Vec3f
---@param range number Weapon range in game units
---@param combatRole string|nil Weapon combat role for priority weights
---@param focusTargetEntity Entity|nil External focus override
---@return table|nil best Chosen candidate record
function WeaponSystem:chooseBestTarget(
    mount, candidates, origin, range, combatRole, focusTargetEntity)
    assert(mount and candidates and origin and range >= 0)

    local priorities = Config.weapons.targetPriorityByRole
    local weights = (combatRole and priorities[combatRole])
        or priorities[Enums.Weapon.CombatRole.Line]
    local matches = combatRole and Config.weapons.sizeMatchByRole[combatRole]

    -- Focus override: external systems can command this mount onto a
    -- specific contact; validity and range are still enforced.
    if focusTargetEntity then
        for _, candidate in ipairs(candidates) do
            if candidate.entity == focusTargetEntity
                and candidate.enabled ~= false
                and candidate.position
            then
                local dx = candidate.position.x - origin.x
                local dy = candidate.position.y - origin.y
                local dz = candidate.position.z - origin.z
                if dx*dx + dy*dy + dz*dz <= range * range then
                    return candidate
                end
            end
        end
        -- Focus invalid/out of range: fall through to scoring.
    end

    -- X4-style threat scoring:
    --   threat   = base danger the contact represents (size class)
    --   killEase = damaged contacts are cheaper to finish off
    --   distance = soft falloff, tie-breaker only (not dominant)
    --   role     = mount-role vs contact-size matching multiplier
    local best, bestScore = nil, -math.huge
    for _, candidate in ipairs(candidates) do
        if candidate.enabled ~= false and candidate.position then
            local dx = candidate.position.x - origin.x
            local dy = candidate.position.y - origin.y
            local dz = candidate.position.z - origin.z
            local distanceSquared = dx*dx + dy*dy + dz*dz
            -- Threat: how dangerous is this contact class? (0: not this role's to engage)
            local threat = weights[candidate.sizeClass] or 1.0
            if distanceSquared <= range * range and threat > 0 then
                local distance = math.max(math.sqrt(distanceSquared), 0.0001)

                -- Kill ease: weakened contacts are attractive finishes.
                local killEase = 1.0
                if candidate.healthFraction ~= nil then
                    local fraction = clamp(candidate.healthFraction, 0.05, 1.0)
                    killEase = 0.75 + 0.85 * (1.0 - fraction)
                end

                -- Role match: PD guns value small prey, capital guns value
                -- big hulls; mismatched pairings are penalized.
                local roleMatch = matches and (matches[candidate.sizeClass] or matches.other) or 1.0

                -- Distance: soft falloff so it breaks ties but doesn't
                -- dominate the threat decision.
                local distanceFactor = range / (distance + range * 0.25)

                local score = threat * killEase * roleMatch
                    * (0.6 + 0.4 * math.min(distanceFactor, 2.0))
                if score > bestScore then
                    bestScore = score
                    best = candidate
                end
            end
        end
    end
    return best
end

---@param turret TurretComponent
---@param origin Vec3f
---@param target Vec3f
---@param dt number
---@param weapon table
---@param baseRotation Quat|nil
---@param trackingConfig table|nil
---@param out table|nil Written to if given, else a new table is returned
---@return table
function WeaponSystem:aimTurret(turret, origin, target, dt, weapon, baseRotation, trackingConfig, out)
    assert(turret and origin and target and dt >= 0 and weapon)

    local dx, dy, dz = target.x - origin.x, target.y - origin.y, target.z - origin.z
    if baseRotation then
        -- Into the mount's axes: the base rotation's inverse (its conjugate, a unit quaternion).
        local qx, qy, qz, qw = -baseRotation.x, -baseRotation.y, -baseRotation.z, baseRotation.w
        local tx, ty, tz = 2 * (qy * dz - qz * dy), 2 * (qz * dx - qx * dz), 2 * (qx * dy - qy * dx)
        dx, dy, dz = dx + qw * tx + (qy * tz - qz * ty), dy + qw * ty + (qz * tx - qx * tz),
            dz + qw * tz + (qx * ty - qy * tx)
    end
    local rawDesiredYaw, rawDesiredPitch = 0, 0
    local horizontal = math.sqrt(dx * dx + dz * dz)
    if horizontal >= ROOT_EPSILON or math.abs(dy) >= ROOT_EPSILON then
        rawDesiredYaw, rawDesiredPitch = math.atan2(-dx, -dz), math.atan2(dy, horizontal)
    end
    local desiredYaw = clamp(rawDesiredYaw, turret.yawMin, turret.yawMax)
    local desiredPitch = clamp(rawDesiredPitch, turret.pitchMin, turret.pitchMax)

    turret.desiredYaw = desiredYaw
    turret.desiredPitch = desiredPitch
    local tracking = trackingConfig or weapon.tracking or EMPTY
    turret.yaw = stepAngle(turret.yaw, desiredYaw, (tracking.traverseRate or turret.traverseRate) * dt)
    turret.pitch = stepAngle(turret.pitch, desiredPitch, (tracking.traverseRate or turret.traverseRate) * dt)

    local yawError = math.abs(wrapAngle(rawDesiredYaw - turret.yaw))
    local pitchError = math.abs(rawDesiredPitch - turret.pitch)
    local aimError = math.max(yawError, pitchError)
    local withinLimits = math.abs(rawDesiredYaw - desiredYaw) <= ROOT_EPSILON
        and math.abs(rawDesiredPitch - desiredPitch) <= ROOT_EPSILON
    local ready = withinLimits and aimError <= ((tracking.aimTolerance) or 0.01)

    turret.ready = ready
    turret.aimError = aimError
    turret.withinAimLimits = withinLimits

    local aim = out or {}
    aim.yaw, aim.pitch = turret.yaw, turret.pitch
    aim.desiredYaw, aim.desiredPitch = desiredYaw, desiredPitch
    aim.rawDesiredYaw, aim.rawDesiredPitch = rawDesiredYaw, rawDesiredPitch
    aim.aimError, aim.withinLimits, aim.ready = aimError, withinLimits, ready
    return aim
end

---@param turret table
---@param weapon table
---@return integer remaining shots after the current shot
function WeaponSystem:advanceBurst(turret, weapon)
    assert(turret and weapon, "burst advancement requires a turret and weapon")
    local burst = weapon.effect and weapon.effect.burst
    if not burst then
        turret.burstRemaining = 0
        turret.burstGap = 0
        return 0
    end

    local count = math.max(1, math.floor(burst.count or 1))
    if (turret.burstRemaining or 0) <= 0 then
        turret.burstRemaining = count - 1
    else
        turret.burstRemaining = math.max(0, turret.burstRemaining - 1)
    end
    turret.burstGap = turret.burstRemaining > 0
        and math.max(0, burst.gap or weapon.interShotGap or 0)
        or 0
    return turret.burstRemaining
end

---What a battery's turn of firing works out by mount, on the battery and refilled each turn.
---@param state table
---@return table
local function firingStoreOf(state)
    local store = state.firingStore
    if not store then
        store = {
            ready = {}, weapons = {}, sight = {}, reasons = {}, fireable = {},
            reasonCounts = {}, points = {}, plan = { shots = {} }, pointDefense = { shots = {} },
        }
        state.firingStore = store
    end
    clearTable(store.ready)
    clearTable(store.weapons)
    clearTable(store.sight)
    clearTable(store.reasons)
    local counts = store.reasonCounts
    counts.none, counts.source, counts.target, counts.other, counts.hull, counts.friendly = 0, 0, 0, 0, 0, 0
    return store
end

---Fires a battery's tracked mounts. A mount's line of sight is asked for once it could fire otherwise: in
---range, on its aim and loaded.
---@param state table
function WeaponSystem:updateFromTracking(state)
    local control = state.control
    local targetBody = state.weaponTargetBody or state.targetBody
    local trackingByMount = state.trackingByMount or EMPTY
    local store = firingStoreOf(state)
    local readyByMount = store.ready
    local weaponByMount = store.weapons
    local sightCount = 0
    local sightReasons = store.reasonCounts
    local sightByMount = store.sight
    local sightReasonByMount = store.reasons
    local readyCount = 0
    state.sightHitPosition = nil
    -- Aimed by hand: the trigger fires with or without a target, at any range, and the player
    -- answers for what is in the way.
    local manual = state.manualAim ~= nil

    if not targetBody and not manual then
        self:releaseStateCapacitorReservation(state)
        state.readyByMount = readyByMount
        state.sightCount = 0
        state.sightReasons = sightReasons
        state.sightByMount = sightByMount
        state.sightReasonByMount = sightReasonByMount
        state.readyCount = 0
        state.sightHitPosition = nil
        state.targetPointByMount = store.points
        state.lastTargetPoint = nil
        control.interShotGap = 0
        -- Nothing sets these while a battery has no target: once is enough.
        if state.mountsAtRest then return end
        state.mountsAtRest = true
        for _, mount in ipairs(state.turrets or {}) do
            mount.component.burstRemaining = 0
            mount.component.burstGap = 0
            mount.component.fireSolution = nil
            mount.component.aimPosition = nil
            mount.component.inRange = false
            mount.component.hasLineOfSight = false
            mount.component.ready = false
        end
        return
    end
    state.mountsAtRest = false

    for _, mount in ipairs(state.turrets or {}) do
        local turret = mount.component
        local tracking = trackingByMount[mount.mountId] or EMPTY
        local weapon = tracking.weapon or self:resolveWeapon(turret)
        weaponByMount[mount.mountId] = weapon
        turret.burstGap = math.max(0, (turret.burstGap or 0) - (state.deltaTime or 0))
        turret.cooldown = coolDown(turret.cooldown, state.deltaTime)

        if tracking.waits then
            -- It turns, loads or is out of reach (`WeaponTrackingSystem`): no solution, no look along its line.
            turret.fireSolution, turret.aimPosition, turret.hasLineOfSight = nil, nil, false
            turret.inRange, turret.ready = tracking.inRange, tracking.ready
            sightByMount[mount.mountId], readyByMount[mount.mountId] = false, false
            sightReasonByMount[mount.mountId] = tracking.inRange and "not_ready" or "out_of_range"
            goto continue
        end

        local solution = tracking.solution
        local sourcePosition = tracking.sourcePosition or mount.body:getPos()
        local aimPosition = tracking.aimPosition or (targetBody and targetBody:getPos()) or sourcePosition
        local targetPoint = tracking.targetPoint or (targetBody and targetBody:getPos()) or aimPosition
        local aim = tracking.aim
        local distance = math.sqrt(
            (sourcePosition.x - targetPoint.x) ^ 2
            + (sourcePosition.y - targetPoint.y) ^ 2
            + (sourcePosition.z - targetPoint.z) ^ 2)
        local inRange = manual or distance <= weapon.range
        local aimed = aim ~= nil and aim.ready == true
        local burstReady = (turret.burstRemaining or 0) > 0
            and (turret.burstGap or 0) <= 0
        local couldFire = solution ~= nil and inRange and aimed
            and (turret.cooldown <= 0 or burstReady)
            and ((turret.burstRemaining or 0) == 0 or (turret.burstGap or 0) <= 0)
        local hasSight = false
        local sightReason = solution and "none" or "no_solution"
        local sightHitPosition
        if manual then
            hasSight = solution ~= nil
        elseif couldFire then
            -- (A gun that is still turning, or loading, casts no rays: its line is looked at once it could fire.)
            -- LOS validates against THIS mount's engaged contact; role
            -- groups engaging different contacts don't block each other.
            local mountTargetBody = tracking.targetBody or targetBody
            hasSight, sightReason, sightHitPosition = self:cachedLineOfSight(
                state,
                turret,
                mount.body,
                mountTargetBody,
                sourcePosition,
                targetPoint,
                aimPosition)
        elseif solution then
            sightReason = inRange and "not_ready" or "out_of_range"
        end
        if sightHitPosition and not state.sightHitPosition then
            state.sightHitPosition = sightHitPosition
        end
        if hasSight then
            sightCount = sightCount + 1
        end
        sightByMount[mount.mountId] = hasSight
        sightReasonByMount[mount.mountId] = sightReason
        if sightReasons[sightReason] ~= nil then
            sightReasons[sightReason] = sightReasons[sightReason] + 1
        end

        turret.fireSolution = solution
        turret.aimPosition = aimPosition
        turret.inRange = inRange
        turret.hasLineOfSight = hasSight
        turret.ready = aimed
        readyByMount[mount.mountId] = couldFire and hasSight
        if readyByMount[mount.mountId] then
            readyCount = readyCount + 1
        end
        ::continue::
    end

    state.readyByMount = readyByMount
    state.sightCount = sightCount
    state.sightReasons = sightReasons
    state.sightByMount = sightByMount
    state.sightReasonByMount = sightReasonByMount
    state.readyCount = readyCount

    local hasBurstPending = false
    for _, mount in ipairs(state.turrets or {}) do
        if (mount.component.burstRemaining or 0) > 0 then
            hasBurstPending = true
            break
        end
    end
    if not control.triggerHeld and not hasBurstPending then
        self:releaseStateCapacitorReservation(state)
        return
    end

    -- Trigger released with bursts still going: those bursts finish, nothing
    -- new starts (otherwise every new burst shot keeps the battery firing).
    local fireable = readyByMount
    if not control.triggerHeld then
        fireable = store.fireable
        clearTable(fireable)
        for mountId, ready in pairs(readyByMount) do
            local mount = state.turretsById[mountId]
            fireable[mountId] = ready and mount ~= nil and (mount.component.burstRemaining or 0) > 0
        end
    end

    -- Point-defense mounts bypass the shared battery cadence: each fires on
    -- its own cooldown as long as it holds a solution, so PD coverage is a
    -- continuous stream instead of one round-robin slot among all mounts.
    local pdPlan = store.pointDefense
    local pdShots = pdPlan.shots
    clearTable(pdShots)
    for _, mount in ipairs(state.turrets or {}) do
        local weapon = weaponByMount[mount.mountId]
        if weapon and weapon.combatRole == Enums.Weapon.CombatRole.PointDefense
            and fireable[mount.mountId]
            and (mount.component.cooldown or 0) <= 0
            and mount.component.fireSolution
        then
            table.insert(pdShots, mount.mountId)
        end
    end
    if #pdShots > 0 then
        pdPlan.nextIndex = control.sequenceIndex
        if self:fundStateFirePlan(state, Enums.Weapon.FireMode.Volley, pdPlan, weaponByMount) then
            for _, mountId in ipairs(pdPlan.shots) do
                local mount = state.turretsById[mountId]
                local weapon = weaponByMount[mountId]
                if mount and mount.component.fireSolution then
                    control.shotSerial = control.shotSerial + 1
                    self:spawnFiringLight(state, mount, weapon)
                    rearm(mount.component, weapon)
                    -- A point-defense beam (an arc projector) strikes; the others fire shots.
                    if weapon.effect.kind == Enums.Weapon.Effect.Beam then
                        state:spawnBeam(mount, mount.component.fireSolution, weapon, control.shotSerial)
                    else
                        state:spawnProjectile(mount, mount.component.fireSolution, weapon, control.shotSerial)
                    end
                    -- Exclude this mount from the shared battery plan so it cannot
                    -- be fired twice in one update.
                    fireable[mountId] = nil
                end
            end
        end
    end

    if control.interShotGap > 0 then
        return
    end

    local order = control.mode == Enums.Weapon.FireMode.Sequence and control.sequence or state.mountIds
    local plan = self:planFire(control.mode, order, fireable, control.sequenceIndex,
        sequenceShots(state, weaponByMount), store.plan)
    if not self:fundStateFirePlan(state, control.mode, plan, weaponByMount) then
        return
    end
    if #plan.shots == 0 then
        return
    end

    for _, mountId in ipairs(plan.shots) do
        local mount = state.turretsById[mountId]
        local weapon = weaponByMount[mountId]
        if mount and mount.component.fireSolution then
            control.shotSerial = control.shotSerial + 1
            self:spawnFiringLight(state, mount, weapon)
            rearm(mount.component, weapon)
            if weapon.effect.kind == Enums.Weapon.Effect.Beam then
                state:spawnBeam(mount, mount.component.fireSolution, weapon, control.shotSerial)
            elseif weapon.effect.kind == Enums.Weapon.Effect.Projectile then
                state:spawnProjectile(mount, mount.component.fireSolution, weapon, control.shotSerial)
            else
                error("unsupported weapon effect kind: " .. tostring(weapon.effect.kind))
            end
            self:advanceBurst(mount.component, weapon)
        end
    end

    control.sequenceIndex = plan.nextIndex
    control.interShotGap = weaponByMount[plan.shots[1]].interShotGap
    -- The order fired stays the battery's until the next one; the plan takes the list of the one before.
    plan.shots, state.lastShotOrder = state.lastShotOrder or {}, plan.shots
end

-- A muzzle flash's burst against its turret's scale (its ring is 0.95 of it across, each way).
local MUZZLE_FLASH_SHARE = 0.4
-- A firing gun's place, its way and where its flash goes, while its light is made.
local flashOrigin, flashWay, flashMuzzle = Position(), Vec3f(), Position()

---Lights a gun's muzzle as it fires (`MuzzleLights`), and shows its flash.
---@param state table
---@param mount table
---@param weapon WeaponDefinition
function WeaponSystem:spawnFiringLight(state, mount, weapon)
    local presentation = WeaponRegistry:getPresentation(weapon)
    local firingLight = presentation and presentation.firingLight
    if not firingLight or not mount or not mount.body then
        return
    end

    local origin = flashOrigin
    mount.body:getPos(origin)
    local direction
    local aimPosition = mount.component and mount.component.aimPosition
    if aimPosition then
        local dx = aimPosition.x - origin.x
        local dy = aimPosition.y - origin.y
        local dz = aimPosition.z - origin.z
        local length = math.sqrt(dx * dx + dy * dy + dz * dz)
        if length > ROOT_EPSILON then
            direction = flashWay
            direction.x, direction.y, direction.z = dx / length, dy / length, dz / length
        end
    end
    if not direction and mount.entity then
        local rigidBodyComponent = mount.entity:get(PhysicsComponents.RigidBody)
        if rigidBodyComponent then
            direction = rigidBodyComponent:getForward()
        end
    end

    local muzzleOffset = math.max(0, firingLight.muzzleOffset or 0)
    local x, y, z = origin.x, origin.y, origin.z
    if direction then
        x, y, z = x + direction.x * muzzleOffset, y + direction.y * muzzleOffset, z + direction.z * muzzleOffset
    end

    -- The flash itself: a burst and a cone at the barrels' muzzles, as large as the gun's own
    -- (projectile weapons; a beam is its own).
    if direction and weapon.effect and weapon.effect.kind == Enums.Weapon.Effect.Projectile then
        local gun = mount.body:getScale()
        local reach = gun * require("Modules.Constructs.Managers.Generators.TurretLoadoutGenerator"):muzzleReachOf(weapon)
        local muzzle = flashMuzzle
        muzzle.x = origin.x + direction.x * reach
        muzzle.y = origin.y + direction.y * reach
        muzzle.z = origin.z + direction.z * reach
        ProjectileRenderSystem:addMuzzleFlash(mount.entity, muzzle, direction, presentation, gun * MUZZLE_FLASH_SHARE)
    end

    MuzzleLights:add(state, x, y, z, firingLight, firingLight.color or presentation.lightColor,
        (firingLight.radius or 0) * GunSize.glow(mount.body:getScale()))
end

---@param state table
---@param dt number
function WeaponSystem:update(state, dt)
    local control = state.control
    local targetBody = state.weaponTargetBody or state.targetBody
    if not control then
        return
    end

    control.interShotGap = math.max(0, (control.interShotGap or 0) - dt)
    if state.weaponCapacitor then
        self:rechargeCapacitors(state.weaponCapacitor, dt)
    end

    state.deltaTime = dt
    if state.weaponTrackingComponent then
        self:updateFromTracking(state)
        return
    end

    if not targetBody then
        self:releaseStateCapacitorReservation(state)
        state.readyByMount = {}
        state.sightCount = 0
        state.sightReasons = { none = 0, source = 0, target = 0, other = 0, hull = 0, friendly = 0 }
        state.sightByMount = {}
        state.sightReasonByMount = {}
        state.readyCount = 0
        state.sightHitPosition = nil
        state.targetPointByMount = {}
        state.lastTargetPoint = nil
        control.interShotGap = 0
        for _, mount in ipairs(state.turrets or {}) do
            mount.component.burstRemaining = 0
            mount.component.burstGap = 0
            mount.component.fireSolution = nil
            mount.component.aimPosition = nil
            mount.component.inRange = false
            mount.component.hasLineOfSight = false
            mount.component.ready = false
        end
        return
    end

    local targetPosition = targetBody:getPos()
    local targetVelocity = state.targetVelocity or targetBody:getVelocity()
    state.targetPointTime = (state.targetPointTime or 0) + dt
    local targetPointByMount = {}
    local readyByMount = {}
    local weaponByMount = {}
    local sightCount = 0
    local sightReasons = { none = 0, source = 0, target = 0, other = 0, hull = 0, friendly = 0 }
    local sightByMount = {}
    local sightReasonByMount = {}
    local readyCount = 0
    state.sightHitPosition = nil
    state.aimStep = (state.aimStep or 0) + 1
    state.beamSwayBasisByMount = state.beamSwayBasisByMount or {}
    local beamSwayRng = RNG.Create(state.beamSwaySeed or 0)
    assert(beamSwayRng, "weapon system could not create a deterministic sway RNG stream")

    for mountIndex, mount in ipairs(state.turrets) do
        local turret = mount.component
        local body = mount.body
        local weapon = self:resolveWeapon(turret)
        weaponByMount[mount.mountId] = weapon
        turret.cooldown = coolDown(turret.cooldown, dt)

        local sourcePosition = body:getPos()
        local sourceVelocity = body:getVelocity()
        local effect = weapon.effect
        if not effect then error("ship weapon has no effect definition: " .. tostring(turret.weaponId)) end
        local targetPoint = targetPosition
        local targetPointLocal = nil
        local parentRotation = mount.parentBody and mount.parentBody:getRot() or Quat.Identity()
        local mountRotation = parentRotation * turret:getLocalRotation()
        local beamSwayPhase = beamSwayRng:getUniform() * math.pi * 2
        local beamSwayBasis
        if effect.kind == Enums.Weapon.Effect.Beam then
            beamSwayBasis = BeamAimHelper.getBasis(
                sourcePosition,
                targetPoint,
                state.beamSwayBasisByMount[mount.mountId])
            state.beamSwayBasisByMount[mount.mountId] = beamSwayBasis
        end
        local solution
        if effect.kind == Enums.Weapon.Effect.Beam then
            solution = {
                time = 0,
                position = targetPoint,
                targetPoint = targetPoint,
                targetPointLocal = targetPointLocal,
                swayPhase = beamSwayPhase,
                swayTime = state.targetPointTime,
            }
        else
            solution = self:solveIntercept(
                sourcePosition,
                sourceVelocity,
                targetPoint,
                targetVelocity,
                effect.speed,
                weapon.intercept and weapon.intercept.maxPredictionTime)
        end

        local aimPosition = solution and solution.position or targetPosition
        if solution then
            local accuracySeed = effect.kind == Enums.Weapon.Effect.Beam
                and mountIndex
                or state.aimStep * 17 + mountIndex
            local accurateAim = self:applyAccuracy(
                sourcePosition,
                solution.position,
                weapon,
                accuracySeed)
            if effect.kind == Enums.Weapon.Effect.Beam then
                accurateAim.position = BeamAimHelper.computeEndpoint(
                    sourcePosition,
                    targetPoint,
                    effect,
                    state.targetPointTime,
                    beamSwayPhase,
                    accurateAim.angles,
                    beamSwayBasis)
            end
            solution = {
                time = solution.time,
                position = accurateAim.position,
                aimOffset = accurateAim.offset,
                aimAngles = accurateAim.angles,
                targetPoint = targetPoint,
                targetPointLocal = targetPointLocal,
                swayPhase = beamSwayPhase,
                swayTime = state.targetPointTime,
                swayBasis = beamSwayBasis,
            }
            aimPosition = solution.position
        end
        local aim = self:aimTurret(
            turret,
            sourcePosition,
            aimPosition,
            dt,
            weapon,
            mountRotation)
        local turretRotation = Quat.FromEuler(aim.yaw, aim.pitch, 0)
        body:setRot(mountRotation * turretRotation)

        local distance = math.sqrt(
            (sourcePosition.x - aimPosition.x) ^ 2
            + (sourcePosition.y - aimPosition.y) ^ 2
            + (sourcePosition.z - aimPosition.z) ^ 2)
        local inRange = distance <= weapon.range
        local hasSight = false
        local sightReason = solution and "none" or "no_solution"
        local sightHitPosition = nil
        if solution ~= nil and inRange then
            hasSight, sightReason, sightHitPosition = self:cachedLineOfSight(
                state,
                turret,
                body,
                targetBody,
                sourcePosition,
                targetPoint,
                aimPosition)
        elseif solution ~= nil then
            sightReason = "out_of_range"
        end
        if not sightReason then
            sightReason = solution and "none" or "no_solution"
        end
        if sightHitPosition and not state.sightHitPosition then
            state.sightHitPosition = sightHitPosition
        end

        if hasSight then
            sightCount = sightCount + 1
        end
        sightByMount[mount.mountId] = hasSight
        sightReasonByMount[mount.mountId] = sightReason
        if sightReasons[sightReason] ~= nil then
            sightReasons[sightReason] = sightReasons[sightReason] + 1
        end

        turret.fireSolution = solution
        turret.aimPosition = aimPosition
        turret.inRange = inRange
        turret.hasLineOfSight = hasSight
        readyByMount[mount.mountId] = solution ~= nil
            and inRange
            and hasSight
            and aim.ready
            and turret.cooldown <= 0
        if readyByMount[mount.mountId] then
            readyCount = readyCount + 1
        end
    end

    state.readyByMount = readyByMount
    state.sightCount = sightCount
    state.sightReasons = sightReasons
    state.sightByMount = sightByMount
    state.sightReasonByMount = sightReasonByMount
    state.targetPointByMount = targetPointByMount
    local firstMountId = state.mountIds and state.mountIds[1]
    state.lastTargetPoint = firstMountId and targetPointByMount[firstMountId] or nil
    state.readyCount = readyCount

    if not control.triggerHeld then
        self:releaseStateCapacitorReservation(state)
        return
    end
    if control.interShotGap > 0 then
        return
    end

    local order = control.mode == Enums.Weapon.FireMode.Sequence and control.sequence or state.mountIds
    local plan = self:planFire(control.mode, order, readyByMount, control.sequenceIndex,
        sequenceShots(state, weaponByMount))
    if not self:fundStateFirePlan(state, control.mode, plan, weaponByMount) then
        return
    end
    if #plan.shots == 0 then
        return
    end

    for _, mountId in ipairs(plan.shots) do
        local mount = state.turretsById[mountId]
        local weapon = weaponByMount[mountId]
        if mount and mount.component.fireSolution then
            control.shotSerial = control.shotSerial + 1
            self:spawnFiringLight(state, mount, weapon)
            rearm(mount.component, weapon)
            if weapon.effect.kind == Enums.Weapon.Effect.Beam then
                state:spawnBeam(mount, mount.component.fireSolution, weapon, control.shotSerial)
            elseif weapon.effect.kind == Enums.Weapon.Effect.Projectile then
                state:spawnProjectile(mount, mount.component.fireSolution, weapon, control.shotSerial)
            else
                error("unsupported weapon effect kind: " .. tostring(weapon.effect.kind))
            end
        end
    end

    control.sequenceIndex = plan.nextIndex
    control.interShotGap = weaponByMount[plan.shots[1]].interShotGap
    state.lastShotOrder = plan.shots
end

---@param direction Vec3f
---@return number yaw, number pitch
function WeaponSystem:directionToAngles(direction)
    assert(direction)

    local horizontal = math.sqrt(direction.x * direction.x + direction.z * direction.z)
    if horizontal < ROOT_EPSILON and math.abs(direction.y) < ROOT_EPSILON then
        return 0, 0
    end

    return math.atan2(-direction.x, -direction.z), math.atan2(direction.y, horizontal)
end

return WeaponSystem()
