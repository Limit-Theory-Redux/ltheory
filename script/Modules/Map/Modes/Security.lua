local MapMode = require("Modules.Map.MapMode")

-- How safe each system is (`MapData:deriveSecurity`): green where a strong holder keeps it, amber,
-- red where it is wild, contested or at war, with a haze of danger; war fronts pulse. In the player's
-- system, ships and stations by their stance towards the player.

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
    hint = "Safe to lawless, from danger, control, contests and wars",
    system = function(data, id, out)
        local s = data.security[id] or 1
        out.r, out.g, out.b = MapMode.ramp(SAFE, s)
        out.a = 0.95
        out.haze = (1 - s) * (1 - s) * 1.4
        if data.atWar[id] then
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
        return key == "war" and entry.stance == "hostile"
    end,
    info = function(data, id)
        local c = data:civ(id)
        local s = data.graph.systems[id]
        return {
            { "Security", string.format("%d %%", math.floor((data.security[id] or 0) * 100 + 0.5)) },
            { "Danger", string.format("%d %%", math.floor(((c and c.danger) or s.danger or 0) * 100 + 0.5)) },
            { "At war", data.atWar[id] and "yes" or "no" },
            { "Contested", c and c.contested and "yes" or "no" },
        }
    end,
}
