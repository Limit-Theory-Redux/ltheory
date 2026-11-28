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
    -- Engine exhausts: where a nozzle's flame leaves, {x, y, z, radius}, the flame going +z.
    self.exhausts = {}
    -- Docking ports: a bay's mouth {x, y, z} and the way out of it {dx, dy, dz}.
    self.ports = {}
end)

-- What a part is, for the hull material (the second texture coordinate): the main body (where
-- windows go), a bridge, a canopy, an inlay (in the accent colour), an engine nozzle (its faces
-- looking back glow), a wing that carries mounts (they snap onto it), or anything else (nacelles,
-- fittings).
HullBuilder.Tag = { Hull = 0, Bridge = 1, Canopy = 2, Body = 3, Inlay = 4, Engine = 5, Wing = 6 }

---@return integer index 0-based, as the mesh counts
function HullBuilder:vertex(x, y, z, u, v)
    local vertices = self.vertices
    vertices[#vertices + 1] = { x, y, z, u or 0, v or self.tag or 0 }
    return #vertices - 1
end

---Tags what `build` adds (in its vertices' second texture coordinate: the hull material draws a
---bridge's window bands or a canopy's glass there).
---@param tag integer HullBuilder.Tag
---@param build fun()
function HullBuilder:tagged(tag, build)
    local before = self.tag
    self.tag = tag
    build()
    self.tag = before
end

function HullBuilder:tri(a, b, c)
    self.tris[#self.tris + 1] = { a, b, c }
end

---A closed tube through the rings (from nose to tail, z rising), capped at both ends with a fan from
---each end ring's centre. With `orient`, rings that run another way (a fin up y, a blade out x) get
---their faces turned outward: if the tube's faces point at its own axis, they are all flipped.
---@param rings HullRing[]
---@param orient boolean|nil
function HullBuilder:loft(rings, orient)
    local firstTri = #self.tris + 1
    assert(#rings >= 2, "a loft needs two rings or more")
    local count = #rings[1].points
    local indices = {}
    for r, ring in ipairs(rings) do
        assert(#ring.points == count, "every ring of a loft needs the same number of points")
        local row = {}
        for i, p in ipairs(ring.points) do
            row[i] = self:vertex(p[1], p[2], p[3] or ring.z, (i - 1) / count)
        end
        indices[r] = row
    end
    for r = 1, #rings - 1 do
        local a, b = indices[r], indices[r + 1]
        local pa = rings[r].points
        -- The ring's own centre in x: a quad's side is taken from it, not from the hull's centre line.
        local cx = 0
        for _, p in ipairs(pa) do cx = cx + p[1] end
        cx = cx / count
        for i = 1, count do
            local j = i % count + 1
            -- Outward: around the ring first, then along z. The quads left of the ring's centre are
            -- split along the other diagonal, so the triangles are mirrored left to right as the hull
            -- is (a bent quad's two splits differ, and mirrored mounts must both lie on triangles).
            -- Taken from the ring's centre, this holds for a ring round the centre line, for one
            -- beside it (a pod) and for one across it (a blade, whose mirror's points keep their order).
            if (pa[i][1] + pa[j][1]) * 0.5 - cx < -1e-9 then
                self:tri(a[i], a[j], b[i])
                self:tri(a[j], b[j], b[i])
            else
                self:tri(a[i], a[j], b[j])
                self:tri(a[i], b[j], b[i])
            end
        end
    end
    for _, endIndex in ipairs({ 1, #rings }) do
        local ring = rings[endIndex]
        local cx, cy = 0, 0
        for _, p in ipairs(ring.points) do cx, cy = cx + p[1], cy + p[2] end
        local centre = self:vertex(cx / count, cy / count, ring.z, 0.5)
        local row = indices[endIndex]
        for i = 1, count do
            local j = i % count + 1
            if endIndex == 1 then self:tri(centre, row[j], row[i]) else self:tri(centre, row[i], row[j]) end
        end
    end
    if orient then self:orientOutward(firstTri, indices[math.floor((#rings + 1) / 2)]) end
end

---Turns the triangles from `first` on outward: the side faces should point away from the middle ring's
---centre; if most point toward it, all of them are flipped.
---@param first integer The first triangle of the part
---@param middleRow integer[] The middle ring's vertex indices
function HullBuilder:orientOutward(first, middleRow)
    local vs = self.vertices
    local mx, my, mz = 0, 0, 0
    for _, i in ipairs(middleRow) do
        local v = vs[i + 1]
        mx, my, mz = mx + v[1], my + v[2], mz + v[3]
    end
    mx, my, mz = mx / #middleRow, my / #middleRow, mz / #middleRow
    local score = 0
    for t = first, #self.tris do
        local tri = self.tris[t]
        local a, b, c = vs[tri[1] + 1], vs[tri[2] + 1], vs[tri[3] + 1]
        local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
        local wx, wy, wz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
        local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
        local ox, oy, oz = (a[1] + b[1] + c[1]) / 3 - mx, (a[2] + b[2] + c[2]) / 3 - my, (a[3] + b[3] + c[3]) / 3 - mz
        score = score + (nx * ox + ny * oy + nz * oz > 0 and 1 or -1)
    end
    if score < 0 then
        for t = first, #self.tris do
            local tri = self.tris[t]
            tri[2], tri[3] = tri[3], tri[2]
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

---Centres the hull and scales it to `radius`, and writes the mesh: every triangle its own vertices
---(`flat`, the default), each corner's normal its face's, or with `smoothAngle` (degrees) the average of
---the faces sharing that corner within that angle of its own (hard edges stay sharp, shallow curves
---shade smooth: how hard-surface models are shaded); or smooth all over (`flat` false: shared vertices,
---normals averaged).
---@param radius number|nil 1 by default
---@param flat boolean|nil
---@param smoothAngle number|nil
---@return Mesh mesh, table[] sockets
function HullBuilder:finish(radius, flat, smoothAngle)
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
        -- The faces' unit normals, and the faces at each vertex (for the auto-smoothing).
        local normals, facesAt = {}, {}
        for i, t in ipairs(self.tris) do
            local a, b, c = vs[t[1] + 1], vs[t[2] + 1], vs[t[3] + 1]
            local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
            local wx, wy, wz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
            local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
            local l = math.sqrt(nx * nx + ny * ny + nz * nz)
            if l > 1e-12 then
                normals[i] = { nx / l, ny / l, nz / l }
                if smoothAngle then
                    for k = 1, 3 do
                        local list = facesAt[t[k]]
                        if not list then
                            list = {}
                            facesAt[t[k]] = list
                        end
                        list[#list + 1] = i
                    end
                end
            end
        end
        local limit = smoothAngle and math.cos(math.rad(smoothAngle)) or 2
        for i, t in ipairs(self.tris) do
            local fn = normals[i]
            if fn then
                for k = 1, 3 do
                    local v = vs[t[k] + 1]
                    local nx, ny, nz = fn[1], fn[2], fn[3]
                    if smoothAngle then
                        nx, ny, nz = 0, 0, 0
                        for _, j in ipairs(facesAt[t[k]]) do
                            local on = normals[j]
                            if on[1] * fn[1] + on[2] * fn[2] + on[3] * fn[3] >= limit then
                                nx, ny, nz = nx + on[1], ny + on[2], nz + on[3]
                            end
                        end
                        local l = math.max(math.sqrt(nx * nx + ny * ny + nz * nz), 1e-12)
                        nx, ny, nz = nx / l, ny / l, nz / l
                    end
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

    -- A socket's zone by where it ends up, as mount discovery judges it: past 0.15 of the hull's
    -- half-length toward +z is "fore", toward -z "aft", between "mid". (Discovery counts +z as fore;
    -- the engine flies along -z, where these hulls have their nose.)
    local halfLength = math.max((maxZ - minZ) * 0.5 * s, 1e-9)
    -- Mid wherever discovery takes mid (up to 0.35), so no socket sits on a boundary.
    local function zoneAt(z)
        local n = z / halfLength
        if math.abs(n) <= 0.3 then return Enums.Weapon.MountZone.Mid end
        return n > 0 and Enums.Weapon.MountZone.Fore or Enums.Weapon.MountZone.Aft
    end
    -- Starboard sockets are snapped onto the surface and their port twins mirrored from them, so a
    -- pair is exactly mirrored (as discovery wants) on a mirrored hull.
    local snapped = {}
    local function placed(socket)
        local p = socket.localPosition
        local n = socket.surfaceNormal or { 0, 1, 0 }
        local twin = socket.side == Enums.Weapon.MountSide.Port and snapped[socket.pairId]
        if twin then
            return { -twin.at[1], twin.at[2], twin.at[3] }, { -twin.normal[1], twin.normal[2], twin.normal[3] }
        end
        local x = (p[1] - cx) * s
        if socket.side == Enums.Weapon.MountSide.Port then x = -x end
        local at, normal = self:snap(math.abs(x), (p[2] - cy) * s, (p[3] - cz) * s, { math.abs(n[1]), n[2], n[3] }, cx, cy, cz, s, socket.onTag)
        snapped[socket.pairId or socket.socketId] = { at = at, normal = normal }
        if socket.side == Enums.Weapon.MountSide.Port then
            return { -at[1], at[2], at[3] }, { -normal[1], normal[2], normal[3] }
        end
        return at, normal
    end
    -- Starboard ones first.
    local order = {}
    for i, socket in ipairs(self.sockets) do order[#order + 1] = i end
    table.sort(order, function(a, b)
        local sa = self.sockets[a].side == Enums.Weapon.MountSide.Starboard and 0 or 1
        local sb = self.sockets[b].side == Enums.Weapon.MountSide.Starboard and 0 or 1
        if sa ~= sb then return sa < sb end
        return a < b
    end)
    local sockets = {}
    for _, i in ipairs(order) do
        local socket = self.sockets[i]
        local copy = {}
        for k, v in pairs(socket) do copy[k] = v end
        -- On the hull's surface: mount discovery takes a socket only on a triangle facing its way.
        local at, normal = placed(socket)
        copy.localPosition = Position(at[1], at[2], at[3])
        copy.zone = zoneAt(at[3])
        copy.surfaceNormal = Vec3f(normal[1], normal[2], normal[3])
        -- No smaller than mount discovery takes (a footprint of 0.025, a clearance of 0.05, on a hull
        -- of radius 1): a pad scaled down with a long hull would otherwise refuse its mount.
        local r = radius
        copy.footprintRadius = math.max((socket.footprintRadius or 0.05) * s, 0.04 * r)
        copy.forwardClearance = math.max((socket.forwardClearance or 0.2) * s, 0.08 * r)
        copy.clearanceHeight = math.max((socket.clearanceHeight or 0.05) * s, 0.02 * r)
        sockets[i] = copy
    end
    self.finishedPorts = {}
    for i, p in ipairs(self.ports) do
        self.finishedPorts[i] = { x = (p[1] - cx) * s, y = (p[2] - cy) * s, z = (p[3] - cz) * s, dx = p[4], dy = p[5], dz = p[6] }
    end
    self.finishedExhausts = {}
    for i, e in ipairs(self.exhausts) do
        self.finishedExhausts[i] = { x = (e[1] - cx) * s, y = (e[2] - cy) * s, z = (e[3] - cz) * s, radius = e[4] * s }
    end
    return mesh, sockets
end

---Marks a nozzle's exit: an engine's flame leaves it going +z (`EngineExhaustSystem`).
---@param x number
---@param y number
---@param z number
---@param radius number
function HullBuilder:exhaust(x, y, z, radius)
    self.exhausts[#self.exhausts + 1] = { x, y, z, radius }
end

---Marks a docking bay's mouth and the way out of it (unit), for a station's docking ports.
function HullBuilder:port(x, y, z, dx, dy, dz)
    self.ports[#self.ports + 1] = { x, y, z, dx, dy, dz }
end

---The docking ports in the finished hull's coordinates (after `finish`): {x, y, z, dx, dy, dz}[].
---@return table[]
function HullBuilder:getPorts()
    return self.finishedPorts or {}
end

---The exhausts in the finished hull's coordinates (after `finish`): {x, y, z, radius}[].
---@return table[]
function HullBuilder:getExhausts()
    return self.finishedExhausts or {}
end

---The closest point to `p` on the triangle a, b, c.
local function closestOnTriangle(p, a, b, c)
    local function sub(u, v) return { u[1] - v[1], u[2] - v[2], u[3] - v[3] } end
    local function dot(u, v) return u[1] * v[1] + u[2] * v[2] + u[3] * v[3] end
    local function at(o, u, t) return { o[1] + u[1] * t, o[2] + u[2] * t, o[3] + u[3] * t } end
    local ab, ac, ap = sub(b, a), sub(c, a), sub(p, a)
    local d1, d2 = dot(ab, ap), dot(ac, ap)
    if d1 <= 0 and d2 <= 0 then return a end
    local bp = sub(p, b)
    local d3, d4 = dot(ab, bp), dot(ac, bp)
    if d3 >= 0 and d4 <= d3 then return b end
    local vc = d1 * d4 - d3 * d2
    if vc <= 0 and d1 >= 0 and d3 <= 0 then return at(a, ab, d1 / (d1 - d3)) end
    local cp = sub(p, c)
    local d5, d6 = dot(ab, cp), dot(ac, cp)
    if d6 >= 0 and d5 <= d6 then return c end
    local vb = d5 * d2 - d1 * d6
    if vb <= 0 and d2 >= 0 and d6 <= 0 then return at(a, ac, d2 / (d2 - d6)) end
    local va = d3 * d6 - d5 * d4
    if va <= 0 and (d4 - d3) >= 0 and (d5 - d6) >= 0 then
        return at(b, sub(c, b), (d4 - d3) / ((d4 - d3) + (d5 - d6)))
    end
    local denom = 1 / (va + vb + vc)
    local v, w = vb * denom, vc * denom
    return { a[1] + ab[1] * v + ac[1] * w, a[2] + ab[2] * v + ac[2] * w, a[3] + ab[3] * v + ac[3] * w }
end

---The point on the hull's surface nearest `x, y, z` (finished coordinates) on a triangle facing
---`normal` (within about 63 degrees), and that triangle's normal; the point itself when none faces it.
---With `onTag`, only triangles of the parts with that tag (`HullBuilder.Tag`).
---@return number[] point, number[] normal
function HullBuilder:snap(x, y, z, normal, cx, cy, cz, s, onTag)
    local p, vs = { x, y, z }, self.vertices
    local best, bestPoint, bestNormal = math.huge, nil, nil
    local function finished(v) return { (v[1] - cx) * s, (v[2] - cy) * s, (v[3] - cz) * s } end
    for _, t in ipairs(self.tris) do
        -- Only onto the part tagged `onTag` when asked (a deck mount onto the body, not onto a fitting
        -- standing on it).
        if onTag and vs[t[1] + 1][5] ~= onTag then goto continue end
        local a, b, c = finished(vs[t[1] + 1]), finished(vs[t[2] + 1]), finished(vs[t[3] + 1])
        local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
        local wx, wy, wz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
        local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
        local l = math.sqrt(nx * nx + ny * ny + nz * nz)
        -- Not onto a sliver: mount discovery skips triangles of under 1e-6 (twice their area).
        if l > 2e-6 and (nx * normal[1] + ny * normal[2] + nz * normal[3]) / l >= 0.45 then
            local q = closestOnTriangle(p, a, b, c)
            local dx, dy, dz = q[1] - x, q[2] - y, q[3] - z
            local d = dx * dx + dy * dy + dz * dz
            if d < best then best, bestPoint, bestNormal = d, q, { nx / l, ny / l, nz / l } end
        end
        ::continue::
    end
    return bestPoint or p, bestNormal or normal
end

return HullBuilder
