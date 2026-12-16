-- The cargo kit's pieces (`CargoKit`): each piece builds alone in every form, closed (every edge of its
-- triangles shared by two of them), with a footprint; the pieces that hold cargo say where it goes and
-- take as much as they hold; the moving parts and exhausts are marked. Every piece in every form is
-- finished and hashed (`MeshDigest`) to a digest compared with the golden table below, so the kit's
-- shapes stay what they were.
--
--   LTHEORY_CARGO_KIT_DUMP=<path>   write the digests as a Lua table to <path> instead of comparing them
local Application = require('States.Application')
local CargoKit = require('Shared.Generation.Hulls.CargoKit')
local HullBuilder = require('Shared.Generation.Hulls.HullBuilder')
local MeshDigest = require('Shared.Tools.MeshDigest')

---@class CargoKitTest: Application
local CargoKitTest = Subclass('CargoKitTest', Application)

local FORMS = { "industrial", "crystalline", "organic", "ancient" }
local DUMP = os.getenv('LTHEORY_CARGO_KIT_DUMP')

-- The golden digests, by `form/piece`.
local GOLDEN = {
    ["industrial/box spine"] = "ff72948f073bb71e",
    ["industrial/truss spine"] = "143401a36e9279de",
    ["industrial/keel spine"] = "33f9c3b18a34fba4",
    ["industrial/command block"] = "8f6a74a380cebc36",
    ["industrial/drive block"] = "1bcf7f2324e44dae",
    ["industrial/hatch deck"] = "ef61969db96b4c78",
    ["industrial/container bay"] = "34c119b5de3e0bf4",
    ["industrial/sphere tanks"] = "d01184cd4bbdbb58",
    ["industrial/cylinder tanks"] = "056f1c79ebafcde4",
    ["industrial/pipe rack"] = "4a54356bb0a14432",
    ["industrial/hopper"] = "7cb0e13d4afc03f4",
    ["industrial/process stack"] = "656878c1c231f392",
    ["industrial/radiators"] = "4cf1a1c799f27eb2",
    ["industrial/gantry"] = "538adb13c64d3f86",
    ["industrial/crane"] = "71a0f8e4a5967491",
    ["industrial/boom"] = "02bcdc2e4dbffc83",
    ["industrial/drill head"] = "5c05284bc6c390c8",
    ["industrial/running lights"] = "de90db1b40889596",
    ["crystalline/box spine"] = "ac78e503d62cce0a",
    ["crystalline/truss spine"] = "143401a36e9279de",
    ["crystalline/keel spine"] = "1b48bce3ab6390ca",
    ["crystalline/command block"] = "85f4107f4ee6640a",
    ["crystalline/drive block"] = "ce1e20c9f552cb28",
    ["crystalline/hatch deck"] = "ef61969db96b4c78",
    ["crystalline/container bay"] = "34c119b5de3e0bf4",
    ["crystalline/sphere tanks"] = "8d481f2912e66868",
    ["crystalline/cylinder tanks"] = "209ecc97737e7efe",
    ["crystalline/pipe rack"] = "0b27c39756049fce",
    ["crystalline/hopper"] = "7cb0e13d4afc03f4",
    ["crystalline/process stack"] = "38a4d78f09c7d042",
    ["crystalline/radiators"] = "4cf1a1c799f27eb2",
    ["crystalline/gantry"] = "538adb13c64d3f86",
    ["crystalline/crane"] = "aef3107ed8b5264b",
    ["crystalline/boom"] = "65096a2abaa725b1",
    ["crystalline/drill head"] = "47be665b303dd290",
    ["crystalline/running lights"] = "de90db1b40889596",
    ["organic/box spine"] = "2a9fe09d9f8d4a58",
    ["organic/truss spine"] = "143401a36e9279de",
    ["organic/keel spine"] = "dd8fa555639efc28",
    ["organic/command block"] = "9f75ec190ab06d0c",
    ["organic/drive block"] = "6069a03debf94d68",
    ["organic/hatch deck"] = "ef61969db96b4c78",
    ["organic/container bay"] = "34c119b5de3e0bf4",
    ["organic/sphere tanks"] = "cdb4335c29657f95",
    ["organic/cylinder tanks"] = "c4e05ce98cd08fc0",
    ["organic/pipe rack"] = "fb08bfb56f6926c8",
    ["organic/hopper"] = "7cb0e13d4afc03f4",
    ["organic/process stack"] = "45bf4095c6cbf044",
    ["organic/radiators"] = "4cf1a1c799f27eb2",
    ["organic/gantry"] = "538adb13c64d3f86",
    ["organic/crane"] = "3e08903c7be87c4b",
    ["organic/boom"] = "e4e8e544e7134789",
    ["organic/drill head"] = "2aff4378bc473ad1",
    ["organic/running lights"] = "de90db1b40889596",
    ["ancient/box spine"] = "ea86554a30d83687",
    ["ancient/truss spine"] = "143401a36e9279de",
    ["ancient/keel spine"] = "1d91bda21daea7b9",
    ["ancient/command block"] = "8f6a74a380cebc36",
    ["ancient/drive block"] = "c08d19b49af3eb77",
    ["ancient/hatch deck"] = "ef61969db96b4c78",
    ["ancient/container bay"] = "34c119b5de3e0bf4",
    ["ancient/sphere tanks"] = "16c745450770eb68",
    ["ancient/cylinder tanks"] = "f412b9fb4d9c162e",
    ["ancient/pipe rack"] = "e3b608b1858f7cd8",
    ["ancient/hopper"] = "7cb0e13d4afc03f4",
    ["ancient/process stack"] = "edab73933634e366",
    ["ancient/radiators"] = "4cf1a1c799f27eb2",
    ["ancient/gantry"] = "538adb13c64d3f86",
    ["ancient/crane"] = "5adc7f7ae47f3d73",
    ["ancient/boom"] = "045f5439a49b6a8e",
    ["ancient/drill head"] = "f846e0070978560c",
    ["ancient/running lights"] = "de90db1b40889596",
}

-- A container's size in the samples: 12 long, 2.5 wide, 2.6 high.
local CELL = { 12, 2.5, 2.6 }

function CargoKitTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function CargoKitTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("CargoKitTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("CargoKitTest: FAILED: %s", text)
    end
    return ok
end

---Whether every edge of the builder's triangles from `firstTri` on is shared by exactly two of them.
local function closed(builder, firstTri)
    local edges = {}
    for t = (firstTri or 0) + 1, #builder.tris do
        local tri = builder.tris[t]
        for i = 1, 3 do
            local a, b = tri[i], tri[i % 3 + 1]
            if a > b then a, b = b, a end
            local key = a * 1048576 + b
            edges[key] = (edges[key] or 0) + 1
        end
    end
    for _, n in pairs(edges) do
        if n ~= 2 then return false end
    end
    return next(edges) ~= nil
end

local function sound(footprint)
    if not footprint or not (footprint.radius > 0) or footprint.radius == math.huge then return false end
    for i = 1, 3 do
        if not (footprint.min[i] <= footprint.max[i]) then return false end
    end
    return true
end

---Every piece, each with what it is built with. `build(ctx, builder)` returns the footprint and what
---else the piece returns; `after(builder, ...)` checks the rest.
local PIECES = {
    { "box spine", function(ctx) return CargoKit:spine(ctx, -60, 60, 6, 5, "box") end },
    { "truss spine", function(ctx) return CargoKit:spine(ctx, -60, 60, 6, 5, "truss") end },
    { "keel spine", function(ctx) return CargoKit:spine(ctx, -60, 60, 6, 5, "keel") end },
    { "command block", function(ctx) return CargoKit:commandBlock(ctx, 50, 5, 8, 6, 4, 3.5) end },
    { "drive block", function(ctx) return CargoKit:driveBlock(ctx, 60, 72, 9, 7, 0, 4) end,
        function(builder) return #builder.exhausts == 4 end },
    { "hatch deck", function(ctx) return CargoKit:hatchDeck(ctx, -50, 40, 6, 5, 6) end,
        function(_, hatches) return #hatches == 6 end },
    { "container bay", function(ctx) return CargoKit:containerBay(ctx, -30, 0, 7, 5, 4, CELL) end,
        function(_, bay) return bay.cols >= 1 and bay.rows >= 1 and bay.tiers == 4 end },
    { "sphere tanks", function(ctx) return CargoKit:tankRow(ctx, -50, 40, 5, 9, 4, "sphere") end },
    { "cylinder tanks", function(ctx) return CargoKit:tankRow(ctx, -50, 40, 5, 5, 3, "cylinder", 2) end },
    { "pipe rack", function(ctx) return CargoKit:pipeRack(ctx, -50, 40, 4, 5, 3, 0.4) end },
    { "hopper", function(ctx) return CargoKit:hopper(ctx, -40, 30, 6, 5, 5) end,
        function(_, hopper) return hopper.depth == 5 and hopper.z1 > hopper.z0 end },
    { "process stack", function(ctx) return CargoKit:processStack(ctx, 0, 5, 0, 5, 14, 3, true) end },
    { "radiators", function(ctx) return CargoKit:radiators(ctx, 20, 3, 6, 18, 8) end },
    { "gantry", function(ctx) return CargoKit:gantry(ctx, -40, 20, 7, 5, 12) end,
        function(_, bay) return bay.height == 12 end },
    { "crane", function(ctx) return CargoKit:crane(ctx, 4, 5, 0, 6, 14) end,
        function(builder, part) return #builder.parts == 1 and part == 1 end },
    { "boom", function(ctx) return CargoKit:boom(ctx, 0, 8, 40, 50) end,
        function(builder) return #builder.parts == 1 end },
    { "drill head", function(ctx) return CargoKit:drillHead(ctx, -60, 0, 20, 4) end,
        function(builder) return #builder.parts == 1 end },
    { "running lights", function(ctx) return CargoKit:runningLights(ctx, -50, 50, 6, 5, 10, 4) end },
}

---Each piece builds alone, closed, with a footprint, in every form; a part's triangles are checked in
---its own mesh, so a piece with a moving part is checked whole only for its footprint.
function CargoKitTest:checkPieces()
    for _, form in ipairs(FORMS) do
        for _, piece in ipairs(PIECES) do
            local name, build, after = piece[1], piece[2], piece[3]
            local builder = HullBuilder()
            local ctx = CargoKit:context(builder, RNG.Create(7), form, 1)
            local results = { build(ctx, builder) }
            local ok = sound(results[1])
            if ok and #builder.parts == 0 then ok = closed(builder) end
            if ok and after then ok = after(builder, select(2, unpack(results))) end
            self:check(ok, "%s: the %s builds alone, closed, with a footprint (radius %.3f)", form, name,
                results[1] and results[1].radius or 0)
        end
    end
end

---The cargo goes where its piece says and in the amount asked: a bay takes each count of containers up
---to what it holds (and no more past it), and a hopper's heap and a gantry's girders grow with the fill.
function CargoKitTest:checkCargo()
    for _, form in ipairs(FORMS) do
        local builder = HullBuilder()
        local ctx = CargoKit:context(builder, RNG.Create(7), form, 1)
        local _, bay = CargoKit:containerBay(ctx, -30, 0, 7, 5, 4, CELL)
        local holds = CargoKit:capacityOf(bay)
        for _, count in ipairs({ 1, math.floor(holds / 2), holds, holds + 5 }) do
            local b = HullBuilder()
            CargoKit:containers(CargoKit:context(b, RNG.Create(7), form, 1), bay, count, 99)
            local expected = math.min(count, holds)
            -- A container is a box: eight corners, twelve triangles.
            self:check(#b.vertices == expected * 8 and closed(b), "%s: %d of %d containers lay %d boxes", form,
                count, holds, #b.vertices / 8)
        end
        local _, hopper = CargoKit:hopper(ctx, -40, 30, 6, 5, 5)
        local heights = {}
        for i, fill in ipairs({ 0.25, 1 }) do
            local b = HullBuilder()
            local footprint = CargoKit:oreHeap(CargoKit:context(b, RNG.Create(7), form, 1), hopper, fill, 99)
            heights[i] = footprint and footprint.max[2] or -math.huge
            self:check(sound(footprint) and closed(b), "%s: an ore heap at %.2f builds closed", form, fill)
        end
        self:check(heights[2] > heights[1] and heights[2] <= hopper.y + hopper.depth,
            "%s: a fuller heap stands higher, within the hopper", form)
        local empty = HullBuilder()
        self:check(CargoKit:oreHeap(CargoKit:context(empty, RNG.Create(7), form, 1), hopper, 0, 99) == nil,
            "%s: an empty hopper heaps nothing", form)
        local _, gantry = CargoKit:gantry(ctx, -40, 20, 7, 5, 12)
        local low, high = HullBuilder(), HullBuilder()
        CargoKit:girders(CargoKit:context(low, RNG.Create(7), form, 1), gantry, 0.25, 99)
        CargoKit:girders(CargoKit:context(high, RNG.Create(7), form, 1), gantry, 1, 99)
        self:check(#high.vertices > #low.vertices and #low.vertices > 0, "%s: more girders at a fuller load",
            form)
    end
end

---A piece built alone and finished like a hull (centred, scaled to a radius of 1).
local function finished(form, build)
    local builder = HullBuilder()
    build(CargoKit:context(builder, RNG.Create(31), form, 1), builder)
    local mesh, sockets = builder:finish(1, true, 30)
    return { mesh = mesh, sockets = sockets, exhausts = builder:getExhausts(), ports = builder:getPorts(),
        parts = builder:getParts() }
end

---Each piece in each form matches its golden digest (or the digests are dumped).
function CargoKitTest:checkGoldens()
    local dump = {}
    for _, form in ipairs(FORMS) do
        for _, piece in ipairs(PIECES) do
            local key = form .. "/" .. piece[1]
            local digest = MeshDigest.digest(finished(form, piece[2]))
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
        Log.Info("CargoKitTest: wrote %d digests to %s", #dump, DUMP)
    end
end

function CargoKitTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkPieces()
        self:checkCargo()
        self:checkGoldens()
        Log.Info("CargoKitTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return CargoKitTest
