local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local StationFrame = S.StationFrame
local px = StationFrame.px
local AcademyView = require("UI.HmGui.Views.Gameplay.AcademyView")

local TITLE_H = 62

------------------------------------------------------------------------------
-- Academy: the new pilot's roadmap (Modules/Progression/Academy.lua),
-- docked, where its items can be claimed into this station's storage. The
-- chapters and the one picked on the left, the hull at the end on the right.

--- A scrollable panel whose body is drawn by `body(width)` in design pixels.
---@param id string
---@param title string
---@param note string|nil
---@param W number
---@param H number
---@param body fun(width: number)
local function scaledPanel(id, title, note, W, H, body)
    local pad = 20
    local scale = StationFrame.scale()
    local bodyH = math.max(120, H - TITLE_H)
    StationFrame.panel(W, H)
    StationFrame.titleBar(title, note)
    Gui:beginVerticalContainer()
    Gui:setScale(scale)
    E.withScale(scale, function()
        E.scrollPane(id, bodyH, function()
            body(W - 2 * pad)
        end, {
            width = W,
            paddingX = pad,
            paddingY = 12,
            spacing = 14,
        })
    end)
    Gui:endContainer()
    StationFrame.endPanel()
end

---@param _station Entity
---@param W number
---@param H number
return function(_station, W, H)
    local game = S.game()
    local gap = 24
    local leftW = math.floor(W * 0.58)
    local rightW = W - leftW - gap

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(leftW), px(H))
    scaledPanel("stationAcademy", "Academy", "a new pilot's training · rewards go to this station's storage", leftW, H,
        function(width)
            AcademyView.summary(width)
            Gui:beginVerticalContainer()
            Gui:setSpacing(2)
            AcademyView.chapterList(width)
            Gui:endContainer()
            E.hairline(width)
            AcademyView.chapterDetail(game, width)
        end)
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(rightW), px(H))
    scaledPanel("stationGraduation", "Graduation", nil, rightW, H, function(width) AcademyView.graduation(game, width) end)
    Gui:endContainer()
end
