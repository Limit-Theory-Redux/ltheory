local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt = StationFrame.px, StationFrame.txt
local stationKey = S.stationKey

local StationTabs = {}
------------------------------------------------------------------------------
-- HANGAR: the player's ships and hulls at this station (goods: the Storage
-- tab). A station keeps as many as the player has.

local PER_ROW = 3

---@param _station Entity
---@param W number
---@param H number
function StationTabs.hangar(_station, W, H)
    local key = stationKey()
    if not key then
        StationFrame.panel(W, H, { pad = 24 })
        txt("No hangar here.", F.BODY, 16, C.DIM)
        StationFrame.endPanel()
        return
    end
    local cards = S.shipCards(key, true)
    StationFrame.panel(W, H, { pad = 24, padY = 20, spacing = 16 })
    StationFrame.titleBar("HANGAR", string.format("%d ship%s", #cards,
        #cards == 1 and "" or "s"))
    if #cards == 0 then
        StationFrame.empty(W, "No ships here", "Build a hull in Industry or buy one on the Market; it waits here.",
            "ship")
    else
        local fitRows = math.max(1, math.floor((H - 140 + 12) / (S.SHIP_CARD_H + 12)))
        local drawn = S.drawShipCards(cards, W - 48, PER_ROW, fitRows)
        if drawn < #cards then
            txt(string.format("+%d more", #cards - drawn), F.BODY, 12, C.DIM)
        end
    end
    Gui:beginStackContainer()
    Gui:setFixedHeight(px(4))
    Gui:endContainer()
    StationFrame.endPanel()
end

return StationTabs.hangar
