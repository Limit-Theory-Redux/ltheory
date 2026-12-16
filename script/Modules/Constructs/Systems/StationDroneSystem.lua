local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Docking = require("Modules.Docking.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SimClock = require("Shared.Helpers.SimClock")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullMaterials = require("Shared.Helpers.HullMaterials")
local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")

--- StationDroneSystem — small logistics drones fly between a station's docking bays, near the camera
--- only. Drawn only: no physics, no AI. Each flies from one bay to another and back, along an arc round
--- the station's axis that swings out past its piers' ends (where nothing of the station stands), waits
--- in each bay (out of sight), all in closed form from the sim clock, so a drone is where it should be
--- whenever it is drawn. The stations within `NEAR_M` of the camera, the nearest first, share a pool of
--- at most `MAX_DRONES` bodies; none is placed when no station is near.
---@class StationDroneSystem
---@overload fun(): StationDroneSystem
local StationDroneSystem = Class("StationDroneSystem", function(self)
    self.drones = {}     -- Entity[]: the pool, in use first
    self.materials = {}  -- Material[]: what each pooled drone is drawn in
    self.stations = {}   -- the stations served: { entity, first, count, routes }
    self.untilPick = 0
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- Stations nearer the camera than this have drones (metres); how many bodies in all, and per station.
local NEAR_M, MAX_DRONES, PER_STATION = 6000, 32, 16
-- A drone's half-length (metres), speed (m/s), and its wait in a bay (seconds).
local HALF_M, SPEED_M, WAIT_S = 3, 45, 6
-- Seconds between choices of the stations served.
local PICK_S = 0.5

local droneMesh
---A drone's mesh, made once: a body, a sensor bar, and a light at its back (the hull's glow).
local function meshOf()
    if droneMesh then return droneMesh end
    local b = HullBuilder()
    b:tagged(b.Tag.Body, function()
        b:panel({ 0, 0, -1.0, 0.35, 0.22, 0 }, { 0, 0, 0.8, 0.45, 0.28, 0 })
    end)
    b:panel({ -0.9, 0, -0.1, 0, 0.05, 0.12 }, { 0.9, 0, -0.1, 0, 0.05, 0.12 })
    b:tagged(b.Tag.Light + HullBuilder.Light.Steady, function()
        b:panel({ 0, 0, 0.8, 0.18, 0.12, 0 }, { 0, 0, 0.95, 0.14, 0.1, 0 })
    end)
    droneMesh = b:finish(1, true)
    GenUtil.ComputeAO(droneMesh, 0.3)
    HullMaterials.scaleAlbedo(droneMesh, 0.15)
    return droneMesh
end

---The station's routes: pairs of its bays (in turn, round its ports), each with the shape of its arc
---in the station's radii: the bays' angle (round the axis), distance from it and height along it, how
---far the arc swings out, and its length. The large berths, outside the hull, are not bays.
local function routesOf(ports)
    local bays, reach = {}, 0
    for _, port in ipairs(ports) do
        if not port.berth then
            local a = port.approachRadii
            local rho = math.sqrt(a.right * a.right + a.up * a.up)
            bays[#bays + 1] = { theta = math.atan2(a.up, a.right), rho = rho, h = a.forward }
            reach = math.max(reach, rho)
        end
    end
    local routes = {}
    if #bays < 2 then return routes end
    for i = 1, #bays do
        local from, to = bays[i], bays[i % #bays + 1]
        local turn = (to.theta - from.theta + math.pi) % (2 * math.pi) - math.pi
        local route = { from = from, to = to, turn = turn, out = reach * 1.12 }
        -- Its length (radii), from a few points along it
        local length, px, py, pz = 0, nil, nil, nil
        for k = 0, 16 do
            local x, y, z = StationDroneSystem.along(route, k / 16)
            if px then length = length + math.sqrt((x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2) end
            px, py, pz = x, y, z
        end
        route.length = length
        routes[#routes + 1] = route
    end
    return routes
end

---A point on a route at `s` (0 its first bay, 1 its second), in the station's radii (right, up, forward).
---@return number, number, number
function StationDroneSystem.along(route, s)
    local from, to = route.from, route.to
    local theta = from.theta + route.turn * s
    local rho = from.rho + (to.rho - from.rho) * s
    rho = rho + (route.out - rho) * math.sin(math.pi * s) ^ 0.6
    local h = from.h + (to.h - from.h) * s
    return math.cos(theta) * rho, math.sin(theta) * rho, h
end

---Where a station's `k`th drone is at time `t`: its point (station radii) and its heading's next point,
---or nil while it waits in a bay.
local function placeOf(routes, k, t, radius)
    local route = routes[(k - 1) % #routes + 1]
    local travel = route.length * radius / ScaleConfig:toGameUnits(SPEED_M, "starSystem")
    local cycle = 2 * (travel + WAIT_S)
    -- Each drone a different share of the way round its cycle
    local u = (t + cycle * ((k * 0.618034) % 1)) % cycle
    local s, back
    if u < WAIT_S then return nil end
    if u < WAIT_S + travel then
        s = (u - WAIT_S) / travel
    elseif u < 2 * WAIT_S + travel then
        return nil
    else
        s, back = 1 - (u - 2 * WAIT_S - travel) / travel, true
    end
    s = s * s * (3 - 2 * s)
    local ahead = math.max(0, math.min(1, s + (back and -0.01 or 0.01)))
    local x, y, z = StationDroneSystem.along(route, s)
    local ax, ay, az = StationDroneSystem.along(route, ahead)
    if ahead == s then ax, ay, az = x + (back and 1 or -1) * 1e-3, y, z end
    return x, y, z, ax, ay, az
end

local function bodyOf(entity)
    local rb = entity and entity:get(Physics.RigidBody)
    return rb and rb:getRigidBody()
end

---Chooses the stations served: within `NEAR_M` of the camera, the nearest first, while bodies last.
function StationDroneSystem:pick(eye)
    local near = ScaleConfig:toGameUnits(NEAR_M, "starSystem")
    local found = {}
    for station in Registry:view(Constructs.SpaceStation) do
        local body = bodyOf(station)
        local ports = station:get(Docking.DockingPorts)
        local bays = 0
        for _, port in ipairs(ports and ports:getPorts() or {}) do
            if not port.berth then bays = bays + 1 end
        end
        if body and bays >= 2 then
            local p = body:getPos()
            local d = math.sqrt((p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2) - body:getBoundingRadius()
            if d < near then found[#found + 1] = { entity = station, d = d, ports = ports } end
        end
    end
    table.sort(found, function(a, b) return a.d < b.d end)
    local kept, used = {}, 0
    for _, f in ipairs(found) do
        local count = math.min(PER_STATION, MAX_DRONES - used)
        if count <= 0 then break end
        local old
        for _, s in ipairs(self.stations) do if s.entity == f.entity then old = s end end
        kept[#kept + 1] = { entity = f.entity, first = used + 1, count = count,
            routes = old and old.routes or routesOf(f.ports:getPorts()) }
        used = used + count
    end
    self.stations = kept
    return used
end

---A pooled drone, made the first time it is needed.
function StationDroneSystem:drone(i, material)
    local drone = self.drones[i]
    if drone and not drone:isValid() then drone = nil end
    if not drone then
        local rb = RigidBody.CreateBox()
        rb:setKinematic(true)
        rb:setCollidable(false)
        drone = Entity.Create("StationDrone", Physics.RigidBody(rb), Rendering.Render({}), Constructs.StationDrone())
        self.drones[i], self.materials[i] = drone, nil
    end
    if self.materials[i] ~= material then
        drone:get(Rendering.Render):setMeshes({ { mesh = meshOf(), material = material } })
        self.materials[i] = material
    end
    return drone
end

---Destroys the pool of drones: the game ends.
function StationDroneSystem:clear()
    for _, drone in ipairs(self.drones) do
        if drone:isValid() then Registry:destroyEntity(drone) end
    end
    self.drones, self.materials, self.stations = {}, {}, {}
    self.untilPick = 0
end

function StationDroneSystem:onPreRender(e)
    local eye = CameraManager:getEye()
    if not eye then return end
    self.untilPick = self.untilPick - e:deltaTime()
    if self.untilPick <= 0 then
        self.untilPick = PICK_S
        self:pick(eye)
    end
    local t = SimClock:now()
    local used = 0
    for _, s in ipairs(self.stations) do
        local body = bodyOf(s.entity)
        local meshes = body and s.entity:isValid() and s.entity:get(Rendering.Render):getMeshes()
        if meshes and #s.routes > 0 then
            local pos, rot, radius = body:getPos(), body:getRot(), body:getBoundingRadius()
            local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
            local scale = ScaleConfig:toGameUnits(HALF_M, "starSystem")
            for k = 1, s.count do
                local drone = self:drone(s.first + k - 1, meshes[1].material)
                local x, y, z, ax, ay, az = placeOf(s.routes, k, t, radius)
                local render = drone:get(Rendering.Render)
                if x then
                    local function world(a, b, c)
                        return pos.x + (right.x * a + up.x * b + forward.x * c) * radius,
                            pos.y + (right.y * a + up.y * b + forward.y * c) * radius,
                            pos.z + (right.z * a + up.z * b + forward.z * c) * radius
                    end
                    local wx, wy, wz = world(x, y, z)
                    local hx, hy, hz = world(ax, ay, az)
                    local rb = bodyOf(drone)
                    rb:setPos(Position(wx, wy, wz))
                    rb:setScale(scale)
                    local lx, ly, lz = hx - wx, hy - wy, hz - wz
                    local l = math.sqrt(lx * lx + ly * ly + lz * lz)
                    if l > 0 then rb:setRot(Quat.FromLookUp(Vec3f(lx / l, ly / l, lz / l), forward)) end
                    render:setVisible(true)
                else
                    render:setVisible(false)
                end
                used = s.first + k - 1
            end
        end
    end
    for i = used + 1, #self.drones do
        local drone = self.drones[i]
        if drone and drone:isValid() then drone:get(Rendering.Render):setVisible(false) end
    end
end

return StationDroneSystem()
