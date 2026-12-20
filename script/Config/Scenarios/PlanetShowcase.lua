-- Planet Showcase: one planet to look at, different per seed: its size, type
-- and colours, one to three moons, and a ring for about a third of them
-- (Rulesets.PlanetShowcase). The camera starts orbiting it; a new seed makes
-- a new one. (Was the PlanetTest state.)

local Rulesets = require("Config.Gen.Rulesets")
local PhysicsComponents = require("Modules.Physics.Components")

return {
    name = "Planet Showcase",
    description = "One planet up close, with moons and sometimes a ring; each seed makes a new one.",
    ruleset = Rulesets.PlanetShowcase,
    stations = false,

    ---@param game Meridian
    setup = function(game)
        local planet = game.planets[1]
        if planet then
            local radius = planet:get(PhysicsComponents.Transform):getScale()
            game:setOrbitFocus(planet, game:orbitDistances(radius))
        end
    end,

    overlayLines = function(_game)
        return {
            "Planet Showcase",
            "C: camera / fly    Right mouse: orbit    Wheel: zoom",
        }
    end,
}
