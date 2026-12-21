local Factions = require("Modules.NPC.Factions")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local PhysicsComponents = require("Modules.Physics.Components")
local CombatStatusHelper = require("Modules.Constructs.Systems.CombatStatusHelper")

--- The travel drive as the NPCs fly it. A leg longer than
--- `Config.game.npc.warp.minDistance` is warped, like the player warps:
---   charging  the drive charges (Config.game.travelDrive.chargeRequired,
---             longer deep in a gravity well) while the ship flies on at
---             its own speed; an armed hostile close by while it is deep
---             in a well (gravityWells.interdiction) stops the charge
---   active    the speed runs up to the cap of the zone it is in
---             (travelDrive.maxSpeedByZone, times the ship's own top
---             speed), round the bodies in the way (Avoidance), and
---             brakes so as to come out `dropOut` short of the goal
--- An armed hostile close by in a well pulls it out of warp too. Out of
--- warp, NpcSystem's sublight steering flies it the rest of the way.
---@class NpcWarpState
---@field active boolean
---@field charge number seconds charged
---@field mult number the drive's multiple of the ship's top speed
---@field scan number seconds to the next interdiction check
---@field blocked boolean|nil interdicted at the last check

---@class NpcWarpConfig
---@field minDistance number
---@field dropOut number
---@field brakeRate number
---@field rampRate number

---@class NpcWarp
local NpcWarp = {}

---@param x number
---@param y number
---@param z number
---@return number
local function length(x, y, z) return math.sqrt(x * x + y * y + z * z) end

--- An armed ship hostile to `record`, within interdiction range, while
--- `record` is deep enough in a well: the ship that holds it out of warp.
---@param system NpcSystem
---@param record NpcRecord
---@param pos Position
---@return boolean
local function interdicted(system, record, pos)
    if CombatStatusHelper.isInterdicted(record) then return true end
    local cfg = Config.game.gravityWells.interdiction
    if GravityWellSystem:depthAt(pos) < cfg.minDepth then return false end
    local range = ScaleConfig:toGameUnits(cfg.range, "starSystem")
    for _, contact in ipairs((system:contactsWithin(pos, range))) do
        local armed = contact.battery ~= nil or contact.faction == Factions.Player
        if armed and contact ~= record and Factions.isHostile(contact.faction, record.faction) then return true end
    end
    return false
end

--- Whether the ship is at warp now.
---@param record NpcRecord
---@return boolean
function NpcWarp.isActive(record)
    local warp = record.pilot.warp
    return warp ~= nil and warp.active
end

--- Out of warp (and the charge lost): docking, a new job, a fight.
---@param record NpcRecord
function NpcWarp.stop(record)
    record.pilot.warp = nil
end

--- One step of the drive toward the pilot's goal. True when it moved the
--- ship itself (at warp); false leaves the step to the sublight steering
--- (while it charges, or for a leg too short to warp).
---@param system NpcSystem
---@param record NpcRecord
---@param dt number
---@return boolean moved
function NpcWarp.step(system, record, dt)
    local cfg = Config.game.npc.warp --[[@as NpcWarpConfig]]
    local pilot, body = record.pilot, record.body
    local goal = pilot.goal
    local warp = pilot.warp
    if record.convoy then
        pilot.warp = nil
        return false
    end
    -- A guard keeps its slot beside its charge at warp: in its wake
    local charge = record.isGuard and record.charge
    if charge and not charge.dead and not charge.removed and NpcWarp.isActive(charge) then
        pilot.warp = nil
        local cp = charge.body:getPos()
        local offset = charge.body:getRot():mulV(Vec3f(record.slot.x, record.slot.y, record.slot.z))
        local p = Position(cp.x + offset.x, cp.y + offset.y, cp.z + offset.z)
        body:setPos(p)
        local transform = record.entity:get(PhysicsComponents.Transform)
        if transform then transform:setPos(p) end
        body:setRot(charge.body:getRot())
        local v, cv = pilot.velocity, charge.pilot.velocity
        v.x, v.y, v.z = cv.x, cv.y, cv.z
        return true
    end
    if not goal then
        pilot.warp = nil
        return false
    end
    local pos = body:getPos()
    local dx, dy, dz = goal.x - pos.x, goal.y - pos.y, goal.z - pos.z
    local dist = length(dx, dy, dz)
    local left = dist - goal.range - cfg.dropOut

    if not warp then
        if left < cfg.minDistance then return false end
        warp = { active = false, charge = 0, mult = 1, scan = 0 }
        pilot.warp = warp
    end

    warp.scan = warp.scan - dt
    ---@type boolean
    local blocked
    if warp.scan <= 0 then
        warp.scan = 0.25
        blocked = interdicted(system, record, pos)
        warp.blocked = blocked
    else
        blocked = warp.blocked == true
    end

    if not warp.active then
        if left < cfg.minDistance * 0.5 then
            pilot.warp = nil
            return false
        end
        if blocked then
            warp.charge = 0
        else
            warp.charge = warp.charge + dt
            if warp.charge >= GravityWellSystem:chargeTimeAt(pos) then warp.active = true end
        end
        return false
    end

    -- At warp: out of it when held, or when there is no way left to go
    local top = pilot.stats.maxSpeed
    local brake = math.max(0, left) * cfg.brakeRate
    if blocked or left <= 0 then
        pilot.warp = nil
        return false
    end
    local cap = GravityWellSystem:driveLimitAt(pos)
    warp.mult = math.min(cap, math.max(warp.mult + 12 * dt, warp.mult * math.exp(cfg.rampRate * dt)))
    local speed = math.min(top * warp.mult, brake)
    if speed <= top then
        -- Slowed to its own speed: out of warp, flying on
        pilot.warp = nil
        local v = pilot.velocity
        v.x, v.y, v.z = dx / dist * top, dy / dist * top, dz / dist * top
        return false
    end

    -- Round the bodies in the way (NpcFlight), never past the turn in one step
    local flight = system.flight
    flight:glide(record.entity.id, body, goal.x, goal.y, goal.z, speed, math.min(speed * dt, left),
        pilot.stats.turnRate, dt)
    local v = pilot.velocity
    v.x, v.y, v.z = flight:getVelX(), flight:getVelY(), flight:getVelZ()
    local transform = record.entity:get(PhysicsComponents.Transform)
    if transform then transform:setPos(body:getPos()) end
    return true
end

return NpcWarp
