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
local GOLDEN = {
    ["Industrial/Freighter/11"] = "95a3deb03ae8064b",
    ["Industrial/Freighter/4242"] = "a0d4cc5c2d1662e9",
    ["Industrial/Freighter/987654"] = "c0a63cd99ca809ca",
    ["Industrial/Tanker/11"] = "e8835c21661c0dc2",
    ["Industrial/Tanker/4242"] = "c27acaac84b8d3d9",
    ["Industrial/Tanker/987654"] = "dbfab3972d0f0c22",
    ["Industrial/MiningBarge/11"] = "778636538424c844",
    ["Industrial/MiningBarge/4242"] = "d26ebd362941dc91",
    ["Industrial/MiningBarge/987654"] = "4a6c3b7c48292073",
    ["Industrial/BulkFreighter/11"] = "97b85ad06beb9def",
    ["Industrial/BulkFreighter/4242"] = "b7793c908b75ae7b",
    ["Industrial/BulkFreighter/987654"] = "757ae200102ab86d",
    ["Industrial/ContainerShip/11"] = "dc901c7562ae9fce",
    ["Industrial/ContainerShip/4242"] = "d7ab9fffcda87588",
    ["Industrial/ContainerShip/987654"] = "0dc6e46a8bd957e9",
    ["Industrial/IndustryShip/11"] = "1b0e9be20cb230c3",
    ["Industrial/IndustryShip/4242"] = "833d6f2bd6d4cbda",
    ["Industrial/IndustryShip/987654"] = "966a7b0f7ebca8d4",
    ["Industrial/Constructor/11"] = "4c03c361b5d66974",
    ["Industrial/Constructor/4242"] = "4391ada11f82d3f8",
    ["Industrial/Constructor/987654"] = "e53e679ed4edaad1",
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
    local seeds = {}
    for k = 1, 24 do seeds[#seeds + 1] = k * 7919 end
    -- The gallery's: SEED + row * 101 + column.
    for row = 1, 9 do for column = 0, 3 do seeds[#seeds + 1] = 20261128 + row * 101 + column end end
    for _, d in ipairs(designs()) do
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
