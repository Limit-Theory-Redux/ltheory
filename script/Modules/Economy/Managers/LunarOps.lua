local Items = require("Shared.Registries.Items")

--- Moon mining in the economy: which moon mineral a system's moons give a
--- standing operation, and which systems run one.
---
--- A realm big enough (`Config.game.moons.ops.minRealmSystems`) keeps one
--- moon mining operation in its capital: a Bakunawa anchored off a moon there
--- (spawned live by Meridian:spawnLunarOperation), the most valuable
--- mineral of the system's moons (`richest`) brought in at
--- `unitsPerHour` onto the capital trade hub's shelves (`supply`, off-screen
--- in GalaxyEconomy, live in Meridian:updateLunarOperation), and that hub
--- runs the refinery lines that take it (ProductionSystem:assign). The
--- player's Lunar Extraction Crews (PlayerForces, kind "lunar") cut the
--- mineral of their home system's moons that pays best at home.
---
--- What a system's moons hold is known once it has been visited
--- (`record`, kept in its GalaxyEconomy state and saved with it); before
--- that a standing operation guesses (`mineralFor`).
---@class (exact) LunarOps
---@field mineralFor fun(systemId: integer, salt?: integer): integer|nil
---@field record fun(systemId: integer, itemIds: integer[])
---@field mineralsIn fun(systemId: integer): integer[]|nil
---@field valueAt fun(key: string|nil, systemId: integer, itemId: integer): number
---@field best fun(systemId: integer, key?: string, salt?: integer): integer|nil
---@field richest fun(systemId: integer): integer|nil
---@field at fun(systemId: integer): LunarOp|nil
---@field supply fun(held: number, keep: number|nil, dt: number): number
local LunarOps = {}

---@class (exact) LunarOp
---@field polity Polity the realm running it
---@field itemId integer the mineral it brings in
---@field systemId integer

--- A guess at a system's moon mineral, before its moons are known (the
--- same each time asked: from the system and `salt` alone).
---@param systemId integer
---@param salt integer|nil e.g. a crew's id, so two crews may cut different moons
---@return integer|nil itemId
function LunarOps.mineralFor(systemId, salt)
    local names = Config.game.moons.minerals
    local n = (math.floor(tonumber(systemId) or 0) * 7 + (salt or 0) * 3) % #names + 1
    local def = Items:getByName(names[n])
    return def and def.id or nil
end

--- What a visited system's moons hold, as found there.
---@param systemId integer
---@param itemIds integer[] the minerals of its moons (each once)
function LunarOps.record(systemId, itemIds)
    require("Modules.Economy.Managers.GalaxyEconomy"):system(systemId).moonIds = itemIds
end

--- The minerals of a system's moons, or nil if it has not been visited.
---@param systemId integer
---@return integer[]|nil
function LunarOps.mineralsIn(systemId)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local sys = GalaxyEconomy.systems and GalaxyEconomy.systems[systemId]
    return sys and sys.moonIds or nil
end

--- What a mineral fetches at a station now: its bid in the market notes
--- (MarketIntel), else its base price. A player outpost sells through its
--- system's trade hub.
---@param key string|nil a station key ("<sys>:<idx>" or "p:<id>")
---@param systemId integer
---@param itemId integer
---@return number
function LunarOps.valueAt(key, systemId, itemId)
    local MarketIntel = require("Modules.Economy.Managers.MarketIntel")
    local stations = MarketIntel.stations or {}
    local notes = (key and stations[key]) or stations[string.format("%d:1", systemId)]
    local quote = notes and notes.quotes and notes.quotes[itemId]
    if quote and quote.bid then return quote.bid end
    local def = Items:getDefinition(itemId)
    return def and def.startEquilibriumPrice or 0
end

--- The mineral of a system's moons that pays best at a station (`valueAt`):
--- nil when its moons are known and hold none; a guess (`mineralFor`)
--- before they are known.
---@param systemId integer
---@param key string|nil where it is sold or delivered
---@param salt integer|nil for the guess
---@return integer|nil itemId
function LunarOps.best(systemId, key, salt)
    local ids = LunarOps.mineralsIn(systemId)
    if not ids then return LunarOps.mineralFor(systemId, salt) end
    ---@type integer|nil
    local best
    ---@type number|nil
    local bestValue
    for _, id in ipairs(ids) do
        local value = LunarOps.valueAt(key, systemId, id)
        if not bestValue or value > bestValue then best, bestValue = id, value end
    end
    return best
end

--- The mineral of a system's moons worth most by its base price: what a
--- realm's standing operation cuts. Unlike `best` it does not follow the
--- market, so the hub's lines for it stay right. A guess before the moons
--- are known; nil when they hold none.
---@param systemId integer
---@return integer|nil itemId
function LunarOps.richest(systemId)
    local ids = LunarOps.mineralsIn(systemId)
    if not ids then return LunarOps.mineralFor(systemId) end
    ---@type integer|nil
    local best
    ---@type number|nil
    local bestValue
    for _, id in ipairs(ids) do
        local def = Items:getDefinition(id)
        local value = def and def.startEquilibriumPrice or 0
        if not bestValue or value > bestValue then best, bestValue = id, value end
    end
    return best
end

--- The moon mining operation run in a system, or nil: only in the capital of
--- a realm (not the player's) holding at least `minRealmSystems` systems.
---@param systemId integer
---@return LunarOp|nil
function LunarOps.at(systemId)
    local Polities = require("Modules.NPC.Polities")
    local Factions = require("Modules.NPC.Factions")
    local minSystems = Config.game.moons.ops.minRealmSystems
    for _, polity in ipairs(Polities.list) do
        if polity.capital == systemId and polity.kind == Factions.Security and not polity.isPlayer
            and Polities:heldBy(polity.id) >= minSystems then
            local itemId = LunarOps.richest(systemId)
            if not itemId then return nil end
            return { polity = polity, itemId = itemId, systemId = systemId }
        end
    end
    return nil
end

--- How many units an operation adds to a shelf over `dt` seconds: its rate,
--- but no more than takes the shelf to `fill` times what it keeps.
---@param held number units on the shelf now
---@param keep number|nil what the station likes to hold
---@param dt number seconds
---@return number
function LunarOps.supply(held, keep, dt)
    local ops = Config.game.moons.ops
    local cap = math.max(1, keep or 1) * ops.fill
    return math.max(0, math.min(ops.unitsPerHour * dt / 3600, cap - held))
end

return LunarOps
