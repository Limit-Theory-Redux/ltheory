-- The Factions screen of the docked station screens: every faction with its kind, its stations and
-- ships, how it stands toward the player (the player is independent: only marauders are hostile) and
-- whom it is at war with; and the relations of the faction that owns this station: its disposition
-- toward each other faction, from -1 (war) to 1, the hostile ones marked. Data: `FactionManager`
-- (doc/script/factions.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")

local C = Style.Color
local F = Style.Font

local FactionsScreen = {}

local COLUMNS = { { "Faction", nil }, { "Stations", 100, AlignHorizontal.Right }, { "Ships", 100, AlignHorizontal.Right },
    { "Toward you", 150, AlignHorizontal.Center }, { "At war with", 420 } }
local BAR_W = 260

-- The kinds' names, by `Enums.FactionType`.
local KINDS = {
    [Enums.FactionType.Corporation] = "Corporation", [Enums.FactionType.TradingGuild] = "Trading guild",
    [Enums.FactionType.Kingdom] = "Kingdom", [Enums.FactionType.DemocraticUnion] = "Democratic union",
    [Enums.FactionType.TribalUnion] = "Tribal union", [Enums.FactionType.Empire] = "Empire",
    [Enums.FactionType.Marauders] = "Marauders",
}

---@param faction Entity
---@return string
local function nameOf(faction)
    return faction:get(Factions.Faction):getName()
end

---Each faction's stations and ships: faction id -> count.
---@return table<integer, integer> stations, table<integer, integer> ships
local function counts()
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local stations, ships = {}, {}
    for _, entry in ipairs(spawner:getStations()) do
        local faction = FactionManager:factionOf(entry.entity)
        if faction then stations[faction.id] = (stations[faction.id] or 0) + 1 end
    end
    for _, entry in ipairs(spawner:getAgents()) do
        local faction = FactionManager:factionOf(entry.entity)
        if faction then ships[faction.id] = (ships[faction.id] or 0) + 1 end
    end
    return stations, ships
end

---A disposition bar `BAR_W` wide: a track from -1 to 1 with a stub from the middle to the value, red
---below 0 and green above.
---@param value number
local function dispositionBar(value)
    local v = math.max(-1, math.min(1, value))
    Gui:beginStackContainer()
    Gui:setFixedSize(BAR_W, 10)
    Style.rect(nil, 4, C.Line3)
    Gui:setVerticalAlignment(AlignVertical.Center)
    local from, to = math.min(0, v), math.max(0, v)
    if to - from > 0.005 then
        Gui:rect()
        Gui:setFixedSize(BAR_W * (to - from) / 2, 4)
        Gui:setBackgroundColor(v < 0 and C.Down or C.Up)
        Gui:setMarginLeft(BAR_W * (from + 1) / 2)
        Gui:setVerticalAlignment(AlignVertical.Center)
    end
    Gui:rect()
    Gui:setFixedSize(1, 10)
    Gui:setBackgroundColor(C.Ink3)
    Gui:setMarginLeft(BAR_W / 2)
    Gui:setVerticalAlignment(AlignVertical.Center)
    Gui:endContainer()
end

---@param all Entity[]
local function drawList(all)
    local stations, ships = counts()
    Style.beginPanel(nil, nil)
    Style.panelHead("Factions", string.format("%d", #all))
    Style.columnHeads(COLUMNS)
    for _, faction in ipairs(all) do
        local data = faction:get(Factions.Faction)
        local enemies = {}
        for _, other in ipairs(all) do
            if other.id ~= faction.id and FactionManager:isHostile(faction, other) then enemies[#enemies + 1] = nameOf(other) end
        end
        local hostile = FactionManager:isHostile(nil, faction)
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(48)
        Gui:setPadding(16, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Gui:beginHorizontalContainer()
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Gui:setSpacing(10)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local color = data:getColor()
        Style.rect(4, 28, color and Color(color.r, color.g, color.b, 1) or C.Ink3)
        Gui:beginVerticalContainer()
        Style.text(data:getName(), 14, C.Ink, F.Medium)
        Style.text(KINDS[data:getType()] or "", 11, C.Ink3, F.Regular)
        Gui:endContainer()
        Gui:endContainer()
        Style.cell(tostring(stations[faction.id] or 0), 100, 14, C.Ink, F.Number, AlignHorizontal.Right)
        Style.cell(tostring(ships[faction.id] or 0), 100, 14, C.Ink, F.Number, AlignHorizontal.Right)
        Gui:beginStackContainer()
        Gui:setFixedWidth(150)
        if hostile then Style.chip("HOSTILE", C.DownInk, C.DownDim) else Style.chip("NEUTRAL", C.Ink2) end
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        Style.cell(#enemies > 0 and table.concat(enemies, ", ") or "no one", 420, 13,
            #enemies > 0 and C.Ink2 or C.Ink3, F.Regular)
        Gui:endContainer()
        Style.rule()
    end
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 12)
    Style.wrapped("You fly as an independent: the factions are neutral toward you and marauders attack you. Factions at war attack each other's ships and stations.",
        12, C.Ink3, F.Regular, 1100)
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
end

---@param owner Entity|nil The faction that owns the station
---@param all Entity[]
local function drawRelations(owner, all)
    Style.beginPanel(520, nil)
    Style.panelHead("Relations", owner and nameOf(owner) or "independent station")
    if not owner then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("This station belongs to no faction.", 14, C.Ink2, F.Regular, 460)
        Gui:endContainer()
    else
        for _, other in ipairs(all) do
            if other.id ~= owner.id then
                local value = FactionManager:relation(owner, other)
                local hostile = FactionManager:isHostile(owner, other)
                Gui:beginVerticalContainer()
                Gui:setPadding(16, 8)
                Gui:setSpacing(6)
                Gui:beginHorizontalContainer()
                Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
                Style.text(nameOf(other), 13, C.Ink, F.Medium)
                Style.fill()
                Style.text(string.format("%+.2f", value), 13, hostile and C.DownInk or C.Ink2, F.Number)
                Gui:endContainer()
                dispositionBar(value)
                Gui:endContainer()
                Style.rule()
            end
        end
    end
    Style.fill()
    Style.endPanel()
end

---Draws the Factions screen into the content area.
---@param ctx DockedContext
function FactionsScreen.draw(ctx)
    local all = FactionManager:all()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("FACTIONS", 22, C.Ink, F.Semibold)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    drawList(all)
    drawRelations(ctx.station and FactionManager:factionOf(ctx.station), all)
    Gui:endContainer()
    Gui:endContainer()
end

return FactionsScreen
