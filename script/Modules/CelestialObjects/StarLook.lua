local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local StarBodies = require("Config.Gen.Rulesets.Shared.StarBodies")
local Blackbody = require("Shared.Rendering.Blackbody")

--- A star's look: drawn from its type's look rules (`stars.bodies[type].look`, see
--- `Config/Gen/Rulesets/Shared/StarBodies`) when the star is generated, its colour its black body's at
--- its temperature; written into its materials (`PlanetMaterials.star`) when it is drawn, and its
--- colour into the light it casts (`CelestialLightingSystem`).
--- Design: doc/script/stars.md
local StarLook = {}

-- The look's values, drawn in this order (a seed gives the same look).
local KEYS = { "style", "granules", "spots", "activity", "limb", "bands" }
StarLook.KEYS = KEYS

local SUN_KELVIN = 5772

---The body rules of a star type: the ruleset's `stars.bodies`, else the shared ones
---(`Config/Gen/Rulesets/Shared/StarBodies`); a type neither knows is drawn as a G star.
---@param cfg Ruleset|nil
---@param starType string
---@return table
function StarLook.body(cfg, starType)
    local bodies = cfg and cfg.stars and cfg.stars.bodies or StarBodies
    return bodies[starType] or StarBodies[starType] or StarBodies[Enums.Gen.StarTypes.G]
end

---A star's luminosity (the Sun's 1) from its radius (solar radii) and temperature (K): R^2 T^4.
---@param radius number
---@param kelvin number
---@return number
function StarLook.luminosity(radius, kelvin)
    return radius * radius * (kelvin / SUN_KELVIN) ^ 4
end

---Draws a look from `rules` (a type's `look` table of rules) with `rng`, in `context`, for a star at
---`kelvin`.
---@param rng RNG
---@param rules table<string, Rule>
---@param context GenerationContext
---@param kelvin number
---@param label string|nil the rules' name in messages, e.g. "stars.bodies.G.look"
---@return StarLookValues
function StarLook.draw(rng, rules, context, kelvin, label)
    ---@class StarLookValues
    ---@field color Vec3f its black body's colour, linear, brightest channel 1
    local look = { seed = rng:getUniform(), temperature = kelvin }
    for _, key in ipairs(KEYS) do
        local rule = rules[key]
        local v = rule and RuleEvaluator.evaluate(rng, rule, context, (label or "look") .. "." .. key)
        look[key] = tonumber(v) or 0
    end
    look.color = Blackbody.color(kelvin)
    return look
end

return StarLook
