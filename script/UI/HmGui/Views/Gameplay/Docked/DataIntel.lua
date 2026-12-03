-- The Data & intel screen of the docked station screens: what the player knows of the system: each
-- market's owner, distance from the player's ship, threat and how many items it trades (the nearest
-- first, hostile owners marked), and the danger hotspots (where ships were attacked), the most
-- dangerous first, with whom they hurt and how far they are. Data: `PlayerIntel:stations` and
-- `:hotspots`, read again every `REFRESH_FRAMES` draws (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PlayerIntel = require("Modules.Player.Managers.PlayerIntel")

local C = Style.Color
local F = Style.Font

local DataIntel = {}

local REFRESH_FRAMES = 30
local STATION_COLUMNS = { { "Station", nil }, { "Owner", 260 }, { "Distance", 130, AlignHorizontal.Right },
    { "Threat", 100, AlignHorizontal.Right }, { "Items", 80, AlignHorizontal.Right } }
local SPOT_COLUMNS = { { "Hotspot", 110 }, { "Hurt", nil }, { "Danger", 90, AlignHorizontal.Right },
    { "Attacks", 90, AlignHorizontal.Right }, { "Distance", 130, AlignHorizontal.Right } }

local cache = { stations = {}, spots = {}, left = 0 }

---Game units as real distance: "850 km", "12,300 km".
---@param units number
---@return string
local function distance(units)
    if units == math.huge then return "-" end
    local metres = units / ScaleConfig:toGameUnits(1, "starSystem")
    if metres < 10000 then return string.format("%s m", Style.thousands(math.floor(metres))) end
    return string.format("%s km", Style.thousands(math.floor(metres / 1000)))
end

---@param threat number
---@return Color
local function threatColor(threat)
    if threat >= 1 then return C.DownInk end
    if threat > 0.2 then return C.Warn end
    return C.Ink2
end

local function drawStations()
    Style.beginPanel(nil, nil)
    Style.panelHead("Stations", string.format("%d markets, the nearest first", #cache.stations))
    Style.columnHeads(STATION_COLUMNS)
    for _, s in ipairs(cache.stations) do
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(38)
        Gui:setPadding(16, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.cell(s.name, nil, 13, C.Ink, F.Medium)
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Style.cell(s.owner, 260, 13, s.hostile and C.DownInk or C.Ink2, F.Regular)
        Style.cell(distance(s.distance), 130, 13, C.Ink, F.Number, AlignHorizontal.Right)
        Style.cell(string.format("%.1f", s.threat), 100, 13, threatColor(s.threat), F.Number, AlignHorizontal.Right)
        Style.cell(tostring(s.items), 80, 13, C.Ink2, F.Number, AlignHorizontal.Right)
        Gui:endContainer()
        Style.rule()
    end
    Style.fill()
    Style.endPanel()
end

local function drawHotspots()
    Style.beginPanel(720, nil)
    Style.panelHead("Danger hotspots", string.format("%d", #cache.spots))
    if #cache.spots == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("No attacks reported: the system is quiet.", 14, C.Ink2, F.Regular, 640)
        Gui:endContainer()
    else
        Style.columnHeads(SPOT_COLUMNS)
        for _, spot in ipairs(cache.spots) do
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(38)
            Gui:setPadding(16, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.cell(string.format("#%d", spot.id), 110, 13, C.Ink2, F.Number)
            Style.cell(spot.faction or "-", nil, 13, C.Ink, F.Regular)
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            Style.cell(string.format("%.1f", spot.danger), 90, 13, threatColor(spot.danger), F.Number, AlignHorizontal.Right)
            Style.cell(tostring(spot.incidents), 90, 13, C.Ink2, F.Number, AlignHorizontal.Right)
            Style.cell(distance(spot.distance), 130, 13, C.Ink, F.Number, AlignHorizontal.Right)
            Gui:endContainer()
            Style.rule()
        end
    end
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 12)
    Style.wrapped("A hotspot is where ships were attacked lately; its danger fades while it stays quiet. Captains weigh it along their routes.",
        12, C.Ink3, F.Regular, 660)
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
end

---Draws the Data & intel screen into the content area.
---@param ctx DockedContext
function DataIntel.draw(ctx)
    cache.left = cache.left - 1
    if cache.left <= 0 then
        cache.stations, cache.spots, cache.left = PlayerIntel:stations(), PlayerIntel:hotspots(), REFRESH_FRAMES
    end
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("DATA & INTEL", 22, C.Ink, F.Semibold)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    drawStations()
    drawHotspots()
    Gui:endContainer()
    Gui:endContainer()
end

return DataIntel
