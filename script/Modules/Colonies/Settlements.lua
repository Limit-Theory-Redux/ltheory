--- A colonised world's settlements (doc/script/colonies.md, "City lights"): where its colonies' people
--- live, as their lights show on its night side (include/city_lights). Each colony's people make a
--- capital, a second city and towns below them by rank (Zipf: the k-th town has 1/k of the second's
--- people), placed on dry land round the capital, the larger ones further apart. Each is as large as its
--- people need at its culture's density (built-up area ∝ people^0.85), its density falling off from
--- its centre (Clark's law), a large one's area split among centres of its own (one per 50 km²).
---
--- Highways join them (`roads`): the cheapest network over the terrain that joins every settlement,
--- climbing and crossing the sea costing more, and the roads that save a long way round.
---
--- Plain data and arithmetic: `plan` takes the colonies and a test for land and returns the records
--- the planet material reads (`PlanetMaterials.settlements`), `roads` the highways between them. The
--- same colonies on the same world always give the same settlements and roads.
local Settlements = {}

-- People in the capital, and the second city's share of the capital's.
local CAPITAL_SHARE = 0.45
local SECOND_SHARE = 1 / 3
-- The most settlements a colony has (the capital, the second city, towns), and a world.
local MAX_PER_COLONY = 24
Settlements.MAX = 96
-- People per km² of built-up area, by culture: sprawling, compact, dense (Atlas of Urban Expansion).
Settlements.DENSITY = { 2800, 7000, 13500 }
-- Built-up area grows with people to this power.
local AREA_EXPONENT = 0.85
-- Density's decay length: half the radius, within these (km), stretched or squeezed by culture.
local DECAY_SHARE, DECAY_MIN_KM, DECAY_MAX_KM = 0.5, 1, 12
local DECAY_CULTURE = { 1.3, 1.0, 0.7 }
-- Built-up area per centre (km²): a large settlement has one more for each.
local AREA_PER_CENTRE_KM2 = 50
local MAX_CENTRES = 6
-- The hinterland's radius (km) for a million people (grows as their square root), and its bounds.
local HINTERLAND_KM, HINTERLAND_MIN_KM, HINTERLAND_MAX_KM = 70, 25, 150
-- Two settlements' least distance (km) for the larger's hundred thousand people (grows as the
-- square root of its people), and its bounds.
local SPACING_KM, SPACING_MIN_KM, SPACING_MAX_KM = 15, 8, 60
-- Earth's radius (km): a smaller world's hinterlands and spacings shrink with it, its cities do not.
local EARTH_KM = 6371
-- Tries to place a town, and a capital.
local TOWN_TRIES, CAPITAL_TRIES = 24, 64

---@class SettlementColony
---@field people number millions
---@field seed integer its own seed (the same colony, the same settlements)
---@field outpost boolean|nil an outpost: one settlement, no towns
---@field culture integer|nil 1 sprawl, 2 compact, 3 dense (default: drawn from its seed)

---@class SettlementRecord
---@field x number its centre, a unit direction in the planet's frame
---@field y number
---@field z number
---@field radius number its built-up edge (radians)
---@field decay number its density's decay length (radians)
---@field brightness number its centre's brightness (1 typical)
---@field kind integer 0 a settlement, 1 a centre within a larger one
---@field white number how much of its light is white LED rather than sodium (0..1)
---@field heading number its streets' heading (radians)
---@field culture integer 0 sprawl, 1 compact, 2 dense
---@field map boolean|nil whether its light map has come (`CityLights`); then its place in the atlas:
---@field extent number|nil the map's half-width (radians)
---@field tileU number|nil
---@field tileV number|nil
---@field tileSize number|nil
---@field lodMax number|nil its coarsest mip
---@field texel number|nil its texels' size (radians)
---@field radianceScale number|nil the radiance of a unit of the map
---@field flux number|nil its whole light (radiance radians²)
---@field people number its people
---@field colony integer the index of its colony in `plan`'s list

local function normalize(x, y, z)
    local l = math.sqrt(x * x + y * y + z * z)
    return x / l, y / l, z / l
end

---The direction `angle` radians from the unit direction `c` toward `bearing` (radians round it).
local function travel(c, bearing, angle)
    -- A basis on the tangent plane at c.
    local ux, uy, uz = 0, 1, 0
    if math.abs(c.y) > 0.9 then ux, uy, uz = 1, 0, 0 end
    local ex, ey, ez = normalize(uy * c.z - uz * c.y, uz * c.x - ux * c.z, ux * c.y - uy * c.x)
    local fx, fy, fz = c.y * ez - c.z * ey, c.z * ex - c.x * ez, c.x * ey - c.y * ex
    local cb, sb, ca, sa = math.cos(bearing), math.sin(bearing), math.cos(angle), math.sin(angle)
    local tx, ty, tz = ex * cb + fx * sb, ey * cb + fy * sb, ez * cb + fz * sb
    return { x = c.x * ca + tx * sa, y = c.y * ca + ty * sa, z = c.z * ca + tz * sa }
end

---The angle (radians) between two unit directions.
local function angleBetween(a, b)
    local d = a.x * b.x + a.y * b.y + a.z * b.z
    return math.acos(math.max(-1, math.min(1, d)))
end

---A colony's settlements' people, largest first: the capital, the second city, then towns by rank
---until all its people are housed (or `MAX_PER_COLONY` of them).
---@param people number its people (not millions)
---@param outpost boolean|nil
---@return number[]
function Settlements.sizes(people, outpost)
    if outpost then return { people } end
    local capital = people * CAPITAL_SHARE
    local second = capital * SECOND_SHARE
    local sizes, left = { capital }, people - capital
    local k = 2
    while left > 0 and #sizes < MAX_PER_COLONY do
        local size = math.min(left, second / (k - 1))
        sizes[#sizes + 1] = size
        left = left - size
        k = k + 1
    end
    return sizes
end

---A settlement's built-up radius (km) for its people at a culture's density (people per km²).
---@param people number
---@param density number
---@return number
function Settlements.radiusKm(people, density)
    local area = (1e6 / density) * (people / 1e6) ^ AREA_EXPONENT
    return math.sqrt(area / math.pi)
end

---The settlements of a world's colonies.
---@param colonies SettlementColony[]
---@param radiusKm number the world's radius
---@param land fun(dir: table): number|nil how good a place for people the unit direction is (0..1; above
---0.5 low and by the sea), nil if it is no place for them (sea, ice)
---@return SettlementRecord[]
function Settlements.plan(colonies, radiusKm, land)
    local records, capitals = {}, {}
    local scale = math.max(0.3, math.min(1.5, radiusKm / EARTH_KM))
    -- The largest colonies first: they take the best land.
    local order = {}
    for i = 1, #colonies do order[i] = i end
    table.sort(order, function(a, b)
        if colonies[a].people ~= colonies[b].people then return colonies[a].people > colonies[b].people end
        return colonies[a].seed < colonies[b].seed
    end)
    for _, ci in ipairs(order) do
        local colony = colonies[ci]
        local rng = RNG.Create(colony.seed)
        local people = colony.people * 1e6
        local culture = colony.culture or (1 + math.floor(rng:getUniform() * 3) % 3)
        local density = Settlements.DENSITY[culture]
        local hinterland = math.max(HINTERLAND_MIN_KM,
            math.min(HINTERLAND_MAX_KM, HINTERLAND_KM * math.sqrt(people / 1e6))) * scale / radiusKm
        local white = rng:getUniform()

        -- The capital: the best of a few places on land, away from the other colonies' capitals.
        local capital, best = nil, -math.huge
        for _ = 1, CAPITAL_TRIES do
            local dir = { x = 0, y = 0, z = 0 }
            dir.x, dir.y, dir.z = normalize(rng:getGaussian(), rng:getGaussian(), rng:getGaussian())
            local good = land(dir)
            if good then
                local score = good
                for _, other in ipairs(capitals) do
                    local apart = angleBetween(dir, other.dir) / (other.hinterland + hinterland)
                    if apart < 1.5 then score = score - (1.5 - apart) end
                end
                if score > best then capital, best = dir, score end
            end
        end
        if capital then
            capitals[#capitals + 1] = { dir = capital, hinterland = hinterland }
            local placed = {}
            for k, size in ipairs(Settlements.sizes(people, colony.outpost)) do
                if #records >= Settlements.MAX then break end
                local at = k == 1 and capital or nil
                if not at then
                    -- A town: the best of the first few places in its hinterland far enough from the rest.
                    local spacing = SPACING_KM * scale / radiusKm
                    local found, foundGood, valid = nil, -1, 0
                    for _ = 1, TOWN_TRIES do
                        local dir = travel(capital, rng:getUniform() * 2 * math.pi,
                            hinterland * math.sqrt(0.04 + 0.96 * rng:getUniform()))
                        local good = land(dir)
                        local ok = good ~= nil
                        for _, p in ipairs(placed) do
                            if not ok then break end
                            local least = math.max(SPACING_MIN_KM * scale / radiusKm, math.min(SPACING_MAX_KM
                                * scale / radiusKm, spacing * math.sqrt(math.max(size, p.people) / 1e5)))
                            ok = angleBetween(dir, p.dir) >= least
                        end
                        if ok then
                            valid = valid + 1
                            if good > foundGood then found, foundGood = dir, good end
                            if valid >= 4 then break end
                        end
                    end
                    at = found
                end
                if at then
                    placed[#placed + 1] = { dir = at, people = size }
                    local rKm = Settlements.radiusKm(size, density)
                    local decayKm = math.max(DECAY_MIN_KM, math.min(DECAY_MAX_KM, DECAY_SHARE * rKm))
                        * DECAY_CULTURE[culture]
                    local heading = rng:getUniform() * math.pi * 0.5
                    local brightness = 0.8 + 0.4 * rng:getUniform()
                    local tint = math.max(0, math.min(1, white + 0.3 * (rng:getUniform() - 0.5)))
                    records[#records + 1] = {
                        x = at.x, y = at.y, z = at.z, radius = rKm / radiusKm, decay = decayKm / radiusKm,
                        brightness = brightness, kind = 0, white = tint, heading = heading,
                        culture = culture - 1, people = size, colony = ci,
                    }
                    -- Its centres round its downtown, each with half its decay length.
                    local centres = math.min(MAX_CENTRES,
                        math.floor(math.pi * rKm * rKm / AREA_PER_CENTRE_KM2 + 0.5) - 1)
                    for c = 1, centres do
                        if #records >= Settlements.MAX then break end
                        local dir = travel(at, heading + (c + 0.3 * rng:getUniform()) * 2 * math.pi / centres,
                            (0.45 + 0.2 * rng:getUniform()) * rKm / radiusKm)
                        records[#records + 1] = {
                            x = dir.x, y = dir.y, z = dir.z, radius = 0.45 * rKm / radiusKm,
                            decay = 0.5 * decayKm / radiusKm, brightness = 0.7 * brightness, kind = 1,
                            white = tint, heading = heading, culture = culture - 1, people = 0, colony = ci,
                        }
                    end
                end
            end
        end
    end
    return records
end


-- Neighbours each settlement is offered a road to (the candidates the network is chosen from).
local ROAD_CANDIDATES = 4
-- A road is added beyond the cheapest network joining every settlement where the way round by road is
-- this many times its own cost.
local DETOUR = 1.6
-- How much harder than level land a road over a unit of height difference per radian is, and over the sea.
local SLOPE_COST, SEA_COST = 40, 6
-- Samples along a candidate road to cost it.
local ROAD_SAMPLES = 8

---@class SettlementRoad
---@field a integer the index of one end's settlement in the records
---@field b integer the other's
---@field ax number one end (a unit direction in the planet's frame)
---@field ay number
---@field az number
---@field bx number the other end
---@field by number
---@field bz number
---@field width number its half-width (radians)
---@field brightness number its light, by the people at its ends (1 between two millions)
---@field sea boolean whether it crosses the sea (a bridge or a causeway)
---@field armA number how far out of its first end's settlement it is built up along (radians)
---@field armB number and out of its other's

---The highways between a world's settlements (`plan`'s records, its towns: kind 0): the cheapest
---network joining every colony's settlements over its terrain, and the roads that save a long way round.
---@param records SettlementRecord[]
---@param radiusKm number
---@param height fun(dir: table): number|nil the terrain's height there (0..1, 0.5 the sea's level), nil
---unknown (level land)
---@param sea boolean whether below 0.5 is sea
---@return SettlementRoad[]
function Settlements.roads(records, radiusKm, height, sea)
    local towns = {}
    for i, r in ipairs(records) do
        if r.kind == 0 then towns[#towns + 1] = i end
    end
    local function dirOf(i) return records[i] end
    -- A candidate's cost: its length, more for climbing and for crossing the sea.
    local function cost(i, j)
        local a, b = dirOf(i), dirOf(j)
        local length = angleBetween(a, b)
        local total, last, wet = 0, nil, false
        for s = 0, ROAD_SAMPLES do
            local t = s / ROAD_SAMPLES
            local x, y, z = normalize(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
            local h = height({ x = x, y = y, z = z })
            if h then
                if last then total = total + math.abs(h - last) * SLOPE_COST end
                if sea and h <= 0.5 then wet = true end
                last = h
            end
        end
        return length * (1 + total) * (wet and SEA_COST or 1), wet
    end
    -- Candidates: each town's nearest few, within its colony or to the next colony's.
    local edges, seen = {}, {}
    for _, i in ipairs(towns) do
        local near = {}
        for _, j in ipairs(towns) do
            if j ~= i then near[#near + 1] = { j = j, d = angleBetween(dirOf(i), dirOf(j)) } end
        end
        table.sort(near, function(p, q) return p.d < q.d end)
        for k = 1, math.min(ROAD_CANDIDATES, #near) do
            local j = near[k].j
            local key = math.min(i, j) * 4096 + math.max(i, j)
            if not seen[key] then
                seen[key] = true
                local c, wet = cost(i, j)
                edges[#edges + 1] = { a = math.min(i, j), b = math.max(i, j), cost = c, wet = wet }
            end
        end
    end
    table.sort(edges, function(p, q)
        if p.cost ~= q.cost then return p.cost < q.cost end
        return p.a * 4096 + p.b < q.a * 4096 + q.b
    end)
    -- The cheapest network (Kruskal), then the roads that save a long way round.
    local parent = {}
    local function root(i)
        while parent[i] and parent[i] ~= i do i = parent[i] end
        return i
    end
    local chosen, adjacency = {}, {}
    local function add(e)
        chosen[#chosen + 1] = e
        adjacency[e.a] = adjacency[e.a] or {}
        adjacency[e.b] = adjacency[e.b] or {}
        adjacency[e.a][#adjacency[e.a] + 1] = { to = e.b, cost = e.cost }
        adjacency[e.b][#adjacency[e.b] + 1] = { to = e.a, cost = e.cost }
    end
    local rest = {}
    for _, e in ipairs(edges) do
        local ra, rb = root(e.a), root(e.b)
        if ra ~= rb then
            parent[ra] = rb
            add(e)
        else
            rest[#rest + 1] = e
        end
    end
    -- The cheapest way between two settlements over the roads so far (Dijkstra over a few dozen).
    local function byRoad(from, to)
        local dist, done = { [from] = 0 }, {}
        while true do
            local best, at = math.huge, nil
            for node, d in pairs(dist) do
                if not done[node] and d < best then best, at = d, node end
            end
            if not at then return math.huge end
            if at == to then return best end
            done[at] = true
            for _, nb in ipairs(adjacency[at] or {}) do
                local d = best + nb.cost
                if d < (dist[nb.to] or math.huge) then dist[nb.to] = d end
            end
        end
    end
    for _, e in ipairs(rest) do
        if byRoad(e.a, e.b) > DETOUR * e.cost then add(e) end
    end
    local roads = {}
    for _, e in ipairs(chosen) do
        local a, b = records[e.a], records[e.b]
        -- Wider and brighter between larger places (a million at each end: 1).
        local weight = math.sqrt(math.sqrt(a.people * b.people) / 1e6)
        roads[#roads + 1] = {
            a = e.a, b = e.b, ax = a.x, ay = a.y, az = a.z, bx = b.x, by = b.y, bz = b.z,
            width = (0.015 + 0.02 * math.min(1, weight)) / radiusKm,
            brightness = 0.25 + 0.75 * math.min(1, weight), sea = e.wet,
            armA = 2.5 * a.radius, armB = 2.5 * b.radius,
        }
    end
    return roads
end

return Settlements
