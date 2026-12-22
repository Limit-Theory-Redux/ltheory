local PhysicsComponents = require("Modules.Physics.Components")
local CameraManager     = require("Modules.Cameras.Managers.CameraManager")
local Pipelines         = require("Render.Pipelines")
local RenderCoreSystem  = require("Modules.Rendering.Systems.RenderCoreSystem")

-- The flare adds onto the pass it is drawn in.
---@type PipelineState
local flareState = { vertex = VertexLayout.Fullscreen, blend = BlendMode.Additive }
---@type ShaderBlockType
local paramsType

local DEFAULT_COLOR = Color(1.0, 0.9, 0.7, 1.0)

--- LensFlareSystem — renders screen-space lens flare for a bright light source.
--- Handles projection, geometric occlusion, distance falloff, and rendering.
--- General entry point: drawAt(worldPos, opts) works for any bright source
--- (explosion flash, sun, muzzle flash); draw(entity, ...) is a thin
--- entity-bound wrapper over it.
local warnedNaN = false

---@class LensFlareSmoothing
---@field time TimeStamp the last frame it was drawn or hidden
---@field intensity number

---@class LensFlareSystem
---@field _smoothing table<string, LensFlareSmoothing> per `opts.key`
local LensFlareSystem = { _smoothing = {} }

---@class LensFlareOptions
---@field color ColorLike|nil tint (default 1.0, 0.9, 0.7)
---@field intensity number|nil multiplier on the computed intensity (default 1)
---@field maxDist number|nil no flare beyond this distance (default 5000000)
---@field occluders { entity: Entity }[]|nil array of { entity = Entity } that can hide the light
---@field ghosts number|nil 0-1, the ghost chain's strength (default 1)
---@field halo number|nil 0-1, the iris halo's strength (default 1)
---@field xStreak number|nil 0-1, the diagonal streaks (default: from the intensity)
---@field key string|nil which source's brightness to ease from frame to frame
--- (each needs its own: the sun and an explosion sharing one made the
--- sun's flare jump between their brightnesses); nil draws it as computed
---@field radius number|nil the source's own radius. With it, whatever the scene drew in front of the source hides
--- the flare, pixel for pixel (the scene's depth): the player's own hull, a rock, a station, which the occluders'
--- spheres miss or get wrong. Without it (an explosion inside the wreck it flashes from) only the occluders hide it.

--- How large `entity` is for hiding a light: its body's bounding radius, else
--- its transform's scale (planets and moons, whose scale is their radius).
---@param entity Entity
---@param transform TransformComponent
---@return number
local function occluderRadius(entity, transform)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then return rb:getBoundingRadius() end
    return transform:getScale() or 0
end

--- Draw lens flare for a world-space position (general API).
---@param worldPos Position world position of the bright source
---@param opts LensFlareOptions|nil
function LensFlareSystem:drawAt(worldPos, opts)
    opts = opts or {}
    if not worldPos then return end

    -- Get camera
    local camEntity = CameraManager:getActiveCameraEntity()
    if not camEntity then return end
    local camTransform = camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return end
    local camPos = camTransform:getPos()
    local camRot = CameraManager:getViewRot()

    -- Check if light is in front of camera
    local rel = worldPos:relativeTo(camPos)
    local camFwd = camRot:getForward()
    local dot = rel.x * camFwd.x + rel.y * camFwd.y + rel.z * camFwd.z
    if dot <= 0 then return end

    -- Project to screen
    local camRight = camRot:getRight()
    local camUp = camRot:getUp()
    local fovRad = math.rad(CameraManager:getFov())
    local tanHalfFov = math.tan(fovRad / 2)
    local aspect = Window:width() / Window:height()

    local sx = (rel.x * camRight.x + rel.y * camRight.y + rel.z * camRight.z) / (dot * tanHalfFov * aspect)
    local sy = (rel.x * camUp.x + rel.y * camUp.y + rel.z * camUp.z) / (dot * tanHalfFov)

    -- Normalized screen position [0, 1]
    local screenU = (sx + 1) * 0.5
    local screenV = (1 - sy) * 0.5

    -- Only draw if reasonably on screen
    if screenU < -0.5 or screenU > 1.5 or screenV < -0.5 or screenV > 1.5 then return end

    local maxDist = opts.maxDist or 1e9
    local dist = rel:length()
    -- Written so a NaN fails it: a position that is not a number gets past
    -- every comparison above (each is false), and normalising it asserts
    if not (dist > 1e-6 and dist <= maxDist) then
        if dist ~= dist and not warnedNaN then
            warnedNaN = true
            Log.Warn("LensFlareSystem: light or camera position is not a number " ..
                "(light %s, camera %s); flare skipped", tostring(worldPos), tostring(camPos))
        end
        return
    end

    -- Geometric occlusion: smoothly attenuate if an occluder disc grazes or covers
    -- the light's screen position (avoids hard 1-frame pop/flicker at planetary limbs).
    local occlusionVisibility = 1.0
    -- In scalars, so the pass over every labelled object makes no vectors;
    -- only one in line with the light (cos > 0.95) and nearer goes on
    local ldx, ldy, ldz = rel.x / dist, rel.y / dist, rel.z / dist
    local cx, cy, cz = camPos.x, camPos.y, camPos.z
    for _, entry in ipairs(opts.occluders or {}) do
        local entTransform = entry.entity:get(PhysicsComponents.Transform)
        if entTransform then
            ---@cast entTransform TransformComponent
            local entPos = entTransform:getPos()
            local tx, ty, tz = entPos.x - cx, entPos.y - cy, entPos.z - cz
            local along = tx * ldx + ty * ldy + tz * ldz
            -- Only objects between camera and light
            if along > 0 then
                local entDist = math.sqrt(tx * tx + ty * ty + tz * tz)
                local dotProduct = along / math.max(entDist, 1e-9)
                if entDist > 10 and entDist < dist and dotProduct > 0.95 then
                    -- Its body's radius where it has one: the transform's
                    -- scale is a model scale, far larger than a ship (so a
                    -- ship crossing the sun blotted it out in flickers)
                    local entScale = occluderRadius(entry.entity, entTransform)
                    local angularRadius = entScale / math.max(1, entDist)
                    if angularRadius > 0 then
                        local angularSep = math.acos(Math.Clamp(dotProduct, -1, 1))
                        local innerR = angularRadius * 0.94
                        local outerR = angularRadius * 1.08
                        if angularSep <= innerR then
                            occlusionVisibility = 0 -- fully behind this object
                            break
                        elseif angularSep < outerR then
                            local t = (angularSep - innerR) / (outerR - innerR)
                            occlusionVisibility = math.min(occlusionVisibility, t * t * (3.0 - 2.0 * t))
                        end
                    end
                end
            end
        end
    end

    -- Distance falloff: logarithmic so a star stays radiant across the entire
    -- star system (0.1 AU to 50+ AU) while intensifying dramatically up close.
    ---@type number
    local distFactor
    if opts.maxDist and opts.maxDist < 1e7 then
        distFactor = 1.0 - (dist / maxDist)
        distFactor = distFactor * distFactor
    else
        local logRatio = math.log(1.0 + dist / 50000.0) / math.log(1.0 + maxDist / 50000.0)
        distFactor = Math.Clamp(1.0 - logRatio * 0.55, 0.45, 1.0)
    end

    -- Look-at factor: strong when centered on screen, still luminous off-center
    local screenCenterDist = math.sqrt((screenU - 0.5) ^ 2 + (screenV - 0.5) ^ 2)
    local lookAtFactor = Math.Clamp(1.0 - screenCenterDist * 1.45, 0.18, 1.0)
    lookAtFactor = lookAtFactor * lookAtFactor

    local rawIntensity = lookAtFactor * distFactor * 2.2 * occlusionVisibility

    -- Fade at screen edges
    local edgeFade = Math.Clamp(1.0 - math.max(
        math.max(0, math.abs(screenU - 0.5) - 0.45) * 10,
        math.max(0, math.abs(screenV - 0.5) - 0.45) * 10
    ), 0, 1)
    rawIntensity = rawIntensity * edgeFade * (opts.intensity or 1.0)

    -- Cap rate of change of flare brightness so grazing planets/rings or
    -- panning across a star never causes rapid HDR brightness flickering.
    local intensity = rawIntensity
    local key = opts.key
    if key then
        local now = TimeStamp.Now()
        local state = self._smoothing[key]
        if state then
            local gap = now:getDifference(state.time)
            if gap < 0.25 then
                local dt = Math.Clamp(gap, 0.001, 0.05)
                local prev = state.intensity
                local maxDelta = 1.2 * dt
                local eased = prev + (rawIntensity - prev) * math.min(1.0, dt * 3.0)
                intensity = prev + Math.Clamp(eased - prev, -maxDelta, maxDelta)
            end
            state.time, state.intensity = now, intensity
        else
            self._smoothing[key] = { time = now, intensity = intensity }
        end
    end

    if intensity < 0.01 then return end
    local sceneDepth = RenderCoreSystem.buffers and RenderCoreSystem.buffers[Enums.BufferName.zBufferL]
    if not sceneDepth then return end

    -- Draw lens flare: one additive fullscreen quad in the open pass
    local resX = (RenderCoreSystem.ssResX and RenderCoreSystem.ssResX > 0) and RenderCoreSystem.ssResX or Window:width()
    local resY = (RenderCoreSystem.ssResY and RenderCoreSystem.ssResY > 0) and RenderCoreSystem.ssResY or Window:height()
    local tint = opts.color and Color.from(opts.color) or DEFAULT_COLOR
    local shader = Cache.Shader('fullscreen_ndc', 'filter/lensflare')
    paramsType = paramsType or shader:blockType('Params')
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, flareState))
    local p = pass:alloc(paramsType)
    p.lightPos.x, p.lightPos.y = screenU, screenV
    p.lightColor.x, p.lightColor.y, p.lightColor.z = tint.r, tint.g, tint.b
    p.intensity = intensity
    p.screenSize.x, p.screenSize.y = resX, resY
    p.xStreak = opts.xStreak or Math.Clamp((intensity - 0.2) * 1.6, 0.25, 1.0)
    p.ghosts = opts.ghosts or 1.0
    p.halo = opts.halo or 1.0
    -- The source's own surface is in the scene's depth too: only what is
    -- clear of it, toward the camera, covers it
    local radius = opts.radius
    p.coverBefore = radius and math.max(dist - radius * 1.5, dist * 0.5) or 0
    p.coverRadius = radius and math.max(0.45 * radius / (dist * tanHalfFov), 0.004) or 0
    pass:setInput(0, sceneDepth:mipView(0), Samplers.Point)
    pass:drawFullscreen()
end

--- Entity-bound wrapper: project the entity's transform position.
---@param lightEntity Entity The bright object (star)
---@param occluders { entity: Entity }[]|nil Array of { entity = Entity } entries that can occlude the light
---@param maxDist number|nil Maximum distance for flare visibility
---@param opts LensFlareOptions|nil extra drawAt options (color, intensity, ghosts, halo)
function LensFlareSystem:draw(lightEntity, occluders, maxDist, opts)
    if not lightEntity then return end
    local lightTransform = lightEntity:get(PhysicsComponents.Transform)
    if not lightTransform then return end
    opts = opts or {}
    opts.occluders = occluders
    opts.key = opts.key or tostring(lightEntity)
    if not opts.radius then
        local rbCmp = lightEntity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        opts.radius = rb and rb:getBoundingRadius() or lightTransform:getScale() or 0
    end
    if maxDist then opts.maxDist = maxDist end
    self:drawAt(lightTransform:getPos(), opts)
end

return LensFlareSystem
