local MapMode = require("Modules.Map.MapMode")

-- Where the wealth is and where it moves: systems by their stations, people and credits, from dark to
-- gold to white, with a haze of wealth; trade lanes as flowing light, as wide and fast as the trade a
-- gravity model gives them (`MapData:deriveEconomy`), cut where the two ends are at war.

local HEAT = {
    { 0.0, 0.16, 0.26, 0.34 },
    { 0.35, 0.2, 0.55, 0.62 },
    { 0.7, 0.98, 0.72, 0.3 },
    { 1.0, 1.0, 0.86, 0.52 },
}
local LANE = { 0.98, 0.698, 0.098 }
-- The docked screens' Warn and Down.
local CUT = { 0.878, 0.282, 0.31 }

return MapMode {
    name = "Economy",
    hint = "Wealth by system; trade lanes, flowing where the goods go",
    system = function(data, id, out)
        local w = data.wealth[id] or 0
        out.r, out.g, out.b = MapMode.ramp(HEAT, w)
        out.a = 0.4 + 0.6 * w
        out.size = 0.7 + 0.7 * w
        out.haze = w * w * 0.8
    end,
    link = function(data, index, out)
        local t = data.trade[index] or 0
        if data.front[index] then
            out.r, out.g, out.b, out.a = CUT[1], CUT[2], CUT[3], 0.45
            out.dash, out.width = 6, 1.2
            return
        end
        if t < 0.03 then
            out.r, out.g, out.b, out.a = 0.3, 0.38, 0.5, 0.18
            return
        end
        out.r, out.g, out.b = LANE[1], LANE[2], LANE[3]
        out.a = 0.3 + 0.65 * t
        out.width = 1.0 + 3.5 * t
        out.dash = 24
        out.flow = (14 + 36 * t) * (data.tradeSign[index] or 1)
    end,
    body = function(data, entry, out)
        if entry.kind == "station" then
            out.r, out.g, out.b, out.a = LANE[1], LANE[2], LANE[3], 1.1
        elseif entry.kind == "ship" then
            out.r, out.g, out.b, out.a = 0.55, 0.85, 1.0, 0.8
        else
            out.a = out.a * 0.45
        end
    end,
    legend = function(data)
        local poorR, poorG, poorB = MapMode.ramp(HEAT, 0.05)
        local midR, midG, midB = MapMode.ramp(HEAT, 0.5)
        local richR, richG, richB = MapMode.ramp(HEAT, 0.95)
        return {
            { poorR, poorG, poorB, "Poor", key = "poor" }, { midR, midG, midB, "Middling", key = "mid" },
            { richR, richG, richB, "Rich", key = "rich" },
            { LANE[1], LANE[2], LANE[3], "Trade lane" }, { CUT[1], CUT[2], CUT[3], "Cut by war", key = "cut" },
        }
    end,
    matches = function(data, id, key)
        local w = data.wealth[id] or 0
        if key == "poor" then return w < 0.33 end
        if key == "mid" then return w >= 0.33 and w < 0.66 end
        if key == "rich" then return w >= 0.66 end
        if key == "cut" then return data.atWar[id] == true end
        return false
    end,
    info = function(data, id)
        local c = data:civ(id)
        if not c then return {} end
        return {
            { "Wealth", string.format("%d %%", math.floor((data.wealth[id] or 0) * 100 + 0.5)) },
            { "Stations", string.format("%.1f", c.stations or 0) },
            { "People", string.format("%.1f M", c.pop or 0) },
            { "Credits", string.format("%.0f", c.credits or 0) },
        }
    end,
}
