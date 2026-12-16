--- The HUD steps back when nothing is happening: after a few quiet seconds
--- its panels dim, a while later they hide, and anything that matters
--- brings them back at once (a key or a mouse button, the mouse moving, a
--- hit given or taken, a target). Settings > HUD > Fade when idle turns it
--- off (GameState.ui.hudFade).
---
--- `HudFocus.alpha()` is how opaque the HUD's panels are this frame; the
--- in-game view sets it as the group alpha round them (Gui:setGroupAlpha).
local Motion = require("UI.HmGui.Components.Motion")

local HudFocus = {}

--- Seconds of quiet before the HUD dims, and before it hides
HudFocus.DIM_AFTER = 4
HudFocus.HIDE_AFTER = 10
--- How opaque it is dimmed
HudFocus.DIM = 0.35

--- The buttons that wake it: the keyboard's and the mouse's (Button's
--- first values: the keys, then the mouse buttons)
local LAST_BUTTON = Button.MouseRight + 13

local quiet = 0
local lastTarget = nil

--- Something happened: the HUD comes back at once.
function HudFocus.wake()
    quiet = 0
end

---@return boolean
local function anyPressed()
    for b = 0, LAST_BUTTON do
        if Input:isPressed(b) then return true end
    end
    local d = Input:mouse():delta()
    return d.x * d.x + d.y * d.y > 4
end

--- Step the quiet time (once a frame, before the HUD draws).
---@param game Meridian|nil
---@param busy boolean a panel that is used is open (the drawer, a menu)
function HudFocus.update(game, busy)
    quiet = quiet + Motion.dt()
    local target = game and game.target or nil
    if busy or target ~= nil or target ~= lastTarget or anyPressed() then quiet = 0 end
    lastTarget = target
end

--- How opaque the HUD's panels are now (1 when the setting is off),
--- easing between full, dimmed and hidden.
---@return number
function HudFocus.alpha()
    local want = 1
    if GameState.ui.hudFade then
        if quiet >= HudFocus.HIDE_AFTER then
            want = 0
        elseif quiet >= HudFocus.DIM_AFTER then
            want = HudFocus.DIM
        end
    end
    -- back fast, away slowly
    local half = want > (HudFocus.last or 1) and 0.03 or 0.35
    HudFocus.last = Motion.ease("hudFocus", want, half)
    return HudFocus.last
end

---@type number|nil the alpha last returned
HudFocus.last = nil

return HudFocus
