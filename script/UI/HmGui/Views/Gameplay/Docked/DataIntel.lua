-- The Data & intel screen of the docked station screens: what the player knows of the system: each
-- market's owner, distance from the player's ship, threat and how many items it trades (the nearest
-- first, hostile owners marked), the intel the player holds and what the station's broker pays for it
-- (`IntelBrokerPanel`), and the danger hotspots (where ships were attacked), the most dangerous first,
-- with whom they hurt and how far they are. Data: `PlayerIntel:stations` and
-- `:hotspots`, through the docked screens' cache (`DockedCache`; doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerIntel = require("Modules.Player.Managers.PlayerIntel")
local ThreatSystem = require("Modules.Factions.Systems.ThreatSystem")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")
local IntelBrokerPanel = require("UI.HmGui.Views.Gameplay.Docked.IntelBrokerPanel")

local C = Style.Color
local F = Style.Font

local DataIntel = {}

local STATION_COLUMNS = { { "Station", nil }, { "Owner", 260 }, { "Distance", 130, AlignHorizontal.Right },
    { "Threat", 100, AlignHorizontal.Right }, { "Items", 80, AlignHorizontal.Right } }
local SPOT_COLUMNS = { { "Hotspot", 110 }, { "Hurt", nil }, { "Danger", 90, AlignHorizontal.Right },
    { "Attacks", 90, AlignHorizontal.Right }, { "Distance", 130, AlignHorizontal.Right } }

local SIDE_W = 800
local SPOT_H, SPOT_ROWS = 38, 5

---@param threat number
---@return Color
local function threatColor(threat)
    if threat >= 1 then return C.DownInk end
    if threat > 0.2 then return C.Warn end
    return C.Ink2
end

local function drawStations(stations)
    Style.beginPanel(nil, nil)
    Style.panelHead("Stations", string.format("%d markets, the nearest first", #stations))
    Style.columnHeads(STATION_COLUMNS)
    for _, s in ipairs(stations) do
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(38)
        Gui:setPadding(16, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.cell(s.name, nil, 13, C.Ink, F.Medium)
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Style.cell(s.owner, 260, 13, s.hostile and C.DownInk or C.Ink2, F.Regular)
        Style.cell(Style.distance(s.distance), 130, 13, C.Ink, F.Number, AlignHorizontal.Right)
        Style.cell(string.format("%.1f", s.threat), 100, 13, threatColor(s.threat), F.Number, AlignHorizontal.Right)
        Style.cell(tostring(s.items), 80, 13, C.Ink2, F.Number, AlignHorizontal.Right)
        Gui:endContainer()
        Style.rule()
    end
    Style.fill()
    Style.endPanel()
end

local function drawHotspots(spots)
    Style.beginPanel(SIDE_W, false)
    Style.panelHead("Danger hotspots", string.format("%d", #spots))
    if #spots == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("No attacks reported: the system is quiet.", 14, C.Ink2, F.Regular, 640)
        Gui:endContainer()
    else
        Style.columnHeads(SPOT_COLUMNS)
        local first, last = Style.beginList("hotspots", #spots, SPOT_H + 1, SPOT_ROWS)
        for i = first, last do
            local spot = spots[i]
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(SPOT_H)
            Gui:setPadding(16, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.cell(string.format("#%d", ThreatSystem.numberOf(spot.id)), 110, 13, C.Ink2, F.Number)
            Style.cell(spot.faction or "-", nil, 13, C.Ink, F.Regular)
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            local danger = string.format("%.1f", spot.danger)
            Style.cell(danger, 90, 13, threatColor(spot.danger), F.Number, AlignHorizontal.Right)
            Style.cell(tostring(spot.incidents), 90, 13, C.Ink2, F.Number, AlignHorizontal.Right)
            Style.cell(Style.distance(spot.distance), 130, 13, C.Ink, F.Number, AlignHorizontal.Right)
            Gui:endContainer()
            Style.rule()
        end
        Style.endList("hotspots")
    end
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 12)
    Style.wrapped("A hotspot is where ships were attacked lately; its danger fades while it stays quiet. "
        .. "Captains weigh it along their routes.", 12, C.Ink3, F.Regular, SIDE_W - 60)
    Gui:endContainer()
    Style.endPanel()
end

---Draws the Data & intel screen into the content area.
---@param ctx DockedContext
function DataIntel.draw(ctx)
    local stations = Cache.get("intel.stations", PlayerIntel.stations, PlayerIntel)
    local spots = Cache.get("intel.hotspots", PlayerIntel.hotspots, PlayerIntel)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("DATA & INTEL", 22, C.Ink, F.Semibold)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    drawStations(stations)
    Gui:beginVerticalContainer()
    Gui:setVerticalAlignment(AlignVertical.Stretch)
    Gui:setSpacing(16)
    IntelBrokerPanel.draw(ctx, SIDE_W)
    drawHotspots(spots)
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
end

return DataIntel
