-- Terran planets' drainage (`PlanetDrainage`), by planet type: each world's look drawn by its type's rules, its
-- heights read back over the drainage's cube and solved.
-- - every land cell drains to the sea or to a closed basin, each down the filled ground (no cycles, nothing
--   flows up it);
-- - no river stands over the ground that is there, on a dike across a hollow;
-- - a lake lies in a depression, at or below its spill point; a closed one's inflow does not fill it (but in a
--   basin too deep to breach, whose water is kept low), an open one's does;
-- - rivers cross the cube's edges, and its edges hold no more lakes than its faces' middles;
-- - the big basins' river networks (Strahler order 4 and up), averaged over a type's worlds, follow Earth's:
--   Horton's bifurcation ratio (3..5 streams of an order to one of the next, Strahler 1957; down to 2.7 here, as
--   a coarse grid's four or five orders sit at the low end) and, on wet worlds, Hack's law (main stream length
--   ~ area^0.45..0.65; Hack 1957, Mueller 1973, Rigon et al. 1996);
-- - lakes held open (their inflow about their loss) stay a few;
-- - valleys are wide on flat land and narrow between hills;
-- - a river that runs keeps its water down its course: it does not thin where a dry valley joins it;
-- - a wet world's lakes cover a few hundredths of its land, and a dry one ends in many closed basins;
-- - a world without rain (Barren, Lava) has no drainage;
-- - solved a slice a frame (`request`, `update`), a world comes out as solved in one go.
-- With LTHEORY_DRAINAGE_SHOTS=<dir>, each type's first world's map is saved there as an equirectangular image:
-- sea, ground by height, rivers by drainage area (blue where they run, brown dry beds), lakes, closed lakes' dry
-- floors (playas).
local Application       = require('States.Application')
local PlanetDrainage    = require('Modules.CelestialObjects.PlanetDrainage')
local PlanetHeight      = require('Modules.CelestialObjects.PlanetHeight')
local PlanetLook        = require('Modules.CelestialObjects.PlanetLook')
local PlanetChannelMap = require('Modules.CelestialObjects.PlanetChannelMap')
local GenerationContext = require('Modules.CelestialObjects.Managers.UniverseManager.GenerationContext')
local ffi               = require('ffi')

-- How many times as wide a valley on flat land is, at least, as one between hills that drains as much.
local WIDER = 1.5
-- How far (`h`) a bed may stand over its filled ground: the centimetre a cell it climbs across a plain, some 10 m
-- over a whole continent's. And (metres on an Earth) over the ground itself: a hollow shallower than a playa.
local DIKE, GROUND_DIKE = 1.5e-4, 60

-- The texels a side of each face the ground between the cells is read at, and how far (`h`) a lake's inlet may lie
-- under the sea's level.
local FINE_N = 512
local SUNK = 5e-4

---@class PlanetDrainageTest: Application
local PlanetDrainageTest = Subclass('PlanetDrainageTest', Application)

-- The worlds solved: their type, the temperature their look is drawn for (K), their name here, whether they
-- are wet (rivers that run, open lakes) and humid (rain over most of their evaporation, as Earth's wetter lands).
local TYPES = {
    { type = "Terran", temperature = 288, name = "Terran", wet = true, humid = true },
    { type = "Ocean", temperature = 288, name = "Ocean", wet = true, humid = true },
    { type = "Rocky", temperature = 288, name = "Rocky", wet = true },
    { type = "Rocky", temperature = 220, name = "ColdRocky" },
    { type = "Desert", temperature = 288, name = "Desert" },
}
local DRY_TYPES = { "Barren" }
local SEEDS = { 1, 2, 3 }
local N = PlanetDrainage.N
-- A channel drains at least this many cells' area.
local CHANNEL_CELLS = 8
-- Hack's law is fitted over channels draining at least this many channels' least area.
local HACK_FROM = 4
-- Networks are measured in the basins whose rivers reach this Strahler order (as Horton's and Hack's were):
-- a coast's many short streams are basins of their own, not a network's sources.
local BIG_ORDER = 4
-- A world's network is measured with this many big basins at least; an ocean world's islands may have none.
local MIN_BASINS = 5
-- Lakes are compared between the cube's edges and its faces' middles on worlds with this many lakes at least.
local MIN_LAKES = 20

function PlanetDrainageTest:onInit()
    self.passed, self.failed, self.frame = 0, 0, 0
end

function PlanetDrainageTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlanetDrainageTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("PlanetDrainageTest: FAILED: %s", text)
    end
    return ok
end

---A planet of `planetType` at `seed` and `temperature`: its look as its type's rules draw it.
local function lookOf(planetType, seed, temperature)
    local rng = RNG.Create(seed * 7919 + #planetType)
    local body = PlanetLook.body(nil, planetType)
    local context = GenerationContext()
    context:set("planetType", planetType)
    context:set("temperature", temperature)
    context:set("planetSize", 8)
    return PlanetLook.draw(rng, body.look or {}, context, planetType)
end

---A world's heights by cell, read now, and the reads they are from.
local function heightsOf(look)
    local patches = {}
    for face = 1, 6 do
        local read = PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, N, math.pi / 2 / N)
        if not read then return nil end
        patches[face] = read
    end
    return PlanetDrainage.heightsFrom(patches, N), patches
end

---The slope of the least-squares line through `xs`, `ys`.
local function slope(xs, ys)
    local n, sx, sy, sxx, sxy = #xs, 0, 0, 0, 0
    for i = 1, n do
        sx, sy = sx + xs[i], sy + ys[i]
        sxx, sxy = sxx + xs[i] * xs[i], sxy + xs[i] * ys[i]
    end
    local d = n * sxx - sx * sx
    return d ~= 0 and (n * sxy - sx * sy) / d or 0
end

---A map's river network in its big basins: Hack's exponent, the bifurcation ratio and its orders' stream counts;
---the channels crossing a face's edge, over the whole world.
local function network(map, g)
    local count, receiver, order, area = map.count, map.receiver, map.order, map.area
    local channel = CHANNEL_CELLS * 4 * math.pi / count
    local near, dist = g.near, g.dist
    -- Each cell's main stream upstream (by its largest donor) and its length.
    local bestArea, length = ffi.new("double[?]", count), ffi.new("double[?]", count)
    -- Strahler's orders: each cell's highest donor order and how many donors reach it.
    local top, tops, strahler = ffi.new("int32_t[?]", count), ffi.new("int32_t[?]", count),
        ffi.new("int32_t[?]", count)
    local xs, ys, hackCells, crossing = {}, {}, {}, 0
    local n2 = map.n * map.n
    for o = map.ordered - 1, 0, -1 do
        local c = order[o]
        local r = receiver[c]
        if area[c] >= channel then
            strahler[c] = tops[c] >= 2 and top[c] + 1 or math.max(1, top[c])
            if area[c] >= HACK_FROM * channel then
                xs[#xs + 1], ys[#ys + 1] = math.log(area[c]), math.log(math.max(1e-9, length[c]))
                hackCells[#xs] = c
            end
        end
        if r >= 0 then
            local d = 0
            for t = 0, 7 do
                if near[r * 8 + t] == c then d = dist[r * 8 + t] end
            end
            if area[c] > bestArea[r] then bestArea[r], length[r] = area[c], length[c] + d end
            if strahler[c] > 0 then
                if strahler[c] > top[r] then
                    top[r], tops[r] = strahler[c], 1
                elseif strahler[c] == top[r] then
                    tops[r] = tops[r] + 1
                end
            end
            if area[c] >= channel and math.floor(c / n2) ~= math.floor(r / n2) then crossing = crossing + 1 end
        end
    end
    -- Each cell's basin: the cell it ends at, flowing into the sea or a closed lake's water (or the lowest cell).
    local outlet, ordered = ffi.new("int32_t[?]", count), ffi.new("uint8_t[?]", count)
    for o = 0, map.ordered - 1 do ordered[order[o]] = 1 end
    for o = 0, map.ordered - 1 do
        local c = order[o]
        local r = receiver[c]
        outlet[c] = (r < 0 or ordered[r] == 0) and c or outlet[r]
    end
    -- Streams of each order in the big basins: the cells of that order flowing into a cell of another (or none).
    local streams, big = {}, 0
    for o = 0, map.ordered - 1 do
        local c = order[o]
        local s = strahler[c]
        if s > 0 and strahler[outlet[c]] >= BIG_ORDER then
            local r = receiver[c]
            if r < 0 or ordered[r] == 0 or strahler[r] ~= s then streams[s] = (streams[s] or 0) + 1 end
            if outlet[c] == c then big = big + 1 end
        end
    end
    -- Hack's law over the big basins' channels.
    local hx, hy = {}, {}
    for i, c in ipairs(hackCells) do
        if strahler[outlet[c]] >= BIG_ORDER then hx[#hx + 1], hy[#hy + 1] = xs[i], ys[i] end
    end
    local logSum, ratios = 0, 0
    for k = 1, #streams - 1 do
        if (streams[k + 1] or 0) >= 3 then
            logSum, ratios = logSum + math.log(streams[k] / streams[k + 1]), ratios + 1
        end
    end
    return {
        hack = slope(hx, hy), bifurcation = ratios > 0 and math.exp(logSum / ratios) or 0, streams = streams,
        crossing = crossing, channel = channel, basins = big,
    }
end

---A map's land, lakes and closed basins (shares of its land), its lakes' cells at the faces' edges and middles.
local function waters(map, g)
    local count, h, lake, lakes, area = map.count, map.h, map.lake, map.lakes, g.area
    local n = map.n
    local land, lakeArea, edgeLake, edgeLand, midLake, midLand = 0, 0, 0, 0, 0, 0
    for k = 0, count - 1 do
        if not map.sea or h[k] >= 0.5 then
            land = land + area[k]
            local c = k % (n * n)
            local i, j = c % n, math.floor(c / n)
            local edge = i < 3 or j < 3 or i >= n - 3 or j >= n - 3
            local mid = i >= n / 4 and i < 3 * n / 4 and j >= n / 4 and j < 3 * n / 4
            local id = lake[k]
            local wet = id > 0 and h[k] <= lakes[id].level
            if wet then lakeArea = lakeArea + area[k] end
            if edge then
                edgeLand = edgeLand + 1
                if id > 0 then edgeLake = edgeLake + 1 end
            elseif mid then
                midLand = midLand + 1
                if id > 0 then midLake = midLake + 1 end
            end
        end
    end
    -- Closed basins: what drains into each closed lake's water, and the water.
    local closedCount, basins = 0, {}
    for _, l in ipairs(lakes) do
        if l.closed then closedCount = closedCount + 1 end
    end
    for k = 0, count - 1 do
        local into = map.sink[k]
        if into > 0 then basins[into] = (basins[into] or 0) + area[k] end
    end
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        local r = map.receiver[c]
        local into = r >= 0 and map.sink[r] or 0
        if into > 0 then basins[into] = basins[into] + map.area[c] end
    end
    local closedArea, largest = 0, 0
    for _, a in pairs(basins) do
        closedArea, largest = closedArea + a, math.max(largest, a)
    end
    return {
        land = land, lakes = lakeArea / math.max(land, 1e-12), closed = closedArea / math.max(land, 1e-12),
        closedCount = closedCount, largest = largest / math.max(land, 1e-12),
        edge = edgeLake / math.max(edgeLand, 1), mid = midLake / math.max(midLand, 1),
    }
end

---Saves a map as an equirectangular image to `path`.
local function save(map, look, wet, channel, path)
    local w, hgt = 1024, 512
    local data = ffi.new("uint8_t[?]", w * hgt * 4)
    local h, lake, lakes, area, flow = map.h, map.lake, map.lakes, map.area, map.flow
    for py = 0, hgt - 1 do
        local lat = math.pi / 2 - (py + 0.5) / hgt * math.pi
        for px = 0, w - 1 do
            local lon = (px + 0.5) / w * 2 * math.pi - math.pi
            local x, y, z = math.cos(lat) * math.cos(lon), math.sin(lat), math.cos(lat) * math.sin(lon)
            local k = PlanetDrainage.cellOf(map.n, x, y, z)
            local r, g, b
            local id = lake[k]
            if map.sea and h[k] < 0.5 then
                r, g, b = 20, 40, 90
            elseif id > 0 and h[k] <= lakes[id].level then
                if lakes[id].closed then r, g, b = 40, 170, 160 else r, g, b = 70, 150, 235 end
            elseif id > 0 and lakes[id].closed and h[k] <= lakes[id].floor then
                r, g, b = 228, 218, 190
            else
                local v = math.min(1, math.max(0, (h[k] - 0.5) * 4))
                r, g, b = 70 + 150 * v, 66 + 140 * v, 58 + 120 * v
                if area[k] >= channel then
                    local s = math.min(1, 0.35 + 0.18 * math.log(area[k] / channel))
                    local cr, cg, cb = 150, 90, 40
                    if wet and flow[k] > 0 then cr, cg, cb = 30, 90, 255 end
                    r, g, b = r + (cr - r) * s, g + (cg - g) * s, b + (cb - b) * s
                end
            end
            local o = (py * w + px) * 4
            data[o], data[o + 1], data[o + 2], data[o + 3] = r, g, b, 255
        end
    end
    local tex = Tex2D.Create(w, hgt, TexFormat.RGBA8)
    tex:setDataBytes(Bytes.FromData(ffi.cast("uint8_t*", data), w * hgt * 4), PixelFormat.RGBA, DataFormat.U8)
    tex:save(path)
end

---Checks one solved world.
function PlanetDrainageTest:checkWorld(name, seed, look, map, wet, humid)
    local g = PlanetDrainage.grid(map.n)
    local count, filled, receiver, h = map.count, map.filled, map.receiver, map.h
    local up, seaCells = 0, 0
    for k = 0, count - 1 do
        if map.terminal[k] == 1 or map.sink[k] > 0 then seaCells = seaCells + 1 end
    end
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        local r = receiver[c]
        if r >= 0 and filled[r] >= filled[c] then up = up + 1 end
    end
    local label = string.format("%s seed %d", name, seed)
    self:check(map.ordered + seaCells == count, "%s: every cell drains to the sea or a closed lake (%d of %d cells "
        .. "besides their water)", label, map.ordered, count - seaCells)
    self:check(up == 0, "%s: every cell flows down the filled ground, so no cycles (%d do not)", label, up)
    -- The order sums areas and discharges in one pass: each cell's receiver must come before it.
    local at, late = ffi.new("int32_t[?]", count), 0
    for k = 0, count - 1 do at[k] = -1 end
    for o = 0, map.ordered - 1 do at[map.order[o]] = o end
    for o = 0, map.ordered - 1 do
        local r = receiver[map.order[o]]
        if r >= 0 and at[r] > o then late = late + 1 end
    end
    self:check(late == 0, "%s: every cell's receiver comes before it in the order (%d do not)", label, late)
    -- The carved ground (the ground less the valleys) falls down every channel; the deepest valley is logged in
    -- metres on an Earth-sized world.
    local channelArea = CHANNEL_CELLS * 4 * math.pi / count
    local rising, links, deepest, highest, over = 0, 0, 0, 0, 0
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        local r = receiver[c]
        deepest = math.max(deepest, map.depth[c])
        if map.channelTo[c] >= 0 and map.lake[c] == 0 then
            highest = math.max(highest, map.h[c] - map.depth[c] - map.filled[c])
            over = math.max(over, -map.depth[c])
        end
        if r >= 0 and map.area[c] >= channelArea and map.lake[c] == 0 then
            links = links + 1
            if map.h[r] - map.depth[r] > map.h[c] - map.depth[c] + 1e-9 then rising = rising + 1 end
        end
    end
    local metres = 0.012 * (look.relief or 1) * 6371000
    Log.Info("PlanetDrainageTest: %s: deepest valley %.0f m (on an Earth)", label, deepest * metres)
    self:check(rising <= 0.01 * links, "%s: the carved ground falls down its channels (%d of %d links rise)", label,
        rising, links)
    self:check(highest <= DIKE, "%s: no river's bed stands over its filled ground (%.2g over at most)", label, highest)
    self:check(over * metres <= GROUND_DIKE, "%s: no river stands on a dike (%.0f m over its ground at most)", label,
        over * metres)
    local badLevel, badBalance, held = 0, 0, 0
    for _, l in ipairs(map.lakes) do
        if l.level > l.spill + 1e-12 then badLevel = badLevel + 1 end
        if l.held then held = held + 1 end
        if l.spill < math.huge and not l.held and not l.low and l.closed ~= (l.inflow < l.loss) then
            badBalance = badBalance + 1
        end
    end
    self:check(badLevel == 0 and badBalance == 0,
        "%s: lakes at or below their spill points (%d not), closed where their inflow fails (%d not)", label,
        badLevel, badBalance)
    -- Lakes held open (their inflow about their loss, they filled in an earlier pass) stay a few.
    self:check(held <= 0.15 * #map.lakes, "%s: %d of %d lakes held open", label, held, #map.lakes)
    -- A river runs on as wide as it came, where its water does and its valley has room for it.
    local river = PlanetChannelMap.widths(map)
    local running, thinner = 0, 0
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        local to = map.channelTo[c]
        if river[c] > 0 and to >= 0 and map.channelTo[to] >= 0 and map.flow[to] >= map.flow[c] then
            running = running + 1
            if river[to] < 0.7 * math.min(river[c], 0.1 * map.halfWidth[to]) then thinner = thinner + 1 end
        end
    end
    self:check(thinner <= 0.01 * running, "%s: rivers keep their water down their course (%d of %d links thin)", label,
        thinner, running)
    -- On flat land a valley is wide for the ground it drains, between hills narrow.
    local wide, counted = { 0, 0 }, { 0, 0 }
    for c = 0, map.count - 1 do
        local side = map.flat[c] >= 0.75 and 1 or map.flat[c] == 0 and 2
        if map.channelTo[c] >= 0 and side and map.depth[c] >= 0 then
            wide[side] = wide[side] + map.halfWidth[c] / math.sqrt(map.area[c])
            counted[side] = counted[side] + 1
        end
    end
    if counted[1] > 50 and counted[2] > 50 then
        local more = wide[1] / counted[1] / (wide[2] / counted[2])
        self:check(more >= WIDER, "%s: valleys are wider on flat land than between hills (%.1f times, %d and %d cells)",
            label, more, counted[1], counted[2])
    end
    local net = network(map, g)
    local w = waters(map, g)
    local orders = {}
    for k, s in ipairs(net.streams) do orders[k] = tostring(s) end
    local openCount, lowCount = 0, 0
    for _, l in ipairs(map.lakes) do
        if not l.closed then openCount = openCount + 1 end
        if l.low then lowCount = lowCount + 1 end
    end
    Log.Info("PlanetDrainageTest: %s (sea %.2f, rain %.2f, evaporation %.2f): solved in %.2f s (%d passes%s); "
        .. "%d big basins: Hack %.3f, "
        .. "bifurcation %.2f (streams by order %s); %d channels cross the faces' edges; lakes %.3f of the land "
        .. "(%d open, %d closed, %d of them in basins too deep to breach), closed basins %.3f "
        .. "(largest %.3f); lake cells at the edges %.4f, middles %.4f",
        label, look.ocean or 0, look.rain, look.evaporation, map.seconds, map.passes,
        map.settled and "" or ", unsettled", net.basins, net.hack, net.bifurcation, table.concat(orders, "/"),
        net.crossing, w.lakes, openCount, w.closedCount, lowCount, w.closed, w.largest, w.edge, w.mid)
    if net.basins >= MIN_BASINS then
        self:check(net.crossing > 0, "%s: rivers cross the cube's edges (%d)", label, net.crossing)
    end
    if #map.lakes >= MIN_LAKES then
        self:check(w.edge <= 2.5 * w.mid + 0.01,
            "%s: the cube's edges hold no more lakes than its middles (%.4f, %.4f)", label, w.edge, w.mid)
    end
    if wet and map.sea then
        -- Lakes cover ~0.04 of Earth's unglaciated land, more on its glaciated shields (Verpoorter et al. 2014).
        self:check(w.lakes <= 0.03, "%s: lakes cover little of the land (%.3f, Earth's 0.018)", label, w.lakes)
    end
    if humid and map.sea then
        self:check(w.closed <= 0.4, "%s: closed basins drain %.3f of the land (Earth ~0.2)", label, w.closed)
    elseif not wet then
        self:check(w.closedCount >= 5, "%s: a dry world ends in many closed basins (%d)", label, w.closedCount)
    end
    return net
end

---A type's networks over its worlds with enough big basins: one world's few basins scatter its fits. Its big
---basins are continental, and Hack's exponent falls toward ~0.47 in the largest of Earth's (Mueller 1973).
function PlanetDrainageTest:checkNetworks(name, hacks, ratios, wet)
    if #hacks == 0 then
        Log.Info("PlanetDrainageTest: %s: no world with %d big basins, its networks unmeasured", name, MIN_BASINS)
        return
    end
    local hack, ratio = 0, 0
    for i = 1, #hacks do hack, ratio = hack + hacks[i] / #hacks, ratio + ratios[i] / #hacks end
    if wet then
        self:check(hack >= 0.45 and hack <= 0.65, "%s: Hack's exponent %.3f within 0.45..0.65 (%d worlds)", name,
            hack, #hacks)
    else
        -- A dry world's rivers end on fans and playas, spreading as they slow, where Hack's law (measured on
        -- rivers reaching the sea) does not hold.
        Log.Info("PlanetDrainageTest: %s: Hack's exponent %.3f (%d worlds)", name, hack, #hacks)
    end
    self:check(ratio >= 2.7 and ratio <= 5, "%s: bifurcation ratio %.2f within 2.7..5 (%d worlds)", name, ratio,
        #hacks)
end

function PlanetDrainageTest:run()
    local started = os.clock()
    PlanetDrainage.grid(N)
    Log.Info("PlanetDrainageTest: grid of %d cells made in %.2f s (%d neighbours unpaired)", 6 * N * N,
        os.clock() - started, PlanetDrainage.grid(N).unpaired)
    local shots = os.getenv("LTHEORY_DRAINAGE_SHOTS")
    for _, world in ipairs(TYPES) do
        local hacks, ratios = {}, {}
        for s, seed in ipairs(SEEDS) do
            local look = lookOf(world.type, seed, world.temperature)
            local label = string.format("%s seed %d", world.name, seed)
            if self:check(PlanetDrainage.wanted(look), "%s: has drainage to solve", label) then
                local heights = heightsOf(look)
                if not self:check(heights ~= nil, "%s: its heights read back", label) then return end
                local map = PlanetDrainage.solve(look, heights, N)
                local net = self:checkWorld(world.name, seed, look, map, world.wet, world.humid)
                if net.basins >= MIN_BASINS then
                    hacks[#hacks + 1], ratios[#ratios + 1] = net.hack, net.bifurcation
                end
                if shots and s == 1 then
                    save(map, look, world.wet, net.channel, string.format("%s/drainage_%s.png", shots, world.name))
                end
                if world.name == "Terran" and s == 1 then self.reference = { look = look, map = map } end
            end
        end
        self:checkNetworks(world.name, hacks, ratios, world.wet)
    end
    for _, planetType in ipairs(DRY_TYPES) do
        local look = lookOf(planetType, 1, 288)
        self:check(not PlanetDrainage.wanted(look), "%s: no drainage (rain %.2f)", planetType, look.rain)
    end
    for _, seed in ipairs(SEEDS) do self:checkLava(seed) end
end

---A lava world's rivers hold what its active ground pours out: they run, gather in lakes, and none runs where no
---ground above it is active.
function PlanetDrainageTest:checkLava(seed)
    local look = lookOf("Lava", seed, 1100)
    local label = string.format("Lava seed %d", seed)
    if not self:check(PlanetDrainage.wanted(look), "%s: has drainage to solve", label) then return end
    local heights, patches = heightsOf(look)
    if not self:check(heights ~= nil, "%s: its heights read back", label) then return end
    local activity = PlanetDrainage.activityFrom(look, patches, N)
    local map = PlanetDrainage.solve(look, heights, N, PlanetDrainage.springs(look, activity))
    self:check(map.molten, "%s: its rivers are lava", label)

    -- What pours out at and above each cell, summed down the way the lava takes: a lake's leaves it at its exit, which
    -- its cells' own slopes can lead past.
    local fed = ffi.new("double[?]", map.count)
    for c = 0, map.count - 1 do fed[c] = activity[c] end
    for o = map.ordered - 1, 0, -1 do
        local c = map.order[o]
        local to, lake = map.receiver[c], map.lakes[map.lake[c]]
        if lake and not lake.closed and lake.exit ~= c then to = lake.exit end
        if to >= 0 then fed[to] = fed[to] + fed[c] end
    end
    local wide = PlanetChannelMap.widths(map)
    local running, dry, land = 0, 0, 0
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        land = land + 1
        if wide[c] > 0 then
            running = running + 1
            if fed[c] <= 0 then dry = dry + 1 end
        end
    end
    self:check(running > 0.002 * land and running < 0.3 * land, "%s: lava runs over %.1f %% of its land's cells", label,
        100 * running / land)
    self:check(dry == 0, "%s: none runs without a spring above it (%d do)", label, dry)
    self:check(#map.lakes > 0, "%s: it gathers in %d lakes", label, #map.lakes)
end

---Compares the sliced solve with the one in one go.
function PlanetDrainageTest:compare(map)
    local ref = self.reference.map
    local same = map.ordered == ref.ordered and #map.lakes == #ref.lakes
    local diff = 0
    for k = 0, map.count - 1 do
        if map.receiver[k] ~= ref.receiver[k] then diff = diff + 1 end
    end
    self:check(same and diff == 0, "solved a slice a frame over %d frames, it is as solved in one go "
        .. "(%d receivers differ; %d lakes, %d)", self.sliceFrames, diff, #map.lakes, #ref.lakes)
end

---The GPU's reads of a world carved by its map (`PlanetChannelMap`): at each cell's centre the terrain's height
---less the cell's valley depth (a channel's centre lies on its bed; a cell without one is left as it stands), so the
---map lies on its faces as the cells do and the channels' bends pass through their cells' centres; the heights read
---back fall down every channel outside the lakes; and the lakes' water stands at their level over their cells' ground,
---at least as deep as it was, and over no other cell. Between the cells, no valley sinks dry land under its
---sea.
function PlanetDrainageTest:checkCarved(look, map)
    local whole = { x = 0, y = 0, w = 1, h = 1 }
    local between = {}
    for face = 1, 6 do between[face] = PlanetHeight.readNow(look, face, whole, FINE_N, math.pi / 2 / N) end
    local before, after = {}, {}
    for face = 1, 6 do
        before[face] = PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, N, math.pi / 2 / N)
    end
    PlanetChannelMap.set(look, map)
    for face = 1, 6 do
        after[face] = PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, N, math.pi / 2 / N)
    end
    local land, sunk, lowest = 0, 0, 0
    for face = 1, 6 do
        local dug = PlanetHeight.readNow(look, face, whole, FINE_N, math.pi / 2 / N)
        for k = 1, dug and between[face] and FINE_N * FINE_N or 0 do
            if between[face].base[k] >= 0.5 then
                land = land + 1
                local under = 0.5 - dug.base[k]
                if under > SUNK and dug.water[k] <= 0 then sunk, lowest = sunk + 1, math.max(lowest, under) end
            end
        end
    end
    self:check(land > 0 and sunk == 0, "no valley sinks dry land under its sea (%d of %d places, by %.2g at most)",
        sunk, land, lowest)
    PlanetChannelMap.clear(look)
    local worst, deepest, off = 0, 0, 0
    local lakeCells, wet, wrong = 0, 0, 0
    for face = 1, 6 do
        if not (before[face] and after[face]) then
            self:check(false, "the carved world's heights read back")
            return
        end
        for c = 0, N * N - 1 do
            local k = (face - 1) * N * N + c
            local ground = before[face].base[c + 1]
            local lake, water = map.lakes[map.lake[k]], after[face].water[c + 1]
            if lake then
                lakeCells = lakeCells + 1
                -- Its floor lies deeper than its ground stood, never higher, and its water's surface at its level; a
                -- cell that has dried holds none.
                local deep = lake.level - ground
                if deep > 0 then wet = wet + 1 end
                local level = after[face].base[c + 1] + water
                if deep > 0 and (water < deep - 2e-5 or math.abs(level - lake.level) > 2e-5)
                    or deep < -2e-5 and water > 0 then
                    wrong = wrong + 1
                end
                goto next_cell
            end
            if water > 0 then wrong = wrong + 1 end
            local want = ground - map.depth[k]
            local d = math.abs(after[face].base[c + 1] - want)
            if d > worst then worst = d end
            if map.depth[k] > deepest then deepest = map.depth[k] end
            if d > 2e-5 then off = off + 1 end
            ::next_cell::
        end
    end
    self:check(off == 0 and deepest > 0, "the GPU carves each cell by its depth (worst %.2g, deepest %.3g, %d off)",
        worst, deepest, off)
    self:check(wet > 0 and wrong == 0, "lakes stand at their level over %d of their %d cells and nowhere else "
        .. "(%d wrong)", wet, lakeCells, wrong)
    local function read(k) return after[math.floor(k / (N * N)) + 1].base[k % (N * N) + 1] end
    local channelArea = CHANNEL_CELLS * 4 * math.pi / map.count
    local rising, links = 0, 0
    for o = 0, map.ordered - 1 do
        local c = map.order[o]
        local r = map.receiver[c]
        if r >= 0 and map.area[c] >= channelArea and map.lake[c] == 0 then
            links = links + 1
            if read(r) > read(c) + 2e-5 then rising = rising + 1 end
        end
    end
    self:check(links > 0 and rising <= 0.01 * links,
        "the heights read back fall down the channels (%d of %d links rise)", rising, links)
end

function PlanetDrainageTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:run()
        if self.reference then
            self:checkCarved(self.reference.look, self.reference.map)
            self.request = PlanetDrainage.request(self.reference.look, N)
            self.sliceFrames = 0
        end
    elseif self.request then
        self.sliceFrames = self.sliceFrames + 1
        local map = PlanetDrainage.update(self.request, 0.004)
        if map ~= nil or self.sliceFrames > 5000 then
            if self:check(map ~= nil and map ~= false, "the sliced solve finishes") then self:compare(map) end
            self.request = nil
        end
    end
    if self.frame > 3 and not self.request then
        Log.Info("PlanetDrainageTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit()
    end
end

return PlanetDrainageTest
