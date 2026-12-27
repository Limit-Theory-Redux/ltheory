local ffi = require("ffi")

--- A terrain planet's drainage: where its rain runs, solved once over a cube of coarse cells from its surface's
--- heights (`PlanetHeight`, read back at each cell's centre).
--- - Its hollows that hold no lake are breached: the way out of each, back along the flood, is cut down to its
---   lowest cell (Lindsay 2016), where that cuts no deeper than a valley gets. What is left of them is filled to its
---   spill point, with a slope of `EPS` a cell over the filled ground so that every cell drains (Priority-Flood,
---   Barnes et al. 2014). The flood starts from the sea (`h` below 0.5
---   on a world with seas), else from the lowest cell.
--- - Each cell flows to its steepest neighbour over the filled ground (of its eight), each way's slope lessened by
---   chance (`WANDER`): by slope alone, rivers on a plain run side by side in straight lines and never meet
---   (Fairfield & Leymarie 1991). The flood's order is a topological one (a cell's receiver comes before it), so
---   drainage areas and discharges are summed in one pass, from the last cell back to the first.
--- - A depression filled deeper than `MIN_LAKE_DEPTH` over `MIN_LAKE_CELLS` cells holds a lake, if it is among
---   the steepest (`MAX_LAKE_SHARE`); its water gathers at its exit, where its catchment's runoff meets its
---   surface's evaporation. An open lake passes on what its surface does not evaporate. A lake its inflow
---   cannot fill to its spill point is closed (endorheic): its water stands over its lowest cells where the two
---   balance, its floor (`PLAYA_DEPTH` above that) is a playa where it dries, and it passes nothing on. A world
---   without seas ends in a closed lake round its lowest cell.
--- - A hollow too deep to breach that holds no lake keeps its own drainage, as Earth's closed basins do: its rivers
---   run down its ground into a small lake or a salt flat at its lowest cells (`LOW_WATER_SHARE` of it at most).
--- - Closed lakes' water is a sink in a next pass of the flood, so their basins drain over the ground into them,
---   not across a fill to a spill point they never reach; a lake that then fills opens again, for good (a lake
---   whose inflow about meets its loss is either). The passes go on until no lake closes or opens (`MAX_PASSES`
---   at most).
--- Rain comes from `PlanetDrainage.rain` (the look's `rain` and `evaporation` by latitude belts) unless the
--- caller gives its own (a climate's). The rivers carve their valleys (`bed`, stream-power incision), which
--- every reader of the terrain's height carves alike through `PlanetChannelMap`; `prepare` solves a world's
--- map before its bake.
---
--- Cells are numbered from 0: cell `(face - 1) * n * n + j * n + i` lies at the face's uv `(i + 0.5) / n`,
--- `(j + 0.5) / n` (as `PlanetHeight`'s texels).
--- Design: doc/script/planets.md (Drainage)
local PlanetDrainage = {}

-- Cells a face's side.
PlanetDrainage.N = 256
-- The filled ground's slope (`h` a cell) that lets flats and lakes drain toward their outlets.
local EPS = 1e-9
-- How deep (planet radii) and how many cells wide a filled depression must be to hold a lake (~130 m on an
-- Earth); the rivers cut their way out of smaller ones.
local MIN_LAKE_DEPTH = 2e-5
local MIN_LAKE_CELLS = 3
-- The most of its land (by cells) a world with seas has under lakes, its steepest basins: rivers have long since cut
-- their way out of the others (Earth's lakes cover 1.8% of its land, Messager et al. 2016).
local MAX_LAKE_SHARE = 0.025
-- The most of its cells the water of a basin too deep to breach takes, if it is not among those lakes.
local LOW_WATER_SHARE = 0.1
-- How far (planet radii) a closed lake's floor reaches above its water: the flat it leaves where it dries
-- (~30 m on an Earth).
local PLAYA_DEPTH = 5e-6
-- The most passes of the flood, each over the ground the last one breached, into the lakes it found closed.
local MAX_PASSES = 24
-- Stream-power incision (n = 1, m = 0.5): how far a step cuts a channel toward its receiver, a share growing with
-- the square root of its drainage area (in cells) over its length (in cells), at the look's `erodibility` 1.
local STREAM_POWER = 0.02
-- Implicit steps of the incision.
local CARVE_STEPS = 4
-- The deepest a valley gets below the ground (planet radii; ~1.3 km on an Earth), the depths easing toward it.
local MAX_VALLEY_DEPTH = 2e-4
-- The share of the relief round a channel (its ground's span over the cells two out) its valley cuts at most: a
-- lowland river's valley stays shallow, a gorge stays in high ground.
local RELIEF_SHARE = 0.5
-- The least drainage area (in cells) that cuts a valley.
local CHANNEL_CELLS = 4
-- A valley's half-width (radians) a square root of its drainage area (steradians): valleys widen downstream as
-- their rivers do (hydraulic geometry, width ~ discharge^0.5); ~250 m for a channel of 1600 km2 on an Earth, ~15 km
-- for an Amazon.
local VALLEY_WIDTH = 0.006
-- How much of a way's slope chance may take when a cell picks the way it flows: half, so on a plain a river strays to
-- the ways beside its slope's, while a valley's sides (many times steeper than its floor) still lead into it.
local WANDER = 0.5
-- How much wider a valley is on flat land, where nothing keeps its river from wandering: about 60 of a wet
-- country's river's widths, room for its bends' whole belt; between hills a quarter of that.
local FLAT_WIDER = 3
-- The relief round a channel (planet radii, as `h` gives it) up to which its land counts as flat, and from which as
-- steep.
local FLAT_RELIEF, STEEP_RELIEF = 2e-4, 8e-4
-- The steepest a valley's walls stand on average (rise over run), widening a deep valley past its river's width; and on
-- flat land.
local MAX_WALL, MAX_FLAT_WALL = 0.4, 0.12
-- The widest a valley's half gets, in cells: the readers look for channels in the cells round a point only.
local MAX_HALF_WIDTH = 0.35
-- The gentlest a carved channel falls toward its receiver (rise per run), for a channel of one cell's rain; a
-- larger one's falls as its drainage area's inverse square root (Flint's law, concavity 0.5), a river of a few
-- hundred cells' rain about 1 in 1000, so a big river's bed still climbs inland instead of lying at its sea's level.
local MIN_CHANNEL_SLOPE = 0.02
-- The least (`h`) a bed stands above its receiver's where even that would lift it over the ground: about a centimetre
-- on an Earth.
local LEAST_FALL = 2e-7
-- How far (run per rise) the ground slopes down from a bed that fills a hollow, at least.
local FILL_RUN = 10
-- How far (`h`) the filled ground must stand above a cell's own for the cell to lie in a depression (~1.5 m on
-- an Earth), above the flats' `EPS` slopes.
local FILLED = 2e-5
-- Cells a coroutine slice handles between its checks of the time.
local SLICE = 16384

local FACES = {}
for f, face in ipairs(require("Modules.CelestialObjects.PlanetHeight").FACES) do
    local look, up = face.look, face.up
    local right = up:cross(look):normalize()
    FACES[f] = { look.x, look.y, look.z, right.x, right.y, right.z, up.x, up.y, up.z }
end

---The unit direction at face coordinates `x`, `y` (-1..1, beyond them onto the next faces) over `face`.
local function direction(face, x, y)
    local f = FACES[face]
    local dx, dy, dz = f[1] + f[4] * x - f[7] * y, f[2] + f[5] * x - f[8] * y, f[3] + f[6] * x - f[9] * y
    local l = math.sqrt(dx * dx + dy * dy + dz * dz)
    return dx / l, dy / l, dz / l
end

---The cell (from 0) of a unit direction on a cube of `n` cells a side.
local function cellOf(n, x, y, z)
    local ax, ay, az = math.abs(x), math.abs(y), math.abs(z)
    local face
    if ax >= ay and ax >= az then
        face = x > 0 and 1 or 2
    elseif ay >= az then
        face = y > 0 and 3 or 4
    else
        face = z > 0 and 5 or 6
    end
    local f = FACES[face]
    local along = x * f[1] + y * f[2] + z * f[3]
    local fx = (x * f[4] + y * f[5] + z * f[6]) / along
    local fy = -(x * f[7] + y * f[8] + z * f[9]) / along
    local i = math.min(n - 1, math.max(0, math.floor((fx + 1) * 0.5 * n)))
    local j = math.min(n - 1, math.max(0, math.floor((fy + 1) * 0.5 * n)))
    return (face - 1) * n * n + j * n + i
end
PlanetDrainage.cellOf = cellOf

local grids = {}

---The cells of a cube of `n` a side: each one's direction, solid angle (sr) and up to eight neighbours (-1 where
---a cube's corner leaves fewer), with the angle to each. Neighbours are mutual, across the faces' edges too.
---@param n integer
---@param yield function|nil called between slices of its making (a coroutine's)
---@return table
function PlanetDrainage.grid(n, yield)
    if grids[n] then return grids[n] end
    local count = 6 * n * n
    local g = {
        n = n, count = count,
        x = ffi.new("double[?]", count), y = ffi.new("double[?]", count), z = ffi.new("double[?]", count),
        area = ffi.new("double[?]", count),
        near = ffi.new("int32_t[?]", count * 8), dist = ffi.new("float[?]", count * 8),
    }
    local x, y, z, area, near, dist = g.x, g.y, g.z, g.area, g.near, g.dist
    local cell = 2 / n
    for face = 1, 6 do
        for j = 0, n - 1 do
            for i = 0, n - 1 do
                local k = (face - 1) * n * n + j * n + i
                local a, b = (i + 0.5) * cell - 1, (j + 0.5) * cell - 1
                x[k], y[k], z[k] = direction(face, a, b)
                area[k] = cell * cell * (1 + a * a + b * b) ^ -1.5
            end
            if yield and j % 32 == 31 then yield() end
        end
    end
    for face = 1, 6 do
        local base = (face - 1) * n * n
        for j = 0, n - 1 do
            for i = 0, n - 1 do
                local k = base + j * n + i
                local s = 0
                for dj = -1, 1 do
                    for di = -1, 1 do
                        if di ~= 0 or dj ~= 0 then
                            local ii, jj, m = i + di, j + dj, nil
                            if ii >= 0 and ii < n and jj >= 0 and jj < n then
                                m = base + jj * n + ii
                            else
                                m = cellOf(n, direction(face, (ii + 0.5) * cell - 1, (jj + 0.5) * cell - 1))
                            end
                            for t = 0, s - 1 do
                                if near[k * 8 + t] == m then m = nil break end
                            end
                            if m and m ~= k then
                                near[k * 8 + s] = m
                                s = s + 1
                            end
                        end
                    end
                end
                for t = s, 7 do near[k * 8 + t] = -1 end
            end
            if yield and j % 32 == 31 then yield() end
        end
    end
    -- Across a cube's edges and corners the mapping is not symmetric: a cell keeps each that lists it.
    local unpaired = 0
    for k = 0, count - 1 do
        for t = 0, 7 do
            local m = near[k * 8 + t]
            if m >= 0 then
                local found, free = false, -1
                for u = 0, 7 do
                    local o = near[m * 8 + u]
                    if o == k then found = true break end
                    if o < 0 and free < 0 then free = u end
                end
                if not found then
                    if free >= 0 then near[m * 8 + free] = k else unpaired = unpaired + 1 end
                end
            end
        end
        if yield and k % SLICE == SLICE - 1 then yield() end
    end
    for k = 0, count - 1 do
        for t = 0, 7 do
            local m = near[k * 8 + t]
            if m >= 0 then
                local d = x[k] * x[m] + y[k] * y[m] + z[k] * z[m]
                dist[k * 8 + t] = math.acos(math.min(1, d))
            end
        end
        if yield and k % SLICE == SLICE - 1 then yield() end
    end
    g.unpaired = unpaired
    grids[n] = g
    return g
end

---Lets go of the grids kept for the worlds of a system, tens of megabytes: the next world solved makes its own.
function PlanetDrainage.forgetGrids()
    grids = {}
end

-- A number (0..1) by chance for each whole number `k`, always the same one.
local function chance(k)
    local x = (k * 0.7548776662466927 + 0.31) % 1
    return (x * (x + 43758.5453) * 17.23) % 1
end

-- A smooth field over the sphere (-1..1, a few lobes across it) from the planet's seed: rain's and evaporation's
-- variation away from the belts.
local function noiseOf(seed)
    local rng = RNG.Create(math.floor((seed or 0) * 2147483647) + 7717)
    local lobes = {}
    for i = 1, 6 do
        local x, y, z = rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1)
        local l = math.max(1e-6, math.sqrt(x * x + y * y + z * z))
        lobes[i] = { x / l, y / l, z / l, rng:getUniformRange(1.5, 4), rng:getUniformRange(0, 2 * math.pi) }
    end
    return function(px, py, pz)
        local s = 0
        for _, o in ipairs(lobes) do s = s + math.cos(o[4] * (px * o[1] + py * o[2] + pz * o[3]) + o[5]) end
        return s / #lobes * 2
    end
end

---The planet's rain without a climate: its look's `rain` (runoff at the wettest belts, m a year) and
---`evaporation` (a lake's surface's loss less the rain on it, m a year) by latitude, as Earth's circulation lays
---them: wet under the rising air at the equator and at the mid-latitudes' storm tracks, dry under the subtropics'
---sinking air (~25°) and the cold poles; varied by a field from the seed.
---@param look PlanetLookValues
---@return fun(x: number, y: number, z: number): number, number runoff and evaporation at a unit direction
function PlanetDrainage.rain(look)
    local rain, evaporation = look.rain or 0, look.evaporation or 0
    local noise = noiseOf(look.seed)
    return function(x, y, z)
        local lat = math.deg(math.asin(math.max(-1, math.min(1, y))))
        local a = math.abs(lat)
        local wet = 0.12 + 0.88 * math.exp(-(lat / 13) ^ 2) + 0.6 * math.exp(-((a - 52) / 13) ^ 2)
        local c = math.cos(math.rad(lat))
        local n = noise(x, y, z)
        local runoff = rain * wet * (0.4 + 0.6 * c) * math.max(0, 1 + 0.45 * n)
        local evap = evaporation * math.max(0.1, 1.2 - 0.7 * math.min(1, wet)) * (0.3 + 0.7 * c * c) * (1 - 0.2 * n)
        return runoff, evap
    end
end

---A lava world's springs in place of rain: its active ground pours out lava (its look's `rain` where it is most
---active, m a year), which runs downhill as rain does, gathers in its hollows and its seas, and skins over on the way
---(`evaporation`, a lake's loss).
---@param look PlanetLookValues
---@param activity ffi.cdata* by cell, 0..1 (`activityFrom`)
---@return fun(x: number, y: number, z: number, cell: integer): number, number
function PlanetDrainage.springs(look, activity)
    local rain, evaporation = look.rain or 0, look.evaporation or 0
    return function(_, _, _, cell) return rain * activity[cell] ^ 3, evaporation end
end

-- LTHEORY_DRAINAGE=0: no world solves a drainage map (its ground uncarved, as before drainage).
local DISABLED = os.getenv("LTHEORY_DRAINAGE") == "0"

---Whether a planet of look `look` has drainage to solve: a terrain world its rules give rain, or a
---lava world's springs.
---@param look PlanetLookValues
---@return boolean
function PlanetDrainage.wanted(look)
    return not DISABLED and look.style == 0 and (look.rain or 0) > 0
end

---@class PlanetDrainageLake
---@field level number `h` of its water (below `spill` if closed)
---@field spill number `h` of the point it overflows at (math.huge: a world's terminal lake, no outlet)
---@field closed boolean whether its inflow fails to fill it to its spill point
---@field low boolean? whether it lies in a basin too deep to breach, its water kept to a share of its cells
---@field held boolean? whether it stays open though its inflow falls short, as it filled in an earlier pass
---@field floor number `h` its floor reaches (a closed lake's: a playa above its water; an open one's, its level)
---@field exit integer its cell its water leaves from (or collects at, closed)
---@field cells integer its cells filled to its spill point (a world's terminal lake: its water's)
---@field water integer? how many of them a closed lake's water covers
---@field area number sr: those cells'
---@field inflow number its catchment's runoff reaching it (m a year sr)
---@field loss number what its surface at its spill point would evaporate (m a year sr)

---@class PlanetDrainageMap
---@field n integer
---@field count integer
---@field h ffi.cdata* each cell's height
---@field filled ffi.cdata* its height with its hollows breached, and what is left of them filled
---@field receiver ffi.cdata* the cell it flows to (-1: one of the sea's, of a closed lake's water, the lowest)
---@field order ffi.cdata* the cells in the flood's order, receivers first (`ordered` of them; no sea or lake water)
---@field ordered integer
---@field area ffi.cdata* sr: the area draining through it, its own included
---@field flow ffi.cdata* m a year sr: the runoff passing through it, after its lakes' evaporation
---@field lake ffi.cdata* its lake's index (from 1), 0 none
---@field depth ffi.cdata* `h` its valley is carved below its ground (below 0: raised, by what a breach leaves)
---@field bed ffi.cdata* `h` of its channel's bed at its centre (no channel: its ground, in a lake as breached)
---@field halfWidth ffi.cdata* its channel's valley's half-width (radians; 0: no channel)
---@field channelTo ffi.cdata* the cell its channel runs to (-1: none)
---@field flat ffi.cdata* how flat the land round its channel lies (0..15/16 in sixteenths)
---@field lakes PlanetDrainageLake[]
---@field molten boolean whether its rivers and lakes are lava
---@field sea boolean whether the world has seas (its `h` below 0.5)
---@field terminal ffi.cdata* 1 for the sea's cells
---@field sink ffi.cdata* a closed lake's index (from 1) for its water's cells, where rivers end; 0 none
---@field passes integer the flood's passes
---@field settled boolean whether its last pass closed or opened no lake
---@field seconds number the solve's time, its reads excluded

-- A binary heap of cells by priority, its arrays from 1.
local function heapPush(hp, hc, size, p, c)
    size = size + 1
    local i = size
    while i > 1 do
        local parent = math.floor(i / 2)
        if hp[parent] <= p then break end
        hp[i], hc[i] = hp[parent], hc[parent]
        i = parent
    end
    hp[i], hc[i] = p, c
    return size
end

local function heapPop(hp, hc, size)
    local p, c = hp[1], hc[1]
    local lp, lc = hp[size], hc[size]
    size = size - 1
    local i = 1
    while true do
        local child = 2 * i
        if child > size then break end
        if child < size and hp[child + 1] < hp[child] then child = child + 1 end
        if hp[child] >= lp then break end
        hp[i], hc[i] = hp[child], hc[child]
        i = child
    end
    if size > 0 then hp[i], hc[i] = lp, lc end
    return p, c, size
end

---Floods the cells from their seeds: the sea's coasts and the closed lakes' water (`sink`), else the lowest cell.
---Each cell is filled to at least `EPS` over the cell the flood reached it from. Returns the cells it ordered
---and the lowest cell it started from (-1: it started from seeds).
local function flood(s)
    local count, near, h, yield = s.count, s.g.near, s.ground, s.yield
    local filled, receiver, order, closed, sink, terminal = s.filled, s.receiver, s.order, s.closed, s.sink,
        s.terminal
    local hp, hc = s.hp, s.hc
    local size, ordered, root = 0, 0, -1
    for k = 0, count - 1 do
        receiver[k], closed[k] = -1, 0
        if terminal[k] == 1 then
            closed[k], filled[k] = 1, h[k]
        elseif sink[k] > 0 then
            closed[k], filled[k] = 1, s.sinks[sink[k]].level
        end
    end
    for k = 0, count - 1 do
        if closed[k] == 1 then
            for t = 0, 7 do
                local m = near[k * 8 + t]
                if m >= 0 and closed[m] == 0 then
                    size = heapPush(hp, hc, size, terminal[k] == 1 and 0.5 or filled[k], k)
                    break
                end
            end
        end
    end
    if size == 0 then
        for k = 0, count - 1 do
            if closed[k] == 0 and (root < 0 or h[k] < h[root]) then root = k end
        end
        if root < 0 then return 0, -1 end
        closed[root], filled[root] = 1, h[root]
        size = heapPush(hp, hc, size, h[root], root)
    end
    local slice = 0
    while size > 0 do
        local p, c
        p, c, size = heapPop(hp, hc, size)
        -- Cells are ordered as they leave the heap: by their filled ground, never lower than the last, so every
        -- neighbour lower over the filled ground (a receiver) comes before.
        if terminal[c] == 0 and sink[c] == 0 then
            order[ordered] = c
            ordered = ordered + 1
        end
        for t = 0, 7 do
            local m = near[c * 8 + t]
            if m >= 0 and closed[m] == 0 then
                closed[m] = 1
                local f = p + EPS
                if h[m] > f then f = h[m] end
                filled[m] = f
                receiver[m] = c
                size = heapPush(hp, hc, size, f, m)
            end
        end
        slice = slice + 1
        if yield and slice >= SLICE then
            slice = 0
            yield()
        end
    end
    ffi.copy(s.parent, receiver, ffi.sizeof("int32_t") * count)
    -- Each cell flows to its steepest neighbour over the filled ground (its flood parent at the least), as chance
    -- lessens each way's slope.
    local dist = s.g.dist
    for o = 0, ordered - 1 do
        local c = order[o]
        if c ~= root then
            local fc, best, steep = filled[c], receiver[c], -1
            for t = 0, 7 do
                local m = near[c * 8 + t]
                if m >= 0 and filled[m] < fc then
                    local slope = (fc - filled[m]) / dist[c * 8 + t] * (1 - WANDER * chance(c * 8 + t))
                    if slope > steep then best, steep = m, slope end
                end
            end
            receiver[c] = best
        end
    end
    return ordered, root
end

---Cuts the ways out of the hollows that hold no lake (`s.depression`): from each one's lowest cell back along the
---flood, down to `LEAST_FALL` a cell below it, until the ground lies lower. A way that would cut deeper than a valley
---gets, or that a higher lake lies on, stays as it is. Hollows nearer the outlets come first, so the ways of those
---behind them run into theirs. Returns how many it cut, and those it could not by their lowest
---cell: whether as too deep (else a lake lies in the way, which a later pass may find gone).
local function breach(s, ordered)
    local near, h, ground, filled, order, parent = s.g.near, s.h, s.ground, s.filled, s.order, s.parent
    local mark, sink, terminal = s.depression, s.sink, s.terminal
    local least = s.anySea and 0.5 + 1e-5 or -math.huge
    local cut, stuck = 0, {}
    for o = 0, ordered - 1 do
        local c = order[o]
        local lowest = mark[c] == 0 and filled[c] - ground[c] > FILLED
        for t = 0, 7 do
            if not lowest then break end
            local m = near[c * 8 + t]
            -- (A lake next to it by its water's level, not its floor's.)
            lowest = m < 0 or ((mark[m] > 0 or sink[m] > 0) and filled[m] or ground[m]) >= ground[c]
        end
        if lowest then
            local z, k, last, deep = ground[c], parent[c], nil, false
            while k >= 0 and not last do
                if mark[k] > 0 or sink[k] > 0 or terminal[k] == 1 then
                    last = (terminal[k] == 1 or filled[k] <= z) and k or -1
                else
                    z = math.max(z - LEAST_FALL, math.min(z, least))
                    if ground[k] < z then
                        last = k
                    elseif h[k] - z > s.deepestCut then
                        last, deep = -1, true
                    else
                        k = parent[k]
                    end
                end
            end
            if last ~= -1 then
                z, k = ground[c], parent[c]
                while k >= 0 and k ~= last do
                    z = math.max(z - LEAST_FALL, math.min(z, least))
                    ground[k] = math.min(ground[k], z)
                    k = parent[k]
                end
                cut = cut + 1
            else
                stuck[c] = deep
            end
        end
    end
    return cut, stuck
end

---The depressions deep and wide enough to hold a lake: each a set of joined cells the flood filled, its exit the
---first of them it reached, its cells by height. Every cell of one gets its index in `s.depression`. On a world with
---seas they are its steepest (the deepest for their width), up to `MAX_LAKE_SHARE` of its land with the closed lakes'
---water. Then the others deeper than a playa, those within a closed lake's basin among them.
local function depressions(s, ordered)
    local near, h, filled, order, basin, area = s.g.near, s.ground, s.filled, s.order, s.basin, s.g.area
    local sink = s.sink
    local mark, stack = s.depression, s.stack
    ffi.fill(mark, ffi.sizeof("int32_t") * s.count)
    local found = {}
    for o = 0, ordered - 1 do
        local c = order[o]
        if mark[c] == 0 and filled[c] - h[c] > FILLED then
            local id = #found + 1
            local top, members, sum, deepest, level = 1, {}, 0, 0, 0
            stack[0], mark[c] = c, id
            while top > 0 do
                top = top - 1
                local k = stack[top]
                members[#members + 1] = k
                sum = sum + area[k]
                if filled[k] - h[k] > deepest then deepest = filled[k] - h[k] end
                if filled[k] > level then level = filled[k] end
                for t = 0, 7 do
                    local m = near[k * 8 + t]
                    if m >= 0 and mark[m] == 0 and basin[m] == basin[c] and sink[m] == 0 and s.terminal[m] == 0
                        and filled[m] - h[m] > FILLED then
                        mark[m] = id
                        stack[top] = m
                        top = top + 1
                    end
                end
            end
            found[id] = { exit = c, members = members, area = sum, level = level, spill = level, deepest = deepest,
                inner = basin[c] > 0 }
        end
    end
    local room = math.huge
    if s.anySea then
        room = MAX_LAKE_SHARE * s.land
        for _, l in ipairs(s.sinks) do room = room - l.water end
    end
    local steepest = {}
    for id, d in ipairs(found) do
        if not d.inner and d.deepest >= s.lakeDepth and #d.members >= MIN_LAKE_CELLS then
            d.steep = d.deepest / math.sqrt(#d.members)
            steepest[#steepest + 1] = id
        end
    end
    table.sort(steepest, function(a, b)
        local p, q = found[a].steep, found[b].steep
        return p > q or p == q and a < b
    end)
    for _, id in ipairs(steepest) do
        local d = found[id]
        if #d.members <= room then d.holds, room = true, room - #d.members end
    end
    local kept, others = {}, {}
    for id, d in ipairs(found) do
        if d.holds or d.deepest > s.playa then
            table.sort(d.members, function(a, b) return h[a] < h[b] end)
            d.loss = 0
            for _, k in ipairs(d.members) do d.loss = d.loss + s.evap[k] end
            d.cells = #d.members
        end
        if d.holds then
            kept[#kept + 1] = d
            d.index = #kept
        else
            if d.deepest > s.playa then others[#others + 1] = d end
            found[id] = false
        end
    end
    for k = 0, s.count - 1 do
        local id = mark[k]
        mark[k] = id > 0 and found[id] and found[id].index or 0
    end
    return kept, others
end

---Sums each cell's drainage area and runoff down the receivers, from the last cell the flood ordered back to the
---first. Areas follow the receivers. Water reaching a lake's cells goes to its exit (the filled ground is near
---flat there, so its own slopes could lead past the exit), which passes on what its surface does not evaporate;
---water reaching a closed lake's water stops there, adding to its inflow. A lake's own cells (to its spill
---point) add no runoff, whether it is filled or not, so a lake closes and opens on the same inflow. A lake that
---opened in an earlier pass stays open.
local function accumulate(s, ordered, lakes)
    local order, receiver, mark, sink, basin, area = s.order, s.receiver, s.depression, s.sink, s.basin, s.g.area
    local flow, drained, runoff = s.flow, s.drained, s.runoff
    for o = 0, ordered - 1 do
        local c = order[o]
        drained[c] = area[c]
        flow[c] = (mark[c] == 0 and basin[c] == 0) and runoff[c] or 0
    end
    for _, l in ipairs(s.sinks) do l.inflow = 0 end
    for o = ordered - 1, 0, -1 do
        local c = order[o]
        local id, r = mark[c], receiver[c]
        local w = r
        if id > 0 then
            local l = lakes[id]
            if l.exit == c then
                l.inflow = flow[c]
                l.held = l.inflow < l.loss and s.opened[c] == 1
                l.closed = l.inflow < l.loss and not l.held
                flow[c] = math.max(0, l.inflow - l.loss)
            else
                w = l.exit
            end
        end
        if r >= 0 then drained[r] = drained[r] + drained[c] end
        if w >= 0 then
            flow[w] = flow[w] + flow[c]
            local into = sink[w]
            if into > 0 then s.sinks[into].inflow = s.sinks[into].inflow + flow[c] end
        end
    end
end

---A closed lake's water: its first cells (`members`, in the order it fills them), filled until their surface
---evaporates its inflow, the first one at least. Its level is the highest of them; its floor (a playa or salt
---flat where it dries) reaches `playa` above it. In a basin too deep to breach it takes `LOW_WATER_SHARE` of them at
---most (the rest sinks into the ground).
local function lower(s, l)
    local h, evap, spent = s.ground, s.evap, 0
    local most = l.low and math.max(1, LOW_WATER_SHARE * #l.members) or math.huge
    l.water, l.level = 0, -math.huge
    for i, k in ipairs(l.members) do
        if i > 1 and (spent + evap[k] > l.inflow or i > most) then break end
        spent = spent + evap[k]
        l.level, l.water = math.max(l.level, h[k]), i
    end
    l.level = math.min(l.spill, l.level)
    l.floor = l.level + s.playa
end

---Each channel's valley: its bed's height at the cell's centre (`bed`), its half-width (`halfWidth`, radians; 0
---where no valley is cut) and the cell its channel runs to (`channelTo`, -1 for none), and its depth (`depth`, `h`
---below its ground; below 0 where its floor fills a hollow). The readers carve the ground toward each channel's bed
---across its width (include/planet_channels). Last how flat the land round it lies (`flat`, 0..15/16 in sixteenths).
---- Implicit steps of stream-power incision over the filled ground (Braun & Willett 2013, n = 1), receivers first so
---  a step is stable at any size, cut each channel's bed toward its receiver's by `f / (1 + f)`, `f` growing with its
---  drainage area's square root over its link's length, never below `MIN_CHANNEL_SLOPE`'s fall to its receiver.
---  The sea's, lakes' and closed lakes' cells hold their level.
---- Nothing balances the cutting (no uplift), so a big river's cut reaches the whole height above its sea; a valley
---  takes at most `RELIEF_SHARE` of the relief round it and eases toward `MAX_VALLEY_DEPTH`, and its walls stand no
---  steeper than `MAX_WALL`.
---- A breach is part of its valley's depth: the river cuts on below it only as far as a valley gets.
---- Its beds fall down every channel: a bed below its receiver's (in what a breach leaves) is raised to it, its
---  valley's floor filling the hollow as sediment would.
local function carve(s, ordered, lake, look)
    local count, order, receiver, filled, drained = s.count, s.order, s.receiver, s.filled, s.drained
    local near, dist = s.g.near, s.g.dist
    local h, sea = s.h, s.terminal
    local depth = ffi.new("double[?]", count)
    local bed = ffi.new("double[?]", count)
    local halfWidth = ffi.new("float[?]", count)
    local flat = ffi.new("float[?]", count)
    local channelTo = ffi.new("int32_t[?]", count)
    for c = 0, count - 1 do bed[c], channelTo[c] = lake[c] > 0 and s.ground[c] or h[c], -1 end
    local k = STREAM_POWER * (look.erodibility or 0)
    if k <= 0 then return depth, bed, halfWidth, channelTo, flat end
    local radii = 0.012 * (look.relief or 1) -- planet radii a unit of `h`
    local cellArea = 4 * math.pi / count
    local cellSize = math.sqrt(cellArea)
    local z = ffi.new("double[?]", count)
    for c = 0, count - 1 do z[c] = filled[c] end
    -- Each cell's share a step, from its area and its link's length, and the least it stands above its receiver.
    local f = ffi.new("double[?]", count)
    local rise = ffi.new("double[?]", count)
    local slopeScale = MIN_CHANNEL_SLOPE / radii
    for o = 0, ordered - 1 do
        local c = order[o]
        local r = receiver[c]
        if r >= 0 and lake[c] == 0 then
            local length = cellSize
            for t = 0, 7 do
                if near[c * 8 + t] == r then length = dist[c * 8 + t] break end
            end
            f[c] = k * math.sqrt(drained[c] / cellArea) * cellSize / length
            rise[c] = slopeScale * length / math.sqrt(math.max(drained[c] / cellArea, 1))
        end
    end
    for _ = 1, CARVE_STEPS do
        for o = 0, ordered - 1 do
            local c = order[o]
            local fc = f[c]
            if fc > 0 then
                local zr = z[receiver[c]]
                z[c] = math.max((z[c] + fc * zr) / (1 + fc), math.min(filled[c], zr + rise[c]))
            end
        end
        if s.yield then s.yield() end
    end
    -- The relief round each cell: its ground's span over its neighbours, then theirs, the sea's floor at its level.
    local least = s.anySea and 0.5 or -math.huge
    local lo, hi = ffi.new("double[?]", count), ffi.new("double[?]", count)
    for c = 0, count - 1 do
        local a, b = h[c], h[c]
        for t = 0, 7 do
            local m = near[c * 8 + t]
            if m >= 0 then a, b = math.min(a, h[m]), math.max(b, h[m]) end
        end
        lo[c], hi[c] = math.max(a, least), math.max(b, least)
    end
    if s.yield then s.yield() end
    local cap = MAX_VALLEY_DEPTH / radii
    local channelArea = CHANNEL_CELLS * cellArea
    local widest = MAX_HALF_WIDTH * cellSize
    for o = 0, ordered - 1 do
        local c = order[o]
        local r = receiver[c]
        -- A channel: enough drainage, on land, and not a link within a lake (a lake's outlet runs on to its river).
        if r >= 0 and drained[c] >= channelArea and sea[c] == 0 and not (lake[c] > 0 and lake[r] > 0) then
            local a, b = lo[c], hi[c]
            for t = 0, 7 do
                local m = near[c * 8 + t]
                if m >= 0 then a, b = math.min(a, lo[m]), math.max(b, hi[m]) end
            end
            local cut = lake[c] > 0 and 0 or filled[c] - z[c]
            local breached = math.max(0, h[c] - filled[c])
            local want = math.min(cut > 0 and cap * (1 - math.exp(-cut / cap)) or 0, RELIEF_SHARE * (b - a),
                math.max(0, cap - breached))
            local even = Math.Saturate((STEEP_RELIEF - (b - a) * radii) / (STEEP_RELIEF - FLAT_RELIEF))
            even = even * even * (3 - 2 * even)
            flat[c] = math.floor(15 * even + 0.5) / 16
            local wall = MAX_WALL + (MAX_FLAT_WALL - MAX_WALL) * even
            local half = VALLEY_WIDTH * math.sqrt(drained[c]) * (1 + FLAT_WIDER * even)
            half = math.min(widest, math.max(half, (breached + want) * radii / wall))
            want = math.max(0, math.min(want, half * wall / radii - breached))
            -- Its bed: below the filled ground (a lake's level at its outlet), and above its receiver's by at least
            -- the channel's gentlest fall, so a big river's bed climbs inland from its mouth; but no higher than the
            -- filled ground, over which it barely falls: summed along a plain, that fall would stand it on a dike.
            local b0 = lake[c] > 0 and s.ground[c] or filled[c] - want
            bed[c] = math.max(b0, bed[r] + LEAST_FALL, math.min(bed[r] + rise[c], filled[c]))
            -- On a world with seas no valley cuts its land below them (a river ends at its sea's level).
            if s.anySea and h[c] >= 0.5 then bed[c] = math.max(bed[c], 0.5 + 1e-5) end
            half = math.min(widest, math.max(half, FILL_RUN * (bed[c] - h[c]) * radii))
            halfWidth[c], channelTo[c] = half, r
        end
    end
    for c = 0, count - 1 do depth[c] = channelTo[c] >= 0 and h[c] - bed[c] or 0 end
    return depth, bed, halfWidth, channelTo, flat
end

---The solve's body, yielding (if `yield`) between slices.
local function solve(job)
    local look, n, yield = job.look, job.n, job.yield
    local g = PlanetDrainage.grid(n, yield)
    if yield then yield() end
    local started = os.clock()
    local count = g.count
    local h = job.heights
    local relief = 0.012 * (look.relief or 1)
    local s = {
        g = g, count = count, h = h, yield = yield, sinks = {},
        ground = ffi.new("double[?]", count), parent = ffi.new("int32_t[?]", count), -- `h` as breached
        deepestCut = MAX_VALLEY_DEPTH / relief,
        lakeDepth = MIN_LAKE_DEPTH / relief, playa = PLAYA_DEPTH / relief,
        filled = ffi.new("double[?]", count), receiver = ffi.new("int32_t[?]", count),
        order = ffi.new("int32_t[?]", count), closed = ffi.new("uint8_t[?]", count),
        terminal = ffi.new("uint8_t[?]", count), sink = ffi.new("int32_t[?]", count),
        basin = ffi.new("int32_t[?]", count), opened = ffi.new("uint8_t[?]", count),
        depression = ffi.new("int32_t[?]", count), stack = ffi.new("int32_t[?]", count),
        hp = ffi.new("double[?]", count + 1), hc = ffi.new("int32_t[?]", count + 1),
        flow = ffi.new("double[?]", count), drained = ffi.new("double[?]", count),
        runoff = ffi.new("double[?]", count), evap = ffi.new("double[?]", count),
    }
    local ground = s.ground
    ffi.copy(ground, h, ffi.sizeof("double") * count)
    local anySea, sea = false, 0
    if (look.ocean or 0) > 0 then
        for k = 0, count - 1 do
            if h[k] < 0.5 then s.terminal[k], anySea, sea = 1, true, sea + 1 end
        end
    end
    s.anySea, s.land = anySea, count - sea
    local rain = job.rain or PlanetDrainage.rain(look)
    local x, y, z, area = g.x, g.y, g.z, g.area
    for k = 0, count - 1 do
        local r, e = rain(x[k], y[k], z[k], k)
        s.runoff[k], s.evap[k] = r * area[k], e * area[k]
    end
    -- Closed lakes are the sinks of the next pass, their basins draining into their water over the ground; a
    -- lake whose inflow then fills it opens again, for good. Passes until no lake closes or opens and no hollow is
    -- left to breach.
    local ordered, lakes, others, passes, settled = 0, {}, {}, 0, false
    for pass = 1, MAX_PASSES do
        passes = pass
        ffi.fill(s.sink, ffi.sizeof("int32_t") * count)
        ffi.fill(s.basin, ffi.sizeof("int32_t") * count)
        for i, l in ipairs(s.sinks) do
            for _, k in ipairs(l.members) do s.basin[k] = i end
            for w = 1, l.water do s.sink[l.members[w]] = i end
        end
        local root
        ordered, root = flood(s)
        if yield then yield() end
        lakes, others = depressions(s, ordered)
        accumulate(s, ordered, lakes)
        if yield then yield() end
        local cut, stuck = 0, {}
        if pass < MAX_PASSES then cut, stuck = breach(s, ordered) end
        local changed, kept = cut > 0, {}
        for _, l in ipairs(s.sinks) do
            if not l.low and l.spill < math.huge and l.inflow >= l.loss then
                for _, k in ipairs(l.members) do s.opened[k] = 1 end
                changed = true
            elseif not (l.low and s.opened[l.members[1]] == 1) then -- else a lake that opened covers its basin
                lower(s, l)
                kept[#kept + 1] = l
            end
        end
        for _, l in ipairs(lakes) do
            if l.closed then
                lower(s, l)
                kept[#kept + 1] = l
                changed = true
            end
        end
        -- What no breach drains: basins with a drainage of their own.
        for _, l in ipairs(others) do
            local deep = stuck[l.members[1]]
            if deep or deep == false and cut == 0 then
                l.low, l.closed, l.inflow = true, true, 0
                for _, k in ipairs(l.members) do s.opened[k] = 0 end
                lower(s, l)
                kept[#kept + 1] = l
                changed = true
            end
        end
        if root >= 0 then
            -- No sea: the world ends in its lowest basin, filled in the flood's order from its lowest cell until
            -- its surface evaporates its inflow; its floor is the cells the flood reaches next below it.
            local members, spent, top, inflow = {}, 0, ground[root], s.flow[root]
            for o = 0, ordered - 1 do
                local k = s.order[o]
                if o > 0 and spent + s.evap[k] > inflow then break end
                spent, top, members[o + 1] = spent + s.evap[k], math.max(top, ground[k]), k
            end
            for o = #members, ordered - 1 do
                local k = s.order[o]
                if s.filled[k] > top + s.playa then break end
                members[o + 1] = k
            end
            local terminal = { level = ground[root], spill = math.huge, closed = true, exit = root, members = members,
                inflow = inflow, loss = 0, area = 0 }
            lower(s, terminal)
            for w = 1, terminal.water do
                terminal.loss, terminal.area = terminal.loss + s.evap[members[w]], terminal.area + area[members[w]]
            end
            terminal.cells = terminal.water
            kept[#kept + 1] = terminal
            changed = true
        end
        s.sinks = kept
        if not changed then
            settled = true
            break
        end
    end
    -- The lakes: the closed ones' water and floors, the open ones' filled depressions.
    local lake = ffi.new("int32_t[?]", count)
    local all = {}
    for _, l in ipairs(lakes) do
        if not l.closed then
            all[#all + 1] = l
            for _, k in ipairs(l.members) do lake[k] = #all end
        end
    end
    for _, l in ipairs(s.sinks) do
        all[#all + 1] = l
        for _, k in ipairs(l.members) do
            if ground[k] <= l.floor then lake[k] = #all end
        end
    end
    for _, l in ipairs(all) do l.members, l.deepest, l.index, l.inner, l.holds = nil, nil, nil, nil, nil end
    local depth, bed, halfWidth, channelTo, flat = carve(s, ordered, lake, look)
    job.map = {
        n = n, count = count, h = h, filled = s.filled, receiver = s.receiver, order = s.order, ordered = ordered,
        area = s.drained, flow = s.flow, lake = lake, depth = depth, bed = bed, halfWidth = halfWidth, flat = flat,
        channelTo = channelTo, lakes = all, sea = anySea, molten = (look.lava or 0) > 0, terminal = s.terminal,
        sink = s.sink, passes = passes, settled = settled,
        seconds = os.clock() - started,
    }
    return job.map
end

---The heights (by cell) from `PlanetHeight`'s reads of each face (`n` texels a side), as an array.
---@param patches table[] each face's read (`PlanetHeight.poll` or `readNow`)
---@param n integer
---@return ffi.cdata*
function PlanetDrainage.heightsFrom(patches, n)
    local h = ffi.new("double[?]", 6 * n * n)
    for face = 1, 6 do
        local heights = patches[face].heights
        local base = (face - 1) * n * n
        for c = 0, n * n - 1 do h[base + c] = heights[c + 1] end
    end
    return h
end

---How active a lava world's ground is (by cell, 0..1), from `PlanetHeight`'s reads of it without its drainage: what
---its springs pour out by. nil for any other world.
---@param look PlanetLookValues
---@param patches table[]
---@param n integer
---@return ffi.cdata*|nil
function PlanetDrainage.activityFrom(look, patches, n)
    if (look.lava or 0) <= 0 then return nil end
    local a = ffi.new("float[?]", 6 * n * n)
    for face = 1, 6 do
        local active = patches[face].water
        local base = (face - 1) * n * n
        for c = 0, n * n - 1 do a[base + c] = active[c + 1] end
    end
    return a
end

---What a world's rivers are fed by, from its reads: a lava world's springs, else nil (its rain).
local function fedBy(look, patches, n)
    local activity = PlanetDrainage.activityFrom(look, patches, n)
    return activity and PlanetDrainage.springs(look, activity)
end

---Solves the drainage of a world of look `look` from its cells' heights now, in one go: for tests and tools.
---@param look PlanetLookValues
---@param heights ffi.cdata* by cell (`heightsFrom`)
---@param n integer|nil cells a face's side (default `PlanetDrainage.N`)
---@param rain function|nil runoff and evaporation by direction (default `PlanetDrainage.rain(look)`)
---@return PlanetDrainageMap
function PlanetDrainage.solve(look, heights, n, rain)
    return solve({ look = look, heights = heights, n = n or PlanetDrainage.N, rain = rain })
end

---Starts making the drainage of a world of look `look`: its heights are read from the GPU, then it is solved a
---slice at a time. Advance it with `update`, once a frame.
---@param look PlanetLookValues
---@param n integer|nil
---@param rain function|nil
---@return table request
function PlanetDrainage.request(look, n, rain)
    local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")
    n = n or PlanetDrainage.N
    local request = { look = look, n = n, rain = rain, reads = {} }
    for face = 1, 6 do
        request.reads[face] = PlanetHeight.request(look, face, { x = 0, y = 0, w = 1, h = 1 }, n, math.pi / 2 / n)
    end
    return request
end

---Advances a request by its reads or by its solve for up to `seconds`; its map once done, else nil; false if its
---heights could not be read.
---@param request table from `request`
---@param seconds number
---@return PlanetDrainageMap|false|nil
function PlanetDrainage.update(request, seconds)
    if request.map ~= nil then return request.map end
    if not request.job then
        local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")
        local patches = {}
        for face, read in ipairs(request.reads) do
            local result = PlanetHeight.poll(read)
            if result == false then
                request.map = false
                return false
            end
            if not result then return nil end
            patches[face] = result
        end
        local rain = request.rain or fedBy(request.look, patches, request.n)
        local job = { look = request.look, n = request.n, rain = rain,
            yield = coroutine.yield,
            heights = PlanetDrainage.heightsFrom(patches, request.n) }
        job.thread = coroutine.create(function() return solve(job) end)
        request.job = job
        return nil
    end
    local deadline = os.clock() + seconds
    repeat
        local ok, err = coroutine.resume(request.job.thread)
        if not ok then
            Log.Error("PlanetDrainage: %s", tostring(err))
            request.map = false
            return false
        end
        if coroutine.status(request.job.thread) == "dead" then
            request.map = request.job.map
            return request.map
        end
    until os.clock() >= deadline
    return nil
end

-- Seconds of each frame a world's solve takes while it is materialized in a task (a load), as its bake's slices.
PlanetDrainage.SLICE_SECONDS = 0.025

---Solves the drainage of a world of look `look` for its height readers (`PlanetChannelMap`), once
---a look, before its surface is baked, so its valleys never pop in. Run in a task (a load), the heights are read
---and the map solved a slice of each frame at a time (`SLICE_SECONDS`) while the frames go on; outside one, at
---once. A world without drainage (`wanted`) has none to solve.
---@param look PlanetLookValues
---@return PlanetDrainageMap|nil map Its map, unless it was solved before and nobody holds it (`mapOf`)
function PlanetDrainage.prepare(look)
    local PlanetChannelMap = require("Modules.CelestialObjects.PlanetChannelMap")
    if not PlanetDrainage.wanted(look) then return nil end
    if PlanetChannelMap.has(look) then return PlanetChannelMap.map(look) end
    local FrameScheduler = require("Shared.Tools.FrameScheduler")
    local map
    if FrameScheduler:inTask() then
        local request = PlanetDrainage.request(look)
        map = PlanetDrainage.update(request, PlanetDrainage.SLICE_SECONDS)
        while map == nil do
            FrameScheduler:nextFrame()
            map = PlanetDrainage.update(request, PlanetDrainage.SLICE_SECONDS)
        end
    else
        local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")
        local n, patches = PlanetDrainage.N, {}
        for face = 1, 6 do
            patches[face] = PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, n, math.pi / 2 / n)
            if not patches[face] then map = false break end
        end
        if map ~= false then
            map = PlanetDrainage.solve(look, PlanetDrainage.heightsFrom(patches, n), n, fedBy(look, patches, n))
        end
    end
    if not map then
        Log.Warn("PlanetDrainage: a world's heights could not be read; it is drawn without valleys")
        return nil
    end
    PlanetChannelMap.set(look, map)
    return map
end

---The solved map of a world of look `look` for one who reads its cells (a test, a tool): solved again when
---nobody has held it since.
---@param look PlanetLookValues
---@return PlanetDrainageMap|nil map Nil for a world without drainage
function PlanetDrainage.mapOf(look)
    local map = PlanetDrainage.prepare(look)
    if map then return map end
    require("Modules.CelestialObjects.PlanetChannelMap").clear(look)
    return PlanetDrainage.prepare(look)
end

return PlanetDrainage
