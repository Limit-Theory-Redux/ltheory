local Delaunay = require("Shared.Galaxy.Geometry.Delaunay")
local SpanningTree = require("Shared.Galaxy.Geometry.SpanningTree")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

-- The links between a galaxy's systems, from its ruleset's `galaxy.links` rules (Cornflakes's process):
--
-- 1. The Delaunay triangulation of the systems is the set of possible links (in 2D no link crosses
--    another; in 3D, from the tetrahedra).
-- 2. Its minimum spanning tree (Kruskal, by length) links everything.
-- 3. Each system draws how many links it wants (`degree`, 2..3 by default). The remaining possible
--    links are walked in `order` (longest first by default) and one is added when either end has
--    fewer than it wants, unless both ends lie on the convex hull (`skipHull`) or either end is a
--    leaf of the tree kept as a dead end (each with the chance `keepDeadEnds`). Links longer than
--    `maxLength` median tree links are skipped, when set.
-- 4. Wild links (`wild`, a count per 100 systems) join systems far apart, rare shortcuts. They are
--    added after the clusters, so that they can join different ones (`GalaxyLinks.addWild`).

local GalaxyLinks = {}

---A rule's value; `default` when the ruleset leaves the rule out.
local function ruleValue(rng, rule, context, label, default)
    if rule == nil then return default end
    local v = RuleEvaluator.evaluate(rng, rule, context, label)
    if v == nil then return default end
    return v
end

---Builds the tree and extra links into `graph` (its systems placed), and marks each system's `hull`.
---@param graph GalaxyGraph
---@param rules table The ruleset's `galaxy.links`
---@param rng RNG
---@param context GenerationContext
function GalaxyLinks.build(graph, rules, rng, context)
    local systems = graph.systems
    local n = #systems
    for _, s in ipairs(systems) do s.hull = n <= 3 end
    if n < 2 then return end
    local xs, ys, zs = {}, {}, {}
    for i, s in ipairs(systems) do xs[i], ys[i], zs[i] = s.x, s.y, s.z end

    -- 1. Possible links.
    local edges
    if n <= 3 then
        edges = { a = {}, b = {}, boundary = {}, count = 0, hull = {} }
        for a = 1, n do
            edges.hull[a] = true
            for b = a + 1, n do
                local i = edges.count + 1
                edges.a[i], edges.b[i], edges.boundary[i], edges.count = a, b, false, i
            end
        end
    elseif graph.dims == 3 then
        edges = Delaunay.triangulate3(xs, ys, zs)
    else
        edges = Delaunay.triangulate2(xs, ys)
    end
    for i, s in ipairs(systems) do s.hull = edges.hull[i] == true end
    local ea, eb = edges.a, edges.b
    local length = {}
    for i = 1, edges.count do
        length[i] = graph:distance(ea[i], eb[i])
    end
    graph.stats.possibleLinks = edges.count

    -- 2. The spanning tree. Should the triangulation miss some system (points in a degenerate
    -- position), the nearest neighbours join it in.
    local inTree, parts = SpanningTree.kruskal(n, ea, eb, length)
    if parts > 1 then
        Log.Warn("GalaxyLinks: the triangulation left %d parts; adding nearest neighbours", parts)
        GalaxyLinks.addNearest(graph, edges, length, 4)
        inTree = SpanningTree.kruskal(n, ea, eb, length)
    end
    local treeLengths = {}
    for i = 1, edges.count do
        if inTree[i] then
            graph:addLink(ea[i], eb[i], "tree")
            treeLengths[#treeLengths + 1] = length[i]
        end
    end
    table.sort(treeLengths)
    local median = treeLengths[math.max(1, math.floor(#treeLengths / 2))] or 1
    graph.medianLink = median

    -- 3. How many links each system wants, then the rest walked in order.
    local wanted = {}
    for i, s in ipairs(systems) do
        context:set("density", s.density)
        context:set("galacticRadius", s.galacticRadius)
        context:set("region", s.region)
        wanted[i] = ruleValue(rng, rules.degree, context, "galaxy.links.degree", 2)
    end
    local skipHull = ruleValue(rng, rules.skipHull, context, "galaxy.links.skipHull", true)
    -- The chance a leaf of the tree stays a dead end (true: every leaf, false: none).
    local keepChance = ruleValue(rng, rules.keepDeadEnds, context, "galaxy.links.keepDeadEnds", 1)
    if keepChance == true then keepChance = 1 elseif keepChance == false then keepChance = 0 end
    local kept = {}
    for i, s in ipairs(systems) do
        if #s.links == 1 and rng:getUniform() < keepChance then kept[i] = true end
    end
    local maxLength = ruleValue(rng, rules.maxLength, context, "galaxy.links.maxLength", math.huge) * median
    local order = ruleValue(rng, rules.order, context, "galaxy.links.order", "longest")
    local rest = {}
    for i = 1, edges.count do
        if not inTree[i] and length[i] <= maxLength then rest[#rest + 1] = i end
    end
    if order == "shortest" then
        table.sort(rest, function(i, j) return length[i] < length[j] or (length[i] == length[j] and i < j) end)
    else
        table.sort(rest, function(i, j) return length[i] > length[j] or (length[i] == length[j] and i < j) end)
    end
    for _, i in ipairs(rest) do
        local a, b = ea[i], eb[i]
        local sa, sb = systems[a], systems[b]
        local da, db = #sa.links, #sb.links
        if (da < wanted[a] or db < wanted[b])
            and not (skipHull and sa.hull and sb.hull)
            and not (kept[a] or kept[b]) then
            graph:addLink(a, b, "extra")
        end
    end
    for _, s in ipairs(systems) do s.deadEnd = #s.links == 1 end
end

---Adds each system's `k` nearest other systems as possible links (brute force; only for repairing a
---triangulation that missed points).
function GalaxyLinks.addNearest(graph, edges, length, k)
    local n = #graph.systems
    local have = {}
    for i = 1, edges.count do have[edges.a[i] * (n + 1) + edges.b[i]] = true end
    for a = 1, n do
        local near = {}
        for b = 1, n do
            if b ~= a then near[#near + 1] = { b, graph:distance(a, b) } end
        end
        table.sort(near, function(p, q) return p[2] < q[2] end)
        for j = 1, math.min(k, #near) do
            local u, v = a, near[j][1]
            if u > v then u, v = v, u end
            local key = u * (n + 1) + v
            if not have[key] then
                have[key] = true
                local i = edges.count + 1
                edges.a[i], edges.b[i], edges.boundary[i], edges.count = u, v, false, i
                length[i] = near[j][2]
            end
        end
    end
end

---Adds the wild links: `wild` per 100 systems, each between systems `minLength`..`maxLength` median
---links apart (as the crow flies), not yet linked, in different clusters where there are clusters.
---@param graph GalaxyGraph
---@param rules table The ruleset's `galaxy.links`
---@param rng RNG
---@param context GenerationContext
function GalaxyLinks.addWild(graph, rules, rng, context)
    local systems = graph.systems
    local n = #systems
    if n < 8 or not rules.wild then return end
    local per100 = ruleValue(rng, rules.wild, context, "galaxy.links.wild", 0)
    local count = math.floor(per100 * n / 100 + rng:getUniform())
    local median = graph.medianLink or 1
    local minLength = (rules.wildMinLength or 4) * median
    local maxLength = (rules.wildMaxLength or 12) * median
    local made, tries = 0, 0
    while made < count and tries < count * 50 do
        tries = tries + 1
        local a = systems[rng:getInt(1, n)]
        if not a.deadEnd then
            local options = {}
            for _, b in ipairs(systems) do
                if b ~= a and not b.deadEnd and (graph.clusters[1] == nil or b.cluster ~= a.cluster) then
                    local d = graph:distance(a.id, b.id)
                    if d >= minLength and d <= maxLength and not graph:linked(a.id, b.id) then
                        options[#options + 1] = b
                    end
                end
            end
            if #options > 0 then
                local b = options[rng:getInt(1, #options)]
                graph:addLink(a.id, b.id, "wild")
                made = made + 1
            end
        end
    end
end

return GalaxyLinks
