-- The warning beside Undock: that the ship the player flies has no reactor, or no engine, that works, and what
-- is left of its speed. It can still undock.
-- Design: doc/script/docked-screens.md

local ShipFit = require("Modules.Fitting.ShipFit")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local C, F = Style.Color, Style.Font

local UndockWarning = {}

-- By what the ship lacks: its name, and what that comes to for its share of the speed, in percent.
local WORDS = {
    reactor = { title = "No reactor", rest = "no power, %d%% of your speed" },
    engine = { title = "No engines", rest = "%d%% of your speed" },
}

---What the ship the player flies lacks, and what that comes to; nil when it flies as it should.
---@return string|nil title
---@return string|nil rest
function UndockWarning.words()
    local ship = PlayerManager:getShip()
    if not ship then return nil, nil end
    local lacks, speed = ShipFit.lacksToFly(ship)
    if not lacks then return nil, nil end
    return WORDS[lacks].title, string.format(WORDS[lacks].rest, math.floor(speed * 100 + 0.5))
end

---Draws it for the rail, over its Undock button.
function UndockWarning.draw()
    local title, rest = UndockWarning.words()
    if not title then return end
    Gui:beginHorizontalContainer()
    Gui:setPadding(2, 0)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.icon(Style.Icon.Warning, 18, C.Warn)
    Gui:beginVerticalContainer()
    Gui:setSpacing(1)
    Style.text(title, 13, C.Warn, F.Medium)
    Style.text(rest, 12, C.Ink2, F.Regular)
    Gui:endContainer()
    Gui:endContainer()
end

return UndockWarning
