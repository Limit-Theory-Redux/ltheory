local CoreComponents           = require("Modules.Core.Components")
local PhysicsComponents        = require("Modules.Physics.Components")
local SpatialComponents        = require("Modules.Spatial.Components")
local UniverseScaleConfig      = require("Config.Gen.UniverseScaleConfig")
local DrawEx                   = require("UI.DrawEx")
local EntityPosition           = require("Shared.Helpers.EntityPosition")
local ScreenProjection         = require("Shared.Helpers.ScreenProjection")
local RouteOverlayRenderSystem = require("Modules.UI.Systems.RouteOverlayRenderSystem")
local Registry                 = require("Core.ECS.Registry")
local CelestialComponents      = require("Modules.CelestialObjects.Components")
local ConstructsComponents     = require("Modules.Constructs.Components")
local Primitive                = require("Shared.Generation.Meshes.Primitive")
local CameraEntity             = require("Modules.Cameras.Entities").Camera
local CameraManager            = require("Modules.Cameras.Managers.CameraManager")
local CameraDataComponent      = require("Modules.Cameras.Components.CameraDataComponent")
local RenderCoreSystem         = require("Modules.Rendering.Systems.RenderCoreSystem")
local Pipelines                = require("Render.Pipelines")
local ffi                      = require("ffi")

--- What the map draws, per kind marker. Asteroids only matter up close: their scale is small,
--- so they cluster into a dot at system zoom.
local MAP_KINDS = {
    { marker = CelestialComponents.Star,          label = "Star",          color = Color(1.0, 0.9, 0.3, 0.5), trailWidth = 3.0 },
    { marker = CelestialComponents.Planet,        label = "Planet",        color = Color(0.3, 0.6, 1.0, 0.5), trailWidth = 2.0, numbered = true },
    { marker = CelestialComponents.Moon,          label = "Moon",          color = Color(0.5, 0.5, 0.6, 0.4), trailWidth = 0.5, isMoon = true },
    { marker = ConstructsComponents.SpaceStation, label = "Station",       color = Color(1.0, 0.5, 0.1, 0.4), trailWidth = 0.3 },
    { marker = CelestialComponents.AsteroidBelt,  label = "Asteroid Belt", color = Color(0.7, 0.5, 0.3, 0.3), trailWidth = 0 },
    { marker = CelestialComponents.AsteroidRing,  label = "Asteroid Ring", color = Color(0.6, 0.5, 0.4, 0.3), trailWidth = 0 },
    { marker = CelestialComponents.Asteroid,      label = "Asteroid",      color = Color(0.7, 0.6, 0.5, 0.6), trailWidth = 0 },
}

-- The colour of a ship given with none, and the side of the square it is marked with, in pixels.
local SHIP_COLOR = { 0.2, 1.0, 0.2 }
local SHIP_MARK_PX = 4

-- Orbit trails: additive, drawn with the map's own view and projection.
local trailState = { blend = BlendMode.Additive }
local trailParamsType

--- 3D System Map — renders the solar system using the proper render pipeline
--- with its own camera entity.
---@class SystemMap3D
local SystemMap3D = {}

---Ends a map made by `create`: its camera is unregistered and destroyed.
---@param state table
function SystemMap3D:destroy(state)
    local own, registered = state and state.cameraEntity, CameraManager:getCamera("SystemMap3D")
    if own and registered and registered.id == own.id then CameraManager:destroyCamera("SystemMap3D") end
end

function SystemMap3D:create(config)
    config = config or {}

    -- Create a dedicated camera entity for the map
    local cam = CameraEntity()
    CameraManager:registerCamera("SystemMap3D", cam)

    return {
        enabled      = false,
        yaw          = -0.5,
        pitch        = 0.6,
        radius       = 3.0,
        radiusTarget = 3.0,
        minRadius    = 0.0000001,
        maxRadius    = 20.0,
        -- Floor for the zoom: camDist = radius * maxOrbit, so a radius of
        -- 1e-7 lets the camera dive to a few game units - INSIDE a planet
        -- mesh (the camera then clips through the body and gets surrounded
        -- by its ring asteroids). The zoom clamp is raised to a selected
        -- body's surface when following one (see updateInput).
        bodyRadiusFloor = 0.0,
        zoomSpeed    = 0.15,
        rotateSens   = 0.005,
        dragging     = false,
        lastMouseX   = 0,
        lastMouseY   = 0,
        entities     = {},
        selected         = nil,
        shipEntity       = nil,
        routeOverlay     = nil, -- a ship's target, route and progress for `RouteOverlayRenderSystem:draw`, or nil
        extraRoutes      = nil, -- other ships' routes, each for `RouteOverlayRenderSystem:drawRoute`, or nil
        ships            = nil, -- other ships to show, `{ entity, label, color }` (an `{ r, g, b }` array), or nil
        maxOrbit         = 1,
        focusX           = 0,
        focusY           = 0,
        focusZ           = 0,
        focusTargetX     = 0,
        focusTargetY     = 0,
        focusTargetZ     = 0,
        trails           = {},
        trailMeshes      = {},
        trailDirty       = false,
        trailLen         = 300,
        trailTimer       = 0,
        trailInterval    = 0.033,
        -- Camera
        cameraEntity     = cam,
        prevCamera       = nil, -- to restore when map closes
    }
end

--- Set the skybox entity for background rendering
function SystemMap3D:setSkybox(state, skyboxEntity)
    state.skyboxEntity = skyboxEntity
end

--- Collect all entities with positions, one registry view per kind
---@param state table
---@param shipEntity Entity|nil
function SystemMap3D:collectEntities(state, shipEntity)
    local selectedEntity = state.selected and state.selected.entity
    state.entities = {}
    state.shipEntity = shipEntity
    state._planetIdx = 0
    state.maxOrbit = 1
    for _, kind in ipairs(MAP_KINDS) do
        self:_collectKind(state, kind)
    end

    if shipEntity then
        local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            table.insert(state.entities, {
                entity = shipEntity, label = "Ship",
                pos = rbCmp:getRigidBody():getPos(),
                scale = rbCmp:getRigidBody():getBoundingRadius(),
                orbitRadius = 0, inclination = 0, isMoon = false,
                parentPos = nil, color = Color(0.2, 1.0, 0.2, 0.9),
                trailWidth = 0.3,
            })
        end
    end

    for _, spec in ipairs(state.ships or {}) do
        local rb = spec.entity:get(PhysicsComponents.RigidBody):getRigidBody()
        local c = spec.color or SHIP_COLOR
        table.insert(state.entities, {
            entity = spec.entity, label = spec.label, pos = rb:getPos(), scale = rb:getBoundingRadius(),
            orbitRadius = 0, inclination = 0, isMoon = false, parentPos = nil,
            color = Color(c[1], c[2], c[3], 0.9), trailWidth = 0.3, isShip = true,
        })
    end

    -- The entries are rebuilt every call: keep the selection on the fresh entry of its entity.
    if state.selected then self:selectEntity(state, selectedEntity) end
end

--- Selects the entry of `entity` as a click on it would (without the zoom); nothing when it has none.
---@param state table
---@param entity Entity|nil
function SystemMap3D:selectEntity(state, entity)
    state.selected = nil
    for _, entry in ipairs(state.entities) do
        if entry.entity == entity then state.selected = entry; break end
    end
end

--- Select the ship given to the last `collectEntities` call, as a click on it would (without the zoom).
---@param state table
function SystemMap3D:selectShip(state)
    self:selectEntity(state, state.shipEntity)
end

---@param state table
---@param kind table An entry of MAP_KINDS
function SystemMap3D:_collectKind(state, kind)
    for entity in Registry:view(kind.marker) do
        local transform = entity:get(PhysicsComponents.Transform)
        if transform then
            local pos = transform:getPos()
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then pos = rbCmp:getRigidBody():getPos() end

            local label = kind.label
            if kind.numbered then
                state._planetIdx = state._planetIdx + 1
                label = label .. " " .. state._planetIdx
            end

            local orbitCmp = entity:get(SpatialComponents.Orbit)
            local orbitRadius = orbitCmp and orbitCmp:getOrbitRadius() or 0
            local incCmp = entity:get(SpatialComponents.Inclination)
            local inclination = incCmp and math.rad(incCmp:getInclination() or 0) or 0
            if orbitRadius > state.maxOrbit then state.maxOrbit = orbitRadius end

            local parentCmp = entity:get(CoreComponents.Parent)
            local parentEntity = parentCmp and parentCmp:getParent()

            table.insert(state.entities, {
                entity = entity, label = label, pos = pos,
                scale = transform:getScale(), orbitRadius = orbitRadius,
                inclination = inclination, isMoon = kind.isMoon or false,
                parentPos = parentEntity and EntityPosition.Get(parentEntity) or nil,
                color = kind.color, trailWidth = kind.trailWidth,
            })
        end
    end
end

function SystemMap3D:updateTrails(state, dt)
    if not state.enabled then return end
    state.trailTimer = state.trailTimer + dt
    if state.trailTimer < state.trailInterval then return end
    state.trailTimer = 0
    state.trailDirty = true

    local norm = state.maxOrbit
    for _, entry in ipairs(state.entities) do
        if entry.orbitRadius and entry.orbitRadius > 0 then
            local key = entry.entity
            if not state.trails[key] then state.trails[key] = {} end
            local trail = state.trails[key]
            local rbCmp = entry.entity:get(PhysicsComponents.RigidBody)
            local pos = entry.pos
            if rbCmp and rbCmp:getRigidBody() then pos = rbCmp:getRigidBody():getPos() end
            table.insert(trail, { x = pos.x / norm, y = pos.y / norm, z = pos.z / norm })
            while #trail > state.trailLen do table.remove(trail, 1) end
        end
    end
end

function SystemMap3D:updateInput(state, dt)
    if not state.enabled then return end

    local MapActions = require("Input.ActionBindings.MapActions")
    MapActions.Zoom:update(dt)
    MapActions.MoveX:update(dt)
    MapActions.MoveZ:update(dt)
    MapActions.Drag:update(dt)
    MapActions.Pan:update(dt)
    MapActions.Select:update(dt)

    -- Zoom
    local scrollY = MapActions.Zoom:get()
    if math.abs(scrollY) > 0.001 then
        -- Effective min radius: when following a body, the camera must
        -- stay outside its surface (radius in real GU / maxOrbit), else it
        -- clips through the mesh and gets swamped by ring/atmo geometry.
        local minRad = state.minRadius
        if state.bodyRadiusFloor and state.bodyRadiusFloor > 0 then
            minRad = math.max(minRad, state.bodyRadiusFloor)
        end
        state.radiusTarget = Math.Clamp(
            state.radiusTarget * math.exp(-state.zoomSpeed * scrollY),
            minRad, state.maxRadius)
    end
    local logCur = math.log(state.radius)
    local logTgt = math.log(state.radiusTarget)
    local diff = logTgt - logCur
    if math.abs(diff) > 0.0001 then
        state.radius = math.exp(logCur + diff * math.min(1, 12 * dt))
    end

    -- Compute camera axes for panning
    local cosYaw = math.cos(state.yaw)
    local sinYaw = math.sin(state.yaw)
    local camRightX = cosYaw
    local camRightZ = -sinYaw
    local camFwdX = sinYaw
    local camFwdZ = cosYaw

    -- WASD panning via ActionBindings
    local panSpeed = state.radius * 0.5 * dt
    local moveX = MapActions.MoveX:get()
    local moveZ = MapActions.MoveZ:get()
    local panning = false
    if math.abs(moveZ) > 0.001 then
        state.manualFocusX = (state.manualFocusX or 0) + camFwdX * panSpeed * moveZ
        state.manualFocusZ = (state.manualFocusZ or 0) + camFwdZ * panSpeed * moveZ
        panning = true
    end
    if math.abs(moveX) > 0.001 then
        state.manualFocusX = (state.manualFocusX or 0) + camRightX * panSpeed * moveX
        state.manualFocusZ = (state.manualFocusZ or 0) + camRightZ * panSpeed * moveX
        panning = true
    end
    if panning then state.selected = nil end

    -- Rotate with right mouse, pan with middle mouse
    local mp = Input:mouse():position()
    if MapActions.Drag:isDown() then
        if state.dragging then
            state.yaw   = state.yaw + (mp.x - state.lastMouseX) * state.rotateSens
            state.pitch = Math.Clamp(state.pitch - (mp.y - state.lastMouseY) * state.rotateSens, -1.4, 1.4)
        end
        state.dragging = true
    elseif MapActions.Pan:isDown() then
        if state.dragging then
            local dx = (mp.x - state.lastMouseX) * state.radius * 0.001
            local dy = (mp.y - state.lastMouseY) * state.radius * 0.001
            state.manualFocusX = (state.manualFocusX or 0) - camRightX * dx - camFwdX * dy
            state.manualFocusZ = (state.manualFocusZ or 0) - camRightZ * dx - camFwdZ * dy
            state.selected = nil
        end
        state.dragging = true
    else
        state.dragging = false
    end
    state.lastMouseX = mp.x
    state.lastMouseY = mp.y

    -- Click to select
    if MapActions.Select:isPressed() then
        local projector = state._projector
        if not projector then goto skip_click end

        local bestDist = 900
        local bestEntry = nil
        for _, entry in ipairs(state.entities) do
            if entry.isMoon and state.radius > 0.02 then goto next_sel end
            local screenX, screenY = ScreenProjection.toScreen(projector, entry.pos)
            if not screenX then goto next_sel end
            local dx = mp.x - screenX
            local dy = mp.y - screenY
            local d = dx * dx + dy * dy
            if d < bestDist then bestDist = d; bestEntry = entry end
            ::next_sel::
        end
        state.selected = bestEntry
        if bestEntry then
            -- Zoom to the selected body: a few multiples of its own
            -- radius (normalized by maxOrbit). The default radius (3.0)
            -- frames the WHOLE system, so without this the camera stays
            -- system-scale after clicking a planet - it appears to fly
            -- far away when the system's largest orbit (e.g. a distant
            -- belt) dominates maxOrbit.
            local selTransform = bestEntry.entity:get(PhysicsComponents.Transform)
            local selScale = selTransform and selTransform:getScale() or 0
            if selScale > 0 then
                state.radiusTarget = (selScale / state.maxOrbit) * 5.0
            end
        end
        ::skip_click::
    end
end

--- Update the map camera entity transform — uses REAL game coordinates, not normalized
function SystemMap3D:updateCamera(state)
    local norm = state.maxOrbit

    -- Track focus in REAL f64 position
    if state.selected then
        local rbCmp = state.selected.entity:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            state.focusPos = rbCmp:getRigidBody():getPos()
        end
        -- Camera must stay outside the selected body's surface: its radius
        -- (transform scale) maps to a zoom-floor of scale/maxOrbit in the
        -- normalized radius space. Prevents clipping through the mesh and
        -- being surrounded by ring asteroids.
        local selTransform = state.selected.entity:get(PhysicsComponents.Transform)
        local selScale = selTransform and selTransform:getScale() or 0
        local norm = state.maxOrbit or 1
        state.bodyRadiusFloor = (selScale / norm) * 1.05  -- 5% clearance
        -- Clear manual offset when following an entity
        state.manualFocusX = 0
        state.manualFocusZ = 0
    else
        state.bodyRadiusFloor = 0
        -- Apply manual pan offset
        local mx = state.manualFocusX or 0
        local mz = state.manualFocusZ or 0
        if not state.focusPos then state.focusPos = Position(0, 0, 0) end
        state.focusPos = Position(
            state.focusPos.x + mx * norm,
            state.focusPos.y,
            state.focusPos.z + mz * norm
        )
        state.manualFocusX = 0
        state.manualFocusZ = 0
    end
    if not state.focusPos then state.focusPos = Position(0, 0, 0) end

    -- Camera distance in real game units
    local camDist = state.radius * norm
    local focusReal = state.focusPos
    local sphereOffset = Math.Spherical(camDist, state.pitch, state.yaw)
    local camEyePos = Position(
        focusReal.x + sphereOffset.x,
        focusReal.y + sphereOffset.y,
        focusReal.z + sphereOffset.z
    )

    local transform = state.cameraEntity:get(PhysicsComponents.Transform)
    transform:setPos(camEyePos)

    -- Look direction: negate the spherical offset (always valid)
    local lookDir = Vec3f(-sphereOffset.x, -sphereOffset.y, -sphereOffset.z):normalize()
    transform:setRot(Quat.FromLook(lookDir, Vec3f(0, 1, 0)))

    -- Cache for overlay pass
    local sx, sy = Window:width(), Window:height()
    -- View matrix relative to camera position (f32-safe)
    local camEyeVec = Vec3f(sphereOffset.x, sphereOffset.y, sphereOffset.z)
    state._mView = Matrix.LookAt(camEyeVec, Vec3f(0, 0, 0), Vec3f(0, 1, 0))
    state._mProj = Matrix.Perspective(60, sx / sy, camDist * 0.001, camDist * 1000)
    -- The same matrices as a projector (points relative to the focus), reused each frame
    local projector = state._projector or {}
    projector.view, projector.proj = state._mView, state._mProj
    projector.origin = focusReal
    projector.x, projector.y, projector.w, projector.h = 0, 0, sx, sy
    state._projector = projector
    state._camDist = camDist
    state._norm = norm
    state._focusPos = focusReal
end

--- Activate the map camera (call once when opening map)
function SystemMap3D:activate(state)
    state.prevCamera = CameraManager:getActiveCameraName()
    CameraManager:setActiveCamera("SystemMap3D")
end

--- Deactivate the map camera (call once when closing map)
function SystemMap3D:deactivate(state)
    if state.prevCamera then
        CameraManager:setActiveCamera(state.prevCamera)
        state.prevCamera = nil
    end
end

--- Render the 3D map using the proper render pipeline
---@param state table
---@param data EventData
function SystemMap3D:render(state, data)
    if not state.enabled then return end

    -- Update camera transform each frame
    self:updateCamera(state)

    -- Render through the full pipeline
    RenderCoreSystem:render(data)
end

--- Render 2D overlay (labels, trails, info) on top of the 3D scene
function SystemMap3D:renderOverlay(state, x, y, sx, sy)
    if not state.enabled then return end

    local norm = state._norm or state.maxOrbit
    local camDist = state._camDist or (state.radius * state.maxOrbit)
    local mView = state._mView
    local mProj = state._mProj
    local projector = state._projector
    if not mView or not mProj or not projector then return end
    projector.x, projector.y, projector.w, projector.h = x, y, sx, sy

    -- Draw trails in overlay (additive, using trail shader)
    local trailShader = Cache.Shader('hologram3d', 'ui/trail3d')
    local pass = Renderer:currentPass()
    local trailPipeline = Pipelines.get(trailShader, trailState)
    trailParamsType = trailParamsType or trailShader:blockType('Params')
    local maxThickness = camDist * 0.0008

    for _, entry in ipairs(state.entities) do
        local key = entry.entity
        local trail = state.trails[key]
        if not trail or #trail < 3 then goto next_trail end

        if state.trailDirty or not state.trailMeshes[key] then
            local len = #trail
            local mesh = Mesh.Create()
            -- Trail positions are normalized — scale to real coords
            local tw = maxThickness * (entry.trailWidth or 1.0)

            for i = 1, len - 1 do
                local p1 = trail[i]
                local p2 = trail[i + 1]
                -- Convert normalized trail positions to camera-relative coordinates
                local fp = state._focusPos or Position(0, 0, 0)
                local r1x = p1.x * norm - fp.x
                local r1y = p1.y * norm - fp.y
                local r1z = p1.z * norm - fp.z
                local r2x = p2.x * norm - fp.x
                local r2y = p2.y * norm - fp.y
                local r2z = p2.z * norm - fp.z

                local t1 = (i - 1) / (len - 1)
                local t2 = i / (len - 1)
                local w1 = tw * t1
                local w2 = tw * t2

                local dx = r2x - r1x
                local dz = r2z - r1z
                local pl = math.sqrt(dx * dx + dz * dz)
                local nx, nz
                if pl > 1e-10 then nx = -dz / pl; nz = dx / pl
                else nx = 1; nz = 0 end

                local b = (i - 1) * 4
                mesh:addVertex(r1x - nx * w1, r1y, r1z - nz * w1, 0, 1, 0, t1, 0)
                mesh:addVertex(r1x + nx * w1, r1y, r1z + nz * w1, 0, 1, 0, t1, 0)
                mesh:addVertex(r2x + nx * w2, r2y, r2z + nz * w2, 0, 1, 0, t2, 0)
                mesh:addVertex(r2x - nx * w2, r2y, r2z - nz * w2, 0, 1, 0, t2, 0)
                mesh:addQuad(b, b + 1, b + 2, b + 3)
            end
            state.trailMeshes[key] = mesh
        end

        local c = entry.isMoon and { 0.5, 0.5, 0.7 } or { 0.7, 0.7, 0.9 }
        pass:setPipeline(trailPipeline)
        local p = pass:alloc(trailParamsType)
        ffi.copy(p.trailView, mView.m, 64)
        ffi.copy(p.trailProj, mProj.m, 64)
        p.trailColor.x, p.trailColor.y, p.trailColor.z, p.trailColor.w = c[1], c[2], c[3], entry.isMoon and 0.5 or 0.7
        pass:drawMesh(state.trailMeshes[key])

        ::next_trail::
    end
    state.trailDirty = false

    -- Labels
    for _, entry in ipairs(state.entities) do
        if entry.isMoon and state.radius > 0.02 then goto next_lbl end

        local rbCmp = entry.entity:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then entry.pos = rbCmp:getRigidBody():getPos() end

        -- Relative to the camera focus (f64 subtraction, then f32)
        local screenX, screenY = ScreenProjection.toScreen(projector, entry.pos)
        if not screenX then goto next_lbl end

        if screenX > x and screenX < x + sx and screenY > y and screenY < y + sy then
            local c = entry.color
            local isSelected = state.selected and state.selected.entity == entry.entity
            -- A ship is a mark; its name shows while it is selected
            if entry.isShip then
                DrawEx.SimpleRect(screenX - SHIP_MARK_PX * 0.5, screenY - SHIP_MARK_PX * 0.5, SHIP_MARK_PX,
                    SHIP_MARK_PX, c)
            end
            if isSelected or not entry.isShip then
                DrawEx.TextAdditive('Unageo-Medium', entry.label, 11,
                    screenX + 10, screenY - 6, 160, 14,
                    c.r, c.g, c.b, isSelected and 1.0 or 0.8, 0.0, 0.5)
            end
        end
        ::next_lbl::
    end

    -- Routes through the map's projection: other ships' first, so the selected ship's lies on top;
    -- then its target, next waypoint and route
    for _, route in ipairs(state.extraRoutes or {}) do
        RouteOverlayRenderSystem:drawRoute(route, ScreenProjection.toScreen, projector)
    end
    if state.routeOverlay then
        RouteOverlayRenderSystem:draw(state.routeOverlay, ScreenProjection.toScreen, projector)
    end

    DrawEx.TextAdditive('Unageo-Medium',
        "3D System Map [M to cycle] | RMB=Rotate | Scroll=Zoom", 12,
        x + 10, y + 10, 600, 16, 0.6, 0.7, 1.0, 0.9, 0.0, 0.5)

    -- Selected info
    if state.selected then
        self:drawSelectedInfo(state, x + sx - 250, y + 40, 240)
    end
end

function SystemMap3D:drawSelectedInfo(state, x, y, w)
    local entry = state.selected
    if not entry then return end
    local lineH = 18; local ty = y

    DrawEx.SimpleRect(x - 5, y - 5, w + 10, 120, Color(0.03, 0.03, 0.05, 0.9))
    DrawEx.TextAlpha('Unageo-Medium', entry.label, 14, x, ty, w, lineH,
        entry.color.r, entry.color.g, entry.color.b, 1.0, 0.0, 0.5)
    ty = ty + lineH + 4
    DrawEx.TextAlpha('Unageo-Medium', "Radius: " .. UniverseScaleConfig:formatDistance(entry.scale or 0),
        10, x, ty, w, lineH, 0.8, 0.8, 0.8, 0.8, 0.0, 0.5)
    ty = ty + lineH
    if state.shipEntity then
        local shipRb = state.shipEntity:get(PhysicsComponents.RigidBody)
        if shipRb and shipRb:getRigidBody() then
            local dist = shipRb:getRigidBody():getPos():distance(entry.pos)
            DrawEx.TextAlpha('Unageo-Medium', "Distance: " .. UniverseScaleConfig:formatDistance(dist),
                10, x, ty, w, lineH, 0.8, 0.8, 0.8, 0.8, 0.0, 0.5)
            ty = ty + lineH
        end
    end
    if entry.orbitRadius and entry.orbitRadius > 0 then
        DrawEx.TextAlpha('Unageo-Medium',
            string.format("Orbit: %s | Inc: %.1f", UniverseScaleConfig:formatDistance(entry.orbitRadius), math.deg(entry.inclination or 0)),
            10, x, ty, w, lineH, 0.8, 0.8, 0.8, 0.8, 0.0, 0.5)
    end
end

return SystemMap3D
