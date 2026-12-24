local Pipelines = require("Render.Pipelines")
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")

---The holographic guides of approaches (effect/gate_guide.glsl): meshes of glowing ribbons, built in
---units of a guide's radius along its axis (+z, the way in runs toward z = 0), and drawn additively in
---a frame of the world. A gate's approach (`GateGuideSystem`) and a station's large berths
---(`BerthGuideSystem`) are drawn with it, framed in the shapes of whoever built them (`HullLanguages`
---`guide`), never narrower than the lane.
---@class HoloGuide
local HoloGuide = {}

local shader, DrawBlock

---Adds a ribbon along `points` (each {x, y, z}), `w` wide, its strength `k` (uv.x), across 0..1 (uv.y);
---`across(p)` gives the unit direction across it at a point.
---@param mesh Mesh
---@param points number[][]
---@param w number
---@param k number
---@param across fun(p: number[]): number[]
function HoloGuide.ribbon(mesh, points, w, k, across)
    local base = mesh:getVertexCount()
    for _, p in ipairs(points) do
        local a = across(p)
        mesh:addVertex(p[1] - a[1] * w, p[2] - a[2] * w, p[3] - a[3] * w, 0, 0, 1, k, 0)
        mesh:addVertex(p[1] + a[1] * w, p[2] + a[2] * w, p[3] + a[3] * w, 0, 0, 1, k, 1)
    end
    for i = 0, #points - 2 do
        local v = base + i * 2
        mesh:addQuad(v, v + 1, v + 3, v + 2)
    end
end

local function alongZ() return { 0, 0, 1 } end

---Adds a ring round the axis at `z`, radius `r`, `w` wide along the axis, strength `k`.
---@param mesh Mesh
function HoloGuide.ring(mesh, z, r, w, k)
    local pts = {}
    for j = 0, 64 do
        local a = j / 64 * math.pi * 2
        pts[#pts + 1] = { math.cos(a) * r, math.sin(a) * r, z }
    end
    HoloGuide.ribbon(mesh, pts, w, k, alongZ)
end

---How far out a form's frame stands at angle `a` round the axis, in the lane's radius (1 or more).
---@param form string|nil The builder's form (`HullStyleDefs`); a plain circle without one
---@param a number
---@return number
function HoloGuide.reach(form, a)
    local guide = form and Languages[form] and Languages[form].guide
    if not guide then return 1 end
    if guide.lobes then return 1 + guide.high * (0.5 + 0.5 * math.cos(a * guide.lobes)) end
    local side = math.pi * 2 / guide.sides
    return math.min(1 / math.cos(a % side - side / 2), guide.cut or math.huge)
end

---Adds a form's frame round the axis at `z` about a lane of radius `r`, `w` wide along the axis, strength `k`:
---a ring in the shape its builder gives things, with its gaps and its twin.
---@param mesh Mesh
---@param form string|nil A plain ring without one
function HoloGuide.frame(mesh, form, z, r, w, k)
    local guide = form and Languages[form] and Languages[form].guide
    if not guide then return HoloGuide.ring(mesh, z, r, w, k) end
    local sides = guide.sides or 1
    local side, gap = math.pi * 2 / sides, guide.gap or 0
    -- Each stroke from one gap to the next: gaps at the sides' middles leave the corners, and the other way.
    local from = guide.at == "middle" and 0.5 or 0
    local steps = guide.sides and math.ceil(48 / sides) or 96
    for i = 0, sides - 1 do
        for twin = 0, guide.twin and 1 or 0 do
            local pts = {}
            for j = 0, steps do
                local a = (i + from + gap / 2 + (1 - gap) * j / steps) * side
                local at = r * (HoloGuide.reach(form, a) + twin * (guide.twin or 0))
                pts[#pts + 1] = { math.cos(a) * at, math.sin(a) * at, z }
            end
            HoloGuide.ribbon(mesh, pts, twin == 1 and w * 0.4 or w, twin == 1 and k * 0.6 or k, alongZ)
        end
    end
end

---Adds a rail at angle `a` round the axis, from `z0` to `z1`, at the radius `radiusAt(z)` gives, `w`
---wide round the axis, strength `k`.
---@param mesh Mesh
function HoloGuide.rail(mesh, a, z0, z1, radiusAt, w, k)
    local pts = {}
    for j = 0, 24 do
        local z = z0 + (z1 - z0) * j / 24
        local r = radiusAt(z)
        pts[#pts + 1] = { math.cos(a) * r, math.sin(a) * r, z }
    end
    local c, s = math.cos(a), math.sin(a)
    HoloGuide.ribbon(mesh, pts, w, k, function() return { -s, c, 0 } end)
end

---Adds a chevron at angle `a` round the axis with its tip at `z`, pointing toward z = 0: two strokes
---lying in the wall (`radiusAt(z)`), `w` wide, strength `k`.
---@param mesh Mesh
function HoloGuide.chevron(mesh, a, z, radiusAt, w, k)
    local r = radiusAt(z)
    local tip = { math.cos(a) * r, math.sin(a) * r, z }
    for _, side in ipairs({ -1, 1 }) do
        local b = a + side * 0.09
        local rb = radiusAt(z + 0.18)
        local foot = { math.cos(b) * rb, math.sin(b) * rb, z + 0.18 }
        HoloGuide.ribbon(mesh, { tip, foot }, w, k, function()
            -- Across the stroke, in the wall: round the axis there crossed with the stroke.
            local dx, dy, dz = foot[1] - tip[1], foot[2] - tip[2], foot[3] - tip[3]
            local nx, ny = math.cos(a), math.sin(a)
            local cx, cy, cz = ny * dz, -nx * dz, nx * dy - ny * dx
            local l = math.max(math.sqrt(cx * cx + cy * cy + cz * cz), 1e-9)
            return { cx / l, cy / l, cz / l }
        end)
    end
end

---The guide shader's pipeline set on the current pass, ready for `draw`.
---@return RenderPass pass
function HoloGuide.begin()
    if not shader then
        shader = Cache.Shader("wvp", "effect/gate_guide")
        DrawBlock = shader:blockType("DrawBlock")
    end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    return pass
end

---Draws a guide mesh at `origin` (relative to the eye, world units) with axes `r`, `u`, `f` (unit,
---{x, y, z}; f its +z), `radius` world units to its unit.
---@param pass RenderPass From `begin`
---@param mesh Mesh
---@param origin number[] {x, y, z} relative to the eye
---@param r table
---@param u table
---@param f table
---@param radius number
---@param color number[] rgb
---@param strength number
---@param zEnd number Where the guide ends along its axis, in its units
---@param now number Seconds, wrapped
---@return table m The world matrix written (16 entries from 0)
function HoloGuide.draw(pass, mesh, origin, r, u, f, radius, color, strength, zEnd, now)
    local d = pass:alloc(DrawBlock)
    local m = d.mWorld
    m[0], m[1], m[2], m[3] = r[1] * radius, r[2] * radius, r[3] * radius, 0
    m[4], m[5], m[6], m[7] = u[1] * radius, u[2] * radius, u[3] * radius, 0
    m[8], m[9], m[10], m[11] = f[1] * radius, f[2] * radius, f[3] * radius, 0
    m[12], m[13], m[14], m[15] = origin[1], origin[2], origin[3], 1
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = color[1], color[2], color[3], strength
    user[4], user[5], user[6], user[7] = zEnd, radius, now, 0
    pass:drawMesh(mesh)
    return m
end

return HoloGuide
