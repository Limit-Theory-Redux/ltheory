local Pipelines = require("Render.Pipelines")
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local HoloGuide = require("Shared.Helpers.HoloGuide")

---Holograms of thin lines (vertex/guide_line, effect/berth_guide.glsl): meshes of lines in metres that keep a
---clean width at any distance, drawn additively in a frame of the world. Frames round the +z axis take the shape
---their builder gives things (`HullLanguages` `guide`), stretched to a lane's half-width and half-height.
---@class HoloLines
local HoloLines = {}

local shader, DrawBlock

---Adds a line through `points` (each {x, y, z}), half as wide as `w`, `k` bright.
---@param mesh Mesh
---@param points number[][]
---@param w number
---@param k number
function HoloLines.line(mesh, points, w, k)
    local base, n = mesh:getVertexCount(), #points
    for i, p in ipairs(points) do
        local a, b = points[math.max(1, i - 1)], points[math.min(n, i + 1)]
        local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
        local s = w / math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
        for side = -1, 1, 2 do mesh:addVertex(p[1], p[2], p[3], dx * s, dy * s, dz * s, k, side) end
    end
    for i = 0, n - 2 do
        local v = base + i * 2
        mesh:addQuad(v, v + 1, v + 3, v + 2)
    end
end

---Adds a light from `a` to `b` (each {x, y, z}), half as wide as `w`, `k` bright (above 0): far off it stays long
---enough on the screen to be in every frame (vertex/guide_line).
---@param mesh Mesh
---@param a number[]
---@param b number[]
---@param w number
---@param k number
function HoloLines.light(mesh, a, b, w, k)
    local base = mesh:getVertexCount()
    local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
    local x, y, z = (a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2
    local length = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    local s, part = w / length, 2 + length / 2 / w
    for way = -1, 1, 2 do
        for side = -1, 1, 2 do mesh:addVertex(x, y, z, dx * s, dy * s, dz * s, k * way, side * part) end
    end
    mesh:addQuad(base, base + 1, base + 3, base + 2)
end

local function guideOf(form) return form and Languages[form] and Languages[form].guide end

---The angles round the axis at which a form's frame has its corners: a polygon's with a side up and one down,
---a wave's crests, a circle's quarters.
---@param form string|nil
---@return number[]
function HoloLines.corners(form)
    local guide = guideOf(form)
    local n = guide and (guide.sides or guide.lobes) or 4
    local turn = n % 4 == 0 and 0.5 or 0
    local out = {}
    for i = 0, n - 1 do out[i + 1] = (i + turn) / n * math.pi * 2 end
    return out
end

---The point of a form's frame at angle `a` round the axis at `z`: `half` the lane's half-width and half-height,
---`scale` times as large.
---@param form string|nil
---@param half number[] {x, y}
---@return number[] {x, y, z}
function HoloLines.at(form, half, a, z, scale)
    local reach = HoloGuide.reach(form, a - HoloLines.corners(form)[1]) * (scale or 1)
    return { math.cos(a) * half[1] * reach, math.sin(a) * half[2] * reach, z }
end

---Adds the part of a form's frame from angle `from` to angle `to`.
function HoloLines.arc(mesh, form, half, z, from, to, scale, w, k)
    local points, steps = {}, math.max(2, math.ceil((to - from) / (math.pi * 2) * 96))
    for j = 0, steps do points[j + 1] = HoloLines.at(form, half, from + (to - from) * j / steps, z, scale) end
    HoloLines.line(mesh, points, w, k)
end

---Adds a form's whole frame at `z`, with its twin, a fainter one further out.
function HoloLines.frame(mesh, form, half, z, scale, w, k)
    local guide = guideOf(form)
    HoloLines.arc(mesh, form, half, z, 0, math.pi * 2, scale, w, k)
    if guide and guide.twin then
        HoloLines.arc(mesh, form, half, z, 0, math.pi * 2, scale * (1 + guide.twin), w * 0.6, k * 0.4)
    end
end

---Adds only the corners of a form's frame at `z`, each `share` of the way to the next one on either side.
function HoloLines.cornerMarks(mesh, form, half, z, scale, share, w, k)
    local corners = HoloLines.corners(form)
    local reach = math.pi * 2 / #corners * share
    for _, a in ipairs(corners) do HoloLines.arc(mesh, form, half, z, a - reach, a + reach, scale, w, k) end
end

---The line shader's pipeline set on the current pass, ready for `draw`.
---@return RenderPass pass
function HoloLines.begin()
    if not shader then
        shader = Cache.Shader("guide_line", "effect/berth_guide")
        DrawBlock = shader:blockType("DrawBlock")
    end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    return pass
end

---Draws a mesh of lines at `origin` (relative to the eye, world units) along the axes `r`, `u`, `f` (unit,
---{x, y, z}; f its +z), `unit` world units to a metre.
---@param pass RenderPass From `begin`
---@param mesh Mesh
---@param color number[] rgb
---@param strength number
---@param zEnd number Where it ends along its axis, metres: it fades out toward there
---@param clear number The half-angle round the middle of the view it leaves clear (its tangent)
---@param now number Seconds, wrapped
function HoloLines.draw(pass, mesh, origin, r, u, f, unit, color, strength, zEnd, clear, now)
    local d = pass:alloc(DrawBlock)
    local m = d.mWorld
    m[0], m[1], m[2], m[3] = r[1] * unit, r[2] * unit, r[3] * unit, 0
    m[4], m[5], m[6], m[7] = u[1] * unit, u[2] * unit, u[3] * unit, 0
    m[8], m[9], m[10], m[11] = f[1] * unit, f[2] * unit, f[3] * unit, 0
    m[12], m[13], m[14], m[15] = origin[1], origin[2], origin[3], 1
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = color[1], color[2], color[3], strength
    user[4], user[5], user[6], user[7] = zEnd, unit, now, clear
    pass:drawMesh(mesh)
end

return HoloLines
