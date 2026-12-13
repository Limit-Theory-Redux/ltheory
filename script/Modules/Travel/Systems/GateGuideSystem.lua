local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Rendering = require("Modules.Rendering.Components")
local Travel = require("Modules.Travel.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")

---The holographic guidance of a working gate's approach (effect/gate_guide.glsl): a funnel of light from
---its beacons into its mouth, rings where the beacons stand and fainter ones between, rails along it and
---chevrons pointing in, with bands pulsing toward the mouth. It shows the lane a ship flies, and ties
---the beacons to the mouth. In the mouth, the event horizon a ship flies through
---(effect/gate_horizon.glsl): swirling gas, a photon ring, the far system's stars lensed through it. A gate is added as it is built (`GateManager:build`); one render entity
---draws them all in the additive pass, each as one mesh, skipping those too far to see.
---@class GateGuideSystem
---@overload fun(self: GateGuideSystem): GateGuideSystem class internal
---@overload fun(): GateGuideSystem class external
local GateGuideSystem = Class("GateGuideSystem", function(self)
    ---@type table<integer, { entity: Entity, rings: number[] }> Gate id -> the gate and its beacons' distances (mouth radii)
    self.gates = {}
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- The guide's look: its colour, how strong, the funnel's radius at the mouth and at its far end
-- (mouth radii), how far past the last beacons it reaches, the ribbons' widths, and how far the eye
-- may be (mouth radii) before it is skipped.
local GUIDE = {
    color = { 0.35, 0.82, 1.0 },
    horizon = { 0.45, 0.7, 1.0 },
    strength = 1.0,
    mouthR = 1.05, farR = 1.3,
    beyond = 0.6,
    ringW = 0.035, faintW = 0.015, railW = 0.012, chevronW = 0.02,
    maxDistance = 400,
}

local system -- the instance, for the render callback
local guideShader, DrawBlock, horizonShader, HorizonBlock, discMesh
-- Guide meshes by their beacons' distances (a key of them): few designs, made once.
local meshes = {}

---The radius of the funnel at `z` mouth radii in front of the mouth, out to `zEnd`.
local function funnelAt(z, zEnd)
    local s = math.min(1, math.max(0, z / zEnd))
    return GUIDE.mouthR + (GUIDE.farR - GUIDE.mouthR) * math.sqrt(s)
end

---Adds a ribbon along `points` (each {x, y, z}), `w` wide, lying in the funnel's wall (across it is
---the direction round the axis), its strength `k` (uv.x), across 0..1 (uv.y).
local function ribbon(mesh, points, w, k, across)
    local base = mesh:getVertexCount()
    for _, p in ipairs(points) do
        local a = across(p)
        mesh:addVertex(p[1] - a[1] * w, p[2] - a[2] * w, p[3] - a[3] * w, 0, 0, 1, k, 0)
        mesh:addVertex(p[1] + a[1] * w, p[2] + a[2] * w, p[3] + a[3] * w, 0, 0, 1, k, 1)
    end
    for i = 0, #points - 2 do
        local v = base + i * 2
        mesh:addQuad(v, v + 1, v + 3, v + 2)
    end
end

---The guide's mesh for beacons at `rings` (mouth radii in front of the mouth): in mouth radii, the
---mouth at the origin, +z out of its front, along the approach.
local function meshFor(rings)
    local key = table.concat(rings, ",")
    if meshes[key] then return meshes[key] end
    local mesh = Mesh.Create()
    local zEnd = (rings[#rings] or 2) + GUIDE.beyond
    -- A ring: round the axis at z, across it along the axis.
    local function ring(z, w, k)
        local pts = {}
        local r = funnelAt(z, zEnd)
        for j = 0, 64 do
            local a = j / 64 * math.pi * 2
            pts[#pts + 1] = { math.cos(a) * r, math.sin(a) * r, z }
        end
        ribbon(mesh, pts, w, k, function() return { 0, 0, 1 } end)
    end
    for _, z in ipairs(rings) do ring(z, GUIDE.ringW, 1) end
    -- Fainter rings between, closing in on the mouth.
    local z = 0.25
    while z < zEnd do
        local near = false
        for _, rz in ipairs(rings) do if math.abs(rz - z) < 0.15 then near = true end end
        if not near then ring(z, GUIDE.faintW, 0.45) end
        z = z + 0.4
    end
    -- Rails along the funnel, across them round the axis.
    for i = 0, 7 do
        local a = (i + 0.5) / 8 * math.pi * 2
        local pts = {}
        for j = 0, 24 do
            local zz = zEnd * j / 24
            local r = funnelAt(zz, zEnd)
            pts[#pts + 1] = { math.cos(a) * r, math.sin(a) * r, zz }
        end
        ribbon(mesh, pts, GUIDE.railW, 0.6, function() return { -math.sin(a), math.cos(a), 0 } end)
    end
    -- Chevrons on the wall, at the four quarters, pointing in toward the mouth.
    for i = 0, 3 do
        local a = i / 4 * math.pi * 2
        local zz = 0.6
        while zz < zEnd - 0.3 do
            local r = funnelAt(zz, zEnd)
            local tip = { math.cos(a) * r, math.sin(a) * r, zz }
            for _, side in ipairs({ -1, 1 }) do
                local b = a + side * 0.09
                local rb = funnelAt(zz + 0.18, zEnd)
                local foot = { math.cos(b) * rb, math.sin(b) * rb, zz + 0.18 }
                ribbon(mesh, { tip, foot }, GUIDE.chevronW, 0.9, function(p)
                    -- Across the stroke, in the wall: round the axis there crossed with the stroke.
                    local dx, dy, dz = foot[1] - tip[1], foot[2] - tip[2], foot[3] - tip[3]
                    local nx, ny = math.cos(a), math.sin(a)
                    local cx, cy, cz = ny * dz, -nx * dz, nx * dy - ny * dx
                    local l = math.max(math.sqrt(cx * cx + cy * cy + cz * cz), 1e-9)
                    return { cx / l, cy / l, cz / l }
                end)
            end
            zz = zz + 0.5
        end
    end
    meshes[key] = { mesh = mesh, zEnd = zEnd }
    return meshes[key]
end

---The horizon's disc: radius 1 round the z axis, uv.x the angle round it (0..1), uv.y the distance
---from its centre; fine toward its rim, where the photon ring is.
local function disc()
    if discMesh then return discMesh end
    discMesh = Mesh.Create()
    local segments = 96
    local radii = { 0, 0.15, 0.3, 0.45, 0.6, 0.72, 0.82, 0.89, 0.93, 0.95, 0.965, 0.98, 0.99, 1.0 }
    for _, r in ipairs(radii) do
        for j = 0, segments do
            local a = j / segments * math.pi * 2
            discMesh:addVertex(math.cos(a) * r, math.sin(a) * r, 0, 0, 0, 1, j / segments, r)
        end
    end
    local row = segments + 1
    for i = 0, #radii - 2 do
        for j = 0, segments - 1 do
            local v = i * row + j
            discMesh:addQuad(v, v + 1, v + row + 1, v + row)
        end
    end
    return discMesh
end

local function render(_, blendMode)
    if blendMode ~= BlendMode.Additive or not system or not next(system.gates) then return end
    if not CameraManager:getActiveCameraEntity() then return end
    local GateManager = require("Modules.Travel.Managers.GateManager")
    local eye = CameraManager:getEye()
    local now = Engine:getTime() % 1000
    local pass
    for id, g in pairs(system.gates) do
        if not GateManager:isGate(g.entity) then
            system.gates[id] = nil
        else
            local mouth, radius, f, r = GateManager:frameOf(g.entity)
            local cx, cy, cz = mouth.x - eye.x, mouth.y - eye.y, mouth.z - eye.z
            local distance = math.sqrt(cx * cx + cy * cy + cz * cz)
            if distance < GUIDE.maxDistance * radius then
                if not guideShader then
                    guideShader = Cache.Shader("wvp", "effect/gate_guide")
                    DrawBlock = guideShader:blockType("DrawBlock")
                end
                if not pass then
                    pass = Renderer:currentPass()
                    pass:setPipeline(Pipelines.get(guideShader, Pipelines.Additive))
                end
                local guide = meshFor(g.rings)
                local u = { f.y * r.z - f.z * r.y, f.z * r.x - f.x * r.z, f.x * r.y - f.y * r.x }
                local d = pass:alloc(DrawBlock)
                local m = d.mWorld
                m[0], m[1], m[2], m[3] = r.x * radius, r.y * radius, r.z * radius, 0
                m[4], m[5], m[6], m[7] = u[1] * radius, u[2] * radius, u[3] * radius, 0
                m[8], m[9], m[10], m[11] = f.x * radius, f.y * radius, f.z * radius, 0
                m[12], m[13], m[14], m[15] = cx, cy, cz, 1
                local user = d.drawUser
                local c = GUIDE.color
                user[0], user[1], user[2], user[3] = c[1], c[2], c[3], GUIDE.strength
                user[4], user[5], user[6], user[7] = guide.zEnd, radius, now, 0
                pass:drawMesh(guide.mesh)

                -- The horizon in the mouth, in its own pipeline.
                if not horizonShader then
                    horizonShader = Cache.Shader("wvp", "effect/gate_horizon")
                    HorizonBlock = horizonShader:blockType("DrawBlock")
                end
                pass:setPipeline(Pipelines.get(horizonShader, Pipelines.Additive))
                local h = pass:alloc(HorizonBlock)
                local hm = h.mWorld
                for i = 0, 15 do hm[i] = m[i] end
                local hu = h.drawUser
                hu[0], hu[1], hu[2], hu[3] = GUIDE.horizon[1], GUIDE.horizon[2], GUIDE.horizon[3], GUIDE.strength
                hu[4], hu[5], hu[6], hu[7] = r.x, r.y, r.z, now
                hu[8], hu[9], hu[10], hu[11] = u[1], u[2], u[3], radius
                hu[12], hu[13], hu[14], hu[15] = f.x, f.y, f.z, g.seed
                pass:drawMesh(disc())
                pass:setPipeline(Pipelines.get(guideShader, Pipelines.Additive))
            end
        end
    end
end

---Shows the guidance of `gate`'s approach while it stands: only a working gate is lit.
---@param entity Entity A gate
---@param state string The gate's state
function GateGuideSystem:add(entity, state)
    if state ~= "active" then return end
    local gate = entity:get(Travel.Gate)
    local rings = {}
    for _, slot in ipairs(gate.slots or {}) do
        rings[#rings + 1] = math.floor(((slot.forward - gate.mouth.forward) / gate.mouth.radius) * 100 + 0.5) / 100
    end
    table.sort(rings)
    system = self
    -- The far sky's seed, from where the gate leads.
    self.gates[entity.id] = { entity = entity, rings = rings, seed = (gate.toward or 0) % 997 + 1 }
end

---Forgets every gate and its render entity (the system or the game ended).
function GateGuideSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
    self.gates = {}
end

---Keeps the render entity that draws the guides.
function GateGuideSystem:onPreRender()
    if not next(self.gates) then return end
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    self.drawer = Entity.Create("GateGuides", Rendering.Render(render))
end

return GateGuideSystem()
