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

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullParts = require("Shared.Generation.Hulls.HullParts")

---@class StationHull
---@overload fun(self: StationHull): StationHull class internal
---@overload fun(): StationHull class external
local StationHull = Class("StationHull", function(self)
    self.id = "station"
end)

local HullForms = require("Shared.Generation.Hulls.HullForms")
local pick, section, tube, beam, drum, sweep, path, ring, girthOf =
    HullForms.pick, HullForms.section, HullForms.tube, HullForms.beam, HullForms.drum, HullForms.sweep, HullForms.path, HullForms.ring, HullForms.girthOf

-- What each style builds its station of.
local STYLES = {
    industrial = { segment = "drum", deck = "drum", ringSides = 16, ringBevel = 0.5, pier = "truss", needles = 8, ringNeedles = true },
    crystalline = { segment = "crystal", deck = "lens", ringSides = 6, ringBevel = 1, pier = "shard", needles = 6, ringNeedles = true },
    organic = { segment = "lobe", deck = "dome", ringSides = 16, ringBevel = 1, pier = "stalk", needles = 10, lumpy = true },
    ancient = { segment = "terrace", deck = "terrace", ringSides = 4, ringBevel = 0.2, pier = "bridge", needles = 8, squareRing = true },
}

---A spire segment from `z0` to `z1`, radius `r`, in the style's shape; returns its profile points.
local function segment(ctx, z0, z1, r)
    local builder, form, style = ctx.builder, ctx.form, ctx.style
    local L = z1 - z0
    local profile
    if style.segment == "crystal" then
        profile = { { z0, r * 0.35 }, { z0 + L * 0.3, r }, { z1 - L * 0.3, r }, { z1, r * 0.35 } }
    elseif style.segment == "lobe" then
        profile = {}
        for k = 0, 12 do
            local t = k / 12
            profile[#profile + 1] = { z0 + L * t, r * (0.45 + 0.55 * math.sin(math.pi * t) ^ 0.6) }
        end
    else
        local c = math.min(L * 0.15, r * 0.3)
        profile = { { z0 + L * 0.03, r * 0.8 }, { z0 + L * 0.03 + c, r }, { z1 - L * 0.03 - c, r }, { z1 - L * 0.03, r * 0.8 } }
    end
    tube(builder, form, profile)
    if style.segment == "terrace" then
        builder:tagged(builder.Tag.Inlay, function()
            tube(builder, form, { { z0 + L * 0.15, r * 1.04 }, { z0 + L * 0.22, r * 1.04 } })
        end)
    end
    return profile
end

---A deck round the spire at `zc`: radius `r`, half height `h`, in the style's shape (lit decks).
local function deck(ctx, zc, h, r)
    local builder, form, style = ctx.builder, ctx.form, ctx.style
    builder:tagged(builder.Tag.Body, function()
        if style.deck == "lens" then
            tube(builder, form, { { zc - h, r * 0.45 }, { zc - h * 0.2, r }, { zc + h * 0.2, r }, { zc + h, r * 0.45 } })
        elseif style.deck == "dome" then
            local profile = {}
            for k = 0, 12 do
                local t = -1 + k / 6
                profile[#profile + 1] = { zc + t * h, r * math.max(math.sqrt(1 - t * t * 0.85), 0.2) }
            end
            tube(builder, form, profile)
        else
            drum(builder, form, zc - h, zc + h, r, r)
        end
    end)
    if style.deck == "terrace" then
        builder:tagged(builder.Tag.Inlay, function()
            tube(builder, form, { { zc - h * 0.15, r * 1.03 }, { zc + h * 0.15, r * 1.03 } })
        end)
    end
end

---A needle from `a` along `dir` (unit), `len` long, base radius `r`, in the style's sides.
local function needle(ctx, a, dir, len, r)
    local b = { a[1] + dir[1] * len, a[2] + dir[2] * len, a[3] + dir[3] * len }
    local m = { a[1] + dir[1] * len * 0.3, a[2] + dir[2] * len * 0.3, a[3] + dir[3] * len * 0.3 }
    local sides = ctx.style.needles
    if ctx.form == "crystalline" then
        ctx.builder:tagged(ctx.builder.Tag.Canopy, function() sweep(ctx.builder, { a, m, b }, { r, r * 0.6, r * 0.04 }, sides) end)
    else
        sweep(ctx.builder, { a, m, b }, { r, r * 0.55, r * 0.15 }, sides)
    end
end

-- Where round the spire its rim hardpoints may stand, degrees from the side, in turn: its line guns
-- and its point defence (each pair of them apart from the others), off the corners of a deck's sides
-- (8, 16 or 24 of them: at a corner a mount would rest on either side, and its twin on the other).
local LINE_DEG, PD_UP_DEG, PD_DOWN_DEG = { 20, 40, -20, -40 }, { 52, 64 }, { -52, -64 }
-- Where round a deck's face they may stand instead, any of them.
local FACE_DEG = { 20, 40, 52, 64, -20, -40, -52, -64 }
-- Its heavy mounts' places round the spire, degrees (near the side, its pair apart), the first how
-- it rests; and how far out across a deck's face, from the spire to the face's edge.
local HEAVY_DEG, HEAVY_ALT_DEG, HEAVY_SHARE = 10, { 10, -10, 25, -25 }, { 0.5, 0.75, 0.3, 0.9 }
-- How far out a deck's face its heavy mounts may stand, in its radius, where its flat face is smaller.
local HEAVY_SLOPE = 0.8
-- Where round a deck's rim its heavy mounts may stand instead, degrees from the side (between the line
-- guns'), and how far toward its face, in its half height.
local HEAVY_RIM_DEG, HEAVY_RIM_UP = { 0, 8, -8 }, 0.5
-- How far up a deck's rim its rim hardpoints stand, in its half height (clear of a terrace's band).
local RIM_UP = 0.25
-- How far out across a deck's face they stand when no rim will do, in its face's radius.
local RIM_FACE_SHARE = { 0.85, 0.65, 0.45 }
-- The flat face at each end of a deck of each shape (`deck`), in its radius: a drum's end ring, a lens's
-- and a dome's caps.
local DECK_FACE = { drum = 0.8, terrace = 0.8, lens = 0.45, dome = math.sqrt(0.15) }

---The station's weapon hardpoints (`ArmamentRecipes.Station`), in mirrored pairs on its decks:
---  line guns and point defence on a deck's rim, facing out: the hub deck's where its view is open,
---  else the nearest deck's whose is (a habitat ring round the hub, at its height, faces its rim),
---  else out on a deck's face on their side;
---  heavy mounts on the outer faces of the end decks (the hub deck's own faces on a one-deck
---  outpost), facing along the spire, between the spire and the face's edge, else on the faces of
---  the decks nearer the hub on that side, else on those decks' rims, facing out. The builder takes
---  the first place whose view is open enough, else the most open, and drops a pair that is walled
---  in wherever it stands (`HullBuilder`, `HullRays.openness`).
---They are placed from the decks alone, drawing nothing from the generator's random stream: a
---station of a seed keeps the shape it had before it had hardpoints. They are set at angles inside a
---face of every style's deck section (6, 24, 32 or 48 sides, from 0 or 90 degrees), never on an edge
---between two: a socket on an edge snaps to either face, and its twin's to the other's mirror.
---@param builder HullBuilder
---@param decks table[] {z, r, h}, the hub deck first
---@param spireGirth fun(z: number): number
---@param R number The spire's girth scale
---@param deckShape string The style's deck (`DECK_FACE`)
local function hardpoints(builder, decks, spireGirth, R, deckShape)
    local Weapon = Enums.Weapon
    local MountRole, MountSizeClass, Band = Weapon.MountRole, Weapon.MountSizeClass, Weapon.MountSurfaceBand
    local hub = decks[1]
    local pad = R * 0.35
    -- The decks from the hub out along the spire.
    local byReach = {}
    for _, d in ipairs(decks) do byReach[#byReach + 1] = d end
    table.sort(byReach, function(a, b) return math.abs(a.z - hub.z) < math.abs(b.z - hub.z) end)
    for _, mount in ipairs({
        { id = "station_line", degrees = LINE_DEG, size = MountSizeClass.M, role = MountRole.Line, band = Band.Top, side = -1 },
        { id = "station_pd_up", degrees = PD_UP_DEG, size = MountSizeClass.SM, role = MountRole.PointDefense, band = Band.Top, side = -1 },
        { id = "station_pd_down", degrees = PD_DOWN_DEG, size = MountSizeClass.SM, role = MountRole.PointDefense, band = Band.Bottom, side = 1 } }) do
        -- Every deck's rim at each of its angles, the hub's first.
        local places = {}
        for _, d in ipairs(byReach) do
            for _, deg in ipairs(mount.degrees) do
                local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                places[#places + 1] = { localPosition = { d.r * c, d.r * s, d.z - d.h * RIM_UP }, surfaceNormal = { c, s, 0 } }
            end
        end
        -- Last, should a habitat ring close round every rim (an outpost's one deck): the decks' faces
        -- on its side, out toward their edges, facing along the spire.
        for _, d in ipairs(byReach) do
            local outer = d.r * math.max(DECK_FACE[deckShape] or DECK_FACE.drum, HEAVY_SLOPE)
            for _, share in ipairs(RIM_FACE_SHARE) do
                for _, deg in ipairs(FACE_DEG) do
                    local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                    places[#places + 1] = { localPosition = { outer * share * c, outer * share * s, d.z + mount.side * d.h },
                        surfaceNormal = { 0, 0, mount.side } }
                end
            end
        end
        local first = table.remove(places, 1)
        HullCommon:socketPair(builder, { pairId = mount.id, surfaceBand = mount.band, mountSizeClass = mount.size,
                mountRole = mount.role, alternatives = places },
            first.localPosition[1], first.localPosition[2], first.localPosition[3], first.surfaceNormal, pad, builder.Tag.Body)
    end
    -- The end decks' outer faces, the highest (least z) and the lowest; should those be hidden, the
    -- faces of the decks nearer the hub on that side, each round the spire and out across it.
    local hc, hs = math.cos(math.rad(HEAVY_DEG)), math.sin(math.rad(HEAVY_DEG))
    for _, face in ipairs({ { side = -1, id = "station_heavy_top" }, { side = 1, id = "station_heavy_bottom" } }) do
        local onSide = {}
        for _, d in ipairs(decks) do
            if (d.z - hub.z) * face.side >= 0 then onSide[#onSide + 1] = d end
        end
        table.sort(onSide, function(a, b) return (a.z - b.z) * face.side > 0 end)
        local places = {}
        for k, d in ipairs(onSide) do
            local z = d.z + face.side * d.h
            -- Its face where it lies open: past the spire, and past the next deck out along it (its
            -- face's middle under that deck).
            local outward = onSide[k - 1]
            local inner = math.max(spireGirth(z), outward and outward.r * 1.05 or 0)
            -- Out to its flat face's edge, or on a dome's or a lens's slope round its small cap (a
            -- socket snaps onto the surface there, its normal tilted out).
            local outer = d.r * math.max(DECK_FACE[deckShape] or DECK_FACE.drum, HEAVY_SLOPE)
            -- A deck whose face is no wider than the spire has none to stand on.
            if outer > inner * 1.4 or (outward and outer > inner + pad * 2) then
                for _, share in ipairs(HEAVY_SHARE) do
                    for _, deg in ipairs(HEAVY_ALT_DEG) do
                        local r = inner + (outer - inner) * share
                        local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                        places[#places + 1] = { localPosition = { r * c, r * s, z }, surfaceNormal = { 0, 0, face.side } }
                    end
                end
            end
        end
        -- Last, should fittings stand over every face (a foundry's fins, a refinery's tanks): the decks'
        -- rims on that side, facing out.
        for _, d in ipairs(onSide) do
            for _, deg in ipairs(HEAVY_RIM_DEG) do
                local c, s = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                places[#places + 1] = { localPosition = { d.r * c, d.r * s, d.z + face.side * d.h * HEAVY_RIM_UP },
                    surfaceNormal = { c, s, 0 } }
            end
        end
        local first = table.remove(places, 1)
        if first then
            -- Resting outward from the spire: its normal is along it, where a turret rests by default.
            HullCommon:socketPair(builder, { pairId = face.id, surfaceBand = Band.Top,
                    mountSizeClass = MountSizeClass.L, mountRole = MountRole.Heavy, facing = { hc, hs, 0 },
                    alternatives = places },
                first.localPosition[1], first.localPosition[2], first.localPosition[3], first.surfaceNormal, pad,
                builder.Tag.Body)
        end
    end
end

---A docking pier from `root` out along angle `a` at height `z`, `len` long; marks its port.
-- A cube of half-size `h` round x, y, z (a light).
local function cube(builder, x, y, z, h)
    builder:panel({ x - h, y, z, 0, h, h }, { x + h, y, z, 0, h, h })
end

-- The pattern of the `i`th of a row of lights: every `every`th a beacon, red and amber by turns.
local function lightPattern(i, every)
    if i % every ~= 0 then return HullBuilder.Light.Steady end
    return (i / every) % 2 == 1 and HullBuilder.Light.Red or HullBuilder.Light.Amber
end

-- How far a pier's end reaches along the spire, in R: toward -z, toward +z, and to either side of it.
local PIER_REACH = { truss = { 0.7, 0.7, 1.6 }, shard = { 1.7, 1.7, 1.0 }, stalk = { 1.3, 1.3, 1.1 },
    bridge = { 3.8, 1.4, 1.3 } }

local function pier(ctx, rootR, a, z, len)
    local builder, form, style, R, rng = ctx.builder, ctx.form, ctx.style, ctx.R, ctx.rng
    local c, s = math.cos(a), math.sin(a)
    local root, tipR = { c * rootR, s * rootR, z }, rootR + len
    local tip = { c * tipR, s * tipR, z }
    local mouth
    if style.pier == "truss" then
        -- Two booms with crossbars, a box frame at the end round the berth.
        local gap = R * 0.4
        for _, dz in ipairs({ -gap, gap }) do
            beam(builder, { root[1], root[2], z + dz }, { tip[1], tip[2], z + dz }, R * 0.12, R * 0.12)
        end
        local bars = math.floor(len / (R * 1.6))
        for k = 1, bars do
            local d = rootR + len * k / (bars + 1)
            beam(builder, { c * d, s * d, z - gap }, { c * d, s * d, z + gap }, R * 0.08, R * 0.08)
        end
        local w = R * 1.1
        local px, py = -s, c
        builder:tagged(builder.Tag.Body, function()
            beam(builder, { tip[1] + px * w, tip[2] + py * w, z }, { tip[1] - px * w, tip[2] - py * w, z }, R * 0.3, R * 0.5)
            for _, side in ipairs({ -1, 1 }) do
                local e = { tip[1] + px * w * side, tip[2] + py * w * side, z }
                beam(builder, e, { e[1] + c * R * 1.6, e[2] + s * R * 1.6, z }, R * 0.22, R * 0.45)
            end
        end)
        mouth = tipR + R * 1.0
    elseif style.pier == "shard" then
        sweep(builder, path(root, tip, 4), { R * 0.5, R * 0.42, R * 0.36, R * 0.3, R * 0.26 }, 6)
        local pr = R * 0.9
        builder:tagged(builder.Tag.Body, function()
            tube(builder, form, { { z - pr * 1.8, pr * 0.12 }, { z - pr * 0.4, pr }, { z + pr * 0.4, pr }, { z + pr * 1.8, pr * 0.12 } }, tip[1], tip[2])
        end)
        mouth = tipR + pr * 1.2
    elseif style.pier == "stalk" then
        local bow = { -s * len * 0.15, c * len * 0.15, (rng:getUniform() < 0.5 and -1 or 1) * len * 0.12 }
        sweep(builder, path(root, tip, 8, bow), { R * 0.5, R * 0.4, R * 0.33, R * 0.28, R * 0.26, R * 0.26, R * 0.28, R * 0.32, R * 0.36 }, 10)
        local pr = R * 1.0
        builder:tagged(builder.Tag.Body, function()
            tube(builder, form, { { z - pr * 1.2, pr * 0.2 }, { z - pr * 0.7, pr * 0.9 }, { z, pr }, { z + pr * 0.7, pr * 0.9 }, { z + pr * 1.2, pr * 0.2 } },
                tip[1], tip[2])
        end)
        mouth = tipR + pr * 1.2
    else
        -- A massive bridge to a block, towers on the block.
        beam(builder, root, tip, R * 0.5, R * 0.35)
        local br = R * 1.1
        builder:tagged(builder.Tag.Body, function() drum(builder, form, z - br * 1.2, z + br * 1.2, br, br, tip[1], tip[2]) end)
        for _, side in ipairs({ -1, 1 }) do
            local e = { tip[1] + -s * br * 0.55 * side, tip[2] + c * br * 0.55 * side, z - br * 1.2 }
            beam(builder, e, { e[1], e[2], e[3] - R * rng:getUniformRange(1.2, 2.4) }, R * 0.2, R * 0.2)
        end
        mouth = tipR + br * 1.2
    end
    builder:port(c * mouth, s * mouth, z, c, s, 0)
end

---@param seed integer
---@param params table {form, kind, height, girth, parts, albedo, smoothAngle} (ranges {lo, hi})
---@return table {mesh, sockets, ports, generator}
function StationHull:generate(seed, params)
    params = params or {}
    local rng = RNG.Create(seed)
    local form, kind = params.form or "industrial", params.kind or "Outpost"
    local style = STYLES[form] or STYLES.industrial
    local outpost, colony = kind == "Outpost", kind == "Colony"
    local H = pick(rng, params.height or { 26, 34 }) * (outpost and 0.55 or 1)
    local R = pick(rng, params.girth or { 0.9, 1.15 })
    local builder = HullBuilder()
    -- Its mounts' pads in its style's form (`MountPads`).
    builder.mountForm = params.form
    builder.mountAxis = { 0, 0, 1 }
    local ctx = { builder = builder, rng = rng, form = form, style = style, H = H, R = R }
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
            for _, p in ipairs(segment(ctx, z, z + L, r)) do profile[#profile + 1] = p end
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
            needle(ctx, { 0, 0, e }, { 0, 0, side }, len, R * 0.2)
            -- A strobe on its tip
            builder:tagged(builder.Tag.Light + HullBuilder.Light.Strobe, function()
                cube(builder, 0, 0, e + side * len * 0.97, R * 0.06)
            end)
            local small = rng:getInt(2, 4)
            local er = spireGirth(e) * 0.6
            for i = 1, small do
                local a = (i - 1) / small * math.pi * 2
                needle(ctx, { math.cos(a) * er, math.sin(a) * er, e }, { 0, 0, side }, H * rng:getUniformRange(0.025, 0.05), R * 0.08)
            end
        end
    end

    -- Decks round the hub, stepping in above and below it.
    local hubR = R * rng:getUniformRange(3.2, 4.0) * (outpost and 0.7 or 1)
    local hubH = R * 0.55
    deck(ctx, hubZ, hubH, hubR)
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
            deck(ctx, zc, h, r)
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
        habitats[2] = { z = from + side * H * rng:getUniformRange(0.1, 0.16), r = ringR * rng:getUniformRange(0.55, 0.75),
            tr = tr * 0.8, th = th * 0.8 }
    end
    -- Each ring turns on its spokes about the spire (a moving part: `StationMotionSystem` spins it):
    -- how hard it pulls at its rim (g) and which way, from the seed (no draw of the station's own).
    for k, hab in ipairs(habitats) do
        local h = RNG.Create(seed + 7919 * k):getUniform()
        hab.part = builder:part({ 0, 0, hab.z }, { 0, 0, 1 },
            { kind = "ring", gravity = 0.3 + 0.7 * h, sign = h < 0.5 and 1 or -1 })
    end
    for _, hab in ipairs(habitats) do
        builder:inPart(hab.part, function()
            builder:tagged(builder.Tag.Body, function() ring(builder, hab.z, hab.r, hab.tr, hab.th, style.ringSides, style.lumpy, style.ringBevel, style.squareRing) end)
            -- Rooted well inside the hub, so a spoke turning past a deck's flat side never shows its end.
            local inner = girthAt(hab.z) * 0.7
            for i = 1, spokes do
                local a = turn + (i - 1) / spokes * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                local a0, a1 = { c * inner, s * inner, hab.z }, { c * (hab.r - hab.tr * 0.8), s * (hab.r - hab.tr * 0.8), hab.z }
                if style.lumpy then
                    sweep(builder, path(a0, a1, 6, { 0, 0, (i % 2 == 0 and 1 or -1) * hab.r * 0.12 }), R * 0.16, 8)
                else
                    beam(builder, a0, a1, R * 0.12, R * 0.12)
                end
            end
            if style.ringNeedles then
                local n = spokes * rng:getInt(2, 4)
                for i = 1, n do
                    local a = turn + (i - 0.5) / n * math.pi * 2
                    local c, s = math.cos(a), math.sin(a)
                    for _, side in ipairs({ -1, 1 }) do
                        if rng:getUniform() < 0.7 then
                            needle(ctx, { c * hab.r, s * hab.r, hab.z + side * hab.th * 0.8 }, { 0, 0, side },
                                R * rng:getUniformRange(1.2, 3.0), R * 0.07)
                        end
                    end
                end
            end
        end)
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
        local a = turn + math.pi / spokes * (i % 2 == 0 and 1 or 0) + (i - 1) / piers * math.pi * 2 + math.pi / (spokes * 2)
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
        pier(ctx, rootR, a, zp, len)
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
    builder:tagged(builder.Tag.Light + HullBuilder.Light.Green, function()
        for _, p in ipairs(builder.ports) do
            local x, y, z = p[1] - p[4] * R * 0.8, p[2] - p[5] * R * 0.8, p[3] - p[6] * R * 0.8
            local px, py = -p[5], p[4]
            for _, o in ipairs({ { px, py, 0 }, { -px, -py, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }) do
                cube(builder, x + o[1] * R * 0.55, y + o[2] * R * 0.55, z + o[3] * R * 0.55, R * 0.04)
            end
        end
    end)

    -- Structures hanging under the lowest deck.
    local hangers = outpost and 0 or rng:getInt(0, 3)
    for i = 1, hangers do
        local a = turn + (i - 0.5) / math.max(hangers, 1) * math.pi * 2
        local d = lowest.r * rng:getUniformRange(0.45, 0.7)
        local z0 = lowest.z + lowest.h * 0.8
        local len = H * rng:getUniformRange(0.08, 0.2)
        local r0 = R * rng:getUniformRange(0.3, 0.45)
        local a0 = { math.cos(a) * d, math.sin(a) * d, z0 }
        sweep(builder, path(a0, { a0[1], a0[2], z0 + len }, 4), { r0, r0 * 0.9, r0 * 0.8, r0 * 0.5, r0 * 0.08 }, style.needles)
    end

    -- Detail, as on ships: machinery on the decks' faces, the ring and the spire; lights round the
    -- decks' undersides and the ring's rim (engine-tagged: they glow); an accent band round the ring.
    local function box(x, y, z, sx, sy, sz)
        builder:panel({ x - sx, y, z, 0, sy, sz }, { x + sx, y, z, 0, sy, sz })
    end
    local function scatter(n, place)
        for _ = 1, n do
            local a = rng:getUniformRange(0, math.pi * 2)
            local x, y, z, up = place(a)
            local w, d, h = R * rng:getUniformRange(0.08, 0.28), R * rng:getUniformRange(0.08, 0.28), R * rng:getUniformRange(0.06, 0.3)
            box(x, y, z + up * h, w, d, h)
        end
    end
    for _, d in ipairs(decks) do
        local inner = spireGirth(d.z) * 1.1
        for _, side in ipairs({ -1, 1 }) do
            scatter(math.floor(d.r / R * 5), function(a)
                local rr = rng:getUniformRange(inner, d.r * 0.85)
                return math.cos(a) * rr, math.sin(a) * rr, d.z + side * d.h * 0.95, side
            end)
        end
        -- Steady, every fourth a red or amber beacon (they blink: the hull shader's `navLight`)
        local lights = math.floor(d.r / R * 4)
        for i = 1, lights do
            local a = (i - 0.5) / lights * math.pi * 2
            local rr = d.r * 0.88
            builder:tagged(builder.Tag.Light + lightPattern(i, 4), function()
                box(math.cos(a) * rr, math.sin(a) * rr, d.z + d.h * 1.0, R * 0.045, R * 0.045, R * 0.035)
            end)
        end
    end
    for _, hab in ipairs(habitats) do
        builder:inPart(hab.part, function()
            for _, side in ipairs({ -1, 1 }) do
                scatter(math.floor(hab.r / R * 3), function(a)
                    local rr = hab.r + rng:getUniformRange(-0.5, 0.5) * hab.tr
                    return math.cos(a) * rr, math.sin(a) * rr, hab.z + side * hab.th * 0.9, side
                end)
            end
            local lights = math.floor(hab.r / R * 3)
            for i = 1, lights do
                local a = (i - 0.5) / lights * math.pi * 2
                local rr = hab.r + hab.tr * 0.95
                builder:tagged(builder.Tag.Light + lightPattern(i, 3), function()
                    box(math.cos(a) * rr, math.sin(a) * rr, hab.z, R * 0.04, R * 0.04, R * 0.04)
                end)
            end
            if style.segment ~= "terrace" then
                builder:tagged(builder.Tag.Inlay, function()
                    ring(builder, hab.z - hab.th * 0.95, hab.r, hab.tr * 0.85, R * 0.03, style.ringSides, style.lumpy, style.ringBevel, style.squareRing)
                end)
            end
        end)
    end
    scatter(math.floor(H / R * 3), function(a)
        local zz = rng:getUniformRange(zTop, zBot)
        local g = spireGirth(zz)
        return math.cos(a) * g, math.sin(a) * g, zz, 0
    end)

    -- Modules by job.
    local finTag = form == "organic" and builder.Tag.Hull or builder.Tag.Inlay
    if kind == "PowerPlant" then
        for side in pairs(reactorEnds) do
            local e = side < 0 and zTop or zBot
            local rr = R * rng:getUniformRange(1.4, 1.9)
            local zc = e + side * rr * 0.9
            local sphere = {}
            for k = 0, 8 do
                local t = 0.12 + k / 8 * (math.pi - 0.24)
                sphere[#sphere + 1] = { zc - rr * math.cos(t), rr * math.sin(t) }
            end
            tube(builder, form, sphere)
            builder:tagged(builder.Tag.Inlay, function()
                ring(builder, zc, rr * 1.35, rr * 0.1, rr * 0.14)
                ring(builder, zc - side * rr * 0.55, rr * 1.05, rr * 0.07, rr * 0.08)
            end)
            for i = 1, 4 do
                local a = (i - 0.5) / 4 * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                beam(builder, { c * rr * 0.6, s * rr * 0.6, zc }, { c * rr * 1.3, s * rr * 1.3, zc }, rr * 0.06, rr * 0.06)
            end
            local fins = rng:getInt(3, 6)
            local zf = side * H * rng:getUniformRange(0.28, 0.34)
            local reach = H * rng:getUniformRange(0.14, 0.2)
            local fturn = rng:getUniformRange(0, math.pi * 2)
            builder:tagged(finTag, function()
                for i = 1, fins do
                    local a = fturn + (i - 0.5) / fins * math.pi * 2
                    local c, s = math.cos(a), math.sin(a)
                    local inner = girthAt(zf) * 0.9
                    beam(builder, { c * inner, s * inner, zf }, { c * (inner + reach), s * (inner + reach), zf }, R * 0.1, R * 1.2)
                end
            end)
        end
    elseif kind == "Refinery" or kind == "OreWorks" then
        local trk = R * rng:getUniformRange(0.4, 0.55)
        local n = rng:getInt(4, 6)
        local z0, z1 = H * 0.18, H * rng:getUniformRange(0.28, 0.34)
        local d = math.max(girthAt(z0), girthAt(z1)) + trk * 1.05
        for i = 1, n do
            local a = (i - 1) / n * math.pi * 2
            local cx, cy = math.cos(a) * d, math.sin(a) * d
            local tank = {}
            for k, zz in ipairs({ z0, z0 + trk * 0.5, z1 - trk * 0.5, z1 }) do
                local sc = (k == 1 or k == 4) and 0.55 or 1
                local points = {}
                for j = 0, 11 do
                    local b = j / 12 * math.pi * 2
                    points[#points + 1] = { cx + math.cos(b) * trk * sc, cy + math.sin(b) * trk * sc }
                end
                tank[#tank + 1] = { z = zz, points = points }
            end
            builder:loft(tank)
        end
    elseif kind == "Foundry" or kind == "Fabricator" or kind == "PartsFactory" or kind == "Shipyard" then
        local zs = -H * 0.24
        builder:tagged(builder.Tag.Body, function()
            local g = spireGirth(zs)
            drum(builder, form, zs - H * 0.04, zs + H * 0.04, g + R * 0.9, g + R * 0.9)
        end)
        local fins = rng:getInt(4, 6)
        local zf = -H * 0.32
        local reach = H * rng:getUniformRange(0.15, 0.22)
        local fturn = rng:getUniformRange(0, math.pi * 2)
        builder:tagged(finTag, function()
            for i = 1, fins do
                local a = fturn + (i - 0.5) / fins * math.pi * 2
                local c, s = math.cos(a), math.sin(a)
                local inner = girthAt(zf) * 0.9
                beam(builder, { c * inner, s * inner, zf }, { c * (inner + reach), s * (inner + reach), zf }, R * 0.1, R * 1.2)
            end
        end)
    end

    -- A radar on the top deck's face: a mast, and on it a bar that turns (a moving part at a steady rate).
    -- On x = 0, where no pair of mounts stands (they're mirrored across it, kept apart from it).
    if not outpost then
        local top = decks[1]
        for _, d in ipairs(decks) do if d.z < top.z then top = d end end
        local z0 = top.z - top.h
        local y = (spireGirth(z0) + top.r * 0.85) * 0.5
        local z1 = z0 - R * 1.1
        beam(builder, { 0, y, z0 }, { 0, y, z1 }, R * 0.08, R * 0.08)
        builder:part({ 0, y, z1 }, { 0, 0, 1 }, { kind = "radar", rate = 0.6 }, function()
            beam(builder, { -R * 0.7, y, z1 - R * 0.08 }, { R * 0.7, y, z1 - R * 0.08 }, R * 0.1, R * 0.32)
            builder:tagged(builder.Tag.Light + HullBuilder.Light.Red, function()
                cube(builder, 0, y, z1 - R * 0.3, R * 0.05)
            end)
        end)
    end

    local spine = {}
    for _, p in ipairs(profile) do spine[#spine + 1] = { z = p[1], points = section(form, p[2], p[2]) } end
    HullParts:add(builder, spine, seed, params.parts)
    hardpoints(builder, decks, spireGirth, R, style.deck)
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
