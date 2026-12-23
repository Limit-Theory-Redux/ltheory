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
        local rowStride = S.SHIP_CARD_H + 12
        local totalRows = math.ceil(#cards / PER_ROW)
        local fitRows = math.max(1, math.floor((H - 180) / rowStride))
        local hasBar = totalRows > fitRows
        local firstRow, lastRow = StationFrame.list("hangar", totalRows, fitRows, rowStride, key)
        local cardsW = W - 48 - (hasBar and 20 or 0)
        S.drawShipCards(cards, cardsW, PER_ROW, lastRow - firstRow + 1, firstRow)
        StationFrame.endList()
        StationFrame.more(#cards, math.min(#cards, lastRow * PER_ROW), 0)
    end
    Gui:beginStackContainer()
    Gui:setFixedHeight(px(4))
    Gui:endContainer()
    StationFrame.endPanel()
end

return StationTabs.hangar
