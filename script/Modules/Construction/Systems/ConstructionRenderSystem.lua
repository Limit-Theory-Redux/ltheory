local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Pipelines = require("Render.Pipelines")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Construction = require("Modules.Construction.Components")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

-- Design: doc/script/construction.md

---Shows a new station's site as the hologram of the station it becomes (effect/site_hologram.glsl): its hull is
---not drawn, its mesh is, in light, bright as far as it is built. One render entity draws them all in the additive
---pass, fading out with distance. A finished site's hull is drawn again.
---@class ConstructionRenderSystem
---@overload fun(self: ConstructionRenderSystem): ConstructionRenderSystem class internal
---@overload fun(): ConstructionRenderSystem class external
local ConstructionRenderSystem = Class("ConstructionRenderSystem", function(self)
    ---@type table<integer, { entity: Entity, share: number }> The sites shown, by id
    self.shown = {}
    self.untilLook = 0
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- Seconds between looks for sites and at how far they are, and the distances (metres) over which one fades out.
local LOOK_S = 0.5
local FADE_FROM_M, FADE_TO_M = 400000, 600000

local system -- the instance, for the render callback
local shader, DrawBlock

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rb = entity:get(Physics.RigidBody)
    return rb and rb:getRigidBody()
end

local function render(_, blendMode)
    if blendMode ~= BlendMode.Additive or not system or not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
    local m = ScaleConfig:toGameUnits(1, "starSystem")
    local now = Engine:getTime() % 1000
    local pass
    for _, shown in pairs(system.shown) do
        local alive = Registry:hasEntity(shown.entity)
        local body = alive and bodyOf(shown.entity)
        local meshes = alive and shown.entity:get(Rendering.Render):getMeshes()
        if body and meshes then
            local pos, rot, scale = body:getPos(), body:getRot(), body:getScale()
            local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
            local far = (math.sqrt(dx * dx + dy * dy + dz * dz) - body:getBoundingRadius()) / m
            local strength = 1 - math.max(0, math.min(1, (far - FADE_FROM_M) / (FADE_TO_M - FADE_FROM_M)))
            if strength > 0 then
                if not pass then
                    if not shader then
                        shader = Cache.Shader("wvp", "effect/site_hologram")
                        DrawBlock = shader:blockType("DrawBlock")
                    end
                    pass = Renderer:currentPass()
                    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
                end
                local r, u, f = rot:getRight(), rot:getUp(), rot:getForward()
                for _, part in ipairs(meshes) do
                    local d = pass:alloc(DrawBlock)
                    -- The mesh's +z is backward. Normals take the same matrix: it scales evenly.
                    for _, w in ipairs({ d.mWorld, d.mWorldIT }) do
                        w[0], w[1], w[2], w[3] = r.x * scale, r.y * scale, r.z * scale, 0
                        w[4], w[5], w[6], w[7] = u.x * scale, u.y * scale, u.z * scale, 0
                        w[8], w[9], w[10], w[11] = -f.x * scale, -f.y * scale, -f.z * scale, 0
                        w[12], w[13], w[14], w[15] = dx, dy, dz, 1
                    end
                    local user = d.drawUser
                    user[0], user[1] = shown.share, body:getBoundingRadius() / scale
                    user[2], user[3] = now, strength
                    pass:drawMesh(part.mesh)
                end
            end
        end
    end
end

---Finds the sites and how far they are: hides the hull of each, and shows that of one that is a station now.
function ConstructionRenderSystem:look()
    local shown = {}
    for site, data in Registry:view(Construction.ConstructionSite) do
        local hull = data.kind and site:get(Rendering.Render)
        if hull then
            hull:setVisible(false)
            shown[site.id] = { entity = site, share = ConstructionSites.share(site) }
        end
    end
    for id, was in pairs(self.shown) do
        local hull = not shown[id] and Registry:hasEntity(was.entity) and was.entity:get(Rendering.Render)
        if hull then hull:setVisible(true) end
    end
    self.shown = shown
end

---@param e EventData
function ConstructionRenderSystem:onPreRender(e)
    system = self
    self.untilLook = self.untilLook - e:deltaTime()
    if self.untilLook <= 0 then
        self.untilLook = LOOK_S
        self:look()
    end
    if next(self.shown) == nil or (self.drawer and Registry:hasEntity(self.drawer)) then return end
    self.drawer = Entity.Create("ConstructionSites", Rendering.Render(render))
end

---Forgets the sites shown and the render entity (the system or the game ended).
function ConstructionRenderSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer, self.shown, self.untilLook = nil, {}, 0
end

return ConstructionRenderSystem()
