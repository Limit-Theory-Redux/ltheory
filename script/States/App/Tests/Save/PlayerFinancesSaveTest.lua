-- Saves the player's finances (`PlayerFinancesSystem`, the `player.finances` section) and loads them
-- back: a book by category, moves with items, quantities and parties (one gone before the save), the
-- samples and the hourly net worth. Checks:
-- - after the round trip the book, the moves, the samples and the hourly points are the same, and
--   the section saves to the same bytes;
-- - the book keeps its moves after the load, and a new move joins them (the accounts' section brings
--   the book back without its moves);
-- - a damaged section loads what it can: a move whose item the game no longer has (reported) keeps
--   its credits without the item; a sample, a list or a book entry that isn't what a save writes is
--   dropped.
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SaveFile = require("SaveFile")
local SaveGame = require("Core.Save.SaveGame")
local CoreComponents = require("Modules.Core.Components")
local Finances = require("Modules.Player.Systems.PlayerFinancesSystem")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
local Items = require("Shared.Registries.Items")

---@class PlayerFinancesSaveTest: Application
local PlayerFinancesSaveTest = Subclass("PlayerFinancesSaveTest", Application)

local SECTION = "player.finances"
-- The player's seed, and the parties': the seeds tell them apart after the load.
local PLAYER, STATION, GONE = 2001, 2002, 2003
-- The economy time of the latest sample.
local NOW = 50000

function PlayerFinancesSaveTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("PlayerFinancesSaveTest: FAILED: " .. what, ...)
    end
    return ok
end

---An empty world, begun (`SaveGame.begin`): only what is made after is saved. It generates nothing.
local function beginWorld()
    Registry:clear()
    SaveGame.begin()
    SaveGame.markGenerated()
end

---A saved entity told apart by its seed.
local function saved(name, seed)
    local entity = Entity.Create(name)
    entity:add(CoreComponents.Seed(seed))
    entity:add(CoreComponents.Health(100))
    return entity
end

---The entity id with the seed, or nil.
local function bySeed(seed)
    for entity, cmp in Registry:view(CoreComponents.Seed) do
        if cmp:getSeed() == seed then return entity.id end
    end
    return nil
end

---The seed of the entity with id `id`, or "-".
local function seedOf(id)
    local entity = id and Registry:alive(id)
    local cmp = entity and entity:get(CoreComponents.Seed)
    return cmp and tostring(cmp:getSeed()) or "-"
end

---Fills the player's finances: a book, moves, samples and hourly points.
function PlayerFinancesSaveTest:fill(player, station, gone)
    local moves = {}
    for i = 1, 8 do
        local party = i % 3 == 0 and gone.id or station.id
        moves[i] = { at = NOW - (9 - i) * 30, category = i % 2 == 0 and "purchases" or "sales",
            amount = (i % 2 == 0 and -1 or 1) * (100 + i * 7.5), item = i <= 6 and (i % 2) + 1 or nil,
            quantity = i <= 6 and i * 4 or nil, party = party }
    end
    local samples = {}
    for i = 1, 12 do
        samples[i] = { at = NOW - (12 - i) * 60, balance = 5000 + i * 10, worth = 9000 + i * 25.5, earned = i,
            spent = i / 2, moved = { sales = i * 3, purchases = -i } }
    end
    local hourly = {}
    for i = 1, 5 do hourly[i] = { at = NOW - (5 - i) * 3600 - 720, worth = 8000 + i * 100 } end
    Finances:restore(player.id, { sales = 1500, purchases = -800.5, ships = -2000 }, moves, samples, hourly)
end

---What the finances hold, with entities named by their seeds.
local function snapshot()
    local parts = { "player " .. seedOf(Finances.of) }
    local categories = {}
    for category in pairs(Finances.book) do categories[#categories + 1] = category end
    table.sort(categories)
    for _, category in ipairs(categories) do
        parts[#parts + 1] = string.format("%s %g", category, Finances.book[category])
    end
    for _, m in ipairs(Finances:moves()) do
        parts[#parts + 1] = string.format("move %g %s %g %s %s %s", m.at, m.category, m.amount, tostring(m.item),
            tostring(m.quantity), seedOf(m.party))
    end
    for _, s in ipairs(Finances.samples) do
        parts[#parts + 1] = string.format("sample %g %g %g %g %g %g %g", s.at, s.balance, s.worth, s.earned, s.spent,
            s.moved.sales or 0, s.moved.purchases or 0)
    end
    for _, h in ipairs(Finances.hourly) do parts[#parts + 1] = string.format("hourly %g %g", h.at, h.worth) end
    return table.concat(parts, "\n")
end

local function sectionBytes()
    for _, s in ipairs(SaveGame.collect()) do
        if s.id == SECTION then return SaveFile.encode(s.data) end
    end
    return nil
end

function PlayerFinancesSaveTest:onInit()
    self.passed, self.failed = 0, 0
    SaveGame.loadSchemas()
    local path = Config.paths.files .. "saves/test/finances" .. SaveGame.EXTENSION
    self:check(Items:getDefinition(1) ~= nil and Items:getDefinition(2) ~= nil, "the game has items 1 and 2")
    beginWorld()
    Marketplace.time = NOW
    local player, station = saved("Player", PLAYER), saved("Station", STATION)
    local gone = saved("Gone", GONE)
    self:fill(player, station, gone)
    Registry:destroyEntity(gone)
    local before, bytes = snapshot(), sectionBytes()
    if not self:check(bytes ~= nil, "the finances are saved") then return self:finish() end
    SaveGame.save(path, { info = { name = "finances" } })

    local save, err = SaveGame.read(path)
    if not self:check(save ~= nil, "the save reads: %s", tostring(err)) then return self:finish() end
    beginWorld()
    Finances:reset(nil)
    local ctx = SaveGame.restore(save)
    self:check(#ctx:reportLines() == 0, "the load has nothing to report (%s)", table.concat(ctx:reportLines(), "; "))
    local after = snapshot()
    if not self:check(after == before, "the finances are the same after the load") then
        Log.Warn("PlayerFinancesSaveTest: before\n%s\nafter\n%s", before, after)
    end
    self:check(sectionBytes() == bytes, "the section saves to the same bytes after the load")
    local count = #Finances:moves()
    AccountManager:addMove(Finances.of, "sales", 42, { party = bySeed(STATION) })
    self:check(#Finances:moves() == count + 1, "a move after the load is kept (%d, then %d)", count, #Finances:moves())

    self:checkDamage(path)
    self:finish()
end

---A damaged section: an item the game doesn't have, a sample with a worth that isn't a number,
---hourly points that aren't a list and a book entry that isn't a number.
function PlayerFinancesSaveTest:checkDamage(path)
    local save = SaveGame.read(path)
    local data = save and save.sections[SECTION] and save.sections[SECTION].data
    if not self:check(data ~= nil, "the save reads again") then return end
    data.moves[1].item = "Nowhere.Unobtainium"
    data.samples[2].worth = "rich"
    data.hourly = "every hour"
    data.book.ships = "many"
    beginWorld()
    Finances:reset(nil)
    local ctx = SaveGame.restore(save)
    local lines = table.concat(ctx:reportLines(), "; ")
    self:check(lines:find("Unobtainium", 1, true) ~= nil and not lines:find("did not load", 1, true),
        "the item the game doesn't have is reported, and the section loads (%s)", lines)
    local first = Finances:moves()[1]
    self:check(first ~= nil and first.item == nil and first.amount == data.moves[1].amount and first.quantity ~= nil,
        "the move keeps its credits and quantity without the item")
    self:check(#Finances.samples == #data.samples - 1, "the broken sample is dropped (%d of %d kept)",
        #Finances.samples, #data.samples)
    -- The book comes back with the accounts too (`economy.accounts`): the broken entry leaves it be.
    self:check(#Finances.hourly == 0 and type(Finances.book.ships) == "number",
        "the hourly points that aren't a list and the book entry that isn't a number are dropped")
end

function PlayerFinancesSaveTest:finish()
    Log.Info("PlayerFinancesSaveTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PlayerFinancesSaveTest
