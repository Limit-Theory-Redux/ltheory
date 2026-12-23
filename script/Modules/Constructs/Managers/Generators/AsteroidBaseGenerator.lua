-- An asteroid base (doc/script/asteroid-bases.md): a large rock carved with a cave, and station-kit
-- modules standing on it in a faction's style, an entrance cut into the cave's throat and berths in its
-- chamber. What a base type is built of comes from `Rulesets.Bases.Standard`, drawn by `RuleEvaluator`.
-- Built from (seed, type, style, kind) alone, on one random stream per stage:
--   host       the rock's archetype and size (`AsteroidProcMesh.roll` and `generate`, a large rock);
--   carve      its cave's parameters (`carve`; the rock's roll falls back to a dent, then none);
--   kit        the modules and what they are (`BaseModules`);
--   placement  where each stands on the rock, rays on its 64^3 trimesh (`HullRays`);
--   look       its entrance, lamps, roughness and wear (the type's `look`), and the entrance's shape.
-- Every stage falls back rather than failing: a module with no footing is dropped, a base short of
-- sockets gets more emplacements, a cave without room for berths has them outside; the fallbacks taken
-- are counted in the result.
-- Lengths are in the rock mesh's units (its radius `Config.gen.asteroids.radius`); a base is drawn at
-- the scale of its rock's radius, as a rock is.

local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local BaseModules = require("Shared.Generation.Hulls.BaseModules")
local BerthClamp = require("Shared.Generation.Hulls.BerthClamp")
local HullRays = require("Shared.Helpers.HullRays")
local HullJobs = require("Shared.Generation.Hulls.HullJobs")
local HullMountDiscovery = require("Modules.Constructs.Managers.Generators.HullMountDiscovery")
local DockPath = require("Shared.Helpers.DockPath")
local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")
local Rulesets = require("Config.Gen.Rulesets")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

---@class AsteroidBaseGenerator
---@overload fun(): AsteroidBaseGenerator
local AsteroidBaseGenerator = Class("AsteroidBaseGenerator", function() end)

-- The rock's level its modules are placed on and its paths tested against (64^3).
AsteroidBaseGenerator.RAY_LOD = 2
-- The stages' random streams, by number (`streamOf`).
local HOST, CARVE, KIT, PLACE, LOOK = 1, 2, 3, 4, 5
-- How many places a module is tried at in each of its sizes (shares of its drawn one) before it is dropped: a lean
-- rock has no ground for a large one. A pier keeps its size, for the ships that lie at it.
local TRIES = 18
local SIZES, OWN_SIZE = { 1, 0.75, 0.55 }, { 1 }
-- A footprint's rays: its middle and four corners (shares of its half sizes). A module stands when at
-- least `CONTACTS` of them meet the ground within `TOLERANCE` of its size under its base; a gap of up
-- to `STRUT_GAP` of its size gets a strut; a wider one, or a ray that meets nothing, drops the place.
local FOOT = { { 0, 0 }, { 0.8, 0.8 }, { -0.8, 0.8 }, { -0.8, -0.8 }, { 0.8, -0.8 } }
local CONTACTS, TOLERANCE, STRUT_GAP = 4, 0.1, 0.3
-- Where round a footprint no ground may rise above its base (shares of its half sizes): a ledge between its rays.
local RIM = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 0.6, 0.6 },
    { -0.6, 0.6 }, { -0.6, -0.6 }, { 0.6, -0.6 } }
-- How far a module's footing sinks under its base (rock units): the rock it is placed on is a coarser
-- level than the one drawn near it.
local SINK = 0.022
-- How steep the ground may be: the least cosine between its normal and the way out from the middle.
local STEEPEST = 0.45
-- The extra emplacements tried for a base short of sockets.
local EXTRA_BATTERIES = 4
-- The least cosine between a slot's facing and the deck its socket stands on: a turret on a deck turned
-- further than this would sit askew.
local SOCKET_TILT = 0.5
-- How a socket is held to its deck, as a station's hardpoints are (`ArmamentRecipes.Station`'s
-- `minNormalDot` and `socketTolerance`): a socket that would fail there is none.
local SOCKET_FACING, SOCKET_TOLERANCE = 0.35, 0.003
-- The docking frame: its ring's radius, section across and along, in the throat's radius.
local FRAME_R, FRAME_TR, FRAME_TH = 1.22, 0.11, 0.18
-- A dent's throat, in its rim's radius.
local DENT_THROAT = 0.35
-- The rays round the frame that find the throat's walls, how far they reach (in the throat's radius) and
-- how many may miss (where a broken rim opens wide).
local FRAME_RAYS, FRAME_REACH, FRAME_MISSES = 10, 6, 2
-- How far from the axis an entrance's bulkhead reaches out to the throat's walls, in the frame's radius.
local BULKHEAD_REACH = 3.2
-- How far a loose frame's struts reach back to the rock behind it (in the throat's radius).
local LEAN_REACH = 5
-- How far from the axis a berth outside the frame stands, past the rim (in the throat's radius), and how
-- far out along it.
local OUTER_SIDE, OUTER_OUT = 0.5, 1.8
-- How long a berth's path out runs past its last point: well clear of the rock.
local OPEN_REACH = 1.2
-- A dent's frame is fitted to its hollow's walls: how many of its rays may miss (a dent's rim is often
-- broken on a side), and the largest ring it takes, in the dent's rim radius.
local DENT_FRAME_MISSES, DENT_FRAME_MOST = 3, 1.05
-- How far out along its way out a berth's gate stands (rock units): where its path leaves the straight
-- line in from open space, the last point that line and the path share.
local GATE = 0.35
-- The curve a ship glides along is checked at most this far apart (in the throat's radius), and with how
-- much room to spare round a ship (a share of its radius), round a docked ship and between berths.
local CHECK_STEP, ROOM, SPACING = 0.25, 0.08, 0.15
-- The directions round a berth's place that its clearance is checked along (a Fibonacci spiral).
local CHECK_RAYS = 26
-- A clamp (`BerthClamp`): how far it swings open from the ship (radians), and how near a ship its pad
-- stops (a share of the berth's ship radius).
local CLAMP_OPEN, CLAMP_REACH = math.rad(65), 0.85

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

-- The finer spread of directions a glide's clearance is checked along.
local CHECK_DIRS = {}
do
    local golden = math.pi * (3 - math.sqrt(5))
    for i = 0, CHECK_RAYS - 1 do
        local y = 1 - 2 * (i + 0.5) / CHECK_RAYS
        local r = math.sqrt(1 - y * y)
        CHECK_DIRS[#CHECK_DIRS + 1] = { math.cos(golden * i) * r, y, math.sin(golden * i) * r }
    end
end

---Whether nothing of any of `bodies` is within `r` of p (the finer spread of rays).
local function roomAt(bodies, p, r)
    for _, body in ipairs(bodies) do
        for _, d in ipairs(CHECK_DIRS) do
            if cast(body, p, d, r) then return false end
        end
    end
    return true
end

-- Builders --------------------------------------------------------------------------------------------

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
---scaled by `s` (`scale`), after moving it by `-shift`.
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
    return { point = point, dir = dir, scale = s }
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
        local info = part.info
        if info.slide then
            info = {}
            for k, v in pairs(part.info) do info[k] = v end
            info.slide = info.slide * f.scale
        end
        into.parts[#into.parts + 1] = { pivot = f.point(part.pivot), axis = norm(f.dir(part.axis)), info = info }
    end
    for _, p in ipairs(from.ports) do
        local at, d = f.point(p), norm(f.dir({ p[4], p[5], p[6] }))
        into.ports[#into.ports + 1] = { at[1], at[2], at[3], d[1], d[2], d[3] }
    end
end

-- Host ------------------------------------------------------------------------------------------------

-- The profiler's scope of a base built in one frame. A build in a task opens none: it yields inside the
-- engine's and the kit's own steps too, and a scope open across a yield would be closed by whatever ran
-- meanwhile. The scheduler times a task's turns itself.
function AsteroidBaseGenerator.beginScope()
    if not FrameScheduler:inTask() then Profiler.Begin('Gen.AsteroidBase') end
end

function AsteroidBaseGenerator.endScope()
    if not FrameScheduler:inTask() then Profiler.End() end
end

-- A task's turn may end here (`FrameScheduler`).
local function pause()
    FrameScheduler:checkpoint()
end

-- The rays' trimesh of `mesh` (`HullRays.of`): one engine call when the mesh is new. In a task, the
-- frame may end after it.
local function trimeshOf(mesh)
    local rays = HullRays.of(mesh)
    FrameScheduler:checkpoint()
    return rays
end

---The rocks' meshes, of the main thread alone: they come with the materials they are drawn in.
local function meshPool() return require("Modules.CelestialObjects.Systems.AsteroidMeshPool") end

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
        made.rayMesh = meshPool().meshAt(lodMesh, AsteroidBaseGenerator.RAY_LOD)
        hosts[fp] = made
        FrameScheduler:checkpoint()
    end
    local rays = trimeshOf(made.rayMesh)
    local cave = AsteroidProcMesh.caveFrame(spec, made.xform)
    FrameScheduler:checkpoint()
    return { seed = seed, spec = spec, fingerprint = fp, lodMesh = made.lodMesh, xform = made.xform,
        rayMesh = made.rayMesh, rays = rays, cave = cave, made = made }
end

---The rock: its archetype with the cave; without the cave should that fail; a plain chunk last. In a
---task, it yields between the steps of the rock's levels.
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

---A base's draws: its rules read with nothing known of a system.
local function drawer()
    local context = GenerationContext()
    return function(rng, rule, label) return RuleEvaluator.evaluate(rng, rule, context, label) end
end

---What a base's style builds its stations with; the industrial style's for one without stations.
local function generationOf(base)
    return HullStyleDefs.stationGenerationOf(HullStyleDefs.styles[base.style], base.kind)
        or HullStyleDefs.stationGenerationOf(HullStyleDefs.styles.Industrial, base.kind)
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
---unknown) as station `kind` (the type's own when nil). `opts.archetype` forces its rock's archetype and
---`opts.hostSeed` its rock's seed (a saved base keeps its rock). Never fails: each stage falls back
---(`fallbacks`). In a task (`FrameScheduler`), the frames are drawn between the steps of its rock's
---levels, and all past the rock is made on a worker thread (`HullJobs.fit`).
---@param seed integer
---@param baseType string
---@param style string|nil
---@param kind string|nil
---@param opts table|nil {archetype, hostSeed}
---@return AsteroidBase
function AsteroidBaseGenerator:generate(seed, baseType, style, kind, opts)
    opts = opts or {}
    AsteroidBaseGenerator.beginScope()
    local types = Rulesets.Bases.Standard.types
    local fallbacks = { dropped = 0, struts = 0, retried = 0, smaller = 0, extraBatteries = 0, berthsShort = 0,
        outerShort = 0, socketsDropped = 0 }
    local rules = types[baseType]
    if not rules then
        fallbacks.type = tostring(baseType)
        baseType, rules = "den", types.den
    end
    local draw = drawer()
    local hostRng, carveRng = streamOf(seed, HOST), streamOf(seed, CARVE)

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
    -- Drawn whether given or not, as the kind.
    local hostSeed = hostRng:get31()
    hostSeed = opts.hostSeed or hostSeed

    -- The cave's parameters, by name in a set order (the stream's draws must not follow a table's).
    local carve = {}
    for _, key in ipairs({ "tunnelR", "capsules", "bend", "chamberR", "shafts" }) do
        if rules.cave[key] then carve[key] = draw(carveRng, rules.cave[key], key) end
    end
    local host = hostOf(hostSeed, archetype, carve, fallbacks)
    base.style = (HullStyleDefs.styles[style or ""] or HullStyleDefs.styles.Industrial).name
    if host then
        host.archetype = host.spec.archetype
        base.cave = host.cave or { mode = "none" }
        local ok, made = pcall(HullJobs.fit, host.rayMesh, base, function() return self:fit(base, host.rayMesh) end)
        if ok then
            base, fallbacks = made, made.fallbacks
            base.kit.generation = generationOf(base)
        else
            fallbacks.error = tostring(made)
            Log.Warn("AsteroidBaseGenerator: base %d (%s) failed past its rock: %s", seed, baseType, fallbacks.error)
        end
    end
    base.host = host
    AsteroidBaseGenerator.endScope()
    return base
end

---Everything past the rock (`generate`): its kit, placed, berths and sockets, filled into `base`, which holds what is
---drawn of it (its type, kind, style, size and cave). Made on a worker thread (`HullJobs.fit`) or on this one: of the
---rock it has only the mesh, and it touches nothing of the main thread's.
---@param base AsteroidBase
---@param rock Mesh The rock's `RAY_LOD` level
---@return AsteroidBase base
function AsteroidBaseGenerator:fit(base, rock)
    local fallbacks, rules, draw = base.fallbacks, Rulesets.Bases.Standard.types[base.type], drawer()
    local kitRng, placeRng = streamOf(base.seed, KIT), streamOf(base.seed, PLACE)
    local cave = base.cave
    fallbacks.cave = cave.mode
    fallbacks.caveRerolls = cave.rerolls or 0

    -- What its style builds in.
    local generation = generationOf(base)
    local form = generation and generation.params and generation.params.form or "industrial"
    base.kitUnitM = draw(kitRng, rules.kitUnitM, "kitUnitM")
    local s = base.kitUnitM / base.hostRadiusM * Config.gen.asteroids.radius

    -- What is built, and its shape alone beside it (its far level, and what it collides as).
    local builder, shape = HullBuilder(), HullBuilder()
    builder.mountForm, shape.mountForm = form, form
    local placer = {
        base = base, rules = rules, draw = draw, rng = placeRng, kitRng = kitRng, rays = trimeshOf(rock), s = s,
        form = form, builder = builder, shape = shape, cave = cave, keepOut = {}, slots = {},
    }
    placer.spreadFrom = math.rad(draw(placeRng, rules.spread.from, "spread"))
    placer.spreadTo = math.rad(draw(placeRng, rules.spread.to, "spread"))
    placer.lookRng = streamOf(base.seed, LOOK)
    placer.look = self:lookOf(rules.look, draw, placer.lookRng)
    base.look = placer.look
    self:front(placer)
    base.front = { axis = placer.axis, mouth = placer.mouth }
    pause()

    -- The docking frame and the berths outside it first: the modules keep clear of them.
    local innerCount = draw(placeRng, rules.berths, "berths")
    local outerCount = draw(placeRng, rules.outerBerths, "outerBerths")
    -- The largest ship a berth in the cave takes, and one outside it, in rock units.
    placer.mPerUnit = base.hostRadiusM / Config.gen.asteroids.radius
    placer.caveCap = draw(placeRng, rules.caveShipRadiusM, "caveShipRadiusM") / placer.mPerUnit
    placer.outerCap = draw(placeRng, rules.outerShipRadiusM, "outerShipRadiusM") / placer.mPerUnit
    if cave.mode ~= "none" then self:dockFrame(placer, outerCount) end
    pause()

    -- The modules, the large first.
    local wanted = {}
    for _, entry in ipairs(rules.kit) do
        for _ = 1, draw(kitRng, entry.count, entry.module) do wanted[#wanted + 1] = entry.module end
    end
    for _, kindName in ipairs(wanted) do
        self:module(placer, kindName)
        pause()
    end
    -- Emplacements until it has its sockets.
    local least = draw(kitRng, rules.minSockets, "minSockets")
    for _ = 1, EXTRA_BATTERIES do
        if #placer.slots >= least then break end
        fallbacks.extraBatteries = fallbacks.extraBatteries + 1
        self:module(placer, "battery", true)
        pause()
    end

    local lightsFrom, shapeFrom = #builder.vertices, #shape.vertices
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
    self:relight(placer, builder.vertices, lightsFrom)
    self:relight(placer, shape.vertices, shapeFrom)
    pause()

    -- The kit's mesh, in the rock's coordinates.
    base.kit = { form = form, parts = {} }
    local far = 0
    if #builder.vertices > 0 then
        for i, v in ipairs(builder.vertices) do
            if i % 4096 == 0 then pause() end
            far = math.max(far, v[1] * v[1] + v[2] * v[2] + v[3] * v[3])
        end
        builder.weld, shape.weld = true, true
        base.kit.mesh = builder:finish(math.sqrt(far), true, 30, { x = 0, y = 0, z = 0 })
        if #shape.vertices > 0 then
            -- At the size the whole one is finished at: its own reach may be a little less.
            local near = 0
            for _, v in ipairs(shape.vertices) do near = math.max(near, v[1] * v[1] + v[2] * v[2] + v[3] * v[3]) end
            base.kit.shape = shape:finish(math.sqrt(near), true, 30, { x = 0, y = 0, z = 0 })
        end
        base.kit.parts = builder:getParts()
        pause()
    end
    -- How far from its middle anything of it stands: the rock (its radius) or the kit.
    base.radius = math.max(Config.gen.asteroids.radius, math.sqrt(far))
    self:sockets(placer)
    pause()
    -- The berths' glides checked against the rock and the kit, each berth's clamp built.
    self:fitBerths(placer)
    pause()
    self:clamps(placer)
    for _, b in ipairs(base.berths) do
        base.ports[#base.ports + 1] = { x = b.at[1], y = b.at[2], z = b.at[3], dx = b.out[1], dy = b.out[2],
            dz = b.out[3],
            maxShipRadiusM = b.clear * placer.mPerUnit, outer = b.outer, via = b.via, clamp = b.clamp }
    end
    base.traffic = { axis = placer.axis, guides = placer.guides or {} }
    return base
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

---The docking frame round the mouth: the look's entrance in the throat where its walls close round it,
---struts out to them, arms out to the berths outside it. A tunnel's frame is a set size a little wider
---than the tunnel; a dent's is fitted to its hollow (as wide as its walls allow, up to its rim).
function AsteroidBaseGenerator:dockFrame(p, outerCount)
    local cave, rays, s, axis = p.cave, p.rays, p.s, p.axis
    local dent = cave.mode == "dent"
    local throat = dent and (cave.rimRadius or cave.radius) * DENT_THROAT or cave.radius
    local rim = cave.rimRadius or throat * 2.4
    local rf = throat * FRAME_R
    local e1, e2 = across(axis, 0)
    local centre, walls
    -- From outside the mouth inward: the first ring of rays all meeting the walls, far enough off.
    local reach = dent and math.max(throat * FRAME_REACH, rim * 2) or throat * FRAME_REACH
    for k = 0, 18 do
        local c = madd(p.mouth, axis, throat * (0.8 - 0.25 * k))
        local dists, misses, least = {}, 0, math.huge
        for i = 1, FRAME_RAYS do
            local a = (i - 1) / FRAME_RAYS * math.pi * 2
            local d = add(mul(e1, math.cos(a)), mul(e2, math.sin(a)))
            local t = cast(rays, c, d, reach)
            if t then least = math.min(least, t) else misses = misses + 1 end
            dists[i] = t
        end
        if dent then
            -- As wide as the nearest wall leaves room for (its section and a margin), up to the rim.
            local fit = math.min((least - throat * 0.06) / (1 + FRAME_TR / FRAME_R), rim * DENT_FRAME_MOST)
            if misses <= DENT_FRAME_MISSES and fit >= throat * FRAME_R then
                centre, walls, rf = c, dists, fit
                break
            end
        elseif misses <= FRAME_MISSES and least >= rf + throat * FRAME_TR + throat * 0.06 then
            centre, walls = c, dists
            break
        end
        pause()
    end
    if not centre then
        p.base.fallbacks.frame = "loose"
        centre = madd(p.mouth, axis, throat * 0.5)
    end
    -- Its section scales with its ring (a dent's door is wider).
    local tr, th = rf * FRAME_TR / FRAME_R, rf * FRAME_TH / FRAME_R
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
    -- The berths outside, for the largest ships: beside the rim, out along the axis, each clear round it
    -- (for its ship and a margin) and of a straight way out.
    local arms = {}
    local clear = p.outerCap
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
            local sideReach = math.max(rim, rf) + throat * OUTER_SIDE + clear
            local out = throat * OUTER_OUT + dot(sub(p.mouth, centre), axis)
            local tip = add(madd(centre, side, sideReach), mul(axis, out))
            -- The ship lies off the arm's end, its clamp reaching to it.
            local at = madd(tip, axis, clear * 1.15)
            local root = madd(centre, side, rf + tr * 0.5)
            if clearSphere(rays, at, clear * (1 + ROOM)) and not blocked(rays, at, madd(at, axis, OPEN_REACH))
                and not blocked(rays, root, tip) then
                taken[#taken + 1] = a
                arms[#arms + 1] = { a, sideReach / s, out / s }
                p.base.berths[#p.base.berths + 1] = { at = at, out = axis, path = { at, madd(at, axis, OPEN_REACH) },
                    clear = clear, outer = true, anchor = tip }
                p.keepOut[#p.keepOut + 1] = { at, clear + throat * 0.3 }
            end
            pause()
        end
    end
    p.base.fallbacks.outerShort = p.base.fallbacks.outerShort + (outerCount - #arms)
    self:entrance(p, frameOf(centre, e1, e2, axis, s), rf, tr, th, struts, arms, walls, centre)
    p.base.cave.frame = { centre = centre, axis = axis, radius = rf, throat = throat }
    p.throat, p.rim, p.frameCentre = throat, rim, centre
end

---The base's look from its type's `look` rules, drawn on its own stream in a set order: its entrance
---(a `Hulls/Bases/Entrances` name), its lamps' pattern and count, its guides' and berth lights' patterns
---(`HullBuilder.Light`), how rough it is (0..1), its hull's wear {age, upkeep} and how grimed (0..1), and
---how its entrance is cut into the rock: how far back in the throat it sits (`sink`, in the way through's
---radii) and how far its slot's outline follows the throat's rim (`rim`, 0..1).
function AsteroidBaseGenerator:lookOf(rules, draw, rng)
    rules = rules or {}
    local function pick(key, default)
        if rules[key] then return draw(rng, rules[key], key) end
        return default
    end
    local function light(name) return HullBuilder.Light[name] or HullBuilder.Light.Steady end
    local look = {}
    look.entrance = pick("entrance", "blastDoor")
    look.lamp = light(pick("lamp", "Steady"))
    look.lamps = pick("lamps", 3)
    look.guide = light(pick("guide", "Green"))
    look.berthLight = light(pick("berthLight", "Amber"))
    look.rough = pick("rough", 0)
    look.wear = { pick("age", 0.5), pick("upkeep", 0.5) }
    look.grime = pick("grime", 0)
    look.sink = pick("sink", 0)
    look.rim = pick("rim", 0)
    return look
end

---The entrance in the cave's throat, of the look's kind (`Hulls/Bases/Entrances`), into the frame `f` (the
---docking frame's, about `centre` along the axis): a collar grown into the throat's walls (`walls`: how far they are
---along the frame's rays, rock units; nil for a frame on none; and rays at any depth), the way through as wide as the
---frame's (`rf`, `tr`, `th`), the frame's `struts` and its `arms` out to the berths outside it. Drawn on the look's
---stream.
function AsteroidBaseGenerator:entrance(p, f, rf, tr, th, struts, arms, walls, centre)
    local s, look = p.s, p.look
    local wallsK = {}
    for i = 1, FRAME_RAYS do wallsK[i] = walls and walls[i] and walls[i] / s or false end
    -- The walls along any angle at any depth, in kit units: rays across the axis on the rock, as far as
    -- a bulkhead reaches.
    local e1, e2 = across(p.axis, 0)
    local reach = rf * BULKHEAD_REACH
    local function wallAt(a, z)
        pause()
        local d = add(mul(e1, math.cos(a)), mul(e2, math.sin(a)))
        local t = cast(p.rays, madd(centre, p.axis, z * s), d, reach)
        return t and t / s
    end
    local spec = { r = rf / s, tr = tr / s, th = th / s, struts = struts, arms = arms, walls = wallsK,
        wallAt = wallAt, mouthZ = dot(sub(p.mouth, centre), p.axis) / s, lamps = look.lamps,
        sink = look.sink, rim = look.rim }
    self:both(p, f, p.lookRng:get31(), function(builder, rng, coarse)
        BaseModules:entrance(builder, rng, p.form, look, p.base.kitUnitM, spec, coarse)
    end)
end

---Builds one thing twice through the frame `f`, by the same draws (`seed`): whole, and its shape alone.
---@param build fun(builder: HullBuilder, rng: RNG, coarse: boolean|nil)
function AsteroidBaseGenerator:both(p, f, seed, build)
    for _, into in ipairs({ p.builder, p.shape }) do
        local builder = BaseModules:builder(p.form)
        build(builder, RNG.Create(seed), into == p.shape or nil)
        pause()
        -- Its moving parts and berths are the whole one's: the shape alone has no faces of them either.
        if into == p.shape then
            local still = {}
            for _, t in ipairs(builder.tris) do
                if not builder.vertices[t[1] + 1][6] then still[#still + 1] = t end
            end
            for _, v in ipairs(builder.vertices) do v[6] = nil end
            builder.tris, builder.parts, builder.ports = still, {}, {}
        end
        merge(into, builder, f)
        pause()
    end
end

---The cave's lights among the vertices `vs` since `from` (its tunnel's guides, green, and its berths' rows, amber)
---in the look's patterns.
function AsteroidBaseGenerator:relight(p, vs, from)
    local Tag, Light = HullBuilder.Tag, HullBuilder.Light
    local map = { [Tag.Light + Light.Green] = Tag.Light + p.look.guide,
        [Tag.Light + Light.Amber] = Tag.Light + p.look.berthLight }
    for i = from + 1, #vs do
        local to = map[vs[i][5]]
        if to then vs[i][5] = to end
    end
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
    for _, f in ipairs(RIM) do
        local o = add(add(add(p0, mul(e1, f[1] * hx)), mul(e2, f[2] * hy)), mul(up, lift))
        local t = cast(rays, o, mul(up, -1), lift)
        if t and lift - t > top + SINK then return nil, "ledge" end
    end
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
    local seed, unitM = p.kitRng:get31(), p.base.kitUnitM
    local ok, info = pcall(BaseModules.build, BaseModules, kindName, mb, RNG.Create(seed), p.form, p.look, unitM)
    if not ok or not info or #mb.vertices == 0 then
        if not ok then
            Log.Warn("AsteroidBaseGenerator: module %s failed: %s", kindName, tostring(info))
            p.base.fallbacks.broken = kindName
        end
        p.base.fallbacks.dropped = p.base.fallbacks.dropped + 1
        return
    end
    local whole = mb.ports and #mb.ports > 0
    -- A gun emplacement's mount, and the hab's.
    local mounts = {}
    for i = 1, #info.slots do mounts[i] = p.draw(p.kitRng, p.rules.mount, "mount") end
    local box = boxOf(mb)
    pause()
    -- Its ground: its lowest point, or above it what it is sunk by.
    local floor = box.min[3] + math.min(info.sink or 0, (box.max[3] - box.min[3]) * 0.8)
    local hx, hy, height = (box.max[1] - box.min[1]) * 0.5, (box.max[2] - box.min[2]) * 0.5, box.max[3] - floor
    local s, place = p.s, nil
    for _, share in ipairs(whole and OWN_SIZE or SIZES) do
        s = p.s * share
        for attempt = 1, TRIES do
            place = self:tryPlace(p, hx * s, hy * s, height * s, wide)
            if place then
                if attempt > 1 then p.base.fallbacks.retried = p.base.fallbacks.retried + 1 end
                break
            end
            pause()
        end
        if place then
            if share < 1 then
                p.base.fallbacks.smaller = p.base.fallbacks.smaller + 1
                -- Built again at its size: its plates stay as broad in metres.
                unitM = unitM * share
                mb = BaseModules:builder(p.form)
                info = BaseModules:build(kindName, mb, RNG.Create(seed), p.form, p.look, unitM)
                box = boxOf(mb)
                floor = box.min[3] + math.min(info.sink or 0, (box.max[3] - box.min[3]) * 0.8)
                pause()
            end
            break
        end
    end
    hx, hy, height = hx * s, hy * s, height * s
    local shift = { (box.min[1] + box.max[1]) * 0.5, (box.min[2] + box.max[2]) * 0.5, floor }
    if not place then
        p.base.fallbacks.dropped = p.base.fallbacks.dropped + 1
        return
    end
    -- Its footing sunk into the rock, legs from the footing's rim out and down to the ground where it
    -- stands off it (the corners of its box may hold nothing of it to hang from).
    local sink = (place.deepest + SINK) / s
    local footR = math.max(math.min(box.max[1] - box.min[1], box.max[2] - box.min[2]) * 0.3, 0.35)
    local legs = {}
    for _, st in ipairs(place.struts) do
        local dx, dy = st[1] / s, st[2] / s
        local d = math.sqrt(dx * dx + dy * dy)
        local rim = d > 1e-6 and math.min(footR * 0.8, d) / d or 0
        legs[#legs + 1] = { { shift[1] + dx * rim, shift[2] + dy * rim, floor + 0.05 },
            { shift[1] + dx, shift[2] + dy, floor - (st[3] + SINK) / s } }
        p.base.fallbacks.struts = p.base.fallbacks.struts + 1
    end
    local f = frameOf(place.base, place.e1, place.e2, place.up, s, shift)
    local under = frameOf(f.point({ shift[1], shift[2], 0 }), place.e1, place.e2, place.up, s)
    local firstPort = #p.builder.ports
    self:both(p, f, seed, function(builder, rng, coarse)
        BaseModules:build(kindName, builder, rng, p.form, p.look, unitM, coarse)
    end)
    for _, leg in ipairs(legs) do
        for _, q in ipairs(leg) do q[1], q[2] = q[1] - shift[1], q[2] - shift[2] end
    end
    self:both(p, under, seed + 1, function(builder, rng, coarse)
        BaseModules:stand(builder, rng, p.form, p.look, unitM, floor - sink, floor + 0.15, footR, legs, coarse)
    end)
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

-- Where round a tunnel's chamber its berths are tried: along its axes and between them (unit
-- directions in the chamber's own frame), at shares of its radii; never at its middle, which every
-- ship in the chamber passes.
local CHAMBER_DIRS = {}
do
    for _, d in ipairs({ { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 },
        { 1, 1, 0 }, { -1, -1, 0 }, { 1, -1, 0 }, { -1, 1, 0 }, { 1, 0, 1 }, { -1, 0, -1 }, { 0, 1, 1 }, { 0, -1, -1 },
        { 1, 0, -1 }, { -1, 0, 1 }, { 0, 1, -1 }, { 0, -1, 1 } }) do
        CHAMBER_DIRS[#CHAMBER_DIRS + 1] = norm(d)
    end
end
local CHAMBER_SHARES = { 0.6, 0.72, 0.48, 0.82 }
-- A berth's wall (its lights, its clamp's hinge) is looked for this many ship radii round it.
local BERTH_WALL = 4

---The berths inside a cave: round a tunnel's chamber, in a dent's hollow; each clear round it for the
---largest ship a cave takes, apart from the berths before it, with a way out (`via`: the chamber's
---middle, the tunnel and its mouth, to its gate outside) that meets no rock. Lights on the wall nearest
---each, and guides along the tunnel's walls.
function AsteroidBaseGenerator:innerBerths(p, count)
    local cave, rays, base = p.cave, p.rays, p.base
    local throat = p.throat or cave.radius
    local path = cave.path
    local ch = cave.chamber
    local clear = p.caveCap
    -- The way in shared by every berth in the cave: from the gate out on the mouth's axis through the
    -- docking frame's middle (its door; the cave's first point without one), down the tunnel to the
    -- chamber's middle (a dent's: the door is its end).
    local door = p.frameCentre or path[1]
    local gate = madd(door, p.axis, GATE)
    local via = { gate, door }
    if cave.mode == "tunnel" then
        for i = 2, #path do via[#via + 1] = path[i] end
    end
    local candidates = {}
    if cave.mode == "tunnel" then
        for _, share in ipairs(CHAMBER_SHARES) do
            for _, d in ipairs(CHAMBER_DIRS) do
                local local3 = { d[1] * ch.radii[1] * share, d[2] * ch.radii[2] * share, d[3] * ch.radii[3] * share }
                candidates[#candidates + 1] = add(ch.centre, rotate(ch.rotation, local3))
            end
        end
    else
        local depth = ch and ch.radii[3] or throat
        local e1, e2 = across(p.axis, 0)
        local floor = madd(p.mouth, p.axis, -depth * 0.3)
        candidates[1] = floor
        for _, share in ipairs({ 0.3, 0.18, 0.42 }) do
            for _, d in ipairs({ e1, e2, mul(e1, -1), mul(e2, -1) }) do
                candidates[#candidates + 1] = madd(madd(floor, d, p.rim * share), p.axis, depth * 0.15)
            end
        end
    end
    -- Places with a wall near (where its lights and its clamp stand) first, in their order.
    local reach = clear * BERTH_WALL
    local function walled(at)
        for _, d in ipairs(SPHERE) do
            if cast(rays, at, d, reach) then return true end
        end
        return false
    end
    local near, open = {}, {}
    for _, at in ipairs(candidates) do
        if walled(at) then near[#near + 1] = at else open[#open + 1] = at end
        pause()
    end
    candidates = near
    for _, at in ipairs(open) do candidates[#candidates + 1] = at end
    local hub = via[#via]
    local placed = 0
    for _, at in ipairs(candidates) do
        if placed >= count then break end
        -- Room for its ship, and apart from the berths before it and the way in (their ships and its).
        local ok = clearSphere(rays, at, clear * (1 + ROOM))
        for _, b in ipairs(base.berths) do
            if ok and len(sub(at, b.at)) < (clear + b.clear) * (1 + SPACING) then ok = false end
        end
        if ok then
            for i = 1, #via - 1 do
                if segmentDistance(at, via[i], via[i + 1]) < clear * 2 * (1 + SPACING) then ok = false; break end
            end
        end
        if ok and not blocked(rays, hub, at) then
            placed = placed + 1
            local out = norm(sub(hub, at))
            local way = { at }
            for i = #via, 1, -1 do way[#way + 1] = via[i] end
            way[#way + 1] = madd(gate, p.axis, OPEN_REACH * 0.5)
            local berth = { at = at, out = out, path = way, clear = clear, outer = false, via = via }
            base.berths[#base.berths + 1] = berth
            self:berthLights(p, berth)
        end
        pause()
    end
    base.fallbacks.berthsShort = base.fallbacks.berthsShort + (count - placed)
    if cave.mode == "tunnel" then self:tunnelLights(p) end
end

---A light of `pattern` at `c` on the rock, `h` half as large as it is, in the kit and in its shape.
local function lightAt(p, c, h, pattern)
    for _, b in ipairs({ p.builder, p.shape }) do
        b:tagged(b.Tag.Light + pattern, function()
            b:panel({ c[1] - h, c[2], c[3], h, h, h }, { c[1] + h, c[2], c[3], h, h, h })
        end)
    end
end

---A berth's lights: a row on the wall nearest it (its anchor).
function AsteroidBaseGenerator:berthLights(p, berth)
    local nearest, dir
    for _, d in ipairs(SPHERE) do
        local t = cast(p.rays, berth.at, d, berth.clear * BERTH_WALL)
        if t and (not nearest or t < nearest) then nearest, dir = t, d end
    end
    if not nearest then return end
    local wall = madd(berth.at, dir, nearest)
    berth.anchor = wall
    local u = across(dir, 0)
    local h = (p.throat or p.cave.radius) * 0.045
    for k = -1, 1 do lightAt(p, madd(madd(wall, u, k * h * 5), dir, -h * 0.5), h, HullBuilder.Light.Amber) end
end

---Green guides along the tunnel's walls, from its entry to the chamber, on either side; each kept with
---how far along the tunnel it stands (`guides`: {at, along}), in order from the mouth in.
function AsteroidBaseGenerator:tunnelLights(p)
    local path, rays = p.cave.path, p.rays
    local throat = p.throat or p.cave.radius
    local h = throat * 0.05
    local step = throat * 1.8
    p.guides = {}
    local along = 0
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
                    lightAt(p, w, h, HullBuilder.Light.Green)
                    p.guides[#p.guides + 1] = { at = madd(o, side, t - h * 3), along = along + k * step }
                end
            end
        end
        along = along + l
    end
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

---Checks every berth's glide as a ship flies it: the curve (`DockPath`) from the straight line in from
---open space through its gate and its way in (`via`) to the berth, and that line out to past everything
---of the base. A berth is kept when its curve and line keep its ship's radius, and a margin, off the rock
---and the kit; when its ship lies two ships' room from every berth kept before it; and when its curve
---passes no berth kept before it within two ships, nor their curves its own. Its ship's radius is the
---largest it takes (`clear`); one dropped is counted (`berthsDropped`).
function AsteroidBaseGenerator:fitBerths(p)
    local base = p.base
    local bodies = { p.rays }
    if base.kit.mesh then bodies[2] = trimeshOf(base.kit.mesh) end
    local step = (p.throat or (p.cave.radius) or 0.05) * CHECK_STEP
    -- The berths in a cave share their way in: a point checked for one is checked for all.
    local memo = {}
    local function room(q, r)
        local key = string.format("%.5f,%.5f,%.5f,%.5f", q[1], q[2], q[3], r)
        local known = memo[key]
        if known == nil then
            known = roomAt(bodies, q, r)
            memo[key] = known
        end
        return known
    end
    local kept = {}
    base.fallbacks.berthsDropped = 0
    for _, b in ipairs(base.berths) do
        b.via = b.via or { madd(b.at, b.out, GATE) }
        local gate = b.via[1]
        -- Its line in from open space: out from the gate the way the path leaves it.
        local out = norm(sub(gate, b.via[2] or b.at))
        local pts = { madd(gate, out, GATE * 2) }
        for _, q in ipairs(b.via) do pts[#pts + 1] = q end
        pts[#pts + 1] = b.at
        local curve = DockPath.sample(pts, step)
        local r = b.clear * (1 + ROOM)
        local ok = true
        for i = curve.knots[2], #curve.pts do
            if not room(curve.pts[i], r) then ok = false; break end
        end
        -- The line out: until it is past the rock and the kit by the ship's radius.
        local t = 0
        while ok do
            local q = madd(gate, out, t)
            if len(q) > base.radius + r then break end
            if not room(q, r) then ok = false end
            t = t + step * 2
        end
        for _, k in ipairs(kept) do
            if not ok then break end
            local apart = (b.clear + k.clear) * (1 + SPACING)
            if len(sub(b.at, k.at)) < apart or DockPath.distance(curve.pts, k.at) < apart
                or DockPath.distance(k.curve, b.at) < apart then
                ok = false
            end
        end
        if ok then
            b.curve = curve.pts
            kept[#kept + 1] = b
        else
            base.fallbacks.berthsDropped = base.fallbacks.berthsDropped + 1
        end
        pause()
    end
    base.berths = kept
end

---Each berth's clamp: an arm hinged on the wall its lights stand on (a berth outside: its arm's end),
---reaching to the hull of the largest ship it takes. A moving part, built closed (pointing at the ship),
---that swings `open` about its hinge when no ship is held (`info.kind` "clamp", turning at no rate:
---its angle is set).
function AsteroidBaseGenerator:clamps(p)
    local base = p.base
    for i, b in ipairs(base.berths) do
        local anchor = b.anchor
        local toShip = anchor and sub(b.at, anchor)
        local d = toShip and len(toShip) or 0
        local reach = d - b.clear * CLAMP_REACH
        if anchor and reach > d * 0.2 then
            local dir = norm(toShip)
            local hinge = across(dir, 0)
            local side = cross(dir, hinge)
            local mb = BerthClamp.build(p.form, p.kitRng, reach / p.s, p.base.kitUnitM)
            local cb = HullBuilder()
            merge(cb, mb, frameOf({ 0, 0, 0 }, hinge, side, dir, p.s))
            local far = 0
            for _, v in ipairs(cb.vertices) do far = math.max(far, v[1] * v[1] + v[2] * v[2] + v[3] * v[3]) end
            local mesh = cb:finish(math.sqrt(far), true, 30, { x = 0, y = 0, z = 0 })
            base.kit.parts[#base.kit.parts + 1] = { mesh = mesh,
                pivot = { x = anchor[1], y = anchor[2], z = anchor[3] },
                axis = { x = hinge[1], y = hinge[2], z = hinge[3] },
                    info = { kind = "clamp", rate = 0, open = CLAMP_OPEN, berth = i } }
            b.clamp = #base.kit.parts
        end
    end
end

---The weapon sockets on the modules, each on the kit's surface under its slot and facing as the deck
---there does, in a station hull's shape (`structuralSockets`). A slot with no deck under it, or a deck
---turned more than `SOCKET_TILT` from the slot, or one its turret's mount would not stand on, has none
---(`fallbacks.socketsDropped`). Each stands alone: a slot has no mirrored twin, so no socket is half a pair.
function AsteroidBaseGenerator:sockets(p)
    local base = p.base
    local Weapon = Enums.Weapon
    local kitRays = base.kit.mesh and trimeshOf(base.kit.mesh)
    for i, slot in ipairs(p.slots) do
        pause()
        local at, n = slot.at, slot.normal
        if kitRays then
            local lift = slot.radius
            local function deck(o)
                local t = cast(kitRays, madd(o, n, lift), mul(n, -1), lift * 2)
                return t and madd(o, n, lift - t)
            end
            at = deck(at)
            if at then
                -- The deck's facing, from two more points on it a little way off, on whichever sides of
                -- the socket the deck goes on; none measured (a socket on a rail's edge), no socket.
                local u, v = across(n)
                local e = lift * 0.1
                local around = { deck(madd(at, u, e)), deck(madd(at, v, e)), deck(madd(at, u, -e)),
                    deck(madd(at, v, -e)) }
                local m
                for k = 1, 4 do
                    local a, b = around[k], around[k % 4 + 1]
                    if a and b and not m then m = norm(cross(sub(a, at), sub(b, at))) end
                end
                if m and dot(m, n) < 0 then m = mul(m, -1) end
                if m and dot(m, n) >= SOCKET_TILT then n = m else at = nil end
            end
        end
        if not at then
            base.fallbacks.socketsDropped = base.fallbacks.socketsDropped + 1
            goto next_slot
        end
        local mount = slot.mount or {}
        local id = "base_" .. i
        base.sockets[#base.sockets + 1] = {
            socketId = id,
            zone = Weapon.MountZone.Mid, side = Weapon.MountSide.Starboard, surfaceBand = Weapon.MountSurfaceBand.Top,
            mountSizeClass = Weapon.MountSizeClass[mount.size or "M"] or Weapon.MountSizeClass.M,
            mountRole = Weapon.MountRole[mount.role or "Line"] or Weapon.MountRole.Line,
            localPosition = Position(at[1], at[2], at[3]), surfaceNormal = Vec3f(n[1], n[2], n[3]),
            footprintRadius = slot.radius, forwardClearance = slot.radius * 4, clearanceHeight = slot.radius * 0.5,
        }
        ::next_slot::
    end
    -- Each socket checked as its turret's mount will be (`HullMountDiscovery`): one that would not stand
    -- would leave the whole base unarmed.
    if kitRays and #base.sockets > 0 then
        local stands = HullMountDiscovery:socketsStand(base.kit.mesh, base.sockets, SOCKET_FACING, SOCKET_TOLERANCE)
        local kept = {}
        for i, socket in ipairs(base.sockets) do
            if stands[i] then
                kept[#kept + 1] = socket
            else
                base.fallbacks.socketsDropped = base.fallbacks.socketsDropped + 1
            end
        end
        base.sockets = kept
    end
end

---The base's rock by level of detail, finest first (`AsteroidMeshPool.meshAt`), made once per rock
---while a base uses it; its `RAY_LOD` level is the mesh placement cast on.
---@param base AsteroidBase
---@return Mesh[]
function AsteroidBaseGenerator:hostLods(base)
    local made = base.host and base.host.made
    if not made then return {} end
    if not made.lods then
        local lods = {}
        for i = 1, #meshPool().getLodRanges() do
            lods[i] = i == self.RAY_LOD and made.rayMesh or meshPool().meshAt(made.lodMesh, i)
        end
        made.lods = lods
    end
    return made.lods
end

---A station generation's hull material grimed by `grime` (0..1): its paint and accent darker, fewer of
---its windows lit, weathered at least as much; the generation itself when there is nothing to grime.
local function grimed(generation, grime)
    if not (generation and generation.material) or not grime or grime <= 0 then return generation end
    local g = {}
    for k, v in pairs(generation) do g[k] = v end
    local material = {}
    for k, v in pairs(generation.material) do material[k] = { v[1], v[2], v[3], v[4] } end
    local dim = 1 - grime
    for _, key in ipairs({ "hullColor", "accentColor" }) do
        local c = material[key]
        if c then c[1], c[2], c[3] = c[1] * dim, c[2] * dim, c[3] * dim end
    end
    if material.windows then material.windows[2] = material.windows[2] * dim end
    if material.features then material.features[3] = math.max(material.features[3], grime) end
    g.material = material
    return g
end

---The meshes a base is drawn with: its rock at `lod` (the finest by default) in the asteroid material
---and its ore, its kit in its style's hull material grimed as its look has it (occlusion and albedo set
---once), and its moving parts' meshes, each with its part; and the wear its kit is drawn with
---(`HullMaterials.setWear` on the entity that draws it). In a task, it yields between its meshes.
---@param base AsteroidBase
---@param lod integer|nil
---@return table { host = MeshWithMaterial, kit = MeshWithMaterial|nil, parts = { {mesh, material, part} },
---wear = {age, upkeep}|nil }
function AsteroidBaseGenerator:meshes(base, lod)
    local Materials = require("Shared.Registries.Materials")
    local AsteroidOre = require("Modules.CelestialObjects.Systems.AsteroidOre")
    local HullMaterials = require("Shared.Helpers.HullMaterials")
    local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
    local out = { parts = {}, wear = base.look and base.look.wear }
    local host = base.host
    if not host then return out end
    local rock = Materials.AsteroidProc:instance()
    AsteroidProcMesh.writeSurface(rock:params(), host.spec)
    local ore, richness = AsteroidOre.forComposition(host.seed, host.spec.composition)
    AsteroidOre.writeMaterial(rock, ore, richness, AsteroidOre.veinsFor(host.spec, host.xform))
    rock:commit()
    pause()
    out.host = { mesh = self:hostLods(base)[lod or 1], material = rock }
    local kit = base.kit
    if kit and kit.mesh then
        if not kit.prepared then
            -- Occlusion over about a module's girth: a longer reach would darken a module by its neighbours.
            local reach = base.kitUnitM / base.hostRadiusM * 1.5
            -- A grimed kit is darker all over, its paint and its bare metal.
            local albedo = 0.15 * (1 - 0.85 * (base.look and base.look.grime or 0))
            for _, mesh in ipairs({ kit.mesh, kit.shape }) do
                GenUtil.ComputeAO(mesh, reach)
                HullMaterials.scaleAlbedo(mesh, albedo)
                pause()
            end
            for _, part in ipairs(kit.parts) do
                GenUtil.ComputeAO(part.mesh, reach)
                HullMaterials.scaleAlbedo(part.mesh, albedo)
                pause()
            end
            kit.prepared = true
        end
        local material = HullMaterials.of(base.seed, grimed(kit.generation, base.look and base.look.grime))
            or Materials.Metal:instance()
        out.kit = { mesh = kit.mesh, material = material }
        out.shape = kit.shape
        for _, part in ipairs(kit.parts) do out.parts[#out.parts + 1] = { mesh = part.mesh, material = material,
            part = part } end
    end
    return out
end

return AsteroidBaseGenerator()
