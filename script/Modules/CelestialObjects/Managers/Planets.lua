local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local Items = require("Shared.Registries.Items")
local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")

--- The planets of a star system: what kind each is, and the deposit it holds.
---
--- Each planet holds one deposit, of an ore picked from its seed out of its
--- type's composition (res/data/ores.toml [composition.planet_<type>]): a
--- gas giant's Helium-3, an iron world's heavy metals, and on the exotic
--- worlds what is found nowhere else (Diamond, Resonant Quartz, Lumen Spore,
--- a dead city's relics). Only a Planetary Lance on a Jormungandr cuts it,
--- from orbit and anchored (Meridian:startLance). It is deep
--- (`Config.game.planets.units`) and grows back slowly.
---@class (exact) Planets
---@field deposits table<Entity, MiningRock>
---@field isPlanet fun(entity: Entity|nil): boolean
---@field typeOf fun(planet: Entity|nil): string|nil
---@field className fun(planet: Entity|nil): string|nil
---@field about fun(planet: Entity|nil): string|nil
---@field isExotic fun(planet: Entity|nil): boolean
---@field radius fun(planet: Entity): number
---@field deposit fun(planet: Entity): MiningRock|nil
---@field update fun(dt: number)
local Planets = {
    ---@type table<Entity, MiningRock> each planet's deposit, made the first time it is asked for
    deposits = setmetatable({}, { __mode = "k" }),
}

--- Whether an entity is a planet.
---@param entity Entity|nil
---@return boolean
function Planets.isPlanet(entity)
    return entity ~= nil and tostring(entity):find("PlanetEntity", 1, true) ~= nil
end

--- A planet's type (Enums.Gen.PlanetTypes), or nil.
---@param planet Entity|nil
---@return string|nil
function Planets.typeOf(planet)
    local cmp = planet and planet:isValid() and planet:get(CoreComponents.Type)
    return cmp and cmp:getSubtype() or nil
end

--- What a planet's kind is called ("Gas giant", "Carbon world"), or nil.
---@param planet Entity|nil
---@return string|nil
function Planets.className(planet)
    local info = PlanetTables.info[Planets.typeOf(planet) or ""]
    return info and info.name or nil
end

--- A line about a planet's kind, or nil.
---@param planet Entity|nil
---@return string|nil
function Planets.about(planet)
    local info = PlanetTables.info[Planets.typeOf(planet) or ""]
    return info and info.about or nil
end

--- Whether a planet is one of the rare exotic kinds.
---@param planet Entity|nil
---@return boolean
function Planets.isExotic(planet)
    return PlanetTables.isExotic(Planets.typeOf(planet))
end

---@param entity Entity
---@return Position|nil
local function posOf(entity)
    if not entity or not entity:isValid() then return nil end
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if body then return body:getPos() end
    local t = entity:get(PhysicsComponents.Transform)
    return t and t:getPos() or nil
end

--- A planet's radius: its body's bounding radius.
---@param planet Entity
---@return number
function Planets.radius(planet)
    local rb = planet and planet:isValid() and planet:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    return body and body:getBoundingRadius() or 0
end

--- A planet's deposit (nil for a planet with no type).
---@param planet Entity
---@return MiningRock|nil
function Planets.deposit(planet)
    local rock = Planets.deposits[planet]
    if rock then return rock end
    local planetType = Planets.typeOf(planet)
    if not planetType then return nil end
    local OreData = require("Shared.Data.OreData")
    local ores = OreData.composition("planet_" .. planetType)
    local total = 0
    for _, e in ipairs(ores) do total = total + e.weight end
    local seedCmp = planet:get(CoreComponents.Seed)
    local rng = RNG.Create((seedCmp and seedCmp:getSeed() or 0) + 2087)
    local pick = rng:getUniformRange(0, total)
    local id = ores[#ores].id
    for _, e in ipairs(ores) do
        pick = pick - e.weight
        if pick <= 0 then
            id = e.id
            break
        end
    end
    local def = Items:getDefinition(id)
    local units = Config.game.planets.units
    rock = {
        position = posOf(planet) or { x = 0, y = 0, z = 0 },
        radius = Planets.radius(planet),
        item = def and def.displayName or "Ore",
        itemId = id,
        field = planet,
        yield = units,
        yieldMax = units,
    }
    -- As it was left, grown back since
    local seed = seedCmp and seedCmp:getSeed() or 0
    require("Modules.NPC.Managers.MiningField").recallDeposit(rock,
        string.format("planet:%d:%s", Meridian and Meridian.currentSystemId or 1, tostring(seed)),
        Config.game.planets.regrowPerSecond)
    Planets.deposits[planet] = rock
    return rock
end

--- Deposits grow back.
---@param dt number
function Planets.update(dt)
    local regrow = Config.game.planets.regrowPerSecond * dt
    for _, rock in pairs(Planets.deposits) do
        if rock.yield < rock.yieldMax then rock.yield = math.min(rock.yieldMax, rock.yield + regrow) end
    end
end

return Planets
