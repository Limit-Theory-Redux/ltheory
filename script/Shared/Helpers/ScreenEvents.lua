-- What the player does on the game's screens and what the screens show: a click, another tab, the map that opens, an
-- order given to ships, a card that comes up. The code where it happens reports it once, and listeners are told at
-- once.

---@alias ScreenMoment "click"|"confirm"|"back"|"deny"|"tab"|"step"|"menuOpen"|"menuClose"|"mapOpen"|"mapClose"
---|"mapFly"|"pick"|"pickMany"|"orderGo"|"orderAttack"|"orderGuard"|"orderStop"|"contact"|"news"|"typing"

---@class ScreenListener
---@field onMoment fun(self: ScreenListener, moment: ScreenMoment): boolean Whether it answers it
---@field onHover fun(self: ScreenListener, key: any)

---@class ScreenEvents
local ScreenEvents = Class("ScreenEvents", function(self)
    ---@type ScreenListener[]
    self.listeners = {}
end)

---@param listener ScreenListener
---@return fun() unsubscribe
function ScreenEvents:subscribe(listener)
    local listeners = self.listeners
    listeners[#listeners + 1] = listener
    return function()
        for i, other in ipairs(listeners) do
            if other == listener then return table.remove(listeners, i) end
        end
    end
end

---@param moment ScreenMoment
---@return boolean answered Whether a listener answers it
function ScreenEvents:report(moment)
    local answered = false
    for _, listener in ipairs(self.listeners) do
        answered = listener:onMoment(moment) or answered
    end
    return answered
end

---The mouse is over something that can be clicked: every frame, with what tells it from the others.
---@param key any
function ScreenEvents:hover(key)
    for _, listener in ipairs(self.listeners) do listener:onHover(key) end
end

return ScreenEvents()
