local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Who holds the galaxy (the history's holdings as the game began), as a strategy map draws it: each
-- faction's space a territory on the galactic plane (a muted wash, a bright border, its name across it,
-- and in 3D a volume of tinted glass), the systems over it in light, capitals marked, contested systems
-- ringed in the rival's colour, war fronts burning red. A faction from the legend (or a click on its
-- space) stands out and the rest step back. Stations and ships of the player's system in their
-- faction's colour, each station's guard range round it (where its security answers an attack;
-- brighter with more of its faction's ships inside, dashed and pulsing while an enemy is inside:
-- contested), with the factions present in the legend.

local FactionManager = require("Modules.Factions.Managers.FactionManager")

-- The key a body is filtered by: its faction's history id, else its faction's name.
local function factionKey(entry)
    return entry.factionId or entry.factionName
end

-- What each station's guard range holds, made once a scan: its own ships and its enemies' inside.
local holds = { view = nil, stamp = nil, list = {} }

local function holdsOf(view)
    if holds.view == view and holds.stamp == view.scanStamp then return holds.list end
    local list, reach = {}, SystemMarks.guardRange()
    for _, st in ipairs(view.entries or {}) do
        if st.kind == "station" and st.factionColor and SystemMarks.alive(st.entity) then
            local mine, enemies = 0, 0
            local faction = FactionManager:factionOf(st.entity)
            for _, e in ipairs(view.entries) do
                if (e.kind == "ship" or e.kind == "player") and SystemMarks.alive(e.entity)
                    and SystemMarks.distance(st, e) <= reach then
                    if factionKey(e) ~= nil and factionKey(e) == factionKey(st) then
                        mine = mine + 1
                    elseif faction and FactionManager:isHostile(faction, FactionManager:factionOf(e.entity)) then
                        enemies = enemies + 1
                    end
                end
            end
            list[#list + 1] = { station = st, mine = mine, enemies = enemies }
        end
    end
    holds.view, holds.stamp, holds.list = view, view.scanStamp, list
    return list
end

-- The docked screens' Down.
local WAR = { 0.878, 0.282, 0.31 }
local NONE = { 0.42, 0.46, 0.55 }
local LIGHT = { 0.86, 0.9, 0.96 }

return MapMode {
    name = "Factions",
    hint = "Territories, capitals, contested systems and war fronts. Click a faction or its space",
    system = function(data, id, out)
        local c = data:civ(id)
        if not c or not c.owner then
            out.r, out.g, out.b, out.a = NONE[1], NONE[2], NONE[3], 0.5
            out.size = (c and (c.stations or 0) > 0) and 0.8 or 0.65
            return
        end
        local r, g, b = data.factionColor(c.owner)
        -- Light tinted by the owner: the territory carries the colour.
        out.r, out.g, out.b = LIGHT[1] * 0.7 + r * 0.3, LIGHT[2] * 0.7 + g * 0.3, LIGHT[3] * 0.7 + b * 0.3
        out.a = 0.85
        out.size = 0.75 + math.min(c.stations or 0, 30) / 30 * 0.5
        if c.capital then out.marker = MapMode.Marker.Capital end
        if c.contested and c.rival then
            out.rr, out.rg, out.rb = data.factionColor(c.rival)
            out.ra, out.pulse = 0.8, 0.3
        end
    end,
    territory = function(data, id, out)
        local c = data:civ(id)
        out.claims = true
        if c and c.owner then
            out.tr, out.tg, out.tb = data.factionColor(c.owner)
        else
            -- No one's: it keeps its own space, so a territory doesn't flood across it.
            out.tr, out.tg, out.tb = 0, 0, 0
        end
    end,
    link = function(data, index, out)
        if data.front[index] then
            out.r, out.g, out.b, out.a = WAR[1], WAR[2], WAR[3], 0.9
            out.width, out.pulse = 2.0, 0.5
        else
            out.r, out.g, out.b, out.a = LIGHT[1], LIGHT[2], LIGHT[3], 0.22
            out.width = 1.0
        end
    end,
    body = function(data, entry, out)
        if entry.factionColor then
            out.r, out.g, out.b = entry.factionColor[1], entry.factionColor[2], entry.factionColor[3]
        elseif entry.kind == "station" or entry.kind == "ship" then
            out.r, out.g, out.b, out.a = NONE[1], NONE[2], NONE[3], 0.7
        else
            out.a = out.a * 0.6
        end
    end,
    legend = function(data)
        local list = {}
        for _, f in ipairs(data:factionsBySize()) do
            local r, g, b = data.factionColor(f.id)
            list[#list + 1] = { r, g, b, data:factionName(f.id) or "?", key = f.id, count = f.systems }
        end
        list[#list + 1] = { NONE[1], NONE[2], NONE[3], "Unclaimed", key = 0 }
        list[#list + 1] = { WAR[1], WAR[2], WAR[3], "War front", key = "war" }
        return list
    end,
    -- A faction (its id), the unclaimed (0) or the war fronts ("war").
    matches = function(data, id, key)
        local c = data:civ(id)
        if key == "war" then return data.atWar[id] == true end
        if key == 0 then return not (c and c.owner) end
        if not c then return false end
        if c.owner == key then return true end
        for _, h in ipairs(c.holdings or {}) do
            if h.faction == key then return true end
        end
        return false
    end,
    bodyMatches = function(data, entry, key)
        return factionKey(entry) ~= nil and factionKey(entry) == key
    end,
    zones = function(view, add)
        local reach = SystemMarks.guardRange()
        for _, h in ipairs(holdsOf(view)) do
            local st, c = h.station, h.station.factionColor
            local contested = h.enemies > 0
            add({ at = st, radius = reach, color = { c[1], c[2], c[3], math.min(0.95, 0.45 + 0.12 * math.sqrt(h.mine)) },
                minPx = 16, width = 1.4 + 0.5 * math.sqrt(h.mine), dash = contested and 14 or 0, flow = contested and 12 or 0,
                pulse = contested and 0.7 or 0, key = factionKey(st) })
            -- The station's own space, faint: half its guard range.
            add({ at = st, radius = reach * 0.5, minPx = 9, color = { c[1], c[2], c[3], 0.22 }, width = 1, key = factionKey(st) })
        end
    end,
    systemLegend = function(view)
        local stations = SystemMarks.count(view, function(e) return e.kind == "station" and factionKey(e) or nil end)
        local ships, order, first = SystemMarks.count(view, function(e)
            return (e.kind == "station" or e.kind == "ship") and factionKey(e) or nil
        end)
        local list = {}
        for _, key in ipairs(order) do
            local e = first[key]
            local c = e.factionColor or NONE
            local st = stations[key] or 0
            list[#list + 1] = { c[1], c[2], c[3], (e.factionName or "?"):gsub("^the ", ""), key = key,
                count = ships[key], stations = st }
        end
        table.sort(list, function(a, b)
            if a.stations ~= b.stations then return a.stations > b.stations end
            return a[4] < b[4]
        end)
        return list
    end,
    bodyInfo = function(view, entry)
        if entry.kind ~= "station" then return nil end
        for _, h in ipairs(holdsOf(view)) do
            if h.station == entry then
                return {
                    { "Guards", UniverseScaleConfig:formatDistance(SystemMarks.guardRange()) .. " round it" },
                    { "Own ships in it", tostring(h.mine), color = entry.factionColor },
                    { "Enemies in it", h.enemies > 0 and (tostring(h.enemies) .. " · contested") or "none", color = h.enemies > 0 and WAR or nil },
                }
            end
        end
        return nil
    end,
    -- The territories' names, over their space.
    regions = function(data)
        local byOwner, list = {}, {}
        for i = 1, data.count do
            local c = data:civ(i)
            if c and c.owner then
                local r = byOwner[c.owner]
                if not r then
                    r = { key = c.owner, label = data:factionName(c.owner) or "?", ids = {} }
                    byOwner[c.owner] = r
                    list[#list + 1] = r
                end
                r.ids[#r.ids + 1] = i
            end
        end
        table.sort(list, function(a, b) return a.key < b.key end)
        return list
    end,
    keyInfo = function(data, key)
        if type(key) ~= "number" or key == 0 then return nil end
        local f = data.model and data.model.factions[key]
        if not f then return nil end
        local systems, stations, capital = 0, 0, nil
        for i = 1, data.count do
            local c = data:civ(i)
            if c and c.owner == key then
                systems = systems + 1
                if c.capital then capital = data.names[i] end
            end
            for _, h in ipairs(c and c.holdings or {}) do
                if h.faction == key then stations = stations + (h.stations or 0) end
            end
        end
        local wars = {}
        for _, other in pairs(data.model.factions) do
            if other.alive and data.model:atWar(key, other.id) then wars[#wars + 1] = data:factionName(other.id) end
        end
        table.sort(wars)
        local lines = {
            { "Systems", tostring(systems) },
            { "Stations", string.format("%.0f", stations) },
            { "Capital", capital or "none" },
            { "Founded", f.founded and ("year " .. tostring(math.floor(f.founded))) or "-" },
        }
        if #wars > 0 then
            lines[#lines + 1] = { "At war with", wars[1], color = WAR }
            for i = 2, math.min(#wars, 4) do lines[#lines + 1] = { "", wars[i], color = WAR } end
        else
            lines[#lines + 1] = { "At war with", "no one" }
        end
        return { title = data:factionName(key), note = "Faction", lines = lines,
            realm = f.alive and not f.player and key or nil }
    end,
    info = function(data, id)
        local c = data:civ(id)
        if not c then return {} end
        local lines = {
            { "Owner", data:factionName(c.owner) or "none", color = c.owner and { data.factionColor(c.owner) } or nil },
        }
        if c.capital then lines[#lines + 1] = { "Capital", "yes" } end
        if c.contested then lines[#lines + 1] = { "Contested by", data:factionName(c.rival) or "?" } end
        for _, h in ipairs(c.holdings or {}) do
            lines[#lines + 1] = { data:factionName(h.faction) or "?",
                string.format("%.1f st, %d ships", h.stations or 0, math.floor((h.fleet or 0) + 0.5)),
                color = { data.factionColor(h.faction) } }
        end
        return lines
    end,
}
