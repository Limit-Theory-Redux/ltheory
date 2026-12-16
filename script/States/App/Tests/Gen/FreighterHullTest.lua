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
local BUDGET = { medium = 60000, heavy = 150000 }
local HEAVY_FROM_M = 250

-- The golden digests, by `style/kind/seed`.
-- The most triangles an envelope (the coarse level and collision shape) may have.
local ENVELOPE_TRIS = 1500
local GOLDEN = {
    ["Alien/BulkFreighter/11"] = "0de201dc54557adb",
    ["Alien/BulkFreighter/4242"] = "196ccffcec1e7abb",
    ["Alien/BulkFreighter/987654"] = "726b7bb35b4a69a0",
    ["Alien/Constructor/11"] = "bb2a1fde86a50773",
    ["Alien/Constructor/4242"] = "fe1d5a0f37509aa8",
    ["Alien/Constructor/987654"] = "11b144bd3921a574",
    ["Alien/ContainerShip/11"] = "874a6199bf1e0fec",
    ["Alien/ContainerShip/4242"] = "2e8c93b7f5e744a8",
    ["Alien/ContainerShip/987654"] = "0653ca887c866dd3",
    ["Alien/Freighter/11"] = "d474e3a70073169a",
    ["Alien/Freighter/4242"] = "647aa18a7ecda98f",
    ["Alien/Freighter/987654"] = "9501e918b966ba87",
    ["Alien/IndustryShip/11"] = "c8290d715aaf352a",
    ["Alien/IndustryShip/4242"] = "98b78ae3544ccc98",
    ["Alien/IndustryShip/987654"] = "c2a957e2cb322c35",
    ["Alien/MiningBarge/11"] = "59203c200dc94c27",
    ["Alien/MiningBarge/4242"] = "602910d1159cf82a",
    ["Alien/MiningBarge/987654"] = "9e91480aec78ca9f",
    ["Alien/Tanker/11"] = "262f553167630e78",
    ["Alien/Tanker/4242"] = "be8231e8bd2edf47",
    ["Alien/Tanker/987654"] = "e9799049788b1ea2",
    ["Ancient/BulkFreighter/11"] = "82624952f222afc7",
    ["Ancient/BulkFreighter/4242"] = "35765e37a4e06cb4",
    ["Ancient/BulkFreighter/987654"] = "0c20eb8d1e2ebca0",
    ["Ancient/Constructor/11"] = "11de1cbd9710b74a",
    ["Ancient/Constructor/4242"] = "3ceee8a0edd47a27",
    ["Ancient/Constructor/987654"] = "7ebc7f0b5fab686c",
    ["Ancient/ContainerShip/11"] = "0448c625a917e416",
    ["Ancient/ContainerShip/4242"] = "473f10e7e37cb358",
    ["Ancient/ContainerShip/987654"] = "0357f0865e5649bb",
    ["Ancient/Freighter/11"] = "b4f8087a9e91128d",
    ["Ancient/Freighter/4242"] = "eb8a9c23a87edc8c",
    ["Ancient/Freighter/987654"] = "823c5a3c2dda1eaf",
    ["Ancient/IndustryShip/11"] = "69042c33da4340e4",
    ["Ancient/IndustryShip/4242"] = "232d772d60dd53aa",
    ["Ancient/IndustryShip/987654"] = "a4a66136ee4c82a1",
    ["Ancient/MiningBarge/11"] = "2108bcd64b65fbfb",
    ["Ancient/MiningBarge/4242"] = "ee32b817b834c134",
    ["Ancient/MiningBarge/987654"] = "9b596d1f97f65c06",
    ["Ancient/Tanker/11"] = "aa384d9b03a2de0e",
    ["Ancient/Tanker/4242"] = "178e7d75c62c7c88",
    ["Ancient/Tanker/987654"] = "c973df89b933b4d2",
    ["Crystalline/BulkFreighter/11"] = "73bf2b87780def62",
    ["Crystalline/BulkFreighter/4242"] = "fe5ab49fd835c66a",
    ["Crystalline/BulkFreighter/987654"] = "e7e78b41821324d8",
    ["Crystalline/Constructor/11"] = "821ba5a4c3eba48b",
    ["Crystalline/Constructor/4242"] = "2340e99120f2535e",
    ["Crystalline/Constructor/987654"] = "df69d0f6c229996b",
    ["Crystalline/ContainerShip/11"] = "f103a27f0db8b398",
    ["Crystalline/ContainerShip/4242"] = "da0a16df48707842",
    ["Crystalline/ContainerShip/987654"] = "4a3c1a88324a970f",
    ["Crystalline/Freighter/11"] = "b8c88409d44d285c",
    ["Crystalline/Freighter/4242"] = "6e88ca67ed0939b8",
    ["Crystalline/Freighter/987654"] = "3b4487a3bb537e0a",
    ["Crystalline/IndustryShip/11"] = "7c1270827b6d288d",
    ["Crystalline/IndustryShip/4242"] = "834bbf250ebb22e2",
    ["Crystalline/IndustryShip/987654"] = "e94ed86746e17c08",
    ["Crystalline/MiningBarge/11"] = "306e3287b444db16",
    ["Crystalline/MiningBarge/4242"] = "54cc75a34d051d64",
    ["Crystalline/MiningBarge/987654"] = "a4cafc7034dd9ed9",
    ["Crystalline/Tanker/11"] = "2f4608203e462fa3",
    ["Crystalline/Tanker/4242"] = "2bae52a90226a302",
    ["Crystalline/Tanker/987654"] = "e9d6bc954e3f1348",
    ["Industrial/BulkFreighter/11"] = "e0051cb407b9464d",
    ["Industrial/BulkFreighter/4242"] = "6966f88b11145fa4",
    ["Industrial/BulkFreighter/987654"] = "e2ba69fd0d8ef83e",
    ["Industrial/Constructor/11"] = "a79b88eff09e9fba",
    ["Industrial/Constructor/4242"] = "7a8662275c340f8a",
    ["Industrial/Constructor/987654"] = "1a64a0583203bce3",
    ["Industrial/ContainerShip/11"] = "04a2d557f0753c5c",
    ["Industrial/ContainerShip/4242"] = "6e119bf633da50af",
    ["Industrial/ContainerShip/987654"] = "ddfd326259c4e20f",
    ["Industrial/Freighter/11"] = "a484de53916a0c88",
    ["Industrial/Freighter/4242"] = "f565401d930d1014",
    ["Industrial/Freighter/987654"] = "da8c2c42f1c664ed",
    ["Industrial/IndustryShip/11"] = "796841fdfec852cc",
    ["Industrial/IndustryShip/4242"] = "1135ab6af6ccaec3",
    ["Industrial/IndustryShip/987654"] = "c9445e917998a8aa",
    ["Industrial/MiningBarge/11"] = "ad41bd4cef1d2643",
    ["Industrial/MiningBarge/4242"] = "a3f360a8c6ef3cd1",
    ["Industrial/MiningBarge/987654"] = "d559dadd8f8f83e4",
    ["Industrial/Tanker/11"] = "dadd45b883f5be3b",
    ["Industrial/Tanker/4242"] = "b44e74ac1ba4865d",
    ["Industrial/Tanker/987654"] = "b01b391ad53d8fc7",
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
            local envelope = result.lods and result.lods[1]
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
            local again = HullGenerators:generate("freighter", seed, d.generation.params)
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
