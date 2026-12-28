---Lines tested against a hull as it is drawn: a trimesh of its mesh, kept out of the physics world. (Its
---collision shape in the world is a convex decomposition, coarse: it fills the hull's gaps and closes
---round its turrets, so a ray from a turret meets it at once, whichever way it goes.)
---
---Made once a mesh, and again when the mesh changes: ships of one design share their hull mesh and so
---its trimesh.
local HullRays = {}

-- The trimeshes made, by mesh: { version, body }. Weak, so a mesh that is gone takes its trimesh with it.
local shapes = setmetatable({}, { __mode = "k" })

---The trimesh of `mesh`, made now if it has none yet or the mesh changed since; an error for a mesh with no
---triangles.
---@param mesh Mesh
---@return RigidBody
function HullRays.of(mesh)
    local version = mesh:getVersion()
    local entry = shapes[mesh]
    if entry and entry.version == version then return entry.body end
    -- The engine panics on a mesh with no triangles, past any pcall: raise a Lua error in its place.
    if mesh:getIndexCount() < 3 then error("HullRays.of: a mesh with no triangles", 2) end
    local started = os.clock()
    local body = RigidBody.CreateTrimeshFromMesh(mesh)
    Log.Debug("[HullRays] a trimesh of %d triangles in %.2f ms", mesh:getIndexCount() / 3,
        (os.clock() - started) * 1000)
    shapes[mesh] = { version = version, body = body }
    return body
end

---Where the line from `from` to `to` (world positions) first meets the hull `mesh` drawn on `body`
---(its pose and scale), or nil when it passes clear.
---@param mesh Mesh
---@param body RigidBody
---@param from Position
---@param to Position
---@return Position|nil hit
function HullRays.segmentHit(mesh, body, from, to)
    local p, toLocal, s = body:getPos(), body:getRot():inverse(), body:getScale()
    if s <= 0 then return nil end
    local a = toLocal:mulV(Vec3f(from.x - p.x, from.y - p.y, from.z - p.z))
    local b = toLocal:mulV(Vec3f(to.x - p.x, to.y - p.y, to.z - p.z))
    local origin = Vec3f(a.x / s, a.y / s, a.z / s)
    local t = HullRays.of(mesh):castLocalRay(origin, Vec3f((b.x - a.x) / s, (b.y - a.y) / s, (b.z - a.z) / s), 1)
    if t < 0 then return nil end
    return (Position(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t, from.z + (to.z - from.z) * t))
end

-- The ways a turret's view is sampled (`openness`): straight off its deck, and round it this far off.
local VIEW_TILT = math.rad(45)
local VIEW_AROUND = 8

---How much of a turret's view the hull `mesh` leaves open, 0 .. 1: of lines from `at` (lifted `lift`
---off its deck) out `reach` along `normal` and round it (`VIEW_TILT` off it), the share that meet
---nothing. In the mesh's own coordinates.
---@param mesh Mesh
---@param at Vec3f|number[] {x, y, z}
---@param normal Vec3f|number[] {x, y, z}, unit
---@param lift number
---@param reach number
---@return number
function HullRays.openness(mesh, at, normal, lift, reach)
    local shape = HullRays.of(mesh)
    local px, py, pz = at.x or at[1], at.y or at[2], at.z or at[3]
    local nx, ny, nz = normal.x or normal[1], normal.y or normal[2], normal.z or normal[3]
    -- A normal that is none (a degenerate face's) or not a number sees nothing.
    local nl = math.sqrt(nx * nx + ny * ny + nz * nz)
    if not (nl > 1e-6 and nl < 1e6) or px ~= px or py ~= py or pz ~= pz or lift ~= lift or reach ~= reach then
        return 0
    end
    nx, ny, nz = nx / nl, ny / nl, nz / nl
    local origin = Vec3f(px + nx * lift, py + ny * lift, pz + nz * lift)
    -- Two ways across the normal.
    local ax, ay, az = 1, 0, 0
    if math.abs(nx) > 0.9 then ax, ay, az = 0, 1, 0 end
    local ux, uy, uz = ny * az - nz * ay, nz * ax - nx * az, nx * ay - ny * ax
    local ul = math.sqrt(ux * ux + uy * uy + uz * uz)
    ux, uy, uz = ux / ul, uy / ul, uz / ul
    local vx, vy, vz = ny * uz - nz * uy, nz * ux - nx * uz, nx * uy - ny * ux
    local clear, rays = 0, 0
    local function cast(dx, dy, dz)
        rays = rays + 1
        local hit = shape:castLocalRay(origin, Vec3f(dx * reach, dy * reach, dz * reach), 1)
        if hit < 0 then clear = clear + 1 end
    end
    cast(nx, ny, nz)
    local c, s = math.cos(VIEW_TILT), math.sin(VIEW_TILT)
    for i = 1, VIEW_AROUND do
        local a = (i - 1) / VIEW_AROUND * math.pi * 2
        local ca, sa = math.cos(a), math.sin(a)
        cast(nx * c + (ux * ca + vx * sa) * s, ny * c + (uy * ca + vy * sa) * s, nz * c + (uz * ca + vz * sa) * s)
    end
    return clear / rays
end

---True when nothing of the hull `mesh` stands within `over` straight off `at` along `normal` (lifted
---`lift` off its deck): a turret there isn't walled in. In the mesh's own coordinates.
---@param mesh Mesh
---@param at Vec3f|number[] {x, y, z}
---@param normal Vec3f|number[] {x, y, z}, unit
---@param lift number
---@param over number
---@return boolean
function HullRays.clearOver(mesh, at, normal, lift, over)
    local px, py, pz = at.x or at[1], at.y or at[2], at.z or at[3]
    local nx, ny, nz = normal.x or normal[1], normal.y or normal[2], normal.z or normal[3]
    -- A place or facing that is not a number is clear of nothing.
    local sum = px + py + pz + nx + ny + nz + lift + over
    if sum ~= sum or sum == math.huge or sum == -math.huge then return false end
    local origin = Vec3f(px + nx * lift, py + ny * lift, pz + nz * lift)
    return HullRays.of(mesh):castLocalRay(origin, Vec3f(nx * over, ny * over, nz * over), 1) < 0
end

---True when the hull `mesh` walls in a turret at `at` facing `normal`, lifted `lift` off its deck: it
---sees less than `least` of its view out `reach` (`openness`), or something of the hull stands within
---`over` straight off it (`clearOver`). In the mesh's own coordinates.
---@param mesh Mesh
---@param at Vec3f|number[] {x, y, z}
---@param normal Vec3f|number[] {x, y, z}, unit
---@param lift number
---@param rule table {reach, least, over}
---@return boolean walled, number open The share of its view it sees
function HullRays.walledIn(mesh, at, normal, lift, rule)
    local open = HullRays.openness(mesh, at, normal, lift, rule.reach)
    return open < rule.least or not HullRays.clearOver(mesh, at, normal, lift, rule.over), open
end

return HullRays
