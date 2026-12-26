---Places weapon mounts on a generated hull mesh.
---Matches ordered mount specs (zone, side, surface band, size class, role)
---against either the hull's structural sockets or sampled surface
---candidates, keeping port/starboard pairs mirrored, sufficiently spaced
---and inside their longitudinal zone. Returns mount records (local position,
---surface normal, rotation, arc, socket id) consumed by LoadoutGenerator and
---ShipArmamentManager.
---@class HullMountDiscovery
---@overload fun(): HullMountDiscovery
local HullMountDiscovery = Class("HullMountDiscovery", function() end)

local MeshIndexData = require("Shared.Helpers.MeshIndexData")
local ffi = require("ffi")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local HullRays = require("Shared.Helpers.HullRays")

local DEFAULT_NORMAL = Vec3f(0, 1, 0)
local DEFAULT_FACING = Vec3f(0, 0, 1)
local MountSide = Enums.Weapon.MountSide
local MountZone = Enums.Weapon.MountZone
local MountSurfaceBand = Enums.Weapon.MountSurfaceBand

local function copyVec3(value)
    return Vec3f(value.x, value.y, value.z)
end

local function normalForSpec(spec)
    if spec.normal then
        return spec.normal
    end

    local surfaceBand = spec.surfaceBand or MountSurfaceBand.Dorsal
    if surfaceBand == MountSurfaceBand.Ventral
        or surfaceBand == MountSurfaceBand.Bottom
        or surfaceBand == MountSurfaceBand.Underside
    then
        return Vec3f(0, -1, 0)
    end
    if surfaceBand == MountSurfaceBand.Side then
        if spec.side == MountSide.Port then
            return Vec3f(-1, 0, 0)
        elseif spec.side == MountSide.Starboard then
            return Vec3f(1, 0, 0)
        end
    end
    return DEFAULT_NORMAL
end

local function distanceSquared(a, b)
    local dx = a.x - b.x
    local dy = a.y - b.y
    local dz = a.z - b.z
    return dx * dx + dy * dy + dz * dz
end

local function mirrorAcrossX(position, center)
    return Vec3f(
        2 * center.x - position.x,
        position.y,
        position.z)
end

local function normalsAreMirrored(first, second, tolerance)
    return math.abs(first.x + second.x) <= tolerance
        and math.abs(first.y - second.y) <= tolerance
        and math.abs(first.z - second.z) <= tolerance
end

local function pointOnTriangle(point, triangle, tolerance)
    local a = triangle[1]
    local b = triangle[2]
    local c = triangle[3]
    local abx = b.x - a.x
    local aby = b.y - a.y
    local abz = b.z - a.z
    local acx = c.x - a.x
    local acy = c.y - a.y
    local acz = c.z - a.z
    local nx = aby * acz - abz * acy
    local ny = abz * acx - abx * acz
    local nz = abx * acy - aby * acx
    local normalLength = math.sqrt(nx * nx + ny * ny + nz * nz)
    -- Degenerate only relative to the triangle's own size: a generated hull is scaled to unit radius,
    -- and its small faces (where rings bunch up) are far below any absolute area threshold.
    local edgeScale = (abx * abx + aby * aby + abz * abz) * (acx * acx + acy * acy + acz * acz)
    if normalLength <= 1e-9 * math.sqrt(edgeScale) then
        return false
    end

    local apx = point.x - a.x
    local apy = point.y - a.y
    local apz = point.z - a.z
    local planeDistance = math.abs(apx * nx + apy * ny + apz * nz) / normalLength
    if planeDistance > tolerance then
        return false
    end

    local d00 = abx * abx + aby * aby + abz * abz
    local d01 = abx * acx + aby * acy + abz * acz
    local d11 = acx * acx + acy * acy + acz * acz
    local d20 = apx * abx + apy * aby + apz * abz
    local d21 = apx * acx + apy * acy + apz * acz
    local denominator = d00 * d11 - d01 * d01
    if math.abs(denominator) <= 1e-9 * d00 * d11 then
        return false
    end

    local v = (d11 * d20 - d01 * d21) / denominator
    local w = (d00 * d21 - d01 * d20) / denominator
    local u = 1 - v - w
    local barycentricTolerance = 0.0001
    return u >= -barycentricTolerance
        and v >= -barycentricTolerance
        and w >= -barycentricTolerance
end

local function findMirroredSurfaceCandidate(portCandidate, starboardCandidates, mirroredPosition, tolerance)
    for _, candidate in ipairs(starboardCandidates) do
        if normalsAreMirrored(portCandidate.surfaceNormal, candidate.surfaceNormal, tolerance)
            and pointOnTriangle(mirroredPosition, candidate.triangle, tolerance)
        then
            return candidate
        end
    end
    return nil
end

local function inZone(position, center, longitudinalRadius, zone)
    local normalizedZ = (position.z - center.z) / longitudinalRadius

    if zone == MountZone.Fore then
        return normalizedZ >= 0.15
    elseif zone == MountZone.Aft then
        return normalizedZ <= -0.15
    elseif zone == MountZone.Mid then
        return math.abs(normalizedZ) <= 0.35
    end

    return true
end

local function longitudinalRadiusForMesh(mesh)
    local minimumZ = math.huge
    local maximumZ = -math.huge
    for index = 0, mesh:getVertexCount() - 1 do
        if index % 16384 == 0 then FrameScheduler:checkpoint() end
        local vertex = mesh:getVertex(index)
        minimumZ = math.min(minimumZ, vertex.pz)
        maximumZ = math.max(maximumZ, vertex.pz)
    end
    return math.max((maximumZ - minimumZ) * 0.5, 0.0001)
end

local function transverseRadiusForMesh(mesh)
    local minimumX = math.huge
    local maximumX = -math.huge
    for index = 0, mesh:getVertexCount() - 1 do
        if index % 16384 == 0 then FrameScheduler:checkpoint() end
        local vertex = mesh:getVertex(index)
        minimumX = math.min(minimumX, vertex.px)
        maximumX = math.max(maximumX, vertex.px)
    end
    return math.max((maximumX - minimumX) * 0.5, 0.0001)
end

local function onSide(position, center, transverseRadius, side)
    local normalizedX = (position.x - center.x) / transverseRadius

    if side == MountSide.Port then
        return normalizedX <= -0.08
    elseif side == MountSide.Starboard then
        return normalizedX >= 0.08
    end

    return true
end

local function onStrictSide(position, center, side)
    if side == MountSide.Port then
        return position.x < center.x
    elseif side == MountSide.Starboard then
        return position.x > center.x
    end

    return true
end

---The mesh's triangles, read once for a discovery: the vertices' places (`vx`, `vy`, `vz`, by vertex
---index), and of each triangle that isn't degenerate (relative to its own edges: small faces of a
---unit-sized hull count) its corners (`a`, `b`, `c`), its normal unscaled (`nx`, `ny`, `nz`) and that
---normal's length (`len`), in the mesh's order. Arrays of their size and no tables: a station's hundred thousand
---triangles, in eleven tables that grow, leave several times their size as garbage in the game's own heap.
---@param mesh Mesh
---@return table
local function readGeometry(mesh)
    local vertexCount, indexCount = mesh:getVertexCount(), mesh:getIndexCount()
    local function places() return ffi.new("double[?]", math.max(1, vertexCount)) end
    local vx, vy, vz = places(), places(), places()
    for index = 0, vertexCount - 1 do
        if index % 16384 == 0 then FrameScheduler:checkpoint() end
        local vertex = mesh:getVertex(index)
        vx[index], vy[index], vz[index] = vertex.px, vertex.py, vertex.pz
    end
    -- By triangle, from 1.
    local triangles = math.floor(indexCount / 3) + 1
    local function corners() return ffi.new("int32_t[?]", triangles) end
    local function sizes() return ffi.new("double[?]", triangles) end
    local a, b, c, normalX, normalY, normalZ, len = corners(), corners(), corners(), sizes(), sizes(), sizes(), sizes()
    local n = 0
    MeshIndexData.read(mesh, function(indices)
        for index = 0, indexCount - 3, 3 do
            if index % 24576 == 0 then FrameScheduler:checkpoint() end
            local i0, i1, i2 = tonumber(indices[index]), tonumber(indices[index + 1]), tonumber(indices[index + 2])
            if math.min(i0, i1, i2) >= 0 and math.max(i0, i1, i2) < vertexCount then
                local x0, x1, x2 = vx[i0], vx[i1], vx[i2]
                local e1x, e1y, e1z = x1 - x0, vy[i1] - vy[i0], vz[i1] - vz[i0]
                local e2x, e2y, e2z = x2 - x0, vy[i2] - vy[i0], vz[i2] - vz[i0]
                local nx = e1y * e2z - e1z * e2y
                local ny = e1z * e2x - e1x * e2z
                local nz = e1x * e2y - e1y * e2x
                local normalLength = math.sqrt(nx * nx + ny * ny + nz * nz)
                local edgeScale = math.sqrt((e1x * e1x + e1y * e1y + e1z * e1z) * (e2x * e2x + e2y * e2y + e2z * e2z))
                if normalLength > 1e-9 * edgeScale and normalLength > 0 then
                    n = n + 1
                    a[n], b[n], c[n] = i0, i1, i2
                    normalX[n], normalY[n], normalZ[n], len[n] = nx, ny, nz, normalLength
                end
            end
        end
    end)
    return { n = n, vx = vx, vy = vy, vz = vz, a = a, b = b, c = c, nx = normalX, ny = normalY, nz = normalZ,
        len = len }
end

---How near triangle `t` of `g` faces `desiredNormal` (of length `desiredLength`): the cosine.
local function facing(g, t, desiredNormal, desiredLength)
    return (g.nx[t] * desiredNormal.x + g.ny[t] * desiredNormal.y + g.nz[t] * desiredNormal.z)
        / (g.len[t] * desiredLength)
end

local function lengthOf(desiredNormal)
    local desiredLength = math.sqrt(
        desiredNormal.x * desiredNormal.x
            + desiredNormal.y * desiredNormal.y
            + desiredNormal.z * desiredNormal.z)
    assert(desiredLength > 0.000001, "hull mount discovery requires a non-zero surface normal")
    return desiredLength
end

---Triangle `t` of `g` as a surface candidate: its middle, its unit normal and its corners.
local function candidateOf(g, t)
    local vx, vy, vz = g.vx, g.vy, g.vz
    local a, b, c, len = g.a[t], g.b[t], g.c[t], g.len[t]
    return {
        position = Vec3f(
            (vx[a] + vx[b] + vx[c]) / 3.0,
            (vy[a] + vy[b] + vy[c]) / 3.0,
            (vz[a] + vz[b] + vz[c]) / 3.0),
        surfaceNormal = Vec3f(g.nx[t] / len, g.ny[t] / len, g.nz[t] / len),
        triangle = {
            Vec3f(vx[a], vy[a], vz[a]),
            Vec3f(vx[b], vy[b], vz[b]),
            Vec3f(vx[c], vy[c], vz[c]),
        },
    }
end

---The triangles of `g` that face within `minNormalDot` of `desiredNormal`, as surface candidates, in
---the mesh's order.
local function collectSurfaceCandidates(g, desiredNormal, minNormalDot)
    local desiredLength = lengthOf(desiredNormal)
    local candidates = {}
    for t = 1, g.n do
        if facing(g, t, desiredNormal, desiredLength) >= minNormalDot then
            candidates[#candidates + 1] = candidateOf(g, t)
        end
    end
    return candidates
end

local function findStructuralSocket(structuralSockets, spec, strict)
    if type(structuralSockets) ~= "table" then
        return nil
    end
    local requestedSocketId = spec.socketId
    if strict and not requestedSocketId and spec.pairId then
        requestedSocketId = spec.pairId .. "_" .. tostring(spec.side)
    end
    for _, socket in ipairs(structuralSockets) do
        local sameIdentity
        if strict then
            sameIdentity = requestedSocketId ~= nil
                and socket.socketId == requestedSocketId
        else
            sameIdentity = (spec.socketId ~= nil
                    and socket.socketId == spec.socketId)
                or (spec.pairId ~= nil
                    and socket.socketId == spec.pairId)
                or (spec.pairId ~= nil
                    and socket.pairId == spec.pairId)
        end
        if sameIdentity and socket.side == spec.side then
            return socket
        end
    end
    return nil
end

local function validateStructuralSocketRecords(structuralSockets)
    assert(type(structuralSockets) == "table",
        "strict structural discovery requires structural socket records")
    local socketIds = {}
    local pairSides = {}
    for index, socket in ipairs(structuralSockets) do
        assert(type(socket) == "table",
            "strict structural socket record " .. tostring(index) .. " must be a table")
        assert(type(socket.socketId) == "string" and #socket.socketId > 0,
            "strict structural socket record " .. tostring(index)
                .. " requires a non-empty socketId")
        assert(not socketIds[socket.socketId],
            "strict structural socket records must not duplicate socketId " .. socket.socketId)
        socketIds[socket.socketId] = true
        assert(socket.side == MountSide.Port or socket.side == MountSide.Starboard,
            "strict structural socket record " .. tostring(index)
                .. " requires a port or starboard side")
        if socket.pairId ~= nil then
            local pairSide = tostring(socket.pairId) .. "|" .. socket.side
            assert(not pairSides[pairSide],
                "strict structural socket records must not duplicate pair side " .. pairSide)
            pairSides[pairSide] = true
        end
    end
end

local function validatePairSpecifications(mountSpecs, requireStructuralSockets)
    local membersByPair = {}
    for index, spec in ipairs(mountSpecs) do
        if requireStructuralSockets then
            assert((type(spec.socketId) == "string" and #spec.socketId > 0)
                or (type(spec.pairId) == "string" and #spec.pairId > 0),
                "strict structural hull mount " .. tostring(spec.mountId)
                    .. " requires a non-empty socketId or pairId")
            assert(spec.side == MountSide.Port or spec.side == MountSide.Starboard,
                "strict structural hull mount " .. tostring(spec.mountId)
                    .. " requires a port or starboard side")
        end
        if spec.pairId then
            assert(spec.side == MountSide.Port or spec.side == MountSide.Starboard,
                "paired hull mount " .. tostring(spec.pairId)
                    .. " requires a port or starboard side")
            local members = membersByPair[spec.pairId]
            if not members then
                members = {}
                membersByPair[spec.pairId] = members
            end
            table.insert(members, { index = index, spec = spec })
        end
    end

    local pairIndexByIndex = {}
    for pairId, members in pairs(membersByPair) do
        assert(#members == 2,
            "paired hull mount " .. tostring(pairId)
                .. " requires exactly one port and one starboard specification")
        local first = members[1]
        local second = members[2]
        local port = first.spec.side == MountSide.Port and first or second
        local starboard = first.spec.side == MountSide.Starboard and first or second
        assert(port.spec.side == MountSide.Port and starboard.spec.side == MountSide.Starboard,
            "paired hull mount " .. tostring(pairId)
                .. " requires one port and one starboard specification")
        assert(port.spec.zone == starboard.spec.zone,
            "paired hull mount " .. tostring(pairId)
                .. " must use the same requested zone on both sides")
        if requireStructuralSockets then
            assert(port.spec.zone ~= nil,
                "strict paired hull mount " .. tostring(pairId)
                    .. " requires a requested zone")
            assert(port.spec.surfaceBand ~= nil and starboard.spec.surfaceBand ~= nil,
                "strict paired hull mount " .. tostring(pairId)
                    .. " requires a surface band on both sides")
            assert(port.spec.surfaceBand == starboard.spec.surfaceBand,
                "strict paired hull mount " .. tostring(pairId)
                    .. " must use the same requested surface band on both sides")
        else
            assert(port.spec.surfaceBand == nil
                or starboard.spec.surfaceBand == nil
                or port.spec.surfaceBand == starboard.spec.surfaceBand,
                "paired hull mount " .. tostring(pairId)
                    .. " must use the same requested surface band on both sides")
        end
        pairIndexByIndex[port.index] = starboard.index
        pairIndexByIndex[starboard.index] = port.index
    end
    return pairIndexByIndex
end

local function assertStructuralSocketContract(socket, spec, label, strict)
    local identity = spec.socketId
    if not identity and spec.pairId then
        identity = spec.pairId .. "_" .. tostring(spec.side)
    end
    if not strict then
        assert(socket.side == spec.side,
            "structural " .. label .. " socket must match requested side for " .. tostring(identity))
        return
    end
    if spec.pairId then
        assert(socket.pairId == spec.pairId,
            "structural " .. label .. " socket must share pairId " .. tostring(spec.pairId))
    else
        assert(socket.socketId == spec.socketId,
            "structural " .. label .. " socket must match socketId " .. tostring(spec.socketId))
    end
    assert(socket.side == spec.side,
        "structural " .. label .. " socket must match requested side for " .. tostring(identity))
    assert(socket.socketId == identity,
        "strict structural " .. label .. " socket must match socketId " .. tostring(identity))
    assert(spec.zone ~= nil and socket.zone ~= nil and socket.zone == spec.zone,
        "strict structural " .. label .. " socket must match requested zone for " .. tostring(identity))
    assert(spec.surfaceBand ~= nil and socket.surfaceBand ~= nil
        and socket.surfaceBand == spec.surfaceBand,
        "strict structural " .. label .. " socket must match requested surface band for " .. tostring(identity))
end

local function assertStructuralSocketGeometry(
    socket,
    label,
    minimumFootprintRadius,
    minimumForwardClearance,
    strict)
    if strict then
        assert(type(socket.footprintRadius) == "number"
                and socket.footprintRadius >= minimumFootprintRadius,
            "strict structural " .. label .. " socket requires sufficient footprint")
        assert(type(socket.forwardClearance) == "number"
                and socket.forwardClearance >= minimumForwardClearance,
            "strict structural " .. label .. " socket requires sufficient clearance")
    else
        assert(socket.footprintRadius == nil
                or socket.footprintRadius >= minimumFootprintRadius,
            "structural " .. label .. " socket has insufficient footprint")
        assert(socket.forwardClearance == nil
                or socket.forwardClearance >= minimumForwardClearance,
            "structural " .. label .. " socket has insufficient clearance")
    end
end

---The candidate a structural socket stands on: the first triangle of `g` (in the mesh's order) that
---faces within `minNormalDot` of `desiredNormal` and holds the socket's place: the first of
---`collectSurfaceCandidates`' that holds it, found without making them. Nil when there is none.
local function socketCandidateOf(g, socket, desiredNormal, minNormalDot, tolerance)
    if not socket or not socket.localPosition then
        return nil
    end
    local desiredLength = lengthOf(desiredNormal)
    local p = socket.localPosition
    local n = socket.surfaceNormal
    local vx, vy, vz = g.vx, g.vy, g.vz
    -- Of the triangles it lies on, the one facing most nearly as the socket does: a socket on its pad's
    -- deck also lies within the tolerance of the hull round the pad, or of the pad's rim, and port and
    -- starboard must take the same face of their mirrored pads.
    local best, bestFacing = nil, -math.huge
    for t = 1, g.n do
        -- Off the triangle's plane by more than the tolerance (the cheap test first), it isn't on it.
        local a = g.a[t]
        local distance = math.abs((p.x - vx[a]) * g.nx[t] + (p.y - vy[a]) * g.ny[t] + (p.z - vz[a]) * g.nz[t])
            / g.len[t]
        if distance <= tolerance and facing(g, t, desiredNormal, desiredLength) >= minNormalDot then
            local candidate = candidateOf(g, t)
            if pointOnTriangle(p, candidate.triangle, tolerance) then
                if not n then
                    best = candidate
                    break
                end
                local cn = candidate.surfaceNormal
                local along = cn.x * n.x + cn.y * n.y + cn.z * n.z
                if along > bestFacing then best, bestFacing = candidate, along end
            end
        end
    end
    if not best then return nil end
    return {
        position = copyVec3(p),
        surfaceNormal = best.surfaceNormal,
        triangle = best.triangle,
        footprintRadius = socket.footprintRadius,
        padded = socket.padded,
        forwardClearance = socket.forwardClearance,
        socketId = socket.socketId,
    }
end

local function deriveMountSpecs(structuralSockets)
    assert(type(structuralSockets) == "table" and #structuralSockets > 0,
        "mount discovery requires structural sockets when no mount specs are supplied")
    local mountSpecs = {}
    for index, socket in ipairs(structuralSockets) do
        assert(type(socket.socketId) == "string" and #socket.socketId > 0,
            "structural socket " .. tostring(index) .. " requires a socketId")
        mountSpecs[index] = {
            mountId = socket.socketId,
            socketId = socket.socketId,
            pairId = socket.pairId,
            zone = socket.zone,
            side = socket.side,
            surfaceBand = socket.surfaceBand,
            normal = socket.surfaceNormal,
            mountSizeClass = socket.mountSizeClass,
            allowedSizeClasses = socket.allowedSizeClasses,
            mountRole = socket.mountRole,
            arc = socket.arc,
            facing = socket.facing,
            localRotation = socket.localRotation,
        }
    end
    return mountSpecs
end

-- Discoveries made so far, by hull mesh (weak: a mesh no ship uses goes) and then by the seed, the
-- specifications and the options. Ships of one design share a mesh, and discovery walks the mesh
-- with many rays, so a faction's second fighter of a design gets its mounts at no cost.
local discoveries = setmetatable({}, { __mode = "k" })


---A copy of a discovery's mounts that the caller may change (cdata values are copied too).
---@param value any
---@return any
local function copyDeep(value)
    if rawtype(value) == "table" then
        local copy = {}
        for key, inner in pairs(value) do copy[key] = copyDeep(inner) end
        return setmetatable(copy, getmetatable(value))
    elseif rawtype(value) == "cdata" then
        return ffi.new(ffi.typeof(value), value)
    end
    return value
end

---@param mountSpecs table[]|nil
---@param seed integer
---@param options table
---@return string
---A string of what `value` holds, the same for equal content: tables by their sorted keys, numbers
---to 6 digits, vectors and quaternions (cdata) by their components. A table's address would differ
---for every ship, though ships of a design carry equal sockets.
---@param value any
---@return string
local function signature(value)
    local kind = type(value)
    if kind == "number" then return string.format("%.6g", value) end
    if kind == "table" then
        local keys = {}
        for key in pairs(value) do keys[#keys + 1] = key end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        local parts = {}
        for i, key in ipairs(keys) do parts[i] = tostring(key) .. "=" .. signature(value[key]) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    if kind == "cdata" then
        local ok, w = pcall(function() return value.w end)
        local xyz = string.format("%.6g,%.6g,%.6g", value.x, value.y, value.z)
        return "(" .. xyz .. (ok and w and string.format(",%.6g", w) or "") .. ")"
    end
    return tostring(value)
end

local function discoveryKey(mountSpecs, seed, options)
    local parts = { tostring(seed) }
    for _, spec in ipairs(mountSpecs or {}) do
        parts[#parts + 1] = table.concat({ tostring(spec.mountId), tostring(spec.zone), tostring(spec.side),
            tostring(spec.surfaceBand), tostring(spec.mountSizeClass), tostring(spec.mountRole), tostring(spec.pairId) }, ",")
    end
    for _, name in ipairs({ "maxAttempts", "minSpacing", "minNormalDot", "requireStructuralSockets", "enforceZoneSide",
        "minimumFootprintRadius", "mirrorTolerance", "socketTolerance", "minimumForwardClearance", "mirrorX",
        "skipUnfit" }) do
        parts[#parts + 1] = tostring(options[name])
    end
    parts[#parts + 1] = signature(options.structuralSockets)
    parts[#parts + 1] = signature(options.walledIn)
    return table.concat(parts, "|")
end

---`mounts` without those the hull walls in (`HullRays.walledIn` by `rule`, lifted at least `rule.lift`
---off their decks), nor their pairs' other halves: a turret there could hit nothing.
---@param mesh Mesh
---@param mounts table[]
---@param rule table {reach, least, over, lift}
---@return table[]
local function withoutWalledIn(mesh, mounts, rule)
    local walledPairs, walled = {}, {}
    for index, mount in ipairs(mounts) do
        FrameScheduler:checkpoint()
        local p, n = mount.localPosition, mount.surfaceNormal
        if HullRays.walledIn(mesh, p, n, math.max(mount.footprintRadius or 0, rule.lift or 0), rule) then
            walled[index] = true
            if mount.pairId then walledPairs[mount.pairId] = true end
        end
    end
    local kept = {}
    for index, mount in ipairs(mounts) do
        if not (walled[index] or (mount.pairId and walledPairs[mount.pairId])) then kept[#kept + 1] = mount end
    end
    return kept
end

---@param mesh Mesh Generated hull mesh in local coordinates
---@param seed integer Deterministic discovery seed
---@param mountSpecs table[] Ordered mount descriptors: {mountId, zone, side, normal?, facing?}
---@param options table|nil {maxAttempts, minSpacing, minNormalDot, structuralSockets, requireStructuralSockets, enforceZoneSide, mirrorX, walledIn, skipUnfit
---(a hardpoint or pair that doesn't fit its socket or finds no place is left out; without it, an error)}
---@return table[] mounts A copy of the discovery for this mesh, seed, specifications and options, made
---once (discovery is deterministic in them)
function HullMountDiscovery:discover(mesh, seed, mountSpecs, options)
    assert(mesh, "hull mount discovery requires a generated mesh")
    local byKey = discoveries[mesh]
    if not byKey then
        byKey = {}
        discoveries[mesh] = byKey
    end
    FrameScheduler:checkpoint()
    local key = discoveryKey(mountSpecs, seed, options or {})
    FrameScheduler:checkpoint()
    if not byKey[key] then byKey[key] = self:discoverUncached(mesh, seed, mountSpecs, options) end
    return copyDeep(byKey[key])
end

---`discover` without the cache.
---@param mesh Mesh
---@param seed integer
---@param mountSpecs table[]
---@param options table|nil
---@return table[] mounts
function HullMountDiscovery:discoverUncached(mesh, seed, mountSpecs, options)
    assert(mesh, "hull mount discovery requires a generated mesh")
    assert(seed ~= nil, "hull mount discovery requires a seed")

    options = options or {}
    if type(mountSpecs) ~= "table" or #mountSpecs == 0 then
        mountSpecs = deriveMountSpecs(options.structuralSockets)
    end
    assert(#mountSpecs > 0,
        "hull mount discovery requires ordered mount specifications")
    local maxAttempts = options.maxAttempts or 256
    local minNormalDot = options.minNormalDot or 0.35
    local center = mesh:getCenter()
    FrameScheduler:checkpoint()
    -- Pairs mirror about the hull's own plane where it gives one (`mirrorX`), else its box's middle.
    if options.mirrorX then center = Vec3f(options.mirrorX, center.y, center.z) end
    local transverseRadius = transverseRadiusForMesh(mesh)
    local longitudinalRadius = longitudinalRadiusForMesh(mesh)
    local minimumFootprintRadius = options.minimumFootprintRadius or 0.025
    local minSpacing = options.minSpacing or math.max(
        transverseRadius * 0.08,
        minimumFootprintRadius * 2,
        0.05)
    local minSpacingSquared = minSpacing * minSpacing
    local mirrorTolerance = options.mirrorTolerance or 0.0001
    local socketTolerance = options.socketTolerance or 0.001
    local minimumForwardClearance = options.minimumForwardClearance or 0.05
    local enforceZoneSide = options.enforceZoneSide ~= false
    local requireStructuralSockets = options.requireStructuralSockets == true
    local rng = RNG.Create(seed)
    local mounts = {}
    -- The mesh's triangles, read on first use: a structural socket only looks for the one it stands on.
    local geometryRead
    local function geometry()
        geometryRead = geometryRead or readGeometry(mesh)
        return geometryRead
    end
    if requireStructuralSockets then
        validateStructuralSocketRecords(options.structuralSockets)
    end
    local pairIndexByIndex = validatePairSpecifications(mountSpecs, requireStructuralSockets)

    local function isSeparated(position)
        for _, previous in pairs(mounts) do
            if previous and distanceSquared(position, previous.localPosition) < minSpacingSquared then
                return false
            end
        end
        return true
    end

    ---A mount's rotation on its deck: its up the deck's normal, exactly, and its forward `facing`
    ---laid into the deck's plane (`Quat.FromLookUp` keeps the look and tilts the up, which would stand
    ---a turret leaning off a deck its facing isn't square to). Facing straight off the deck, its
    ---forward is the axis least along the normal, laid in likewise.
    local function deckRotation(facing, normal)
        local n = Vec3f(normal.x, normal.y, normal.z):normalize()
        local function laid(v)
            local d = v.x * n.x + v.y * n.y + v.z * n.z
            return Vec3f(v.x - n.x * d, v.y - n.y * d, v.z - n.z * d)
        end
        local forward = laid(facing)
        if forward:length() < 1e-3 then
            local ax, ay, az = math.abs(n.x), math.abs(n.y), math.abs(n.z)
            local axis = (ax <= ay and ax <= az) and Vec3f(1, 0, 0)
                or (ay <= az and Vec3f(0, 1, 0) or Vec3f(0, 0, 1))
            forward = laid(axis)
        end
        return Quat.FromLookUp(forward:normalize(), n)
    end

    local function createMount(spec, candidate, zoneMatch, sideMatch)
        local facing = spec.facing or DEFAULT_FACING
        return {
            mountId = spec.mountId,
            localPosition = Position(
                candidate.position.x,
                candidate.position.y,
                candidate.position.z),
            surfaceNormal = copyVec3(candidate.surfaceNormal),
            facing = copyVec3(facing),
            localRotation = spec.localRotation
                or deckRotation(facing, candidate.surfaceNormal),
            zone = spec.zone,
            side = spec.side,
            pairId = spec.pairId,
            socketId = candidate.socketId or spec.socketId or spec.pairId,
            mountSizeClass = spec.mountSizeClass,
            allowedSizeClasses = spec.allowedSizeClasses,
            mountRole = spec.mountRole,
            surfaceBand = spec.surfaceBand,
            arc = spec.arc,
            footprintRadius = candidate.footprintRadius,
            -- On a pad modelled on the hull (`MountPads`).
            padded = candidate.padded,
            forwardClearance = candidate.forwardClearance,
            zoneMatch = zoneMatch,
            sideMatch = sideMatch,
        }
    end

    local function findPairIndex(index, spec)
        if not spec.pairId then
            return nil
        end
        return pairIndexByIndex[index]
    end

    local function findUnpairedCandidate(spec, candidates)
        local start = rng:getInt(1, #candidates)
        local bestScore = -math.huge
        local found = nil
        local foundZoneMatch = false
        local foundSideMatch = false
        for offset = 0, math.min(maxAttempts, #candidates) - 1 do
            local candidate = candidates[((start + offset - 1) % #candidates) + 1]
            if isSeparated(candidate.position) then
                local matchesZone = inZone(candidate.position, center, longitudinalRadius, spec.zone)
                local matchesSide = onSide(candidate.position, center, transverseRadius, spec.side)
                local score = (matchesSide and 4 or 0) + (matchesZone and 2 or 0)
                if score > bestScore then
                    bestScore = score
                    found = candidate
                    foundZoneMatch = matchesZone
                    foundSideMatch = matchesSide
                end
            end
        end
        return found, foundZoneMatch, foundSideMatch
    end

    ---Whether a socket is big and clear enough. One that isn't is an error, unless `skipUnfit` leaves it out.
    local function socketFits(socket, label)
        local fits, why = pcall(assertStructuralSocketGeometry, socket, label, minimumFootprintRadius,
            minimumForwardClearance, requireStructuralSockets)
        if not fits and not options.skipUnfit then error(why, 0) end
        return fits
    end

    local processed = {}
    for index, spec in ipairs(mountSpecs) do
        -- A long discovery (a station's) goes on over frames in a task.
        FrameScheduler:checkpoint()
        if not processed[index] then
            assert(type(spec.mountId) == "string" and #spec.mountId > 0,
                "hull mount specification " .. tostring(index) .. " requires a mountId")

            local pairIndex = findPairIndex(index, spec)
            if pairIndex then
                local pairSpec = mountSpecs[pairIndex]
                assert(pairSpec.pairId == spec.pairId,
                    "paired hull mount specifications must share a pairId")

                local portIndex = spec.side == MountSide.Port and index or pairIndex
                local starboardIndex = spec.side == MountSide.Starboard and index or pairIndex
                local portSpec = mountSpecs[portIndex]
                local starboardSpec = mountSpecs[starboardIndex]
                assert(portSpec.side == MountSide.Port
                    and starboardSpec.side == MountSide.Starboard,
                    "paired hull mounts must contain one port and one starboard side")

                local portCandidates, starboardCandidates
                local portSocket = findStructuralSocket(
                    options.structuralSockets,
                    portSpec,
                    requireStructuralSockets)
                local starboardSocket = findStructuralSocket(
                    options.structuralSockets,
                    starboardSpec,
                    requireStructuralSockets)
                if requireStructuralSockets then
                    assert(portSocket and starboardSocket,
                        "strict structural hull mount pair " .. tostring(spec.pairId)
                            .. " requires both port and starboard sockets")
                elseif portSocket or starboardSocket then
                    assert(portSocket and starboardSocket,
                        "structural hull mount pair " .. tostring(spec.pairId)
                            .. " requires both port and starboard sockets")
                end
                if not (portSocket and starboardSocket) then
                    portCandidates = collectSurfaceCandidates(geometry(), normalForSpec(portSpec), minNormalDot)
                    starboardCandidates = collectSurfaceCandidates(geometry(), normalForSpec(starboardSpec),
                        minNormalDot)
                    assert(#portCandidates > 0 and #starboardCandidates > 0,
                        "paired hull discovery requires candidates on both sides")
                end
                if portSocket and starboardSocket then
                    assertStructuralSocketContract(
                        portSocket,
                        portSpec,
                        "port",
                        requireStructuralSockets)
                    assertStructuralSocketContract(
                        starboardSocket,
                        starboardSpec,
                        "starboard",
                        requireStructuralSockets)
                    assert(portSocket.pairId == starboardSocket.pairId,
                        "structural hull mount pair sockets must share a pairId")
                    assert(portSocket.surfaceBand == nil
                        or starboardSocket.surfaceBand == nil
                        or portSocket.surfaceBand == starboardSocket.surfaceBand,
                        "structural hull mount pair sockets must share a surface band")
                    local portFits = socketFits(portSocket, "port")
                    local pairFits = socketFits(starboardSocket, "starboard") and portFits
                    if requireStructuralSockets then
                        assert(math.abs(portSocket.footprintRadius - starboardSocket.footprintRadius)
                                <= mirrorTolerance,
                            "strict structural pair sockets must share footprint metadata")
                        assert(math.abs(portSocket.forwardClearance - starboardSocket.forwardClearance)
                                <= mirrorTolerance,
                            "strict structural pair sockets must share clearance metadata")
                    end
                    local structuralPortCandidate = pairFits and socketCandidateOf(
                        geometry(),
                        portSocket,
                        normalForSpec(portSpec),
                        minNormalDot,
                        socketTolerance)
                    local structuralStarboardCandidate = pairFits and socketCandidateOf(
                        geometry(),
                        starboardSocket,
                        normalForSpec(starboardSpec),
                        minNormalDot,
                        socketTolerance)
                    if structuralPortCandidate and structuralStarboardCandidate then
                        local mirroredSocketPosition = mirrorAcrossX(
                            structuralPortCandidate.position,
                            center)
                        assert(distanceSquared(
                                mirroredSocketPosition,
                                structuralStarboardCandidate.position)
                                <= mirrorTolerance * mirrorTolerance,
                            "structural hull mount sockets are not mirrored: " .. tostring(spec.pairId))
                        portCandidates = { structuralPortCandidate }
                        starboardCandidates = { structuralStarboardCandidate }
                    else
                        assert(options.skipUnfit,
                            "structural hull mount sockets are not attached to matching mesh triangles: "
                                .. tostring(spec.pairId))
                        portCandidates, starboardCandidates = {}, {}
                    end
                end

                local start = #portCandidates > 0 and rng:getInt(1, #portCandidates) or 1
                local foundPort = nil
                local foundStarboard = nil
                local foundPortZoneMatch = false
                local foundPortSideMatch = false
                local foundStarboardZoneMatch = false
                local foundStarboardSideMatch = false
                local bestScore = -math.huge
                for offset = 0, #portCandidates - 1 do
                    local portCandidate = portCandidates[((start + offset - 1) % #portCandidates) + 1]
                    local portZoneMatch = inZone(
                        portCandidate.position,
                        center,
                        longitudinalRadius,
                        portSpec.zone)
                    local portSideMatch = onSide(portCandidate.position, center, transverseRadius, portSpec.side)
                    if isSeparated(portCandidate.position)
                        and onStrictSide(portCandidate.position, center, portSpec.side)
                    then
                        local mirroredPosition = mirrorAcrossX(portCandidate.position, center)
                        local starboardCandidate = findMirroredSurfaceCandidate(
                            portCandidate,
                            starboardCandidates,
                            mirroredPosition,
                            mirrorTolerance)
                        if starboardCandidate then
                            local starboardMountCandidate = {
                                position = copyVec3(mirroredPosition),
                                surfaceNormal = copyVec3(starboardCandidate.surfaceNormal),
                                footprintRadius = starboardCandidate.footprintRadius,
                                padded = starboardCandidate.padded,
                                forwardClearance = starboardCandidate.forwardClearance,
                                socketId = starboardCandidate.socketId,
                            }
                            local starboardZoneMatch = inZone(
                                starboardMountCandidate.position,
                                center,
                                longitudinalRadius,
                                starboardSpec.zone)
                            local starboardSideMatch = onSide(
                                starboardMountCandidate.position,
                                center,
                                transverseRadius,
                                starboardSpec.side)
                            if onStrictSide(
                                    starboardMountCandidate.position,
                                    center,
                                    starboardSpec.side)
                                and isSeparated(starboardMountCandidate.position)
                                and distanceSquared(
                                    portCandidate.position,
                                    starboardMountCandidate.position)
                                    >= minSpacingSquared
                            then
                                local score = (portSideMatch and 4 or 0)
                                    + (portZoneMatch and 2 or 0)
                                    + (starboardSideMatch and 4 or 0)
                                    + (starboardZoneMatch and 2 or 0)
                                if score > bestScore then
                                    bestScore = score
                                    foundPort = portCandidate
                                    foundStarboard = starboardMountCandidate
                                    foundPortZoneMatch = portZoneMatch
                                    foundPortSideMatch = portSideMatch
                                    foundStarboardZoneMatch = starboardZoneMatch
                                    foundStarboardSideMatch = starboardSideMatch
                                end
                            end
                        end
                    end
                end

                assert(foundPort and foundStarboard or options.skipUnfit,
                    string.format(
                        "unable to discover mirrored hull mount pair %s (seed=%d tolerance=%.6f candidates=%d/%d)",
                        tostring(spec.pairId),
                        seed,
                        mirrorTolerance,
                        #portCandidates,
                        #starboardCandidates))
                if foundPort and enforceZoneSide then
                    assert(foundPortZoneMatch and foundStarboardZoneMatch,
                        string.format(
                            "mirrored hull mount pair %s does not satisfy its requested zone "
                                .. "(port=%s starboard=%s portZ=%.6f starboardZ=%.6f centerZ=%.6f transverseRadius=%.6f)",
                            tostring(spec.pairId),
                            tostring(foundPortZoneMatch),
                            tostring(foundStarboardZoneMatch),
                            foundPort.position.z,
                            foundStarboard.position.z,
                            center.z,
                            transverseRadius))
                    assert(foundPortSideMatch and foundStarboardSideMatch,
                        "mirrored hull mount pair " .. tostring(spec.pairId)
                            .. " does not satisfy its requested side")
                end

                if foundPort then
                    mounts[portIndex] = createMount(
                        portSpec,
                        foundPort,
                        foundPortZoneMatch,
                        foundPortSideMatch)
                    mounts[starboardIndex] = createMount(
                        starboardSpec,
                        foundStarboard,
                        foundStarboardZoneMatch,
                        foundStarboardSideMatch)
                end
                processed[portIndex] = true
                processed[starboardIndex] = true
            else
                local structuralSocket = findStructuralSocket(
                    options.structuralSockets,
                    spec,
                    requireStructuralSockets)
                local candidates
                if not structuralSocket then
                    candidates = collectSurfaceCandidates(geometry(), normalForSpec(spec), minNormalDot)
                    assert(#candidates > 0,
                        string.format("hull mesh has no surface candidates for mount %s", spec.mountId))
                end
                if requireStructuralSockets then
                    assert(structuralSocket,
                        "strict structural hull mount " .. tostring(spec.mountId)
                            .. " requires its declared structural socket")
                end
                local found
                local foundZoneMatch
                local foundSideMatch
                if structuralSocket then
                    assertStructuralSocketContract(
                        structuralSocket,
                        spec,
                        "unpaired",
                        requireStructuralSockets)
                    found = socketFits(structuralSocket, "unpaired")
                        and socketCandidateOf(geometry(), structuralSocket, normalForSpec(spec), minNormalDot,
                            socketTolerance)
                        or nil
                    assert(found or options.skipUnfit,
                        "structural hull mount socket is not attached to a matching mesh triangle: "
                            .. tostring(spec.mountId))
                    if found then
                        foundZoneMatch = inZone(
                            found.position,
                            center,
                            longitudinalRadius,
                            spec.zone)
                        foundSideMatch = onSide(found.position, center, transverseRadius, spec.side)
                    end
                else
                    found, foundZoneMatch, foundSideMatch = findUnpairedCandidate(spec, candidates)
                end

                assert(found or options.skipUnfit,
                    string.format(
                        "unable to discover hull mount %s (zone=%s side=%s seed=%d)",
                        spec.mountId,
                        tostring(spec.zone),
                        tostring(spec.side),
                        seed))
                if found and enforceZoneSide then
                    assert(foundZoneMatch and foundSideMatch,
                        "unable to discover hull mount " .. spec.mountId
                            .. " with a matching zone/side candidate")
                end

                if found then mounts[index] = createMount(spec, found, foundZoneMatch, foundSideMatch) end
                processed[index] = true
            end
        end
    end

    local orderedMounts = {}
    for index = 1, #mountSpecs do
        assert(mounts[index] or options.skipUnfit, "hull discovery did not produce mount " .. tostring(index))
        orderedMounts[#orderedMounts + 1] = mounts[index]
    end
    if options.walledIn then return withoutWalledIn(mesh, orderedMounts, options.walledIn) end
    return orderedMounts
end

---Whether each structural socket stands on a triangle of `mesh` facing within `minNormalDot` of the
---socket's own normal, within `tolerance` (the mesh's units) of it: the test `discover` holds a structural
---socket to. In a task, it yields while it reads the mesh.
---@param mesh Mesh
---@param sockets table[] Structural sockets (`localPosition`, `surfaceNormal`)
---@param minNormalDot number
---@param tolerance number
---@return boolean[] stands By socket
function HullMountDiscovery:socketsStand(mesh, sockets, minNormalDot, tolerance)
    local g = readGeometry(mesh)
    local stands = {}
    for i, socket in ipairs(sockets) do
        stands[i] = socketCandidateOf(g, socket, socket.surfaceNormal, minNormalDot, tolerance) ~= nil
    end
    return stands
end

return HullMountDiscovery()
