local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

-- Its size and the room between two letters, as shares of the window's height.
local SIZE, SPACING = 0.022, 0.0069
-- It breathes between these strengths, a breath in so many seconds.
local FAINT, CLEAR, BREATH = 0.45, 0.95, 4

local ink, outline, halo = Color(1, 1, 1, 1), Color(0, 0, 0, 0.6), Color(0, 0, 0, 0.6)

---A line that says which press goes on, in widely spaced letters, breathing slowly.
---@class PromptLine
---@overload fun(self: PromptLine, text: string): PromptLine class internal
---@overload fun(text: string): PromptLine class external
local PromptLine = Class("PromptLine", function(self, text)
    self:say(text)
end)

---Changes what it says.
---@param text string
function PromptLine:say(text)
    if self.text == text then return end
    self.text, self.letters, self.at, self.h = text, {}, {}, nil
    for i = 1, #text do self.letters[i] = text:sub(i, i) end
end

---Lays it out for a window of `h` pixels.
---@private
function PromptLine:layout(h)
    if self.h == h then return end
    self.h = h
    self.font = Cache.Font(Style.Font.Medium, math.floor(SIZE * h + 0.5))
    -- Each letter's place: the width of the line before it, and the room between the letters.
    local gap = SPACING * h
    for i = 1, #self.text do
        self.at[i] = (i > 1 and self.font:getSize2(self.text:sub(1, i - 1)).x or 0) + (i - 1) * gap
    end
    self.width = self.font:getSize2(self.text).x + (#self.text - 1) * gap
end

---Draws it into the current pass, its middle at `x` and its letters' foot at `y`, pixels.
---@param h number The window's height
---@param seconds number Since it came
---@param alpha number
function PromptLine:draw(x, y, h, seconds, alpha)
    if alpha <= 0.002 then return end
    self:layout(h)
    local breath = 0.5 - 0.5 * math.cos(2 * math.pi * seconds / BREATH)
    local a = alpha * (CLEAR + (FAINT - CLEAR) * breath)
    local c = Style.Color.Ink
    ink.r, ink.g, ink.b, ink.a = c.r, c.g, c.b, a
    outline.a, halo.a = 0.6 * a, 0.6 * a
    local left = x - self.width / 2
    for i, letter in ipairs(self.letters) do
        if letter ~= " " then
            self.font:drawOutlined(letter, math.floor(left + self.at[i] + 0.5), math.floor(y + 0.5), ink, outline, halo)
        end
    end
end

return PromptLine
