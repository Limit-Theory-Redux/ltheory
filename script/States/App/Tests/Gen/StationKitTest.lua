-- The station generator's output stays what it was (`StationHull`, built from `StationKit`): every form
-- x every station kind x three seeds is built and hashed (the mesh's vertex positions, normals and
-- indices, the moving parts' meshes, and the sockets, ports, exhausts and parts' records) to a digest
-- that is compared with the golden table below; and each kit piece builds alone with a footprint. A
-- change to how stations look takes new digests (the dump below). Stations vary: a station grown from a
-- grammar keeps its shape apart from the same kind's other seeds in each form (their silhouettes'
-- overlap, `VARIETY`), the forms build each design apart, and a style's paint, plates and wear spread
-- over its seeds and kinds (`HullMaterials`' features).
--
--   LTHEORY_STATION_KIT_DUMP=<path>   write the digests as a Lua table to <path> (and the full
--                                     precision values to <path>.full) instead of comparing them
local Application = require('States.Application')
local HullBuilder = require('Shared.Generation.Hulls.HullBuilder')
local HullGenerators = require('Modules.Constructs.Managers.Generators.HullGenerators')
local StationKit = require('Shared.Generation.Hulls.StationKit')
local MeshDigest = require('Shared.Tools.MeshDigest')
local HullStyleDefs = require('Shared.Definitions.HullStyleDefs')
local HullMaterials = require('Shared.Helpers.HullMaterials')
local Rulesets = require('Config.Gen.Rulesets')

---@class StationKitTest: Application
local StationKitTest = Subclass('StationKitTest', Application)

local FORMS = { "industrial", "crystalline", "organic", "ancient" }
local KINDS = { "Outpost", "Colony", "Den", "PowerPlant", "Refinery", "OreWorks", "Foundry", "Fabricator",
    "PartsFactory", "Shipyard" }
local SEEDS = { 11, 4242, 987654 }
-- What the styles give their stations (`HullStyleDefs`), so the parts' greebles and plates are built too.
local PARTS = { greebles = 60, plates = 40 }

local DUMP = os.getenv('LTHEORY_STATION_KIT_DUMP')
-- Variety: more seeds for the stations grown from grammars; how far apart their silhouettes stay at least
-- (1 minus the overlap of their filled cells), on average over a kind's seeds in a form and for its two
-- nearest; the cells across a silhouette.
local VARIETY = { seeds = { 11, 4242, 987654, 31337, 271828 }, mean = 0.22, nearest = 0.05, cells = 24 }

-- The golden digests, by `form/kind/seed`.
local GOLDEN = {
    ["industrial/Outpost/11"] = "49852479b38c1952",
    ["industrial/Outpost/4242"] = "9fa9fe13ba952940",
    ["industrial/Outpost/987654"] = "2eeeb8176a872a6e",
    ["industrial/Colony/11"] = "952768d8f36c9b41",
    ["industrial/Colony/4242"] = "d2e5daf1bb5a3eac",
    ["industrial/Colony/987654"] = "9aefe47bb10507ca",
    ["industrial/Den/11"] = "cebed0f7506cdb66",
    ["industrial/Den/4242"] = "61ad94f9a8dc1534",
    ["industrial/Den/987654"] = "3ca0455b35585d04",
    ["industrial/PowerPlant/11"] = "3702902439d25741",
    ["industrial/PowerPlant/4242"] = "cb76f9865a6d238d",
    ["industrial/PowerPlant/987654"] = "338c81a99861d684",
    ["industrial/Refinery/11"] = "66f41c35a26f7394",
    ["industrial/Refinery/4242"] = "a4bf033fd87aacf4",
    ["industrial/Refinery/987654"] = "9a94d07ee9743967",
    ["industrial/OreWorks/11"] = "631958bd72a67030",
    ["industrial/OreWorks/4242"] = "b22ea705296ec0e4",
    ["industrial/OreWorks/987654"] = "c91a40ed4248049c",
    ["industrial/Foundry/11"] = "d30bc0796ce3735c",
    ["industrial/Foundry/4242"] = "cc1fe87ffe90c074",
    ["industrial/Foundry/987654"] = "17ff2ec9b13d1b64",
    ["industrial/Fabricator/11"] = "f157770c9b8fcdc9",
    ["industrial/Fabricator/4242"] = "6f7cbf5bbc86d7d2",
    ["industrial/Fabricator/987654"] = "fee46c55e17cfe76",
    ["industrial/PartsFactory/11"] = "73b2846ffdb41c9e",
    ["industrial/PartsFactory/4242"] = "e2edc34c6d51df95",
    ["industrial/PartsFactory/987654"] = "629b65eba137a8be",
    ["industrial/Shipyard/11"] = "5cb793a269947749",
    ["industrial/Shipyard/4242"] = "78ef8b2ae73968d9",
    ["industrial/Shipyard/987654"] = "384d5399022c7d66",
    ["crystalline/Outpost/11"] = "d0640c448d8a0961",
    ["crystalline/Outpost/4242"] = "ed6b1b11282b94c0",
    ["crystalline/Outpost/987654"] = "bd6ec0d260c83b7f",
    ["crystalline/Colony/11"] = "9a11236d489f53a6",
    ["crystalline/Colony/4242"] = "db1a715e6f563331",
    ["crystalline/Colony/987654"] = "d01769dc98674503",
    ["crystalline/Den/11"] = "c6166774d0e51b1b",
    ["crystalline/Den/4242"] = "a7058b68b134bb95",
    ["crystalline/Den/987654"] = "4fbfb37286546ec5",
    ["crystalline/PowerPlant/11"] = "8c4a45e8f88d0701",
    ["crystalline/PowerPlant/4242"] = "5945b8948ebfb2a9",
    ["crystalline/PowerPlant/987654"] = "13c64fb4a4b1df53",
    ["crystalline/Refinery/11"] = "1df81969f563a8cc",
    ["crystalline/Refinery/4242"] = "9f5bb60bd4e6f484",
    ["crystalline/Refinery/987654"] = "57d23b92dce507c5",
    ["crystalline/OreWorks/11"] = "b8f8bcbee194b537",
    ["crystalline/OreWorks/4242"] = "fbeeaf2c11a05a55",
    ["crystalline/OreWorks/987654"] = "13b6a94a820d5717",
    ["crystalline/Foundry/11"] = "929286bd9fc9d180",
    ["crystalline/Foundry/4242"] = "873c6e99f0107258",
    ["crystalline/Foundry/987654"] = "7545ff42a0fee12f",
    ["crystalline/Fabricator/11"] = "9f317834449bd0c3",
    ["crystalline/Fabricator/4242"] = "eadae439393aedca",
    ["crystalline/Fabricator/987654"] = "ce16770afced5157",
    ["crystalline/PartsFactory/11"] = "0be82e9cb414d9b9",
    ["crystalline/PartsFactory/4242"] = "b482f7961819323d",
    ["crystalline/PartsFactory/987654"] = "258c965e422a80dd",
    ["crystalline/Shipyard/11"] = "84e787f89e19b9b1",
    ["crystalline/Shipyard/4242"] = "87e86f442c7dd771",
    ["crystalline/Shipyard/987654"] = "35a1ca1ef9912d69",
    ["organic/Outpost/11"] = "c92cebe49c2cbd09",
    ["organic/Outpost/4242"] = "28415adadfb68a25",
    ["organic/Outpost/987654"] = "d28533f2db7790d7",
    ["organic/Colony/11"] = "29e151d08ab75cdf",
    ["organic/Colony/4242"] = "115f9fd01a1fe677",
    ["organic/Colony/987654"] = "5e34ec803a5e466b",
    ["organic/Den/11"] = "891042189ed6654f",
    ["organic/Den/4242"] = "1de66e82ad4dcbb9",
    ["organic/Den/987654"] = "2f00f2555fc662c4",
    ["organic/PowerPlant/11"] = "eac638e096e87455",
    ["organic/PowerPlant/4242"] = "42618cc700db547a",
    ["organic/PowerPlant/987654"] = "ca82faf30c677414",
    ["organic/Refinery/11"] = "56986a20b52fe247",
    ["organic/Refinery/4242"] = "94c8b86fc6f8a2ae",
    ["organic/Refinery/987654"] = "0593da831cbf2320",
    ["organic/OreWorks/11"] = "2c01566ccd757581",
    ["organic/OreWorks/4242"] = "044f6b4f35e124cc",
    ["organic/OreWorks/987654"] = "de5ba49ebd19a389",
    ["organic/Foundry/11"] = "de75e5bac837b189",
    ["organic/Foundry/4242"] = "d169c21c8addf6cf",
    ["organic/Foundry/987654"] = "99b7ac1e19ade9e5",
    ["organic/Fabricator/11"] = "2e6ad033adcc00be",
    ["organic/Fabricator/4242"] = "590f94e5ab8edfb6",
    ["organic/Fabricator/987654"] = "a9ed73fa67e52d9f",
    ["organic/PartsFactory/11"] = "01195192a56a35d1",
    ["organic/PartsFactory/4242"] = "06b367a0ebde5469",
    ["organic/PartsFactory/987654"] = "84889a40a862f675",
    ["organic/Shipyard/11"] = "4db3b80a706efec7",
    ["organic/Shipyard/4242"] = "33b3a2d6fb6b53c3",
    ["organic/Shipyard/987654"] = "887a04c4398e5623",
    ["ancient/Outpost/11"] = "0ba3690dcb4a8fc2",
    ["ancient/Outpost/4242"] = "7ad5b2dd367fa6c6",
    ["ancient/Outpost/987654"] = "ec748fd64694365b",
    ["ancient/Colony/11"] = "4d2b08dac1d81ec3",
    ["ancient/Colony/4242"] = "f5f38d3584f8e866",
    ["ancient/Colony/987654"] = "4bdcf4f1e67d0018",
    ["ancient/Den/11"] = "618768d317b4dffc",
    ["ancient/Den/4242"] = "92fdc78eede4bf0f",
    ["ancient/Den/987654"] = "18d1605e0ad7af59",
    ["ancient/PowerPlant/11"] = "538ba9f306e0dff6",
    ["ancient/PowerPlant/4242"] = "16fb4d8344e7c39c",
    ["ancient/PowerPlant/987654"] = "c9ce1c1e401b8cd5",
    ["ancient/Refinery/11"] = "a5a64f6a8deb04f1",
    ["ancient/Refinery/4242"] = "05d3349264fdd367",
    ["ancient/Refinery/987654"] = "b178a6cf9f5b9e64",
    ["ancient/OreWorks/11"] = "e0c27ae441b83723",
    ["ancient/OreWorks/4242"] = "306f5c00753d8829",
    ["ancient/OreWorks/987654"] = "eca882db285cfaa0",
    ["ancient/Foundry/11"] = "9dde1fb9fe5c9278",
    ["ancient/Foundry/4242"] = "987856d33e6e89a2",
    ["ancient/Foundry/987654"] = "1d3c70891161f0ba",
    ["ancient/Fabricator/11"] = "82be47e59cbc3100",
    ["ancient/Fabricator/4242"] = "82fd3d7de2a65b60",
    ["ancient/Fabricator/987654"] = "bbec6a2f8fbf65ca",
    ["ancient/PartsFactory/11"] = "442e7a7d0eff36e6",
    ["ancient/PartsFactory/4242"] = "ccbbd53dcd21d28e",
    ["ancient/PartsFactory/987654"] = "470377b3f55dd096",
    ["ancient/Shipyard/11"] = "2628d97acc816f6d",
    ["ancient/Shipyard/4242"] = "3d2a3f7adadd82a9",
    ["ancient/Shipyard/987654"] = "02c856cd5c116dba",
}

local stationLines, digestOfStation = MeshDigest.lines, MeshDigest.digest
local FULL = MeshDigest.FULL

function StationKitTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function StationKitTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("StationKitTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("StationKitTest: FAILED: %s", text)
    end
    return ok
end

local function build(form, kind, seed)
    local params = { form = form, kind = kind, parts = PARTS }
    for k, v in pairs(HullStyleDefs.stationEconomyParams(kind)) do params[k] = v end
    return HullGenerators:generate("station", seed, params)
end

---Builds every station and compares it with its golden digest (or dumps them).
function StationKitTest:checkGoldens()
    local dump, full = {}, DUMP and io.open(DUMP .. ".full", "w")
    local built = 0
    for _, form in ipairs(FORMS) do
        for _, kind in ipairs(KINDS) do
            for _, seed in ipairs(SEEDS) do
                local key = string.format("%s/%s/%d", form, kind, seed)
                local result = build(form, kind, seed)
                built = built + 1
                local digest = digestOfStation(result)
                self.digests = self.digests or {}
                self.digests[key] = digest
                if DUMP then
                    dump[#dump + 1] = string.format("    [\"%s\"] = \"%s\",", key, digest)
                    full:write("== ", key, "\n", table.concat(stationLines(result, FULL), "\n"), "\n")
                else
                    self:check(GOLDEN[key] == digest, "%s: digest %s matches the golden %s", key, digest,
                        tostring(GOLDEN[key]))
                end
            end
        end
    end
    if DUMP then
        full:close()
        local f = io.open(DUMP, "w")
        f:write(table.concat(dump, "\n"), "\n")
        f:close()
        Log.Info("StationKitTest: wrote %d digests to %s", built, DUMP)
    end
end

---A piece built alone, in a builder and context of its own: its footprint and the builder.
local function alone(form, build)
    local builder = HullBuilder()
    local ctx = StationKit:context(builder, RNG.Create(7), form, 30, 1)
    local footprint = build(ctx, builder)
    return footprint, builder
end

local function sound(footprint)
    if not footprint or not (footprint.radius > 0) or footprint.radius == math.huge then return false end
    for i = 1, 3 do
        if not (footprint.min[i] <= footprint.max[i]) then return false end
    end
    return true
end

-- A steady girth for the pieces that wrap the spire.
local function girth() return 1 end

---Each kit piece builds alone with a footprint, in every form.
function StationKitTest:checkPieces()
    for _, form in ipairs(FORMS) do
        local function piece(name, build, after)
            local footprint, builder = alone(form, build)
            local ok = sound(footprint)
            if ok and after then ok = after(builder) end
            self:check(ok, "%s: the %s builds alone with a footprint (radius %.3f)", form, name,
                footprint and footprint.radius or 0)
        end
        local hab = function() return { z = 0, r = 8, tr = 1, th = 0.5 } end
        local decks = { { z = 0, r = 3.5, h = 0.5 }, { z = -1.5, r = 2.5, h = 0.4 } }
        piece("segment", function(ctx) return select(2, StationKit:segment(ctx, -5, 5, 1.5)) end)
        piece("deck", function(ctx) return StationKit:deck(ctx, 0, 0.5, 3.5) end)
        piece("needle", function(ctx) return StationKit:needle(ctx, { 0, 0, 0 }, { 0, 0, 1 }, 3, 0.2) end)
        piece("scatter", function(ctx)
            return StationKit:scatter(ctx, 4, function(a) return math.cos(a) * 3, math.sin(a) * 3, 0, 1 end)
        end)
        piece("strobe", function(ctx) return StationKit:strobe(ctx, 2) end)
        piece("pier", function(ctx) return StationKit:pier(ctx, 3, 0.7, 0, 10) end,
            function(builder) return #builder.ports == 1 end)
        piece("bay lights", function(ctx, builder)
            builder:port(5, 0, 0, 1, 0, 0)
            return StationKit:bayLights(ctx)
        end)
        piece("habitat", function(ctx, builder)
            local h = hab()
            StationKit:habitatPart(ctx, 5, 1, h)
            return StationKit:habitat(ctx, h, 4, 0.3, 2)
        end, function(builder)
            -- Only a round ring turns: a square one (Ancient) is built into the hull, no moving part.
            return #builder.parts == (StationKit:context(HullBuilder(), RNG.Create(7), form, 30, 1).style.squareRing
                and 0 or 1)
        end)
        piece("habitat detail", function(ctx)
            local h = hab()
            StationKit:habitatPart(ctx, 5, 1, h)
            return StationKit:habitatDetail(ctx, h)
        end)
        piece("deck detail", function(ctx) return StationKit:deckDetail(ctx, decks[1], 1) end)
        piece("pod", function(ctx) return StationKit:pod(ctx, { 1, 0, 0 }, 4, 0.4) end)
        piece("pier to a hangar", function(ctx) return StationKit:pier(ctx, 1, 0.7, 0, 9, { w = 1.4, h = 0.9, d = 2 }) end,
            function(builder) return #builder.ports == 1 and builder.ports[1].hw == 0.7 end)
        piece("hangar", function(ctx) return StationKit:hangar(ctx, 0.7, 0, 6, 8, 1.4, 0.9) end)
        for _, look in ipairs({ "habitat", "works", "tanks", "power" }) do
            piece("bulk of " .. look, function(ctx)
                local pieces, footprint = StationKit:bulk(ctx, { { -6, -2, 0.8, 7 }, { 2, 6, 0.8, 7 } }, 0.3, 5,
                    { look, look, look, look, look }, function(a) return math.abs(a - 0.3) < 0.1 end)
                return #pieces > 0 and footprint or nil
            end)
        end
        piece("build frame", function(ctx) return StationKit:buildFrame(ctx, 1, -6, 6, 4, 1.5, 0.8) end)
        piece("reactor", function(ctx) return StationKit:reactor(ctx, -1, -13, girth) end)
        piece("tanks", function(ctx) return StationKit:tanks(ctx, girth) end)
        piece("smelter", function(ctx) return StationKit:smelter(ctx, girth, girth) end)
        piece("radar", function(ctx) return StationKit:radar(ctx, decks, girth) end,
            function(builder) return #builder.parts == 1 end)
        piece("footing", function(ctx) return StationKit:footing(ctx, -0.5, 0.5, 1) end)
        piece("strut", function(ctx) return StationKit:strut(ctx, { 0, 0, 0 }, { 1, 2, 3 }, 0.2) end)
        piece("block", function(_, builder)
            return StationKit:block(builder, { { 0, 0, 1 }, { 1, 0, 1 }, { 1, 1, 1.2 }, { 0, 1, 1 }, { 0, 0, 0 }, { 1, 0, 0 },
                { 1, 1, 0 }, { 0, 1, 0 } })
        end, function(builder) return #builder.tris == 12 end)
        piece("bar", function(_, builder) return StationKit:bar(builder, { 0, 0, 0 }, { 1, 2, 3 }, 0.1) end)
        piece("lattice", function(ctx) return StationKit:lattice(ctx, { 0, 0, 0 }, { 1, 2, 6 }, 0.3, 0.05) end)
        piece("stripes", function(ctx, builder)
            return StationKit:stripes(builder, { 0, 0, 0 }, { 4, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, 0.5, 0.1, 8)
        end)
        -- The entrances: walls round the throat (one ray missing), struts to two, an arm to a berth; the
        -- den's and the hideout's also cut into the rock (set back, outline to the rim, grimed).
        local walls = { 7, 6.5, 8, false, 7.5, 6, 6.8, 7.2, 9, 6.6 }
        for _, name in ipairs({ "blastDoor", "hangarSlot", "headframe" }) do
            for _, cut in ipairs({ false, true }) do
                piece(name .. (cut and " cut in" or ""), function(ctx)
                    return StationKit[name](StationKit, ctx, { r = 4, tr = 0.4, th = 0.6, walls = walls,
                        struts = { { 0, 7 }, { 2, 6.5 } }, arms = { { 1, 8, 5 } }, mouthZ = 3,
                        lamp = HullBuilder.Light.DimRed, lamps = 3, rough = 0.5,
                        sink = cut and 0.4 or nil, rim = cut and 0.5 or nil, grime = cut and 0.5 or nil })
                end, function(builder)
                    -- The way through kept clear (nothing nearer the axis than r - tr / 2); a cut-in
                    -- den's or hideout's faces grimed.
                    local grimed = false
                    for _, v in ipairs(builder.vertices) do
                        if v[1] * v[1] + v[2] * v[2] < 3.8 * 3.8 - 1e-6 then return false end
                        if v[5] > 0 and v[5] < 0.5 then grimed = true end
                    end
                    return grimed == (cut and name ~= "headframe")
                end)
            end
        end
        -- The hardpoints are sockets on the decks' hull: built over decks, they come out of `finish`.
        local _, builder = alone(form, function(ctx, b)
            for _, d in ipairs(decks) do StationKit:deck(ctx, d.z, d.h, d.r) end
            StationKit:hardpoints(b, decks, girth, 1, ctx.style.deck)
        end)
        local _, sockets = builder:finish(1, true, 30, { x = 0 })
        self:check(#sockets > 0, "%s: the hardpoints build alone on decks: %d sockets", form, #sockets)
    end
end

---A station's silhouettes, down its axis (x, y) and across it (x, z), as sets of filled cells: each vertex
---marks its cell, the views scaled to the station's largest extent and centred on its bounds.
local function silhouette(mesh)
    local n = mesh:getVertexCount()
    local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    for i = 0, n - 1 do
        local v = mesh:getVertex(i)
        lo[1], hi[1] = math.min(lo[1], v.px), math.max(hi[1], v.px)
        lo[2], hi[2] = math.min(lo[2], v.py), math.max(hi[2], v.py)
        lo[3], hi[3] = math.min(lo[3], v.pz), math.max(hi[3], v.pz)
    end
    local size = math.max(hi[1] - lo[1], hi[2] - lo[2], hi[3] - lo[3], 1e-9)
    local c = VARIETY.cells
    local cells = {}
    local function cell(view, a, b, k1, k2)
        local i = math.floor(((a - (lo[k1] + hi[k1]) / 2) / size + 0.5) * (c - 1e-6))
        local j = math.floor(((b - (lo[k2] + hi[k2]) / 2) / size + 0.5) * (c - 1e-6))
        cells[view * c * c + i * c + j] = true
    end
    for i = 0, n - 1 do
        local v = mesh:getVertex(i)
        cell(0, v.px, v.py, 1, 2)
        cell(1, v.px, v.pz, 1, 3)
    end
    return cells
end

---How far apart two silhouettes are: 1 minus the share of their filled cells they share (0 the same).
local function apart(a, b)
    local both, either = 0, 0
    for k in pairs(a) do
        either = either + 1
        if b[k] then both = both + 1 end
    end
    for k in pairs(b) do if not a[k] then either = either + 1 end end
    return either == 0 and 0 or 1 - both / either
end

---Stations vary by seed and by style: shapes, then paint, plates and wear.
function StationKitTest:checkVariety()
    local grown = Rulesets.Stations.Standard.grammar
    self:checkPaint()
    for _, kind in ipairs(KINDS) do
        if grown[kind] then
            for _, form in ipairs(FORMS) do
                local shapes = {}
                for _, seed in ipairs(VARIETY.seeds) do
                    shapes[#shapes + 1] = silhouette(build(form, kind, seed).mesh)
                end
                local sum, count, nearest = 0, 0, math.huge
                for i = 1, #shapes do
                    for j = i + 1, #shapes do
                        local d = apart(shapes[i], shapes[j])
                        sum, count, nearest = sum + d, count + 1, math.min(nearest, d)
                    end
                end
                local mean = sum / count
                collectgarbage("collect") -- its meshes: forty stations' worth would pile up
                self:check(mean >= VARIETY.mean and nearest >= VARIETY.nearest,
                    "%s/%s: %d seeds' silhouettes %.2f apart on average, the nearest two %.2f", form, kind,
                    #shapes, mean, nearest)
            end
        end
        -- Each design built apart in every form.
        for _, seed in ipairs(SEEDS) do
            local seen, distinct = {}, 0
            for _, form in ipairs(FORMS) do
                local d = self.digests[string.format("%s/%s/%d", form, kind, seed)]
                if d and not seen[d] then seen[d], distinct = true, distinct + 1 end
            end
            self:check(distinct == #FORMS, "%s/%d: %d forms build %d different designs", kind, seed, #FORMS,
                distinct)
        end
    end
end

---A style's paint, plates and wear spread over its seeds, and heavy works are grimier than colonies.
function StationKitTest:checkPaint()
    local style = HullStyleDefs.styles.Industrial
    local function features(kind, seed)
        return HullMaterials.featuresOf(seed, HullStyleDefs.stationGenerationOf(style, kind).features)
    end
    local function spread(kind, name)
        local lo, hi, sum = math.huge, -math.huge, 0
        for seed = 1, 16 do
            local v = features(kind, seed * 7919)[name] or 0
            lo, hi, sum = math.min(lo, v), math.max(hi, v), sum + v
        end
        return hi - lo, sum / 16
    end
    for _, q in ipairs({ { "tone", 0.12 }, { "warmth", 0.04 }, { "plateScale", 0.25 } }) do
        local width = spread("Fabricator", q[1])
        self:check(width >= q[2], "a style's stations spread in %s over 16 seeds: %.2f (at least %.2f)", q[1],
            width, q[2])
    end
    -- Industrial has no rules of its own in the ruleset's `styles`: the station rules still reach it.
    self:check(features("Fabricator", 1).windows == true, "a style with no rules of its own: its stations "
        .. "still take the station rules (windows on)")
    local _, works = spread("OreWorks", "weathering")
    local _, colony = spread("Colony", "weathering")
    self:check(works > colony + 0.15, "ore works are grimier than colonies: weathering %.2f against %.2f", works,
        colony)
end

function StationKitTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkGoldens()
        if not DUMP then
            self:checkPieces()
            self:checkVariety()
        end
        Log.Info("StationKitTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return StationKitTest
