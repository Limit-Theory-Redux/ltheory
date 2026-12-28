local Commissions = require("Modules.Factions.Managers.Commissions")
local QuickProfiler = require("Shared.Tools.QuickProfiler")

-- Design: doc/script/careers.md ("In a realm's service")

---The clock of the captains in a realm's service (`Commissions`): every `tickS` it looks at each commission here and
---passes the player's orders on (`PlayerCommission`), and every `signUpS` independent captains take service.
---@class CommissionSystem
---@overload fun(self: CommissionSystem): CommissionSystem class internal
---@overload fun(): CommissionSystem class external
local CommissionSystem = Class("CommissionSystem", function(self)
    self.config = Config.game.commissions
    self.profiler = QuickProfiler("CommissionSystem", false, false)
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end)

---The next frame looks (another system, a loaded game); the first volunteers come a while later.
function CommissionSystem:clear()
    self.untilTick, self.untilSignUp = 0, self.config.signUpS / 2
end

function CommissionSystem:tick()
    for _, commission in ipairs(Commissions:all()) do
        if commission.data:isOpen() then Commissions:review(commission.project, commission.data) end
    end
    require("Modules.Player.Managers.PlayerCommission"):tick()
end

---@param e EventData
function CommissionSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick, self.untilSignUp = self.untilTick - dt, self.untilSignUp - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.config.tickS
    self.profiler:start()
    self:tick()
    if self.untilSignUp <= 0 then
        self.untilSignUp = self.config.signUpS
        Commissions:signUp()
    end
    self.profiler:stop()
end

return CommissionSystem()
