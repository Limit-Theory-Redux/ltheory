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
    ["Alien/BulkFreighter/11"] = "50c4cf19d63b84d2",
    ["Alien/BulkFreighter/4242"] = "c83ed6f633e598f1",
    ["Alien/BulkFreighter/987654"] = "0fc31ddfbbf79204",
    ["Alien/Constructor/11"] = "bbd4455bd1a3f772",
    ["Alien/Constructor/4242"] = "0d1f97cdc8119be8",
    ["Alien/Constructor/987654"] = "4c256af57773713c",
    ["Alien/ContainerShip/11"] = "3b51362139e74046",
    ["Alien/ContainerShip/4242"] = "bc9042b110ce97de",
    ["Alien/ContainerShip/987654"] = "ce38cff1f499194a",
    ["Alien/Freighter/11"] = "6b56e63d1a2dd618",
    ["Alien/Freighter/4242"] = "46fda397f6361102",
    ["Alien/Freighter/987654"] = "7be2aac7ea28f5e6",
    ["Alien/IndustryShip/11"] = "16147523c660ffe6",
    ["Alien/IndustryShip/4242"] = "12bfa41cbf048c51",
    ["Alien/IndustryShip/987654"] = "80fd034021a4c513",
    ["Alien/MiningBarge/11"] = "ef4d21dc8ae27209",
    ["Alien/MiningBarge/4242"] = "25a4253490a37607",
    ["Alien/MiningBarge/987654"] = "cc0ab7247c123569",
    ["Alien/Tanker/11"] = "c225f96718d720fc",
    ["Alien/Tanker/4242"] = "f9383cb8034b4c41",
    ["Alien/Tanker/987654"] = "c4ade39208d9ccf3",
    ["Ancient/BulkFreighter/11"] = "f9b5746eb4407f0f",
    ["Ancient/BulkFreighter/4242"] = "3b95116efdf20013",
    ["Ancient/BulkFreighter/987654"] = "e02935d4f7904d89",
    ["Ancient/Constructor/11"] = "801d3267ea1f7f78",
    ["Ancient/Constructor/4242"] = "7d5c8b1ea1bad425",
    ["Ancient/Constructor/987654"] = "050f2dcad54ba87f",
    ["Ancient/ContainerShip/11"] = "6e0093fb4c884056",
    ["Ancient/ContainerShip/4242"] = "febe47623cee7fcf",
    ["Ancient/ContainerShip/987654"] = "0878c654ea4f773d",
    ["Ancient/Freighter/11"] = "f793c22acd404087",
    ["Ancient/Freighter/4242"] = "882514373d16ad86",
    ["Ancient/Freighter/987654"] = "2f8f131faf6f2a5c",
    ["Ancient/IndustryShip/11"] = "44cffc118c8a6864",
    ["Ancient/IndustryShip/4242"] = "5f41d4cd07c4d53c",
    ["Ancient/IndustryShip/987654"] = "1e191e482a08c7e1",
    ["Ancient/MiningBarge/11"] = "f659ea84c6fdbd89",
    ["Ancient/MiningBarge/4242"] = "cff667cc97c1bc0d",
    ["Ancient/MiningBarge/987654"] = "fbd834d3dd946dfc",
    ["Ancient/Tanker/11"] = "7e54bbbaab868325",
    ["Ancient/Tanker/4242"] = "ba1daeb28f749469",
    ["Ancient/Tanker/987654"] = "3234d2e29586001b",
    ["Crystalline/BulkFreighter/11"] = "c90e815688ab0783",
    ["Crystalline/BulkFreighter/4242"] = "2f55b4493bc6a946",
    ["Crystalline/BulkFreighter/987654"] = "cad83f5b289a6232",
    ["Crystalline/Constructor/11"] = "20fc0e5981eb42b2",
    ["Crystalline/Constructor/4242"] = "6a0fc43681c3548b",
    ["Crystalline/Constructor/987654"] = "b7ecbc13963168b2",
    ["Crystalline/ContainerShip/11"] = "4be5c3739b34d7ee",
    ["Crystalline/ContainerShip/4242"] = "b58f43da84c8889f",
    ["Crystalline/ContainerShip/987654"] = "7fc8ff8feeb344ee",
    ["Crystalline/Freighter/11"] = "3bda6b6a0ed82aa1",
    ["Crystalline/Freighter/4242"] = "fb4dec1422cd954b",
    ["Crystalline/Freighter/987654"] = "e1c27e0660412441",
    ["Crystalline/IndustryShip/11"] = "ee50769923741358",
    ["Crystalline/IndustryShip/4242"] = "e7fe377d7a2f8eb8",
    ["Crystalline/IndustryShip/987654"] = "0b7e0cd8c0ad51d9",
    ["Crystalline/MiningBarge/11"] = "61a633203a284c1f",
    ["Crystalline/MiningBarge/4242"] = "dbdf1f1a4878ca03",
    ["Crystalline/MiningBarge/987654"] = "ec37167d0f598052",
    ["Crystalline/Tanker/11"] = "c8d282c0e161b4a5",
    ["Crystalline/Tanker/4242"] = "6960974c06766fe5",
    ["Crystalline/Tanker/987654"] = "4dc216b63c145ead",
    ["Industrial/BulkFreighter/11"] = "97b85ad06beb9def",
    ["Industrial/BulkFreighter/4242"] = "b7793c908b75ae7b",
    ["Industrial/BulkFreighter/987654"] = "757ae200102ab86d",
    ["Industrial/Constructor/11"] = "4c03c361b5d66974",
    ["Industrial/Constructor/4242"] = "4391ada11f82d3f8",
    ["Industrial/Constructor/987654"] = "e53e679ed4edaad1",
    ["Industrial/ContainerShip/11"] = "dc901c7562ae9fce",
    ["Industrial/ContainerShip/4242"] = "d7ab9fffcda87588",
    ["Industrial/ContainerShip/987654"] = "0dc6e46a8bd957e9",
    ["Industrial/Freighter/11"] = "95a3deb03ae8064b",
    ["Industrial/Freighter/4242"] = "a0d4cc5c2d1662e9",
    ["Industrial/Freighter/987654"] = "c0a63cd99ca809ca",
    ["Industrial/IndustryShip/11"] = "1b0e9be20cb230c3",
    ["Industrial/IndustryShip/4242"] = "833d6f2bd6d4cbda",
    ["Industrial/IndustryShip/987654"] = "966a7b0f7ebca8d4",
    ["Industrial/MiningBarge/11"] = "778636538424c844",
    ["Industrial/MiningBarge/4242"] = "d26ebd362941dc91",
    ["Industrial/MiningBarge/987654"] = "4a6c3b7c48292073",
    ["Industrial/Tanker/11"] = "e8835c21661c0dc2",
    ["Industrial/Tanker/4242"] = "c27acaac84b8d3d9",
    ["Industrial/Tanker/987654"] = "dbfab3972d0f0c22",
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

function FreighterHullTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkDesigns()
        self:checkRoles()
        self:checkFinite()
        Log.Info("FreighterHullTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return FreighterHullTest
