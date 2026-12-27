local PhysicsComponents = require("Modules.Physics.Components")
local CameraManager     = require("Modules.Cameras.Managers.CameraManager")
local Pipelines         = require("Render.Pipelines")
local ScaleConfig       = require("Config.Gen.UniverseScaleConfig")
local PlanetMaterials   = require("Shared.Rendering.PlanetMaterials")
local RenderCoreSystem  = require("Modules.Rendering.Systems.RenderCoreSystem")
local ExposureManager   = require("Modules.Rendering.Managers.ExposureManager")
local PlanetClouds      = require("Modules.CelestialObjects.PlanetClouds")

-- The flare adds onto the pass it is drawn in.
---@type PipelineState
local flareState = { vertex = VertexLayout.Fullscreen, blend = BlendMode.Additive }
local paramsType

local DEFAULT_COLOR = { 1.0, 0.9, 0.7 }

--- LensFlareSystem — renders screen-space lens flare for a bright light source.
--- Handles projection, graded occlusion (the scene's depth, and the planets' exact cover), strength and
--- rendering.
--- General entry point: drawAt(worldPos, opts) works for any bright source
--- (explosion flash, muzzle flash); drawStar(star, occluders) gives a star the
--- flare of its own look and light.
---@class LensFlareSystem
local LensFlareSystem = {}

-- Whether what the scene has drawn hides a flare, by its depth; the planets' and moons' cover counts either way.
LensFlareSystem.depthHides = true

---@class LensFlareOptions
---@field color number[]|nil { r, g, b } tint (default 1.0, 0.9, 0.7)
---@field intensity number|nil multiplier on the computed intensity (default 1)
---@field strength number|nil the flare's strength itself, in place of the one from the distance (`maxDist`)
---@field maxDist number|nil no flare beyond this distance (default 5000000)
---@field occluders table|nil array of { entity = Entity } that can hide the light
---@field radius number|nil the light's own radius (world units): an occluder hides the share of its disc it covers
---@field clear number|nil how far short of the light (world units) the scene's depth doesn't hide it: what the
---light is or sits in (default its radius)
---@field ghosts number|nil 0-1, the ghost chain's strength (default 1)
---@field halo number|nil 0-1, the arc's across from the light (default 1)
---@field streak number|nil 0-1, the anamorphic streak's length and width (default 1)
---@field streakTint number[]|nil { r, g, b } the anamorphic streak's colour (default: the tint)
---@field spikes number|nil 0-1, the starburst round the light (default 0)
---@field veil number|nil 0-1, the veiling glare over the frame (default 0)
---@field glowWidth number|nil how far from a small light its glow is down to half, in screen heights (default, and at
---most, `GLOW_WIDTH`)
---@field beyondClouds boolean|nil whether a planet's clouds, where the eye is under or among them, hide it

-- How far from a small light the glow round it is down to half, in screen heights.
local GLOW_WIDTH = math.sqrt(1 / 300)

local function smoothstep(a, b, x)
    local t = Math.Clamp((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
end

---The share of a disc of angular radius `a` that a disc of angular radius `b` covers, their centres `t`
---apart (radians; small angles, as flat circles).
---@param a number
---@param b number
---@param t number
---@return number 0..1
function LensFlareSystem.covered(a, b, t)
    if t >= a + b then return 0 end
    if t <= math.abs(a - b) then return b >= a and 1 or (b * b) / (a * a) end
    local a2, b2, t2 = a * a, b * b, t * t
    local alpha = math.acos(Math.Clamp((t2 + a2 - b2) / (2 * t * a), -1, 1))
    local beta = math.acos(Math.Clamp((t2 + b2 - a2) / (2 * t * b), -1, 1))
    local kite = math.sqrt(math.max(0, (-t + a + b) * (t + a - b) * (t - a + b) * (t + a + b)))
    return Math.Clamp((a2 * alpha + b2 * beta - 0.5 * kite) / (math.pi * a2), 0, 1)
end

-- A light smaller than this (radians) is taken as this large for its cover: the flare fades over the
-- few pixels an occluder's limb takes to cross it, with no pop.
local MIN_LIGHT_RADIUS = 0.0015

---The share of the light's disc (`angular` radius, direction `lightDir`, `dist` away) the occluders leave.
local function visibleShare(occluders, camPos, lightDir, dist, angular)
    local visible = 1
    local a = math.max(angular, MIN_LIGHT_RADIUS)
    for _, entry in ipairs(occluders or {}) do
        local entTransform = entry.entity:get(PhysicsComponents.Transform)
        if entTransform then
            local toCam = entTransform:getPos():relativeTo(camPos)
            local entDist = toCam:length()
            -- Only objects between camera and light
            if entDist > 10 and entDist < dist then
                local entDir = toCam:normalize()
                local dot = lightDir.x * entDir.x + lightDir.y * entDir.y + lightDir.z * entDir.z
                if dot > 0.9 then
                    local b = math.asin(Math.Clamp((entTransform:getScale() or 0) / entDist, 0, 1))
                    local t = math.acos(Math.Clamp(dot, -1, 1))
                    visible = visible * (1 - LensFlareSystem.covered(a, b, t))
                    if visible <= 0 then return 0 end
                end
            end
        end
    end
    return visible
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

    -- Project to screen (in front of the camera only). A light at the camera itself (the camera at a
    -- star's centre, as while a camera takes its place) has no direction to flare in.
    local rel = worldPos:relativeTo(camPos)
    local dist = rel:length()
    if not (dist > 1e-6) then return end
    local sx, sy, along = CameraManager:projectDirection(rel, Window:width() / Window:height())
    if along <= 0 then return end

    -- Normalized screen position [0, 1]
    local screenU = (sx + 1) * 0.5
    local screenV = (1 - sy) * 0.5

    -- Only draw if reasonably on screen
    if screenU < -0.5 or screenU > 1.5 or screenV < -0.5 or screenV > 1.5 then return end

    local strength
    if opts.strength then
        strength = opts.strength
    else
        local maxDist = opts.maxDist or 5000000
        if dist > maxDist then return end
        -- Distance falloff: quadratic
        local distFactor = 1.0 - (dist / maxDist)
        strength = distFactor * distFactor * 1.5
    end

    -- Occlusion: the share of the light's disc no occluder covers.
    local angular = opts.radius and math.asin(Math.Clamp(opts.radius / dist, 0, 1)) or 0
    local visible = visibleShare(opts.occluders, camPos, rel:normalize(), dist, angular)
    if visible <= 0 then return end

    -- Look-at factor: stronger when centered on screen
    local screenCenterDist = math.sqrt((screenU - 0.5) ^ 2 + (screenV - 0.5) ^ 2)
    local lookAtFactor = Math.Clamp(1.0 - screenCenterDist * 2.0, 0.05, 1.0)
    lookAtFactor = lookAtFactor * lookAtFactor
    -- The streak runs across the frame wherever the light stands in it
    local streakFactor = Math.Clamp(1.0 - screenCenterDist * 0.8, 0.5, 1.0)

    -- Fade at screen edges
    local edgeFade = Math.Clamp(1.0 - math.max(
        math.max(0, math.abs(screenU - 0.5) - 0.45) * 10,
        math.max(0, math.abs(screenV - 0.5) - 0.45) * 10
    ), 0, 1)
    local intensity = strength * visible * lookAtFactor * edgeFade
    local streakLight = strength * visible * streakFactor * edgeFade
    local veil = (opts.veil or 0) * visible

    if streakLight < 0.01 and veil < 0.01 then return end

    -- Draw lens flare: one additive fullscreen quad in the open pass
    local resX, resY = Window:width(), Window:height()
    local tint = opts.color or DEFAULT_COLOR
    local streakTint = opts.streakTint or tint
    local shader = Cache.Shader('filter/lensflare', 'filter/lensflare')
    paramsType = paramsType or shader:blockType('Params')
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, flareState))
    local p = pass:alloc(paramsType)
    local gain = opts.intensity or 1.0
    p.lightPos.x, p.lightPos.y = screenU, screenV
    p.lightColor.x, p.lightColor.y, p.lightColor.z = tint[1], tint[2], tint[3]
    p.streakColor.x, p.streakColor.y, p.streakColor.z = streakTint[1], streakTint[2], streakTint[3]
    p.intensity = intensity * gain
    p.streakLight = streakLight * gain
    p.screenSize.x, p.screenSize.y = resX, resY
    p.ghosts = opts.ghosts or 1.0
    p.halo = opts.halo or 1.0
    p.streak = opts.streak or 1.0
    p.spikes = opts.spikes or 0.0
    -- Its apparent radius in screen heights, for the size of its glow
    local tanHalfFov = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    p.size = math.tan(angular) / (2 * tanHalfFov)
    p.veil = veil * gain
    local clouds = opts.beyondClouds and PlanetClouds.screen or nil
    p.behind = clouds and 1 or 0
    -- The scene's depth is of the view before any lens projection: the light's place and size there
    local rx, ry = CameraManager:projectDirection(rel, resX / resY, true)
    local depth = self.depthHides and RenderCoreSystem:sceneDepth()
    p.depthTest = depth and 1 or 0
    p.depthAt.x, p.depthAt.y = (rx + 1) * 0.5, (ry + 1) * 0.5
    p.depthRadius = p.size
    local clear = opts.clear or (opts.radius or 0) * 1.1
    p.depthLimit = math.max(dist - clear - dist * 1e-3, 0)
    p.visible = visible
    p.glowWidth = math.min(opts.glowWidth or GLOW_WIDTH, GLOW_WIDTH)
    local empty = PlanetMaterials.emptyClouds():mipView(0)
    pass:setInputs(depth or empty, Samplers.Point, clouds and clouds:mipView(0) or empty, Samplers.Point)
    pass:drawFullscreen()
end

-- A star's flare (`drawStar`), by its light at the camera: its flux, L / d^2 in solar constants.
-- Strength: STRENGTH_AT_SUN at the Sun's light at 1 AU, STRENGTH_PER_DECADE more for each tenfold flux,
-- at most STRENGTH_MAX; and up to STRENGTH_NEAR more as its disc grows from NEAR_FROM to NEAR_TO
-- radians in radius.
local STRENGTH_AT_SUN, STRENGTH_PER_DECADE, STRENGTH_MAX = 0.45, 0.3, 2.0
local STRENGTH_NEAR, NEAR_FROM, NEAR_TO = 0.6, 0.004, 0.08
-- The veiling glare: growing as its disc's radius grows from VEIL_FROM to VEIL_TO radians; then, as the
-- exposure adapts to a disc filling the view (ADAPT_FROM to ADAPT_TO radians), the glare falls to
-- VEIL_ADAPTED of its peak and the flare to FLARE_ADAPTED of its strength (they are drawn after the tone
-- curve), and the exposure to ADAPTED_DISC over its disc's luminance (its surface's brightness,
-- `PlanetMaterials.starGlow`, at least GLOW_FLOOR, times its colour's luminance, at least LUMA_FLOOR: a dim
-- red disc's brightest channel is what clips), at least ADAPT_MIN: its colour and detail show under the glare.
local VEIL_FROM, VEIL_TO, VEIL_ADAPTED = 0.02, 0.12, 0.05
local ADAPT_FROM, ADAPT_TO, FLARE_ADAPTED = 0.1, 0.5, 0.2
local ADAPTED_DISC, ADAPT_MIN, GLOW_FLOOR, LUMA_FLOOR = 0.08, 0.05, 0.9, 0.6
-- The anamorphic streak's tint: its own colour mixed toward the lens coating's blue by up to this share
-- (at the longest streak).
local LENS_BLUE, STREAK_BLUE = { 0.55, 0.72, 1.0 }, 0.4

local starOptions = { color = { 1, 1, 1 }, streakTint = { 1, 1, 1 } }

---The options of a star's flare that come from its look and its strength (`starOptions`, reused).
---@param look StarLookValues
---@param strength number
---@return LensFlareOptions
local function optionsOf(look, strength)
    local c = look.color
    local o = starOptions
    o.color[1], o.color[2], o.color[3] = c.x, c.y, c.z
    local streak = look.streak or 0.5
    local blue = STREAK_BLUE * streak
    o.streakTint[1] = c.x + (LENS_BLUE[1] - c.x) * blue
    o.streakTint[2] = c.y + (LENS_BLUE[2] - c.y) * blue
    o.streakTint[3] = c.z + (LENS_BLUE[3] - c.z) * blue
    o.strength = strength
    -- A photo's streaks (`photoFx.streak`) are the star's too
    o.streak = streak * Math.Clamp(0.5 + 0.5 * strength, 0, 1.2) * math.min(RenderCoreSystem:streakShare(), 2)
    o.spikes = (look.spikes or 0) * Math.Clamp(strength - 0.2, 0, 1)
    o.ghosts = Math.Clamp(strength - 0.3, 0, 1.2)
    o.halo = Math.Clamp(strength - 0.7, 0, 1)
    o.veil, o.occluders, o.clear, o.beyondClouds, o.glowWidth = 0, nil, nil, false, nil
    return o
end

---The flare of a star that is no entity of the scene, by its look, at `pos` on the way to it: whatever the scene has
---nearer to the eye than that hides it.
---@param pos Position
---@param radius number how large its disc looks there
---@param clear number how far short of `pos` the scene's depth doesn't hide it
---@param look StarLookValues
---@param strength number
---@param share number how much of it shows (0..1)
---@param glowWidth number|nil as in `LensFlareOptions`
function LensFlareSystem:drawStarAt(pos, radius, clear, look, strength, share, glowWidth)
    -- No light comes from a black hole's middle, where the flare would sit
    if look.style == 2 or strength * share < 0.01 then return end
    local o = optionsOf(look, strength)
    o.intensity, o.radius, o.clear, o.glowWidth = share, radius, clear, glowWidth
    self:drawAt(pos, o)
end

---A star's lens flare, from its look (`StarLook`) and its light at the camera: its black body's colour,
---its strength by its flux at the camera and its disc's apparent size, its anamorphic streak's length and
---tint and its diffraction spikes by its look, the ghosts and the halo with its strength, its bursts (a
---magnetar's) as its surface's; veiling glare over the frame as its disc grows, and the exposure adapting
---to a disc filling the view (`RenderCoreSystem:adaptToStar`; a brown dwarf's keeps it from brightening,
---`ExposureManager:holdBrightening`). Whatever the scene has drawn in front hides the share of its disc it
---covers (a planet or a moon exactly), and the clouds and the ground of a world the eye is on what they do.
---@param star Entity the star (its `Gen.Star` look, `Luminosity`, `Transform`)
---@param occluders table|nil array of { entity = Entity } that can hide it
---@param exposureOnly boolean|nil only the exposure adapts to it: no flare and no glare
---@param share number|nil how much of its flare and glare shows (0..1, default all)
function LensFlareSystem:drawStar(star, occluders, exposureOnly, share)
    if not star then return end
    local Celestial = require("Modules.CelestialObjects.Components")
    local transform = star:get(PhysicsComponents.Transform)
    local gen = star:get(Celestial.Gen.Star)
    if not (transform and gen) then return end
    local camEntity = CameraManager:getActiveCameraEntity()
    local camTransform = camEntity and camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return end

    local look = gen:getLook()
    -- No light comes from a black hole's middle, where the flare would sit
    if look.style == 2 then return end
    local lumCmp = star:get(Celestial.Luminosity)
    local luminosity = lumCmp and lumCmp:getLuminosity() or 1
    local pos = transform:getPos()
    local radius = transform:getScale() or 0
    local dist = math.max(pos:distance(camTransform:getPos()), radius * 1.0001, 1e-6)
    local au = dist / ScaleConfig:auToGameUnits(1)
    local flux = luminosity / (au * au)
    local angular = math.asin(Math.Clamp(radius / dist, 0, 1))

    local strength = STRENGTH_AT_SUN + STRENGTH_PER_DECADE * math.log10(math.max(flux, 1e-12))
    strength = strength + STRENGTH_NEAR * smoothstep(NEAR_FROM, NEAR_TO, angular)
    -- A burst (a magnetar's, a young star's), in step with its surface's (`material/star.glsl`).
    if (look.flares or 0) > 0 then
        local t, seed = Engine:getTime(), look.seed or 0
        local burst = math.max(0, math.sin(t * 0.23 + seed * 40) * math.sin(t * 0.61 + seed * 13))
        strength = strength * (1 + 3 * look.flares * burst ^ 6)
    end
    local adapted = smoothstep(ADAPT_FROM, ADAPT_TO, angular)
    if adapted > 0 and look.style == 1 then
        -- A brown dwarf glows too dimly to adapt to: it stays as dim as it is, and so does the sky round it
        ExposureManager:holdBrightening(adapted)
    elseif adapted > 0 then
        local k = look.color
        local luma = math.max(0.2126 * k.x + 0.7152 * k.y + 0.0722 * k.z, LUMA_FLOOR)
        local disc = math.max(PlanetMaterials.starGlow(look), GLOW_FLOOR) * luma
        local want = Math.Clamp(ADAPTED_DISC / disc, ADAPT_MIN, 1)
        RenderCoreSystem:adaptToStar(1 + (want - 1) * adapted)
    end
    if exposureOnly then return end
    strength = Math.Clamp(strength, 0, STRENGTH_MAX) * (1 - (1 - FLARE_ADAPTED) * adapted)
    local veil = smoothstep(VEIL_FROM, VEIL_TO, angular) * (1 - (1 - VEIL_ADAPTED) * adapted)
    if strength < 0.01 and veil < 0.01 then return end

    local o = optionsOf(look, strength)
    o.beyondClouds = true
    o.veil = veil
    o.intensity = share or 1
    o.radius = radius
    o.occluders = occluders
    self:drawAt(pos, o)
end

--- Entity-bound wrapper: project the entity's transform position.
---@param lightEntity Entity The bright object
---@param occluders table|nil Array of { entity = Entity } entries that can occlude the light
---@param maxDist number|nil Maximum distance for flare visibility
---@param opts LensFlareOptions|nil extra drawAt options (color, intensity, ghosts, halo)
function LensFlareSystem:draw(lightEntity, occluders, maxDist, opts)
    if not lightEntity then return end
    local lightTransform = lightEntity:get(PhysicsComponents.Transform)
    if not lightTransform then return end
    opts = opts or {}
    opts.occluders = occluders
    if maxDist then opts.maxDist = maxDist end
    self:drawAt(lightTransform:getPos(), opts)
end

return LensFlareSystem
