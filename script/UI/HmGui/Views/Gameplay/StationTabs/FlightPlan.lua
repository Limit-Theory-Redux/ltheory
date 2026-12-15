local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local StationFrame = S.StationFrame
local px = StationFrame.px
local FlightPlanView = require("UI.HmGui.Views.Gameplay.FlightPlanView")

------------------------------------------------------------------------------
-- Flight plan: the new pilot's roadmap (Modules/Progression/FlightPlan.lua),
-- docked, where its items can be claimed into this station's storage. The
-- chapters and the one picked on the left, the hull at the end on the right.

--- A panel whose body is drawn by `body(width)` in design pixels.
---@param title string
---@param note string|nil
---@param W number
---@param H number
---@param body fun(width: number)
local function scaledPanel(title, note, W, H, body)
    local pad = 20
    StationFrame.panel(W, H)
    StationFrame.titleBar(title, note)
    Gui:beginVerticalContainer()
    Gui:setScale(StationFrame.scale())
    Gui:setPadding(pad, 12)
    Gui:setSpacing(14)
    body(W - 2 * pad)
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
    scaledPanel("Flight plan", "a new pilot's roadmap · rewards go to this station's storage", leftW, H,
        function(width)
            FlightPlanView.summary(width)
            Gui:beginVerticalContainer()
            Gui:setSpacing(2)
            FlightPlanView.chapterList(width)
            Gui:endContainer()
            StationFrame.gap(0, 4)
            FlightPlanView.chapterDetail(game, width)
        end)
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(rightW), px(H))
    scaledPanel("Graduation", nil, rightW, H, function(width) FlightPlanView.graduation(game, width) end)
    Gui:endContainer()
end
