-- The modules an asteroid base places on its rock (doc/script/asteroid-bases.md), each built alone, z up from the
-- ground, on the modelled surface its faction's stations and ships have (`HullSkin`): those of a base that works in the
-- open (`Bases/Works`) and those of one that hides (`Bases/Hideout`). Sizes are in kit units; what a kind is shaped by
-- is drawn from `Rulesets.Bases.Modules`. Each says how deep it is sunk into the ground (`sink`) and where its weapon
-- sockets go (`slots`); a pier marks its berth as a port.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local BaseParts = require("Shared.Generation.Hulls.Bases.BaseParts")
local Works = require("Shared.Generation.Hulls.Bases.Works")
local Hideout = require("Shared.Generation.Hulls.Bases.Hideout")
local Entrances = require("Shared.Generation.Hulls.Bases.Entrances")
local Fitted = HullBuilder.Fitted

-- Within how much of a kit unit vertices are one: a module or an entrance is up to 32 of them across.
local WELD = 5e-4
-- How much larger than a station's a base's surface detail is: it has a dozen modules on it, each a hull of its own.
local DETAIL = 1.35
-- The steps round a module's curves in its shape alone, and their share of the whole one's (`HullSkin.farSteps`): it
-- is a few pixels wide when only that is drawn.
local FAR_STEPS, FAR_SHARE = 12, 0.4

---@class BaseModuleInfo
---@field slots table[] Weapon sockets: each {at = {x, y, z}, normal = {x, y, z}, radius}
---@field sink number|nil How far from its lowest point the ground is: what is under it is buried

---@class BaseModules
---@field KINDS string[] Every module kind
---@overload fun(self: BaseModules): BaseModules class internal
---@overload fun(): BaseModules class external
local BaseModules = Class("BaseModules", function() end)

local builders = {}
for _, set in ipairs({ Works, Hideout }) do
    for kind, build in pairs(set) do builders[kind] = build end
end

BaseModules.KINDS = { "hab", "tower", "tanks", "smelter", "reactor", "antenna", "battery", "pier", "bunker",
    "antennas", "scrap", "hullChunk", "plating", "camo", "containers", "conveyor", "pipes", "hopper", "floodMast" }

---The form's language on a base of `look`: as many of its windows lit as it is clean.
local function languageOf(form, look)
    local language = Languages[form] or Languages.industrial
    local grime = look.grime or 0
    if grime <= 0 then return language end
    local own, rows = {}, {}
    for k, v in pairs(language) do own[k] = v end
    for k, v in pairs(language.rows or {}) do rows[k] = v end
    local windows = {}
    for k, v in pairs(rows.windows or {}) do windows[k] = v end
    windows.lit = (windows.lit or 0.6) * (1 - grime)
    rows.windows, own.rows = windows, rows
    return own
end

---What a base's parts are built with (`BaseBody`), in `builder`, in the style's `form` and the base's `look`.
---@param builder HullBuilder
---@param rng RNG
---@param form string
---@param look table|nil {lamp, rough, grime}
---@param unitM number How many metres a kit unit is
---@param coarse boolean|nil Its shape only, without its surfaces' detail
---@return BaseBody
function BaseModules:body(builder, rng, form, look, unitM, coarse)
    look = look or {}
    local language = languageOf(form, look)
    local rough = math.max(1 - language.finish, look.rough or 0)
    local skin = HullSkin(builder, RNG.Create(rng:get31()), DETAIL / unitM, language, rough)
    skin.thin = 1 / unitM
    skin.weld, skin.plainOnly = WELD, coarse
    skin.farSteps, skin.farShare = FAR_STEPS, FAR_SHARE
    return { skin = skin, m = skin.m, form = form, rng = RNG.Create(rng:get31()), rough = look.rough or 0,
        lamp = look.lamp or HullBuilder.Light.Steady, main = rough < 0.6 and Fitted.Light or Fitted.Hull, docks = {},
        bays = {}, mouth = { 1, 1, 1 }, slots = {}, d = {} }
end

---The rules of what bases are built of.
function BaseModules:rules() return require("Config.Gen.Rulesets").Bases.Modules end

---Builds a module of `kind` into `builder` (empty, its own) from `rng`, in the style's `form`, in the
---base's `look` ({lamp, rough, grime}: its lamps' `HullBuilder.Light` pattern, how rough and grimed it is 0..1).
---@param kind string One of `KINDS`
---@param builder HullBuilder
---@param rng RNG
---@param form string A form (`HullLanguages`)
---@param look table|nil
---@param unitM number How many metres a kit unit is
---@param coarse boolean|nil Its shape only (the same from the same `rng`)
---@return BaseModuleInfo|nil info Nil for a kind there is none of
function BaseModules:build(kind, builder, rng, form, look, unitM, coarse)
    local build = builders[kind]
    if not build then return nil end
    local rules = self:rules()
    local body = self:body(builder, rng, form, look, unitM, coarse)
    body.d = RuleEvaluator.evaluateAll(body.rng, rules.modules[kind], (rules.modulesOf[form] or {})[kind])
    body.move = RuleEvaluator.evaluateAll(body.rng, rules.movers)
    local info = build(body) or {}
    info.slots = body.slots
    return info
end

---Founds a module built in `builder`: a stepped foot of half width `r` from `z0`, in the rock, to `z1` under it, claws
---round it; and a leg down to the ground at each of `legs` ({from, to}).
---@param builder HullBuilder
---@param rng RNG
---@param form string
---@param look table|nil
---@param unitM number
---@param z0 number
---@param z1 number
---@param r number
---@param legs table[]
---@param coarse boolean|nil
function BaseModules:stand(builder, rng, form, look, unitM, z0, z1, r, legs, coarse)
    local body = self:body(builder, rng, form, look, unitM, coarse)
    BaseParts.foundation(body, z0, z1, r, r > 0.8 and 6 or 4)
    for _, leg in ipairs(legs) do BaseParts.leg(body, leg[1], leg[2], 0.13) end
end

---Builds the entrance of the look's kind (`Bases/Entrances`) for the throat `spec` into `builder`.
---@param builder HullBuilder
---@param rng RNG
---@param form string
---@param look table {entrance, lamp, rough, grime}
---@param unitM number
---@param spec EntranceSpec
---@param coarse boolean|nil
function BaseModules:entrance(builder, rng, form, look, unitM, spec, coarse)
    local rules = self:rules()
    local body = self:body(builder, rng, form, look, unitM, coarse)
    body.d = RuleEvaluator.evaluateAll(body.rng, rules.entrance, rules.entranceOf[form])
    body.move = RuleEvaluator.evaluateAll(body.rng, rules.movers)
    local kind = rules.entrances[look.entrance] and look.entrance or "blastDoor"
    Entrances.build(body, kind, spec, RuleEvaluator.evaluateAll(body.rng, rules.entrances[kind]))
end

---A fresh builder for a module in the style's `form`: its sockets' pads in that form.
---@param form string
---@return HullBuilder
function BaseModules:builder(form)
    local builder = HullBuilder()
    builder.mountForm = form
    return builder
end

return BaseModules()
