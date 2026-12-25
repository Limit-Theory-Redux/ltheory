-- An app that only shows that the game waits for commands (`Core/Reload/DevHost.lua`): what runs between two
-- test apps started from files. Start the game with it to have a process that apps are run in:
--
--     LTHEORY_DEV_DIR=<folder> ltr DevIdle
local Application = require("States.Application")
local DrawEx = require("UI.DrawEx")

local BACKGROUND = Color(0.05, 0.05, 0.06, 1)

---@class DevIdle: Application
local DevIdle = Subclass("DevIdle", Application)

function DevIdle:onRender()
    self:immediateUI(function()
        DrawEx.SimpleRect(0, 0, self.resX, self.resY, BACKGROUND)
        DrawEx.TextAlpha("Unageo-Medium", "Waiting for commands", 20, 0, 0, self.resX, self.resY, 0.8, 0.8, 0.8, 1, 0.5, 0.5)
    end)
end

return DevIdle
