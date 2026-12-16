-- An asteroid base (doc/script/asteroid-bases.md): a large rock carved with a cave, and station-kit
-- modules standing on it in a faction's style, a lit docking frame round the cave's mouth and berths in
-- its chamber. What a base type is built of comes from `Rulesets.Bases.Standard`, drawn by
-- `RuleEvaluator`. Built from (seed, type, style, kind) alone, on one random stream per stage:
--   host       the rock's archetype and size (`AsteroidProcMesh.roll` and `generate`, a large rock);
--   carve      its cave's parameters (`carve`; the rock's roll falls back to a dent, then none);
--   kit        the modules and what they are (`BaseModules`, `StationKit` pieces);
--   placement  where each stands on the rock, rays on its 64^3 trimesh (`HullRays`).
-- Every stage falls back rather than failing: a module with no footing is dropped, a base short of
-- sockets gets more emplacements, a cave without room for berths has them outside; the fallbacks taken
-- are counted in the result.
-- Lengths are in the rock mesh's units (its radius `Config.gen.asteroids.radius`); a base is drawn at
-- the scale of its rock's radius, as a rock is.

local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local StationKit = require("Shared.Generation.Hulls.StationKit")
local BaseModules = require("Shared.Generation.Hulls.BaseModules")
local HullRays = require("Shared.Helpers.HullRays")
local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")
local Rulesets = require("Config.Gen.Rulesets")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")

---@class AsteroidBaseGenerator
---@overload fun(): AsteroidBaseGenerator
local AsteroidBaseGenerator = Class("AsteroidBaseGenerator", function() end)

-- The rock's level its modules are placed on and its paths tested against (64^3).
AsteroidBaseGenerator.RAY_LOD = 2
-- The stages' random streams, by number (`streamOf`).
local HOST, CARVE, KIT, PLACE = 1, 2, 3, 4
-- How many places a module is tried at before it is dropped.
local TRIES = 18
-- A footprint's rays: its middle and four corners (shares of its half sizes). A module stands when at
-- least `CONTACTS` of them meet the ground within `TOLERANCE` of its size under its base; a gap of up
-- to `STRUT_GAP` of its size gets a strut; a wider one, or a ray that meets nothing, drops the place.
local FOOT = { { 0, 0 }, { 0.8, 0.8 }, { -0.8, 0.8 }, { -0.8, -0.8 }, { 0.8, -0.8 } }
local CONTACTS, TOLERANCE, STRUT_GAP = 4, 0.1, 0.3
-- How far a module's footing sinks under its base (rock units): the rock it is placed on is a coarser
-- level than the one drawn near it.
local SINK = 0.022
-- How steep the ground may be: the least cosine between its normal and the way out from the middle.
local STEEPEST = 0.45
-- The extra emplacements tried for a base short of sockets.
local EXTRA_BATTERIES = 4
-- The docking frame: its ring's radius, section across and along, in the throat's radius.
local FRAME_R, FRAME_TR, FRAME_TH = 1.22, 0.11, 0.18
-- A dent's throat, in its rim's radius.
local DENT_THROAT = 0.35
-- The rays round the frame that find the throat's walls, how far they reach (in the throat's radius) and
-- how many may miss (where a broken rim opens wide).
local FRAME_RAYS, FRAME_REACH, FRAME_MISSES = 10, 6, 2
-- How far a loose frame's struts reach back to the rock behind it (in the throat's radius).
local LEAN_REACH = 5
-- How far from the axis a berth outside the frame stands, past the rim (in the throat's radius), and how
-- far out along it.
local OUTER_SIDE, OUTER_OUT = 0.5, 1.8
-- How long a berth's path out runs past its last point: well clear of the rock.
local OPEN_REACH = 1.2

local function streamOf(seed, stage) return RNG.Create(seed * 8 + stage) end

-- Vectors {x, y, z} -------------------------------------------------------------------------------------

local function add(a, b) return { a[1] + b[1], a[2] + b[2], a[3] + b[3] } end
local function sub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
local function mul(a, k) return { a[1] * k, a[2] * k, a[3] * k } end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function len(a) return math.sqrt(dot(a, a)) end
local function norm(a)
    local l = len(a)
    if l < 1e-12 then return { 0, 0, 1 } end
    return { a[1] / l, a[2] / l, a[3] / l }
end
---a + b * k
local function madd(a, b, k) return { a[1] + b[1] * k, a[2] + b[2] * k, a[3] + b[3] * k } end

---Two unit directions across the unit `n`, turned `spin` round it.
local function across(n, spin)
    local ref = math.abs(n[3]) < 0.9 and { 0, 0, 1 } or { 1, 0, 0 }
    local u = norm(cross(ref, n))
    local v = cross(n, u)
    if spin and spin ~= 0 then
        local c, s = math.cos(spin), math.sin(spin)
        u, v = add(mul(u, c), mul(v, s)), add(mul(u, -s), mul(v, c))
    end
    return u, v
end

---v turned by the quaternion q {x, y, z, w}.
local function rotate(q, v)
    local ux, uy, uz, w = q[1], q[2], q[3], q[4]
    local x, y, z = v[1], v[2], v[3]
    local tx, ty, tz = 2 * (uy * z - uz * y), 2 * (uz * x - ux * z), 2 * (ux * y - uy * x)
    return { x + w * tx + (uy * tz - uz * ty), y + w * ty + (uz * tx - ux * tz), z + w * tz + (ux * ty - uy * tx) }
end

---How far p is from the segment a..b.
local function segmentDistance(p, a, b)
    local ab, ap = sub(b, a), sub(p, a)
    local l2 = dot(ab, ab)
    local t = l2 > 1e-12 and math.max(0, math.min(1, dot(ap, ab) / l2)) or 0
    return len(sub(p, madd(a, ab, t)))
end

local function v3(a) return Vec3f(a[1], a[2], a[3]) end

---How far from `o` along the unit `d` the trimesh `body` is first met, within `reach`; nil when not.
local function cast(body, o, d, reach)
    local t = body:castLocalRay(v3(o), Vec3f(d[1] * reach, d[2] * reach, d[3] * reach), 1)
    if t < 0 then return nil end
    return t * reach
end

---Whether the segment a..b meets the trimesh `body`.
local function blocked(body, a, b)
    local d = sub(b, a)
    local l = len(d)
    if l < 1e-9 then return false end
    return body:castLocalRay(v3(a), v3(d), 1) >= 0
end

-- Directions spread over the sphere (a Fibonacci spiral), for a clear sphere's rays.
local SPHERE = {}
do
    local n, golden = 14, math.pi * (3 - math.sqrt(5))
    for i = 0, n - 1 do
        local y = 1 - 2 * (i + 0.5) / n
        local r = math.sqrt(1 - y * y)
        SPHERE[#SPHERE + 1] = { math.cos(golden * i) * r, y, math.sin(golden * i) * r }
    end
end

---Whether nothing of `body` is within `r` of p (rays out over the sphere).
local function clearSphere(body, p, r)
    for _, d in ipairs(SPHERE) do
        if cast(body, p, d, r) then return false end
    end
    return true
end

-- Builders --------------------------------------------------------------------------------------------

---Turns a module built about its own axis upright: its `up` ({0, 0, 1}, {0, 0, -1} or {1, 0, 0}) onto +z,
---its vertices, ports and moving parts in place (a rotation: faces keep their winding).
local function upright(builder, up)
    local f
    if up[3] < -0.5 then
        f = function(x, y, z) return x, -y, -z end
    elseif up[1] > 0.5 then
        f = function(x, y, z) return -z, y, x end
    else
        return
    end
    for _, v in ipairs(builder.vertices) do v[1], v[2], v[3] = f(v[1], v[2], v[3]) end
    for _, p in ipairs(builder.ports) do
        p[1], p[2], p[3] = f(p[1], p[2], p[3])
        p[4], p[5], p[6] = f(p[4], p[5], p[6])
    end
    for _, part in ipairs(builder.parts) do
        local pv, ax = part.pivot, part.axis
        part.pivot = { f(pv[1], pv[2], pv[3]) }
        part.axis = { f(ax[1], ax[2], ax[3]) }
    end
end

---The box of a builder's vertices: {min, max}.
local function boxOf(builder)
    local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    for _, v in ipairs(builder.vertices) do
        for k = 1, 3 do
            lo[k], hi[k] = math.min(lo[k], v[k]), math.max(hi[k], v[k])
        end
    end
    return { min = lo, max = hi }
end

---A frame to put what a builder built into the base's: `origin` plus its x, y, z along `e1`, `e2`, `e3`,
---scaled by `s`, after moving it by `-shift`.
local function frameOf(origin, e1, e2, e3, s, shift)
    shift = shift or { 0, 0, 0 }
    local function point(p)
        local x, y, z = (p[1] - shift[1]) * s, (p[2] - shift[2]) * s, (p[3] - shift[3]) * s
        return { origin[1] + e1[1] * x + e2[1] * y + e3[1] * z, origin[2] + e1[2] * x + e2[2] * y + e3[2] * z,
            origin[3] + e1[3] * x + e2[3] * y + e3[3] * z }
    end
    local function dir(d)
        return { e1[1] * d[1] + e2[1] * d[2] + e3[1] * d[3], e1[2] * d[1] + e2[2] * d[2] + e3[2] * d[3],
            e1[3] * d[1] + e2[3] * d[2] + e3[3] * d[3] }
    end
    return { point = point, dir = dir }
end

---Adds what `from` built into `into` through the frame `f` (`frameOf`): its vertices, faces, moving
---parts and ports.
local function merge(into, from, f)
    local base = #into.vertices
    local partBase = #into.parts
    for _, v in ipairs(from.vertices) do
        local p = f.point(v)
        into.vertices[#into.vertices + 1] = { p[1], p[2], p[3], v[4], v[5], v[6] and v[6] + partBase or nil }
    end
    for _, t in ipairs(from.tris) do
        into.tris[#into.tris + 1] = { t[1] + base, t[2] + base, t[3] + base }
    end
    for _, part in ipairs(from.parts) do
        into.parts[#into.parts + 1] = { pivot = f.point(part.pivot), axis = norm(f.dir(part.axis)), info = part.info }
    end
    for _, p in ipairs(from.ports) do
        local at, d = f.point(p), norm(f.dir({ p[4], p[5], p[6] }))
        into.ports[#into.ports + 1] = { at[1], at[2], at[3], d[1], d[2], d[3] }
    end
end

-- Host ------------------------------------------------------------------------------------------------

-- Rocks generated, by fingerprint, while a base uses one: {lodMesh, xform, rayMesh}.
local hosts = setmetatable({}, { __mode = "v" })

---A rock rolled and generated (once per fingerprint while used), with its cave frame.
local function makeHost(seed, opts)
    local spec = AsteroidProcMesh.roll(seed, opts)
    local fp = AsteroidProcMesh.fingerprint(spec)
    local made = hosts[fp]
    if not made then
        local lodMesh, stats = AsteroidProcMesh.generate(spec)
        made = { lodMesh = lodMesh, xform = stats.xform }
        made.rayMesh = AsteroidMeshPool.meshAt(lodMesh, AsteroidBaseGenerator.RAY_LOD)
        hosts[fp] = made
    end
    return { seed = seed, spec = spec, fingerprint = fp, lodMesh = made.lodMesh, xform = made.xform,
        rayMesh = made.rayMesh, rays = HullRays.of(made.rayMesh), cave = AsteroidProcMesh.caveFrame(spec, made.xform),
        made = made }
end

---The rock: its archetype with the cave; without the cave should that fail; a plain chunk last.
local function hostOf(seed, archetype, carve, fallbacks)
    local tries = {
        { { sizeClass = "large", archetype = archetype, carve = carve } },
        { { sizeClass = "large", archetype = archetype }, "plain" },
        { { sizeClass = "large", archetype = "chunk" }, "chunk" },
    }
    for _, try in ipairs(tries) do
        local ok, host = pcall(makeHost, seed, try[1])
        if ok and host.rayMesh then
            if try[2] then fallbacks.host = try[2] end
            return host
        end
        Log.Warn("AsteroidBaseGenerator: rock %d (%s) failed: %s", seed, tostring(try[1].archetype), tostring(host))
    end
    fallbacks.host = "failed"
    return nil
end

-- The base ---------------------------------------------------------------------------------------------

---@class AsteroidBaseBerth
---@field at number[] Where a ship lies
---@field out number[] The way it leaves (unit)
---@field path number[][] From `at` out to open space: the chamber, the tunnel, past the mouth
---@field clear number How far round `at` is clear (the largest ship's radius it takes)
---@field outer boolean Outside the cave (on the docking frame's arms, a pier's end)
---@field anchor number[]|nil The wall its lights stand on

---@class AsteroidBase
---@field seed integer
---@field type string The base type (`Rulesets.Bases.Standard.types`)
---@field kind string Its station kind
---@field style string Its builders' hull style
---@field builders string Its builders' faction type name, or "independent"
---@field where string Where it is found (belt, ring, oreField)
---@field stealth number
---@field hostRadiusM number
---@field kitUnitM number
---@field host table {seed, spec, fingerprint, lodMesh, xform, rayMesh, archetype}
---@field kit table {mesh, parts, generation, form}
---@field cave table The cave frame (`AsteroidProcMesh.caveFrame`; mode none for a surface base) and its
---docking `frame` {centre, axis, radius, throat}
---@field front table {axis, mouth}: the way the base faces (its cave's mouth, or a surface base's front)
---@field modules table[] Each placed module: {kind, base, up, e1, e2, hx, hy, height, size, centre, radius, struts}
---@field sockets table[] Weapon sockets, as a station hull's
---@field ports table[] {x, y, z, dx, dy, dz}: one per berth
---@field berths AsteroidBaseBerth[]
---@field fallbacks table What fell back, and how often

---Builds a base of `baseType` from `seed` in `style` (a `HullStyleDefs` style name; Industrial when
---unknown) as station `kind` (the type's own when nil). `opts.archetype` forces its rock's archetype.
---Never fails: each stage falls back (`fallbacks`).
---@param seed integer
---@param baseType string
---@param style string|nil
---@param kind string|nil
---@param opts table|nil {archetype}
---@return AsteroidBase
function AsteroidBaseGenerator:generate(seed, baseType, style, kind, opts)
    opts = opts or {}
    Profiler.Begin('Gen.AsteroidBase')
    local types = Rulesets.Bases.Standard.types
    local fallbacks = { dropped = 0, struts = 0, retried = 0, extraBatteries = 0, berthsShort = 0, outerShort = 0 }
    local rules = types[baseType]
    if not rules then
        fallbacks.type = tostring(baseType)
        baseType, rules = "den", types.den
    end
    local context = GenerationContext()
    local function draw(rng, rule, label) return RuleEvaluator.evaluate(rng, rule, context, label) end
    local hostRng, carveRng, kitRng, placeRng =
        streamOf(seed, HOST), streamOf(seed, CARVE), streamOf(seed, KIT), streamOf(seed, PLACE)

    local base = { seed = seed, type = baseType, fallbacks = fallbacks, modules = {}, sockets = {}, ports = {},
        berths = {} }
    -- Drawn whether given or not: the draws after it are the same either way.
    local ruleKind = draw(hostRng, rules.kind, "kind")
    base.kind = kind or ruleKind
    base.builders = draw(hostRng, rules.builders, "builders")
    base.where = draw(hostRng, rules.where, "where")
    base.stealth = draw(hostRng, rules.stealth, "stealth")
    local archetype = draw(hostRng, rules.host.archetype, "archetype")
    archetype = opts.archetype or archetype
    base.hostRadiusM = draw(hostRng, rules.host.radiusM, "radiusM")
    local hostSeed = hostRng:get31()

    -- The cave's parameters, by name in a set order (the stream's draws must not follow a table's).
    local carve = {}
    for _, key in ipairs({ "tunnelR", "capsules", "bend", "chamberR", "shafts" }) do
        if rules.cave[key] then carve[key] = draw(carveRng, rules.cave[key], key) end
    end
    local host = hostOf(hostSeed, archetype, carve, fallbacks)
    base.host = host
    if host then
        local ok, err = pcall(self.build, self, base, rules, draw, host, style, kitRng, placeRng)
        if not ok then
            fallbacks.error = tostring(err)
            Log.Warn("AsteroidBaseGenerator: base %d (%s) failed past its rock: %s", seed, baseType, fallbacks.error)
        end
    end
    Profiler.End()
    return base
end

---Everything past the rock (`generate`): its kit, placed, berths and sockets.
function AsteroidBaseGenerator:build(base, rules, draw, host, style, kitRng, placeRng)
    local fallbacks = base.fallbacks
    host.archetype = host.spec.archetype
    local cave = host.cave or { mode = "none" }
    fallbacks.cave = cave.mode
    fallbacks.caveRerolls = cave.rerolls or 0
    base.cave = cave

    -- The style and what it builds in.
    local styleDef = HullStyleDefs.styles[style or ""] or HullStyleDefs.styles.Industrial
    local generation = HullStyleDefs.stationGenerationOf(styleDef, base.kind)
        or HullStyleDefs.stationGenerationOf(HullStyleDefs.styles.Industrial, base.kind)
    base.style = styleDef.name
    local form = generation and generation.params and generation.params.form or "industrial"
    base.kitUnitM = draw(kitRng, rules.kitUnitM, "kitUnitM")
    local s = base.kitUnitM / base.hostRadiusM * Config.gen.asteroids.radius

    local builder = HullBuilder()
    builder.mountForm = form
    local placer = {
        base = base, rules = rules, draw = draw, rng = placeRng, kitRng = kitRng, rays = host.rays, s = s,
        form = form, builder = builder, cave = cave, keepOut = {}, slots = {},
    }
    placer.spreadFrom = math.rad(draw(placeRng, rules.spread.from, "spread"))
    placer.spreadTo = math.rad(draw(placeRng, rules.spread.to, "spread"))
    self:front(placer)
    base.front = { axis = placer.axis, mouth = placer.mouth }

    -- The docking frame and the berths outside it first: the modules keep clear of them.
    local innerCount = draw(placeRng, rules.berths, "berths")
    local outerCount = draw(placeRng, rules.outerBerths, "outerBerths")
    if cave.mode ~= "none" then self:dockFrame(placer, outerCount) end

    -- The modules, the large first.
    local wanted = {}
    for _, entry in ipairs(rules.kit) do
        for _ = 1, draw(kitRng, entry.count, entry.module) do wanted[#wanted + 1] = entry.module end
    end
    for _, kindName in ipairs(wanted) do self:module(placer, kindName) end
    -- Emplacements until it has its sockets.
    local least = draw(kitRng, rules.minSockets, "minSockets")
    for _ = 1, EXTRA_BATTERIES do
        if #placer.slots >= least then break end
        fallbacks.extraBatteries = fallbacks.extraBatteries + 1
        self:module(placer, "battery", true)
    end

    -- The berths: at the piers' ends, in the cave; a surface base without a pier gets one over its modules.
    self:pierBerths(placer)
    if cave.mode ~= "none" then
        self:innerBerths(placer, innerCount)
    elseif #base.berths == 0 then
        self:surfaceBerth(placer)
    end
    if cave.mode == "none" then
        fallbacks.berthsShort = fallbacks.berthsShort + math.max(0, outerCount - #base.berths)
    end

    -- The kit's mesh, in the rock's coordinates.
    base.kit = { form = form, generation = generation, parts = {} }
    if #builder.vertices > 0 then
        local far = 0
        for _, v in ipairs(builder.vertices) do far = math.max(far, v[1] * v[1] + v[2] * v[2] + v[3] * v[3]) end
        base.kit.mesh = builder:finish(math.sqrt(far), true, 30, { x = 0, y = 0, z = 0 })
        base.kit.parts = builder:getParts()
    end
    self:sockets(placer)
    for _, b in ipairs(base.berths) do
        base.ports[#base.ports + 1] = { x = b.at[1], y = b.at[2], z = b.at[3], dx = b.out[1], dy = b.out[2], dz = b.out[3] }
    end
end

---The way the base faces: its cave's mouth, or for a surface base a way drawn, and the point on the rock
---there.
function AsteroidBaseGenerator:front(p)
    local cave = p.cave
    if cave.mode ~= "none" and cave.axis then
        p.axis, p.mouth = norm(cave.axis), cave.mouth
        return
    end
    local d = p.rng:getDir3()
    p.axis = norm({ d.x, d.y, d.z })
    local t = cast(p.rays, mul(p.axis, 3), mul(p.axis, -1), 3)
    p.mouth = t and madd(mul(p.axis, 3), p.axis, -t) or p.axis
    -- A surface base gathers round its front from the start.
    p.spreadFrom = 0
end

---The docking frame round the mouth: a ring in the throat where its walls close round it, struts out to
---them, arms out to the berths outside it.
function AsteroidBaseGenerator:dockFrame(p, outerCount)
    local cave, rays, s, axis = p.cave, p.rays, p.s, p.axis
    local throat = cave.mode == "dent" and (cave.rimRadius or cave.radius) * DENT_THROAT or cave.radius
    local rim = cave.rimRadius or throat * 2.4
    local rf, tr, th = throat * FRAME_R, throat * FRAME_TR, throat * FRAME_TH
    local e1, e2 = across(axis, 0)
    local centre, walls
    -- From outside the mouth inward: the first ring of rays all meeting the walls, far enough off.
    for k = 0, 18 do
        local c = madd(p.mouth, axis, throat * (0.8 - 0.25 * k))
        local dists, ok, misses = {}, true, 0
        for i = 1, FRAME_RAYS do
            local a = (i - 1) / FRAME_RAYS * math.pi * 2
            local d = add(mul(e1, math.cos(a)), mul(e2, math.sin(a)))
            local t = cast(rays, c, d, throat * FRAME_REACH)
            if not t then
                misses = misses + 1
            elseif t < rf + tr + throat * 0.06 then
                ok = false
                break
            end
            dists[i] = t
        end
        if ok and misses <= FRAME_MISSES then centre, walls = c, dists; break end
    end
    if not centre then
        p.base.fallbacks.frame = "loose"
        centre = madd(p.mouth, axis, throat * 0.5)
    end
    -- Struts to every other wall, a little into the rock; a loose frame's lean back to the rock behind it.
    local struts = {}
    for i = 1, FRAME_RAYS, 2 do
        local a = (i - 1) / FRAME_RAYS * math.pi * 2
        if walls and walls[i] then
            struts[#struts + 1] = { a, (walls[i] + throat * 0.25) / s }
        elseif not walls then
            local side = add(mul(e1, math.cos(a)), mul(e2, math.sin(a)))
            local root = madd(centre, side, rf + tr * 0.5)
            local d = norm(add(mul(side, 0.6), mul(axis, -1)))
            local t = cast(rays, root, d, throat * LEAN_REACH)
            if t then
                local hit = madd(root, d, t + throat * 0.2)
                local off = sub(hit, centre)
                struts[#struts + 1] = { a, dot(off, side) / s, dot(off, axis) / s }
            end
        end
    end
    -- The berths outside: beside the rim, out along the axis, each clear round it and of a straight way out.
    local arms = {}
    local clear = throat * 0.7
    local turn = p.rng:getUniformRange(0, math.pi * 2)
    local taken = {}
    for i = 1, 8 do
        if #arms >= outerCount then break end
        local a = turn + (i - 1) / 8 * math.pi * 2
        local far = true
        for _, b in ipairs(taken) do
            if math.abs(math.atan2(math.sin(a - b), math.cos(a - b))) < math.pi * 0.45 then far = false end
        end
        if far then
            local side = add(mul(e1, math.cos(a)), mul(e2, math.sin(a)))
            local reach = math.max(rim, rf) + throat * OUTER_SIDE
            local out = throat * OUTER_OUT + dot(sub(p.mouth, centre), axis)
            local tip = add(madd(centre, side, reach), mul(axis, out))
            local at = madd(tip, axis, throat * 0.4)
            local root = madd(centre, side, rf + tr * 0.5)
            if clearSphere(rays, at, clear) and not blocked(rays, at, madd(at, axis, OPEN_REACH))
                and not blocked(rays, root, tip) then
                taken[#taken + 1] = a
                arms[#arms + 1] = { a, reach / s, out / s }
                p.base.berths[#p.base.berths + 1] = { at = at, out = axis, path = { at, madd(at, axis, OPEN_REACH) },
                    clear = clear, outer = true, anchor = tip }
                p.keepOut[#p.keepOut + 1] = { at, clear + throat * 0.3 }
            end
        end
    end
    p.base.fallbacks.outerShort = p.base.fallbacks.outerShort + (outerCount - #arms)
    local frameBuilder = BaseModules:builder(p.form)
    local ctx = StationKit:context(frameBuilder, p.kitRng, p.form, 10, 1)
    StationKit:dockFrame(ctx, rf / s, tr / s, th / s, struts, arms)
    merge(p.builder, frameBuilder, frameOf(centre, e1, e2, axis, s))
    p.base.cave.frame = { centre = centre, axis = axis, radius = rf, throat = throat }
    p.throat, p.rim, p.frameCentre = throat, rim, centre
end

---Whether a module's sphere (`c`, radius `r`) stands clear of the cave, the frame's berths and the
---modules placed before it.
function AsteroidBaseGenerator:clearOfBase(p, c, r, under)
    local cave = p.cave
    if cave.mode ~= "none" and cave.path then
        -- Its footing and struts reach down into the rock under it.
        r = r + (under or 0)
        local throat, rim = p.throat or cave.radius, p.rim or cave.radius * 2.4
        -- The mouth and the way in to it.
        if segmentDistance(c, p.mouth, madd(p.mouth, p.axis, 0.9)) < rim * 1.2 + r then return false end
        for i = 1, #cave.path - 1 do
            local need = (i == 1 and rim * 1.15 or throat * 1.8) + r
            if segmentDistance(c, cave.path[i], cave.path[i + 1]) < need then return false end
        end
        local ch = cave.chamber
        if ch and cave.mode == "tunnel" then
            local most = math.max(ch.radii[1], ch.radii[2], ch.radii[3])
            if len(sub(c, ch.centre)) < most + r + throat * 0.5 then return false end
        end
        for _, sh in ipairs(cave.shafts or {}) do
            if len(sub(c, sh.to)) < sh.radius * 4 + r then return false end
        end
    end
    for _, k in ipairs(p.keepOut) do
        if len(sub(c, k[1])) < k[2] + r then return false end
    end
    for _, m in ipairs(p.base.modules) do
        if len(sub(c, m.centre)) < m.radius + r + 0.15 * math.min(m.radius, r) then return false end
    end
    return true
end

---One place for a module of half sizes `hx`, `hy` and height `height` (rock units): a point on the rock
---round the front, the ground's normal there, its footprint's rays and its clearance. Nil when it does
---not stand there.
function AsteroidBaseGenerator:tryPlace(p, hx, hy, height, wide)
    local rng, rays = p.rng, p.rays
    local from, to = p.spreadFrom, p.spreadTo
    if wide then from, to = 0, math.max(to, math.rad(120)) end
    local theta = from + (to - from) * rng:getUniform()
    local phi = rng:getUniformRange(0, math.pi * 2)
    local spin = rng:getUniformRange(0, math.pi * 2)
    local a1, a2 = across(p.axis, 0)
    local dir = norm(add(mul(p.axis, math.cos(theta)), mul(add(mul(a1, math.cos(phi)), mul(a2, math.sin(phi))),
        math.sin(theta))))
    -- The ground there and its normal, from three rays in toward the middle.
    local size = 2 * math.max(hx, hy)
    local start = mul(dir, 3)
    local inward = mul(dir, -1)
    local q1, q2 = across(dir, 0)
    local function groundAt(offset)
        local o = add(start, offset)
        local t = cast(rays, o, inward, 4)
        return t and madd(o, inward, t)
    end
    local p0 = groundAt({ 0, 0, 0 })
    local p1 = groundAt(mul(q1, size * 0.5))
    local p2 = groundAt(mul(q2, size * 0.5))
    if not (p0 and p1 and p2) then return nil, "ground" end
    local up = norm(cross(sub(p1, p0), sub(p2, p0)))
    if dot(up, dir) < 0 then up = mul(up, -1) end
    if dot(up, dir) < STEEPEST then return nil, "steep" end
    local e1, e2 = across(up, spin)
    -- The footprint: the ground under its middle and corners, from above.
    local lift = height + size
    local reach = lift + STRUT_GAP * size * 1.5
    local levels = {}
    local top = -math.huge
    for k, f in ipairs(FOOT) do
        local o = add(add(add(p0, mul(e1, f[1] * hx)), mul(e2, f[2] * hy)), mul(up, lift))
        local t = cast(rays, o, mul(up, -1), reach)
        if t then
            levels[k] = lift - t
            top = math.max(top, levels[k])
        end
    end
    if top == -math.huge then return nil, "float" end
    local contacts, struts, deepest = 0, {}, 0
    for k, f in ipairs(FOOT) do
        local gap = levels[k] and top - levels[k]
        if gap and gap <= TOLERANCE * size then
            contacts = contacts + 1
            deepest = math.max(deepest, gap)
        else
            struts[#struts + 1] = { f[1] * hx, f[2] * hy, gap }
        end
    end
    if contacts < CONTACTS then
        for _, st in ipairs(struts) do
            if not st[3] or st[3] > STRUT_GAP * size then return nil, "float" end
            deepest = math.max(deepest, st[3])
        end
    else
        -- Four stand: the fifth, if it misses or gapes, needs nothing.
        local kept = {}
        for _, st in ipairs(struts) do
            if st[3] and st[3] <= STRUT_GAP * size then kept[#kept + 1] = st end
        end
        struts = kept
    end
    local basePoint = madd(p0, up, top)
    -- Nothing of the rock through it: up its middle and corners, across it at two heights.
    for _, f in ipairs(FOOT) do
        local o = add(add(add(basePoint, mul(e1, f[1] * hx * 1.1)), mul(e2, f[2] * hy * 1.1)), mul(up, 0.02 * size))
        if cast(rays, o, up, height * 1.05) then return nil, "sink" end
    end
    for _, hk in ipairs({ 0.3, 0.75 }) do
        local o = madd(basePoint, up, height * hk)
        for _, d in ipairs({ { e1, hx }, { mul(e1, -1), hx }, { e2, hy }, { mul(e2, -1), hy } }) do
            if cast(rays, o, d[1], d[2] * 1.05) then return nil, "sink" end
        end
    end
    local centre = madd(basePoint, up, height * 0.5)
    local radius = math.sqrt(hx * hx + hy * hy + height * height * 0.25)
    if not self:clearOfBase(p, centre, radius, STRUT_GAP * size + SINK) then return nil, "clear" end
    return { base = basePoint, up = up, e1 = e1, e2 = e2, struts = struts, deepest = deepest, centre = centre,
        radius = radius, size = size, contacts = contacts }
end

---Builds a module of `kindName` and stands it on the rock; drops it when no place holds it.
---@param wide boolean|nil Anywhere round the front (an emplacement added for sockets)
function AsteroidBaseGenerator:module(p, kindName, wide)
    local mb = BaseModules:builder(p.form)
    local ok, info = pcall(BaseModules.build, BaseModules, kindName, mb, p.kitRng, p.form)
    if not ok or not info or #mb.vertices == 0 then
        if not ok then Log.Warn("AsteroidBaseGenerator: module %s failed: %s", kindName, tostring(info)) end
        p.base.fallbacks.dropped = p.base.fallbacks.dropped + 1
        return
    end
    -- A gun emplacement's mount, and the hab's.
    local mounts = {}
    for i = 1, #info.slots do mounts[i] = p.draw(p.kitRng, p.rules.mount, "mount") end
    upright(mb, info.up)
    for _, slot in ipairs(info.slots) do
        if info.up[3] < -0.5 then
            slot.at, slot.normal = { slot.at[1], -slot.at[2], -slot.at[3] }, { slot.normal[1], -slot.normal[2], -slot.normal[3] }
        elseif info.up[1] > 0.5 then
            slot.at, slot.normal = { -slot.at[3], slot.at[2], slot.at[1] }, { -slot.normal[3], slot.normal[2], slot.normal[1] }
        end
    end
    local box = boxOf(mb)
    local s = p.s
    local hx, hy = (box.max[1] - box.min[1]) * 0.5 * s, (box.max[2] - box.min[2]) * 0.5 * s
    local height = (box.max[3] - box.min[3]) * s
    local shift = { (box.min[1] + box.max[1]) * 0.5, (box.min[2] + box.max[2]) * 0.5, box.min[3] }
    local place
    for attempt = 1, TRIES do
        place = self:tryPlace(p, hx, hy, height, wide)
        if place then
            if attempt > 1 then p.base.fallbacks.retried = p.base.fallbacks.retried + 1 end
            break
        end
    end
    if not place then
        p.base.fallbacks.dropped = p.base.fallbacks.dropped + 1
        return
    end
    -- Its footing sunk into the rock, struts from the footing's rim out and down to the ground where it
    -- stands off it (the corners of its box may hold nothing of it to hang from).
    local ctx = StationKit:context(mb, p.kitRng, p.form, 10, 1)
    local sink = (place.deepest + SINK) / s
    local footR = math.max(math.min(box.max[1] - box.min[1], box.max[2] - box.min[2]) * 0.3, 0.35)
    StationKit:footing(ctx, box.min[3] - sink, box.min[3] + 0.15, footR)
    for _, st in ipairs(place.struts) do
        local dx, dy = st[1] / s, st[2] / s
        local d = math.sqrt(dx * dx + dy * dy)
        local rim = d > 1e-6 and math.min(footR * 0.8, d) / d or 0
        StationKit:strut(ctx, { shift[1] + dx * rim, shift[2] + dy * rim, box.min[3] + 0.05 },
            { shift[1] + dx, shift[2] + dy, box.min[3] - (st[3] + SINK) / s }, 0.18)
        p.base.fallbacks.struts = p.base.fallbacks.struts + 1
    end
    local f = frameOf(place.base, place.e1, place.e2, place.up, s, shift)
    local firstPort = #p.builder.ports
    merge(p.builder, mb, f)
    for i, slot in ipairs(info.slots) do
        p.slots[#p.slots + 1] = { at = f.point(slot.at), normal = norm(f.dir(slot.normal)), radius = slot.radius * s,
            mount = mounts[i] }
    end
    p.base.modules[#p.base.modules + 1] = {
        kind = kindName, base = place.base, up = place.up, e1 = place.e1, e2 = place.e2, hx = hx, hy = hy,
        height = height, size = place.size, centre = place.centre, radius = place.radius, struts = #place.struts,
        ports = { firstPort + 1, #p.builder.ports },
    }
end

---The berths inside a cave: in a tunnel's chamber (its middle, then along its axes), in a dent's hollow;
---each clear round it and of its way out along the tunnel. Lights on the wall nearest each, and guides
---along the tunnel's walls.
function AsteroidBaseGenerator:innerBerths(p, count)
    local cave, rays, base = p.cave, p.rays, p.base
    local throat = p.throat or cave.radius
    local path = cave.path
    local ch = cave.chamber
    local candidates = {}
    if cave.mode == "tunnel" then
        local c = ch.centre
        candidates[1] = c
        for _, share in ipairs({ 0.45, 0.25, 0.6 }) do
            for i = 1, 3 do
                local axis = { 0, 0, 0 }
                axis[i] = 1
                local d = rotate(ch.rotation, axis)
                for _, sign in ipairs({ 1, -1 }) do candidates[#candidates + 1] = madd(c, d, sign * ch.radii[i] * share) end
            end
        end
    else
        local depth = ch and ch.radii[3] or throat
        local e1, e2 = across(p.axis, 0)
        local floor = madd(p.mouth, p.axis, -depth * 0.3)
        candidates[1] = floor
        for _, share in ipairs({ 0.3, 0.18 }) do
            for _, d in ipairs({ e1, e2, mul(e1, -1), mul(e2, -1) }) do
                candidates[#candidates + 1] = madd(madd(floor, d, p.rim * share), p.axis, depth * 0.15)
            end
        end
    end
    local clear = cave.mode == "tunnel" and math.min(throat * 0.6, math.min(ch.radii[1], ch.radii[2], ch.radii[3]) * 0.4)
        or throat * 0.5
    local placed = 0
    for _, at in ipairs(candidates) do
        if placed >= count then break end
        local ok = clearSphere(rays, at, clear)
        for _, b in ipairs(base.berths) do
            if not b.outer and len(sub(at, b.at)) < 2 * clear then ok = false end
        end
        local way
        if ok then
            way = { at }
            if cave.mode == "tunnel" then
                if len(sub(at, ch.centre)) > 1e-6 then way[#way + 1] = ch.centre end
                for i = #path - 1, 1, -1 do way[#way + 1] = path[i] end
            else
                way[#way + 1] = path[1]
            end
            way[#way + 1] = madd(path[1], p.axis, OPEN_REACH * 0.5)
            for i = 1, #way - 1 do
                if blocked(rays, way[i], way[i + 1]) then ok = false; break end
            end
        end
        if ok then
            placed = placed + 1
            local berth = { at = at, out = norm(sub(way[2], way[1])), path = way, clear = clear, outer = false }
            base.berths[#base.berths + 1] = berth
            self:berthLights(p, berth)
        end
    end
    base.fallbacks.berthsShort = base.fallbacks.berthsShort + (count - placed)
    if cave.mode == "tunnel" then self:tunnelLights(p) end
end

---A berth's lights: a row on the wall nearest it (its anchor).
function AsteroidBaseGenerator:berthLights(p, berth)
    local nearest, dir
    for _, d in ipairs(SPHERE) do
        local t = cast(p.rays, berth.at, d, berth.clear * 4)
        if t and (not nearest or t < nearest) then nearest, dir = t, d end
    end
    if not nearest then return end
    local wall = madd(berth.at, dir, nearest)
    berth.anchor = wall
    local u = across(dir, 0)
    local h = (p.throat or p.cave.radius) * 0.045
    local b = p.builder
    b:tagged(b.Tag.Light + HullBuilder.Light.Amber, function()
        for k = -1, 1 do
            local c = madd(madd(wall, u, k * h * 5), dir, -h * 0.5)
            StationKit:cube(b, c[1], c[2], c[3], h)
        end
    end)
end

---Green guides along the tunnel's walls, from its entry to the chamber, on either side.
function AsteroidBaseGenerator:tunnelLights(p)
    local path, rays, b = p.cave.path, p.rays, p.builder
    local throat = p.throat or p.cave.radius
    local h = throat * 0.05
    local step = throat * 1.8
    b:tagged(b.Tag.Light + HullBuilder.Light.Green, function()
        for i = 2, #path - 1 do
            local a, c = path[i], path[i + 1]
            local d = sub(c, a)
            local l = len(d)
            d = norm(d)
            local u = across(d, 0)
            for k = 0, math.floor(l / step) do
                local o = madd(a, d, k * step)
                for _, side in ipairs({ u, mul(u, -1) }) do
                    local t = cast(rays, o, side, throat * 4)
                    if t then
                        local w = madd(o, side, t - h * 0.5)
                        StationKit:cube(b, w[1], w[2], w[3], h)
                    end
                end
            end
        end
    end)
end

---Berths at the piers' ends, each clear round it and of a straight way out.
function AsteroidBaseGenerator:pierBerths(p)
    local base, rays = p.base, p.rays
    for _, m in ipairs(base.modules) do
        for i = m.ports[1], m.ports[2] do
            local port = p.builder.ports[i]
            if port then
                local at, out = { port[1], port[2], port[3] }, norm({ port[4], port[5], port[6] })
                local clear = m.hy * 1.5
                if clearSphere(rays, at, clear) and not blocked(rays, at, madd(at, out, OPEN_REACH)) then
                    base.berths[#base.berths + 1] = { at = at, out = out, path = { at, madd(at, out, OPEN_REACH) },
                        clear = clear, outer = true }
                end
            end
        end
    end
end

---A surface base's berth when it has no pier: over a module (or its front), clear of the rock.
function AsteroidBaseGenerator:surfaceBerth(p)
    local base, rays = p.base, p.rays
    base.fallbacks.outerShort = base.fallbacks.outerShort + 1
    local clear = 0.06
    local spots = {}
    for _, m in ipairs(base.modules) do spots[#spots + 1] = { madd(m.base, m.up, m.height + clear * 2), m.up } end
    spots[#spots + 1] = { madd(p.mouth, p.axis, clear * 3), p.axis }
    for _, spot in ipairs(spots) do
        local at, out = spot[1], spot[2]
        if clearSphere(rays, at, clear) and not blocked(rays, at, madd(at, out, OPEN_REACH)) then
            base.berths[#base.berths + 1] = { at = at, out = out, path = { at, madd(at, out, OPEN_REACH) },
                clear = clear, outer = true }
            return
        end
    end
end

---The weapon sockets on the modules, each on the kit's surface under its slot, in a station hull's
---shape (`structuralSockets`).
function AsteroidBaseGenerator:sockets(p)
    local base = p.base
    local Weapon = Enums.Weapon
    local kitRays = base.kit.mesh and HullRays.of(base.kit.mesh)
    for i, slot in ipairs(p.slots) do
        local at, n = slot.at, slot.normal
        if kitRays then
            local lift = slot.radius
            local t = cast(kitRays, madd(at, n, lift), mul(n, -1), lift * 2)
            if t then at = madd(at, n, lift - t) end
        end
        local mount = slot.mount or {}
        local id = "base_" .. i
        base.sockets[#base.sockets + 1] = {
            socketId = id, pairId = id,
            zone = Weapon.MountZone.Mid, side = Weapon.MountSide.Starboard, surfaceBand = Weapon.MountSurfaceBand.Top,
            mountSizeClass = Weapon.MountSizeClass[mount.size or "M"] or Weapon.MountSizeClass.M,
            mountRole = Weapon.MountRole[mount.role or "Line"] or Weapon.MountRole.Line,
            localPosition = Position(at[1], at[2], at[3]), surfaceNormal = Vec3f(n[1], n[2], n[3]),
            footprintRadius = slot.radius, forwardClearance = slot.radius * 4, clearanceHeight = slot.radius * 0.5,
        }
    end
end

---The meshes a base is drawn with: its rock at `lod` (the finest by default) in the asteroid material
---and its ore, its kit in its style's hull material (occlusion and albedo set once), and its moving
---parts' meshes, each with its part.
---@param base AsteroidBase
---@param lod integer|nil
---@return table { host = MeshWithMaterial, kit = MeshWithMaterial|nil, parts = { {mesh, material, part} } }
function AsteroidBaseGenerator:meshes(base, lod)
    local Materials = require("Shared.Registries.Materials")
    local AsteroidOre = require("Modules.CelestialObjects.Systems.AsteroidOre")
    local HullMaterials = require("Shared.Helpers.HullMaterials")
    local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
    local out = { parts = {} }
    local host = base.host
    if not host then return out end
    local rock = Materials.AsteroidProc:instance()
    AsteroidProcMesh.writeSurface(rock:params(), host.spec)
    local ore, richness = AsteroidOre.forComposition(host.seed, host.spec.composition)
    AsteroidOre.writeMaterial(rock, ore, richness, AsteroidOre.veinsFor(host.spec, host.xform))
    rock:commit()
    out.host = { mesh = AsteroidMeshPool.meshAt(host.lodMesh, lod or 1), material = rock }
    local kit = base.kit
    if kit and kit.mesh then
        if not kit.prepared then
            -- Occlusion over about a module's girth: a longer reach would darken a module by its neighbours.
            local reach = base.kitUnitM / base.hostRadiusM * 1.5
            GenUtil.ComputeAO(kit.mesh, reach)
            HullMaterials.scaleAlbedo(kit.mesh, 0.15)
            for _, part in ipairs(kit.parts) do
                GenUtil.ComputeAO(part.mesh, reach)
                HullMaterials.scaleAlbedo(part.mesh, 0.15)
            end
            kit.prepared = true
        end
        local material = HullMaterials.of(base.seed, kit.generation) or Materials.Metal:instance()
        out.kit = { mesh = kit.mesh, material = material }
        for _, part in ipairs(kit.parts) do out.parts[#out.parts + 1] = { mesh = part.mesh, material = material, part = part } end
    end
    return out
end

return AsteroidBaseGenerator()
