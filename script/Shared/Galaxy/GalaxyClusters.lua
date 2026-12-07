local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

-- A galaxy's clusters, from its ruleset's `galaxy.clusters` rules: groups of nearby systems, a level
-- above the systems with a graph of its own (`clusterLinks`).
--
-- They come from the spanning tree. The largest group is split again and again at one of its tree
-- links until there are `count` of them (the systems over `size`, drawn once): the link cut is the one
-- that best separates (long against the tree links next to it, a gap between denser parts) and best
-- halves (the share of the smaller side), weighed by `gapWeight`. No side may have fewer than
-- `minSize` systems. Then the cluster graph: which clusters links join, and how many links each.

local GalaxyClusters = {}

---@param graph GalaxyGraph
---@param rules table The ruleset's `galaxy.clusters`
---@param rng RNG
---@param context GenerationContext
function GalaxyClusters.build(graph, rules, rng, context)
    local systems = graph.systems
    local n = #systems
    local size = RuleEvaluator.evaluate(rng, rules.size, context, "galaxy.clusters.size") or 12
    local want = math.max(1, math.floor(n / size + 0.5))
    local minSize = math.max(1, math.floor((RuleEvaluator.evaluate(rng, rules.minSize, context,
        "galaxy.clusters.minSize") or 0.4) * size))
    local gapWeight = RuleEvaluator.evaluate(rng, rules.gapWeight, context, "galaxy.clusters.gapWeight") or 2

    -- The tree's adjacency: per system, { other, link index }.
    local tree = {}
    for i = 1, n do tree[i] = {} end
    for li, link in ipairs(graph.links) do
        if link.kind == "tree" then
            table.insert(tree[link.a], { link.b, li })
            table.insert(tree[link.b], { link.a, li })
        end
    end

    -- How much longer each tree link is than the tree links at its ends.
    local gap = {}
    for li, link in ipairs(graph.links) do
        if link.kind == "tree" then
            local sum, k = 0, 0
            for _, e in ipairs(tree[link.a]) do
                if e[2] ~= li then sum, k = sum + graph.links[e[2]].length, k + 1 end
            end
            for _, e in ipairs(tree[link.b]) do
                if e[2] ~= li then sum, k = sum + graph.links[e[2]].length, k + 1 end
            end
            gap[li] = k > 0 and link.length / (sum / k) or 1
        end
    end

    local cut = {}
    local cluster = {}

    ---The systems reached from `start` over uncut tree links, in order, with each one's parent link.
    local function walk(start)
        local order, parentLink = { start }, { [start] = 0 }
        local head = 1
        while head <= #order do
            local s = order[head]
            head = head + 1
            for _, e in ipairs(tree[s]) do
                local o, li = e[1], e[2]
                if not cut[li] and parentLink[o] == nil then
                    parentLink[o] = li
                    order[#order + 1] = o
                end
            end
        end
        return order, parentLink
    end

    -- Groups as lists of systems; at first the parts the tree links (one, unless it is a forest).
    local groups = {}
    for i = 1, n do
        if not cluster[i] then
            local members = walk(i)
            for _, s in ipairs(members) do cluster[s] = #groups + 1 end
            groups[#groups + 1] = members
        end
    end

    local stuck = {}
    while #groups < want do
        -- The largest group that can still split.
        local best, bestSize = nil, 0
        for gi, members in ipairs(groups) do
            if not stuck[gi] and #members > bestSize then best, bestSize = gi, #members end
        end
        if not best then break end
        local members = groups[best]
        local order, parentLink = walk(members[1])
        -- Subtree sizes, leaves first.
        local below = {}
        for k = #order, 1, -1 do
            local s = order[k]
            below[s] = (below[s] or 0) + 1
            local li = parentLink[s]
            if li ~= 0 then
                local link = graph.links[li]
                local parent = link.a == s and link.b or link.a
                below[parent] = (below[parent] or 0) + below[s]
            end
        end
        local total = #order
        local cutAt, cutScore = nil, -1
        for k = 2, #order do
            local s = order[k]
            local small = math.min(below[s], total - below[s])
            if small >= minSize then
                local score = gap[parentLink[s]] ^ gapWeight * (small / total)
                if score > cutScore then cutAt, cutScore = s, score end
            end
        end
        if cutAt then
            -- The subtree below the cut becomes a group of its own; the rest stays.
            cut[parentLink[cutAt]] = true
            local split = walk(cutAt)
            local id = #groups + 1
            for _, s in ipairs(split) do cluster[s] = id end
            local rest = {}
            for _, s in ipairs(members) do
                if cluster[s] == best then rest[#rest + 1] = s end
            end
            groups[best], groups[id] = rest, split
        else
            stuck[best] = true
        end
    end

    -- The clusters, numbered by their lowest system id.
    for _, members in ipairs(groups) do table.sort(members) end
    table.sort(groups, function(p, q) return p[1] < q[1] end)
    graph.clusters = {}
    for ci, members in ipairs(groups) do
        local x, y, z = 0, 0, 0
        for _, s in ipairs(members) do
            local sys = systems[s]
            sys.cluster = ci
            x, y, z = x + sys.x, y + sys.y, z + sys.z
        end
        local k = #members
        graph.clusters[ci] = { id = ci, x = x / k, y = y / k, z = z / k, systems = members, links = {} }
    end
end

---The cluster graph from the links (call after every link is in): `graph.clusterLinks`, one per pair
---of clusters that links join, with those links; each cluster's `links` holds its neighbours.
---@param graph GalaxyGraph
function GalaxyClusters.connect(graph)
    local byPair, list = {}, {}
    local nc = #graph.clusters
    for li, link in ipairs(graph.links) do
        local ca, cb = graph.systems[link.a].cluster, graph.systems[link.b].cluster
        if ca ~= cb then
            if ca > cb then ca, cb = cb, ca end
            local key = ca * (nc + 1) + cb
            local entry = byPair[key]
            if not entry then
                local A, B = graph.clusters[ca], graph.clusters[cb]
                local length = math.sqrt((A.x - B.x) ^ 2 + (A.y - B.y) ^ 2 + (A.z - B.z) ^ 2)
                entry = { a = ca, b = cb, length = length, links = {} }
                byPair[key] = entry
                list[#list + 1] = entry
                table.insert(A.links, cb)
                table.insert(B.links, ca)
            end
            entry.links[#entry.links + 1] = li
        end
    end
    table.sort(list, function(p, q) return p.a < q.a or (p.a == q.a and p.b < q.b) end)
    for _, c in ipairs(graph.clusters) do table.sort(c.links) end
    graph.clusterLinks = list
end

return GalaxyClusters
