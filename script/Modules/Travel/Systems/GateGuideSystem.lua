local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Rendering = require("Modules.Rendering.Components")
local Travel = require("Modules.Travel.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local HoloGuide = require("Shared.Helpers.HoloGuide")

---The holographic guidance of a working gate's approach (effect/gate_guide.glsl): a frame of light where
---its beacons stand and a few chevrons between them pointing in, with bands pulsing toward the mouth. It
---shows the lane a ship flies and leaves the gate itself in sight. In the mouth, the event horizon a ship flies through
---(effect/gate_horizon.glsl): swirling gas, a photon ring, the far system's stars lensed through it. While the
---wormhole stands open there (`LaneScene:openIn`) the horizon gives way to it, and from behind the gate a sheet of
---mist shows (effect/gate_back.glsl), so nothing is seen through the opening from its far side. A
---gate is added as it is built (`GateManager:build`); one render entity draws them all (`HoloGuide`) in
---the additive pass, each as one mesh, skipping those too far to see.
---@class GateGuideSystem
---@overload fun(self: GateGuideSystem): GateGuideSystem class internal
---@overload fun(): GateGuideSystem class external
local GateGuideSystem = Class("GateGuideSystem", function(self)
    ---@type table<integer, { entity: Entity, rings: number[], seed: number, form: string|nil }> Gate id -> the gate, its beacons' distances (mouth radii) and its builder's form
    self.gates = {}
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- The guide's look: its colour, how strong, the funnel's radius at the mouth and at its far end
-- (mouth radii), how far past the last beacons it reaches, the ribbons' widths, and how far the eye
-- may be (mouth radii) before it is skipped.
local GUIDE = {
    color = { 0.35, 0.82, 1.0 },
    horizon = { 0.45, 0.7, 1.0 },
    closeS = 3,
    strength = 1.0,
    mouthR = 1.05, farR = 1.3,
    beyond = 0.6,
    ringW = 0.03, chevronW = 0.018,
    maxDistance = 400,
}

-- How far off the mouth's plane the horizon is drawn, on the eye's side (mouth radii).
local HORIZON_LIFT = 0.004
-- The opening seen from behind hides what is past it.
local BackState = {
    blend = BlendMode.Disabled, cull = CullFace.None, depthTest = true, depthWrite = true,
    depthFunc = Pipelines.SceneDepthFunc,
}

local system -- the instance, for the render callback
local horizonShader, HorizonBlock, discMesh, backShader, BackBlock
-- Guide meshes by their beacons' distances (a key of them): few designs, made once.
local meshes = {}

---The radius of the funnel at `z` mouth radii in front of the mouth, out to `zEnd`.
local function funnelAt(z, zEnd)
    local s = math.min(1, math.max(0, z / zEnd))
    return GUIDE.mouthR + (GUIDE.farR - GUIDE.mouthR) * math.sqrt(s)
end

---The guide's mesh for beacons at `rings` (mouth radii in front of the mouth): in mouth radii, the
---mouth at the origin, +z out of its front, along the approach; framed as its builder's `form` has it.
local function meshFor(rings, form)
    local key = table.concat(rings, ",") .. "|" .. tostring(form)
    if meshes[key] then return meshes[key] end
    local mesh = Mesh.Create()
    local zEnd = rings[#rings] + GUIDE.beyond
    local function radiusAt(z) return funnelAt(z, zEnd) end
    for _, z in ipairs(rings) do HoloGuide.frame(mesh, form, z, radiusAt(z), GUIDE.ringW, 0.85) end
    -- Chevrons on the wall, at the four quarters, pointing in toward the mouth: one between each two frames, and
    -- between the first and the mouth. Nothing else joins the frames: the gate itself stays in sight.
    local from = 0
    for _, z in ipairs(rings) do
        if z - from > 0.5 then
            for i = 0, 3 do
                HoloGuide.chevron(mesh, i / 4 * math.pi * 2, (from + z) / 2 - 0.09, radiusAt, GUIDE.chevronW, 0.7)
            end
        end
        from = z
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

---Draws an opening from behind, in the opaque pass (effect/gate_back); nothing where the eye is before it.
---@param c { x: number, y: number, z: number } Its middle, from the eye
---@param radius number
---@param f Vec3f Its axis, out of its front
---@param r Vec3f Its right axis
---@param open number How wide it stands open (0..1)
---@param seed number Its mist's
function GateGuideSystem.drawBack(c, radius, f, r, open, seed)
    if c.x * f.x + c.y * f.y + c.z * f.z <= 0 then return end
    if not backShader then
        backShader = Cache.Shader("wvp", "effect/gate_back")
        BackBlock = backShader:blockType("DrawBlock")
    end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(backShader, BackState))
    local b = pass:alloc(BackBlock)
    local ux, uy, uz = f.y * r.z - f.z * r.y, f.z * r.x - f.x * r.z, f.x * r.y - f.y * r.x
    local m, user = b.mWorld, b.drawUser
    m[0], m[1], m[2], m[3] = r.x * radius, r.y * radius, r.z * radius, 0
    m[4], m[5], m[6], m[7] = ux * radius, uy * radius, uz * radius, 0
    m[8], m[9], m[10], m[11] = f.x * radius, f.y * radius, f.z * radius, 0
    m[12], m[13], m[14], m[15] = c.x, c.y, c.z, 1
    user[0], user[1], user[2] = open, Engine:getTime() % 1000, seed % 61
    user[4], user[5], user[6], user[7] = c.x, c.y, c.z, radius
    pass:drawMesh(disc())
end

---The gates' openings seen from behind: opaque, before what is additive.
local function renderBacks()
    local GateManager = require("Modules.Travel.Managers.GateManager")
    local eye = CameraManager:getEye()
    for id, g in pairs(system.gates) do
        local open = 1 - system:horizonShown(id)
        if open > 0.002 and GateManager:isGate(g.entity) then
            local mouth, _, ring = GateManager:mouthOf(g.entity)
            local _, _, f, r = GateManager:frameOf(g.entity)
            local c = { x = mouth.x - eye.x, y = mouth.y - eye.y, z = mouth.z - eye.z }
            GateGuideSystem.drawBack(c, ring, f, r, open, g.seed)
        end
    end
end

local function render(_, blendMode)
    if blendMode == BlendMode.Disabled and system and next(system.gates) and CameraManager:getActiveCameraEntity() then
        return renderBacks()
    end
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
                pass = pass or HoloGuide.begin()
                local guide = meshFor(g.rings, g.form)
                local u = { f.y * r.z - f.z * r.y, f.z * r.x - f.x * r.z, f.x * r.y - f.y * r.x }
                local m = HoloGuide.draw(pass, guide.mesh, { cx, cy, cz }, { r.x, r.y, r.z }, u, { f.x, f.y, f.z },
                    radius, GUIDE.color, GUIDE.strength, guide.zEnd, now)

                -- The horizon in the mouth, in its own pipeline.
                if not horizonShader then
                    horizonShader = Cache.Shader("wvp", "effect/gate_horizon")
                    HorizonBlock = horizonShader:blockType("DrawBlock")
                end
                pass:setPipeline(Pipelines.get(horizonShader, Pipelines.Additive))
                local h = pass:alloc(HorizonBlock)
                local hm = h.mWorld
                for i = 0, 15 do hm[i] = m[i] end
                -- A little on the eye's side of the mouth's plane, where the opening's back lies too: at one depth
                -- the two showed in jagged patches while the wormhole closes.
                local before = (cx * f.x + cy * f.y + cz * f.z > 0 and -1 or 1) * HORIZON_LIFT * radius
                hm[12], hm[13], hm[14] = cx + f.x * before, cy + f.y * before, cz + f.z * before
                local hu = h.drawUser
                hu[0], hu[1], hu[2], hu[3] = GUIDE.horizon[1], GUIDE.horizon[2], GUIDE.horizon[3],
                    GUIDE.strength * system:horizonShown(id)
                hu[4], hu[5], hu[6], hu[7] = r.x, r.y, r.z, now
                hu[8], hu[9], hu[10], hu[11] = u[1], u[2], u[3], radius
                hu[12], hu[13], hu[14], hu[15] = f.x, f.y, f.z, g.seed
                pass:drawMesh(disc())
                HoloGuide.begin()
            end
        end
    end
end

---Shows the guidance of `gate`'s approach while it stands: only a working gate is lit.
---@param entity Entity A gate
---@param state string The gate's state
---@param form string|nil Its builder's form (`HullStyleDefs`)
function GateGuideSystem:add(entity, state, form)
    if state ~= "active" then return end
    local gate = entity:get(Travel.Gate)
    local rings = {}
    for _, slot in ipairs(gate.slots or {}) do
        rings[#rings + 1] = math.floor(((slot.forward - gate.mouth.forward) / gate.mouth.radius) * 100 + 0.5) / 100
    end
    table.sort(rings)
    -- A gate without beacons: one frame in front of its mouth.
    if #rings == 0 then rings[1] = 1.5 end
    system = self
    -- The far sky's seed, from where the gate leads.
    self.gates[entity.id] = { entity = entity, rings = rings, seed = (gate.toward or 0) % 997 + 1, form = form }
end

---Forgets a gate that is taken down.
---@param entity Entity
function GateGuideSystem:remove(entity)
    self.gates[entity.id] = nil
end

---Shows the horizon in a gate's mouth at `share` of its strength while the wormhole stands open there (0: none); nil:
---it closes again, over `GUIDE.closeS` seconds.
---@param share number|nil
---@param gate Entity|nil All the gates', without one
function GateGuideSystem:showHorizons(share, gate)
    for id, g in pairs(self.gates) do
        if not gate or gate.id == id then
            if not share and g.share then g.closedFrom, g.closedAt = g.share, Engine:getTime() end
            g.share = share
        end
    end
end

---How much of a gate's horizon shows now (0..1).
---@param id integer The gate's entity id
---@return number
function GateGuideSystem:horizonShown(id)
    local g = self.gates[id]
    if not g then return 1 end
    if g.share then return g.share end
    if not g.closedAt then return 1 end
    local t = (Engine:getTime() - g.closedAt) / GUIDE.closeS
    if t >= 1 then g.closedAt = nil end
    return g.closedFrom + (1 - g.closedFrom) * Math.SmoothStep3(Math.Clamp01(t))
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
    self.drawer = Entity.Create("GateGuides", Rendering.Render(render, { BlendMode.Disabled, BlendMode.Additive }))
end

return GateGuideSystem()
