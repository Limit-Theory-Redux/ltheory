local MapMode = require("Modules.Map.MapMode")
local SensorModel = require("Modules.Sensors.SensorModel")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local CommandMarks = require("Modules.Map.Command.CommandMarks")

-- What the player's sensors cover (the sensor model, `CommandMarks`): round each asset the ranges at
-- which its array hears a frigate like the player's (outer), classes it (dashed) and identifies it by
-- sight (inner), and every other ship and station by how well the best of them senses it now: unseen,
-- heard, classed or identified. The legend counts them by that (a click picks them out); an asset's
-- panel gives its array and its ranges, another ship's which asset senses it.

local A, OTHER = CommandMarks.ACCENT, CommandMarks.OTHER
local TIERS = {
    [0] = { 0.42, 0.46, 0.55, "Unseen" },
    [1] = { 0.62, 0.5, 0.95, "Heard" },
    [2] = { 0.4, 0.72, 1.0, "Classed" },
    [3] = { 0.9, 0.96, 1.0, "Identified" },
}
local KEYS = { [0] = "unseen", [1] = "heard", [2] = "classed", [3] = "identified" }

-- Each other ship and station's tier and the asset that senses it, made once a scan.
local picture = CommandMarks.perScan(function(view)
    local sensors = CommandMarks.assets(view)
    local tiers = {}
    for _, e in ipairs(view.entries or {}) do
        if (e.kind == "ship" or e.kind == "station") and not e.own and SystemMarks.alive(e.entity) then
            local tier, by = CommandMarks.tierOf(e, sensors)
            tiers[e] = { tier = tier, by = by }
            -- The body's colour reads it (`body` has no view).
            e.sensorTier = tier
        end
    end
    return { sensors = sensors, tiers = tiers }
end)

return MapMode {
    name = "Sensors",
    hint = "What your sensors cover, and how well they see each ship",
    system = function(data, id, out)
        local c = id == data.here and A or OTHER
        out.r, out.g, out.b, out.a = c[1], c[2], c[3], id == data.here and 1 or 0.4
    end,
    link = function(_, _, out)
        out.r, out.g, out.b, out.a = OTHER[1], OTHER[2], OTHER[3], 0.15
    end,
    body = function(_, entry, out)
        if CommandMarks.isAsset(entry) then
            out.r, out.g, out.b, out.a = A[1], A[2], A[3], 1.1
        elseif entry.kind == "ship" or entry.kind == "station" then
            local t = entry.sensorTier or 0
            local c = TIERS[t]
            out.r, out.g, out.b, out.a = c[1], c[2], c[3], t == 0 and 0.35 or 1
        else
            out.a = out.a * 0.5
        end
    end,
    bodyMatches = function(_, entry, key, view)
        local p = view and picture(view).tiers[entry]
        return p ~= nil and KEYS[p.tier] == key
    end,
    zones = function(view, add)
        CommandMarks.ringHostiles(view, add)
        for _, e in ipairs(picture(view).sensors) do
            local r = CommandMarks.sensorRanges(e)
            local function ring(metres, alpha, dash, width, key)
                if metres > 0 and metres < math.huge then
                    local c = TIERS[key]
                    add({ at = e, radius = CommandMarks.toGame(metres), minPx = 4 + 3 * key, color = { c[1], c[2], c[3], alpha },
                        width = width, dash = dash, flow = dash > 0 and 6 or 0, key = KEYS[key] })
                end
            end
            ring(r.detect, 0.7, 0, 1.6, 1)
            ring(r.classify, 0.55, 8, 1.2, 2)
            ring(r.identify, 0.45, 3, 1, 3)
        end
    end,
    systemLegend = function(view)
        local counts = {}
        for _, p in pairs(picture(view).tiers) do counts[p.tier] = (counts[p.tier] or 0) + 1 end
        local list = {}
        for t = 3, 0, -1 do
            local c = TIERS[t]
            if counts[t] then list[#list + 1] = { c[1], c[2], c[3], c[4], key = KEYS[t], count = counts[t] } end
        end
        return list
    end,
    bodyInfo = function(view, entry)
        if CommandMarks.isAsset(entry) then
            local hull = CommandMarks.hullOf(entry)
            local r = CommandMarks.sensorRanges(entry)
            return {
                { "Array", SensorModel.hullNames[hull] or hull, color = A },
                { "Hears a frigate", CommandMarks.metres(r.detect) },
                { "Classes it", CommandMarks.metres(r.classify) },
                { "Identifies it", CommandMarks.metres(r.identify) },
            }
        end
        local p = picture(view).tiers[entry]
        if not p then return nil end
        local c = TIERS[p.tier]
        return {
            { "Your sensors", c[4], color = { c[1], c[2], c[3] } },
            p.by and { "Sensed by", p.by.label or "?" } or nil,
        }
    end,
    legend = function()
        return { { A[1], A[2], A[3], "You are here" } }
    end,
}
