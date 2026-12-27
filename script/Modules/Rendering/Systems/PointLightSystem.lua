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
local Primitive = require("Shared.Generation.Meshes.Primitive")

local pointLightMarkerMesh
local pointLightMarkerShader
local DrawBlock

-- Where an entity light is, read into one Position (`appendValues` copies it)
local entityPos = Position()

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

-- The frame's lights, kept between frames with their records (`records[i]` is `lights[i]` while in
-- use): a battle has hundreds of shot lights, and new tables, colours and positions for each of them
-- every frame were most of the renderer's garbage.
local lightsOfFrame = {}
local records = {}
local clearTable = require("table.clear")

---The red, green and blue of a colour given as r, g, b or x, y, z (nil when it has none).
local function colorOf(color)
    if not color then
        return nil
    end
    local red = color.r ~= nil and color.r or color.x
    local green = color.g ~= nil and color.g or color.y
    local blue = color.b ~= nil and color.b or color.z
    if red == nil or green == nil or blue == nil then
        return nil
    end
    return red, green, blue
end

-- How far a light given no radius reaches (100 m). The point light shader lights a light with no
-- radius everywhere, fading only with its distance: a bolt's light would light the system.
local UNBOUNDED_REACH = require("Config.Gen.UniverseScaleConfig"):toGameUnits(100, "starSystem")

---@class PointLightSystem
---@overload fun(): PointLightSystem
local PointLightSystem = Class("PointLightSystem", function() end)

---A light at `position` (none without one, or dark): `id` the entity's (or another source's) id, a
---radius of 0 the bounded reach.
---@param lights table[]
---@param id integer
---@param position Vec3f|Position|nil
---@param color table|nil Vec3f or r, g, b
---@param radius number
---@param intensity number
---@param limited boolean|nil whether it lights a surface up to a limit (`PointLightComponent:setLimited`)
---@param dim number|nil how much of its light is left (`PointLightComponent:setDim`; default 1)
---@param sourceIndex integer|nil
---@param sourceCount integer|nil
local function appendValues(lights, id, position, color, radius, intensity, limited, dim, sourceIndex, sourceCount)
    if not position then
        return
    end
    radius = math.max(0, radius)
    if radius <= 0 then radius = UNBOUNDED_REACH end
    dim = dim or 1
    intensity = math.max(0, intensity) * dim
    local red, green, blue = colorOf(color)
    if not red or intensity <= 0 then
        return
    end

    local index = #lights + 1
    local record = lights == lightsOfFrame and records[index] or nil
    if not record then
        record = { pos = Position(), color = Vec3f() }
        if lights == lightsOfFrame then records[index] = record end
    end
    record.entityId = id
    record.sourceIndex = sourceIndex
    record.sourceCount = sourceCount
    record.pos.x, record.pos.y, record.pos.z = position.x, position.y, position.z
    record.color.x, record.color.y, record.color.z = red, green, blue
    record.radius = radius
    record.intensity = intensity
    -- 0 without a limit, else what is left of it
    record.limited = limited and dim or 0
    lights[index] = record
end

---@param lights table[]
---@param entity Entity
---@param component PointLightComponent
---@param position Vec3f|nil
---@param source table|nil
---@param sourceIndex integer
---@param sourceCount integer
local function appendLight(lights, entity, component, position, source, sourceIndex, sourceCount)
    if source and source.enabled == false then
        return
    end
    appendValues(lights, entity.id, position, (source and source.color) or component:getColor(),
        (source and source.radius) or component:getRadius(), (source and source.intensity) or component:getIntensity(),
        component:isLimited(), component:getDim(), sourceIndex, sourceCount)
end

---@param dt number
function PointLightSystem:advance(dt)
    if not dt or dt <= 0 then
        return
    end

    for _, source in ipairs(LightManager.lightSources) do
        if source.advanceLights then source:advanceLights(dt) end
    end

    local expired = {}
    for entity, effect in Registry:view(Rendering.LightEffect) do
        if entity:isValid() then
            effect.remaining = effect.remaining - dt
            local pointLight = entity:get(Rendering.PointLight)
            if pointLight then
                effect.baseDim = effect.baseDim or pointLight:getDim()
                local fade = 1
                if effect.lightS then
                    fade = math.max(0, 1 - (effect.duration - effect.remaining) / math.max(effect.lightS, 1e-3))
                elseif effect.fadeOutDuration > 0 then
                    fade = math.min(1, math.max(0,
                        effect.remaining / effect.fadeOutDuration))
                end
                pointLight:setDim(effect.baseDim * fade)
            end
            local v = effect.velocity
            local transform = v and entity:get(Physics.Transform)
            if transform then
                local pos = transform:getPos()
                transform:setPos(Position(pos.x + v.x * dt, pos.y + v.y * dt, pos.z + v.z * dt))
            end
            if effect.remaining <= 0 then
                table.insert(expired, entity)
            end
        end
    end

    for _, entity in ipairs(expired) do
        if entity:isValid() then
            Registry:destroyEntity(entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
end

---@return table[]
function PointLightSystem:collect()
    local lights = lightsOfFrame
    clearTable(lights)
    for entity, component in Registry:view(Rendering.PointLight) do
        local enabled = component.isEnabled
            and component:isEnabled()
            or component.enabled == true
        if enabled then
            local sources = component.getSources and component:getSources() or nil
            if sources and #sources > 0 then
                local sourceCount = #sources
                for sourceIndex, source in ipairs(sources) do
                    local position = source.position or source.pos or getEntityPosition(entity)
                    appendLight(lights, entity, component, position,
                        source, sourceIndex, sourceCount)
                end
            else
                appendLight(lights, entity, component, getEntityPosition(entity),
                    nil, 1, 1)
            end
        end
    end
    -- The lights that are not entities' (shots in flight, muzzles)
    for _, source in ipairs(LightManager.lightSources) do
        source:appendLights(lights, appendValues)
    end
    return lights
end

---@param dt number|nil
---@return table[]
function PointLightSystem:update(dt)
    self:advance(dt or 0)
    local lights = self:collect()
    LightManager:setPointLights(lights)
    return lights
end

---@param blendMode any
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
            local d = pass:alloc(DrawBlock)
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
