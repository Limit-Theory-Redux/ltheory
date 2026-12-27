-- Ship Sizes: fly each size of ship, one key apart. Regenerate (B) swaps the player's ship for the next
-- kind where it is, with that kind's hull, flight profile and weapons, so how a fighter and a battleship
-- pick up speed, turn and stop can be compared on the spot. The flight starts in front of a station,
-- something to fly at, past and round.

local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Helpers = require("Config.Scenarios.Helpers")

-- One ship kind (`ShipKindDefs`) of each way of flying, lightest first. The first is the ship a game
-- starts with.
local KINDS = { "Fighter", "Hauler", "Frigate", "Freighter", "Battleship" }

-- From the station's hull to where the flight starts: room for the largest ship, and for its way to stop.
local START_GAP_M = 8000

---@param entity Entity
---@return RigidBody
local function bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---Puts the player's ship in front of `station`, on its side away from `planet`, facing both.
local function placeBefore(game, station, planet)
    local at, from = bodyOf(station):getPos(), planet:get(PhysicsComponents.Transform):getPos()
    local x, y, z = at.x - from.x, at.y - from.y, at.z - from.z
    local len = math.sqrt(x * x + y * y + z * z)
    x, y, z = x / len, y / len, z / len
    local gap = Helpers.radius(station) + ScaleConfig:toGameUnits(START_GAP_M, "starSystem")
    local ship = bodyOf(game.playerShip)
    ship:setPos(Position(at.x + x * gap, at.y + y * gap, at.z + z * gap))
    ship:setRot(Quat.FromLook(Vec3f(-x, -y, -z), Vec3f(0, 1, 0)))
end

---The overlay's text for the ship flown now: its size and the numbers it flies by.
local function describe(game)
    local index, ship = game.scenarioData.index, game.playerShip
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    game.scenarioData.lines = {
        string.format("Ship Sizes: %s (%d of %d), hull radius %.0f m", KINDS[index], index, #KINDS,
            ScaleConfig:toRealMeters(Helpers.radius(ship), "starSystem")),
        string.format("Top speed %.0f m/s    response time %.0f s    full steering %g, roll %g degrees a second",
            ScaleConfig:toRealMeters(profile.maxSpeed, "starSystem"), 1 / profile.linearDrag, profile.pilotTurnRate,
            profile.pilotRollRate),
        "B: next ship    T: travel drive    C: camera",
    }
end

return {
    name = "Ship Sizes",
    description = "Fly a fighter, hauler, frigate, freighter and battleship; B swaps to the next.",

    -- One plain station, nobody else about
    economyDensity = 0,

    setup = function(game)
        game.scenarioData.index = 1
        local station = game.stations[1]
        if station then placeBefore(game, station, game.planets[1]) end
        describe(game)
    end,

    regenerate = function(game)
        local data = game.scenarioData
        local index = data.index % #KINDS + 1
        local ok, why = game:replacePlayerShipByKind(KINDS[index], game.rng:get31())
        if not ok then
            data.lines[4] = why
            return
        end
        data.index = index
        -- The orbit camera's zoom range to the hull's size
        game.player:setOrbitTarget(game.playerShip, game:orbitDistances(Helpers.radius(game.playerShip)))
        describe(game)
    end,

    controls = {
        { keys = "B", action = "Next ship (fighter, hauler, frigate, freighter, battleship)" },
    },

    overlayLines = function(game)
        return game.scenarioData.lines
    end,
}
