local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local MapBattles = require("Modules.Map.MapBattles")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- How safe each system is (`MapData:deriveSecurity`): green where its holder keeps order, amber,
-- red where it is wild, raided or at war, with a haze of danger; war fronts pulse. In the player's
-- system, ships and stations by their stance towards the player: each hostile ship's weapon reach
-- round it, each friendly station's guard range (where its security answers), and the danger
-- hotspots where ships were attacked lately (`ThreatSystem`), pulsing as hot as they are.

-- The docked screens' Down, Warn and Up inks.
local SAFE = {
    { 0.0, 0.878, 0.282, 0.31 },
    { 0.45, 0.98, 0.698, 0.098 },
    { 1.0, 0.31, 0.839, 0.722 },
}
local WAR = { 0.878, 0.282, 0.31 }
local STANCE = {
    hostile = { 1.0, 0.51, 0.533 },
    friendly = { 0.31, 0.839, 0.722 },
    own = { 0.373, 0.89, 1.0 },
    neutral = { 0.98, 0.698, 0.098 },
}

return MapMode {
    name = "Security",
    hint = "Safe to lawless, from order, raiders and wars",
    system = function(data, id, out)
        local s = data.security[id] or 1
        out.r, out.g, out.b = MapMode.ramp(SAFE, s)
        out.a = 0.95
        out.haze = (1 - s) * (1 - s) * 1.4
        if data.atWar[id] or MapBattles.fleetsIn(data, id) then
            out.rr, out.rg, out.rb, out.ra, out.pulse = WAR[1], WAR[2], WAR[3], 0.9, 0.8
        end
    end,
    link = function(data, index, out)
        if data.front[index] then
            out.r, out.g, out.b, out.a = WAR[1], WAR[2], WAR[3], 0.95
            out.width, out.pulse = 2.4, 0.7
        else
            out.gradient, out.a, out.width = 1, 0.3, 1.1
        end
    end,
    body = function(data, entry, out)
        local c = entry.stance and STANCE[entry.stance]
        if c then
            out.r, out.g, out.b = c[1], c[2], c[3]
        elseif entry.kind ~= "star" then
            out.a = out.a * 0.45
        end
    end,
    legend = function()
        local list = {}
        for _, p in ipairs({ { 0.95, "Secure" }, { 0.55, "Guarded" }, { 0.35, "Unsafe" }, { 0.02, "Lawless" } }) do
            local r, g, b = MapMode.ramp(SAFE, p[1])
            list[#list + 1] = { r, g, b, p[2], key = p[2] }
        end
        list[#list + 1] = { WAR[1], WAR[2], WAR[3], "War front", key = "war" }
        list[#list + 1] = { STANCE.hostile[1], STANCE.hostile[2], STANCE.hostile[3], "Hostile ship" }
        return list
    end,
    matches = function(data, id, key)
        local s = data.security[id] or 1
        if key == "Secure" then return s >= 0.75 end
        if key == "Guarded" then return s >= 0.5 and s < 0.75 end
        if key == "Unsafe" then return s >= 0.25 and s < 0.5 end
        if key == "Lawless" then return s < 0.25 end
        if key == "war" then return data.atWar[id] == true end
        return false
    end,
    bodyMatches = function(data, entry, key)
        if key == "war" or key == "danger" then return entry.stance == "hostile" end
        return entry.stance == key
    end,
    zones = function(view, add)
        local guard = SystemMarks.guardRange()
        for _, e in ipairs(view.entries or {}) do
            if e.stance == "hostile" and e.kind == "ship" and SystemMarks.alive(e.entity) then
                local reach = SystemMarks.weaponRange(e.entity)
                if reach > 0 then
                    local c = STANCE.hostile
                    add({ at = e, radius = reach, minPx = 8, color = { c[1], c[2], c[3], 0.7 }, width = 1.5, dash = 10, flow = -8, key = "hostile" })
                end
            elseif e.kind == "station" and (e.stance == "friendly" or e.stance == "own") then
                local c = STANCE[e.stance]
                add({ at = e, radius = guard, minPx = 9, color = { c[1], c[2], c[3], 0.4 }, width = 1.2, key = e.stance })
            end
        end
        -- Where ships were attacked lately: as wide as the threat's hotspot, as strong as its danger.
        local threat = require("Modules.Factions.Systems.ThreatSystem")
        for _, spot in ipairs(threat:getHotspots() or {}) do
            local d = math.min(spot.danger or 0, 3) / 3
            add({ at = Position(spot.x, spot.y, spot.z), radius = threat.hotspotRadius, minPx = 14, color = { WAR[1], WAR[2], WAR[3], 0.35 + 0.55 * d },
                width = 2 + 2 * d, pulse = 0.4 + 0.8 * d, key = "danger" })
            add({ at = Position(spot.x, spot.y, spot.z), radius = threat.hotspotRadius * 0.35, color = { WAR[1], WAR[2], WAR[3], 0.25 + 0.4 * d },
                width = 1, dash = 8, flow = 10, key = "danger" })
        end
    end,
    systemLegend = function(view)
        local counts = SystemMarks.count(view, function(e)
            return (e.kind == "ship" or e.kind == "station") and e.stance or nil
        end)
        local list = {}
        for _, row in ipairs({ { "hostile", "Hostile" }, { "neutral", "Neutral" }, { "friendly", "Friendly" }, { "own", "Yours" } }) do
            local c = STANCE[row[1]]
            if counts[row[1]] then list[#list + 1] = { c[1], c[2], c[3], row[2], key = row[1], count = counts[row[1]] } end
        end
        local spots = #(require("Modules.Factions.Systems.ThreatSystem"):getHotspots() or {})
        if spots > 0 then list[#list + 1] = { WAR[1], WAR[2], WAR[3], "Danger zone", key = "danger", count = spots } end
        return list
    end,
    bodyInfo = function(view, entry)
        if entry.kind == "ship" and entry.stance == "hostile" and SystemMarks.alive(entry.entity) then
            local reach = SystemMarks.weaponRange(entry.entity)
            return { { "Weapon reach", reach > 0 and UniverseScaleConfig:formatDistance(reach) or "unarmed", color = WAR } }
        end
        if entry.kind == "station" and SystemMarks.alive(entry.entity) then
            local threat = require("Modules.Factions.Systems.ThreatSystem"):threatOf(entry.entity) or 0
            return { { "Threat", threat > 0.05 and string.format("%.1f", threat) or "calm", color = threat > 0.5 and WAR or nil } }
        end
        return nil
    end,
    info = function(data, id)
        local c = data:civ(id)
        local s = data.graph.systems[id]
        local lines = {
            { "Security", string.format("%d %%", math.floor((data.security[id] or 0) * 100 + 0.5)) },
            { "Lawlessness", string.format("%d %%", math.floor((data.lawlessness[id] or 0) * 100 + 0.5)) },
            { "Danger", string.format("%d %%", math.floor(((c and c.danger) or s.danger or 0) * 100 + 0.5)) },
            { "At war", data.atWar[id] and "yes" or "no" },
            { "Contested", c and c.contested and "yes" or "no" },
        }
        for _, l in ipairs(MapBattles.galaxyLines(data, id)) do lines[#lines + 1] = l end
        return lines
    end,
}
