-- An asteroid base (doc/script/asteroid-bases.md): a large rock with a cut dug into it, one works filling the cut in
-- a faction's style, a way in at its floor to a tunnel and a cave, and berths in the cave and in the cut. What a base
-- type is built of comes from `Rulesets.Bases.Standard`, drawn by `RuleEvaluator`.
-- Built from (seed, type, style, kind) alone, on one random stream per stage:
--   host       the rock's archetype and size (`AsteroidProcMesh.roll` and `generate`, a large rock);
--   carve      its cut's and its cave's parameters (`carve`; without room for a tunnel, the cut alone);
--   kit        how large a kit unit is, the guns' mounts, what the works are built of (`BaseModules:works`);
--   placement  how the cut is laid out (`AsteroidBaseLayout`), rays on the rock's 64^3 trimesh (`HullRays`);
--   look       its way in, lamps, roughness and wear (the type's `look`), and the way in's shape.
-- Every stage falls back rather than failing: a rock that cannot be made is a plain chunk, a cave without room for
-- berths has them over the cut's floor; the fallbacks taken are counted in the result.
-- Lengths are in the rock mesh's units (its radius `Config.gen.asteroids.radius`); a base is drawn at
-- the scale of its rock's radius, as a rock is.

local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local Geometry = require("Modules.Constructs.Managers.Generators.AsteroidBaseGeometry")
local AsteroidBaseLayout = require("Modules.Constructs.Managers.Generators.AsteroidBaseLayout")
local AsteroidBaseHulls = require("Modules.Constructs.Managers.Generators.AsteroidBaseHulls")
local AsteroidBaseMeshes = require("Modules.Constructs.Managers.Generators.AsteroidBaseMeshes")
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

-- The rock's level its works are laid out on and its paths tested against (64^3).
AsteroidBaseGenerator.RAY_LOD = 2
-- The stages' random streams, by number (`streamOf`).
local HOST, CARVE, KIT, PLACE, LOOK, OUTSIDE, HULLS = 1, 2, 3, 4, 5, 6, 7
-- The least cosine between a slot's facing and the deck its socket stands on: a turret on a deck turned
-- further than this would sit askew.
local SOCKET_TILT = 0.5
-- The gun towers built over a base's fewest guns, each armed only when another drops out.
local SPARE_GUNS = 1
-- How a socket is held to its deck, as a station's hardpoints are (`ArmamentRecipes.Station`'s
-- `minNormalDot` and `socketTolerance`): a socket that would fail there is none.
local SOCKET_FACING, SOCKET_TOLERANCE = 0.35, 0.003
-- The way in's section, across and along, in its radius.
local WAY_ACROSS, WAY_ALONG = 0.09, 0.15
-- How long a berth's path out runs past its last point: well clear of the rock.
local OPEN_REACH = 1.2
-- How far out along its way out a berth's gate stands (rock units): where its path leaves the straight
-- line in from open space, the last point that line and the path share.
local GATE = 0.35
-- The curve a ship glides along is checked at most this far apart (in the throat's radius), and with how
-- much room to spare round a ship (a share of its radius), round a docked ship and between berths.
local CHECK_STEP, ROOM, SPACING = 0.25, 0.08, 0.15
-- A clamp (`BerthClamp`): how far it swings open from the ship (radians), and how near a ship its pad
-- stops (a share of the berth's ship radius).
local CLAMP_OPEN, CLAMP_REACH = math.rad(65), 0.85
-- The least floor there is beside the way in, in kit units: in a narrower cut the unit is smaller, down to this share
-- of it.
local LEAST_BESIDE, LEAST_KIT = 1.6, 0.7

local function streamOf(seed, stage) return RNG.Create(seed * 8 + stage) end

local add, sub, mul, dot, cross = Geometry.add, Geometry.sub, Geometry.mul, Geometry.dot, Geometry.cross
local len, norm, madd, across, rotate = Geometry.len, Geometry.norm, Geometry.madd, Geometry.across, Geometry.rotate
local segmentDistance, cast, blocked = Geometry.segmentDistance, Geometry.cast, Geometry.blocked
local clearSphere, roomAt, frameOf = Geometry.clearSphere, Geometry.roomAt, Geometry.frameOf
local merge, SPHERE = Geometry.merge, Geometry.SPHERE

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

---The rock: its archetype with the cut and the cave; a chunk with them should that fail; a plain chunk last. In a
---task, it yields between the steps of the rock's levels.
local function hostOf(seed, archetype, carve, fallbacks)
    local tries = {
        { { sizeClass = "large", archetype = archetype, carve = carve } },
        { { sizeClass = "large", archetype = "chunk", carve = carve }, "chunk" },
        { { sizeClass = "large", archetype = "chunk" }, "plain" },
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
---@field outer boolean Outside the cave, over a pad in the cut
---@field anchor number[]|nil The wall its lights stand on, or its pad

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
---@field cave table The cave frame (`AsteroidProcMesh.caveFrame`; mode none on a plain rock) and its way in's
---`frame` {centre, axis, radius, throat}
---@field front table {axis, mouth}: the way the base faces (out of its cut, or a plain rock's front)
---@field modules table[] The works on each lot of the cut: {kind (its zone), base, up, e1 (along the wall), e2 (in from
---it), hx, hy, height, centre, radius}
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
    local fallbacks = { berthsShort = 0, outerShort = 0, socketsDropped = 0 }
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

    -- What it has outside its cut, on a stream of its own; the cut of a base that has something is smaller.
    base.outside = opts.outside or rules.outside and draw(streamOf(seed, OUTSIDE), rules.outside, "outside") or "pit"
    local cutRules = base.outside ~= "pit" and rules.cutBeside or rules.cut

    -- The cave's parameters and the cut's, by name in a set order (the stream's draws must not follow a table's).
    local carve = { cut = {} }
    for _, key in ipairs({ "capsules", "bend", "chamberR" }) do
        carve[key] = draw(carveRng, rules.cave[key], key)
    end
    for _, key in ipairs({ "long", "wide", "round", "deep", "gate", "tunnel", "benches", "benchHigh", "benchWide",
        "noise" }) do
        carve.cut[key] = draw(carveRng, cutRules[key] or rules.cut[key], key)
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

---Everything past the rock (`generate`): its works, berths and sockets, filled into `base`, which holds what is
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
    -- In a narrow cut everything is smaller, so its works still find room round the way in.
    local cut = cave.cut
    if cut then
        local k = math.max(math.min(AsteroidBaseLayout.kitFor(cut, cave.radius, LEAST_BESIDE) / s, 1), LEAST_KIT)
        base.kitUnitM, s = base.kitUnitM * k, s * k
    end

    -- What is built, and its shape alone beside it (its far level, and what it collides as).
    local builder, shape = HullBuilder(), HullBuilder()
    builder.mountForm, shape.mountForm = form, form
    local placer = {
        base = base, rules = rules, draw = draw, rng = placeRng, kitRng = kitRng, rays = trimeshOf(rock), s = s,
        form = form, builder = builder, shape = shape, cave = cave, slots = {},
    }
    placer.lookRng = streamOf(base.seed, LOOK)
    placer.look = self:lookOf(rules.look, draw, placer.lookRng)
    base.look = placer.look
    self:front(placer)
    base.front = { axis = placer.axis, mouth = placer.mouth }
    pause()

    local innerCount = draw(placeRng, rules.berths, "berths")
    local outerCount = draw(placeRng, rules.outerBerths, "outerBerths")
    -- The largest ship a berth in the cave takes, and one outside it, in rock units.
    placer.mPerUnit = base.hostRadiusM / Config.gen.asteroids.radius
    placer.caveCap = draw(placeRng, rules.caveShipRadiusM, "caveShipRadiusM") / placer.mPerUnit
    placer.outerCap = draw(placeRng, rules.outerShipRadiusM, "outerShipRadiusM") / placer.mPerUnit
    if cave.cut then self:works(placer, outerCount) end
    pause()
    AsteroidBaseHulls.build(self, placer, streamOf(base.seed, HULLS))
    pause()

    local lightsFrom, shapeFrom = #builder.vertices, #shape.vertices
    -- The berths in its cave; without one, over the cut's floor; on a plain rock, one before its front.
    if cave.mode == "tunnel" then
        self:innerBerths(placer, innerCount)
    elseif placer.layout then
        self:yardBerths(placer, innerCount)
    else
        self:surfaceBerth(placer)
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
    base.fallbacks.berthsDropped = 0
    self:fitBerths(placer)
    if #base.berths == 0 and placer.layout then
        -- No ship gets through to its cave: they lie over its cut's floor.
        self:yardBerths(placer, 1)
        self:fitBerths(placer)
    end
    -- A ship takes the first of the ports that fit it equally well: one in the shelter of the cave.
    local cave, outside = {}, {}
    for _, b in ipairs(base.berths) do
        local list = b.outer and outside or cave
        list[#list + 1] = b
    end
    for _, b in ipairs(outside) do cave[#cave + 1] = b end
    base.berths = cave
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

---The way the base faces: out of its cut, or on a plain rock a way drawn, and the point on the rock there.
function AsteroidBaseGenerator:front(p)
    local cave = p.cave
    if cave.cut then
        p.axis, p.mouth = norm(cave.axis), cave.mouth
        return
    end
    local d = p.rng:getDir3()
    p.axis = norm({ d.x, d.y, d.z })
    local t = cast(p.rays, mul(p.axis, 3), mul(p.axis, -1), 3)
    p.mouth = t and madd(mul(p.axis, 3), p.axis, -t) or p.axis
end

---What fills the cut: laid out (`AsteroidBaseLayout`), its works built (`BaseModules:works`), the way in set in its
---floor, a berth over each of its pads.
function AsteroidBaseGenerator:works(p, outerCount)
    local base, cave, rules, look, s = p.base, p.cave, p.rules, p.look, p.s
    local layout = AsteroidBaseLayout(cave.cut, cave.radius, p.rays, s, p.rng, rules.works,
        { bays = outerCount, ship = p.outerCap }, p.draw)
    p.layout = layout
    pause()
    local spec, unitM = layout.spec, base.kitUnitM
    p.leastGuns = p.draw(p.kitRng, rules.minSockets, "minSockets")
    spec.guns = p.leastGuns + SPARE_GUNS
    local slots
    self:both(p, layout.frame, p.kitRng:get31(), function(builder, rng, coarse)
        local made = BaseModules:works(builder, rng, p.form, look, unitM, spec, coarse)
        slots = slots or made
    end)
    for i, slot in ipairs(slots) do
        p.slots[i] = { at = layout.frame.point(slot.at), normal = norm(layout.frame.dir(slot.normal)),
            radius = slot.radius * s, mount = p.draw(p.kitRng, rules.mount, "mount"), spare = i > p.leastGuns }
    end

    -- The way in: a collar in the floor, its door shut where there is no cave behind it.
    local gate, e1, e2 = layout.gate, cave.cut.e1, cave.cut.e2
    local centre = layout.frame.point({ gate.x, 0, gate.z })
    self:both(p, frameOf(centre, e1, e2, p.axis, s), p.lookRng:get31(), function(builder, rng, coarse)
        BaseModules:entrance(builder, rng, p.form, look, unitM, { r = gate.r, tr = gate.r * WAY_ACROSS,
            th = gate.r * WAY_ALONG, lamps = look.lamps, shut = cave.mode ~= "tunnel" }, coarse)
    end)
    base.cave.frame = { centre = centre, axis = p.axis, radius = gate.r * s, throat = cave.radius }
    p.throat, p.frameCentre = cave.radius, centre

    for _, b in ipairs(layout.berths) do
        base.berths[#base.berths + 1] = { at = b.at, out = p.axis, path = { b.at, madd(b.at, p.axis, OPEN_REACH) },
            clear = p.outerCap, outer = true, anchor = b.pad }
    end
    base.fallbacks.outerShort = base.fallbacks.outerShort + outerCount - #layout.berths
    base.modules = layout:lots()
end

---The base's look from its type's `look` rules, drawn on its own stream in a set order: its way in (a
---`Hulls/Bases/Entrances` name), its lamps' pattern and count, its guides' and berth lights' patterns
---(`HullBuilder.Light`), how rough it is (0..1), its hull's wear {age, upkeep} and how grimed (0..1).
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
    return look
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

---The berths in a cave, round its chamber: each clear round it for the largest ship a cave takes, apart from the
---berths before it, with a way out (`via`: the chamber's middle, the tunnel and its mouth, to its gate outside) that
---meets no rock. Lights on the wall nearest each, and guides along the tunnel's walls.
function AsteroidBaseGenerator:innerBerths(p, count)
    local cave, rays, base = p.cave, p.rays, p.base
    local throat = p.throat or cave.radius
    local path = cave.path
    local ch = cave.chamber
    local clear = p.caveCap
    -- The way in shared by every berth in the cave: from the gate out on the mouth's axis through the
    -- door in the cut's floor, down the tunnel to the chamber's middle.
    local door = p.frameCentre
    local gate = madd(door, p.axis, GATE + cave.cut.down)
    local via = { gate, door }
    for i = 2, #path do via[#via + 1] = path[i] end
    local candidates = {}
    for _, share in ipairs(CHAMBER_SHARES) do
        for _, d in ipairs(CHAMBER_DIRS) do
            local local3 = { d[1] * ch.radii[1] * share, d[2] * ch.radii[2] * share, d[3] * ch.radii[3] * share }
            candidates[#candidates + 1] = add(ch.centre, rotate(ch.rotation, local3))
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
    self:tunnelLights(p)
end

---The berths of a cut without a cave: over its floor along its middle, each held from below, its way straight out.
function AsteroidBaseGenerator:yardBerths(p, count)
    local base, clear = p.base, p.caveCap
    for _, at in ipairs(p.layout:yard(clear, count)) do
        base.berths[#base.berths + 1] = { at = at.at, out = p.axis, path = { at.at, madd(at.at, p.axis, OPEN_REACH) },
            clear = clear, outer = false, anchor = at.pad }
        count = count - 1
        pause()
    end
    base.fallbacks.berthsShort = base.fallbacks.berthsShort + count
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

---A plain rock's berth: before its front, clear of it.
function AsteroidBaseGenerator:surfaceBerth(p)
    local clear = 0.06
    local at = madd(p.mouth, p.axis, clear * 3)
    p.base.fallbacks.outerShort = p.base.fallbacks.outerShort + 1
    p.base.berths[1] = { at = at, out = p.axis, path = { at, madd(at, p.axis, OPEN_REACH) }, clear = clear,
        outer = true }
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
    local function clearOf(body, q, r) return roomAt({ body }, q, r) end
    local kept = {}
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
            if not room(curve.pts[i], r) then
                ok = false
                base.fallbacks.glideMet = string.format("%s, %.2f of its way in",
                    clearOf(p.rays, curve.pts[i], r) and "kit" or "rock",
                    (i - curve.knots[2]) / math.max(#curve.pts - curve.knots[2], 1))
                break
            end
        end
        -- The line out: until it is past the rock and the kit by the ship's radius.
        local t = 0
        while ok do
            local q = madd(gate, out, t)
            if len(q) > base.radius + r then break end
            if not room(q, r) then
                ok = false
                base.fallbacks.glideMet = "something outside its gate"
            end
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

---Each berth's clamp: an arm hinged on the wall its lights stand on (a berth over the floor: its pad),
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

---The weapon sockets on the works, each on the kit's surface under its slot and facing as the deck
---there does, in a station hull's shape (`structuralSockets`). A slot with no deck under it, or a deck
---turned more than `SOCKET_TILT` from the slot, or one its turret's mount would not stand on, has none
---(`fallbacks.socketsDropped`). Each stands alone: a slot has no mirrored twin, so no socket is half a pair.
function AsteroidBaseGenerator:sockets(p)
    local base = p.base
    local Weapon = Enums.Weapon
    local kitRays = base.kit.mesh and trimeshOf(base.kit.mesh)
    local spare = {}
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
        spare[id] = slot.spare
        base.sockets[#base.sockets + 1] = {
            socketId = id,
            zone = Weapon.MountZone.Mid, side = Weapon.MountSide.Starboard, surfaceBand = Weapon.MountSurfaceBand.Top,
            mountSizeClass = slot.sizeClass or Weapon.MountSizeClass[mount.size or "M"] or Weapon.MountSizeClass.M,
            mountRole = slot.role or Weapon.MountRole[mount.role or "Line"] or Weapon.MountRole.Line,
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
    for i = #base.sockets, 1, -1 do
        if spare[base.sockets[i].socketId] and #base.sockets > p.leastGuns then table.remove(base.sockets, i) end
    end
end

---The smallest pad a base's weapon sockets stand on, in the rock's units; nil without sockets.
---@param sockets table[] `base.sockets`
---@return number|nil
function AsteroidBaseGenerator.leastPad(sockets)
    local least
    for _, socket in ipairs(sockets) do least = math.min(least or math.huge, socket.footprintRadius) end
    return least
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

---The meshes a base is drawn with (`AsteroidBaseMeshes.of`), its rock at `lod` (the finest by default).
---@param base AsteroidBase
---@param lod integer|nil
---@return table
function AsteroidBaseGenerator:meshes(base, lod)
    return AsteroidBaseMeshes.of(base, self:hostLods(base)[lod or 1])
end

return AsteroidBaseGenerator()
