-- Ships built as one body: a form drawn from a family (`Config/Gen/Rulesets/Ships/ShipBodies`), every surface modelled
-- in its style's language (`HullSkin`, `HullLanguages`), as its faction's stations are (`StationBodies`). A ship is
-- built nose at z = -1, tail at z = 1, y up, mirrored in x.
-- Design: doc/script/ship-bodies.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Parts = require("Shared.Generation.Hulls.Bodies.BodyParts")
local Rules = require("Config.Gen.Rulesets.Ships.ShipBodies")

local Fitted = HullBuilder.Fitted
local row, plates = Parts.row, Parts.plates
local X, Y, Z = Parts.X, Parts.Y, Parts.Z
local max, min, cos, sin, pi = math.max, math.min, math.cos, math.sin, math.pi

---@class ShipBodies
local ShipBodies = {}

-- The families' builders, by name (`Rules.families`): each builds a `ShipBody` and returns its `ShipShape`.
local FAMILIES = {
    Barge = require("Shared.Generation.Hulls.Ships.Barge"),
    Bastion = require("Shared.Generation.Hulls.Ships.Bastion"),
    Blades = require("Shared.Generation.Hulls.Ships.Blades"),
    Carapace = require("Shared.Generation.Hulls.Ships.Carapace"),
    Claw = require("Shared.Generation.Hulls.Ships.Claw"),
    Dart = require("Shared.Generation.Hulls.Ships.Dart"),
    Lance = require("Shared.Generation.Hulls.Ships.Lance"),
    Manta = require("Shared.Generation.Hulls.Ships.Manta"),
    Pod = require("Shared.Generation.Hulls.Ships.Pod"),
    Rampart = require("Shared.Generation.Hulls.Ships.Rampart"),
    Talon = require("Shared.Generation.Hulls.Ships.Talon"),
    Twin = require("Shared.Generation.Hulls.Ships.Twin"),
}

-- The parts laid on a finished family, by name (`Rules.extras`).
local EXTRAS = {}

-- An arched shield standing off its back on struts.
function EXTRAS.hood(body, shape, d)
    local skin = body.skin
    for _, z in ipairs({ d.from + 0.15, d.to - 0.15 }) do
        local _, y = shape.top(z, 0)
        skin:beam(function(t) return { o = { 0, y - 0.02 + (d.gap + 0.03) * t, z }, x = Z, y = X, w = 0.05,
            h = 0.012 } end, 0, 1,
            Parts.SLAB, { plates(body, 40) }, { k = 1, cap = true })
    end
    skin:beam(function(t)
        local z = d.from + (d.to - d.from) * t
        local _, y, w = shape.top(z, 0)
        local e = 0.45 + 0.55 * sin(pi * t)
        return { o = { 0, y + d.gap, z }, x = X, y = Y, w = max(w, 0.08) * d.wide * e, h = 0.012 }
    end, 0, 1, { { 1, -1.4 }, { 0.55, 0.6 }, { 0, 1 }, { -0.55, 0.6 }, { -1, -1.4 }, { -0.5, -0.4 }, { 0, -0.2 },
        { 0.5, -0.4 } },
        { { row(1, "step", { tone = body.main, length = 90, height = 4, run = 240 }) } },
            { k = 14, cap = true, straight = true })
end

-- A ring round it, on spokes.
function EXTRAS.halo(body, shape, d)
    local x, y = shape.top(d.at, 1)
    local r, g = max(x, y) + d.gap, d.wide
    body.skin:turn({ { r + g, -g * 0.6 }, { r + g, g * 0.6 }, { r, g * 1.3 }, { r - g * 0.7, g * 0.6 },
        { r - g * 0.7, -g * 0.6 },
        { r, -g * 1.3 } }, { { row(1, "plate", { tone = body.main, length = 70, across = 1 }), row(0.4, "line"),
        row(1, "plate", { tone = body.main, length = 70, across = 1 }) }, plates(body, 70),
            plates(body, 70, Fitted.Hull) },
        { c = { 0, 0, d.at }, k = 48 })
    for i = 0, 3 do
        local a = pi / 4 + i * pi / 2
        body.skin:bar({ cos(a) * 0.02, sin(a) * 0.02, d.at }, { cos(a) * r, sin(a) * r, d.at }, 0.01, 0.018)
    end
end

-- A spar forward of its bow.
function EXTRAS.spear(body, _, d)
    local y, z = body.bow[1], body.bow[2]
    body.skin:needle({ 0, y, z + 0.08 }, { 0, y, z - d.long }, 0.014)
end

-- A dish on a mast beside its keel line, looking up.
function EXTRAS.dish(body, shape, d)
    local x, y = shape.top(d.at, 0.45)
    local foot, r = { x, y - 0.02, d.at }, d.size
    body.skin:bar(foot, { x, y + r * 0.9, d.at }, 0.008)
    body.skin.builder:framed({ o = { x, y + r * 0.9, d.at }, x = X, y = { 0, 0, -1 }, z = Y }, function()
        body.skin:turn({ { r, r * 0.36 }, { r * 1.03, r * 0.33 }, { r * 0.4, 0 }, { 0, -r * 0.02 }, { 0, 0.004 },
            { r * 0.42, r * 0.06 } },
            { { row(1, "plain", { tone = Fitted.Hull }) }, { row(1, "plain", { tone = body.main }) } },
            { solid = true, k = 24 })
        body.skin:bar({ 0, 0, 0 }, { 0, 0, r * 0.7 }, 0.004)
    end)
end

-- Work lamps on its brow.
function EXTRAS.lamps(body, shape, d)
    local z = max(d.at, shape.fore or -1)
    for _, u in ipairs({ 0.35, 0.7 }) do
        local x, y = shape.top(z, u)
        for _, s in ipairs({ -1, 1 }) do
            body.skin:bar({ s * x, y - 0.01, z }, { s * x, y + 0.018, z }, 0.006, 0.005)
            body.skin:bar({ s * x, y + 0.018, z - 0.012 }, { s * x, y + 0.018, z + 0.008 }, 0.012, 0.007,
                Fitted.Window)
        end
    end
end

local function drawn(rng, rules, label)
    local settings, names = {}, {}
    for name in pairs(rules) do names[#names + 1] = name end
    table.sort(names) -- a fixed order: the draws do not depend on the table's
    for _, name in ipairs(names) do settings[name] = RuleEvaluator.evaluate(rng, rules[name], {}, label) end
    return settings
end

-- `rules`, with `own` over them where there are any.
local function laidOver(rules, own)
    if not own then return rules end
    local all = {}
    for name, rule in pairs(rules) do all[name] = rule end
    for name, rule in pairs(own) do all[name] = rule end
    return all
end

-- The names of `t`, in order.
local function namesOf(t)
    local names = {}
    for name in pairs(t) do names[#names + 1] = name end
    table.sort(names)
    return names
end

-- How large a gun's plinth on a capital ship is, by its mount's role.
local GUN_PADS = { heavy = 0.028, line = 0.023, ["point-defense"] = 0.018 }
-- How far off its keel line a pair stands at least: mount discovery takes no two closer than 0.05 of its radius.
local GUN_APART = 0.03

---Where the `i`th of `n` pairs of a role stands on a hull that says where its guns go (`ShipShape.guns`): spread over
---the role's places, fore to aft.
---@return ShipGunSite|nil
local function siteOf(shape, role, i, n)
    local sites = shape.guns and shape.guns[role]
    if not sites or #sites == 0 then return nil end
    return sites[min(#sites, math.floor((i - 0.5) / n * #sites) + 1)]
end

---Where the mounts `descriptors` ask for stand: each a pair of plinths, where a capital ship has its guns of that
---role, else at its place along the ship (`at`, 0 nose to 1 tail, `xFactor` of the hull's half width out), else on its
---wings, else on its fore back. `large`: how much larger against its hull its plinths are than a battleship's.
local function hardpoints(body, shape, descriptors, large)
    local skin, many, seen = body.skin, {}, {}
    for _, m in ipairs(descriptors or {}) do many[m.mountRole or ""] = (many[m.mountRole or ""] or 0) + 1 end
    for i, m in ipairs(descriptors or {}) do
        local role = m.mountRole or ""
        seen[role] = (seen[role] or 0) + 1
        local site, x, y, z = siteOf(shape, role, seen[role], many[role]), nil, nil, nil
        local n, pad = { 0, 1, 0 }, body.crewed and 0.028 or 0.04
        if site then
            x, y, z, pad = max(site[1], GUN_APART), site[2], site[3], (GUN_PADS[role] or 0.018) * large
            n = HullSkin.unit(site.n)
        elseif not m.at and shape.wing then
            x, y, z = shape.wing[1] * (1 - 0.14 * (i - 1)), shape.wing[2], shape.wing[3]
        else
            z = ((m.at or 0.3) - 0.5) * 2
            x, y = shape.top(z, m.xFactor or 0.5)
        end
        x = max(x, pad * 1.5)
        local rise = pad * 0.55
        for _, s in ipairs({ -1, 1 }) do
            skin:beam(function(t)
                local up = -pad * 0.8 + (rise + pad * 0.8) * t
                return { o = { s * (x + n[1] * up), y + n[2] * up, z }, x = { n[2], -s * n[1], 0 }, y = Z,
                    w = pad * (1.35 - 0.25 * t),
                    h = pad * (1.5 - 0.3 * t) }
            end, 0, 1, Parts.BLOCK, { { row(1, "plain", { tone = body.main }) } }, { k = 1, cap = true, straight = true,
                capTone = Fitted.Dark })
        end
        if not skin.plainOnly then
            HullCommon:socketPair(skin.builder, m, x + n[1] * rise, y + n[2] * rise, z, site and n, pad * 1.1, nil,
                site ~= nil)
        end
    end
end

---The family a ship of `kind` is of by its seed, in a style's `form`: `family` where it is one.
---@param seed integer
---@param kind string
---@param form string|nil
---@param family string|nil
---@return string
function ShipBodies:familyOf(seed, kind, form, family)
    if family and Rules.families[family] then return family end
    local rng = RNG.Create(seed + HullCommon.saltOf(kind, form) + 31337)
    for _ = 1, 3 do rng:getUniform() end
    local weights, likes, values = Rules.kinds[kind].families, Rules.likes[form] or {}, {}
    for _, name in ipairs(namesOf(weights)) do
        values[#values + 1] = { value = name, weight = weights[name] * (likes[name] or 1) }
    end
    return RuleEvaluator.evaluate(rng, { type = Enums.Gen.Rule.Weighted, values = values }, {}, "family")
end

---Builds a ship into `builder`.
---@param builder HullBuilder
---@param seed integer
---@param params table {kind, form, hardpoints}
---@param family string|nil
---@param coarse boolean|nil Its shape only, without its surfaces' detail
---@return string family
function ShipBodies:build(builder, seed, params, family, coarse)
    local kind = Rules.kinds[params.kind]
    local language = Languages[params.form] or Languages.industrial
    family = self:familyOf(seed, params.kind, params.form, family)
    local rng = RNG.Create(seed + HullCommon.saltOf(params.kind, params.form))
    for _ = 1, 3 do rng:getUniform() end
    -- A form's own rules for the family, over everyone's, and the kind's over both.
    local rules = laidOver(Rules.families[family], (Rules.forms[params.form] or {})[family])
    local settings = drawn(rng, laidOver(rules, (kind.shapes or {})[family]), family)
    for name, by in pairs(kind.build or {}) do
        if type(settings[name]) == "number" then settings[name] = settings[name] * by end
    end
    local engines = RuleEvaluator.evaluate(rng, kind.engines, {}, "engines")
    local reactors = kind.reactors and RuleEvaluator.evaluate(rng, kind.reactors, {}, "reactors")
    local rough = max(0, min(1, 1 - language.finish + (rng:getUniform() - 0.5) * 0.3))
    local skin = HullSkin(builder, RNG.Create(seed + 7919), 2 / kind.long, language, rough)
    skin.plainOnly = coarse
    -- (`rng`: for what a family shapes by chance; the skin's own is drawn from only in a full build.)
    local body = { skin = skin, rng = RNG.Create(seed + 104729), d = settings, m = 2 / kind.long,
        main = rough < 0.6 and Fitted.Light or Fitted.Hull,
        crewed = kind.crewed, canopy = kind.canopy, engines = engines,
        reactors = reactors,
        cargo = kind.cargo and drawn(rng, laidOver(kind.cargo, (Rules.forms[params.form] or {}).cargo), "cargo") }
    local shape = FAMILIES[family](body)
    for _, name in ipairs(namesOf(kind.extras)) do
        local laid = rng:getUniform() < kind.extras[name]
        local own = drawn(rng, Rules.extras[name], name)
        if laid then EXTRAS[name](body, shape, own) end
    end
    hardpoints(body, shape, params.hardpoints, kind.guns or 1)
    return family
end

---Whether ships of `kind` are built here.
---@param kind string|nil
---@return boolean
function ShipBodies:builds(kind) return Rules.kinds[kind or ""] ~= nil end

return ShipBodies
