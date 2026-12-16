-- The big working ships' generator (`FreighterHull`), as the styles build them (`HullStyleDefs`, the
-- ruleset's `layouts`): every style's big kind x three seeds builds within its triangle budget, its
-- size is the one `radiusOf` gives for its seed, its layout rolls the same every time, its cargo slots
-- lie within the hull, it has engines; and each design is hashed (`MeshDigest`) to a digest compared
-- with the golden table below, so a design keeps its look.
--
--   LTHEORY_FREIGHTER_DUMP=<path>   write the digests as a Lua table to <path> instead of comparing them
local Application = require('States.Application')
local HullGenerators = require('Modules.Constructs.Managers.Generators.HullGenerators')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local MeshDigest = require('Shared.Tools.MeshDigest')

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
    ["Alien/BulkFreighter/11"] = "9aab94f37ec600b2",
    ["Alien/BulkFreighter/4242"] = "6b543c54fe5d01d7",
    ["Alien/BulkFreighter/987654"] = "c1c9540eb9eae03f",
    ["Alien/Constructor/11"] = "07d0dc8b5fbcbc4a",
    ["Alien/Constructor/4242"] = "7fc50cad785a99fe",
    ["Alien/Constructor/987654"] = "4c85065687ae61c3",
    ["Alien/ContainerShip/11"] = "874a6199bf1e0fec",
    ["Alien/ContainerShip/4242"] = "2e8c93b7f5e744a8",
    ["Alien/ContainerShip/987654"] = "0653ca887c866dd3",
    ["Alien/Freighter/11"] = "870449c1684cb012",
    ["Alien/Freighter/4242"] = "06e3bf09e4c8deaa",
    ["Alien/Freighter/987654"] = "9501e918b966ba87",
    ["Alien/IndustryShip/11"] = "c8290d715aaf352a",
    ["Alien/IndustryShip/4242"] = "98b78ae3544ccc98",
    ["Alien/IndustryShip/987654"] = "c2a957e2cb322c35",
    ["Alien/MiningBarge/11"] = "fc05c6709419c179",
    ["Alien/MiningBarge/4242"] = "2a95f63e8e2909fd",
    ["Alien/MiningBarge/987654"] = "8b7ef24a91ec4c5d",
    ["Alien/Tanker/11"] = "262f553167630e78",
    ["Alien/Tanker/4242"] = "be8231e8bd2edf47",
    ["Alien/Tanker/987654"] = "e9799049788b1ea2",
    ["Ancient/BulkFreighter/11"] = "8109e3aea2fc70c9",
    ["Ancient/BulkFreighter/4242"] = "35765e37a4e06cb4",
    ["Ancient/BulkFreighter/987654"] = "0c20eb8d1e2ebca0",
    ["Ancient/Constructor/11"] = "02c4563b6d45d46a",
    ["Ancient/Constructor/4242"] = "dec27bd611054b1d",
    ["Ancient/Constructor/987654"] = "48c66eb42114b5e5",
    ["Ancient/ContainerShip/11"] = "0448c625a917e416",
    ["Ancient/ContainerShip/4242"] = "473f10e7e37cb358",
    ["Ancient/ContainerShip/987654"] = "0357f0865e5649bb",
    ["Ancient/Freighter/11"] = "ca6da3e0ac0b50bd",
    ["Ancient/Freighter/4242"] = "eb8a9c23a87edc8c",
    ["Ancient/Freighter/987654"] = "823c5a3c2dda1eaf",
    ["Ancient/IndustryShip/11"] = "69042c33da4340e4",
    ["Ancient/IndustryShip/4242"] = "232d772d60dd53aa",
    ["Ancient/IndustryShip/987654"] = "a4a66136ee4c82a1",
    ["Ancient/MiningBarge/11"] = "cc0215a502997dd8",
    ["Ancient/MiningBarge/4242"] = "d1daf3e19c48aafa",
    ["Ancient/MiningBarge/987654"] = "d063675db6170b7c",
    ["Ancient/Tanker/11"] = "aa384d9b03a2de0e",
    ["Ancient/Tanker/4242"] = "178e7d75c62c7c88",
    ["Ancient/Tanker/987654"] = "c973df89b933b4d2",
    ["Crystalline/BulkFreighter/11"] = "91ba6f2d3d2e3f8a",
    ["Crystalline/BulkFreighter/4242"] = "4de1850cef01069f",
    ["Crystalline/BulkFreighter/987654"] = "753d967de11f938a",
    ["Crystalline/Constructor/11"] = "d20034b4fdc5ad67",
    ["Crystalline/Constructor/4242"] = "fbe581530cbbf678",
    ["Crystalline/Constructor/987654"] = "a061cb8132d9a3b4",
    ["Crystalline/ContainerShip/11"] = "f103a27f0db8b398",
    ["Crystalline/ContainerShip/4242"] = "da0a16df48707842",
    ["Crystalline/ContainerShip/987654"] = "4a3c1a88324a970f",
    ["Crystalline/Freighter/11"] = "e345116e2347850b",
    ["Crystalline/Freighter/4242"] = "87c718919a889c2c",
    ["Crystalline/Freighter/987654"] = "3b4487a3bb537e0a",
    ["Crystalline/IndustryShip/11"] = "7c1270827b6d288d",
    ["Crystalline/IndustryShip/4242"] = "834bbf250ebb22e2",
    ["Crystalline/IndustryShip/987654"] = "e94ed86746e17c08",
    ["Crystalline/MiningBarge/11"] = "db564181d3ed5c8e",
    ["Crystalline/MiningBarge/4242"] = "ff2ac9308e52b0df",
    ["Crystalline/MiningBarge/987654"] = "c610046ffbde7bd0",
    ["Crystalline/Tanker/11"] = "2f4608203e462fa3",
    ["Crystalline/Tanker/4242"] = "2bae52a90226a302",
    ["Crystalline/Tanker/987654"] = "e9d6bc954e3f1348",
    ["Industrial/BulkFreighter/11"] = "02bbed1cea9a596f",
    ["Industrial/BulkFreighter/4242"] = "4322078c2bc746d5",
    ["Industrial/BulkFreighter/987654"] = "233d4b03fabe3b5e",
    ["Industrial/Constructor/11"] = "a96d0212468567b3",
    ["Industrial/Constructor/4242"] = "7636d0f7ce6fade0",
    ["Industrial/Constructor/987654"] = "b8954f13e08202c6",
    ["Industrial/ContainerShip/11"] = "04a2d557f0753c5c",
    ["Industrial/ContainerShip/4242"] = "6e119bf633da50af",
    ["Industrial/ContainerShip/987654"] = "ddfd326259c4e20f",
    ["Industrial/Freighter/11"] = "69fc4b95f8e308cc",
    ["Industrial/Freighter/4242"] = "f565401d930d1014",
    ["Industrial/Freighter/987654"] = "da8c2c42f1c664ed",
    ["Industrial/IndustryShip/11"] = "796841fdfec852cc",
    ["Industrial/IndustryShip/4242"] = "1135ab6af6ccaec3",
    ["Industrial/IndustryShip/987654"] = "c9445e917998a8aa",
    ["Industrial/MiningBarge/11"] = "c40de7acedce5939",
    ["Industrial/MiningBarge/4242"] = "85e6e2d5a852d15c",
    ["Industrial/MiningBarge/987654"] = "f4a8ef6445b181bf",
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
            -- Built to a radius of 1 about its axis; the mesh measures from its box's centre, which a crane or a
            -- mast on one side moves off the axis a little.
            local r = result.mesh:getRadius()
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

function FreighterHullTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkDesigns()
        self:checkRoles()
        self:checkCargoLook()
        self:checkFinite()
        Log.Info("FreighterHullTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return FreighterHullTest
