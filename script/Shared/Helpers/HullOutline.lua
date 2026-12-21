-- Outlines of a construct (a ship, a station, an asteroid base): its meshes read into one geometry in metres,
-- and flat views of it (side, top and plan) filled into cells, with the spans to draw them by.

local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local RenderComponents    = require("Modules.Rendering.Components")
local MeshIndexData       = require("Shared.Helpers.MeshIndexData")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local ffi                 = require("ffi")

local HullOutline = {}

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

---@class HullOutlineGeometry
---@field x ffi.cdata* Each vertex's x (beam), in metres
---@field y ffi.cdata* Each vertex's y (height)
---@field z ffi.cdata* Each vertex's z (length)
---@field tris ffi.cdata* Vertex indices, three a triangle
---@field vertices integer
---@field triangles integer
---@field lo number[] The least x, y and z
---@field hi number[] The greatest x, y and z

---A flat view: its size in cells, how many are filled, and its rows' spans, each a flat list of
---{ row, first column, cells }.
---@class HullOutlineView
---@field w integer
---@field h integer
---@field fill integer[] The filled cells
---@field edge integer[] The filled cells next to an empty one
---@field cells integer

---A construct's geometry in metres, centred on its body: every mesh of its root and of its children (its
---station parts), placed by its body's transform. An asteroid base's rock is read at its finest level,
---whichever one its distance from the camera has it drawn at.
---@param handle table The construct's handle: its `root` entity and its `rigidBody`
---@return HullOutlineGeometry
function HullOutline.geometryOf(handle)
    local entities = { handle.root }
    local children = handle.root:get(CoreComponents.Children)
    if children then
        for child in children:iterChildren() do entities[#entities + 1] = child end
    end
    local origin = handle.rigidBody:getPos()
    local toMetres = 1 / metres(1)
    local parts, vertices, triangles = {}, 0, 0
    for _, entity in ipairs(entities) do
        local rbc = entity:get(PhysicsComponents.RigidBody)
        local rb = rbc and rbc:getRigidBody()
        local render = entity:get(RenderComponents.Render)
        local meshes = render and render:getMeshes()
        local base = entity:get(ConstructComponents.AsteroidBase)
        if rb and meshes then
            local m = Matrix.Identity()
            rb:getToWorldMatrixInto(origin, m)
            for _, meshmat in ipairs(meshes) do
                local mesh = base and meshmat == base.hostEntry and base.lods[1] or meshmat.mesh
                parts[#parts + 1] = { mesh = mesh, matrix = m }
                vertices = vertices + mesh:getVertexCount()
                triangles = triangles + math.floor(mesh:getIndexCount() / 3)
            end
        end
    end
    local g = {
        x = ffi.new("float[?]", math.max(1, vertices)), y = ffi.new("float[?]", math.max(1, vertices)),
        z = ffi.new("float[?]", math.max(1, vertices)), tris = ffi.new("int32_t[?]", math.max(3, triangles * 3)),
        vertices = vertices, triangles = triangles,
    }
    local p = Vec3f(0, 0, 0)
    local base, t = 0, 0
    for _, part in ipairs(parts) do
        local mesh = part.mesh
        local count = mesh:getVertexCount()
        for i = 0, count - 1 do
            local v = mesh:getVertex(i)
            p.x, p.y, p.z = v.px, v.py, v.pz
            local out = part.matrix:mulPoint(p)
            g.x[base + i], g.y[base + i], g.z[base + i] = out.x * toMetres, out.y * toMetres, out.z * toMetres
        end
        MeshIndexData.read(mesh, function(index, n)
            for k = 0, tonumber(n) - 3, 3 do
                g.tris[t], g.tris[t + 1], g.tris[t + 2] = base + index[k], base + index[k + 1], base + index[k + 2]
                t = t + 3
            end
        end)
        base = base + count
    end
    g.triangles = t / 3
    local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    for i = 0, vertices - 1 do
        local x, y, z = g.x[i], g.y[i], g.z[i]
        if x < lo[1] then lo[1] = x end
        if y < lo[2] then lo[2] = y end
        if z < lo[3] then lo[3] = z end
        if x > hi[1] then hi[1] = x end
        if y > hi[2] then hi[2] = y end
        if z > hi[3] then hi[3] = z end
    end
    g.lo, g.hi = lo, hi
    return g
end

-- The views, across (u) and up (v) as vertex arrays: side (length across, height up), top (length across, beam
-- up) and plan (beam across, height up: looking down the length, as on a station grown flat round its axis).
local VIEWS = { side = { u = "z", v = "y", ui = 3, vi = 2 }, top = { u = "z", v = "x", ui = 3, vi = 1 },
    plan = { u = "x", v = "y", ui = 1, vi = 2 } }

---A view of the geometry filled into cells.
---@param g HullOutlineGeometry
---@param viewName string "side", "top" or "plan"
---@param scale number Cells a metre
---@return HullOutlineView
function HullOutline.rasterize(g, viewName, scale)
    local view = VIEWS[viewName]
    local us, vs = g[view.u], g[view.v]
    local u0, v1 = g.lo[view.ui], g.hi[view.vi]
    local w = math.max(1, math.ceil((g.hi[view.ui] - u0) * scale) + 1)
    local h = math.max(1, math.ceil((v1 - g.lo[view.vi]) * scale) + 1)
    local cells = ffi.new("uint8_t[?]", w * h)
    local tris = g.tris
    for t = 0, g.triangles * 3 - 3, 3 do
        local a, b, c = tris[t], tris[t + 1], tris[t + 2]
        local ax, ay = (us[a] - u0) * scale, (v1 - vs[a]) * scale
        local bx, by = (us[b] - u0) * scale, (v1 - vs[b]) * scale
        local cx, cy = (us[c] - u0) * scale, (v1 - vs[c]) * scale
        local minx, maxx = math.min(ax, bx, cx), math.max(ax, bx, cx)
        local miny, maxy = math.min(ay, by, cy), math.max(ay, by, cy)
        local c0, c1 = math.max(0, math.floor(minx)), math.min(w - 1, math.floor(maxx))
        local r0, r1 = math.max(0, math.floor(miny)), math.min(h - 1, math.floor(maxy))
        local area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if c0 == c1 and r0 == r1 then
            -- Smaller than a cell: the cell it is in, so thin parts don't vanish.
            cells[r0 * w + c0] = 1
        elseif area ~= 0 then
            local sign = area > 0 and 1 or -1
            for r = r0, r1 do
                local py = r + 0.5
                for col = c0, c1 do
                    local px = col + 0.5
                    local e0 = ((bx - ax) * (py - ay) - (by - ay) * (px - ax)) * sign
                    local e1 = ((cx - bx) * (py - by) - (cy - by) * (px - bx)) * sign
                    local e2 = ((ax - cx) * (py - cy) - (ay - cy) * (px - cx)) * sign
                    if e0 >= 0 and e1 >= 0 and e2 >= 0 then cells[r * w + col] = 1 end
                end
            end
        end
    end
    local fill, edge, count = {}, {}, 0
    for i = 0, w * h - 1 do count = count + cells[i] end
    local function filled(r, col)
        return r >= 0 and r < h and col >= 0 and col < w and cells[r * w + col] == 1
    end
    for r = 0, h - 1 do
        local start, edgeStart = nil, nil
        for col = 0, w do
            local on = col < w and cells[r * w + col] == 1
            local isEdge = on and not (filled(r - 1, col) and filled(r + 1, col) and filled(r, col - 1)
                and filled(r, col + 1))
            if on and not start then start = col end
            if not on and start then
                fill[#fill + 1] = r; fill[#fill + 1] = start; fill[#fill + 1] = col - start
                start = nil
            end
            if isEdge and not edgeStart then edgeStart = col end
            if not isEdge and edgeStart then
                edge[#edge + 1] = r; edge[#edge + 1] = edgeStart; edge[#edge + 1] = col - edgeStart
                edgeStart = nil
            end
        end
    end
    return { w = w, h = h, fill = fill, edge = edge, cells = count }
end

---The solid area of a view in square metres (`cells` cells across its longest side, 512 by default).
---@param g HullOutlineGeometry
---@param viewName string "side", "top" or "plan"
---@param cells integer|nil
---@return number
function HullOutline.area(g, viewName, cells)
    local view = VIEWS[viewName]
    local across = math.max(g.hi[view.ui] - g.lo[view.ui], g.hi[view.vi] - g.lo[view.vi], 1e-6)
    local scale = (cells or 512) / across
    return HullOutline.rasterize(g, viewName, scale).cells / scale ^ 2
end

return HullOutline
