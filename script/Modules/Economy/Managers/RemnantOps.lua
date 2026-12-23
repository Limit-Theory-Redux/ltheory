local ExplorationData = require("Shared.Data.ExplorationData")
local Items = require("Shared.Registries.Items")

--- Remnant in the economy: which systems rake their rifts and refine what
--- comes out, and how much that is.
---
--- A system whose rifts hold enough between them
--- (`Config.game.remnant.minUnits`, from ExplorationData.survey, so the same
--- whether or not anyone has been there) has its trade hub refine Raw
--- Remnant (ProductionSystem:assign). The system's miners rake it: live, a
--- miner at a rift (Jobs/Mining, Rifts.rockOf); off-screen, a flow
--- (`supply`, GalaxyEconomy). Either way it is the crust as it grows back.
---
--- Raw Remnant crumbles in gravity, so no hauler carries it from system to
--- system; Refined Remnant only comes from a neighbouring system with some
--- to spare, never from the markets beyond (`Config.game.freight`).
---@class (exact) RemnantOps
---@field rawId fun(): integer
---@field held fun(galaxy: Galaxy|nil, systemId: integer, hostility: integer|nil): number
---@field supplies fun(galaxy: Galaxy|nil, systemId: integer, hostility: integer|nil): integer|nil
---@field supply fun(crust: number, held: number, keep: number|nil, dt: number): number
local RemnantOps = {}

local function cfg() return Config.game.remnant end

--- Raw Remnant's item id.
---@return integer
function RemnantOps.rawId()
    local def = Items:getByName("Raw Remnant")
    assert(def)
    return def.id
end

--- Units a system's rifts hold between them, untouched.
---@param galaxy Galaxy|nil
---@param systemId integer
---@param hostility integer|nil
---@return number
function RemnantOps.held(galaxy, systemId, hostility)
    local system = galaxy and galaxy.systems and galaxy.systems[systemId]
    if not system then return 0 end
    local units = 0
    for _, zone in ipairs(ExplorationData.survey(system.seed, systemId, hostility or 0)) do
        if zone.kind == "rift" then units = units + zone.capacity end
    end
    return units
end

--- What a system's rifts supply its trade hub with: Raw Remnant's id, or
--- nil where they hold too little to be worth a line.
---@param galaxy Galaxy|nil
---@param systemId integer
---@param hostility integer|nil
---@return integer|nil itemId
function RemnantOps.supplies(galaxy, systemId, hostility)
    return RemnantOps.held(galaxy, systemId, hostility) >= cfg().minUnits and RemnantOps.rawId() or nil
end

--- Units the miners of a system off-screen bring its hub in `dt` seconds:
--- the crust as it grows back, but no more than takes the shelf to `fill`
--- times what the hub keeps.
---@param crust number units the system's rifts hold (`held`)
---@param held number units on the shelf now
---@param keep number|nil what the hub likes to hold
---@param dt number seconds
---@return number
function RemnantOps.supply(crust, held, keep, dt)
    local room = math.max(1, keep or 1) * Config.game.mining.surplusAt - held
    return math.max(0, math.min(crust * cfg().regrowPerHour * dt / 3600, room))
end

return RemnantOps
