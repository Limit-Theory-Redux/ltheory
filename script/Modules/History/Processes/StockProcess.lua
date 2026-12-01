local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Items = require("Shared.Registries.Items")

-- Design: doc/script/history.md

---History's goods (`HistoryProcess`): every station's stock of every item, its rate over a spell
---(averaged with the spells before by `smoothing`: what its lines make and use, and what ships bring
---and take), and over a step each stock moved by its rate, between none and `capFactor` times the
---most the station has held of it in any spell (its lines stop when their outputs pile up, and a
---station buys an input only up to its target). Without it a step would move credits for sales whose
---goods never moved, and a shipyard would build no hulls over a step for the fleets to buy.
---A shipyard's hull rate leaves out the hulls the factions bought (`SpawnerSystem.hullsSold`), and its
---hulls are bounded by what it builds over the step rather than by what it held: the fleet process
---buys them as the game would have.
---@class StockProcess: HistoryProcess
local StockProcess = Class("StockProcess", function(self)
    self.name = "stock"
    self.smoothing = 0.5
    self.capFactor = 1.25
    ---@type table<string, number> "station:item" -> units a second
    self.rates = {}
    ---@type table<string, number> "station:item" -> the most held in any spell
    self.most = {}
end)

---@param state table
function StockProcess:restrict(state)
    local stock = {}
    local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
    local hullId = Items.Constructs["ShipHull,Solo"].id
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local entity = station.entity
        local inventory = Registry:hasEntity(entity) and entity:get(Economy.Inventory)
        if inventory then
            -- The items it holds, and a shipyard's hulls even when it holds none (an empty stock has
            -- no entry, and the hulls it builds over a step would never be).
            local items = {}
            for itemId in pairs(inventory:getInventory()) do items[itemId] = true end
            if station.kind == "Shipyard" then items[hullId] = true end
            for itemId in pairs(items) do
                local key = entity.id .. ":" .. itemId
                local count = InventoryManager:count(inventory, itemId)
                stock[key] = { station = entity.id, item = itemId, count = count }
                if itemId == hullId then stock[key].sold = SpawnerSystem.hullsSold[entity.id] or 0 end
                self.most[key] = math.max(self.most[key] or 0, count)
            end
        end
    end
    state.stock = stock
end

---@param before table
---@param after table
---@param seconds number
function StockProcess:measure(before, after, seconds)
    if seconds <= 0 then return end
    for key, entry in pairs(after.stock) do
        local start = before.stock[key]
        local sold = (entry.sold or 0) - (start and start.sold or 0)
        local rate = (entry.count - (start and start.count or 0) + sold) / seconds
        local prior = self.rates[key]
        self.rates[key] = prior and (prior * self.smoothing + rate * (1 - self.smoothing)) or rate
    end
end

---@param state table
---@param seconds number
function StockProcess:project(state, seconds)
    for key, entry in pairs(state.stock) do
        local cap = (self.most[key] or entry.count) * self.capFactor
        -- Hulls are bought as they are built: over a step a yard's hulls may come to all it builds in
        -- it, for the fleet process to buy; the yard's line stops by itself when they pile up.
        if entry.sold then cap = math.max(cap, entry.count + math.max(0, self.rates[key] or 0) * seconds) end
        local moved = entry.count + (self.rates[key] or 0) * seconds
        entry.target = math.floor(math.max(0, math.min(math.max(cap, entry.count), moved)))
    end
end

---@param state table
function StockProcess:lift(state)
    for _, entry in pairs(state.stock) do
        local station = entry.target and Registry:getEntityById(entry.station)
        local inventory = station and station:get(Economy.Inventory)
        if inventory then
            local now = InventoryManager:count(inventory, entry.item)
            local delta = entry.target - entry.count
            -- The stock moves by the step's change from what the spell left (what has changed since,
            -- in this frame, stays).
            if delta > 0 then
                InventoryManager:add(inventory, entry.item, delta)
            elseif delta < 0 then
                InventoryManager:remove(inventory, entry.item, math.min(now, -delta))
            end
        end
    end
end

return StockProcess
