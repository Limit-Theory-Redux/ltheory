-- Keeps the window hidden while the app starts, so that it shows with a picture in it. The first frames
-- make pipelines and textures and take long; a few of them are drawn before the window shows.

local StartupWindow = {}

-- The frames drawn before the window shows. More than the renderer keeps in flight, so the first ones have
-- reached the screen.
local HIDDEN_FRAMES = 10
-- ..and those after it until the app counts as ready: a change to fullscreen is through by then.
local SETTLE_FRAMES = 5

---@type string|nil the line logged once the app is ready; nil when nothing is held
local readyLine
local frames = 0

---Hides the window until the app has drawn its first frames. For an app's `onInit`.
---@param line string logged once the window shows
function StartupWindow.hold(line)
    readyLine, frames = line, 0
    Window:setHeld(true)
end

---Counts a frame; call once a frame.
function StartupWindow.frame()
    if not readyLine then return end
    frames = frames + 1
    if frames == HIDDEN_FRAMES then Window:setHeld(false) end
    if frames == HIDDEN_FRAMES + SETTLE_FRAMES then
        Log.Info("%s", readyLine)
        readyLine = nil
    end
end

return StartupWindow
