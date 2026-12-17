-- A station, built as the ships of its style are (doc/script/station-generators.md): a tall stacked
-- spire ending in antenna needles, decks stacked round its hub like a wedding cake, a broad thin
-- habitat ring on spokes round the hub (a second smaller one on some), long docking piers reaching
-- out, and structures hanging under the lowest deck. The ring is at the hub, toward one end of the
-- spire (a hammerhead) or wider on six spokes (a wheel). Each style builds these of its own shapes, so
-- a faction's stations read as one with its ships:
--   industrial  octagonal drums, a boxy ring with needles, truss piers ending in docking frames;
--   crystalline diamond segments, a faceted lens of decks, a hexagonal ring, shard piers, glass tips;
--   organic     lobes and domes, a lumpy grown ring on curving spokes, pods on curving stalks;
--   ancient     terraces banded with inlay, a square ring, massive bridges with towers at their ends.
-- Docking bays are marked as ports (a mouth and the way out): the piers' ends and the ring's rim.
-- Modules by the station's job:
--   PowerPlant  a reactor sphere in containment rings in place of one end's needles, radiator fins;
--   Refinery    tank clusters round the lower spire (ore works as well);
--   Foundry     a smelter block and long radiator fins on the upper spire (fabricators, parts
--               factories and shipyards as well);
--   Outpost     a shorter spire, one deck, one pier;
--   Colony      a second habitat ring and more decks.
-- Greebles and plates come from `HullParts`; decks and rings are tagged for windows, as on ships.
-- The pieces it is built of are `StationKit`'s.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullParts = require("Shared.Generation.Hulls.HullParts")
local StationKit = require("Shared.Generation.Hulls.StationKit")

local pick, section, tube, girthOf = HullForms.pick, HullForms.section, HullForms.tube, HullForms.girthOf
local PIER_REACH = StationKit.PIER_REACH

---@class StationHull
---@overload fun(self: StationHull): StationHull class internal
---@overload fun(): StationHull class external
local StationHull = Class("StationHull", function(self)
    self.id = "station"
end)

---@param seed integer
---@param params table {form, kind, height, girth, parts, albedo, smoothAngle} (ranges {lo, hi})
---@return table {mesh, sockets, ports, generator}
function StationHull:generate(seed, params)
    params = params or {}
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
    if kind == "PowerPlant" then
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

    -- Needles off the ends: a long one on the axis, short ones round it.
    for _, side in ipairs({ -1, 1 }) do
        if not reactorEnds[side] then
            local e = side < 0 and zTop or zBot
            local len = H * rng:getUniformRange(0.08, 0.12)
            StationKit:needle(ctx, { 0, 0, e }, { 0, 0, side }, len, R * 0.2)
            -- A strobe on its tip
            StationKit:strobe(ctx, e + side * len * 0.97)
            local small = rng:getInt(2, 4)
            local er = spireGirth(e) * 0.6
            for i = 1, small do
                local a = (i - 1) / small * math.pi * 2
                StationKit:needle(ctx, { math.cos(a) * er, math.sin(a) * er, e }, { 0, 0, side },
                    H * rng:getUniformRange(0.025, 0.05), R * 0.08)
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
    local lowest = decks[1]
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
            if side > 0 then lowest = decks[#decks] end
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
    local habitats = { { z = ringZ, r = ringR, tr = tr, th = th } }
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
    -- Docking piers between the spokes, out past the rings: each above or below every ring's plane, clear
    -- of where the ring, its spokes and its needles turn (`ringReach`); how far a pier's end reaches
    -- along the spire either way (`PIER_REACH`).
    local function ringReach(hab)
        return math.max(hab.th, hab.th * 0.9 + R * 0.6, style.ringNeedles and hab.th * 0.8 + R * 3.0 or 0) + R * 0.3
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
    local piers = outpost and 1 or rng:getInt(1, 3)
    -- The bays that were on the ring's rim before it turned: the first two of the station's ports (a
    -- save holds a docked ship's port by its number), now beside the first piers' ends.
    local firstPort = #builder.ports + 1
    local sideBays = {}
    for i = 1, piers do
        local a = turn + math.pi / spokes * (i % 2 == 0 and 1 or 0) + (i - 1) / piers * math.pi * 2
            + math.pi / (spokes * 2)
        local side = i % 2 == 0 and 1 or -1
        local len = H * rng:getUniformRange(0.3, 0.42)
        local reach = PIER_REACH[style.pier] or PIER_REACH.truss
        local lo, hi = reach[1] * R, reach[2] * R
        if style.pier == "stalk" then
            -- A stalk bows up or down by up to an eighth of its length
            local bow = len * 0.12 + R * 0.5
            lo, hi = math.max(lo, bow), math.max(hi, bow)
        end
        local zp = clearOfRings(hubZ + side * hubH * 0.3, side, lo, hi)
        local rootR = girthAt(zp) * 0.9
        StationKit:pier(ctx, rootR, a, zp, len)
        -- Beside the pier's end, either way round the station
        local c, s = math.cos(a), math.sin(a)
        local tipR, w = rootR + len, (reach[3] + 0.5) * R
        for _, way in ipairs({ 1, -1 }) do
            if #sideBays < 2 and (way == 1 or piers == 1) then
                sideBays[#sideBays + 1] = { c * tipR - s * w * way, s * tipR + c * w * way, zp, -s * way, c * way, 0 }
            end
        end
    end
    for k = #sideBays, 1, -1 do table.insert(builder.ports, firstPort, sideBays[k]) end
    -- Green guides round every bay's mouth, on the structure just inside it
    StationKit:bayLights(ctx)

    -- Structures hanging under the lowest deck.
    local hangers = outpost and 0 or rng:getInt(0, 3)
    for i = 1, hangers do
        local a = turn + (i - 0.5) / math.max(hangers, 1) * math.pi * 2
        local d = lowest.r * rng:getUniformRange(0.45, 0.7)
        local z0 = lowest.z + lowest.h * 0.8
        local len = H * rng:getUniformRange(0.08, 0.2)
        local r0 = R * rng:getUniformRange(0.3, 0.45)
        StationKit:pod(ctx, { math.cos(a) * d, math.sin(a) * d, z0 }, len, r0)
    end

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
    if kind == "PowerPlant" then
        for side in pairs(reactorEnds) do
            StationKit:reactor(ctx, side, side < 0 and zTop or zBot, girthAt)
        end
    elseif kind == "Refinery" or kind == "OreWorks" then
        StationKit:tanks(ctx, girthAt)
    elseif kind == "Foundry" or kind == "Fabricator" or kind == "PartsFactory" or kind == "Shipyard" then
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

return StationHull()
