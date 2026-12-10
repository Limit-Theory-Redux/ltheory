--- The Panini projection (Sharpless, Postle and German, 2010): a wide view without the stretched
--- edges of the usual (rectilinear) perspective. The scene is drawn rectilinear; a post pass
--- (`filter/panini`) draws each pixel of the screen from where its direction lands in that image,
--- and whatever places things on the screen by hand maps their place the same way (`toScreen`).
--- Vertical lines stay straight and the middle keeps its scale; the sides are drawn in, as if the
--- view were wrapped round a cylinder seen from `distance` behind its axis (0 is rectilinear, 1 the
--- classic Panini). The image is cropped so the screen stays filled: its corners and the middle of
--- its sides show the rendered frame's.
--- Pure numbers: the post pass's shader does the same sums (`inverse`).
--- Design: doc/script/cameras.md
local sqrt, min = math.sqrt, math.min

local PaniniProjection = {}

---@class PaniniParams
---@field distance number The cylinder's eye distance behind its axis, 0 to 1
---@field ex number The rendered frame's half extent across: the tangent of half its horizontal angle
---@field ey number ... and up: the tangent of half its vertical angle
---@field scale number The screen's extent over the rendered frame's, at most 1 (the crop)

--- The projection of a rendered frame `verticalFov` degrees high, `aspect` wide over high, at
--- `distance`; nil for none (a distance of 0).
---@param distance number
---@param verticalFov number degrees
---@param aspect number
---@return PaniniParams|nil
function PaniniProjection.params(distance, verticalFov, aspect)
    if not distance or distance <= 0 then return nil end
    local ey = math.tan(math.rad(verticalFov) * 0.5)
    local ex = ey * aspect
    -- The crop: where the frame's side (ex, its height) lands on the cylinder, seen from the eye.
    local cylMinusD = 1 / sqrt(ex * ex + 1)
    local k = cylMinusD * (1 + distance) / (cylMinusD + distance)
    return { distance = distance, ex = ex, ey = ey, scale = min(1, k) }
end

--- Where a point of the rendered frame (normalized device coordinates, -1..1) shows on the screen.
---@param ndcX number
---@param ndcY number
---@param p PaniniParams
---@return number ndcX, number ndcY
function PaniniProjection.toScreen(ndcX, ndcY, p)
    local X, Y = ndcX * p.ex, ndcY * p.ey
    local c = 1 / sqrt(1 + X * X)
    local s = (p.distance + 1) / (p.distance + c)
    return s * X * c / (p.ex * p.scale), s * Y * c / (p.ey * p.scale)
end

--- How much larger a small thing shows on the screen than in the rendered frame, at `ndcX` across
--- the frame: the projection's scale up and down there (things there are as much narrower across).
---@param ndcX number
---@param p PaniniParams
---@return number
function PaniniProjection.scaleAt(ndcX, p)
    local X = ndcX * p.ex
    local c = 1 / sqrt(1 + X * X)
    return (p.distance + 1) / (p.distance + c) * c / p.scale
end

--- Where a point of the screen (normalized device coordinates) is in the rendered frame: the
--- inverse of `toScreen`, the post pass's sums.
---@param ndcX number
---@param ndcY number
---@param p PaniniParams
---@return number ndcX, number ndcY
function PaniniProjection.toFrame(ndcX, ndcY, p)
    local d = p.distance
    local vx, vy = ndcX * p.ex * p.scale, ndcY * p.ey * p.scale
    local viewDist = 1 + d
    local hyp = vx * vx + viewDist * viewDist
    local isect = vx * d
    local cylMinusD = (-isect * vx + viewDist * sqrt(hyp - isect * isect)) / hyp
    local k = (cylMinusD + d) / viewDist / cylMinusD
    return vx * k / p.ex, vy * k / p.ey
end

return PaniniProjection
