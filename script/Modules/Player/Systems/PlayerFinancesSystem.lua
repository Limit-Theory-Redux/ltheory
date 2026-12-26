local QuickProfiler = require("Shared.Tools.QuickProfiler")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerWarehouse = require("Modules.Player.Managers.PlayerWarehouse")

-- Design: doc/script/player.md

---@class PlayerFinanceSample
---@field at number Economy seconds
---@field balance number The player's credits then
---@field worth number The player's net worth then (`PlayerFinancesSystem:worth`)
---@field earned number Credits in since the sample before
---@field spent number Credits out since the sample before (positive)
---@field moved table<string, number> What each category moved since the sample before, signed

---@class PlayerWorthPoint
---@field at number Economy seconds
---@field worth number

---@class PlayerWorth
---@field credits number
---@field goods number The hold and the warehouses at the best bids the player knows of
---@field orders number What the player's open orders hold: a bid's credits, an ask's goods (as the hold's)
---@field orderCount integer The open orders
---@field stations number What the accounts of the player's stations hold, here and in other systems
---@field total number

---The player's finances: the player's book (`AccountManager:keepBook`), what their moves add up to by
---category since the game began and the latest moves; every `sampleS` a sample of their balance, net
---worth and what each category moved since the sample before, the latest `keep` of them; and every
---`hourlyS` their net worth, the latest `hourlyKeep`. A period is `periodS`: what moved in the last
---one against the one before. A new player starts a new book. Runs at PreSim.
---@class PlayerFinancesSystem
local PlayerFinancesSystem = Class("PlayerFinancesSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function PlayerFinancesSystem:registerVars()
    self.profiler = QuickProfiler("PlayerFinancesSystem", false, false)
    self.sampleS = 60
    self.keep = 240
    self.hourlyS = 3600
    self.hourlyKeep = 720
    self.periodS = 3600
    self:reset(nil)
end

---Starts over for a player (nil: none): an empty book and no samples.
---@param id integer|nil
function PlayerFinancesSystem:reset(id)
    if self.of then AccountManager:dropBook(self.of) end
    ---@type integer|nil The player whose book it is
    self.of = id
    ---@type table<string, number> Category -> credits (signed), the player's book
    self.book = id and AccountManager:keepBook(id) or {}
    ---@type table<string, number> The book at the last sample
    self.lastBook = {}
    ---@type PlayerFinanceSample[] The oldest first
    self.samples = {}
    ---@type PlayerWorthPoint[] The oldest first
    self.hourly = {}
    self.untilSample = 0
    ---@type number|nil The player's credits when this session's first sample was taken
    self.sessionCredits = nil
end

function PlayerFinancesSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function PlayerFinancesSystem:onPreSim(e)
    local player = PlayerManager:getPlayer()
    local id = player and player.id or nil
    if id ~= self.of then self:reset(id) end
    if not id then return end
    self.untilSample = self.untilSample - e:deltaTime()
    if self.untilSample > 0 then return end
    self.untilSample = self.sampleS
    self.profiler:start()
    self:sample()
    self.profiler:stop()
end

---What each category moved since the last sample, signed.
---@return table<string, number>
function PlayerFinancesSystem:unsampled()
    local moved = {}
    for category, total in pairs(self.book) do
        local amount = total - (self.lastBook[category] or 0)
        if amount ~= 0 then moved[category] = amount end
    end
    return moved
end

---Adds a sample: the balance and net worth now, and what each category moved since the last one; and
---an hourly point when one is due.
function PlayerFinancesSystem:sample()
    local moved, earned, spent = self:unsampled(), 0, 0
    for category, amount in pairs(moved) do
        if amount > 0 then earned = earned + amount else spent = spent - amount end
        self.lastBook[category] = self.book[category]
    end
    local at, balance, worth = MarketplaceSystem:now(), PlayerManager:credits(), self:worth().total
    self.sessionCredits = self.sessionCredits or balance
    local samples = self.samples
    samples[#samples + 1] = { at = at, balance = balance, worth = worth, earned = earned, spent = spent, moved = moved }
    if #samples > self.keep then table.remove(samples, 1) end
    local last = self.hourly[#self.hourly]
    if not last or at - last.at >= self.hourlyS then
        self.hourly[#self.hourly + 1] = { at = at, worth = worth }
        if #self.hourly > self.hourlyKeep then table.remove(self.hourly, 1) end
    end
end

---What the player has: credits, the hold and every warehouse valued at the best bids the player knows
---of in the system (an item nobody bids for counts nothing), and what the open orders hold: a bid's
---credits, and an ask's goods valued as the hold's are; and what their stations' accounts hold. The samples and the Finances screen value it alike, so the
---net worth now and its history compare.
---@return PlayerWorth
function PlayerFinancesSystem:worth()
    local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
    local bids = {}
    for _, row in ipairs(require("Modules.Player.Managers.PlayerIntel"):market()) do
        bids[row.itemId] = row.bestBid and row.bestBid.bid
    end
    local goods = 0
    local function add(stock)
        for itemId, count in pairs(stock) do goods = goods + count * (bids[itemId] or 0) end
    end
    add(PlayerManager:cargo())
    for _, warehouse in ipairs(PlayerWarehouse:all()) do add(PlayerWarehouse:goodsOf(warehouse)) end
    local orders, orderCount = 0, 0
    for _, record in ipairs(PlayerTrade:orders()) do
        if record.status == "open" or record.status == "partial" then
            local unit = record.side == "buy" and record.limit or (bids[record.itemId] or 0)
            orders, orderCount = orders + record.quantityLeft:getQuantity() * unit, orderCount + 1
        end
    end
    local credits, stations = PlayerManager:credits(), require("Modules.Player.Managers.PlayerStations").worth()
    return { credits = credits, goods = goods, orders = orders, orderCount = orderCount, stations = stations,
        total = credits + goods + orders + stations }
end

---The net worth over the last `span` seconds, the oldest first: the hourly points older than the
---samples, then the samples (themselves: read them, don't change them).
---@param span number
---@return PlayerWorthPoint[]
function PlayerFinancesSystem:worthLine(span)
    local from = MarketplaceSystem:now() - span
    local first = self.samples[1]
    local line = {}
    for _, point in ipairs(self.hourly) do
        if point.at >= from and (not first or point.at < first.at) then line[#line + 1] = point end
    end
    for _, sample in ipairs(self.samples) do
        if sample.at >= from then line[#line + 1] = sample end
    end
    return line
end

---What each category moved over a period: `back` 0 is the last `periodS` up to now (with what moved
---since the last sample), 1 the one before.
---@param back integer
---@return table<string, number> Category -> credits, signed
function PlayerFinancesSystem:period(back)
    local now = MarketplaceSystem:now()
    local to, from = now - back * self.periodS, now - (back + 1) * self.periodS
    local totals = back == 0 and self:unsampled() or {}
    for _, sample in ipairs(self.samples) do
        if sample.at > from and sample.at <= to then
            for category, amount in pairs(sample.moved) do totals[category] = (totals[category] or 0) + amount end
        end
    end
    return totals
end

---What the player's moves add up to by category since the game began, the largest first.
---@return { category: string, amount: number }[]
function PlayerFinancesSystem:categories()
    local rows = {}
    for category, amount in pairs(self.book) do
        if amount ~= 0 then rows[#rows + 1] = { category = category, amount = amount } end
    end
    table.sort(rows, function(a, b) return math.abs(a.amount) > math.abs(b.amount) end)
    return rows
end

---The player's latest moves, the oldest first.
---@return AccountMove[]
function PlayerFinancesSystem:moves()
    return self.of and AccountManager:movesOf(self.of) or {}
end

---The samples, the oldest first.
---@return PlayerFinanceSample[]
function PlayerFinancesSystem:history()
    return self.samples
end

---Takes up a loaded game's finances for player `id`: the book, its latest moves, the samples and the
---hourly points. The session starts again.
---@param id integer
---@param book table<string, number>
---@param moves AccountMove[]
---@param samples PlayerFinanceSample[]
---@param hourly PlayerWorthPoint[]
function PlayerFinancesSystem:restore(id, book, moves, samples, hourly)
    self:reset(id)
    for category, amount in pairs(book) do
        self.book[category], self.lastBook[category] = amount, amount
    end
    local kept = AccountManager:movesOf(id)
    for _, move in ipairs(moves) do kept[#kept + 1] = move end
    self.samples, self.hourly, self.untilSample = samples, hourly, self.sampleS
end

return PlayerFinancesSystem()
