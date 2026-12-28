--- Small pictures of what a setting changes, drawn into textures of their own through the renderer's post
--- effects, colour grade and tone curve with the values in force. In a UI component's build (outside any render
--- pass), each frame the picture shows:
---
---   PicturePreview.show(width, PicturePreview.scene)    -- the test scene, `width` GUI units wide, 16:9
---
--- The scene is the sky with its haze, a star, a ship near by, one far off and a dark one in clear space; the
--- screen setup's two marks are one ship of exact screen values on black or before white. Every picture is fitted
--- to the screen as the game's own is (include/screen_fit).
local Cache = require("Render.Cache")
local Pipelines = require("Render.Pipelines")

local PicturePreview = {}

-- Where the pictures look into the sky, and the tangent of half the angle across each.
PicturePreview.look = { 0.55, 0.12, -0.83 }
local SKY_HALF_WIDE = math.tan(math.rad(40))
local SCENE_HALF_WIDE = math.tan(math.rad(30))

-- The scene's ships in the camera's space (right, up, ahead; a hull is about 1 in radius): where each is and
-- where its nose and its back point.
local NEAR = { at = { -0.5, -0.05, 3.4 }, nose = { 0.75, 0, 0.66 }, up = { 0, 1, -0.45 }, kind = 1 }
local FAR = { at = { 2.9, 1.5, 13 }, nose = { -0.8, 0.05, 0.6 }, up = { 0, 1, -0.3 }, kind = 2 }
local DARK = { at = { 2.25, -1.3, 7.5 }, nose = { -0.9, 0, 0.45 }, up = { 0, 1, -0.3 }, kind = 3 }
-- The screen setup's ship: large in the middle. The dark mark's value is the "slightly lighter" stripe of the
-- black level signal of ITU-R BT.814, 2 % of the way from black to white: 5 of 255. The patches round the
-- marks: shade, radius and edge against the picture's height.
local MARK = { at = { 0, -0.05, 2.9 }, nose = { 0.8, 0.05, 0.45 }, up = { 0, 1, -0.5 }, kind = 3 }
local BRIGHT_MARK = { at = MARK.at, nose = MARK.nose, up = MARK.up, kind = 4 }
local DARK_MARK_VALUE = 5 / 255
local DARK_PATCH, BRIGHT_PATCH = { 0, 0.42, 0.35 }, { 1, 0.4, 0.3 }
-- The far ship's distance for the haze, world units; the dark one's light; the direction to the star.
local FAR_AWAY, DARK_LIGHT, TO_STAR = 700, 0.006, { -0.65, 0.5, -0.45 }
-- The star's place and radius in the picture, and the clear space round the dark ship: middle, radius, edge.
local STAR, CLEAR = { 0.1, 0.84, 0.028 }, { 0.76, 0.235, 0.2, 0.22 }
-- A star or a patch of clear space beside the picture.
local NOWHERE = { -9, -9, 0.01, 0.01 }
local SHIP_SEED = 1406

local kept -- { width, height, light, shown, ship, depth, shipDesc, zoom }
local ship -- the scene's hull once made: { mesh, paint, accent }
local making = false
local blocks, states = {}, nil

local function block(shader, name)
    blocks[name] = blocks[name] or shader:blockType('Params')
    return blocks[name]
end

local function pipelineStates()
    states = states or {
        fill = { vertex = VertexLayout.Fullscreen },
        mesh = { depthTest = true, depthWrite = true },
    }
    return states
end

---@param width integer
---@param height integer
local function targets(width, height)
    if not kept or kept.width ~= width or kept.height ~= height then
        kept = {
            width = width,
            height = height,
            light = Tex2D.Create(width, height, TexFormat.RGBA16F),
            shown = Tex2D.Create(width, height, TexFormat.RGBA8),
        }
    end
    return kept
end

---The camera's axes in the world for a picture looking along `PicturePreview.look`.
local function camera()
    local forward = Vec3f(PicturePreview.look[1], PicturePreview.look[2], PicturePreview.look[3]):normalize()
    local right = forward:cross(Vec3f(0, 1, 0)):normalize()
    return forward, right, right:cross(forward)
end

local function set(v, x, y, z, w)
    v.x, v.y, v.z = x, y, z
    if w then v.w = w end
end

---One full-screen pass into `target`, reading `src` point for point when given.
---@param src TexView|nil
local function fill(shaderName, name, target, params, src)
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local shader = Cache.Shader('fullscreen_ndc', shaderName)
    local pass = Renderer:beginPass(RenderCoreSystem:colorPassDesc('Preview.' .. name, target, 0, false))
    pass:setPipeline(Pipelines.get(shader, pipelineStates().fill))
    if src then pass:setInputs(src, Samplers.Point) end
    params(pass:alloc(block(shader, name)))
    pass:drawFullscreen()
    pass:finish()
end

---Makes the scene's hull, over frames in a task.
local function makeShip()
    if making then return end
    making = true
    require("Shared.Tools.FrameScheduler"):spawn("preview ship", function()
        local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")
        local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
        local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
        local style, kind = HullStyleDefs.styles.Industrial, require("Shared.Definitions.ShipKindDefs").Fighter
        local config = SpawnerSystem.hullConfigOf(kind, {})
        config.generation = HullStyleDefs.generationOf(style, kind.style or kind.name)
        config.scale = SpawnerSystem.scaleOf(config, SHIP_SEED)
        ship = {
            mesh = ShipGenerator:prepare(SHIP_SEED, Enums.ShipType.Fighter, config),
            paint = style.material.hullColor,
            accent = style.material.accentColor,
        }
    end)
end

local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

local function unit(a)
    local l = math.sqrt(dot(a, a))
    return { a[1] / l, a[2] / l, a[3] / l }
end

---@class PreviewHull
---@field mesh Mesh
---@field paint number[]
---@field accent number[]
---@field radius number|nil How large it is, for one that isn't about 1
---@field parts { mesh: Mesh, pivot: Vec3f }[]|nil Its moving parts, where they rest

---The ships of `places`, lit, into the picture's own layer.
---@param darkValue number what the flat ship (kind 3) is
---@param hull PreviewHull|nil The scene's own without one; `places` are in its radii
local function drawShips(t, gain, places, darkValue, hull)
    local ship = hull or ship
    if not t.ship then
        t.ship = Tex2D.Create(t.width, t.height, TexFormat.RGBA16F)
        t.depth = Tex2D.Create(t.width, t.height, TexFormat.Depth32F)
        t.shipDesc = RenderPassDesc.Create("Preview.ships")
        t.shipDesc:color(0, t.ship:view(), LoadOp.Clear, 0, 0, 0, 0)
        t.shipDesc:depth(t.depth:view(), LoadOp.Clear, 1.0)
    end
    local pass = Renderer:beginPass(t.shipDesc)
    if ship then
        local shader = Cache.Shader('preview_ship', 'material/preview_ship')
        pass:setPipeline(Pipelines.get(shader, pipelineStates().mesh))
        local forward, right, up = camera()
        local function world(c)
            return right.x * c[1] + up.x * c[2] + forward.x * c[3], right.y * c[1] + up.y * c[2] + forward.y * c[3],
                right.z * c[1] + up.z * c[2] + forward.z * c[3]
        end
        local tx = SCENE_HALF_WIDE
        local size = ship.radius or 1
        local ty, near, far = tx * t.height / t.width, 0.1 * size, 100 * size
        local k = far / (far - near)
        local toStar = unit(TO_STAR)
        for _, place in ipairs(places) do
            -- The hull's axes in the camera's space: its nose is -z, its back +y.
            local nose = unit(place.nose)
            local lean = dot(place.up, nose)
            local y = unit({ place.up[1] - nose[1] * lean, place.up[2] - nose[2] * lean, place.up[3] - nose[3] * lean })
            local x = { y[2] * nose[3] - y[3] * nose[2], y[3] * nose[1] - y[1] * nose[3],
                y[1] * nose[2] - y[2] * nose[1] }
            local axes = { x, y, { -nose[1], -nose[2], -nose[3] } }
            local function draw(mesh, at)
                local p = pass:alloc(block(shader, 'ships'))
                for i, a in ipairs(axes) do
                    local c = (i - 1) * 4
                    local m = p.shipMvp
                    m[c], m[c + 1], m[c + 2], m[c + 3] = a[1] / tx, a[2] / ty, k * a[3], a[3]
                end
                local m = p.shipMvp
                m[12], m[13], m[14], m[15] = at[1] / tx, at[2] / ty, k * (at[3] - near), at[3]
                local wx, wy, wz = world(axes[1])
                set(p.columnX, wx, wy, wz, 0)
                wx, wy, wz = world(axes[2])
                set(p.columnY, wx, wy, wz, 0)
                wx, wy, wz = world(axes[3])
                set(p.columnZ, wx, wy, wz, 0)
                set(p.kind, place.kind, darkValue, 0, 0)
                set(p.paint, ship.paint[1], ship.paint[2], ship.paint[3], 0)
                set(p.accent, ship.accent[1], ship.accent[2], ship.accent[3], 0)
                wx, wy, wz = world(toStar)
                set(p.star, wx, wy, wz, gain)
                pass:drawMesh(mesh)
            end
            local at = { place.at[1] * size, place.at[2] * size, place.at[3] * size }
            draw(ship.mesh, at)
            for _, part in ipairs(ship.parts or {}) do
                local v, there = part.pivot, {}
                for i = 1, 3 do there[i] = at[i] + axes[1][i] * v.x + axes[2][i] * v.y + axes[3][i] * v.z end
                draw(part.mesh, there)
            end
        end
    end
    pass:finish()
end

---The sky's light into `t.light`, then through the post effects into `t.shown`.
local function drawSky(t, gain)
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local forward, right, up = camera()
    local high = SKY_HALF_WIDE * t.height / t.width
    fill('filter/preview_sky', 'sky', t.light, function(p)
        set(p.forward, forward.x, forward.y, forward.z)
        set(p.right, right.x * SKY_HALF_WIDE, right.y * SKY_HALF_WIDE, right.z * SKY_HALF_WIDE)
        set(p.up, up.x * high, up.y * high, up.z * high)
        p.gain, p.haze = gain, RenderCoreSystem:hazeStrength()
    end)
    RenderCoreSystem:finishPreview(t.light, t.shown)
end

---The picture drawn into `t`: `from`, turned the way the page shows it and fitted to the screen.
local function finished(t, from)
    local dark, bright = require("Modules.Rendering.Systems.RenderCoreSystem"):screenFit()
    t.ready = t.ready or Tex2D.Create(t.width, t.height, TexFormat.RGBA8)
    fill('filter/preview_show', 'show', t.ready, function(p) p.fit.x, p.fit.y = dark, bright end, from:view())
    t.last = t.ready
    return t.ready
end

---The sky of the scene's environment, as bright as `gain` makes it, under the haze in force.
---@param width integer pixels
---@param height integer
---@param gain number
---@return Tex2D
function PicturePreview.sky(width, height, gain)
    -- (asked for here: `Render` is loaded at boot, before what the renderer needs is there)
    local t = targets(width, height)
    drawSky(t, gain)
    return finished(t, t.shown)
end

---A mark of the screen setup: the ship of `place` in exact screen values, in a patch of `patch` in the sky.
local function marked(width, height, gain, place, patch)
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local t = targets(width, height)
    if not ship then makeShip() end
    drawSky(t, gain)
    drawShips(t, gain, { place }, DARK_MARK_VALUE)
    t.marked = t.marked or Tex2D.Create(width, height, TexFormat.RGBA8)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/preview_mark')
    local pass = Renderer:beginPass(RenderCoreSystem:colorPassDesc('Preview.mark', t.marked, 0, false))
    pass:setPipeline(Pipelines.get(shader, pipelineStates().fill))
    pass:setInputs(t.shown:view(), Samplers.Point, t.ship:view(), Samplers.Point)
    local p = pass:alloc(block(shader, 'mark'))
    set(p.hole, patch[1], patch[2], patch[3], width / height)
    pass:drawFullscreen()
    pass:finish()
    return finished(t, t.marked)
end

---The screen setup's dark end: a ship a shade above black.
---@return Tex2D
function PicturePreview.darkEnd(width, height, gain)
    return marked(width, height, gain, MARK, DARK_PATCH)
end

---The screen setup's bright end: a ship of near-white plates before white.
---@return Tex2D
function PicturePreview.brightEnd(width, height, gain)
    return marked(width, height, gain, BRIGHT_MARK, BRIGHT_PATCH)
end

---The sky and the ships drawn before into `t`, with a star and a patch of clear space.
---@param star number[] its place and radius
---@param clear number[] its middle, radius and edge
---@param haze number
---@param stars number how bright the small stars are, 0 for none
local function drawScene(t, gain, star, clear, haze, stars)
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local width, height = t.width, t.height
    local forward, right, up = camera()
    local high = SCENE_HALF_WIDE * height / width
    fill('filter/preview_scene', 'scene', t.light, function(p)
        set(p.forward, forward.x, forward.y, forward.z)
        set(p.right, right.x * SCENE_HALF_WIDE, right.y * SCENE_HALF_WIDE, right.z * SCENE_HALF_WIDE)
        set(p.up, up.x * high, up.y * high, up.z * high)
        set(p.sky, gain, haze, FAR_AWAY, stars)
        set(p.star, star[1], star[2], star[3], width / height)
        set(p.clear, clear[1], clear[2], clear[3], clear[4])
    end, t.ship:view())
    RenderCoreSystem:finishPreview(t.light, t.shown)
    return finished(t, t.shown)
end

---The test scene: the sky as bright as `gain` makes it with the haze in force, and the ships, once their hull
---is made.
---@param width integer pixels
---@param height integer
---@param gain number
---@return Tex2D
function PicturePreview.scene(width, height, gain)
    local t = targets(width, height)
    if not ship then makeShip() end
    drawShips(t, gain, { NEAR, FAR, DARK }, DARK_LIGHT)
    return drawScene(t, gain, STAR, CLEAR, require("Modules.Rendering.Systems.RenderCoreSystem"):hazeStrength(), 0)
end

---One hull before a clear sky with stars, in a picture of its own that stays as it is. Outside any render pass.
---@param hull PreviewHull
---@param at number[] where it is, in its radii (right, up, ahead)
---@param nose number[] where its -z points, in the same axes
---@param up number[] where its +y points
---@param width integer pixels
---@param height integer
---@return Tex2D
function PicturePreview.portrait(hull, at, nose, up, width, height)
    local gain = require("Modules.Rendering.Systems.RenderCoreSystem"):skyGain()
    local t = {
        width = width,
        height = height,
        light = Tex2D.Create(width, height, TexFormat.RGBA16F),
        shown = Tex2D.Create(width, height, TexFormat.RGBA8),
    }
    drawShips(t, gain, { { at = at, nose = nose, up = up, kind = 1 } }, 0, hull)
    return drawScene(t, gain, NOWHERE, NOWHERE, 0, 1)
end

---A piece of the picture drawn last, `factor` times as large: as wide as the picture and half as high, round
---the point (u, v) of it (from its bottom left).
---@return Tex2D
function PicturePreview.enlarged(u, v, factor)
    local t = kept
    local high = math.floor(t.height / 2)
    t.zoom = t.zoom or Tex2D.Create(t.width, high, TexFormat.RGBA8)
    fill('filter/preview_zoom', 'zoom', t.zoom, function(p)
        p.origin.x = math.floor(u * t.width - t.width / factor / 2)
        p.origin.y = math.floor(v * t.height - high / factor / 2)
        p.factor = factor
    end, t.last:view())
    return t.zoom
end

---Lays out a picture of `draw` (one of the above), `width` GUI units wide and 16:9, at the screen's pixels.
---@param width number
---@param draw fun(width: integer, height: integer, gain: number): Tex2D
function PicturePreview.show(width, draw)
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local high = math.floor(width * 9 / 16)
    local scale = Gui:containerScale()
    Gui:image(draw(math.floor(width * scale), math.floor(high * scale), RenderCoreSystem:skyGain()))
    Gui:setFixedSize(width, high)
end

return PicturePreview
