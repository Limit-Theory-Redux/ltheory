-- The Projects screen of the docked station screens: three views under one tab strip: Builder
-- (building and starting operations), Running (following everything that runs) and Funds (the
-- projects' pools and money, BFett). Each view can open the others on a project or an operation.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Look = require("UI.HmGui.Views.Gameplay.Docked.ProjectsLook")
local Builder = require("UI.HmGui.Views.Gameplay.Docked.ProjectsBuilder")
local Running = require("UI.HmGui.Views.Gameplay.Docked.ProjectsRunning")
local Funds = require("UI.HmGui.Views.Gameplay.Docked.ProjectsFunds")

local C = Style.Color
local F = Style.Font

local Projects = {}

local view = "builder"

-- How the views open each other.
local nav = {
    openRunning = function(project)
        view = "running"
        Running.select(project)
    end,
    openBuilder = function(operationId, taskId)
        view = "builder"
        Builder.select(operationId, taskId)
    end,
    openFunds = function(operationId)
        view = "funds"
        Funds.select(operationId)
    end,
}

local TABS = { { "builder", "BUILDER" }, { "running", "RUNNING" }, { "funds", "FUNDS" } }

---Shows one of the views: "builder" or "running".
---@param name string
function Projects.show(name)
    view = name
    Look.closePickers()
end

---Shows the builder on an operation and one of its tasks.
---@param operationId integer
---@param taskId integer
function Projects.openBuilder(operationId, taskId)
    nav.openBuilder(operationId, taskId)
end

local function drawTabs()
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(40)
    Gui:setSpacing(28)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    for _, tab in ipairs(TABS) do
        local active = view == tab[1]
        Gui:beginVerticalContainer()
        Gui:setSpacing(8)
        Gui:setPadding(4, 0)
        local hover = Style.hover()
        Style.text(tab[2], 14, active and C.Cyan or (hover and C.Ink or C.Ink2), F.Semibold)
        Style.rect(nil, 2, active and C.Holo or C.Clear)
        Gui:endContainer()
        if hover and not active and Style.clicked("tab") then
            view = tab[1]
            Look.closePickers()
        end
    end
    Gui:endContainer()
end

---Draws the Projects screen into the content area.
---@param ctx DockedContext
function Projects.draw(ctx)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(12)
    drawTabs()
    if view == "builder" then Builder.draw(ctx, nav) elseif view == "funds" then Funds.draw(ctx) else Running.draw(ctx, nav) end
    Gui:endContainer()
end

return Projects
