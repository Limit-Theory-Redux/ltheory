-- The station generator's output stays what it was (`StationHull`, built from `StationKit`): every form
-- x every station kind x three seeds is built and hashed (the mesh's vertex positions, normals and
-- indices, the moving parts' meshes, and the sockets, ports, exhausts and parts' records) to a digest
-- that is compared with the golden table below; and each kit piece builds alone with a footprint.
--
--   LTHEORY_STATION_KIT_DUMP=<path>   write the digests as a Lua table to <path> (and the full
--                                     precision values to <path>.full) instead of comparing them
local Application = require('States.Application')
local HullBuilder = require('Shared.Generation.Hulls.HullBuilder')
local HullGenerators = require('Modules.Constructs.Managers.Generators.HullGenerators')
local StationKit = require('Shared.Generation.Hulls.StationKit')
local bit = require('bit')

---@class StationKitTest: Application
local StationKitTest = Subclass('StationKitTest', Application)

local FORMS = { "industrial", "crystalline", "organic", "ancient" }
local KINDS = { "Outpost", "Colony", "Den", "PowerPlant", "Refinery", "OreWorks", "Foundry", "Fabricator",
    "PartsFactory", "Shipyard" }
local SEEDS = { 11, 4242, 987654 }
-- What the styles give their stations (`HullStyleDefs`), so the parts' greebles and plates are built too.
local PARTS = { greebles = 60, plates = 40 }

local DUMP = os.getenv('LTHEORY_STATION_KIT_DUMP')

-- The golden digests, by `form/kind/seed`.
local GOLDEN = {
    ["industrial/Outpost/11"] = "94d17138f1ae4c7b",
    ["industrial/Outpost/4242"] = "0875a05d82262022",
    ["industrial/Outpost/987654"] = "d9027b6ecb30358b",
    ["industrial/Colony/11"] = "49f58406fda0b4f3",
    ["industrial/Colony/4242"] = "72b3d73b5188aa80",
    ["industrial/Colony/987654"] = "22b4100e51526e6d",
    ["industrial/Den/11"] = "eb1ab5271e72a768",
    ["industrial/Den/4242"] = "eb472b5ee2d27757",
    ["industrial/Den/987654"] = "c97c1bdf39aa8e5c",
    ["industrial/PowerPlant/11"] = "3ca866678a6dedd2",
    ["industrial/PowerPlant/4242"] = "e35fe177b89022b6",
    ["industrial/PowerPlant/987654"] = "9f339933b4d434dc",
    ["industrial/Refinery/11"] = "ca8c61cf2d0170c6",
    ["industrial/Refinery/4242"] = "7650590a64e8d6b1",
    ["industrial/Refinery/987654"] = "ae130a2cae148ab5",
    ["industrial/OreWorks/11"] = "ca8c61cf2d0170c6",
    ["industrial/OreWorks/4242"] = "7650590a64e8d6b1",
    ["industrial/OreWorks/987654"] = "ae130a2cae148ab5",
    ["industrial/Foundry/11"] = "363d1f6742918280",
    ["industrial/Foundry/4242"] = "43fa9366aa7cf3ef",
    ["industrial/Foundry/987654"] = "ab439b6d889216da",
    ["industrial/Fabricator/11"] = "363d1f6742918280",
    ["industrial/Fabricator/4242"] = "43fa9366aa7cf3ef",
    ["industrial/Fabricator/987654"] = "ab439b6d889216da",
    ["industrial/PartsFactory/11"] = "363d1f6742918280",
    ["industrial/PartsFactory/4242"] = "43fa9366aa7cf3ef",
    ["industrial/PartsFactory/987654"] = "ab439b6d889216da",
    ["industrial/Shipyard/11"] = "363d1f6742918280",
    ["industrial/Shipyard/4242"] = "43fa9366aa7cf3ef",
    ["industrial/Shipyard/987654"] = "ab439b6d889216da",
    ["crystalline/Outpost/11"] = "01743619df547cce",
    ["crystalline/Outpost/4242"] = "377d35c4bb99c701",
    ["crystalline/Outpost/987654"] = "769b604fc78db962",
    ["crystalline/Colony/11"] = "8b86672d4261eabc",
    ["crystalline/Colony/4242"] = "652c65cb466f383e",
    ["crystalline/Colony/987654"] = "91f4a4dafce3d47d",
    ["crystalline/Den/11"] = "eb12ad3241d51937",
    ["crystalline/Den/4242"] = "e4b740e33df47096",
    ["crystalline/Den/987654"] = "f199ae9d9e9553d0",
    ["crystalline/PowerPlant/11"] = "56880ee055e65993",
    ["crystalline/PowerPlant/4242"] = "c1728428d2f1c0bb",
    ["crystalline/PowerPlant/987654"] = "f4ba4dfbe0a14348",
    ["crystalline/Refinery/11"] = "702faf535bd860a2",
    ["crystalline/Refinery/4242"] = "e2d08625f755d7a4",
    ["crystalline/Refinery/987654"] = "8c97e63eb6fc1dff",
    ["crystalline/OreWorks/11"] = "702faf535bd860a2",
    ["crystalline/OreWorks/4242"] = "e2d08625f755d7a4",
    ["crystalline/OreWorks/987654"] = "8c97e63eb6fc1dff",
    ["crystalline/Foundry/11"] = "eb2323519e731b54",
    ["crystalline/Foundry/4242"] = "d29b6f6a72f4bb75",
    ["crystalline/Foundry/987654"] = "34f7146275096239",
    ["crystalline/Fabricator/11"] = "eb2323519e731b54",
    ["crystalline/Fabricator/4242"] = "d29b6f6a72f4bb75",
    ["crystalline/Fabricator/987654"] = "34f7146275096239",
    ["crystalline/PartsFactory/11"] = "eb2323519e731b54",
    ["crystalline/PartsFactory/4242"] = "d29b6f6a72f4bb75",
    ["crystalline/PartsFactory/987654"] = "34f7146275096239",
    ["crystalline/Shipyard/11"] = "eb2323519e731b54",
    ["crystalline/Shipyard/4242"] = "d29b6f6a72f4bb75",
    ["crystalline/Shipyard/987654"] = "34f7146275096239",
    ["organic/Outpost/11"] = "86ff9734f8bf61d7",
    ["organic/Outpost/4242"] = "940100e2a05c112b",
    ["organic/Outpost/987654"] = "4a2e8c69449c596a",
    ["organic/Colony/11"] = "4f183a95db0adffc",
    ["organic/Colony/4242"] = "5686109883f78dcd",
    ["organic/Colony/987654"] = "e83e48e74323dc6c",
    ["organic/Den/11"] = "f7f804be3239c691",
    ["organic/Den/4242"] = "ef05962199952164",
    ["organic/Den/987654"] = "8654e3f210db8bdd",
    ["organic/PowerPlant/11"] = "fa48f9390c9e2fb0",
    ["organic/PowerPlant/4242"] = "e8b554cb0e967ace",
    ["organic/PowerPlant/987654"] = "2aac8ef2a02454bb",
    ["organic/Refinery/11"] = "b294f3cb54a6d1e2",
    ["organic/Refinery/4242"] = "3e9feb648d376969",
    ["organic/Refinery/987654"] = "513638d3bef52628",
    ["organic/OreWorks/11"] = "b294f3cb54a6d1e2",
    ["organic/OreWorks/4242"] = "3e9feb648d376969",
    ["organic/OreWorks/987654"] = "513638d3bef52628",
    ["organic/Foundry/11"] = "95e4d3dc3a1a2dff",
    ["organic/Foundry/4242"] = "d518cc4b29a39b2a",
    ["organic/Foundry/987654"] = "da5bfe5e3d107a2d",
    ["organic/Fabricator/11"] = "95e4d3dc3a1a2dff",
    ["organic/Fabricator/4242"] = "d518cc4b29a39b2a",
    ["organic/Fabricator/987654"] = "da5bfe5e3d107a2d",
    ["organic/PartsFactory/11"] = "95e4d3dc3a1a2dff",
    ["organic/PartsFactory/4242"] = "d518cc4b29a39b2a",
    ["organic/PartsFactory/987654"] = "da5bfe5e3d107a2d",
    ["organic/Shipyard/11"] = "95e4d3dc3a1a2dff",
    ["organic/Shipyard/4242"] = "d518cc4b29a39b2a",
    ["organic/Shipyard/987654"] = "da5bfe5e3d107a2d",
    ["ancient/Outpost/11"] = "0abc2107403a6e3e",
    ["ancient/Outpost/4242"] = "38a0aa16448e200d",
    ["ancient/Outpost/987654"] = "ad7e37a36d04c410",
    ["ancient/Colony/11"] = "656580d238dafb9f",
    ["ancient/Colony/4242"] = "722d2a8884255969",
    ["ancient/Colony/987654"] = "d54fcbc38b423504",
    ["ancient/Den/11"] = "e5413c68ddfc79e7",
    ["ancient/Den/4242"] = "1c955831a71fd1b6",
    ["ancient/Den/987654"] = "a2f12a8b1bf5c0d0",
    ["ancient/PowerPlant/11"] = "7db8e5991dea5fc6",
    ["ancient/PowerPlant/4242"] = "6bbbf0d6bd041dc3",
    ["ancient/PowerPlant/987654"] = "f3ccb688c0b4b63d",
    ["ancient/Refinery/11"] = "35d8b349570403b6",
    ["ancient/Refinery/4242"] = "515f79e955eb9fe8",
    ["ancient/Refinery/987654"] = "7febfdc71658c372",
    ["ancient/OreWorks/11"] = "35d8b349570403b6",
    ["ancient/OreWorks/4242"] = "515f79e955eb9fe8",
    ["ancient/OreWorks/987654"] = "7febfdc71658c372",
    ["ancient/Foundry/11"] = "7a32ed1a352e0545",
    ["ancient/Foundry/4242"] = "60593111d41af06e",
    ["ancient/Foundry/987654"] = "71ddb069919bc506",
    ["ancient/Fabricator/11"] = "7a32ed1a352e0545",
    ["ancient/Fabricator/4242"] = "60593111d41af06e",
    ["ancient/Fabricator/987654"] = "71ddb069919bc506",
    ["ancient/PartsFactory/11"] = "7a32ed1a352e0545",
    ["ancient/PartsFactory/4242"] = "60593111d41af06e",
    ["ancient/PartsFactory/987654"] = "71ddb069919bc506",
    ["ancient/Shipyard/11"] = "7a32ed1a352e0545",
    ["ancient/Shipyard/4242"] = "60593111d41af06e",
    ["ancient/Shipyard/987654"] = "71ddb069919bc506",
}

---A running 32-bit FNV-1a hash of strings, two of them from different bases (a 64-bit digest).
local function newHash()
    return { a = 0x811c9dc5, b = 0x9747b28c }
end

local function feed(h, text)
    local a, b = h.a, h.b
    for i = 1, #text do
        local c = text:byte(i)
        -- The prime 0x01000193 is 2^24 + 403: multiplied in parts, below a double's exact integers.
        a = bit.bxor(a, c)
        a = bit.tobit(bit.lshift(a, 24) + a * 403)
        b = bit.bxor(b, c)
        b = bit.tobit(bit.lshift(b, 24) + b * 403)
    end
    h.a, h.b = a, b
end

local function digestOf(h)
    return bit.tohex(h.a) .. bit.tohex(h.b)
end

-- How a number is written: the precision of the digest (the mesh's are 32-bit floats), or in full for the
-- `.full` file.
local PRECISE, FULL = "%.9g", "%.17g"

---Writes a value to a list of strings: tables by sorted keys, numbers at `fmt`, other values by type.
local function write(out, value, fmt)
    local t = type(value)
    if t == "number" then
        out[#out + 1] = string.format(fmt, value)
    elseif t == "table" then
        local keys = {}
        for k in pairs(value) do keys[#keys + 1] = k end
        table.sort(keys, function(x, y)
            if type(x) == type(y) and (type(x) == "number" or type(x) == "string") then return x < y end
            return tostring(x) < tostring(y)
        end)
        out[#out + 1] = "{"
        for _, k in ipairs(keys) do
            local v = value[k]
            -- A part's mesh is written as a mesh, apart from its record.
            if k ~= "mesh" then
                write(out, k, fmt)
                out[#out + 1] = "="
                write(out, v, fmt)
                out[#out + 1] = ","
            end
        end
        out[#out + 1] = "}"
    elseif t == "boolean" or t == "string" then
        out[#out + 1] = tostring(value)
    elseif t == "cdata" then
        -- A vector (Vec3, Quat ...): its components.
        local parts = {}
        for _, field in ipairs({ "x", "y", "z", "w" }) do
            local ok, v = pcall(function() return value[field] end)
            if ok and type(v) == "number" then parts[#parts + 1] = string.format(fmt, v) end
        end
        out[#out + 1] = "<" .. table.concat(parts, ",") .. ">"
    else
        out[#out + 1] = "<" .. t .. ">"
    end
end

---A mesh's vertex positions and normals, then its indices, as lines of text.
local function meshLines(mesh, fmt)
    local lines = {}
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        lines[#lines + 1] = string.format("v %s %s %s %s %s %s", fmt:format(v.px), fmt:format(v.py),
            fmt:format(v.pz), fmt:format(v.nx), fmt:format(v.ny), fmt:format(v.nz))
    end
    local tri = {}
    for i = 0, mesh:getIndexCount() - 1 do
        tri[#tri + 1] = mesh:getIndex(i)
        if #tri == 3 then
            lines[#lines + 1] = "i " .. table.concat(tri, " ")
            tri = {}
        end
    end
    if #tri > 0 then lines[#lines + 1] = "i " .. table.concat(tri, " ") end
    return lines
end

---Every line of a built station: its mesh, its parts' meshes, then its other records.
local function stationLines(result, fmt)
    local lines = { "mesh" }
    for _, l in ipairs(meshLines(result.mesh, fmt)) do lines[#lines + 1] = l end
    for k, part in ipairs(result.parts or {}) do
        lines[#lines + 1] = "part " .. k
        for _, l in ipairs(meshLines(part.mesh, fmt)) do lines[#lines + 1] = l end
    end
    for _, name in ipairs({ "sockets", "ports", "exhausts", "parts", "generator" }) do
        local out = {}
        write(out, result[name], fmt)
        lines[#lines + 1] = name .. " " .. table.concat(out)
    end
    return lines
end

local function digestOfStation(result)
    local h = newHash()
    for _, line in ipairs(stationLines(result, PRECISE)) do
        feed(h, line)
        feed(h, "\n")
    end
    return digestOf(h)
end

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
    return HullGenerators:generate("station", seed, { form = form, kind = kind, parts = PARTS })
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
        end, function(builder) return #builder.parts == 1 end)
        piece("habitat detail", function(ctx)
            local h = hab()
            StationKit:habitatPart(ctx, 5, 1, h)
            return StationKit:habitatDetail(ctx, h)
        end)
        piece("deck detail", function(ctx) return StationKit:deckDetail(ctx, decks[1], 1) end)
        piece("pod", function(ctx) return StationKit:pod(ctx, { 1, 0, 0 }, 4, 0.4) end)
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

function StationKitTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkGoldens()
        if not DUMP then self:checkPieces() end
        Log.Info("StationKitTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return StationKitTest
