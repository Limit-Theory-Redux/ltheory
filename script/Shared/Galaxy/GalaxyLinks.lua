local Delaunay = require("Shared.Galaxy.Geometry.Delaunay")
local SpanningTree = require("Shared.Galaxy.Geometry.SpanningTree")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

-- The links between a galaxy's systems, from its ruleset's `galaxy.links` rules:
--
-- 1. The Delaunay triangulation of the systems is the set of possible links: no possible link crosses
--    another (in 2D) or passes closer to a third system than its ends.
-- 2. Its minimum spanning tree links everything, by the shortest links that do.
-- 3. Each system wants a number of links (`degree`, drawn per system). The remaining possible links
--    are walked in `order` (longest first by default) and one is added when either end has fewer than
--    it wants. Links longer than `maxLength` times the median tree link are skipped, and those on the
--    outer boundary longer than `boundaryLength` times it (long slivers along the rim); a leaf of the
--    tree stays a dead end with the chance `deadEnd`.
-- 4. Wild links (`wild`, a count per 100 systems) join systems far apart, rare shortcuts. They are
--    added after the clusters, so that they can join different ones (`GalaxyLinks.addWild`).

local GalaxyLinks = {}

---Builds the tree and extra links into `graph` (systems with positions in galaxy units in `ux`, `uy`,
---`uz`).
---@param graph GalaxyGraph
---@param rules table The ruleset's `galaxy.links`
---@param rng RNG
---@param context GenerationContext
function GalaxyLinks.build(graph, rules, rng, context)
    local systems = graph.systems
    local n = #systems
    if n < 2 then return end
    local xs, ys, zs = {}, {}, {}
    for i, s in ipairs(systems) do xs[i], ys[i], zs[i] = s.x, s.y, s.z end

    -- 1. Possible links.
    local edges
    if n <= 3 then
        edges = { a = {}, b = {}, boundary = {}, count = 0 }
        for a = 1, n do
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
    local ea, eb, boundary = edges.a, edges.b, edges.boundary
    local length = {}
    for i = 1, edges.count do
        length[i] = graph:distance(ea[i], eb[i])
    end
    graph.stats.candidates = edges.count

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

    -- 3. How many links each system wants; tree leaves that stay dead ends want just theirs.
    local wanted = {}
    for i, s in ipairs(systems) do
        context:set("density", s.density)
        context:set("galacticRadius", s.galacticRadius)
        context:set("region", s.region)
        wanted[i] = RuleEvaluator.evaluate(rng, rules.degree, context, "galaxy.links.degree") or 2
        if #s.links == 1 and RuleEvaluator.evaluate(rng, rules.deadEnd, context, "galaxy.links.deadEnd") then
            wanted[i] = 1
            s.deadEnd = true
        end
    end

    local maxLength = (RuleEvaluator.evaluate(rng, rules.maxLength, context, "galaxy.links.maxLength") or 3) * median
    local boundaryLength = (RuleEvaluator.evaluate(rng, rules.boundaryLength, context, "galaxy.links.boundaryLength")
        or math.huge) * median
    local order = RuleEvaluator.evaluate(rng, rules.order, context, "galaxy.links.order") or "longest"
    local rest = {}
    for i = 1, edges.count do
        if not inTree[i] and length[i] <= maxLength and not (boundary[i] and length[i] > boundaryLength) then
            rest[#rest + 1] = i
        end
    end
    if order == "shortest" then
        table.sort(rest, function(i, j) return length[i] < length[j] or (length[i] == length[j] and i < j) end)
    else
        table.sort(rest, function(i, j) return length[i] > length[j] or (length[i] == length[j] and i < j) end)
    end
    for _, i in ipairs(rest) do
        local a, b = ea[i], eb[i]
        local sa, sb = systems[a], systems[b]
        -- A dead end takes no more links; else either end short of what it wants takes one, as long as
        -- the other has no more than it wants (so it ends at most one above).
        if not sa.deadEnd and not sb.deadEnd then
            local da, db = #sa.links, #sb.links
            if (da < wanted[a] and db <= wanted[b]) or (db < wanted[b] and da <= wanted[a]) then
                graph:addLink(a, b, "extra")
            end
        end
    end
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
    local per100 = RuleEvaluator.evaluate(rng, rules.wild, context, "galaxy.links.wild") or 0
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
