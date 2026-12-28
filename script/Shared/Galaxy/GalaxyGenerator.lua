local GalaxyGraph = require("Shared.Galaxy.GalaxyGraph")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local GalaxyField = require("Shared.Galaxy.GalaxyField")
local GalaxyLinks = require("Shared.Galaxy.GalaxyLinks")
local GalaxyClusters = require("Shared.Galaxy.GalaxyClusters")
local GalaxyNebulae = require("Shared.Galaxy.GalaxyNebulae")
local BlueNoise = require("Shared.Galaxy.Geometry.BlueNoise")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")

-- Generates a galaxy (`GalaxyGraph`) from a galaxy ruleset (one with a `galaxy` section, see
-- `Config/Gen/Rulesets/Galaxy`) and a seed, in stages that each draw from their own seed:
--
--   placement  `count` systems by blue noise against the density field of the drawn `shape`:
--              Poisson-disc candidates thinned by void and cluster (`placement` rules)
--   links      Delaunay, spanning tree, links up to each system's wanted count (`GalaxyLinks`)
--   clusters   the spanning tree split into groups (`GalaxyClusters`), then the stable wormholes, then the
--              cluster graph
--   fields     habitability, danger and resources by kind, sampled at each system
--   systems    each system's ruleset, drawn by `systems.ruleset` with what is known of the system in
--              the context (density, galacticRadius, region, habitability, danger, cluster size)
--   names      cluster and system names, a naming culture per cluster
--   nebulae    galaxy-scale clouds, mostly in the gaps between clusters (`GalaxyNebulae`)
--
-- Deterministic from the seed. Plain Lua (no entities), so it can run on a worker.
-- Design: doc/script/galaxy.md

local GalaxyGenerator = {}

local ruleValue = RuleEvaluator.evaluateOr

-- The thinnest a 3D galaxy is, as a share of its radius.
local MIN_THICKNESS = 0.02

-- The share of `count` that can go unplaced before it is an error rather than a warning.
local PLACED_TOLERANCE = 0.9

---Names the clusters and systems: each cluster's people name things their own way, in a branch of the galaxy's tongue
---or in one of their own (`NameCulture`), so a cluster's systems sound alike and another's do not. No name is given
---twice in the galaxy, nor, while others are to be had, one that differs from another's by its vowels alone, or one
---easily taken for another of its cluster (`Alike`). Each system has some names ready for its worlds
---(`BodyNames.own`), kept with it, so that a newer generator does not rename them.
---@param graph GalaxyGraph
---@param rng RNG
local function nameAll(graph, rng)
    local NameCulture = require("Shared.History.NameCulture")
    local Alike = require("Shared.Names.Alike")
    local rules = require("Config.Gen.Rulesets.Names.StandardNames")
    local galaxy = NameCulture(rng)
    local used, sounds = {}, {}
    local function soundOf(name) return (name:lower():gsub("[aeiouy]+", "a"):gsub("(%a)%1", "%1")) end
    local neighbours = {}
    local function isNear(name) return used[name] or sounds[soundOf(name)] or Alike.any(name, neighbours) end
    local function isTaken(name) return used[name] end
    local function fresh(culture)
        local name = culture:systemName(rng, isNear) or culture:systemName(rng, isTaken)
            or culture:placeName(rng) .. " " .. (#graph.systems + #graph.clusters)
        used[name], sounds[soundOf(name)] = true, true
        neighbours[#neighbours + 1] = name
        return name
    end
    for _, c in ipairs(graph.clusters) do
        local culture = NameCulture(rng, rng:getUniform() < rules.clusterKin and galaxy or nil)
        neighbours = {}
        c.name = fresh(culture)
        for _, id in ipairs(c.systems) do graph.systems[id].name = fresh(culture) end
        for _, id in ipairs(c.systems) do
            local worlds = {}
            for i = 1, rules.worldNames do
                worlds[i] = culture:placeName(rng)
                for _ = 1, 8 do
                    if not used[worlds[i]] then break end
                    worlds[i] = culture:placeName(rng)
                end
                used[worlds[i]] = true
            end
            graph.systems[id].worlds = worlds
        end
    end
end

---Samples the ruleset's fields at every system: `habitability`, `danger` and each kind of
---`resources`, each scaled so the system with the most has 1 (unless the field says `normalize =
---false`).
---@param graph GalaxyGraph
---@param fields table The ruleset's `galaxy.fields`
---@param rng RNG
---@param context GenerationContext
local function sampleFields(graph, fields, rng, context)
    local R = graph.radius
    local function sampleInto(def, set)
        if not def then return end
        local field = GalaxyField(def.terms or def, rng,
            { dims = graph.dims, context = context, thickness = graph.thickness })
        local values, top = {}, 0
        for i, s in ipairs(graph.systems) do
            values[i] = field:sample(s.x / R, s.y / R, s.z / R, s.density)
            if values[i] > top then top = values[i] end
        end
        local normalize = def.normalize ~= false and top > 0
        for i, s in ipairs(graph.systems) do
            local v = normalize and values[i] / top or values[i]
            set(s, math.min(1, v))
        end
    end
    sampleInto(fields.habitability, function(s, v) s.habitability = v end)
    sampleInto(fields.danger, function(s, v) s.danger = v end)
    -- Resource kinds in name order, so the draws don't depend on table order.
    local kinds = {}
    for kind in pairs(fields.resources or {}) do kinds[#kinds + 1] = kind end
    table.sort(kinds)
    for _, kind in ipairs(kinds) do
        sampleInto(fields.resources[kind], function(s, v) s.resources[kind] = v end)
    end
end

---The system a game starts in: the most habitable system with at least two links.
---@param graph GalaxyGraph
---@return integer
local function pickStart(graph)
    local best, bestScore = 1, -1
    for _, s in ipairs(graph.systems) do
        local score = s.habitability * (1 - s.danger * 0.5) + (#s.links >= 2 and 1 or 0)
        if score > bestScore then best, bestScore = s.id, score end
    end
    return best
end

---The density field systems are placed by: the ruleset's terms for `shape`, their rules drawn from `rng`.
---@return GalaxyField
local function densityOf(ruleset, shape, rng, context, dims, thickness)
    local terms = ruleset.galaxy.shapes and ruleset.galaxy.shapes[shape]
    if not terms then
        Log.Warn("GalaxyGenerator: no shape '%s' in ruleset '%s'; using a plain disc", tostring(shape), ruleset.name)
        terms = { { kind = "Disc", weight = 1 } }
    end
    return GalaxyField(terms, rng, { dims = dims, context = context, thickness = thickness })
end

-- The stages, in the order their seeds are drawn from the galaxy's.
local STAGES = { "layout", "placement", "links", "clusters", "stable", "fields", "systems", "names", "nebulae" }

---Each stage's seed, drawn up front: a stage drawing more or less leaves the others as they were.
---@param seed integer The galaxy's
---@return table<string, integer>
local function stageSeeds(seed)
    local master, seeds = RNG.Create(seed), {}
    for _, stage in ipairs(STAGES) do seeds[stage] = master:get31() end
    return seeds
end

-- How far a system's density may lie from the one kept with it (0..1, the mean of all) for the field to be its
-- galaxy's.
local SAME_DENSITY = 0.03

---The density field a galaxy's systems were placed by, made again from its seed and its ruleset; nil when it
---is not theirs any more (the ruleset's shapes have changed since the galaxy was generated).
---@param graph GalaxyGraph
---@return GalaxyField|nil
function GalaxyGenerator.densityOf(graph)
    local ruleset = require("Config.Gen.Rulesets").Galaxies[graph.ruleset]
    if not ruleset or not ruleset.galaxy or graph.radius <= 0 then return nil end
    local context = GenerationContext()
    context:set("systemCount", #graph.systems)
    context:set("dimensions", graph.dims)
    context:set("shape", graph.shape)
    context:set("galaxyRadius", graph.radius)
    local rng = RNG.Create(stageSeeds(graph.seed).placement)
    local field = densityOf(ruleset, graph.shape, rng, context, graph.dims, graph.thickness)
    local values, peak, off = {}, 0, 0
    for i, s in ipairs(graph.systems) do
        values[i] = field:sample(s.x / graph.radius, s.y / graph.radius, s.z / graph.radius)
        peak = math.max(peak, values[i])
    end
    if peak <= 0 then return nil end
    for i, s in ipairs(graph.systems) do off = off + math.abs(values[i] / peak - s.density) end
    return off / #graph.systems <= SAME_DENSITY and field or nil
end

---Inside a `FrameScheduler` task it yields between stages when the frame's budget is spent.
---@param ruleset Ruleset A ruleset with a `galaxy` section
---@param seed integer
---@return GalaxyGraph
function GalaxyGenerator.generate(ruleset, seed)
    local g = ruleset.galaxy
    assert(g, "GalaxyGenerator: the ruleset has no galaxy section")
    local total = TimeStamp.Now()
    local seeds = stageSeeds(seed)
    local context = GenerationContext()

    -- Layout: how many, flat or with height, what shape, how thick (by shape), how big.
    local rng = RNG.Create(seeds.layout)
    local count = math.max(1, math.floor(ruleValue(rng, g.count, context, "galaxy.count", 100)))
    context:set("systemCount", count)
    local dims = ruleValue(rng, g.dimensions, context, "galaxy.dimensions", 2) == 3 and 3 or 2
    context:set("dimensions", dims)
    local spacing = ruleValue(rng, g.spacing, context, "galaxy.spacing", 6)
    local shape = ruleValue(rng, g.shape, context, "galaxy.shape", "Disc")
    context:set("shape", shape)
    -- Not below `MIN_THICKNESS`: a flatter slab holds too few separated points to place `count`.
    local thickness = dims == 3
        and math.max(MIN_THICKNESS, ruleValue(rng, g.thickness, context, "galaxy.thickness", 0.15)) or 0
    -- The radius that gives about `spacing` light years between neighbours: the galaxy's area (its
    -- volume in 3D) over the count, with room for the density's uneven spread.
    local radius = ruleValue(rng, g.radius, context, "galaxy.radius", nil)
    if not radius then
        if dims == 3 then
            radius = (count * spacing ^ 3 / (2 * math.pi * thickness)) ^ (1 / 3) * 1.2
        else
            radius = spacing * math.sqrt(count / math.pi) * 1.4
        end
    end
    context:set("galaxyRadius", radius)

    local graph = GalaxyGraph({ seed = seed, ruleset = ruleset.name, shape = shape, dims = dims, radius = radius,
        thickness = thickness })
    local stats = graph.stats

    -- Placement.
    local t = TimeStamp.Now()
    rng = RNG.Create(seeds.placement)
    local density = densityOf(ruleset, shape, rng, context, dims, thickness)
    local xs, ys, zs, ds
    if count == 1 then
        xs, ys, zs, ds = { 0 }, { 0 }, { 0 }, { 1 }
    else
        local placement = g.placement or {}
        xs, ys, zs, ds, stats.candidates = BlueNoise.sample({
            -- Placed a way beyond the thickness, so the field's falloff shapes the edge, not the cut.
            count = count, field = density, radius = 1, height = thickness * 1.6, rng = rng,
            candidates = ruleValue(rng, placement.candidates, context, "galaxy.placement.candidates", 5),
            sigma = ruleValue(rng, placement.sigma, context, "galaxy.placement.sigma", 1.9),
            densityWeight = ruleValue(rng, placement.densityWeight, context, "galaxy.placement.densityWeight", 1),
            cutoff = ruleValue(rng, placement.cutoff, context, "galaxy.placement.cutoff", 0.05),
        })
    end
    local peak = 0
    for i = 1, #ds do peak = math.max(peak, ds[i]) end
    for i = 1, #xs do
        local r = math.sqrt(xs[i] ^ 2 + ys[i] ^ 2)
        local d = peak > 0 and ds[i] / peak or 1
        graph.systems[i] = {
            id = i, x = xs[i] * radius, y = ys[i] * radius, z = zs[i] * radius, links = {}, cluster = 1,
            density = d, galacticRadius = r,
            region = (d < (g.haloDensity or 0.08)) and "Halo" or (density:region(xs[i], ys[i], zs[i]) or "Halo"),
            habitability = 0, danger = 0, resources = {}, ruleset = "", seed = 0,
        }
    end
    if #xs < count then
        local log = #xs < count * PLACED_TOLERANCE and Log.Error or Log.Warn
        log("GalaxyGenerator: placed %d of %d systems", #xs, count)
    end
    stats.placementS = t:getElapsed()
    FrameScheduler:checkpoint()

    -- Links.
    t = TimeStamp.Now()
    GalaxyLinks.build(graph, g.links or {}, RNG.Create(seeds.links), context)
    stats.linksS = t:getElapsed()
    FrameScheduler:checkpoint()

    -- Clusters, stable wormholes, the cluster graph.
    t = TimeStamp.Now()
    GalaxyClusters.build(graph, g.clusters or {}, RNG.Create(seeds.clusters), context)
    GalaxyLinks.addStable(graph, g.links or {}, RNG.Create(seeds.stable), context)
    GalaxyClusters.connect(graph)
    stats.clustersS = t:getElapsed()
    FrameScheduler:checkpoint()

    -- Fields.
    t = TimeStamp.Now()
    sampleFields(graph, g.fields or {}, RNG.Create(seeds.fields), context)
    stats.fieldsS = t:getElapsed()
    FrameScheduler:checkpoint()

    -- Each system's ruleset and seed, and where a game starts.
    t = TimeStamp.Now()
    rng = RNG.Create(seeds.systems)
    local systemRules = g.systems or {}
    for _, s in ipairs(graph.systems) do
        GalaxyGenerator.describe(context, graph, s)
        s.ruleset = ruleValue(rng, systemRules.ruleset, context, "galaxy.systems.ruleset", "StandardSolarSystem")
        s.seed = rng:get31()
        GalaxyGenerator.primaryStar(graph, s)
    end
    graph.start = pickStart(graph)
    nameAll(graph, RNG.Create(seeds.names))
    GalaxyNebulae.build(graph, g.nebulae, RNG.Create(seeds.nebulae), context)
    stats.systemsS = t:getElapsed()

    stats.totalS = total:getElapsed()
    return graph
end


---A system's age and its first star's type and temperature (`StarLook.primary`: by its ruleset, from
---its seed, as the system is then built), kept as `s.star`: what the map shows of it before it is built.
---@param graph GalaxyGraph
---@param s GalaxySystem
---@return { age: number, type: string, temperature: number }|nil
function GalaxyGenerator.primaryStar(graph, s)
    if s.star then return s.star end
    local ruleset = require("Config.Gen.Rulesets")[s.ruleset]
    if not ruleset then return nil end
    local context = GenerationContext()
    GalaxyGenerator.describe(context, graph, s)
    s.star = require("Modules.CelestialObjects.StarLook").primary(ruleset, s.seed, context)
    return s.star
end

---Puts what is known of a system into the context, for rules that depend on it.
---@param context GenerationContext
---@param graph GalaxyGraph
---@param s GalaxySystem
function GalaxyGenerator.describe(context, graph, s)
    context:set("density", s.density)
    context:set("galacticRadius", s.galacticRadius)
    context:set("region", s.region)
    context:set("habitability", s.habitability)
    context:set("danger", s.danger)
    context:set("linkCount", #s.links)
    local cluster = graph.clusters[s.cluster]
    context:set("clusterSize", cluster and #cluster.systems or 1)
    for kind, v in pairs(s.resources) do context:set("resource" .. kind, v) end
end


return GalaxyGenerator
