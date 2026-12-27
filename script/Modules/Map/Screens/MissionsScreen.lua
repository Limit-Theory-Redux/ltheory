local MapStyle = require("Modules.Map.MapStyle")
local MapMissions = require("Modules.Map.MapMissions")

-- The game menu's Missions screen (`GameMenu`): every active mission with its step and the buttons to
-- track it and to drop it, then those that ended (`MapMissions`, open, centred).

local MissionsScreen = {}

---@param overlay MapOverlay
function MissionsScreen.draw(overlay, x, y, w, h)
    local k = MapStyle.scale
    local pw = math.min(w, math.floor(760 * k))
    local was = overlay.missionsOpen
    overlay.missionsOpen = true
    MapMissions.draw(overlay, x + math.floor((w - pw) * 0.5), y, pw, false, true, h)
    overlay.missionsOpen = was
end

return MissionsScreen
