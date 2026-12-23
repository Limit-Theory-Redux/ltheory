-- The big working ships' generator (`FreighterHull`), as the styles build them (`HullStyleDefs`, the
-- ruleset's `layouts`): every style's big kind x three seeds builds within its triangle budget, its
-- size is the one `radiusOf` gives for its seed, its layout rolls the same every time, its cargo slots
-- lie within the hull, it has engines, its cranes, boom and drill are moving parts that move only while
-- the ship works (`StationMotionSystem`); and each design is hashed (`MeshDigest`) to a digest compared
-- with the golden table below, so a design keeps its look.
--
--   LTHEORY_FREIGHTER_DUMP=<path>   write the digests as a Lua table to <path> instead of comparing them
local Application = require('States.Application')
local HullGenerators = require('Modules.Constructs.Managers.Generators.HullGenerators')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local MeshDigest = require('Shared.Tools.MeshDigest')
local StationMotionSystem = require('Modules.Constructs.Systems.StationMotionSystem')
local Docking = require('Modules.Docking.Components')
local Economy = require('Modules.Economy.Components')

---@class FreighterHullTest: Application
local FreighterHullTest = Subclass('FreighterHullTest', Application)

local SEEDS = { 11, 4242, 987654 }
local DUMP = os.getenv('LTHEORY_FREIGHTER_DUMP')
-- The most triangles a design's full mesh may have: medium ships and heavy ones (doc/script/scale.md,
-- "Big ships").
local BUDGET = { medium = 160000, heavy = 170000 }
local HEAVY_FROM_M = 250

-- The most triangles an envelope (the coarse level and collision shape) may have.
local ENVELOPE_TRIS = 1500

-- The golden digests, by `style/kind/seed`.
local GOLDEN = {
    ["Alien/BulkFreighter/11"] = "9acdb8197d2c7000",
    ["Alien/BulkFreighter/4242"] = "19e7a1836bbe4e52",
    ["Alien/BulkFreighter/987654"] = "c02b30837f71a458",
    ["Alien/Constructor/11"] = "3d00e67860a048af",
    ["Alien/Constructor/4242"] = "15c6147b1013a750",
    ["Alien/Constructor/987654"] = "10c413fc48640301",
    ["Alien/ContainerShip/11"] = "690d8a81376052f2",
    ["Alien/ContainerShip/4242"] = "5b6b5347cd0e8c8a",
    ["Alien/ContainerShip/987654"] = "d3aec3007b8b8535",
    ["Alien/Freighter/11"] = "05fb1888fe44ff21",
    ["Alien/Freighter/4242"] = "18ab4fda5702bfdf",
    ["Alien/Freighter/987654"] = "58e4d076ec49076d",
    ["Alien/IndustryShip/11"] = "bc4ee157ac2d7dee",
    ["Alien/IndustryShip/4242"] = "5d52474f42d93bb0",
    ["Alien/IndustryShip/987654"] = "c4a4cf2ed5ca2b09",
    ["Alien/MiningBarge/11"] = "71095e41f46df032",
    ["Alien/MiningBarge/4242"] = "ddb0ac807eff8fff",
    ["Alien/MiningBarge/987654"] = "fcd2ddc58121a74a",
    ["Alien/Tanker/11"] = "06428ae04fa693d1",
    ["Alien/Tanker/4242"] = "42ab65b757d4843a",
    ["Alien/Tanker/987654"] = "7924287e9dec5ab1",
    ["Ancient/BulkFreighter/11"] = "dd95bfe3176106be",
    ["Ancient/BulkFreighter/4242"] = "8beac796a046d03f",
    ["Ancient/BulkFreighter/987654"] = "4c0d17517417fe48",
    ["Ancient/Constructor/11"] = "7c791ae0d73de195",
    ["Ancient/Constructor/4242"] = "d0f8b4c2ef605853",
    ["Ancient/Constructor/987654"] = "055ae02f437cca7a",
    ["Ancient/ContainerShip/11"] = "5637c63872594c0f",
    ["Ancient/ContainerShip/4242"] = "30f5bd80ab6f0c1b",
    ["Ancient/ContainerShip/987654"] = "12c0bbc8407b9253",
    ["Ancient/Freighter/11"] = "858db845f045435e",
    ["Ancient/Freighter/4242"] = "4cfeb6c8f8e5dd7f",
    ["Ancient/Freighter/987654"] = "992cfddf41fc2c6c",
    ["Ancient/IndustryShip/11"] = "2081520e77b8aa17",
    ["Ancient/IndustryShip/4242"] = "30e86b4e5165eb7f",
    ["Ancient/IndustryShip/987654"] = "abea1ca96cc7378c",
    ["Ancient/MiningBarge/11"] = "6686fc7a62cc3847",
    ["Ancient/MiningBarge/4242"] = "3bc72dca53f401f7",
    ["Ancient/MiningBarge/987654"] = "d65300a8247e3983",
    ["Ancient/Tanker/11"] = "98924169f938cda8",
    ["Ancient/Tanker/4242"] = "0432be8ea9e28b5b",
    ["Ancient/Tanker/987654"] = "7a6f04a7bc1b7f1c",
    ["Crystalline/BulkFreighter/11"] = "7ae666a0ef4763d7",
    ["Crystalline/BulkFreighter/4242"] = "6ff9b07301eee15a",
    ["Crystalline/BulkFreighter/987654"] = "e35bc2c74050af24",
    ["Crystalline/Constructor/11"] = "5c1ad067417feb14",
    ["Crystalline/Constructor/4242"] = "addbea28110e4c79",
    ["Crystalline/Constructor/987654"] = "336813fd74bda73e",
    ["Crystalline/ContainerShip/11"] = "907d8e35ace48380",
    ["Crystalline/ContainerShip/4242"] = "2075b066dd7884a7",
    ["Crystalline/ContainerShip/987654"] = "c23e8933d74f1694",
    ["Crystalline/Freighter/11"] = "52eea91440f72c2f",
    ["Crystalline/Freighter/4242"] = "fb6329796bb6171a",
    ["Crystalline/Freighter/987654"] = "2fdfd88c2ef6a527",
    ["Crystalline/IndustryShip/11"] = "41129c4e9909fd47",
    ["Crystalline/IndustryShip/4242"] = "80ab78722921b205",
    ["Crystalline/IndustryShip/987654"] = "3372b256489a4ee1",
    ["Crystalline/MiningBarge/11"] = "0a7e8a2e99910335",
    ["Crystalline/MiningBarge/4242"] = "7601446deaa04992",
    ["Crystalline/MiningBarge/987654"] = "2f4dc84de2ec8794",
    ["Crystalline/Tanker/11"] = "050b743e9e90b1c1",
    ["Crystalline/Tanker/4242"] = "4f6b08b321a6ac70",
    ["Crystalline/Tanker/987654"] = "052bf44253b7007b",
    ["Industrial/BulkFreighter/11"] = "7b99ec1c47c7ba89",
    ["Industrial/BulkFreighter/4242"] = "398f38eb55a466be",
    ["Industrial/BulkFreighter/987654"] = "13f349f360d8625c",
    ["Industrial/Constructor/11"] = "d2c837cbef905330",
    ["Industrial/Constructor/4242"] = "62fcbb63cb891020",
    ["Industrial/Constructor/987654"] = "b89f66a7af4169fe",
    ["Industrial/ContainerShip/11"] = "782622607663f71d",
    ["Industrial/ContainerShip/4242"] = "56785bdb4645cb3a",
    ["Industrial/ContainerShip/987654"] = "405fc45a6a7f36d3",
    ["Industrial/Freighter/11"] = "1b3d241788d76d2c",
    ["Industrial/Freighter/4242"] = "24339302f843b3d1",
    ["Industrial/Freighter/987654"] = "e8c10c78de2f68b5",
    ["Industrial/IndustryShip/11"] = "f096236db98e5cc8",
    ["Industrial/IndustryShip/4242"] = "b9c1fe7456e1671b",
    ["Industrial/IndustryShip/987654"] = "456e55dc98a84683",
    ["Industrial/MiningBarge/11"] = "ab6550f07f494665",
    ["Industrial/MiningBarge/4242"] = "c10e36ca63e3c6df",
    ["Industrial/MiningBarge/987654"] = "4e6501bd7f2a6cce",
    ["Industrial/Tanker/11"] = "ec9b2c6c1b126179",
    ["Industrial/Tanker/4242"] = "2219ef7b1ce59646",
    ["Industrial/Tanker/987654"] = "00d35e9d74eb84b6",
}

function FreighterHullTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function FreighterHullTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("FreighterHullTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("FreighterHullTest: FAILED: %s", text)
    end
    return ok
end

---Every style's big kinds, as {style, kind, generation}, in a fixed order.
local function designs()
    local list = {}
    local names = {}
    for name in pairs(HullStyles.styles) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        for _, kind in ipairs(HullStyles.BIG_KIND_ORDER) do
            local generation = HullStyles.generationOf(HullStyles.styles[name], kind)
            if generation and generation.id == "freighter" then
                list[#list + 1] = { style = name, kind = kind, generation = generation }
            end
        end
    end
    return list
end

---Whether a slot's extent lies within the finished hull (a radius of 1, a little slack for rounding).
local function within(slot)
    for _, key in ipairs({ "z0", "z1", "y" }) do
        if slot[key] and math.abs(slot[key]) > 1.001 then return false end
    end
    return true
end

---The farthest a mesh's vertex lies from the origin, the mesh moved by (x, y, z).
local function farthest(mesh, x, y, z)
    local far = 0
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        far = math.max(far, (v.px + x) ^ 2 + (v.py + y) ^ 2 + (v.pz + z) ^ 2)
    end
    return math.sqrt(far)
end

---How far a mesh reaches along z, and across it.
---@return table {along, across}
local function reach(mesh)
    local along, across = 0, 0
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        along, across = math.max(along, math.abs(v.pz)), math.max(across, v.px * v.px + v.py * v.py)
    end
    return { along = along, across = math.sqrt(across) }
end

function FreighterHullTest:checkDesigns()
    local freighter = HullGenerators:get("freighter")
    local list = designs()
    self:check(#list > 0, "there are big working ships to build: %d kinds", #list)
    local dump = {}
    for _, d in ipairs(list) do
        for _, seed in ipairs(SEEDS) do
            local key = string.format("%s/%s/%d", d.style, d.kind, seed)
            local result = HullGenerators:generate("freighter", seed, d.generation.params)
            local tris = result.mesh:getIndexCount() / 3
            local radiusM = freighter.radiusOf(seed, d.generation.params)
            local budget = radiusM >= HEAVY_FROM_M and BUDGET.heavy or BUDGET.medium
            self:check(tris > 0 and tris <= budget, "%s: %d triangles within the budget of %d", key, tris, budget)
            -- Built to a radius of 1 about its axis, its moving parts with it (a barge's drill is its nose).
            local r = farthest(result.mesh, 0, 0, 0)
            for _, part in ipairs(result.parts or {}) do
                r = math.max(r, farthest(part.mesh, part.pivot.x, part.pivot.y, part.pivot.z))
            end
            self:check(math.abs(r - 1) < 0.05 and result.generator.radiusM == radiusM,
                "%s: a radius of %.3f (about 1), its size %.0f m the one its seed gives", key, r, radiusM)
            local range = d.generation.params.radiusM
            self:check(radiusM >= range[1] and radiusM <= range[2], "%s: its size within %d..%d m", key,
                range[1], range[2])
            self:check(#result.exhausts > 0, "%s: %d engine exhausts", key, #result.exhausts)
            local slotsOk = true
            for _, slots in pairs(result.cargo) do
                for _, slot in ipairs(slots) do slotsOk = slotsOk and within(slot) end
            end
            self:check(slotsOk, "%s: its cargo slots lie within the hull", key)
            -- Its envelope: the level drawn small on screen and its collision shape, a fraction of the hull's
            -- triangles, lined up with the hull (finished as it was).
            local envelope = result.lods and result.lods[#result.lods]
            local envTris = envelope and envelope:getIndexCount() / 3 or 0
            self:check(envelope ~= nil and result.collision == envelope and envTris > 0
                and envTris <= ENVELOPE_TRIS and envTris <= tris / 8,
                "%s: an envelope of %d triangles (at most %d, an eighth of the hull's), its collision shape", key,
                envTris, ENVELOPE_TRIS)
            if envelope then
                local hc, ec = Vec3f(), Vec3f()
                result.mesh:getCenter(hc)
                envelope:getCenter(ec)
                local off = math.sqrt((hc.x - ec.x) ^ 2 + (hc.y - ec.y) ^ 2 + (hc.z - ec.z) ^ 2)
                self:check(off < 0.08 and envelope:getRadius() < 1.05 and envelope:getRadius() > 0.85,
                    "%s: the envelope lines up with the hull (centres %.3f apart, radius %.3f)", key, off,
                    envelope:getRadius())
            end
            -- Once more with its params laid over others, as a ship's are (`ShipGenerator`): the same hull, and its
            -- middle level as broad and as long as it is.
            local laid = setmetatable({ hull = 1 }, { __index = d.generation.params })
            local again = HullGenerators:generate("freighter", seed, laid)
            local whole, middle = reach(again.mesh), again.lods and #again.lods > 1 and reach(again.lods[1])
            self:check(middle and math.abs(middle.across / whole.across - 1) < 0.1
                and math.abs(middle.along / whole.along - 1) < 0.05,
                "%s: its middle level is as broad and long as the hull (%.2f and %.2f of it)", key,
                middle and middle.across / whole.across or 0, middle and middle.along / whole.along or 0)
            local digest = MeshDigest.digest(result)
            self:check(MeshDigest.digest(again) == digest, "%s: the same seed builds the same hull", key)
            if DUMP then
                dump[#dump + 1] = string.format("    [\"%s\"] = \"%s\",", key, digest)
            else
                self:check(GOLDEN[key] == digest, "%s: digest %s matches the golden %s", key, digest,
                    tostring(GOLDEN[key]))
            end
        end
    end
    if DUMP then
        local f = io.open(DUMP, "w")
        f:write(table.concat(dump, "\n"), "\n")
        f:close()
        Log.Info("FreighterHullTest: wrote %d digests to %s", #dump, DUMP)
    end
end

local function finite(x) return x == x and x ~= math.huge and x ~= -math.huge end

---The first vertex of a mesh whose position or normal is not finite, or whose normal is not unit; nil if none.
local function badVertex(mesh)
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        if not (finite(v.px) and finite(v.py) and finite(v.pz) and finite(v.nx) and finite(v.ny) and finite(v.nz)) then
            return i
        end
        local len2 = v.nx * v.nx + v.ny * v.ny + v.nz * v.nz
        if len2 < 0.25 then return i end
    end
    return nil
end

---Every design over many seeds (the gallery's among them) builds a mesh of finite positions and unit normals:
---a NaN in one draws a frame white through the bloom.
function FreighterHullTest:checkFinite()
    -- Where each design stands in the gallery (`LTHEORY_GALLERY_BIG=1`): a row of frigates per style, then a
    -- row per big kind; its seeds there are SEED + row * 101 + column.
    local list = designs()
    local rowOf, row, lastStyle = {}, 0, nil
    for _, d in ipairs(list) do
        if d.style ~= lastStyle then row, lastStyle = row + 1, d.style end
        row = row + 1
        rowOf[d] = row
    end
    for _, d in ipairs(list) do
        local seeds = {}
        for k = 1, 12 do seeds[#seeds + 1] = k * 7919 end
        for column = 1, 5 do seeds[#seeds + 1] = 20261128 + rowOf[d] * 101 + column end
        local bad = {}
        for _, seed in ipairs(seeds) do
            local result = HullGenerators:generate("freighter", seed, d.generation.params)
            local i = badVertex(result.mesh)
            if i then bad[#bad + 1] = string.format("%d (vertex %d)", seed, i) end
        end
        self:check(#bad == 0, "%s %s: finite positions and unit normals at %d seeds%s", d.style, d.kind, #seeds,
            #bad > 0 and (": not at " .. table.concat(bad, ", ")) or "")
    end
end

---The kinds' layouts differ in kind: a container ship has bays, a barge hoppers, a constructor gantries.
function FreighterHullTest:checkRoles()
    local wants = { ContainerShip = "bays", MiningBarge = "hoppers", Constructor = "gantries" }
    for _, d in ipairs(designs()) do
        local group = wants[d.kind]
        if group then
            local result = HullGenerators:generate("freighter", SEEDS[1], d.generation.params)
            self:check(#result.cargo[group] > 0, "%s %s: %d %s for its cargo", d.style, d.kind,
                #result.cargo[group], group)
        end
    end
end

-- The most triangles a full cargo look may have.
local CARGO_TRIS = 60000

---The kinds that carry their cargo in sight draw it (`cargoMesh`): nothing empty, more as they fill, within
---the hull's radius, and the same for the same fill.
function FreighterHullTest:checkCargoLook()
    local freighter = HullGenerators:get("freighter")
    local function trisOf(mesh) return mesh and mesh:getIndexCount() / 3 or 0 end
    for _, d in ipairs(designs()) do
        if d.kind == "ContainerShip" or d.kind == "MiningBarge" or d.kind == "Constructor" then
            local g = HullGenerators:generate("freighter", SEEDS[1], d.generation.params).generator
            local empty = freighter.cargoMesh(g, 0, 7)
            local quarter, full = freighter.cargoMesh(g, 0.25, 7), freighter.cargoMesh(g, 1, 7)
            local far, finiteAll = 0, true
            if full then
                for i = 0, full:getVertexCount() - 1 do
                    local v = full:getVertex(i)
                    far = math.max(far, math.sqrt(v.px * v.px + v.py * v.py + v.pz * v.pz))
                    local n = math.sqrt(v.nx * v.nx + v.ny * v.ny + v.nz * v.nz)
                    finiteAll = finiteAll and finite(v.px) and finite(v.py) and finite(v.pz) and math.abs(n - 1) < 1e-3
                end
            end
            -- A hopper's heap only rises (as many triangles), the others add pieces.
            local grows = trisOf(full) > trisOf(quarter)
            if d.kind == "MiningBarge" then
                grows = MeshDigest.digest({ mesh = full }) ~= MeshDigest.digest({ mesh = quarter })
            end
            self:check(empty == nil and trisOf(quarter) > 0 and grows and far <= 1.001 and trisOf(full) <= CARGO_TRIS,
                "%s %s: cargo of %d triangles at a quarter, %d full (at most %d), none empty, within the hull (%.3f)",
                d.style, d.kind, trisOf(quarter), trisOf(full), CARGO_TRIS, far)
            self:check(finiteAll, "%s %s: the full cargo's positions are finite and its normals unit", d.style, d.kind)
            local again = freighter.cargoMesh(g, 1, 7)
            self:check(full ~= nil and MeshDigest.digest({ mesh = again }) == MeshDigest.digest({ mesh = full }),
                "%s %s: the same fill builds the same cargo", d.style, d.kind)
        end
    end
end

---Its cranes, boom and drill are moving parts (`movingParts`): each within the hull, about a unit axis,
---and a crane's axis rolled with it round the ship (its mast stands along it).
function FreighterHullTest:checkMovingParts()
    local kinds = { crane = true, boom = true, drill = true }
    local withParts, list = 0, designs()
    for _, d in ipairs(list) do
        local result = HullGenerators:generate("freighter", SEEDS[1], d.generation.params)
        local ok, cranes, upright = true, 0, 0
        for _, part in ipairs(result.parts or {}) do
            local p, a = part.pivot, part.axis
            local info = part.info or {}
            ok = ok and kinds[info.kind] and math.abs(math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) - 1) < 1e-4
                and math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z) <= 1.001 and part.mesh:getIndexCount() > 0
                and (info.when == "docked" or info.when == "mining")
            if info.kind == "crane" then
                cranes = cranes + 1
                local sx, sy, sz, n = 0, 0, 0, part.mesh:getVertexCount()
                for i = 0, n - 1 do
                    local v = part.mesh:getVertex(i)
                    sx, sy, sz = sx + v.px, sy + v.py, sz + v.pz
                end
                if (sx * a.x + sy * a.y + sz * a.z) > 0 then upright = upright + 1 end
            end
        end
        withParts = withParts + (#(result.parts or {}) > 0 and 1 or 0)
        self:check(ok and upright == cranes,
            "%s %s: %d moving parts, each in the hull about a unit axis; %d of %d cranes stand along theirs",
            d.style, d.kind, #(result.parts or {}), upright, cranes)
    end
    -- Barges, freighters, bulk freighters and constructors carry cranes, a boom or a drill.
    self:check(withParts >= #list / 2, "%d of %d designs have moving parts", withParts, #list)

    -- Moving only while working: a crane swings while docked and ends its stroke where it was built; a
    -- drill turns while it mines and stays where it stopped.
    local docked, mining = false, false
    local owner = {
        get = function(_, kind)
            if kind == Docking.Docking and docked then
                return { getPhase = function() return Enums.DockingPhase.Docked end }
            elseif kind == Economy.Mining and mining then
                return { startedAt = 0 }
            end
        end,
    }
    local angle = StationMotionSystem.workingAngleOf
    local crane, craneKey = { phase = 0, sign = 1, swing = 1.2, when = "docked" }, {}
    local still = angle(craneKey, crane, 1, 0, owner)
    docked = true
    local start, mid = angle(craneKey, crane, 1, 10, owner), angle(craneKey, crane, 1, 10.5, owner)
    docked = false
    local finishing = angle(craneKey, crane, 1, 11, owner)
    local rest = angle(craneKey, crane, 1, 10 + math.pi + 0.01, owner)
    self:check(still == 0 and start == 0 and math.abs(mid - 1.2 * math.sin(0.5)) < 1e-9
        and math.abs(finishing - 1.2 * math.sin(1)) < 1e-9 and rest == 0,
        "a crane rests (%.2f), swings while docked (%.2f, %.2f), ends its stroke (%.2f) and rests (%.2f)",
        still, start, mid, finishing, rest)
    local drill, drillKey = { phase = 0, sign = 1, when = "mining" }, {}
    mining = true
    angle(drillKey, drill, 1, 0, owner)
    local turning = angle(drillKey, drill, 1, 2, owner)
    mining = false
    angle(drillKey, drill, 1, 3, owner)
    local stopped = angle(drillKey, drill, 1, 5, owner)
    self:check(math.abs(turning - 2) < 1e-9 and math.abs(stopped - 3) < 1e-9,
        "a drill turns while mining (%.2f) and stays where it stopped (%.2f)", turning, stopped)
end

function FreighterHullTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkDesigns()
        self:checkRoles()
        self:checkCargoLook()
        self:checkMovingParts()
        self:checkFinite()
        Log.Info("FreighterHullTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return FreighterHullTest
