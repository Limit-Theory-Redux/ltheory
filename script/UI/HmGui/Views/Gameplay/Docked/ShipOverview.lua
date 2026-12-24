-- The Ship overview screen of the docked station screens: the ship the player flies, as the game menu's
-- Ship tab shows it, in three columns; only its name can be changed here. The ship
-- (`ShipOverviewShip`): its name to type over, the Loadout screen's hologram with its pins and the
-- HUD's side view, its condition and its flight and power. The hold (`ShipOverviewHold`): how full it
-- is and each good with what this station bids against the best bid known. The loadout
-- (`ShipOverviewLoadout`): the slots by section with the weapon groups. A loadout row and its pin light
-- together. Data: `PlayerShipInfo` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local FittingData = require("Modules.Fitting.FittingData")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local Loadout = require("UI.HmGui.Views.Gameplay.Docked.Loadout")
local ShipOverviewShip = require("UI.HmGui.Views.Gameplay.Docked.ShipOverviewShip")
local ShipOverviewHold = require("UI.HmGui.Views.Gameplay.Docked.ShipOverviewHold")
local ShipOverviewLoadout = require("UI.HmGui.Views.Gameplay.Docked.ShipOverviewLoadout")

local C = Style.Color
local F = Style.Font

local ShipOverview = {}

local SPACING = 18
local SHIP_W = 620
local HOLD_W = 518

-- The loadout row under the mouse: `hot` as last drawn, `hotNext` this frame's (a row's or a pin's).
-- Nothing is selected here; the Loadout screen selects.
local state = { selected = nil, hot = nil, hotNext = nil }
local clock = nil

---Draws the Ship overview screen into the content area.
---@param ctx DockedContext
function ShipOverview.draw(ctx)
    clock = clock or TimeStamp.Now()
    state.hot, state.hotNext, state.selected = state.hotNext, nil, nil
    local ship = PlayerManager:getShip()
    local s = PlayerShipInfo:summary()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("SHIP OVERVIEW", 22, C.Ink, F.Semibold)
    if not ship or not s then
        Style.text("You have no ship.", 14, C.Ink2, F.Regular)
        Gui:endContainer()
        return
    end
    local rows = Loadout.rows(ship, s, FittingData.get())
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(SPACING)
    ShipOverviewShip.draw(ctx, ship, s, rows, state, SHIP_W, clock:getElapsed())
    ShipOverviewHold.draw(ctx, HOLD_W)
    ShipOverviewLoadout.draw(s, rows, state, nil)
    Gui:endContainer()
    Gui:endContainer()
end

return ShipOverview
