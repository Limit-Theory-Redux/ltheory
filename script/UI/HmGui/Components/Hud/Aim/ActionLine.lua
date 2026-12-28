-- The action line, beside the reticle (the `action` HUD feed, PlayerActions): the one thing the player
-- can do now or is doing, the same way for every system. A thing and one value of it; under them its key
-- in a cap (round for a key to hold) and what it does, until the player knows it, with what holding it does
-- when that is something else; and a thin line for how far it has come. Amber when it can't go on.
-- Drawn round the painter's anchor, the left end of the first line, in 1080p pixels.

local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

local ActionLine = {}

local HUD, PALE, WHITE = Style.STYLE.hud, Style.STYLE.pale, Style.STYLE.white
local WARN = { 1, 0.67, 0.2 }
local TEXT = { size = 17, gap = 9 }
local HINT = { size = 14, y = 27, cap = 20, pad = 6, gap = 8, also = 20 }
local BAR = { y = 8, w = 120, h = 2 }

--- The key's cap with its left edge at x, round y: its width.
---@param p table a HudPainter
---@return number
local function drawCap(p, key, hold, x, y)
    local w = math.max(HINT.cap, p.textWidth(key, HINT.size) + 2 * HINT.pad)
    local h = HINT.cap / 2
    if hold and w == HINT.cap then
        p.arc(HUD, 0.8, 1.2, x + h, y, h, 0, 360)
    else
        p.polyline(HUD, 0.8, 1.2, { { x, y - h }, { x + w, y - h }, { x + w, y + h }, { x, y + h }, { x, y - h } })
    end
    p.text(key, x + w / 2, y + 5, HINT.size, WHITE, 1, "center")
    return w
end

--- Draws the line (see the file).
---@param p table a HudPainter, begun and anchored
---@param action HudActionFeed
function ActionLine.render(p, action)
    local x = 0
    if action.text then
        p.text(action.text, x, 0, TEXT.size, action.warn and WARN or WHITE, 1)
        x = x + p.textWidth(action.text, TEXT.size) + TEXT.gap
    end
    if action.value then p.text(action.value, x, 0, TEXT.size, PALE, 0.9) end
    if action.progress then
        p.rect(HUD, 0.25, 0, BAR.y, BAR.w, BAR.h)
        if action.progress > 0 then p.rect(HUD, 1, 0, BAR.y, BAR.w * math.min(1, action.progress), BAR.h) end
    end
    if action.verb then
        local y = action.text and HINT.y or 0
        local left = action.key and drawCap(p, action.key, action.hold, 0, y - 5) + HINT.gap or 0
        local verb = action.hold and "hold to " .. action.verb or action.verb
        p.text(verb, left, y, HINT.size, PALE, 0.9)
        if action.heldVerb and action.key then
            left = left + p.textWidth(verb, HINT.size) + HINT.also
            left = left + drawCap(p, action.key, true, left, y - 5) + HINT.gap
            p.text("hold to " .. action.heldVerb, left, y, HINT.size, PALE, 0.9)
        end
    end
end

return ActionLine
