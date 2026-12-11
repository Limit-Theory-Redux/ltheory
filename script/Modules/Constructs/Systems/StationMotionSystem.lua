local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SimClock = require("Shared.Helpers.SimClock")

--- StationMotionSystem — a station's moving parts (`StationPart`: its habitat rings) turn about the
--- station's own axes, at the rate that pulls their gravity at the rim. Closed form from the sim clock
--- (`SimClock`: still while paused, faster with the time scale), so
--- a part is where it should be however long it went unplaced. Near the camera each part is placed
--- every step; farther than `SEEN_M` (a few pixels at most) only when its station moved, and it keeps
--- the angle it had.
---@class StationMotionSystem
local StationMotionSystem = {}

local G = 9.81
local SEEN_M = 200e3
local TAU = 2 * math.pi

-- What each part was last placed from: its station's position and scale ({x, y, z, s}).
local placedFrom = setmetatable({}, { __mode = "k" })

---The rate a part turns at (radians a second): its steady one, else the one that pulls its gravity at
---its rim.
---@param part StationPartComponent
---@param scale number the station's (game units per mesh unit)
---@return number
function StationMotionSystem.rateOf(part, scale)
    if part.rate then return part.rate end
    local rimM = part.radius * scale / ScaleConfig:toGameUnits(1, "starSystem")
    if rimM <= 0 then return 0 end
    return math.sqrt(part.gravity * G / rimM)
end

---Places every moving part; drops those whose station is gone.
function StationMotionSystem:update()
    local t = SimClock:now()
    local eye = CameraManager:getEye()
    local seen = ScaleConfig:toGameUnits(SEEN_M, "starSystem")
    local orphans
    for entity in Registry:view(Constructs.StationPart) do
        local part = entity:get(Constructs.StationPart)
        local station = part.station
        if not (station and station:isValid()) then
            orphans = orphans or {}
            orphans[#orphans + 1] = entity
        end
        local stationRb = station and station:isValid() and station:get(Physics.RigidBody)
        local parent = stationRb and stationRb:getRigidBody()
        local own = entity:get(Physics.RigidBody)
        local rb = own and own:getRigidBody()
        if parent and rb then
            local p, s = parent:getPos(), parent:getScale()
            local last = placedFrom[entity]
            local near = not eye or (p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2 < seen * seen
            if near or not last or last[1] ~= p.x or last[2] ~= p.y or last[3] ~= p.z or last[4] ~= s then
                local rot = parent:getRot()
                local at = rot:mulV(Vec3f(part.pivot.x * s, part.pivot.y * s, part.pivot.z * s))
                rb:setPos(Position(p.x + at.x, p.y + at.y, p.z + at.z))
                rb:setScale(s)
                local angle = (part.sign * StationMotionSystem.rateOf(part, s) * t + part.phase) % TAU
                rb:setRot(rot:mul(Quat.FromAxisAngle(part.axis, angle)))
                if last then
                    last[1], last[2], last[3], last[4] = p.x, p.y, p.z, s
                else
                    placedFrom[entity] = { p.x, p.y, p.z, s }
                end
            end
        end
    end
    for _, entity in ipairs(orphans or {}) do Registry:destroyEntity(entity) end
end

---Destroys every station's moving parts: the game ends.
function StationMotionSystem:clear()
    local all = {}
    for entity in Registry:view(Constructs.StationPart) do all[#all + 1] = entity end
    for _, entity in ipairs(all) do Registry:destroyEntity(entity) end
    placedFrom = setmetatable({}, { __mode = "k" })
end

return StationMotionSystem
