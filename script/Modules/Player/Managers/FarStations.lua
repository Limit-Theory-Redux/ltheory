local Constructs = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local StationRaids = require("Modules.Factions.Managers.StationRaids")
local Config = require("Config.Economy.StationRaidConfig")

-- Design: doc/script/player.md ("What the player leaves in other systems")

---What a station of the player's makes, and what raiders take from it, while the player is in another system. It is
---kept in the station's record (`FarAssets`) and settled with it. The takings are the station's: they go into its own
---account when the player is back (`finish`), once, as the record goes then.
---
---Raiders come when a station without guards would be worth it to them, and once in `everyS` at most, a raid while the
---player was there included. They take a share of its goods and of what it made since raiders last came. Each of its
---guards saves the same part of that, and `guardsEnough` keep them off. No raid destroys it.
---@class FarStations
local FarStations = {}

---@class FarStationTrade
---@field rate number Credits a second it makes, net
---@field made number Credits it made since the player left, less what was taken
---@field open number What it made since raiders last came: no credit is robbed twice
---@field stores number What its goods were worth when the player left
---@field share number How much of them one raid takes, of 1
---@field kept number The share of those goods it still has
---@field guards integer The ships that guarded it when the player left (`StationRaids.guardsOf`)
---@field hazard number Summed raid hazard since the last raid
---@field threshold number The hazard at which raiders come (-log of a uniform draw)
---@field raidedAt number|nil When they came last, economy seconds
---@field raids integer

---What a station's modules make a second, all running, at start prices: their income and goods less what they use.
---Those that wait for what is brought are left out.
---@param production ProductionComponent
---@return number credits
function FarStations.fullRate(production)
    local sum = 0
    for _, line in ipairs(production:getLines()) do
        local recipe = line.recipe
        if not recipe.optional then
            local worth = recipe.income or 0
            for _, s in ipairs(recipe.outputs) do worth = worth + s.count * MarketplaceSystem:getStartPrice(s.item.id) end
            for _, s in ipairs(recipe.inputs) do worth = worth - s.count * MarketplaceSystem:getStartPrice(s.item.id) end
            sum = sum + worth * line.size / recipe.duration
        end
    end
    return math.max(0, sum)
end

---The share of the time its modules run with the player away: as they did so far, at most `awayUptime`, and that much
---for a station too new to tell.
---@param production ProductionComponent
---@param minAge number Seconds a module has to have been there to tell
---@return number 0..1
function FarStations.uptimeAway(production, minAge)
    local time, uptime = production:getUptime()
    local lines = 0
    for _, line in ipairs(production:getLines()) do
        if not line.recipe.optional then lines = lines + 1 end
    end
    local seconds = time.running + time.stocked + time.starved + time.blocked
    if seconds < minAge * lines then return Config.awayUptime end
    return math.min(uptime, Config.awayUptime)
end

---What is kept of a station as the player leaves it.
---@param station Entity
---@param guards integer
---@param minAge number See `uptimeAway`
---@param threshold number
---@return FarStationTrade|nil Nil for one that doesn't work
function FarStations.begin(station, guards, minAge, threshold)
    local production = station:get(Economy.Production)
    if not production then return nil end
    return { rate = FarStations.fullRate(production) * FarStations.uptimeAway(production, minAge), made = 0, open = 0,
        stores = StationRaids.worthOf(station), share = StationRaids.shareOf(station), kept = 1, guards = guards,
        hazard = 0, threshold = threshold, raids = 0, raidedAt = station:get(Constructs.SpaceStation).raidedAt }
end

---Raiders come to a station: they take their share, less what its guards save of it, unless they find too little there.
---Each guard saves as much as the next, however long the player is away: what is lost of the goods is always that part
---of what a station without guards would have lost by now.
---@param trade FarStationTrade
---@param now number
---@return number|nil taken What it was worth
local function raid(trade, now)
    local part = 1 - trade.guards / Config.guardsEnough
    if part <= 0 then return nil end
    -- The share of its goods it would still have without guards.
    local bare = math.max(0, 1 - (1 - trade.kept) / part)
    local goods, takings = (trade.share or Config.share) * bare, Config.share * trade.open
    if StationRaids.sent(0, goods * trade.stores + takings) == 0 then return nil end
    trade.kept, trade.made, trade.open = trade.kept - part * goods, trade.made - part * takings, 0
    trade.raidedAt, trade.raids = now, trade.raids + 1
    return part * (goods * trade.stores + takings)
end

---Moves a station on by `dt`: what it makes, and its risk.
---@param trade FarStationTrade
---@param dt number
---@param now number
---@param perS number The chance of a raid a second
---@param draw fun(): number The hazard at which the next raid comes
---@return number|nil taken What raiders took, when they came
function FarStations.settle(trade, dt, now, perS, draw)
    trade.made, trade.open = trade.made + trade.rate * dt, trade.open + trade.rate * dt
    if trade.raidedAt and now - trade.raidedAt < Config.everyS then return nil end
    trade.hazard = trade.hazard + perS * dt
    if trade.hazard < trade.threshold then return nil end
    trade.hazard, trade.threshold = 0, draw()
    return raid(trade, now)
end

---Gives a station that is back what it made, and takes from it what raiders took.
---@param station Entity
---@param trade FarStationTrade
---@param now number
function FarStations.finish(station, trade, now)
    station:get(Constructs.SpaceStation).raidedAt = trade.raidedAt
    local account, made = AccountManager:accountOf(station), math.floor(trade.made)
    if account then
        if made > 0 then AccountManager:deposit(account, made, "income") end
        -- Its takings of a long time, booked in one, say nothing of what it earns now.
        account:setEarning(trade.rate, now)
    end
    local inventory = station:get(Economy.Inventory)
    if not inventory or trade.kept >= 1 then return end
    local goods = {}
    for item in pairs(inventory:getInventory()) do goods[#goods + 1] = item end
    for _, item in ipairs(goods) do
        InventoryManager:remove(inventory, item, math.floor(InventoryManager:count(inventory, item) * (1 - trade.kept)))
    end
end

return FarStations
