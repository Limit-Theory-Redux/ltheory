-- What an asteroid base is built of (doc/script/asteroid-bases.md), on the modelled surface its faction's stations and
-- ships have (`HullSkin`): the works that fill the cut in its rock (`Bases/CutWorks`) and the way in at their floor
-- (`Bases/Entrances`). Sizes are in kit units; what each is shaped by is drawn from `Rulesets.Bases.Modules`.

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")
local Languages = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Entrances = require("Shared.Generation.Hulls.Bases.Entrances")
local CutWorks = require("Shared.Generation.Hulls.Bases.CutWorks")
local Fitted = HullBuilder.Fitted

-- Within how much of a kit unit vertices are one: a base's works are up to 40 of them across.
local WELD = 5e-4
-- How much larger than a station's a base's surface detail is: it has a dozen works on it, each a hull of its own.
local DETAIL = 1.35
-- The steps round a curve in its shape alone, and their share of the whole one's (`HullSkin.farSteps`): it
-- is a few pixels wide when only that is drawn.
local FAR_STEPS, FAR_SHARE = 12, 0.4

---@class BaseModules
---@overload fun(self: BaseModules): BaseModules class internal
---@overload fun(): BaseModules class external
local BaseModules = Class("BaseModules", function() end)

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

---Builds the entrance of the look's kind (`Bases/Entrances`) for the way through `spec` into `builder`.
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

---Builds the works that fill a base's cut (`Bases/CutWorks`) for `spec` into `builder`, about the cut's floor.
---@param builder HullBuilder
---@param rng RNG
---@param form string
---@param look table {lamp, rough, grime}
---@param unitM number
---@param spec CutSpec
---@param coarse boolean|nil
---@return table[] slots Its weapon sockets {at, normal, radius}
function BaseModules:works(builder, rng, form, look, unitM, spec, coarse)
    local rules = self:rules()
    local body = self:body(builder, rng, form, look, unitM, coarse)
    body.move = RuleEvaluator.evaluateAll(body.rng, rules.movers)
    local own = rules.worksOf[form]
    CutWorks.build(body, spec, function() return RuleEvaluator.evaluateAll(body.rng, rules.works, own) end)
    return body.slots
end

---A fresh builder in the style's `form`: its sockets' pads in that form.
---@param form string
---@return HullBuilder
function BaseModules:builder(form)
    local builder = HullBuilder()
    builder.mountForm = form
    return builder
end

return BaseModules()
