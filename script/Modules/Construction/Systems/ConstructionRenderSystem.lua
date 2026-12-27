local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Pipelines = require("Render.Pipelines")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Construction = require("Modules.Construction.Components")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local Constructs = require("Modules.Constructs.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

-- Design: doc/script/construction.md

---Shows a new station's site as the hologram of the station it becomes (effect/site_hologram.glsl): its hull and
---moving parts are not drawn, their meshes are, in light, bright as far as it is built. One render entity draws
---them all in the alpha pass, fading out with distance. A finished site's hull is drawn again.
---@class ConstructionRenderSystem
---@overload fun(self: ConstructionRenderSystem): ConstructionRenderSystem class internal
---@overload fun(): ConstructionRenderSystem class external
local ConstructionRenderSystem = Class("ConstructionRenderSystem", function(self)
    ---@type table<integer, SiteShown> The sites shown, by id
    self.shown = {}
    self.untilLook = 0
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- Seconds between looks for sites and at how far they are, and the distances (metres) over which one fades out.
local LOOK_S = 0.5
local FADE_FROM_M, FADE_TO_M = 400000, 600000

local system -- the instance, for the render callback
local shader, DrawBlock

---@class SiteShown
---@field entity Entity
---@field share number Of it built, 0..1
---@field parts Entity[] Its hull's moving parts (`StationPart`), such as a habitat's wheels
---@field axis integer The axis its hull is longest on (0 x, 1 y, 2 z), and where it starts and ends (mesh units)
---@field from number
---@field to number

---The axis a hull is longest on, and where it starts and ends there.
---@param meshes { mesh: Mesh }[]
---@return integer axis 0 x, 1 y, 2 z
---@return number from
---@return number to
local function longestAxis(meshes)
    local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    for _, part in ipairs(meshes) do
        local b = part.mesh:getBound()
        low = { math.min(low[1], b.lowerx), math.min(low[2], b.lowery), math.min(low[3], b.lowerz) }
        high = { math.max(high[1], b.upperx), math.max(high[2], b.uppery), math.max(high[3], b.upperz) }
    end
    local axis = 1
    for i = 2, 3 do
        if high[i] - low[i] > high[axis] - low[axis] then axis = i end
    end
    return axis - 1, low[axis], high[axis]
end

---@param site Entity
---@return Entity[]
local function partsOf(site)
    local list = {}
    for part, data in Registry:view(Constructs.StationPart) do
        if data.station == site then list[#list + 1] = part end
    end
    return list
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rb = entity:get(Physics.RigidBody)
    return rb and rb:getRigidBody()
end

---Writes a body's place and turn, relative to the eye, into a matrix of the draw block. The mesh's +z is backward.
---Normals take the same matrix: it scales evenly.
local function setWorld(w, r, u, f, scale, dx, dy, dz)
    w[0], w[1], w[2], w[3] = r.x * scale, r.y * scale, r.z * scale, 0
    w[4], w[5], w[6], w[7] = u.x * scale, u.y * scale, u.z * scale, 0
    w[8], w[9], w[10], w[11] = -f.x * scale, -f.y * scale, -f.z * scale, 0
    w[12], w[13], w[14], w[15] = dx, dy, dz, 1
end

---Draws a site's hull, or one of its moving parts, where its body is.
---@param pass RenderPass
---@param entity Entity
---@param shown SiteShown
---@param eye Position
---@param radius number The hull's (mesh units)
---@param now number
---@param strength number
---@param ax number The site's longest axis in the world, over its scale, and how far along it from the eye it starts
---@param ay number
---@param az number
---@param start number
local function drawHull(pass, entity, shown, eye, radius, now, strength, ax, ay, az, start)
    local body, look = bodyOf(entity), entity:get(Rendering.Render)
    local meshes = look and look:getMeshes()
    if not body or not meshes then return end
    local pos, rot, scale = body:getPos(), body:getRot(), body:getScale()
    local r, u, f = rot:getRight(), rot:getUp(), rot:getForward()
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    for _, part in ipairs(meshes) do
        local d = pass:alloc(DrawBlock)
        setWorld(d.mWorld, r, u, f, scale, dx, dy, dz)
        setWorld(d.mWorldIT, r, u, f, scale, dx, dy, dz)
        local user = d.drawUser
        user[0], user[1], user[2], user[3] = shown.share, radius, now, strength
        user[4], user[5], user[6], user[7] = ax, ay, az, start
        user[8] = shown.to - shown.from
        pass:drawMesh(part.mesh)
    end
end

local function render(_, blendMode)
    if blendMode ~= BlendMode.Alpha or not system or not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
    local m = ScaleConfig:toGameUnits(1, "starSystem")
    local now = Engine:getTime() % 1000
    local pass
    for _, shown in pairs(system.shown) do
        local body = Registry:hasEntity(shown.entity) and bodyOf(shown.entity)
        if body then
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
                    pass:setPipeline(Pipelines.get(shader, Pipelines.Alpha))
                end
                local a = shown.axis == 0 and rot:getRight() or shown.axis == 1 and rot:getUp() or rot:getForward()
                local k = (shown.axis == 2 and -1 or 1) / scale
                local ax, ay, az = a.x * k, a.y * k, a.z * k
                local start = dx * ax + dy * ay + dz * az + shown.from
                local radius = body:getBoundingRadius() / scale
                drawHull(pass, shown.entity, shown, eye, radius, now, strength, ax, ay, az, start)
                for _, part in ipairs(shown.parts) do
                    if Registry:hasEntity(part) then
                        drawHull(pass, part, shown, eye, radius, now, strength, ax, ay, az, start)
                    end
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
            local entry = self.shown[site.id]
            local meshes = hull:getMeshes()
            if not entry and meshes and meshes[1] then
                local axis, from, to = longestAxis(meshes)
                entry = { entity = site, parts = partsOf(site), axis = axis, from = from, to = to }
            end
            if entry then
                entry.share = ConstructionSites.share(site)
                shown[site.id] = entry
            end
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
    self.drawer = Entity.Create("ConstructionSites", Rendering.Render(render, { BlendMode.Alpha }))
end

---Forgets the sites shown and the render entity (the system or the game ended).
function ConstructionRenderSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer, self.shown, self.untilLook = nil, {}, 0
end

return ConstructionRenderSystem()
