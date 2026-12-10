local MapStyle = require("Modules.Map.MapStyle")
local MapAssets = require("Modules.Map.MapAssets")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")

-- The game menu's Strategy screen (`GameMenu`): what the player owns and commands, and the powers
-- round them. Their assets (ships, stations and what they do, `MapAssets`); the factions of this
-- system, each with its stations and ships, how it stands toward the player and whom it fights; and
-- the war fronts here, each the attacker, the gate it comes through and the waves it has sent. The
-- place for fleets and orders as the game grows its command layer.

local StrategyScreen = {}

local C, F = MapStyle.Color, MapStyle.Font

---Each faction's stations and ships here: faction id -> count.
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

local function nameOf(faction)
    return faction:get(Factions.Faction):getName()
end

local function drawFactions(x, y, w, h)
    local k = MapStyle.scale
    local all = FactionManager:all()
    local ix, iy, iw = ScreenKit.panel(x, y, w, h, "Factions", string.format("%d here", #all))
    if #all == 0 then
        ScreenKit.empty(ix, iy, iw, "No factions in this system.")
        return
    end
    local stations, ships = counts()
    local rowH = 50 * k
    for _, faction in ipairs(all) do
        if iy + rowH > y + h - 8 * k then break end
        local data = faction:get(Factions.Faction)
        local color = data:getColor()
        MapStyle.panel(ix, iy + 8 * k, 3 * k, rowH - 16 * k, 1)
        if color then
            require("UI.DrawEx").SimpleRect(ix, iy + 8 * k, 3 * k, rowH - 16 * k, Color(color.r, color.g, color.b, 1))
        end
        MapStyle.text(data:getName(), 14, ix + 12 * k, iy + 6 * k, iw * 0.6, 20 * k, C.Ink, 1, F.Medium)
        local enemies = {}
        for _, other in ipairs(all) do
            if other.id ~= faction.id and FactionManager:isHostile(faction, other) then enemies[#enemies + 1] = nameOf(other) end
        end
        local war = #enemies > 0 and ("at war with " .. table.concat(enemies, ", ")) or "at peace"
        MapStyle.text(war, 11, ix + 12 * k, iy + 26 * k, iw * 0.7, 16 * k, #enemies > 0 and C.DownInk or C.Ink3, 1,
            F.Regular)
        local hostile = FactionManager:isHostile(nil, faction)
        MapStyle.text(hostile and "HOSTILE" or "NEUTRAL", 10, ix, iy + 6 * k, iw, 20 * k, hostile and C.DownInk or C.Ink2,
            1, F.Semibold, 1)
        MapStyle.text(string.format("%d st · %d ships", stations[faction.id] or 0, ships[faction.id] or 0), 11, ix,
            iy + 26 * k, iw, 16 * k, C.Ink3, 1, F.Number, 1)
        iy = iy + rowH
    end
end

local function drawFronts(x, y, w, h)
    local k = MapStyle.scale
    local fronts = require("Modules.Factions.Systems.WarFrontSystem"):getFronts() or {}
    local ix, iy, iw = ScreenKit.panel(x, y, w, h, "War fronts", string.format("%d here", #fronts), C.DownInk)
    if #fronts == 0 then
        ScreenKit.empty(ix, iy, iw, "No war is fought in this system.")
        return
    end
    local names = require("Modules.Map.MapSystemInfo")
    for _, front in ipairs(fronts) do
        if iy + 3 * ScreenKit.ROW * k > y + h - 8 * k then break end
        local attacker = front.enemyEntry and front.enemyEntry.entity
        MapStyle.text(attacker and nameOf(attacker) or "Unknown attacker", 14, ix, iy, iw, 22 * k, C.Ink, 1, F.Medium)
        iy = iy + 24 * k
        local defenders = {}
        for _, entry in ipairs(front.defenders or {}) do defenders[#defenders + 1] = nameOf(entry.entity) end
        iy = ScreenKit.row(ix, iy, iw, "Defended by", #defenders > 0 and table.concat(defenders, ", ") or "nobody")
        iy = ScreenKit.row(ix, iy, iw, "Waves sent", tostring(front.waves or 0))
        iy = iy + 10 * k
    end
end

---@param overlay MapOverlay
function StrategyScreen.draw(overlay, x, y, w, h)
    local k = MapStyle.scale
    local gap = math.floor(16 * k)
    local colW = math.floor((w - 2 * gap) / 3)
    -- The assets list, open, in the left column.
    local was = overlay.assetsOpen
    overlay.assetsOpen = true
    MapAssets.draw(overlay, x, y, colW)
    overlay.assetsOpen = was
    drawFactions(x + colW + gap, y, colW, h)
    drawFronts(x + 2 * (colW + gap), y, w - 2 * (colW + gap), h)
end

return StrategyScreen
