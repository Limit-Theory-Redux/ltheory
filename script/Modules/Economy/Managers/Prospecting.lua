local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local Economy = require("Modules.Economy.Components")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local Items = require("Shared.Registries.Items")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Design: doc/script/economy.md (Finding rocks)

---The rules by which a ship finds ore, the same for the player and a captain (`Config.game.mining.prospect`).
---They take what either can do with a ship: send a pulse from where it is, and hold its nose on a rock.
--- - A pulse (`pulse`) hears the rocks with ore within `rangeM`: of each its likely ore, right in
---   `sureOre` of them, and how strong its signal is. The same rock answers the same way each time.
--- - A close scan (`scan`) reads a rock the ship points at from within `scan.rangeM` of its surface,
---   once it has for `scan.holdS`: its ore, units and veins. Held on after that, it keeps the reading
---   up to date.
---What they learn goes to a knower's `RockKnowledge`.
---@class Prospecting
local Prospecting = {}

local Level = RockKnowledge.Level

local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody() or nil
end

---The ore a rock holds; nil for a rock without any.
---@param rock Entity
---@return integer|nil itemId, integer units
local function oreOf(rock)
    local quantity = rock:get(Economy.Yield) and rock:get(Economy.Quantity)
    local units = quantity and quantity:getQuantity() or 0
    local itemId = units > 0 and rock:get(Economy.Item):getItem()
    if not itemId or itemId == 0 then return nil, 0 end
    return itemId, units
end

---How strong a rock's signal is: a bar, and one more for each of `bars` its units reach.
---@param units integer
---@return integer bars 1..3
local function barsOf(units)
    local bars = 1
    for _, from in ipairs(Config.game.mining.prospect.bars) do
        if units >= from then bars = bars + 1 end
    end
    return bars
end

local ores
---The ores rocks hold, by id, in a fixed order.
---@return integer[]
function Prospecting.ores()
    if ores then return ores end
    ores = {}
    for name in pairs(Config.gen.asteroids.ore.looks) do
        for id = 1, Items:getItemCount() do
            if Items:getDefinition(id).name == name then ores[#ores + 1] = id end
        end
    end
    table.sort(ores)
    return ores
end

---The ore a pulse takes a rock for: its own in `sureOre` of the rocks, else another. By the rock's key
---alone, so that pulsing again doesn't tell more.
---@param key string
---@param itemId integer Its ore
---@return integer itemId
function Prospecting.likelyOre(key, itemId)
    local rng = RNG.FromStr(key)
    if rng:getUniform() < Config.game.mining.prospect.sureOre then return itemId end
    local others = {}
    for _, id in ipairs(Prospecting.ores()) do
        if id ~= itemId then others[#others + 1] = id end
    end
    return others[1 + rng:get31() % #others] or itemId
end

---What a close scan of a rock reads now; nil when it holds no ore.
---@param rock Entity
---@return RockRecord|nil
function Prospecting.reading(rock)
    local itemId, units = oreOf(rock)
    local rb = itemId and bodyOf(rock)
    if not rb then return nil end
    return { level = Level.Scanned, itemId = itemId, bars = barsOf(units), units = units,
        veins = #rock:get(Economy.Yield):getSpots(), at = now(),
        radiusM = ScaleConfig:toRealMeters(rb:getBoundingRadius(), "starSystem") }
end

---What a pulse hears of a rock; nil when it holds no ore.
---@param rock Entity
---@param key string
---@return RockRecord|nil
function Prospecting.signal(rock, key)
    local reading = Prospecting.reading(rock)
    if not reading then return nil end
    reading.level, reading.units, reading.veins = Level.Signal, nil, nil
    reading.itemId = Prospecting.likelyOre(key, reading.itemId)
    return reading
end

---Gives each faction with a station in the live system what it knows of the ore fields from living there:
---a scan of the rocks nearest its stations, as many as it keeps. One that knows rocks already (a loaded
---game's) is left as it is. A belt's or ring's rocks are for its miners to find.
function Prospecting.startFactions()
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local homes, order = {}, {}
    for _, station in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        local faction = Registry:hasEntity(station.entity) and FactionManager:factionOf(station.entity)
        local rb = faction and bodyOf(station.entity)
        if rb and next(RockKnowledge:all(faction.id)) == nil then
            if not homes[faction.id] then
                homes[faction.id] = {}
                order[#order + 1] = faction.id
            end
            table.insert(homes[faction.id], rb:getPos())
        end
    end
    if #order == 0 then return end

    local rocks = {}
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local rb = not rock:get(CelestialComponents.FieldRock) and oreOf(rock) and bodyOf(rock)
        if rb then rocks[#rocks + 1] = { key = RockKnowledge.keyOf(rock), rock = rock, pos = rb:getPos() } end
    end
    for _, faction in ipairs(order) do
        for _, entry in ipairs(rocks) do
            entry.distance = math.huge
            for _, home in ipairs(homes[faction]) do
                entry.distance = math.min(entry.distance, home:distance(entry.pos))
            end
        end
        table.sort(rocks, function(a, b)
            if a.distance ~= b.distance then return a.distance < b.distance end
            return a.key < b.key
        end)
        for i = 1, math.min(#rocks, Config.game.mining.prospect.factionRocks) do
            RockKnowledge:learn(faction, rocks[i].key, Prospecting.reading(rocks[i].rock))
        end
    end
end

---@class ProspectFind
---@field rock Entity
---@field key string
---@field distance number Game units from where the pulse went out to its surface, at the time

---Hears the rocks with ore within `rangeM` of a place, and has `knower` learn of them.
---@param from Position
---@param knower RockKnower
---@return ProspectFind[] finds The nearest first
function Prospecting.pulse(from, knower)
    local reach = ScaleConfig:toGameUnits(Config.game.mining.prospect.rangeM, "starSystem")
    local finds = {}
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local rb = oreOf(rock) and bodyOf(rock)
        local d = rb and from:distance(rb:getPos()) - rb:getBoundingRadius()
        if d and d <= reach then
            local key = RockKnowledge.keyOf(rock)
            RockKnowledge:learn(knower, key, Prospecting.signal(rock, key))
            finds[#finds + 1] = { rock = rock, key = key, distance = math.max(0, d) }
        end
    end
    table.sort(finds, function(a, b)
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.key < b.key
    end)
    return finds
end

---The rock with ore nearest a ship within a cone round its nose and a distance of the rock's surface.
---@param ship Entity
---@param reach number Game units
---@param coneCos number The cone's half angle's cosine
---@return Entity|nil
function Prospecting.rockAhead(ship, reach, coneCos)
    local rb = bodyOf(ship)
    if not rb then return nil end
    local p, fwd = rb:getPos(), rb:getRot():getForward()
    local best, bestGap
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local rockRb = oreOf(rock) and bodyOf(rock)
        if rockRb then
            local c = rockRb:getPos()
            local dx, dy, dz = c.x - p.x, c.y - p.y, c.z - p.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            local gap = d - rockRb:getBoundingRadius()
            if gap <= reach and d > 0 and (dx * fwd.x + dy * fwd.y + dz * fwd.z) / d >= coneCos
                and (not bestGap or gap < bestGap) then
                best, bestGap = rock, gap
            end
        end
    end
    return best
end

---A ship's close scan, kept by who flies it from one step to the next.
---@class RockScan
---@field rock Entity|nil The rock it is on
---@field key string|nil
---@field held number Seconds it has been on it
---@field lookIn number Seconds until it looks for the rock ahead again
---@field done boolean The rock has been read

---@return RockScan
function Prospecting.newScan()
    return { held = 0, lookIn = 0, done = false }
end

---Steps a ship's close scan: the rock ahead within reach is read once the ship's nose has been on it for
---`holdS`, and its reading kept up to date while it stays there.
---@param scan RockScan
---@param ship Entity
---@param knower RockKnower
---@param dt number Simulated seconds
---@return boolean read A rock was read that the knower hadn't scanned before
function Prospecting.scan(scan, ship, knower, dt)
    local cfg = Config.game.mining.prospect.scan
    scan.held, scan.lookIn = scan.held + dt, scan.lookIn - dt
    if scan.lookIn > 0 then return false end
    scan.lookIn = cfg.lookS
    local rock = Prospecting.rockAhead(ship, ScaleConfig:toGameUnits(cfg.rangeM, "starSystem"),
        math.cos(math.rad(cfg.coneDeg)))
    local key = rock and RockKnowledge.keyOf(rock) or nil
    if key ~= scan.key then
        scan.rock, scan.key, scan.held = rock, key, 0
        -- One scanned before is read again at once.
        scan.done = key ~= nil and RockKnowledge:levelOf(knower, key) >= Level.Scanned
    end
    if not rock or not (scan.done or scan.held >= cfg.holdS) then return false end
    scan.done = true
    return RockKnowledge:learn(knower, key, Prospecting.reading(rock))
end

---How far a ship's close scan has come, 0..1; nil with no rock ahead, or once it has been read.
---@param scan RockScan
---@return number|nil
function Prospecting.scanProgress(scan)
    if not scan.key or scan.done then return nil end
    return math.min(1, scan.held / Config.game.mining.prospect.scan.holdS)
end

return Prospecting
