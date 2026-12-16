local Items = require("Shared.Registries.Items")

--- Moon mining in the economy: which moon mineral a system's moons give a
--- standing operation, and which systems run one.
---
--- A realm big enough (`Config.game.moons.ops.minRealmSystems`) keeps one
--- moon mining operation in its capital: a Bakunawa anchored off a moon there
--- (spawned live by Meridian:spawnLunarOperation), its mineral brought in at
--- `unitsPerHour` onto the capital trade hub's shelves (`supply`, off-screen
--- in GalaxyEconomy, live in Meridian:updateLunarOperation), and that hub
--- runs the refinery lines that take it (ProductionSystem:assign). The
--- player's Lunar Extraction Crews (PlayerForces, kind "lunar") cut the same
--- mineral of their home system.
---@class LunarOps
local LunarOps = {}

---@class LunarOp
---@field polity Polity the realm running it
---@field itemId integer the mineral it brings in
---@field systemId integer

--- The moon mineral a standing operation cuts in a system (the same each
--- time asked: from the system and `salt` alone).
---@param systemId integer
---@param salt integer|nil e.g. a crew's id, so two crews may cut different moons
---@return integer|nil itemId
function LunarOps.mineralFor(systemId, salt)
    local names = Config.game.moons.minerals
    local n = (math.floor(tonumber(systemId) or 0) * 7 + (salt or 0) * 3) % #names + 1
    local def = Items:getByName(names[n])
    return def and def.id or nil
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
            local itemId = LunarOps.mineralFor(systemId)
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
