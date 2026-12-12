-- The Sun's body, as a G star's (`StarBodies`): its temperature, radius and mass fixed at the Sun's (a
-- luminosity of 1), its look a G star's. A ruleset that wants a Sun sets
-- `stars.bodies = { [Enums.Gen.StarTypes.G] = SunBody }`.
local StarBodies = require("Config.Gen.Rulesets.Shared.StarBodies")

local function fixed(value) return { type = Enums.Gen.Rule.Fixed, value = value } end

return {
    temperature = fixed(5772),
    radius = fixed(1.0),
    mass = fixed(1.0),
    look = StarBodies[Enums.Gen.StarTypes.G].look,
}
