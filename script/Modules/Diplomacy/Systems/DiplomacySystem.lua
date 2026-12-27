local Config = require("Config.Economy.DiplomacyConfig")
local Diplomacy = require("Modules.Diplomacy.Managers.Diplomacy")
local QuickProfiler = require("Shared.Tools.QuickProfiler")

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
end)

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end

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
    model:process("accord"):expire(model)
    Diplomacy.sync()
    Diplomacy.watchOwed()
    self.profiler:stop()
end

---The game is in a system (its factions are linked to the history's).
function DiplomacySystem:enter()
    Diplomacy.wars = {}
    self.sinceLook, self.sinceFacts = Config.lookS, Config.factsS
end

return DiplomacySystem()
