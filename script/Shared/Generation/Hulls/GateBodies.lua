-- Jump gates built as one body: a form drawn from a family (`Config/Gen/Rulesets/Gates/GateBodies`) round the mouth,
-- every surface modelled in its style's language (`HullSkin`, `HullLanguages`), as its faction's stations and ships
-- are. What every gate has: emitters and a lit rim round the mouth, a control tower, a plant behind, beacons in front.
-- A design is the same in each of its states: they break it, build it, darken it or shut it.
-- Design: doc/script/gate-bodies.md

local GateParts = require("Shared.Generation.Hulls.Gates.GateParts")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullForms = require("Shared.Generation.Hulls.HullForms")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Rules = require("Config.Gen.Rulesets.Gates.GateBodies")
local ShipParts = require("Shared.Generation.Hulls.Ships.ShipParts")

local Fitted = HullBuilder.Fitted
local row, plates, at = Parts.row, Parts.plates, GateParts.at
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

---@class GateBodies
local GateBodies = {}

-- The mouth's radius as gates are built: all of a gate then lies near its middle.
GateBodies.MOUTH = 0.35
-- How far out from the axis the beacons stand, in mouth radii: clear of the way through.
local BEACON_OUT = 1.3

-- The families' builders, by name (`Rules.families`): each builds a `GateBody`, and returns how far it reaches.
local FAMILIES = {
    Crown = require("Shared.Generation.Hulls.Gates.Crown"),
    Frame = require("Shared.Generation.Hulls.Gates.Frame"),
    Gallery = require("Shared.Generation.Hulls.Gates.Gallery"),
    Halo = require("Shared.Generation.Hulls.Gates.Halo"),
    Iris = require("Shared.Generation.Hulls.Gates.Iris"),
}

-- The names of `t`, in order.
local function namesOf(t)
    local names = {}
    for name in pairs(t) do names[#names + 1] = name end
    table.sort(names)
    return names
end

---The arcs (of `GateParts.ARCS`) that a gate in `state` is missing. Its top, where its tower stands, is always there.
local function goneOf(rng, state)
    local n, gone = GateParts.ARCS, {}
    local top = n / 4
    if state == "building" then
        -- A run of it is not closed yet.
        local first, run = top + rng:getInt(2, 4), rng:getInt(4, 7)
        for k = 0, run - 1 do gone[(first + k - 1) % n + 1] = true end
    elseif state == "damaged" or state == "derelict" then
        for _ = 1, state == "damaged" and rng:getInt(1, 2) or rng:getInt(4, 6) do gone[rng:getInt(1, n)] = true end
    end
    gone[top], gone[top + 1] = nil, nil
    return gone
end

---Builds `build` glowing as the style's drives do, unless the gate's lights are out.
local function glowing(body, build)
    if body.skin.unlit then return end
    local builder = body.skin.builder
    builder:tagged(builder.Tag.Engine, build)
end

---A lamp at `p`, `r` across: a dark housing round a domed lens that looks up and down the way in.
local function bead(body, p, r)
    local skin = body.skin
    skin:beam(function(t)
        return { o = { p[1], p[2], p[3] + r * 1.3 * (t - 0.5) }, x = Parts.X, y = Parts.Y, w = r, h = r }
    end, 0, 1, Parts.HEX, { { row(1, "plain", { tone = Fitted.Dark }) } }, { k = 1, cap = true, straight = true,
        capTone = Fitted.Dark })
    glowing(body, function()
        local q, sides = r * 0.62, skin.plainOnly and 4 or 8
        HullForms.sweep(skin.builder, { { p[1], p[2], p[3] - r * 1.05 }, { p[1], p[2], p[3] - r * 0.9 },
            { p[1], p[2], p[3] - r * 0.6 }, { p[1], p[2], p[3] + r * 0.6 }, { p[1], p[2], p[3] + r * 0.9 },
            { p[1], p[2], p[3] + r * 1.05 } }, { q * 0.3, q * 0.75, q, q, q * 0.75, q * 0.3 }, sides)
    end)
end

---Emitters round the mouth's edge in housings, their tips toward the axis, and the lit rim of a gate that is whole.
local function emitters(body)
    local skin, R = body.skin, body.R
    if not next(body.gone) then
        glowing(body, function() HullForms.ring(skin.builder, 0, R * 1.012, R * 0.007, R * 0.007, 6) end)
    end
    if skin.plainOnly then return end
    local n = body.d.emitters
    for k = 0, n - 1 do
        local a = (k + 0.5) / n * 2 * pi
        if GateParts.stands(body, a) then
            skin:beam(function(t)
                return { o = at(a, R * (1.08 - 0.09 * t), 0), x = { -sin(a), cos(a), 0 }, y = Parts.Z,
                    w = R * (0.03 - 0.014 * t), h = R * (0.045 - 0.02 * t) }
            end, 0, 1, Parts.SLAB, { { row(1, "plate", { length = 12, across = 1 }) } }, { k = 3, cap = true,
                capTone = Fitted.Dark })
            glowing(body, function()
                HullForms.beam(skin.builder, at(a, R * 0.995, 0), at(a, R * 0.96, 0), R * 0.008, R * 0.012)
            end)
        end
    end
end

---The control tower, `out` up at `z`, its bridge the style's ships' own.
local function tower(body, out, z)
    local R, d = body.R, body.d
    ShipParts.bridge(body, out * 0.985, z, R * d.tower, R * d.towerWide, R * d.towerWide * 0.8, 0)
    body.skin:needle({ -R * d.towerWide * 0.7, out, z }, { -R * d.towerWide * 0.7, out + R * d.tower * 1.5, z },
        R * 0.006)
end

---The plant behind the ring: capacitor drums on struts, vanes out from them.
local function plant(body, out, back)
    local R, d, n = body.R, body.d, body.d.plants
    local long, r = R * d.plantLong, R * 0.085
    local walls = { { row(1, "plate", { tone = body.main, length = 45, across = 1 }),
        row(0.4, "ribs", { pitch = 14 }) } }
    for i = 0, n - 1 do
        -- Down its starboard side, mirrored to port; the top is the tower's.
        local a = -pi / 2 + 0.25 + (i + 0.5) / n * (pi * 0.8)
        if GateParts.stands(body, a) and GateParts.stands(body, pi - a) then
            local q = min(out * 0.94, R * 1.32)
            local z = max(back, R * 0.1) + R * 0.12 + long / 2
            ShipParts.pod(body, cos(a) * q, sin(a) * q, z, long, r, walls, i % 2 == 0 and Parts.HEX or nil)
            for _, b in ipairs({ a, pi - a }) do
                for _, o in ipairs({ -0.05, 0.05 }) do
                    body.skin:bar(at(b + o, q, 0), at(b + o, q, z), R * 0.012, R * 0.012)
                end
                if d.vanes then GateParts.vanes(body, b, q + r * 0.8, R * 0.42, z - long * 0.2, 3) end
            end
        end
    end
end

---The beacons in front, in pairs either side of the way in, lit at their ends: arcs round it, or blades standing.
---@return number[] zs Where each pair stands
local function beacons(body)
    local R, d, skin, zs = body.R, body.d, body.skin, {}
    local r, span = R * BEACON_OUT, d.beaconSpan
    for k = 1, d.beacons do
        local z = -R * (0.9 + 0.8 * k)
        zs[k] = z
        for _, mid in ipairs({ 0, pi }) do
            if d.beacon == "arc" then
                skin:turn({ { r - R * 0.02, 0 }, { r, -R * 0.035 }, { r + R * 0.035, -R * 0.02 },
                    { r + R * 0.035, R * 0.02 }, { r, R * 0.035 } }, { plates(body, 40), plates(body, 40),
                    { row(1, "ribs", { pitch = 12, depth = 3 }) }, plates(body, 40), { row(1, "plain",
                        { tone = Fitted.Window }) } }, { a0 = mid - span, a1 = mid + span, cap = true, k = 20,
                    c = { 0, 0, z } })
                for _, a in ipairs({ mid - span, mid, mid + span }) do bead(body, at(a, r + R * 0.01, z - R * 0.04),
                    R * 0.014) end
            else
                local s = mid == 0 and 1 or -1
                skin:beam(function(t)
                    local q = 1 - math.abs(2 * t - 1)
                    return { o = { s * (r + R * 0.1 * (1 - q)), R * span * 1.5 * (2 * t - 1), z }, x = Parts.X,
                        y = Parts.Z, w = R * (0.012 + 0.05 * q), h = R * (0.01 + 0.03 * q) }
                end, 0, 1, Parts.BLADE, { plates(body, 40), { row(1, "plate", { tone = body.main, length = 40,
                    across = 1 }), row(0.4, "line", { tone = Fitted.Window }) } }, { k = 14, cap = true })
                for _, q in ipairs({ -1, 0, 1 }) do
                    bead(body, { s * (r + (q == 0 and -R * 0.03 or R * 0.1)), R * span * 1.5 * q, z - R * 0.045 },
                        R * 0.014)
                end
            end
        end
    end
    return zs
end

---The shutters across a closed gate's mouth: blades from the rim to the middle, each over the next.
local function shutters(body)
    local R, n = body.R, 9
    for k = 0, n - 1 do
        local a = (k + 0.5) / n * 2 * pi
        body.skin:beam(function(t)
            return { o = at(a, R * 1.06 * (1 - t), R * (0.05 + 0.004 * k)), x = { -sin(a), cos(a), 0.09 }, y = Parts.Z,
                w = R * (1.06 * (1 - t) * math.tan(pi / n) * 1.12 + 0.012), h = R * 0.014 }
        end, 0, 1, Parts.SLAB, { { row(1, "plain", { tone = Fitted.Dark }) },
            { row(1, "plate", { tone = body.main, length = 90, across = 2 }), row(0.12, "line"),
                row(1, "plate", { tone = body.main, length = 90, across = 2 }) } },
            { k = 6, cap = true, straight = true })
    end
end

---The family a gate is of by its seed, in a style's `form`: `family` where it is one.
---@param seed integer
---@param form string|nil
---@param family string|nil
---@return string
function GateBodies:familyOf(seed, form, family)
    if family and Rules.families[family] then return family end
    local rng = RNG.Create(seed + HullCommon.saltOf("Gate", form) + 31337)
    for _ = 1, 3 do rng:getUniform() end
    local likes, values = Rules.likes[form] or {}, {}
    for _, name in ipairs(namesOf(Rules.families)) do
        if (likes[name] or 1) > 0 then values[#values + 1] = { value = name, weight = likes[name] or 1 } end
    end
    return RuleEvaluator.evaluate(rng, { type = Enums.Gen.Rule.Weighted, values = values }, {}, "family")
end

---Builds a gate into `builder`, its mouth in the middle, its front toward -z.
---@param builder HullBuilder
---@param seed integer
---@param params table {form, size, state}
---@param family string|nil
---@param coarse boolean|nil Its shape only, without its surfaces' detail
---@return string family, number[] slots Where a ship waits along the way in (z)
function GateBodies:build(builder, seed, params, family, coarse)
    local language = Languages[params.form] or Languages.industrial
    local state = params.state or "active"
    family = self:familyOf(seed, params.form, family)
    local rng = RNG.Create(seed + HullCommon.saltOf("Gate", params.form))
    for _ = 1, 3 do rng:getUniform() end
    local settings = {}
    for _, rules in ipairs({ Rules.families[family], Rules.common }) do
        for _, name in ipairs(namesOf(rules)) do
            settings[name] = RuleEvaluator.evaluate(rng, rules[name], {}, name)
        end
    end
    local rough = max(0, min(1, 1 - language.finish + (rng:getUniform() - 0.5) * 0.3))
    local R = self.MOUTH
    local skin = HullSkin(builder, RNG.Create(seed + 7919), R / Rules.detailM[max(1, min(3, params.size or 1))],
        language, rough)
    skin.plainOnly = coarse
    skin.unlit = state == "derelict"
    local body = { skin = skin, d = settings, R = R, main = rough < 0.6 and Fitted.Light or Fitted.Hull, state = state,
        crewed = true, gone = goneOf(RNG.Create(seed + 104729), state), rng = RNG.Create(seed + 224737) }
    local out, back, top, topZ = FAMILIES[family](body)
    emitters(body)
    tower(body, top, topZ or 0)
    skin:larger(max(1, math.sqrt(settings.plants / 2)), function() plant(body, out, back) end)
    -- The arcs along the way in and a closed mouth's shutters are many and plain: larger plates on each.
    local zs
    skin:larger(1.6, function() zs = beacons(body) end)
    if state == "building" then
        GateParts.scaffold(body, R * 1.12, R * 0.05)
    elseif next(body.gone) then
        GateParts.stumps(body, R * 1.12, R * 0.05)
    elseif state == "closed" then
        skin:larger(1.6, function() shutters(body) end)
    end
    return family, zs
end

return GateBodies
