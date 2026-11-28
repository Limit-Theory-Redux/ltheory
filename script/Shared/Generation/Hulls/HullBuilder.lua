-- Collects a hull's geometry in Lua before it becomes a `Mesh`: closed lofts (rings of a cross-section
-- along the length, joined, with end caps), boxes (wings, pads) and mount sockets. `finish` centres
-- the hull and scales it to a radius (the legacy fighter's 1 by default), the sockets with it, and
-- writes the mesh. The nose is at -z (the engine's forward), right is +x, up is +y.
-- Design: doc/script/ship-generators.md

---@class HullRing
---@field z number
---@field points number[][] {x, y} pairs (or {x, y, z} for a point off the ring's z), anticlockwise seen
---from +z, the same count in every ring

---@class HullBuilder
---@field vertices number[][] {x, y, z, u, v}
---@field tris integer[][]
---@field sockets table[]
---@overload fun(self: HullBuilder): HullBuilder class internal
---@overload fun(): HullBuilder class external
local HullBuilder = Class("HullBuilder", function(self)
    self.vertices = {}
    self.tris = {}
    self.sockets = {}
end)

---@return integer index 0-based, as the mesh counts
function HullBuilder:vertex(x, y, z, u, v)
    local vertices = self.vertices
    vertices[#vertices + 1] = { x, y, z, u or 0, v or 0 }
    return #vertices - 1
end

function HullBuilder:tri(a, b, c)
    self.tris[#self.tris + 1] = { a, b, c }
end

---A closed tube through the rings (from nose to tail, z rising), capped at both ends with a fan from
---each end ring's centre.
---@param rings HullRing[]
function HullBuilder:loft(rings)
    assert(#rings >= 2, "a loft needs two rings or more")
    local count = #rings[1].points
    local indices = {}
    for r, ring in ipairs(rings) do
        assert(#ring.points == count, "every ring of a loft needs the same number of points")
        local row = {}
        for i, p in ipairs(ring.points) do
            row[i] = self:vertex(p[1], p[2], p[3] or ring.z, (i - 1) / count, (r - 1) / (#rings - 1))
        end
        indices[r] = row
    end
    for r = 1, #rings - 1 do
        local a, b = indices[r], indices[r + 1]
        for i = 1, count do
            local j = i % count + 1
            -- Outward: around the ring first, then along z.
            self:tri(a[i], a[j], b[j])
            self:tri(a[i], b[j], b[i])
        end
    end
    for _, endIndex in ipairs({ 1, #rings }) do
        local ring = rings[endIndex]
        local cx, cy = 0, 0
        for _, p in ipairs(ring.points) do cx, cy = cx + p[1], cy + p[2] end
        local centre = self:vertex(cx / count, cy / count, ring.z, 0.5, endIndex == 1 and 0 or 1)
        local row = indices[endIndex]
        for i = 1, count do
            local j = i % count + 1
            if endIndex == 1 then self:tri(centre, row[j], row[i]) else self:tri(centre, row[i], row[j]) end
        end
    end
end

---A box between two rectangles: `root` and `tip` are {x, y, z, halfX, halfY, halfZ} (a wing from its
---root on the hull to its tip).
function HullBuilder:panel(root, tip)
    local function corners(c)
        local list = {}
        for _, sz in ipairs({ -1, 1 }) do
            for _, sy in ipairs({ -1, 1 }) do
                list[#list + 1] = self:vertex(c[1], c[2] + sy * c[5], c[3] + sz * c[6])
            end
        end
        return list -- (z-,y-), (z-,y+), (z+,y-), (z+,y+)
    end
    local a, b = corners(root), corners(tip)
    local quads = {
        { a[1], a[2], a[4], a[3] }, { b[1], b[3], b[4], b[2] },     -- root, tip
        { a[2], b[2], b[4], a[4] }, { a[1], a[3], b[3], b[1] },     -- top, bottom
        { a[1], b[1], b[2], a[2] }, { a[3], a[4], b[4], b[3] },     -- front, back
    }
    -- Each face turned outward from the box's centre, whichever way its corners were listed.
    local mx, my, mz = (root[1] + tip[1]) / 2, (root[2] + tip[2]) / 2, (root[3] + tip[3]) / 2
    local vs = self.vertices
    local function outward(i, j, k)
        local a, b, c = vs[i + 1], vs[j + 1], vs[k + 1]
        local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
        local wx, wy, wz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
        local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
        local ox, oy, oz = (a[1] + b[1] + c[1]) / 3 - mx, (a[2] + b[2] + c[2]) / 3 - my, (a[3] + b[3] + c[3]) / 3 - mz
        if nx * ox + ny * oy + nz * oz < 0 then self:tri(i, k, j) else self:tri(i, j, k) end
    end
    for _, q in ipairs(quads) do
        outward(q[1], q[2], q[3])
        outward(q[1], q[3], q[4])
    end
end

---A mount socket, in the hull's coordinates before `finish` (moved and scaled with it).
---@param socket table Fields as `CapitalHullGenerator`'s sockets; `localPosition` given as {x, y, z}
function HullBuilder:socket(socket)
    self.sockets[#self.sockets + 1] = socket
end

---Centres the hull and scales it to `radius`, and writes the mesh: faceted (`flat`, the default: every
---triangle its own vertices and its face's normal, the crystalline look) or smooth (shared vertices,
---normals averaged).
---@param radius number|nil 1 by default
---@param flat boolean|nil
---@return Mesh mesh, table[] sockets
function HullBuilder:finish(radius, flat)
    radius = radius or 1
    if flat == nil then flat = true end
    local minX, minY, minZ, maxX, maxY, maxZ = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
    for _, v in ipairs(self.vertices) do
        minX, maxX = math.min(minX, v[1]), math.max(maxX, v[1])
        minY, maxY = math.min(minY, v[2]), math.max(maxY, v[2])
        minZ, maxZ = math.min(minZ, v[3]), math.max(maxZ, v[3])
    end
    local cx, cy, cz = (minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2
    local far = 0
    for _, v in ipairs(self.vertices) do
        local dx, dy, dz = v[1] - cx, v[2] - cy, v[3] - cz
        far = math.max(far, dx * dx + dy * dy + dz * dz)
    end
    local s = radius / math.max(math.sqrt(far), 1e-9)

    local mesh = Mesh.Create()
    if flat then
        local vs, n = self.vertices, 0
        for _, t in ipairs(self.tris) do
            local a, b, c = vs[t[1] + 1], vs[t[2] + 1], vs[t[3] + 1]
            local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
            local wx, wy, wz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
            local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
            local l = math.sqrt(nx * nx + ny * ny + nz * nz)
            if l > 1e-12 then
                nx, ny, nz = nx / l, ny / l, nz / l
                for _, v in ipairs({ a, b, c }) do
                    mesh:addVertex((v[1] - cx) * s, (v[2] - cy) * s, (v[3] - cz) * s, nx, ny, nz, v[4], v[5])
                end
                mesh:addTri(n, n + 1, n + 2)
                n = n + 3
            end
        end
    else
        for _, v in ipairs(self.vertices) do
            mesh:addVertex((v[1] - cx) * s, (v[2] - cy) * s, (v[3] - cz) * s, 0, 1, 0, v[4], v[5])
        end
        for _, t in ipairs(self.tris) do mesh:addTri(t[1], t[2], t[3]) end
        mesh:computeNormals()
    end

    local sockets = {}
    for i, socket in ipairs(self.sockets) do
        local p = socket.localPosition
        local copy = {}
        for k, v in pairs(socket) do copy[k] = v end
        copy.localPosition = Position((p[1] - cx) * s, (p[2] - cy) * s, (p[3] - cz) * s)
        local n = socket.surfaceNormal or { 0, 1, 0 }
        copy.surfaceNormal = Vec3f(n[1], n[2], n[3])
        copy.footprintRadius = (socket.footprintRadius or 0.05) * s
        copy.forwardClearance = (socket.forwardClearance or 0.2) * s
        copy.clearanceHeight = (socket.clearanceHeight or 0.05) * s
        sockets[i] = copy
    end
    return mesh, sockets
end

return HullBuilder
