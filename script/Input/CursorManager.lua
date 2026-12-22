--- CursorManager — centralized cursor visibility and grab mode control.
--- All cursor state changes should go through this manager to prevent conflicts
--- between camera controllers, UI, maps, and game states.
---
--- It also picks the cursor's look each frame (`update`). The game's own
--- cursors are hardware cursors made from the PNG strips in
--- res/tex2d/cursor/ (tools/cursors/make_cursors.js draws them):
---
---   pointer   the default: a slim teardrop leaning up and left
---   interact  over something that reacts to the mouse: a moon rises on the
---             pointer's axis, under its round base
---   busy      a build or loading screen: the moon starts to orbit the base,
---             passing behind the pointer, and settles back when done
---   target    steering in flight: a crosshair
---   text      over an editable text field: an I-beam
---   blank     hidden (flying, first person): a clear image
---
--- Hidden is a look, not the window's cursor switched off: switching the
--- system cursor off and on again with a custom cursor set left it hidden
--- on Windows (Space in flight and the pause menu showed nothing). So
--- while the game's cursors are in use the window's cursor stays on, and
--- `update` re-asserts that every frame (code that sets Input visibility
--- directly can't leave it off).
---
--- Code asks for a look with `want` (each frame it applies); busy comes
--- from `update`'s caller. GameState.ui.cursorStyle System uses the
--- operating system's cursors for the same looks instead.
---@class (exact) CursorManager
local CursorManager = {}

local currentVisible = true
local currentGrabMode = CursorGrabMode.None

-- How long a `want` lasts without being asked again: a frame or two, so
-- a request from the sim (which can skip a frame) doesn't flicker.
local WANT_HOLD = 0.1
local MOON_RISE = 0.12  -- seconds for the moon to rise (or set)
local ORBIT_IN = 0.12   -- seconds for the orbit to fade in (or out)
local TURN = 1.6        -- seconds a full orbit takes

-- The strips: name, frames, click point at 1x
local STRIPS = {
    pointer = { "meridian_pointer", 1, 4, 3 },
    moon = { "meridian_moon", 6, 4, 3 },
    orbitIn = { "meridian_orbit_in", 4, 4, 3 },
    busy = { "meridian_busy", 32, 4, 3 },
    target = { "meridian_target", 1, 16, 16 },
    text = { "meridian_text", 1, 16, 16 },
    blank = { "meridian_blank", 1, 0, 0 },
}

-- The system cursor for each look
local SYSTEM_ICON = {
    pointer = CursorIcon.Default,
    interact = CursorIcon.Pointer,
    busy = CursorIcon.Progress,
    target = CursorIcon.Crosshair,
    text = CursorIcon.Text,
}

---@type table<integer, table<string, integer>>|nil first image id of each strip, by size (32, 64)
local images = nil
local clock = 0
---@type table<string, number>
local wantedAt = {}
local moon = 0      -- 0 (set) to 1 (risen)
local orbitIn = 0   -- 0 (no orbit) to 1 (the orbit drawn)
local turn = 0      -- how far round the orbit the moon is, 0 (at rest) to 1

--- Set cursor visibility and grab mode in one call
---@param visible boolean
---@param grabMode integer CursorGrabMode value
function CursorManager:set(visible, grabMode)
    -- With the game's cursors, hidden is the clear image (`update`); with
    -- the system's, the window's cursor goes off
    currentVisible = visible
    Input:setCursorVisible(visible or self:usesOwnCursors())
    if grabMode ~= currentGrabMode then
        GameState.render.gameWindow:cursor():setGrabMode(grabMode)
        currentGrabMode = grabMode
    end
end

--- Convenience: free cursor (visible, no grab)
function CursorManager:free()
    self:set(true, CursorGrabMode.None)
end

--- Convenience: confined cursor (visible, confined to window)
function CursorManager:confined()
    self:set(true, CursorGrabMode.Confined)
end

--- Convenience: flying cursor (hidden, confined to window). The chase
--- camera steers by the mouse's movement and needs no pointer on screen;
--- confined rather than locked, so the movement reads as it always has.
function CursorManager:flying()
    self:set(false, CursorGrabMode.Confined)
end

--- Convenience: locked cursor (hidden, locked for FPS-style input)
function CursorManager:locked()
    self:set(false, CursorGrabMode.Locked)
end

---@return boolean
function CursorManager:isVisible()
    return currentVisible
end

---@return integer
function CursorManager:getGrabMode()
    return currentGrabMode
end

--- Whether the game's own cursor images are in use (not the system's).
---@return boolean
function CursorManager:usesOwnCursors()
    return images ~= nil and GameState.ui.cursorStyle ~= Enums.CursorStyles.System
end

--- Load the game's cursors (once the window is up).
function CursorManager:init()
    images = {}
    for _, size in ipairs({ 32, 64 }) do
        local k = size == 64 and 2 or 1
        ---@type table<string, integer>
        local ids = {}
        for key, strip in pairs(STRIPS) do
            ids[key] = Window:addCursorImages(string.format("cursor/%s_%d", strip[1], size), strip[2],
                strip[3] * k, strip[4] * k)
        end
        images[size] = ids
    end
end

--- Ask for a look this frame: "interact", "target" or "text". The
--- strongest asked for wins: text, then interact, then target.
---@param look "interact"|"target"|"text"
function CursorManager:want(look)
    wantedAt[look] = clock
end

---@param look string
---@return boolean
local function wanted(look)
    local at = wantedAt[look]
    return at ~= nil and clock - at <= WANT_HOLD
end

---@param value number
---@param goal number
---@param step number
---@return number
local function toward(value, goal, step)
    if value < goal then return math.min(goal, value + step) end
    return math.max(goal, value - step)
end

--- Pick this frame's cursor and move its moon along.
---@param dt number seconds since the last frame
---@param busy boolean whether the game is working (a build, a loading screen)
function CursorManager:update(dt, busy)
    clock = clock + dt
    -- The UI's buttons and rows ask for the mouse: something reacts to it
    if Gui:isMouseOverAny(FocusType.Mouse) then self:want("interact") end

    local look = "pointer"
    if busy then
        look = "busy"
    elseif wanted("text") then
        look = "text"
    elseif wanted("interact") then
        look = "interact"
    elseif wanted("target") then
        look = "target"
    end

    -- The moon: risen for interact and busy; once busy it orbits, and when
    -- the work is done it finishes the turn and the orbit fades
    local orbiting = turn > 0
    if busy then
        if moon < 1 then
            moon = toward(moon, 1, dt / MOON_RISE)
        elseif orbitIn < 1 then
            orbitIn = toward(orbitIn, 1, dt / ORBIT_IN)
        else
            turn = (turn + dt / TURN) % 1
        end
    elseif orbiting then
        turn = turn + dt / TURN
        if turn >= 1 then turn = 0 end
    elseif orbitIn > 0 then
        orbitIn = toward(orbitIn, 0, dt / ORBIT_IN)
    elseif look == "text" or look == "target" then
        moon = 0
    else
        moon = toward(moon, look == "interact" and 1 or 0, dt / MOON_RISE)
    end

    local cursor = Window:cursor()
    -- This manager owns visibility: whatever set it straight on Input
    -- since (a pause, a camera) is put back to what it last asked for
    local own = self:usesOwnCursors()
    Input:setCursorVisible(currentVisible or own)
    if not own or not images then
        cursor:setImage(-1)
        cursor:setIcon(SYSTEM_ICON[look])
        return
    end

    local ids = images[Window:scaleFactor() >= 1.5 and 64 or 32]
    ---@type integer
    local image
    if not currentVisible and not busy then
        image = ids.blank
    elseif turn > 0 or (busy and orbitIn >= 1) then
        image = ids.busy + math.min(31, math.floor(turn * 32))
    elseif orbitIn > 0 then
        image = ids.orbitIn + math.min(3, math.floor(orbitIn * 4))
    elseif moon > 0 then
        image = ids.moon + math.min(5, math.floor(moon * 6))
    elseif look == "text" or look == "target" then
        image = ids[look]
    else
        image = ids.pointer
    end
    cursor:setImage(image)
end

return CursorManager
