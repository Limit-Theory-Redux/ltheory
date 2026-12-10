-- Design: doc/script/flight.md
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PaniniProjection = require("Shared.Helpers.PaniniProjection")

--- World-to-screen projection through a view and a projection matrix.
--- A projector is `{ view, proj, origin, x, y, w, h, panini }`: the matrices work on points relative to
--- `origin` (the eye, or the map's focus), and the viewport is the rectangle in pixels the result lands
--- in. With `panini` (`CameraManager:getPanini`) a point shows where the Panini projection puts it.
---@class ScreenProjector
---@field view Matrix
---@field proj Matrix
---@field origin Position
---@field x number
---@field y number
---@field w number
---@field h number
---@field panini PaniniParams|nil

local ScreenProjection = {}

--- Pixels of a point given as an offset from the projector's origin.
--- The offset is subtracted in f64 by the caller, so the f32 matrices only see small numbers.
---@param p ScreenProjector
---@return number|nil px nil when the point is behind the eye
---@return number|nil py
function ScreenProjection.relativeToScreen(p, dx, dy, dz)
    local clip = p.proj:mulVec(p.view:mulVec(Vec4f(dx, dy, dz, 1.0)))
    if clip.w <= 0 then return nil, nil end
    local nx, ny = clip.x / clip.w, clip.y / clip.w
    if p.panini then nx, ny = PaniniProjection.toScreen(nx, ny, p.panini) end
    return p.x + (nx + 1) * 0.5 * p.w, p.y + (1 - ny) * 0.5 * p.h
end

--- Pixels of a world position.
---@param p ScreenProjector
---@param pos Position
---@return number|nil px nil when the point is behind the eye
---@return number|nil py
function ScreenProjection.toScreen(p, pos)
    local rel = pos:relativeTo(p.origin)
    return ScreenProjection.relativeToScreen(p, rel.x, rel.y, rel.z)
end

--- Is the pixel inside the projector's viewport, grown by `margin` pixels?
---@param p ScreenProjector
---@param margin number|nil
---@return boolean
function ScreenProjection.inViewport(p, px, py, margin)
    margin = margin or 0
    return px >= p.x - margin and px <= p.x + p.w + margin
        and py >= p.y - margin and py <= p.y + p.h + margin
end

--- Where a point off the viewport (or behind the eye) lies, as a pixel on the viewport's edge, inset
--- by `margin`, in the point's direction from the viewport's centre; and that direction's angle
--- (radians, 0 to the right, growing clockwise on the screen).
---@param p ScreenProjector
---@param pos Position
---@param margin number|nil
---@return number px
---@return number py
---@return number angle
function ScreenProjection.edgeOf(p, pos, margin)
    margin = margin or 0
    local rel = pos:relativeTo(p.origin)
    local clip = p.proj:mulVec(p.view:mulVec(Vec4f(rel.x, rel.y, rel.z, 1.0)))
    -- Behind the eye the projection mirrors the point: its direction is turned back.
    local w = math.abs(clip.w) > 1e-6 and math.abs(clip.w) or 1e-6
    local dx, dy = clip.x / w, -clip.y / w
    if clip.w > 0 and p.panini then
        local nx, ny = PaniniProjection.toScreen(dx, -dy, p.panini)
        dx, dy = nx, -ny
    end
    if clip.w <= 0 and dx == 0 and dy == 0 then dy = 1 end
    local hw, hh = p.w * 0.5 - margin, p.h * 0.5 - margin
    local sx = dx ~= 0 and hw / math.abs(dx * p.w * 0.5) or math.huge
    local sy = dy ~= 0 and hh / math.abs(dy * p.h * 0.5) or math.huge
    local s = math.min(sx, sy)
    local ex, ey = dx * p.w * 0.5 * s, dy * p.h * 0.5 * s
    return p.x + p.w * 0.5 + ex, p.y + p.h * 0.5 + ey, math.atan2(ey, ex)
end

--- Fills `out` (or a new table) with the active camera's projector over the whole window.
---@param out ScreenProjector|nil
---@return ScreenProjector
function ScreenProjection.active(out)
    out = out or {}
    out.view = CameraManager:getViewMatrix()
    out.proj = CameraManager:getProjectionMatrix()
    out.origin = CameraManager:getEye()
    out.x, out.y = 0, 0
    out.w, out.h = Window:width(), Window:height()
    out.panini = CameraManager:getPanini()
    return out
end

return ScreenProjection
