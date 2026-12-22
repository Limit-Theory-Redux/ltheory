---Point-light lifecycle for the current frame.
---advance() ages LightEffect entities (fade-out, then expiry), collect()
---gathers enabled PointLight components (including multi-source lights)
---and update() publishes them to LightManager for RenderCoreSystem and
---shaders. renderDiagnostics() draws debug markers when diagnostics are on.
local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local LightManager = require("Modules.Rendering.Managers.LightManager")
local Pipelines = require("Render.Pipelines")
local Units = require("Shared.Units")
local Primitive = require("Shared.Gen.Primitive")

local okClear, clearTable = pcall(require, "table.clear")
if not okClear or type(clearTable) ~= "function" then
    ---@generic T
    ---@param t T[]
    clearTable = function(t)
        for i = #t, 1, -1 do
            t[i] = nil
        end
    end
end

---@type Mesh
local pointLightMarkerMesh
---@type Shader
local pointLightMarkerShader
---@type ShaderBlockType
local DrawBlock

-- Module-local scratch and pools reused across frames to avoid per-frame
-- table and FFI vector allocations during battles with many transient lights.
---@type Position
local entityPos = Position()
---@type PointLightData[]
local lightsOfFrame = {}
---@type PointLightData[]
local records = {}
---@type Entity[]
local expired = {}

---@type ffi.ctype*?
local colorType
---@type ffi.ctype*?
local vec3fType
---@type ffi.ctype*?
local vec4fType

---@param entity Entity|nil
---@return Position|nil
local function getEntityPosition(entity)
    if not entity or (entity.isValid and not entity:isValid()) then
        return nil
    end

    local rigidBodyComponent = entity:get(Physics.RigidBody)
    local rigidBody = rigidBodyComponent and rigidBodyComponent:getRigidBody()
    if rigidBody and rigidBody.getPos then
        return rigidBody:getPos(entityPos)
    end

    local transform = entity:get(Physics.Transform)
    return transform and transform.getPos and transform:getPos() or nil
end

---@param color ColorLike|nil
---@return number|nil, number|nil, number|nil
local function colorOf(color)
    if not color then
        return nil
    end
    if type(color) == "cdata" then
        colorType = colorType or ffi.typeof("Color")
        if ffi.istype(colorType, color) then
            return color.r, color.g, color.b
        end
        vec4fType = vec4fType or ffi.typeof("Vec4f")
        if ffi.istype(vec4fType, color) then
            return color.x, color.y, color.z
        end
        vec3fType = vec3fType or ffi.typeof("Vec3f")
        if ffi.istype(vec3fType, color) then
            return color.x, color.y, color.z
        end
        return nil
    elseif type(color) == "table" then
        local red = color.r ~= nil and color.r or (color.x ~= nil and color.x or color[1])
        local green = color.g ~= nil and color.g or (color.y ~= nil and color.y or color[2])
        local blue = color.b ~= nil and color.b or (color.z ~= nil and color.z or color[3])
        if red ~= nil and green ~= nil and blue ~= nil then
            return red, green, blue
        end
    end
    return nil
end

---@class PointLightSystem
---@field UNBOUNDED_REACH gameunit
---@overload fun(): PointLightSystem
local PointLightSystem = Class("PointLightSystem", function() end)

-- Zero-radius lights disable distance attenuation in point.glsl (radiusAttenuation = 1.0).
-- Clamp non-positive radii to a finite 2 km fallback so stray zero-radius lights stay local.
local UNBOUNDED_REACH = Units.km(2)
PointLightSystem.UNBOUNDED_REACH = UNBOUNDED_REACH

---@param lights PointLightData[]
---@param entity Entity
---@param component PointLightComponent
---@param position Position|nil
---@param source PointLightSource|nil
---@param sourceIndex integer
---@param sourceCount integer
local function appendLight(lights, entity, component, position, source, sourceIndex, sourceCount)
    if not position or (source and source.enabled == false) then
        return
    end

    local radius = math.max(0, (source and source.radius) or component:getRadius() or 0)
    if radius <= 0 then
        radius = UNBOUNDED_REACH
    end
    local intensity = math.max(0, (source and source.intensity) or component:getIntensity())
    if intensity <= 0 then
        return
    end
    local red, green, blue = colorOf((source and source.color) or component:getColor())
    if not red or not green or not blue then
        return
    end

    local index = #lights + 1
    local record = records[index]
    if not record then
        record = {
            pos = Position(),
            color = Vec3f(),
            radius = 0,
            intensity = 0,
        }
        records[index] = record
    end

    record.entityId = entity.id
    record.sourceIndex = sourceIndex
    record.sourceCount = sourceCount
    record.pos.x, record.pos.y, record.pos.z = position.x, position.y, position.z
    record.color.x, record.color.y, record.color.z = red, green, blue
    record.radius = radius
    record.intensity = intensity
    lights[index] = record
end

---@param dt number
function PointLightSystem:advance(dt)
    if not dt or dt <= 0 then
        return
    end

    clearTable(expired)
    for entity, effect in Registry:view(Rendering.LightEffect) do
        if entity:isValid() then
            effect.remaining = effect.remaining - dt
            local pointLight = entity:get(Rendering.PointLight)
            if pointLight then
                effect.baseIntensity = effect.baseIntensity
                    or pointLight:getIntensity()
                local fade = 1
                if effect.fadeOutDuration > 0 then
                    fade = math.min(1, math.max(0,
                        effect.remaining / effect.fadeOutDuration))
                end
                pointLight:setIntensity(effect.baseIntensity * fade)
            end
            if effect.remaining <= 0 then
                expired[#expired + 1] = entity
            end
        end
    end

    for _, entity in ipairs(expired) do
        if entity:isValid() then
            Registry:destroyEntity(entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
    clearTable(expired)
end

---@return PointLightData[]
function PointLightSystem:collect()
    clearTable(lightsOfFrame)
    for entity, component in Registry:view(Rendering.PointLight) do
        local enabled = component.isEnabled
            and component:isEnabled()
            or component.enabled == true
        if enabled then
            ---@cast component PointLightComponent
            local sources = component.getSources and component:getSources() or nil
            if sources and #sources > 0 then
                local sourceCount = #sources
                for sourceIndex, source in ipairs(sources) do
                    local position = source.position or source.pos or getEntityPosition(entity)
                    appendLight(lightsOfFrame, entity, component, position,
                        source, sourceIndex, sourceCount)
                end
            else
                appendLight(lightsOfFrame, entity, component, getEntityPosition(entity),
                    nil, 1, 1)
            end
        end
    end
    for _, list in pairs(LightManager:getSourceLights()) do
        for _, light in ipairs(list) do
            if light.intensity > 0 then lightsOfFrame[#lightsOfFrame + 1] = light end
        end
    end
    return lightsOfFrame
end

---@param dt number|nil
---@return PointLightData[]
function PointLightSystem:update(dt)
    self:advance(dt or 0)
    local lights = self:collect()
    LightManager:setPointLights(lights)
    return lights
end

---@param blendMode BlendMode
---@param eye Position|nil
function PointLightSystem:renderDiagnostics(blendMode, eye)
    if blendMode ~= BlendMode.Additive
        or not LightManager:isDiagnosticsEnabled()
    then
        return
    end

    local lights = LightManager:getPointLights()
    if #lights == 0 then
        return
    end

    if not pointLightMarkerMesh then
        pointLightMarkerMesh = Primitive.Billboard(-1, -1, 1, 1)
        pointLightMarkerShader = Cache.Shader("billboard/quad_draw", "effect/pulsehead_draw")
        DrawBlock = pointLightMarkerShader:blockType("DrawBlock")
    end

    eye = eye or CameraManager:getEye()
    -- Two additive sprites per light (a halo and a core), each with its own
    -- draw block: the transform and the sprite parameters.
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(pointLightMarkerShader, Pipelines.Additive))
    for _, light in ipairs(lights) do
        local position = light.pos:relativeTo(eye)
        local markerSize = math.max(0.12, math.min(0.35, (light.radius or 0.18) * 0.85))
        for layer = 1, 2 do
            local d = pass:alloc(DrawBlock) --[[@as DrawBlockData]]
            local m = d.mWorld
            m[0], m[5], m[10], m[15] = 1, 1, 1, 1
            m[12], m[13], m[14] = position.x, position.y, position.z
            local user = d.drawUser
            user[0], user[1], user[2] = light.color.x, light.color.y, light.color.z
            if layer == 1 then
                user[3], user[4] = 0.35, markerSize * 2.2 -- alpha, size
            else
                user[3], user[4] = 1.0, markerSize
            end
            pass:drawMesh(pointLightMarkerMesh)
        end
    end
end

return PointLightSystem()
