-- Cuts a hull mesh into the pieces it breaks into: `count` cells round seed points spread over the
-- hull (each next seed the farthest of a few tries from those before), every triangle going to the
-- cell nearest its centre, so the pieces' edges run ragged along the hull's own triangles, as torn
-- plating does. Each piece is closed where it was cut: a fan from its torn edge to a point inside,
-- tagged as a cut face (`TAG_CUT`, the hull material draws the hull's insides there, glowing along
-- the break). Pieces are centred on themselves (they tumble about their own middle) and keep where
-- that middle was on the hull. A hull's pieces are made once per count and seed, and shared.
-- Pure geometry on `Mesh` (vertex by vertex through `Mesh:getVertex`, as `HullMaterials` reads it).

local HullCutter = {}

-- Lets the frame go on in a long cut (`FrameScheduler:checkpoint`, in a task on the main thread: a
-- station's hull, a signal site's): nothing outside one.
local function checkpoint()
    local scheduler = package.loaded["Shared.Tools.FrameScheduler"]
    if scheduler then scheduler:checkpoint() end
end

-- The hull material's tag for a cut face (the second texture coordinate).
HullCutter.TAG_CUT = 7
-- Tries per seed when spreading them.
local SEED_TRIES = 16
-- A position's key: rounded to this share of the hull's radius (the same point on two triangles).
local KEY_STEP = 1e-4
-- How far in from the torn edge's middle a cut face's fan meets (share of the way to the centre).
local CAP_INSET = 0.35
-- The occlusion (first texture coordinate) of a cut face, against its torn edge's.
local CAP_SHADE = 0.6

---@class HullPiece
---@field mesh Mesh Centred on the piece's own middle
---@field x number Where its middle was on the hull (mesh units)
---@field y number
---@field z number
---@field radius number Its reach from its middle (mesh units)
---@field tris integer Its hull triangles (not counting its cut faces)

-- Pieces made so far: mesh -> "count:seed" -> HullPiece[] (weak: they go with the hull's mesh).
local cache = setmetatable({}, { __mode = "k" })

---@param x number
---@param y number
---@param z number
---@return string
local function key(x, y, z)
    return string.format("%d:%d:%d", math.floor(x / KEY_STEP + 0.5), math.floor(y / KEY_STEP + 0.5),
        math.floor(z / KEY_STEP + 0.5))
end

---Reads a mesh's vertices and triangles into Lua arrays.
---@param mesh Mesh
---@return table v {px, py, pz, nx, ny, nz, u, w} arrays (1-based), integer[] indices (1-based vertex numbers)
local function read(mesh)
    local px, py, pz, nx, ny, nz, u, w = {}, {}, {}, {}, {}, {}, {}, {}
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        px[i + 1], py[i + 1], pz[i + 1] = v.px, v.py, v.pz
        nx[i + 1], ny[i + 1], nz[i + 1] = v.nx, v.ny, v.nz
        u[i + 1], w[i + 1] = v.uvx, v.uvy
    end
    local indices = {}
    for i = 0, mesh:getIndexCount() - 1 do indices[i + 1] = mesh:getIndex(i) + 1 end
    return { px = px, py = py, pz = pz, nx = nx, ny = ny, nz = nz, u = u, w = w }, indices
end

---The pieces `cut` has made of `mesh` with this count and seed; nil if it hasn't.
---@return HullPiece[]|nil
function HullCutter.made(mesh, count, seed)
    return cache[mesh] and cache[mesh][count .. ":" .. seed]
end

---Keeps pieces cut elsewhere (a worker's, `HullJobs.cut`) as `cut`'s own of `mesh`.
---@param pieces HullPiece[]
---@return HullPiece[] pieces
function HullCutter.keep(mesh, count, seed, pieces)
    cache[mesh] = cache[mesh] or {}
    cache[mesh][count .. ":" .. seed] = pieces
    return pieces
end

---The hull's pieces (the largest first).
---@param mesh Mesh A hull (radius about 1)
---@param count integer Pieces wanted (fewer for a hull of few triangles)
---@param seed integer
---@return HullPiece[]
function HullCutter.cut(mesh, count, seed)
    local made, asked = HullCutter.made(mesh, count, seed), count
    if made then return made end

    local v, indices = read(mesh)
    local px, py, pz = v.px, v.py, v.pz
    local triCount = math.floor(#indices / 3)
    count = math.max(1, math.min(count, math.floor(triCount / 6)))

    -- Triangle centres.
    local cx, cy, cz = {}, {}, {}
    for t = 1, triCount do
        if t % 4096 == 0 then checkpoint() end
        local a, b, c = indices[t * 3 - 2], indices[t * 3 - 1], indices[t * 3]
        cx[t] = (px[a] + px[b] + px[c]) / 3
        cy[t] = (py[a] + py[b] + py[c]) / 3
        cz[t] = (pz[a] + pz[b] + pz[c]) / 3
    end

    -- Seeds spread over the hull: each the farthest of a few random triangle centres from the others.
    local rng = RNG.Create(seed)
    local sx, sy, sz = {}, {}, {}
    for s = 1, count do
        local best, bestD = nil, -1
        for _ = 1, s == 1 and 1 or SEED_TRIES do
            local t = rng:getInt(1, triCount)
            local d = math.huge
            for k = 1, s - 1 do
                local dx, dy, dz = cx[t] - sx[k], cy[t] - sy[k], cz[t] - sz[k]
                d = math.min(d, dx * dx + dy * dy + dz * dz)
            end
            if d > bestD then best, bestD = t, d end
        end
        sx[s], sy[s], sz[s] = cx[best], cy[best], cz[best]
    end

    -- Each triangle to its nearest seed; who owns each directed edge (by position: every point a number of its own,
    -- an edge the two of them in one).
    local cellOf, owner = {}, {}
    local keys, numbers, points, whole = {}, {}, 0, #px + 1
    for i = 1, #px do
        local at = key(px[i], py[i], pz[i])
        local number = numbers[at]
        if not number then
            points = points + 1
            number = points
            numbers[at] = number
        end
        keys[i] = number
        if i % 4096 == 0 then checkpoint() end
    end
    for t = 1, triCount do
        if t % 4096 == 0 then checkpoint() end
        local best, bestD = 1, math.huge
        for s = 1, count do
            local dx, dy, dz = cx[t] - sx[s], cy[t] - sy[s], cz[t] - sz[s]
            local d = dx * dx + dy * dy + dz * dz
            if d < bestD then best, bestD = s, d end
        end
        cellOf[t] = best
        local a, b, c = indices[t * 3 - 2], indices[t * 3 - 1], indices[t * 3]
        owner[keys[a] * whole + keys[b]] = best
        owner[keys[b] * whole + keys[c]] = best
        owner[keys[c] * whole + keys[a]] = best
    end

    -- Each cell's triangles, its torn edges (whose other side is another cell's), and its middle.
    local cells = {}
    for s = 1, count do cells[s] = { tris = {}, torn = {}, mx = 0, my = 0, mz = 0 } end
    for t = 1, triCount do
        if t % 4096 == 0 then checkpoint() end
        local cell = cells[cellOf[t]]
        cell.tris[#cell.tris + 1] = t
        cell.mx, cell.my, cell.mz = cell.mx + cx[t], cell.my + cy[t], cell.mz + cz[t]
        local tri = { indices[t * 3 - 2], indices[t * 3 - 1], indices[t * 3] }
        for e = 1, 3 do
            local a, b = tri[e], tri[e % 3 + 1]
            local other = owner[keys[b] * whole + keys[a]]
            if other and other ~= cellOf[t] then cell.torn[#cell.torn + 1] = { a, b } end
        end
    end

    local pieces = {}
    for _, cell in ipairs(cells) do
        checkpoint()
        local n = #cell.tris
        if n > 0 then
            local ox, oy, oz = cell.mx / n, cell.my / n, cell.mz / n
            local piece = Mesh.Create()
            local remap, next = {}, 0
            local radius = 0
            local function copy(i)
                local r = remap[i]
                if r then return r end
                local x, y, z = px[i] - ox, py[i] - oy, pz[i] - oz
                piece:addVertex(x, y, z, v.nx[i], v.ny[i], v.nz[i], v.u[i], v.w[i])
                radius = math.max(radius, math.sqrt(x * x + y * y + z * z))
                remap[i], next = next, next + 1
                return remap[i]
            end
            for _, t in ipairs(cell.tris) do
                piece:addTri(copy(indices[t * 3 - 2]), copy(indices[t * 3 - 1]), copy(indices[t * 3]))
            end
            -- Closed where it was cut: a fan from the torn edge to a point between its middle and the
            -- piece's, every face its own (flat) normal.
            if #cell.torn > 0 then
                local ex, ey, ez, shade = 0, 0, 0, 0
                for _, edge in ipairs(cell.torn) do
                    local a, b = edge[1], edge[2]
                    ex, ey, ez = ex + px[a] + px[b], ey + py[a] + py[b], ez + pz[a] + pz[b]
                    shade = shade + v.u[a] + v.u[b]
                end
                local m = #cell.torn * 2
                ex, ey, ez, shade = ex / m, ey / m, ez / m, shade / m * CAP_SHADE
                local hx = (ex + (ox - ex) * CAP_INSET) - ox
                local hy = (ey + (oy - ey) * CAP_INSET) - oy
                local hz = (ez + (oz - ez) * CAP_INSET) - oz
                for _, edge in ipairs(cell.torn) do
                    local a, b = edge[1], edge[2]
                    local bx, by, bz = px[b] - ox, py[b] - oy, pz[b] - oz
                    local ax, ay, az = px[a] - ox, py[a] - oy, pz[a] - oz
                    -- b, a, hub: the way round the missing neighbour's face went.
                    local ux, uy, uz = ax - bx, ay - by, az - bz
                    local wx, wy, wz = hx - bx, hy - by, hz - bz
                    local fx, fy, fz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
                    local fl = math.sqrt(fx * fx + fy * fy + fz * fz)
                    if fl > 1e-12 then
                        fx, fy, fz = fx / fl, fy / fl, fz / fl
                        local i0 = next
                        piece:addVertex(bx, by, bz, fx, fy, fz, shade, HullCutter.TAG_CUT)
                        piece:addVertex(ax, ay, az, fx, fy, fz, shade, HullCutter.TAG_CUT)
                        piece:addVertex(hx, hy, hz, fx, fy, fz, shade, HullCutter.TAG_CUT)
                        piece:addTri(i0, i0 + 1, i0 + 2)
                        next = next + 3
                    end
                end
            end
            pieces[#pieces + 1] = { mesh = piece, x = ox, y = oy, z = oz, radius = math.max(radius, 1e-4), tris = n }
        end
    end
    table.sort(pieces, function(a, b) return a.tris > b.tris end)
    return HullCutter.keep(mesh, asked, seed, pieces)
end

return HullCutter
