local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

--- StationMotionSystem — animates every station's moving parts (`StationPart`:
--- spinning habitat rings, rotating radar dishes) about its parent station's
--- local axes in closed form. Respects pause, skips far stations once placed,
--- and cleans up orphans when a station is destroyed.
---@class (exact) StationMotionSystem
---@field simTime number
---@field subscribed boolean
local StationMotionSystem = {
    simTime = 0,
    subscribed = false,
}

local TAU = 2 * math.pi
local SEEN_DIST_SQ = 120 * 120 -- ~120 GU (~1,200 km)
local SPIN_DOWN_S = 45
---@type table<Entity, { [1]: number, [2]: number, [3]: number, [4]: number, [5]: boolean }>
local placedFrom = setmetatable({}, { __mode = "k" })
---@type table<Entity, number>
local lostAtByStation = setmetatable({}, { __mode = "k" })

---A part's angle about its axis at `t`: turning at its rate, or, since `lostAt`
---(its station's death), slowing evenly to a stop over `SPIN_DOWN_S`.
---@param sign number
---@param rate number
---@param phase number
---@param t number
---@param lostAt number|nil
---@return number
local function angleOf(sign, rate, phase, t, lostAt)
    if not lostAt or t <= lostAt then
        return (sign * rate * t + phase) % TAU
    end
    local dt = math.min(t - lostAt, SPIN_DOWN_S)
    return (sign * rate * (lostAt + dt - dt * dt / (2 * SPIN_DOWN_S)) + phase) % TAU
end

--- Ensure the system is subscribed to `Event.PreRender` (idempotent).
function StationMotionSystem:init()
    if self.subscribed then return end
    self.subscribed = true
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---@param e EventData
function StationMotionSystem:onPreRender(e)
    local dt = e and e:deltaTime() or 0
    if not (GameState and GameState.paused) then
        self.simTime = (self.simTime + math.min(0.1, math.max(0, dt))) % 36000
    end
    self:update()
end

--- Place every moving station part; destroy orphans whose parent station is gone.
function StationMotionSystem:update()
    local t = self.simTime
    -- Runs every frame from PreRender, also before a camera is active.
    local eye = CameraManager:findEye()
    ---@type Entity[]|nil
    local orphans

    for entity, part in Registry:iterEntities(Constructs.StationPart) do
        local station = part.station
        if not (station and station:isValid()) then
            orphans = orphans or {}
            orphans[#orphans + 1] = entity
        else
            local stationRb = station:get(Physics.RigidBody)
            local parent = stationRb and stationRb:getRigidBody()
            local own = entity:get(Physics.RigidBody)
            local rb = own and own:getRigidBody()
            if parent and rb then
                local p, s = parent:getPos(), parent:getScale()
                local last = placedFrom[entity]
                local health = station:get(Constructs.Health)
                local lostAt = lostAtByStation[station]
                if not lostAt and health and health:isDestroyed() then
                    lostAt = t
                    lostAtByStation[station] = lostAt
                end
                local near = true
                if eye then
                    local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
                    near = (dx * dx + dy * dy + dz * dz) < SEEN_DIST_SQ
                end
                local still = lostAt ~= nil and t >= lostAt + SPIN_DOWN_S
                if last and still and last[5] then near = false end
                if near or not last or last[1] ~= p.x or last[2] ~= p.y or last[3] ~= p.z or last[4] ~= s
                    or (still and not last[5]) then
                    local rot = parent:getRot()
                    local piv = part.pivot
                    local at = rot:mulV(Vec3f(piv.x * s, piv.y * s, piv.z * s))
                    rb:setPos(Position(p.x + at.x, p.y + at.y, p.z + at.z))
                    rb:setScale(s)
                    local angle = angleOf(part.sign, part.rate, part.phase, t, lostAt)
                    rb:setRot(rot * Quat.FromAxisAngle(part.axis, angle))
                    if not last then
                        placedFrom[entity] = { p.x, p.y, p.z, s, still }
                    else
                        last[1], last[2], last[3], last[4], last[5] = p.x, p.y, p.z, s, still
                    end
                end
            end
        end
    end

    if orphans then
        for _, entity in ipairs(orphans) do
            if entity:isValid() then Registry:destroyEntity(entity) end
        end
    end
end

return StationMotionSystem
