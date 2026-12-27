local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Docking = require("Modules.Docking.Components")
local Construction = require("Modules.Construction.Components")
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
--- at most `MAX_DRONES` bodies; none is placed when no station is near. While the station moves cargo to
--- or from a ship at a large berth (`DockingSystem:startTransfer`), `BERTH_DRONES` of its drones fly
--- between its nearest bay and the ship's side instead, carrying a crate each way the cargo goes.
--- At a station being built (`ConstructionSite`) its builders carry crates from its depot, or its bays
--- without one, to points on its hull and come back empty; none fly while no drone builds there. A
--- construction ship hired for it (`Contractors`) sends its own drones the same way, and one hired for
--- a station's extension sends them from where it is.
---@class StationDroneSystem
---@overload fun(): StationDroneSystem
local StationDroneSystem = Class("StationDroneSystem", function(self)
    self.drones = {}     -- Entity[]: the pool, in use first
    self.materials = {}  -- Material[]: what each pooled drone is drawn in
    self.crates = {}     -- boolean[]: whether each pooled drone carries a crate
    self.stations = {}   -- the stations served: { entity, first, count, routes }
    self.untilPick = 0
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- Stations nearer the camera than this have drones (metres); how many bodies in all, and per station.
local NEAR_M, MAX_DRONES, PER_STATION = 6000, 32, 16
-- A drone's half-length (metres), speed (m/s), and its wait in a bay (seconds).
local HALF_M, SPEED_M, WAIT_S = 3, 45, 6
-- The builders' routes at a site (from its bays, and from a hired ship), and how much larger than a bay drone a
-- builder is.
local BUILD_ROUTES, BUILDER_SCALE = 8, 3
-- Seconds between choices of the stations served.
local PICK_S = 0.5
-- Drones a ship at a berth gets while cargo moves, how far off its axis they meet its side (a share of
-- its radius), and how much larger than a bay drone they are: a big ship's cargo comes in pods.
local BERTH_DRONES, SIDE_SHARE, CARGO_SCALE = 6, 0.18, 4

-- A hired ship's routes are laid again once it has moved this far (metres); they begin this share of its
-- radius inside its near side, as those from a depot do.
local SHIP_MOVED_M, INSIDE = 30, 0.4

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

local crateMesh
---A drone carrying a crate slung under it, made once.
local function crateMeshOf()
    if crateMesh then return crateMesh end
    local b = HullBuilder()
    b:tagged(b.Tag.Body, function()
        b:panel({ 0, 0, -1.0, 0.35, 0.22, 0 }, { 0, 0, 0.8, 0.45, 0.28, 0 })
        b:panel({ 0, -0.5, -0.75, 0.5, 0.3, 0 }, { 0, -0.5, 0.65, 0.5, 0.3, 0 })
    end)
    b:panel({ -0.9, 0, -0.1, 0, 0.05, 0.12 }, { 0.9, 0, -0.1, 0, 0.05, 0.12 })
    b:tagged(b.Tag.Light + HullBuilder.Light.Steady, function()
        b:panel({ 0, 0, 0.8, 0.18, 0.12, 0 }, { 0, 0, 0.95, 0.14, 0.1, 0 })
    end)
    crateMesh = b:finish(1, true)
    GenUtil.ComputeAO(crateMesh, 0.3)
    HullMaterials.scaleAlbedo(crateMesh, 0.15)
    return crateMesh
end

---A route from one point to another (each `{ theta, rho, h }` in the station's radii), swinging out to
---`out` from the axis on the way, with its length.
local function routeOf(from, to, out)
    local turn = (to.theta - from.theta + math.pi) % (2 * math.pi) - math.pi
    local route = { from = from, to = to, turn = turn, out = out }
    local length, px, py, pz = 0, nil, nil, nil
    for k = 0, 16 do
        local x, y, z = StationDroneSystem.along(route, k / 16)
        if px then length = length + math.sqrt((x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2) end
        px, py, pz = x, y, z
    end
    route.length = length
    return route
end

---The station's bays: each port's approach point, in the station's radii (angle round its axis,
---distance from it, height along it), and the farthest of them from the axis. The large berths,
---outside the hull, are not bays.
local function baysOf(ports)
    local bays, reach = {}, 0
    for _, port in ipairs(ports) do
        if not port.berth then
            local a = port.approachRadii
            local rho = math.sqrt(a.right * a.right + a.up * a.up)
            bays[#bays + 1] = { theta = math.atan2(a.up, a.right), rho = rho, h = a.forward }
            reach = math.max(reach, rho)
        end
    end
    return bays, reach
end

---The station's routes: pairs of its bays, in turn round its ports, each an arc that swings out past
---the farthest bay.
local function routesOf(ports)
    local bays, reach = baysOf(ports)
    local routes = {}
    if #bays < 2 then return routes end
    for i = 1, #bays do
        routes[#routes + 1] = routeOf(bays[i], bays[i % #bays + 1], reach * 1.12)
    end
    return routes
end

---The cargo routes of the station's large berths whose ship's cargo is moving now: from the bay
---nearest the berth to the ship's side, with whether the cargo goes into the ship (`loading`).
---@return { route: table, loading: boolean }[]
local function cargoRoutesOf(station, ports, radius, now)
    local list = {}
    local bays = nil
    for _, port in ipairs(ports:getPorts()) do
        local ship = port.berth and port.occupant and Registry:alive(port.occupant)
        local docking = ship and ship:get(Docking.Docking)
        if docking and docking:getStation() == station.id and docking:getPhase() == Enums.DockingPhase.Docked
            and (docking.transferUntil or 0) > now and docking.radiusM then
            bays = bays or baysOf(ports:getPorts())
            local up = port.offsetRadii.up
            local sign = up >= 0 and 1 or -1
            local nearest, best = nil, -math.huge
            for _, bay in ipairs(bays) do
                local height = math.sin(bay.theta) * bay.rho * sign
                if height > best then nearest, best = bay, height end
            end
            if nearest then
                local unit = ScaleConfig:toGameUnits(1, "starSystem") / radius
                local shipM = docking.radiusM
                local centre = math.abs(up) + (require("Modules.Docking.Systems.DockingSystem").berthGapM
                    + math.min(shipM, port.berth.lengthM / 2)) * unit
                local side = { theta = sign * math.pi / 2, rho = centre, h = SIDE_SHARE * shipM * unit }
                list[#list + 1] = { route = routeOf(nearest, side, math.max(nearest.rho, centre) * 1.02),
                    loading = docking.loading == true }
            end
        end
    end
    return list
end

---The `i`th of the points on a hull's bulk that builders fly to.
---@param i integer
---@return table
local function hullPoint(i)
    local u = (i * 0.618034) % 1
    return { theta = i * 2.39996, rho = 0.25 + 0.25 * u, h = 1.2 * ((i * 0.754878) % 1) - 0.6 }
end

---The builders' routes at a site: from each bay to a point on the hull's bulk, a different one each.
---@param ports DockingPort[]
---@return table[]
local function buildRoutesOf(ports)
    local bays, reach = baysOf(ports)
    local routes = {}
    for i = 1, #bays > 0 and BUILD_ROUTES or 0 do
        routes[i] = routeOf(bays[(i - 1) % #bays + 1], hullPoint(i), reach * 1.05)
    end
    return routes
end

---The builders' routes to points on a station's hull from another hull near it.
---@param station Entity
---@param ports DockingPort[] The station's
---@param rigid RigidBodyComponent The other hull
---@return table[]
local function routesFrom(station, ports, rigid)
    local body, at = station:get(Physics.RigidBody):getRigidBody(), rigid:getRigidBody():getPos()
    local pos, rot, radius = body:getPos(), body:getRot(), body:getBoundingRadius()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    local dx, dy, dz = at.x - pos.x, at.y - pos.y, at.z - pos.z
    local far = math.sqrt(dx * dx + dy * dy + dz * dz)
    local k = math.max(0, 1 - INSIDE * rigid:getRadius() / math.max(far, 1e-9)) / radius
    local x = (dx * right.x + dy * right.y + dz * right.z) * k
    local y = (dx * up.x + dy * up.y + dz * up.z) * k
    local from = { theta = math.atan2(y, x), rho = math.sqrt(x * x + y * y),
        h = (dx * forward.x + dy * forward.y + dz * forward.z) * k }
    local _, reach = baysOf(ports)
    local routes = {}
    for i = 1, BUILD_ROUTES do routes[i] = routeOf(from, hullPoint(i), reach * 1.05) end
    return routes
end

---The builders' routes at a site: from its depot, where the goods lie, or from its own bays without one.
---@param site Entity
---@param ports DockingPort[]
---@param depot Entity|nil
---@return table[]
local function siteRoutesOf(site, ports, depot)
    local rigid = depot and depot:get(Physics.RigidBody)
    if rigid and rigid:getRigidBody() then return routesFrom(site, ports, rigid) end
    return buildRoutesOf(ports)
end

---The builders a hired ship at work at a station or site has out now, and their routes from it to points on the
---hull; nil with none.
---@param station Entity
---@param ports DockingPort[]
---@param old table|nil What it returned last time
---@return { count: integer, routes: table[], from: RigidBodyComponent, at: Position }|nil
local function shipCrewOf(station, ports, old)
    local Contractors = require("Modules.Construction.Managers.Contractors")
    local ship, contract = Contractors.at(station)
    local order = contract and Contractors.projectOf(contract)
    local work = order and Contractors.workOf(order)
    local site = work and work:get(Construction.ConstructionSite)
    -- They fetch the goods from the site's depot, where the ship docks, or fly from the ship itself.
    local depot = site and site.depotId and Registry:alive(site.depotId)
    local rigid = ship and (depot or ship):get(Physics.RigidBody)
    local hull = rigid and rigid:getRigidBody()
    local count = site and math.min(Contractors.dronesOf(ship), site.drones) or 0
    if count == 0 or not hull then return nil end
    local at = hull:getPos()
    if old and old.from == rigid and old.at:distance(at) < ScaleConfig:toGameUnits(SHIP_MOVED_M, "starSystem") then
        old.count = count
        return old
    end
    return { count = count, routes = routesFrom(station, ports, rigid), from = rigid,
        at = Position(at.x, at.y, at.z) }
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

---A point of a station (`a`, `b`, `c` of its radii to its right, up and forward) in the world.
local function inWorld(pos, right, up, forward, radius, a, b, c)
    return pos.x + (right.x * a + up.x * b + forward.x * c) * radius,
        pos.y + (right.y * a + up.y * b + forward.y * c) * radius,
        pos.z + (right.z * a + up.z * b + forward.z * c) * radius
end

---Where the `k`th drone on a route is at time `t`: its point (station radii), its heading's next point
---and whether it flies back (to the route's start), or nil while it waits at an end.
local function placeOn(route, k, t, radius)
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
    return x, y, z, ax, ay, az, back == true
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
        for _, port in ipairs(ports and ports:getBuiltPorts() or {}) do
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
        local site = f.entity:get(Construction.ConstructionSite)
        if used >= MAX_DRONES then break end
        local depot = site and site.depotId and Registry:alive(site.depotId) or nil
        local ports = f.ports:getBuiltPorts()
        local old
        for _, s in ipairs(self.stations) do
            if s.entity == f.entity and s.building == (site ~= nil) and s.depot == depot then old = s end
        end
        local crew = shipCrewOf(f.entity, ports, old and old.crew)
        local hired = crew and crew.count or 0
        -- Two bodies for each of an owner's own drones that builds there, one for each of a ship's.
        local own = site and math.max(0, site.drones - hired) * 2 or PER_STATION
        local count = math.min(PER_STATION, MAX_DRONES - used, hired + own)
        if count > 0 then
            local body = bodyOf(f.entity)
            kept[#kept + 1] = { entity = f.entity, first = used + 1, count = count,
                routes = old and old.routes or site and siteRoutesOf(f.entity, ports, depot) or routesOf(ports),
                building = site ~= nil, depot = depot, crew = crew,
                cargo = cargoRoutesOf(f.entity, f.ports, body:getBoundingRadius(), SimClock:now()) }
            used = used + count
        end
    end
    self.stations = kept
    return used
end

---A pooled drone, made the first time it is needed, drawn in `material`, with a crate or without.
function StationDroneSystem:drone(i, material, crate)
    local drone = self.drones[i]
    if drone and not drone:isValid() then drone = nil end
    if not drone then
        local rb = RigidBody.CreateBox()
        rb:setKinematic(true)
        rb:setCollidable(false)
        drone = Entity.Create("StationDrone", Physics.RigidBody(rb), Rendering.Render({}), Constructs.StationDrone())
        self.drones[i], self.materials[i], self.crates[i] = drone, nil, nil
    end
    if self.materials[i] ~= material or self.crates[i] ~= crate then
        drone:get(Rendering.Render):setMeshes({ { mesh = crate and crateMeshOf() or meshOf(), material = material } })
        self.materials[i], self.crates[i] = material, crate
    end
    return drone
end

---Destroys the pool of drones: the game ends.
function StationDroneSystem:clear()
    for _, drone in ipairs(self.drones) do
        if drone:isValid() then Registry:destroyEntity(drone) end
    end
    self.drones, self.materials, self.crates, self.stations = {}, {}, {}, {}
    self.untilPick = 0
end

function StationDroneSystem:onPreRender(e)
    -- Nobody sees them without a camera.
    if not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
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
        if meshes and (#s.routes > 0 or #s.cargo > 0 or s.crew) then
            local pos, rot, radius = body:getPos(), body:getRot(), body:getBoundingRadius()
            local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
            local scale = ScaleConfig:toGameUnits(HALF_M, "starSystem")
            -- The first drones are a hired ship's, the next serve the berths' cargo, the rest fly between bays.
            local crewDrones = math.min(s.count, s.crew and s.crew.count or 0)
            local cargoDrones = math.min(s.count, crewDrones + #s.cargo * BERTH_DRONES)
            for k = 1, s.count do
                local x, y, z, ax, ay, az, back, crate
                local size = scale
                if k <= crewDrones then
                    x, y, z, ax, ay, az, back = placeOn(s.crew.routes[(k - 1) % #s.crew.routes + 1], k, t, radius)
                    size, crate = scale * BUILDER_SCALE, not back
                elseif k <= cargoDrones then
                    size = scale * CARGO_SCALE
                    local c = s.cargo[(k - 1) % #s.cargo + 1]
                    x, y, z, ax, ay, az, back = placeOn(c.route, k, t, radius)
                    -- A crate out to the ship while it loads, back from it while it unloads.
                    crate = c.loading ~= (back == true)
                elseif #s.routes > 0 then
                    x, y, z, ax, ay, az, back = placeOn(s.routes[(k - 1) % #s.routes + 1], k, t, radius)
                    if s.building then size, crate = scale * BUILDER_SCALE, not back end
                end
                local drone = self:drone(s.first + k - 1, meshes[1].material, crate == true)
                local render = drone:get(Rendering.Render)
                if x then
                    local wx, wy, wz = inWorld(pos, right, up, forward, radius, x, y, z)
                    local hx, hy, hz = inWorld(pos, right, up, forward, radius, ax, ay, az)
                    local rb = bodyOf(drone)
                    rb:setPos(Position(wx, wy, wz))
                    rb:setScale(size)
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
