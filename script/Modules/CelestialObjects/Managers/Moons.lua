local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local Items = require("Shared.Registries.Items")

--- The moons of a star system: when one is worth showing, and what it holds.
---
--- A moon is listed (the overview), labelled (in space) and drawn on the
--- system map only near its planet: within `Config.game.moons.showWithin`
--- times its orbit of the planet's centre. From farther out a planet's moons
--- are noise.
---
--- Each moon holds one deposit of a moon mineral found nowhere else: an icy
--- moon Cryonite, Helium-3 or Mournsilver, a rocky one Titanite or Neodymite, picked from
--- the moon's seed (res/data/ores.toml [composition.moon_icy],
--- [composition.moon_rocky]). Only a Lunar Lance on a Bakunawa cuts it, from
--- far off and anchored (Meridian:startLance). It holds `units` untouched and
--- grows back slowly, like a rock (MiningField).
---@class (exact) Moons
---@field deposits table<Entity, MiningRock>
---@field isMoon fun(entity: Entity|nil): boolean
---@field parentOf fun(moon: Entity): Entity|nil
---@field shown fun(moon: Entity, here: Position|{ x: number, y: number, z: number }|nil): boolean
---@field radius fun(moon: Entity): number
---@field isIcy fun(moon: Entity): boolean
---@field mineral fun(moon: Entity): integer, boolean
---@field deposit fun(moon: Entity): MiningRock
---@field update fun(dt: number)
local Moons = {
    ---@type table<Entity, MiningRock> each moon's deposit, made the first time it is asked for
    deposits = setmetatable({}, { __mode = "k" }),
}

--- Whether an entity is a moon.
---@param entity Entity|nil
---@return boolean
function Moons.isMoon(entity)
    return entity ~= nil and tostring(entity):find("MoonEntity", 1, true) ~= nil
end

---@param entity Entity|nil
---@return Position|nil
local function posOf(entity)
    if not entity or not entity:isValid() then return nil end
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if body then return body:getPos() end
    local t = entity:get(PhysicsComponents.Transform)
    return t and t:getPos() or nil
end

--- A moon's planet, or nil.
---@param moon Entity
---@return Entity|nil
function Moons.parentOf(moon)
    local cmp = moon and moon:isValid() and moon:get(CoreComponents.Parent)
    return cmp and cmp:getParent() or nil
end

--- Whether a moon is worth showing from `here`: near enough its planet,
--- within `showWithin` of its orbit. A moon with no planet always is.
---@param moon Entity
---@param here Position|{ x: number, y: number, z: number }|nil {x, y, z}
---@return boolean
function Moons.shown(moon, here)
    if not here then return true end
    local m, p = posOf(moon), posOf(Moons.parentOf(moon))
    if not m or not p then return true end
    local orbit = math.sqrt((m.x - p.x) ^ 2 + (m.y - p.y) ^ 2 + (m.z - p.z) ^ 2)
    local d = math.sqrt((here.x - p.x) ^ 2 + (here.y - p.y) ^ 2 + (here.z - p.z) ^ 2)
    return d <= orbit * Config.game.moons.showWithin
end

--- A moon's radius: its body's bounding radius.
---@param moon Entity
---@return number
function Moons.radius(moon)
    local rb = moon and moon:isValid() and moon:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    return body and body:getBoundingRadius() or 0
end

--- Whether a moon is icy, from its seed.
---@param moon Entity
---@return boolean
function Moons.isIcy(moon)
    local seedCmp = moon:get(CoreComponents.Seed)
    local rng = RNG.Create((seedCmp and seedCmp:getSeed() or 0) + 7717)
    return rng:getUniform() < Config.game.moons.icyChance
end

--- The mineral a moon holds, from its seed alone (so a moon still being
--- made can be coloured by it).
---@param moon Entity
---@return integer itemId
---@return boolean icy
function Moons.mineral(moon)
    local OreData = require("Shared.Data.OreData")
    local icy = Moons.isIcy(moon)
    local ores = OreData.composition(icy and "moon_icy" or "moon_rocky")
    local total = 0
    for _, e in ipairs(ores) do total = total + e.weight end
    local seedCmp = moon:get(CoreComponents.Seed)
    local rng = RNG.Create((seedCmp and seedCmp:getSeed() or 0) + 1913)
    local pick = rng:getUniformRange(0, total)
    for _, e in ipairs(ores) do
        pick = pick - e.weight
        if pick <= 0 then return e.id, icy end
    end
    return ores[#ores].id, icy
end

--- A moon's deposit: the ore it holds and how much is left.
---@param moon Entity
---@return MiningRock
function Moons.deposit(moon)
    local rock = Moons.deposits[moon]
    if rock then return rock end
    local id, icy = Moons.mineral(moon)
    local def = Items:getDefinition(id)
    local units = Config.game.moons.units
    rock = {
        position = posOf(moon) or { x = 0, y = 0, z = 0 },
        radius = Moons.radius(moon),
        item = def and def.displayName or "Ore",
        itemId = id,
        field = moon,
        yield = units,
        yieldMax = units,
        icy = icy,
    }
    -- As it was left, grown back since
    local seedCmp = moon:get(CoreComponents.Seed)
    local seed = seedCmp and seedCmp:getSeed() or 0
    require("Modules.NPC.Managers.MiningField").recallDeposit(rock,
        string.format("moon:%d:%s", Meridian and Meridian.currentSystemId or 1, tostring(seed)),
        Config.game.moons.regrowPerSecond)
    Moons.deposits[moon] = rock
    return rock
end

--- Deposits grow back.
---@param dt number
function Moons.update(dt)
    local regrow = Config.game.moons.regrowPerSecond * dt
    for _, rock in pairs(Moons.deposits) do
        if rock.yield < rock.yieldMax then rock.yield = math.min(rock.yieldMax, rock.yield + regrow) end
    end
end

return Moons
