-- Stations built as one body: a dominant form drawn from a family (`Config/Gen/Rulesets/Stations/StationBodies`), the
-- modules the station runs opened as bays in it, its docks at its ends, every surface modelled (`HullSkin`). A
-- body is built z up, about its middle, its radius about 1; `metre` is a metre in those units.
-- Design: doc/script/station-bodies.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

local Fitted = HullBuilder.Fitted
local max, min = math.max, math.min

---@class StationBodies
local StationBodies = {}

-- The families' builders, by name (`rules.bodies.families`): each builds a `StationBody`.
local FAMILIES = {
    Bloom = require("Shared.Generation.Hulls.Bodies.Bloom"),
    Crescent = require("Shared.Generation.Hulls.Bodies.Crescent"),
    Depot = require("Shared.Generation.Hulls.Bodies.Depot"),
    Druse = require("Shared.Generation.Hulls.Bodies.Druse"),
    Monolith = require("Shared.Generation.Hulls.Bodies.Monolith"),
    Rig = require("Shared.Generation.Hulls.Bodies.Rig"),
    Saucer = require("Shared.Generation.Hulls.Bodies.Saucer"),
    Shards = require("Shared.Generation.Hulls.Bodies.Shards"),
    Spindle = require("Shared.Generation.Hulls.Bodies.Spindle"),
    Spine = require("Shared.Generation.Hulls.Bodies.Spine"),
    Stack = require("Shared.Generation.Hulls.Bodies.Stack"),
    Star = require("Shared.Generation.Hulls.Bodies.Star"),
    Works = require("Shared.Generation.Hulls.Bodies.Works"),
    Yard = require("Shared.Generation.Hulls.Bodies.Yard"),
}

local plantOf = require("Shared.Generation.Hulls.Bodies.Plants")

-- A plant hung under a body starts this far into it, at the lowest of what stands this near its axis, but not so near
-- that it is an antenna.
local PLANT_IN, PLANT_NEAR, ANTENNA = 0.05, 0.12, 0.015

-- A mouth's way in is straight, from where its ships leave their ring round the station (`RING`, in its radii:
-- `StationGenerator`), and clear all the way but for its own rim (`LANE_FROM`, of the body's radius).
StationBodies.RING = 1.2
local LANE_FROM = 0.02
-- Where that leaves fewer docks than `LEAST_DOCKS`, those clear this far out stay open too.
local SHORT_LANE, LEAST_DOCKS = 0.14, 3
-- The radius, metres, up to which a station's surface detail keeps its true size.
local DETAILED = 2000

-- How wide, metres, a large berth's space is kept clear of the ways in: its ship's beam (`DockingPortsComponent`) and
-- a ship of an ordinary dock, 100 m across, past either side.
local BERTH_WIDE = 400
-- How far, metres, before a hull's end along y a way in must have turned aside: half as wide as such a ship.
local BERTH_NEAR = 60
-- How much longer than here a way in may be, by the mouths built once the docks are known.
local LANE_SPARE = 1.02

---The docks of `docks` that nothing of the hull built so far, nor a ship in a large berth past its ends along y,
---stands in the way in of.
---@param builder HullBuilder
---@param docks table[]
---@param metre number
---@return table[]
function StationBodies.clearDocks(builder, docks, metre)
    local vs, open = builder.vertices, {}
    -- The ring lies round the finished hull's middle, which a lopsided one has well off the body's.
    local extent = builder:extent({ x = 0 })
    local lo, hi, ring = extent.low, extent.high, StationBodies.RING * extent.far
    for i, dock in ipairs(docks) do
        local o, d = dock.o, dock.d
        local x, y, z = o[1], o[2] - extent.y, o[3] - extent.z
        local along = x * d[1] + y * d[2]
        local lane = math.sqrt(max(along * along + ring * ring - x * x - y * y - z * z, 0)) - along
        dock.near, dock.lane = math.huge, lane
        -- Where it meets a berth's space: the strip |x| < half its width past either end.
        local half = BERTH_WIDE / 2 * metre + dock.w
        local from, to = 0, lane * LANE_SPARE
        if math.abs(d[1]) > 1e-6 then
            local a, b = (-half - o[1]) / d[1], (half - o[1]) / d[1]
            from, to = max(from, min(a, b)), min(to, max(a, b))
        elseif math.abs(o[1]) > half then
            to = -1
        end
        local near = BERTH_NEAR * metre
        if from < to and (max(o[2] + from * d[2], o[2] + to * d[2]) > hi - near
            or min(o[2] + from * d[2], o[2] + to * d[2]) < lo + near) then
            dock.near = 0
        end
        -- Level mouths: their side is level too and their up is the body's.
        open[i] = function(x, y, z)
            local px, py, pz = x - o[1], y - o[2], z - o[3]
            local out = px * d[1] + py * d[2] + pz * d[3]
            if out < LANE_FROM or out > lane then return end
            if math.abs(pz) < dock.h and math.abs(py * d[1] - px * d[2]) < dock.w then
                dock.near = min(dock.near, out)
            end
        end
    end
    for k, t in ipairs(builder.tris) do
        if k % 512 == 0 then HullBuilder.checkpoint() end
        local a, b, c = vs[t[1] + 1], vs[t[2] + 1], vs[t[3] + 1]
        for i, dock in ipairs(docks) do
            if dock.near > SHORT_LANE then
                local at = open[i]
                at(a[1], a[2], a[3])
                at((a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2)
                at((b[1] + c[1]) / 2, (b[2] + c[2]) / 2, (b[3] + c[3]) / 2)
                at((a[1] + c[1]) / 2, (a[2] + c[2]) / 2, (a[3] + c[3]) / 2)
            end
        end
    end
    local clear = {}
    for _, dock in ipairs(docks) do if dock.near > dock.lane then clear[#clear + 1] = dock end end
    if #clear >= LEAST_DOCKS then return clear end
    clear = {}
    for _, dock in ipairs(docks) do if dock.near > SHORT_LANE then clear[#clear + 1] = dock end end
    return clear
end

---`seed` for a station of `kind` in a style's `form`: two kinds of one seed are not one body with another plant, nor
---two factions' one body in another paint.
---@param seed integer
---@param kind string|nil
---@param form string|nil
---@return integer
local function seedOf(seed, kind, form) return seed + HullCommon.saltOf(kind, form) end

---Builds the plant of the station's kind onto its body: where its family says (`body.plantAt`), else hung under it.
---@param body StationBody
---@param builder HullBuilder
local function standPlant(body, builder)
    local at, low = body.plantAt, 0
    if not at then
        for _, v in ipairs(builder.vertices) do
            local r = v[1] * v[1] + v[2] * v[2]
            if r > ANTENNA * ANTENNA and r < PLANT_NEAR * PLANT_NEAR and v[3] < low then low = v[3] end
        end
        local top = low + PLANT_IN
        -- Its trunk reaches up into the body past what turns round the body's foot.
        if body.plantUnder then top = min(top, body.plantUnder) end
        at = { o = { 0, 0, top }, d = { 0, 0, -1 } }
    end
    -- Built in its own size, its detail in metres still.
    local skin, z, s = body.skin, at.d, body.plant.size
    -- Across it and level, whichever way it lies.
    local x = z[1] ~= 0 and HullSkin.unit({ -z[2], z[1], 0 }) or { 1, 0, 0 }
    local y = { z[2] * x[3] - z[3] * x[2], z[3] * x[1] - z[1] * x[3], z[1] * x[2] - z[2] * x[1] }
    local m, weld, thin = skin.m, skin.weld, skin.thin
    skin.m, skin.weld, skin.thin = m / s, weld / s, thin / s
    builder:framed({ o = at.o, x = { x[1] * s, x[2] * s, x[3] * s }, y = { y[1] * s, y[2] * s, y[3] * s },
        z = { z[1] * s, z[2] * s, z[3] * s } }, function() plantOf(body, body.plant.build, body.plant) end)
    skin.m, skin.weld, skin.thin = m, weld, thin
end

---Builds a station's body into `builder`: its family drawn from its kind's (or `family`), its settings, then
---its bays from the modules it runs.
---@param builder HullBuilder
---@param seed integer
---@param params table {kind, form, modules}
---@param metre number
---@param mouth number[] Half sizes of a docking mouth, metres {w, h, d}
---@param family string|nil
---@param coarse table[]|nil Its shape only, without its surfaces' detail, with these docks (a full build's)
---@return string family, table[] docks
function StationBodies:build(builder, seed, params, metre, mouth, family, coarse)
    local rules = require("Config.Gen.Rulesets").Stations.Standard
    local bodies = rules.bodies
    local rng = RNG.Create(seedOf(seed, params.kind, params.form))
    for _ = 1, 3 do rng:getUniform() end
    family = self:familyOf(seed, params.kind, params.form, family)
    -- A form's own rules for the family, over everyone's.
    local settings = RuleEvaluator.evaluateAll(rng, bodies.families[family], (bodies.forms[params.form] or {})[family])
    -- What it has only here (an asteroid base's hull), on a stream of its own.
    if params.own then
        local more = RNG.Create(seed + 40127)
        for _ = 1, 3 do more:getUniform() end
        for name, value in pairs(RuleEvaluator.evaluateAll(more, params.own)) do settings[name] = value end
    end
    local language = Languages[params.form] or Languages.industrial
    local rough = max(0, min(1, 1 - language.finish + (rng:getUniform() * 2 - 1) * (rules.finish.spread or 0)))
    local bays = {}
    for _, module in ipairs(params.modules or {}) do bays[#bays + 1] = bodies.bays[module.type or ""] end
    local skin = HullSkin(builder, RNG.Create(seed + 7919), metre, language, rough)
    skin.plainOnly = coarse ~= nil
    -- The largest have larger plates, not many times as many.
    local radius = params.radiusM and (params.radiusM[1] + params.radiusM[2]) / 2 or 0
    skin.m, skin.thin = metre * max(1, radius / DETAILED * (language.heavy or 1)), metre
    local body = {
        skin = skin, d = settings, m = metre, bays = bays,
        main = rough < 0.6 and Fitted.Light or Fitted.Hull,
        mouth = { mouth[1] * metre, mouth[2] * metre, mouth[3] * metre }, docks = {},
        -- What stays open: whether a point is over it (an asteroid base's cut).
        over = params.over,
        -- The least a mount's pad reaches (`HullBuilder:finish`: a share of the finished hull's radius).
        pad = 0.04 * max(1, metre * radius),
    }
    -- What its kind's work looks like, its settings from a stream of their own.
    local plant = bodies.plants[params.kind or ""]
    if plant and plant.build ~= bodies.has[family] then
        local own = RNG.Create(seedOf(seed, params.kind, params.form) + 52361)
        for _ = 1, 3 do own:getUniform() end
        local rest = {}
        for name, rule in pairs(plant) do if name ~= "build" then rest[name] = rule end end
        body.plant = RuleEvaluator.evaluateAll(own, rest, (bodies.plantsOf[params.form] or {})[params.kind])
        body.plant.build = plant.build
    end
    -- What moves on it, on a stream of its own too.
    local works = RNG.Create(seedOf(seed, params.kind, params.form) + 71993)
    for _ = 1, 3 do works:getUniform() end
    body.move = RuleEvaluator.evaluateAll(works, bodies.movers, bodies.moversOf[params.form])
    FAMILIES[family](body)
    if body.plant then standPlant(body, builder) end
    local docks = coarse or self.clearDocks(builder, body.docks, metre)
    for _, q in ipairs(docks) do skin:mouth(q.o, q.d, q.w, q.h, q.deep) end
    return family, docks
end

---A metre in a body's own units, for one spawned at a radius of `radiusM` metres: a body with a plant or long piers
---reaches past 1, and its hull is scaled down to its radius after it is built.
---@param seed integer
---@param params table
---@param radiusM number
---@param mouth number[]
---@param family string|nil
---@return number
function StationBodies:metreOf(seed, params, radiusM, mouth, family)
    local shape = HullBuilder()
    self:build(shape, seed, params, 1 / radiusM, mouth, family, {})
    local lo, hi, far = { math.huge, math.huge }, { -math.huge, -math.huge }, 0
    for _, v in ipairs(shape.vertices) do
        for k = 1, 2 do lo[k], hi[k] = min(lo[k], v[k + 1]), max(hi[k], v[k + 1]) end
    end
    -- About the middle its hull is finished about (`HullBuilder:finish`, x kept).
    local cy, cz = (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2
    for _, v in ipairs(shape.vertices) do
        far = max(far, v[1] * v[1] + (v[2] - cy) ^ 2 + (v[3] - cz) ^ 2)
    end
    return math.sqrt(far) / radiusM
end

---The family a station of `kind` is of by its seed, in a style's `form`: `family` where it is one.
---@param seed integer
---@param kind string|nil
---@param form string|nil
---@param family string|nil
---@return string
function StationBodies:familyOf(seed, kind, form, family)
    local bodies = require("Config.Gen.Rulesets").Stations.Standard.bodies
    if family and bodies.families[family] then return family end
    local rng = RNG.Create(seedOf(seed, kind, form) + 31337)
    for _ = 1, 3 do rng:getUniform() end
    local weights, likes, values = bodies.kinds[kind or "Outpost"] or bodies.kinds.Outpost, bodies.likes[form] or {}, {}
    for name, weight in pairs(weights) do
        local w = weight * (likes[name] or 1)
        if w > 0 then values[#values + 1] = { value = name, weight = w } end
    end
    table.sort(values, function(a, b) return a.value < b.value end) -- a fixed order, as in `build`
    return RuleEvaluator.evaluate(rng, { type = Enums.Gen.Rule.Weighted, values = values }, {}, "family")
end

return StationBodies
