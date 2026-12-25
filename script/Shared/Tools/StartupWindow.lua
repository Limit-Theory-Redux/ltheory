-- Tells when an app has started: its first frames make pipelines and textures and take long, so it counts
-- as ready once a few of them are drawn. An app can keep its window hidden until then, so that it shows
-- with a picture in it.

local StartupWindow = {}

-- Logged once by every app; the launcher waits for it before it closes its splash. The launcher also looks
-- for this text in `States/App/LTheoryRedux.lua`, to know whether the game logs it at all.
local READY_LINE = "LTR_LAUNCHER_READY"

-- The frames drawn before a held window shows. More than the renderer keeps in flight, so the first ones
-- have reached the screen.
local HIDDEN_FRAMES = 10
-- ..and those after it until the app counts as ready: a change to fullscreen is through by then.
local SETTLE_FRAMES = 5

local held = false
local frames = 0

---Hides the window until the app has drawn its first frames. For an app's `onInit`.
function StartupWindow.hold()
    held = true
    Window:setHeld(true)
end

---Whether the window shows (it was never held, or is no longer).
---@return boolean
function StartupWindow.isShown() return not held end

---Counts a frame; call once a frame.
function StartupWindow.frame()
    if frames >= HIDDEN_FRAMES + SETTLE_FRAMES then return end
    frames = frames + 1
    if held and frames == HIDDEN_FRAMES then
        held = false
        Window:setHeld(false)
    end
    if frames == HIDDEN_FRAMES + SETTLE_FRAMES then Log.Info("%s", READY_LINE) end
end

return StartupWindow
