-- Collects a hull's geometry in Lua before it becomes a `Mesh`: closed lofts (rings of a cross-section
-- along the length, joined, with end caps), boxes (wings, pads) and mount sockets. `finish` centres
-- the hull and scales it to a radius (the legacy fighter's 1 by default), the sockets with it, and
-- writes the mesh, with each socket's pad built onto it (`MountPads`, in `mountForm`). The nose is at
-- -z (the engine's forward), right is +x, up is +y.
-- Design: doc/script/ship-generators.md

local HullRays = require("Shared.Helpers.HullRays")
local MountPads = require("Shared.Generation.Hulls.MountPads")

-- How far a socket's view is judged (`HullRays.openness`), a share of the hull's radius, and how
-- open it must be for its first place to do.
local OPEN_REACH, OPEN_ENOUGH = 0.4, 0.75
-- How open the best of its places must be, else the socket and its twin are dropped: walled in by the
-- hull, a turret there could hit nothing.
local OPEN_LEAST = 1 / 3
-- How far apart a socket with other places takes one: in footprints and in the hull's radius, more
-- than mount discovery asks.
local SPACING_FOOTPRINTS, SPACING = 2.4, 0.06
-- How far from mirrored a socket's twin may be for it to take a place (position in the hull's radius,
-- each part of the normal): inside mount discovery's 0.003.
local MIRROR_TOLERANCE = 0.002
-- How far straight off a socket nothing of the hull may stand for its place to rank with the clear
-- ones (`HullRays.clearOver`), in the hull's radius.
local CLEAR_OVER = 0.1

-- Lets the frame go on in a long build (`FrameScheduler:checkpoint`, in a task on the main thread);
-- nothing on a hull worker, where the scheduler isn't loaded.
local function checkpoint()
    local scheduler = package.loaded["Shared.Tools.FrameScheduler"]
    if scheduler then scheduler:checkpoint() end
end

---True when `n` {x, y, z} is a facing: near unit length, a number.
local function unitLength(n)
    local l = n[1] * n[1] + n[2] * n[2] + n[3] * n[3]
    return l > 0.25 and l < 4
end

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
-- `snap`'s grid of the faces: about this many faces a cube, and at most this many cubes along a side.
local GRID_FACES, GRID_MOST = 8, 48
-- How far a nozzle's faces lean at its rim, sideways to aft (`nozzle`).
local NOZZLE_LEAN = 1.2
local HullBuilder = Class("HullBuilder", function(self)
    self.vertices = {}
    self.tris = {}
    self.sockets = {}
    -- Engine exhausts: where a nozzle's flame leaves, {x, y, z, radius}, the flame going +z.
    self.exhausts = {}
    -- Its nozzles' mouths {x, y, z, radius}, a coarse level's too: their faces lean toward their axis (`nozzle`).
    self.nozzles = {}
    -- Docking ports: a bay's mouth {x, y, z} and the way out of it {dx, dy, dz}.
    self.ports = {}
    -- Moving parts (`part`): each its pivot {x, y, z}, axis {x, y, z} and what the caller says of it.
    self.parts = {}
    -- The hull style's form its mounts' pads are built in (`HullShapes:formSection`), and its axis
    -- {x, y, z} (`MountPads:onFlank`: a socket across it gets a cradle): up, or a station's spire.
    self.mountForm = nil
    self.mountAxis = nil
end)

-- `checkpoint`, for a generator's own long loops.
HullBuilder.checkpoint = checkpoint

-- What a part is, for the hull material (the second texture coordinate): the main body (where
-- windows go), a bridge, a canopy, an inlay (in the accent colour), an engine nozzle (its faces
-- looking back glow), a wing that carries mounts (they snap onto it), or anything else (nacelles,
-- fittings).
HullBuilder.Tag = { Hull = 0, Bridge = 1, Canopy = 2, Body = 3, Inlay = 4, Engine = 5, Wing = 6, Light = 8 }

-- A face whose plating is modelled (`HullSkin`): `Base` and its tone, times `Step`. The hull material draws no
-- plates over it, only fine seams: hull paint, dark structure, light plating, dark panels, a black recess and the
-- accent colour; and what glows: windows, light lines, and for a far level a lit run of windows (`Glazed`: as
-- bright as its panes are together). `Far` more: the tone on a far level, whose plates the material draws.
HullBuilder.Fitted = { Base = 9, Step = 0.05, Hull = 0, Dark = 1, Light = 2, Panel = 3, Void = 4, Accent = 5,
    Window = 6, Line = 7, Glazed = 8, Far = 10 }

-- A light's pattern, added to `Tag.Light` (the hull shader's `navLight`): steady in the hull's glow, a
-- bright white work light, a dim red and a dim amber lamp (steady), red and amber beacons, a white
-- strobe, a green guide.
HullBuilder.Light = { Steady = 0, Work = 1 * 0.05, DimRed = 2 * 0.05, DimAmber = 3 * 0.05, Red = 6 * 0.05,
    Amber = 7 * 0.05, Strobe = 8 * 0.05, Green = 9 * 0.05 }

-- The most grime a hull-tagged face carries: its tag over `Tag.Hull`, up to this (the hull shader darkens
-- the face by it).
local GRIME_MOST = 0.4

---The tag of a hull face grimed by `grime` (0 clean .. 1 sooted near black).
---@param grime number
---@return number
function HullBuilder.grimed(grime)
    return HullBuilder.Tag.Hull + math.max(0, math.min(1, grime)) * GRIME_MOST
end

---@return integer index 0-based, as the mesh counts
function HullBuilder:vertex(x, y, z, u, v)
    local vertices = self.vertices
    local roll = self.roll
    if roll then x, y = x * roll[1] - y * roll[2], x * roll[2] + y * roll[1] end
    if self.frame then x, y, z = self:toWorld(x, y, z) end
    vertices[#vertices + 1] = { x, y, z, u or 0, v or self.tag or 0, self.partIndex }
    -- A large hull is built over frames in a task.
    if #vertices % 256 == 0 then checkpoint() end
    return #vertices - 1
end

---Builds a moving part (a habitat ring that spins): what `build` adds is left out of the hull's mesh
---and finished into a mesh of its own, in the same space but about its pivot, turning about `axis`
---(`getParts`). It still counts for the hull's size and its sockets' snapping: the part at rest is
---where it is built.
---@param pivot number[] {x, y, z} where it turns about
---@param axis number[] {x, y, z} what it turns about (unit)
---@param info table|nil kept with it (e.g. how fast it turns; `slide`, how far it runs, is scaled with the hull)
---@param build fun()|nil what to build into it now (more later with `inPart`)
---@return integer index the part's, for `inPart`
function HullBuilder:part(pivot, axis, info, build)
    -- Inside `rolled`, its pivot and axis roll with what it is built of.
    local roll = self.roll
    if roll then
        local c, s = roll[1], roll[2]
        pivot = { pivot[1] * c - pivot[2] * s, pivot[1] * s + pivot[2] * c, pivot[3] }
        axis = { axis[1] * c - axis[2] * s, axis[1] * s + axis[2] * c, axis[3] }
    end
    self.parts[#self.parts + 1] = { pivot = pivot, axis = axis, info = info or {} }
    if build then self:inPart(#self.parts, build) end
    return #self.parts
end

---Adds what `build` adds to moving part `index` (`part`), built earlier.
---@param index integer
---@param build fun()
function HullBuilder:inPart(index, build)
    local before = self.partIndex
    self.partIndex = index
    build()
    self.partIndex = before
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

---Rolls what `build` adds about the z axis by `angle` (radians; x' = x cos - y sin, y' = x sin + y cos):
---a piece built on top of a spine, laid round it at another side. Rolls nest. Only the vertices roll:
---exhausts, ports, sockets and parts' pivots placed inside keep where they are given.
---@param angle number
---@param build fun()
function HullBuilder:rolled(angle, build)
    local before = self.roll
    local total = (before and before.angle or 0) + angle
    self.roll = { math.cos(total), math.sin(total), angle = total }
    build()
    self.roll = before
end

---Builds what `build` adds in `frame`, a placed and turned frame {o, x, y, z} (its origin and its unit
---axes, each {x, y, z}, in the frame it is given in): a part built along its own z, set down along any
---direction (a grammar's parts, `HullGrammar`). Frames nest, each in the one round it; `rolled` inside
---a frame rolls about the frame's z, and a frame takes no roll from round it. The vertices and the ports
---marked inside move with it; exhausts, sockets and parts' pivots keep where they are given.
---@param frame table {o, x, y, z}
---@param build fun()
function HullBuilder:framed(frame, build)
    local before = self.frame
    if before then
        local o = { self:toWorld(frame.o[1], frame.o[2], frame.o[3]) }
        frame = { o = o, x = self:dirToWorld(frame.x), y = self:dirToWorld(frame.y), z = self:dirToWorld(frame.z) }
    end
    local beforeRoll = self.roll
    self.frame, self.roll = frame, nil
    build()
    self.frame, self.roll = before, beforeRoll
end

---A point in the current frame (`framed`) in the hull's coordinates.
function HullBuilder:toWorld(x, y, z)
    local f = self.frame
    if not f then return x, y, z end
    local o, fx, fy, fz = f.o, f.x, f.y, f.z
    return o[1] + fx[1] * x + fy[1] * y + fz[1] * z, o[2] + fx[2] * x + fy[2] * y + fz[2] * z,
        o[3] + fx[3] * x + fy[3] * y + fz[3] * z
end

---A direction {x, y, z} in the current frame (`framed`) in the hull's coordinates.
function HullBuilder:dirToWorld(d)
    local f = self.frame
    if not f then return { d[1], d[2], d[3] } end
    local fx, fy, fz = f.x, f.y, f.z
    return { fx[1] * d[1] + fy[1] * d[2] + fz[1] * d[3], fx[2] * d[1] + fy[2] * d[2] + fz[2] * d[3],
        fx[3] * d[1] + fy[3] * d[2] + fz[3] * d[3] }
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
    if self.frame then mx, my, mz = self:toWorld(mx, my, mz) end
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

---Where the hull built so far has its middle and how far it reaches from there, as `finish` moves and scales it.
---@param center table|nil {x, y, z}: its middle where given (the middle of its box on an axis not given)
---@return table {x, y, z, far, low, high, long}: `low` and `high` its ends along y, `long` its length along z
function HullBuilder:extent(center)
    local minX, minY, minZ, maxX, maxY, maxZ = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
    for i, v in ipairs(self.vertices) do
        if i % 4096 == 0 then checkpoint() end
        minX, maxX = math.min(minX, v[1]), math.max(maxX, v[1])
        minY, maxY = math.min(minY, v[2]), math.max(maxY, v[2])
        minZ, maxZ = math.min(minZ, v[3]), math.max(maxZ, v[3])
    end
    local cx, cy, cz = (minX + maxX) / 2, (minY + maxY) / 2, (minZ + maxZ) / 2
    if center then cx, cy, cz = center.x or cx, center.y or cy, center.z or cz end
    local far = 0
    for i, v in ipairs(self.vertices) do
        if i % 4096 == 0 then checkpoint() end
        local dx, dy, dz = v[1] - cx, v[2] - cy, v[3] - cz
        far = math.max(far, dx * dx + dy * dy + dz * dz)
    end
    return { x = cx, y = cy, z = cz, far = math.sqrt(far), low = minY, high = maxY,
        long = maxZ - minZ }
end

---Centres the hull and scales it to `radius`, and writes the mesh: every triangle its own vertices
---(`flat`, the default), each corner's normal its face's, or with `smoothAngle` (degrees) the average of
---the faces sharing that corner within that angle of its own (hard edges stay sharp, shallow curves
---shade smooth: how hard-surface models are shaded); or smooth all over (`flat` false: shared vertices,
---normals averaged).
---@param radius number|nil 1 by default
---@param flat boolean|nil
---@param smoothAngle number|nil
---@param center table|nil {x, y, z}: the hull's centre where given (the middle of its box on an axis not
---given). Its mount pairs are mirrored about x = 0, so a hull mirrored about its own axis (a station's
---spire, its box lopsided by its piers) keeps that axis at x = 0. Its `s`, where given, is the scale in place
---of `radius`'s: a coarser build of a hull finished as the hull was (its `finishedTransform`) lines up with it.
---@return Mesh mesh, table[] sockets
function HullBuilder:finish(radius, flat, smoothAngle, center)
    radius = radius or 1
    if flat == nil then flat = true end
    local extent = self:extent(center)
    local cx, cy, cz = extent.x, extent.y, extent.z
    local s = (center and center.s) or radius / math.max(extent.far, 1e-9)
    -- How the hull was moved and scaled, for what a generator placed by it (cargo slots).
    self.finishedTransform = { cx = cx, cy = cy, cz = cz, s = s }

    local mesh = Mesh.Create()
    -- The moving parts' meshes, each about its pivot (finished coordinates)
    local partMeshes, pivots = {}, {}
    for k, part in ipairs(self.parts) do
        partMeshes[k] = { mesh = Mesh.Create(), n = 0 }
        local p = part.pivot
        pivots[k] = { (p[1] - cx) * s, (p[2] - cy) * s, (p[3] - cz) * s }
    end
    local main, origin = { mesh = mesh, n = 0 }, { 0, 0, 0 }
    -- The nozzle a face glowing aft is of, the nearest across the tail: nil for any other face.
    local function nozzleAt(a, b, c, normal)
        if #self.nozzles == 0 or a[5] ~= HullBuilder.Tag.Engine or normal[3] < 0.5 then return nil end
        local x, y = (a[1] + b[1] + c[1]) / 3, (a[2] + b[2] + c[2]) / 3
        local nearest, least = nil, math.huge
        for _, n in ipairs(self.nozzles) do
            local dx, dy = x - n[1], y - n[2]
            local apart = dx * dx + dy * dy
            if apart < least then nearest, least = n, apart end
        end
        return nearest
    end
    if flat then
        local vs = self.vertices
        -- The faces' unit normals, and the faces at each vertex (for the auto-smoothing).
        local normals, facesAt = {}, {}
        for i, t in ipairs(self.tris) do
            if i % 1024 == 0 then checkpoint() end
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
        local welded, corner = {}, {}
        for i, t in ipairs(self.tris) do
            -- Smoothing walks each corner's faces: the heaviest of these loops.
            if i % 256 == 0 then checkpoint() end
            local fn = normals[i]
            if fn then
                -- A moving part's face goes into its own mesh, about its pivot.
                local part = vs[t[1] + 1][6]
                local nozzle = nozzleAt(vs[t[1] + 1], vs[t[2] + 1], vs[t[3] + 1], fn)
                local target, o = main, origin
                if part then target, o = partMeshes[part], pivots[part] end
                for k = 1, 3 do
                    local v = vs[t[k] + 1]
                    local nx, ny, nz = fn[1], fn[2], fn[3]
                    if nozzle then
                        -- Leaning in by how far off the axis it is: the hull's shader reads its place in the bell.
                        local lean = NOZZLE_LEAN / nozzle[4]
                        nx, ny = (nozzle[1] - v[1]) * lean, (nozzle[2] - v[2]) * lean
                        nz = 1 / math.sqrt(nx * nx + ny * ny + 1)
                        nx, ny = nx * nz, ny * nz
                    elseif smoothAngle then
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
                    -- With `weld`, corners of one vertex and one normal are one vertex of the mesh.
                    local key = self.weld and t[k] * 262144 + math.floor(nx * 31.5 + 32) * 4096
                        + math.floor(ny * 31.5 + 32) * 64 + math.floor(nz * 31.5 + 32)
                    corner[k] = key and welded[key]
                    if not corner[k] then
                        target.mesh:addVertex((v[1] - cx) * s - o[1], (v[2] - cy) * s - o[2],
                            (v[3] - cz) * s - o[3], nx, ny, nz, v[4], v[5])
                        corner[k] = target.n
                        target.n = target.n + 1
                        if key then welded[key] = corner[k] end
                    end
                end
                target.mesh:addTri(corner[1], corner[2], corner[3])
            end
        end
    elseif #self.parts == 0 then
        for i, v in ipairs(self.vertices) do
            if i % 2048 == 0 then checkpoint() end
            mesh:addVertex((v[1] - cx) * s, (v[2] - cy) * s, (v[3] - cz) * s, 0, 1, 0, v[4], v[5])
        end
        for i, t in ipairs(self.tris) do
            if i % 2048 == 0 then checkpoint() end
            mesh:addTri(t[1], t[2], t[3])
        end
        mesh:computeNormals()
    else
        -- Shared vertices: each mesh numbers the ones its faces use
        local vs, index = self.vertices, {}
        local function at(target, key, o)
            local map = index[key]
            if not map then
                map = {}
                index[key] = map
            end
            return function(i)
                local j = map[i]
                if not j then
                    local w = vs[i + 1]
                    target.mesh:addVertex((w[1] - cx) * s - o[1], (w[2] - cy) * s - o[2], (w[3] - cz) * s - o[3],
                        0, 1, 0, w[4], w[5])
                    j = target.n
                    target.n = target.n + 1
                    map[i] = j
                end
                return j
            end
        end
        local mapOf = { [0] = at(main, 0, origin) }
        for k = 1, #self.parts do mapOf[k] = at(partMeshes[k], k, pivots[k]) end
        for i, t in ipairs(self.tris) do
            if i % 1024 == 0 then checkpoint() end
            local key = vs[t[1] + 1][6] or 0
            local m, target = mapOf[key], key == 0 and main or partMeshes[key]
            target.mesh:addTri(m(t[1]), m(t[2]), m(t[3]))
        end
        mesh:computeNormals()
        for _, pm in ipairs(partMeshes) do pm.mesh:computeNormals() end
    end
    self.finishedParts = {}
    for k, part in ipairs(self.parts) do
        local o = pivots[k]
        self.finishedParts[k] = { mesh = partMeshes[k].mesh, pivot = { x = o[1], y = o[2], z = o[3] },
            axis = { x = part.axis[1], y = part.axis[2], z = part.axis[3] }, info = part.info }
        -- How far it runs is a length of the hull's: scaled with it.
        if part.info.slide then
            local info = {}
            for key, value in pairs(part.info) do info[key] = value end
            info.slide = info.slide * s
            self.finishedParts[k].info = info
        end
    end

    -- A socket's zone by where it ends up, as mount discovery judges it: past 0.15 of the hull's
    -- half-length toward +z is "fore", toward -z "aft", between "mid". (Discovery counts +z as fore;
    -- the engine flies along -z, where these hulls have their nose.)
    local halfLength = math.max(extent.long * 0.5 * s, 1e-9)
    -- Mid wherever discovery takes mid (up to 0.35), so no socket sits on a boundary.
    local function zoneAt(z)
        local n = z / halfLength
        if math.abs(n) <= 0.3 then return Enums.Weapon.MountZone.Mid end
        return n > 0 and Enums.Weapon.MountZone.Fore or Enums.Weapon.MountZone.Aft
    end
    -- Starboard sockets are snapped onto the surface and their port twins mirrored from them, so a
    -- pair is exactly mirrored (as discovery wants) on a mirrored hull.
    local snapped = {}
    local function snapAt(socket, p, n)
        local x = (p[1] - cx) * s
        if socket.side == Enums.Weapon.MountSide.Port then x = -x end
        return self:snap(math.abs(x), (p[2] - cy) * s, (p[3] - cz) * s, { math.abs(n[1]), n[2], n[3] }, cx, cy, cz, s,
            socket.onTag)
    end
    local function placed(socket)
        local twin = nil
        if socket.side == Enums.Weapon.MountSide.Port then twin = snapped[socket.pairId] end
        -- Its twin dropped: so is it.
        if twin == false then return nil end
        if twin then
            return { -twin.at[1], twin.at[2], twin.at[3] }, { -twin.normal[1], twin.normal[2], twin.normal[3] }
        end
        local at, normal = snapAt(socket, socket.localPosition, socket.surfaceNormal or { 0, 1, 0 })
        -- Its other places in turn (`alternatives`), while the hull hides much of its view: the first
        -- open enough on both sides, its twin's (snapped on its own side) the mirror of its own (a
        -- hull's lopsided parts, its piers, mirror nothing) and apart from the sockets before it,
        -- nothing of the hull straight over it, else the most open of them; and none at all (nor its
        -- twin) where even that is walled in.
        if socket.alternatives then
            local lift = math.max((socket.footprintRadius or 0.05) * s, 0.04 * radius)
            local reach = (socket.openReach or OPEN_REACH) * radius
            -- As far apart as mount discovery keeps mounts (twice a footprint, 0.05 of the hull's radius).
            local spacing = math.max(lift * SPACING_FOOTPRINTS, SPACING * radius)
            local function view(p, n)
                checkpoint()
                local sAt, sNormal = snapAt(socket, p, n)
                local x = math.abs((p[1] - cx) * s)
                local pAt, pNormal = self:snap(-x, (p[2] - cy) * s, (p[3] - cz) * s, { -math.abs(n[1]), n[2], n[3] },
                    cx, cy, cz, s, socket.onTag)
                -- Mirrored within what mount discovery takes (its tolerance, `ArmamentRecipes`), with room:
                -- a curved part's faces are split one way on both sides, not mirrored, so its twins'
                -- normals differ a little.
                -- A place that snapped to no point or no facing (a sliver's) is none.
                for _, v in ipairs({ sAt[1], sAt[2], sAt[3], pAt[1], pAt[2], pAt[3] }) do
                    if v ~= v then return -1 end
                end
                if not (unitLength(sNormal) and unitLength(pNormal)) then return -1 end
                local dx, dy, dz = pAt[1] + sAt[1], pAt[2] - sAt[2], pAt[3] - sAt[3]
                local tolerance = MIRROR_TOLERANCE * radius
                if dx * dx + dy * dy + dz * dz > tolerance * tolerance
                    or math.abs(pNormal[1] + sNormal[1]) > MIRROR_TOLERANCE
                    or math.abs(pNormal[2] - sNormal[2]) > MIRROR_TOLERANCE
                    or math.abs(pNormal[3] - sNormal[3]) > MIRROR_TOLERANCE
                then
                    return -1
                end
                -- Apart from its twin and from the sockets placed before it (either side).
                if 2 * sAt[1] < spacing then return -1 end
                for _, other in pairs(snapped) do
                    if other then -- (not a pair dropped)
                        local ox, oy, oz = math.abs(other.at[1]) - sAt[1], other.at[2] - sAt[2], other.at[3] - sAt[3]
                        if ox * ox + oy * oy + oz * oz < spacing * spacing then return -1 end
                    end
                end
                -- Judged where its pair will stand: here and its mirror (its twin is set there).
                local mAt, mNormal = { -sAt[1], sAt[2], sAt[3] }, { -sNormal[1], sNormal[2], sNormal[3] }
                local open = math.min(HullRays.openness(mesh, sAt, sNormal, lift, reach),
                    HullRays.openness(mesh, mAt, mNormal, lift, reach))
                -- Walled in straight over it: below every place that isn't, above none at all.
                local over = CLEAR_OVER * radius
                if not (HullRays.clearOver(mesh, sAt, sNormal, lift, over)
                        and HullRays.clearOver(mesh, mAt, mNormal, lift, over)) then
                    open = open - 0.99
                end
                return open, sAt, sNormal
            end
            local best = view(socket.localPosition, socket.surfaceNormal or { 0, 1, 0 })
            if best < OPEN_ENOUGH then
                for _, other in ipairs(socket.alternatives) do
                    local open, otherAt, otherNormal = view(other.localPosition, other.surfaceNormal)
                    if open > best then
                        best, at, normal = open, otherAt, otherNormal
                        if open >= OPEN_ENOUGH then break end
                    end
                end
            end
            if best < OPEN_LEAST then
                snapped[socket.pairId or socket.socketId] = false
                return nil
            end
        end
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
        copy.alternatives, copy.openReach = nil, nil
        -- On the hull's surface: mount discovery takes a socket only on a triangle facing its way.
        -- None where the hull walls it in.
        local at, normal = placed(socket)
        if at then
            copy.localPosition = Position(at[1], at[2], at[3])
            copy.zone = zoneAt(at[3])
            copy.surfaceNormal = Vec3f(normal[1], normal[2], normal[3])
            -- No smaller than mount discovery takes (a footprint of 0.025, a clearance of 0.05, on a hull
            -- of radius 1): a pad scaled down with a long hull would otherwise refuse its mount.
            local r = radius
            copy.footprintRadius = math.max((socket.footprintRadius or 0.05) * s, (socket.plinth and 0.026 or 0.04) * r)
            copy.forwardClearance = math.max((socket.forwardClearance or 0.2) * s, 0.08 * r)
            copy.clearanceHeight = math.max((socket.clearanceHeight or 0.05) * s, 0.02 * r)
            sockets[i] = copy
        end
    end
    -- In the order they were added, without the ones dropped.
    local kept = {}
    for i = 1, #self.sockets do
        if sockets[i] then kept[#kept + 1] = sockets[i] end
    end
    sockets = kept
    -- Each socket's pad (`MountPads`), built onto the hull where the socket ended up, sunk no deeper
    -- than the hull under it is thick; its turret stands on the middle of the pad's deck, where the
    -- socket moves (`padded`: an empty mount can be shown on it, `TurretLoadoutGenerator:showEmpty`).
    -- A socket on a plinth its hull models itself (`plinth`) gets none and stays where it is.
    if #sockets > 0 then
        local rays = HullRays.of(mesh)
        local pads = {}
        for i, socket in ipairs(sockets) do
            local p, n = socket.localPosition, socket.surfaceNormal
            local at, normal = { p.x, p.y, p.z }, { n.x, n.y, n.z }
            pads[i] = { at = at, normal = normal, sunk = MountPads:sunk(rays, at, normal, socket.footprintRadius) }
        end
        for i, socket in ipairs(sockets) do
            local pad = pads[i]
            if not socket.plinth then
                local top = MountPads:add(mesh, self.mountForm, socket.mountRole == Enums.Weapon.MountRole.Missile,
                    pad.at, pad.normal, socket.footprintRadius, pad.sunk, rays, self.mountAxis)
                socket.localPosition = Position(top[1], top[2], top[3])
            end
            socket.padded = true
        end
    end
    self.finishedPorts = {}
    for i, p in ipairs(self.ports) do
        self.finishedPorts[i] = { x = (p[1] - cx) * s, y = (p[2] - cy) * s, z = (p[3] - cz) * s, dx = p[4], dy = p[5],
            dz = p[6] }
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
    self:nozzle(x, y, z, radius)
end

---Marks a nozzle's mouth for its look alone, on a coarse level no flame is told of. The normals of its faces
---(tagged `Engine`, looking +z) lean toward its axis by how far off it they are, `NOZZLE_LEAN` at `radius`: the
---hull's shader draws the hot throat and the dark rim by that (`shiphull.glsl`, its `NOZZLE_LEAN` the same).
---@param x number
---@param y number
---@param z number
---@param radius number
function HullBuilder:nozzle(x, y, z, radius)
    self.nozzles[#self.nozzles + 1] = { x, y, z, radius }
end

---Marks a docking bay's mouth and the way out of it (unit), for a station's docking ports.
---Inside a frame (`framed`) both are given in it.
---@return table port {x, y, z, dx, dy, dz}, for what the caller records of it (a mouth's half sizes)
function HullBuilder:port(x, y, z, dx, dy, dz)
    if self.frame then
        x, y, z = self:toWorld(x, y, z)
        local d = self:dirToWorld({ dx, dy, dz })
        dx, dy, dz = d[1], d[2], d[3]
    end
    local port = { x, y, z, dx, dy, dz }
    self.ports[#self.ports + 1] = port
    return port
end

---The docking ports in the finished hull's coordinates (after `finish`): {x, y, z, dx, dy, dz}[].
---@return table[]
function HullBuilder:getPorts()
    return self.finishedPorts or {}
end

---The moving parts (after `finish`): each its mesh (about its pivot), pivot {x, y, z} in the finished
---hull's coordinates, axis {x, y, z} and what `part` was told of it.
---@return table[]
function HullBuilder:getParts()
    return self.finishedParts or {}
end

---The exhausts in the finished hull's coordinates (after `finish`): {x, y, z, radius}[].
---@return table[]
function HullBuilder:getExhausts()
    return self.finishedExhausts or {}
end

---The closest point to `px, py, pz` on the triangle a, b, c (each x, y, z).
local function closestOnTriangle(px, py, pz, ax, ay, az, bx, by, bz, cx, cy, cz)
    local abx, aby, abz = bx - ax, by - ay, bz - az
    local acx, acy, acz = cx - ax, cy - ay, cz - az
    local apx, apy, apz = px - ax, py - ay, pz - az
    local d1, d2 = abx * apx + aby * apy + abz * apz, acx * apx + acy * apy + acz * apz
    if d1 <= 0 and d2 <= 0 then return ax, ay, az end
    local bpx, bpy, bpz = px - bx, py - by, pz - bz
    local d3, d4 = abx * bpx + aby * bpy + abz * bpz, acx * bpx + acy * bpy + acz * bpz
    if d3 >= 0 and d4 <= d3 then return bx, by, bz end
    local vc = d1 * d4 - d3 * d2
    if vc <= 0 and d1 >= 0 and d3 <= 0 then
        local t = d1 / (d1 - d3)
        return ax + abx * t, ay + aby * t, az + abz * t
    end
    local cpx, cpy, cpz = px - cx, py - cy, pz - cz
    local d5, d6 = abx * cpx + aby * cpy + abz * cpz, acx * cpx + acy * cpy + acz * cpz
    if d6 >= 0 and d5 <= d6 then return cx, cy, cz end
    local vb = d5 * d2 - d1 * d6
    if vb <= 0 and d2 >= 0 and d6 <= 0 then
        local t = d2 / (d2 - d6)
        return ax + acx * t, ay + acy * t, az + acz * t
    end
    local va = d3 * d6 - d5 * d4
    if va <= 0 and (d4 - d3) >= 0 and (d5 - d6) >= 0 then
        local t = (d4 - d3) / ((d4 - d3) + (d5 - d6))
        return bx + (cx - bx) * t, by + (cy - by) * t, bz + (cz - bz) * t
    end
    local denom = 1 / (va + vb + vc)
    local v, w = vb * denom, vc * denom
    return ax + abx * v + acx * w, ay + aby * v + acy * w, az + abz * v + acz * w
end

---The hull's triangles in finished coordinates (centred on `cx, cy, cz`, scaled by `s`), for `snap`:
---flat arrays of their corners (9 numbers each), unit normals (3 each; none for a sliver: mount
---discovery skips triangles of under 1e-6, twice their area), the spheres round them (their middles,
---3 each, and radii) and tags. Made once a finish.
function HullBuilder:finishedFaces(cx, cy, cz, s)
    local faces = self.faces
    if faces and faces.cx == cx and faces.cy == cy and faces.cz == cz and faces.s == s
        and faces.count == #self.tris
    then
        return faces
    end
    local corners, normals, tags, vs = {}, {}, {}, self.vertices
    -- A moving part's faces (`part`): nothing snaps onto them (a mount there would be left behind).
    local moving = {}
    local middles, radii = {}, {}
    for i, t in ipairs(self.tris) do
        local a, b, c = vs[t[1] + 1], vs[t[2] + 1], vs[t[3] + 1]
        local ax, ay, az = (a[1] - cx) * s, (a[2] - cy) * s, (a[3] - cz) * s
        local bx, by, bz = (b[1] - cx) * s, (b[2] - cy) * s, (b[3] - cz) * s
        local qx, qy, qz = (c[1] - cx) * s, (c[2] - cy) * s, (c[3] - cz) * s
        local k = (i - 1) * 9
        corners[k + 1], corners[k + 2], corners[k + 3] = ax, ay, az
        corners[k + 4], corners[k + 5], corners[k + 6] = bx, by, bz
        corners[k + 7], corners[k + 8], corners[k + 9] = qx, qy, qz
        local ux, uy, uz = bx - ax, by - ay, bz - az
        local wx, wy, wz = qx - ax, qy - ay, qz - az
        local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
        local l = math.sqrt(nx * nx + ny * ny + nz * nz)
        local n = (i - 1) * 3
        if l > 2e-6 then
            normals[n + 1], normals[n + 2], normals[n + 3] = nx / l, ny / l, nz / l
        else
            normals[n + 1], normals[n + 2], normals[n + 3] = 0, 0, 0
        end
        tags[i] = a[5]
        moving[i] = a[6] ~= nil
        local mx, my, mz = (ax + bx + qx) / 3, (ay + by + qy) / 3, (az + bz + qz) / 3
        middles[n + 1], middles[n + 2], middles[n + 3] = mx, my, mz
        radii[i] = math.sqrt(math.max(
            (ax - mx) ^ 2 + (ay - my) ^ 2 + (az - mz) ^ 2,
            (bx - mx) ^ 2 + (by - my) ^ 2 + (bz - mz) ^ 2,
            (qx - mx) ^ 2 + (qy - my) ^ 2 + (qz - mz) ^ 2))
    end
    faces = { cx = cx, cy = cy, cz = cz, s = s, count = #self.tris, corners = corners, normals = normals, tags = tags,
        moving = moving, middles = middles, radii = radii }
    self.faces = faces
    return faces
end

---The point on the hull's surface nearest `x, y, z` (finished coordinates) on a triangle facing
---`normal` (within about 63 degrees), and that triangle's normal; the point itself when none faces it.
---With `onTag`, only triangles of the parts with that tag (`HullBuilder.Tag`).
---@return number[] point, number[] normal
---The faces of `faces` in a grid of cubes (made on first use): each cube's list of the faces whose
---boxes reach into it, in order, so `snap` looks only at the faces near its point.
local function faceGrid(faces)
    if faces.grid then return faces.grid end
    checkpoint()
    local corners, count = faces.corners, faces.count
    local minX, minY, minZ, maxX, maxY, maxZ = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
    for k = 1, count * 9, 3 do
        local x, y, z = corners[k], corners[k + 1], corners[k + 2]
        if x < minX then minX = x end
        if x > maxX then maxX = x end
        if y < minY then minY = y end
        if y > maxY then maxY = y end
        if z < minZ then minZ = z end
        if z > maxZ then maxZ = z end
    end
    -- About GRID_FACES faces a cube, along its longest side at most GRID_MOST cubes.
    local across = math.max(4, math.min(GRID_MOST, math.floor((count / GRID_FACES) ^ (1 / 3) + 0.5)))
    local size = math.max(maxX - minX, maxY - minY, maxZ - minZ, 1e-9) / across
    local nx = math.max(1, math.ceil((maxX - minX) / size))
    local ny = math.max(1, math.ceil((maxY - minY) / size))
    local nz = math.max(1, math.ceil((maxZ - minZ) / size))
    local function cell(v, low, n) return math.max(0, math.min(n - 1, math.floor((v - low) / size))) end
    local cells = {}
    for i = 1, count do
        if i % 4096 == 0 then checkpoint() end
        local k = (i - 1) * 9
        local ax, ay, az = corners[k + 1], corners[k + 2], corners[k + 3]
        local bx, by, bz = corners[k + 4], corners[k + 5], corners[k + 6]
        local qx, qy, qz = corners[k + 7], corners[k + 8], corners[k + 9]
        for ix = cell(math.min(ax, bx, qx), minX, nx), cell(math.max(ax, bx, qx), minX, nx) do
            for iy = cell(math.min(ay, by, qy), minY, ny), cell(math.max(ay, by, qy), minY, ny) do
                for iz = cell(math.min(az, bz, qz), minZ, nz), cell(math.max(az, bz, qz), minZ, nz) do
                    local key = ix + nx * (iy + ny * iz)
                    local list = cells[key]
                    if not list then
                        list = {}
                        cells[key] = list
                    end
                    list[#list + 1] = i
                end
            end
        end
    end
    faces.grid = { minX = minX, minY = minY, minZ = minZ, size = size, nx = nx, ny = ny, nz = nz, cells = cells,
        seen = {}, pass = 0 }
    return faces.grid
end

---The point on the hull's surface nearest `x, y, z` (finished coordinates) on a triangle facing
---`normal` (within about 63 degrees), and that triangle's normal; the point itself when none faces it.
---With `onTag`, only triangles of the parts with that tag (`HullBuilder.Tag`); never a moving part's
---(`part`). Of triangles as near,
---the first added. It looks through the faces' grid outward from the point, cube shell by shell, until
---no face it hasn't seen can be nearer.
---@return number[] point, number[] normal
function HullBuilder:snap(x, y, z, normal, cx, cy, cz, s, onTag)
    local faces = self:finishedFaces(cx, cy, cz, s)
    local corners, normals, tags, moving = faces.corners, faces.normals, faces.tags, faces.moving
    local middles, radii = faces.middles, faces.radii
    local grid = faceGrid(faces)
    local cells, seen, size = grid.cells, grid.seen, grid.size
    local gx, gy, gz = grid.nx, grid.ny, grid.nz
    grid.pass = grid.pass + 1
    local pass = grid.pass
    local mx, my, mz = normal[1], normal[2], normal[3]
    local best, bestFace, bx, by, bz = math.huge, nil, x, y, z
    -- The nearest found so far, as a distance: a triangle whose sphere lies wholly farther is passed by.
    local bestDistance = math.huge

    local function look(list)
        for j = 1, #list do
            local i = list[j]
            if seen[i] ~= pass then
                seen[i] = pass
                -- Only onto the part tagged `onTag` when asked (a deck mount onto the body, not onto a
                -- fitting standing on it); not onto a sliver (its normal none).
                local n = (i - 1) * 3
                local nx, ny, nz = normals[n + 1], normals[n + 2], normals[n + 3]
                local ex, ey, ez = middles[n + 1] - x, middles[n + 2] - y, middles[n + 3] - z
                local reach = bestDistance + radii[i]
                if not moving[i] and (not onTag or tags[i] == onTag) and nx * mx + ny * my + nz * mz >= 0.45
                    and ex * ex + ey * ey + ez * ez <= reach * reach
                then
                    local k = (i - 1) * 9
                    local qx, qy, qz = closestOnTriangle(x, y, z,
                        corners[k + 1], corners[k + 2], corners[k + 3],
                        corners[k + 4], corners[k + 5], corners[k + 6],
                        corners[k + 7], corners[k + 8], corners[k + 9])
                    local dx, dy, dz = qx - x, qy - y, qz - z
                    local d = dx * dx + dy * dy + dz * dz
                    if d < best or (d == best and i < bestFace) then
                        best, bestFace, bx, by, bz = d, i, qx, qy, qz
                        bestDistance = math.sqrt(d)
                    end
                end
            end
        end
    end

    -- The point's cube (it may lie outside the grid), and how many shells reach the grid's far side.
    local px = math.floor((x - grid.minX) / size)
    local py = math.floor((y - grid.minY) / size)
    local pz = math.floor((z - grid.minZ) / size)
    local shells = math.max(px, gx - 1 - px, py, gy - 1 - py, pz, gz - 1 - pz, 0)
    for r = 0, shells do
        -- A face in no cube seen yet lies at least r - 1 cubes off.
        if bestDistance < (r - 1) * size then break end
        for ix = math.max(0, px - r), math.min(gx - 1, px + r) do
            local edgeX = math.abs(ix - px) == r
            for iy = math.max(0, py - r), math.min(gy - 1, py + r) do
                local list
                if edgeX or math.abs(iy - py) == r then
                    for iz = math.max(0, pz - r), math.min(gz - 1, pz + r) do
                        list = cells[ix + gx * (iy + gy * iz)]
                        if list then look(list) end
                    end
                else
                    for iz = pz - r, pz + r, 2 * r do
                        if iz >= 0 and iz < gz then
                            list = cells[ix + gx * (iy + gy * iz)]
                            if list then look(list) end
                        end
                    end
                end
            end
        end
    end
    if not bestFace then return { x, y, z }, normal end
    local n = (bestFace - 1) * 3
    return { bx, by, bz }, { normals[n + 1], normals[n + 2], normals[n + 3] }
end

return HullBuilder
