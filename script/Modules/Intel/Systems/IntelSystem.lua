local QuickProfiler = require("Shared.Tools.QuickProfiler")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local IntelDefs = require("Shared.Definitions.IntelDefs")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
local Salvage = require("Modules.Salvage.Components")
local WreckLogs = require("Modules.Salvage.Managers.WreckLogs")
local ScanReads = require("Modules.Sensors.Managers.ScanReads")
local IntelStore = require("Modules.Intel.Managers.IntelStore")
local IntelSources = require("Modules.Intel.Managers.IntelSources")

-- Design: doc/script/intel.md

---Gathers the player's intel as it happens: the log of a wreck they examine or scan in full, the black box
---their first cut into one takes out, an enemy's station they survey; and every `IntelDefs.Sighting.tickS`
---the battles and fleets their ship sees, unless it is docked. Runs at PreSim while the player has a ship.
---@class IntelSystem
local IntelSystem = Class("IntelSystem", function(self)
    self.profiler = QuickProfiler("IntelSystem", false, false)
    self.untilLook = 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("Examined", function(e) self:onExamined(e) end)
    WorldEvents:subscribe("Scanned", function(e)
        if e.level >= ScanReads.Full then self:onExamined(e) end
    end)
    WorldEvents:subscribe("Salvaged", function(e) self:onSalvaged(e) end)
    WorldEvents:subscribe("Discovered", function(e) self:onDiscovered(e) end)
end)

---A wreck whose log the player's ship can read now, from beside it or by a full scan.
---@param e { by: Entity, entity: Entity }
function IntelSystem:onExamined(e)
    if e.by == PlayerManager:getShip() and e.entity:get(Salvage.Wreck) and not WreckLogs.isLocked(e.entity) then
        IntelSources.fromWreck(e.entity, "log")
    end
end

---@param e { by: Entity, entity: Entity }
function IntelSystem:onSalvaged(e)
    if e.by == PlayerManager:getShip() and IntelSources.holdsBox(e.entity) then
        IntelSources.fromWreck(e.entity, "box")
    end
end

---@param e { what: string, how: string, level: integer, entity: Entity|nil }
function IntelSystem:onDiscovered(e)
    local ship = PlayerManager:getShip()
    if ship and e.what == "station" and e.entity and (e.how == "survey" or e.how == "docked")
        and e.level >= DiscoveryDefs.Level.Surveyed then
        IntelSources.fromStation(e.entity, ship)
    end
end

---@param e EventData
function IntelSystem:onPreSim(e)
    self.untilLook = self.untilLook - e:deltaTime()
    if self.untilLook > 0 then return end
    self.untilLook = IntelDefs.Sighting.tickS
    local ship = PlayerManager:getShip()
    if not ship then return end
    self.profiler:start()
    IntelStore:update()
    if not PlayerDockingSystem:isDocked() then IntelSources.look(ship) end
    self.profiler:stop()
end

return IntelSystem()
