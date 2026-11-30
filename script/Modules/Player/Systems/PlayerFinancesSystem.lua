local QuickProfiler = require("Shared.Tools.QuickProfiler")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md

---@class PlayerFinanceSample
---@field at number Economy seconds
---@field balance number The player's credits then
---@field earned number Credits in since the sample before
---@field spent number Credits out since the sample before (positive)

---The player's finances, for the Finances screen: the player's book (`AccountManager:keepBook`), what
---their moves add up to by category since the game began, and every `sampleS` a sample of their
---balance and what came in and went out since the sample before, the latest `keep` of them. A new
---player starts a new book. Runs at PreSim.
---@class PlayerFinancesSystem
local PlayerFinancesSystem = Class("PlayerFinancesSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function PlayerFinancesSystem:registerVars()
    self.profiler = QuickProfiler("PlayerFinancesSystem", false, false)
    self.sampleS = 60
    self.keep = 240
    self.untilSample = 0
    ---@type integer|nil The player whose book it is
    self.of = nil
    ---@type table<string, number> Category -> credits (signed), the player's book
    self.book = {}
    ---@type table<string, number> The book at the last sample
    self.lastBook = {}
    ---@type PlayerFinanceSample[] The oldest first
    self.samples = {}
end

function PlayerFinancesSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function PlayerFinancesSystem:onPreSim(e)
    local player = PlayerManager:getPlayer()
    local id = player and player.id or nil
    if id ~= self.of then
        if self.of then AccountManager:dropBook(self.of) end
        self.of, self.samples, self.lastBook, self.untilSample = id, {}, {}, 0
        self.book = id and AccountManager:keepBook(id) or {}
    end
    if not id then return end
    self.untilSample = self.untilSample - e:deltaTime()
    if self.untilSample > 0 then return end
    self.untilSample = self.sampleS
    self.profiler:start()
    self:sample()
    self.profiler:stop()
end

---Adds a sample: the balance now, and what each category moved since the last one, in and out.
function PlayerFinancesSystem:sample()
    local earned, spent = 0, 0
    for category, total in pairs(self.book) do
        local moved = total - (self.lastBook[category] or 0)
        if moved > 0 then earned = earned + moved else spent = spent - moved end
        self.lastBook[category] = total
    end
    local samples = self.samples
    samples[#samples + 1] = { at = MarketplaceSystem:now(), balance = PlayerManager:credits(), earned = earned, spent = spent }
    if #samples > self.keep then table.remove(samples, 1) end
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

---The samples, the oldest first.
---@return PlayerFinanceSample[]
function PlayerFinancesSystem:history()
    return self.samples
end

return PlayerFinancesSystem()
