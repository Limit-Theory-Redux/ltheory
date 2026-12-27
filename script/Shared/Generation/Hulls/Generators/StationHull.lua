-- A station, built as the ships of its style are (doc/script/station-generators.md): a stacked spire
-- ending in antenna needles, decks stacked round its hub like a wedding cake, a broad habitat ring on
-- spokes round the hub (a second smaller one on some), and its bulk: columns of modules round the spire
-- above and below the decks and rings, as far out as the rings, so that it reads as a mass of kilometres
-- and not a frame. The ring is at the hub, toward one end of the spire (a hammerhead) or wider on six
-- spokes (a wheel). Docking piers are connectors out through gaps in the bulk to hangars, whose mouths
-- are sized for the ships that dock there in metres, whatever the station's size. Each style builds
-- these of its own shapes, so a faction's stations read as one with its ships:
--   industrial  octagonal drums, a boxy ring with needles, enclosed corridors braced by booms;
--   crystalline diamond segments, a faceted lens of decks, a hexagonal ring, shard piers, glass tips;
--   organic     lobes and domes, a lumpy grown ring on curving spokes, curving stalks;
--   ancient     terraces banded with inlay, a square ring, massive bridges.
-- Docking bays are marked as ports (a mouth and the way out): the hangars' mouths at the piers' ends and
-- at the first hangars' sides.
-- What its bulk houses follows what it runs (`params.modules`, through `Rulesets.Stations.Standard`): each
-- column a look drawn from its modules' (habitat drums, works, tanks, power masts), each look in its
-- style's shapes (`StationKit`), and the features its modules add: a reactor sphere in containment rings
-- in place of one end's needles with radiator fins (a reactor), a smelter and long radiator fins on the
-- upper spire (foundries, fabricators, works and halls), an open build frame as long as a capital hull
-- in place of a column (a drydock). An outpost has a shorter spire, one deck, one pier and its bulk close
-- round it; a colony a second habitat ring and more decks.
-- Greebles and plates come from `HullParts`; decks and rings are tagged for windows, as on ships.
-- The pieces it is built of are `StationKit`'s.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullParts = require("Shared.Generation.Hulls.HullParts")
local StationKit = require("Shared.Generation.Hulls.StationKit")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local HullGrammar = require("Shared.Generation.Hulls.StationParts")
local StationBodies = require("Shared.Generation.Hulls.StationBodies")

local pick, section, tube, girthOf = HullForms.pick, HullForms.section, HullForms.tube, HullForms.girthOf

---@class StationHull
---@overload fun(self: StationHull): StationHull class internal
---@overload fun(): StationHull class external
local StationHull = Class("StationHull", function(self)
    self.id = "station"
    -- Plain data and meshes, nothing of the main thread's: a worker can make it (`HullJobs.generate`).
    self.onWorker = true
end)

-- A hangar's mouth and depth, in metres: a ship up to the largest a port takes (not a berth's,
-- `DockingSystem.berthShipM`) flies in nose first.
local MOUTH_M = { w = 90, h = 60, d = 130 }

---@param seed integer
---@param params table {form, kind, height, girth, parts, albedo, smoothAngle, radiusM} (ranges {lo, hi});
---`radiusM` the radius it is spawned at, for its hangars' size in metres (1 km without it)
---@return table {mesh, sockets, ports, generator}
function StationHull:generate(seed, params)
    -- Built as one body (`oneBody`), of the family its seed draws, or of the one `LTHEORY_STATION_BODY` names;
    -- `0`, or a grammar asked for, grows it instead (`grown`).
    local body = os.getenv("LTHEORY_STATION_BODY")
    if body == "0" or os.getenv("LTHEORY_STATION_GRAMMAR") then return self:grown(seed, params) end
    local form = os.getenv("LTHEORY_STATION_FORM")
    if form then
        local copy = {}
        for k, v in pairs(params or {}) do copy[k] = v end
        copy.form, params = form, copy
    end
    return self:oneBody(seed, params or {}, body)
end

---A station grown from a grammar (`grow`) or round a spire of decks.
---@param seed integer
---@param params table `generate`'s
---@return table {mesh, sockets, ports, generator}
function StationHull:grown(seed, params)
    params = params or {}
    local grammar = require("Config.Gen.Rulesets").Stations.Standard
    -- A test may grow every station from one grammar (`LTHEORY_STATION_GRAMMAR=<name>`), or none (`0`).
    local forced = os.getenv("LTHEORY_STATION_GRAMMAR")
    -- And in one form's shapes (`LTHEORY_STATION_FORM=crystalline`), whatever its style.
    local forcedForm = os.getenv("LTHEORY_STATION_FORM")
    if forcedForm then
        local copy = {}
        for k, v in pairs(params) do copy[k] = v end
        copy.form, params = forcedForm, copy
    end
    local name = grammar.grammars[forced or ""] and forced or self:grammarOf(seed, params.kind or "Outpost")
    if name and forced ~= "0" then
        return self:grow(seed, params, grammar.grammars[name])
    end
    local rng = RNG.Create(seed)
    local form, kind = params.form or "industrial", params.kind or "Outpost"
    local outpost, colony = kind == "Outpost", kind == "Colony"
    local H = pick(rng, params.height or { 26, 34 }) * (outpost and 0.55 or 1)
    local R = pick(rng, params.girth or { 0.9, 1.15 })
    local builder = HullBuilder()
    -- Its mounts' pads in its style's form (`MountPads`).
    builder.mountForm = params.form
    builder.mountAxis = { 0, 0, 1 }
    local ctx = StationKit:context(builder, rng, form, H, R)
    local style = ctx.style
    local hubZ = rng:getUniformRange(-0.06, 0.06) * H
    local zTop, zBot = -H * 0.45, H * 0.45

    -- Reactor ends (a power plant's): no needles there.
    local reactorEnds = {}
    -- What it runs (`params.modules`), through the station ruleset: the features its modules add, and the
    -- looks of the hull modules that house them, each by the share of its modules' size.
    local ruleset = require("Config.Gen.Rulesets").Stations.Standard
    local function draw(rule, label) return RuleEvaluator.evaluate(rng, rule, {}, label) end
    local features, housed, housedSize = {}, {}, 0
    for _, m in ipairs(params.modules or {}) do
        local feature = m.type and ruleset.features[m.type]
        if feature then features[feature] = true end
        local looks = m.type and ruleset.looks[m.type]
        if looks then
            housed[#housed + 1] = { looks = looks, size = m.size or 1 }
            housedSize = housedSize + (m.size or 1)
        end
    end
    if features.reactor then
        if rng:getUniform() < 0.3 then reactorEnds[-1], reactorEnds[1] = true, true
        else reactorEnds[rng:getUniform() < 0.5 and -1 or 1] = true end
    end

    -- The spire: segments of varied length and girth, fattest at the hub, tapering to its ends.
    local count = rng:getInt(outpost and 5 or 9, outpost and 8 or 14)
    local weights, total = {}, 0
    for k = 1, count do weights[k] = rng:getUniformRange(0.6, 1.4); total = total + weights[k] end
    local profile = {}
    local z = zTop
    builder:tagged(builder.Tag.Body, function()
        for k = 1, count do
            local L = (zBot - zTop) * weights[k] / total
            local zc = z + L / 2
            local t = (zc - hubZ) / (H * 0.4)
            local taper = math.max(1 - 0.6 * math.abs(t) ^ 1.2, 0.3)
            local r = R * (0.5 + 0.6 * math.sqrt(rng:getUniform())) * taper
            for _, p in ipairs(StationKit:segment(ctx, z, z + L, r)) do profile[#profile + 1] = p end
            z = z + L
        end
        tube(builder, form, { { zTop - H * 0.01, R * 0.2 }, { hubZ, R * 0.45 }, { zBot + H * 0.01, R * 0.2 } })
    end)
    table.sort(profile, function(a, b) return a[1] < b[1] end)
    local spireGirth = girthOf(profile)

    -- Needles off the ends: a long one on the axis, short ones round it. `far`: how far the hull reaches from
    -- its middle, for its size in metres (below).
    local far = H * 0.45
    for _, side in ipairs({ -1, 1 }) do
        if not reactorEnds[side] then
            local e = side < 0 and zTop or zBot
            local len = H * rng:getUniformRange(0.03, 0.045)
            far = math.max(far, math.abs(e) + len)
            StationKit:needle(ctx, { 0, 0, e }, { 0, 0, side }, len, R * 0.2)
            -- A strobe on its tip
            StationKit:strobe(ctx, e + side * len * 0.97)
            local small = rng:getInt(2, 4)
            local er = spireGirth(e) * 0.6
            for i = 1, small do
                local a = (i - 1) / small * math.pi * 2
                StationKit:needle(ctx, { math.cos(a) * er, math.sin(a) * er, e }, { 0, 0, side },
                    H * rng:getUniformRange(0.015, 0.03), R * 0.08)
            end
        end
    end

    -- Decks round the hub, stepping in above and below it.
    local hubR = R * rng:getUniformRange(3.2, 4.0) * (outpost and 0.7 or 1)
    local hubH = R * 0.55
    StationKit:deck(ctx, hubZ, hubH, hubR)
    local decks = { { z = hubZ, r = hubR, h = hubH } }
    local above = outpost and 0 or rng:getInt(1, 3) + (colony and 1 or 0)
    local below = outpost and 0 or rng:getInt(1, 2)
    for _, spec in ipairs({ { -1, above }, { 1, below } }) do
        local side, n = spec[1], spec[2]
        local zc, r, h = hubZ, hubR, hubH
        for _ = 1, n do
            local nr = r * rng:getUniformRange(0.6, 0.8)
            local nh = h * rng:getUniformRange(0.7, 1.0)
            zc = zc + side * (h + nh + R * rng:getUniformRange(0.1, 0.6))
            r, h = nr, nh
            StationKit:deck(ctx, zc, h, r)
            decks[#decks + 1] = { z = zc, r = r, h = h }
        end
    end
    local function girthAt(zq)
        local g = spireGirth(zq)
        for _, d in ipairs(decks) do
            if math.abs(zq - d.z) <= d.h then g = math.max(g, d.r) end
        end
        return g
    end

    -- The habitat ring round the hub on spokes (a second, smaller one on a colony or by chance).
    -- Layouts beside the ring at the hub: a hammerhead (the ring moved toward one end of the spire)
    -- and a wheel (a wider ring on six spokes).
    local layout = "hub"
    if not outpost then
        local roll = rng:getUniform()
        layout = roll < 0.2 and "hammerhead" or roll < 0.4 and "wheel" or "hub"
    end
    local ringR = H * rng:getUniformRange(0.17, 0.24) * (outpost and 0.75 or 1)
    if layout == "wheel" then ringR = H * rng:getUniformRange(0.3, 0.36) end
    local tr, th = R * rng:getUniformRange(0.8, 1.1), R * rng:getUniformRange(0.45, 0.65)
    local spokes = layout == "wheel" and 6 or ({ 3, 4, 6 })[rng:getInt(1, 3)]
    local turn = rng:getUniformRange(0, math.pi)
    local shift = rng:getUniform() < 0.5 and -1 or 1
    local ringZ = layout == "hammerhead" and hubZ + shift * H * rng:getUniformRange(0.18, 0.22) or hubZ
    -- An outpost's ring is bare (no needles off it): its bulk stands close round it.
    local habitats = { { z = ringZ, r = ringR, tr = tr, th = th, bare = outpost } }
    if not outpost and (colony or rng:getUniform() < 0.45) then
        -- A hammerhead's second ring goes the other way from the hub, clear of the first.
        local side = layout == "hammerhead" and -shift or (rng:getUniform() < 0.5 and -1 or 1)
        local from = layout == "hammerhead" and hubZ or ringZ
        habitats[2] = { z = from + side * H * rng:getUniformRange(0.1, 0.16),
            r = ringR * rng:getUniformRange(0.55, 0.75), tr = tr * 0.8, th = th * 0.8 }
    end
    for k, hab in ipairs(habitats) do StationKit:habitatPart(ctx, seed, k, hab) end
    for _, hab in ipairs(habitats) do
        StationKit:habitat(ctx, hab, spokes, turn, girthAt(hab.z) * 0.7)
    end
    -- How far along the spire either way of its plane a ring, its spokes and its needles reach turning
    -- (`ringReach`), and a height moved clear of every ring's (a pier's, reaching `lo` and `hi` along it).
    local function ringReach(hab)
        return math.max(hab.th, hab.th * 0.9 + R * 0.6, style.ringNeedles and not hab.bare and hab.th * 0.8 + R * 3.0
            or 0) + R * 0.3
    end
    local function clearOfRings(z, side, lo, hi)
        for _ = 1, #habitats + 1 do
            local moved = false
            for _, hab in ipairs(habitats) do
                local reach = ringReach(hab)
                if z + hi > hab.z - reach and z - lo < hab.z + reach then
                    z = side > 0 and hab.z + reach + lo or hab.z - reach - hi
                    moved = true
                end
            end
            if not moved then break end
        end
        return z
    end
    -- The bulk's reach from the axis, and from it the hull's size as `finish` scales it (its farthest
    -- point): metres per unit, for the hangars.
    local outer = H * draw(outpost and ruleset.bulk.outpostReach or ruleset.bulk.reach, "bulk.reach")
    if not outpost then outer = math.max(outer, ringR + tr) end
    local endGap = H * 0.05
    if next(reactorEnds) then far = math.max(far, H * 0.45 + R * 3.6) end
    far = math.max(far, math.sqrt(outer * outer + (H * 0.45 - endGap) ^ 2), ringR + tr)
    local radiusM = params.radiusM and (params.radiusM[1] + params.radiusM[2]) / 2 or 1000
    local unit = far / radiusM
    local mouth = { w = MOUTH_M.w * unit, h = MOUTH_M.h * unit, d = math.min(MOUTH_M.d * unit, outer * 0.6) }
    local wall = math.min(mouth.w, mouth.h) * 0.12
    local tipR = outer + mouth.d * 0.5

    -- The bulk's columns, the first one way of the first pier; the piers out through them (each on a
    -- column's way, whose pieces it passes are left out).
    local columns = draw(outpost and ruleset.bulk.outpostColumns or ruleset.bulk.columns, "bulk.columns")
    local step = math.pi * 2 / columns
    local piers = outpost and 1 or rng:getInt(1, 3)
    local columnTurn = turn + math.pi / (spokes * 2)
    local pierSpecs = {}
    for i = 1, piers do
        local a = turn + math.pi / spokes * (i % 2 == 0 and 1 or 0) + (i - 1) / piers * math.pi * 2
            + math.pi / (spokes * 2)
        a = columnTurn + math.floor((a - columnTurn) / step + 0.5) * step
        local side = i % 2 == 0 and 1 or -1
        local clear = mouth.h / 2 + wall + R * 0.3
        local zp = clearOfRings(hubZ + side * hubH * 0.3, side, clear, clear)
        pierSpecs[i] = { a = a, z = zp, rootR = girthAt(zp) * 0.9, clear = clear }
    end

    -- Where the bulk stands: along the spire short of its ends' last stretch, from close round the spire
    -- out to `outer`, clear of what else is there. Each obstacle holds a radial stretch {rIn, rOut} along
    -- a stretch of z: the decks (with room round their rims' mounts), each ring with its spokes, its rim
    -- with the needles off it, and the radiator fins. Where the room left at a height is wide enough, the
    -- bulk fills it (inside a ring, outside a deck).
    local inner = R * 0.8
    local obstacles = {}
    local function obstacle(z0, z1, rIn, rOut) obstacles[#obstacles + 1] = { z0, z1, rIn, rOut } end
    for _, d in ipairs(decks) do obstacle(d.z - d.h - R * 0.5, d.z + d.h + R * 0.5, 0, d.r + R) end
    for _, hab in ipairs(habitats) do
        local spoke = hab.th + R * 0.3 + (style.lumpy and hab.r * 0.12 or 0)
        obstacle(hab.z - spoke, hab.z + spoke, 0, hab.r + hab.tr + R * 0.4)
        obstacle(hab.z - ringReach(hab), hab.z + ringReach(hab), hab.r - hab.tr - R * 0.4, hab.r + hab.tr + R * 0.4)
    end
    if features.smelter then obstacle(-H * 0.32 - R * 1.4, -H * 0.32 + R * 1.4, 0, math.huge) end
    for sideEnd in pairs(reactorEnds) do
        local lo, hi = H * 0.27 - R * 1.4, H * 0.35 + R * 1.4
        if sideEnd < 0 then obstacle(-hi, -lo, 0, math.huge) else obstacle(lo, hi, 0, math.huge) end
    end
    local zLo, zHi = zTop + endGap, zBot - endGap
    local cuts = { zLo, zHi }
    for _, o in ipairs(obstacles) do
        for _, zc in ipairs({ o[1], o[2] }) do if zc > zLo and zc < zHi then cuts[#cuts + 1] = zc end end
    end
    table.sort(cuts)
    -- The widest room left at each stretch between cuts, stretches with the same room joined.
    local spans = {}
    for k = 1, #cuts - 1 do
        local z0, z1 = cuts[k], cuts[k + 1]
        local free = { { inner, outer } }
        for _, o in ipairs(obstacles) do
            if o[1] < z1 and o[2] > z0 then
                local left = {}
                for _, f in ipairs(free) do
                    if o[4] <= f[1] or o[3] >= f[2] then left[#left + 1] = f
                    else
                        if o[3] > f[1] then left[#left + 1] = { f[1], o[3] } end
                        if o[4] < f[2] then left[#left + 1] = { o[4], f[2] } end
                    end
                end
                free = left
            end
        end
        local best
        for _, f in ipairs(free) do
            if f[2] - f[1] >= R * 1.2 and (not best or f[2] - f[1] > best[2] - best[1]) then best = f end
        end
        if best then
            local last = spans[#spans]
            if last and last[2] == z0 and last[3] == best[1] and last[4] == best[2] then last[2] = z1
            else spans[#spans + 1] = { z0, z1, best[1], best[2] } end
        end
    end
    for k = #spans, 1, -1 do
        if spans[k][2] - spans[k][1] < R * 1.2 then table.remove(spans, k) end
    end

    -- A shipyard's build frame stands in place of a column, across from the first pier, along the
    -- longest stretch.
    local frame
    if features.frame and #spans > 0 then
        local longest = spans[1]
        for _, sp in ipairs(spans) do if sp[2] - sp[1] > longest[2] - longest[1] then longest = sp end end
        frame = { a = columnTurn + math.floor(columns / 2) * step, z0 = longest[1], z1 = longest[2],
            inner = longest[3], outer = longest[4] }
    end
    local function near(a, b) return math.abs((a - b + math.pi) % (math.pi * 2) - math.pi) < step * 0.5 end
    local function blocked(a, z0, z1)
        for _, p in ipairs(pierSpecs) do
            if near(a, p.a) and z1 > p.z - p.clear and z0 < p.z + p.clear then return true end
        end
        return frame ~= nil and near(a, frame.a) and z1 > frame.z0 and z0 < frame.z1
    end
    -- Each column's look: one of its modules, drawn by size, and that module's look.
    local looks = {}
    for i = 1, columns do
        local rule = ruleset.fallback
        if housedSize > 0 then
            local pick, at = housed[#housed], rng:getUniform() * housedSize
            for _, h in ipairs(housed) do
                at = at - h.size
                if at < 0 then pick = h break end
            end
            rule = pick.looks
        end
        looks[i] = draw(rule, "looks")
    end
    StationKit:bulk(ctx, spans, columnTurn, columns, looks, blocked)
    if frame then
        local reach = (frame.outer - frame.inner) / 2
        StationKit:buildFrame(ctx, frame.a, frame.z0, frame.z1, frame.inner + reach, reach * 0.8, frame.inner)
    end

    -- The piers and their hangars. The bays that were on the ring's rim before it turned are the first two
    -- of the station's ports (a save holds a docked ship's port by its number), now at the sides of the
    -- first hangars.
    local firstPort = #builder.ports + 1
    local sideBays = {}
    for _, p in ipairs(pierSpecs) do
        StationKit:pier(ctx, p.rootR, p.a, p.z, tipR - p.rootR, mouth)
        local c, s = math.cos(p.a), math.sin(p.a)
        local back = tipR - mouth.d
        local bayR, w = back + 2 * wall + (mouth.d - 3 * wall) / 2, mouth.w / 2 + wall
        for _, way in ipairs({ 1, -1 }) do
            if #sideBays < 2 and (way == 1 or piers == 1) then
                local bay = { c * bayR - s * w * way, s * bayR + c * w * way, p.z, -s * way, c * way, 0 }
                bay.hw, bay.hh = (mouth.d - 3 * wall) / 2, mouth.h / 2
                sideBays[#sideBays + 1] = bay
            end
        end
    end
    for k = #sideBays, 1, -1 do table.insert(builder.ports, firstPort, sideBays[k]) end
    -- Green guides round every bay's mouth, on the structure just inside it
    StationKit:bayLights(ctx)

    -- Detail, as on ships: machinery on the decks' faces, the ring and the spire; lights round the
    -- decks' undersides and the ring's rim (engine-tagged: they glow); an accent band round the ring.
    for _, d in ipairs(decks) do
        StationKit:deckDetail(ctx, d, spireGirth(d.z) * 1.1)
    end
    for _, hab in ipairs(habitats) do
        StationKit:habitatDetail(ctx, hab)
    end
    StationKit:scatter(ctx, math.floor(H / R * 3), function(a)
        local zz = rng:getUniformRange(zTop, zBot)
        local g = spireGirth(zz)
        return math.cos(a) * g, math.sin(a) * g, zz, 0
    end)

    -- Modules by job.
    if features.reactor then
        for side in pairs(reactorEnds) do
            StationKit:reactor(ctx, side, side < 0 and zTop or zBot, girthAt)
        end
    elseif features.smelter then
        StationKit:smelter(ctx, spireGirth, girthAt)
    end

    -- A radar on the top deck's face.
    if not outpost then StationKit:radar(ctx, decks, spireGirth) end

    local spine = {}
    for _, p in ipairs(profile) do spine[#spine + 1] = { z = p[1], points = section(form, p[2], p[2]) } end
    HullParts:add(builder, spine, seed, params.parts)
    StationKit:hardpoints(builder, decks, spireGirth, R, style.deck)
    -- Centred across on its spire (its box is lopsided by its piers): its hardpoints' pairs mirror
    -- about it.
    local mesh, sockets = builder:finish(params.radius, true, params.smoothAngle or 30, { x = 0 })
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.15 }, sockets)
    -- Occlusion over a short reach only: a station sprawls, and a long one would darken its core.
    generator.aoReach = 0.025
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), ports = builder:getPorts(),
        parts = builder:getParts(), generator = generator }
end

---The grammar a station of `kind` is grown from, drawn by weight from its seed (on a stream of its own), or
---nil for a kind with none.
---@param seed integer
---@param kind string
---@return string|nil
function StationHull:grammarOf(seed, kind)
    local choices = require("Config.Gen.Rulesets").Stations.Standard.grammar[kind]
    if type(choices) ~= "table" then return choices end
    local total = 0
    for _, c in ipairs(choices) do total = total + c[2] end
    local roll = RNG.Create(seed + 4241):getUniform() * total
    for _, c in ipairs(choices) do
        roll = roll - c[2]
        if roll <= 0 then return c[1] end
    end
    return choices[#choices][1]
end

---A station grown from a grammar (`HullGrammar`) in metres: its parts, their docking cradles' ports and
---green guides, finished to its radius as the spire stations are.
---@return table {mesh, sockets, ports, generator}
function StationHull:grow(seed, params, grammar)
    local rng = RNG.Create(seed)
    local form = params.form or "industrial"
    local builder = HullBuilder()
    builder.mountForm = params.form
    builder.mountAxis = { 0, 0, 1 }
    -- In metres: the middle of the radii it is spawned at (its range), 1 km without them.
    local unit = params.radiusM and (params.radiusM[1] + params.radiusM[2]) / 2 or 1000
    local ctx = StationKit:context(builder, rng, form, unit, unit * 0.03)
    ctx.unit, ctx.mouth = unit, MOUTH_M
    -- What it is built for and how finished: its kind's stores, its style's finish moved a little by its seed.
    local rules = require("Config.Gen.Rulesets").Stations.Standard
    local finish = rules.finish
    ctx.seed, ctx.kind, ctx.stores = seed, params.kind, rules.stores[params.kind or ""]
    ctx.finish = (finish[form] or 0.5) + (RNG.Create(seed + 6151):getUniform() * 2 - 1) * (finish.spread or 0)
    HullGrammar:build(ctx, grammar)
    StationKit:bayLights(ctx)
    local mesh, sockets = builder:finish(params.radius, true, params.smoothAngle or 30, { x = 0 })
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.15 }, sockets)
    generator.aoReach = 0.025
    if ctx.dropped then Log.Debug("StationHull: %d part sets kept out of reserved space", ctx.dropped) end
    -- `flat`: grown flat across its axis (a flight deck), so it is laid in its system's plane.
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), ports = builder:getPorts(),
        parts = builder:getParts(), generator = generator, flat = grammar.flat or nil }
end

-- The radius on screen, in pixels, below which a station's shape alone is drawn: its panes and seams (some 10 m of
-- a kilometre's radius) are under a pixel there.
local LOD_PX = { 80 }

---A station built as one body (`StationBodies`), lying in its system's plane.
---@param seed integer
---@param params table
---@param family string|nil A family's name; the station's own without one
function StationHull:oneBody(seed, params, family)
    local builder = HullBuilder()
    builder.mountForm = params.form
    local radiusM = params.radiusM and (params.radiusM[1] + params.radiusM[2]) / 2 or 1000
    local mouth = { MOUTH_M.w / 2, MOUTH_M.h / 2, MOUTH_M.d / 2 }
    local docks
    local metre = StationBodies:metreOf(seed, params, radiusM, mouth, family)
    family, docks = StationBodies:build(builder, seed, params, metre, mouth, family)
    builder.weld, builder.mountAxis = true, { 0, 0, 1 }
    local mesh, sockets = builder:finish(params.radius, true, 32, { x = 0 })
    -- It collides as its shape alone, and is drawn as it from afar: there its surfaces' detail would only
    -- shimmer.
    local shape = HullBuilder()
    StationBodies:build(shape, seed, params, metre, mouth, family, docks)
    shape.weld = true
    local at = builder.finishedTransform
    local coarse = shape:finish(params.radius, true, 32, { x = at.cx, y = at.cy, z = at.cz, s = at.s })
    local collision, parts, coarseParts = Mesh.Create(), builder:getParts(), shape:getParts()
    collision:addMesh(coarse)
    for i, part in ipairs(coarseParts) do
        -- What comes and goes (`load`) is nothing to run into.
        if not part.info.load then
            local still = Mesh.Create()
            still:addMesh(part.mesh)
            still:translate(part.pivot.x, part.pivot.y, part.pivot.z)
            collision:addMesh(still)
        end
        parts[i].lods = { part.mesh }
    end
    local generator = HullCommon:record(self.id, seed, { albedo = params.albedo or 0.15, family = family }, sockets)
    generator.aoReach = 0.025
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), ports = builder:getPorts(),
        parts = parts, generator = generator, flat = true, family = family,
        lods = { coarse }, lodPx = LOD_PX, collision = collision }
end

return StationHull()
