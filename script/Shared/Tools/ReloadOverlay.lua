-- What Lua hot reloading did, on screen (doc/script/hot-reload.md): a line in the corner for a few seconds after
-- scripts were put in, and the error banner while a saved script doesn't load. `Application` draws it when
-- reloading is on.
local DrawEx      = require('UI.DrawEx')
local ErrorBanner = require('Shared.Tools.ErrorBanner')
local LuaReload   = require('Core.Reload.LuaReload')

local ReloadOverlay = {}

local SHOWN_S = 3
local FONT, SIZE = 'Unageo-Medium', 14

---Whether there is something to show.
---@return boolean
function ReloadOverlay.isDue()
    return next(LuaReload.errors) ~= nil
        or (LuaReload.lastAt ~= nil and Engine:getTime() - LuaReload.lastAt < SHOWN_S)
end

---Draws it. The backbuffer must be open (`Application:immediateUI`).
function ReloadOverlay.draw()
    local paths = {}
    for path in pairs(LuaReload.errors) do paths[#paths + 1] = path end
    if #paths > 0 then
        table.sort(paths)
        local header = "SCRIPT ERROR: " .. paths[1]
        if #paths > 1 then header = header .. string.format(" [+%d more]", #paths - 1) end
        ErrorBanner.draw(header, LuaReload.errors[paths[1]],
            "The code from before keeps running | Fix the file to clear", 1)
    elseif LuaReload.lastLine then
        local size = Window:size()
        DrawEx.TextAlpha(FONT, LuaReload.lastLine, SIZE, 16, size.y - 32, size.x, 18, 0.6, 1, 0.6, 1, 0, 0.5)
    end
end

return ReloadOverlay
