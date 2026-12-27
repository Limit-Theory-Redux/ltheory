-- Signatures by kind: what sensors can pick up of the things in a star system,
-- from a signature table with an entry per kind of thing. `sign` gives every
-- entity of a kind the table lists, while it has no signature, the one its
-- entry makes; a kind the table doesn't list gets none, and costs nothing.
--
-- The kinds (Enums.SensorSignatureKind), and the entities of each:
--   Star, Planet, Moon  the star system's natural bodies (CelestialComponents
--                       Star, Planet and Moon), in registry order
--   Station, Ship       the spawner's stations and ships
--   BeltRock            the belt rocks spawned near the player's ship
--                       (AsteroidFieldSystem): signed once they are spawned,
--                       and their signature goes with them
--
-- An entry is a signature's arguments (`SensorSignatureArgs`), the same for
-- every entity of its kind, or a function `entry(entity, index, game)` that
-- returns them, or nil for no signature; `index` counts the kind's entities
-- from 1.
--
-- The game's table (`SensorSignatures.game`) lists the natural bodies
-- (BodySignatures); in a normal game the ships and stations near the player's
-- ship get theirs apart (NearbySignatures). A scenario can bring a table of its
-- own (`Scenario.signatures`), and then only what it lists has one.

local Registry            = require("Core.ECS.Registry")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local BodySignatures      = require("Modules.Sensors.BodySignatures")
local SensorComponents    = require("Modules.Sensors.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local SpawnerSystem       = require("Modules.Spawning.Systems.SpawnerSystem")
local Kind                = Enums.SensorSignatureKind

---@alias SensorSignatureMaker fun(entity: Entity, index: integer, game: table): SensorSignatureArgs|nil
---@alias SensorSignatureEntry SensorSignatureArgs|SensorSignatureMaker

--- Kind (Enums.SensorSignatureKind) to entry.
---@alias SensorSignatureTable table<SensorSignatureKind, SensorSignatureEntry>

local SensorSignatures = {}

---@type SensorSignatureTable
SensorSignatures.game = {
    [Kind.Star] = BodySignatures.star,
    [Kind.Planet] = BodySignatures.planet,
    [Kind.Moon] = BodySignatures.moon,
    [Kind.BeltRock] = BodySignatures.beltRock,
}

-- The entities with `component`, in registry order.
local function bodies(component)
    return function()
        local list = {}
        for entity in Registry:view(component) do list[#list + 1] = entity end
        return list
    end
end

-- The entities of a list of records with an `entity` each.
local function entitiesOf(records)
    return function()
        local list = {}
        for _, record in ipairs(records()) do list[#list + 1] = record.entity end
        return list
    end
end

--- Each kind's entities now, in a fixed order.
---@type table<SensorSignatureKind, fun(): Entity[]>
local ENTITIES = {
    [Kind.Star] = bodies(CelestialComponents.Star),
    [Kind.Planet] = bodies(CelestialComponents.Planet),
    [Kind.Moon] = bodies(CelestialComponents.Moon),
    [Kind.Station] = entitiesOf(function() return SpawnerSystem:getStations() end),
    [Kind.Ship] = entitiesOf(function() return SpawnerSystem:getAgents() end),
    [Kind.BeltRock] = entitiesOf(function() return AsteroidFieldSystem:getSpawnedEntities() end),
}

--- Gives every entity of a kind `signatures` lists, while it has no signature,
--- the one its entry makes.
---@param signatures SensorSignatureTable|nil
---@param game table the game state, passed on to the entries
function SensorSignatures.sign(signatures, game)
    if not signatures then return end
    for kind, entry in pairs(signatures) do
        local entities = ENTITIES[kind]
        if not entities then error("SensorSignatures: no kind " .. tostring(kind)) end
        for index, entity in ipairs(entities()) do
            if entity:isValid() and not entity:get(SensorComponents.SensorSignature) then
                local args = entry
                if type(entry) == "function" then args = entry(entity, index, game) end
                if args then entity:add(SensorComponents.SensorSignature(args)) end
            end
        end
    end
end

return SensorSignatures
