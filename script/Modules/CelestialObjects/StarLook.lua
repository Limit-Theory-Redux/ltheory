local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local StarBodies = require("Config.Gen.Rulesets.Shared.StarBodies")
local Blackbody = require("Shared.Rendering.Blackbody")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")

--- A star's look: drawn from its type's look rules (`stars.bodies[type].look`, see
--- `Config/Gen/Rulesets/Shared/StarBodies`) when the star is generated, its colour its black body's at
--- its temperature; written into its materials (`PlanetMaterials.star`) when it is drawn, and its
--- colour into the light it casts (`CelestialLightingSystem`).
--- Design: doc/script/stars.md
local StarLook = {}

-- The look's values, drawn in this order (a seed gives the same look; a key added at the end leaves the
-- values before it as they were).
local KEYS = { "style", "granules", "spots", "activity", "limb", "bands", "halo", "beams", "spin", "tilt",
    "flares", "disc", "prominences", "spikes", "streak", "oblate", "envelope", "crust", "gas", "gasAmount" }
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

---A system's age and its first star's type and temperature, by its ruleset's rules (`starSystems.aspects.age`,
---`stars.aspects.type`, the type's `temperature`), drawn from the system's seed alone: what the galaxy
---knows of a system before it is built (its map's star classes), and what the system is then built with.
---@param cfg Ruleset
---@param seed integer|number the system's (its universe's) seed
---@param context GenerationContext what is known of the system (its region, ...); the age is set in it
---@return { age: number, type: string, temperature: number }
function StarLook.primary(cfg, seed, context)
    local rng = RNG.Create(RNG.Create(seed):get64() + 0x51A7)
    local ageRule = cfg.starSystems and cfg.starSystems.aspects and cfg.starSystems.aspects.age
    local age = ageRule and RuleEvaluator.evaluate(rng, ageRule, context, "starSystems.aspects.age") or 4.6e9
    context:set("systemAge", age)
    local typeRule = cfg.stars and cfg.stars.aspects and cfg.stars.aspects.type
    local starType = typeRule and RuleEvaluator.evaluate(rng, typeRule, context, "stars.aspects.type")
    starType = starType or Enums.Gen.StarTypes.G
    local body = StarLook.body(cfg, starType)
    local label = "stars.bodies." .. tostring(starType) .. ".temperature"
    local kelvin = body.temperature and RuleEvaluator.evaluate(rng, body.temperature, context, label)
    return { age = age, type = starType, temperature = kelvin or SUN_KELVIN }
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
    if look.halo <= 0 then look.halo = 4 end
    look.oblate = math.floor(look.oblate * 100 + 0.5) / 100
    look.color = Blackbody.color(kelvin)
    return look
end

---The look of a system's first star before the system is built: drawn from its type's rules, so its kind, its colour
---and about its spikes and streak, though not its very own.
---@param cfg Ruleset|nil the system's ruleset
---@param primary { age: number, type: string, temperature: number } `StarLook.primary`'s
---@param seed integer the system's seed
---@return StarLookValues
function StarLook.expected(cfg, primary, seed)
    local context = GenerationContext()
    context:set("systemAge", primary.age)
    context:set("starType", primary.type)
    context:set("starTemperature", primary.temperature)
    local rules = StarLook.body(cfg, primary.type).look or {}
    return StarLook.draw(RNG.Create(seed), rules, context, primary.temperature, "stars.expected")
end

return StarLook
