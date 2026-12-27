local SoundBoard = require("Modules.Audio.Managers.SoundBoard")
local PowerLoop = require("Modules.Audio.Managers.PowerLoop")

---The sounds of the screens: data that streams, for every moment `ScreenEvents` tells of, and a quiet stream that
---goes on behind an open screen. What happens within one frame makes one sound, that of the highest rank: a click
---that opens the map is the map that opens. Levels and ranks: `Config.audio.mix.screens`.
---@class ScreenSound: ScreenListener
---@overload fun(self: ScreenSound): ScreenSound class internal
---@overload fun(): ScreenSound class external
local ScreenSound = Class("ScreenSound", function(self)
    self.now = 0
    -- The screens are heard from no place.
    self.pos = Position(0, 0, 0)
    ---@type string|nil What is heard at the end of this frame
    self.due = nil
    ---@type table<string, number> When each moment was heard last
    self.heardAt = {}
    -- What the mouse is over: at the end of the last frame, and so far in this one.
    self.over, self.overNow = nil, nil
    self.stream = PowerLoop("ScreenStream", MixGroup.Interface, Config.audio.mix.screens.stream)
end)

---@param moment ScreenMoment|"hover"
---@return boolean answered False while the sounds aren't ready
function ScreenSound:onMoment(moment)
    local moments = Config.audio.mix.screens.moments
    local config = moments[moment]
    if not config or not SoundBoard:ready() then return false end
    if not self.due or config.rank > moments[self.due].rank then self.due = moment end
    return true
end

---@param key any
function ScreenSound:onHover(key)
    self.overNow = key
end

---Once a frame. It goes by real time: screens are used while the game is paused.
---@param open boolean Whether a screen is open
---@param now number Seconds
function ScreenSound:update(open, now)
    local dt = math.min(now - self.now, 0.1)
    self.now = now
    if self.overNow ~= nil and self.overNow ~= self.over then self:onMoment("hover") end
    self.over, self.overNow = self.overNow, nil

    local due = self.due
    if due then
        self.due = nil
        local config = Config.audio.mix.screens.moments[due]
        if self.now - (self.heardAt[due] or -math.huge) >= (config.every or 0) then
            self.heardAt[due] = self.now
            SoundBoard:play(config.sound, MixGroup.Interface, 0, self.pos, config.gain)
        end
    end
    self.stream:follow(open and 1 or 0, dt, self.pos)
end

return ScreenSound
