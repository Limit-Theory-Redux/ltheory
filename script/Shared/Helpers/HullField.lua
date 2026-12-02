---A hull's distance field: a coarse 3D grid round a ship's meshes, each cell the signed distance from
---it to the hull (negative inside), in the hull's radius. The light round a ship under its travel
---drive (light/travel_volume.glsl) reads it to hug the hull and flow round it.
---
---Built in three passes over the grid, never point against triangle: the hull's surface is marked
---by sampling each triangle at half a cell's spacing; the outside is flooded from the grid's faces,
---so what it doesn't reach is inside; then two chamfer sweeps (forward and back, 26 neighbours)
---spread the distance from the surface cells. Pure numbers in and out (meshes in, bytes and the
---grid's frame back); mesh space throughout (the ship's body scale and pose are the caller's).
local ffi = require("ffi")
local MeshIndexData = require("Shared.Helpers.MeshIndexData")

local HullField = {}

-- Cells across the hull's width; along its length the grid keeps the cells square.
local CELLS_ACROSS = 20
local MAX_CELLS_ALONG = 72
-- Margin round the hull's box, in its radius: beside it, ahead of the nose (-z) and behind (+z).
local MARGIN_SIDE, MARGIN_FRONT, MARGIN_BACK = 1.6, 1.2, 2.4
-- The distances the bytes hold, in the hull's radius: from `LOW` (deep inside) to `LOW + SPAN`.
HullField.LOW, HullField.SPAN = -1.0, 5.0

---Builds the field of `meshes` (all in one mesh space). `pause`, if given, is called every so often
---along the way (a job's chance to give the frame back: `HullField.job`).
---@param meshes Mesh[]
---@param pause fun()|nil
---@return { bytes: Bytes, nx: integer, ny: integer, nz: integer, lo: number[], hi: number[], radius: number, middle: number, length: number, centerX: number, centerY: number }|nil field nil for meshes with nothing in them; `middle` and `length` are the hull's middle along z and its half length, `centerX`, `centerY` its middle across
function HullField.build(meshes, pause)
    pause = pause or function() end
    -- Each mesh's vertex positions, read once (3 floats each), and the hull's box.
    local lx, ly, lz, hx, hy, hz = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
    local positions = {}
    for m, mesh in ipairs(meshes) do
        local count = mesh:getVertexCount()
        local xyz = ffi.new("float[?]", math.max(3, count * 3))
        for i = 0, count - 1 do
            if i % 2048 == 0 then pause() end
            local v = mesh:getVertex(i)
            local x, y, z = v.px, v.py, v.pz
            xyz[i * 3], xyz[i * 3 + 1], xyz[i * 3 + 2] = x, y, z
            lx, ly, lz = math.min(lx, x), math.min(ly, y), math.min(lz, z)
            hx, hy, hz = math.max(hx, x), math.max(hy, y), math.max(hz, z)
        end
        positions[m] = xyz
    end
    if lx > hx then return nil end
    local radius = math.max(hx - lx, hy - ly) * 0.5
    if radius <= 0 then return nil end
    local middle, length = (lz + hz) * 0.5, (hz - lz) * 0.5
    local centerX, centerY = (lx + hx) * 0.5, (ly + hy) * 0.5
    lx, ly = lx - MARGIN_SIDE * radius, ly - MARGIN_SIDE * radius
    hx, hy = hx + MARGIN_SIDE * radius, hy + MARGIN_SIDE * radius
    lz, hz = lz - MARGIN_FRONT * radius, hz + MARGIN_BACK * radius
    local cell = math.max(hx - lx, hy - ly) / CELLS_ACROSS
    local nx = math.max(2, math.ceil((hx - lx) / cell))
    local ny = math.max(2, math.ceil((hy - ly) / cell))
    local nz = math.max(2, math.min(MAX_CELLS_ALONG, math.ceil((hz - lz) / cell)))
    local cz = (hz - lz) / nz
    local n = nx * ny * nz
    local function at(i, j, k) return i + nx * (j + ny * k) end

    -- 1: the surface. 0 unknown, 1 surface, 2 outside.
    local state = ffi.new("uint8_t[?]", n)
    local function mark(x, y, z)
        local i = math.floor((x - lx) / cell)
        local j = math.floor((y - ly) / cell)
        local k = math.floor((z - lz) / cz)
        if i >= 0 and i < nx and j >= 0 and j < ny and k >= 0 and k < nz then state[at(i, j, k)] = 1 end
    end
    local step = 0.5 * math.min(cell, cz)
    for m, mesh in ipairs(meshes) do
        local xyz = positions[m]
        MeshIndexData.read(mesh, function(indices, count)
            for t = 0, count - 3, 3 do
                if t % 192 == 0 then pause() end
                local a, b, c = indices[t] * 3, indices[t + 1] * 3, indices[t + 2] * 3
                local ax, ay, az = xyz[a], xyz[a + 1], xyz[a + 2]
                local ux, uy, uz = xyz[b] - ax, xyz[b + 1] - ay, xyz[b + 2] - az
                local vx, vy, vz = xyz[c] - ax, xyz[c + 1] - ay, xyz[c + 2] - az
                local long = math.max(math.sqrt(ux * ux + uy * uy + uz * uz), math.sqrt(vx * vx + vy * vy + vz * vz))
                local m = math.max(1, math.ceil(long / step))
                for p = 0, m do
                    for q = 0, m - p do
                        local s, r = p / m, q / m
                        mark(ax + ux * s + vx * r, ay + uy * s + vy * r, az + uz * s + vz * r)
                    end
                end
            end
        end)
    end

    -- 2: the outside, flooded from the grid's faces.
    local queue = ffi.new("int32_t[?]", n)
    local head, tail = 0, 0
    local function seed(i, j, k)
        local id = at(i, j, k)
        if state[id] == 0 then
            state[id] = 2
            queue[tail] = id
            tail = tail + 1
        end
    end
    for i = 0, nx - 1 do for j = 0, ny - 1 do seed(i, j, 0); seed(i, j, nz - 1) end end
    for i = 0, nx - 1 do for k = 0, nz - 1 do seed(i, 0, k); seed(i, ny - 1, k) end end
    for j = 0, ny - 1 do for k = 0, nz - 1 do seed(0, j, k); seed(nx - 1, j, k) end end
    while head < tail do
        if head % 4096 == 0 then pause() end
        local id = queue[head]
        head = head + 1
        local i = id % nx
        local j = math.floor(id / nx) % ny
        local k = math.floor(id / (nx * ny))
        if i > 0 then seed(i - 1, j, k) end
        if i < nx - 1 then seed(i + 1, j, k) end
        if j > 0 then seed(i, j - 1, k) end
        if j < ny - 1 then seed(i, j + 1, k) end
        if k > 0 then seed(i, j, k - 1) end
        if k < nz - 1 then seed(i, j, k + 1) end
    end

    -- 3: the distance from the surface, two chamfer sweeps over the 26 neighbours.
    local dist = ffi.new("float[?]", n)
    for id = 0, n - 1 do dist[id] = state[id] == 1 and 0 or 1e9 end
    local offsets = {}
    for dk = -1, 1 do for dj = -1, 1 do for di = -1, 1 do
        if di ~= 0 or dj ~= 0 or dk ~= 0 then
            offsets[#offsets + 1] = { di, dj, dk, math.sqrt((di * cell) ^ 2 + (dj * cell) ^ 2 + (dk * cz) ^ 2),
                dk < 0 or (dk == 0 and (dj < 0 or (dj == 0 and di < 0))) }
        end
    end end end
    local function sweep(forward)
        local k0, k1, ks = 0, nz - 1, 1
        if not forward then k0, k1, ks = nz - 1, 0, -1 end
        for k = k0, k1, ks do
            pause()
            for j = (forward and 0 or ny - 1), (forward and ny - 1 or 0), ks do
                for i = (forward and 0 or nx - 1), (forward and nx - 1 or 0), ks do
                    local id = at(i, j, k)
                    local best = dist[id]
                    for _, o in ipairs(offsets) do
                        -- Forward the neighbours already swept (behind), back the others.
                        if o[5] == forward then
                            local ii, jj, kk = i + o[1], j + o[2], k + o[3]
                            if ii >= 0 and ii < nx and jj >= 0 and jj < ny and kk >= 0 and kk < nz then
                                local d = dist[at(ii, jj, kk)] + o[4]
                                if d < best then best = d end
                            end
                        end
                    end
                    dist[id] = best
                end
            end
        end
    end
    sweep(true)
    sweep(false)

    -- Signed, in the hull's radius, into bytes.
    local bytes = Bytes.Create(n)
    local low, span = HullField.LOW, HullField.SPAN
    for id = 0, n - 1 do
        local d = dist[id] / radius
        if state[id] == 0 then d = -d end -- inside (the flood never reached it)
        bytes:writeU8(math.max(0, math.min(255, math.floor((d - low) / span * 255 + 0.5))))
    end
    return { bytes = bytes, nx = nx, ny = ny, nz = nz, lo = { lx, ly, lz }, hi = { hx, hy, hz }, radius = radius,
        middle = middle, length = length, centerX = centerX, centerY = centerY }
end

---A field built a little at a time: `step(seconds)` works on it for about that long and returns
---the field (or false for meshes with nothing in them) once it is done, nil until then.
---@param meshes Mesh[]
---@return { step: fun(seconds: number): table|false|nil }
function HullField.job(meshes)
    local deadline = 0
    local co = coroutine.create(function()
        return HullField.build(meshes, function()
            if os.clock() >= deadline then coroutine.yield() end
        end) or false
    end)
    return {
        step = function(seconds)
            deadline = os.clock() + seconds
            local ok, result = coroutine.resume(co)
            if not ok then error(result) end
            if coroutine.status(co) == "dead" then return result end
            return nil
        end,
    }
end

return HullField
