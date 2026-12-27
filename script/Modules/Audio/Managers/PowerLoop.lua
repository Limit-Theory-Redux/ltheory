local SoundBoard = require("Modules.Audio.Managers.SoundBoard")

---A lasting sound that follows a power, as an engine's does: power opens its highs and brings it up, and closes it
---again; its pitch hardly moves, for a slowing pitch sounds like a tape that stops. Without power it is silent and
---takes no voice.
---@class PowerLoop
---@overload fun(self: PowerLoop, name: string, group: MixGroup, config: PowerLoopConfig): PowerLoop class internal
---@overload fun(name: string, group: MixGroup, config: PowerLoopConfig): PowerLoop class external
local PowerLoop = Class("PowerLoop", function(self, name, group, config)
    self.name, self.group, self.config = name, group, config
    -- How far it is open: 0 closed, 1 at the second point of `muffle` and `pitch`, 2 at the third.
    self.open = 0
    self.voice = 0
end)

---@class PowerLoopConfig
---@field gain number dB when open
---@field rise number Seconds it takes to open by two thirds, and to close
---@field fall number
---@field muffle number[] The highest frequency heard, from closed to open
---@field pitch number[]
---@field quiet number How many dB it is down when closed

local SILENT = 0.004 -- open less than this it is stopped

---The value of a list of points at `x`, 0 for the first.
---@param points number[]
---@param x number
---@param ratio boolean Whether it goes from one to the next by equal ratios
---@return number
local function along(points, x, ratio)
    local last = #points - 1
    if x >= last then return points[last + 1] end
    local i = math.floor(x)
    local a, b, t = points[i + 1], points[i + 2], x - i
    if ratio then return a * (b / a) ^ t end
    return a + (b - a) * t
end

---Follows `power` for `dt` seconds and sounds accordingly.
---@param power number 0 to 1, or on to 2 with a third point
---@param dt number
---@param pos Position
---@param gain number|nil dB on top
---@param pitch number|nil Times this
---@param reach number|nil
function PowerLoop:follow(power, dt, pos, gain, pitch, reach)
    local config = self.config
    local time = power > self.open and config.rise or config.fall
    self.open = self.open + (power - self.open) * (1 - math.exp(-dt / time))
    if power <= 0 and self.open < SILENT then return self:stop() end

    local open = self.open
    local shut = 1 - math.min(1, open)
    local level = config.gain - config.quiet * shut * shut + (gain or 0)
    local turn = along(config.pitch, open, false) * (pitch or 1)
    if self.voice == 0 then
        self.voice = SoundBoard:start(self.name, self.group, pos, level, turn, reach)
    end
    SoundBoard:change(self.voice, pos, level, turn, along(config.muffle, open, true))
end

---@param fadeS number|nil
function PowerLoop:stop(fadeS)
    SoundBoard:stop(self.voice, fadeS or 0.2)
    self.voice, self.open = 0, 0
end

return PowerLoop
