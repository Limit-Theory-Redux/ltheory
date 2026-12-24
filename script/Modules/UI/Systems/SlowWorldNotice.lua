local MapStyle = require("Modules.Map.MapStyle")

local C, F = MapStyle.Color, MapStyle.Font

---Tells the player that the world runs slower than the clock, while the frame rate is too low for full speed
---(`SimPace`): one line at the bottom left of the flight view, under the ship's panel. Drawn immediately (Imm).
--- Design: doc/script/sim-pace.md
local SlowWorldNotice = {}

-- The line's place and size, in pixels of a 1080p window: from the left edge and up from the bottom one, over
-- the build number in the corner.
local X, UP, W, H = 24, 22, 380, 20
-- The speed it has faded in at: just under full speed it is faint, so it doesn't blink.
local WHOLE_AT = 0.9

---@param w number The window's size
---@param h number
---@param speed number The world's speed, 1 the clock's
function SlowWorldNotice.draw(w, h, speed)
    if speed >= 1 then return end
    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    local alpha = math.min(1, (1 - speed) / (1 - WHOLE_AT))
    local x, y, sw, sh = math.floor(X * k), h - math.floor((UP + H) * k), math.floor(W * k), math.floor(H * k)
    MapStyle.panel(x, y, sw, sh, 0.8 * alpha)
    local ix, iw = x + 10 * k, sw - 20 * k
    MapStyle.text("Low frame rate: the game runs slower", 11, ix, y, iw, sh, C.Ink2, alpha, F.Medium)
    MapStyle.text(string.format("SPEED %.0f%%", 100 * speed), 11, ix, y, iw, sh, C.Warn, alpha, F.Number, 1)
end

return SlowWorldNotice
