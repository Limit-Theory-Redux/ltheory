local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local TEXT = "PRESS ANY KEY TO CONTINUE"
-- Its size and the room between two letters, as shares of the window's height.
local SIZE, SPACING = 0.0165, 0.0052
-- It breathes between these strengths, a breath in so many seconds.
local FAINT, CLEAR, BREATH = 0.45, 0.9, 4

local ink = Color(1, 1, 1, 1)

---The line under the logo on the splash, in widely spaced capitals.
---@class IntroPrompt
---@overload fun(self: IntroPrompt): IntroPrompt class internal
---@overload fun(): IntroPrompt class external
local IntroPrompt = Class("IntroPrompt", function(self)
    self.letters, self.at = {}, {}
    for i = 1, #TEXT do self.letters[i] = TEXT:sub(i, i) end
end)

---Lays it out for a window of `h` pixels.
---@private
function IntroPrompt:layout(h)
    if self.h == h then return end
    self.h = h
    self.font = Cache.Font(Style.Font.Medium, math.floor(SIZE * h + 0.5))
    -- Each letter's place: the width of the line before it, and the room between the letters.
    local gap = SPACING * h
    for i = 1, #TEXT do
        self.at[i] = (i > 1 and self.font:getSize2(TEXT:sub(1, i - 1)).x or 0) + (i - 1) * gap
    end
    self.width = self.font:getSize2(TEXT).x + (#TEXT - 1) * gap
end

---Draws it into the current pass, its middle at `x` and its letters' foot at `y`, pixels.
---@param h number the window's height
---@param seconds number since it came
---@param alpha number
function IntroPrompt:draw(x, y, h, seconds, alpha)
    if alpha <= 0.002 then return end
    self:layout(h)
    local breath = 0.5 - 0.5 * math.cos(2 * math.pi * seconds / BREATH)
    local c = Style.Color.Ink
    ink.r, ink.g, ink.b, ink.a = c.r, c.g, c.b, alpha * (CLEAR + (FAINT - CLEAR) * breath)
    local left = x - self.width / 2
    for i = 1, #self.letters do
        if self.letters[i] ~= " " then
            self.font:draw(self.letters[i], math.floor(left + self.at[i] + 0.5), math.floor(y + 0.5), ink)
        end
    end
end

return IntroPrompt
