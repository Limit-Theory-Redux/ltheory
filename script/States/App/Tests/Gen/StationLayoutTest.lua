-- Modular stations are laid out by their rules (`StationLayout`, doc/script/station-layouts.md): for every
-- station kind in every form over several seeds, a seed gives the same layout twice; what the station
-- runs all has a place; no block touches another, a spine it does not stand on or a lane; every block
-- stands on a strut from a spine that leads to the core; radiators lie flat in the station's plane; and
-- the search never leaves a layout worse than it found it. Every family builds in every form as a hull of
-- its radius with no vertex in a lane and a port for each dock, and a kind's seeds look farther apart
-- than its grown stations do.
local Application = require('States.Application')
local HullGenerators = require('Modules.Constructs.Managers.Generators.HullGenerators')
local HullStyleDefs = require('Shared.Definitions.HullStyleDefs')
local MeshSilhouette = require('Shared.Tools.MeshSilhouette')
local Rulesets = require('Config.Gen.Rulesets')
local StationHull = require('Shared.Generation.Hulls.Generators.StationHull')
local StationLayout = require('Shared.Generation.Hulls.StationLayout')

---@class StationLayoutTest: Application
local StationLayoutTest = Subclass('StationLayoutTest', Application)

local FORMS = { "industrial", "crystalline", "organic", "ancient" }
local SEEDS = { 11, 4242, 987654, 31337, 271828, 77 }
local MOUTH = { w = 90, h = 60, d = 130 }
-- The cells across a silhouette, and the most a hull of stand-in blocks may hold.
local CELLS, MOST_TRIANGLES = 24, 60000

local overlap = StationLayout.overlap
local layouts = Rulesets.Stations.Standard.layouts

local function namesOf(t)
    local names = {}
    for k in pairs(t) do names[#names + 1] = k end
    table.sort(names)
    return names
end

local function paramsOf(form, kind)
    local params = { form = form, kind = kind }
    for k, v in pairs(HullStyleDefs.stationEconomyParams(kind)) do params[k] = v end
    return params
end

local function lay(form, kind, seed, family)
    local params = paramsOf(form, kind)
    return StationLayout:lay(seed, params, (params.radiusM[1] + params.radiusM[2]) / 2, MOUTH, family)
end

---A layout as text, to compare two.
local function digest(layout)
    local lines = { layout.family }
    for _, s in ipairs(layout.solids) do
        lines[#lines + 1] = string.format("%s %.6f %.6f %.6f", s.kind, s.box.o[1], s.box.o[2], s.box.o[3])
    end
    for _, b in ipairs(layout.blocks) do
        lines[#lines + 1] = string.format("%s %d %.6f %.6f %.6f", b.name, b.place.spine, b.place.o[1], b.place.o[2],
            b.place.o[3])
    end
    return table.concat(lines, "\n")
end

function StationLayoutTest:onInit()
    self.passed, self.failed, self.frame = 0, 0, 0
end

function StationLayoutTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("StationLayoutTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("StationLayoutTest: FAILED: %s", text)
    end
    return ok
end

---The box test the rest stands on, on boxes whose answer is known.
function StationLayoutTest:checkOverlap()
    local function box(x, y, z, angle, h)
        local c, s = math.cos(angle), math.sin(angle)
        return { o = { x, y, z }, x = { c, s, 0 }, y = { -s, c, 0 }, z = { 0, 0, 1 }, h = h,
            r = math.sqrt(h[1] ^ 2 + h[2] ^ 2 + h[3] ^ 2) }
    end
    local unit = box(0, 0, 0, 0, { 1, 1, 1 })
    local cases = {
        { "one inside the other", box(0.2, 0, 0, 0.4, { 0.1, 0.1, 0.1 }), 0, true },
        { "side by side", box(2.1, 0, 0, 0, { 1, 1, 1 }), 0, false },
        { "side by side, nearer than the gap", box(2.1, 0, 0, 0, { 1, 1, 1 }), 0.2, true },
        { "a corner turned into the side", box(2.3, 0, 0, math.pi / 4, { 1, 1, 1 }), 0, true },
        { "a corner turned short of the side", box(2.5, 0, 0, math.pi / 4, { 1, 1, 1 }), 0, false },
        { "corner to corner across", box(1.9, 1.9, 0, math.pi / 4, { 1, 1, 1 }), 0, false },
        { "over it", box(0, 0, 2.5, 0.3, { 1, 1, 1 }), 0, false },
    }
    for _, case in ipairs(cases) do
        self:check(overlap(unit, case[2], case[3]) == case[4] and overlap(case[2], unit, case[3]) == case[4],
            "boxes: %s %s", case[1], case[4] and "overlap" or "do not")
    end
end

---What is wrong with a layout: a list of faults, empty for a sound one.
local function faultsOf(layout, params)
    local faults = {}
    local function fault(fmt, ...) faults[#faults + 1] = string.format(fmt, ...) end
    local boxes = {}
    for _, b in ipairs(layout.blocks) do
        for i, box in ipairs(b.place.solids) do
            boxes[#boxes + 1] = { box = box, clear = b.place.clears[i], block = b, out = b.place.outs[i] }
        end
    end
    -- Nothing touches, and no lane is stood in.
    for i, a in ipairs(boxes) do
        for j = i + 1, #boxes do
            local b = boxes[j]
            if overlap(a.box, b.box) then fault("%s touches %s", a.block.name, b.block.name) end
            if a.clear and overlap(a.clear, b.box) or b.clear and overlap(b.clear, a.box) then
                fault("%s or %s stands in the other's way out", a.block.name, b.block.name)
            end
        end
        for _, s in ipairs(layout.solids) do
            if s.box ~= a.box and s.spine ~= a.block.place.spine and overlap(a.box, s.box) then
                fault("%s touches a %s", a.block.name, s.kind)
            end
        end
        for _, lane in ipairs(layout.lanes) do
            if overlap(a.box, lane.box) then fault("%s stands in a lane", a.block.name) end
        end
    end
    for _, dock in ipairs(layout.docks) do
        for _, s in ipairs(layout.solids) do
            if s.box ~= dock.box and overlap(dock.lane, s.box, -1) then fault("a %s stands in a lane", s.kind) end
        end
    end
    -- Every node is reached from the core along the spines, and every block stands on a spine by a strut.
    local reached, more = { [1] = true }, true
    while more do
        more = false
        for _, spine in ipairs(layout.spines) do
            local any = false
            for _, n in ipairs(spine.nodes) do any = any or reached[n.id] end
            for _, n in ipairs(spine.nodes) do
                if any and not reached[n.id] then reached[n.id], more = true, true end
            end
        end
    end
    for id in ipairs(layout.nodes) do if not reached[id] then fault("node %d is not joined to the core", id) end end
    for _, a in ipairs(boxes) do
        local spine, place = layout.spines[a.block.place.spine], a.block.place
        if a.block.def.on ~= "tip" then
            if place.t < spine.from or place.t > spine.length then
                fault("%s stands off its spine's end", a.block.name)
            end
            local gap = 0
            for k = 1, 3 do
                gap = gap + (a.box.o[k] - spine.o[k] - spine.d[k] * place.t) * a.out[k]
            end
            gap = gap - a.box.h[1]
            if gap < layout.spine or gap > layout.spine * 3 then
                fault("%s stands %.1f m off its spine's line", a.block.name, gap)
            end
        end
        -- Flat ones are edge-on to a star anywhere in the plane: their thin side up.
        if a.block.def.flat then
            local thin = math.min(a.box.h[2], a.box.h[3])
            local axis = thin == a.box.h[2] and a.box.y or a.box.z
            if math.abs(axis[3]) < 0.99 then fault("%s is not edge-on", a.block.name) end
        end
    end
    -- What it runs all has a place, a module of size n as n of its blocks.
    local count = {}
    for _, list in ipairs({ layout.blocks, layout.housed }) do
        for _, b in ipairs(list) do if b.module then count[b.module] = (count[b.module] or 0) + 1 end end
    end
    for i, m in ipairs(params.modules) do
        if (count[i] or 0) ~= m.size then
            fault("module %d (%s) has %d of %d blocks", i, m.type, count[i] or 0, m.size)
        end
    end
    if #layout.docks == 0 then fault("no dock") end
    for _, n in ipairs(layout.nodes) do
        if n.kind == "knuckle" and n.ports > 6 then fault("a knuckle has %d ports", n.ports) end
    end
    if layout.energy > layout.first + 1e-6 then
        fault("the search left it worse: %.2f to %.2f", layout.first, layout.energy)
    end
    return faults
end

---Every kind in every form: sound, and the same twice.
function StationLayoutTest:checkLayouts()
    for _, kind in ipairs(namesOf(layouts.kinds)) do
        for _, form in ipairs(FORMS) do
            local params, faults, seen, fill = paramsOf(form, kind), {}, {}, 0
            for _, seed in ipairs(SEEDS) do
                local layout = lay(form, kind, seed)
                for _, f in ipairs(faultsOf(layout, params)) do
                    faults[#faults + 1] = string.format("%d (%s): %s", seed, layout.family, f)
                end
                if digest(layout) ~= digest(lay(form, kind, seed)) then
                    faults[#faults + 1] = seed .. ": differs twice"
                end
                seen[layout.family], fill = true, fill + layout.fill / #SEEDS
            end
            self:check(#faults == 0, "%s/%s: %d seeds laid out (%s), bays %.0f%% full%s", form, kind, #SEEDS,
                table.concat(namesOf(seen), ", "), fill * 100, #faults > 0 and ": " .. table.concat(faults, "; ") or "")
        end
    end
end

---Each kind's families all come up, and each family stands in every form as a hull.
function StationLayoutTest:checkFamilies()
    local kindOf = {}
    for _, kind in ipairs(namesOf(layouts.kinds)) do
        local seen, missing = {}, {}
        for seed = 1, 400 do
            seen[StationLayout:familyOf(seed * 7919, kind, FORMS[seed % #FORMS + 1])] = true
        end
        for _, choice in ipairs(layouts.kinds[kind]) do
            kindOf[choice[1]] = kindOf[choice[1]] or kind
            if not seen[choice[1]] then missing[#missing + 1] = choice[1] end
        end
        self:check(#missing == 0, "%s takes every family it may%s", kind,
            #missing > 0 and ", but not " .. table.concat(missing, ", ") or "")
    end
    for _, family in ipairs(namesOf(layouts.families)) do
        local kind = kindOf[family]
        self:check(kind ~= nil, "%s is some kind's", family)
        for _, form in ipairs(FORMS) do
            local params = paramsOf(form, kind or "Outpost")
            local result = StationHull:modular(4242, params, family)
            local layout, t, mesh = result.layout, result.transform, result.mesh
            -- The hull's vertices back in the layout's metres, none in a lane.
            local inside = 0
            for i = 0, mesh:getVertexCount() - 1 do
                local v = mesh:getVertex(i)
                local x, y, z = v.px / t.s + t.cx, v.py / t.s + t.cy, v.pz / t.s + t.cz
                for _, dock in ipairs(layout.docks) do
                    local b, near = dock.lane, true
                    local dx, dy, dz = x - b.o[1], y - b.o[2], z - b.o[3]
                    for k, axis in ipairs({ b.x, b.y, b.z }) do
                        local off = math.abs(dx * axis[1] + dy * axis[2] + dz * axis[3])
                        near = near and off < b.h[k] - layout.unit * 0.01
                    end
                    if near then inside = inside + 1 end
                end
            end
            -- Its docks' metres hold as far as its reach is the radius it is laid out for.
            local reach = 1 / (t.s * layout.unit)
            local triangles = mesh:getIndexCount() / 3
            self:check(inside == 0 and #result.ports == #layout.docks and reach > 0.85 and reach < 1.2
                and triangles < MOST_TRIANGLES,
                "%s/%s (%s): %d docks with %d ports, %d vertices in a lane, reach %.2f of its radius, %d triangles",
                form, family, kind, #layout.docks, #result.ports, inside, reach, triangles)
            collectgarbage("collect")
        end
    end
end

---A kind's seeds look farther apart laid out in modules than grown from grammars.
function StationLayoutTest:checkVariety()
    local grown = Rulesets.Stations.Standard.grammar
    local totals = { grown = 0, modular = 0 }
    local kinds = 0
    for _, kind in ipairs(namesOf(grown)) do
        local means = {}
        for _, way in ipairs({ "grown", "modular" }) do
            local shapes = {}
            for _, seed in ipairs(SEEDS) do
                local params = paramsOf("industrial", kind)
                local result = way == "grown" and HullGenerators:generate("station", seed, params)
                    or StationHull:modular(seed, params)
                shapes[#shapes + 1] = MeshSilhouette.of(result.mesh, CELLS)
            end
            local sum, count = 0, 0
            for i = 1, #shapes do
                for j = i + 1, #shapes do sum, count = sum + MeshSilhouette.apart(shapes[i], shapes[j]), count + 1 end
            end
            means[way] = sum / count
            totals[way] = totals[way] + means[way]
            collectgarbage("collect")
        end
        kinds = kinds + 1
        Log.Info("StationLayoutTest: %s: seeds' silhouettes %.2f apart grown, %.2f in modules", kind, means.grown,
            means.modular)
    end
    self:check(totals.modular > totals.grown, "silhouettes over %d kinds: %.2f apart in modules, %.2f grown", kinds,
        totals.modular / kinds, totals.grown / kinds)
end

function StationLayoutTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkOverlap()
        self:checkLayouts()
        self:checkFamilies()
        self:checkVariety()
        Log.Info("StationLayoutTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return StationLayoutTest
