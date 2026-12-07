local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Docking = require("Modules.Docking.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

-- Design: doc/script/economy.md

---Charges ships for using a station's harbour: a docking fee when a ship docks, and berth rent for
---every hour it stays, both paid by the ship's owner to the station. A ship of another faction than
---the station's pays `foreignFactor` times as much. A ship that can't pay what it owes pays what it
---has. Runs at PreSim every `intervalS`.
---@class HarbourSystem
local HarbourSystem = Class("HarbourSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function HarbourSystem:registerVars()
    self.profiler = QuickProfiler("HarbourSystem", false, false)
    self.intervalS = 5
    self.nextAt = 0
    -- Credits a dock, and an hour berthed.
    self.dockingFee = 25
    self.berthPerHour = 40
    self.foreignFactor = 2
    ---@type table<integer, { station: integer, since: number, paidTo: number }> Ship id -> its stay
    self.stays = {}
end

function HarbourSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---@param e EventData
function HarbourSystem:onPreSim(e)
    local now = MarketplaceSystem:now()
    if now < self.nextAt then return end
    self.nextAt = now + self.intervalS
    self.profiler:start()
    self:update(now)
    self.profiler:stop()
end

---The share of the full fee a ship pays at a station: 1 for its own faction's, `foreignFactor` else.
---@param ship Entity
---@param station Entity
---@return number
function HarbourSystem:rateFor(ship, station)
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local own, theirs = FactionManager:factionOf(ship), FactionManager:factionOf(station)
    return (own and theirs and own == theirs) and 1 or self.foreignFactor
end

---Moves what the ship owes the station, or what it has of it.
---@param ship Entity
---@param station Entity
---@param amount number
---@return number paid
local function charge(ship, station, amount)
    local from, to = AccountManager:accountOf(ship), AccountManager:accountOf(station)
    if not from or not to or from == to then return 0 end
    local paid = math.floor(math.min(amount, AccountManager:balanceOf(ship)))
    if paid > 0 and AccountManager:transfer(from, to, paid, "harbour") then return paid end
    return 0
end

---@param now number Simulated seconds
function HarbourSystem:update(now)
    local seen = {}
    for ship, docking in Registry:iterEntities(Docking.Docking) do
        if docking:getPhase() == Enums.DockingPhase.Docked then
            local stationId = docking:getStation()
            local station = stationId and Registry:getEntityById(stationId)
            if station then
                seen[ship.id] = true
                local stay = self.stays[ship.id]
                local rate = self:rateFor(ship, station)
                if not stay or stay.station ~= stationId then
                    charge(ship, station, self.dockingFee * rate)
                    stay = { station = stationId, since = now, paidTo = now }
                    self.stays[ship.id] = stay
                end
                local due = (now - stay.paidTo) / 3600 * self.berthPerHour * rate
                if due >= 1 then
                    charge(ship, station, due)
                    stay.paidTo = now
                end
            end
        end
    end
    for id in pairs(self.stays) do
        if not seen[id] then self.stays[id] = nil end
    end
end

return HarbourSystem()
