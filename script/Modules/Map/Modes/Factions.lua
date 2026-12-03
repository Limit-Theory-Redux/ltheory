local MapMode = require("Modules.Map.MapMode")

-- Who holds the galaxy (the history's holdings as the game began): systems in their owner's colour
-- over a haze of its territory, capitals marked, contested systems ringed in the rival's colour.
-- Links inside a territory take its colour, borders blend the two, war fronts burn red. Stations and
-- ships of the player's system in their faction's colour.

-- The docked screens' Down.
local WAR = { 0.878, 0.282, 0.31 }
local NONE = { 0.42, 0.46, 0.55 }

return MapMode {
    name = "Factions",
    hint = "Owners, territory, capitals, contested systems and war fronts",
    system = function(data, id, out)
        local c = data:civ(id)
        if not c or not c.owner then
            out.r, out.g, out.b, out.a = NONE[1], NONE[2], NONE[3], 0.45
            out.size = (c and (c.stations or 0) > 0) and 0.85 or 0.7
            return
        end
        out.r, out.g, out.b = data.factionColor(c.owner)
        out.a = 1.05
        out.size = 0.85 + math.min(c.stations or 0, 30) / 30 * 0.75
        out.haze = 0.8
        if c.capital then out.marker = MapMode.Marker.Capital end
        if c.contested and c.rival then
            out.rr, out.rg, out.rb = data.factionColor(c.rival)
            out.ra, out.pulse = 0.95, 0.35
        end
    end,
    link = function(data, index, out)
        local l = data.graph.links[index]
        local a, b = data:civ(l.a), data:civ(l.b)
        local oa, ob = a and a.owner, b and b.owner
        if data.front[index] then
            out.r, out.g, out.b, out.a = WAR[1], WAR[2], WAR[3], 0.95
            out.width, out.pulse = 2.4, 0.6
        elseif oa and oa == ob then
            out.r, out.g, out.b = data.factionColor(oa)
            out.a, out.width = 0.5, 1.4
        elseif oa or ob then
            out.gradient, out.a, out.width = 1, 0.6, 1.5
        else
            out.r, out.g, out.b, out.a = NONE[1], NONE[2], NONE[3], 0.22
        end
    end,
    body = function(data, entry, out)
        if entry.factionColor then
            out.r, out.g, out.b = entry.factionColor[1], entry.factionColor[2], entry.factionColor[3]
        elseif entry.kind == "station" or entry.kind == "ship" then
            out.r, out.g, out.b, out.a = NONE[1], NONE[2], NONE[3], 0.7
        else
            out.a = out.a * 0.5
        end
    end,
    legend = function(data)
        local list = {}
        for i, f in ipairs(data:factionsBySize()) do
            if i > 8 then break end
            local r, g, b = data.factionColor(f.id)
            list[#list + 1] = { r, g, b, string.format("%s (%d)", data:factionName(f.id) or "?", f.systems) }
        end
        list[#list + 1] = { NONE[1], NONE[2], NONE[3], "Unclaimed" }
        list[#list + 1] = { WAR[1], WAR[2], WAR[3], "War front" }
        return list
    end,
    info = function(data, id)
        local c = data:civ(id)
        if not c then return {} end
        local lines = {
            { "Owner", data:factionName(c.owner) or "none" },
        }
        if c.capital then lines[#lines + 1] = { "Capital", "yes" } end
        if c.contested then lines[#lines + 1] = { "Contested by", data:factionName(c.rival) or "?" } end
        for _, h in ipairs(c.holdings or {}) do
            lines[#lines + 1] = { data:factionName(h.faction) or "?",
                string.format("%.1f stations, %d ships", h.stations or 0, math.floor((h.fleet or 0) + 0.5)),
                color = { data.factionColor(h.faction) } }
        end
        return lines
    end,
}
