local Component = require("Core.ECS.Component")

---@class LightEffectComponent: Component
---@overload fun(duration: number, fadeOutDuration: number|nil, kind: string|nil): LightEffectComponent
local LightEffectComponent = Subclass("LightEffectComponent", Component, function(self, duration, fadeOutDuration, kind)
    self:setComponentName("LightEffect")
    self.duration = math.max(0, duration or 0)
    self.remaining = self.duration
    self.fadeOutDuration = math.max(0, fadeOutDuration or self.duration)
    self.kind = kind or "transient"
    self.baseDim = nil
    -- Seconds its light lasts, fading from the first, when what else it shows lasts longer (nil: `fadeOutDuration`).
    self.lightS = nil
    -- Seconds what it shows was to last, and over how many it fades out instead, once it is cut short (`endWithin`).
    self.wholeS = nil
    self.leavesS = nil
    -- Game units a second it moves at (nil: it stays put).
    self.velocity = nil
end)

---@return number
function LightEffectComponent:getRemaining()
    return self.remaining
end

---@return number
function LightEffectComponent:getDuration()
    return self.duration
end

---How long what it shows was to last, however soon it ends.
---@return number
function LightEffectComponent:getWholeDuration()
    return self.wholeS or self.duration
end

---Cuts it short: it fades out within `seconds`, its age as it was.
---@param seconds number
function LightEffectComponent:endWithin(seconds)
    if self.remaining <= seconds then return end
    self.wholeS = self:getWholeDuration()
    self.duration = self.duration - self.remaining + seconds
    self.remaining, self.leavesS = seconds, seconds
end

---The share of it left to show while it fades out early, 1 otherwise.
---@return number
function LightEffectComponent:getLeft()
    return self.leavesS and math.max(0, self.remaining / self.leavesS) or 1
end

return LightEffectComponent
