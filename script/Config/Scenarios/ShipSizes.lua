-- Ship Sizes: fly each size of ship, one key apart. Regenerate (B) swaps the player's ship for the next
-- kind where it is, with that kind's hull, flight profile and weapons, so how a fighter and a battleship
-- pick up speed, turn and stop can be compared on the spot. P switches the ship flown between two ways of
-- flying: the game's and the former one (`FlightBeforeDefs`), whichever ship it is; the left and right
-- arrow keys make the turning slower and quicker in steps. The flight starts in
-- front of a station, something to fly at, past and round, and two battleships give the scale: one lies
-- still on the way there, the other passes the start slowly.

local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FlightBefore = require("Shared.Definitions.FlightBeforeDefs")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local Helpers = require("Config.Scenarios.Helpers")

-- One ship kind (`ShipKindDefs`) of each way of flying, lightest first. The first is the ship a game
-- starts with.
local KINDS = { "Fighter", "Hauler", "Frigate", "Freighter", "Battleship" }

-- From the station's hull to where the flight starts: room for the largest ship, and for its way to stop.
local START_GAP_M = 8000

-- The two battleships, metres ahead of the start and to its right: the one lying still, its side along the
-- way to the station, and the one that comes the other way, past the start and on, and then again.
local STILL_AHEAD_M, STILL_RIGHT_M = 4000, -700
local PASSING_AHEAD_M, PASSING_RIGHT_M, PASSING_UNTIL_M = 4500, 1000, -6000
-- The share of its top speed the second one passes at.
local PASSING_SHARE = 0.5
local BATTLESHIP_SEED = 7

-- The steps of the turning's quickness: the turn rates are this many times the profile's, and the times a
-- turn takes to build up and ease out shorter by the same factor.
local QUICKNESS = { 0.6, 0.7, 0.8, 0.9, 1, 1.15, 1.3, 1.5, 1.75, 2 }
local AS_DEFINED = 5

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

---A point `ahead` and `right` metres from where the flight starts.
local function fromStart(start, ahead, right)
    local a, r = ScaleConfig:toGameUnits(ahead, "starSystem"), ScaleConfig:toGameUnits(right, "starSystem")
    return Position(start.at.x + start.ahead.x * a + start.right.x * r, start.at.y + start.ahead.y * a + start.right.y * r,
        start.at.z + start.ahead.z * a + start.right.z * r)
end

---A battleship that lies where it is put, its nose along `nose`.
---@return Entity
local function addBattleship(game, position, nose)
    local config = SpawnerSystem.hullConfigOf(ShipKinds.Battleship, {})
    config.scale = SpawnerSystem.scaleOf(config, BATTLESHIP_SEED)
    config.position, config.rotation = position, Quat.FromLook(nose, Vec3f(0, 1, 0))
    local handle = game.constructManager:createShip({
        seed = BATTLESHIP_SEED, shipType = Enums.ShipType.Fighter, config = config })
    handle.root:add(ConstructComponents.ControlInput())
    game:addSceneConstruct(handle)
    return handle.root
end

---Puts the two battleships beside the player's ship.
local function addBattleships(game)
    local ship = bodyOf(game.playerShip)
    local rot = ship:getRot()
    local ahead = rot:getForward()
    local start = { at = ship:getPos(), ahead = ahead, right = rot:getRight() }
    local data = game.scenarioData
    data.start = start
    data.still = addBattleship(game, fromStart(start, STILL_AHEAD_M, STILL_RIGHT_M), ahead)
    data.passing = addBattleship(game, fromStart(start, PASSING_AHEAD_M, PASSING_RIGHT_M), ahead:scale(-1))
end

---Flies the passing battleship on, and back to where it came from once it is well past.
local function flyPast(data)
    local body, from = bodyOf(data.passing), fromStart(data.start, 0, 0)
    local at, ahead = body:getPos(), data.start.ahead
    local along = (at.x - from.x) * ahead.x + (at.y - from.y) * ahead.y + (at.z - from.z) * ahead.z
    if along < ScaleConfig:toGameUnits(PASSING_UNTIL_M, "starSystem") then
        body:setPos(fromStart(data.start, PASSING_AHEAD_M, PASSING_RIGHT_M))
    end
    data.passing:get(ConstructComponents.ControlInput):setThrustForward(PASSING_SHARE)
end

---A copy of `profile` that turns `factor` times as quickly.
---@param profile FlightProfile
---@param factor number
---@return FlightProfile
local function turningAt(profile, factor)
    local copy = setmetatable({}, getmetatable(profile))
    for field, value in pairs(profile) do copy[field] = value end
    for _, rate in ipairs({ "pilotTurnRate", "pilotRollRate" }) do copy[rate] = copy[rate] * factor end
    for _, time in ipairs({ "turnBuildS", "turnEaseS", "rollBuildS" }) do copy[time] = copy[time] / factor end
    return copy
end

---Gives the player's ship the way of flying picked with P, and the new flight the quickness picked with
---the arrow keys.
local function applyFlight(game)
    local component = game.playerShip:get(ConstructComponents.FlightProfile)
    local id = component:getProfile().id
    local data = game.scenarioData
    local profile = data.former and FlightBefore.of(id) or FlightProfileRegistry:get(id)
    if not data.former and data.quickness ~= AS_DEFINED then profile = turningAt(profile, QUICKNESS[data.quickness]) end
    component:setProfile(profile)
    FlightProfileHelper.applyToRigidBody(profile, bodyOf(game.playerShip))
end

---The overlay's text for the ship flown now: its size and the numbers it flies by.
local function describe(game)
    local index, ship = game.scenarioData.index, game.playerShip
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    game.scenarioData.lines = {
        string.format("Ship Sizes: %s (%d of %d), hull radius %.0f m", KINDS[index], index, #KINDS,
            ScaleConfig:toRealMeters(Helpers.radius(ship), "starSystem")),
        game.scenarioData.former and "Flight: BEFORE (PR 1309)    P: the new flight"
            or "Flight: NEW (trial)    P: the flight before",
        string.format("Top speed %.0f m/s, boost %.0f m/s    response time %.0f s",
            ScaleConfig:toRealMeters(profile.maxSpeed, "starSystem"),
            ScaleConfig:toRealMeters(profile.maxSpeed * (1 + profile.boostGain), "starSystem"), 1 / profile.linearDrag),
        string.format("Turning %s: %.3g deg/s, builds up in %.2g s, eases out in %.2g s    roll %.3g deg/s",
            game.scenarioData.former and "before" or string.format("%.0f%%", 100 * QUICKNESS[game.scenarioData.quickness]),
            profile.pilotTurnRate, profile.turnBuildS, profile.turnEaseS, profile.pilotRollRate),
        "Arrow left / right: turn slower / quicker    B: next ship    T: travel drive    C: camera",
    }
end

---Changes the way the player's ship flies to the other one (P).
local function switchFlight(game)
    game.scenarioData.former = not game.scenarioData.former
    applyFlight(game)
    describe(game)
end

---Makes the player's ship turn `steps` steps quicker (slower below zero), in the new flight.
local function changeQuickness(game, steps)
    local data = game.scenarioData
    data.quickness, data.former = Math.Clamp(data.quickness + steps, 1, #QUICKNESS), false
    applyFlight(game)
    describe(game)
end

return {
    name = "Ship Sizes",
    switchFlight = switchFlight,
    changeQuickness = changeQuickness,
    description = "Fly a fighter, hauler, frigate, freighter and battleship; B swaps to the next, P the way they fly.",

    -- One plain station, nobody else about
    economyDensity = 0,

    setup = function(game)
        game.scenarioData.index, game.scenarioData.quickness = 1, AS_DEFINED
        local station = game.stations[1]
        if station then placeBefore(game, station, game.planets[1]) end
        addBattleships(game)
        describe(game)
    end,

    regenerate = function(game)
        local data = game.scenarioData
        local index = data.index % #KINDS + 1
        local ok, why = game:replacePlayerShipByKind(KINDS[index], game.rng:get31())
        if not ok then
            data.lines[6] = why
            return
        end
        data.index = index
        applyFlight(game)
        -- The orbit camera's zoom range to the hull's size
        game.player:setOrbitTarget(game.playerShip, game:orbitDistances(Helpers.radius(game.playerShip)))
        describe(game)
    end,

    update = function(game)
        local data = game.scenarioData
        if not data.passing then return end
        flyPast(data)
        if Input:isPressed(Button.KeyboardP) then switchFlight(game) end
        if Input:isPressed(Button.KeyboardRight) then changeQuickness(game, 1) end
        if Input:isPressed(Button.KeyboardLeft) then changeQuickness(game, -1) end
    end,

    controls = {
        { keys = "P", action = "Switch between the new flight and the one before" },
        { keys = "Left / Right", action = "Turn slower / quicker" },
        { keys = "B", action = "Next ship (fighter, hauler, frigate, freighter, battleship)" },
    },

    overlayLines = function(game)
        return game.scenarioData.lines
    end,
}
