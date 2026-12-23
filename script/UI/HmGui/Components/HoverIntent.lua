--- When a hover card (an item's or a name's tooltip) shows, and how opaque.
---
--- A card shown the frame something is hovered and gone the frame it is not
--- flickers when the mouse sweeps across a list: every row it crosses pops a
--- card for a frame or two. Instead a card waits a moment before showing,
--- fades in, and fades out when the mouse leaves; once one is up, moving to
--- another hoverable switches at once (no second wait), and a short gap
--- between rows does not close it.
---
--- Each tooltip keeps its own state (`HoverIntent.new()`) and steps it once a
--- frame with what is hovered now. Whether a card was just up is shared, so
--- moving from an item link to a name link switches at once as well.
local Motion = require("UI.HmGui.Components.Motion")

local HoverIntent = {}

--- Hovered this long before the first card shows, seconds.
HoverIntent.DELAY = 0.15
--- A card closed less than this long ago: the next shows at once.
HoverIntent.WARM = 0.3
--- Nothing hovered for this long before the card starts to fade out.
HoverIntent.GRACE = 0.08
--- Fade in and fade out, seconds.
HoverIntent.FADE_IN = 0.1
HoverIntent.FADE_OUT = 0.1

--- When any card was last up (Motion clock).
local lastShown = -math.huge

---@class (exact) HoverIntentState<T>
---@field shown T|nil the target whose card is drawn, or nil
---@field shownKey string|nil
---@field pendingKey string|nil hovered, waiting out the delay
---@field pendingSince number
---@field lostAt number|nil when the hover left the shown target
---@field alpha number
---@field frame number the Motion clock of the last step

---@generic T
---@return HoverIntentState<T>
function HoverIntent.new()
    return { shown = nil, shownKey = nil, pendingKey = nil, pendingSince = 0, lostAt = nil, alpha = 0, frame = -1 }
end

--- Step `state` with this frame's hovered `target` (nil: none) and its
--- identity `key`. Returns the target to draw a card for (nil: none) and the
--- card's alpha, 0 to 1.
---@generic T
---@param state HoverIntentState<T>
---@param target T|nil
---@param key string|nil
---@return T|nil target
---@return number alpha
function HoverIntent.step(state, target, key)
    local now, dt = Motion.now(), Motion.dt()
    if state.frame == now then return state.shown, state.alpha end
    state.frame = now

    if target ~= nil then
        state.lostAt = nil
        if state.shown ~= nil or now - lastShown < HoverIntent.WARM then
            -- A card is up (or just was): follow the mouse to this one
            state.shown, state.shownKey, state.pendingKey = target, key, nil
        else
            if state.pendingKey ~= key then
                state.pendingKey, state.pendingSince = key, now
            end
            if now - state.pendingSince >= HoverIntent.DELAY then
                state.shown, state.shownKey, state.pendingKey = target, key, nil
                state.alpha = 0
            end
        end
    else
        state.pendingKey = nil
        if state.shown ~= nil and not state.lostAt then state.lostAt = now end
    end

    if state.shown ~= nil then
        if state.lostAt and now - state.lostAt > HoverIntent.GRACE then
            state.alpha = state.alpha - dt / HoverIntent.FADE_OUT
            if state.alpha <= 0 then
                state.shown, state.shownKey, state.lostAt, state.alpha = nil, nil, nil, 0
            end
        else
            state.alpha = math.min(1, state.alpha + dt / HoverIntent.FADE_IN)
        end
        if state.shown ~= nil then lastShown = now end
    end
    return state.shown, state.alpha
end

return HoverIntent
