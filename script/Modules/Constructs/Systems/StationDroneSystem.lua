local Entity = require("Core.ECS.Entity")
local Registry = require("Core.ECS.Registry")
local Core = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")

--- StationDroneSystem — pooled ambient utility drones that fly smooth closed-form
--- logistics lanes around nearby stations (`SpaceStationEntity`). Purely visual
--- (no physics, no AI, zero heap churn per frame).
---@class (exact) StationDroneSystem
---@field drones Entity[]
---@field stations { entity: Entity, first: integer, count: integer }[]
---@field untilPick number
---@field simTime number
---@field subscribed boolean
local StationDroneSystem = {
    drones = {},
    stations = {},
    untilPick = 0,
    simTime = 0,
    subscribed = false,
}

local TAU = 2 * math.pi
local NEAR_DIST = 18.0      -- GU (~180 km): stations closer than this get ambient drones
local MAX_DRONES = 24       -- global pool cap
local PER_STATION = 8       -- drones per nearby station
local PICK_INTERVAL = 0.75  -- seconds between station-pool refreshes

local cachedMeshes = nil
local function getDroneMeshes()
    if cachedMeshes then return cachedMeshes end
    local body = MeshBuilder.new()
    local glow = MeshBuilder.new()
    -- Compact industrial tug drone (nose along +Z)
    body:addBeveledBox({ 0, 0, 0 }, { 0.42, 0.24, 0.95 }, 0.08, { ao = 0.86 })
    body:addBox({ 0.72, 0, -0.10 }, { 0.34, 0.07, 0.32 }, { ao = 0.76, mirror = true })
    glow:addBox({ 0, 0, -1.02 }, { 0.22, 0.14, 0.12 })
    glow:addBox({ 0.95, 0, -0.10 }, { 0.08, 0.08, 0.14 }, { mirror = true })
    cachedMeshes = MeshBuilder.assemble({
        { mesh = body, material = MeshBuilder.trimMaterial("03") },
        { mesh = glow, material = MeshBuilder.emissiveMaterial(0.35, 0.88, 1.0) },
    })
    return cachedMeshes
end

function StationDroneSystem:init()
    if self.subscribed then return end
    self.subscribed = true
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

function StationDroneSystem:clear()
    for _, drone in ipairs(self.drones) do
        if drone and drone:isValid() then Registry:destroyEntity(drone) end
    end
    self.drones = {}
    self.stations = {}
    self.untilPick = 0
end

---@param idx integer
---@return Entity
function StationDroneSystem:getDrone(idx)
    local drone = self.drones[idx]
    if drone and drone:isValid() then return drone end
    local rb = RigidBody.CreateBox()
    rb:setKinematic(true)
    rb:setCollidable(false)
    local rbCmp = Physics.RigidBody()
    rbCmp:setRigidBody(rb)
    drone = Entity.Create(
        "StationDrone",
        Physics.Transform(),
        rbCmp,
        Rendering.Render(getDroneMeshes()),
        Constructs.StationDrone()
    )
    self.drones[idx] = drone
    return drone
end

---@param eye Position
---@return integer
function StationDroneSystem:pickStations(eye)
    ---@type { entity: Entity, dist: number }[]
    local found = {}
    for entity in Registry:iterEntities(Physics.RigidBody) do
        local nameCmp = entity:get(Core.Name)
        if nameCmp and nameCmp:getName() == "SpaceStationEntity" then
            local rbCmp = entity:get(Physics.RigidBody)
            local rb = rbCmp and rbCmp:getRigidBody()
            if rb then
                local p = rb:getPos()
                local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                if d < NEAR_DIST then
                    found[#found + 1] = { entity = entity, dist = d }
                end
            end
        end
    end
    table.sort(found, function(a, b) return a.dist < b.dist end)
    ---@type { entity: Entity, first: integer, count: integer }[]
    local kept = {}
    local used = 0
    for _, f in ipairs(found) do
        local count = math.min(PER_STATION, MAX_DRONES - used)
        if count <= 0 then break end
        kept[#kept + 1] = { entity = f.entity, first = used + 1, count = count }
        used = used + count
    end
    self.stations = kept
    return used
end

---@param e EventData
function StationDroneSystem:onPreRender(e)
    local dt = e and e:deltaTime() or 0
    if not (GameState and GameState.paused) then
        self.simTime = (self.simTime + math.min(0.1, math.max(0, dt))) % 36000
    end

    local eye = CameraManager:findEye()
    if not eye then return end

    self.untilPick = self.untilPick - dt
    if self.untilPick <= 0 then
        self.untilPick = PICK_INTERVAL
        self:pickStations(eye)
    end

    local t = self.simTime
    ---@type integer
    local usedCount = 0

    for _, st in ipairs(self.stations) do
        local ent = st.entity
        if ent and ent:isValid() then
            local rbCmp = ent:get(Physics.RigidBody)
            local parent = rbCmp and rbCmp:getRigidBody()
            if parent then
                local p = parent:getPos()
                local rot = parent:getRot()
                local scale = parent:getScale()
                local droneScale = math.max(0.002, scale * 0.22)

                for k = 1, st.count do
                    local slot = st.first + k - 1
                    if slot > usedCount then usedCount = slot end
                    local drone = self:getDrone(slot)
                    local drb = drone:get(Physics.RigidBody):getRigidBody()
                    local rend = drone:get(Rendering.Render)
                    if rend then rend:setVisible(true) end

                    -- Golden-ratio staggered closed-form elliptical logistics lanes
                    local dir = (k % 2 == 0) and 1 or -1
                    local speed = 0.14 + (k % 3) * 0.045
                    local phase = (k * 0.6180339) * TAU
                    local ang = dir * speed * t + phase
                    local nextAng = ang + dir * 0.03

                    local rad = (10.5 + (k % 4) * 1.45) * scale
                    local elev = (math.sin(ang * 2.0 + k) * 2.2 + ((k % 3) - 1) * 2.0) * scale
                    local nextElev = (math.sin(nextAng * 2.0 + k) * 2.2 + ((k % 3) - 1) * 2.0) * scale

                    local lx, ly, lz = math.cos(ang) * rad, elev, math.sin(ang) * rad
                    local nx, ny, nz = math.cos(nextAng) * rad, nextElev, math.sin(nextAng) * rad

                    local wp = rot:mulV(Vec3f(lx, ly, lz))
                    local fwd = rot:mulV(Vec3f(nx - lx, ny - ly, nz - lz)):normalize()
                    local up = rot:mulV(Vec3f(0, 1, 0)):normalize()

                    drb:setPos(Position(p.x + wp.x, p.y + wp.y, p.z + wp.z))
                    drb:setScale(droneScale)
                    drb:setRot(Quat.FromLook(fwd, up))
                end
            end
        end
    end

    -- Hide unused pooled drones
    for i = usedCount + 1, #self.drones do
        local drone = self.drones[i]
        if drone and drone:isValid() then
            local rend = drone:get(Rendering.Render)
            if rend then rend:setVisible(false) end
        end
    end
end

return StationDroneSystem
