-- Lays a modular station out before any of it is built (doc/script/station-layouts.md): its topology is
-- decided first, as a graph, and its geometry follows. In order, each stage drawn from the station's seed
-- and the ruleset's `StationLayouts`:
--   program     what it runs as typed blocks, and the quarters, radiators and stores that needs;
--   topology    a shape family for its kind and style, and that family's spines as a tree: which way each
--               goes, how long, what it carries and what stands at its tip;
--   skeleton    the tree set in space, scaled to the station's radius: cores, spines, docks sized in metres
--               and the lanes ships fly in by, drawn again while any of them cross;
--   assignment  every block to a place along a spine that touches nothing and stands in no lane, then
--               moved about for a fixed number of steps (Metropolis: Merrell et al. 2010), a move kept
--               when it scores better, or by chance while the search is hot.
-- It only plans: the result is plain data that a builder (`StationBlocks`) makes a hull from. The station
-- lies in the xy plane, its z up; lengths are in metres. A seed gives the same layout every time.

local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

---@class StationLayoutBox
---@field o number[] its middle
---@field x number[] its axes, unit, x cross y = z
---@field y number[]
---@field z number[]
---@field h number[] its half sizes along them

---@class StationLayout
---@overload fun(self: StationLayout): StationLayout class internal
---@overload fun(): StationLayout class external
local StationLayout = Class("StationLayout", function(self) end)

-- Streams of their own, so a change to one stage does not move what the others draw.
local STREAM = { family = 4391, topology = 7919, search = 9973, draw = 1009 }

-- Lets the frame go on in a long build (`FrameScheduler:checkpoint`, in a task on the main thread);
-- nothing on a hull worker, where the scheduler isn't loaded.
local function checkpoint()
    local scheduler = package.loaded["Shared.Tools.FrameScheduler"]
    if scheduler then scheduler:checkpoint() end
end

local function add(a, b, t) return { a[1] + b[1] * t, a[2] + b[2] * t, a[3] + b[3] * t } end
local function neg(a) return { -a[1], -a[2], -a[3] } end
local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function distance(a, b)
    local x, y, z = a[1] - b[1], a[2] - b[2], a[3] - b[3]
    return math.sqrt(x * x + y * y + z * z)
end

-- The station's up.
local UP = { 0, 0, 1 }

---`v` turned by `angle` round the unit `axis`, which it is square to.
local function turned(v, axis, angle)
    local w, c, s = cross(axis, v), math.cos(angle), math.sin(angle)
    return { v[1] * c + w[1] * s, v[2] * c + w[2] * s, v[3] * c + w[3] * s }
end

local function boxOf(o, x, z, hx, hy, hz)
    local r = math.sqrt(hx * hx + hy * hy + hz * hz)
    return { o = o, x = x, y = cross(z, x), z = z, h = { hx, hy, hz }, r = r }
end

---True when boxes `a` and `b` overlap, or come within `gap` of it (separating axes).
---@param a StationLayoutBox
---@param b StationLayoutBox
---@param gap number|nil
---@return boolean
function StationLayout.overlap(a, b, gap)
    gap = gap or 0
    local dx, dy, dz = b.o[1] - a.o[1], b.o[2] - a.o[2], b.o[3] - a.o[3]
    local reach = a.r + b.r + gap
    if dx * dx + dy * dy + dz * dz >= reach * reach then return false end
    local ah, bh = a.h, b.h
    local axesA, axesB = { a.x, a.y, a.z }, { b.x, b.y, b.z }
    local function apart(x, y, z)
        local l = math.sqrt(x * x + y * y + z * z)
        -- Two edges the same way: the faces' axes settle it.
        if l < 1e-6 then return false end
        local ra, rb = 0, 0
        for k = 1, 3 do
            local p, q = axesA[k], axesB[k]
            ra = ra + ah[k] * math.abs(p[1] * x + p[2] * y + p[3] * z)
            rb = rb + bh[k] * math.abs(q[1] * x + q[2] * y + q[3] * z)
        end
        return math.abs(dx * x + dy * y + dz * z) >= ra + rb + gap * l - 1e-6
    end
    for k = 1, 3 do
        if apart(axesA[k][1], axesA[k][2], axesA[k][3]) then return false end
        if apart(axesB[k][1], axesB[k][2], axesB[k][3]) then return false end
    end
    for i = 1, 3 do
        for j = 1, 3 do
            local c = cross(axesA[i], axesB[j])
            if apart(c[1], c[2], c[3]) then return false end
        end
    end
    return true
end
local overlap = StationLayout.overlap

---A setting drawn on `rng`: a rule, or a plain value (`default` without one).
local function draw(rng, v, label, default)
    if v == nil then return default end
    if type(v) == "table" and v.type ~= nil then return RuleEvaluator.evaluate(rng, v, {}, label) end
    return v
end

---The shape family of a station of `kind` in `form`: drawn by the kind's weights, each leaned on by the
---style.
---@param seed integer
---@param kind string
---@param form string
---@return string
function StationLayout:familyOf(seed, kind, form)
    local rules = require("Config.Gen.Rulesets").Stations.Standard.layouts
    local choices = rules.kinds[kind] or rules.kinds.Outpost
    local lean = (rules.styles[form] or {}).families or {}
    local total = 0
    for _, c in ipairs(choices) do total = total + c[2] * (lean[c[1]] or 1) end
    local roll = RNG.Create(seed + STREAM.family):getUniform() * total
    for _, c in ipairs(choices) do
        roll = roll - c[2] * (lean[c[1]] or 1)
        if roll <= 0 then return c[1] end
    end
    return choices[#choices][1]
end

---Program: the blocks a station that runs `modules` ({type, size}) is built of, but for its stores.
local function programOf(rng, rules, modules)
    local blocks, heat = {}, 0
    local function put(def, name, module)
        blocks[#blocks + 1] = { def = def, name = name, module = module }
        heat = heat + (def.heat or 0)
    end
    if #modules == 0 then
        for _, name in ipairs(rules.fallback) do put(rules.modules[name], name) end
    end
    for i, m in ipairs(modules) do
        local def = assert(rules.modules[m.type], "StationLayout: no block for module " .. tostring(m.type))
        for _ = 1, m.size or 1 do put(def, m.type, i) end
    end
    local support = rules.support
    for _ = 1, draw(rng, support.quarters.count, "quarters", 1) do put(support.quarters, "Quarters") end
    local radiators = math.max(1, math.min(support.mostRadiators, math.ceil(heat / support.heatPerRadiator)))
    for _ = 1, radiators do put(support.radiator, "Radiator") end
    return blocks
end

---Topology: the family's spines as a list, parents first, each {parent, way, turn, flip, length, job, tip,
---main, at}; nothing in space yet.
local function topologyOf(rng, rules, family, style)
    local arms = {}
    local function expand(rule, parent)
        if rule.chance ~= nil and not draw(rng, rule.chance, "chance") then return end
        local way = draw(rng, rule.dir, "dir")
        local fold = rule.fold and draw(rng, style.fold or rule.fold, "fold")
        local copies = fold or (draw(rng, rule.mirror, "mirror", false) and 2 or 1)
        -- Copies alike share what is drawn, so a family's symmetry holds for every seed.
        local settings = {}
        for k, turn in ipairs(rule.cycle or { {} }) do
            settings[k] = { length = draw(rng, turn.length or rule.length, "length"),
                tip = draw(rng, turn.tip or rule.tip, "tip", "cap") }
        end
        local at = draw(rng, rule.at, "at")
        for i = 1, copies do
            local s = settings[(i - 1) % #settings + 1]
            local arm = { parent = parent, way = way, at = at, length = s.length, tip = s.tip,
                job = rule.job or "bays", main = rule.main or false, turn = fold and (i - 1) / fold * math.pi * 2 or 0,
                flip = not fold and i == 2,
                stray = style.stray and math.rad(rng:getUniformRange(-style.stray, style.stray)) or 0 }
            arms[#arms + 1] = arm
            for _, child in ipairs(rule.grow or {}) do expand(child, arm) end
        end
    end
    for _, rule in ipairs(family.spines) do expand(rule, nil) end
    return arms
end

---The frame {d, u} a spine that goes `way` takes from the frame it grows on.
local function frameOf(base, arm)
    local d, u = base.d, base.u
    local right = cross(d, u)
    local way = arm.way
    if way == "back" then d = neg(d)
    elseif way == "right" then d = right
    elseif way == "left" then d = neg(right)
    elseif way == "up" then d, u = u, neg(d)
    elseif way == "down" then d, u = neg(u), d end
    if arm.flip then d = neg(d) end
    if arm.turn ~= 0 then d = turned(d, u, arm.turn) end
    -- Only spines in the station's plane stray, and stay in it: about its up, whichever way they grew.
    if math.abs(d[3]) < 0.5 and arm.stray ~= 0 then
        d = turned(d, UP, arm.stray)
        if math.abs(u[3]) < 0.5 then u = turned(u, UP, arm.stray) end
    end
    return d, u
end

---Skeleton: the arms set in space with their lengths `k` metres to the share, and what stands at their
---tips.
local function embed(arms, size, k)
    local nodes = { { o = { 0, 0, 0 }, r = size.core, h = size.core * 0.8, kind = "core", ports = 0 } }
    local spines, docks, solids, lanes = {}, {}, {}, {}
    local ring
    local root = { d = { 1, 0, 0 }, u = { 0, 0, 1 }, node = 1 }
    local function solid(kind, box, of) solids[#solids + 1] = { kind = kind, box = box, of = of } return box end
    solid("core", boxOf(nodes[1].o, { 0, 1, 0 }, { 1, 0, 0 }, size.core, size.core * 0.8, size.core), { [1] = true })
    for i, arm in ipairs(arms) do
        local parent = arm.parent and arm.parent.spine
        local base = root
        if parent then
            local at = arm.at and (parent.from + (parent.length - parent.from) * arm.at) or parent.length
            local node = parent.tipNode
            if arm.at then
                -- A knuckle on the spine it grows from; spines that grow at one place share it.
                for _, n in ipairs(parent.nodes) do
                    if n.knuckle and math.abs(n.t - at) < 1e-6 then node = n.id end
                end
                if node == parent.tipNode then
                    nodes[#nodes + 1] = { o = add(parent.o, parent.d, at), r = size.knuckle, h = size.knuckle,
                        kind = "knuckle", ports = 2 }
                    node = #nodes
                    parent.nodes[#parent.nodes + 1] = { id = node, t = at, knuckle = true }
                    parent.of[node] = true
                    solid("knuckle", boxOf(nodes[node].o, parent.s, parent.d, size.knuckle, size.knuckle,
                        size.knuckle), { [node] = true })
                end
            end
            base = { d = parent.d, u = parent.u, node = node }
        end
        local d, u = frameOf(base, arm)
        local from = nodes[base.node]
        local length = math.max(arm.length * k * (arm.stretch or 1), from.r + size.spine * 4)
        nodes[base.node].ports = nodes[base.node].ports + 1
        local spine = { id = i, o = from.o, d = d, u = u, s = cross(d, u),
            from = math.abs(d[3]) > 0.5 and from.h or from.r, length = length, job = arm.job,
            tip = arm.tip, main = arm.main, node = base.node }
        arm.spine = spine
        spines[i] = spine
        local tip = add(spine.o, d, length)
        local kind = (arm.tip == "core" or arm.tip == "hall") and arm.tip or "tip"
        local r = kind == "core" and size.core * 0.85 or kind == "hall" and size.core * size.hall or size.spine
        nodes[#nodes + 1] = { o = tip, r = r, h = kind == "hall" and r * 0.55 or r, kind = kind, ports = 1 }
        spine.tipNode = #nodes
        spine.nodes = { { id = base.node, t = 0 }, { id = #nodes, t = length } }
        local of = { [base.node] = true, [#nodes] = true }
        spine.of = of
        local mid = (spine.from + length) / 2
        solid("spine", boxOf(add(spine.o, d, mid), spine.s, d, size.spine, size.spine, (length - spine.from) / 2), of)
        solids[#solids].spine = i
        if kind ~= "tip" then
            solid(kind, boxOf(tip, spine.s, d, r, nodes[#nodes].h, r), { [#nodes] = true })
        elseif arm.tip == "dock" then
            local m = size.dock
            local dock = { spine = i, node = #nodes, o = tip, d = d, u = u }
            dock.box = solid("dock", boxOf(add(tip, d, m.length / 2), spine.s, d, m.w, m.h, m.length / 2),
                { [#nodes] = true })
            dock.lane = boxOf(add(tip, d, m.length + m.lane / 2), spine.s, d, m.w, m.h, m.lane / 2)
            lanes[#lanes + 1] = { box = dock.lane, of = { [#nodes] = true } }
            docks[#docks + 1] = dock
        elseif arm.tip == "ring" then
            ring = ring or { radius = length, spokes = {} }
            ring.spokes[#ring.spokes + 1] = i
        end
    end
    if ring then
        ring.tube, ring.height = size.ringTube, size.ringHeight
        -- Its rim as the boxes round it.
        local n = 24
        for i = 1, n do
            local a = (i - 0.5) / n * math.pi * 2
            local out = { math.cos(a), math.sin(a), 0 }
            solid("ring", boxOf({ out[1] * ring.radius, out[2] * ring.radius, 0 }, out, { 0, 0, 1 }, ring.tube,
                math.tan(math.pi / n) * (ring.radius + ring.tube), ring.height), {})
        end
    end
    return { nodes = nodes, spines = spines, docks = docks, solids = solids, lanes = lanes, ring = ring }
end

---How far the skeleton reaches from its middle: the farthest corner of its box.
local function reachOf(skeleton)
    local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    local points = {}
    for _, s in ipairs(skeleton.solids) do
        local b = s.box
        for i = 0, 7 do
            local p = add(add(add(b.o, b.x, b.h[1] * (i % 2 * 2 - 1)), b.y, b.h[2] * (math.floor(i / 2) % 2 * 2 - 1)),
                b.z, b.h[3] * (math.floor(i / 4) * 2 - 1))
            points[#points + 1] = p
            for k = 1, 3 do lo[k], hi[k] = math.min(lo[k], p[k]), math.max(hi[k], p[k]) end
        end
    end
    local middle, far = { (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2, (lo[3] + hi[3]) / 2 }, 0
    for _, p in ipairs(points) do far = math.max(far, distance(p, middle)) end
    return far
end

local function shares(a, b)
    for id in pairs(a) do if b[id] then return true end end
    return false
end

---True when parts of the skeleton that do not join run into each other, or one stands in a lane.
local function crossed(skeleton, gap)
    local solids, lanes = skeleton.solids, skeleton.lanes
    for i, a in ipairs(solids) do
        for j = i + 1, #solids do
            local b = solids[j]
            local ringed = a.kind == "ring" or b.kind == "ring"
            if not ringed and not shares(a.of, b.of) and overlap(a.box, b.box, gap) then return true end
        end
    end
    for i, lane in ipairs(lanes) do
        for _, s in ipairs(solids) do
            if not shares(lane.of, s.of) and overlap(lane.box, s.box) then return true end
        end
        for j = i + 1, #lanes do if overlap(lane.box, lanes[j].box) then return true end end
    end
    return false
end

---The way along the spines between every two nodes, in metres.
local function waysOf(skeleton)
    local n = #skeleton.nodes
    local way = {}
    for i = 1, n do
        way[i] = {}
        for j = 1, n do way[i][j] = i == j and 0 or math.huge end
    end
    for _, spine in ipairs(skeleton.spines) do
        table.sort(spine.nodes, function(a, b) return a.t < b.t end)
        for k = 2, #spine.nodes do
            local a, b = spine.nodes[k - 1], spine.nodes[k]
            way[a.id][b.id], way[b.id][a.id] = b.t - a.t, b.t - a.t
        end
    end
    for k = 1, n do
        for i = 1, n do
            for j = 1, n do way[i][j] = math.min(way[i][j], way[i][k] + way[k][j]) end
        end
    end
    return way
end

---The way from `t` along `spine` to node `id`.
local function wayTo(ways, spine, t, id)
    local best = math.huge
    for _, n in ipairs(spine.nodes) do best = math.min(best, math.abs(t - n.t) + ways[n.id][id]) end
    return best
end

---A block's half sizes on `spine`: those of one flat in the station's plane swap where the spine lies in
---it, so that it stays flat in it.
local function halvesOf(def, size, spine)
    local s = def.swept or def.size
    local across, along = s[2] * size, s[3] * size
    if def.flat and math.abs(spine.d[3]) < 0.5 then across, along = along, across end
    return s[1] * size, across, along
end

---Every place a block of `def` may stand: along the spines of its job, on each side (or each pair of
---sides), touching nothing that is fixed, with what it pays there whatever the rest do.
local function placesFor(def, stage, size, st)
    local rules, frame, unit, scores = st.rules, st.rules.frame, st.unit, st.rules.scores
    local gap, places = frame.gap * unit, {}
    local job = def.on or "bays"
    for _, spine in ipairs(st.skeleton.spines) do
        if spine.job == job then
            local hx, hy, hz = halvesOf(def, size * unit, spine)
            local lane = (def.lane or 0) * unit
            -- Its first way out is level, so that a flat block lies in the station's plane on any spine.
            local level = math.abs(spine.s[3]) < 0.5
            local first, last = spine.from + gap + hz, spine.length - gap - hz
            local steps = math.floor((last - first) / (frame.step * unit))
            for i = 0, steps do
                checkpoint()
                local t = first + i * frame.step * unit
                -- What it pays by where along the spine it stands.
                local dock = math.huge
                for _, d in ipairs(st.skeleton.docks) do dock = math.min(dock, wayTo(st.ways, spine, t, d.node)) end
                local core = wayTo(st.ways, spine, t, 1)
                local cost = scores.access * dock / unit + scores.support * (def.mass or 0) * core / unit
                if stage then
                    local a, b = wayTo(st.ways, spine, t, st.intake), wayTo(st.ways, spine, t, st.shipping)
                    -- With one dock goods come and go by it: work begins and ends nearest to it.
                    local along = st.intake == st.shipping and 1 - math.min(1, a / st.farthest) or a / (a + b)
                    local want = st.intake == st.shipping and math.abs(stage * 2 - 1) or stage
                    cost = cost + scores.flow * (along - want) ^ 2
                end
                if def.heat and st.powerNode then
                    cost = cost + scores.heat * def.heat * wayTo(st.ways, spine, t, st.powerNode) / unit
                end
                if def.sealed then cost = cost + scores.crew * core / unit end
                if job == "bays" and not spine.main then cost = cost + scores.silhouette end
                for axis = 1, def.flat and 1 or 2 do
                    for side = 1, def.pair and 1 or 2 do
                        local place = { spine = spine.id, t = t, cost = cost, solids = {}, clears = {}, outs = {} }
                        local free = true
                        for copy = 1, def.pair and 2 or 1 do
                            local out = (axis == 1) == level and spine.s or spine.u
                            if (def.pair and copy or side) == 2 then out = neg(out) end
                            local away = (frame.spine + frame.standoff) * unit
                            local at = add(spine.o, spine.d, t)
                            local box = boxOf(add(at, out, away + hx), out, spine.d, hx, hy, hz)
                            place.solids[copy], place.outs[copy] = box, out
                            if lane > 0 then
                                place.clears[copy] = boxOf(add(at, out, away + 2 * hx + lane / 2), out, spine.d,
                                    lane / 2, hy, hz)
                            end
                            for _, s in ipairs(st.skeleton.solids) do
                                if s.spine ~= spine.id and overlap(box, s.box, gap)
                                    or place.clears[copy] and overlap(place.clears[copy], s.box) then
                                    free = false
                                    break
                                end
                            end
                            for _, l in ipairs(st.skeleton.lanes) do
                                if not free or overlap(box, l.box, gap) then free = false break end
                            end
                            if not free then break end
                        end
                        if free then
                            local a, b = place.solids[1].o, (place.solids[2] or place.solids[1]).o
                            place.o = { (a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2 }
                            places[#places + 1] = place
                        end
                    end
                end
            end
        end
    end
    return places
end

---True when two blocks at places `a` and `b` touch, or one stands where the other needs room.
local function clash(a, b, gap)
    for _, p in ipairs(a.solids) do
        for _, q in ipairs(b.solids) do if overlap(p, q, gap) then return true end end
        for _, q in pairs(b.clears) do if overlap(p, q) then return true end end
    end
    for _, p in pairs(a.clears) do
        for _, q in ipairs(b.solids) do if overlap(p, q) then return true end end
    end
    return false
end

local function fits(blocks, place, except, gap)
    for i, b in ipairs(blocks) do
        if i ~= except and b.place and clash(place, b.place, gap) then return false end
    end
    return true
end

---What the placement pays for the blocks together: each its own cost, crew near a hazard, spines left
---empty, and the middle of its mass off the core.
local function energyOf(blocks, st)
    local scores, unit = st.rules.scores, st.unit
    ---How near a hazard at `h` crew at `o` are: 1 beside it .. 0 out of its reach.
    local function near(o, h) return math.max(0, 1 - distance(o, h) / (scores.hazardReach * unit)) end
    local total, mass, mx, my, mz = 0, st.coreMass, 0, 0, 0
    local used = {}
    for i, b in ipairs(blocks) do
        local p = b.place
        total = total + p.cost
        local m, o = b.def.mass or 0, p.o
        mass, mx, my, mz = mass + m, mx + o[1] * m, my + o[2] * m, mz + o[3] * m
        used[p.spine] = true
        if b.def.sealed then
            for _, h in ipairs(st.hazards) do
                total = total + scores.hazard * h.hazard * near(o, h.o)
            end
            for j, other in ipairs(blocks) do
                if other.def.hazard and j ~= i then
                    total = total + scores.hazard * other.def.hazard * near(o, other.place.o)
                end
            end
        end
    end
    for _, spine in ipairs(st.skeleton.spines) do
        if spine.main and spine.job == "bays" and not used[spine.id] then total = total + scores.empty end
    end
    local off = math.sqrt(mx * mx + my * my + mz * mz) / mass / unit
    return total + scores.balance * st.settled * off, off
end

---Assignment: every block to a place, `nil` when one has none at this size. First each to the cheapest
---place left, the largest first, then moved about.
local function assign(rng, blocks, size, st)
    local gap = st.rules.frame.gap * st.unit
    local places, order = {}, {}
    for i, b in ipairs(blocks) do
        local stage = b.stage or b.def.stage
        local key = tostring(b.name) .. "|" .. tostring(stage)
        places[key] = places[key] or placesFor(b.def, stage, size, st)
        b.places, b.place = places[key], nil
        local s = b.def.size
        order[i] = { i = i, volume = s[1] * s[2] * s[3] * (b.optional and 0.001 or 1) }
    end
    table.sort(order, function(a, b)
        if a.volume ~= b.volume then return a.volume > b.volume end
        return a.i < b.i
    end)
    for _, o in ipairs(order) do
        checkpoint()
        local b = blocks[o.i]
        local best, bestCost
        for _, place in ipairs(b.places) do
            local cost = place.cost + rng:getUniform() * 0.3
            if (not best or cost < bestCost) and fits(blocks, place, o.i, gap) then best, bestCost = place, cost end
        end
        if not best and not b.optional then return nil end
        b.place = best
    end
    -- Stores there was no room for are left out.
    local kept = {}
    for _, b in ipairs(blocks) do if b.place then kept[#kept + 1] = b end end
    blocks = kept

    local search = st.rules.search
    local energy = energyOf(blocks, st)
    local first = energy
    local best, bestEnergy = {}, energy
    for i, b in ipairs(blocks) do best[i] = b.place end
    for move = 1, search.moves do
        if move % 8 == 0 then checkpoint() end
        local heat = search.hot * (search.cold / search.hot) ^ ((move - 1) / (search.moves - 1))
        local i = rng:getInt(1, #blocks)
        local b = blocks[i]
        local to, roll = b.places[rng:getInt(1, #b.places)], rng:getUniform()
        if to ~= b.place and fits(blocks, to, i, gap) then
            local before = b.place
            b.place = to
            local now = energyOf(blocks, st)
            if now <= energy or roll < math.exp((energy - now) / heat) then
                energy = now
                if now < bestEnergy then
                    bestEnergy = now
                    for j, c in ipairs(blocks) do best[j] = c.place end
                end
            else
                b.place = before
            end
        end
    end
    for i, b in ipairs(blocks) do b.place = best[i] end
    return blocks, first, bestEnergy
end

---How full the station's bays are: the length its blocks take of its spines' that carry modules.
local function fillOf(blocks, size, st)
    local room, taken = 0, 0
    for _, spine in ipairs(st.skeleton.spines) do
        if spine.job == "bays" then room = room + math.max(0, spine.length - spine.from) end
    end
    for _, b in ipairs(blocks) do
        if (b.def.on or "bays") == "bays" then
            -- One that stands on one side leaves the other free.
            taken = taken + (b.def.size[3] * 2 * size + st.rules.frame.gap) * st.unit * (b.def.pair and 1 or 0.5)
        end
    end
    return taken / math.max(room, 1e-9)
end

---The layout of a station.
---@param seed integer
---@param params table {kind, form, modules}
---@param unit number its radius, in metres
---@param mouth table {w, h, d} the largest ship its docks take, in metres
---@param forced string|nil a family to lay it out in, whatever its kind
---@return table layout {family, unit, nodes, spines, docks, lanes, ring, blocks, size, fill, energy, first, balance}
function StationLayout:lay(seed, params, unit, mouth, forced)
    local ruleset = require("Config.Gen.Rulesets").Stations.Standard
    local rules = ruleset.layouts
    local kind, form = params.kind or "Outpost", params.form or "industrial"
    local name = rules.families[forced or ""] and forced or self:familyOf(seed, kind, form)
    local family, style, frame = rules.families[name], rules.styles[form] or {}, rules.frame

    -- Drawn again, on another stream, while its spines or its lanes cross.
    local rng, program, skeleton, draws
    for attempt = 1, rules.search.draws do
        draws = attempt
        rng = RNG.Create(seed + STREAM.topology + (attempt - 1) * STREAM.draw)
        program = programOf(rng, rules, params.modules or {})
        local arms = topologyOf(rng, rules, family, style)
        local wall = mouth.h * 0.1
        local size = { spine = frame.spine * unit, knuckle = frame.knuckle * unit, hall = frame.hall,
            core = draw(rng, frame.core, "core") * draw(rng, family.core, "core", 1) * (style.core or 1) * unit,
            dock = { w = mouth.w / 2 + wall, h = mouth.h / 2 + wall, strut = mouth.h * 0.5,
                length = mouth.h * 0.5 + mouth.d, lane = mouth.d * 3 } }
        if family.ring then
            size.ringTube = draw(rng, family.ring.tube, "tube") * unit
            size.ringHeight = draw(rng, family.ring.height, "height") * unit
        end
        -- The power spines are as long as what stands on them asks: longer for more of it, and never a bare
        -- boom. A reactor stands at one's tip.
        local power, onPower, along = {}, 0, 0
        for _, arm in ipairs(arms) do if arm.job == "power" then power[#power + 1] = arm end end
        for _, b in ipairs(program) do
            if b.def.on == "power" then
                local s = b.def.swept or b.def.size
                onPower, along = onPower + 1, along + 2 * (b.def.flat and s[2] or s[3]) + frame.gap
            end
        end
        for _, arm in ipairs(power) do
            arm.length = math.min(arm.length, math.max(frame.boom, size.core / unit + along / #power * frame.room))
            arm.stretch = 1 + 0.25 * math.max(0, onPower / #power - 1)
        end
        local k = unit
        for _ = 1, 4 do
            skeleton = embed(arms, size, k)
            k = k * unit * 0.98 / reachOf(skeleton)
        end
        skeleton.size = size
        if not crossed(skeleton, frame.gap * unit) then break end
    end

    local st = { rules = rules, unit = unit, skeleton = skeleton, ways = waysOf(skeleton), hazards = {},
        settled = family.settled * (style.balance or 1), coreMass = 6 }
    -- Goods come in by the first dock and leave by the one farthest from it.
    local docks = skeleton.docks
    st.intake, st.shipping, st.farthest = docks[1].node, docks[1].node, unit
    local farthest = 0
    for _, d in ipairs(docks) do
        local way = st.ways[st.intake][d.node]
        if way > farthest then farthest, st.shipping = way, d.node end
    end
    for id = 1, #skeleton.nodes do st.farthest = math.max(st.farthest, st.ways[st.intake][id]) end
    -- Reactors at the power spines' tips, by turns.
    local power = {}
    for _, spine in ipairs(skeleton.spines) do if spine.job == "power" then power[#power + 1] = spine end end
    st.powerNode = power[1] and power[1].node
    local blocks, fixed = {}, {}
    local size = draw(rng, rules.size, "size")
    for _, b in ipairs(program) do
        if b.def.on == "tip" then
            local spine = assert(power[#fixed + 1], "StationLayout: no power spine left for " .. b.name)
            local h = b.def.size
            local box = boxOf(add(spine.o, spine.d, spine.length + h[3] * size * unit), spine.s, spine.d,
                h[1] * size * unit, h[2] * size * unit, h[3] * size * unit)
            b.place = { spine = spine.id, t = spine.length, o = box.o, solids = { box }, clears = {},
                outs = { spine.d }, cost = 0 }
            fixed[#fixed + 1] = b
            skeleton.solids[#skeleton.solids + 1] = { kind = "tip", box = box, of = { [spine.tipNode] = true } }
            st.hazards[#st.hazards + 1] = { o = box.o, hazard = b.def.hazard or 0 }
        else
            blocks[#blocks + 1] = b
        end
    end
    -- A ring houses the crew: what would stand in quarters along the spines lives in it.
    local housed = {}
    if skeleton.ring then
        local left = {}
        for _, b in ipairs(blocks) do
            if b.def.sealed and b.def.shape == "drum" then housed[#housed + 1] = b else left[#left + 1] = b end
        end
        blocks = left
    end

    -- Stores by turns at the intake and the shipping end, until the bays are as full as they should be.
    local support = rules.support
    local store = {}
    for key, value in pairs(support.store) do store[key] = value end
    store.shape = rules.stores[kind] or store.shape
    local want, stores = draw(rng, family.fill, "fill"), 0
    while stores < support.mostStores and fillOf(blocks, size, st) < want do
        stores = stores + 1
        blocks[#blocks + 1] = { def = store, name = "Store", optional = true, stage = stores % 2 == 1 and 0.1 or 0.9 }
    end

    -- Placed at the size drawn, or smaller until everything it runs has a place.
    local placed, first, energy
    local search = rules.search
    for shrink = 0, search.shrinks do
        local at = size * search.shrink ^ shrink
        placed, first, energy = assign(RNG.Create(seed + STREAM.search), blocks, at, st)
        if placed then size = at break end
    end
    assert(placed, string.format("StationLayout: %s %s %s/%s does not fit its spines", name, form, kind,
        tostring(seed)))
    local _, off = energyOf(placed, st)
    for _, b in ipairs(placed) do b.places = nil end
    local fill = fillOf(placed, size, st)
    for _, b in ipairs(fixed) do placed[#placed + 1] = b end
    return { family = name, form = form, kind = kind, unit = unit, nodes = skeleton.nodes, spines = skeleton.spines,
        docks = docks, lanes = skeleton.lanes, ring = skeleton.ring, solids = skeleton.solids, blocks = placed,
        housed = housed, size = size, dock = skeleton.size.dock, spine = skeleton.size.spine, fill = fill,
        first = first, energy = energy, balance = off, draws = draws, intake = st.intake, shipping = st.shipping }
end

return StationLayout()
