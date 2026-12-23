local Items = require("Shared.Registries.Items")

--- Hull repairs made of something (Config.game.economy): Gravewrought Plating out
--- of the docked station's own stock, `hullPerPlating` hull points a plate,
--- at what the station reckons plating is worth there and then
--- (StationTradeSystem:basePrice -- dearer when it is short, cheaper when it
--- is sitting on a pile). The points the station's shelves cannot cover are
--- repaired at `hullRepairCost` x `noPlatingMarkup` credits a point: a
--- station out of plating patches the hull up, dearly.
---
--- So repairs are a steady buyer of plating, a fight raises the price of
--- the next repair, and a station kept in plating repairs cheaply.
---
--- A plate is used whole: what it covers beyond this repair is kept on the
--- station (`platingCredit`, in hull points) for the next one.
---@class (exact) Repairs
---@field platingItem fun(): ItemDefinition|nil
---@field describe fun(quote: RepairQuote): string
local Repairs = {}

local function cfg() return Config.game.economy end

---@return ItemDefinition|nil
function Repairs.platingItem()
    return Items:getByName("Hull Scrap")
end

--- The station's stock, if it is a station that keeps one (not an outpost
--- of the player's, which has a hangar but no shop).
---@param station Entity|nil
---@return StockComponent|nil
local function stockOf(station)
    if not station or not station:isValid() then return nil end
    local Economy = require("Modules.Economy.Components")
    local stock = station:get(Economy.Stock)
    return stock
end

---@class (exact) RepairQuote
---@field cost integer
---@field platedPoints integer
---@field dearPoints integer
---@field plates integer
---@field perPoint number|nil
---@field dearPerPoint number

--- What repairing `points` of hull at a station costs, and of what.
---@param station Entity|nil the docked station (nil: credits only)
---@param points number
---@return RepairQuote
function Repairs:quote(station, points)
    local c = cfg()
    points = math.max(0, math.floor(points))
    local dearPerPoint = c.hullRepairCost * c.noPlatingMarkup
    local out = { cost = 0, platedPoints = 0, dearPoints = points, plates = 0, perPoint = nil,
                  dearPerPoint = dearPerPoint }
    local stock = stockOf(station)
    local def = Repairs.platingItem()
    if station and stock and def and c.hullPerPlating > 0 and points > 0 then
        local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
        local credit = stock.platingCredit or 0
        local reach = credit + stock:count(def.id) * c.hullPerPlating
        local plated = math.min(points, math.floor(reach))
        out.platedPoints = plated
        out.dearPoints = points - plated
        out.plates = math.max(0, math.ceil((plated - credit) / c.hullPerPlating))
        out.perPoint = StationTradeSystem:basePrice(station, def.id) / c.hullPerPlating
    end
    out.cost = math.ceil(out.platedPoints * (out.perPoint or 0) + out.dearPoints * dearPerPoint)
    return out
end

--- The most points of `points` that `credits` pay for here.
---@param station Entity|nil
---@param points number
---@param credits number
---@return integer
function Repairs:affordable(station, points, credits)
    points = math.max(0, math.floor(points))
    if self:quote(station, points).cost <= credits then return points end
    local lo, hi = 0, points
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if self:quote(station, mid).cost <= credits then lo = mid else hi = mid - 1 end
    end
    return lo
end

--- Use the station's plating for a repair of `points` (after paying for
--- it): the plates come out of its stock. Returns the quote it was made at.
---@param station Entity|nil
---@param points number
---@return RepairQuote
function Repairs:apply(station, points)
    local quote = self:quote(station, points)
    local stock = stockOf(station)
    local def = Repairs.platingItem()
    if stock and def and quote.platedPoints > 0 then
        local taken = stock:remove(def.id, quote.plates)
        local credit = (stock.platingCredit or 0) + taken * cfg().hullPerPlating - quote.platedPoints
        stock.platingCredit = math.max(0, credit)
    end
    return quote
end

--- A word on what a repair is made of, for the station screen.
---@param quote RepairQuote
---@return string
function Repairs.describe(quote)
    if quote.platedPoints > 0 and quote.dearPoints > 0 then
        return string.format("%d Hull Scrap, the rest patched dear (no more on the shelves)", quote.plates)
    elseif quote.platedPoints > 0 then
        return string.format("%d Hull Scrap from the station's stock", quote.plates)
    end
    return "no Hull Scrap on the shelves: patched up dear"
end

return Repairs
