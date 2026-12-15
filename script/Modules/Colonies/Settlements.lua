--- A colonised world's settlements (doc/script/colonies.md, "City lights"): where its colonies' people
--- live, as their lights show on its night side (include/city_lights). Each colony's people make a
--- capital, a second city and towns below them by rank (Zipf: the k-th town has 1/k of the second's
--- people), placed on dry land round the capital, the larger ones further apart. Each is as large as its
--- people need at its culture's density (built-up area ∝ people^0.85), its density falling off from
--- its centre (Clark's law), a large one's area split among centres of its own (one per 50 km²).
---
--- Plain data and arithmetic: `plan` takes the colonies and a test for land and returns the records
--- the planet material reads (`PlanetMaterials.settlements`). The same colonies on the same world always
--- give the same settlements.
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

return Settlements
