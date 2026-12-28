-- Where things in space are in the player's view, for what the HUD marks there.

local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PaniniProjection = require("Shared.Helpers.PaniniProjection")
local PhysicsComponents = require("Modules.Physics.Components")

-- On screen means this far inside the window's edge
local ON_SCREEN_MARGIN = 20

local HudViewSpace = {}

--- The active camera, for placing things on the screen: where it is, its
--- axes, the tangent of half its view, its wide-angle correction
--- (`CameraManager:getPanini`, nil without one), the
--- screen's middle (window pixels / s) and `s`; nil without a camera.
---@param ctx table a frame's window size `W`, `H` and scale `s`
function HudViewSpace.camera(ctx)
    local cam = CameraManager:getActiveCameraEntity()
    local camTransform = cam and cam:get(PhysicsComponents.Transform)
    if not camTransform then return nil end
    local rot = CameraManager:getViewRot()
    return {
        pos = camTransform:getPos(), fwd = rot:getForward(), rgt = rot:getRight(), upv = rot:getUp(),
        tanHalf = math.tan(math.rad(CameraManager:getFov()) / 2), panini = CameraManager:getPanini(),
        cx = ctx.W / 2 / ctx.s, cy = ctx.H / 2 / ctx.s, s = ctx.s,
    }
end

--- Where a point of the world is from the camera: `depth` ahead, `side` right and
--- `lift` up (world units); ahead of it, its place on the screen `px`, `py`
--- and the radius there of `radius` (world units) `size`, and whether it's `onScreen`.
--- `into`, when given, is the table it goes in (its other fields stay).
function HudViewSpace.project(view, world, radius, into)
    local dx, dy, dz = world.x - view.pos.x, world.y - view.pos.y, world.z - view.pos.z
    local fwd, rgt, upv, cx, cy = view.fwd, view.rgt, view.upv, view.cx, view.cy
    local m = into or {}
    m.depth = dx * fwd.x + dy * fwd.y + dz * fwd.z
    m.side = dx * rgt.x + dy * rgt.y + dz * rgt.z
    m.lift = dx * upv.x + dy * upv.y + dz * upv.z
    m.px, m.py, m.size = nil, nil, nil
    if m.depth > 0 then
        -- Where the view shows it (`view.panini`): the same scale both ways, square pixels
        local k = m.depth * view.tanHalf
        local nx, ny = m.side / k * cy / cx, m.lift / k
        local grow = 1
        if view.panini then
            grow = PaniniProjection.scaleAt(nx, view.panini)
            nx, ny = PaniniProjection.toScreen(nx, ny, view.panini)
        end
        m.px, m.py = cx + nx * cx, cy - ny * cy
        m.size = radius / k * cy * grow
    end
    m.onScreen = m.px and m.px > ON_SCREEN_MARGIN and m.px < 2 * cx - ON_SCREEN_MARGIN
        and m.py > ON_SCREEN_MARGIN and m.py < 2 * cy - ON_SCREEN_MARGIN
    return m
end

return HudViewSpace
