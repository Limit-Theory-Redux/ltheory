local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local AccountManager = require("Modules.Economy.Managers.AccountManager")

-- Design: doc/script/history.md

---History's credits (`HistoryProcess`): every account's balance (a station's with what its bids on
---its own market hold), its rate over a spell (averaged with the spells before by `smoothing`), and
---over a step each balance moved by its rate, never below zero. A station's cash swings within hours
---as it buys inputs and sells outputs, so one station's fall is no crisis: a station keeps at least
---`stationFloor` of its balance over a step, and a step is kept to `safeShare` of the time a faction's
---credits (its treasury and its stations', of at least `watchFrom`) would take to run out at their
---rate, so a faction's decline is met by a spell. A ship's account runs out within a step as it may.
---The rates of the stations and treasuries leave out the flows of `replayed` categories (ships
---bought and sold): those are lumpy (a hull is ten thousand credits) and a process registered after
---this one (`FleetProcess`) makes them over a step by the game's own rule, so a spell that happened
---to buy a ship does not have the step buy one every half hour.
---@class CreditsProcess: HistoryProcess
local CreditsProcess = Class("CreditsProcess", function(self)
    self.name = "credits"
    self.smoothing = 0.5
    -- A faction's credits swing with lumpy spending (project budgets, bounties), so its treasury's
    -- rate and its total's (which bounds a step) are averaged over more spells.
    self.factionSmoothing = 0.8
    self.safeShare = 0.5
    self.watchFrom = 5000
    self.stationFloor = 0.25
    ---@type table<integer, boolean> The stations' accounts
    self.stations = {}
    ---@type table<integer, number> Account holder id -> credits a second
    self.rates = {}
    ---@type table<integer, number> Faction leader id -> its credits a second
    self.factionRates = {}
    ---@type table<string, boolean> Ledger categories left out of the stations' and treasuries' rates
    self.replayed = { ships = true }
end)

---@param state table
function CreditsProcess:restrict(state)
    local credits = {}
    for holder, account in Registry:iterEntities(Economy.PlayerBankAccount) do
        local station = holder:get(Economy.Marketplace) ~= nil
        local held = station and MarketplaceSystem:creditsHeldBy(holder, holder) or 0
        credits[holder.id] = account:getAccountBalance() + held
        self.stations[holder.id] = station or nil
    end
    local factions, leaders = {}, {}
    for _, faction in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getFactions()) do
        local total = credits[faction.leader.id] or 0
        for _, station in ipairs(faction.stations or {}) do total = total + (credits[station.id] or 0) end
        factions[faction.leader.id] = total
        leaders[faction.leader.id] = true
    end
    -- What the replayed categories have moved so far, by account (their books are kept from the
    -- first spell on).
    local replayed = {}
    for id in pairs(credits) do
        if self.stations[id] or leaders[id] then
            local book, sum = AccountManager:keepBook(id), 0
            for category in pairs(self.replayed) do sum = sum + (book[category] or 0) end
            replayed[id] = sum
        end
    end
    state.credits = credits
    state.factions = factions
    state.replayed = replayed
end

---Folds the rates over a spell into `rates`, averaged with the spells before by `smoothing`.
---@param rates table<integer, number>
---@param before table<integer, number>
---@param after table<integer, number>
---@param seconds number
---@param smoothing number|nil The share of the rate before that stays (`smoothing` when nil)
function CreditsProcess:fold(rates, before, after, seconds, smoothing)
    smoothing = smoothing or self.smoothing
    for id, value in pairs(after) do
        local start = before[id]
        if start then
            local rate = (value - start) / seconds
            local prior = rates[id]
            rates[id] = prior and (prior * smoothing + rate * (1 - smoothing)) or rate
        end
    end
end

---@param before table
---@param after table
---@param seconds number
function CreditsProcess:measure(before, after, seconds)
    if seconds <= 0 then return end
    -- Each balance less what the replayed categories moved, and each faction's total the same.
    local function net(state)
        local credits, factions = {}, {}
        for id, value in pairs(state.credits) do credits[id] = value - (state.replayed[id] or 0) end
        for _, faction in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getFactions()) do
            local id = faction.leader.id
            if state.factions[id] then
                local total = credits[id] or 0
                for _, station in ipairs(faction.stations or {}) do total = total + (credits[station.id] or 0) end
                factions[id] = total
            end
        end
        return credits, factions
    end
    local beforeCredits, beforeFactions = net(before)
    local afterCredits, afterFactions = net(after)
    -- A treasury's rate is averaged like its faction's; the other accounts' as they come.
    local treasuries, others = {}, {}
    for id, value in pairs(afterCredits) do
        if after.factions[id] then treasuries[id] = value else others[id] = value end
    end
    self:fold(self.rates, beforeCredits, others, seconds)
    self:fold(self.rates, beforeCredits, treasuries, seconds, self.factionSmoothing)
    self:fold(self.factionRates, beforeFactions, afterFactions, seconds, self.factionSmoothing)
end

---@param state table
---@return number|nil
function CreditsProcess:safeStep(state)
    local step = nil
    for id, rate in pairs(self.factionRates) do
        local value = state.factions[id]
        if value and rate < 0 and value >= self.watchFrom then
            local s = value / -rate * self.safeShare
            step = step and math.min(step, s) or s
        end
    end
    return step
end

---@param state table
---@param seconds number
function CreditsProcess:project(state, seconds)
    state.creditsTarget = {}
    for id, value in pairs(state.credits) do
        local floor = self.stations[id] and value * self.stationFloor or 0
        state.creditsTarget[id] = math.max(floor, value + (self.rates[id] or 0) * seconds)
    end
end

---@param state table
function CreditsProcess:lift(state)
    for id, target in pairs(state.creditsTarget or {}) do
        local holder = Registry:getEntityById(id)
        local account = holder and holder:get(Economy.PlayerBankAccount)
        if account then
            local delta = target - state.credits[id]
            local balance = account:getAccountBalance()
            account:setAccountBalance(math.max(0, balance + delta))
        end
    end
end

return CreditsProcess
