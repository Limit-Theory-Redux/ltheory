local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local CommandMarks = require("Modules.Map.Command.CommandMarks")

-- Who runs hot (by what their modules give off, `CommandMarks.heatNow`): every ship from cold blue through
-- amber to white hot as it burns its engines or fires, and round each of the player's assets how far a
-- heat sensor hears it now (a solid ring, growing as it heats) and how far anyone hears its power draw
-- (dashed): what the enemy can know of it. Hot ships elsewhere pulse. The legend counts ships by heat.

local A, OTHER = CommandMarks.ACCENT, CommandMarks.OTHER
local RAMP = {
    { 0.0, 0.3, 0.5, 0.92 },
    { 0.35, 0.62, 0.45, 0.85 },
    { 0.65, 1.0, 0.6, 0.2 },
    { 1.0, 1.0, 0.95, 0.85 },
}
local BANDS = {
    { key = "hot", name = "Hot", lo = 0.6, t = 0.85 },
    { key = "warm", name = "Warm", lo = 0.12, t = 0.45 }, -- a hull at rest stays below it
    { key = "cold", name = "Cold", lo = -1, t = 0.0 },
}
local EM = { 0.55, 0.7, 0.95 }

local function bandOf(hot)
    for _, b in ipairs(BANDS) do
        if hot >= b.lo then return b end
    end
end

-- Each ship's heat, looked at once a scan; the entries carry it for their colours.
local heat = CommandMarks.perScan(function(view)
    local byId = CommandMarks.heatNow(view)
    for _, e in ipairs(view.entries or {}) do
        e.heat = e.entity and byId[e.entity.id] or nil
    end
    return byId
end)

return MapMode {
    name = "Heat",
    hint = "Who runs hot, and how far the enemy hears your ships' heat",
    system = function(data, id, out)
        local c = id == data.here and A or OTHER
        out.r, out.g, out.b, out.a = c[1], c[2], c[3], id == data.here and 1 or 0.4
    end,
    link = function(_, _, out)
        out.r, out.g, out.b, out.a = OTHER[1], OTHER[2], OTHER[3], 0.15
    end,
    body = function(_, entry, out)
        if entry.heat then
            out.r, out.g, out.b = MapMode.ramp(RAMP, entry.heat)
            out.a = CommandMarks.isAsset(entry) and 1.15 or 0.95
        elseif entry.kind == "station" then
            out.r, out.g, out.b, out.a = OTHER[1], OTHER[2], OTHER[3], out.a * 0.5
        else
            out.a = out.a * 0.5
        end
    end,
    bodyMatches = function(_, entry, key)
        return entry.heat ~= nil and bandOf(entry.heat).key == key
    end,
    zones = function(view, add)
        CommandMarks.ringHostiles(view, add)
        local byId = heat(view)
        for _, e in ipairs(CommandMarks.assets(view)) do
            local hot = byId[e.entity.id] or 0
            local r, g, b = MapMode.ramp(RAMP, hot)
            local key = e.kind ~= "station" and bandOf(hot).key or nil
            if e.kind ~= "station" then
                add({ at = e, radius = CommandMarks.toGame(CommandMarks.heatHeardWithin(e, hot)), minPx = 10,
                    color = { r, g, b, 0.75 }, width = 1.2 + 1.6 * hot, pulse = hot > 0.6 and 0.6 or 0, key = key })
            end
            add({ at = e, radius = CommandMarks.toGame(CommandMarks.powerHeardWithin(e)), minPx = 16,
                color = { EM[1], EM[2], EM[3], 0.4 }, width = 1, dash = 6, flow = 5, key = key })
        end
        for _, e in ipairs(view.entries or {}) do
            local hot = e.heat or 0
            if hot > 0.6 and not CommandMarks.isAsset(e) then
                local r, g, b = MapMode.ramp(RAMP, hot)
                add({ at = e, px = 10, color = { r, g, b, 0.8 }, width = 1.4, pulse = 0.8, key = "hot" })
            end
        end
    end,
    systemLegend = function(view)
        heat(view)
        local counts = SystemMarks.count(view, function(e) return e.heat and bandOf(e.heat).key or nil end)
        local list = {}
        for _, b in ipairs(BANDS) do
            local r, g, bl = MapMode.ramp(RAMP, b.t)
            if counts[b.key] then list[#list + 1] = { r, g, bl, b.name, key = b.key, count = counts[b.key] } end
        end
        list[#list + 1] = { EM[1], EM[2], EM[3], "Power draw heard" }
        return list
    end,
    bodyInfo = function(_, entry)
        if not entry.heat then return nil end
        local r, g, b = MapMode.ramp(RAMP, entry.heat)
        local lines = { { "Heat", string.format("%s · %d %%", bandOf(entry.heat).name,
            math.floor(entry.heat * 100 + 0.5)), color = { r, g, b } } }
        if CommandMarks.isAsset(entry) then
            local within = CommandMarks.heatHeardWithin(entry, entry.heat)
            lines[#lines + 1] = { "Heat heard within", CommandMarks.metres(within) }
            lines[#lines + 1] = { "Power heard within", CommandMarks.metres(CommandMarks.powerHeardWithin(entry)) }
        end
        return lines
    end,
    legend = function()
        return { { A[1], A[2], A[3], "You are here" } }
    end,
}
