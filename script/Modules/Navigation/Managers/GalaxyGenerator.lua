local Words = require("Core.ECS.Words")
local PositionCalculator = require("Modules.CelestialObjects.Managers.UniverseManager.PositionCalculator")

--- The galaxy around the played star system: its star systems as nodes and
--- the jump-gate links between them.
---
--- Only the played system (node 1) is generated in full, by UniverseManager.
--- The other nodes are a name, a seed and a position in the universe: enough
--- to link gates to them now, and to generate them in full when something
--- travels there.
---
--- The links are an undirected graph built in three passes:
---   1. a minimum spanning tree (Prim, on straight-line distance), so every
---      system can be reached from every other;
---   2. extra links from each system to its nearest neighbours, while both
---      ends have fewer than `maxLinksPerSystem` links and the neighbour is no
---      farther than `maxLinkStretch` times the system's nearest one. These
---      give alternative routes without long links across the galaxy;
---   3. a second route past every link that is still the only way across, so
---      closing any one gate link never cuts systems off.
---
--- Everything is a function of the seed, so a seed always gives the same
--- galaxy.
---@class (exact) GalaxyGenerator
local GalaxyGenerator = {}

---@class (exact) GalaxySystem
---@field id integer index in `Galaxy.systems`; 1 is the played system
---@field name string
---@field seed GameSeed the seed its star system is generated from
---@field position Position in universe coordinates (the same as StarSystem transforms before rebasing)
---@field links integer[] ids of the links that touch it
---@field hostility integer|nil its Config.game.hostility level, set when the game takes the galaxy on
---@field ruleset Ruleset|nil what its star system is generated from, set when the game takes the galaxy on

---@class (exact) GalaxyLink
---@field id integer index in `Galaxy.links`
---@field a integer system id
---@field b integer system id
---@field distance number
---@field inTree boolean part of the spanning tree

---@class (exact) Galaxy
---@field systems GalaxySystem[]
---@field links GalaxyLink[]
---@field radius number the universe radius the systems were placed in

---@param p Position|{ x: number, y: number, z: number }
---@param q Position|{ x: number, y: number, z: number }
---@return number
local function distance(p, q)
    local dx, dy, dz = p.x - q.x, p.y - q.y, p.z - q.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@class (exact) GalaxyUniverseScale
---@field distributionType string
---@field radius number
---@field gridSpacing number|nil
---@field gridJitter number|nil

---@class (exact) GalaxyGenConfig
---@field systemCount { min: integer, max: integer }
---@field minSeparation number|nil
---@field placementTries integer|nil
---@field maxLinksPerSystem integer|nil
---@field maxLinkStretch number|nil
---@field nearestLinks integer|nil
---@field maxLinksSecondRoute integer|nil

--- Place `count - 1` systems around the played one, re-rolling positions that
--- fall too close to a system already placed.
---@param rng RNG
---@param systems GalaxySystem[]
---@param count integer
---@param universe GalaxyUniverseScale UniverseScaleConfig.universe
---@param cfg GalaxyGenConfig Config.game.galaxy
local function placeSystems(rng, systems, count, universe, cfg)
    local minDist = universe.radius * (cfg.minSeparation or 0)
    local tries = math.max(1, cfg.placementTries or 1)

    for id = #systems + 1, count do
        local best, bestGap = nil, -1
        for _ = 1, tries do
            local candidate = PositionCalculator.universePosition(
                rng, universe.distributionType, universe.radius,
                universe.gridSpacing, universe.gridJitter, id)
            local gap = math.huge
            for _, other in ipairs(systems) do
                local d = distance(candidate, other.position)
                if d < gap then gap = d end
            end
            -- Keep the roomiest candidate, in case none clears minDist
            if gap > bestGap then
                best, bestGap = candidate, gap
            end
            if gap >= minDist then break end
        end

        systems[id] = {
            id = id,
            name = Words.getCoolName(rng),
            seed = rng:get64(),
            position = assert(best),
            links = {},
        }
    end
end

---@param galaxy Galaxy
---@param a integer
---@param b integer
---@param inTree boolean
local function addLink(galaxy, a, b, inTree)
    local link = {
        id = #galaxy.links + 1,
        a = a,
        b = b,
        distance = distance(galaxy.systems[a].position, galaxy.systems[b].position),
        inTree = inTree,
    }
    galaxy.links[link.id] = link
    table.insert(galaxy.systems[a].links, link.id)
    table.insert(galaxy.systems[b].links, link.id)
end

--- Prim's algorithm on the complete graph; O(n²), fine for tens of systems.
---@param galaxy Galaxy
local function linkSpanningTree(galaxy)
    local systems = galaxy.systems
    local n = #systems
    if n < 2 then return end

    local inTree = { [1] = true }
    ---@type number[]
    local bestDist = {}
    ---@type integer[]
    local bestFrom = {}
    for i = 2, n do
        bestDist[i] = distance(systems[1].position, systems[i].position)
        bestFrom[i] = 1
    end

    for _ = 2, n do
        local next, nextDist = nil, math.huge
        for i = 2, n do
            if not inTree[i] and bestDist[i] < nextDist then
                next, nextDist = i, bestDist[i]
            end
        end
        if next then
            inTree[next] = true
            addLink(galaxy, bestFrom[next], next, true)
            for i = 2, n do
                if not inTree[i] then
                    local d = distance(systems[next].position, systems[i].position)
                    if d < bestDist[i] then
                        bestDist[i], bestFrom[i] = d, next
                    end
                end
            end
        end
    end
end

---@param galaxy Galaxy
---@param cfg GalaxyGenConfig Config.game.galaxy
local function linkNearestNeighbours(galaxy, cfg)
    local systems = galaxy.systems
    local n = #systems
    local maxLinks = cfg.maxLinksPerSystem or math.huge
    local stretch = cfg.maxLinkStretch or math.huge

    ---@type table<integer, boolean>
    local linked = {}
    ---@param a integer
    ---@param b integer
    ---@return integer
    local function key(a, b) return a < b and (a * 65536 + b) or (b * 65536 + a) end
    for _, link in ipairs(galaxy.links) do
        linked[key(link.a, link.b)] = true
    end

    for i = 1, n do
        ---@type { id: integer, d: number }[]
        local neighbours = {}
        for j = 1, n do
            if j ~= i then
                table.insert(neighbours, { id = j, d = distance(systems[i].position, systems[j].position) })
            end
        end
        -- Ties broken by id, so the order never depends on the sort's stability
        table.sort(neighbours, function(p, q)
            if p.d ~= q.d then return p.d < q.d end
            return p.id < q.id
        end)

        local nearest = neighbours[1] and neighbours[1].d or 0
        for k = 1, math.min(cfg.nearestLinks or 0, #neighbours) do
            local j = neighbours[k].id
            if neighbours[k].d > nearest * stretch then break end
            if not linked[key(i, j)]
                and #systems[i].links < maxLinks
                and #systems[j].links < maxLinks then
                linked[key(i, j)] = true
                addLink(galaxy, i, j, false)
            end
        end
    end
end

--- The systems reachable from `from` without using one link.
---@param galaxy Galaxy
---@param from integer system id
---@param closedLink integer link id
---@return table<integer, boolean> reached
local function reachableWithout(galaxy, from, closedLink)
    ---@type table<integer, boolean>
    local reached = { [from] = true }
    local queue = { from }
    local at = 1
    while at <= #queue do
        local id = queue[at]
        at = at + 1
        for _, linkId in ipairs(galaxy.systems[id].links) do
            local link = galaxy.links[linkId]
            local next = link.a == id and link.b or link.a
            if linkId ~= closedLink and not reached[next] then
                reached[next] = true
                queue[#queue + 1] = next
            end
        end
    end
    return reached
end

--- Whether closing one gate link would cut systems off from the others.
---@param galaxy Galaxy
---@param link GalaxyLink
---@return boolean
function GalaxyGenerator:isOnlyWayAcross(galaxy, link)
    return not reachableWithout(galaxy, link.a, link.id)[link.b]
end

--- Where a link is the only way between two parts of the galaxy, add the
--- shortest other link between them. Systems with room for it (fewer than
--- `maxLinksSecondRoute` links) are preferred; a full one takes it only when
--- there is no other choice. A link added here is never itself the only way
--- across, so one pass over the links made before it is enough.
---@param galaxy Galaxy
---@param cfg GalaxyGenConfig Config.game.galaxy
local function linkSecondRoutes(galaxy, cfg)
    local systems = galaxy.systems
    local maxLinks = cfg.maxLinksSecondRoute or math.huge

    for id = 1, #galaxy.links do
        local link = galaxy.links[id]
        local side = reachableWithout(galaxy, link.a, id)
        -- With two systems there is no other pair to link
        if not side[link.b] and #systems > 2 then
            local bestA, bestB, bestDist, bestFull = nil, nil, math.huge, math.huge
            for a = 1, #systems do
                for b = 1, #systems do
                    -- The only link between the sides is `link` itself
                    if side[a] and not side[b] and not (a == link.a and b == link.b) then
                        local full = (#systems[a].links >= maxLinks and 1 or 0)
                            + (#systems[b].links >= maxLinks and 1 or 0)
                        local d = distance(systems[a].position, systems[b].position)
                        if full < bestFull or (full == bestFull and d < bestDist) then
                            bestA, bestB, bestDist, bestFull = a, b, d, full
                        end
                    end
                end
            end
            if bestA and bestB then addLink(galaxy, bestA, bestB, false) end
        end
    end
end

--- Build the galaxy for a seed.
---@param seed GameSeed
---@param home { position: Position, name: string|nil } the played star system
---@param universe GalaxyUniverseScale UniverseScaleConfig.universe (where systems are placed)
---@param cfg GalaxyGenConfig Config.game.galaxy
---@return Galaxy
function GalaxyGenerator:generate(seed, home, universe, cfg)
    local rng = RNG.Create(seed)
    assert(rng, "GalaxyGenerator: could not create an RNG")

    local count = rng:getInt(cfg.systemCount.min, cfg.systemCount.max)

    ---@type Galaxy
    local galaxy = { systems = {}, links = {}, radius = universe.radius }
    galaxy.systems[1] = {
        id = 1,
        name = home.name or Words.getCoolName(rng),
        seed = 0, -- the played system already exists; it has its own seed
        position = home.position,
        links = {},
    }

    placeSystems(rng, galaxy.systems, count, universe, cfg)
    linkSpanningTree(galaxy)
    linkNearestNeighbours(galaxy, cfg)
    linkSecondRoutes(galaxy, cfg)
    return galaxy
end

--- The system at the other end of a link.
---@param galaxy Galaxy
---@param link GalaxyLink
---@param from integer system id
---@return GalaxySystem
function GalaxyGenerator:otherEnd(galaxy, link, from)
    return galaxy.systems[link.a == from and link.b or link.a]
end

--- The shortest route through the gate network (Dijkstra on link lengths).
---@param galaxy Galaxy
---@param from integer system id
---@param to integer system id
---@param open (fun(a: integer, b: integer): boolean)|nil whether the gate from a to b may be used (nil: all)
---@return integer[]|nil route the systems after `from`, ending with `to` ({} when from == to); nil when unreachable
function GalaxyGenerator:route(galaxy, from, to, open)
    if from == to then return {} end
    local systems = galaxy.systems
    ---@type table<integer, number>
    local dist = { [from] = 0 }
    ---@type table<integer, integer>
    local prev = {}
    ---@type table<integer, boolean>
    local done = {}

    while true do
        local current, best = nil, math.huge
        for id in pairs(dist) do
            if not done[id] and dist[id] < best then
                current, best = id, dist[id]
            end
        end
        if not current then return nil end
        if current == to then break end
        done[current] = true

        for _, linkId in ipairs(systems[current].links) do
            local link = galaxy.links[linkId]
            local next = link.a == current and link.b or link.a
            local d = best + link.distance
            if not done[next] and (dist[next] == nil or d < dist[next]) and (not open or open(current, next)) then
                dist[next], prev[next] = d, current
            end
        end
    end

    local route = {}
    local id = to
    while id ~= from do
        table.insert(route, 1, id)
        id = prev[id]
    end
    return route
end

--- The link between two systems, or nil if they are not neighbours.
---@param galaxy Galaxy
---@param a integer
---@param b integer
---@return GalaxyLink|nil
function GalaxyGenerator:linkBetween(galaxy, a, b)
    for _, linkId in ipairs(galaxy.systems[a].links) do
        local link = galaxy.links[linkId]
        if link.a == b or link.b == b then return link end
    end
    return nil
end

--- One line per system and its links, for the log.
---@param galaxy Galaxy
---@return string[]
function GalaxyGenerator:describe(galaxy)
    local lines = {}
    for _, system in ipairs(galaxy.systems) do
        local names = {}
        for _, linkId in ipairs(system.links) do
            table.insert(names, self:otherEnd(galaxy, galaxy.links[linkId], system.id).name)
        end
        table.insert(lines, string.format("%2d %-20s -> %s", system.id, system.name, table.concat(names, ", ")))
    end
    return lines
end

return GalaxyGenerator
