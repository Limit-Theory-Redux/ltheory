local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local Loaded = require("Shared.Helpers.Loaded")

--- What comes into a system and what leaves it: on haulers, through the
--- gates. Nothing arrives at a station or leaves it unseen any more; a
--- hauler that jumps in carries an import run, one that jumps out an
--- export run (Config.game.freight).
---
---   import  the goods no station of the system makes, that a station is
---           short of (below `importBelow` of its target): filled toward
---           the target, the neediest first, up to the hauler's budget
---   export  what a station holds beyond `exportAbove` of its target, the
---           biggest pile first, up to the budget and what the markets
---           beyond still take of the good: they take `galaxyDepth`
---           targets of it, and work through a glut with a half-life of
---           `galaxyHours` (`update`), so a good shipped out in bulk stops
---           selling for a while
---
--- Either way the goods come from or go to the system at the other end of
--- the gate: the ledger of one of its stations (GalaxyEconomy), when it has
--- one. Shoot the hauler down and the goods are lost (or looted); a system
--- whose traders are kept away goes short.
---@class (exact) Freight
---@field glut table<integer, number>
---@field reset fun()
---@field madeIn fun(stations: StationEntity[]): table<integer, boolean>
---@field budget fun(rng: RNG): number
---@field importRun fun(stations: StationEntity[], rng: RNG, localOres?: table<integer, boolean>, fromId?: integer): StationEntity|nil, CargoOrder[]|nil
---@field travels fun(id: integer): boolean
---@field neighboursOnly fun(id: integer): boolean
---@field spareAt fun(systemId: integer|nil, id: integer): integer
---@field galaxyTakes fun(id: integer): number
---@field shipBeyond fun(id: integer, units: number)
---@field update fun(dt: number)
---@field exportRun fun(stations: StationEntity[], rng: RNG): StationEntity|nil, CargoOrder[]|nil
---@field arriveAt fun(systemId: integer|nil, manifest: CargoOrder[]|nil)
---@field departFrom fun(systemId: integer|nil, orders: CargoOrder[]): number
local Freight = {
    ---@type table<integer, number> itemId -> units the markets beyond are still working through
    glut = {},
}

--- A new game.
function Freight.reset()
    Freight.glut = {}
end

local function cfg() return Config.game.freight end

---@param id integer
---@param names string[]
---@return boolean
local function among(id, names)
    local def = Items:getDefinition(id)
    for _, name in ipairs(names) do
        if def and def.displayName == name then return true end
    end
    return false
end

--- Whether haulers carry a good between systems (`freight.homeOnly`).
---@param id integer
---@return boolean
function Freight.travels(id) return not among(id, Config.game.freight.homeOnly) end

--- Whether a good only comes from a neighbouring system with some to spare,
--- never from the markets beyond (`freight.neighboursOnly`).
---@param id integer
---@return boolean
function Freight.neighboursOnly(id) return among(id, Config.game.freight.neighboursOnly) end

--- Every item a station of the system makes.
---@param stations StationEntity[]
---@return table<integer, boolean>
function Freight.madeIn(stations)
    ---@type table<integer, boolean>
    local made = {}
    for _, station in ipairs(stations) do
        local productionCmp = station:isValid() and station:get(Economy.Production)
        for _, recipe in ipairs(productionCmp and productionCmp:getRecipes() or {}) do
            for _, entry in ipairs(recipe.outputs) do made[entry.item.id] = true end
        end
    end
    return made
end

---@param id integer
---@return number
local function priceOf(id)
    local def = Items:getDefinition(id)
    return def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
end

--- Fill a run from candidate lines `{ id, units, worth, need }`: the
--- emptiest (`need`, imports) or else the biggest worth first, until the
--- budget is spent (each line cut to what is left of it).
---@param lines { id: integer, units: integer, worth: number, need?: number }[]
---@param budget number
---@return CargoOrder[]
local function fill(lines, budget)
    table.sort(lines, function(a, b)
        -- Imports: the emptiest shelf first, whatever its goods cost
        if a.need and b.need and a.need ~= b.need then return a.need > b.need end
        if a.worth ~= b.worth then return a.worth > b.worth end
        return a.id < b.id
    end)
    ---@type CargoOrder[]
    local orders = {}
    local isExport = #lines > 0 and lines[1].need == nil
    local share = cfg().maxLineBudgetShare
    local lineCap = (isExport and #lines > 1 and share and share > 0 and share < 1)
        and (budget * share) or nil
    ---@type table<integer, integer>
    local orderIndex = {}

    for _, line in ipairs(lines) do
        if budget <= 0 or #orders >= cfg().maxLines then break end
        local price = math.max(1, priceOf(line.id))
        local avail = lineCap and math.min(budget, lineCap) or budget
        local units = math.min(line.units, math.floor(avail / price))
        if units >= 1 then
            orders[#orders + 1] = { id = line.id, units = units }
            orderIndex[line.id] = #orders
            budget = budget - units * price
        end
    end

    if lineCap and budget > 0 then
        for _, line in ipairs(lines) do
            if budget <= 0 then break end
            local idx = orderIndex[line.id]
            local already = idx and orders[idx].units or 0
            local rem = line.units - already
            if rem > 0 and (idx or #orders < cfg().maxLines) then
                local price = math.max(1, priceOf(line.id))
                local extra = math.min(rem, math.floor(budget / price))
                if extra >= 1 then
                    if idx then
                        orders[idx].units = orders[idx].units + extra
                    else
                        orders[#orders + 1] = { id = line.id, units = extra }
                        orderIndex[line.id] = #orders
                    end
                    budget = budget - extra * price
                end
            end
        end
    end
    return orders
end

---@param station StationEntity
---@param id integer
---@return boolean
local function rebuildWants(station, id)
    local Attrition = Loaded.get("Modules.Economy.Managers.Attrition")
    return Attrition ~= nil and Attrition:wanted(station, id) > 0
end

---@param station StationEntity
---@return boolean
local function lawful(station)
    return station:isValid() and not station.isHideout and station:get(Economy.Stock) ~= nil
end

--- A hauler's budget for one run.
---@param rng RNG
---@return number
function Freight.budget(rng)
    local b = cfg().budget
    return rng:getUniformRange(b[1], b[2])
end

--- An import run: the station that most needs what the system cannot make
--- (the emptiest shelves, not the dearest: a refinery out of a cheap ore is
--- as stopped as one out of a dear one), and the goods for it; nil when no
--- station is short. The ores of the
--- system's own belts are the miners' to bring, never imported.
---@param stations StationEntity[]
---@param rng RNG
---@param localOres table<integer, boolean>|nil the ores of the system's belts
---@param fromId integer|nil the system the hauler comes from (for the `neighboursOnly` goods)
---@return StationEntity|nil, CargoOrder[]|nil
function Freight.importRun(stations, rng, localOres, fromId)
    local made = Freight.madeIn(stations)
    for id in pairs(localOres or {}) do made[id] = true end
    local best, bestLines, bestEmpty = nil, nil, 0
    for _, station in ipairs(stations) do
        if lawful(station) then
            local stock = station:get(Economy.Stock)
            ---@cast stock -nil
            ---@type { id: integer, units: integer, worth: number, need?: number }[]
            local lines = {}
            local empty = 0
            for _, row in ipairs(StationTradeSystem:listing(station)) do
                local id = row.item.id
                -- (not a part a rebuild order is waiting for: the order
                -- ships it in itself if the system never makes it, Attrition)
                if not made[id] and Freight.travels(id) and not rebuildWants(station, id) then
                    local target = StationTradeSystem:targetStock(station, id)
                    local held = stock:count(id)
                    if held < target * cfg().importBelow then
                        local units = math.floor(target * cfg().importTo - held)
                        if Freight.neighboursOnly(id) then units = math.min(units, Freight.spareAt(fromId, id)) end
                        local short = units / (target * cfg().importTo)
                        lines[#lines + 1] = { id = id, units = units, worth = units * priceOf(id), need = short }
                        empty = empty + short
                    end
                end
            end
            if empty > bestEmpty then best, bestLines, bestEmpty = station, lines, empty end
        end
    end
    if not best or not bestLines then return nil, nil end
    local orders = fill(bestLines, Freight.budget(rng))
    if #orders == 0 then return nil, nil end
    return best, orders
end

--- Units of a good the markets beyond take now.
---@param id integer
---@return number
function Freight.galaxyTakes(id)
    local trade = Config.game.trade
    local def = Items:getDefinition(id)
    local byItem = cfg().galaxyDepthByItem
    local key = def and (def.displayName or def.name) or nil
    local depth = (byItem and key and byItem[key]) or cfg().galaxyDepth
    local base = math.max(trade.minTargetUnits, math.floor(trade.targetValue / math.max(1, priceOf(id))))
    return math.max(0, base * depth - (Freight.glut[id] or 0))
end

--- Goods shipped to the markets beyond: they have that much more to work
--- through.
---@param id integer
---@param units number
function Freight.shipBeyond(id, units)
    Freight.glut[id] = (Freight.glut[id] or 0) + units
end

--- The markets beyond work through what was shipped to them.
---@param dt number
function Freight.update(dt)
    local keep = 0.5 ^ (dt / (cfg().galaxyHours * 3600))
    for id, units in pairs(Freight.glut) do
        units = units * keep
        Freight.glut[id] = units >= 0.5 and units or nil
    end
end

--- An export run: the station with the most worth over its targets that
--- the markets beyond will take, and that surplus, as much as the hauler's
--- budget takes; nil when no station has any to ship. Where it goes is
--- `arriveAt`'s, when the hauler is through the gate.
---@param stations StationEntity[]
---@param rng RNG
---@return StationEntity|nil, CargoOrder[]|nil
function Freight.exportRun(stations, rng)
    local best, bestLines, bestWorth = nil, nil, 0
    for _, station in ipairs(stations) do
        if lawful(station) then
            local stock = station:get(Economy.Stock)
            ---@cast stock -nil
            ---@type { id: integer, units: integer, worth: number, need?: number }[]
            local lines = {}
            local worth = 0
            for _, row in ipairs(StationTradeSystem:listing(station)) do
                local id = row.item.id
                local spare = math.floor(math.min(Freight.galaxyTakes(id),
                    stock:count(id) - StationTradeSystem:targetStock(station, id) * cfg().exportAbove))
                if spare >= 1 and row.item.group ~= "Waste" and Freight.travels(id) then
                    local w = spare * priceOf(id)
                    lines[#lines + 1] = { id = id, units = spare, worth = w }
                    worth = worth + w
                end
            end
            if worth > bestWorth then best, bestLines, bestWorth = station, lines, worth end
        end
    end
    if not best or not bestLines or bestWorth < cfg().minExportWorth then return nil, nil end
    local orders = fill(bestLines, Freight.budget(rng))
    if #orders == 0 then return nil, nil end
    return best, orders
end

--- The ledgers of a system the player is not in (GalaxyEconomy), if any.
---@param systemId integer|nil
---@return GalaxyLedger[]
local function ledgersOf(systemId)
    local GalaxyEconomy = Loaded.get("Modules.Economy.Managers.GalaxyEconomy")
    ---@type GalaxyLedger[]
    local out = {}
    if not GalaxyEconomy or not systemId then return out end
    for _, ledger in pairs(GalaxyEconomy.stations) do
        if ledger.systemId == systemId then out[#out + 1] = ledger end
    end
    table.sort(out, function(a, b) return a.label < b.label end)
    return out
end

--- Units a ledger's station would let go of: over `exportAbove` of its target.
---@param ledger GalaxyLedger
---@param id integer
---@return integer
local function spareIn(ledger, id)
    local target = ledger.target[id]
    if not target or ledger.isHideout then return 0 end
    return math.max(0, math.floor((ledger.stock[id] or 0) - target * cfg().exportAbove))
end

--- Units the stations of a system the player is not in have to spare.
---@param systemId integer|nil
---@param id integer
---@return integer
function Freight.spareAt(systemId, id)
    local units = 0
    for _, ledger in ipairs(ledgersOf(systemId)) do units = units + spareIn(ledger, id) end
    return units
end

--- Goods carried out of the system arrive at the far end of the gate: at
--- the stations there that deal in them, as much as each has room for below
--- `exportAbove` of its target, the emptiest first; the rest goes on to the
--- markets beyond (`shipBeyond`). With nothing kept for that system, all of
--- it does.
---@param systemId integer|nil the gate's destination
---@param manifest CargoOrder[]|nil
function Freight.arriveAt(systemId, manifest)
    if not manifest then return end
    local ledgers = ledgersOf(systemId)
    for _, stack in ipairs(manifest) do
        local left = stack.units
        table.sort(ledgers, function(a, b) return (a.stock[stack.id] or 0) < (b.stock[stack.id] or 0) end)
        for _, ledger in ipairs(ledgers) do
            local target = ledger.target[stack.id]
            if left > 0 and target and not ledger.isHideout then
                local room = math.floor(target * cfg().exportAbove - (ledger.stock[stack.id] or 0))
                if room > 0 then
                    local units = math.min(room, left)
                    ledger.stock[stack.id] = (ledger.stock[stack.id] or 0) + units
                    left = left - units
                end
            end
        end
        if left > 0 then Freight.shipBeyond(stack.id, left) end
    end
end

--- Goods carried into the system come out of the system behind the gate:
--- out of its stations' spare (beyond `exportAbove` of the target) where
--- they have it; the rest comes from further off (an open galaxy has more
--- beyond, so a run is never cut short for want of them).
---@param systemId integer|nil the gate's destination
---@param orders CargoOrder[]
---@return number units taken from the system behind the gate
function Freight.departFrom(systemId, orders)
    local ledgers = ledgersOf(systemId)
    local taken = 0
    for _, order in ipairs(orders) do
        local need = order.units
        for _, ledger in ipairs(ledgers) do
            local held = ledger.stock[order.id] or 0
            ---@type integer
            local take = math.min(spareIn(ledger, order.id), need)
            if take > 0 then
                ledger.stock[order.id] = held - take
                need = need - take
                taken = taken + take
            end
            if need <= 0 then break end
        end
    end
    return taken
end

return Freight
