local Factions = require("Modules.NPC.Factions")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local PhysicsComponents = require("Modules.Physics.Components")
local CombatStatusHelper = require("Modules.Constructs.Systems.CombatStatusHelper")
local StateMachine = require("Shared.Helpers.StateMachine")

--- NPC travel drive lifecycle:
---
---   idle -----> charging -----> active -----> idle
---     |            |  ^           |
---     |--blocked-->|  |           '--idle (interdicted / arrived / handoff)
---     |            v  |
---     '--------- blocked ---------> idle
---@enum NpcWarpPhase
local NpcWarpPhase = {
    Idle     = "idle",
    Charging = "charging",
    Blocked  = "blocked",
    Active   = "active",
}

local WARP_TRANSITIONS = {
    [NpcWarpPhase.Idle]     = { [NpcWarpPhase.Charging] = true, [NpcWarpPhase.Blocked] = true },
    [NpcWarpPhase.Charging] = { [NpcWarpPhase.Active] = true, [NpcWarpPhase.Blocked] = true, [NpcWarpPhase.Idle] = true },
    [NpcWarpPhase.Blocked]  = { [NpcWarpPhase.Charging] = true, [NpcWarpPhase.Idle] = true },
    [NpcWarpPhase.Active]   = { [NpcWarpPhase.Idle] = true },
}

--- The travel drive as the NPCs fly it. A leg longer than
--- `Config.game.npc.warp.minDistance` is warped, like the player warps:
---   charging  the drive charges (Config.game.travelDrive.chargeRequired,
---             longer deep in a gravity well) while the ship flies on at
---             its own speed; an armed hostile close by while it is deep
---             in a well (gravityWells.interdiction) stops the charge
---   blocked   interdicted while charging; charge is held at zero until clear
---   active    the speed runs up to the cap of the zone it is in
---             (travelDrive.maxSpeedByZone, times the ship's own top
---             speed), round the bodies in the way (Avoidance), and
---             brakes so as to come out `dropOut` short of the goal
--- An armed hostile close by in a well pulls it out of warp too. Out of
--- warp, NpcSystem's sublight steering flies it the rest of the way.
---@class (exact) NpcWarpState
---@field fsm StateMachine
---@field charge number seconds charged
---@field mult number the drive's multiple of the ship's top speed
---@field scan number seconds to the next interdiction check

---@class (exact) NpcWarpConfig
---@field minDistance number
---@field dropOut number
---@field brakeRate number
---@field rampRate number

---@class (exact) NpcWarp
---@field State { Idle: NpcWarpPhase, Charging: NpcWarpPhase, Blocked: NpcWarpPhase, Active: NpcWarpPhase }
---@field getState fun(record: NpcRecord): string
---@field isActive fun(record: NpcRecord): boolean
---@field stop fun(record: NpcRecord)
---@field step fun(system: NpcSystem, record: NpcRecord, dt: number): boolean
local NpcWarp = {}

NpcWarp.State = NpcWarpPhase

---@param x number
---@param y number
---@param z number
---@return number
local function length(x, y, z) return math.sqrt(x * x + y * y + z * z) end

---@return NpcWarpState
local function createWarpState()
    ---@type NpcWarpState
    local warp
    local fsm = StateMachine.new("NpcWarp", NpcWarpPhase.Idle, WARP_TRANSITIONS, function(_from, to)
        if to == NpcWarpPhase.Idle then
            warp.charge = 0
            warp.mult = 1
            warp.scan = 0
        elseif to == NpcWarpPhase.Blocked then
            warp.charge = 0
        end
    end)
    warp = {
        fsm = fsm,
        charge = 0,
        mult = 1,
        scan = 0,
    }
    return warp
end

--- Transition the pilot's warp state machine back to `idle` (running the single
--- transition reset hook when leaving a non-idle phase).
---@param pilot PilotComponent|nil
---@param why string|nil
local function resetWarp(pilot, why)
    local warp = pilot and pilot.warp
    if warp then
        warp.fsm:to(NpcWarpPhase.Idle, why)
    end
end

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

--- Current warp phase (`idle`, `charging`, `blocked`, or `active`).
---@param record NpcRecord
---@return string
function NpcWarp.getState(record)
    local warp = record.pilot and record.pilot.warp
    return warp and warp.fsm:get() or NpcWarpPhase.Idle
end

--- Whether the ship is at warp now.
---@param record NpcRecord
---@return boolean
function NpcWarp.isActive(record)
    local warp = record.pilot and record.pilot.warp
    return warp ~= nil and warp.fsm:is(NpcWarpPhase.Active)
end

--- Out of warp (and the charge lost): docking, a new job, a fight.
---@param record NpcRecord
function NpcWarp.stop(record)
    resetWarp(record.pilot, "stopped")
end

--- One step of the drive toward the pilot's goal. True when it moved the
--- ship itself (at warp); false leaves the step to the sublight steering
--- (while it charges, or for a leg too short to warp).
---@param system NpcSystem
---@param record NpcRecord
---@param dt number
---@return boolean moved
function NpcWarp.step(system, record, dt)
    local cfg = Config.game.npc.warp
    if not cfg then return false end
    local pilot, body = record.pilot, record.body
    local goal = pilot.goal
    if record.convoy then
        resetWarp(pilot, "convoy")
        return false
    end
    -- A guard keeps its slot beside its charge at warp: in its wake
    local charge = record.isGuard and record.charge
    if charge and system:isAlive(charge) and NpcWarp.isActive(charge) then
        resetWarp(pilot, "guard wake")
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
        resetWarp(pilot, "no goal")
        return false
    end
    local pos = body:getPos()
    local dx, dy, dz = goal.x - pos.x, goal.y - pos.y, goal.z - pos.z
    local dist = length(dx, dy, dz)
    local left = dist - goal.range - cfg.dropOut

    local warp = pilot.warp
    if not warp or warp.fsm:is(NpcWarpPhase.Idle) then
        if left < cfg.minDistance then return false end
        if not warp then
            warp = createWarpState()
            pilot.warp = warp
        end
    end

    warp.scan = warp.scan - dt
    ---@type boolean
    local blocked
    if warp.scan <= 0 then
        warp.scan = 0.25
        blocked = interdicted(system, record, pos)
    else
        blocked = warp.fsm:is(NpcWarpPhase.Blocked)
    end

    if not warp.fsm:is(NpcWarpPhase.Active) then
        if left < cfg.minDistance * 0.5 then
            resetWarp(pilot, "too close")
            return false
        end
        if blocked then
            warp.fsm:to(NpcWarpPhase.Blocked, "interdicted")
        else
            warp.fsm:to(NpcWarpPhase.Charging, "charging")
            warp.charge = warp.charge + dt
            if warp.charge >= GravityWellSystem:chargeTimeAt(pos) then
                warp.fsm:to(NpcWarpPhase.Active, "charged")
            end
        end
        return false
    end

    -- At warp: out of it when held, or when there is no way left to go
    local top = pilot.stats.maxSpeed
    local brake = math.max(0, left) * cfg.brakeRate
    if blocked or left <= 0 then
        resetWarp(pilot, blocked and "interdicted" or "arrived")
        return false
    end
    local cap = GravityWellSystem:driveLimitAt(pos)
    warp.mult = math.min(cap, math.max(warp.mult + 12 * dt, warp.mult * math.exp(cfg.rampRate * dt)))
    local speed = math.min(top * warp.mult, brake)
    if speed <= top then
        -- Slowed to its own speed: out of warp, flying on
        resetWarp(pilot, "sublight handoff")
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
