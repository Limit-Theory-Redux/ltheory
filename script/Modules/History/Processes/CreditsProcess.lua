local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

-- Design: doc/script/history.md

---History's credits (`HistoryProcess`): every account's balance (a station's with what its bids on
---its own market hold), its rate over a spell (averaged with the spells before by `smoothing`), and
---over a step each balance moved by its rate, never below zero. A step is kept to `safeShare` of the
---time a station's or a faction's falling balance (of at least `watchFrom`) would take to run out, so
---such a crisis is met by a spell; a small account, or a ship's, runs out within a step as it may.
---@class CreditsProcess: HistoryProcess
local CreditsProcess = Class("CreditsProcess", function(self)
    self.name = "credits"
    self.smoothing = 0.5
    self.safeShare = 0.5
    self.watchFrom = 5000
    ---@type table<integer, boolean> The accounts whose running out shortens a step
    self.watched = {}
    ---@type table<integer, number> Account holder id -> credits a second
    self.rates = {}
end)

---@param state table
function CreditsProcess:restrict(state)
    local credits = {}
    local leaders = {}
    for _, faction in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getFactions()) do
        leaders[faction.leader.id] = true
    end
    for holder, account in Registry:iterEntities(Economy.PlayerBankAccount) do
        local station = holder:get(Economy.Marketplace) ~= nil
        local held = station and MarketplaceSystem:creditsHeldBy(holder, holder) or 0
        credits[holder.id] = account:getAccountBalance() + held
        self.watched[holder.id] = station or leaders[holder.id] or nil
    end
    state.credits = credits
end

---@param before table
---@param after table
---@param seconds number
function CreditsProcess:measure(before, after, seconds)
    if seconds <= 0 then return end
    for id, value in pairs(after.credits) do
        local start = before.credits[id]
        if start then
            local rate = (value - start) / seconds
            local prior = self.rates[id]
            self.rates[id] = prior and (prior * self.smoothing + rate * (1 - self.smoothing)) or rate
        end
    end
end

---@param state table
---@return number|nil
function CreditsProcess:safeStep(state)
    local step = nil
    for id, rate in pairs(self.rates) do
        local value = state.credits[id]
        if self.watched[id] and value and rate < 0 and value >= self.watchFrom then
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
        state.creditsTarget[id] = math.max(0, value + (self.rates[id] or 0) * seconds)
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
