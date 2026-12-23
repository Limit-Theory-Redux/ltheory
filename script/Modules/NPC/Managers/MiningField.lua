local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local AsteroidOre = require("Shared.Helpers.AsteroidOre")

--- The rocks of the system's asteroid belts and rings that can be mined: the
--- port of Legacy's Minable and Yield (Elements/Other/Minable.lua,
--- Elements/Economy/Yield.lua). Each rock holds an ore and a yield: units
--- that mining takes one by one and that grow back slowly toward the rock's
--- maximum (Legacy's Yield:update), the maximum set by the rock's size.
---
--- The rocks are picked from the belts' rock data (a sample: belts have
--- thousands), at their positions when the system is built. What a rock is
--- made of is `AsteroidOre`'s answer for that asteroid of that field, which
--- the rocks `AsteroidFieldSystem` spawns near the player carry as their
--- `Item`/`Quantity` components: the same rock holds the same ore whichever
--- way you look at it.
---@param self MiningField
local function initMiningField(self)
    self.rocks = {}
    -- field entity -> asteroid seed -> rock, for AsteroidOre's yield provider
    ---@type table<Entity, table<integer, MiningRock>>
    local rocksByField = {}
    setmetatable(rocksByField, { __mode = "k" })
    self.rocksByField = rocksByField
    -- field entity -> its place in the system's belt list (a rock's key)
    ---@type table<Entity, integer>
    local fieldIndex = {}
    setmetatable(fieldIndex, { __mode = "k" })
    self.fieldIndex = fieldIndex
    ---@type integer|nil the system the rocks are in
    self.systemId = nil
    ---@type integer the `generation` the rocks were built in
    self.generation = -1
end

---@class (exact) MiningField
---@field rocks MiningRock[]
---@field rocksByField table<Entity, table<integer, MiningRock>>
---@field fieldIndex table<Entity, integer>
---@field systemId integer|nil
---@field generation integer
---@field save fun(field: MiningField|nil, now: number): table<string, MiningRockSaved>
---@field restore fun(data: table<string, MiningRockSaved>)
---@field reset fun()
---@field note fun(rock: MiningRock)
---@field recallDeposit fun(rock: MiningRock, key: string, rate: number)
---@overload fun(): MiningField
local MiningField = Class("MiningField", initMiningField)

--- A worked rock of a system the player is not in (or of every system, in a
--- save): what was left of it and when, so it grows back over the game time
--- in between rather than coming back full.
---@class (exact) MiningRockSaved
---@field yield number units left at `at`
---@field max number the rock's untouched maximum
---@field at number the game clock (`simTime`) when it was put away
---@field rate number|nil units it grows back a second: a moon's or planet's deposit (else a belt rock's)

--- "system:field:asteroid seed" -> the rock's state. Shared by every
--- MiningField: it outlives the system that is live.
---@type table<string, MiningRockSaved>
local stowed = {}
--- Bumped by a new game or a load: a field built before it belongs to
--- another game and has nothing to put away.
local generation = 0

---@param systemId integer
---@param fieldIndex integer
---@param rotSeed integer
---@return string
local function rockKey(systemId, fieldIndex, rotSeed)
    return systemId .. ":" .. fieldIndex .. ":" .. rotSeed
end

--- How much a rock left at `yield` at game time `at` holds at `now`.
---@param saved MiningRockSaved
---@param now number
---@return number
local function regrown(saved, now)
    local grown = (saved.rate or Config.game.mining.regrowPerSecond) * math.max(0, now - saved.at)
    return math.min(saved.max, saved.yield + grown)
end

---@alias AsteroidDataRecord BeltAsteroidRecord

---@class (exact) MiningRock
---@field position NpcPoint {x, y, z}
---@field radius number
---@field item string the ore's display name ("Siderite")
---@field itemId integer the ore's item id
---@field field Entity the belt or ring the rock belongs to
---@field yield number units left
---@field yieldMax number
---@field claimed NpcRecord|nil the miner working it
---@field key string|nil "system:field:asteroid seed", what it is saved under
---@field depositKey string|nil a moon's or planet's deposit: what it is saved under
---@field regrowRate number|nil a moon's or planet's deposit: units it grows back a second
---@field icy boolean|nil a moon's deposit: an icy moon's
---@field rift ResourceZone|nil a rift, as a miner rakes it (Rifts.rockOf)

--- Where a belt's rock data is measured from: the parent body when there is
--- one (rings), else the belt itself.
---@param belt Entity
---@return Position|nil
local function beltOrigin(belt)
    local origin = belt
    local parentCmp = belt:get(CoreComponents.Parent)
    if parentCmp then
        local p = parentCmp:getParent()
        if p and p:get(PhysicsComponents.Transform) then origin = p end
    end
    local t = origin:get(PhysicsComponents.Transform)
    return t and t:getPos() or nil
end

--- Put the worked rocks of the live system away at game time `now`: the
--- ones grown back full are forgotten.
---@param now number
function MiningField:stow(now)
    if self.generation ~= generation then return end
    for _, rock in ipairs(self.rocks) do
        local key = rock.key
        if key then
            if rock.yield < rock.yieldMax then
                stowed[key] = { yield = rock.yield, max = rock.yieldMax, at = now }
            else
                stowed[key] = nil
            end
        end
    end
end

--- Everything a save keeps of the worked rocks, the live system's included.
---@param field MiningField|nil the live system's field
---@param now number
---@return table<string, MiningRockSaved>
function MiningField.save(field, now)
    if field then field:stow(now) end
    ---@type table<string, MiningRockSaved>
    local out = {}
    for key, saved in pairs(stowed) do
        -- A rock that has grown back full since is not worth keeping
        if regrown(saved, now) < saved.max then
            out[key] = { yield = saved.yield, max = saved.max, at = saved.at, rate = saved.rate }
        end
    end
    return out
end

---@param data table<string, MiningRockSaved>
function MiningField.restore(data)
    generation = generation + 1
    stowed = {}
    for key, saved in pairs(data) do
        stowed[key] = { yield = saved.yield, max = saved.max, at = saved.at, rate = saved.rate }
    end
end

--- A new game: no rock has been touched.
function MiningField.reset()
    generation = generation + 1
    stowed = {}
end

--- The worked rocks of `systemId` come back as they were left, grown back
--- by the game time since: a stripped belt stays stripped a while, wherever
--- the player went in between.
---@param belts Entity[]
---@param systemId integer
---@param now number
function MiningField:unstow(belts, systemId, now)
    local prefix = systemId .. ":"
    ---@type table<integer, table<integer, BeltAsteroidRecord>>
    local dataByIndex = {}
    for key, saved in pairs(stowed) do
        if key:sub(1, #prefix) == prefix then
            local fieldIndex, rotSeed = key:match("^%d+:(%d+):(%d+)$")
            local idxNum = tonumber(fieldIndex)
            local idx = idxNum and math.floor(idxNum) or nil
            local belt = idx and belts[idx] or nil
            local left = regrown(saved, now)
            stowed[key] = nil
            if belt and idx and left < saved.max then
                local seedRaw = tonumber(rotSeed)
                local seedNum = seedRaw and math.floor(seedRaw) or nil
                local rock = seedNum and self.rocksByField[belt] and self.rocksByField[belt][seedNum]
                if not rock and seedNum then
                    -- A rock off the miners' sample: the player was mining it
                    local bySeed = dataByIndex[idx]
                    if not bySeed then
                        bySeed = {}
                        local beltCmp = belt:get(CelestialComponents.AsteroidBelt)
                        for _, a in ipairs(beltCmp and beltCmp:getAsteroidData() or {}) do
                            local rs = a.rotSeed
                            if rs then bySeed[rs] = a end
                        end
                        dataByIndex[idx] = bySeed
                    end
                    local a = bySeed[seedNum]
                    local origin = a and beltOrigin(belt)
                    if a and origin then
                        rock = self:trackAsteroid(belt, a,
                            { x = origin.x + a.px, y = origin.y + a.py, z = origin.z + a.pz })
                    end
                end
                if rock then rock.yield = math.min(rock.yieldMax, left) end
            end
        end
    end
end

--- Pick the mineable rocks from the belts, and put back what was taken
--- from them before.
---@param belts Entity[] AsteroidBelt entities (belts and the belt bands of rings)
---@param seed GameSeed
---@param systemId integer the system the belts are in
---@param now number the game clock (`simTime`)
function MiningField:build(belts, seed, systemId, now)
    local cfg = Config.game.mining
    local rng = RNG.Create(seed)
    -- The system being left keeps what was taken from it
    if self.systemId then self:stow(now) end
    self.systemId = systemId
    self.generation = generation
    self.rocks = {}
    ---@type table<Entity, table<integer, MiningRock>>
    local rocksByField = {}
    setmetatable(rocksByField, { __mode = "k" })
    self.rocksByField = rocksByField
    ---@type table<Entity, integer>
    local fieldIndex = {}
    setmetatable(fieldIndex, { __mode = "k" })
    self.fieldIndex = fieldIndex
    for i, belt in ipairs(belts) do self.fieldIndex[belt] = i end
    local fallbackFields = 0
    -- The rocks of the system that just went are nobody's answer any more:
    -- the ones below are to be built from their untouched maximum
    AsteroidOre.setYieldProvider(nil)

    for _, belt in ipairs(belts) do
        local beltCmp = belt:get(CelestialComponents.AsteroidBelt)
        local data = beltCmp and beltCmp:getAsteroidData() or {}
        local origin = beltOrigin(belt)
        local _, fromComposition = AsteroidOre.forField(belt)
        if not fromComposition then fallbackFields = fallbackFields + 1 end
        if origin and #data > 0 then
            ---@type table<integer, MiningRock>
            local bySeed = {}
            self.rocksByField[belt] = bySeed
            for _ = 1, math.min(cfg.rocksPerBelt, #data) do
                local a = data[rng:getInt(1, #data)]
                local rotSeed = a.rotSeed
                -- The same asteroid can come up twice: one rock each, or the
                -- two would hold the same ore with two separate yields
                if rotSeed and not bySeed[rotSeed] then
                    -- The ore and the size are the asteroid's own, so the
                    -- entity AsteroidFieldSystem spawns for this rock, and a
                    -- scanner reading it, say the same
                    local ore, units = AsteroidOre.forAsteroid(belt, a)
                    local rock = {
                        position = { x = origin.x + a.px, y = origin.y + a.py, z = origin.z + a.pz },
                        radius = a.scale,
                        item = ore.displayName,
                        itemId = ore.id,
                        field = belt,
                        yield = units,
                        yieldMax = units,
                        key = rockKey(systemId, self.fieldIndex[belt], rotSeed),
                    }
                    table.insert(self.rocks, rock)
                    bySeed[rotSeed] = rock
                end
            end
        end
    end
    if fallbackFields > 0 then
        Log.Debug("Mining: %d of %d fields had no composition, used the ores.toml fallback",
            fallbackFields, #belts)
    end
    self:unstow(belts, systemId, now)
    Log.Info("Mining: %d mineable rocks", #self.rocks)

    -- A rock the miners have been stripping should say what is left of it,
    -- wherever it is asked (the entity AsteroidFieldSystem spawns for it, a
    -- scanner reading that entity), so this field is now the live answer.
    AsteroidOre.setYieldProvider(function(field, asteroid)
        local rock = self:rockFor(field, asteroid)
        return rock and rock.yield or nil
    end)
end

--- The tracked rock of one asteroid of one field, or nil: the sample is small
--- (`rocksPerBelt`), so most asteroids have none.
---@param field Entity a belt or ring
---@param asteroid BeltAsteroidRecord|AsteroidDataRecord a record of the field's asteroid data
---@return MiningRock|nil
function MiningField:rockFor(field, asteroid)
    local bySeed = self.rocksByField[field]
    return bySeed and asteroid and bySeed[asteroid.rotSeed] or nil
end

--- The rock of one asteroid, tracked from now on if it was not already: what
--- the player mines. The NPC miners work a sample of each field, but a player
--- can fly up to any rock, and once its yield is being taken from it, it has
--- to be remembered like the others.
---@param field Entity a belt or ring
---@param asteroid BeltAsteroidRecord a record of the field's asteroid data
---@param position NpcPoint|nil {x, y, z} in the world, for findRock
---@return MiningRock
function MiningField:trackAsteroid(field, asteroid, position)
    local rock = self:rockFor(field, asteroid)
    if rock then return rock end
    local ore, units = AsteroidOre.forAsteroid(field, asteroid)
    rock = {
        position = position or { x = 0, y = 0, z = 0 },
        radius = asteroid.scale,
        item = ore.displayName,
        itemId = ore.id,
        field = field,
        yield = units,
        yieldMax = AsteroidOre.units(asteroid),
        key = self.systemId and self.fieldIndex[field]
            and rockKey(self.systemId, self.fieldIndex[field], asteroid.rotSeed) or nil,
    }
    table.insert(self.rocks, rock)
    local bySeed = self.rocksByField[field]
    if not bySeed then
        bySeed = {}
        self.rocksByField[field] = bySeed
    end
    local rotSeed = asteroid.rotSeed
    if rotSeed then bySeed[rotSeed] = rock end
    return rock
end

--- The ores the field's rocks hold.
---@return table<integer, boolean>
function MiningField:ores()
    ---@type table<integer, boolean>
    local out = {}
    for _, rock in ipairs(self.rocks) do
        if rock.itemId then out[rock.itemId] = true end
    end
    return out
end

--- Take one unit from a rock (Legacy decreaseYield); false when it is spent.
---@param rock MiningRock
---@return boolean
function MiningField:take(rock)
    if rock.rift then return require("Modules.Exploration.Managers.Rifts").takeFrom(rock) end
    if rock.yield < 1 then return false end
    rock.yield = rock.yield - 1
    MiningField.note(rock)
    return true
end

--- The game clock (`simTime`).
---@return number
local function clock()
    return Meridian and Meridian.simTime or 0
end

--- A moon's or planet's deposit whose yield changed: kept as it is now, so
--- leaving the system (or saving) needs nothing more. It grows back at its
--- own rate in the meantime, here or not, as a belt rock does.
---@param rock MiningRock
function MiningField.note(rock)
    local key = rock.depositKey
    if not key then return end
    if rock.yield < rock.yieldMax then
        stowed[key] = { yield = rock.yield, max = rock.yieldMax, at = clock(), rate = rock.regrowRate }
    else
        stowed[key] = nil
    end
end

--- A moon's or planet's deposit, just made: as it was left, grown back by
--- the game time since.
---@param rock MiningRock
---@param key string
---@param rate number units it grows back a second
function MiningField.recallDeposit(rock, key, rate)
    rock.depositKey, rock.regrowRate = key, rate
    local saved = stowed[key]
    if not saved then return end
    local left = regrown(saved, clock())
    if left >= saved.max then
        stowed[key] = nil
    else
        rock.yield = math.min(rock.yieldMax, left)
    end
end

--- Yields grow back (Legacy Yield:update).
---@param dt number
function MiningField:update(dt)
    local regrow = Config.game.mining.regrowPerSecond * dt
    for _, rock in ipairs(self.rocks) do
        if rock.yield < rock.yieldMax then
            rock.yield = math.min(rock.yieldMax, rock.yield + regrow)
        end
    end
end

--- The best unclaimed rock with at least one unit from `pos`. When
--- `preferredOres` (`itemId -> weight >= 1`) is provided, rocks holding
--- higher-demand ores win over slightly closer low-demand rocks.
--- With `only`, just rocks of those ores.
---@param pos NpcPoint|Position {x, y, z}
---@param preferredOres table<integer, number>|nil
---@param only table<integer, boolean>|nil
---@return MiningRock|nil
function MiningField:findRock(pos, preferredOres, only)
    ---@type MiningRock|nil, number
    local best, bestScore = nil, math.huge
    for _, rock in ipairs(self.rocks) do
        if rock.yield >= 1 and not (rock.claimed and not rock.claimed.removed and not rock.claimed.dead)
            and (not only or only[rock.itemId]) then
            local dx, dy, dz = rock.position.x - pos.x, rock.position.y - pos.y, rock.position.z - pos.z
            local d2 = dx * dx + dy * dy + dz * dz
            local w = (preferredOres and rock.itemId and preferredOres[rock.itemId]) or 1.0
            local score = d2 / (w * w)
            if score < bestScore then best, bestScore = rock, score end
        end
    end
    return best
end

return MiningField
