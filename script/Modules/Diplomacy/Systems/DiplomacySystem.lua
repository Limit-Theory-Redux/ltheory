local Config = require("Config.Economy.DiplomacyConfig")
local Registry = require("Core.ECS.Registry")
local Diplomacy = require("Modules.Diplomacy.Managers.Diplomacy")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local LiveEntries = require("Shared.History.LiveEntries")

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end

-- Design: doc/script/diplomacy.md ("In the running game")

---Keeps diplomacy going while the game is played: every `DiplomacyConfig.lookS` agreements that ran out end, and what
---the rest mean here is put into force; every `factsS` the history hears what the player has. Its work goes by the
---agreements there are, never by ships.
---@class DiplomacySystem
---@overload fun(self: DiplomacySystem): DiplomacySystem class internal
---@overload fun(): DiplomacySystem class external
local DiplomacySystem = Class("DiplomacySystem", function(self)
    self.profiler = QuickProfiler("DiplomacySystem", false, false)
    self.sinceLook, self.sinceFacts = 0, 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    ProjectManager:onPaid(function(project, _, amount) Diplomacy.onPaid(project, amount) end)
    WorldEvents:subscribe("Offence", function(e)
        if e.realm and Diplomacy.isPlayers(e.owner) then Diplomacy.attacked(live().factionOf[e.realm.id]) end
    end)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e.record) end)
end)

---A ship of a realm the player has a truce with was destroyed by one of theirs.
---@param record table|nil
function DiplomacySystem:onShipLost(record)
    local model = Diplomacy.model()
    local killer = record and record.killer
    if not model or not model.truces or next(model.truces) == nil or not killer or not record.faction then return end
    if not Registry:hasEntity(killer) then return end
    if not Diplomacy.isPlayers(require("Modules.Factions.Systems.LawSystem"):offenderOf(killer)) then return end
    Diplomacy.attacked(live().factionOf[record.faction.id])
end

---@param e EventData
function DiplomacySystem:onPreSim(e)
    local dt = e:deltaTime()
    self.sinceLook, self.sinceFacts = self.sinceLook + dt, self.sinceFacts + dt
    if self.sinceLook < Config.lookS then return end
    self.sinceLook = 0
    local model = Diplomacy.model()
    if not model or live():yearUnderWay() then return end
    self.profiler:start()
    if self.sinceFacts >= Config.factsS then
        self.sinceFacts = 0
        Diplomacy.update()
    elseif model.accords then
        model.accords.ahead = live().elapsed / live().config.yearS
    end
    Diplomacy.whenDone()
    local from, game = #model.events, live().game
    model:process("accord"):expire(model)
    LiveEntries.stamp(model, from, game and game.playTime)
    Diplomacy.sync()
    Diplomacy.watchOwed()
    self.profiler:stop()
end

---The game is in a system (its factions are linked to the history's).
function DiplomacySystem:enter()
    Diplomacy.enter()
    self.sinceLook, self.sinceFacts = Config.lookS, Config.factsS
end

---The game ended, or another starts.
function DiplomacySystem:clear()
    Diplomacy.clear()
    self.sinceLook, self.sinceFacts = 0, 0
end

return DiplomacySystem()
