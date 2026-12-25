local HudElement = require("UI.HmGui.Components.Hud.HudElement")

---When a panel over the flight view shows: while it has news and the HUD's popup time after
---(`GameState.ui.hudPopupTime`), fading in and out as the HUD's popups do. News is any change of what the
---panel says, told as a short text of the facts that matter: a distance counting down is none.
---@class PanelNews
---@field alpha number How much the panel shows, 0..1
---@overload fun(self: PanelNews): PanelNews class internal
---@overload fun(): PanelNews class external
local PanelNews = Class("PanelNews", function(self)
    self:clear()
end)

---Forgets what the panel said: whatever it says next is news.
function PanelNews:clear()
    self.said, self.saidAt, self.at, self.alpha = nil, 0, nil, 0
end

---Follows what the panel says and gives how much it shows. Call each frame the panel could be drawn.
---@param says string The facts it tells now
---@param hold boolean|nil It shows whatever its news: something in it is under way, or the player needs it
---@param now number|nil Seconds, the engine's time when not given
---@return number alpha 0..1
function PanelNews:update(says, hold, now)
    now = now or Engine:getTime()
    local dt = math.max(0, now - (self.at or now))
    self.at = now
    if hold or says ~= self.said then self.said, self.saidAt = says, now end
    local age, stays = now - self.saidAt, GameState.ui.hudPopupTime
    if age <= stays then
        self.alpha = math.min(1, self.alpha + dt / HudElement.FADE_IN)
    else
        self.alpha = math.min(self.alpha, math.max(0, 1 - (age - stays) / HudElement.FADE_OUT))
    end
    return self.alpha
end

return PanelNews
