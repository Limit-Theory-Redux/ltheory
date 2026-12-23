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
    ["Alien/BulkFreighter/11"] = "3a44ba1675935fbb",
    ["Alien/BulkFreighter/4242"] = "24f498ec1b1a283f",
    ["Alien/BulkFreighter/987654"] = "ec24729b3bad701e",
    ["Alien/Constructor/11"] = "9cc37ff6d4ee0617",
    ["Alien/Constructor/4242"] = "df576100547e1d2d",
    ["Alien/Constructor/987654"] = "38ae0ed8e84ca1b9",
    ["Alien/ContainerShip/11"] = "a3da705f44b34786",
    ["Alien/ContainerShip/4242"] = "859de5d9ebf18a38",
    ["Alien/ContainerShip/987654"] = "e6d5ddff847a343c",
    ["Alien/Freighter/11"] = "a59f9c58fe79849d",
    ["Alien/Freighter/4242"] = "11a6a9f87d944af5",
    ["Alien/Freighter/987654"] = "0fdcfcb76401142e",
    ["Alien/IndustryShip/11"] = "d7bd2612e849daa1",
    ["Alien/IndustryShip/4242"] = "b83e3936686db96d",
    ["Alien/IndustryShip/987654"] = "d58dd0cff56037a8",
    ["Alien/MiningBarge/11"] = "01fe215dafc164ae",
    ["Alien/MiningBarge/4242"] = "ce2e129b5d9e3f28",
    ["Alien/MiningBarge/987654"] = "c450dcefaa597afe",
    ["Alien/Tanker/11"] = "9def0274f536f905",
    ["Alien/Tanker/4242"] = "4bcbe01051ecef53",
    ["Alien/Tanker/987654"] = "45b716506abf2fd7",
    ["Ancient/BulkFreighter/11"] = "126301a2fb5b21d9",
    ["Ancient/BulkFreighter/4242"] = "776e7f7be7c0c46c",
    ["Ancient/BulkFreighter/987654"] = "1307bb702464e585",
    ["Ancient/Constructor/11"] = "f319e862880e6983",
    ["Ancient/Constructor/4242"] = "0a8d06cd8472db4c",
    ["Ancient/Constructor/987654"] = "9223a520423a7511",
    ["Ancient/ContainerShip/11"] = "bbdee43ae7e46193",
    ["Ancient/ContainerShip/4242"] = "205fd5862a49a58b",
    ["Ancient/ContainerShip/987654"] = "50106b23ea7b211a",
    ["Ancient/Freighter/11"] = "e08efd7ff36b9976",
    ["Ancient/Freighter/4242"] = "f581c96bc31e721a",
    ["Ancient/Freighter/987654"] = "244983a0f5f62593",
    ["Ancient/IndustryShip/11"] = "817f2145b939e90e",
    ["Ancient/IndustryShip/4242"] = "18eafa08a7888309",
    ["Ancient/IndustryShip/987654"] = "c82964c1f739dd3c",
    ["Ancient/MiningBarge/11"] = "a4d0cbcbfdd94d66",
    ["Ancient/MiningBarge/4242"] = "f7517be4f151ec8f",
    ["Ancient/MiningBarge/987654"] = "136bc02d05a95d54",
    ["Ancient/Tanker/11"] = "2b3a839914b3b916",
    ["Ancient/Tanker/4242"] = "e90fbac876abef0b",
    ["Ancient/Tanker/987654"] = "a017532b1a8d60d2",
    ["Crystalline/BulkFreighter/11"] = "8e796f4a5dd2ec9f",
    ["Crystalline/BulkFreighter/4242"] = "4ae17617e6d3152c",
    ["Crystalline/BulkFreighter/987654"] = "6ca16b41e8698768",
    ["Crystalline/Constructor/11"] = "e153fab727f95bb6",
    ["Crystalline/Constructor/4242"] = "7ebb2e51fc887674",
    ["Crystalline/Constructor/987654"] = "e771b9ef779c4b34",
    ["Crystalline/ContainerShip/11"] = "a142ca0fbb65d7be",
    ["Crystalline/ContainerShip/4242"] = "28fbbdbfd3d79556",
    ["Crystalline/ContainerShip/987654"] = "6b42817cc159b12f",
    ["Crystalline/Freighter/11"] = "6df9c31dbd9b346e",
    ["Crystalline/Freighter/4242"] = "8359f371a1d8209a",
    ["Crystalline/Freighter/987654"] = "d5de18e40327be21",
    ["Crystalline/IndustryShip/11"] = "79f033d9027d80e2",
    ["Crystalline/IndustryShip/4242"] = "e64373f7e862031a",
    ["Crystalline/IndustryShip/987654"] = "7fd47f1d8d7155ea",
    ["Crystalline/MiningBarge/11"] = "c3b6933a202b1c5f",
    ["Crystalline/MiningBarge/4242"] = "d01f67ab6c4700c6",
    ["Crystalline/MiningBarge/987654"] = "74b3f5d94743ec78",
    ["Crystalline/Tanker/11"] = "7cc94d348e4c6dd7",
    ["Crystalline/Tanker/4242"] = "34548f8937016138",
    ["Crystalline/Tanker/987654"] = "b09db2e6b08089fb",
    ["Industrial/BulkFreighter/11"] = "5aeb6400676d92ef",
    ["Industrial/BulkFreighter/4242"] = "3e4153eac256271d",
    ["Industrial/BulkFreighter/987654"] = "f0ad05958463855e",
    ["Industrial/Constructor/11"] = "23ea99a53f2486dc",
    ["Industrial/Constructor/4242"] = "9a40177d128d7ce2",
    ["Industrial/Constructor/987654"] = "6eb29fedf89bc312",
    ["Industrial/ContainerShip/11"] = "9dc55facd003e457",
    ["Industrial/ContainerShip/4242"] = "832174de53d916b5",
    ["Industrial/ContainerShip/987654"] = "6f29fe759b1ad094",
    ["Industrial/Freighter/11"] = "25ade09a056a3ad3",
    ["Industrial/Freighter/4242"] = "891068f760cccf08",
    ["Industrial/Freighter/987654"] = "a50f71e974ec9708",
    ["Industrial/IndustryShip/11"] = "38aff40d1adb7d2a",
    ["Industrial/IndustryShip/4242"] = "56d157010990cbfa",
    ["Industrial/IndustryShip/987654"] = "c64cae0512957ea8",
    ["Industrial/MiningBarge/11"] = "32c297b50477620a",
    ["Industrial/MiningBarge/4242"] = "d2eb1b05ea0bac3e",
    ["Industrial/MiningBarge/987654"] = "981c38272a0574c8",
    ["Industrial/Tanker/11"] = "90405e848199a707",
    ["Industrial/Tanker/4242"] = "71229e8de64155e4",
    ["Industrial/Tanker/987654"] = "09b1514db21c2a4a",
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
